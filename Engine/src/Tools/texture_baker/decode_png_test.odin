// Engine/src/Tools/texture_baker/decode_png_test.odin
//
// 16-bit PNGs (Blender exports 16-bit displacement maps by default) must
// downconvert to the RGBA8 bake path by keeping each sample's high byte.
package main

import "core:testing"
import compress_deflate "core:compress/deflate"

@(private = "file")
test_png_put_u32_be :: proc(dst: []u8, v: u32) {
	dst[0] = u8(v >> 24)
	dst[1] = u8(v >> 16)
	dst[2] = u8(v >> 8)
	dst[3] = u8(v)
}

// test_png_chunk writes the length, type, payload and a zero CRC. The decoder
// does not validate CRCs, so a synthetic value keeps the fixture small.
@(private = "file")
test_png_chunk :: proc(out: ^[dynamic]u8, kind: string, data: []u8) {
	hdr: [4]u8
	test_png_put_u32_be(hdr[:], u32(len(data)))
	append_elems(out, ..hdr[:])
	append_elems(out, ..transmute([]u8)kind)
	append_elems(out, ..data)
	append_elems(out, 0, 0, 0, 0)
}

// test_png_16bit builds a filter-0, non-interlaced 16-bit PNG whose samples
// are consecutive values, so a wrong stride or byte order shows up in the
// high bytes.
@(private = "file")
test_png_16bit :: proc(width, height: u32, color_type: u8, channels: int) -> [dynamic]u8 {
	out: [dynamic]u8
	append_elems(&out, 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)

	ihdr: [13]u8
	test_png_put_u32_be(ihdr[0:4], width)
	test_png_put_u32_be(ihdr[4:8], height)
	ihdr[8] = 16
	ihdr[9] = color_type
	test_png_chunk(&out, "IHDR", ihdr[:])

	raw: [dynamic]u8
	defer delete(raw)
	sample: u16 = 0x0102
	for _ in 0 ..< int(height) {
		append(&raw, 0) // filter: None
		for _ in 0 ..< int(width) {
			for _ in 0 ..< channels {
				append(&raw, u8(sample >> 8), u8(sample))
				sample += 1
			}
		}
	}

	idat: [dynamic]u8
	defer delete(idat)
	if err := compress_deflate.compress_zlib_to_dynamic(&idat, raw[:]); err != nil {
		panic("test PNG compression failed")
	}
	test_png_chunk(&out, "IDAT", idat[:])
	test_png_chunk(&out, "IEND", nil)
	return out
}

@(test)
test_decode_png_16bit_keeps_high_byte :: proc(t: ^testing.T) {
	variants := [?]struct {
		color_type: u8,
		channels:   int,
	}{
		{0, 1}, // grayscale
		{2, 3}, // RGB
		{4, 2}, // grayscale + alpha
		{6, 4}, // RGBA
	}

	width, height := u32(5), u32(3)
	for v in variants {
		png := test_png_16bit(width, height, v.color_type, v.channels)
		defer delete(png)

		pixels, w, h, res := png_decode_rgba8_from_bytes(png[:])
		defer delete(pixels)
		if !testing.expectf(t, res.error == .None, "color type %d: %s", v.color_type, res.message) {
			continue
		}
		testing.expect_value(t, w, width)
		testing.expect_value(t, h, height)

		sample: u16 = 0x0102
		for i in 0 ..< int(width * height) {
			channels: [4]u8
			for ch in 0 ..< v.channels {
				channels[ch] = u8(sample >> 8)
				sample += 1
			}
			want: [4]u8
			switch v.color_type {
			case 0: want = {channels[0], channels[0], channels[0], 255}
			case 2: want = {channels[0], channels[1], channels[2], 255}
			case 4: want = {channels[0], channels[0], channels[0], channels[1]}
			case 6: want = channels
			}
			for c in 0 ..< 4 {
				testing.expectf(
					t, pixels[i*4+c] == want[c],
					"color type %d pixel %d channel %d: got %d want %d",
					v.color_type, i, c, pixels[i*4+c], want[c],
				)
			}
		}
	}
}
