// Physics tool panel callbacks. Every document mutation routes through the
// authoring helpers (which push undo commands), then retargets the preview and
// reloads the panel fields.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

import Core "../../Core"

@(private)
physics_ui_on_play :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.preview_active {
		if !physics_editor_preview_enter() do return
	}
	EXT.preview_paused = false
}

@(private)
physics_ui_on_pause :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if EXT.preview_active do EXT.preview_paused = true
}

@(private)
physics_ui_on_step :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.preview_active {
		if !physics_editor_preview_enter() do return
	}
	EXT.preview_paused = true
	physics_editor_preview_step_once()
}

@(private)
physics_ui_on_reset :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	_ = physics_editor_preview_reset()
	physics_ui_reset_loaded()
}

@(private)
physics_ui_on_stop :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_editor_preview_exit()
	physics_overlay_clear()
	physics_ui_reset_loaded()
}

@(private)
physics_ui_on_add_body :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected do return
	if physics_authoring_add_body(EXT.selected_entity, .Dynamic) {
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_remove_physics :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected do return
	if physics_authoring_remove_physics(EXT.selected_entity) {
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_apply_body :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected do return
	ui := &EXT.ui
	body_index := physics_ui_get_combo_selected(ui.body_type_combo)
	if body_index < 0 || body_index > 2 do body_index = 2
	body_type := Core.Physics_Body_Type(body_index)
	mass := physics_ui_read_f32(ui.mass_box, 1.0)
	gravity_scale := physics_ui_read_f32(ui.gravity_scale_box, 1.0)
	linear_damping := physics_ui_read_f32(ui.linear_damp_box, 0.0)
	angular_damping := physics_ui_read_f32(ui.angular_damp_box, 0.0)
	if physics_authoring_set_body(
		EXT.selected_entity, body_type, mass, gravity_scale,
		linear_damping, angular_damping,
	) {
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_add_shape :: proc(shape_type: Core.Physics_Shape_Type, label: string) {
	if !EXT.has_selected do return
	if physics_authoring_add_default_shape(EXT.selected_entity, shape_type, label) {
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_add_box :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_ui_on_add_shape(.Box, "Add box collider")
}

@(private)
physics_ui_on_add_sphere :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_ui_on_add_shape(.Sphere, "Add sphere collider")
}

@(private)
physics_ui_on_add_capsule :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_ui_on_add_shape(.Capsule, "Add capsule collider")
}

@(private)
physics_ui_on_add_convex :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_ui_on_add_shape(.Convex, "Add convex collider")
}

@(private)
physics_ui_on_remove_collider :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected || EXT.selected_shape < 0 do return
	if physics_authoring_remove_shape(
		EXT.selected_entity, int(EXT.selected_shape),
	) {
		EXT.selected_shape = -1
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_reload_collider :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	EXT.ui.loaded_shape = -1
}

@(private)
physics_ui_on_apply_collider :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected || EXT.selected_shape < 0 do return
	info: Core.Map_DB_Entity_Info
	if Core.engine_mapdb_get_entity(EXT.selected_entity, &info).error != .None do return
	if !info.has_physics || info.physics_shapes == nil ||
	   int(EXT.selected_shape) >= int(info.physics_shape_count) {
		return
	}
	index := int(EXT.selected_shape)
	shape := info.physics_shapes[index]
	ui := &EXT.ui
	for axis in 0 ..< 3 {
		shape.local_position[axis] = physics_ui_read_f32(
			ui.pos_boxes[axis], shape.local_position[axis],
		)
		shape.local_scale[axis] = physics_ui_read_f32(
			ui.scale_boxes[axis], shape.local_scale[axis],
		)
		shape.params[axis] = physics_ui_read_f32(
			ui.param_boxes[axis], shape.params[axis],
		)
	}
	rotation := shape.local_rotation
	for axis in 0 ..< 4 {
		rotation[axis] = physics_ui_read_f32(ui.rot_boxes[axis], rotation[axis])
	}
	length_sq: f32 = 0
	for axis in 0 ..< 4 do length_sq += rotation[axis] * rotation[axis]
	if length_sq > 1e-12 {
		inv := f32(1) / math.sqrt(length_sq)
		for axis in 0 ..< 4 do shape.local_rotation[axis] = rotation[axis] * inv
	}
	shape.surface[0] = physics_ui_read_f32(ui.friction_box, shape.surface[0])
	shape.surface[1] = physics_ui_read_f32(ui.restitution_box, shape.surface[1])
	shape.surface[2] = physics_ui_read_f32(ui.rolling_box, shape.surface[2])
	shape.surface[3] = physics_ui_read_f32(ui.density_box, shape.surface[3])
	bits := shape.flags
	sensor_bit := u32(1) << u32(Core.Physics_Shape_Flag.Sensor)
	contact_bit := u32(1) << u32(Core.Physics_Shape_Flag.Contact_Events)
	hit_bit := u32(1) << u32(Core.Physics_Shape_Flag.Hit_Events)
	if physics_ui_get_checked(ui.sensor_check) {
		bits |= sensor_bit
	} else {
		bits &= ~sensor_bit
	}
	if physics_ui_get_checked(ui.contact_check) {
		bits |= contact_bit
	} else {
		bits &= ~contact_bit
	}
	if physics_ui_get_checked(ui.hit_check) {
		bits |= hit_bit
	} else {
		bits &= ~hit_bit
	}
	shape.flags = bits
	if physics_authoring_edit_shape(EXT.selected_entity, index, shape, "Edit collider") {
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_bake :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected do return
	info: Core.Map_DB_Entity_Info
	if Core.engine_mapdb_get_entity(EXT.selected_entity, &info).error != .None do return
	model_source := ""
	if info.model != nil && info.model_length > 0 {
		model_source = string(info.model[:info.model_length])
	} else if info.asset_source != nil && info.asset_source_length > 0 {
		model_source = string(info.asset_source[:info.asset_source_length])
	}
	if len(model_source) == 0 {
		physics_editor_log(
			"[BF_Editor_Physics] bake: selected entity has no model source\n", true,
		)
		return
	}
	if physics_editor_authoring_bake_from_model(
		EXT.selected_entity, model_source, EXT.asset_root,
	) {
		physics_ui_after_mutation()
		physics_editor_log(
			fmt.tprintf("[BF_Editor_Physics] baked colliders from %s\n", model_source),
			true,
		)
	} else {
		physics_editor_log(
			fmt.tprintf("[BF_Editor_Physics] bake failed for %s\n", model_source),
			true,
		)
	}
}

@(private)
physics_ui_read_u32 :: proc(widget: u64, fallback: u32) -> u32 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := strings.trim_space(physics_ui_get_text(widget, buf[:]))
	if len(text) == 0 do return fallback
	if value, ok := strconv.parse_int(text); ok && value >= 0 do return u32(value)
	return fallback
}

@(private)
physics_ui_on_add_constraint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected do return
	other := physics_ui_read_u32(EXT.ui.join_entity_box, 0)
	if other == EXT.selected_entity do return
	c := physics_authoring_default_constraint(EXT.selected_entity, other)
	if physics_authoring_add_constraint(c, "Add constraint") {
		count := int(Core.engine_mapdb_physics_constraint_count())
		EXT.selected_constraint = count > 0 ? i32(count - 1) : -1
		physics_ui_after_mutation()
	} else {
		physics_editor_log(
			fmt.tprintf("[BF_Editor_Physics] add joint failed (%d -> %d)\n",
				EXT.selected_entity, other),
			true,
		)
	}
}

@(private)
physics_ui_on_apply_constraint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := EXT.selected_constraint
	if index < 0 do return
	c: Core.Map_DB_Physics_Constraint
	if Core.engine_mapdb_physics_constraint_at(u32(index), &c).error != .None do return
	ui := &EXT.ui
	type_index := physics_ui_get_combo_selected(ui.joint_type_combo)
	if type_index >= 0 && type_index <= i32(Core.Physics_Joint_Type.Filter) {
		c.type = Core.Physics_Joint_Type(type_index)
	}
	c.collide_connected = physics_ui_get_checked(ui.collide_check, c.collide_connected)
	c.enable_limit = physics_ui_get_checked(ui.limit_check, c.enable_limit)
	c.enable_motor = physics_ui_get_checked(ui.motor_check, c.enable_motor)
	c.enable_spring = physics_ui_get_checked(ui.spring_check, c.enable_spring)
	c.lower_limit = physics_ui_read_f32(ui.lower_box, c.lower_limit)
	c.upper_limit = physics_ui_read_f32(ui.upper_box, c.upper_limit)
	c.motor_speed = physics_ui_read_f32(ui.motor_speed_box, c.motor_speed)
	c.max_motor_force = physics_ui_read_f32(ui.motor_force_box, c.max_motor_force)
	c.spring_hertz = physics_ui_read_f32(ui.spring_hertz_box, c.spring_hertz)
	c.spring_damping_ratio = physics_ui_read_f32(ui.spring_damp_box, c.spring_damping_ratio)
	c.break_force = physics_ui_read_f32(ui.break_force_box, c.break_force)
	c.break_torque = physics_ui_read_f32(ui.break_torque_box, c.break_torque)
	if physics_authoring_edit_constraint(u32(index), c, "Edit constraint") {
		physics_ui_after_mutation()
	}
}

@(private)
physics_ui_on_remove_constraint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := EXT.selected_constraint
	if index < 0 do return
	if physics_authoring_remove_constraint(u32(index), "Remove constraint") {
		EXT.selected_constraint = -1
		EXT.ui.loaded_constraint = -1
		physics_ui_after_mutation()
	}
}
