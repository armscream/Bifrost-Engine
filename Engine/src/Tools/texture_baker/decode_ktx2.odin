// Engine/src/Tools/texture_baker/decode_ktx2.odin
//
// Minimal KTX2 reader for the offline texture baker.
//
// Scope:
//   - uncompressed R8G8B8A8 (UNORM / SRGB) and B8G8R8A8 (UNORM / SRGB)
//   - BC7 and BC5 block-compressed data (no supercompression)
//   - 2D single-layer, single-face images
//
// BasisLZ / Zstandard / Zlib supercompression is rejected: transcoding Basis
// Universal needs a full transcoder, which the tool does not link. The common
// "texture was exported as KTX2 BC7/BC5" case is written through as blocks.

package main

import "core:fmt"
import "core:os"

KTX2_IDENTIFIER := [12]u8{0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A}

KTX2_Level_Count_Max :: 16

KTX2_Format :: enum {
	Unknown,
	RGBA8,
	BGRA8,
	BC7,
	BC5,
}

KTX2_Level :: struct {
	offset: int,
	length: int,
}

KTX2_Image :: struct {
	data:        []u8,
	width:       u32,
	height:      u32,
	format:      KTX2_Format,
	srgb:        bool,
	level_count: int,
	levels:      [KTX2_Level_Count_Max]KTX2_Level,
}

KTX2_Error :: enum {
	None,
	IO_Error,
	Bad_Magic,
	Truncated,
	Unsupported,
	Bad_Level,
}

KTX2_Result :: struct {
	error:   KTX2_Error,
	message: string,
}

// ktx2_load reads and parses a KTX2 container. On success the caller owns
// `img.data` and must call ktx2_destroy with the same allocator.
ktx2_load :: proc(path: string, allocator := context.allocator) -> (img: KTX2_Image, result: KTX2_Result) {
	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil {
		result.error   = .IO_Error
		result.message = fmt.tprintf("read_entire_file %q: %v", path, read_err)
		return
	}
	img.data = data
	if parse_err := ktx2_parse(&img); len(parse_err) > 0 {
		result.error   = .Unsupported
		result.message = parse_err
		delete(img.data, allocator)
		img = {}
		return
	}
	return
}

ktx2_destroy :: proc(img: ^KTX2_Image, allocator := context.allocator) {
	if len(img.data) > 0 do delete(img.data, allocator)
	img^ = {}
}

// ktx2_parse validates the header and fills the image's format and level table.
// An empty returned message means the header is usable.
@(private)
ktx2_parse :: proc(img: ^KTX2_Image) -> string {
	data := img.data
	if len(data) < 80 {
		return "shorter than the KTX2 header"
	}
	for i in 0 ..< len(KTX2_IDENTIFIER) {
		if data[i] != KTX2_IDENTIFIER[i] {
			return "bad KTX2 identifier"
		}
	}

	vk_format       := ktx2_u32(data, 12)
	pixel_width     := ktx2_u32(data, 20)
	pixel_height    := ktx2_u32(data, 24)
	pixel_depth     := ktx2_u32(data, 28)
	layer_count     := ktx2_u32(data, 32)
	face_count      := ktx2_u32(data, 36)
	level_count_raw := ktx2_u32(data, 40)
	supercompress   := ktx2_u32(data, 44)

	if supercompress != 0 {
		return "supercompressed KTX2 (Basis/Zstd/Zlib) is not supported; export uncompressed BC7/BC5 or RGBA8"
	}
	if pixel_depth > 1 {
		return "3D KTX2 textures are not supported"
	}
	if layer_count > 1 {
		return "array KTX2 textures are not supported"
	}
	if face_count != 1 {
		return "cubemap KTX2 textures are not supported"
	}
	if pixel_width == 0 || pixel_height == 0 {
		return "KTX2 texture has a zero dimension"
	}

	level_count := int(level_count_raw)
	if level_count == 0 do level_count = 1
	if level_count < 1 || level_count > KTX2_Level_Count_Max {
		return "KTX2 has more mip levels than this baker supports"
	}
	index_end := 80 + level_count * 24
	if len(data) < index_end {
		return "KTX2 level index is truncated"
	}

	img.srgb = false
	switch vk_format {
	case 37: // VK_FORMAT_R8G8B8A8_UNORM
		img.format = .RGBA8
	case 43: // VK_FORMAT_R8G8B8A8_SRGB
		img.format = .RGBA8
		img.srgb = true
	case 44: // VK_FORMAT_B8G8R8A8_UNORM
		img.format = .BGRA8
	case 50: // VK_FORMAT_B8G8R8A8_SRGB
		img.format = .BGRA8
		img.srgb = true
	case 141: // VK_FORMAT_BC5_UNORM_BLOCK
		img.format = .BC5
	case 145: // VK_FORMAT_BC7_UNORM_BLOCK
		img.format = .BC7
	case 146: // VK_FORMAT_BC7_SRGB_BLOCK
		img.format = .BC7
		img.srgb = true
	case:
		return fmt.tprintf("unsupported KTX2 vkFormat %d", vk_format)
	}

	img.width = pixel_width
	img.height = pixel_height
	img.level_count = level_count

	w, h := pixel_width, pixel_height
	for level in 0 ..< level_count {
		byte_offset := ktx2_u64(data, 80 + level * 24)
		byte_length := ktx2_u64(data, 80 + level * 24 + 8)
		if byte_offset > u64(len(data)) || byte_length > u64(len(data)) - byte_offset {
			return "KTX2 level overruns the file"
		}
		expected := ktx2_level_size(img.format, w, h)
		if byte_length < u64(expected) {
			return fmt.tprintf(
				"KTX2 level %d is %d bytes, expected at least %d",
				level, byte_length, expected,
			)
		}
		img.levels[level] = {
			offset = int(byte_offset),
			length = int(byte_length),
		}
		w = max(w / 2, 1)
		h = max(h / 2, 1)
	}
	return ""
}

// ktx2_decode_level0_rgba8 expands an uncompressed KTX2 level 0 into RGBA8.
@(private)
ktx2_decode_level0_rgba8 :: proc(img: ^KTX2_Image, allocator := context.allocator) -> (pixels: [dynamic]u8, ok: bool) {
	if img == nil || img.level_count < 1 do return nil, false
	if img.format != .RGBA8 && img.format != .BGRA8 do return nil, false
	count := int(img.width) * int(img.height) * 4
	if count <= 0 do return nil, false
	src := img.data[img.levels[0].offset:img.levels[0].offset + count]
	pixels = make([dynamic]u8, count, count, allocator)
	if img.format == .RGBA8 {
		copy(pixels[:], src)
		return pixels, true
	}
	for i in 0 ..< int(img.width) * int(img.height) {
		pixels[i * 4 + 0] = src[i * 4 + 2]
		pixels[i * 4 + 1] = src[i * 4 + 1]
		pixels[i * 4 + 2] = src[i * 4 + 0]
		pixels[i * 4 + 3] = src[i * 4 + 3]
	}
	return pixels, true
}

@(private)
ktx2_level_size :: proc(format: KTX2_Format, width, height: u32) -> u32 {
	switch format {
	case .RGBA8, .BGRA8:
		return width * height * 4
	case .BC7, .BC5:
		return ((width + 3) / 4) * ((height + 3) / 4) * 16
	case .Unknown:
	}
	return 0
}

@(private)
ktx2_u32 :: proc(data: []u8, offset: int) -> u32 {
	return u32(data[offset]) |
		(u32(data[offset + 1]) << 8) |
		(u32(data[offset + 2]) << 16) |
		(u32(data[offset + 3]) << 24)
}

@(private)
ktx2_u64 :: proc(data: []u8, offset: int) -> u64 {
	return u64(ktx2_u32(data, offset)) | (u64(ktx2_u32(data, offset + 4)) << 32)
}
