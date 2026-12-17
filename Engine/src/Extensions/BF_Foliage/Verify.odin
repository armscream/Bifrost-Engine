// Post-bake verification for cooked foliage outputs: validates format versions,
// dependency references, provenance metadata and skeletal runtime compatibility
// (joint limits, skin index bounds and clip/skeleton agreement).
package BF_Foliage

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:strings"

import formats "../../Shared/Asset_Formats"

Foliage_Output_Verification :: struct {
	ok:      bool,
	message: string,
}

foliage_output_verification_free :: proc(
	verification: ^Foliage_Output_Verification,
	allocator: mem.Allocator = context.allocator,
) {
	if verification == nil do return
	if len(verification.message) > 0 do delete(verification.message, allocator)
	verification^ = {}
}

@(private)
Foliage_Verify_State :: struct {
	allocator: mem.Allocator,
	message:   string,
	failed:    bool,
}

@(private)
foliage_verify_fail :: proc(state: ^Foliage_Verify_State, text: string) {
	if state.failed do return
	state.failed = true
	state.message = strings.clone(text, state.allocator)
}

@(private)
foliage_verify_failf :: proc(state: ^Foliage_Verify_State, format: string, args: ..any) {
	if state.failed do return
	foliage_verify_fail(state, fmt.tprintf(format, ..args))
}

@(private)
foliage_verify_finite :: proc(value: f32) -> bool {
	return !math.is_nan(value) && abs(value) <= 1e30
}

@(private)
foliage_verify_check_model :: proc(
	state: ^Foliage_Verify_State,
	species: ^Foliage_Species,
	result: ^Foliage_Bake_Result,
	model_path, mesh_path, expected_part, expected_mesh_source, expected_skeleton_source: string,
	expected_nodes: int,
) -> bool {
	if state.failed do return false
	if len(model_path) == 0 || len(mesh_path) == 0 {
		foliage_verify_fail(state, "baked model/mesh path is empty")
		return false
	}
	data, read_err := os.read_entire_file(model_path, state.allocator)
	if read_err != nil {
		foliage_verify_failf(state, "could not read model %q", model_path)
		return false
	}
	defer delete(data, state.allocator)
	view, parsed := formats.bmodel_view_parse(data, state.allocator)
	if !parsed {
		foliage_verify_failf(state, "invalid cooked model %q", model_path)
		return false
	}
	defer formats.bmodel_view_destroy(&view)
	if len(view.models) == 0 || len(view.meshes) == 0 {
		foliage_verify_failf(state, "model %q has no meshes", model_path)
		return false
	}
	if formats.container_version_major(view.container.header.version) != formats.BMODEL_VERSION_MAJOR {
		foliage_verify_failf(state, "model %q has an unsupported format version", model_path)
		return false
	}

	prov, has_prov := formats.bmodel_provenance(&view)
	if !has_prov {
		foliage_verify_failf(state, "model %q has no provenance section", model_path)
		return false
	}
	if formats.bmodel_provenance_tool(&view) != FOLIAGE_TOOL_NAME {
		foliage_verify_failf(state, "model %q has unexpected provenance tool", model_path)
		return false
	}
	if formats.bmodel_provenance_tool_version(&view) != FOLIAGE_TOOL_VERSION {
		foliage_verify_failf(state, "model %q has unexpected tool version", model_path)
		return false
	}
	if formats.bmodel_provenance_part(&view) != expected_part {
		foliage_verify_failf(state, "model %q has unexpected provenance part", model_path)
		return false
	}
	if expected_nodes >= 0 && len(view.nodes) != expected_nodes {
		foliage_verify_failf(
			state, "model %q has %d socket nodes, expected %d",
			model_path, len(view.nodes), expected_nodes,
		)
		return false
	}
	if int(result.socket_count) < len(view.nodes) {
		foliage_verify_failf(
			state, "model %q has %d socket nodes, bake generated only %d sockets",
			model_path, len(view.nodes), result.socket_count,
		)
		return false
	}
	if len(view.nodes) > FOLIAGE_MAX_SOCKETS {
		foliage_verify_failf(state, "model %q has too many socket nodes", model_path)
		return false
	}
	if len(view.nodes) > 0 {
		names := make(map[string]bool, len(view.nodes), state.allocator)
		defer delete(names)
		for node, node_index in view.nodes {
			name := formats.bmodel_node_name(&view, node_index)
			if len(name) == 0 {
				foliage_verify_failf(state, "model %q socket node %d has no name", model_path, node_index)
				return false
			}
			if _, exists := names[name]; exists {
				foliage_verify_failf(state, "model %q has duplicate socket node %q", model_path, name)
				return false
			}
			names[name] = true
			if node.parent != formats.BMODEL_NODE_ROOT && int(node.parent) >= node_index {
				foliage_verify_failf(state, "model %q socket node %d has an invalid parent", model_path, node_index)
				return false
			}
			for axis in 0 ..< 3 {
				if !foliage_verify_finite(node.position[axis]) ||
				   !foliage_verify_finite(node.scale[axis]) || node.scale[axis] == 0 {
					foliage_verify_failf(state, "model %q socket node %d has an invalid transform", model_path, node_index)
					return false
				}
			}
			root := node.rotation[0] * node.rotation[0] + node.rotation[1] * node.rotation[1] +
				node.rotation[2] * node.rotation[2] + node.rotation[3] * node.rotation[3]
			if !foliage_verify_finite(root) || !(root > 1e-6) {
				foliage_verify_failf(state, "model %q socket node %d has an invalid rotation", model_path, node_index)
				return false
			}
		}
	}
	if prov.generator_version != species.generator_version ||
	   prov.schema_version != species.schema_version ||
	   prov.seed != species.seed ||
	   prov.parameters_hash != foliage_species_parameters_hash(species) {
		foliage_verify_failf(state, "model %q provenance does not match the species", model_path)
		return false
	}
	id := u128(species.id)
	if prov.source_id_lo != u64(id) || prov.source_id_hi != u64(id >> 64) {
		foliage_verify_failf(state, "model %q provenance source id does not match the species", model_path)
		return false
	}

	skeleton_source := formats.bmodel_skeleton_source(&view, 0)
	if result.joint_count > 0 {
		if len(skeleton_source) == 0 {
			foliage_verify_failf(state, "skinned model %q has no skeleton dependency", model_path)
			return false
		}
		if len(expected_skeleton_source) > 0 && skeleton_source != expected_skeleton_source {
			foliage_verify_failf(state, "skinned model %q references an unexpected skeleton", model_path)
			return false
		}
	} else if len(skeleton_source) != 0 {
		foliage_verify_failf(state, "static model %q unexpectedly references a skeleton", model_path)
		return false
	}
	for mesh, mesh_index in view.meshes {
		source := formats.bmodel_mesh_source(&view, mesh)
		if len(source) == 0 {
			foliage_verify_failf(state, "model %q mesh %d has no .bmesh dependency", model_path, mesh_index)
			return false
		}
		if len(expected_mesh_source) > 0 && source != expected_mesh_source {
			foliage_verify_failf(state, "model %q mesh %d references unexpected .bmesh %q", model_path, mesh_index, source)
			return false
		}
		if mesh.skin_flag != 0 && result.joint_count == 0 {
			foliage_verify_failf(state, "static model %q mesh %d is flagged skinned", model_path, mesh_index)
			return false
		}
		if mesh.lod_count == 0 || mesh.lod_count > FOLIAGE_MAX_LODS {
			foliage_verify_failf(state, "model %q mesh %d has invalid LOD count", model_path, mesh_index)
			return false
		}
	}

	mesh_data, mesh_err := os.read_entire_file(mesh_path, state.allocator)
	if mesh_err != nil {
		foliage_verify_failf(state, "could not read mesh %q", mesh_path)
		return false
	}
	defer delete(mesh_data, state.allocator)
	mesh_view, mesh_ok := formats.bmesh_view_parse(mesh_data, state.allocator)
	if !mesh_ok {
		foliage_verify_failf(state, "invalid cooked mesh %q", mesh_path)
		return false
	}
	defer formats.bmesh_view_destroy(&mesh_view)
	if formats.container_version_major(mesh_view.container.header.version) != formats.BMESH_VERSION_MAJOR {
		foliage_verify_failf(state, "mesh %q has an unsupported format version", mesh_path)
		return false
	}
	if len(mesh_view.submeshes) == 0 || mesh_view.info.vertex_count == 0 {
		foliage_verify_failf(state, "mesh %q is empty", mesh_path)
		return false
	}
	if result.joint_count > 0 {
		if !formats.bmesh_has_skin(&mesh_view) {
			foliage_verify_failf(state, "skinned mesh %q has no skin data", mesh_path)
			return false
		}
		if formats.bmesh_skin_is_packed(&mesh_view) {
			skin := formats.bmesh_skin_indices(&mesh_view)
			weights := formats.bmesh_skin_weights(&mesh_view)
			if len(skin) != int(mesh_view.info.vertex_count) ||
			   len(weights) != int(mesh_view.info.vertex_count) {
				foliage_verify_failf(state, "skinned mesh %q skin array size mismatch", mesh_path)
				return false
			}
			for entry in skin {
				for joint in formats.skin_unpack_indices(entry.indices) {
					if int(joint) >= result.joint_count {
						foliage_verify_failf(
							state, "skinned mesh %q joint index %d exceeds skeleton joint count %d",
							mesh_path, joint, result.joint_count,
						)
						return false
					}
				}
			}
		} else {
			skin := formats.bmesh_skin_indices_wide(&mesh_view)
			if len(skin) != int(mesh_view.info.vertex_count) {
				foliage_verify_failf(state, "skinned mesh %q wide skin array size mismatch", mesh_path)
				return false
			}
			for entry in skin {
				for joint in entry.indices {
					if int(joint) >= result.joint_count {
						foliage_verify_failf(
							state, "skinned mesh %q joint index %d exceeds skeleton joint count %d",
							mesh_path, joint, result.joint_count,
						)
						return false
					}
				}
			}
		}
	} else if formats.bmesh_has_skin(&mesh_view) {
		foliage_verify_fail(state, "static mesh unexpectedly carries skin data")
		return false
	}
	return true
}

@(private)
foliage_verify_check_skeleton :: proc(
	state: ^Foliage_Verify_State,
	species: ^Foliage_Species,
	result: ^Foliage_Bake_Result,
) -> bool {
	if state.failed do return false
	if result.joint_count <= 0 do return true
	if result.joint_count > FOLIAGE_RUNTIME_MAX_JOINTS {
		foliage_verify_failf(
			state, "skeleton joint count %d exceeds runtime limit %d",
			result.joint_count, FOLIAGE_RUNTIME_MAX_JOINTS,
		)
		return false
	}
	if len(result.skeleton_path) == 0 {
		foliage_verify_fail(state, "skeletal bake is missing its skeleton path")
		return false
	}
	skel_data, skel_err := os.read_entire_file(result.skeleton_path, state.allocator)
	if skel_err != nil {
		foliage_verify_failf(state, "could not read skeleton %q", result.skeleton_path)
		return false
	}
	defer delete(skel_data, state.allocator)
	skel_view, skel_ok := formats.bsk_view_parse(skel_data, state.allocator)
	if !skel_ok {
		foliage_verify_failf(state, "invalid cooked skeleton %q", result.skeleton_path)
		return false
	}
	defer formats.bsk_view_destroy(&skel_view)
	if formats.container_version_major(skel_view.container.header.version) != formats.BSK_VERSION_MAJOR {
		foliage_verify_fail(state, "skeleton has an unsupported format version")
		return false
	}
	if int(skel_view.header.joint_count) != result.joint_count {
		foliage_verify_failf(
			state, "skeleton joint count %d does not match bake joint count %d",
			skel_view.header.joint_count, result.joint_count,
		)
		return false
	}
	if len(skel_view.joints) != result.joint_count ||
	   len(skel_view.local) != result.joint_count ||
	   len(skel_view.inverse_bind) != result.joint_count {
		foliage_verify_fail(state, "skeleton joint tables disagree with joint count")
		return false
	}
	for joint, index in skel_view.joints {
		if joint.parent != formats.BSK_JOINT_ROOT && int(joint.parent) >= index {
			foliage_verify_fail(state, "skeleton joint parents must precede their children")
			return false
		}
	}
	if len(skel_view.constraints) > 0 {
		if len(skel_view.constraints) != result.joint_count {
			foliage_verify_fail(state, "skeleton constraint table does not match joint count")
			return false
		}
		for constraint, index in skel_view.constraints {
			if constraint.flags > formats.BSK_CONSTRAINT_STYLE_RELATIVE {
				foliage_verify_failf(state, "skeleton constraint %d has an unknown style flag", index)
				return false
			}
			values := []f32{
				constraint.stiffness, constraint.damping, constraint.bend_limit_deg,
				constraint.twist_limit_deg, constraint.radial_scalar, constraint.length_scalar,
				constraint.density, constraint.breakable_chance,
			}
			for value in values {
				if !foliage_verify_finite(value) {
					foliage_verify_failf(state, "skeleton constraint %d has a non-finite value", index)
					return false
				}
			}
			if constraint.stiffness < 0 || constraint.stiffness > 1 ||
			   constraint.damping < 0 || constraint.damping > 1 ||
			   constraint.breakable_chance < 0 || constraint.breakable_chance > 1 {
				foliage_verify_failf(state, "skeleton constraint %d is out of range", index)
				return false
			}
		}
	} else if species.constraints.enabled {
		foliage_verify_fail(state, "skeletal bake is missing the joint constraints section")
		return false
	}

	if len(result.animation_path) == 0 || !species.animation.enabled do return true
	anim_data, anim_err := os.read_entire_file(result.animation_path, state.allocator)
	if anim_err != nil {
		foliage_verify_failf(state, "could not read animation %q", result.animation_path)
		return false
	}
	defer delete(anim_data, state.allocator)
	anim_view, anim_ok := formats.banim_view_parse(anim_data, state.allocator)
	if !anim_ok {
		foliage_verify_failf(state, "invalid cooked animation %q", result.animation_path)
		return false
	}
	defer formats.banim_view_destroy(&anim_view)
	if formats.container_version_major(anim_view.container.header.version) != formats.BANIM_VERSION_MAJOR {
		foliage_verify_fail(state, "animation has an unsupported format version")
		return false
	}
	if int(anim_view.header.joint_count) != result.joint_count {
		foliage_verify_fail(state, "animation joint count does not match the skeleton")
		return false
	}
	if anim_view.header.skeleton_id != skel_view.header.skeleton_id {
		foliage_verify_fail(state, "animation skeleton id does not match the skeleton")
		return false
	}
	if len(result.skeleton_source) > 0 &&
	   formats.banim_skeleton_source(&anim_view) != result.skeleton_source {
		foliage_verify_fail(state, "animation skeleton dependency does not match the skeleton source")
		return false
	}
	if anim_view.header.frame_count < FOLIAGE_CLIP_FRAMES_MIN ||
	   anim_view.header.frame_count > FOLIAGE_CLIP_FRAMES_MAX {
		foliage_verify_fail(state, "animation frame count is outside the supported range")
		return false
	}
	if len(anim_view.frames) != int(anim_view.header.frame_count) * result.joint_count {
		foliage_verify_fail(state, "animation frame data does not match its header")
		return false
	}
	return true
}

// foliage_verify_bake_outputs verifies a completed bake's written assets,
// dependencies, provenance and skeletal runtime compatibility. Reused split
// parts have no new files to verify, so their recorded references are checked
// for consistency only.
foliage_verify_bake_outputs :: proc(
	species: ^Foliage_Species,
	result: ^Foliage_Bake_Result,
	allocator: mem.Allocator = context.allocator,
) -> Foliage_Output_Verification {
	if species == nil || result == nil || !result.ok {
		return Foliage_Output_Verification{
			ok      = false,
			message = strings.clone("no successful bake result to verify", allocator),
		}
	}
	state := Foliage_Verify_State{allocator = allocator}

	split := len(result.trunk_model_path) > 0 || len(result.branch_model_path) > 0 ||
		result.trunk_reused || result.branch_reused
	if split {
		if result.trunk_reused {
			if len(result.trunk_reuse_source) == 0 {
				foliage_verify_fail(&state, "reused trunk has no recorded source")
			}
		} else if !foliage_verify_check_model(
			&state, species, result,
			result.trunk_model_path, result.trunk_mesh_path,
			"trunk", result.trunk_mesh_source, result.skeleton_source, -1,
		) {
			// failure message recorded
		}
		if !state.failed {
			if result.branch_reused {
				if len(result.branch_reuse_source) == 0 {
					foliage_verify_fail(&state, "reused branch has no recorded source")
				}
			} else {
				_ = foliage_verify_check_model(
					&state, species, result,
					result.branch_model_path, result.branch_mesh_path,
					"branch", result.branch_mesh_source, result.skeleton_source, -1,
				)
			}
		}
	} else {
		_ = foliage_verify_check_model(
			&state, species, result,
			result.model_path, result.mesh_path,
			"combined", result.mesh_source, result.skeleton_source, result.socket_count,
		)
	}
	if !state.failed {
		_ = foliage_verify_check_skeleton(&state, species, result)
	}
	if state.failed {
		return Foliage_Output_Verification{ok = false, message = state.message}
	}
	return Foliage_Output_Verification{
		ok      = true,
		message = strings.clone("ok", allocator),
	}
}
