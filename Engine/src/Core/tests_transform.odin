// Engine/src/Core/tests_transform.odin
//
// The gizmo transform helpers are pure, so they are tested without a document
// or a UI: snapping, the world-to-local conversion and the parent round trip.
package Core

import "core:testing"
import mth "BF_Math"
import UI "./UI"

@(test)
test_mat4_project_point_preserves_homogeneous_depth :: proc(t: ^testing.T) {
	ndc, w := mth.mat4_project_point(mth.MAT4_IDENTITY, {2, 4, 0})
	testing.expect(t, test_near(ndc[0], 2))
	testing.expect(t, test_near(ndc[1], 4))
	testing.expect(t, test_near(w, 1), "identity keeps w at one")

	moved := mth.mat4_from_trs({1, 2, 3}, quaternion(w = 1, x = 0, y = 0, z = 0), {1, 1, 1})
	ndc, _ = mth.mat4_project_point(moved, {1, 1, 1})
	testing.expect(t, test_near(ndc[0], 2))
	testing.expect(t, test_near(ndc[1], 3))
	testing.expect(t, test_near(ndc[2], 4))
}

@(private)
test_near :: proc(a, b: f32) -> bool {
	return abs(a - b) <= 1e-4
}

@(test)
test_mapdb_transform_of_identity_fallback :: proc(t: ^testing.T) {
	info := Map_DB_Entity_Info{has_transform = false}
	tr := engine_mapdb_transform_of(&info)
	identity_rotation: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	one := [3]f32{1, 1, 1}
	testing.expect_value(t, tr.rotation, identity_rotation)
	testing.expect_value(t, tr.scale, one)

	stored := Map_DB_Transform {
		position = {1, 2, 3},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {2, 2, 2},
	}
	info = Map_DB_Entity_Info{has_transform = true, transform = stored}
	testing.expect_value(t, engine_mapdb_transform_of(&info), stored)
}

@(test)
test_gizmo_snap_state_rounds_translate_and_clamps_scale :: proc(t: ^testing.T) {
	state := UI.UI_Gizmo3D_State {
		position       = {0.3, -0.4, 1.2},
		rotation       = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale          = {0, 0.24, 1.06},
		mode           = .Translate,
		snap_translate = 0.25,
		snap_scale     = 0.1,
	}
	engine_gizmo_snap_state(&state, true)
	testing.expect(t, test_near(state.position[0], 0.25), "x rounds to 0.25")
	testing.expect(t, test_near(state.position[1], -0.5), "y rounds to -0.5")
	testing.expect(t, test_near(state.position[2], 1.25), "z rounds to 1.25")

	state.mode = .Scale
	engine_gizmo_snap_state(&state, true)
	testing.expect(t, test_near(state.scale[0], 0.1), "a zero scale clamps to the step")
	testing.expect(t, test_near(state.scale[1], 0.2), "0.24 rounds to 0.2")
	testing.expect(t, test_near(state.scale[2], 1.1), "1.06 rounds to 1.1")
}

@(test)
test_gizmo_local_without_parent_is_world :: proc(t: ^testing.T) {
	state := UI.UI_Gizmo3D_State {
		position = {1, 2, 3},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {2, 2, 2},
		mode     = .Translate,
	}
	local := engine_gizmo_local_transform(state, {}, false, false)
	testing.expect(t, local == test_state_as_transform(state), "no parent: local is the world TRS")
}

@(private)
test_state_as_transform :: proc(state: UI.UI_Gizmo3D_State) -> Map_DB_Transform {
	return Map_DB_Transform {
		position = state.position,
		rotation = state.rotation,
		scale    = state.scale,
	}
}

@(test)
test_gizmo_local_undoes_parent_translation :: proc(t: ^testing.T) {
	state := UI.UI_Gizmo3D_State {
		position = {12, 5, 1},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
		mode     = .Translate,
	}
	parent := Map_DB_Transform {
		position = {10, 2, -3},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
	}
	local := engine_gizmo_local_transform(state, parent, true, false)
	testing.expect(t, test_near(local.position[0], 2), "local x")
	testing.expect(t, test_near(local.position[1], 3), "local y")
	testing.expect(t, test_near(local.position[2], 4), "local z")
}

@(test)
test_gizmo_local_delta_round_trips_through_a_rotated_scaled_parent :: proc(t: ^testing.T) {
	half := f32(0.70710678)
	parent := Map_DB_Transform {
		position = {10, -4, 2},
		rotation = quaternion(w = half, x = 0, y = half, z = 0),
		scale    = {2, 2, 2},
	}
	world_delta := [3]f32{1.5, 0.25, -3}

	local := engine_gizmo_local_delta(world_delta, parent, true)

	// The parent matrix applied to the local delta must reproduce the world
	// delta, so the object moves by exactly the pointer distance.
	parent_matrix := mth.mat4_from_trs(parent.position, parent.rotation, parent.scale)
	origin := mth.mat4_transform_point(parent_matrix, {0, 0, 0})
	got := mth.vec3_sub(mth.mat4_transform_point(parent_matrix, local), origin)
	for i in 0 ..< 3 {
		testing.expectf(t, test_near(got[i], world_delta[i]), "axis %d round trip", i)
	}
}

@(test)
test_gizmo_local_delta_without_parent_is_world :: proc(t: ^testing.T) {
	delta := [3]f32{3, -2, 7}
	testing.expect_value(t, engine_gizmo_local_delta(delta, {}, false), delta)
}

@(test)
test_gizmo_local_round_trips_through_a_rotated_parent :: proc(t: ^testing.T) {
	half := f32(0.70710678)
	parent := Map_DB_Transform {
		position = {4, 0, 1},
		rotation = quaternion(w = half, x = 0, y = half, z = 0),
		scale    = {1, 1, 1},
	}
	state := UI.UI_Gizmo3D_State {
		position = {0, 3, -2},
		rotation = quaternion(w = half, x = 0, y = -half, z = 0),
		scale    = {1, 1, 1},
		mode     = .Translate,
	}
	local := engine_gizmo_local_transform(state, parent, true, false)

	// parent_matrix * local_position must land on the world pivot.
	parent_matrix := mth.mat4_from_trs(parent.position, parent.rotation, parent.scale)
	world := mth.mat4_transform_point(parent_matrix, local.position)
	for i in 0 ..< 3 {
		testing.expectf(t, test_near(world[i], state.position[i]), "axis %d round trip", i)
	}
}
