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
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import mth "../../Core/BF_Math"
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

	// merge_meshes cooks every primitive of the glTF scene into ONE model,
	// baking each node's world transform into the vertices. When false each
	// glTF mesh becomes its own model (parts stay separable in the editor).
	merge_meshes: bool,
}

// merge_instance is one mesh usage in the scene: which glTF mesh and the
// world transform its node chain produced.
@(private)
Merge_Instance :: struct {
	mesh_index: int,
	world:      mth.Mat4,
}

@(private)
transform_point :: proc(m: mth.Mat4, p: [3]f32) -> [3]f32 {
	return {
		m[0] * p.x + m[4] * p.y + m[8] * p.z + m[12],
		m[1] * p.x + m[5] * p.y + m[9] * p.z + m[13],
		m[2] * p.x + m[6] * p.y + m[10] * p.z + m[14],
	}
}

@(private)
transform_dir :: proc(m: mth.Mat4, d: [3]f32) -> [3]f32 {
	return {
		m[0] * d.x + m[4] * d.y + m[8] * d.z,
		m[1] * d.x + m[5] * d.y + m[9] * d.z,
		m[2] * d.x + m[6] * d.y + m[10] * d.z,
	}
}

@(private)
normalize3 :: proc(v: [3]f32) -> [3]f32 {
	l := math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
	if l <= 1.0e-8 do return {0, 0, 1}
	return {v.x / l, v.y / l, v.z / l}
}

// normal_matrix returns transpose(inverse(world)) so normals stay
// perpendicular under non-uniform scale.
@(private)
normal_matrix :: proc(world: mth.Mat4) -> mth.Mat4 {
	inv, ok := mth.mat4_inverse(world)
	if !ok do return world
	return mth.Mat4{
		inv[0], inv[4], inv[8],  0,
		inv[1], inv[5], inv[9],  0,
		inv[2], inv[6], inv[10], 0,
		0,      0,      0,       1,
	}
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
// Cooked primitive
// ============================================================================

// Cooked_Primitive owns the optimized vertex / index data and the LOD chain
// for one primitive. It is handed to write_bmesh and freed by
// cooked_primitive_destroy.
@(private)
Cooked_Primitive :: struct {
	ok:            bool,
	message:       string,
	indices:       []u32,
	records:       []Vertex_Record,
	lod_indices:   [dynamic][]u32,
	lod_errors:    [dynamic]f32,
	bounds:        Mesh_Bounds,
	material_name: string,
	lod_count:     u32,
	stats:         Mesh_Stats,
}

@(private)
cooked_primitive_destroy :: proc(c: ^Cooked_Primitive) {
	if c.indices != nil do delete(c.indices)
	if c.records != nil do delete(c.records)
	for lod in c.lod_indices do delete(lod)
	delete(c.lod_indices)
	delete(c.lod_errors)
	c^ = {}
}

// ============================================================================
// Shared cooking state for the merged and per-mesh paths.
@(private)
Cook_State_Ptr :: struct {
	submeshes:     ^[dynamic]Submesh_Input,
	cooked:        ^[dynamic]Cooked_Primitive,
	submesh_index: ^u32,
	converted_any: ^bool,
	any_fail:      ^bool,
	failure_msg:   ^string,
	best_stats:    ^Mesh_Stats,
	bmesh_source:  string,
	bmat:          ^Bmat_Lookup,
	skin:          bool,
}

// Entry point
// ============================================================================

// Mesh_Cook collects the .bmodel entries for one glTF mesh. The combined
// .bmesh is shared by every mesh; an entry's `slot` is the global submesh
// index the loader reads.
@(private)
Mesh_Cook :: struct {
	model_name: string,
	bounds_min: [3]f32,
	bounds_max: [3]f32,
	has_bounds: bool,
	inputs:     [dynamic]Model_Mesh_Input,
}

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

	if len(doc.meshes) == 0 {
		result.message = "glTF has no meshes"
		return result
	}

	// A skinned glTF cooks its geometry to `.bSKM` and its rig to a separate
	// `.bSK`, mirroring the Unreal USkeletalMesh / USkeleton split.
	skinned := len(doc.skins) > 0

	// The whole glTF is cooked into ONE mesh file; every primitive becomes a
	// submesh in that file. Per-mesh .bmodel manifests keep the names the map
	// importer already references, so existing .bmap files stay valid.
	base := settings.output_path
	ext := filepath.ext(base)
	stem := base[:len(base)-len(ext)] if len(ext) > 0 else base

	mesh_ext := ".bmesh"
	if skinned do mesh_ext = ".bSKM"
	mesh_path := fmt.tprintf("%s%s", stem, mesh_ext)
	defer delete(mesh_path)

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
	skeletons_dir, skel_join_err := filepath.join({root_dir, "skeletons"}, context.allocator)
	if skel_join_err != nil {
		result.message = fmt.tprintf("could not join skeletons dir: %v", skel_join_err)
		return result
	}
	defer delete(skeletons_dir)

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
	if skinned && len(skeletons_dir) > 0 && !os.exists(skeletons_dir) {
		if mk_err := os.make_directory_all(skeletons_dir); mk_err != nil {
			result.message = fmt.tprintf("could not create %q: %v", skeletons_dir, mk_err)
			return result
		}
	}
	animations_dir, anim_join_err := filepath.join({root_dir, "animations"}, context.allocator)
	if anim_join_err != nil {
		result.message = fmt.tprintf("could not join animations dir: %v", anim_join_err)
		return result
	}
	defer delete(animations_dir)
	if skinned && len(animations_dir) > 0 && !os.exists(animations_dir) {
		if mk_err := os.make_directory_all(animations_dir); mk_err != nil {
			result.message = fmt.tprintf("could not create %q: %v", animations_dir, mk_err)
			return result
		}
	}

	// The rig is cooked once and shared: the model references it, and every
	// clip references the same skeleton id.
	skel_source := ""
	skel_input: Skeleton_Input
	skel_ok := false
	if skinned {
		skel_input, skel_ok = build_skeleton_input(&doc)
		if skel_ok {
			skel_source = fmt.tprintf("skeletons/%s.bSK", filepath.base(stem))
		}
	}
	defer {
		if skel_ok do delete(skel_input.joints)
	}

	// The texture baker emits one shared materials.bmat for the whole map.
	bmat: Bmat_Lookup
	bmat_lookup_load(&bmat, root_dir)
	defer bmat_lookup_destroy(&bmat)

	bmesh_name := filepath.base(mesh_path)
	bmesh_source := fmt.tprintf("meshes/%s", bmesh_name)

	cooked: [dynamic]Cooked_Primitive
	defer {
		for &c in cooked do cooked_primitive_destroy(&c)
		delete(cooked)
	}
	submeshes: [dynamic]Submesh_Input
	defer delete(submeshes)

	metas: [dynamic]Mesh_Cook
	defer {
		for &m in metas do delete(m.inputs)
		delete(metas)
	}

	best_stats: Mesh_Stats
	converted_any := false
	any_fail := false
	failure_msg := ""
	submesh_index: u32 = 0

	state := Cook_State_Ptr {
		submeshes     = &submeshes,
		cooked        = &cooked,
		submesh_index = &submesh_index,
		converted_any = &converted_any,
		any_fail      = &any_fail,
		failure_msg   = &failure_msg,
		best_stats    = &best_stats,
		bmesh_source  = bmesh_source,
		bmat          = &bmat,
		skin          = skinned,
	}

	if settings.merge_meshes {
		merged := Mesh_Cook {
			model_name = merged_model_name(&doc, stem),
			bounds_min = {1e30, 1e30, 1e30},
			bounds_max = {-1e30, -1e30, -1e30},
			inputs     = make([dynamic]Model_Mesh_Input, 0, len(doc.meshes), context.allocator),
		}
		instances := collect_scene_instances(&doc)
		defer delete(instances)
		for inst in instances {
			if inst.mesh_index < 0 || inst.mesh_index >= len(doc.meshes) do continue
			cook_mesh_primitives(&doc, inst.mesh_index, inst.world, settings, &state, &merged)
		}
		if len(merged.inputs) == 0 {
			delete(merged.inputs)
		} else {
			append(&metas, merged)
		}
	} else {
		for mesh_i in 0 ..< len(doc.meshes) {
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

			meta := Mesh_Cook {
				model_name = model_name,
				bounds_min = {1e30, 1e30, 1e30},
				bounds_max = {-1e30, -1e30, -1e30},
				inputs     = make([dynamic]Model_Mesh_Input, 0, len(mesh.primitives), context.allocator),
			}
			cook_mesh_primitives(&doc, mesh_i, mth.MAT4_IDENTITY, settings, &state, &meta)

			if len(meta.inputs) == 0 {
				delete(meta.inputs)
				continue
			}
			append(&metas, meta)
		}
	}

	if !converted_any {
		result.ok = false
		result.message = failure_msg if len(failure_msg) > 0 else "no meshes converted"
		return result
	}

	write_res := write_bmesh(mesh_path, submeshes[:], ap, settings.emit_skin || skinned)
	if !write_res.ok {
		result.ok = false
		result.message = write_res.message
		return result
	}

	if skel_ok {
		skel_name := fmt.tprintf("%s.bSK", filepath.base(stem))
		if skel_path, join_ok := filepath.join({skeletons_dir, skel_name}, context.allocator); join_ok == nil {
			if skel_res := write_bsk(skel_path, skel_input); !skel_res.ok {
				log.warnf("[asset_converter] skeleton write failed: %s", skel_res.message)
			}
			delete(skel_path)
		}

		animations := build_animation_inputs(
			&doc, &skel_input, skel_source, sanitize_asset_name(filepath.base(stem)),
		)
		defer {
			for &a in animations do delete(a.frames)
			delete(animations)
		}
		for &animation in animations {
			anim_name := fmt.tprintf("%s.bANIM", animation.name)
			if anim_path, anim_ok := filepath.join({animations_dir, anim_name}, context.allocator); anim_ok == nil {
				if anim_res := write_banim(anim_path, animation); !anim_res.ok {
					log.warnf("[asset_converter] animation write failed: %s", anim_res.message)
				}
				delete(anim_path)
			}
		}
	}

	last_model_path: string
	for &meta in metas {
		if !meta.has_bounds {
			meta.bounds_min = {0, 0, 0}
			meta.bounds_max = {0, 0, 0}
		}
		bmodel_name := fmt.tprintf("%s.bmodel", meta.model_name)
		bmodel_path, mjoin_err := filepath.join({models_dir, bmodel_name}, context.allocator)
		if mjoin_err != nil {
			any_fail = true
			failure_msg = fmt.tprintf("join model path: %v", mjoin_err)
			continue
		}
		model_ok, model_msg := write_bmodel(
			bmodel_path,
			meta.model_name,
			meta.bounds_min,
			meta.bounds_max,
			meta.inputs[:],
			skel_source,
		)
		if !model_ok {
			any_fail = true
			failure_msg = model_msg
			delete(bmodel_path)
		} else {
			last_model_path = bmodel_path
		}
	}

	remove_stale_primitive_meshes(meshes_dir, &doc)

	result.ok          = !any_fail
	result.stats       = best_stats
	result.message     = "ok"
	if any_fail do result.message = fmt.tprintf("partial: %s", failure_msg)
	result.output_path = len(last_model_path) > 0 ? last_model_path : settings.output_path
	if len(metas) > 0 {
		result.bounds_min = metas[0].bounds_min
		result.bounds_max = metas[0].bounds_max
	}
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

// remove_stale_primitive_meshes deletes the one-file-per-primitive outputs an
// older cook wrote. The combined .bmesh replaces them.
@(private)
remove_stale_primitive_meshes :: proc(meshes_dir: string, doc: ^gltf.GLTF_Document) {
	if len(meshes_dir) == 0 do return

	for mesh in doc.meshes {
		if len(mesh.name) == 0 do continue
		model_name := sanitize_asset_name(mesh.name)
		for prim_i in 0 ..< len(mesh.primitives) {
			name := fmt.tprintf("%s_m%d.bmesh", model_name, prim_i)
			path, err := filepath.join({meshes_dir, name}, context.allocator)
			if err != nil do continue
			_ = os.remove(path)
			delete(path)
		}
	}

	stem := filepath.base(doc.source_path)
	if ext := filepath.ext(stem); len(ext) > 0 do stem = stem[:len(stem) - len(ext)]
	stem = sanitize_asset_name(stem)
	for i in 0 ..< len(doc.meshes) {
		name := fmt.tprintf("%s_m%d.bmesh", stem, i)
		path, err := filepath.join({meshes_dir, name}, context.allocator)
		if err != nil do continue
		_ = os.remove(path)
		delete(path)
	}
}

// cook_primitive extracts, optimizes and generates the LOD chain for one
// glTF primitive. The caller owns the returned data.
// cook_mesh_primitives cooks every primitive of one glTF mesh with `world`
// baked into the vertices and appends the results to the shared lists.
@(private)
cook_mesh_primitives :: proc(
	doc: ^gltf.GLTF_Document,
	mesh_index: int,
	world: mth.Mat4,
	settings: Conversion_Settings,
	state: ^Cook_State_Ptr,
	meta: ^Mesh_Cook,
) {
	mesh := &doc.meshes[mesh_index]
	for prim_i in 0 ..< len(mesh.primitives) {
		prim := &mesh.primitives[prim_i]
		cooked_res := cook_primitive(doc, prim, prim_i, settings.lods, settings.opt, world)
		if !cooked_res.ok {
			log.warnf("[asset_converter] mesh %d primitive %d failed: %s",
				mesh_index, prim_i, cooked_res.message)
			state.any_fail^ = true
			state.failure_msg^ = cooked_res.message
			continue
		}

		state.converted_any^ = true
		if cooked_res.stats.vertex_count > 0 do state.best_stats^ = cooked_res.stats

		material_source := ""
		material_index := MATERIAL_INDEX_INVALID
		if len(cooked_res.material_name) > 0 {
			material_source = "materials/materials.bmat"
			material_index = bmat_lookup_find(state.bmat, cooked_res.material_name)
			if material_index == MATERIAL_INDEX_INVALID {
				log.warnf(
					"[asset_converter] material %q is not present in materials.bmat yet; recording the name only",
					cooked_res.material_name,
				)
			}
		}

		append(state.submeshes, Submesh_Input {
			indices       = cooked_res.indices,
			records       = cooked_res.records,
			lod_indices   = cooked_res.lod_indices[:],
			lod_errors    = cooked_res.lod_errors[:],
			bounds        = cooked_res.bounds,
			material_name = cooked_res.material_name,
		})
		append(&meta.inputs, Model_Mesh_Input {
			bmesh_source    = state.bmesh_source,
			material_source = material_source,
			slot            = state.submesh_index^,
			lod_count       = max(cooked_res.lod_count, 1),
			bounds_min      = cooked_res.bounds.pos_min,
			bounds_max      = cooked_res.bounds.pos_max,
			skin            = state.skin,
			material_index  = material_index,
		})
		state.submesh_index^ += 1

		for axis in 0 ..< 3 {
			if cooked_res.bounds.pos_min[axis] < meta.bounds_min[axis] do meta.bounds_min[axis] = cooked_res.bounds.pos_min[axis]
			if cooked_res.bounds.pos_max[axis] > meta.bounds_max[axis] do meta.bounds_max[axis] = cooked_res.bounds.pos_max[axis]
		}
		meta.has_bounds = true

		append(state.cooked, cooked_res)
	}
}

// node_local_matrix returns a node's local transform from TRS or a matrix.
@(private)
node_local_matrix :: proc(n: ^gltf.GLTF_Node) -> mth.Mat4 {
	if n.has_matrix {
		m: mth.Mat4
		for i in 0 ..< 16 do m[i] = n.matrix_data[i]
		return m
	}
	q := quaternion(w = n.rotation[3], x = n.rotation[0], y = n.rotation[1], z = n.rotation[2])
	return mth.mat4_from_trs(
		{n.translation[0], n.translation[1], n.translation[2]},
		q,
		{n.scale[0], n.scale[1], n.scale[2]},
	)
}

// collect_scene_instances flattens the default scene into (mesh, world)
// pairs. Shared meshes are duplicated per node, matching how the parts are
// laid out in the source scene.
@(private)
collect_scene_instances :: proc(doc: ^gltf.GLTF_Document, allocator := context.allocator) -> [dynamic]Merge_Instance {
	out := make([dynamic]Merge_Instance, 0, len(doc.meshes), allocator)
	if len(doc.scenes) == 0 do return out
	si := 0
	if doc.default_scene >= 0 && doc.default_scene < len(doc.scenes) do si = doc.default_scene
	visited := make([]bool, len(doc.nodes), context.temp_allocator)
	for root in doc.scenes[si].nodes {
		collect_node_instances(doc, root, mth.MAT4_IDENTITY, visited, &out)
	}
	return out
}

@(private)
collect_node_instances :: proc(
	doc: ^gltf.GLTF_Document,
	node_index: int,
	parent_world: mth.Mat4,
	visited: []bool,
	out: ^[dynamic]Merge_Instance,
) {
	if node_index < 0 || node_index >= len(doc.nodes) do return
	if visited[node_index] do return
	visited[node_index] = true
	n := &doc.nodes[node_index]
	world := mth.mat4_mul(parent_world, node_local_matrix(n))
	if n.mesh >= 0 do append(out, Merge_Instance{mesh_index = n.mesh, world = world})
	for c in n.children {
		collect_node_instances(doc, c, world, visited, out)
	}
}

// merged_model_name prefers the single scene root's name so the merged model
// reads like the asset, falling back to the file stem.
@(private)
merged_model_name :: proc(doc: ^gltf.GLTF_Document, stem: string) -> string {
	if len(doc.scenes) > 0 {
		si := 0
		if doc.default_scene >= 0 && doc.default_scene < len(doc.scenes) do si = doc.default_scene
		roots := doc.scenes[si].nodes
		if len(roots) == 1 {
			ni := roots[0]
			if ni >= 0 && ni < len(doc.nodes) && len(doc.nodes[ni].name) > 0 {
				return sanitize_asset_name(doc.nodes[ni].name)
			}
		}
	}
	return sanitize_asset_name(filepath.base(stem))
}

@(private)
cook_primitive :: proc(
	doc: ^gltf.GLTF_Document,
	prim: ^gltf.GLTF_Primitive,
	primitive_index: int,
	lods: LOD_Config,
	opt: Mesh_Opt_Options,
	world: mth.Mat4,
) -> (out: Cooked_Primitive) {
	bake := world != mth.MAT4_IDENTITY
	normal_mat := mth.MAT4_IDENTITY
	if bake do normal_mat = normal_matrix(world)
	// -- 1. extract attributes --
	pos_idx := gltf.gltf_find_attribute(prim, "POSITION")
	nrm_idx := gltf.gltf_find_attribute(prim, "NORMAL")
	uv_idx  := gltf.gltf_find_attribute(prim, "TEXCOORD_0")
	tan_idx := gltf.gltf_find_attribute(prim, "TANGENT")
	joint_idx  := gltf.gltf_find_attribute(prim, "JOINTS_0")
	weight_idx := gltf.gltf_find_attribute(prim, "WEIGHTS_0")

	if pos_idx < 0 {
		out.message = fmt.tprintf("primitive %d: missing POSITION", primitive_index)
		return
	}

	positions, pos_ok := read_accessor_f32_vec3(doc, pos_idx)
	if !pos_ok || len(positions) == 0 {
		out.message = fmt.tprintf("primitive %d: POSITION accessor invalid", primitive_index)
		return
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

	joints: [][4]u32
	if joint_idx >= 0 {
		j, ok := read_accessor_joints(doc, joint_idx)
		if ok do joints = j
	}
	defer delete(joints)

	weights: [][4]f32
	if weight_idx >= 0 {
		w, ok := read_accessor_weights(doc, weight_idx)
		if ok do weights = w
	}
	defer delete(weights)

	// -- 2. extract / generate indices --
	indices_u32, indices_ok := read_indices_u32(doc, prim.indices)
	if !indices_ok || len(indices_u32) == 0 {
		// Unindexed geometry: synthesize sequential indices.
		indices_u32 = make([dynamic]u32, vertex_count, context.allocator)
		for v in 0..<vertex_count do indices_u32[v] = u32(v)
	}
	defer delete(indices_u32)

	// -- 3. pack the interleaved vertex stream --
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

		if v < len(joints) {
			for k in 0 ..< 4 do rec.joints[k] = u8(min(joints[v][k], 255))
		}
		if v < len(weights) do rec.weights = weights[v]

		if bake {
			rec.position = transform_point(world, rec.position)
			rec.normal = normalize3(transform_dir(normal_mat, rec.normal))
			tangent_dir := normalize3(transform_dir(world, {rec.tangent[0], rec.tangent[1], rec.tangent[2]}))
			rec.tangent = {tangent_dir.x, tangent_dir.y, tangent_dir.z, rec.tangent[3]}
		}

		records[v] = rec
	}

	// -- 4. generate tangents when the source has none --
	if !has_tangents && opt.generate_tangents {
		if !generate_vertex_tangents(records, indices_u32[:]) {
			log.warnf("[asset_converter] primitive %d: tangent generation failed; using the default tangent", primitive_index)
		}
	}

	// -- 5. optimize (remap + filter + cache reorder + fetch reorder) --
	opt_indices, opt_records, opt_ok := optimize_mesh(
		indices_u32[:],
		records,
		opt,
	)
	if !opt_ok {
		out.message = "optimize_mesh failed"
		return
	}

	// -- 6. LOD chain generation. lod_indices[0] = optimized LOD 0 mesh. --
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
	if !lod_ok {
		delete(opt_indices)
		delete(opt_records)
		out.message = "generate_lod_chain failed"
		return
	}

	out.ok            = true
	out.message       = "ok"
	out.indices       = opt_indices
	out.records       = opt_records
	out.lod_indices   = lod_indices
	out.lod_errors    = lod_errors
	out.bounds        = compute_mesh_bounds_records(opt_records)
	out.lod_count     = u32(len(lod_indices))
	out.material_name = ""
	if prim.material >= 0 && prim.material < len(doc.materials) {
		out.material_name = resolve_material_name(doc, prim.material)
	}
	out.stats = compute_mesh_stats(opt_indices, opt_records)
	return
}

// ============================================================================
// Accessor helpers
// ============================================================================

@(private)
read_accessor_joints :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([][4]u32, bool) {
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 || acc.type != .Vec4 do return nil, false
	out := make([][4]u32, int(acc.count), context.allocator)
	#partial switch acc.component_type {
	case .UNSIGNED_BYTE:
		count := min(int(acc.count), len(raw) / 4)
		src := raw
		for v in 0 ..< count {
			off := v * 4
			out[v] = {u32(src[off]), u32(src[off + 1]), u32(src[off + 2]), u32(src[off + 3])}
		}
	case .UNSIGNED_SHORT:
		count := min(int(acc.count), len(raw) / 8)
		src := cast([^]u16)(raw_data(raw))
		for v in 0 ..< count {
			off := v * 4
			out[v] = {u32(src[off]), u32(src[off + 1]), u32(src[off + 2]), u32(src[off + 3])}
		}
	case:
		delete(out)
		return nil, false
	}
	return out, true
}

@(private)
read_accessor_weights :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([][4]f32, bool) {
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 || acc.type != .Vec4 do return nil, false
	out := make([][4]f32, int(acc.count), context.allocator)
	#partial switch acc.component_type {
	case .FLOAT:
		count := min(int(acc.count), len(raw) / 16)
		src := cast([^]f32)(raw_data(raw))
		for v in 0 ..< count {
			off := v * 4
			out[v] = {src[off], src[off + 1], src[off + 2], src[off + 3]}
		}
	case .UNSIGNED_BYTE:
		count := min(int(acc.count), len(raw) / 4)
		for v in 0 ..< count {
			off := v * 4
			out[v] = {f32(raw[off]) / 255, f32(raw[off + 1]) / 255, f32(raw[off + 2]) / 255, f32(raw[off + 3]) / 255}
		}
	case .UNSIGNED_SHORT:
		count := min(int(acc.count), len(raw) / 8)
		src := cast([^]u16)(raw_data(raw))
		for v in 0 ..< count {
			off := v * 4
			out[v] = {f32(src[off]) / 65535, f32(src[off + 1]) / 65535, f32(src[off + 2]) / 65535, f32(src[off + 3]) / 65535}
		}
	case:
		delete(out)
		return nil, false
	}
	return out, true
}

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
	switch acc.component_type {
	case .FLOAT:
		src := cast([^]f32)raw_data(raw)
		n := min(acc.count * 4, len(raw) / size_of(f32))
		copy(out[:], src[:n])
	case .UNSIGNED_SHORT:
		src := cast([^]u16)raw_data(raw)
		n := min(acc.count * 4, len(raw) / 2)
		for i in 0..<n do out[i] = f32(src[i]) / 65535.0
	case .UNSIGNED_BYTE:
		src := raw_data(raw)
		n := min(acc.count * 4, len(raw))
		for i in 0..<n do out[i] = f32(src[i]) / 255.0
	case .SHORT:
		src := cast([^]i16)raw_data(raw)
		n := min(acc.count * 4, len(raw) / 2)
		for i in 0..<n do out[i] = f32(src[i]) / 32767.0
	case .BYTE:
		src := cast([^]i8)raw_data(raw)
		n := min(acc.count * 4, len(raw))
		for i in 0..<n do out[i] = f32(src[i]) / 127.0
	case .UNSIGNED_INT:
		src := cast([^]u32)raw_data(raw)
		n := min(acc.count * 4, len(raw) / 4)
		for i in 0..<n do out[i] = f32(src[i])
	case:
		delete(out)
		return nil, false
	}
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
