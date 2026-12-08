// Engine/src/Shared/Asset_Formats/btex_decode_test.odin
//
// The block decoders are the part of .btex decoding that cannot be eyeballed,
// so they are checked against hand-built blocks with known colours.
package asset_formats

import "core:testing"

@(private)
test_bc_index_bytes :: proc(indices: [16]u8) -> [6]u8 {
	// The 16 x 3 bit indices are packed least significant bit first.
	out: [6]u8
	for index, i in indices {
		for b in 0 ..< 3 {
			if (index >> uint(b)) & 1 == 1 {
				bit := i * 3 + b
				out[bit / 8] |= u8(1 << uint(bit % 8))
			}
		}
	}
	return out
}

@(test)
test_btex_decode_bc5_palette :: proc(t: ^testing.T) {
	block: [16]u8
	block[0] = 10 // red endpoint 0
	block[1] = 20 // red endpoint 1
	indices := test_bc_index_bytes([16]u8{1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1})
	copy(block[2:8], indices[:])
	block[8] = 30 // green endpoint 0
	block[9] = 40 // green endpoint 1
	copy(block[10:16], indices[:])

	out := make([]u8, 4 * 4 * 4)
	defer delete(out)
	testing.expect(t, btex_decode_bc5(block[:], out, 4, 4), "the block should decode")
	for i in 0 ..< 16 {
		at := i * 4
		testing.expect_value(t, out[at + 0], u8(20))
		testing.expect_value(t, out[at + 1], u8(40))
		testing.expect_value(t, out[at + 2], u8(0))
		testing.expect_value(t, out[at + 3], u8(255))
	}
}

@(test)
test_btex_decode_bc1_four_colour :: proc(t: ^testing.T) {
	// c0 = pure red, c1 = pure blue, c0 > c1 so the four-colour palette is
	// used. Every index is 2, the (2*c0 + c1)/3 interpolation.
	block: [8]u8
	c0 := u16(0xF800)
	c1 := u16(0x001F)
	block[0] = u8(c0)
	block[1] = u8(c0 >> 8)
	block[2] = u8(c1)
	block[3] = u8(c1 >> 8)
	bits := u32(0xAAAAAAAA) // every two-bit index is 2
	for i in 0 ..< 4 {
		block[4 + i] = u8(bits >> uint(i * 8))
	}

	out := make([]u8, 4 * 4 * 4)
	defer delete(out)
	testing.expect(t, btex_decode_bc1(block[:], out, 4, 4), "the block should decode")
	for i in 0 ..< 16 {
		at := i * 4
		testing.expect_value(t, out[at + 0], u8(170))
		testing.expect_value(t, out[at + 1], u8(0))
		testing.expect_value(t, out[at + 2], u8(85))
		testing.expect_value(t, out[at + 3], u8(255))
	}
}

@(test)
test_btex_decode_bc7_mode6_flat_block :: proc(t: ^testing.T) {
	// Eight 7 bit endpoints of 64 with a parity bit of 0 decode to 128, and
	// every index is 0, so the whole block is one neutral grey.
	bits: u128
	bits |= u128(1) << 6 // mode 6 prefix
	for i in 0 ..< 8 {
		bits |= u128(64) << uint(7 + i * 7)
	}
	block: [16]u8
	for i in 0 ..< 16 {
		block[i] = u8((bits >> uint(i * 8)) & 0xFF)
	}

	out := make([]u8, 4 * 4 * 4)
	defer delete(out)
	testing.expect(t, btex_decode_bc7(block[:], out, 4, 4), "the mode 6 block should decode")
	for i in 0 ..< 16 {
		at := i * 4
		testing.expect_value(t, out[at + 0], u8(128))
		testing.expect_value(t, out[at + 1], u8(128))
		testing.expect_value(t, out[at + 2], u8(128))
		testing.expect_value(t, out[at + 3], u8(128))
	}
}

@(test)
test_btex_decode_bc7_refuses_other_modes :: proc(t: ^testing.T) {
	// Mode 0 has its first bit set; the decoder must refuse rather than guess.
	block: [16]u8
	block[0] = 1
	out := make([]u8, 4 * 4 * 4)
	defer delete(out)
	testing.expect(t, !btex_decode_bc7(block[:], out, 4, 4), "only mode 6 is decoded")
}

@(test)
test_btex_decode_thumbnail_rgba8 :: proc(t: ^testing.T) {
	pixels := []u8{
		255, 0, 0, 255,
		0, 255, 0, 255,
		0, 0, 255, 255,
		255, 255, 255, 255,
	}
	view := Btex_View {
		header = BTEX_Header_Info {
			width = 2, height = 2, mip_count = 1, format = BTEX_FORMAT_RGBA8,
		},
		mips = make([]BTEX_Mip_Entry, 1),
		mip_chain = pixels,
	}
	defer delete(view.mips)
	view.mips[0] = BTEX_Mip_Entry {
		width = 2, height = 2, offset = 0, size = u32(len(pixels)), block_row_pitch = 2,
	}

	out, width, height, ok := btex_decode_thumbnail(&view, 128)
	defer delete(out)
	testing.expect(t, ok, "the mip should decode")
	testing.expect_value(t, width, 2)
	testing.expect_value(t, height, 2)
	testing.expect(t, len(out) == len(pixels), "the thumbnail keeps the image size")
	for value, i in pixels do testing.expect_value(t, out[i], value)
}
