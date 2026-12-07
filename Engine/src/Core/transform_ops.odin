// Engine/src/Core/transform_ops.odin
//
// Gizmo transform operations shared by the editor, modules and tools.
//
// A 3D gizmo reports one absolute world pivot (`UI_Gizmo3D_State`). An entity
// stores a local transform relative to its parent, and an extension-owned object
// keeps its own transform. These helpers snap the pivot, convert it into an
// entity's local space and write it through the MapDB SDK, so a tool does not
// have to reimplement the math or reach into the service vtable.
package Core

import "core:math"
import mth "BF_Math"

// engine_gizmo_snap_state rounds the state's world pivot (`Translate`) or scale
// (`Scale`) in place. This is the editor's `Snap` toggle; the widget's Ctrl snap
// runs during the drag and is independent of it.
engine_gizmo_snap_state :: proc(state: ^UI_Gizmo3D_State, snap: bool) {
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

// engine_gizmo_world_transform is the snapped world TRS the gizmo reports, as a
// `Map_DB_Transform`. An object that is not a MapDB entity (an extension layer,
// a light, a custom node) applies its own transform from it.
engine_gizmo_world_transform :: proc(state: UI_Gizmo3D_State, snap: bool) -> Map_DB_Transform {
	snapped := state
	engine_gizmo_snap_state(&snapped, snap)
	return Map_DB_Transform {
		position = snapped.position,
		rotation = snapped.rotation,
		scale    = snapped.scale,
	}
}

// engine_gizmo_local_transform converts a world gizmo state into the local
// transform of an entity whose parent has `parent_world`. With `has_parent`
// false the world transform is the local one. The rotation and the pivot are
// converted through the parent, so a world-axis drag behaves the same under a
// rotated parent.
engine_gizmo_local_transform :: proc(
	state: UI_Gizmo3D_State,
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

// engine_gizmo_local_delta converts a world-space translation delta into an
// entity's parent space. It transforms a direction (w = 0), so the parent's
// translation does not leak into the delta; only its rotation and scale matter.
// A drag therefore moves the object by exactly the pointer delta even when the
// gizmo pivot is not the entity origin.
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

// engine_gizmo_apply_entity reads the entity (and its parent when that parent has
// a world transform), converts the gizmo's world state into the entity's local
// transform and writes it back through MapDB. `applied` is the transform that
// was written, so a caller can record it for undo. Returns .None on success.
engine_gizmo_apply_entity :: proc(
	entity_index: u32,
	state: UI_Gizmo3D_State,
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
