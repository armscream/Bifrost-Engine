// Engine/src/Tools/asset_cook/types.odin
//
// glTF-independent cooked inputs. The asset converter builds these from a glTF
// document; the foliage generator will build them directly from generated
// geometry. The writers in this package never see a glTF document, so callers
// do not have to construct a fake one.

package asset_cook

import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"

// Write_Result is the shared success/message pair every writer returns.
Write_Result :: struct {
	ok:      bool,
	message: string,
}

// MATERIAL_INDEX_INVALID marks a mesh whose material could not be located in
// the shared .bmat container. The loader then falls back to the name.
MATERIAL_INDEX_INVALID :: u32(0xFFFFFFFF)

// Cook_Submesh is one cooked primitive handed to cook_write_bmesh. The slices
// are borrowed and must stay valid until the call returns.
Cook_Submesh :: struct {
	indices:       []u32,
	records:       []Vertex_Record,
	lod_indices:   [][]u32,
	lod_errors:    []f32,
	bounds:        Mesh_Bounds,
	material_name: string,
}

// Cook_Model_Mesh is one mesh slot of a .bmodel manifest.
Cook_Model_Mesh :: struct {
	bmesh_source:    string,
	material_source: string,
	slot:            u32,
	lod_count:       u32,
	bounds_min:      [3]f32,
	bounds_max:      [3]f32,
	skin:            bool,
	material_index:  u32,
	// material_name optionally overrides the .bmesh submesh's material name
	// (empty inherits it). Modular foliage modules use it to bind the species
	// material slots without rewriting the shared source mesh.
	material_name:   string,
}

// Cook_Model_Mesh_Instance places one model-local base mesh (index into the
// model's mesh list) with a TRS transform and optional per-instance wind.
// A manifest with instances makes its meshes shared base geometry instead of
// one draw slot per mesh.
Cook_Model_Mesh_Instance :: struct {
	mesh_index:  u32,
	// flags uses BMODEL_INSTANCE_* bits: bit 0 wind payload, bits 8..11 the LOD
	// bit mask (zero = all LODs).
	flags:       u32,
	position:    [3]f32,
	rotation:    [4]f32,
	scale:       [3]f32,
	wind_pivot:  [3]f32,
	wind_packed: u32,
	wind_extra:  u32,
}

// Cook_Model_Wind is optional model-level wind metadata written into the
// additive WIND section so a runtime chunk wind system can drive materials or
// skeletal wind clips.
Cook_Model_Wind :: struct {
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

// Cook_Model_Provenance is optional generator metadata written into a
// `.bmodel` PROVENANCE section. All strings are borrowed for the write call.
Cook_Model_Provenance :: struct {
	tool:              string,
	tool_version:      string,
	part:              string,
	generator_version: u32,
	schema_version:    u32,
	seed:              u64,
	parameters_hash:   u64,
	source_id_lo:      u64,
	source_id_hi:      u64,
}

// Cook_Model_Node is one named transform of a static model, cooked for socket
// resolution. `name` is borrowed by cook_write_bmodel; `parent` is an index
// into the model's node array, or COOK_NODE_ROOT for a root.
COOK_NODE_ROOT :: u32(0xFFFFFFFF)
Cook_Model_Node :: struct {
	name:     string,
	parent:   u32,
	position: [3]f32,
	rotation: [4]f32,
	scale:    [3]f32,
}

// Cook_Skeleton_Joint is one joint of a cooked `.bSK` rig. `name` is the source
// node name (usually the glTF node name) and is borrowed by cook_write_bsk.
// `alias_name` is the pre-rename name when an armature renamed the joint.
Cook_Skeleton_Joint :: struct {
	node_index:   u32,
	parent:       u32,
	local:        mth.Mat4,
	inverse_bind: mth.Mat4,
	name:         string,
	alias_name:   string,
}

// Cook_Skeleton_Constraint is the optional per-joint procedural constraint
// metadata written into `.bSK`'s additive CONSTRAINTS section.
Cook_Skeleton_Constraint :: struct {
	stiffness:        f32,
	damping:          f32,
	bend_limit_deg:   f32,
	twist_limit_deg:  f32,
	radial_scalar:    f32,
	length_scalar:    f32,
	density:          f32,
	breakable_chance: f32,
	style:            u8, // 0 absolute, 1 relative
}

// Cook_Skeleton is the cooked rig shared by a skinned mesh and its clips.
// `joints` is borrowed by cook_write_bsk. `import_source` is the optional scene
// path recorded for the editor's reimport lookup. `constraints` is an optional
// per-joint slice parallel to `joints`; nil omits the section.
Cook_Skeleton :: struct {
	name:          string,
	id:            u64,
	joints:        []Cook_Skeleton_Joint,
	import_source: string,
	constraints:   []Cook_Skeleton_Constraint,
}

// Cook_Convex_Hull is one convex collision hull handed to cook_write_bcol.
// `vertices` are world-space hull points; `planes` are outward half-spaces in
// the same space. Both slices are borrowed for the call.
Cook_Convex_Hull :: struct {
	vertices: [][3]f32,
	planes:   []formats.BCOL_Plane,
}

// Cook_Animation is one dense, resampled `.bANIM` clip. `frames` is borrowed by
// cook_write_banim and is laid out frame-major in skeleton joint order.
Cook_Animation :: struct {
	name:            string,
	skeleton_source: string,
	skeleton_id:     u64,
	sample_rate:     f32,
	duration:        f32,
	frame_count:     u32,
	joint_count:     u32,
	frames:          []formats.BANIM_Joint_TRS,
}
