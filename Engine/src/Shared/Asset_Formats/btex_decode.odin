// Engine/src/Shared/Asset_Formats/btex_decode.odin
//
// Runtime .btex decoding for tools that need pixels, such as the editor's
// texture thumbnails. It handles the formats the texture baker writes: RGBA8,
// BC5 (normal maps) and BC7 mode 6 (colour and ORM). Anything else is refused
// rather than guessed at.

package asset_formats

// BTEX_THUMBNAIL_MAX is the default longest side of a decoded preview.
BTEX_THUMBNAIL_MAX :: 128

// btex_decode_mip_rgba8 decodes one mip level into tightly packed RGBA8. The
// caller owns `pixels`.
btex_decode_mip_rgba8 :: proc(
	view: ^Btex_View,
	level: int,
	allocator := context.allocator,
) -> (pixels: []u8, ok: bool) {
	if view == nil || level < 0 || level >= len(view.mips) {return nil, false}
	entry := view.mips[level]
	w, h := int(entry.width), int(entry.height)
	if w <= 0 || h <= 0 {return nil, false}
	start := int(entry.offset)
	end := start + int(entry.size)
	if start < 0 || end > len(view.mip_chain) {return nil, false}
	data := view.mip_chain[start:end]

	pixels = make([]u8, w * h * 4, allocator)
	switch view.header.format {
	case BTEX_FORMAT_RGBA8:
		if len(data) < w * h * 4 {
			delete(pixels, allocator)
			return nil, false
		}
		copy(pixels, data[:w * h * 4])
		return pixels, true
	case BTEX_FORMAT_BC5:
		if !btex_decode_bc5(data, pixels, w, h) {
			delete(pixels, allocator)
			return nil, false
		}
		return pixels, true
	case BTEX_FORMAT_BC1:
		if !btex_decode_bc1(data, pixels, w, h) {
			delete(pixels, allocator)
			return nil, false
		}
		return pixels, true
	case BTEX_FORMAT_BC7:
		if !btex_decode_bc7(data, pixels, w, h) {
			delete(pixels, allocator)
			return nil, false
		}
		return pixels, true
	}
	delete(pixels, allocator)
	return nil, false
}

// btex_decode_thumbnail decodes the smallest mip that still fits in `max_dim`,
// because a preview never needs the full resolution. When the file has no such
// mip the level 0 image is box-filtered down to the limit.
btex_decode_thumbnail :: proc(
	view: ^Btex_View,
	max_dim := BTEX_THUMBNAIL_MAX,
	allocator := context.allocator,
) -> (pixels: []u8, width, height: int, ok: bool) {
	if view == nil || len(view.mips) == 0 {return nil, 0, 0, false}
	limit := max(max_dim, 1)

	level := 0
	for entry, i in view.mips {
		if max(int(entry.width), int(entry.height)) <= limit {
			level = i
			break
		}
	}
	pixels, ok = btex_decode_mip_rgba8(view, level, allocator)
	if !ok {return nil, 0, 0, false}
	entry := view.mips[level]
	width, height = int(entry.width), int(entry.height)
	if max(width, height) > limit {
		small, sw, sh := btex_downsample_rgba8(pixels, width, height, limit, allocator)
		delete(pixels, allocator)
		pixels, width, height = small, sw, sh
	}
	return pixels, width, height, true
}

// btex_decode_bc1 decodes BC1 (DXT1): one 5:6:5 endpoint pair and 16 two-bit
// indices per 4x4 block. The 8-byte block always uses 4-colour mode when c0 >
// c1; otherwise the last index is transparent, matching the hardware decoder.
@(private)
btex_decode_bc1 :: proc(data, out: []u8, w, h: int) -> bool {
	blocks_w := (w + 3) / 4
	blocks_h := (h + 3) / 4
	if len(data) < blocks_w * blocks_h * 8 {return false}
	for by in 0 ..< blocks_h {
		for bx in 0 ..< blocks_w {
			base := (by * blocks_w + bx) * 8
			c0 := u16(data[base]) | u16(data[base + 1]) << 8
			c1 := u16(data[base + 2]) | u16(data[base + 3]) << 8
			bits := u32(data[base + 4]) | u32(data[base + 5]) << 8 | u32(data[base + 6]) << 16 | u32(data[base + 7]) << 24

			p: [4][4]u8
			p[0] = btex_bc1_colour(c0)
			p[1] = btex_bc1_colour(c1)
			if c0 > c1 {
				a := [4]i32{i32(p[0][0]), i32(p[0][1]), i32(p[0][2]), 255}
				b := [4]i32{i32(p[1][0]), i32(p[1][1]), i32(p[1][2]), 255}
				for c in 0 ..< 4 {
					p[2][c] = u8((2 * a[c] + b[c]) / 3)
					p[3][c] = u8((a[c] + 2 * b[c]) / 3)
				}
				p[2][3] = 255
				p[3][3] = 255
			} else {
				a := [4]i32{i32(p[0][0]), i32(p[0][1]), i32(p[0][2]), 255}
				b := [4]i32{i32(p[1][0]), i32(p[1][1]), i32(p[1][2]), 255}
				for c in 0 ..< 4 {
					p[2][c] = u8((a[c] + b[c]) / 2)
				}
				p[2][3] = 255
				p[3] = {0, 0, 0, 0}
			}

			for i in 0 ..< 16 {
				x := bx * 4 + i % 4
				y := by * 4 + i / 4
				if x >= w || y >= h {continue}
				index := (bits >> uint(i * 2)) & 3
				colour := p[index]
				at := (y * w + x) * 4
				out[at + 0] = colour[0]
				out[at + 1] = colour[1]
				out[at + 2] = colour[2]
				out[at + 3] = colour[3]
			}
		}
	}
	return true
}

@(private)
btex_bc1_colour :: proc(c: u16) -> [4]u8 {
	return {
		u8(((c >> 11) & 0x1F) * 255 / 31),
		u8(((c >> 5) & 0x3F) * 255 / 63),
		u8((c & 0x1F) * 255 / 31),
		255,
	}
}

// btex_decode_bc5 decodes BC5: two BC4 blocks, red then green. The normal is
// stored as X in red and Y in green, so blue is left at zero.
@(private)
btex_decode_bc5 :: proc(data, out: []u8, w, h: int) -> bool {
	blocks_w := (w + 3) / 4
	blocks_h := (h + 3) / 4
	if len(data) < blocks_w * blocks_h * 16 {return false}
	for by in 0 ..< blocks_h {
		for bx in 0 ..< blocks_w {
			base := (by * blocks_w + bx) * 16
			for channel in 0 ..< 2 {
				block := data[base + channel * 8:][:8]
				palette := btex_bc4_palette(block)
				bits: u64
				for b in 0 ..< 6 {
					bits |= u64(block[2 + b]) << uint(b * 8)
				}
				for i in 0 ..< 16 {
					x := bx * 4 + i % 4
					y := by * 4 + i / 4
					if x >= w || y >= h {continue}
					index := (bits >> uint(i * 3)) & 7
					at := (y * w + x) * 4
					if channel == 0 {
						out[at + 0] = palette[index]
						out[at + 2] = 0
						out[at + 3] = 255
					} else {
						out[at + 1] = palette[index]
					}
				}
			}
		}
	}
	return true
}

// btex_bc4_palette expands the two endpoints of a BC4 block into its 8 values.
@(private)
btex_bc4_palette :: proc(block: []u8) -> [8]u8 {
	a0 := u32(block[0])
	a1 := u32(block[1])
	palette: [8]u8
	palette[0] = u8(a0)
	palette[1] = u8(a1)
	if a0 > a1 {
		for i in 1 ..< 7 {
			palette[i + 1] = u8(((7 - u32(i)) * a0 + u32(i) * a1) / 7)
		}
	} else {
		for i in 1 ..< 5 {
			palette[i + 1] = u8(((5 - u32(i)) * a0 + u32(i) * a1) / 5)
		}
		palette[6] = 0
		palette[7] = 255
	}
	return palette
}

// btex_bc7_weight4 is the interpolation table of the 4 bit BC7 mode 6 index.
@(private)
btex_bc7_weight4 := [16]u8{
	0, 4, 9, 13, 17, 21, 26, 30,
	34, 38, 43, 47, 51, 55, 60, 64,
}

@(private)
btex_decode_bc7 :: proc(data, out: []u8, w, h: int) -> bool {
	blocks_w := (w + 3) / 4
	blocks_h := (h + 3) / 4
	if len(data) < blocks_w * blocks_h * 16 {return false}
	for by in 0 ..< blocks_h {
		for bx in 0 ..< blocks_w {
			base := (by * blocks_w + bx) * 16
			if !btex_decode_bc7_mode6(data[base:][:16], out, w, h, bx * 4, by * 4) {
				return false
			}
		}
	}
	return true
}

// btex_decode_bc7_mode6 decodes one 4x4 BC7 block. The baker writes mode 6
// only: 7.7.7.7.1 endpoints in a single subset and 4 bit palette indices with
// a 3 bit fix-up index for texel 0.
@(private)
btex_decode_bc7_mode6 :: proc(block, out: []u8, w, h, x0, y0: int) -> bool {
	lo, hi: u64
	for i in 0 ..< 8 {
		lo |= u64(block[i]) << uint(i * 8)
		hi |= u64(block[8 + i]) << uint(i * 8)
	}
	bits := u128(lo) | (u128(hi) << 64)

	mode := 0
	for mode < 8 {
		if (bits >> uint(mode)) & 1 == 1 {break}
		mode += 1
	}
	if mode != 6 {return false}

	endpoints: [8]u8
	for i in 0 ..< 8 {
		endpoints[i] = u8((bits >> uint(7 + i * 7)) & 0x7F)
	}
	p0 := i64((bits >> 63) & 1)
	p1 := i64((bits >> 64) & 1)

	palette: [16][4]u8
	for i in 0 ..< 16 {
		weight := i64(btex_bc7_weight4[i])
		for channel in 0 ..< 4 {
			a := i64(endpoints[channel * 2]) * 2 + p0
			b := i64(endpoints[channel * 2 + 1]) * 2 + p1
			value := (a * (64 - weight) + b * weight + 32) >> 6
			palette[i][channel] = u8(clamp(value, 0, 255))
		}
	}

	for i in 0 ..< 16 {
		index: u128
		if i == 0 {
			index = (bits >> 65) & 7
		} else {
			index = (bits >> uint(68 + (i - 1) * 4)) & 0xF
		}
		x := x0 + i % 4
		y := y0 + i / 4
		if x >= w || y >= h {continue}
		colour := palette[int(index)]
		at := (y * w + x) * 4
		out[at + 0] = colour[0]
		out[at + 1] = colour[1]
		out[at + 2] = colour[2]
		out[at + 3] = colour[3]
	}
	return true
}

// btex_downsample_rgba8 box-filters an RGBA8 image so its longest side is at
// most `max_dim`. The caller owns the returned pixels.
@(private)
btex_downsample_rgba8 :: proc(
	src: []u8,
	sw, sh, max_dim: int,
	allocator := context.allocator,
) -> (dst: []u8, width, height: int) {
	if sw <= 0 || sh <= 0 || max_dim <= 0 {return nil, 0, 0}
	scale := f32(max(sw, sh)) / f32(max_dim)
	width = max(int(f32(sw) / scale), 1)
	height = max(int(f32(sh) / scale), 1)
	dst = make([]u8, width * height * 4, allocator)

	for y in 0 ..< height {
		y0 := y * sh / height
		y1 := max((y + 1) * sh / height, y0 + 1)
		for x in 0 ..< width {
			x0 := x * sw / width
			x1 := max((x + 1) * sw / width, x0 + 1)
			sum: [4]i32
			count: i32
			for sy in y0 ..< y1 {
				for sx in x0 ..< x1 {
					at := (sy * sw + sx) * 4
					if at + 3 >= len(src) {continue}
					for channel in 0 ..< 4 {
						sum[channel] += i32(src[at + channel])
					}
					count += 1
				}
			}
			if count == 0 {count = 1}
			at := (y * width + x) * 4
			for channel in 0 ..< 4 {
				dst[at + channel] = u8(sum[channel] / count)
			}
		}
	}
	return dst, width, height
}
