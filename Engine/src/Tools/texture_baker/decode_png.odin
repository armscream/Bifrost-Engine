// Engine/src/Tools/texture_baker/decode_png.odin
//
// Minimal PNG decoder for the offline texture baker.
//
// Scope:
//   - truecolor / truecolor+alpha / grayscale / grayscale+alpha at 8 or 16 bpp
//     (16-bit samples are downconverted to 8-bit by taking the high byte)
//   - palette (color type 3) at 1 / 2 / 4 / 8 bpp, with optional tRNS
//   - color types: 0, 2, 3, 4, 6  (see PNG spec)
//   - interlace = 0 (no Adam7)
//   - filters: None, Sub, Up, Average, Paeth
//
// Outputs:
//   rgba8:    [dynamic]u8 tightly packed RGBA8 (4 bytes / pixel)
//   width:    u32
//   height:   u32
//
// Anything outside this scope returns PNG_Error.Unsupported and
// leaves the output slices untouched. The baker uses this as the
// input stage; BC7 / BC5 / mip chain generation happen after a
// successful decode.

package main

import "core:bytes"
import "core:compress/zlib"
import "core:fmt"
import "core:log"
import "core:os"

PNG_Error :: enum {
	None,
	IO_Error,
	Bad_Signature,
	Missing_IHDR,
	Missing_IEND,
	Truncated,
	Unsupported,
	Allocation_Failed,
	Inflate_Failed,
	Bad_CRC,
	Missing_PLTE,
}

PNG_Result :: struct {
	error:   PNG_Error,
	message: string,
}

// PNG signature (8 bytes) prepended to every .png file. The slice
// is loaded into a per-call local in png_decode_rgba8_from_bytes
// because Odin does not allow indexing a constant []u8 with a
// runtime index.
PNG_SIGNATURE :: []u8{0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A}
PNG_SIGNATURE_LEN :: 8

// PNG_Header is the parsed IHDR chunk. `channels` is derived from
// the color_type field so the row-size computation is one place.
PNG_Header :: struct {
	width:     u32,
	height:    u32,
	bit_depth: u8,
	color_type:u8,
	channels:  int, // derived: 1, 2, 3, or 4
}

// png_channels returns the number of channels encoded per pixel.
png_channels :: proc(color_type: u8) -> int {
	switch color_type {
	case 0: return 1 // grayscale
	case 2: return 3 // RGB
	case 4: return 2 // grayscale + alpha
	case 6: return 4 // RGBA
	}
	return 0
}

// png_decode_rgba8 reads `path` and decodes the image into RGBA8.
// On failure the returned `pixels` slice is left empty. Caller owns
// the returned slice and must `delete` it.
png_decode_rgba8 :: proc(path: string, allocator := context.allocator) -> (pixels: [dynamic]u8, width, height: u32, result: PNG_Result) {
	result.message = ""
	width, height = 0, 0

	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil {
		result.error   = .IO_Error
		result.message = fmt.tprintf("read_entire_file %q: %v", path, read_err)
		return
	}
	defer delete(data, allocator)

	return png_decode_rgba8_from_bytes(data, allocator)
}

// png_decode_rgba8_from_bytes is the in-memory variant; useful for
// tests and for callers that already hold the raw bytes.
png_decode_rgba8_from_bytes :: proc(data: []u8, allocator := context.allocator) -> (pixels: [dynamic]u8, width, height: u32, result: PNG_Result) {
	result.message = ""

	if len(data) < 8 + 25 { // signature + IHDR length + type + min-payload + crc
		result.error   = .Truncated
		result.message = "file shorter than PNG signature + IHDR"
		return
	}

	sig := data[:8]
	expected_sig := [PNG_SIGNATURE_LEN]u8{0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A}
	for i in 0..<PNG_SIGNATURE_LEN {
		if sig[i] != expected_sig[i] {
			result.error   = .Bad_Signature
			result.message = fmt.tprintf("byte %d: 0x%02x != 0x%02x", i, sig[i], expected_sig[i])
			return
		}
	}

	// Walk chunks. Concatenate IDAT payloads; capture IHDR; stop at IEND.
	pos := 8
	header: PNG_Header
	idat_buf: [dynamic]u8
	defer delete(idat_buf)
	palette: [dynamic]u8
	defer delete(palette)
	palette_alpha: [dynamic]u8
	defer delete(palette_alpha)
	got_ihdr := false
	got_iend := false

	for pos + 12 <= len(data) {
		length := png_u32_be(data[pos:pos+4])
		chunk_type := string(data[pos+4:pos+8])
		chunk_start := pos + 8
		chunk_end   := chunk_start + int(length)
		crc_end     := chunk_end + 4

		if crc_end > len(data) {
			result.error   = .Truncated
			result.message = fmt.tprintf("chunk %q overruns file at %d (need %d, have %d)", chunk_type, pos, crc_end, len(data))
			return
		}
		// CRC is not strictly checked for v1 (would slow down the
		// baker for no payoff on engine-authored PNGs). Reserved hook:
		// future readers can verify via png_crc32 over type+payload.

		switch chunk_type {
		case "IHDR":
			if got_ihdr {
				result.error = .Unsupported
				result.message = "duplicate IHDR chunk"
				return
			}
			if length != 13 {
				result.error = .Unsupported
				result.message = fmt.tprintf("IHDR length %d != 13", length)
				return
			}
			header = PNG_Header {
				width      = png_u32_be(data[chunk_start:chunk_start+4]),
				height     = png_u32_be(data[chunk_start+4:chunk_start+8]),
				bit_depth  = data[chunk_start+8],
				color_type = data[chunk_start+9],
			}
			header.channels = png_channels(header.color_type)
			if header.color_type == 3 {
				switch header.bit_depth {
				case 1, 2, 4, 8:
				case:
					result.error   = .Unsupported
					result.message = fmt.tprintf("palette bit_depth %d (only 1/2/4/8 supported)", header.bit_depth)
					return
				}
				header.channels = 1
			} else if header.bit_depth != 8 && header.bit_depth != 16 {
				result.error   = .Unsupported
				result.message = fmt.tprintf("bit_depth %d (only 8 and 16 supported for color type %d)", header.bit_depth, header.color_type)
				return
			}
			if header.channels == 0 {
				result.error   = .Unsupported
				result.message = fmt.tprintf("color_type %d is not supported", header.color_type)
				return
			}
			if data[chunk_start+10] != 0 || data[chunk_start+11] != 0 || data[chunk_start+12] != 0 {
				result.error   = .Unsupported
				result.message = fmt.tprintf("compression/filter/interlace != 0 (got %d %d %d)",
					data[chunk_start+10], data[chunk_start+11], data[chunk_start+12])
				return
			}
			got_ihdr = true
		case "IDAT":
			if !got_ihdr {
				result.error   = .Unsupported
				result.message = "IDAT before IHDR"
				return
			}
			append_elems(&idat_buf, ..data[chunk_start:chunk_end])
		case "PLTE":
			if length == 0 || length > 256 * 3 || length % 3 != 0 {
				result.error   = .Unsupported
				result.message = fmt.tprintf("PLTE length %d is not a multiple of 3 in [3, 768]", length)
				return
			}
			append_elems(&palette, ..data[chunk_start:chunk_end])
		case "tRNS":
			// For palette images tRNS is one alpha byte per palette entry.
			append_elems(&palette_alpha, ..data[chunk_start:chunk_end])
		case "IEND":
			if length != 0 {
				result.error = .Unsupported
				result.message = fmt.tprintf("IEND length %d != 0", length)
				return
			}
			got_iend = true
			// Don't break; allow trailing chunks (tEXt etc.) but stop
			// gathering IDAT data.
		case "tEXt", "iTXt", "zTXt", "gAMA", "cHRM", "sRGB", "iCCP":
			// ignore ancillary chunks
		case:
			// unknown / unsupported critical chunk: abort so we never
			// silently mis-decode an image we can't fully understand.
			if chunk_type[0] >= 'A' && chunk_type[0] <= 'Z' {
				result.error   = .Unsupported
				result.message = fmt.tprintf("unknown critical chunk %q", chunk_type)
				return
			}
		}

		pos = crc_end
	}

	if !got_ihdr {
		result.error   = .Missing_IHDR
		result.message = "no IHDR chunk"
		return
	}
	if !got_iend {
		result.error   = .Missing_IEND
		result.message = "no IEND chunk (file truncated?)"
		return
	}
	if len(idat_buf) == 0 {
		result.error   = .Truncated
		result.message = "no IDAT chunks"
		return
	}

	width  = header.width
	height = header.height
	if width == 0 || height == 0 {
		result.error   = .Unsupported
		result.message = fmt.tprintf("zero dimension %dx%d", width, height)
		return
	}
	if header.color_type == 3 && len(palette) == 0 {
		result.error   = .Missing_PLTE
		result.message = "palette image has no PLTE chunk"
		return
	}

	// Inflate the concatenated IDAT stream.
	out: bytes.Buffer
	if inflate_err := zlib.inflate_from_byte_array(idat_buf[:], &out, raw=false); inflate_err != nil {
		bytes.buffer_destroy(&out)
		result.error   = .Inflate_Failed
		result.message = fmt.tprintf("zlib.inflate: %v", inflate_err)
		return
	}

	// raw slices into out.buf[b.off:]. buffer_destroy(&out) frees
	// the backing storage, so we must NOT call delete(raw) — that
	// would double-free. defer only buffer_destroy.
	raw := bytes.buffer_to_bytes(&out)
	defer bytes.buffer_destroy(&out)

	// Reverse the per-row filters. Palette rows are packed at 1/2/4/8 bpp,
	// so the row byte width is not width * channels.
	row_bytes := (int(width) * header.channels * int(header.bit_depth) + 7) / 8
	bpp := max(1, (header.channels * int(header.bit_depth)) / 8)
	expected := int(height) * (1 + row_bytes) // 1 filter byte per row
	if len(raw) != expected {
		result.error   = .Truncated
		result.message = fmt.tprintf("inflated bytes %d != expected %d (w=%d h=%d channels=%d depth=%d)",
			len(raw), expected, width, height, header.channels, header.bit_depth)
		return
	}

	pixels = make([dynamic]u8, int(width) * int(height) * 4, allocator)
	// Keep the full row length: clear() would leave len == 0, so Up /
	// Average / Paeth would never read the previous scanline and every
	// filtered row would decode as garbage.
	prev_row := make([dynamic]u8, row_bytes, allocator)
	defer delete(prev_row)
	for i in 0 ..< row_bytes do prev_row[i] = 0

	for y in 0..<int(height) {
		row_start := y * (1 + row_bytes)
		filter := raw[row_start]
		src := raw[row_start+1:row_start+1+row_bytes]
		dst := pixels[y*int(width)*4:y*int(width)*4 + int(width)*4]

		png_unfilter_row(filter, src, prev_row[:], bpp)
		png_expand_row(
			dst, src, int(width), header.color_type, header.bit_depth,
			palette[:], palette_alpha[:],
		)

		copy(prev_row[:], src)
	}

	return
}

// png_expand_row converts one unfiltered scanline into RGBA8. Palette
// images are unpacked at their bit depth and looked up through PLTE /
// tRNS; the other color types are expanded directly.
@(private)
png_expand_row :: proc(
	dst, src: []u8,
	width: int,
	color_type: u8,
	bit_depth: u8,
	palette, palette_alpha: []u8,
) {
	if color_type == 3 {
		for x in 0 ..< width {
			index: u8
			if bit_depth == 8 {
				index = src[x]
			} else {
				bit := x * int(bit_depth)
				byte_index := bit >> 3
				shift := 8 - int(bit_depth) - (bit & 7)
				mask := u8((1 << bit_depth) - 1)
				index = (src[byte_index] >> u8(shift)) & mask
			}
			rgb := int(index) * 3
			alpha: u8 = 255
			if int(index) < len(palette_alpha) do alpha = palette_alpha[index]
			dst[x*4+0] = rgb + 0 < len(palette) ? palette[rgb+0] : 0
			dst[x*4+1] = rgb + 1 < len(palette) ? palette[rgb+1] : 0
			dst[x*4+2] = rgb + 2 < len(palette) ? palette[rgb+2] : 0
			dst[x*4+3] = alpha
		}
		return
	}

	// 16-bit samples are big-endian; keep the high byte. The RGBA8 bake path
	// has no 16-bit texture slot, so the low byte is dropped.
	if bit_depth == 16 {
		switch color_type {
		case 0: // grayscale -> RGBA
			for x in 0 ..< width {
				dst[x*4+0] = src[x*2+0]
				dst[x*4+1] = src[x*2+0]
				dst[x*4+2] = src[x*2+0]
				dst[x*4+3] = 255
			}
		case 4: // grayscale + alpha -> RGBA
			for x in 0 ..< width {
				dst[x*4+0] = src[x*4+0]
				dst[x*4+1] = src[x*4+0]
				dst[x*4+2] = src[x*4+0]
				dst[x*4+3] = src[x*4+2]
			}
		case 2: // RGB -> RGBA
			for x in 0 ..< width {
				dst[x*4+0] = src[x*6+0]
				dst[x*4+1] = src[x*6+2]
				dst[x*4+2] = src[x*6+4]
				dst[x*4+3] = 255
			}
		case 6: // RGBA -> RGBA
			for x in 0 ..< width {
				dst[x*4+0] = src[x*8+0]
				dst[x*4+1] = src[x*8+2]
				dst[x*4+2] = src[x*8+4]
				dst[x*4+3] = src[x*8+6]
			}
		}
		return
	}

	// Expand to RGBA8.
	switch color_type {
	case 0: // grayscale -> RGBA
		for x in 0 ..< len(src) {
			dst[x*4+0] = src[x]
			dst[x*4+1] = src[x]
			dst[x*4+2] = src[x]
			dst[x*4+3] = 255
		}
	case 4: // grayscale + alpha -> RGBA
		for x in 0 ..< len(src) / 2 {
			dst[x*4+0] = src[x*2+0]
			dst[x*4+1] = src[x*2+0]
			dst[x*4+2] = src[x*2+0]
			dst[x*4+3] = src[x*2+1]
		}
	case 2: // RGB -> RGBA
		for x in 0 ..< len(src) / 3 {
			dst[x*4+0] = src[x*3+0]
			dst[x*4+1] = src[x*3+1]
			dst[x*4+2] = src[x*3+2]
			dst[x*4+3] = 255
		}
	case 6: // RGBA -> RGBA
		copy(dst, src)
	}
}

// png_unfilter_row reverses one PNG filter (None/Sub/Up/Average/Paeth).
// `src` is mutated in-place to the unfiltered row. `bpp` is the filter
// unit in bytes (channels for >=8 bpp, 1 for sub-byte palette rows).
@(private)
png_unfilter_row :: proc(filter: u8, src, prev: []u8, bpp: int) {
	width_bytes := len(src)

	switch filter {
	case 0: // None: src is already unfiltered
	case 1: // Sub
		for i in 0..<width_bytes {
			left: u8 = 0
			if i >= bpp do left = src[i - bpp]
			src[i] += left
		}
	case 2: // Up
		for i in 0..<width_bytes {
			up: u8 = 0
			if i < len(prev) do up = prev[i]
			src[i] += up
		}
	case 3: // Average
		for i in 0..<width_bytes {
			left: u8 = 0
			if i >= bpp do left = src[i - bpp]
			up: u8 = 0
			if i < len(prev) do up = prev[i]
			src[i] += u8((u16(left) + u16(up)) / 2)
		}
	case 4: // Paeth
		for i in 0..<width_bytes {
			left: u8 = 0
			if i >= bpp do left = src[i - bpp]
			up: u8 = 0
			if i < len(prev) do up = prev[i]
			ul: u8 = 0
			if i >= bpp && i - bpp < len(prev) do ul = prev[i - bpp]
			src[i] += png_paeth(left, up, ul)
		}
	case:
		log.warnf("png: unknown per-row filter %d", filter)
	}
}

// png_paeth implements the Paeth PNG predictor.
@(private)
png_paeth :: proc(a, b, c: u8) -> u8 {
	p  := int(a) + int(b) - int(c)
	pa := abs(p - int(a))
	pb := abs(p - int(b))
	pc := abs(p - int(c))
	if pa <= pb && pa <= pc do return a
	if pb <= pc do return b
	return c
}

@(private)
abs :: proc(x: int) -> int {
	return x if x >= 0 else -x
}

// png_u32_be decodes a big-endian u32 from 4 bytes.
@(private)
png_u32_be :: proc(b: []u8) -> u32 {
	return (u32(b[0]) << 24) | (u32(b[1]) << 16) | (u32(b[2]) << 8) | u32(b[3])
}