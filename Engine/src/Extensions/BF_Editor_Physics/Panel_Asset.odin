// Physics Asset Editor tab: skeleton tree/body/shape/constraint lists, auto-fit,
// copy opposite, hitbox flags, test simulation and `.bSKM` entity binding.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import CoreUI "../../Core/UI"
import formats "../../Shared/Asset_Formats"

PHYSICS_ASSET_MAX_ITEMS :: 64
PHYSICS_ASSET_NONE_TEXT :: "None"

Physics_Asset_UI :: struct {
	scroll: u64,
	column: u64,

	status_label:      u64,
	path_box:          u64,
	skel_box:          u64,
	body_combo:        u64,
	body_info_label:   u64,
	body_type_combo:   u64,
	body_mass_box:     u64,
	body_gravity_box:  u64,
	body_linear_box:   u64,
	body_angular_box:  u64,
	shape_combo:       u64,
	shape_info_label:  u64,
	shape_type_combo:  u64,
	shape_pos_boxes:   [3]u64,
	shape_rot_boxes:   [4]u64,
	shape_scale_boxes: [3]u64,
	shape_param_boxes: [3]u64,
	shape_friction_box:    u64,
	shape_restitution_box: u64,
	shape_rolling_box:     u64,
	shape_density_box:     u64,
	constraint_combo:  u64,

	hitbox_check:      u64,
	collide_check:     u64,
	limit_check:       u64,
	motor_check:       u64,
	spring_check:      u64,
	joint_type_combo:  u64,
	lower_box:         u64,
	upper_box:         u64,
	motor_speed_box:   u64,
	motor_force_box:   u64,
	spring_hertz_box:  u64,
	spring_damp_box:   u64,
	break_force_box:   u64,
	break_torque_box:  u64,

	// Ragdoll / physical animation preview controls.
	ragdoll_mode_combo:      u64,
	ragdoll_blend_box:       u64,
	ragdoll_strength_box:    u64,
	ragdoll_damping_box:     u64,
	ragdoll_kinematic_check: u64,
	ragdoll_info_label:      u64,
	ragdoll_clip_box:        u64,
	ragdoll_time_box:        u64,

	body_items:       [PHYSICS_ASSET_MAX_ITEMS]string,
	body_item_count:  int,
	shape_items:      [PHYSICS_ASSET_MAX_ITEMS]string,
	shape_item_count: int,
	shape_global_indices: [PHYSICS_ASSET_MAX_ITEMS]int,
	constraint_items: [PHYSICS_ASSET_MAX_ITEMS]string,
	constraint_item_count: int,

	loaded_signature: u64,
}

@(private)
physics_asset_free_items :: proc() {
	allocator := physics_editor_allocator()
	ui := &EXT.asset_ui
	for i in 0 ..< ui.body_item_count {
		if len(ui.body_items[i]) > 0 do delete(ui.body_items[i], allocator)
		ui.body_items[i] = ""
	}
	for i in 0 ..< ui.shape_item_count {
		if len(ui.shape_items[i]) > 0 do delete(ui.shape_items[i], allocator)
		ui.shape_items[i] = ""
	}
	for i in 0 ..< ui.constraint_item_count {
		if len(ui.constraint_items[i]) > 0 do delete(ui.constraint_items[i], allocator)
		ui.constraint_items[i] = ""
	}
	ui.body_item_count = 0
	ui.shape_item_count = 0
	ui.constraint_item_count = 0
}

physics_asset_deactivate :: proc() {
	allocator := physics_editor_allocator()
	physics_asset_ragdoll_stop()
	physics_asset_free_items()
	physics_asset_doc_clear(&EXT.asset_doc, allocator)
	if len(EXT.asset_path) > 0 do delete(EXT.asset_path, allocator)
	if len(EXT.asset_skel_path) > 0 do delete(EXT.asset_skel_path, allocator)
	if len(EXT.asset_status) > 0 do delete(EXT.asset_status, allocator)
	if len(EXT.asset_clip_path) > 0 do delete(EXT.asset_clip_path, allocator)
	EXT.asset_path = ""
	EXT.asset_skel_path = ""
	EXT.asset_status = ""
	EXT.asset_clip_path = ""
	EXT.asset_ui = {}
	EXT.asset_built = false
	EXT.asset_selected_body = -1
	EXT.asset_selected_shape = -1
	EXT.asset_selected_constraint = -1
}

@(private)
physics_asset_set_status :: proc(text: string) {
	allocator := physics_editor_allocator()
	if len(EXT.asset_status) > 0 do delete(EXT.asset_status, allocator)
	EXT.asset_status = strings.clone(text, allocator)
}

@(private)
physics_asset_set_path :: proc(target: ^string, widget: u64) {
	allocator := physics_editor_allocator()
	buf: [260]u8
	text := strings.trim_space(physics_ui_get_text(widget, buf[:]))
	if len(target^) > 0 do delete(target^, allocator)
	target^ = len(text) > 0 ? strings.clone(text, allocator) : ""
}

@(private)
physics_asset_panel_shown :: proc() -> bool {
	if !EXT.asset_built do return false
	w := EXT.widgets
	if w == nil do return true
	if EXT.asset_panel == 0 do return true
	if w.get_shown != nil do return w.get_shown(w.instance, EXT.ui_ctx, EXT.asset_panel)
	if w.get_visible != nil do return w.get_visible(w.instance, EXT.ui_ctx, EXT.asset_panel)
	return true
}

// --- Callbacks -------------------------------------------------------------

@(private)
physics_asset_on_load :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_set_path(&EXT.asset_path, EXT.asset_ui.path_box)
	if len(EXT.asset_path) == 0 {
		physics_asset_set_status("Load: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if !physics_asset_doc_load_file(&EXT.asset_doc, EXT.asset_path, allocator) {
		physics_asset_set_status("Load failed: invalid .bphys")
		return
	}
	physics_asset_ragdoll_stop()
	physics_asset_test_stop()
	EXT.asset_selected_body = len(EXT.asset_doc.bodies) > 0 ? 0 : -1
	EXT.asset_selected_shape = -1
	EXT.asset_selected_constraint = len(EXT.asset_doc.constraints) > 0 ? 0 : -1
	EXT.asset_ui.loaded_signature = 0
	physics_asset_set_status(fmt.tprintf(
		"Loaded %d bodies, %d shapes, %d constraints",
		len(EXT.asset_doc.bodies), len(EXT.asset_doc.shapes), len(EXT.asset_doc.constraints),
	))
}

@(private)
physics_asset_on_generate :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_set_path(&EXT.asset_skel_path, EXT.asset_ui.skel_box)
	if len(EXT.asset_skel_path) == 0 {
		physics_asset_set_status("Generate: empty skeleton path")
		return
	}
	allocator := physics_editor_allocator()
	if !physics_asset_doc_generate_from_skeleton(&EXT.asset_doc, EXT.asset_skel_path, allocator) {
		physics_asset_set_status("Generate failed: invalid .bSK")
		return
	}
	physics_asset_ragdoll_stop()
	physics_asset_test_stop()
	if len(EXT.asset_path) == 0 {
		stem := filepath.base(EXT.asset_skel_path)
		if dot := strings.last_index_byte(stem, '.'); dot > 0 do stem = stem[:dot]
		EXT.asset_path = strings.concatenate({"physics/", stem, ".bphys"}, allocator)
		if EXT.asset_ui.path_box != 0 do physics_ui_set_text(EXT.asset_ui.path_box, EXT.asset_path)
	}
	EXT.asset_selected_body = len(EXT.asset_doc.bodies) > 0 ? 0 : -1
	EXT.asset_selected_shape = -1
	EXT.asset_selected_constraint = len(EXT.asset_doc.constraints) > 0 ? 0 : -1
	EXT.asset_ui.loaded_signature = 0
	physics_asset_set_status(fmt.tprintf(
		"Generated %d bodies, %d shapes, %d constraints (hash %x)",
		len(EXT.asset_doc.bodies), len(EXT.asset_doc.shapes),
		len(EXT.asset_doc.constraints), EXT.asset_doc.skeleton_hash,
	))
}

@(private)
physics_asset_on_save :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_set_path(&EXT.asset_path, EXT.asset_ui.path_box)
	if len(EXT.asset_path) == 0 {
		physics_asset_set_status("Save: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if physics_asset_doc_save_file(&EXT.asset_doc, EXT.asset_path, allocator) {
		physics_asset_set_status(fmt.tprintf("Saved %s", EXT.asset_path))
	} else {
		physics_asset_set_status("Save failed")
	}
}

@(private)
physics_asset_on_assign :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected {
		physics_asset_set_status("Assign: no entity selected")
		return
	}
	physics_asset_set_path(&EXT.asset_path, EXT.asset_ui.path_box)
	allocator := physics_editor_allocator()
	if physics_asset_doc_assign_to_entity(&EXT.asset_doc, EXT.selected_entity, EXT.asset_path, allocator) {
		physics_asset_set_status("Assigned physics asset")
	} else {
		physics_asset_set_status("Assign rejected: skeleton hash mismatch or missing model skeleton")
	}
}

@(private)
physics_asset_on_unassign :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.has_selected {
		physics_asset_set_status("Unassign: no entity selected")
		return
	}
	if physics_asset_doc_unassign_entity(EXT.selected_entity) {
		physics_asset_set_status("Unassigned physics asset")
	} else {
		physics_asset_set_status("Unassign failed")
	}
}

@(private)
physics_asset_on_add_body :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := physics_editor_allocator()
	if EXT.asset_doc.bodies == nil do physics_asset_doc_init(&EXT.asset_doc, allocator)
	index := physics_asset_doc_add_body(&EXT.asset_doc, allocator)
	if index >= 0 {
		EXT.asset_selected_body = i32(index)
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Added body")
	}
}

@(private)
physics_asset_on_remove_body :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := physics_editor_allocator()
	index := int(EXT.asset_selected_body)
	if physics_asset_doc_remove_body(&EXT.asset_doc, index, allocator) {
		EXT.asset_selected_body = len(EXT.asset_doc.bodies) > 0 ? 0 : -1
		EXT.asset_selected_shape = -1
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Removed body")
	}
}

@(private)
physics_asset_on_autofit :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := physics_editor_allocator()
	if physics_asset_doc_autofit_body_shape(&EXT.asset_doc, int(EXT.asset_selected_body), allocator) {
		EXT.asset_selected_shape = -1
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Auto-fitted capsule shape")
	}
}

@(private)
physics_asset_on_copy_opposite :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := physics_editor_allocator()
	if physics_asset_doc_copy_opposite(&EXT.asset_doc, int(EXT.asset_selected_body), allocator) {
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Copied shapes to opposite side")
	} else {
		physics_asset_set_status("Copy opposite: no mirror body found")
	}
}

@(private)
physics_asset_selected_global_shape :: proc() -> int {
	ui := &EXT.asset_ui
	local := int(EXT.asset_selected_shape)
	if local < 0 || local >= ui.shape_item_count do return -1
	global := ui.shape_global_indices[local]
	if global < 0 || global >= len(EXT.asset_doc.shapes) do return -1
	return global
}

@(private)
physics_asset_on_apply_body :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := int(EXT.asset_selected_body)
	if index < 0 || index >= len(EXT.asset_doc.bodies) do return
	body := EXT.asset_doc.bodies[index]
	ui := &EXT.asset_ui
	type_sel := physics_ui_get_combo_selected(ui.body_type_combo)
	body_type := body.body_type
	if type_sel >= 0 && type_sel <= 2 do body_type = u8(type_sel)
	mass := physics_ui_read_f32(ui.body_mass_box, body.mass)
	gravity_scale := physics_ui_read_f32(ui.body_gravity_box, body.gravity_scale)
	linear_damping := physics_ui_read_f32(ui.body_linear_box, body.linear_damping)
	angular_damping := physics_ui_read_f32(ui.body_angular_box, body.angular_damping)
	if physics_asset_doc_edit_body(
		&EXT.asset_doc, index, body_type, mass, gravity_scale, linear_damping, angular_damping,
	) {
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Applied body")
	}
}

@(private)
physics_asset_on_apply_shape :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.asset_ui
	index := physics_asset_selected_global_shape()
	if index < 0 do return
	updated := EXT.asset_doc.shapes[index]
	type_index := physics_ui_get_combo_selected(ui.shape_type_combo)
	if type_index >= 0 && type_index <= i32(formats.BPHYS_SHAPE_CONVEX) {
		updated.type = u8(type_index)
	}
	for axis in 0 ..< 3 {
		updated.local_position[axis] = physics_ui_read_f32(
			ui.shape_pos_boxes[axis], updated.local_position[axis],
		)
		updated.local_scale[axis] = physics_ui_read_f32(
			ui.shape_scale_boxes[axis], updated.local_scale[axis],
		)
		updated.params[axis] = physics_ui_read_f32(
			ui.shape_param_boxes[axis], updated.params[axis],
		)
	}
	rotation := updated.local_rotation
	for axis in 0 ..< 4 {
		rotation[axis] = physics_ui_read_f32(ui.shape_rot_boxes[axis], rotation[axis])
	}
	length_sq: f32 = 0
	for axis in 0 ..< 4 do length_sq += rotation[axis] * rotation[axis]
	if length_sq > 1e-12 {
		inv := f32(1) / math.sqrt(length_sq)
		for axis in 0 ..< 4 do updated.local_rotation[axis] = rotation[axis] * inv
	}
	updated.surface[0] = physics_ui_read_f32(ui.shape_friction_box, updated.surface[0])
	updated.surface[1] = physics_ui_read_f32(ui.shape_restitution_box, updated.surface[1])
	updated.surface[2] = physics_ui_read_f32(ui.shape_rolling_box, updated.surface[2])
	updated.surface[3] = physics_ui_read_f32(ui.shape_density_box, updated.surface[3])
	on := physics_ui_get_checked(ui.hitbox_check, (updated.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0)
	if on {
		updated.flags |= formats.BPHYS_SHAPE_FLAG_QUERY_ONLY
	} else {
		updated.flags &= ~formats.BPHYS_SHAPE_FLAG_QUERY_ONLY
	}
	if physics_asset_doc_edit_shape(&EXT.asset_doc, index, updated) {
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status(on ? "Applied shape (query-only hitbox)" : "Applied shape")
	}
}

@(private)
physics_asset_on_add_constraint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := physics_asset_doc_add_constraint(&EXT.asset_doc, int(EXT.asset_selected_body))
	if index >= 0 {
		EXT.asset_selected_constraint = i32(index)
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Added constraint")
	}
}

@(private)
physics_asset_on_remove_constraint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if physics_asset_doc_remove_constraint(&EXT.asset_doc, int(EXT.asset_selected_constraint)) {
		EXT.asset_selected_constraint = len(EXT.asset_doc.constraints) > 0 ? 0 : -1
		EXT.asset_ui.loaded_signature = 0
		physics_asset_set_status("Removed constraint")
	}
}

@(private)
physics_asset_on_apply_constraint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := int(EXT.asset_selected_constraint)
	if index < 0 || index >= len(EXT.asset_doc.constraints) do return
	ui := &EXT.asset_ui
	c := &EXT.asset_doc.constraints[index]
	type_index := physics_ui_get_combo_selected(ui.joint_type_combo)
	if type_index < 0 || type_index > i32(formats.BPHYS_JOINT_FILTER) do type_index = 0
	c.joint_type = u8(type_index)
	c.collide_connected = physics_ui_get_checked(ui.collide_check, c.collide_connected != 0) ? 1 : 0
	c.enable_limit = physics_ui_get_checked(ui.limit_check, c.enable_limit != 0) ? 1 : 0
	c.enable_motor = physics_ui_get_checked(ui.motor_check, c.enable_motor != 0) ? 1 : 0
	c.enable_spring = physics_ui_get_checked(ui.spring_check, c.enable_spring != 0) ? 1 : 0
	c.lower_limit = physics_ui_read_f32(ui.lower_box, c.lower_limit)
	c.upper_limit = physics_ui_read_f32(ui.upper_box, c.upper_limit)
	c.motor_speed = physics_ui_read_f32(ui.motor_speed_box, c.motor_speed)
	c.max_motor_force = physics_ui_read_f32(ui.motor_force_box, c.max_motor_force)
	c.spring_hertz = physics_ui_read_f32(ui.spring_hertz_box, c.spring_hertz)
	c.spring_damping_ratio = physics_ui_read_f32(ui.spring_damp_box, c.spring_damping_ratio)
	c.break_force = physics_ui_read_f32(ui.break_force_box, c.break_force)
	c.break_torque = physics_ui_read_f32(ui.break_torque_box, c.break_torque)
	EXT.asset_ui.loaded_signature = 0
	physics_asset_set_status("Applied constraint")
}

@(private)
physics_asset_on_test_start :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_set_path(&EXT.asset_path, EXT.asset_ui.path_box)
	allocator := physics_editor_allocator()
	if physics_asset_test_start(&EXT.asset_doc, EXT.asset_path, allocator) {
		physics_asset_set_status("Test simulation running")
	} else {
		physics_asset_set_status("Test simulation failed: save the asset first")
	}
}

@(private)
physics_asset_on_test_stop :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_test_stop()
	physics_asset_set_status("Test simulation stopped")
}

@(private)
physics_asset_on_test_reset :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_on_test_start(nil, 0)
}

@(private)
physics_asset_on_test_pause :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.asset_test_active do return
	EXT.asset_test_paused = true
	physics_asset_set_status("Test simulation paused")
}

@(private)
physics_asset_on_test_resume :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.asset_test_active do return
	EXT.asset_test_paused = false
	physics_asset_set_status("Test simulation running")
}

@(private)
physics_asset_on_ragdoll_pause :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.asset_ragdoll_active do return
	EXT.asset_ragdoll_paused = true
	physics_asset_set_status("Ragdoll preview paused")
}

@(private)
physics_asset_on_ragdoll_resume :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.asset_ragdoll_active do return
	EXT.asset_ragdoll_paused = false
	physics_asset_set_status("Ragdoll preview running")
}

@(private)
physics_asset_on_ragdoll_apply :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.asset_ui
	EXT.asset_ragdoll_blend = clamp(
		physics_ui_read_f32(ui.ragdoll_blend_box, EXT.asset_ragdoll_blend), f32(0), f32(1),
	)
	EXT.asset_ragdoll_strength = max(
		physics_ui_read_f32(ui.ragdoll_strength_box, EXT.asset_ragdoll_strength), f32(0),
	)
	EXT.asset_ragdoll_damping = max(
		physics_ui_read_f32(ui.ragdoll_damping_box, EXT.asset_ragdoll_damping), f32(0),
	)
	EXT.asset_ragdoll_kinematic = physics_ui_get_checked(
		ui.ragdoll_kinematic_check, EXT.asset_ragdoll_kinematic,
	)
	if EXT.asset_ragdoll_handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID {
		physics_asset_set_status("Updated ragdoll defaults (preview not running)")
		return
	}
	if !physics_asset_ragdoll_set_blend(EXT.asset_ragdoll_blend) {
		physics_asset_set_status("Ragdoll blend update failed")
		return
	}
	if EXT.asset_ragdoll_mode == .Physical_Animation {
		res := Core.engine_physics_physical_animation_set(
			EXT.asset_ragdoll_handle, EXT.asset_ragdoll_strength,
			EXT.asset_ragdoll_damping, EXT.asset_ragdoll_kinematic,
		)
		if res.error != .None {
			physics_asset_set_status("Ragdoll configure failed")
			return
		}
		_ = physics_asset_ragdoll_refresh_info()
	}
	physics_asset_set_status("Applied ragdoll controls")
}

@(private)
physics_asset_on_ragdoll_start :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_set_path(&EXT.asset_path, EXT.asset_ui.path_box)
	ui := &EXT.asset_ui
	mode_sel := physics_ui_get_combo_selected(ui.ragdoll_mode_combo)
	EXT.asset_ragdoll_mode = mode_sel == 1 ? .Physical_Animation : .Ragdoll
	EXT.asset_ragdoll_blend = clamp(
		physics_ui_read_f32(ui.ragdoll_blend_box, EXT.asset_ragdoll_blend), f32(0), f32(1),
	)
	EXT.asset_ragdoll_strength = max(
		physics_ui_read_f32(ui.ragdoll_strength_box, EXT.asset_ragdoll_strength), f32(0),
	)
	EXT.asset_ragdoll_damping = max(
		physics_ui_read_f32(ui.ragdoll_damping_box, EXT.asset_ragdoll_damping), f32(0),
	)
	EXT.asset_ragdoll_kinematic = physics_ui_get_checked(
		ui.ragdoll_kinematic_check, EXT.asset_ragdoll_kinematic,
	)
	allocator := physics_editor_allocator()
	if physics_asset_ragdoll_start(&EXT.asset_doc, EXT.asset_path, allocator) {
		physics_asset_set_status("Ragdoll preview running")
	} else {
		physics_asset_set_status("Ragdoll preview failed: save the asset first")
	}
}

@(private)
physics_asset_on_ragdoll_stop :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_asset_ragdoll_stop()
	physics_asset_set_status("Ragdoll preview stopped")
}

@(private)
physics_asset_on_ragdoll_get_up :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if physics_asset_ragdoll_get_up() {
		physics_asset_set_status("Ragdoll get-up started")
	} else {
		physics_asset_set_status("Get-up failed: no ragdoll preview")
	}
}

@(private)
physics_asset_on_ragdoll_sample :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.asset_ui
	physics_asset_set_path(&EXT.asset_clip_path, ui.ragdoll_clip_box)
	EXT.asset_clip_time = max(
		physics_ui_read_f32(ui.ragdoll_time_box, EXT.asset_clip_time), f32(0),
	)
	if physics_asset_ragdoll_sample_clip(EXT.asset_clip_path, EXT.asset_clip_time) {
		physics_asset_set_status(fmt.tprintf("Sampled clip %.2fs", EXT.asset_clip_time))
	} else {
		physics_asset_set_status("Clip sample failed: bad clip or no ragdoll preview")
	}
}

@(private)
physics_asset_on_ragdoll_hit :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	bone: i32 = -1
	if physics_asset_ragdoll_hit_test({0, 2.5, 0}, {0, -3, 0}, &bone) {
		physics_asset_set_status(fmt.tprintf("Hitbox hit on bone %d", bone))
	} else {
		physics_asset_set_status("Hitbox test: no hit")
	}
}

// --- Panel build/step ------------------------------------------------------

physics_asset_ui_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	physics_asset_free_items()
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	EXT.asset_panel = panel
	EXT.asset_ui = {}
	EXT.asset_built = false
	if widgets == nil do return
	w := widgets

	scroll_name := "physics.asset.scroll"
	scroll_style := PHYSICS_SCROLL_STYLE
	scroll := w.make_scroll(
		w.instance, ui_ctx, panel, raw_data(scroll_name), u32(len(scroll_name)),
		{8, 8, -8, -8}, &scroll_style,
	)
	if scroll == 0 do scroll = panel
	column_name := "physics.asset.column"
	column_style := PHYSICS_COLUMN_STYLE
	column := w.make_vbox(
		w.instance, ui_ctx, scroll, raw_data(column_name), u32(len(column_name)),
		&column_style,
	)
	if column == 0 do column = scroll
	ui := &EXT.asset_ui
	ui.scroll = scroll
	ui.column = column
	EXT.asset_built = true

	physics_ui_header(column, "physics.asset.hdr.asset", "Physics Asset")
	row := physics_ui_row(column, "physics.asset.path.row")
	physics_ui_field_label(row, "physics.asset.path.label", "Asset")
	ui.path_box = physics_ui_text_box(row, "physics.asset.path.box", EXT.asset_path)
	row = physics_ui_row(column, "physics.asset.path.actions")
	physics_ui_button(row, "physics.asset.load", "Load", physics_asset_on_load, true)
	physics_ui_button(row, "physics.asset.save", "Save", physics_asset_on_save, true)

	row = physics_ui_row(column, "physics.asset.skel.row")
	physics_ui_field_label(row, "physics.asset.skel.label", "Skeleton")
	ui.skel_box = physics_ui_text_box(row, "physics.asset.skel.box", EXT.asset_skel_path)
	row = physics_ui_row(column, "physics.asset.skel.actions")
	physics_ui_button(row, "physics.asset.generate", "Generate From Skeleton", physics_asset_on_generate, true)

	physics_ui_header(column, "physics.asset.hdr.bodies", "Skeleton Bodies")
	ui.body_combo = physics_ui_combo(column, "physics.asset.body.combo", []string{"None"}, 0)
	ui.body_info_label = physics_ui_label(column, "physics.asset.body.info", "No bodies loaded.")
	row = physics_ui_row(column, "physics.asset.body.actions")
	physics_ui_button(row, "physics.asset.body.add", "Add", physics_asset_on_add_body, true)
	physics_ui_button(row, "physics.asset.body.remove", "Remove", physics_asset_on_remove_body, true)
	physics_ui_button(row, "physics.asset.body.autofit", "Auto Fit", physics_asset_on_autofit, true)
	physics_ui_button(row, "physics.asset.body.copy", "Copy Opposite", physics_asset_on_copy_opposite, true)
	row = physics_ui_row(column, "physics.asset.body.type.row")
	physics_ui_field_label(row, "physics.asset.body.type.label", "Type")
	ui.body_type_combo = physics_ui_combo(
		row, "physics.asset.body.type.combo", []string{"Static", "Kinematic", "Dynamic"}, 2,
	)
	physics_ui_field_label(row, "physics.asset.body.mass.label", "Mass")
	ui.body_mass_box = physics_ui_text_box(row, "physics.asset.body.mass.box", "1")
	physics_ui_field_label(row, "physics.asset.body.grav.label", "Grav")
	ui.body_gravity_box = physics_ui_text_box(row, "physics.asset.body.grav.box", "1")
	row = physics_ui_row(column, "physics.asset.body.damp.row")
	physics_ui_field_label(row, "physics.asset.body.lin.label", "Lin Damp")
	ui.body_linear_box = physics_ui_text_box(row, "physics.asset.body.lin.box", "0.05")
	physics_ui_field_label(row, "physics.asset.body.ang.label", "Ang Damp")
	ui.body_angular_box = physics_ui_text_box(row, "physics.asset.body.ang.box", "0.1")
	row = physics_ui_row(column, "physics.asset.body.apply.row")
	physics_ui_button(row, "physics.asset.body.apply", "Apply Body", physics_asset_on_apply_body, true)

	physics_ui_header(column, "physics.asset.hdr.shapes", "Shapes / Hitboxes")
	ui.shape_combo = physics_ui_combo(column, "physics.asset.shape.combo", []string{"None"}, 0)
	ui.shape_info_label = physics_ui_label(column, "physics.asset.shape.info", "No shape selected.")
	row = physics_ui_row(column, "physics.asset.shape.type.row")
	physics_ui_field_label(row, "physics.asset.shape.type.label", "Type")
	ui.shape_type_combo = physics_ui_combo(
		row, "physics.asset.shape.type.combo", []string{"Sphere", "Capsule", "Box", "Convex"}, 1,
	)
	physics_ui_field_label(row, "physics.asset.shape.param.label", "Params")
	for axis in 0 ..< 3 {
		ui.shape_param_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.asset.shape.param.%d", axis), "0",
		)
	}
	row = physics_ui_row(column, "physics.asset.shape.pos.row")
	physics_ui_field_label(row, "physics.asset.shape.pos.label", "Pos")
	for axis in 0 ..< 3 {
		ui.shape_pos_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.asset.shape.pos.%d", axis), "0",
		)
	}
	row = physics_ui_row(column, "physics.asset.shape.rot.row")
	physics_ui_field_label(row, "physics.asset.shape.rot.label", "Rot")
	rot_names := [4]string{"X", "Y", "Z", "W"}
	for axis in 0 ..< 4 {
		physics_ui_axis_label(row, fmt.tprintf("physics.asset.shape.rot.axis.%d", axis), rot_names[axis])
		ui.shape_rot_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.asset.shape.rot.%d", axis), axis == 3 ? "1" : "0",
		)
	}
	row = physics_ui_row(column, "physics.asset.shape.scale.row")
	physics_ui_field_label(row, "physics.asset.shape.scale.label", "Scale")
	for axis in 0 ..< 3 {
		ui.shape_scale_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.asset.shape.scale.%d", axis), "1",
		)
	}
	row = physics_ui_row(column, "physics.asset.shape.surface1")
	physics_ui_field_label(row, "physics.asset.shape.friction.label", "Friction")
	ui.shape_friction_box = physics_ui_text_box(row, "physics.asset.shape.friction.box", "0.6")
	physics_ui_field_label(row, "physics.asset.shape.restitution.label", "Restitution")
	ui.shape_restitution_box = physics_ui_text_box(row, "physics.asset.shape.restitution.box", "0.05")
	row = physics_ui_row(column, "physics.asset.shape.surface2")
	physics_ui_field_label(row, "physics.asset.shape.rolling.label", "Rolling")
	ui.shape_rolling_box = physics_ui_text_box(row, "physics.asset.shape.rolling.box", "0")
	physics_ui_field_label(row, "physics.asset.shape.density.label", "Density")
	ui.shape_density_box = physics_ui_text_box(row, "physics.asset.shape.density.box", "1")
	row = physics_ui_row(column, "physics.asset.shape.flags")
	ui.hitbox_check = physics_ui_check(row, "physics.asset.shape.hitbox", "Query Only Hitbox", false)
	physics_ui_button(row, "physics.asset.shape.apply", "Apply Shape", physics_asset_on_apply_shape, true)

	physics_ui_header(column, "physics.asset.hdr.constraints", "Constraints")
	ui.constraint_combo = physics_ui_combo(column, "physics.asset.constraint.combo", []string{"None"}, 0)
	row = physics_ui_row(column, "physics.asset.constraint.actions")
	physics_ui_button(row, "physics.asset.constraint.add", "Add", physics_asset_on_add_constraint, true)
	physics_ui_button(row, "physics.asset.constraint.remove", "Remove", physics_asset_on_remove_constraint, true)
	physics_ui_button(row, "physics.asset.constraint.apply", "Apply Constraint", physics_asset_on_apply_constraint, true)
	row = physics_ui_row(column, "physics.asset.constraint.type")
	physics_ui_field_label(row, "physics.asset.constraint.type.label", "Type")
	joint_items := [9]string{"Fixed", "Distance", "Hinge", "Slider", "Ball", "Wheel", "Motor", "Parallel", "Filter"}
	ui.joint_type_combo = physics_ui_combo(row, "physics.asset.constraint.type.combo", joint_items[:], 4)
	row = physics_ui_row(column, "physics.asset.constraint.flags1")
	ui.collide_check = physics_ui_check(row, "physics.asset.constraint.collide", "Collide", false)
	ui.limit_check = physics_ui_check(row, "physics.asset.constraint.limit", "Limit", true)
	ui.motor_check = physics_ui_check(row, "physics.asset.constraint.motor", "Motor", false)
	ui.spring_check = physics_ui_check(row, "physics.asset.constraint.spring", "Spring", false)
	row = physics_ui_row(column, "physics.asset.constraint.limits")
	physics_ui_field_label(row, "physics.asset.constraint.lower.label", "Lower")
	ui.lower_box = physics_ui_text_box(row, "physics.asset.constraint.lower.box", "0")
	physics_ui_field_label(row, "physics.asset.constraint.upper.label", "Upper")
	ui.upper_box = physics_ui_text_box(row, "physics.asset.constraint.upper.box", "0")
	row = physics_ui_row(column, "physics.asset.constraint.motor")
	physics_ui_field_label(row, "physics.asset.constraint.mspeed.label", "Speed")
	ui.motor_speed_box = physics_ui_text_box(row, "physics.asset.constraint.mspeed.box", "0")
	physics_ui_field_label(row, "physics.asset.constraint.mforce.label", "Force")
	ui.motor_force_box = physics_ui_text_box(row, "physics.asset.constraint.mforce.box", "0")
	row = physics_ui_row(column, "physics.asset.constraint.spring")
	physics_ui_field_label(row, "physics.asset.constraint.shertz.label", "Hz")
	ui.spring_hertz_box = physics_ui_text_box(row, "physics.asset.constraint.shertz.box", "0")
	physics_ui_field_label(row, "physics.asset.constraint.sdamp.label", "Damp")
	ui.spring_damp_box = physics_ui_text_box(row, "physics.asset.constraint.sdamp.box", "0")
	row = physics_ui_row(column, "physics.asset.constraint.break")
	physics_ui_field_label(row, "physics.asset.constraint.bforce.label", "Break F")
	ui.break_force_box = physics_ui_text_box(row, "physics.asset.constraint.bforce.box", "0")
	physics_ui_field_label(row, "physics.asset.constraint.btorque.label", "Break T")
	ui.break_torque_box = physics_ui_text_box(row, "physics.asset.constraint.btorque.box", "0")

	physics_ui_header(column, "physics.asset.hdr.test", "Test / Bind")
	row = physics_ui_row(column, "physics.asset.test.actions")
	physics_ui_button(row, "physics.asset.test.start", "Test", physics_asset_on_test_start, true)
	physics_ui_button(row, "physics.asset.test.stop", "Stop", physics_asset_on_test_stop, true)
	physics_ui_button(row, "physics.asset.test.reset", "Reset", physics_asset_on_test_reset, true)
	row = physics_ui_row(column, "physics.asset.test.pause.row")
	physics_ui_button(row, "physics.asset.test.pause", "Pause", physics_asset_on_test_pause, true)
	physics_ui_button(row, "physics.asset.test.resume", "Resume", physics_asset_on_test_resume, true)
	row = physics_ui_row(column, "physics.asset.bind.actions")
	physics_ui_button(row, "physics.asset.assign", "Assign To Selected", physics_asset_on_assign, true)
	physics_ui_button(row, "physics.asset.unassign", "Unassign", physics_asset_on_unassign, true)

	physics_ui_header(column, "physics.asset.hdr.ragdoll", "Ragdoll / Physical Animation")
	row = physics_ui_row(column, "physics.asset.ragdoll.mode.row")
	physics_ui_field_label(row, "physics.asset.ragdoll.mode.label", "Mode")
	ui.ragdoll_mode_combo = physics_ui_combo(
		row, "physics.asset.ragdoll.mode.combo",
		[]string{"Ragdoll", "Physical Animation"}, i32(EXT.asset_ragdoll_mode),
	)
	row = physics_ui_row(column, "physics.asset.ragdoll.pose.row")
	physics_ui_field_label(row, "physics.asset.ragdoll.blend.label", "Blend")
	ui.ragdoll_blend_box = physics_ui_text_box(
		row, "physics.asset.ragdoll.blend.box", fmt.tprintf("%.3f", EXT.asset_ragdoll_blend),
	)
	physics_ui_field_label(row, "physics.asset.ragdoll.strength.label", "Strength")
	ui.ragdoll_strength_box = physics_ui_text_box(
		row, "physics.asset.ragdoll.strength.box", fmt.tprintf("%.3f", EXT.asset_ragdoll_strength),
	)
	physics_ui_field_label(row, "physics.asset.ragdoll.damping.label", "Damp")
	ui.ragdoll_damping_box = physics_ui_text_box(
		row, "physics.asset.ragdoll.damping.box", fmt.tprintf("%.3f", EXT.asset_ragdoll_damping),
	)
	row = physics_ui_row(column, "physics.asset.ragdoll.flags.row")
	ui.ragdoll_kinematic_check = physics_ui_check(
		row, "physics.asset.ragdoll.kinematic", "Kinematic Target", EXT.asset_ragdoll_kinematic,
	)
	row = physics_ui_row(column, "physics.asset.ragdoll.actions.row")
	physics_ui_button(row, "physics.asset.ragdoll.start", "Start", physics_asset_on_ragdoll_start, true)
	physics_ui_button(row, "physics.asset.ragdoll.stop", "Stop", physics_asset_on_ragdoll_stop, true)
	physics_ui_button(row, "physics.asset.ragdoll.getup", "Get Up", physics_asset_on_ragdoll_get_up, true)
	physics_ui_button(row, "physics.asset.ragdoll.hit", "Hit Test", physics_asset_on_ragdoll_hit, true)
	row = physics_ui_row(column, "physics.asset.ragdoll.pause.row")
	physics_ui_button(row, "physics.asset.ragdoll.pause", "Pause", physics_asset_on_ragdoll_pause, true)
	physics_ui_button(row, "physics.asset.ragdoll.resume", "Resume", physics_asset_on_ragdoll_resume, true)
	physics_ui_button(row, "physics.asset.ragdoll.apply", "Apply Controls", physics_asset_on_ragdoll_apply, true)
	row = physics_ui_row(column, "physics.asset.ragdoll.clip.row")
	physics_ui_field_label(row, "physics.asset.ragdoll.clip.label", "Clip")
	ui.ragdoll_clip_box = physics_ui_text_box(row, "physics.asset.ragdoll.clip.box", EXT.asset_clip_path)
	physics_ui_field_label(row, "physics.asset.ragdoll.time.label", "Time")
	ui.ragdoll_time_box = physics_ui_text_box(
		row, "physics.asset.ragdoll.time.box", fmt.tprintf("%.3f", EXT.asset_clip_time),
	)
	physics_ui_button(row, "physics.asset.ragdoll.sample", "Sample", physics_asset_on_ragdoll_sample, true)
	ui.ragdoll_info_label = physics_ui_label(column, "physics.asset.ragdoll.info", "No ragdoll preview.")

	ui.status_label = physics_ui_label(column, "physics.asset.status", "No physics asset loaded.")
}

@(private)
physics_asset_sync_body_combo :: proc() {
	ui := &EXT.asset_ui
	if ui.body_combo == 0 do return
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.body_item_count {
		if len(ui.body_items[i]) > 0 do delete(ui.body_items[i], allocator)
		ui.body_items[i] = ""
	}
	ui.body_item_count = 0
	count := min(len(EXT.asset_doc.bodies), PHYSICS_ASSET_MAX_ITEMS)
	for i in 0 ..< count {
		body := EXT.asset_doc.bodies[i]
		bone := body.bone_index == formats.BPHYS_BONE_NONE ? "" : fmt.tprintf(" [%d]", body.bone_index)
		text := fmt.aprintf(
			"%d: %s%s (%s)", i, len(body.name) > 0 ? body.name : "body", bone,
			physics_ui_body_type_name(body.body_type), allocator = allocator,
		)
		ui.body_items[i] = text
		ui.body_item_count += 1
	}
	values: [PHYSICS_ASSET_MAX_ITEMS]CoreUI.UI_Widget_String
	for i in 0 ..< ui.body_item_count {
		text := ui.body_items[i]
		values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	if w := EXT.widgets; w != nil && w.set_combo_items != nil {
		if ui.body_item_count > 0 {
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.body_combo, &values[0], u32(ui.body_item_count))
		} else {
			none_text := PHYSICS_ASSET_NONE_TEXT
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.body_combo, &empty, 1)
		}
	}
	if ui.body_item_count == 0 {
		physics_ui_set_combo_selected(ui.body_combo, 0)
	} else {
		selected := EXT.asset_selected_body
		if selected < 0 || int(selected) >= ui.body_item_count do selected = 0
		physics_ui_set_combo_selected(ui.body_combo, selected)
	}
}

@(private)
physics_asset_sync_shape_combo :: proc() {
	ui := &EXT.asset_ui
	if ui.shape_combo == 0 do return
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.shape_item_count {
		if len(ui.shape_items[i]) > 0 do delete(ui.shape_items[i], allocator)
		ui.shape_items[i] = ""
		ui.shape_global_indices[i] = -1
	}
	ui.shape_item_count = 0

	// The shape list belongs to the selected body. Each combo row stores its
	// global index in the flat document shape array.
	body_index := int(EXT.asset_selected_body)
	if body_index >= 0 && body_index < len(EXT.asset_doc.bodies) {
		body := EXT.asset_doc.bodies[body_index]
		start := int(body.shape_offset)
		count := min(int(body.shape_count), PHYSICS_ASSET_MAX_ITEMS)
		if start >= 0 && start + count <= len(EXT.asset_doc.shapes) {
			for local in 0 ..< count {
				global := start + local
				shape := EXT.asset_doc.shapes[global]
				kind := "Capsule"
				switch shape.type {
				case formats.BPHYS_SHAPE_SPHERE: kind = "Sphere"
				case formats.BPHYS_SHAPE_CAPSULE: kind = "Capsule"
				case formats.BPHYS_SHAPE_BOX: kind = "Box"
				case formats.BPHYS_SHAPE_CONVEX: kind = "Convex"
				}
				hit := (shape.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0 ? " [hitbox]" : ""
				ui.shape_items[ui.shape_item_count] = fmt.aprintf(
					"%d: %s%s", local, kind, hit, allocator = allocator,
				)
				ui.shape_global_indices[ui.shape_item_count] = global
				ui.shape_item_count += 1
			}
		}
	}
	values: [PHYSICS_ASSET_MAX_ITEMS]CoreUI.UI_Widget_String
	for i in 0 ..< ui.shape_item_count {
		text := ui.shape_items[i]
		values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	if w := EXT.widgets; w != nil && w.set_combo_items != nil {
		if ui.shape_item_count > 0 {
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.shape_combo, &values[0], u32(ui.shape_item_count))
		} else {
			none_text := PHYSICS_ASSET_NONE_TEXT
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.shape_combo, &empty, 1)
		}
	}
	if ui.shape_item_count == 0 {
		EXT.asset_selected_shape = -1
		physics_ui_set_combo_selected(ui.shape_combo, 0)
	} else {
		selected := EXT.asset_selected_shape
		if selected < 0 || int(selected) >= ui.shape_item_count do selected = 0
		EXT.asset_selected_shape = selected
		physics_ui_set_combo_selected(ui.shape_combo, selected)
	}
}

@(private)
physics_asset_sync_constraint_combo :: proc() {
	ui := &EXT.asset_ui
	if ui.constraint_combo == 0 do return
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.constraint_item_count {
		if len(ui.constraint_items[i]) > 0 do delete(ui.constraint_items[i], allocator)
		ui.constraint_items[i] = ""
	}
	ui.constraint_item_count = 0
	count := min(len(EXT.asset_doc.constraints), PHYSICS_ASSET_MAX_ITEMS)
	for i in 0 ..< count {
		c := EXT.asset_doc.constraints[i]
		ui.constraint_items[i] = fmt.aprintf("%d: %d -> %d (type %d)", i, c.body_a, c.body_b, c.joint_type, allocator = allocator)
		ui.constraint_item_count += 1
	}
	values: [PHYSICS_ASSET_MAX_ITEMS]CoreUI.UI_Widget_String
	for i in 0 ..< ui.constraint_item_count {
		text := ui.constraint_items[i]
		values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	if w := EXT.widgets; w != nil && w.set_combo_items != nil {
		if ui.constraint_item_count > 0 {
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.constraint_combo, &values[0], u32(ui.constraint_item_count))
		} else {
			none_text := PHYSICS_ASSET_NONE_TEXT
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.constraint_combo, &empty, 1)
		}
	}
	if ui.constraint_item_count == 0 {
		EXT.asset_selected_constraint = -1
		physics_ui_set_combo_selected(ui.constraint_combo, 0)
	} else {
		selected := EXT.asset_selected_constraint
		if selected < 0 || int(selected) >= ui.constraint_item_count do selected = 0
		EXT.asset_selected_constraint = selected
		physics_ui_set_combo_selected(ui.constraint_combo, selected)
	}
}

@(private)
physics_asset_load_fields :: proc() {
	ui := &EXT.asset_ui
	if EXT.asset_selected_body >= 0 && int(EXT.asset_selected_body) < len(EXT.asset_doc.bodies) {
		body := EXT.asset_doc.bodies[EXT.asset_selected_body]
		physics_ui_set_text(
			ui.body_info_label,
			fmt.tprintf(
				"Body %d  bone %d  mass %.2f  shapes %d",
				EXT.asset_selected_body, body.bone_index, body.mass, body.shape_count,
			),
		)
		physics_ui_set_combo_selected(ui.body_type_combo, i32(clamp(body.body_type, u8(0), u8(2))))
		physics_ui_set_text_f32(ui.body_mass_box, body.mass)
		physics_ui_set_text_f32(ui.body_gravity_box, body.gravity_scale)
		physics_ui_set_text_f32(ui.body_linear_box, body.linear_damping)
		physics_ui_set_text_f32(ui.body_angular_box, body.angular_damping)
	} else {
		physics_ui_set_text(ui.body_info_label, "No bodies loaded.")
		physics_ui_set_combo_selected(ui.body_type_combo, 2)
		physics_ui_set_text(ui.body_mass_box, "1")
		physics_ui_set_text(ui.body_gravity_box, "1")
		physics_ui_set_text(ui.body_linear_box, "0.05")
		physics_ui_set_text(ui.body_angular_box, "0.1")
	}
	global_shape := physics_asset_selected_global_shape()
	if global_shape >= 0 {
		shape := EXT.asset_doc.shapes[global_shape]
		physics_ui_set_text(ui.shape_info_label, fmt.tprintf(
			"Shape %d (global %d)  flags 0x%x", EXT.asset_selected_shape, global_shape, shape.flags,
		))
		physics_ui_set_combo_selected(
			ui.shape_type_combo, i32(clamp(shape.type, u8(0), u8(formats.BPHYS_SHAPE_CONVEX))),
		)
		for axis in 0 ..< 3 {
			physics_ui_set_text_f32(ui.shape_pos_boxes[axis], shape.local_position[axis])
			physics_ui_set_text_f32(ui.shape_scale_boxes[axis], shape.local_scale[axis])
			physics_ui_set_text_f32(ui.shape_param_boxes[axis], shape.params[axis])
		}
		for axis in 0 ..< 4 {
			physics_ui_set_text_f32(ui.shape_rot_boxes[axis], shape.local_rotation[axis])
		}
		physics_ui_set_text_f32(ui.shape_friction_box, shape.surface[0])
		physics_ui_set_text_f32(ui.shape_restitution_box, shape.surface[1])
		physics_ui_set_text_f32(ui.shape_rolling_box, shape.surface[2])
		physics_ui_set_text_f32(ui.shape_density_box, shape.surface[3])
		physics_ui_set_checked(
			ui.hitbox_check,
			(shape.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0,
		)
	} else {
		physics_ui_set_text(ui.shape_info_label, "No shape selected.")
		physics_ui_set_combo_selected(ui.shape_type_combo, 1)
		for axis in 0 ..< 3 {
			physics_ui_set_text(ui.shape_pos_boxes[axis], "0")
			physics_ui_set_text(ui.shape_scale_boxes[axis], "1")
			physics_ui_set_text(ui.shape_param_boxes[axis], "0")
		}
		for axis in 0 ..< 4 {
			physics_ui_set_text(ui.shape_rot_boxes[axis], axis == 3 ? "1" : "0")
		}
		physics_ui_set_text(ui.shape_friction_box, "0.6")
		physics_ui_set_text(ui.shape_restitution_box, "0.05")
		physics_ui_set_text(ui.shape_rolling_box, "0")
		physics_ui_set_text(ui.shape_density_box, "1")
		physics_ui_set_checked(ui.hitbox_check, false)
	}
	if EXT.asset_selected_constraint >= 0 &&
	   int(EXT.asset_selected_constraint) < len(EXT.asset_doc.constraints) {
		c := EXT.asset_doc.constraints[EXT.asset_selected_constraint]
		physics_ui_set_combo_selected(ui.joint_type_combo, i32(c.joint_type))
		physics_ui_set_checked(ui.collide_check, c.collide_connected != 0)
		physics_ui_set_checked(ui.limit_check, c.enable_limit != 0)
		physics_ui_set_checked(ui.motor_check, c.enable_motor != 0)
		physics_ui_set_checked(ui.spring_check, c.enable_spring != 0)
		physics_ui_set_text_f32(ui.lower_box, c.lower_limit)
		physics_ui_set_text_f32(ui.upper_box, c.upper_limit)
		physics_ui_set_text_f32(ui.motor_speed_box, c.motor_speed)
		physics_ui_set_text_f32(ui.motor_force_box, c.max_motor_force)
		physics_ui_set_text_f32(ui.spring_hertz_box, c.spring_hertz)
		physics_ui_set_text_f32(ui.spring_damp_box, c.spring_damping_ratio)
		physics_ui_set_text_f32(ui.break_force_box, c.break_force)
		physics_ui_set_text_f32(ui.break_torque_box, c.break_torque)
	}
}

physics_asset_ui_step :: proc() {
	if !EXT.asset_built || EXT.widgets == nil do return
	physics_ui_fit_column(EXT.asset_ui.scroll, EXT.asset_ui.column)
	selected: u32
	has_selected := false
	if ep := EXT.ep; ep != nil && ep.selected_entity != nil {
		has_selected = ep.selected_entity(ep.instance, &selected)
	}
	if has_selected != EXT.has_selected || (has_selected && selected != EXT.selected_entity) {
		EXT.has_selected = has_selected
		EXT.selected_entity = has_selected ? selected : 0
	}
	ui := &EXT.asset_ui
	sig := u64(len(EXT.asset_doc.bodies)) * 1315423911 ~
		u64(len(EXT.asset_doc.shapes)) * 2654435761 ~
		u64(len(EXT.asset_doc.constraints)) * 40503 ~
		u64(EXT.asset_selected_body + 1) << 8 ~
		u64(EXT.asset_selected_shape + 1) << 16 ~
		u64(EXT.asset_selected_constraint + 1) << 24 ~
		EXT.asset_doc.skeleton_hash
	if sig != ui.loaded_signature {
		ui.loaded_signature = sig
		physics_asset_sync_body_combo()
		physics_asset_sync_shape_combo()
		physics_asset_sync_constraint_combo()
		physics_asset_load_fields()
	}
	if ui.body_combo != 0 && ui.body_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.body_combo)
		if sel >= 0 && int(sel) < ui.body_item_count && sel != EXT.asset_selected_body {
			EXT.asset_selected_body = sel
			EXT.asset_selected_shape = -1
			ui.loaded_signature = 0
		}
	}
	if ui.shape_combo != 0 && ui.shape_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.shape_combo)
		if sel >= 0 && int(sel) < ui.shape_item_count && sel != EXT.asset_selected_shape {
			EXT.asset_selected_shape = sel
			ui.loaded_signature = 0
		}
	}
	if ui.constraint_combo != 0 && ui.constraint_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.constraint_combo)
		if sel >= 0 && int(sel) < ui.constraint_item_count && sel != EXT.asset_selected_constraint {
			EXT.asset_selected_constraint = sel
			ui.loaded_signature = 0
		}
	}
	if EXT.asset_ragdoll_active {
		_ = physics_asset_ragdoll_refresh_info()
		info := EXT.asset_ragdoll_info
		physics_ui_set_text(
			ui.ragdoll_info_label,
			fmt.tprintf(
				"%s bodies=%d hitboxes=%d blend=%.2f target=%.2f lod=%d active=%d bone=%d",
				EXT.asset_ragdoll_paused ? "paused" : "running", info.body_count,
				info.hitbox_count, info.blend, info.target_blend,
				info.lod, info.active_bodies, EXT.asset_ragdoll_last_bone,
			),
		)
	} else {
		physics_ui_set_text(ui.ragdoll_info_label, "No ragdoll preview.")
	}
	physics_ui_set_text(ui.status_label, len(EXT.asset_status) > 0 ? EXT.asset_status : "No physics asset loaded.")
}
