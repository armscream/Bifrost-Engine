// Engine/src/Tools/large_scene_gen/main.odin
//
// Synthetic large-scene generator (Stage 12).
//
// Emits a glTF 2.0 scene with configurable instance / model / mesh / material
// counts, a chunk-aligned spatial distribution, and a static/dynamic split.
// The point is not art: it is a scene big enough to stress the
// .bmap / BF_MapDB / BF_ECS / renderer path while keeping the cooked model
// count small (many instances share one mesh), which is the scaling shape the
// renderer must handle.
//
// Usage:
//
//     large_scene_gen <out_dir> [options]
//
// Options:
//     --name=<map>            map / file stem (default: large_scene)
//     --instances=<n>         total placed instances (default: 4096)
//     --models=<n>            distinct glTF meshes / .bmodel assets (default: 8)
//     --meshes-per-model=<n>  primitives per model (default: 1)
//     --materials=<n>         distinct materials (default: 16)
//     --chunks-x=<n>          chunk columns (default: 8)
//     --chunks-z=<n>          chunk rows (default: 8)
//     --chunk-size=<m>        world metres per chunk edge (default: 64)
//     --static-ratio=<0..1>   fraction of instances flagged static (default: 0.9)
//     --levels=<n>            vertical instance layers (default: 4)
//     --scale=<n>             base instance scale multiplier (default 4)
//     --lod-count=<n>         expected cooked LOD levels (manifest only)
//     --textured=1            attach the FlightHelmet texture set to every
//                             material and copy the PNGs into `textures/`
//     --texture-src=<dir>     source texture directory (default
//                             import/scenes/FlightHelmet/textures)
//
// The generator writes no .bmap: cook it with
//
//     Project/scripts/bake_large_scene.ps1
//
// The static/dynamic split is encoded in the node names (`static_*` /
// `dynamic_*`); BF_MapDB's GLTF importer maps the `dynamic_` prefix to
// Render_Model.flags.Dynamic and everything else to .Static.
//
// The cooked LOD count comes from the project's [asset_pipeline] lod_count,
// not from the glTF (glTF has no LOD concept). `--lod-count` only records the
// target in the manifest.

package large_scene_gen

import "core:fmt"
import "core:mem"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

MAP_NAME_DEFAULT :: "large_scene"

CLI :: struct {
	out_dir:          string,
	map_name:         string,
	instances:        int,
	models:           int,
	meshes_per_model: int,
	materials:        int,
	chunks_x:         int,
	chunks_z:         int,
	chunk_size:       f32,
	static_ratio:     f32,
	levels:           int,
	scale:            f32,
	lod_count:        int,
	textured:         bool,
	texture_src:      string,
}

usage :: proc() {
	fmt.eprintln("usage: large_scene_gen <out_dir> [--name=] [--instances=] [--models=] [--meshes-per-model=] [--materials=] [--chunks-x=] [--chunks-z=] [--chunk-size=] [--static-ratio=] [--levels=] [--scale=] [--lod-count=] [--textured=1] [--texture-src=]")
}

parse_cli :: proc(args: []string) -> (cli: CLI, ok: bool) {
	cli = CLI {
		map_name         = MAP_NAME_DEFAULT,
		instances        = 4096,
		models           = 8,
		meshes_per_model = 1,
		materials        = 16,
		chunks_x         = 8,
		chunks_z         = 8,
		chunk_size       = 64.0,
		static_ratio     = 0.9,
		levels           = 4,
		scale            = 4.0,
		lod_count        = 4,
		textured         = false,
		texture_src      = "import/scenes/FlightHelmet/textures",
	}
	positional: [dynamic]string
	defer delete(positional)

	for arg in args {
		if strings.has_prefix(arg, "--") {
			sep := strings.index_byte(arg, '=')
			if sep < 0 {
				fmt.eprintfln("large_scene_gen: option %s needs a value", arg)
				return cli, false
			}
			key := arg[2:sep]
			value := arg[sep + 1:]
			switch key {
			case "name":
				cli.map_name = value
			case "instances":
				cli.instances = parse_int_or(value, cli.instances)
			case "models":
				cli.models = parse_int_or(value, cli.models)
			case "meshes-per-model":
				cli.meshes_per_model = parse_int_or(value, cli.meshes_per_model)
			case "materials":
				cli.materials = parse_int_or(value, cli.materials)
			case "chunks-x":
				cli.chunks_x = parse_int_or(value, cli.chunks_x)
			case "chunks-z":
				cli.chunks_z = parse_int_or(value, cli.chunks_z)
			case "chunk-size":
				cli.chunk_size = parse_f32_or(value, cli.chunk_size)
			case "static-ratio":
				cli.static_ratio = parse_f32_or(value, cli.static_ratio)
			case "levels":
				cli.levels = parse_int_or(value, cli.levels)
			case "scale":
				cli.scale = parse_f32_or(value, cli.scale)
			case "lod-count":
				cli.lod_count = parse_int_or(value, cli.lod_count)
			case "textured":
				cli.textured = !(value == "0" || value == "off" || value == "false")
			case "texture-src":
				cli.texture_src = value
			case:
				fmt.eprintfln("large_scene_gen: unknown option --%s", key)
				return cli, false
			}
			continue
		}
		append(&positional, arg)
	}

	if len(positional) < 1 {
		usage()
		return cli, false
	}
	cli.out_dir = positional[0]
	if len(cli.map_name) == 0 do cli.map_name = MAP_NAME_DEFAULT

	cli.instances = max(cli.instances, 0)
	cli.models = max(cli.models, 1)
	cli.meshes_per_model = max(cli.meshes_per_model, 1)
	cli.materials = max(cli.materials, 1)
	cli.chunks_x = max(cli.chunks_x, 1)
	cli.chunks_z = max(cli.chunks_z, 1)
	cli.chunk_size = max(cli.chunk_size, 1)
	cli.static_ratio = clamp(cli.static_ratio, 0, 1)
	cli.levels = max(cli.levels, 1)
	cli.scale = max(cli.scale, 0.01)
	cli.lod_count = max(cli.lod_count, 1)
	return cli, true
}

parse_int_or :: proc(value: string, fallback: int) -> int {
	if n, ok := strconv.parse_int(value); ok do return n
	return fallback
}

parse_f32_or :: proc(value: string, fallback: f32) -> f32 {
	if f, ok := strconv.parse_f32(value); ok do return f
	return fallback
}

appendf :: proc(b: ^strings.Builder, format: string, args: ..any) {
	s := fmt.aprintf(format, ..args, allocator = context.temp_allocator)
	strings.write_string(b, s)
}

// Deterministic LCG so repeated runs produce identical maps.
lcg_next :: proc(state: ^u64) -> u32 {
	state^ = state^ * 6364136223846793005 + 1442695040888963407
	return u32(state^ >> 33)
}

lcg_unit :: proc(state: ^u64) -> f32 {
	return f32(lcg_next(state)) / f32(max(u32(1), u32(0x7FFFFFFF)))
}

main :: proc() {
	cli, ok := parse_cli(os.args[1:])
	if !ok do os.exit(2)

	if mk_err := os.make_directory_all(cli.out_dir); mk_err != nil {
		fmt.eprintf("large_scene_gen: cannot create %s: %v\n", cli.out_dir, mk_err)
		os.exit(1)
	}

	positions, normals, uvs, indices := build_cube()
	defer delete(positions)
	defer delete(normals)
	defer delete(uvs)
	defer delete(indices)

	bin: [dynamic]u8
	defer delete(bin)
	pos_off := len(bin)
	append(&bin, ..mem.slice_to_bytes(positions[:]))
	nrm_off := len(bin)
	append(&bin, ..mem.slice_to_bytes(normals[:]))
	uv_off := len(bin)
	append(&bin, ..mem.slice_to_bytes(uvs[:]))
	idx_off := len(bin)
	append(&bin, ..mem.slice_to_bytes(indices[:]))

	pos_min, pos_max := bounds_of(positions[:])
	vert_count := len(positions) / 3
	index_count := len(indices)

	json: strings.Builder
	strings.builder_init(&json)
	defer strings.builder_destroy(&json)

	appendf(&json, `{{"asset":{{"version":"2.0","generator":"Bifrost large_scene_gen"}},`)
	appendf(&json, `"scene":0,"scenes":[{{"name":"{}","nodes":[`, cli.map_name)
	for i in 0 ..< cli.instances {
		appendf(&json, "{}{}", i > 0 ? "," : "", i)
	}
	appendf(&json, "]}}],")

	// Nodes. Position each instance inside a chunk cell, stratified by
	// (cell, vertical level) so the map has real chunk residency pressure.
	cell_count := cli.chunks_x * cli.chunks_z
	total_width := f32(cli.chunks_x) * cli.chunk_size
	total_depth := f32(cli.chunks_z) * cli.chunk_size
	levels := max(cli.levels, 1)
	static_target := int(f32(cli.instances) * cli.static_ratio + 0.5)

	seed: u64 = 0x9E3779B97F4A7C15
	appendf(&json, `"nodes":[`)
	for i in 0 ..< cli.instances {
		cell := i % cell_count
		level := (i / cell_count) % levels
		cx := cell % cli.chunks_x
		cz := cell / cli.chunks_x

		jitter_x := (lcg_unit(&seed) - 0.5) * cli.chunk_size * 0.6
		jitter_z := (lcg_unit(&seed) - 0.5) * cli.chunk_size * 0.6
		x := f32(cx) * cli.chunk_size - total_width * 0.5 + cli.chunk_size * 0.5 + jitter_x
		z := f32(cz) * cli.chunk_size - total_depth * 0.5 + cli.chunk_size * 0.5 + jitter_z
		y := f32(level) * cli.chunk_size * 0.5

		model := i % cli.models
		scale := (0.6 + lcg_unit(&seed) * 1.8) * cli.scale
		prefix := i < static_target ? "static" : "dynamic"
		appendf(&json,
			`{}{{"name":"{}_{}","mesh":{},"translation":[{},{},{}],"scale":[{},{},{}]}}`,
			i > 0 ? "," : "", prefix, i, model, x, y, z, scale, scale, scale)
	}
	appendf(&json, `],`)

	// One mesh per model. Every primitive shares the cube accessors but gets
	// its own material, so the cooked .bmesh count is
	// models * meshes_per_model while the instance count is independent.
	appendf(&json, `"meshes":[`)
	for m in 0 ..< cli.models {
		appendf(&json, `{}{{"name":"ls_model_{}","primitives":[`, m > 0 ? "," : "", m)
		for p in 0 ..< cli.meshes_per_model {
			material := (m * cli.meshes_per_model + p) % cli.materials
			appendf(&json,
				`{}{{"attributes":{{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2}},"indices":3,"material":{}}}`,
				p > 0 ? "," : "", material)
		}
		appendf(&json, `]}`)
	}
	appendf(&json, `],`)

	appendf(&json, `"materials":[`)
	for j in 0 ..< cli.materials {
		hue := f32(j) / f32(cli.materials)
		angle := hue * 6.2831853
		r := 0.35 + 0.65 * abs(math.cos(angle))
		g := 0.35 + 0.65 * abs(math.cos(angle + 2.0943951))
		b := 0.35 + 0.65 * abs(math.cos(angle + 4.1887902))
		metallic := f32(j % 2)
		roughness := 0.15 + 0.75 * f32((j * 7) % 11) / 10.0
		if cli.textured {
			// Shared FlightHelmet texture set. The texture baker bakes the PNGs in
			// <gltf_dir>/textures and maps these URIs by basename. Factors are kept
			// so the runtime still has per-material variation on top of the maps.
			appendf(&json,
				`{}{{"name":"lst_mat_{}","doubleSided":true,"pbrMetallicRoughness":{{"baseColorFactor":[{},{},{},1.0],"metallicFactor":{},"roughnessFactor":{},"baseColorTexture":{{"index":0}},"metallicRoughnessTexture":{{"index":1}}}},"normalTexture":{{"index":2}},"occlusionTexture":{{"index":1}}}}`,
				j > 0 ? "," : "", j, r, g, b, metallic, roughness)
		} else {
			appendf(&json,
				`{}{{"name":"ls_mat_{}","doubleSided":true,"pbrMetallicRoughness":{{"baseColorFactor":[{},{},{},1.0],"metallicFactor":{},"roughnessFactor":{}}}}`,
				j > 0 ? "," : "", j, r, g, b, metallic, roughness)
		}
	}
	appendf(&json, `],`)

	if cli.textured {
		appendf(&json, `"images":[{{"uri":"lst_tex_baseColor.png"}},{{"uri":"lst_tex_occlusionRoughnessMetallic.png"}},{{"uri":"lst_tex_normal.png"}}],`)
		appendf(&json, `"textures":[{{"source":0}},{{"source":1}},{{"source":2}}],`)
	}

	appendf(&json, `"accessors":[`)
	appendf(&json,
		`{{"bufferView":0,"componentType":5126,"count":{},"type":"VEC3","min":[{},{},{}],"max":[{},{},{}]}},`,
		vert_count, pos_min[0], pos_min[1], pos_min[2], pos_max[0], pos_max[1], pos_max[2])
	appendf(&json, `{{"bufferView":1,"componentType":5126,"count":{},"type":"VEC3"}},`, vert_count)
	appendf(&json, `{{"bufferView":2,"componentType":5126,"count":{},"type":"VEC2"}},`, vert_count)
	appendf(&json, `{{"bufferView":3,"componentType":5125,"count":{},"type":"SCALAR"}}`, index_count)
	appendf(&json, `],`)

	appendf(&json, `"bufferViews":[`)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34962}},`, pos_off, len(positions) * 4)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34962}},`, nrm_off, len(normals) * 4)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34962}},`, uv_off, len(uvs) * 4)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34963}}`, idx_off, len(indices) * 4)
	appendf(&json, `],`)

	appendf(&json, `"buffers":[{{"uri":"{}.bin","byteLength":{}}}]}}`, cli.map_name, len(bin))

	bin_path, _ := filepath.join({cli.out_dir, fmt.tprintf("%s.bin", cli.map_name)}, context.allocator)
	defer delete(bin_path)
	gltf_path, _ := filepath.join({cli.out_dir, fmt.tprintf("%s.gltf", cli.map_name)}, context.allocator)
	defer delete(gltf_path)

	if err := os.write_entire_file(bin_path, bin[:]); err != nil {
		fmt.eprintf("large_scene_gen: write %s: %v\n", bin_path, err)
		os.exit(1)
	}
	if err := os.write_entire_file(gltf_path, transmute([]u8)strings.to_string(json)); err != nil {
		fmt.eprintf("large_scene_gen: write %s: %v\n", gltf_path, err)
		os.exit(1)
	}

	chunks := cli.chunks_x * cli.chunks_z
	dynamic_count := cli.instances - static_target
	fmt.printfln(
		"large_scene_gen: wrote %s (models=%d primitives=%d materials=%d instances=%d chunks=%d)",
		gltf_path, cli.models, cli.models * cli.meshes_per_model, cli.materials,
		cli.instances, chunks,
	)
	fmt.printfln(
		"  layout: %dx%d chunks @ %.1fm, %d vertical levels, static=%d dynamic=%d (%.0f%% static), base scale=%.1f",
		cli.chunks_x, cli.chunks_z, f64(cli.chunk_size), levels,
		static_target, dynamic_count, f64(cli.static_ratio) * 100.0, f64(cli.scale),
	)
	fmt.printfln(
		"  cooked LOD target: %d (actual comes from [asset_pipeline] lod_count); visibility ratio is measured by the renderer diagnostics",
		cli.lod_count,
	)
}

// TEXTURE_SET maps the source PNG names to the names written into the scene's
// textures/ directory. The glTF material URIs reference the destination names,
// and the texture baker bakes whatever PNGs it finds there.
TEXTURE_SET := [3][2]string {
	{"FlightHelmet_baseColor.png", "lst_tex_baseColor.png"},
	{"FlightHelmet_occlusionRoughnessMetallic.png", "lst_tex_occlusionRoughnessMetallic.png"},
	{"FlightHelmet_normal.png", "lst_tex_normal.png"},
}

// copy_texture_set copies the shared PBR texture set into <out_dir>/textures so
// a single generated glTF carries real albedo / ORM / normal maps. Returns
// false (with a diagnostic) when a source PNG is missing.
copy_texture_set :: proc(out_dir, src_dir: string) -> bool {
	tex_dir, dir_err := filepath.join({out_dir, "textures"}, context.temp_allocator)
	if dir_err != nil {
		fmt.eprintfln("large_scene_gen: cannot build texture dir: %v", dir_err)
		return false
	}
	if mk_err := os.make_directory_all(tex_dir); mk_err != nil {
		fmt.eprintfln("large_scene_gen: cannot create %s: %v", tex_dir, mk_err)
		return false
	}

	for pair in TEXTURE_SET {
		src, src_err := filepath.join({src_dir, pair[0]}, context.temp_allocator)
		dst, dst_err := filepath.join({tex_dir, pair[1]}, context.temp_allocator)
		if src_err != nil || dst_err != nil {
			fmt.eprintfln("large_scene_gen: cannot build texture path")
			return false
		}
		data, read_err := os.read_entire_file(src, context.allocator)
		if read_err != nil {
			fmt.eprintfln("large_scene_gen: cannot read %s: %v", src, read_err)
			return false
		}
		write_err := os.write_entire_file(dst, data)
		delete(data)
		if write_err != nil {
			fmt.eprintfln("large_scene_gen: cannot write %s: %v", dst, write_err)
			return false
		}
	}
	return true
}

// build_cube emits a unit cube with per-face normals and UVs (24 verts,
// 36 indices), shared by every primitive in the generated glTF.
build_cube :: proc() -> (
	positions: [dynamic]f32,
	normals: [dynamic]f32,
	uvs: [dynamic]f32,
	indices: [dynamic]u32,
) {
	Face :: struct {
		normal:  [3]f32,
		tangent: [3]f32,
	}
	faces := [6]Face {
		{{0, 0, 1},  {1, 0, 0}},
		{{0, 0, -1}, {-1, 0, 0}},
		{{1, 0, 0},  {0, 0, -1}},
		{{-1, 0, 0}, {0, 0, 1}},
		{{0, 1, 0},  {1, 0, 0}},
		{{0, -1, 0}, {1, 0, 0}},
	}
	for face in faces {
		n := face.normal
		t := face.tangent
		b := [3]f32{
			n[1] * t[2] - n[2] * t[1],
			n[2] * t[0] - n[0] * t[2],
			n[0] * t[1] - n[1] * t[0],
		}
		base := u32(len(positions) / 3)
		corners := [4][2]f32{{-0.5, -0.5}, {0.5, -0.5}, {0.5, 0.5}, {-0.5, 0.5}}
		tex := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}
		for c, i in corners {
			for axis in 0 ..< 3 {
				append(&positions, n[axis] * 0.5 + c[0] * t[axis] + c[1] * b[axis])
				append(&normals, n[axis])
			}
			append(&uvs, tex[i][0], tex[i][1])
		}
		// The renderer uses frontFace=CLOCKWISE (the cooked glTF assets are
		// clockwise-wound), so emit each quad clockwise as seen from outside.
		append(&indices, base + 0, base + 2, base + 1)
		append(&indices, base + 0, base + 3, base + 2)
	}
	return
}

bounds_of :: proc(values: []f32) -> (lo, hi: [3]f32) {
	lo = {1e30, 1e30, 1e30}
	hi = {-1e30, -1e30, -1e30}
	for i := 0; i + 2 < len(values); i += 3 {
		for axis in 0 ..< 3 {
			lo[axis] = min(lo[axis], values[i + axis])
			hi[axis] = max(hi[axis], values[i + axis])
		}
	}
	return
}
