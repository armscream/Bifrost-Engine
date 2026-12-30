// Engine/src/Tools/texture_baker/import_texture.odin
//
// Single-texture import: one source image (PNG / JPEG / KTX2), optional
// per-channel packing from other sources, explicit sampler and compression
// settings, and one .btex written to the chosen directory.
//
// The editor drives this through `texture_baker --import-texture ...`; the
// command is assembled in BF_Editor/texture_import.odin. The mode is separate
// from the glTF-directory bake in main.odin so the scene cook stays unchanged.

package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"

// Texture_Import_CLI is the --import-texture option set.
Texture_Import_CLI :: struct {
	source:      string,
	name:        string,
	output_dir:  string,
	format:      string, // project | rgba8 | bc1 | bc7 | bc5
	colour:      string, // auto | linear | srgb
	mips:        int,    // -1 auto, 0 off, 1 on
	max_size:    u32,    // 0 = project default
	min_filter:  u32,
	mag_filter:  u32,
	mipmap_mode: u32,
	address_u:   u32,
	address_v:   u32,
	anisotropy:  f32,
	pack_path:    [4]string,
	pack_channel: [4]u8,
	pack_set:     [4]bool,
}

texture_import_cli_defaults :: proc() -> Texture_Import_CLI {
	return {
		format      = "project",
		colour      = "auto",
		mips        = -1,
		min_filter  = 1,
		mag_filter  = 1,
		mipmap_mode = 1,
		address_u   = 0,
		address_v   = 0,
		anisotropy  = 1.0,
	}
}

texture_import_parse_mips :: proc(value: string) -> (int, bool) {
	switch strings.to_lower(value, context.temp_allocator) {
	case "auto": return -1, true
	case "on":   return 1, true
	case "off":  return 0, true
	}
	return -1, false
}

texture_import_parse_filter :: proc(value: string) -> (u32, bool) {
	switch strings.to_lower(value, context.temp_allocator) {
	case "nearest": return 0, true
	case "linear":  return 1, true
	}
	return 0, false
}

texture_import_parse_wrap :: proc(value: string) -> (u32, bool) {
	switch strings.to_lower(value, context.temp_allocator) {
	case "repeat": return 0, true
	case "mirror": return 1, true
	case "clamp":  return 2, true
	case "border": return 3, true
	}
	return 0, false
}

texture_import_parse_channel :: proc(value: string) -> (int, bool) {
	switch strings.to_lower(value, context.temp_allocator) {
	case "r": return 0, true
	case "g": return 1, true
	case "b": return 2, true
	case "a": return 3, true
	}
	return 0, false
}

// texture_import_cli_validate rejects the combinations the writer cannot
// honour and fills in the defaults that depend on the source name.
texture_import_cli_validate :: proc(imp: ^Texture_Import_CLI) -> bool {
	if len(imp.source) == 0 {
		fmt.eprintln("texture_baker: --import-texture needs --source")
		return false
	}
	if len(imp.output_dir) == 0 {
		fmt.eprintln("texture_baker: --import-texture needs --out")
		return false
	}
	ext := strings.to_lower(filepath.ext(imp.source), context.temp_allocator)
	switch ext {
	case ".png", ".jpg", ".jpeg", ".ktx2":
	case:
		fmt.eprintfln("texture_baker: %s is not a PNG, JPEG or KTX2 file", imp.source)
		return false
	}

	if len(imp.name) == 0 do imp.name = filepath.stem(imp.source)
	if strings.has_suffix(imp.name, ".btex") do imp.name = imp.name[:len(imp.name) - 5]
	if len(imp.name) == 0 || strings.index_byte(imp.name, '/') >= 0 || strings.index_byte(imp.name, '\\') >= 0 {
		fmt.eprintln("texture_baker: the output name must be a file name, not a path")
		return false
	}

	switch imp.format {
	case "", "project", "rgba8", "bc1", "bc7", "bc5":
	case:
		fmt.eprintfln("texture_baker: --format must be project/rgba8/bc1/bc7/bc5, got %q", imp.format)
		return false
	}
	switch imp.colour {
	case "", "auto", "linear", "srgb":
	case:
		fmt.eprintfln("texture_baker: --colour must be auto/linear/srgb, got %q", imp.colour)
		return false
	}

	if imp.anisotropy < 1.0 do imp.anisotropy = 1.0
	if imp.anisotropy > 16.0 do imp.anisotropy = 16.0
	return true
}

@(private)
texture_import_name :: proc(imp: ^Texture_Import_CLI) -> string {
	name := imp.name
	if len(name) == 0 do name = filepath.stem(imp.source)
	if strings.has_suffix(name, ".btex") do name = name[:len(name) - 5]
	return name
}

// texture_import_slot lets the project encoder pick BC5 for normal maps.
// Everything else uses the colour path (BC7).
@(private)
texture_import_slot :: proc(name: string) -> int {
	lower := strings.to_lower(name, context.temp_allocator)
	if strings.contains(lower, "normal") do return int(Texture_Slot.Normal)
	return int(Texture_Slot.Base_Color)
}

@(private)
texture_import_same_path :: proc(a, b: string) -> bool {
	return strings.equal_fold(a, b)
}

@(private)
texture_import_channel_name :: proc(channel: int) -> string {
	switch channel {
	case 0: return "r"
	case 1: return "g"
	case 2: return "b"
	case 3: return "a"
	}
	return "?"
}

// texture_import_print_plan logs the whole import request before decoding so a
// failed channel-pack bake names every output channel and its source.
@(private)
texture_import_print_plan :: proc(imp: ^Texture_Import_CLI, name: string) {
	fmt.printfln("texture_baker: import %s.btex <- %s", name, imp.source)
	for channel in 0 ..< 4 {
		path := imp.source
		src_channel := channel
		source_label := "primary"
		if imp.pack_set[channel] && len(imp.pack_path[channel]) > 0 {
			path = imp.pack_path[channel]
			src_channel = int(imp.pack_channel[channel])
			source_label = "pack"
		}
		fmt.printfln(
			"texture_baker:   %s <- %s:%s (%s)",
			texture_import_channel_name(channel),
			path,
			texture_import_channel_name(src_channel),
			source_label,
		)
	}
	fmt.printfln(
		"texture_baker:   format=%s colour=%s mips=%d max_size=%d",
		imp.format, imp.colour, imp.mips, imp.max_size,
	)
}

@(private)
texture_import_pack_active :: proc(imp: ^Texture_Import_CLI) -> bool {
	for channel in 0 ..< 4 {
		if !imp.pack_set[channel] do continue
		if !texture_import_same_path(imp.pack_path[channel], imp.source) ||
		   int(imp.pack_channel[channel]) != channel {
			return true
		}
	}
	return false
}

@(private)
texture_import_explicit_format :: proc(name: string) -> (u32, bool) {
	switch name {
	case "rgba8": return BTEX_FORMAT_RGBA8, true
	case "bc1":   return BTEX_FORMAT_BC1, true
	case "bc7":   return BTEX_FORMAT_BC7, true
	case "bc5":   return BTEX_FORMAT_BC5, true
	}
	return BTEX_FORMAT_RGBA8, false
}

// bake_texture_import runs the single-texture mode. It writes one .btex and
// never emits a .bmat, so importing a texture does not disturb the material
// container.
@(private)
bake_texture_import :: proc(cli: ^Baker_CLI, ap: ^Core.Asset_Pipeline_Settings) -> bool {
	imp := &cli.import_spec
	name := texture_import_name(imp)
	slot := texture_import_slot(name)

	if mk_err := os.make_directory_all(imp.output_dir); mk_err != nil {
		fmt.eprintfln("texture_baker: cannot create output dir %s: %v", imp.output_dir, mk_err)
		return false
	}
	texture_import_print_plan(imp, name)

	ext := strings.to_lower(filepath.ext(imp.source), context.temp_allocator)
	if ext == ".ktx2" {
		img, load_res := ktx2_load(imp.source, context.allocator)
		if load_res.error != .None {
			fmt.eprintfln("texture_baker: %s: %v", imp.source, load_res.message)
			return false
		}
		defer ktx2_destroy(&img, context.allocator)

		if img.format == .BC7 || img.format == .BC5 {
			return texture_import_bake_ktx2_compressed(imp, ap, &img, name)
		}
		if img.format != .RGBA8 && img.format != .BGRA8 {
			fmt.eprintfln("texture_baker: %s: unsupported KTX2 payload", imp.source)
			return false
		}
		pixels, ok := ktx2_decode_level0_rgba8(&img, context.allocator)
		if !ok {
			fmt.eprintfln("texture_baker: %s: could not decode the KTX2 level", imp.source)
			return false
		}
		return texture_import_bake_rgba(imp, ap, pixels, img.width, img.height, slot, name)
	}

	pixels, width, height, res := decode_image_rgba8(imp.source, context.allocator)
	if res.error != .None {
		delete(pixels)
		fmt.eprintfln("texture_baker: primary source %s: %v", imp.source, res.message)
		return false
	}
	return texture_import_bake_rgba(imp, ap, pixels, width, height, slot, name)
}

// texture_import_bake_rgba is the shared pixel path: pack, clamp, mip, encode
// and write. It takes ownership of `primary`.
@(private)
texture_import_bake_rgba :: proc(
	imp: ^Texture_Import_CLI,
	ap: ^Core.Asset_Pipeline_Settings,
	primary: [dynamic]u8,
	in_width, in_height: u32,
	slot: int,
	name: string,
) -> bool {
	defer delete(primary)
	if in_width == 0 || in_height == 0 {
		fmt.eprintln("texture_baker: the source image has a zero dimension")
		return false
	}
	width, height := in_width, in_height

	working: [dynamic]u8
	if texture_import_pack_active(imp) {
		packed, ok := texture_import_compose_packed(imp, primary[:], width, height, context.allocator)
		if !ok do return false
		working = packed
	} else {
		working = make([dynamic]u8, len(primary), context.allocator)
		copy(working[:], primary[:])
	}
	defer { delete(working) }

	max_size := imp.max_size
	if max_size == 0 do max_size = Core.texture_max_size_for_slot(ap, slot)
	if width > max_size || height > max_size {
		fmt.printf("texture_baker: %s exceeds max_texture_size=%d; clamping\n", name, max_size)
		clamped_w, clamped_h := max_size, max_size
		if width >= height {
			clamped_w = max_size
			clamped_h = max(u32(height) * max_size / max(u32(width), 1), 1)
		} else {
			clamped_h = max_size
			clamped_w = max(u32(width) * max_size / max(u32(height), 1), 1)
		}
		clamped, cw, ch := clamp_rgba8(working, width, height, clamped_w, clamped_h)
		delete(working)
		working, width, height = clamped, cw, ch
	}

	if slot == int(Texture_Slot.Normal) && ap.normal_map_green_flip {
		flip_normal_green(working[:])
	}

	mip_count := mip_count_for(width, height)
	if imp.mips == 0 || (imp.mips == -1 && !ap.generate_mips) do mip_count = 1

	mip_chain: [dynamic]u8
	defer delete(mip_chain)
	mip_chain_rgba8(working[:], width, height, mip_count, &mip_chain, context.allocator)

	has_alpha := image_has_alpha(working[:])
	format := u32(BTEX_FORMAT_RGBA8)
	switch imp.format {
	case "", "project":
		plan, _ := texture_encode_plan(slot, ap, has_alpha)
		format = plan.format
	case "rgba8":
		format = BTEX_FORMAT_RGBA8
	case "bc1":
		format = BTEX_FORMAT_BC1
	case "bc7":
		format = BTEX_FORMAT_BC7
	case "bc5":
		format = BTEX_FORMAT_BC5
	}

	if format != BTEX_FORMAT_RGBA8 {
		encoded: [dynamic]u8
		defer delete(encoded)
		prev_offset := 0
		for level in 0 ..< mip_count {
			w, h := mip_dimensions(width, height, u32(level))
			level_bytes := int(w) * int(h) * 4
			level_data := mip_chain[prev_offset:prev_offset + level_bytes]
			expected_level := int(btex_mip_storage_size(w, h, format))
			before := len(encoded)

			switch format {
			case u32(BTEX_FORMAT_BC7):
				bc7_encode_blocks(level_data, int(w), int(h), &encoded, context.allocator)
			case u32(BTEX_FORMAT_BC1):
				bc1_encode_blocks(level_data, int(w), int(h), &encoded, context.allocator)
			case:
				r, g := split_rgba_into_channels(level_data, w, h, context.allocator)
				defer delete(r)
				defer delete(g)
				bc5_encode_blocks(r[:], g[:], int(w), int(h), &encoded, context.allocator)
			}

			produced := len(encoded) - before
			if produced != expected_level {
				fmt.eprintfln(
					"texture_baker: %s: mip %d produced %d bytes, expected %d (%dx%d %s)",
					name, level, produced, expected_level, w, h, btex_format_name(format),
				)
				return false
			}
			prev_offset += level_bytes
		}
		clear(&mip_chain)
		append_elems(&mip_chain, ..encoded[:])
	}

	sampler := texture_import_sampler(imp, mip_count)
	srgb := texture_import_srgb(imp, ap, slot)
	return texture_import_write_btex(
		name, format, width, height, mip_count, mip_chain[:], sampler, srgb, imp.output_dir,
	)
}

// texture_import_compose_packed builds the output RGBA8 level from four
// per-channel sources. A channel with no override reads the matching channel
// of `primary`. Sources with different dimensions are box-resampled to the
// primary size.
@(private)
texture_import_compose_packed :: proc(
	imp: ^Texture_Import_CLI,
	primary: []u8,
	width, height: u32,
	allocator := context.allocator,
) -> (packed: [dynamic]u8, ok: bool) {
	packed = make([dynamic]u8, int(width) * int(height) * 4, allocator)

	extra_paths: [4]string
	extra_pixels: [4][dynamic]u8
	extra_count := 0
	defer {
		for i in 0 ..< extra_count do delete(extra_pixels[i])
	}

	for channel in 0 ..< 4 {
		path := imp.source
		src_channel := channel
		if imp.pack_set[channel] && len(imp.pack_path[channel]) > 0 {
			path = imp.pack_path[channel]
			src_channel = int(imp.pack_channel[channel])
		}
		if src_channel < 0 || src_channel > 3 {
			fmt.eprintfln(
				"texture_baker: channel %s has invalid source channel %d",
				texture_import_channel_name(channel), src_channel,
			)
			delete(packed)
			return {}, false
		}

		src := primary
		if !texture_import_same_path(path, imp.source) {
			index := -1
			for i in 0 ..< extra_count {
				if texture_import_same_path(extra_paths[i], path) {
					index = i
					break
				}
			}
			if index < 0 {
				if extra_count >= len(extra_pixels) {
					fmt.eprintln("texture_baker: too many distinct channel sources")
					delete(packed)
					return {}, false
				}
				pixels, w, h, res := decode_image_rgba8(path, allocator)
				if res.error != .None {
					delete(pixels)
					fmt.eprintfln(
						"texture_baker: channel %s source %s:%s: %v",
						texture_import_channel_name(channel),
						path,
						texture_import_channel_name(src_channel),
						res.message,
					)
					delete(packed)
					return {}, false
				}
				if w != width || h != height {
					resized, _, _ := clamp_rgba8(pixels, w, h, width, height)
					delete(pixels)
					pixels = resized
				}
				extra_paths[extra_count] = path
				extra_pixels[extra_count] = pixels
				index = extra_count
				extra_count += 1
			}
			src = extra_pixels[index][:]
		}

		for i in 0 ..< int(width) * int(height) {
			packed[i * 4 + channel] = src[i * 4 + src_channel]
		}
	}
	return packed, true
}

// texture_import_bake_ktx2_compressed writes a BC7/BC5 KTX2 straight through.
// Re-encoding or channel packing would need a full block decoder/transcoder, so
// those combinations are rejected instead of guessed at.
@(private)
texture_import_bake_ktx2_compressed :: proc(
	imp: ^Texture_Import_CLI,
	ap: ^Core.Asset_Pipeline_Settings,
	img: ^KTX2_Image,
	name: string,
) -> bool {
	if texture_import_pack_active(imp) {
		fmt.eprintln(
			"texture_baker: channel packing needs an uncompressed source; export the KTX2 as PNG",
		)
		return false
	}

	input_format := u32(BTEX_FORMAT_BC7)
	if img.format == .BC5 do input_format = BTEX_FORMAT_BC5

	if imp.format != "" && imp.format != "project" {
		explicit, ok := texture_import_explicit_format(imp.format)
		if !ok || explicit != input_format {
			fmt.eprintfln(
				"texture_baker: %s is %s; export PNG/JPEG to bake a different format",
				imp.source, btex_format_name(input_format),
			)
			return false
		}
	}

	mip_on := true
	if imp.mips == 0 do mip_on = false
	if imp.mips == -1 do mip_on = ap.generate_mips
	level_count := img.level_count
	if !mip_on || level_count < 1 do level_count = 1

	max_size := imp.max_size
	if max_size == 0 do max_size = Core.texture_max_size_for_slot(ap, texture_import_slot(name))
	if img.width > max_size || img.height > max_size {
		fmt.printf(
			"texture_baker: %s is %dx%d (over max_texture_size=%d); compressed KTX2 is kept at full size\n",
			name, img.width, img.height, max_size,
		)
	}

	mip_chain: [dynamic]u8
	defer delete(mip_chain)
	w, h := img.width, img.height
	for level in 0 ..< level_count {
		expected := btex_mip_storage_size(w, h, input_format)
		entry := img.levels[level]
		if entry.length < int(expected) {
			fmt.eprintfln("texture_baker: %s: KTX2 level %d is too short", name, level)
			return false
		}
		append_elems(&mip_chain, ..img.data[entry.offset:entry.offset + int(expected)])
		w = max(w / 2, 1)
		h = max(h / 2, 1)
	}

	srgb := false
	switch imp.colour {
	case "srgb":   srgb = true
	case "linear": srgb = false
	case:          srgb = img.srgb
	}
	// BC5 has no sRGB variant, so the flag is meaningless for normal maps.
	if input_format == BTEX_FORMAT_BC5 do srgb = false

	sampler := texture_import_sampler(imp, u32(level_count))
	return texture_import_write_btex(
		name, input_format, img.width, img.height, u32(level_count),
		mip_chain[:], sampler, srgb, imp.output_dir,
	)
}

@(private)
texture_import_sampler :: proc(imp: ^Texture_Import_CLI, mip_count: u32) -> BTEX_Sampler {
	sampler := BTEX_SAMPLER_DEFAULT
	sampler.min_filter     = imp.min_filter
	sampler.mag_filter     = imp.mag_filter
	sampler.mipmap_mode    = imp.mipmap_mode
	sampler.address_u      = imp.address_u
	sampler.address_v      = imp.address_v
	sampler.address_w      = imp.address_v
	sampler.max_anisotropy = clamp(imp.anisotropy, 1.0, 16.0)
	sampler.max_lod        = f32(max(mip_count, 1) - 1)
	return sampler
}

@(private)
texture_import_srgb :: proc(
	imp: ^Texture_Import_CLI,
	ap: ^Core.Asset_Pipeline_Settings,
	slot: int,
) -> bool {
	switch imp.colour {
	case "srgb":   return true
	case "linear": return false
	}
	if slot == int(Texture_Slot.Normal) do return false
	return ap.colour_space == .sRGB
}

@(private)
texture_import_write_btex :: proc(
	name: string,
	format: u32,
	width, height, mip_count: u32,
	mip_chain: []u8,
	sampler: BTEX_Sampler,
	srgb: bool,
	out_dir: string,
) -> bool {
	mip_entries := make([dynamic]BTEX_Mip_Entry, 0, int(mip_count), context.allocator)
	defer delete(mip_entries)

	cursor: u32 = 0
	for level in 0 ..< mip_count {
		w, h := mip_dimensions(width, height, level)
		size := btex_mip_storage_size(w, h, format)
		append(&mip_entries, BTEX_Mip_Entry {
			width           = w,
			height          = h,
			offset          = cursor,
			size            = size,
			block_row_pitch = (w + 3) / 4 * btex_bytes_per_block(format),
			reserved        = 0,
		})
		cursor += size
	}

	hdr_info := BTEX_Header_Info {
		width           = width,
		height          = height,
		mip_count       = mip_count,
		format          = format,
		bytes_per_block = btex_bytes_per_block(format),
		reserved        = 0,
	}

	out_path, _ := filepath.join({out_dir, fmt.tprintf("%s.btex", name)}, context.allocator)
	defer delete(out_path)

	res := btex_write_to_file(
		out_path, hdr_info, sampler, name, mip_chain, mip_entries[:], srgb, false,
	)
	if res.error != .None {
		fmt.eprintfln("texture_baker: write %s failed: %v", out_path, res.message)
		return false
	}

	fmt.printfln(
		"[ok] imported %s -> %s (%dx%d, %d mip(s), %s)",
		filepath.base(out_path), out_path, width, height, mip_count, btex_format_name(format),
	)
	return true
}
