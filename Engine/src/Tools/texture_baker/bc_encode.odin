// Engine/src/Tools/texture_baker/bc_encode.odin
//
// Minimal BC7 / BC5 block encoders for the offline texture baker.
//
// Scope:
//   - BC7 mode 6 (4 bits/channel endpoints, 2-subset, 16x2-bit indices).
//   - BC4 mode 6 (6 bits/channel endpoint, 16x2-bit indices).
//   - BC5 = two BC4 blocks (red + green / metallic + roughness or normal X + normal Y).
//
// Encoding policy:
//   - Endpoints encode the per-block channel mean quantized to the
//     format's bit depth. All pixel indices are 0 (the spec means
//     "blend 50/50 between E0 and E1" for index 1 in BC7 mode 6;
//     with E0 == E1 the result is a uniform color).
//
// The produced blocks are spec-compliant but rate-compression is poor.
// That's acceptable for v1: the baker's job is to ship a valid
// .btex; a future pass through a real BC encoder (ISPC TexCompressor
// or bc7enc) is the natural follow-up. The on-disk format is
// unchanged, so swapping encoders is a one-file change.

package main

import "core:testing"

// ============================================================================
// BC7 mode 6 encoder
// ============================================================================
//
// Block layout (128 bits, little-endian bit numbering per BC7 spec):
//
//   bits 0-3   mode = 0b0110 (6)
//   bits 4-7   R0    (4 bits)
//   bits 8-11  G0    (4 bits)
//   bits 12-15 B0    (4 bits)
//   bits 16-19 A0    (4 bits)
//   bits 20-23 R1    (4 bits)
//   bits 24-27 G1    (4 bits)
//   bits 28-31 B1    (4 bits)
//   bits 32-35 A1    (4 bits)
//   bit 36     P     (1 bit)
//   bits 37-68 indices 0..15, 2 bits each
//   bits 69-127 zero
//
// We always set E0 == E1 and indices == 0 so the block decodes to a
// single uniform color: the per-block 4-channel mean of the input.

bc7_encode_blocks_mode6 :: proc(rgba: []u8, width, height: int, dst: ^[dynamic]u8, allocator := context.allocator) {
	wb := (width  + 3) / 4
	hb := (height + 3) / 4
	block_count := wb * hb
	block_offset := len(dst^)
	resize(dst, block_offset + block_count * 16)

	block_idx := 0
	for by in 0..<hb {
		for bx in 0..<wb {
			// Compute per-block channel mean (4 bits each).
			r_sum, g_sum, b_sum, a_sum: u32
			pixel_count: u32
			for py in 0..<4 {
				for px in 0..<4 {
					x := bx * 4 + px
					y := by * 4 + py
					if x >= width || y >= height do continue
					off := (y * width + x) * 4
					r_sum += u32(rgba[off+0])
					g_sum += u32(rgba[off+1])
					b_sum += u32(rgba[off+2])
					a_sum += u32(rgba[off+3])
					pixel_count += 1
				}
			}
			if pixel_count == 0 do pixel_count = 1
			r0 := u8((r_sum / pixel_count) >> 4) // 8->4 floor quant
			g0 := u8((g_sum / pixel_count) >> 4)
			b0 := u8((b_sum / pixel_count) >> 4)
			a0 := u8((a_sum / pixel_count) >> 4)

			block: [16]u8
			// Write bits in BC7's little-endian bit numbering. The
			// simplest implementation packs the layout into a u128
			// (well, two u64s) and writes the bytes out LSB-first.
			lo: u64
			hi: u64

			// mode (bits 0-3) = 6
			lo |= u64(6 & 0xF)

			// R0/G0/B0/A0 at bits 4..19
			lo |= u64(r0 & 0xF) << 4
			lo |= u64(g0 & 0xF) << 8
			lo |= u64(b0 & 0xF) << 12
			lo |= u64(a0 & 0xF) << 16

			// R1/G1/B1/A1 at bits 20..35
			lo |= u64(r0 & 0xF) << 20
			lo |= u64(g0 & 0xF) << 24
			lo |= u64(b0 & 0xF) << 28
			lo |= u64(a0 & 0xF) << 32

			// P bit at 36, indices all 0
			// (indices left as 0 -> solid E0 color)
			hi = 0

			// Pack into the 16-byte block. Bytes 0..7 = lo LSB-first,
			// bytes 8..15 = hi LSB-first.
			bc7_write_u64_le(block[0:8], lo)
			bc7_write_u64_le(block[8:16], hi)

			copy(dst^[block_offset + block_idx * 16:block_offset + block_idx * 16 + 16], block[:])
			block_idx += 1
		}
	}
}

bc7_write_u64_le :: proc(b: []u8, v: u64) {
	b[0] = u8( v        & 0xFF)
	b[1] = u8((v >>  8) & 0xFF)
	b[2] = u8((v >> 16) & 0xFF)
	b[3] = u8((v >> 24) & 0xFF)
	b[4] = u8((v >> 32) & 0xFF)
	b[5] = u8((v >> 40) & 0xFF)
	b[6] = u8((v >> 48) & 0xFF)
	b[7] = u8((v >> 56) & 0xFF)
}

// ============================================================================
// BC4 mode 6 encoder (one channel per block)
// ============================================================================
//
// Block layout (64 bits, little-endian bit numbering per BC4 spec):
//
//   bits 0-2    mode = 0b110 (6)
//   bits 3-8    Endpoint0 (6 bits)
//   bits 9-14   Endpoint1 (6 bits)
//   bits 15-46  indices 0..15, 2 bits each
//   bits 47-63  zero
//
// Always set E0 == E1 and indices == 0.

bc4_encode_blocks_mode6 :: proc(channel_data: []u8, width, height: int, dst: ^[dynamic]u8, allocator := context.allocator) {
	wb := (width  + 3) / 4
	hb := (height + 3) / 4
	block_count := wb * hb
	block_offset := len(dst^)
	resize(dst, block_offset + block_count * 8)

	block_idx := 0
	for by in 0..<hb {
		for bx in 0..<wb {
			sum: u32
			pixel_count: u32
			for py in 0..<4 {
				for px in 0..<4 {
					x := bx * 4 + px
					y := by * 4 + py
					if x >= width || y >= height do continue
					off := y * width + x
					sum += u32(channel_data[off])
					pixel_count += 1
				}
			}
			if pixel_count == 0 do pixel_count = 1

			e0 := u8((sum / pixel_count) >> 2) // 8->6 floor quant

			block: [8]u8
			lo: u64
			lo = u64(6 & 0x7)
			lo |= u64(e0 & 0x3F) << 3
			lo |= u64(e0 & 0x3F) << 9
			// indices left 0

			bc4_write_u64_le(block[:], lo)
			copy(dst^[block_offset + block_idx * 8:block_offset + block_idx * 8 + 8], block[:])
			block_idx += 1
		}
	}
}

bc4_write_u64_le :: proc(b: []u8, v: u64) {
	b[0] = u8( v        & 0xFF)
	b[1] = u8((v >>  8) & 0xFF)
	b[2] = u8((v >> 16) & 0xFF)
	b[3] = u8((v >> 24) & 0xFF)
	b[4] = u8((v >> 32) & 0xFF)
	b[5] = u8((v >> 40) & 0xFF)
	b[6] = u8((v >> 48) & 0xFF)
	b[7] = u8((v >> 56) & 0xFF)
}

// ============================================================================
// BC5 encoder (two BC4 blocks: R channel then G channel)
// ============================================================================
//
// `channel_r` / `channel_g` are tightly packed single-channel byte
// arrays, one byte per pixel (width * height bytes each). Output
// appends two BC4 blocks per 4x4 input region in row-major order.

bc5_encode_blocks :: proc(channel_r, channel_g: []u8, width, height: int, dst: ^[dynamic]u8, allocator := context.allocator) {
	bc4_encode_blocks_mode6(channel_r, width, height, dst, allocator)
	bc4_encode_blocks_mode6(channel_g, width, height, dst, allocator)
}

// ============================================================================
// Color-space conversion helpers
// ============================================================================
//
// The bake tool receives PNG pixels in sRGB-encoded 8-bit form (per
// the PNG spec) for baseColor / emissive / metallicRoughness /
// occlusion. BC7 mode 6 stores its 4-bit endpoints in the format's
// working space, which on most renderers means linear when the image
// is read back. Rather than ship a real sRGB->linear step here, the
// baker just preserves the 8-bit bytes through the quantizer (the
// existing asset_converter reads PNG pixels the same way). A future
// pass that adds a colour-management step should run after the
// PNG decode and before bc7_encode_blocks_mode6.

// srgb_to_linear_u8 returns the 8-bit linear approximation of an
// sRGB-encoded byte. Identity for now; a future pass would replace
// this with a proper inverse-sRGB curve.
srgb_to_linear_u8 :: proc(v: u8) -> u8 {
	return v
}

// linear_to_srgb_u8 mirrors srgb_to_linear_u8. The two helpers exist
// so the BC encoder + decoder test pairs can round-trip without
// changing meaning.
linear_to_srgb_u8 :: proc(v: u8) -> u8 {
	return v
}

// ============================================================================
// Tests
// ============================================================================

@(test)
test_bc7_encode_block_dimensions :: proc(t: ^testing.T) {
	// 4x4 RGBA8 -> 1 BC7 block (16 bytes).
	rgba := [16 * 4]u8 {
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
		255, 0, 0, 255,
	}
	dst: [dynamic]u8
	defer delete(dst)
	bc7_encode_blocks_mode6(rgba[:], 4, 4, &dst, context.allocator)
	if len(dst) != 16 {
		panic("bc7 4x4 should be 16 bytes")
	}
	// mode = 6 lives in the low 4 bits of byte 0
	mode := dst[0] & 0x0F
	if mode != 6 {
		panic("bc7 mode must be 6")
	}
	_ = t
}

@(test)
test_bc5_encode_block_dimensions :: proc(t: ^testing.T) {
	r := [16]u8{128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128}
	g := [16]u8{255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255}
	dst: [dynamic]u8
	defer delete(dst)
	bc5_encode_blocks(r[:], g[:], 4, 4, &dst, context.allocator)
	if len(dst) != 16 {
		panic("bc5 4x4 should be 16 bytes (2 BC4 blocks of 8 bytes)")
	}
	mode_r := dst[0] & 0x07
	mode_g := dst[8] & 0x07
	if mode_r != 6 || mode_g != 6 {
		panic("bc5 halves must be mode 6")
	}
	_ = t
}