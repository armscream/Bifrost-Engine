// Engine/src/Tools/texture_baker/bc_encode.odin
//
// Block compression encoders for the offline texture baker.
//
// Formats
// -------
//
// BC7 (mode 6) - colour and ORM:
//
//	One subset, "RGBAP 7.7.7.7.1" endpoints, 16 x 4-bit indices.
//
//	Block layout (128 bits, bit 0 is the least significant bit of byte 0):
//
//	  bits   0- 6  mode prefix (six zero bits followed by a one)
//	  bits   7-13  R0   (7 bits)
//	  bits  14-20  R1   (7 bits)
//	  bits  21-27  G0   (7 bits)
//	  bits  28-34  G1   (7 bits)
//	  bits  35-41  B0   (7 bits)
//	  bits  42-48  B1   (7 bits)
//	  bits  49-55  A0   (7 bits)
//	  bits  56-62  A1   (7 bits)
//	  bit      63   P0   (shared by R0 / G0 / B0 / A0)
//	  bit      64   P1   (shared by R1 / G1 / B1 / A1)
//	  bits  65-67  index of texel (0, 0)   (3 bits - the fix-up index)
//	  bits  68-127 indices of texels 1..15 (4 bits each)
//
//	The decoded endpoint component is (component << 1) | P, so the shared
//	P bit is the least significant bit of every component of that
//	endpoint. The 4-bit index selects one of 16 interpolated colours.
//
// BC4 - one 8-bit channel:
//
//	  byte  0     endpoint 0
//	  byte  1     endpoint 1
//	  bytes 2-7   16 x 3-bit indices (index 0 in bits 16..18)
//
//	The 8-entry palette is the DXT5 alpha interpolation: when
//	endpoint0 > endpoint1 six values are interpolated over seven steps,
//	otherwise four are interpolated over five steps and the last two
//	entries are 0 and 255.
//
// BC5 - two BC4 blocks (red first, then green). This is the normal map
//	format: R carries X, G carries Y.
//
// The layouts match the Khronos BPTC specification and the DXT5 alpha
// block used by BC4 / BC5. tests_bc.odin decodes the produced blocks
// with an independent decoder and checks the round trip.

package main

import "core:math"

// ============================================================================
// Bit writer
// ============================================================================

// BC_Bit_Writer packs bits into a 128 bit block, least significant bit
// first. The BPTC formats number their bits from the least significant bit
// of the first byte upwards, so a little endian accumulator is the right
// model.
BC_Bit_Writer :: struct {
	lo:  u64,
	hi:  u64,
	bit: u32, // number of bits written so far
}

bc_bit_writer_init :: proc(w: ^BC_Bit_Writer) {
	w^ = BC_Bit_Writer{}
}

// bc_bit_writer_put appends the low `count` bits of `value`.
bc_bit_writer_put :: proc(w: ^BC_Bit_Writer, value: u64, count: u32) {
	if count == 0 do return
	mask: u64 = (u64(1) << u64(count)) - 1
	v := value & mask

	first: u32 = 0
	if w.bit < 64 {
		first = min(count, 64 - w.bit)
	}
	if first > 0 {
		w.lo |= (v & ((u64(1) << u64(first)) - 1)) << u64(w.bit)
	}
	rest := count - first
	if rest > 0 {
		w.hi |= (v >> u64(first)) << u64(w.bit + first - 64)
	}
	w.bit += count
}

// bc_bit_writer_bytes writes the accumulated bits into `out` (little
// endian). `count` is the number of bytes to emit; the writer always
// produces a multiple of 8 bytes worth of bits, so `count` selects how
// many of them are written.
bc_bit_writer_bytes :: proc(w: ^BC_Bit_Writer, out: []u8, count: int) {
	limit := min(count, 16)
	for i in 0..<limit {
		word := w.lo
		if i >= 8 do word = w.hi
		out[i] = u8((word >> u64((i % 8) * 8)) & 0xFF)
	}
}

// ============================================================================
// Shared helpers
// ============================================================================

// bc_clamp_pixel returns the texel coordinate clamped to the valid range.
// A partially covered block (the tail mip levels are smaller than 4x4)
// repeats the edge texel, which keeps the block free of garbage without
// biasing the endpoint fit towards an undefined value.
@(private)
bc_clamp_pixel :: proc(value, limit: int) -> int {
	if value < 0 do return 0
	if value >= limit do return limit - 1
	return value
}

// bc_block_count returns the number of 4x4 blocks needed for a width x
// height image.
@(private)
bc_block_count :: proc(width, height: int) -> int {
	return ((width + 3) / 4) * ((height + 3) / 4)
}

// ============================================================================
// BC7 (mode 6)
// ============================================================================

// BC7_MODE6_PREFIX is the 7 bit mode prefix of BC7 mode 6: six zero bits
// followed by a one. Written least significant bit first it lands in the
// low 7 bits of byte 0.
BC7_MODE6_PREFIX :: u64(0x40)

// BC7_FIXUP_MAX_INDEX is the largest palette index the fix-up texel can
// address. The fix-up index carries one bit less than the other
// indices of the block, so it only reaches the first half of the
// 16 entry palette.
BC7_FIXUP_MAX_INDEX :: 7

// BC7_WEIGHT4 is the 16 entry interpolation table used by the 4 bit index
// of BC7 mode 6. The weights are expressed in 64ths.
BC7_WEIGHT4: [16]u8 = {
	0, 4, 9, 13, 17, 21, 26, 30,
	34, 38, 43, 47, 51, 55, 60, 64,
}

// BC7_Endpoint is one decoded endpoint of a mode 6 block: four 8 bit
// components plus the shared parity bit.
BC7_Endpoint :: struct {
	components: [4]u8, // r, g, b, a
	p:           u8,    // shared parity bit
}

// bc7_quantize_endpoint converts a floating point endpoint into the
// mode 6 representation. The shared parity bit is chosen so the total
// squared error over the four components is minimal.
//
// Returns the 7 bit components (the parity bit is stripped) and the
// parity bit itself.
@(private)
bc7_quantize_endpoint :: proc(e: [4]f32) -> (comp: [4]u8, p: u8) {
	best_err: f32 = 1e30
	best_p: u8 = 0
	best: [4]u8

	for candidate in u8(0)..=1 {
		cur: [4]u8
		err: f32 = 0
		for c in 0..<4 {
			v := e[c]
			// Nearest 7 bit value whose decoded form (value * 2 + p)
			// is closest to v.
			raw := math.floor((v - f32(candidate)) * 0.5 + 0.5)
			raw = math.clamp(raw, 0.0, 127.0)
			decoded := raw * 2.0 + f32(candidate)
			cur[c] = u8(raw)
			d := decoded - v
			err += d * d
		}
		if err < best_err {
			best_err = err
			best_p = candidate
			best = cur
		}
	}
	return best, best_p
}

// bc7_endpoint_value returns the decoded 8 bit component of an endpoint.
// The 7 stored bits are shifted up by one and the shared parity bit
// becomes the least significant bit.
@(private)
bc7_endpoint_value :: proc(e: BC7_Endpoint, c: int) -> f32 {
	return f32(u32(e.components[c]) * 2 + u32(e.p))
}

// bc7_build_palette expands the two quantized endpoints into the 16 entry
// palette the 4 bit index selects from. Integer maths only: this runs once
// per candidate per block and dominates the encode time.
@(private)
bc7_build_palette :: proc(e0, e1: BC7_Endpoint) -> [16][4]u8 {
	palette: [16][4]u8
	a: [4]i32
	b: [4]i32
	for c in 0..<4 {
		a[c] = i32(e0.components[c]) * 2 + i32(e0.p)
		b[c] = i32(e1.components[c]) * 2 + i32(e1.p)
	}
	for i in 0..<16 {
		w := i32(BC7_WEIGHT4[i])
		for c in 0..<4 {
			v := (a[c] * (64 - w) + b[c] * w + 32) >> 6
			palette[i][c] = u8(clamp(v, 0, 255))
		}
	}
	return palette
}

// BC7_SSE_MAX is larger than any real block error; it seeds the search.
BC7_SSE_MAX :: i32(1) << 30

// bc7_select_index returns the palette index that reproduces `texel` with
// the smallest squared error, and the error itself. `max_index` bounds
// the search; the fix-up texel of a BC7 block carries one bit less than
// the others and therefore only reaches the first half of the palette.
//
// The palette is monotonic between the two endpoints, so the scan starts
// at the projected position and only checks a small window around it.
@(private)
bc7_select_index :: proc(palette: ^[16][4]u8, texel: [4]u8, hint: int, max_index: int) -> (index: u8, err: i32) {
	best_err := BC7_SSE_MAX
	best: u8 = 0
	low := clamp(hint - 2, 0, max_index)
	high := clamp(hint + 2, 0, max_index)
	for i in low..=high {
		d0 := i32(palette[i][0]) - i32(texel[0])
		d1 := i32(palette[i][1]) - i32(texel[1])
		d2 := i32(palette[i][2]) - i32(texel[2])
		d3 := i32(palette[i][3]) - i32(texel[3])
		e := d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3
		if e < best_err {
			best_err = e
			best = u8(i)
		}
	}
	return best, best_err
}

// bc7_index_hint projects `texel` onto the line between the two decoded
// endpoints and returns the nearest palette index. The palette is a
// uniform ramp along that line, so the projection lands within a couple of
// entries of the optimum.
@(private)
bc7_index_hint :: proc(e0, e1: BC7_Endpoint, texel: [4]u8) -> int {
	dir: [4]i32
	rel: [4]i32
	dot: i32 = 0
	norm: i32 = 0
	for c in 0..<4 {
		a := i32(e0.components[c]) * 2 + i32(e0.p)
		b := i32(e1.components[c]) * 2 + i32(e1.p)
		dir[c] = b - a
		rel[c] = i32(texel[c]) - a
		dot += dir[c] * rel[c]
		norm += dir[c] * dir[c]
	}
	if norm == 0 do return 0
	t := (f32(dot) / f32(norm)) * 15.0
	index := int(t + 0.5)
	return clamp(index, 0, 15)
}

// bc7_encode_block encodes one 4x4 block of RGBA8 texels into a 16 byte
// BC7 mode 6 block.
//
// `rgba` holds the full image; `x0` / `y0` are the block's top left texel.
@(private)
bc7_encode_block :: proc(rgba: []u8, width, height, x0, y0: int, out: []u8) {
	// -- gather the 16 texels (edge clamped) --
	texels: [16][4]u8
	min_c: [4]f32 = {255, 255, 255, 255}
	max_c: [4]f32 = {0, 0, 0, 0}
	sum_c: [4]f32 = {0, 0, 0, 0}

	for py in 0..<4 {
		for px in 0..<4 {
			sx := bc_clamp_pixel(x0 + px, width)
			sy := bc_clamp_pixel(y0 + py, height)
			off := (sy * width + sx) * 4
			t: [4]u8
			for c in 0..<4 {
				t[c] = rgba[off + c]
				v := f32(t[c])
				sum_c[c] += v
				if v < min_c[c] do min_c[c] = v
				if v > max_c[c] do max_c[c] = v
			}
			texels[py * 4 + px] = t
		}
	}
	mean_c: [4]f32
	for c in 0..<4 {
		mean_c[c] = sum_c[c] / 16.0
	}

	// -- candidate endpoint pairs --
	//
	// The bounding box is the classic starting point but it over
	// estimates the range when the block contains a few outliers. Pulling
	// the endpoints towards the mean in a few steps covers both cases.
	best_err: i32 = BC7_SSE_MAX
	best_e0: BC7_Endpoint
	best_e1: BC7_Endpoint
	best_indices: [16]u8

	for step in 0..<3 {
		t := f32(step) / 2.0
		raw0: [4]f32
		raw1: [4]f32
		for c in 0..<4 {
			raw0[c] = min_c[c] + t * (mean_c[c] - min_c[c])
			raw1[c] = max_c[c] + t * (max_c[c] - mean_c[c])
		}
		comp0, p0 := bc7_quantize_endpoint(raw0)
		comp1, p1 := bc7_quantize_endpoint(raw1)
		e0 := BC7_Endpoint{components = comp0, p = p0}
		e1 := BC7_Endpoint{components = comp1, p = p1}
		palette := bc7_build_palette(e0, e1)

		indices: [16]u8
		err: i32 = 0
		for i in 0..<16 {
			limit := 15
			if i == 0 do limit = BC7_FIXUP_MAX_INDEX
			hint := bc7_index_hint(e0, e1, texels[i])
			index, texel_err := bc7_select_index(&palette, texels[i], hint, limit)
			indices[i] = index
			err += texel_err
		}

		// The fix-up texel only reaches the first half of the palette.
		// Swapping the endpoints mirrors the ramp, which brings the
		// fix-up index back into range without losing any colour.
		if indices[0] > BC7_FIXUP_MAX_INDEX {
			swapped := bc7_build_palette(e1, e0)
			err = 0
			for i in 0..<16 {
				limit := 15
				if i == 0 do limit = BC7_FIXUP_MAX_INDEX
				hint := bc7_index_hint(e1, e0, texels[i])
				index, texel_err := bc7_select_index(&swapped, texels[i], hint, limit)
				indices[i] = index
				err += texel_err
			}
			e0, e1 = e1, e0
		}

		if err < best_err {
			best_err = err
			best_e0 = e0
			best_e1 = e1
			best_indices = indices
		}
	}

	// -- serialise --
	w: BC_Bit_Writer
	bc_bit_writer_init(&w)
	bc_bit_writer_put(&w, BC7_MODE6_PREFIX, 7)
	for c in 0..<4 {
		bc_bit_writer_put(&w, u64(best_e0.components[c]), 7)
		bc_bit_writer_put(&w, u64(best_e1.components[c]), 7)
	}
	bc_bit_writer_put(&w, u64(best_e0.p), 1)
	bc_bit_writer_put(&w, u64(best_e1.p), 1)
	// The fix-up texel (0, 0) carries a 3 bit index, the rest 4 bits.
	for i in 0..<16 {
		if i == 0 {
			bc_bit_writer_put(&w, u64(best_indices[i]), 3)
		} else {
			bc_bit_writer_put(&w, u64(best_indices[i]), 4)
		}
	}
	bc_bit_writer_bytes(&w, out, 16)
}

// bc7_encode_blocks encodes a whole RGBA8 image into BC7 mode 6 blocks
// and appends them to `dst`.
bc7_encode_blocks :: proc(
	rgba: []u8,
	width, height: int,
	dst: ^[dynamic]u8,
	allocator := context.allocator,
) {
	if width <= 0 || height <= 0 do return
	wb := (width + 3) / 4
	hb := (height + 3) / 4
	block_count := wb * hb
	block_offset := len(dst^)
	resize(dst, block_offset + block_count * 16)

	block_index := 0
	for by in 0..<hb {
		for bx in 0..<wb {
			bc7_encode_block(
				rgba, width, height, bx * 4, by * 4,
				dst^[block_offset + block_index * 16:],
			)
			block_index += 1
		}
	}
}

// ============================================================================
// BC4 / BC5
// ============================================================================

// bc4_palette builds the 8 entry BC4 palette for the given endpoints.
@(private)
bc4_palette :: proc(a0, a1: u8) -> [8]u8 {
	palette: [8]u8
	palette[0] = a0
	palette[1] = a1
	x0 := u32(a0)
	x1 := u32(a1)
	if a0 > a1 {
		palette[2] = u8((6 * x0 + x1) / 7)
		palette[3] = u8((5 * x0 + 2 * x1) / 7)
		palette[4] = u8((4 * x0 + 3 * x1) / 7)
		palette[5] = u8((3 * x0 + 4 * x1) / 7)
		palette[6] = u8((2 * x0 + 5 * x1) / 7)
		palette[7] = u8((x0 + 6 * x1) / 7)
	} else {
		palette[2] = u8((4 * x0 + x1) / 5)
		palette[3] = u8((3 * x0 + 2 * x1) / 5)
		palette[4] = u8((2 * x0 + 3 * x1) / 5)
		palette[5] = u8((x0 + 4 * x1) / 5)
		palette[6] = 0
		palette[7] = 255
	}
	return palette
}

// bc4_encode_block encodes one 4x4 block of a single channel into an
// 8 byte BC4 block.
@(private)
bc4_encode_block :: proc(channel: []u8, width, height, x0, y0: int, out: []u8) {
	low: u8 = 255
	high: u8 = 0
	for py in 0..<4 {
		for px in 0..<4 {
			sx := bc_clamp_pixel(x0 + px, width)
			sy := bc_clamp_pixel(y0 + py, height)
			v := channel[sy * width + sx]
			if v < low do low = v
			if v > high do high = v
		}
	}

	palette := bc4_palette(high, low)

	w: BC_Bit_Writer
	bc_bit_writer_init(&w)
	bc_bit_writer_put(&w, u64(high), 8)
	bc_bit_writer_put(&w, u64(low), 8)

	for py in 0..<4 {
		for px in 0..<4 {
			sx := bc_clamp_pixel(x0 + px, width)
			sy := bc_clamp_pixel(y0 + py, height)
			v := channel[sy * width + sx]
			best: u8 = 0
			best_dist: i32 = 1 << 30
			for i in 0..<8 {
				d := i32(palette[i]) - i32(v)
				if d < 0 do d = -d
				if d < best_dist {
					best_dist = d
					best = u8(i)
				}
			}
			bc_bit_writer_put(&w, u64(best), 3)
		}
	}
	bc_bit_writer_bytes(&w, out, 8)
}

// bc4_encode_blocks encodes a single channel image into BC4 blocks and
// appends them to `dst`.
bc4_encode_blocks :: proc(
	channel: []u8,
	width, height: int,
	dst: ^[dynamic]u8,
	allocator := context.allocator,
) {
	if width <= 0 || height <= 0 do return
	wb := (width + 3) / 4
	hb := (height + 3) / 4
	block_count := wb * hb
	block_offset := len(dst^)
	resize(dst, block_offset + block_count * 8)

	block_index := 0
	for by in 0..<hb {
		for bx in 0..<wb {
			bc4_encode_block(
				channel, width, height, bx * 4, by * 4,
				dst^[block_offset + block_index * 8:],
			)
			block_index += 1
		}
	}
}

// bc5_encode_blocks encodes a two channel image (red then green) into BC5
// blocks and appends them to `dst`.
bc5_encode_blocks :: proc(
	channel_r, channel_g: []u8,
	width, height: int,
	dst: ^[dynamic]u8,
	allocator := context.allocator,
) {
	bc4_encode_blocks(channel_r, width, height, dst, allocator)
	bc4_encode_blocks(channel_g, width, height, dst, allocator)
}

// ============================================================================
// BC1 (DXT1)
// ============================================================================
//
// 8-byte block: a 5:6:5 endpoint pair followed by 16 two-bit indices. The
// encoder writes the brighter endpoint first so the block decodes in the
// opaque four-colour mode (c0 > c1); alpha is dropped because opaque colour,
// ORM and emissive maps are the intended slots. Callers keep BC7 for textures
// that need smooth alpha.

@(private)
bc1_pack565 :: proc(r, g, b: u8) -> u16 {
	return u16(r >> 3) << 11 | u16(g >> 2) << 5 | u16(b >> 3)
}

@(private)
bc1_expand565 :: proc(c: u16) -> [3]i32 {
	return {
		i32(((c >> 11) & 0x1F) * 255 / 31),
		i32(((c >> 5) & 0x3F) * 255 / 63),
		i32((c & 0x1F) * 255 / 31),
	}
}

// bc1_build_palette mirrors the hardware decode exactly (four-colour mode).
@(private)
bc1_build_palette :: proc(c0, c1: u16) -> [4][3]i32 {
	a := bc1_expand565(c0)
	b := bc1_expand565(c1)
	p: [4][3]i32
	p[0] = a
	p[1] = b
	for c in 0 ..< 3 {
		p[2][c] = (2 * a[c] + b[c]) / 3
		p[3][c] = (a[c] + 2 * b[c]) / 3
	}
	return p
}

@(private)
bc1_encode_block :: proc(rgba: []u8, width, height, x0, y0: int, out: []u8) {
	texels: [16][3]u8
	lo: [3]u8 = {255, 255, 255}
	hi: [3]u8 = {0, 0, 0}
	for py in 0 ..< 4 {
		for px in 0 ..< 4 {
			sx := bc_clamp_pixel(x0 + px, width)
			sy := bc_clamp_pixel(y0 + py, height)
			off := (sy * width + sx) * 4
			t: [3]u8
			for c in 0 ..< 3 {
				t[c] = rgba[off + c]
				if t[c] < lo[c] do lo[c] = t[c]
				if t[c] > hi[c] do hi[c] = t[c]
			}
			texels[py * 4 + px] = t
		}
	}

	c_lo := bc1_pack565(lo[0], lo[1], lo[2])
	c_hi := bc1_pack565(hi[0], hi[1], hi[2])
	// Brighter endpoint first keeps the block in four-colour opaque mode.
	c0, c1 := c_hi, c_lo
	if c0 < c1 {
		c0, c1 = c1, c0
	}

	palette := bc1_build_palette(c0, c1)
	bits: u32
	for i in 0 ..< 16 {
		t := texels[i]
		best: u32
		best_err: i32 = 1 << 30
		for p in 0 ..< 4 {
			d0 := palette[p][0] - i32(t[0])
			d1 := palette[p][1] - i32(t[1])
			d2 := palette[p][2] - i32(t[2])
			e := d0 * d0 + d1 * d1 + d2 * d2
			if e < best_err {
				best_err = e
				best = u32(p)
			}
		}
		bits |= best << uint(i * 2)
	}

	w: BC_Bit_Writer
	bc_bit_writer_init(&w)
	bc_bit_writer_put(&w, u64(c0), 16)
	bc_bit_writer_put(&w, u64(c1), 16)
	bc_bit_writer_put(&w, u64(bits), 32)
	bc_bit_writer_bytes(&w, out, 8)
}

// bc1_encode_blocks encodes an RGBA8 image into BC1 blocks (alpha dropped) and
// appends them to `dst`.
bc1_encode_blocks :: proc(
	rgba: []u8,
	width, height: int,
	dst: ^[dynamic]u8,
	allocator := context.allocator,
) {
	if width <= 0 || height <= 0 do return
	wb := (width + 3) / 4
	hb := (height + 3) / 4
	block_count := wb * hb
	block_offset := len(dst^)
	resize(dst, block_offset + block_count * 8)

	block_index := 0
	for by in 0 ..< hb {
		for bx in 0 ..< wb {
			bc1_encode_block(
				rgba, width, height, bx * 4, by * 4,
				dst^[block_offset + block_index * 8:],
			)
			block_index += 1
		}
	}
}
