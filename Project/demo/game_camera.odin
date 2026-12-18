// Project/game_camera.odin
//
// Possessed-character camera support. The engine Camera_Rig entity system owns
// the runtime camera objects built from the possessed character's Camera and
// Spring_Arm components (head socket attachment, first-person captured look,
// third-person MMB orbit and wheel zoom). The project only cycles the active
// view and reads the look yaw the rig publishes on Character_Move_Intent.
package demo

import "core:math"
import Core "../../Engine/src/Core"
import mth "../../Engine/src/Core/BF_Math"

project_camera_next_view :: proc() -> i32 {
	return Core.engine_controller_next_view(Core.engine_controller_local())
}

@(private = "file")
DEMO_FOV_APPLIED_ENTITY: Core.Entity_Handle = Core.ENTITY_HANDLE_INVALID
@(private = "file")
DEMO_FOV_APPLIED_RADIANS: f32

project_camera_fov_reset :: proc() {
	DEMO_FOV_APPLIED_ENTITY = Core.ENTITY_HANDLE_INVALID
	DEMO_FOV_APPLIED_RADIANS = 0
}

// Pushes the Options field-of-view setting onto the possessed character's
// camera components. The ECS camera rig copies fov_y to the live cameras.
project_camera_apply_fov :: proc(entity: Core.Entity_Handle) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	degrees := clamp(PROJECT_DEMO_OPTIONS.field_of_view, DEMO_OPTIONS_FOV_MIN, DEMO_OPTIONS_FOV_MAX)
	radians := degrees * f32(3.141592653589793 / 180.0)
	if entity == DEMO_FOV_APPLIED_ENTITY && radians == DEMO_FOV_APPLIED_RADIANS do return
	fields := [1]Core.Component_Field_Value {
		{name = "fov_y", value = Core.component_value_f32(radians)},
	}
	_ = Core.engine_ecs_component_set(entity, "camera", "ThirdPerson", fields[:])
	_ = Core.engine_ecs_component_set(entity, "camera", "FirstPerson", fields[:])
	DEMO_FOV_APPLIED_ENTITY = entity
	DEMO_FOV_APPLIED_RADIANS = radians
}

project_camera_look_yaw :: proc(entity: Core.Entity_Handle) -> f32 {
	if entity == Core.ENTITY_HANDLE_INVALID do return 0
	fields: [8]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "character_move_intent", "", fields[:])
	if !ok || count == 0 do return 0
	slice := fields[:min(int(count), len(fields))]
	if field, found := Core.component_field_values_find(slice, "look_yaw"); found {
		#partial switch field.value.type {
		case .F32:
			return field.value.f32_value
		case .I32:
			return f32(field.value.i32_value)
		}
	}
	return 0
}

// project_camera_yaw_from_view_proj extracts the horizontal camera yaw from an
// active-camera view-projection matrix. Movement uses this instead of the
// published intent yaw so it always matches what the renderer is showing.
project_camera_yaw_from_view_proj :: proc(view_proj: mth.Mat4) -> (yaw: f32, ok: bool) {
	inverse, inverse_ok := mth.mat4_inverse(view_proj)
	if !inverse_ok do return 0, false
	near := mth.mat4_unproject_point(inverse, {0, 0, 0, 1})
	far := mth.mat4_unproject_point(inverse, {0, 0, 1, 1})
	dx := far[0] - near[0]
	dz := far[2] - near[2]
	if dx * dx + dz * dz < 1e-8 do return 0, false
	return f32(math.atan2(f64(dx), f64(-dz))), true
}

project_camera_yaw_basis :: proc(yaw: f32) -> (forward, right: mth.Vec3) {
	forward = {f32(math.sin(f64(yaw))), 0, -f32(math.cos(f64(yaw)))}
	right = {-forward[2], 0, forward[0]}
	return
}

project_camera_view_basis :: proc(fallback_yaw: f32) -> (forward, right: mth.Vec3) {
	yaw := fallback_yaw
	view_proj_arr: [16]f32
	if Core.engine_renderer_view_projection(&view_proj_arr) {
		if actual_yaw, ok := project_camera_yaw_from_view_proj(mth.Mat4(view_proj_arr)); ok {
			yaw = actual_yaw
		}
	}
	return project_camera_yaw_basis(yaw)
}

project_camera_mouse_ray :: proc(
	view_proj: mth.Mat4,
	mouse_x, mouse_y, view_w, view_h: f32,
) -> (origin, dir: mth.Vec3, ok: bool) {
	if view_w <= 0 || view_h <= 0 do return
	inverse, inverse_ok := mth.mat4_inverse(view_proj)
	if !inverse_ok do return
	ndc_x := (mouse_x / view_w) * 2.0 - 1.0
	ndc_y := 1.0 - (mouse_y / view_h) * 2.0
	near := mth.mat4_unproject_point(inverse, {ndc_x, ndc_y, 0, 1})
	far := mth.mat4_unproject_point(inverse, {ndc_x, ndc_y, 1, 1})
	ray := mth.vec3_sub(far, near)
	if mth.vec3_len(ray) < 1e-5 do return
	return near, mth.vec3_norm(ray), true
}

project_camera_mouse_look_direction :: proc(entity: Core.Entity_Handle) -> (dir: [3]f32, ok: bool) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	vw, vh, have_size := Core.engine_hud_window_size()
	if !have_size {
		stats: Core.Renderer_Stats
		if !Core.engine_renderer_stats(&stats) do return
		vw = stats.viewport_w
		vh = stats.viewport_h
	}
	view_proj_arr: [16]f32
	if !Core.engine_renderer_view_projection(&view_proj_arr) do return
	mx, my := Core.engine_input_mouse_position()
	origin, ray_dir, ray_ok := project_camera_mouse_ray(
		mth.Mat4(view_proj_arr), mx, my, vw, vh,
	)
	if !ray_ok do return

	MAX_RAY_DISTANCE :: f32(250)
	target := origin + ray_dir * MAX_RAY_DISTANCE
	ray_origin := origin
	remaining := f32(MAX_RAY_DISTANCE)
	for _ in 0 ..< 4 {
		hit := Core.engine_physics_raycast(ray_origin, ray_dir * remaining, {})
		if !hit.hit do break
		if hit.entity != entity {
			target = hit.point
			break
		}
		advance := remaining * clamp(hit.fraction, f32(0), f32(1)) + 0.05
		if advance >= remaining do break
		ray_origin = ray_origin + ray_dir * advance
		remaining -= advance
	}

	head: [3]f32
	head_ok := false
	socket := "mixamorig1:Head"
	socket_fields: [16]Core.Component_Field_Value
	socket_count, has_camera := Core.engine_ecs_component_get(
		entity, "camera", "ThirdPerson", socket_fields[:],
	)
	if has_camera && socket_count > 0 {
		slice := socket_fields[:min(int(socket_count), len(socket_fields))]
		if field, found := Core.component_field_values_find(slice, "socket"); found {
			if field.value.type == .Socket || field.value.type == .String {
				if len(field.value.string_value) > 0 do socket = field.value.string_value
			}
		}
	}
	world: [16]f32
	if Core.engine_socket_world_transform(entity, socket, &world) {
		head = mth.mat4_transform_point(mth.Mat4(world), {0, 0, 0})
		head_ok = true
	}
	if !head_ok {
		transform: Core.Map_DB_Transform
		if !Core.engine_ecs_get_transform(entity, &transform) do return
		head = {transform.position[0], transform.position[1] + 1.6, transform.position[2]}
	}
	to_target := mth.vec3_sub(target, head)
	if mth.vec3_len(to_target) < 1e-4 do return
	return mth.vec3_norm(to_target), true
}

project_camera_mouse_look_at_tick :: proc() {
	entity := PROJECT_DEMO_CONTROL.possessed
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !project_demo_controls_allowed() do return
	if Core.engine_ui_wants_keyboard() do return
	if Core.engine_input_mouse_captured() do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	if dir, ok := project_camera_mouse_look_direction(entity); ok {
		_ = Core.engine_anim_set_look_at(entity, dir, 1)
	}
}
