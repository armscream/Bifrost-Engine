// Physics tool panel construction.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"

import Core "../../Core"
import CoreUI "../../Core/UI"

@(private)
physics_ui_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	physics_ui_free()
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	EXT.panel = panel
	EXT.ui = {}
	EXT.built = false
	if widgets == nil do return
	w := widgets

	scroll_name := "physics.scroll"
	scroll_style := PHYSICS_SCROLL_STYLE
	scroll := w.make_scroll(
		w.instance, ui_ctx, panel, raw_data(scroll_name), u32(len(scroll_name)),
		{8, 8, -8, -8}, &scroll_style,
	)
	if scroll == 0 do scroll = panel
	column_name := "physics.column"
	column_style := PHYSICS_COLUMN_STYLE
	column := w.make_vbox(
		w.instance, ui_ctx, scroll, raw_data(column_name), u32(len(column_name)),
		&column_style,
	)
	if column == 0 do column = scroll
	EXT.ui.scroll = scroll
	EXT.ui.column = column
	EXT.built = true

	// --- Preview ----------------------------------------------------------
	physics_ui_header(column, "physics.hdr.preview", "Preview")
	row := physics_ui_row(column, "physics.preview.controls1")
	physics_ui_button(row, "physics.play", "Play", physics_ui_on_play, true)
	physics_ui_button(row, "physics.pause", "Pause", physics_ui_on_pause, true)
	physics_ui_button(row, "physics.step", "Step", physics_ui_on_step, true)
	row = physics_ui_row(column, "physics.preview.controls2")
	physics_ui_button(row, "physics.reset", "Reset", physics_ui_on_reset, true)
	physics_ui_button(row, "physics.stop", "Stop", physics_ui_on_stop, true)
	physics_ui_button(row, "physics.bake", "Bake From Mesh", physics_ui_on_bake, true)

	EXT.ui.preview_status = physics_ui_label(
		column, "physics.preview.status", "Preview: off",
	)

	row = physics_ui_row(column, "physics.preview.fixed_dt")
	physics_ui_field_label(row, "physics.fixed_dt.label", "Fixed dt")
	EXT.ui.fixed_dt_box = physics_ui_text_box(
		row, "physics.fixed_dt.box", fmt.tprintf("%.4f", EXT.fixed_dt),
	)

	row = physics_ui_row(column, "physics.preview.gravity")
	physics_ui_field_label(row, "physics.gravity.label", "Gravity")
	axis_names := [3]string{"X", "Y", "Z"}
	for axis in 0 ..< 3 {
		physics_ui_axis_label(
			row, fmt.tprintf("physics.gravity.axis.%d", axis), axis_names[axis],
		)
		EXT.ui.gravity_boxes[axis] = physics_ui_text_box(
			row,
			fmt.tprintf("physics.gravity.box.%d", axis),
			fmt.tprintf("%.3f", EXT.gravity[axis]),
		)
	}

	// --- Visualization ----------------------------------------------------
	physics_ui_header(column, "physics.hdr.visualization", "Visualization")
	EXT.ui.overlay_check = physics_ui_check(
		column, "physics.vis.overlay", "Show physics overlay", EXT.overlay_enabled,
	)
	row = physics_ui_row(column, "physics.vis.row1")
	EXT.ui.shapes_check = physics_ui_check(
		row, "physics.vis.shapes", "Shapes", .Shapes in EXT.overlay_flags,
	)
	EXT.ui.joints_check = physics_ui_check(
		row, "physics.vis.joints", "Joints", .Joints in EXT.overlay_flags,
	)
	row = physics_ui_row(column, "physics.vis.row2")
	EXT.ui.contacts_check = physics_ui_check(
		row, "physics.vis.contacts", "Contacts", .Contacts in EXT.overlay_flags,
	)
	EXT.ui.bounds_check = physics_ui_check(
		row, "physics.vis.bounds", "Bounds", .Bounds in EXT.overlay_flags,
	)
	row = physics_ui_row(column, "physics.vis.row3")
	EXT.ui.normals_check = physics_ui_check(
		row, "physics.vis.normals", "Normals", .Normals in EXT.overlay_flags,
	)
	EXT.ui.com_check = physics_ui_check(
		row, "physics.vis.com", "Center of Mass", .Center_Of_Mass in EXT.overlay_flags,
	)
	row = physics_ui_row(column, "physics.vis.row4")
	EXT.ui.sensors_check = physics_ui_check(
		row, "physics.vis.sensors", "Sensors", .Sensors in EXT.overlay_flags,
	)
	EXT.ui.inactive_check = physics_ui_check(
		row, "physics.vis.inactive", "Inactive", .Inactive in EXT.overlay_flags,
	)

	// --- Selected entity / body ------------------------------------------
	physics_ui_header(column, "physics.hdr.selected", "Selected Entity Physics")
	EXT.ui.selected_label = physics_ui_label(
		column, "physics.selected.label", "No entity selected.",
	)
	row = physics_ui_row(column, "physics.body.actions")
	physics_ui_button(row, "physics.body.add", "Add Body", physics_ui_on_add_body, true)
	physics_ui_button(
		row, "physics.body.remove", "Remove Physics", physics_ui_on_remove_physics, true,
	)

	row = physics_ui_row(column, "physics.body.type")
	physics_ui_field_label(row, "physics.body.type.label", "Body")
	body_items := [3]string{"Static", "Kinematic", "Dynamic"}
	EXT.ui.body_type_combo = physics_ui_combo(
		row, "physics.body.type.combo", body_items[:], 2,
	)

	row = physics_ui_row(column, "physics.body.mass")
	physics_ui_field_label(row, "physics.body.mass.label", "Mass")
	EXT.ui.mass_box = physics_ui_text_box(row, "physics.body.mass.box", "1.000")
	physics_ui_field_label(row, "physics.body.gscale.label", "Gravity Scale")
	EXT.ui.gravity_scale_box = physics_ui_text_box(
		row, "physics.body.gscale.box", "1.000",
	)

	row = physics_ui_row(column, "physics.body.damping")
	physics_ui_field_label(row, "physics.body.lindamp.label", "Lin Damp")
	EXT.ui.linear_damp_box = physics_ui_text_box(row, "physics.body.lindamp.box", "0.000")
	physics_ui_field_label(row, "physics.body.angdamp.label", "Ang Damp")
	EXT.ui.angular_damp_box = physics_ui_text_box(row, "physics.body.angdamp.box", "0.000")

	physics_ui_button(
		column, "physics.body.apply", "Apply Body", physics_ui_on_apply_body,
	)

	// --- Collider ---------------------------------------------------------
	physics_ui_header(column, "physics.hdr.collider", "Collider")
	EXT.ui.collider_combo = physics_ui_combo(
		column, "physics.collider.combo", []string{"None"}, 0,
	)
	EXT.ui.collider_type_label = physics_ui_label(
		column, "physics.collider.type", "Type: none",
	)

	row = physics_ui_row(column, "physics.collider.add.row")
	physics_ui_button(row, "physics.collider.add.box", "Box", physics_ui_on_add_box, true)
	physics_ui_button(row, "physics.collider.add.sphere", "Sphere", physics_ui_on_add_sphere, true)
	physics_ui_button(row, "physics.collider.add.capsule", "Capsule", physics_ui_on_add_capsule, true)
	physics_ui_button(row, "physics.collider.add.convex", "Convex", physics_ui_on_add_convex, true)

	row = physics_ui_row(column, "physics.collider.actions.row")
	physics_ui_button(
		row, "physics.collider.remove", "Remove", physics_ui_on_remove_collider, true,
	)
	physics_ui_button(
		row, "physics.collider.apply", "Apply Edits", physics_ui_on_apply_collider, true,
	)
	physics_ui_button(
		row, "physics.collider.reload", "Reload", physics_ui_on_reload_collider, true,
	)

	// Transform rows.
	axis_names4 := [4]string{"X", "Y", "Z", "W"}
	row = physics_ui_row(column, "physics.collider.pos.row")
	physics_ui_field_label(row, "physics.collider.pos.label", "Pos")
	for axis in 0 ..< 3 {
		physics_ui_axis_label(
			row, fmt.tprintf("physics.collider.pos.axis.%d", axis), axis_names[axis],
		)
		EXT.ui.pos_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.collider.pos.box.%d", axis), "0.000",
		)
	}
	row = physics_ui_row(column, "physics.collider.rot.row")
	physics_ui_field_label(row, "physics.collider.rot.label", "Rot")
	for axis in 0 ..< 4 {
		physics_ui_axis_label(
			row, fmt.tprintf("physics.collider.rot.axis.%d", axis), axis_names4[axis],
		)
		EXT.ui.rot_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.collider.rot.box.%d", axis), axis == 3 ? "1.000" : "0.000",
		)
	}
	row = physics_ui_row(column, "physics.collider.scale.row")
	physics_ui_field_label(row, "physics.collider.scale.label", "Scale")
	for axis in 0 ..< 3 {
		physics_ui_axis_label(
			row, fmt.tprintf("physics.collider.scale.axis.%d", axis), axis_names[axis],
		)
		EXT.ui.scale_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.collider.scale.box.%d", axis), "1.000",
		)
	}
	row = physics_ui_row(column, "physics.collider.params.row")
	physics_ui_field_label(row, "physics.collider.params.label", "Params")
	for axis in 0 ..< 3 {
		EXT.ui.param_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.collider.params.box.%d", axis), "0.000",
		)
	}

	row = physics_ui_row(column, "physics.collider.surface1")
	physics_ui_field_label(row, "physics.collider.friction.label", "Friction")
	EXT.ui.friction_box = physics_ui_text_box(row, "physics.collider.friction.box", "0.600")
	physics_ui_field_label(row, "physics.collider.restitution.label", "Restitution")
	EXT.ui.restitution_box = physics_ui_text_box(
		row, "physics.collider.restitution.box", "0.100",
	)
	row = physics_ui_row(column, "physics.collider.surface2")
	physics_ui_field_label(row, "physics.collider.rolling.label", "Rolling")
	EXT.ui.rolling_box = physics_ui_text_box(row, "physics.collider.rolling.box", "0.000")
	physics_ui_field_label(row, "physics.collider.density.label", "Density")
	EXT.ui.density_box = physics_ui_text_box(row, "physics.collider.density.box", "1.000")

	row = physics_ui_row(column, "physics.collider.flags.row")
	EXT.ui.sensor_check = physics_ui_check(
		row, "physics.collider.sensor", "Sensor", false,
	)
	EXT.ui.contact_check = physics_ui_check(
		row, "physics.collider.contact", "Contacts", false,
	)
	EXT.ui.hit_check = physics_ui_check(
		row, "physics.collider.hit", "Hits", false,
	)

	// --- Joint authoring --------------------------------------------------
	physics_ui_header(column, "physics.hdr.constraints", "Joint Authoring")
	EXT.ui.constraint_combo = physics_ui_combo(
		column, "physics.constraint.combo", []string{"None"}, 0,
	)
	row = physics_ui_row(column, "physics.constraint.join.row")
	physics_ui_field_label(row, "physics.constraint.join.label", "Join Entity")
	EXT.ui.join_entity_box = physics_ui_text_box(row, "physics.constraint.join.box", "0")
	row = physics_ui_row(column, "physics.constraint.actions")
	physics_ui_button(row, "physics.constraint.add", "Add Joint", physics_ui_on_add_constraint, true)
	physics_ui_button(row, "physics.constraint.apply", "Apply Joint", physics_ui_on_apply_constraint, true)
	physics_ui_button(row, "physics.constraint.remove", "Remove Joint", physics_ui_on_remove_constraint, true)
	row = physics_ui_row(column, "physics.constraint.type.row")
	physics_ui_field_label(row, "physics.constraint.type.label", "Type")
	joint_items := [9]string{"Fixed", "Distance", "Hinge", "Slider", "Ball", "Wheel", "Motor", "Parallel", "Filter"}
	EXT.ui.joint_type_combo = physics_ui_combo(row, "physics.constraint.type.combo", joint_items[:], 2)
	row = physics_ui_row(column, "physics.constraint.flags")
	EXT.ui.collide_check = physics_ui_check(row, "physics.constraint.collide", "Collide", false)
	EXT.ui.limit_check = physics_ui_check(row, "physics.constraint.limit", "Limit", true)
	EXT.ui.motor_check = physics_ui_check(row, "physics.constraint.motor", "Motor", false)
	EXT.ui.spring_check = physics_ui_check(row, "physics.constraint.spring", "Spring", false)
	row = physics_ui_row(column, "physics.constraint.limits")
	physics_ui_field_label(row, "physics.constraint.lower.label", "Lower")
	EXT.ui.lower_box = physics_ui_text_box(row, "physics.constraint.lower.box", "-0.500")
	physics_ui_field_label(row, "physics.constraint.upper.label", "Upper")
	EXT.ui.upper_box = physics_ui_text_box(row, "physics.constraint.upper.box", "0.500")
	row = physics_ui_row(column, "physics.constraint.motor")
	physics_ui_field_label(row, "physics.constraint.mspeed.label", "Speed")
	EXT.ui.motor_speed_box = physics_ui_text_box(row, "physics.constraint.mspeed.box", "0.000")
	physics_ui_field_label(row, "physics.constraint.mforce.label", "Force")
	EXT.ui.motor_force_box = physics_ui_text_box(row, "physics.constraint.mforce.box", "0.000")
	row = physics_ui_row(column, "physics.constraint.spring")
	physics_ui_field_label(row, "physics.constraint.shertz.label", "Hz")
	EXT.ui.spring_hertz_box = physics_ui_text_box(row, "physics.constraint.shertz.box", "0.000")
	physics_ui_field_label(row, "physics.constraint.sdamp.label", "Damp")
	EXT.ui.spring_damp_box = physics_ui_text_box(row, "physics.constraint.sdamp.box", "0.000")
	row = physics_ui_row(column, "physics.constraint.break")
	physics_ui_field_label(row, "physics.constraint.bforce.label", "Break F")
	EXT.ui.break_force_box = physics_ui_text_box(row, "physics.constraint.bforce.box", "0.000")
	physics_ui_field_label(row, "physics.constraint.btorque.label", "Break T")
	EXT.ui.break_torque_box = physics_ui_text_box(row, "physics.constraint.btorque.box", "0.000")

	// --- Stats ------------------------------------------------------------
	physics_ui_header(column, "physics.hdr.stats", "Stats")
	EXT.ui.stats_label = physics_ui_label(
		column, "physics.stats.label", "Authored collider overlay.",
	)
	EXT.ui.contact_label = physics_ui_label(
		column, "physics.contact.label", "Selected contacts: preview off",
	)
}
