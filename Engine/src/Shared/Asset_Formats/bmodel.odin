// Engine/src/Shared/Asset_Formats/bmodel.odin
//
// .bmodel (Bifrost Model) on-disk format + reader.
//
// A model is an ordered list of mesh slots. Each slot references exactly
// one cooked `.bmesh`, one cooked `.bmat`, its primitive slot inside the
// source mesh, its LOD count, and local bounds. Geometry stays in
// `.bmesh`; the model only groups it for the renderer.
//
// Sections:
//   1 STRINGS       shared string table (model name, mesh / material sources)
//   2 HEADER        BMODEL_Header
//   3 MODELS        BMODEL_Model[model_count]
//   4 MODEL_MESHES  BMODEL_Mesh[mesh_count], grouped by model.mesh_offset
//   5 SKELETONS     BMODEL_Skeleton[model_count] (optional)
//   6 IMPORT_SRC    BMODEL_Import_Source (optional)
//   7 NODES         BMODEL_Node[node_count] (optional; named sockets on static models)
//   8 PROVENANCE    BMODEL_Provenance (optional; generator/tool provenance)
//   9 WIND          BMODEL_Wind_Input (optional; foliage wind input)
//  10 MESH_INSTANCES       BMODEL_Mesh_Instance[] (optional; instanced shared base meshes)
//  11 MESH_INSTANCE_RANGES BMODEL_Mesh_Instance_Range[model_count] (optional)
//  12 MESH_MATERIAL_NAMES  u32[mesh_count] string offsets (optional material-name overrides)
//
// Models without MESH_INSTANCE_RANGES keep the legacy layout where every
// BMODEL_Mesh is one identity-transform draw slot. When ranges are present a
// model's BMODEL_Mesh entries are shared base meshes and the ranges name the
// mesh instances (transform + optional wind payload) that draw them.
//
// The baked model name is derived from the glTF mesh name so the map, the
// converter, and the loader cannot disagree.

package asset_formats

import "base:runtime"

BMODEL_MAGIC :: [4]u8{'B', 'M', 'O', 'D'}

BMODEL_VERSION_MAJOR :: u32(1)
BMODEL_VERSION_MINOR :: u32(6)
BMODEL_VERSION_PATCH :: u32(0)

BMODEL_VERSION :: u32(
	(BMODEL_VERSION_MAJOR << 24) |
	(BMODEL_VERSION_MINOR << 16) |
	(BMODEL_VERSION_PATCH << 0),
)

BMODEL_FLAG_NONE    :: u32(0)
BMODEL_FLAG_STATIC  :: u32(1 << 0)
BMODEL_FLAG_SKINNED :: u32(1 << 1)
BMODEL_FLAG_LITTLE_ENDIAN :: u32(1 << 2)

BMODEL_SECTION_NONE      :: u32(0)
BMODEL_SECTION_STRINGS   :: u32(1)
BMODEL_SECTION_HEADER    :: u32(2)
BMODEL_SECTION_MODELS    :: u32(3)
BMODEL_SECTION_MESHES    :: u32(4)
// SKELETONS is additive: one entry per model referencing its .bSK. Readers
// skip it when absent, so old .bmodel files stay valid.
BMODEL_SECTION_SKELETONS :: u32(5)
// IMPORT_SOURCE is additive: it names the scene (glTF/GLB) this model was
// cooked from, so the editor can reimport/regenerate LODs without asking.
BMODEL_SECTION_IMPORT_SOURCE :: u32(6)
// NODES is additive: a named node hierarchy for static models so a socket can
// be resolved to a node transform. Skinned models use the .bSK joint names
// instead. Readers skip it when absent.
BMODEL_SECTION_NODES :: u32(7)
// PROVENANCE is additive: it records the authoring tool, generator/schema
// versions, seed, source object id and resolved-parameter hash for generated
// models. Readers skip it when absent.
BMODEL_SECTION_PROVENANCE :: u32(8)
// WIND is additive: foliage/generated models publish the wind input the
// runtime chunk wind system may drive either the material or a skeletal clip
// with. Readers skip it when absent.
BMODEL_SECTION_WIND :: u32(9)
// MESH_INSTANCES / MESH_INSTANCE_RANGES are additive: modular models keep one
// BMODEL_Mesh per shared source mesh and draw it once per socket/transform in
// BMODEL_Mesh_Instance. Readers skip them for legacy models.
BMODEL_SECTION_MESH_INSTANCES :: u32(10)
BMODEL_SECTION_MESH_INSTANCE_RANGES :: u32(11)
// MESH_MATERIAL_NAMES is additive: one string offset per BMODEL_Mesh; zero
// inherits the referenced .bmesh submesh's material name.
BMODEL_SECTION_MESH_MATERIAL_NAMES :: u32(12)

// BMODEL_Mesh_Instance.flags bits:
//   bit 0      BMODEL_INSTANCE_FLAG_WIND (wind_packed/wind_pivot valid)
//   bits 8..11 LOD mask: bit N set means the instance is drawn at LOD N.
//              Zero means "all LODs" (legacy records / procedural identity).
BMODEL_INSTANCE_FLAG_WIND   :: u32(1 << 0)
BMODEL_INSTANCE_LOD_SHIFT   :: u32(8)
BMODEL_INSTANCE_LOD_MASK    :: u32(0xF)
BMODEL_INSTANCE_ALL_LODS    :: u32(0xF)

// bmodel_instance_lod_mask returns the LOD bits an instance participates in.
// A zero mask is the legacy/identity case: every supported LOD.
bmodel_instance_lod_mask :: proc(flags: u32) -> u32 {
	mask := (flags >> BMODEL_INSTANCE_LOD_SHIFT) & BMODEL_INSTANCE_LOD_MASK
	return mask == 0 ? BMODEL_INSTANCE_ALL_LODS : mask
}

BMODEL_WIND_FLAG_ENABLED  :: u32(1 << 0)
BMODEL_WIND_FLAG_MATERIAL :: u32(1 << 1)
BMODEL_WIND_FLAG_SKELETAL :: u32(1 << 2)

BMODEL_File_Header :: File_Header
BMODEL_Section_Header :: Section_Header

BMODEL_Header :: struct #packed {
	model_count: u32,
	mesh_count:  u32,
	reserved:    u64,
}

BMODEL_Model :: struct #packed {
	name_offset: u32,
	mesh_offset: u32, // index into MODELS' flattened mesh list
	mesh_count:  u32,
	flags:       u32,
	bounds_min:  [3]f32,
	bounds_max:  [3]f32,
}

BMODEL_Skeleton :: struct #packed {
	source_offset: u32,
}

BMODEL_Import_Source :: struct #packed {
	source_offset: u32,
}

// BMODEL_Provenance records how a generated model was authored. String offsets
// index the shared STRINGS table (0 = empty); id fields mirror the 128-bit
// authoring object id. Fixed 64-byte record.
BMODEL_Provenance :: struct #packed {
	tool_offset:           u32,
	tool_version_offset:   u32,
	part_offset:           u32,
	generator_version:     u32,
	schema_version:        u32,
	reserved0:             u32,
	reserved1:             u32,
	reserved2:             u32,
	seed:                  u64,
	parameters_hash:       u64,
	source_id_lo:          u64,
	source_id_hi:          u64,
}

// BMODEL_Wind_Input is the model-level wind descriptor consumed by the
// runtime chunk wind system. `direction` is the authored fallback breeze
// vector (runtime wind comes from the chunk wind field), `amplitude` the
// authored sway scale, `phase` a stable per-species offset and `droop` the
// gravity-sag response. `stiffness` (appended, reads as 0 for older files)
// raises the bend ramp at the trunk/branch base and locks limbs onto one
// coherent sway phase. Flags select whether material/GPU and/or skeletal wind
// should consume this input.
BMODEL_Wind_Input :: struct #packed {
	direction: [3]f32,
	strength:  f32,
	speed:     f32,
	rolling:   f32,
	amplitude: f32,
	phase:     f32,
	flags:     u32,
	droop:     f32,
	stiffness: f32,
}

// BMODEL_Node is one named transform of a static model. `parent` indexes the
// same array (BMODEL_NODE_ROOT for a root). `rotation` is xyzw.
BMODEL_NODE_ROOT :: u32(0xFFFFFFFF)
BMODEL_Node :: struct #packed {
	name_offset: u32,
	parent:      u32,
	position:    [3]f32,
	rotation:    [4]f32,
	scale:       [3]f32,
}

BMODEL_Mesh :: struct #packed {
	bmesh_source_offset:    u32,
	material_source_offset: u32,
	slot:                   u32,
	lod_count:              u32,
	bounds_min:             [3]f32,
	bounds_max:             [3]f32,
	skin_flag:              u32,
	// material_index is the slot of this mesh's material inside the
	// shared .bmat container. The loader resolves the material BY INDEX
	// first and only falls back to the name; without the index a name
	// mismatch silently binds material slot 0.
	material_index:         u32,
}

// BMODEL_Mesh_Instance is one drawable placement of a model-local base mesh
// (BMODEL_Mesh) with a TRS transform and an optional per-instance foliage wind
// payload. `wind_pivot` is in model space, `wind_packed` uses the same unorm8
// branch/trunk/droop/phase packing as Gpu_Vertex_Wind and `wind_extra` carries
// the same geodesic distance bits in 17..31. Older files omit wind_extra.
BMODEL_Mesh_Instance :: struct #packed {
	mesh_index:  u32,
	flags:       u32,
	position:    [3]f32,
	rotation:    [4]f32,
	scale:       [3]f32,
	wind_pivot:  [3]f32,
	wind_packed: u32,
	wind_extra:  u32,
}
#assert(size_of(BMODEL_Mesh_Instance) == 68)

BMODEL_Mesh_Instance_V1 :: struct #packed {
	mesh_index:  u32,
	flags:       u32,
	position:    [3]f32,
	rotation:    [4]f32,
	scale:       [3]f32,
	wind_pivot:  [3]f32,
	wind_packed: u32,
}
#assert(size_of(BMODEL_Mesh_Instance_V1) == 64)

BMODEL_Mesh_Instance_Range :: struct #packed {
	offset: u32,
	count:  u32,
}

Bmodel_View :: struct {
	container:            Container,
	header:               BMODEL_Header,
	strings:              []u8,
	models:               []BMODEL_Model,
	meshes:               []BMODEL_Mesh,
	skeletons:            []BMODEL_Skeleton,
	nodes:                []BMODEL_Node,
	provenance:           BMODEL_Provenance,
	has_provenance:       bool,
	wind:                 BMODEL_Wind_Input,
	has_wind:             bool,
	mesh_instances:       []BMODEL_Mesh_Instance,
	mesh_instance_ranges: []BMODEL_Mesh_Instance_Range,
	mesh_material_names:  []u32,
	// import_source_offset points into STRINGS when the file carries an
	// IMPORT_SOURCE section; has_import_source guards the empty case because
	// offset 0 is a valid string-table entry (the model name).
	has_import_source:    bool,
	import_source_offset: u32,
	allocator:            runtime.Allocator,
}

bmodel_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bmodel_View, ok: bool) {
	container, parsed := container_parse(data, BMODEL_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BMODEL_VERSION_MAJOR {
		bmodel_view_destroy(&view)
		return {}, false
	}

	if !read_struct_at(container_section(&container, BMODEL_SECTION_HEADER), &view.header) {
		bmodel_view_destroy(&view)
		return {}, false
	}

	model_bytes := container_section(&container, BMODEL_SECTION_MODELS)
	if len(model_bytes) % size_of(BMODEL_Model) != 0 {
		bmodel_view_destroy(&view)
		return {}, false
	}
	model_count := len(model_bytes) / size_of(BMODEL_Model)
	if model_count > 0 {
		view.models = make([]BMODEL_Model, model_count, allocator)
		runtime.mem_copy(raw_data(view.models), raw_data(model_bytes), len(model_bytes))
	}

	mesh_bytes := container_section(&container, BMODEL_SECTION_MESHES)
	if len(mesh_bytes) % size_of(BMODEL_Mesh) != 0 {
		bmodel_view_destroy(&view)
		return {}, false
	}
	mesh_count := len(mesh_bytes) / size_of(BMODEL_Mesh)
	if mesh_count > 0 {
		view.meshes = make([]BMODEL_Mesh, mesh_count, allocator)
		runtime.mem_copy(raw_data(view.meshes), raw_data(mesh_bytes), len(mesh_bytes))
	}

	skeleton_bytes := container_section(&container, BMODEL_SECTION_SKELETONS)
	if len(skeleton_bytes) > 0 {
		if len(skeleton_bytes) % size_of(BMODEL_Skeleton) != 0 {
			bmodel_view_destroy(&view)
			return {}, false
		}
		skeleton_count := len(skeleton_bytes) / size_of(BMODEL_Skeleton)
		view.skeletons = make([]BMODEL_Skeleton, skeleton_count, allocator)
		runtime.mem_copy(raw_data(view.skeletons), raw_data(skeleton_bytes), len(skeleton_bytes))
	}

	import_bytes := container_section(&container, BMODEL_SECTION_IMPORT_SOURCE)
	if len(import_bytes) >= size_of(BMODEL_Import_Source) {
		import_record: BMODEL_Import_Source
		if read_struct_at(import_bytes, &import_record) {
			view.import_source_offset = import_record.source_offset
			view.has_import_source = true
		}
	}

	view.strings = container_section(&container, BMODEL_SECTION_STRINGS)

	// Optional named nodes (static sockets). Missing = no sockets.
	if node_bytes := container_section(&container, BMODEL_SECTION_NODES); len(node_bytes) > 0 {
		if len(node_bytes) % size_of(BMODEL_Node) != 0 {
			bmodel_view_destroy(&view)
			return {}, false
		}
		node_count := len(node_bytes) / size_of(BMODEL_Node)
		view.nodes = make([]BMODEL_Node, node_count, allocator)
		runtime.mem_copy(raw_data(view.nodes), raw_data(node_bytes), len(node_bytes))
	}

	if provenance_bytes := container_section(&container, BMODEL_SECTION_PROVENANCE);
	   len(provenance_bytes) >= size_of(BMODEL_Provenance) {
		if read_struct_at(provenance_bytes, &view.provenance) {
			view.has_provenance = true
		}
	}

	// WIND sections written before stiffness existed are one f32 shorter; the
	// appended field reads as zero so those models keep their baked behavior.
	if wind_bytes := container_section(&container, BMODEL_SECTION_WIND);
	   len(wind_bytes) >= size_of(BMODEL_Wind_Input) - size_of(f32) {
		view.wind = {}
		runtime.mem_copy(
			&view.wind, raw_data(wind_bytes),
			min(len(wind_bytes), size_of(BMODEL_Wind_Input)),
		)
		view.has_wind = true
	}

	if instance_bytes := container_section(&container, BMODEL_SECTION_MESH_INSTANCES);
	   len(instance_bytes) > 0 {
		if len(instance_bytes) % size_of(BMODEL_Mesh_Instance) == 0 {
			instance_count := len(instance_bytes) / size_of(BMODEL_Mesh_Instance)
			view.mesh_instances = make([]BMODEL_Mesh_Instance, instance_count, allocator)
			runtime.mem_copy(raw_data(view.mesh_instances), raw_data(instance_bytes), len(instance_bytes))
		} else if len(instance_bytes) % size_of(BMODEL_Mesh_Instance_V1) == 0 {
			// Pre-wind_extra records: upgrade in place so readers stay one shape.
			instance_count := len(instance_bytes) / size_of(BMODEL_Mesh_Instance_V1)
			legacy := make([]BMODEL_Mesh_Instance_V1, instance_count, allocator)
			defer delete(legacy, allocator)
			runtime.mem_copy(raw_data(legacy), raw_data(instance_bytes), len(instance_bytes))
			view.mesh_instances = make([]BMODEL_Mesh_Instance, instance_count, allocator)
			for &src, i in legacy {
				view.mesh_instances[i] = BMODEL_Mesh_Instance {
					mesh_index  = src.mesh_index,
					flags       = src.flags,
					position    = src.position,
					rotation    = src.rotation,
					scale       = src.scale,
					wind_pivot  = src.wind_pivot,
					wind_packed = src.wind_packed,
				}
			}
		} else {
			bmodel_view_destroy(&view)
			return {}, false
		}
	}
	if range_bytes := container_section(&container, BMODEL_SECTION_MESH_INSTANCE_RANGES);
	   len(range_bytes) > 0 {
		if len(range_bytes) % size_of(BMODEL_Mesh_Instance_Range) != 0 {
			bmodel_view_destroy(&view)
			return {}, false
		}
		range_count := len(range_bytes) / size_of(BMODEL_Mesh_Instance_Range)
		view.mesh_instance_ranges = make([]BMODEL_Mesh_Instance_Range, range_count, allocator)
		runtime.mem_copy(raw_data(view.mesh_instance_ranges), raw_data(range_bytes), len(range_bytes))
	}
	if name_bytes := container_section(&container, BMODEL_SECTION_MESH_MATERIAL_NAMES);
	   len(name_bytes) > 0 {
		if len(name_bytes) % 4 != 0 {
			bmodel_view_destroy(&view)
			return {}, false
		}
		name_count := len(name_bytes) / 4
		view.mesh_material_names = make([]u32, name_count, allocator)
		runtime.mem_copy(raw_data(view.mesh_material_names), raw_data(name_bytes), len(name_bytes))
	}

	// Validate every model's mesh range exactly once.
	for model in view.models {
		if int(model.mesh_offset) + int(model.mesh_count) > mesh_count {
			bmodel_view_destroy(&view)
			return {}, false
		}
	}
	if len(view.mesh_instance_ranges) > 0 {
		if len(view.mesh_instance_ranges) != len(view.models) {
			bmodel_view_destroy(&view)
			return {}, false
		}
		for model, model_index in view.models {
			range := view.mesh_instance_ranges[model_index]
			if int(range.offset) + int(range.count) > len(view.mesh_instances) {
				bmodel_view_destroy(&view)
				return {}, false
			}
			for instance in view.mesh_instances[int(range.offset) : int(range.offset) + int(range.count)] {
				if instance.mesh_index >= model.mesh_count {
					bmodel_view_destroy(&view)
					return {}, false
				}
			}
		}
	} else if len(view.mesh_instances) > 0 {
		bmodel_view_destroy(&view)
		return {}, false
	}
	return view, true
}

bmodel_view_destroy :: proc(view: ^Bmodel_View) {
	if view == nil do return
	if view.models != nil do delete(view.models, view.allocator)
	if view.meshes != nil do delete(view.meshes, view.allocator)
	if view.skeletons != nil do delete(view.skeletons, view.allocator)
	if view.nodes != nil do delete(view.nodes, view.allocator)
	if view.mesh_instances != nil do delete(view.mesh_instances, view.allocator)
	if view.mesh_instance_ranges != nil do delete(view.mesh_instance_ranges, view.allocator)
	if view.mesh_material_names != nil do delete(view.mesh_material_names, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bmodel_name :: #force_inline proc(view: ^Bmodel_View, model: BMODEL_Model) -> string {
	return string_at(view.strings, model.name_offset)
}

bmodel_mesh_source :: #force_inline proc(view: ^Bmodel_View, mesh: BMODEL_Mesh) -> string {
	return string_at(view.strings, mesh.bmesh_source_offset)
}

bmodel_material_source :: #force_inline proc(view: ^Bmodel_View, mesh: BMODEL_Mesh) -> string {
	return string_at(view.strings, mesh.material_source_offset)
}

// bmodel_import_source returns the scene (glTF/GLB) this model was cooked from,
// or "" when the file predates the IMPORT_SOURCE section.
bmodel_import_source :: proc(view: ^Bmodel_View) -> string {
	if view == nil || !view.has_import_source do return ""
	return string_at(view.strings, view.import_source_offset)
}

// bmodel_skeleton_source returns the model's .bSK source, or "" when the file
// has no SKELETONS section (static model).
bmodel_skeleton_source :: proc(view: ^Bmodel_View, model_index: int) -> string {
	if view == nil || model_index < 0 || model_index >= len(view.skeletons) do return ""
	return string_at(view.strings, view.skeletons[model_index].source_offset)
}

// bmodel_node_name returns a named node's source name, or "".
bmodel_node_name :: #force_inline proc(view: ^Bmodel_View, node_index: int) -> string {
	if view == nil || node_index < 0 || node_index >= len(view.nodes) do return ""
	return string_at(view.strings, view.nodes[node_index].name_offset)
}

// bmodel_find_node resolves a socket/node name to its index, or -1.
bmodel_find_node :: proc(view: ^Bmodel_View, name: string) -> int {
	if view == nil || len(name) == 0 do return -1
	for _, node in view.nodes {
		if bmodel_node_name(view, node) == name do return node
	}
	return -1
}

// bmodel_provenance returns the model's provenance record when present.
bmodel_provenance :: proc(view: ^Bmodel_View) -> (provenance: BMODEL_Provenance, ok: bool) {
	if view == nil || !view.has_provenance do return {}, false
	return view.provenance, true
}

bmodel_provenance_tool :: #force_inline proc(view: ^Bmodel_View) -> string {
	if view == nil || !view.has_provenance do return ""
	return string_at(view.strings, view.provenance.tool_offset)
}

bmodel_provenance_tool_version :: #force_inline proc(view: ^Bmodel_View) -> string {
	if view == nil || !view.has_provenance do return ""
	return string_at(view.strings, view.provenance.tool_version_offset)
}

bmodel_provenance_part :: #force_inline proc(view: ^Bmodel_View) -> string {
	if view == nil || !view.has_provenance do return ""
	return string_at(view.strings, view.provenance.part_offset)
}

// bmodel_wind returns the model-level wind input when the WIND section is
// present. The chunk wind system can feed this directly into the material or
// scale/rotate the authored skeletal wind clip.
bmodel_wind :: proc(view: ^Bmodel_View) -> (wind: BMODEL_Wind_Input, ok: bool) {
	if view == nil || !view.has_wind do return {}, false
	return view.wind, true
}

bmodel_wind_enabled :: #force_inline proc(wind: BMODEL_Wind_Input) -> bool {
	return (wind.flags & BMODEL_WIND_FLAG_ENABLED) != 0
}

bmodel_wind_material_enabled :: #force_inline proc(wind: BMODEL_Wind_Input) -> bool {
	return (wind.flags & BMODEL_WIND_FLAG_MATERIAL) != 0
}

bmodel_wind_skeletal_enabled :: #force_inline proc(wind: BMODEL_Wind_Input) -> bool {
	return (wind.flags & BMODEL_WIND_FLAG_SKELETAL) != 0
}

// bmodel_model_mesh_instances returns the model's explicit mesh instance slice,
// or nil when the file predates the MESH_INSTANCE sections (every BMODEL_Mesh
// is then one identity draw slot).
bmodel_model_mesh_instances :: proc(
	view: ^Bmodel_View,
	model_index: int,
) -> []BMODEL_Mesh_Instance {
	if view == nil || model_index < 0 || model_index >= len(view.mesh_instance_ranges) do return nil
	range := view.mesh_instance_ranges[model_index]
	start := int(range.offset)
	end := start + int(range.count)
	if start < 0 || end > len(view.mesh_instances) do return nil
	return view.mesh_instances[start:end]
}

// bmodel_mesh_material_name returns the optional per-mesh material name
// override; empty means the loader uses the .bmesh submesh name.
bmodel_mesh_material_name :: proc(view: ^Bmodel_View, mesh_index: int) -> string {
	if view == nil || mesh_index < 0 || mesh_index >= len(view.mesh_material_names) do return ""
	offset := view.mesh_material_names[mesh_index]
	if offset == 0 do return ""
	return string_at(view.strings, offset)
}
