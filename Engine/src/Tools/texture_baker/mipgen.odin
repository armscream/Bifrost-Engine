// Engine/src/Tools/texture_baker/mipgen.odin
//
// Box-filter mip-chain generator for RGBA8 images.

package main

import "core:fmt"
import "core:testing"

//
// Scope:
//   - RGBA8 only. BC7 / BC5 mip generation is left to a future pass
//     that decodes the BC blocks before downsampling (the BC encoder
//     works on raw 8-bit pixel data anyway).
//
// Policy:
//   - Standard 2x2 box filter; final-row / final-column fall back to
//     the available source pixels so non-power-of-two dimensions
//     still produce a coherent mip chain.
//   - Stop when both dimensions reach 1x1.

// mip_count_for returns the number of mip levels a width x height
// chain will contain, including the 0-th (full-resolution) level.
mip_count_for :: proc(width, height: u32) -> u32 {
	if width == 0 || height == 0 do return 0
	count: u32 = 1
	w, h := width, height
	for w > 1 || h > 1 {
		w = max(w / 2, 1)
		h = max(h / 2, 1)
		count += 1
	}
	return count
}

// mip_dimensions computes the (width, height) of the `level`-th mip.
mip_dimensions :: proc(width, height, level: u32) -> (u32, u32) {
	w, h := width, height
	for _ in 0..<level {
		w = max(w / 2, 1)
		h = max(h / 2, 1)
	}
	return w, h
}

// mip_chain_rgba8 produces every mip level of `rgba` (RGBA8, tightly
// packed) and appends each level to `dst` in mip order. Returns the
// total bytes appended. The caller passes the mip_count it wants
// generated; the first level must equal `rgba`'s dimensions.
mip_chain_rgba8 :: proc(rgba: []u8, width, height: u32, mip_count: u32, dst: ^[dynamic]u8, allocator := context.allocator) -> int {
	if mip_count == 0 do return 0

	// Level 0: copy the input.
	level_bytes := int(width) * int(height) * 4
	start := len(dst^)
	append_elems(dst, ..rgba[:level_bytes])
	if mip_count == 1 do return level_bytes

	prev_w, prev_h := int(width), int(height)
	prev_offset := 0

	for level in 1..<mip_count {
		cur_w := max(prev_w / 2, 1)
		cur_h := max(prev_h / 2, 1)

		cur_offset := len(dst^)
		resize(dst, cur_offset + cur_w * cur_h * 4)

		for y in 0..<cur_h {
			for x in 0..<cur_w {
				src_x := x * 2
				src_y := y * 2
				src_x1 := min(src_x + 1, prev_w - 1)
				src_y1 := min(src_y + 1, prev_h - 1)

				p00 := prev_offset + (src_y  * prev_w + src_x ) * 4
				p01 := prev_offset + (src_y  * prev_w + src_x1) * 4
				p10 := prev_offset + (src_y1 * prev_w + src_x ) * 4
				p11 := prev_offset + (src_y1 * prev_w + src_x1) * 4

				for c in 0..<4 {
					v := (u16(dst^[p00 + c]) + u16(dst^[p01 + c]) +
					      u16(dst^[p10 + c]) + u16(dst^[p11 + c]) + 2) / 4
					dst^[cur_offset + (y * cur_w + x) * 4 + c] = u8(v)
				}
			}
		}

		prev_w, prev_h = cur_w, cur_h
		prev_offset = cur_offset
	}

	return len(dst^) - start
}

// split_rgba_into_channels flattens RGBA8 into two single-channel
// byte arrays (one byte per pixel) for BC5 encoding. The R/G channels
// are returned; B/A are discarded. This is what the BC5 normal-map
// path uses (R = X, G = Y) and what the ORM or metallic-roughness
// paths would use if a baker ever ships them as BC5.
split_rgba_into_channels :: proc(rgba: []u8, width, height: u32, allocator := context.allocator) -> (r, g: [dynamic]u8) {
	pixel_count := int(width) * int(height)
	r = make([dynamic]u8, pixel_count, allocator)
	g = make([dynamic]u8, pixel_count, allocator)
	for i in 0..<pixel_count {
		r[i] = rgba[i * 4 + 0]
		g[i] = rgba[i * 4 + 1]
	}
	return
}

// ============================================================================
// Tests
// ============================================================================

@(test)
test_mip_count_for :: proc(t: ^testing.T) {
	if mip_count_for(1, 1) != 1        do panic("1x1 should produce 1 mip")
	if mip_count_for(2, 2) != 2        do panic("2x2 should produce 2 mips")
	if mip_count_for(4, 4) != 3        do panic("4x4 should produce 3 mips")
	if mip_count_for(17, 11) != 5      do panic("17x11 should produce 5 mips (17->8->4->2->1)")
	if mip_count_for(0, 4) != 0        do panic("0-dim should produce 0 mips")
	_ = t
}

@(test)
test_mip_dimensions :: proc(t: ^testing.T) {
	w, h := mip_dimensions(17, 11, 0)
	if w != 17 || h != 11 do panic("mip 0 should equal source")
	w, h = mip_dimensions(17, 11, 1)
	if w !=  8 || h !=  5 do panic("mip 1 should be 8x5")
	w, h = mip_dimensions(17, 11, 2)
	if w !=  4 || h !=  2 do panic("mip 2 should be 4x2")
	w, h = mip_dimensions(17, 11, 3)
	if w !=  2 || h !=  1 do panic("mip 3 should be 2x1")
	w, h = mip_dimensions(17, 11, 4)
	if w !=  1 || h !=  1 do panic("mip 4 should be 1x1")
	_ = t
}

@(test)
test_mip_chain_rgba8 :: proc(t: ^testing.T) {
	// 4x4 solid color -> 3 mips (4x4, 2x2, 1x1), all the same color.
	pixels := make([dynamic]u8, 4 * 4 * 4, context.allocator)
	defer delete(pixels)
	for i in 0..<len(pixels) {
		pixels[i] = 0xAA
	}
	dst: [dynamic]u8
	defer delete(dst)
	added := mip_chain_rgba8(pixels[:], 4, 4, 3, &dst, context.allocator)
	expected := 4 * 4 * 4 + 2 * 2 * 4 + 1 * 1 * 4
	if added != expected do panic(fmt.tprintf("added %d != %d", added, expected))
	if dst[0] != 0xAA || dst[16 * 4] != 0xAA || dst[20 * 4] != 0xAA do panic("color not preserved")
	_ = t
}