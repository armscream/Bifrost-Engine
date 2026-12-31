// Engine/src/Tools/texture_baker/main.odin
//
// Offline PNG -> .btex / .bmat baker for BF_GPU.
//
// Usage:
//
//     texture_baker <gltf_dir> <output_dir>
//
//   gltf_dir  - the source GLTF directory. The baker reads every
//               PNG file in `<gltf_dir>/textures/` and writes one
//               .btex per PNG plus one .bmat that groups them by
//               the slot-suffix naming convention (see below).
//
//   output_dir - target directory. The baker writes:
//                  <output_dir>/textures/<name>.btex
//                  <output_dir>/materials/materials.bmat
//
// Naming convention (case-insensitive filename suffix):
//
//   <name>_baseColor.png          -> base_color slot
//   <name>_normal.png             -> normal slot (BC5)
//   <name>_metallicRoughness.png -> metallic_roughness slot
//   <name>_emissive.png           -> emissive slot
//   <name>_occlusion.png          -> occlusion slot
//
// A single `<name>` can have any subset of these suffixes; missing
// slots are left empty in the emitted material. Material records
// that share the same `<name>` collapse into one .bmat entry.
//
// Texture compression defaults come from
// Project/config/project.toml -> [asset_pipeline]:
//
//   texture_compression = None   -> .btex stores raw RGBA8
//   texture_compression = BC     -> baseColor/emissive/orm = BC7,
//                                   normal = BC5
//   texture_compression = ASTC   -> fall back to BC (no encoder yet)
//   texture_compression = ETC2   -> fall back to BC (no encoder yet)
//
// Mip generation follows [asset_pipeline].generate_mips:
//   true  -> full chain down to 1x1
//   false -> single level
//
// Max dimension is clamped to [asset_pipeline].max_texture_size
// (largest side resampled down with the box filter in mipgen.odin).
//
// The project settings path is passed explicitly with `--project <path>`;
// the tool never scans the working directory for a TOML file.
//
// Single-texture import (used by the editor's Asset > Import Texture):
//
//     texture_baker --import-texture --source <png|jpg|jpeg|ktx2> \
//         --out <dir> --name <name> [--format project|rgba8|bc7|bc5] \
//         [--colour auto|linear|srgb] [--mips auto|on|off] \
//         [--max-size N] [--min-filter nearest|linear] \
//         [--mag-filter nearest|linear] [--mipmap-mode nearest|linear] \
//         [--wrap-u repeat|mirror|clamp|border] [same for --wrap-v] \
//         [--anisotropy F] [--project <project.toml>] \
//         [--pack <r|g|b|a> <source> <r|g|b|a>]...
//
// In this mode one .btex is written to <out>/<name>.btex and no .bmat is
// emitted. `--pack` maps one output channel to a channel of another source,
// which is what the editor's channel-packing rows drive. KTX2 input is
// accepted uncompressed (RGBA8/BGRA8) or as BC7/BC5 blocks; compressed blocks
// are written through as-is, so channel packing and re-encoding require a PNG.

package main

import "core:c"
import "core:fmt"
import "core:hash"
import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import stbi "vendor:stb/image"

import Core       "../../Core"
import ProjectIO "../../Core/Project_IO"
import formats    "../../Shared/Asset_Formats"

Texture_Slot :: enum {
	Base_Color,
	Normal,
	Metallic_Roughness,
	Emissive,
	Occlusion,
	Thermal_Mask,
}

SLOT_FILE_SUFFIX := [Texture_Slot]string {
	.Base_Color         = "_baseColor",
	.Normal             = "_normal",
	.Metallic_Roughness = "_metallicRoughness",
	.Emissive           = "_emissive",
	.Occlusion          = "_occlusion",
	.Thermal_Mask       = "_thermalMask",
}

// ============================================================================
// CLI
// ============================================================================

Baker_CLI :: struct {
	gltf_dir:   string,
	output_dir: string,
	// project_toml is the explicit path to the project configuration.
	// Empty means "use the compile-time defaults" (the tool warns).
	project_toml: string,
	// merge keeps the materials already in <output_dir>/materials/materials.bmat
	// and appends/replaces only the names cooked by this run. Without it the
	// container is rewritten from this scene alone (the historical behaviour).
	// A cook with no textures does not replace an existing textured entry with
	// the same name, so an animation-only glTF cannot erase an art material.
	merge: bool,
	// import_texture selects the single-texture import mode. The editor uses it
	// for Asset > Import Texture: one source image (or a channel-packed set) is
	// written as one .btex with explicit sampler and compression overrides.
	// The positional glTF-directory arguments are not used in this mode.
	import_texture: bool,
	import_spec:    Texture_Import_CLI,
}

parse_cli :: proc(args: []string) -> (Baker_CLI, bool) {
	cli: Baker_CLI
	cli.import_spec = texture_import_cli_defaults()
	positional: [dynamic]string
	defer delete(positional)

	i := 0
	for i < len(args) {
		arg := args[i]
		if arg == "--project" {
			value, ok := cli_value(args, &i, arg)
			if !ok do return cli, false
			cli.project_toml = value
			continue
		}
		if arg == "--merge" {
			cli.merge = true
			i += 1
			continue
		}
		if arg == "--import-texture" {
			cli.import_texture = true
			i += 1
			continue
		}
		if cli.import_texture {
			switch arg {
			case "--source":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				cli.import_spec.source = value
				continue
			case "--out":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				cli.import_spec.output_dir = value
				continue
			case "--name":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				cli.import_spec.name = value
				continue
			case "--format":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				cli.import_spec.format = value
				continue
			case "--colour", "--color":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				cli.import_spec.colour = value
				continue
			case "--mips":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				mips, valid := texture_import_parse_mips(value)
				if !valid {
					fmt.eprintfln("texture_baker: --mips must be auto/on/off, got %q", value)
					return cli, false
				}
				cli.import_spec.mips = mips
				continue
			case "--max-size":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				if size, valid := strconv.parse_uint(value); valid {
					cli.import_spec.max_size = u32(size)
				} else {
					fmt.eprintfln("texture_baker: --max-size needs an integer, got %q", value)
					return cli, false
				}
				continue
			case "--min-filter":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				filter, valid := texture_import_parse_filter(value)
				if !valid {
					fmt.eprintfln("texture_baker: --min-filter must be nearest/linear, got %q", value)
					return cli, false
				}
				cli.import_spec.min_filter = filter
				continue
			case "--mag-filter":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				filter, valid := texture_import_parse_filter(value)
				if !valid {
					fmt.eprintfln("texture_baker: --mag-filter must be nearest/linear, got %q", value)
					return cli, false
				}
				cli.import_spec.mag_filter = filter
				continue
			case "--mipmap-mode":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				filter, valid := texture_import_parse_filter(value)
				if !valid {
					fmt.eprintfln("texture_baker: --mipmap-mode must be nearest/linear, got %q", value)
					return cli, false
				}
				cli.import_spec.mipmap_mode = filter
				continue
			case "--wrap-u":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				wrap, valid := texture_import_parse_wrap(value)
				if !valid {
					fmt.eprintfln("texture_baker: --wrap-u must be repeat/mirror/clamp/border, got %q", value)
					return cli, false
				}
				cli.import_spec.address_u = wrap
				continue
			case "--wrap-v":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				wrap, valid := texture_import_parse_wrap(value)
				if !valid {
					fmt.eprintfln("texture_baker: --wrap-v must be repeat/mirror/clamp/border, got %q", value)
					return cli, false
				}
				cli.import_spec.address_v = wrap
				continue
			case "--anisotropy":
				value, ok := cli_value(args, &i, arg)
				if !ok do return cli, false
				if aniso, valid := strconv.parse_f32(value); valid {
					cli.import_spec.anisotropy = aniso
				} else {
					fmt.eprintfln("texture_baker: --anisotropy needs a number, got %q", value)
					return cli, false
				}
				continue
			case "--pack":
				if i + 3 >= len(args) {
					fmt.eprintln("texture_baker: --pack needs <out_channel> <path> <src_channel>")
					return cli, false
				}
				out_channel, out_ok := texture_import_parse_channel(args[i + 1])
				src_channel, src_ok := texture_import_parse_channel(args[i + 3])
				if !out_ok || !src_ok {
					fmt.eprintln("texture_baker: --pack channels must be r/g/b/a")
					return cli, false
				}
				cli.import_spec.pack_path[out_channel] = args[i + 2]
				cli.import_spec.pack_channel[out_channel] = u8(src_channel)
				cli.import_spec.pack_set[out_channel] = true
				i += 4
				continue
			}
		}
		if strings.has_prefix(arg, "-") {
			fmt.eprintfln("texture_baker: unknown option %q", arg)
			return cli, false
		}
		append(&positional, arg)
		i += 1
	}

	if cli.import_texture {
		if !texture_import_cli_validate(&cli.import_spec) do return cli, false
		return cli, true
	}

	if len(positional) < 2 {
		fmt.eprintln("usage: texture_baker <gltf_dir> <output_dir> [--project <project.toml>] [--merge]")
		return cli, false
	}
	cli.gltf_dir   = positional[0]
	cli.output_dir = positional[1]
	return cli, true
}

// cli_value reads the value that follows a flag and advances past both.
@(private)
cli_value :: proc(args: []string, i: ^int, flag: string) -> (string, bool) {
	if i^ + 1 >= len(args) {
		fmt.eprintfln("texture_baker: %s needs a value", flag)
		return "", false
	}
	value := args[i^ + 1]
	i^ += 2
	return value, true
}

// ============================================================================
// Project settings
// ============================================================================

// load_asset_pipeline_settings loads the project configuration and
// returns the merged asset pipeline view. The project path must be
// supplied explicitly; the tool never scans the working directory.
load_asset_pipeline_settings :: proc(project_toml: string) -> ^Core.Asset_Pipeline_Settings {
	if len(project_toml) == 0 {
		fmt.eprintln("texture_baker: no --project path given; using the built-in defaults")
		ProjectIO.inject_default_project_settings()
		return Core.asset_pipeline_settings_get()
	}
	if !ProjectIO.load_project_settings(project_toml) {
		fmt.eprintfln("texture_baker: could not load %s; using the built-in defaults", project_toml)
		ProjectIO.inject_default_project_settings()
		return Core.asset_pipeline_settings_get()
	}
	return Core.asset_pipeline_settings_get()
}

// ============================================================================
// Grouping
// ============================================================================

// Material_Group is one material destined for materials.bmat.
//
// When a scene .gltf/.glb is present the baker builds one group per glTF
// material, carrying its PBR scalars and flags. Without one it falls back
// to grouping the PNGs by their `<name>_slot` suffix, in which case the
// scalars keep their defaults.
Material_Group :: struct {
	name:               string,
	// texture_paths holds the cooked, relative .btex name per slot
	// ("textures/<stem>.btex"); "" = no texture in this slot.
	texture_paths:      [len(SLOT_FILE_SUFFIX)]string,
	base_color_factor:  [4]f32,
	emissive_factor:    [3]f32,
	emissive_strength:  f32,
	metallic_factor:    f32,
	roughness_factor:   f32,
	occlusion_strength: f32,
	double_sided:       bool,
	alpha_mode:         int, // 0 OPAQUE, 1 MASK, 2 BLEND (glTF values)
	alpha_to_coverage:  bool,
}

material_group_default :: proc(name: string) -> Material_Group {
	return Material_Group {
		name               = name,
		base_color_factor  = {1, 1, 1, 1},
		emissive_factor    = {0, 0, 0},
		emissive_strength  = 1,
		metallic_factor    = 1,
		roughness_factor   = 1,
		occlusion_strength = 1,
		alpha_mode         = 0,
		alpha_to_coverage  = false,
	}
}

// group_textures walks `<dir>` (a .gltf's textures/ subdirectory)
// and assembles Material_Group records based on the slot-suffix
// naming convention. This is the fallback used when the scene has no
// readable .gltf/.glb; the glTF material reader is authoritative.
//
// A PNG that does not match any known suffix is baked as a base-colour
// texture but does not become a material (the glTF path would supply
// the real material list).
group_textures :: proc(dir: string, allocator := context.allocator) -> ([]Material_Group, []string) {
	groups := make(map[string]^Material_Group, allocator)
	defer delete(groups)
	free_pngs := make([dynamic]string, allocator)
	defer delete(free_pngs)

	entries, err := os.read_directory_by_path(dir, -1, allocator)
	if err != nil {
		fmt.eprintf("texture_baker: cannot read %s: %v\n", dir, err)
		return nil, nil
	}
	defer {
		for e in entries do os.file_info_delete(e, allocator)
		delete(entries, allocator)
	}

	for e in entries {
		if e.type != .Regular do continue
		ext := strings.to_lower(filepath.ext(e.name))
		if ext != ".png" && ext != ".jpg" && ext != ".jpeg" do continue

		stem := e.name[:len(e.name) - len(ext)]
		full, _ := filepath.join({dir, e.name}, allocator)
		slot, prefix, matched := match_slot_suffix(stem)

		if !matched {
			append(&free_pngs, full)
			continue
		}

		// Get-or-create the group keyed by `prefix`.
		g, present := groups[prefix]
		if !present {
			new_g := new(Material_Group, allocator)
			// `prefix` borrows the directory entry name, which
			// os.file_info_delete frees at the end of this proc. Clone it:
			// the material name is written to the .bmat much later, and the
			// runtime resolves per-mesh materials by this exact string.
			new_g^ = material_group_default(strings.clone(prefix, allocator))
			g = new_g
			groups[prefix] = g
		}
		btex_name, _ := filepath.join(
			{"textures", fmt.tprintf("%s.btex", strings.trim_suffix(e.name, ".png"))},
			allocator,
		)
		g.texture_paths[slot] = btex_name
	}

	out := make([dynamic]Material_Group, allocator)
	for _, g in groups {
		append(&out, g^)
		free(g)
	}
	// Sort alphabetically by name for deterministic output.
	for i in 0..<len(out) {
		for j in i + 1..<len(out) {
			if out[j].name < out[i].name {
				out[i], out[j] = out[j], out[i]
			}
		}
	}
	return out[:], free_pngs[:]
}

// match_slot_suffix inspects `stem` (filename without .png) and
// returns (slot_index, prefix_without_suffix, matched).
match_slot_suffix :: proc(stem: string) -> (int, string, bool) {
	lower := strings.to_lower(stem)
	for slot in Texture_Slot {
		suffix := SLOT_FILE_SUFFIX[slot]
		if strings.has_suffix(lower, strings.to_lower(suffix)) {
			prefix := stem[:len(stem) - len(suffix)]
			return int(slot), prefix, true
		}
	}
	return -1, "", false
}

// ============================================================================
// PNG -> .btex
// ============================================================================

Bake_Texture_Result :: enum {
	OK,
	Skipped,
	Failed,
}

// Texture_Encode_Plan is the encoding decision for one texture.
Texture_Encode_Plan :: struct {
	// format is the BTEX_FORMAT_* value written into the header.
	format: u32,
	// block_format is true when the payload is block compressed (the
	// mip chain holds BC blocks instead of RGBA8 texels).
	block_format: bool,
}

// texture_encode_plan maps the project settings plus the texture slot onto
// the encoding the baker uses.
//
//   texture_compression = None        -> raw RGBA8
//   texture_compression = BC, normal  -> BC5 (R = X, G = Y)
//   texture_compression = BC, alpha   -> BC7 (smooth alpha)
//   texture_compression = BC, opaque  -> BC1 (half the VRAM of BC7)
//   texture_compression = ASTC/ETC2   -> no in-tree encoder; falls back to BC
//
// BC1 is the default for opaque colour / ORM / emissive because it is the
// low-VRAM choice for open world. Hero / close-up textures pass has_alpha or
// override the encoder per asset (BC7) from the import dialog.
//
// texture_encoder = None forces the raw RGBA8 debug path. The second return
// value is a note the caller may report; it is empty when the plan matches the
// settings exactly.
texture_encode_plan :: proc(
	slot: int,
	ap: ^Core.Asset_Pipeline_Settings,
	has_alpha := false,
) -> (plan: Texture_Encode_Plan, note: string) {
	plan.format = u32(BTEX_FORMAT_RGBA8)
	plan.block_format = false

	if ap == nil do return plan, ""

	if ap.texture_compression == .None {
		return plan, ""
	}
	if ap.texture_encoder == .None {
		return plan, "texture_encoder = None: writing raw RGBA8"
	}

	switch ap.texture_compression {
	case .BC:
		// fall through to the BC encoder below
	case .ASTC:
		note = "no in-tree ASTC encoder: falling back to BC"
	case .ETC2:
		note = "no in-tree ETC2 encoder: falling back to BC"
	case .None:
		return plan, ""
	}

	switch {
	case slot == int(Texture_Slot.Normal):
		plan.format = u32(BTEX_FORMAT_BC5)
	case has_alpha:
		plan.format = u32(BTEX_FORMAT_BC7)
	case:
		plan.format = u32(BTEX_FORMAT_BC1)
	}
	plan.block_format = true
	return plan, note
}

// btex_format_name returns a human readable name for a BTEX format id.
btex_format_name :: proc(format: u32) -> string {
	switch format {
	case u32(BTEX_FORMAT_RGBA8): return "RGBA8"
	case u32(BTEX_FORMAT_BC1):   return "BC1"
	case u32(BTEX_FORMAT_BC7):   return "BC7"
	case u32(BTEX_FORMAT_BC5):   return "BC5"
	}
	return "unknown"
}

// image_has_alpha reports whether any texel is not fully opaque. Opaque maps
// stay on the small BC1 path; anything with an alpha edge keeps BC7 so the
// cutout does not band.
image_has_alpha :: proc(rgba: []u8) -> bool {
	for i := 3; i < len(rgba); i += 4 {
		if rgba[i] != 255 do return true
	}
	return false
}

// flip_normal_green mirrors the green channel of every texel. The glTF
// convention stores the tangent-space Y axis in green; assets authored
// against the DirectX convention store -Y there.
flip_normal_green :: proc(rgba: []u8) {
	pixels := len(rgba) / 4
	for i in 0..<pixels {
		rgba[i * 4 + 1] = u8(255 - int(rgba[i * 4 + 1]))
	}
}

// bake_png_to_btex reads `image_path`, decodes to RGBA8, clamps to
// max_texture_size, generates the mip chain, and writes
// `<out_dir>/textures/<name>.btex`. `slot` selects the intended
// encoding (BC5 for normals, BC7 for everything else); the runtime
// format is derived from the file header.
//
// PNG uses the in-tree decoder; JPEG goes through stb_image so a glTF
// scene that ships JPEG textures cooks without an external conversion.
decode_image_rgba8 :: proc(
	image_path: string,
	allocator := context.allocator,
) -> (pixels: [dynamic]u8, width, height: u32, result: PNG_Result) {
	ext := strings.to_lower(filepath.ext(image_path))
	if ext == ".ktx2" {
		img, load_res := ktx2_load(image_path, allocator)
		if load_res.error != .None {
			result.error   = .Unsupported
			result.message = load_res.message
			return
		}
		defer ktx2_destroy(&img, allocator)
		if img.format != .RGBA8 && img.format != .BGRA8 {
			result.error   = .Unsupported
			result.message = "compressed KTX2 can only be imported as-is, without channel packing or re-encoding"
			return
		}
		decoded, decoded_ok := ktx2_decode_level0_rgba8(&img, allocator)
		if !decoded_ok {
			result.error   = .Unsupported
			result.message = "could not decode the KTX2 RGBA8 level"
			return
		}
		pixels = decoded
		width  = img.width
		height = img.height
		return
	}
	if ext == ".jpg" || ext == ".jpeg" {
		cpath := strings.clone_to_cstring(image_path, context.temp_allocator)
		w, h, channels: c.int
		data := stbi.load(cpath, &w, &h, &channels, 4)
		if data == nil || w <= 0 || h <= 0 {
			result.error = .IO_Error
			result.message = fmt.tprintf("stbi load %q failed", image_path)
			return
		}
		defer stbi.image_free(data)
		width = u32(w)
		height = u32(h)
		count := int(width) * int(height) * 4
		pixels = make([dynamic]u8, count, count, allocator)
		mem.copy(raw_data(pixels), data, count)
		return
	}
	return png_decode_rgba8(image_path, allocator)
}

bake_png_to_btex :: proc(
	png_path, name: string,
	slot: int,
	ap: ^Core.Asset_Pipeline_Settings,
	out_dir: string,
) -> Bake_Texture_Result {
	pixels, width, height, res := decode_image_rgba8(png_path, context.allocator)
	if res.error != .None {
		delete(pixels)
		fmt.eprintf("texture_baker: %s: %v\n", png_path, res.message)
		return .Failed
	}
	if width == 0 || height == 0 {
		delete(pixels)
		fmt.eprintf("texture_baker: %s: decoder returned no pixels\n", png_path)
		return .Failed
	}

	// Clamp dimensions. When a clamp happens we free the decode buffer and take
	// ownership of the downsampled copy; the single defer below then frees
	// whichever buffer `pixels` ends up owning. (An earlier `defer delete`
	// inside this block freed the clamped buffer while the mip chain still read
	// it, which faulted on any texture larger than max_texture_size.)
	max_size := Core.texture_max_size_for_slot(ap, slot)
	global_max := max(ap.max_texture_size, 1)
	over_limit := width > max_size || height > max_size
	// Only textures over the GLOBAL limit become virtual textures. A secondary
	// slot over its own smaller cap still clamps, so a per-slot cap is never
	// defeated by keeping the full-resolution image around.
	over_global := width > global_max || height > global_max
	virtual_texture := ap.virtual_textures && over_global
	if over_limit && !virtual_texture {
		fmt.printf("texture_baker: %s exceeds max_texture_size=%d; clamping\n", name, max_size)
		clamped_w, clamped_h := u32(max_size), u32(max_size)
		if width >= height {
			clamped_w = max_size
			clamped_h = max(u32(height) * max_size / max(u32(width), 1), 1)
		} else {
			clamped_h = max_size
			clamped_w = max(u32(width) * max_size / max(u32(height), 1), 1)
		}
		clamped, cw, ch := clamp_rgba8(pixels, width, height, clamped_w, clamped_h)
		delete(pixels)
		pixels, width, height = clamped, cw, ch
	}
	defer delete(pixels)

	// Normal map convention. glTF stores the tangent space with +Y up in
	// the green channel; some authoring tools ship the opposite. The
	// project setting decides which convention the baked texture uses.
	if slot == int(Texture_Slot.Normal) && ap.normal_map_green_flip {
		flip_normal_green(pixels[:])
	}

	// Build the mip chain (RGBA8 levels).
	mip_count := mip_count_for(width, height)
	if !ap.generate_mips {
		mip_count = 1
	}

	mip_chain: [dynamic]u8
	defer delete(mip_chain)
	mip_chain_rgba8(pixels[:], width, height, mip_count, &mip_chain, context.allocator)

	// Determine the encoding from the project settings. Normal maps use BC5
	// (R = X, G = Y); opaque colour / ORM / emissive use BC1; anything with an
	// alpha edge uses BC7.
	has_alpha := image_has_alpha(pixels[:])
	plan, plan_note := texture_encode_plan(slot, ap, has_alpha)
	format := plan.format

	// Per-mip encoding: BC7 / BC5 replace the RGBA8 payload in
	// `mip_chain` with their respective block bytes. The dimensions
	// of each level stay the same; the byte layout per level
	// changes.
	if plan.block_format {
		encoded: [dynamic]u8
		defer delete(encoded)
		prev_offset := 0
		for level in 0..<mip_count {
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
				fmt.eprintf(
					"texture_baker: %s: mip %d produced %d bytes, expected %d (%dx%d %s)\n",
					name, level, produced, expected_level, w, h, btex_format_name(format),
				)
				return .Failed
			}

			prev_offset += level_bytes
		}
		clear(&mip_chain)
		append_elems(&mip_chain, ..encoded[:])
	}
	_ = plan_note

	// Assemble the BTEX_Mip_Entry table.
	// Note: make([dynamic]T, n) creates len=n AND cap=n. Subsequent
	// appends would double-count, so we either pre-size the array
	// with a known final length (preferred) or push each entry then
	// assert len == mip_count.
	mip_entries := make([dynamic]BTEX_Mip_Entry, 0, int(mip_count), context.allocator)
	defer delete(mip_entries)

	cursor: u32 = 0
	for level in 0..<mip_count {
		w, h := mip_dimensions(width, height, u32(level))
		size := btex_mip_storage_size(w, h, format)
		entry := BTEX_Mip_Entry {
			width           = w,
			height          = h,
			offset          = cursor,
			size            = size,
			block_row_pitch = (w + 3) / 4 * btex_bytes_per_block(format),
			reserved        = 0,
		}
		append(&mip_entries, entry)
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

	sampler := BTEX_SAMPLER_DEFAULT
	// Allow the hardware to sample the baked chain; the default 0 would
	// pin every lookup to mip 0 and alias badly at distance.
	sampler.max_lod = f32(max(mip_count, 1) - 1)

	out_path, _ := filepath.join({out_dir, "textures", fmt.tprintf("%s.btex", name)}, context.allocator)
	defer delete(out_path)
	out_dir_path := filepath.dir(out_path)
	if len(out_dir_path) > 0 {
		if mk_err := os.make_directory_all(out_dir_path); mk_err != nil {
			fmt.eprintf("texture_baker: cannot create dir for %s: %v\n", out_path, mk_err)
			return .Failed
		}
	}

	srgb := slot == int(Texture_Slot.Base_Color) || slot == int(Texture_Slot.Emissive)
	wres := btex_write_to_file(out_path, hdr_info, sampler, name, mip_chain[:], mip_entries[:], srgb, virtual_texture)
	if wres.error != .None {
		fmt.eprintf("texture_baker: write %s failed: %v\n", out_path, wres.message)
		return .Failed
	}
	return .OK
}

// clamp_rgba8 box-downsamples `pixels` (RGBA8, width x height) to
// `target_w` x `target_h`. Allocates and returns a new [dynamic]u8;
// the caller owns it.
clamp_rgba8 :: proc(
	pixels: [dynamic]u8,
	width, height: u32,
	target_w, target_h: u32,
) -> ([dynamic]u8, u32, u32) {
	out := make([dynamic]u8, int(target_w) * int(target_h) * 4, context.allocator)
	for y in 0..<target_h {
		for x in 0..<target_w {
			sx := int(x) * int(width)  / max(int(target_w), 1)
			sy := int(y) * int(height) / max(int(target_h), 1)
			if sx >= int(width)  do sx = int(width)  - 1
			if sy >= int(height) do sy = int(height) - 1
			src := (sy * int(width) + sx) * 4
			dst := (int(y) * int(target_w) + int(x)) * 4
			out[dst + 0] = pixels[src + 0]
			out[dst + 1] = pixels[src + 1]
			out[dst + 2] = pixels[src + 2]
			out[dst + 3] = pixels[src + 3]
		}
	}
	return out, target_w, target_h
}

// ============================================================================
// Material optimization
// ============================================================================
//
// Materials themselves are tiny; the VRAM is in the textures they bind. Two
// cheap cook-time wins:
//   - prune a slot whose .btex is missing so the runtime never chases a
//     nonexistent asset;
//   - repoint byte-identical .btex references at one canonical path, so the
//     loader uploads a single GPU image for every duplicate. The duplicate
//     files are left on disk because a merge cook can still reference them.
// Materials that differ only by scalar factors therefore end up sharing one
// texture set (the factors stay per-material because they change shading).

texture_bytes_hash :: proc(data: []u8) -> u64 {
	return hash.fnv64a(data)
}

@(private)
optimize_material_textures :: proc(groups: []Material_Group, out_dir: string) -> (pruned, deduped: int) {
	canonical := make(map[u64]string, context.allocator)
	defer delete(canonical)

	for &g in groups {
		for slot in 0 ..< len(SLOT_FILE_SUFFIX) {
			src := g.texture_paths[slot]
			if len(src) == 0 do continue

			abs, join_err := filepath.join({out_dir, src}, context.allocator)
			if join_err != nil {
				fmt.eprintfln("[materials] dropping texture slot %q (bad path)", src)
				g.texture_paths[slot] = ""
				pruned += 1
				continue
			}
			data, read_err := os.read_entire_file(abs, context.allocator)
			delete(abs, context.allocator)
			if read_err != nil {
				fmt.eprintfln("[materials] dropping texture slot %q (missing .btex)", src)
				g.texture_paths[slot] = ""
				pruned += 1
				continue
			}

			h := texture_bytes_hash(data)
			delete(data, context.allocator)
			if canon, ok := canonical[h]; ok {
				if canon != src {
					g.texture_paths[slot] = canon
					deduped += 1
				}
			} else {
				// Borrowed from the group slice; stays valid for the whole plan.
				canonical[h] = src
			}
		}
	}
	return
}

// ============================================================================
// .bmat emission
// ============================================================================

// emit_bmat writes the master materials.bmat with one entry per
// Material_Group. When `merge` is set, the existing container is kept and
// only the names cooked by this run are appended or replaced.
emit_bmat :: proc(
	groups: []Material_Group,
	out_dir: string,
	ap: ^Core.Asset_Pipeline_Settings,
	merge := false,
	import_source := "",
) -> bool {
	materials := make([dynamic]BMAT_Material_Input, 0, 64, context.allocator)
	defer delete(materials)

	out_path, _ := filepath.join({out_dir, "materials", "materials.bmat"}, context.allocator)
	defer delete(out_path)

	// Existing container (merge mode only). The view's strings are referenced
	// by BMAT_Material_Input.name / texture_sources, so both stay alive until
	// after bmat_write_to_file below.
	existing_data: []u8
	existing_view: formats.Bmat_View
	have_existing := false
	if merge {
		if data, err := os.read_entire_file(out_path, context.allocator); err == nil {
			if view, parsed := formats.bmat_view_parse(data, context.allocator); parsed {
				existing_data = data
				existing_view = view
				have_existing = true
			} else {
				delete(data, context.allocator)
			}
		}
	}
	defer if have_existing {
		formats.bmat_view_destroy(&existing_view)
		delete(existing_data, context.allocator)
	}

	if have_existing {
		for &m, i in existing_view.materials {
			append(&materials, bmat_input_from_record(&existing_view, &m, i))
		}
	}

	for g in groups {
		mi := BMAT_Material_Input_DEFAULT
		mi.name = g.name
		mi.import_source = import_source
		for slot in 0..<len(SLOT_FILE_SUFFIX) {
			mi.texture_sources[slot] = g.texture_paths[slot]
		}
		mi.base_color_factor  = g.base_color_factor
		mi.emissive_factor    = g.emissive_factor
		mi.emissive_strength  = g.emissive_strength
		mi.metallic_factor    = g.metallic_factor
		mi.roughness_factor   = g.roughness_factor
		mi.occlusion_strength = g.occlusion_strength
		mi.double_sided       = g.double_sided
		// glTF alphaMode: 1 = MASK, 2 = BLEND.
		mi.transparent        = g.alpha_mode == 2
		mi.alpha_tested       = g.alpha_mode == 1
		mi.alpha_to_coverage  = g.alpha_to_coverage
		// Async-load hint: baseColor is the always-critical slot;
		// the rest are queued.
		async_any_slot := false
		for slot in 0..<len(SLOT_FILE_SUFFIX) {
			if len(mi.texture_sources[slot]) > 0 && slot != int(Texture_Slot.Base_Color) {
				async_any_slot = true
				break
			}
		}
		mi.async_load = async_any_slot
		_ = ap

		replaced := false
		for &existing in materials {
			if existing.name == mi.name {
				// Once a material graph exists, the graph and the baked .bmat entry
				// are the user's edit surface; a reimport of the source scene keeps
				// them. Delete the graph to regenerate the material from source.
				if merge && material_graph_exists_for(out_dir, mi.name) {
					fmt.printfln(
						"texture_baker: material %q has an editable graph; keeping the existing entry",
						mi.name,
					)
					if len(existing.import_source) == 0 do existing.import_source = mi.import_source
					replaced = true
					break
				}
				// A textureless source (typically an animation-only glTF that
				// reuses the art material's name) must not erase the textures and
				// factors a previous art cook installed. Re-cooking the same
				// material from the textured scene replaces it normally.
				if !bmat_input_has_textures(&mi) && bmat_input_has_textures(&existing) {
					fmt.eprintfln(
						"texture_baker: material %q has no textures in this cook; keeping the existing texture binding",
						mi.name,
					)
					if len(existing.import_source) == 0 do existing.import_source = mi.import_source
					replaced = true
					break
				}
				if existing != mi {
					fmt.eprintfln(
						"texture_baker: material %q collides with an existing entry; replacing it",
						mi.name,
					)
				}
				existing = mi
				replaced = true
				break
			}
		}
		if !replaced do append(&materials, mi)
	}

	out_dir_path := filepath.dir(out_path)
	if len(out_dir_path) > 0 {
		if mk_err := os.make_directory_all(out_dir_path); mk_err != nil {
			fmt.eprintf("texture_baker: cannot create dir for %s: %v\n", out_path, mk_err)
			return false
		}
	}

	res := bmat_write_to_file(out_path, materials[:], false)
	if res.error != .None {
		fmt.eprintf("texture_baker: write %s failed: %v\n", out_path, res.message)
		return false
	}
	return true
}

// bmat_input_has_textures reports whether a material input references any
// cooked texture. Used by --merge to avoid wiping an existing art material
// when a textureless animation-only source reuses its name.
@(private)
bmat_input_has_textures :: proc(mi: ^BMAT_Material_Input) -> bool {
	for source in mi.texture_sources {
		if len(source) > 0 do return true
	}
	return false
}

// bmat_input_from_record converts an on-disk material back into a writer
// input so a merge re-emits it unchanged.
bmat_input_from_record :: proc(view: ^formats.Bmat_View, m: ^formats.BMAT_Material, index: int) -> BMAT_Material_Input {
	mi := BMAT_Material_Input_DEFAULT
	mi.name = formats.bmat_material_name(view, m)
	mi.import_source = formats.bmat_material_import_source(view, index)
	for slot in 0..<BMAT_SLOT_COUNT {
		mi.texture_sources[slot] = formats.bmat_texture_source(view, m, slot)
	}
	mi.base_color_factor  = m.base_color_factor
	mi.emissive_factor    = m.emissive_factor
	mi.emissive_strength  = m.emissive_strength
	mi.metallic_factor    = m.metallic_factor
	mi.roughness_factor   = m.roughness_factor
	mi.occlusion_strength = m.occlusion_strength
	mi.subsurface_colour  = m.subsurface_colour
	mi.double_sided       = m.double_sided != 0
	mi.transparent        = m.transparent != 0
	mi.alpha_tested       = m.alpha_tested != 0
	mi.alpha_to_coverage  = m.alpha_to_coverage != 0
	mi.async_load         = m.async_load != 0
	return mi
}

// import_source_for_manifest returns the scene path stored in cooked asset
// sources. It prefers a path relative to the project root (the parent of
// config/) so a moved project still resolves its reimport source; otherwise it
// keeps the absolute path. The caller owns the result.
import_source_for_manifest :: proc(source, project_path: string) -> string {
	if len(source) == 0 do return ""
	abs_source, src_err := filepath.abs(source, context.allocator)
	if src_err != nil do return strings.clone(source, context.allocator)

	if len(project_path) > 0 {
		if abs_project, proj_err := filepath.abs(project_path, context.allocator); proj_err == nil {
			defer delete(abs_project, context.allocator)
			project_root := filepath.dir(filepath.dir(abs_project))
			if rel, rel_err := filepath.rel(project_root, abs_source, context.allocator); rel_err == nil {
				if !filepath.is_abs(rel) && rel != "." && !strings.has_prefix(rel, "..") {
					delete(abs_source, context.allocator)
					return rel
				}
				delete(rel, context.allocator)
			}
		}
	}
	return abs_source
}

// ============================================================================
// Main
// ============================================================================

main :: proc() {
	context.logger = log.create_console_logger()

	cli, ok := parse_cli(os.args[1:])
	if !ok do os.exit(2)

	ap := load_asset_pipeline_settings(cli.project_toml)
	if len(cli.project_toml) > 0 {
		fmt.printf("texture_baker: project.toml=%s\n", cli.project_toml)
	}

	if cli.import_texture {
		if !bake_texture_import(&cli, ap) do os.exit(1)
		return
	}

	textures_dir, join_err := filepath.join({cli.gltf_dir, "textures"}, context.allocator)
	defer delete(textures_dir)
	if join_err != nil {
		fmt.eprintf("texture_baker: bad textures dir %q: %v\n", textures_dir, join_err)
		os.exit(3)
	}
	// A material-only scene (generated PBR sphere grids, asset audits) has no
	// textures/ directory. That is valid: the .bmat still carries the factors
	// and flags, and the loader binds every slot as absent.
	textures_present := os.exists(textures_dir)
	if !textures_present {
		fmt.println("texture_baker: no textures directory; cooking materials without textures")
	}

	groups: []Material_Group
	// gltf_slots maps a PNG stem to its glTF-declared slot; nil means the
	// scene had no readable glTF block and suffix grouping is all we have.
	gltf_slots: map[string]int
	scene_found := false
	scene_path := ""
	defer if len(scene_path) > 0 do delete(scene_path, context.allocator)
	if found_path, found := find_scene_file(cli.gltf_dir); found {
		scene_found = true
		scene_path = found_path
		if from_gltf, from_slots, gltf_ok := groups_from_gltf(scene_path); gltf_ok {
			groups = from_gltf
			gltf_slots = from_slots
		}
	}
	defer if gltf_slots != nil {
		for stem in gltf_slots do delete(stem, context.allocator)
		delete(gltf_slots)
	}
	if len(groups) == 0 && textures_present {
		fmt.println("texture_baker: no readable glTF material block; falling back to PNG suffix grouping")
		fallback, _ := group_textures(textures_dir, context.allocator)
		groups = fallback
	}
	defer delete(groups)

	if len(groups) == 0 {
		// A scene with no material block (for example an animation-only glTF
		// cook) is a valid input: leave the existing material container or
		// sidecars untouched instead of failing the cook.
		if scene_found {
			fmt.println("texture_baker: the scene has no materials; leaving materials unchanged")
			return
		}
		fmt.eprintf("texture_baker: no materials in %s\n", cli.gltf_dir)
		os.exit(4)
	}

	if mk_err := os.make_directory_all(cli.output_dir); mk_err != nil {
		fmt.eprintf("texture_baker: cannot create output dir %s: %v\n", cli.output_dir, mk_err)
		os.exit(5)
	}

	fmt.println("=================================================")
	fmt.println(" BIFROST TEXTURE BAKER")
	fmt.println("=================================================")
	fmt.printfln("  gltf_dir   : %s", cli.gltf_dir)
	fmt.printfln("  output_dir : %s", cli.output_dir)
	fmt.printfln("  texture_compression: %v", ap.texture_compression)
	fmt.printfln("  texture_encoder: %v", ap.texture_encoder)
	fmt.printfln("  generate_mips: %v", ap.generate_mips)
	fmt.printfln("  max_texture_size: %d", ap.max_texture_size)
	fmt.printfln("  virtual_textures: %v", ap.virtual_textures)
	fmt.printfln("  materials: %d", len(groups))
	{
		plan, note := texture_encode_plan(int(Texture_Slot.Base_Color), ap)
		fmt.printfln("  encoding: %s%s", btex_format_name(plan.format), note != "" ? fmt.tprintf(" (%s)", note) : "")
		if plan.block_format {
			normal_plan, _ := texture_encode_plan(int(Texture_Slot.Normal), ap)
			fmt.printfln("  encoding (normal maps): %s", btex_format_name(normal_plan.format))
		}
	}
	fmt.println("=================================================")

	baked_ok, baked_failed: int
	if textures_present {
		baked_ok, baked_failed = bake_textures_dir(textures_dir, cli.output_dir, ap, gltf_slots)
	}

	pruned, deduped := optimize_material_textures(groups, cli.output_dir)
	if pruned > 0 || deduped > 0 {
		fmt.printfln("[materials] pruned %d missing slot(s), deduped %d texture file(s)", pruned, deduped)
	}

	scene_import_source := import_source_for_manifest(scene_path, cli.project_toml)
	defer if len(scene_import_source) > 0 do delete(scene_import_source, context.allocator)

	if !emit_bmat(groups, cli.output_dir, ap, cli.merge, scene_import_source) {
		os.exit(1)
	}

	graphs_written, graphs_kept, graphs_ok := emit_material_graphs(
		groups, cli.output_dir, cli.merge,
	)
	if !graphs_ok do os.exit(1)
	if graphs_written > 0 || graphs_kept > 0 {
		fmt.printfln(
			"[ok] wrote %d material graph(s), kept %d existing",
			graphs_written, graphs_kept,
		)
	}

	fmt.printfln("[ok] baked %d texture(s), %d failed", baked_ok, baked_failed)
	if baked_failed > 0 do os.exit(1)
}

// bake_textures_dir bakes every PNG/JPEG in `dir`. Each image takes its slot
// from the glTF material block when available, otherwise from the filename
// suffix; unmatched images bake as base colour so nothing is skipped.
bake_textures_dir :: proc(
	dir, out_dir: string,
	ap: ^Core.Asset_Pipeline_Settings,
	gltf_slots: map[string]int,
) -> (ok_count, failed: int) {
	entries, err := os.read_directory_by_path(dir, -1, context.allocator)
	if err != nil {
		fmt.eprintf("texture_baker: cannot read %s: %v\n", dir, err)
		return 0, 1
	}
	defer {
		for e in entries do os.file_info_delete(e, context.allocator)
		delete(entries, context.allocator)
	}

	for e in entries {
		if e.type != .Regular do continue
		ext := strings.to_lower(filepath.ext(e.name))
		if ext != ".png" && ext != ".jpg" && ext != ".jpeg" do continue

		full, join_err := filepath.join({dir, e.name}, context.allocator)
		if join_err != nil do continue
		defer delete(full)

		stem := e.name[:len(e.name) - len(ext)]
		slot, _, matched := match_slot_suffix(stem)
		if !matched do slot = int(Texture_Slot.Base_Color)
		if from_gltf, has := gltf_slots[stem]; has do slot = from_gltf

		res := bake_png_to_btex(full, stem, slot, ap, out_dir)
		if res == .OK do ok_count += 1
		else do failed += 1
	}
	return ok_count, failed
}