// Engine/src/Tools/pbr_scene_gen/main.odin
//
// Generates a self-contained glTF 2.0 PBR validation scene that mirrors the
// metalness/roughness sphere grid from
// https://github.com/aclysma/rendering-demo-scenes (pbr-test).
//
// Why a generator instead of shipping art:
//   * the upstream scene is produced by a Blender script, and the emackey
//     reference models are OBJ + separate metalness/roughness/AO maps;
//   * this cook chain consumes glTF, so a generated glTF flows through the
//     exact same texture_baker / asset_converter / bmap_baker path as a real
//     asset and therefore tests the real pipeline.
//
// Usage:
//
//     pbr_scene_gen <out_dir> [--name=<map_name>]
//
// Produces:
//     <out_dir>/<map_name>.gltf
//     <out_dir>/<map_name>.bin
//
// The grid varies metallicFactor across columns and roughnessFactor across
// rows on a white base colour. Expected appearance (matches the reference
// tests in emackey/testing-pbr and the Khronos PBR sample convention):
//   * metallic 0 / low roughness: a small bright specular highlight over a
//     white diffuse body.
//   * metallic 1 / low roughness: a mirror-like sphere that reflects the
//     environment and has no diffuse term.
//   * increasing roughness widens and dims the highlight.
//   * energy stays roughly constant along a row: a sharper highlight is
//     brighter where the reflection vector points at the sky.

package pbr_scene_gen

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

MAP_NAME_DEFAULT :: "pbr_spheres"

// Grid: columns vary metallic, rows vary roughness.
COLS :: 6
ROWS :: 6

SPHERE_RADIUS :: f32(0.5)
SPHERE_STACKS :: 16
SPHERE_SLICES :: 24
GRID_SPACING  :: f32(1.35)

METALLIC_VALUES: [COLS]f32 = {0.0, 0.2, 0.4, 0.6, 0.8, 1.0}
ROUGHNESS_VALUES: [ROWS]f32 = {0.02, 0.09, 0.18, 0.32, 0.52, 0.8}

CLI :: struct {
	out_dir:  string,
	map_name: string,
}

parse_cli :: proc(args: []string) -> (cli: CLI, ok: bool) {
	cli.map_name = MAP_NAME_DEFAULT
	positional: [dynamic]string
	defer delete(positional)

	for arg in args {
		if strings.has_prefix(arg, "--name=") {
			cli.map_name = arg[len("--name="):]
			continue
		}
		append(&positional, arg)
	}
	if len(positional) < 1 {
		fmt.eprintln("usage: pbr_scene_gen <out_dir> [--name=<map_name>]")
		return cli, false
	}
	cli.out_dir = positional[0]
	if len(cli.map_name) == 0 do cli.map_name = MAP_NAME_DEFAULT
	return cli, true
}

appendf :: proc(b: ^strings.Builder, format: string, args: ..any) {
	s := fmt.aprintf(format, ..args, allocator = context.temp_allocator)
	strings.write_string(b, s)
}

main :: proc() {
	cli, ok := parse_cli(os.args[1:])
	if !ok do os.exit(2)

	if mk_err := os.make_directory_all(cli.out_dir); mk_err != nil {
		fmt.eprintf("pbr_scene_gen: cannot create %s: %v\n", cli.out_dir, mk_err)
		os.exit(1)
	}

	positions, normals, uvs, indices, vert_count, tri_count := build_sphere(SPHERE_RADIUS)
	defer delete(positions)
	defer delete(normals)
	defer delete(uvs)
	defer delete(indices)

	// One tightly packed binary payload. Every section is f32/u32 sized, so
	// the bufferView offsets stay 4-byte aligned without extra padding.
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
	mesh_count := ROWS * COLS

	json: strings.Builder
	strings.builder_init(&json)
	defer strings.builder_destroy(&json)

	appendf(&json, `{{"asset":{{"version":"2.0","generator":"Bifrost pbr_scene_gen"}},`)
	appendf(&json, `"scene":0,"scenes":[{{"name":"PBR Spheres","nodes":[`)
	for i in 0..<mesh_count {
		appendf(&json, "{}{}", i > 0 ? "," : "", i)
	}
	appendf(&json, "]}}],")

	// Nodes: sphere (row, col) translated onto the ground plane.
	appendf(&json, `"nodes":[`)
	for r in 0..<ROWS {
		for c in 0..<COLS {
			x := (f32(c) - f32(COLS - 1) * 0.5) * GRID_SPACING
			z := (f32(r) - f32(ROWS - 1) * 0.5) * GRID_SPACING
			idx := r * COLS + c
			appendf(&json, `{}{{"name":"pbr_r{}_c{}","mesh":{},"translation":[{},{},{}]}}`,
				idx > 0 ? "," : "", r, c, idx, x, SPHERE_RADIUS, z)
		}
	}
	appendf(&json, `],`)

	// One mesh per sphere sharing the same accessors.
	appendf(&json, `"meshes":[`)
	for r in 0..<ROWS {
		for c in 0..<COLS {
			idx := r * COLS + c
			appendf(&json,
				`{}{{"name":"pbr_r{}_c{}","primitives":[{{"attributes":{{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2}},"indices":3,"material":{}}}]}}`,
				idx > 0 ? "," : "", r, c, idx)
		}
	}
	appendf(&json, `],`)

	appendf(&json, `"materials":[`)
	for r in 0..<ROWS {
		for c in 0..<COLS {
			idx := r * COLS + c
			appendf(&json,
				`{}{{"name":"pbr_r{}_c{}","doubleSided":false,"pbrMetallicRoughness":{{"baseColorFactor":[1,1,1,1],"metallicFactor":{},"roughnessFactor":{}}}}}`,
				idx > 0 ? "," : "", r, c, METALLIC_VALUES[c], ROUGHNESS_VALUES[r])
		}
	}
	appendf(&json, `],`)

	appendf(&json, `"accessors":[`)
	appendf(&json, `{{"bufferView":0,"componentType":5126,"count":{},"type":"VEC3","min":[{},{},{}],"max":[{},{},{}]}},`,
		vert_count, pos_min[0], pos_min[1], pos_min[2], pos_max[0], pos_max[1], pos_max[2])
	appendf(&json, `{{"bufferView":1,"componentType":5126,"count":{},"type":"VEC3"}},`, vert_count)
	appendf(&json, `{{"bufferView":2,"componentType":5126,"count":{},"type":"VEC2"}},`, vert_count)
	appendf(&json, `{{"bufferView":3,"componentType":5125,"count":{},"type":"SCALAR"}}`, tri_count * 3)
	appendf(&json, `],`)

	appendf(&json, `"bufferViews":[`)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34962}},`, pos_off, len(positions) * 4)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34962}},`, nrm_off, len(normals) * 4)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34962}},`, uv_off, len(uvs) * 4)
	appendf(&json, `{{"buffer":0,"byteOffset":{},"byteLength":{},"target":34963}}`, idx_off, len(indices) * 4)
	appendf(&json, `],`)

	appendf(&json, `"buffers":[{{"uri":"{}.bin","byteLength":{}}}]}}`, cli.map_name, len(bin))

	gltf_path, _ := filepath.join({cli.out_dir, fmt.tprintf("%s.gltf", cli.map_name)}, context.allocator)
	defer delete(gltf_path)
	bin_path, _ := filepath.join({cli.out_dir, fmt.tprintf("%s.bin", cli.map_name)}, context.allocator)
	defer delete(bin_path)

	if err := os.write_entire_file(bin_path, bin[:]); err != nil {
		fmt.eprintf("pbr_scene_gen: write %s: %v\n", bin_path, err)
		os.exit(1)
	}
	if err := os.write_entire_file(gltf_path, transmute([]u8)strings.to_string(json)); err != nil {
		fmt.eprintf("pbr_scene_gen: write %s: %v\n", gltf_path, err)
		os.exit(1)
	}

	fmt.printfln(
		"pbr_scene_gen: wrote %s (%d spheres, %d verts, %d tris, bin=%d bytes)",
		gltf_path, mesh_count, vert_count, tri_count, len(bin),
	)
}

// build_sphere emits a UV sphere centred at the origin. Normals are the
// normalised positions and UVs use the glTF convention (0,0 at the top-left
// of the image, v increasing downward).
build_sphere :: proc(radius: f32) -> (
	positions: [dynamic]f32,
	normals: [dynamic]f32,
	uvs: [dynamic]f32,
	indices: [dynamic]u32,
	vert_count: int,
	tri_count: int,
) {
	row := SPHERE_SLICES + 1
	for i in 0 ..= SPHERE_STACKS {
		phi := math.PI * f32(i) / f32(SPHERE_STACKS)
		y := math.cos(phi)
		sin_phi := math.sin(phi)
		for j in 0 ..= SPHERE_SLICES {
			theta := 2.0 * math.PI * f32(j) / f32(SPHERE_SLICES)
			nx := sin_phi * math.cos(theta)
			ny := y
			nz := sin_phi * math.sin(theta)
			append(&positions, nx * radius, ny * radius, nz * radius)
			append(&normals, nx, ny, nz)
			append(&uvs, f32(j) / f32(SPHERE_SLICES), f32(i) / f32(SPHERE_STACKS))
		}
	}
	for i in 0 ..< SPHERE_STACKS {
		for j in 0 ..< SPHERE_SLICES {
			a := u32(i * row + j)
			b := u32((i + 1) * row + j)
			append(&indices, a, b, a + 1)
			append(&indices, b, b + 1, a + 1)
		}
	}
	vert_count = (SPHERE_STACKS + 1) * row
	tri_count = len(indices) / 3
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
