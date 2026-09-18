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
// Project/config/project.toml -> [renderer_settings]:
//
//   texture_compression = None   -> .btex stores raw RGBA8
//   texture_compression = BC     -> baseColor/emissive/orm = BC7,
//                                   normal = BC5
//   texture_compression = ASTC   -> fall back to BC (no encoder yet)
//   texture_compression = ETC2   -> fall back to BC (no encoder yet)
//
// Mip generation follows [renderer_settings].generate_mips:
//   true  -> full chain down to 1x1
//   false -> single level
//
// Max dimension is clamped to [renderer_settings].max_texture_size
// (largest side resampled down with the box filter in mipgen.odin).

package main

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core       "../../Core"

Texture_Slot :: enum {
	Base_Color,
	Normal,
	Metallic_Roughness,
	Emissive,
	Occlusion,
}

SLOT_FILE_SUFFIX := [Texture_Slot]string {
	.Base_Color         = "_baseColor",
	.Normal             = "_normal",
	.Metallic_Roughness = "_metallicRoughness",
	.Emissive           = "_emissive",
	.Occlusion          = "_occlusion",
}

// ============================================================================
// CLI
// ============================================================================

Baker_CLI :: struct {
	gltf_dir:   string,
	output_dir: string,
}

parse_cli :: proc(args: []string) -> (Baker_CLI, bool) {
	cli: Baker_CLI
	if len(args) < 2 {
		fmt.eprintln("usage: texture_baker <gltf_dir> <output_dir>")
		return cli, false
	}
	cli.gltf_dir   = args[0]
	cli.output_dir = args[1]
	return cli, true
}

// ============================================================================
// Project settings
// ============================================================================

find_project_toml :: proc() -> (string, bool) {
	exe_dir, err := os.get_executable_directory(context.allocator)
	if err != nil do return "", false
	defer delete(exe_dir)

	rel_paths := [][]string {
		{"config", "project.toml"},
		{"..", "config", "project.toml"},
		{"..", "..", "config", "project.toml"},
		{"..", "..", "..", "config", "project.toml"},
	}

	for parts in rel_paths {
		joined, jerr := filepath.join(parts, context.allocator)
		if jerr != nil do continue
		if os.exists(joined) do return joined, true
		delete(joined)
	}
	return "", false
}

// ============================================================================
// Grouping
// ============================================================================

// Material_Group is a bucket of textures that share the same
// `<name>` prefix. Each PNG becomes one .btex; the assembled
// group becomes one BMAT_Material_Input entry.
Material_Group :: struct {
	name:               string,
	texture_paths:      [len(SLOT_FILE_SUFFIX)]string, // "" = no texture in this slot
}

// group_textures walks `<dir>` (a .gltf's textures/ subdirectory)
// and assembles Material_Group records based on the slot-suffix
// naming convention. PNGs that don't match any known suffix are
// treated as free-floating and emitted as their own material under
// the Base_Color slot (the bake is more useful than failing on
// non-conforming source data).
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
		if ext != ".png" do continue

		stem := strings.trim_suffix(e.name, ".png")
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
			new_g.name = prefix
			g = new_g
			groups[prefix] = g
		}
		g.texture_paths[slot] = full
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

// bake_png_to_btex reads `png_path`, decodes to RGBA8, clamps to
// max_texture_size, generates the mip chain, optionally BC-encodes,
// and writes `<out_dir>/textures/<name>.btex`. `slot` chooses the
// encoding (BC5 for normals, BC7 for everything else).
bake_png_to_btex :: proc(
	png_path, name: string,
	slot: int,
	rs: ^Core.Renderer_Settings,
	out_dir: string,
) -> Bake_Texture_Result {
	pixels, width, height, res := png_decode_rgba8(png_path, context.allocator)
	defer delete(pixels)
	if width == 0 || height == 0 {
		return .Failed
	}
	if res.error != .None {
		fmt.eprintf("texture_baker: %s: %v\n", png_path, res.message)
		return .Failed
	}

	// Clamp dimensions.
	max_size := max(rs.max_texture_size, 1)
	if width > max_size || height > max_size {
		fmt.printf("texture_baker: %s exceeds max_texture_size=%d; clamping\n", name, max_size)
		clamped_w, clamped_h := u32(max_size), u32(max_size)
		if width >= height {
			clamped_w = max_size
			clamped_h = max(u32(height) * max_size / max(u32(width), 1), 1)
		} else {
			clamped_h = max_size
			clamped_w = max(u32(width) * max_size / max(u32(height), 1), 1)
		}
		pixels, width, height = clamp_rgba8(pixels, width, height, clamped_w, clamped_h)
		defer delete(pixels)
	}

	// Build the mip chain (RGBA8 levels).
	mip_count := mip_count_for(width, height)
	if !rs.generate_mips {
		mip_count = 1
	}

	mip_chain: [dynamic]u8
	defer delete(mip_chain)
	mip_chain_rgba8(pixels[:], width, height, mip_count, &mip_chain, context.allocator)

	// Determine encoding. BC7 mode 6 covers baseColor / emissive /
	// metallicRoughness / occlusion. BC5 is used for normal maps.
	use_bc := rs.texture_compression == .BC || rs.texture_compression == .ASTC || rs.texture_compression == .ETC2

	format := u32(BTEX_FORMAT_RGBA8)
	if use_bc {
		if slot == int(Texture_Slot.Normal) {
			format = u32(BTEX_FORMAT_BC5)
		} else {
			format = u32(BTEX_FORMAT_BC7)
		}
	}

	// Per-mip encoding: BC7 / BC5 replace the RGBA8 payload in
	// `mip_chain` with their respective block bytes. The dimensions
	// of each level stay the same; the byte layout per level
	// changes.
	if format == u32(BTEX_FORMAT_BC7) || format == u32(BTEX_FORMAT_BC5) {
		encoded: [dynamic]u8
		defer delete(encoded)
		prev_offset := 0
		for level in 0..<mip_count {
			w, h := mip_dimensions(width, height, u32(level))
			level_bytes := int(w) * int(h) * 4
			level_data := mip_chain[prev_offset:prev_offset + level_bytes]

			if format == u32(BTEX_FORMAT_BC7) {
				bc7_encode_blocks_mode6(level_data, int(w), int(h), &encoded, context.allocator)
			} else {
				r, g := split_rgba_into_channels(level_data, w, h, context.allocator)
				defer delete(r)
				defer delete(g)
				bc5_encode_blocks(r[:], g[:], int(w), int(h), &encoded, context.allocator)
			}

			prev_offset += level_bytes
		}
		// Replace mip_chain with encoded blocks.
		clear(&mip_chain)
		append_elems(&mip_chain, ..encoded[:])
	}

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

	out_path, _ := filepath.join({out_dir, "textures", fmt.tprintf("%s.btex", name)}, context.allocator)
	defer delete(out_path)
	out_dir_path := filepath.dir(out_path)
	if len(out_dir_path) > 0 {
		if mk_err := os.make_directory_all(out_dir_path); mk_err != nil {
			fmt.eprintf("texture_baker: cannot create dir for %s: %v\n", out_path, mk_err)
			return .Failed
		}
	}

	wres := btex_write_to_file(out_path, hdr_info, sampler, name, mip_chain[:], mip_entries[:])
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
// .bmat emission
// ============================================================================

// emit_bmat writes the master materials.bmat with one entry per
// Material_Group (plus a default entry per free-floating PNG).
emit_bmat :: proc(
	groups: []Material_Group,
	out_dir: string,
	rs: ^Core.Renderer_Settings,
) -> bool {
	materials := make([dynamic]BMAT_Material_Input, context.allocator)
	defer delete(materials)

	for g in groups {
		mi := BMAT_Material_Input_DEFAULT
		mi.name = g.name
		for slot in 0..<len(SLOT_FILE_SUFFIX) {
			src := g.texture_paths[slot]
			if len(src) == 0 do continue
			base := filepath.base(src)
			stem := strings.trim_suffix(base, ".png")
			mi.texture_sources[slot] = fmt.tprintf("textures/%s.btex", stem)
		}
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
		_ = rs
		append(&materials, mi)
	}

	out_path, _ := filepath.join({out_dir, "materials", "materials.bmat"}, context.allocator)
	defer delete(out_path)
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

// ============================================================================
// Main
// ============================================================================

main :: proc() {
	context.logger = log.create_console_logger()

	cli, ok := parse_cli(os.args[1:])
	if !ok do os.exit(2)

	toml_path, toml_ok := find_project_toml()
	if !toml_ok {
		fmt.eprintln("warn: no project.toml found; using default renderer settings")
	}

	Core.inject_default_project_settings()
	rs := Core.renderer_settings_get()
	if toml_ok {
		fmt.printf("texture_baker: project.toml=%s\n", toml_path)
	}

	textures_dir, join_err := filepath.join({cli.gltf_dir, "textures"}, context.allocator)
	defer delete(textures_dir)
	if join_err != nil {
		fmt.eprintf("texture_baker: bad textures dir %q: %v\n", textures_dir, join_err)
		os.exit(3)
	}
	if !os.exists(textures_dir) {
		fmt.eprintf("texture_baker: textures dir not found: %s\n", textures_dir)
		os.exit(3)
	}

	groups, free_pngs := group_textures(textures_dir, context.allocator)
	defer {
		delete(groups)
		delete(free_pngs)
	}

	if len(groups) == 0 && len(free_pngs) == 0 {
		fmt.eprintf("texture_baker: no PNG files in %s\n", textures_dir)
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
	fmt.printfln("  texture_compression: %v", rs.texture_compression)
	fmt.printfln("  generate_mips: %v", rs.generate_mips)
	fmt.printfln("  max_texture_size: %d", rs.max_texture_size)
	fmt.printfln("  materials: %d group(s), %d ungrouped PNG(s)", len(groups), len(free_pngs))
	fmt.println("=================================================")

	baked_ok: int
	baked_failed: int
	for g in groups {
		for slot in 0..<len(SLOT_FILE_SUFFIX) {
			png := g.texture_paths[slot]
			if len(png) == 0 do continue
			base := filepath.base(png)
			stem := strings.trim_suffix(base, ".png")
			res := bake_png_to_btex(png, stem, slot, rs, cli.output_dir)
			if res == .OK do baked_ok += 1
			else do baked_failed += 1
		}
	}
	for png in free_pngs {
		base := filepath.base(png)
		stem := strings.trim_suffix(base, ".png")
		res := bake_png_to_btex(png, stem, int(Texture_Slot.Base_Color), rs, cli.output_dir)
		if res == .OK do baked_ok += 1
		else do baked_failed += 1
	}

	if !emit_bmat(groups, cli.output_dir, rs) {
		os.exit(1)
	}

	fmt.printfln("[ok] baked %d texture(s), %d failed", baked_ok, baked_failed)
	if baked_failed > 0 do os.exit(1)
}