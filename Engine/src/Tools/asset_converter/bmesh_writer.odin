// Engine/src/Tools/asset_converter/bmesh_writer.odin
//
// Orchestrates the full glTF -> .bmesh conversion and writes the
// output file. Pulls project settings from Core.GLOBAL_PROJECT_SETTINGS
// at call time so the runtime renderer and the converter agree on
// quantization layout.
//
// Pipeline:
//   1. parse glTF
//   2. for each primitive:
//        - extract positions / normals / uvs / tangents
//        - compute mesh bounds
//        - mesh_optimize (cache + fetch reorder)
//        - mesh_quantize (per-vertex packed layout)
//        - generate LOD chain
//   3. write BMESH file header + sections
//
// The result is a single .bmesh file per primitive (or per source
// mesh, depending on how the caller invokes it). For v1 we emit
// one .bmesh per GLTF primitive; multi-primitive GLTF meshes produce
// one .bmesh per primitive, sharing the same name + an index suffix.

package asset_converter

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"
import gltf "../../dependencies/gltf"

Conversion_Settings :: struct {
	// Source path (.gltf or .glb). Required.
	source_path: string,

	// Output path (full file path including .bmesh extension).
	output_path: string,

	// Override the project's asset pipeline settings. When nil, the
	// settings come from Core.asset_pipeline_settings_get().
	asset_pipeline_override: ^Core.Asset_Pipeline_Settings,

	// Mesh optimization options.
	opt: Mesh_Opt_Options,

	// LOD chain configuration.
	lods: LOD_Config,

	// Whether to emit a skinning section (Joints + Weights).
	// When true and the source primitive has JOINTS_0/WEIGHTS_0
	// attributes, joints are emitted as U8 and weights as
	// (bone_weight_format)-quantized.
	emit_skin: bool,
}

Conversion_Result :: struct {
	ok:         bool,
	message:    string,
	stats:      Mesh_Stats,
	output_path: string,
	// Local-space bounds of the converted primitive (union'd into the
	// model manifest).
	bounds_min: [3]f32,
	bounds_max: [3]f32,
	material_name: string,
	// material_index is the primitive's material index inside the
	// source glTF. It is recorded in the .bmodel so the loader can
	// resolve the material without relying on the name alone.
	material_index: u32,
	lod_count:  u32,
}

// ============================================================================
// String table helpers (for material names + mesh names)
// ============================================================================

// Builder that accumulates strings into a single section payload
// plus an index per added string. Strings are stored NUL-terminated.
// offset[i] is the byte position where string i begins; its length
// is the position of the next offset (or the buffer end) minus offset[i].
@(private)
String_Table :: struct {
	bytes:   [dynamic]u8,
	offsets: [dynamic]u32,
}

@(private)
string_table_init :: proc(st: ^String_Table, allocator := context.allocator) {
	st.bytes   = make([dynamic]u8, 0, 256, allocator)
	st.offsets = make([dynamic]u32, 0, 16, allocator)
	// Reserve offset 0 = empty string (always present, NUL-terminated)
	append(&st.bytes, 0)
	append(&st.offsets, 0)
}

@(private)
string_table_destroy :: proc(st: ^String_Table) {
	delete(st.bytes)
	delete(st.offsets)
}

// Adds a string to the table; returns its offset. Idempotent for
// matching strings (returns the existing offset).
@(private)
string_table_add :: proc(st: ^String_Table, s: string) -> u32 {
	// Linear search; typical mesh counts are small.
	for off, i in st.offsets {
		next := len(st.bytes)
		if i + 1 < len(st.offsets) do next = int(st.offsets[i+1])
		// next is the NUL terminator of this string; exclude it.
		str_len := next - int(off)
		if str_len == len(s) {
			existing := string(st.bytes[off:next])
			if existing == s do return off
		}
	}
	off := u32(len(st.bytes))
	append(&st.bytes, s)
	append(&st.bytes, 0) // NUL terminator
	append(&st.offsets, off)
	return off
}

// ============================================================================
// Section helpers
// ============================================================================

@(private)
Writer :: struct {
	out:           ^os.File,
	file_offset:   int,
	section_table: [dynamic]BMESH_Section_Header,
	section_ids:   [dynamic]u32,
	strings:       String_Table,
}

// ============================================================================
// Shared .bmat lookup
// ============================================================================

// Bmat_Lookup owns the parsed materials.bmat (when present) for the whole
// conversion. The .bmodel's material_index is a slot in THIS container,
// which is the index the runtime resolves first.
@(private)
Bmat_Lookup :: struct {
	data:  []u8,
	view:  formats.Bmat_View,
	ok:    bool,
}

@(private)
bmat_lookup_load :: proc(lookup: ^Bmat_Lookup, root_dir: string) {
	lookup^ = {}
	path, join_err := filepath.join(
		{root_dir, "materials", "materials.bmat"},
		context.allocator,
	)
	if join_err != nil do return
	defer delete(path)

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		log.infof(
			"[asset_converter] %s not baked yet; .bmodel files will resolve materials by name",
			path,
		)
		return
	}
	view, ok := formats.bmat_view_parse(data, context.allocator)
	if !ok {
		log.warnf("[asset_converter] %s is not a valid .bmat; ignoring it", path)
		delete(data, context.allocator)
		return
	}
	lookup.data = data
	lookup.view = view
	lookup.ok = true
	log.infof("[asset_converter] loaded %d material(s) from %s", len(view.materials), path)
}

@(private)
bmat_lookup_destroy :: proc(lookup: ^Bmat_Lookup) {
	if lookup == nil do return
	if lookup.ok do formats.bmat_view_destroy(&lookup.view)
	if lookup.data != nil do delete(lookup.data, context.allocator)
	lookup^ = {}
}

// bmat_lookup_find returns the container index of `name`, or
// MATERIAL_INDEX_INVALID when the container is absent or has no such
// material.
@(private)
bmat_lookup_find :: proc(lookup: ^Bmat_Lookup, name: string) -> u32 {
	if lookup == nil || !lookup.ok || len(name) == 0 do return MATERIAL_INDEX_INVALID
	for &material, index in lookup.view.materials {
		if formats.bmat_material_name(&lookup.view, &material) == name {
			return u32(index)
		}
	}
	return MATERIAL_INDEX_INVALID
}

// ============================================================================
// Entry point
// ============================================================================

convert_asset :: proc(settings: Conversion_Settings) -> Conversion_Result {
	result: Conversion_Result
	result.output_path = settings.output_path

	if len(settings.source_path) == 0 {
		result.message = "source_path is empty"
		return result
	}
	if len(settings.output_path) == 0 {
		result.message = "output_path is empty"
		return result
	}

	// -- resolve the asset pipeline settings --
	ap: ^Core.Asset_Pipeline_Settings = settings.asset_pipeline_override
	if ap == nil do ap = Core.asset_pipeline_settings_get()

	// -- parse glTF --
	doc: gltf.GLTF_Document
	parse_res := gltf.gltf_parse_file(settings.source_path, &doc)
	if parse_res.error != .None {
		result.message = parse_res.message
		return result
	}
	defer gltf.gltf_document_destroy(&doc)

	log.info(fmt.tprintf("[asset_converter] converting %q -> %q", settings.source_path, settings.output_path))
	gltf.gltf_document_log_summary(&doc)

	log.info("[asset_converter] resolved renderer settings")

	if len(doc.meshes) == 0 {
		result.message = "glTF has no meshes"
		return result
	}

	// For v1 we convert ALL meshes from the default scene; each
	// primitive produces one .bmesh. The supplied `output_path`
	// becomes the base, with mesh + primitive index suffixes:
	//
	//   <output>                 -- mesh 0 primitive 0
	//   <output>_p1              -- mesh 0 primitive 1
	//   <output>_m1              -- mesh 1 primitive 0
	//   ...
	//
	// For most glTF files there's one primitive per mesh.

	base := settings.output_path
	ext := filepath.ext(base)
	stem := base[:len(base)-len(ext)] if len(ext) > 0 else base

	// -- resolve the asset-root layout --
	// The cooked output is:
	//   <root>/meshes/<model>_m<primitive>.bmesh
	//   <root>/models/<model>.bmodel
	// If the caller already points into a directory named "meshes", its
	// parent is the asset root. Otherwise the output file's directory is
	// treated as the mesh directory.
	//
	// `filepath.dir` / `filepath.base` return VIEWS into their input; they
	// are not allocations. Deleting one corrupts the heap (it frees a
	// pointer into the caller's path string), so only the strings created
	// with `filepath.join` below are ever deleted.
	out_dir := filepath.dir(settings.output_path)
	root_dir := filepath.dir(out_dir)
	if filepath.base(out_dir) != "meshes" {
		root_dir = out_dir
	}
	meshes_dir := out_dir
	models_dir, join_err := filepath.join({root_dir, "models"}, context.allocator)
	if join_err != nil {
		result.message = fmt.tprintf("could not join models dir: %v", join_err)
		return result
	}
	defer delete(models_dir)

	// The texture baker emits one shared materials.bmat for the whole map.
	// Reading it here is what lets the converter record the material's
	// CONTAINER INDEX instead of relying on the name alone. If the container
	// has not been baked yet, every mesh records MATERIAL_INDEX_INVALID and
	// the runtime resolves by name (which is why the cook must bake textures
	// before models).
	bmat: Bmat_Lookup
	bmat_lookup_load(&bmat, root_dir)
	defer bmat_lookup_destroy(&bmat)

	if len(meshes_dir) > 0 && !os.exists(meshes_dir) {
		if mk_err := os.make_directory_all(meshes_dir); mk_err != nil {
			result.message = fmt.tprintf("could not create %q: %v", meshes_dir, mk_err)
			return result
		}
	}
	if len(models_dir) > 0 && !os.exists(models_dir) {
		if mk_err := os.make_directory_all(models_dir); mk_err != nil {
			result.message = fmt.tprintf("could not create %q: %v", models_dir, mk_err)
			return result
		}
	}

	best_stats: Mesh_Stats
	converted_any := false
	any_fail := false
	failure_msg := ""
	last_model_path: string

	for mesh_i in 0..<len(doc.meshes) {
		mesh := &doc.meshes[mesh_i]
		if len(mesh.primitives) == 0 {
			log.warnf("[asset_converter] mesh %d has no primitives; skipping", mesh_i)
			continue
		}

		model_name := ""
		if len(mesh.name) > 0 {
			model_name = sanitize_asset_name(mesh.name)
		} else {
			model_name = fmt.tprintf("%s_m%d", sanitize_asset_name(filepath.base(stem)), mesh_i)
		}

		mesh_inputs := make([dynamic]Model_Mesh_Input, 0, len(mesh.primitives), context.allocator)
		defer delete(mesh_inputs)
		model_min := [3]f32{1e30, 1e30, 1e30}
		model_max := [3]f32{-1e30, -1e30, -1e30}
		model_has_bounds := false

		for prim_i in 0..<len(mesh.primitives) {
			prim := &mesh.primitives[prim_i]
			bmesh_name := fmt.tprintf("%s_m%d.bmesh", model_name, prim_i)
			out_path, pjoin_err := filepath.join({meshes_dir, bmesh_name}, context.allocator)
			if pjoin_err != nil {
				any_fail = true
				failure_msg = fmt.tprintf("join mesh path: %v", pjoin_err)
				continue
			}

			per_res := convert_primitive(
				&doc, prim, out_path,
				prim_i, ap^,
				settings.lods, settings.opt,
				settings.emit_skin,
			)
			if !per_res.ok {
				log.warnf("[asset_converter] mesh %d primitive %d failed: %s",
					mesh_i, prim_i, per_res.message)
				any_fail = true
				failure_msg = per_res.message
				delete(out_path)
				continue
			}

			converted_any = true
			if per_res.stats.vertex_count > 0 {
				best_stats = per_res.stats
			}

			// The texture baker emits one shared .bmat that groups every
			// material by name. The .bmodel records the container slot of
			// that material so the loader can resolve it by index; the
			// name stays as the secondary key and as the audit label.
			material_source := ""
			material_index := MATERIAL_INDEX_INVALID
			if len(per_res.material_name) > 0 {
				material_source = "materials/materials.bmat"
				material_index = bmat_lookup_find(&bmat, per_res.material_name)
				if material_index == MATERIAL_INDEX_INVALID {
					log.warnf(
						"[asset_converter] material %q is not present in materials.bmat yet; recording the name only",
						per_res.material_name,
					)
				}
			}
			append(&mesh_inputs, Model_Mesh_Input {
				bmesh_source    = fmt.tprintf("meshes/%s", bmesh_name),
				material_source = material_source,
				slot            = u32(prim_i),
				lod_count       = max(per_res.lod_count, 1),
				bounds_min      = per_res.bounds_min,
				bounds_max      = per_res.bounds_max,
				skin            = false,
				material_index  = material_index,
			})
			for axis in 0..<3 {
				if per_res.bounds_min[axis] < model_min[axis] do model_min[axis] = per_res.bounds_min[axis]
				if per_res.bounds_max[axis] > model_max[axis] do model_max[axis] = per_res.bounds_max[axis]
			}
			model_has_bounds = true
			delete(out_path)
		}

		if len(mesh_inputs) == 0 do continue

		bmodel_name := fmt.tprintf("%s.bmodel", model_name)
		bmodel_path, mjoin_err := filepath.join({models_dir, bmodel_name}, context.allocator)
		if mjoin_err != nil {
			any_fail = true
			failure_msg = fmt.tprintf("join model path: %v", mjoin_err)
			continue
		}
		if !model_has_bounds {
			model_min = {0, 0, 0}
			model_max = {0, 0, 0}
		}
		model_ok, model_msg := write_bmodel(
			bmodel_path,
			model_name,
			model_min,
			model_max,
			mesh_inputs[:],
		)
		if !model_ok {
			any_fail = true
			failure_msg = model_msg
		} else {
			last_model_path = bmodel_path
		}
	}

	if !converted_any {
		result.ok = false
		result.message = failure_msg if len(failure_msg) > 0 else "no meshes converted"
		return result
	}

	result.ok         = !any_fail
	result.stats      = best_stats
	result.message    = "ok"
	result.output_path = len(last_model_path) > 0 ? last_model_path : settings.output_path
	if any_fail do result.message = fmt.tprintf("partial: %s", failure_msg)
	return result
}

// MATERIAL_TEXTURE_SUFFIXES are the slot suffixes the texture baker
// strips when it groups the PNGs of one material. They must match the
// texture baker's SLOT_FILE_SUFFIX exactly, otherwise the converter and
// the baker disagree about a material's name.
@(private)
MATERIAL_TEXTURE_SUFFIXES := []string {
	"_baseColor",
	"_metallicRoughness",
	"_normal",
	"_emissive",
	"_occlusion",
}

// resolve_material_name returns the name the runtime uses to look the
// material up inside the shared .bmat container.
//
// The texture baker is authoritative: when the scene has a readable glTF
// material block it names every .bmat entry after the glTF material, so the
// converter must use the same name. The texture-stem fallback
// ("Lobby_Interior_Baked_baseColor.png" -> "Lobby_Interior_Baked") only
// applies to materials the glTF left unnamed, which is what older bakes did
// when they grouped PNGs by stem.
@(private)
resolve_material_name :: proc(doc: ^gltf.GLTF_Document, material_index: int) -> string {
	if material_index < 0 || material_index >= len(doc.materials) do return ""
	mat := &doc.materials[material_index]

	if len(mat.name) > 0 do return mat.name

	texture_index := mat.pbr.base_color_texture
	if texture_index < 0 do texture_index = mat.normal_texture
	if texture_index < 0 do texture_index = mat.emissive_texture
	if texture_index >= 0 {
		stem := texture_file_stem(doc, texture_index)
		if len(stem) > 0 {
			name := strip_texture_suffix(stem)
			if len(name) > 0 do return name
		}
	}
	return ""
}

// texture_file_stem returns the file stem of the image behind a
// texture: "textures/Lobby_Interior_Baked_baseColor.png" becomes
// "Lobby_Interior_Baked_baseColor".
@(private)
texture_file_stem :: proc(doc: ^gltf.GLTF_Document, texture_index: int) -> string {
	if texture_index < 0 || texture_index >= len(doc.textures) do return ""
	tex := &doc.textures[texture_index]
	if tex.source < 0 || tex.source >= len(doc.images) do return ""
	uri := doc.images[tex.source].uri
	if len(uri) == 0 do return ""

	base := filepath.base(uri)
	ext := filepath.ext(base)
	if len(ext) > 0 {
		return base[:len(base) - len(ext)]
	}
	return base
}

// strip_texture_suffix removes the slot suffix from a texture file stem.
@(private)
strip_texture_suffix :: proc(stem: string) -> string {
	for suffix in MATERIAL_TEXTURE_SUFFIXES {
		if strings.has_suffix(stem, suffix) {
			return stem[:len(stem) - len(suffix)]
		}
	}
	return stem
}

// convert_primitive handles a single GLTF primitive: extracts
// positions/normals/uvs/tangents, packs them into one interleaved
// vertex stream, optimizes it, generates the LOD chain and writes the
// .bmesh.
@(private)
convert_primitive :: proc(
	doc: ^gltf.GLTF_Document,
	prim: ^gltf.GLTF_Primitive,
	output_path: string,
	primitive_index: int,
	ap: Core.Asset_Pipeline_Settings,
	lods: LOD_Config,
	opt: Mesh_Opt_Options,
	emit_skin: bool,
) -> Conversion_Result {
	result: Conversion_Result

	// -- 1. extract attributes --
	pos_idx := gltf.gltf_find_attribute(prim, "POSITION")
	nrm_idx := gltf.gltf_find_attribute(prim, "NORMAL")
	uv_idx  := gltf.gltf_find_attribute(prim, "TEXCOORD_0")
	tan_idx := gltf.gltf_find_attribute(prim, "TANGENT")

	if pos_idx < 0 {
		result.message = fmt.tprintf("primitive %d: missing POSITION", primitive_index)
		return result
	}

	positions, pos_ok := read_accessor_f32_vec3(doc, pos_idx)
	if !pos_ok || len(positions) == 0 {
		result.message = fmt.tprintf("primitive %d: POSITION accessor invalid", primitive_index)
		return result
	}

	vertex_count := len(positions) / 3

	normals: [dynamic]f32
	if nrm_idx >= 0 {
		n, ok := read_accessor_f32_vec3(doc, nrm_idx)
		if ok {
			normals = n
		} else {
			normals = make([dynamic]f32, len(positions), context.allocator)
			for _, i in normals do normals[i] = 0
		}
	} else {
		normals = make([dynamic]f32, len(positions), context.allocator)
		for _, i in normals do normals[i] = 0
	}
	defer delete(normals)

	uvs: [dynamic]f32
	if uv_idx >= 0 {
		u, ok := read_accessor_f32_vec2(doc, uv_idx)
		if ok {
			uvs = u
		} else {
			uvs = make([dynamic]f32, vertex_count * 2, context.allocator)
		}
	} else {
		uvs = make([dynamic]f32, vertex_count * 2, context.allocator)
	}
	defer delete(uvs)

	tangents: [dynamic]f32
	has_tangents := false
	if tan_idx >= 0 {
		t, ok := read_accessor_f32_vec4(doc, tan_idx)
		if ok {
			tangents = t
			has_tangents = true
		} else {
			tangents = make([dynamic]f32, vertex_count * 4, context.allocator)
		}
	} else {
		tangents = make([dynamic]f32, vertex_count * 4, context.allocator)
	}
	defer delete(tangents)

	// -- 2. extract / generate indices --
	indices_u32, indices_ok := read_indices_u32(doc, prim.indices)
	if !indices_ok || len(indices_u32) == 0 {
		// Unindexed geometry: synthesize sequential indices.
		indices_u32 = make([dynamic]u32, vertex_count, context.allocator)
		for v in 0..<vertex_count do indices_u32[v] = u32(v)
	}
	defer delete(indices_u32)

	// -- 3. pack the interleaved vertex stream --
	// Every attribute lives in ONE record from here on, so the remap,
	// the cache reorder, the fetch reorder and the simplifier all keep
	// the attributes attached to their vertex.
	records := make([]Vertex_Record, vertex_count, context.allocator)
	defer delete(records)

	for v in 0..<vertex_count {
		rec: Vertex_Record
		rec.position = {positions[v*3+0], positions[v*3+1], positions[v*3+2]}

		nrm: [3]f32 = {0, 0, 1}
		if v*3+3 <= len(normals) {
			nrm = {normals[v*3+0], normals[v*3+1], normals[v*3+2]}
		}
		rec.normal = nrm

		uv: [2]f32 = {0, 0}
		if v*2+2 <= len(uvs) {
			uv = {uvs[v*2+0], uvs[v*2+1]}
		}
		rec.uv = uv

		tan: [4]f32 = {1, 0, 0, 1}
		if v*4+4 <= len(tangents) {
			tan = {tangents[v*4+0], tangents[v*4+1], tangents[v*4+2], tangents[v*4+3]}
		}
		rec.tangent = tan

		records[v] = rec
	}

	// -- 4. generate tangents when the source has none --
	// The tangents are generated BEFORE the remap so the LOD chain sees
	// them and the simplifier can preserve them.
	if !has_tangents && opt.generate_tangents {
		if !generate_vertex_tangents(records, indices_u32[:]) {
			log.warnf("[asset_converter] primitive %d: tangent generation failed; using the default tangent", primitive_index)
		} else {
			has_tangents = true
		}
	}

	// -- 5. optimize (remap + filter + cache reorder + fetch reorder) --
	opt_indices, opt_records, opt_ok := optimize_mesh(
		indices_u32[:],
		records,
		opt,
	)
	defer if opt_ok { delete(opt_indices) }
	defer if opt_ok { delete(opt_records) }
	if !opt_ok {
		result.message = "optimize_mesh failed"
		return result
	}

	// LOD chain generation. lod_indices[0] = optimized LOD 0 mesh.
	// The attribute-aware simplifier corrupts the heap on seam-heavy meshes
	// (reproduced with several Sponza primitives). A reduced vertex stream
	// repeats positions at attribute seams; fall back to position-only
	// simplification for those primitives. Positions-only LODs are stable.
	lod_opts := opt
	if lod_opts.simplify_attributes {
		unique_pos := make(map[[3]f32]bool, context.temp_allocator)
		for r in opt_records do unique_pos[r.position] = true
		dup_pos := len(opt_records) - len(unique_pos)
		delete(unique_pos)
		if dup_pos > 0 do lod_opts.simplify_attributes = false
	}
	lod_indices, lod_errors, lod_ok := generate_lod_chain(
		opt_indices,
		opt_records,
		lods,
		lod_opts,
	)
	defer {
		for li in lod_indices do delete(li)
		delete(lod_indices)
		delete(lod_errors)
	}
	if !lod_ok {
		result.message = "generate_lod_chain failed"
		return result
	}

	// -- 6. compute bounds on the optimized vertices --
	bounds := compute_mesh_bounds_records(opt_records)

	// -- 7. write the .bmesh --
	ap_ptr := ap
	write_res := write_bmesh(
		doc, prim,
		output_path,
		primitive_index,
		&ap_ptr,
		opt_indices, opt_records,
		lod_indices[:],
		lod_errors[:],
		bounds,
		emit_skin,
	)
	if !write_res.ok {
		result.message = write_res.message
		return result
	}

	result.ok = true
	result.message = "ok"
	result.output_path = output_path
	result.bounds_min = bounds.pos_min
	result.bounds_max = bounds.pos_max
	result.lod_count = u32(len(lod_indices))
	if prim.material >= 0 && prim.material < len(doc.materials) {
		result.material_name = resolve_material_name(doc, prim.material)
		// The glTF material index is NOT the index inside the shared
		// .bmat container (the texture baker builds that container from
		// the texture files). convert_asset resolves the container slot by
		// name against the baked materials.bmat.
		result.material_index = MATERIAL_INDEX_INVALID
	}
	result.stats = compute_mesh_stats(opt_indices, opt_records)
	return result
}

// ============================================================================
// Accessor helpers
// ============================================================================

@(private)
read_accessor_f32_vec3 :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([dynamic]f32, bool) {
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	if acc.type != .Vec3 {
		log.warnf("[asset_converter] accessor %d: expected Vec3, got %v", accessor_index, acc.type)
		return nil, false
	}
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 {
		log.warnf("[asset_converter] accessor %d: 0 raw bytes (buffer_view=%d count=%d)",
			accessor_index, acc.buffer_view, acc.count)
		return nil, false
	}
	out := make([dynamic]f32, acc.count * 3, context.allocator)
	switch acc.component_type {
	case .FLOAT:
		src := cast([^]f32)raw_data(raw)
		expected_bytes := acc.count * 3 * size_of(f32)
		if len(raw) < expected_bytes {
			log.warnf("[asset_converter] accessor %d: buffer truncated (%d/%d bytes)",
				accessor_index, len(raw), expected_bytes)
			available := len(raw) / size_of(f32)
			copy(out[:], src[:available])
		} else {
			copy(out[:], src[:acc.count * 3])
		}
	case .UNSIGNED_SHORT:
		src := cast([^]u16)raw_data(raw)
		for i in 0..<acc.count * 3 do out[i] = f32(src[i]) / 65535.0
	case .UNSIGNED_BYTE:
		src := raw_data(raw)
		for i in 0..<acc.count * 3 do out[i] = f32(src[i]) / 255.0
	case .SHORT:
		src := cast([^]i16)raw_data(raw)
		for i in 0..<acc.count * 3 do out[i] = f32(src[i]) / 32767.0
	case .BYTE:
		src := cast([^]i8)raw_data(raw)
		for i in 0..<acc.count * 3 do out[i] = f32(src[i]) / 127.0
	case .UNSIGNED_INT:
		src := cast([^]u32)raw_data(raw)
		for i in 0..<acc.count * 3 do out[i] = f32(src[i])
	case:
		log.warnf("[asset_converter] accessor %d: unsupported component type %v",
			accessor_index, acc.component_type)
		delete(out)
		return nil, false
	}
	return out, true
}

@(private)
read_accessor_f32_vec2 :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([dynamic]f32, bool) {
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	if acc.type != .Vec2 {
		// Some files pack UVs as Vec4 or normalize them; for v1 we
		// only support the common Vec2 + FLOAT case.
		log.warnf("[asset_converter] expected Vec2 UV accessor, got %v", acc.type)
		return nil, false
	}
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 do return nil, false
	out := make([dynamic]f32, acc.count * 2, context.allocator)
	switch acc.component_type {
	case .FLOAT:
		src := cast([^]f32)raw_data(raw)
		copy(out[:], src[:acc.count * 2])
	case .UNSIGNED_SHORT:
		src := cast([^]u16)raw_data(raw)
		for i in 0..<acc.count * 2 do out[i] = f32(src[i]) / 65535.0
	case .UNSIGNED_BYTE:
		src := raw_data(raw)
		for i in 0..<acc.count * 2 do out[i] = f32(src[i]) / 255.0
	case .SHORT:
		src := cast([^]i16)raw_data(raw)
		for i in 0..<acc.count * 2 do out[i] = f32(src[i]) / 32767.0
	case .BYTE:
		src := cast([^]i8)raw_data(raw)
		for i in 0..<acc.count * 2 do out[i] = f32(src[i]) / 127.0
	case .UNSIGNED_INT:
		src := cast([^]u32)raw_data(raw)
		for i in 0..<acc.count * 2 do out[i] = f32(src[i])
	case:
		delete(out)
		return nil, false
	}
	return out, true
}

@(private)
read_accessor_f32_vec4 :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([dynamic]f32, bool) {
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	if acc.type != .Vec4 do return nil, false
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 do return nil, false
	out := make([dynamic]f32, acc.count * 4, context.allocator)
	src := cast([^]f32)raw_data(raw)
	copy(out[:], src[:acc.count * 4])
	return out, true
}

@(private)
read_indices_u32 :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([dynamic]u32, bool) {
	if accessor_index < 0 do return nil, false
	if accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	if acc.type != .Scalar do return nil, false
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 do return nil, false
	out := make([dynamic]u32, acc.count, context.allocator)
	switch acc.component_type {
	case .UNSIGNED_INT:
		src := cast([^]u32)raw_data(raw)
		copy(out[:], src[:acc.count])
	case .UNSIGNED_SHORT:
		src := cast([^]u16)raw_data(raw)
		for i in 0..<acc.count do out[i] = u32(src[i])
	case .UNSIGNED_BYTE:
		src := raw_data(raw)
		for i in 0..<acc.count do out[i] = u32(src[i])
	case .SHORT:
		src := cast([^]i16)raw_data(raw)
		for i in 0..<acc.count do out[i] = u32(src[i])
	case .BYTE:
		src := cast([^]i8)raw_data(raw)
		for i in 0..<acc.count do out[i] = u32(src[i])
	case .FLOAT:
		// Indices must be integer. Float components are an error.
		log.warnf("[asset_converter] FLOAT component type not valid for indices")
		delete(out)
		return nil, false
	case:
		delete(out)
		return nil, false
	}
	return out, true
}
