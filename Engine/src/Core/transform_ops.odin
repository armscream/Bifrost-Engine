package Core

import "core:math"
import mth "BF_Math"

import UI "./UI"

engine_gizmo_snap_state :: proc(state: ^UI.UI_Gizmo3D_State, snap: bool) {
	if state == nil || !snap do return
	#partial switch state.mode {
	case .Translate:
		step := state.snap_translate
		if step <= 0 do step = 0.25
		state.position = {
			math.round(state.position[0] / step) * step,
			math.round(state.position[1] / step) * step,
			math.round(state.position[2] / step) * step,
		}
	case .Scale:
		step := state.snap_scale
		if step <= 0 do step = 0.1
		state.scale = {
			max(step, math.round(state.scale[0] / step) * step),
			max(step, math.round(state.scale[1] / step) * step),
			max(step, math.round(state.scale[2] / step) * step),
		}
	}
}

engine_gizmo_world_transform :: proc(state: UI.UI_Gizmo3D_State, snap: bool) -> Map_DB_Transform {
	snapped := state
	engine_gizmo_snap_state(&snapped, snap)
	return Map_DB_Transform {
		position = snapped.position,
		rotation = snapped.rotation,
		scale    = snapped.scale,
	}
}

engine_gizmo_local_transform :: proc(
	state: UI.UI_Gizmo3D_State,
	parent_world: Map_DB_Transform,
	has_parent: bool,
	snap: bool,
) -> Map_DB_Transform {
	next := engine_gizmo_world_transform(state, snap)
	if !has_parent do return next

	parent_matrix := mth.mat4_from_trs(
		parent_world.position, parent_world.rotation, parent_world.scale,
	)
	if inverse, ok := mth.mat4_inverse(parent_matrix); ok {
		next.position = mth.mat4_transform_point(inverse, next.position)
	}
	next.rotation = mth.quat_mul(mth.quat_conjugate(parent_world.rotation), next.rotation)
	return next
}

engine_gizmo_local_delta :: proc(
	world_delta: [3]f32,
	parent_world: Map_DB_Transform,
	has_parent: bool,
) -> [3]f32 {
	if !has_parent do return world_delta
	parent_matrix := mth.mat4_from_trs(
		parent_world.position, parent_world.rotation, parent_world.scale,
	)
	inverse, ok := mth.mat4_inverse(parent_matrix)
	if !ok do return world_delta
	origin := mth.mat4_transform_point(inverse, {0, 0, 0})
	return mth.vec3_sub(mth.mat4_transform_point(inverse, world_delta), origin)
}

engine_gizmo_apply_entity :: proc(
	entity_index: u32,
	state: UI.UI_Gizmo3D_State,
	snap: bool,
) -> (result: Map_DB_Service_Result, applied: Map_DB_Transform) {
	info: Map_DB_Entity_Info
	if result = engine_mapdb_get_entity(entity_index, &info); result.error != .None do return

	parent_world: Map_DB_Transform
	has_parent := false
	if info.has_world && info.has_parent {
		parent: Map_DB_Entity_Info
		if parent_res := engine_mapdb_get_entity(info.parent, &parent);
		   parent_res.error == .None && parent.has_world {
			parent_world = Map_DB_Transform {
				position = parent.world_position,
				rotation = parent.world_rotation,
				scale    = parent.world_scale,
			}
			has_parent = true
		}
	}

	applied = engine_gizmo_local_transform(state, parent_world, has_parent, snap)
	result = engine_mapdb_set_entity_transform(entity_index, applied)
	return
}
