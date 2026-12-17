// Foliage asset output through the shared glTF-independent cook API. Static
// output writes `.bmesh` plus `.bmodel`; skeletal output additionally writes the
// rig `.bSK` and an idle sway clip `.bANIM`.
package BF_Foliage

import "core:fmt"
import "core:math"
import "core:mem"
import "core:strings"

import Core "../../Core"
import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"
import cook "../../Tools/asset_cook"

Foliage_Bake_Result :: struct {
	ok:               bool,
	message:          string, // owned
	mesh_path:        string, // owned
	model_path:       string, // owned
	skeleton_path:    string, // owned
	animation_path:   string, // owned
	mesh_source:      string, // owned
	skeleton_source:  string, // owned
	vertex_count:     int,
	triangle_count:   int,
	lod_count:        int,
	material_count:   int,
	joint_count:      int,
	socket_count:     int,
	modular_attached: int,
	modular_fallback: int,

	// Split trunk/branch output fields. Reused parts leave the path fields empty
	// and record the referenced asset source in trunk_reuse_source/branch_reuse_source.
	trunk_mesh_path:    string, // owned
	trunk_model_path:   string, // owned
	trunk_mesh_source:  string, // owned
	trunk_reuse_source: string, // owned
	branch_mesh_path:    string, // owned
	branch_model_path:   string, // owned
	branch_mesh_source:  string, // owned
	branch_reuse_source: string, // owned
	trunk_reused:        bool,
	branch_reused:       bool,
	variation_manifest_path: string, // owned
}

foliage_bake_result_free :: proc(
	result: ^Foliage_Bake_Result,
	allocator: mem.Allocator = context.allocator,
) {
	if result == nil do return
	if len(result.message) > 0 do delete(result.message, allocator)
	if len(result.mesh_path) > 0 do delete(result.mesh_path, allocator)
	if len(result.model_path) > 0 do delete(result.model_path, allocator)
	if len(result.skeleton_path) > 0 do delete(result.skeleton_path, allocator)
	if len(result.animation_path) > 0 do delete(result.animation_path, allocator)
	if len(result.mesh_source) > 0 do delete(result.mesh_source, allocator)
	if len(result.skeleton_source) > 0 do delete(result.skeleton_source, allocator)
	if len(result.trunk_mesh_path) > 0 do delete(result.trunk_mesh_path, allocator)
	if len(result.trunk_model_path) > 0 do delete(result.trunk_model_path, allocator)
	if len(result.trunk_mesh_source) > 0 do delete(result.trunk_mesh_source, allocator)
	if len(result.trunk_reuse_source) > 0 do delete(result.trunk_reuse_source, allocator)
	if len(result.branch_mesh_path) > 0 do delete(result.branch_mesh_path, allocator)
	if len(result.branch_model_path) > 0 do delete(result.branch_model_path, allocator)
	if len(result.branch_mesh_source) > 0 do delete(result.branch_mesh_source, allocator)
	if len(result.branch_reuse_source) > 0 do delete(result.branch_reuse_source, allocator)
	if len(result.variation_manifest_path) > 0 do delete(result.variation_manifest_path, allocator)
	result^ = {}
}

@(private)
foliage_cook_set_error :: proc(result: ^Foliage_Bake_Result, message: string, allocator: mem.Allocator) {
	result.ok = false
	if len(result.message) > 0 do delete(result.message, allocator)
	result.message = strings.clone(message, allocator)
}




@(private)
foliage_cook_material_submeshes :: proc(
	species: ^Foliage_Species,
	generation: ^Foliage_Generation,
	skinned: bool,
	rig: ^Foliage_Rig,
	lod_limit: int,
	allocator: mem.Allocator,
	cancel: ^b32 = nil,
) -> (
	submeshes: [dynamic]cook.Cook_Submesh,
	model_meshes: [dynamic]cook.Cook_Model_Mesh,
	bound_min, bound_max: [3]f32,
	vertex_count, triangle_count: int,
	ok: bool,
) {
	bound_min = {1e30, 1e30, 1e30}
	bound_max = {-1e30, -1e30, -1e30}
	if len(generation.lods) == 0 do return nil, nil, bound_min, bound_max, 0, 0, false
	lod_count := min(lod_limit, len(generation.lods))
	if lod_count <= 0 do return nil, nil, bound_min, bound_max, 0, 0, false

	for material_index in 0 ..< FOLIAGE_MATERIAL_COUNT {
		if foliage_generation_cancelled(cancel) do break
		total_vertices := 0
		for lod_index in 0 ..< lod_count {
			total_vertices += len(generation.lods[lod_index].submeshes[material_index].vertices)
		}
		if total_vertices == 0 do continue

		records := make([]cook.Vertex_Record, total_vertices, allocator)
		lod_indices: [dynamic][]u32
		lod_errors: [dynamic]f32
		vertex_cursor := 0
		for lod_index in 0 ..< lod_count {
			source := &generation.lods[lod_index].submeshes[material_index]
			vertex_base := u32(vertex_cursor)
			for vertex in source.vertices {
				record := cook.Vertex_Record {
					position = vertex.position,
					normal   = vertex.normal,
					uv       = vertex.uv,
					tangent  = vertex.tangent,
					joints   = {0, 0, 0, 0},
					weights  = {0, 0, 0, 0},
				}
				if skinned && rig != nil {
					joint := foliage_rig_joint_for_lod(rig, lod_index, vertex.segment_id)
					record.joints = {joint, 0, 0, 0}
					record.weights = {1, 0, 0, 0}
				}
				records[vertex_cursor] = record
				vertex_cursor += 1
			}
			indices := make([]u32, len(source.indices), allocator)
			for index, i in source.indices do indices[i] = index + vertex_base
			append(&lod_indices, indices)
			append(&lod_errors, lod_index == 0 ? f32(0) : f32(0.01) * f32(lod_index))
		}

		bounds := cook.compute_mesh_bounds_records(records)
		append(&submeshes, cook.Cook_Submesh {
			indices       = nil,
			records       = records,
			lod_indices   = lod_indices[:],
			lod_errors    = lod_errors[:],
			bounds        = bounds,
			material_name = foliage_material_name(Foliage_Material(material_index)),
		})
		append(&model_meshes, cook.Cook_Model_Mesh {
			bmesh_source    = "",
			material_source = species.output.material_source,
			slot            = u32(len(model_meshes)),
			lod_count       = u32(len(lod_indices)),
			bounds_min      = bounds.pos_min,
			bounds_max      = bounds.pos_max,
			skin            = skinned,
			material_index  = cook.MATERIAL_INDEX_INVALID,
		})
		vertex_count += total_vertices
		triangle_count += len(generation.lods[0].submeshes[material_index].indices) / 3
		for axis in 0 ..< 3 {
			bound_min[axis] = min(bound_min[axis], bounds.pos_min[axis])
			bound_max[axis] = max(bound_max[axis], bounds.pos_max[axis])
		}
		// lod_indices is handed to the Cook_Submesh above and freed after the
		// writer returns; records are freed in the same cleanup block.
		_ = lod_indices
		_ = lod_errors
	}
	return submeshes, model_meshes, bound_min, bound_max, vertex_count, triangle_count, len(submeshes) > 0
}

@(private)
foliage_cook_free_submeshes :: proc(
	submeshes: ^[dynamic]cook.Cook_Submesh,
	allocator: mem.Allocator,
) {
	if submeshes == nil do return
	for &submesh in submeshes^ {
		if submesh.records != nil do delete(submesh.records, allocator)
		if submesh.lod_indices != nil {
			for indices in submesh.lod_indices {
				if indices != nil do delete(indices, allocator)
			}
			delete(submesh.lod_indices, allocator)
		}
		if submesh.lod_errors != nil do delete(submesh.lod_errors, allocator)
	}
	delete(submeshes^)
	submeshes^ = nil
}

@(private)
Foliage_Rig :: struct {
	joints:               []cook.Cook_Skeleton_Joint,
	constraints:          []cook.Cook_Skeleton_Constraint,
	joint_names:          []string,
	joint_by_segment:     map[u64]u8,
	lod_joint_by_segment: [FOLIAGE_MAX_LODS]map[u64]u8,
	lod_joint_counts:     [FOLIAGE_MAX_LODS]int,
	joint_count:          int,
	skeleton_id:          u64,
}

@(private)
foliage_rig_destroy :: proc(rig: ^Foliage_Rig, allocator: mem.Allocator) {
	if rig == nil do return
	for name in rig.joint_names {
		if len(name) > 0 do delete(name, allocator)
	}
	if rig.joint_names != nil do delete(rig.joint_names, allocator)
	if rig.joints != nil do delete(rig.joints, allocator)
	if rig.constraints != nil do delete(rig.constraints, allocator)
	delete(rig.joint_by_segment)
	for &remap in rig.lod_joint_by_segment {
		if remap != nil do delete(remap)
	}
	rig^ = {}
}

@(private)
foliage_rig_segment_retained_at_lod :: proc(
	seg: ^Foliage_Segment,
	lod, depth_limit: u32,
) -> bool {
	switch seg.kind {
	case .Trunk:  return true
	case .Root:   return lod <= 1
	case .Branch: return seg.depth <= depth_limit
	}
	return true
}

@(private)
foliage_rig_joint_for_lod :: proc(rig: ^Foliage_Rig, lod: int, segment_id: u64) -> u8 {
	if rig == nil do return 0
	if lod >= 0 && lod < FOLIAGE_MAX_LODS {
		if remap := rig.lod_joint_by_segment[lod]; remap != nil {
			if joint, found := remap[segment_id]; found do return joint
		}
	}
	if joint, found := rig.joint_by_segment[segment_id]; found do return joint
	return 0
}

@(private)
foliage_build_rig :: proc(
	species: ^Foliage_Species,
	skeleton: ^Foliage_Skeleton,
	allocator: mem.Allocator,
) -> Foliage_Rig {
	rig: Foliage_Rig
	if skeleton == nil || len(skeleton.segments) == 0 do return rig
	bone_limit := clamp(int(species.animation.bone_limit), 1, FOLIAGE_RUNTIME_MAX_JOINTS)
	max_joints := min(bone_limit, len(skeleton.segments))
	segment_index := make(map[u64]int, len(skeleton.segments), allocator)
	defer delete(segment_index)
	for &seg, i in skeleton.segments do segment_index[seg.id] = i

	joint_of_segment := make([]i32, len(skeleton.segments), allocator)
	defer delete(joint_of_segment, allocator)
	for &joint in joint_of_segment do joint = -1
	joint_starts := make([] [3]f32, max_joints, allocator)
	defer delete(joint_starts, allocator)
	bone_segments := make([]int, max_joints, allocator)
	defer delete(bone_segments, allocator)
	joint_count := 0
	for &seg, i in skeleton.segments {
		if seg.kind == .Root do continue
		if joint_count >= max_joints do break
		joint_of_segment[i] = i32(joint_count)
		joint_starts[joint_count] = seg.start
		bone_segments[joint_count] = i
		joint_count += 1
	}
	// Any segment without its own bone inherits its nearest ancestor bone.
	for &seg, i in skeleton.segments {
		if joint_of_segment[i] >= 0 do continue
		parent := seg.parent_id
		for steps in 0 ..< 64 {
			if parent == 0 do break
			if parent_seg_index, found := segment_index[parent]; found {
				if joint_of_segment[parent_seg_index] >= 0 {
					joint_of_segment[i] = joint_of_segment[parent_seg_index]
					break
				}
				parent = skeleton.segments[parent_seg_index].parent_id
			} else {
				break
			}
			_ = steps
		}
	}

	joints := make([]cook.Cook_Skeleton_Joint, joint_count, allocator)
	names := make([]string, joint_count, allocator)
	joint_by_segment := make(map[u64]u8, len(skeleton.segments), allocator)
	for &seg, i in skeleton.segments {
		joint := joint_of_segment[i]
		if joint < 0 do continue
		joint_by_segment[seg.id] = u8(clamp(int(joint), 0, 255))
	}

	constraints: []cook.Cook_Skeleton_Constraint
	if species.constraints.enabled {
		constraints = make([]cook.Cook_Skeleton_Constraint, joint_count, allocator)
		c := species.constraints
		for j in 0 ..< joint_count {
			constraints[j] = cook.Cook_Skeleton_Constraint {
				stiffness        = clamp(c.stiffness, 0, 1),
				damping          = clamp(c.damping, 0, 1),
				bend_limit_deg   = clamp(c.bend_limit_deg, 0, 180),
				twist_limit_deg  = clamp(c.twist_limit_deg, 0, 180),
				radial_scalar    = max(c.radial_scalar, 0),
				length_scalar    = max(c.length_scalar, 0),
				density          = max(c.density, 0),
				breakable_chance = clamp(c.breakable_chance, 0, 1),
				style            = u8(c.bone_style),
			}
		}
	}

	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	for j in 0 ..< joint_count {
		i := bone_segments[j]
		seg := skeleton.segments[i]
		parent_joint: u32 = cook.COOK_NODE_ROOT
		parent_start := [3]f32{}
		if seg.parent_id != 0 {
			if parent_seg_index, found := segment_index[seg.parent_id]; found {
				parent_bone := joint_of_segment[parent_seg_index]
				if parent_bone >= 0 && int(parent_bone) != j {
					parent_joint = u32(parent_bone)
					if int(parent_bone) < len(joint_starts) {
						parent_start = joint_starts[int(parent_bone)]
					}
				}
			}
		}
		local_pos := foliage_vec_sub(seg.start, parent_start)
		local := mth.mat4_from_trs(local_pos, identity, {1, 1, 1})
		bind := mth.mat4_from_trs(seg.start, identity, {1, 1, 1})
		inverse_bind, inv_ok := mth.mat4_inverse(bind)
		if !inv_ok do inverse_bind = mth.MAT4_IDENTITY
		name_buf: [32]u8
		name := strings.clone(fmt.bprintf(name_buf[:], "joint_%d", j), allocator)
		names[j] = name
		joints[j] = cook.Cook_Skeleton_Joint {
			node_index   = u32(i),
			parent       = parent_joint,
			local        = local,
			inverse_bind = inverse_bind,
			name         = name,
		}
	}

	for lod in 0 ..< FOLIAGE_MAX_LODS {
		depth_limit := foliage_lod_depth_limit(species, skeleton, u32(lod))
		remap := make(map[u64]u8, len(skeleton.segments), allocator)
		used: [256]bool
		used_count := 0
		for &seg, i in skeleton.segments {
			joint := joint_of_segment[i]
			if joint < 0 do continue
			target := u8(clamp(joint, 0, 255))
			if !foliage_rig_segment_retained_at_lod(&seg, u32(lod), depth_limit) {
				parent := seg.parent_id
				for _ in 0 ..< 64 {
					if parent == 0 do break
					parent_index, found := segment_index[parent]
					if !found do break
					parent_seg := &skeleton.segments[parent_index]
					parent_joint := joint_of_segment[parent_index]
					if parent_joint >= 0 && foliage_rig_segment_retained_at_lod(
						parent_seg, u32(lod), depth_limit,
					) {
						target = u8(clamp(parent_joint, 0, 255))
						break
					}
					parent = parent_seg.parent_id
				}
			}
			remap[seg.id] = target
			if !used[target] {
				used[target] = true
				used_count += 1
			}
		}
		rig.lod_joint_by_segment[lod] = remap
		rig.lod_joint_counts[lod] = used_count
	}

	rig.joints = joints
	rig.constraints = constraints
	rig.joint_names = names
	rig.joint_by_segment = joint_by_segment
	rig.joint_count = joint_count
	rig.skeleton_id = foliage_hash_combine(
		foliage_hash_combine(species.seed, u64(species.generator_version)),
		u64(joint_count),
	)
	return rig
}

@(private)
foliage_bake_fill_result_paths :: proc(
	result: ^Foliage_Bake_Result,
	mesh_path, model_path, skeleton_path, animation_path: string,
	mesh_source, skeleton_source: string,
	allocator: mem.Allocator,
) {
	result.mesh_path = strings.clone(mesh_path, allocator)
	result.model_path = strings.clone(model_path, allocator)
	if len(skeleton_path) > 0 do result.skeleton_path = strings.clone(skeleton_path, allocator)
	if len(animation_path) > 0 do result.animation_path = strings.clone(animation_path, allocator)
	if len(mesh_source) > 0 do result.mesh_source = strings.clone(mesh_source, allocator)
	if len(skeleton_source) > 0 do result.skeleton_source = strings.clone(skeleton_source, allocator)
}

@(private)
foliage_cook_model_nodes :: proc(
	sockets: []Foliage_Socket,
	skeleton: ^Foliage_Skeleton,
	part: Foliage_Part,
	allocator: mem.Allocator,
) -> [dynamic]cook.Cook_Model_Node {
	if len(sockets) == 0 do return nil
	nodes := make([dynamic]cook.Cook_Model_Node, 0, len(sockets), allocator)
	if part == .Combined {
		for &socket in sockets {
			append(&nodes, cook.Cook_Model_Node {
				name     = socket.name,
				parent   = cook.COOK_NODE_ROOT,
				position = socket.position,
				rotation = socket.rotation,
				scale    = socket.scale,
			})
		}
	} else if skeleton != nil {
		kinds := make(map[u64]Foliage_Segment_Kind, len(skeleton.segments), allocator)
		defer delete(kinds)
		for &seg in skeleton.segments do kinds[seg.id] = seg.kind
		for &socket in sockets {
			kind, found := kinds[socket.owner_segment_id]
			if !found || !foliage_part_includes_segment(part, kind) do continue
			append(&nodes, cook.Cook_Model_Node {
				name     = socket.name,
				parent   = cook.COOK_NODE_ROOT,
				position = socket.position,
				rotation = socket.rotation,
				scale    = socket.scale,
			})
		}
	}
	if len(nodes) == 0 {
		delete(nodes)
		return nil
	}
	return nodes
}

foliage_cook_bake :: proc(
	species: ^Foliage_Species,
	generation: ^Foliage_Generation,
	mesh_path, model_path, skeleton_path, animation_path: string,
	model_name, mesh_source, skeleton_source: string,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Bake_Result {
	result: Foliage_Bake_Result
	old_allocator := context.allocator
	context.allocator = allocator
	defer context.allocator = old_allocator
	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	if species == nil || generation == nil || !generation.ok {
		foliage_cook_set_error(&result, "no valid foliage generation", allocator)
		return result
	}
	if len(mesh_path) == 0 || len(model_path) == 0 {
		foliage_cook_set_error(&result, "mesh and model output paths are required", allocator)
		return result
	}
	skinned := species.output.kind == .Skeletal
	if skinned && len(skeleton_path) == 0 {
		foliage_cook_set_error(&result, "skeletal output needs a skeleton path", allocator)
		return result
	}

	rig: Foliage_Rig
	defer foliage_rig_destroy(&rig, allocator)
	if skinned {
		rig = foliage_build_rig(species, &generation.skeleton, allocator)
		if rig.joint_count == 0 {
			foliage_cook_set_error(&result, "skeletal output produced no bones", allocator)
			return result
		}
	}

	lod_limit := len(generation.lods)
	if !species.output.write_lods do lod_limit = 1
	submeshes, model_meshes, bound_min, bound_max, vertex_count, triangle_count, built :=
		foliage_cook_material_submeshes(
			species, generation, skinned, &rig, lod_limit, allocator, cancel,
		)
	defer {
		foliage_cook_free_submeshes(&submeshes, allocator)
		if model_meshes != nil do delete(model_meshes)
	}
	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	if !built {
		foliage_cook_set_error(&result, "foliage geometry is empty", allocator)
		return result
	}
	for &mesh in model_meshes {
		mesh.bmesh_source = mesh_source
		if skinned do mesh.bmesh_source = mesh_source
	}

	ap_local: Core.Asset_Pipeline_Settings
	ap: ^Core.Asset_Pipeline_Settings
	if live := Core.asset_pipeline_settings_get(); live != nil && live.schema_version != 0 {
		ap = live
	} else {
		ap_local = Core.DEFAULT_ASSET_PIPELINE_SETTINGS
		ap = &ap_local
	}
	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	write := cook.cook_write_bmesh(mesh_path, submeshes[:], ap, skinned)
	if !write.ok {
		foliage_cook_set_error(&result, write.message, allocator)
		return result
	}

	model_name_effective := len(model_name) > 0 ? model_name : species.output.name
	if len(model_name_effective) == 0 do model_name_effective = "foliage"
	skeleton_ref := ""
	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	if skinned {
		if source := cook.cook_write_bsk(skeleton_path, cook.Cook_Skeleton {
			name        = model_name_effective,
			id          = rig.skeleton_id,
			joints      = rig.joints,
			constraints = rig.constraints,
		}); !source.ok {
			foliage_cook_set_error(&result, source.message, allocator)
			return result
		}
		skeleton_ref = skeleton_source
		if len(skeleton_ref) == 0 do skeleton_ref = skeleton_path

		if len(animation_path) > 0 && species.animation.enabled {
			if anim_res := foliage_cook_write_sway_clip(
				species, &rig, animation_path, skeleton_ref, model_name_effective, allocator,
			); !anim_res.ok {
				foliage_cook_set_error(&result, anim_res.message, allocator)
				return result
			}
		}
	}

	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	provenance := foliage_model_provenance(species, "combined")
	nodes := foliage_cook_model_nodes(
		generation.sockets[:], &generation.skeleton, .Combined, allocator,
	)
	defer if nodes != nil do delete(nodes)
	model_ok, model_msg := cook.cook_write_bmodel(
		model_path,
		model_name_effective,
		bound_min,
		bound_max,
		model_meshes[:],
		skeleton_ref,
		"",
		nodes[:],
		&provenance,
	)
	if !model_ok {
		foliage_cook_set_error(&result, model_msg, allocator)
		return result
	}

	result.ok = true
	result.vertex_count = vertex_count
	result.triangle_count = triangle_count
	result.lod_count = lod_limit
	result.material_count = len(model_meshes)
	result.joint_count = rig.joint_count
	result.socket_count = len(generation.sockets)
	result.modular_attached = generation.stats.modular_attached
	result.modular_fallback = generation.stats.modular_fallback
	result.message = strings.clone("ok", allocator)
	foliage_bake_fill_result_paths(
		&result, mesh_path, model_path, skeleton_path, animation_path,
		mesh_source, skeleton_ref, allocator,
	)
	manifest_path := foliage_variants_manifest_path(model_path, allocator)
	if len(manifest_path) > 0 {
		if manifest_ok, manifest_msg := foliage_variants_manifest_merge(
			species, manifest_path, model_path, "", "", allocator,
		); !manifest_ok {
			delete(manifest_path, allocator)
			foliage_cook_set_error(&result, manifest_msg, allocator)
			return result
		}
		result.variation_manifest_path = manifest_path
	} else {
		delete(manifest_path, allocator)
	}
	return result
}

@(private)
Foliage_Part_Cook_Result :: struct {
	ok:             bool,
	message:        string, // owned on failure
	vertex_count:   int,
	triangle_count: int,
	material_count: int,
}

@(private)
foliage_part_cook_result_destroy :: proc(part: ^Foliage_Part_Cook_Result, allocator: mem.Allocator) {
	if part == nil do return
	if len(part.message) > 0 do delete(part.message, allocator)
	part^ = {}
}

@(private)
foliage_cook_write_part :: proc(
	species: ^Foliage_Species,
	generation: ^Foliage_Generation,
	part: Foliage_Part,
	skinned: bool,
	rig: ^Foliage_Rig,
	lod_limit: int,
	mesh_path, model_path, model_name, mesh_source, skeleton_ref: string,
	provenance: ^cook.Cook_Model_Provenance,
	ap: ^Core.Asset_Pipeline_Settings,
	allocator: mem.Allocator,
	cancel: ^b32 = nil,
) -> Foliage_Part_Cook_Result {
	result: Foliage_Part_Cook_Result
	old_allocator := context.allocator
	context.allocator = allocator
	defer context.allocator = old_allocator
	if foliage_generation_cancelled(cancel) {
		result.message = strings.clone("cancelled", allocator)
		return result
	}
	if species == nil || generation == nil || !generation.ok {
		result.message = strings.clone("no valid foliage generation", allocator)
		return result
	}
	if len(mesh_path) == 0 || len(model_path) == 0 {
		result.message = strings.clone("mesh and model output paths are required", allocator)
		return result
	}
	submeshes, model_meshes, bound_min, bound_max, vertex_count, triangle_count, built :=
		foliage_cook_material_submeshes(
			species, generation, skinned, rig, lod_limit, allocator, cancel,
		)
	defer {
		foliage_cook_free_submeshes(&submeshes, allocator)
		if model_meshes != nil do delete(model_meshes)
	}
	if foliage_generation_cancelled(cancel) {
		result.message = strings.clone("cancelled", allocator)
		return result
	}
	if !built {
		result.message = strings.clone("foliage geometry is empty", allocator)
		return result
	}
	for &mesh in model_meshes do mesh.bmesh_source = mesh_source
	write := cook.cook_write_bmesh(mesh_path, submeshes[:], ap, skinned)
	if !write.ok {
		result.message = strings.clone(write.message, allocator)
		return result
	}
	nodes := foliage_cook_model_nodes(generation.sockets[:], &generation.skeleton, part, allocator)
	defer if nodes != nil do delete(nodes)
	model_ok, model_msg := cook.cook_write_bmodel(
		model_path,
		model_name,
		bound_min,
		bound_max,
		model_meshes[:],
		skeleton_ref,
		"",
		nodes[:],
		provenance,
	)
	if !model_ok {
		result.message = strings.clone(model_msg, allocator)
		return result
	}
	result.ok = true
	result.vertex_count = vertex_count
	result.triangle_count = triangle_count
	result.material_count = len(model_meshes)
	return result
}

// foliage_cook_bake_split cooks the trunk/roots and branch/leaf halves as
// separate `.bmesh`/`.bmodel` assets. A part with a reuse reference is skipped
// and recorded as reused; only the other part is generated and cooked.
foliage_cook_bake_split :: proc(
	species: ^Foliage_Species,
	generation: ^Foliage_Generation,
	trunk_mesh_path, trunk_model_path: string,
	branch_mesh_path, branch_model_path: string,
	skeleton_path, animation_path: string,
	model_name, trunk_mesh_source, branch_mesh_source, skeleton_source: string,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
	asset_root: string = "",
) -> Foliage_Bake_Result {
	result: Foliage_Bake_Result
	old_allocator := context.allocator
	context.allocator = allocator
	defer context.allocator = old_allocator
	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	if species == nil || generation == nil || !generation.ok {
		foliage_cook_set_error(&result, "no valid foliage generation", allocator)
		return result
	}
	trunk_reused := len(species.parts.trunk_reuse.source) > 0
	branch_reused := len(species.parts.branch_reuse.source) > 0
	if trunk_reused && branch_reused {
		foliage_cook_set_error(&result, "both split parts are reused; nothing to bake", allocator)
		return result
	}
	if !trunk_reused && (len(trunk_mesh_path) == 0 || len(trunk_model_path) == 0) {
		foliage_cook_set_error(&result, "trunk mesh and model output paths are required", allocator)
		return result
	}
	if !branch_reused && (len(branch_mesh_path) == 0 || len(branch_model_path) == 0) {
		foliage_cook_set_error(&result, "branch mesh and model output paths are required", allocator)
		return result
	}
	skinned := species.output.kind == .Skeletal
	if skinned && len(skeleton_path) == 0 {
		foliage_cook_set_error(&result, "skeletal output needs a skeleton path", allocator)
		return result
	}

	rig: Foliage_Rig
	defer foliage_rig_destroy(&rig, allocator)
	if skinned {
		rig = foliage_build_rig(species, &generation.skeleton, allocator)
		if rig.joint_count == 0 {
			foliage_cook_set_error(&result, "skeletal output produced no bones", allocator)
			return result
		}
	}

	lod_limit := len(generation.lods)
	if !species.output.write_lods do lod_limit = 1
	model_name_effective := len(model_name) > 0 ? model_name : species.output.name
	if len(model_name_effective) == 0 do model_name_effective = "foliage"
	skeleton_ref := ""
	if foliage_generation_cancelled(cancel) {
		foliage_cook_set_error(&result, "cancelled", allocator)
		return result
	}
	if skinned {
		if source := cook.cook_write_bsk(skeleton_path, cook.Cook_Skeleton {
			name        = model_name_effective,
			id          = rig.skeleton_id,
			joints      = rig.joints,
			constraints = rig.constraints,
		}); !source.ok {
			foliage_cook_set_error(&result, source.message, allocator)
			return result
		}
		skeleton_ref = skeleton_source
		if len(skeleton_ref) == 0 do skeleton_ref = skeleton_path
		if len(animation_path) > 0 && species.animation.enabled {
			if anim_res := foliage_cook_write_sway_clip(
				species, &rig, animation_path, skeleton_ref, model_name_effective, allocator,
			); !anim_res.ok {
				foliage_cook_set_error(&result, anim_res.message, allocator)
				return result
			}
		}
	}

	ap_local: Core.Asset_Pipeline_Settings
	ap: ^Core.Asset_Pipeline_Settings
	if live := Core.asset_pipeline_settings_get(); live != nil && live.schema_version != 0 {
		ap = live
	} else {
		ap_local = Core.DEFAULT_ASSET_PIPELINE_SETTINGS
		ap = &ap_local
	}

	if !trunk_reused {
		if foliage_generation_cancelled(cancel) {
			foliage_cook_set_error(&result, "cancelled", allocator)
			return result
		}
		part_generation := foliage_generate_part_with_root(species, .Trunk, asset_root, allocator, cancel)
		defer foliage_generation_free(&part_generation, allocator)
		if foliage_generation_cancelled(cancel) {
			foliage_cook_set_error(&result, "cancelled", allocator)
			return result
		}
		name_buf: [256]u8
		part_name := fmt.bprintf(name_buf[:], "%s_trunk", model_name_effective)
		trunk_provenance := foliage_model_provenance(species, "trunk")
		part := foliage_cook_write_part(
			species, &part_generation, .Trunk, skinned, &rig, lod_limit,
			trunk_mesh_path, trunk_model_path, part_name, trunk_mesh_source, skeleton_ref,
			&trunk_provenance, ap, allocator, cancel,
		)
		defer foliage_part_cook_result_destroy(&part, allocator)
		if !part.ok {
			foliage_cook_set_error(&result, part.message, allocator)
			return result
		}
		result.vertex_count += part.vertex_count
		result.triangle_count += part.triangle_count
		result.material_count += part.material_count
		result.trunk_mesh_path = strings.clone(trunk_mesh_path, allocator)
		result.trunk_model_path = strings.clone(trunk_model_path, allocator)
		result.trunk_mesh_source = strings.clone(trunk_mesh_source, allocator)
	} else {
		result.trunk_reused = true
		result.trunk_reuse_source = strings.clone(species.parts.trunk_reuse.source, allocator)
	}

	if !branch_reused {
		if foliage_generation_cancelled(cancel) {
			foliage_cook_set_error(&result, "cancelled", allocator)
			return result
		}
		part_generation := foliage_generate_part_with_root(species, .Branch, asset_root, allocator, cancel)
		defer foliage_generation_free(&part_generation, allocator)
		if foliage_generation_cancelled(cancel) {
			foliage_cook_set_error(&result, "cancelled", allocator)
			return result
		}
		name_buf: [256]u8
		part_name := fmt.bprintf(name_buf[:], "%s_branch", model_name_effective)
		branch_provenance := foliage_model_provenance(species, "branch")
		part := foliage_cook_write_part(
			species, &part_generation, .Branch, skinned, &rig, lod_limit,
			branch_mesh_path, branch_model_path, part_name, branch_mesh_source, skeleton_ref,
			&branch_provenance, ap, allocator, cancel,
		)
		defer foliage_part_cook_result_destroy(&part, allocator)
		if !part.ok {
			foliage_cook_set_error(&result, part.message, allocator)
			return result
		}
		result.vertex_count += part.vertex_count
		result.triangle_count += part.triangle_count
		result.material_count += part.material_count
		result.branch_mesh_path = strings.clone(branch_mesh_path, allocator)
		result.branch_model_path = strings.clone(branch_model_path, allocator)
		result.branch_mesh_source = strings.clone(branch_mesh_source, allocator)
	} else {
		result.branch_reused = true
		result.branch_reuse_source = strings.clone(species.parts.branch_reuse.source, allocator)
	}

	result.ok = true
	result.lod_count = lod_limit
	result.joint_count = rig.joint_count
	result.socket_count = len(generation.sockets)
	result.modular_attached = generation.stats.modular_attached
	result.modular_fallback = generation.stats.modular_fallback
	if len(skeleton_ref) > 0 do result.skeleton_source = strings.clone(skeleton_ref, allocator)
	result.message = strings.clone("ok", allocator)
	if len(skeleton_path) > 0 do result.skeleton_path = strings.clone(skeleton_path, allocator)
	if len(animation_path) > 0 do result.animation_path = strings.clone(animation_path, allocator)
	manifest_base := result.trunk_model_path
	if len(manifest_base) == 0 do manifest_base = result.branch_model_path
	if len(manifest_base) > 0 {
		manifest_path := foliage_variants_manifest_path(manifest_base, allocator)
		trunk_source := result.trunk_reused ? result.trunk_reuse_source : result.trunk_model_path
		branch_source := result.branch_reused ? result.branch_reuse_source : result.branch_model_path
		if manifest_ok, manifest_msg := foliage_variants_manifest_merge(
			species, manifest_path, "", trunk_source, branch_source, allocator,
		); !manifest_ok {
			delete(manifest_path, allocator)
			foliage_cook_set_error(&result, manifest_msg, allocator)
			return result
		}
		result.variation_manifest_path = manifest_path
	}
	return result
}

@(private)
foliage_cook_write_sway_clip :: proc(
	species: ^Foliage_Species,
	rig: ^Foliage_Rig,
	path, skeleton_source, clip_name: string,
	allocator: mem.Allocator,
) -> cook.Write_Result {
	if rig == nil || rig.joint_count == 0 do return {false, "no skeleton joints for clip"}
	frame_count := clamp(int(species.animation.clip_frames), FOLIAGE_CLIP_FRAMES_MIN, FOLIAGE_CLIP_FRAMES_MAX)
	sample_rate := f32(4)
	frames := make([]formats.BANIM_Joint_TRS, frame_count * rig.joint_count, allocator)
	defer delete(frames, allocator)
	amp := clamp(species.animation.sway_amplitude, 0, 1)
	for frame in 0 ..< frame_count {
		phase := 2 * math.PI * f32(frame) / f32(frame_count)
		for joint_index in 0 ..< rig.joint_count {
			joint := rig.joints[joint_index]
			pos, rot, scale := mth.mat4_decompose_trs(joint.local)
			sway := math.sin(phase + f32(joint_index) * 0.37) * amp * 0.25
			axis_q := quaternion(
				w = math.cos(sway * 0.5),
				x = math.sin(sway * 0.5),
				y = 0,
				z = 0,
			)
			q := mth.quat_mul(rot, axis_q)
			frames[frame * rig.joint_count + joint_index] = formats.BANIM_Joint_TRS {
				position = {pos.x, pos.y, pos.z},
				rotation = {q.x, q.y, q.z, q.w},
				scale    = {scale.x, scale.y, scale.z},
			}
		}
	}
	animation := cook.Cook_Animation {
		name            = clip_name,
		skeleton_source = skeleton_source,
		skeleton_id     = rig.skeleton_id,
		sample_rate     = sample_rate,
		duration        = f32(frame_count) / sample_rate,
		frame_count     = u32(frame_count),
		joint_count     = u32(rig.joint_count),
		frames          = frames,
	}
	return cook.cook_write_banim(path, animation)
}
