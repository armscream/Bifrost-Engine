// BF_Editor_Physics/Panel_Vehicle.odin
//
// Vehicle editor tab: `.bvehicle` load/save, mass/COM/inertia and wheel layout
// fields, curve point editing, test-drive controls and telemetry readout.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:strings"

import Core "../../Core"
import CoreUI "../../Core/UI"
import formats "../../Shared/Asset_Formats"

PHYSICS_VEHICLE_MAX_ITEMS :: 64

Physics_Vehicle_UI :: struct {
	scroll: u64,
	column: u64,

	status_label:     u64,
	telemetry_label:  u64,
	path_box:         u64,
	mass_box:         u64,
	com_boxes:        [3]u64,
	inertia_boxes:    [3]u64,
	weight_front_box: u64,
	weight_rear_box:  u64,

	wheel_combo:     u64,
	wheel_mount:     [3]u64,
	wheel_radius:    u64,
	wheel_mass:      u64,
	wheel_spring:    u64,
	wheel_damp:      u64,
	wheel_steer:     u64,
	wheel_drive_chk: u64,
	wheel_steer_chk: u64,

	curve_combo:     u64,
	curve_kind_combo: u64,
	curve_point_box: u64,
	curve_x_box:     u64,
	curve_y_box:     u64,
	curve_preview:   u64,

	input_throttle_box:  u64,
	input_brake_box:     u64,
	input_steer_box:     u64,
	input_handbrake_box: u64,

	wheel_items:      [PHYSICS_VEHICLE_MAX_ITEMS]string,
	wheel_item_count: int,
	curve_items:      [formats.BVEH_MAX_CURVES]string,
	curve_item_count: int,

	loaded_signature: u64,
}

@(private)
physics_vehicle_ui_free_items :: proc() {
	allocator := physics_editor_allocator()
	ui := &EXT.vehicle_ui
	for i in 0 ..< ui.wheel_item_count {
		if len(ui.wheel_items[i]) > 0 do delete(ui.wheel_items[i], allocator)
		ui.wheel_items[i] = ""
	}
	for i in 0 ..< ui.curve_item_count {
		if len(ui.curve_items[i]) > 0 do delete(ui.curve_items[i], allocator)
		ui.curve_items[i] = ""
	}
	ui.wheel_item_count = 0
	ui.curve_item_count = 0
}

physics_vehicle_deactivate :: proc() {
	physics_vehicle_test_stop()
	physics_vehicle_ui_free_items()
	physics_vehicle_doc_clear(&EXT.vehicle_doc)
	allocator := physics_editor_allocator()
	if len(EXT.vehicle_path) > 0 do delete(EXT.vehicle_path, allocator)
	if len(EXT.vehicle_status) > 0 do delete(EXT.vehicle_status, allocator)
	EXT.vehicle_path = ""
	EXT.vehicle_status = ""
	EXT.vehicle_ui = {}
	EXT.vehicle_built = false
	EXT.vehicle_selected_wheel = -1
	EXT.vehicle_selected_curve = -1
}

@(private)
physics_vehicle_set_status :: proc(text: string) {
	allocator := physics_editor_allocator()
	if len(EXT.vehicle_status) > 0 do delete(EXT.vehicle_status, allocator)
	EXT.vehicle_status = strings.clone(text, allocator)
}

@(private)
physics_vehicle_set_path :: proc() {
	allocator := physics_editor_allocator()
	buf: [260]u8
	text := strings.trim_space(physics_ui_get_text(EXT.vehicle_ui.path_box, buf[:]))
	if len(EXT.vehicle_path) > 0 do delete(EXT.vehicle_path, allocator)
	EXT.vehicle_path = len(text) > 0 ? strings.clone(text, allocator) : ""
}

@(private)
physics_vehicle_ui_shown :: proc() -> bool {
	if !EXT.vehicle_built do return false
	w := EXT.widgets
	if w == nil do return true
	if EXT.vehicle_panel == 0 do return true
	if w.get_shown != nil do return w.get_shown(w.instance, EXT.ui_ctx, EXT.vehicle_panel)
	if w.get_visible != nil do return w.get_visible(w.instance, EXT.ui_ctx, EXT.vehicle_panel)
	return true
}

@(private)
physics_vehicle_curve_kind_name :: proc(kind: u8) -> string {
	switch kind {
	case formats.BVEH_CURVE_TORQUE:        return "Torque"
	case formats.BVEH_CURVE_TIRE_FRICTION: return "Tire Friction"
	case formats.BVEH_CURVE_TIRE_LOAD:     return "Tire Load"
	}
	return "Curve"
}

@(private)
PHYSICS_VEHICLE_CURVE_KIND_ITEMS := [3]string{"Torque", "Tire Friction", "Tire Load"}

@(private)
physics_vehicle_curve_kind_items :: proc() -> []string {
	return PHYSICS_VEHICLE_CURVE_KIND_ITEMS[:]
}

// --- Callbacks -------------------------------------------------------------

@(private)
physics_vehicle_on_load :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_vehicle_set_path()
	if len(EXT.vehicle_path) == 0 {
		physics_vehicle_set_status("Load: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if !physics_vehicle_doc_load_file(&EXT.vehicle_doc, EXT.vehicle_path, allocator) {
		physics_vehicle_set_status("Load failed: invalid .bvehicle")
		return
	}
	physics_vehicle_test_stop()
	EXT.vehicle_selected_wheel = len(EXT.vehicle_doc.asset.wheels) > 0 ? 0 : -1
	EXT.vehicle_selected_curve = len(EXT.vehicle_doc.asset.curves) > 0 ? 0 : -1
	EXT.vehicle_ui.loaded_signature = 0
	physics_vehicle_set_status(fmt.tprintf(
		"Loaded %d wheels, %d curves, %d surfaces",
		len(EXT.vehicle_doc.asset.wheels), len(EXT.vehicle_doc.asset.curves),
		len(EXT.vehicle_doc.asset.surfaces),
	))
}

@(private)
physics_vehicle_on_save :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_vehicle_set_path()
	if len(EXT.vehicle_path) == 0 {
		physics_vehicle_set_status("Save: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if physics_vehicle_doc_save_file(&EXT.vehicle_doc, EXT.vehicle_path, allocator) {
		physics_vehicle_set_status(fmt.tprintf("Saved %s", EXT.vehicle_path))
	} else {
		physics_vehicle_set_status("Save failed")
	}
}

@(private)
physics_vehicle_on_default :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := physics_editor_allocator()
	if physics_vehicle_doc_init(&EXT.vehicle_doc, allocator) {
		physics_vehicle_test_stop()
		EXT.vehicle_selected_wheel = 0
		EXT.vehicle_selected_curve = 0
		EXT.vehicle_ui.loaded_signature = 0
		physics_vehicle_set_status("Generated default vehicle")
	}
}

@(private)
physics_vehicle_on_apply_mass :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.vehicle_ui
	asset := &EXT.vehicle_doc.asset
	asset.header.mass = physics_ui_read_f32(ui.mass_box, asset.header.mass)
	for axis in 0 ..< 3 {
		asset.header.center_of_mass[axis] = physics_ui_read_f32(
			ui.com_boxes[axis], asset.header.center_of_mass[axis],
		)
	}
	asset.header.inertia[0] = physics_ui_read_f32(ui.inertia_boxes[0], asset.header.inertia[0])
	asset.header.inertia[4] = physics_ui_read_f32(ui.inertia_boxes[1], asset.header.inertia[4])
	asset.header.inertia[8] = physics_ui_read_f32(ui.inertia_boxes[2], asset.header.inertia[8])
	asset.header.weight_front = physics_ui_read_f32(ui.weight_front_box, asset.header.weight_front)
	asset.header.weight_rear = physics_ui_read_f32(ui.weight_rear_box, asset.header.weight_rear)
	ui.loaded_signature = 0
	physics_vehicle_set_status("Applied mass/COM/inertia")
}

@(private)
physics_vehicle_on_apply_wheel :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := int(EXT.vehicle_selected_wheel)
	if index < 0 || index >= len(EXT.vehicle_doc.asset.wheels) do return
	wheel := &EXT.vehicle_doc.asset.wheels[index]
	ui := &EXT.vehicle_ui
	for axis in 0 ..< 3 {
		wheel.local_mount[axis] = physics_ui_read_f32(ui.wheel_mount[axis], wheel.local_mount[axis])
	}
	wheel.radius = physics_ui_read_f32(ui.wheel_radius, wheel.radius)
	wheel.unsprung_mass = physics_ui_read_f32(ui.wheel_mass, wheel.unsprung_mass)
	wheel.spring_hertz = physics_ui_read_f32(ui.wheel_spring, wheel.spring_hertz)
	wheel.damping_ratio = physics_ui_read_f32(ui.wheel_damp, wheel.damping_ratio)
	wheel.steer_limit = physics_ui_read_f32(ui.wheel_steer, wheel.steer_limit)
	if physics_ui_get_checked(ui.wheel_drive_chk, (wheel.flags & formats.BVEH_WHEEL_FLAG_DRIVE) != 0) {
		wheel.flags |= formats.BVEH_WHEEL_FLAG_DRIVE
	} else {
		wheel.flags &= ~formats.BVEH_WHEEL_FLAG_DRIVE
	}
	if physics_ui_get_checked(ui.wheel_steer_chk, (wheel.flags & formats.BVEH_WHEEL_FLAG_STEER) != 0) {
		wheel.flags |= formats.BVEH_WHEEL_FLAG_STEER
	} else {
		wheel.flags &= ~formats.BVEH_WHEEL_FLAG_STEER
	}
	ui.loaded_signature = 0
	physics_vehicle_set_status("Applied wheel")
}

@(private)
physics_vehicle_on_apply_curve_point :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.vehicle_ui
	curve_index := physics_ui_get_combo_selected(ui.curve_combo)
	if curve_index < 0 do curve_index = EXT.vehicle_selected_curve
	if curve_index < 0 do return
	points := physics_vehicle_doc_curve_points(&EXT.vehicle_doc, int(curve_index))
	if len(points) == 0 do return
	point_index := int(physics_ui_read_u32(ui.curve_point_box, 0))
	if point_index < 0 || point_index >= len(points) {
		physics_vehicle_set_status(fmt.tprintf("Point index %d out of range (0..%d)", point_index, len(points) - 1))
		return
	}
	old := points[point_index]
	x := physics_ui_read_f32(ui.curve_x_box, old.x)
	y := physics_ui_read_f32(ui.curve_y_box, old.y)
	if physics_vehicle_doc_set_curve_point(&EXT.vehicle_doc, int(curve_index), point_index, x, y) {
		ui.loaded_signature = 0
		physics_vehicle_set_status("Edited curve point")
	}
}

@(private)
physics_vehicle_on_add_curve_point :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.vehicle_ui
	curve_index := physics_ui_get_combo_selected(ui.curve_combo)
	if curve_index < 0 do curve_index = EXT.vehicle_selected_curve
	if curve_index < 0 do return
	x := physics_ui_read_f32(ui.curve_x_box, 0)
	y := physics_ui_read_f32(ui.curve_y_box, 0)
	if physics_vehicle_doc_add_curve_point(&EXT.vehicle_doc, int(curve_index), x, y) {
		ui.loaded_signature = 0
		physics_vehicle_set_status("Added curve point")
	} else {
		physics_vehicle_set_status("Add curve point failed")
	}
}

@(private)
physics_vehicle_on_add_curve :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.vehicle_ui
	kind_sel := physics_ui_get_combo_selected(ui.curve_kind_combo)
	if kind_sel < 0 || kind_sel > i32(formats.BVEH_CURVE_TIRE_LOAD) do kind_sel = 0
	index := physics_vehicle_doc_add_curve(&EXT.vehicle_doc, u8(kind_sel))
	if index >= 0 {
		EXT.vehicle_selected_curve = i32(index)
		ui.loaded_signature = 0
		physics_vehicle_set_status("Added curve")
	} else {
		physics_vehicle_set_status("Add curve failed (limit reached)")
	}
}

@(private)
physics_vehicle_on_test_pause :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.vehicle_test_active do return
	EXT.vehicle_test_paused = true
	physics_vehicle_set_status("Test drive paused")
}

@(private)
physics_vehicle_on_test_resume :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.vehicle_test_active do return
	EXT.vehicle_test_paused = false
	physics_vehicle_set_status("Test drive running")
}

@(private)
physics_vehicle_on_test_start :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_vehicle_set_path()
	if len(EXT.vehicle_path) == 0 {
		physics_vehicle_set_status("Test: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if !physics_vehicle_doc_save_file(&EXT.vehicle_doc, EXT.vehicle_path, allocator) {
		physics_vehicle_set_status("Test failed: save the asset first")
		return
	}
	if physics_vehicle_test_start(&EXT.vehicle_doc, EXT.vehicle_path, allocator) {
		physics_vehicle_set_status("Test drive running")
	} else {
		physics_vehicle_set_status("Test drive failed")
	}
}

@(private)
physics_vehicle_on_test_stop :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_vehicle_test_stop()
	physics_vehicle_set_status("Test drive stopped")
}

@(private)
physics_vehicle_on_test_reset :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	physics_vehicle_on_test_start(nil, 0)
}

@(private)
physics_vehicle_on_apply_input :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.vehicle_ui
	input := Core.Physics_Vehicle_Input {
		throttle  = physics_ui_read_f32(ui.input_throttle_box, EXT.vehicle_test_input.throttle),
		brake     = physics_ui_read_f32(ui.input_brake_box, EXT.vehicle_test_input.brake),
		steering  = physics_ui_read_f32(ui.input_steer_box, EXT.vehicle_test_input.steering),
		handbrake = physics_ui_read_f32(ui.input_handbrake_box, EXT.vehicle_test_input.handbrake),
	}
	physics_vehicle_test_apply_input(input)
	physics_vehicle_set_status("Applied drive input")
}

// --- Panel build/step ------------------------------------------------------

physics_vehicle_ui_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	physics_vehicle_ui_free_items()
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	EXT.vehicle_panel = panel
	EXT.vehicle_ui = {}
	EXT.vehicle_built = false
	if widgets == nil do return
	w := widgets

	scroll_name := "physics.vehicle.scroll"
	scroll_style := PHYSICS_SCROLL_STYLE
	scroll := w.make_scroll(
		w.instance, ui_ctx, panel, raw_data(scroll_name), u32(len(scroll_name)),
		{8, 8, -8, -8}, &scroll_style,
	)
	if scroll == 0 do scroll = panel
	column_name := "physics.vehicle.column"
	column_style := PHYSICS_COLUMN_STYLE
	column := w.make_vbox(
		w.instance, ui_ctx, scroll, raw_data(column_name), u32(len(column_name)),
		&column_style,
	)
	if column == 0 do column = scroll
	ui := &EXT.vehicle_ui
	ui.scroll = scroll
	ui.column = column
	EXT.vehicle_built = true

	physics_ui_header(column, "physics.vehicle.hdr", "Vehicle (.bvehicle)")
	row := physics_ui_row(column, "physics.vehicle.path.row")
	physics_ui_field_label(row, "physics.vehicle.path.label", "Asset")
	ui.path_box = physics_ui_text_box(row, "physics.vehicle.path.box", EXT.vehicle_path)
	row = physics_ui_row(column, "physics.vehicle.actions")
	physics_ui_button(row, "physics.vehicle.load", "Load", physics_vehicle_on_load, true)
	physics_ui_button(row, "physics.vehicle.save", "Save", physics_vehicle_on_save, true)
	physics_ui_button(row, "physics.vehicle.default", "Default", physics_vehicle_on_default, true)

	physics_ui_header(column, "physics.vehicle.hdr.mass", "Mass / COM / Inertia")
	row = physics_ui_row(column, "physics.vehicle.mass.row")
	physics_ui_field_label(row, "physics.vehicle.mass.label", "Mass")
	ui.mass_box = physics_ui_text_box(row, "physics.vehicle.mass.box", "1200")
	row = physics_ui_row(column, "physics.vehicle.com.row")
	physics_ui_field_label(row, "physics.vehicle.com.label", "COM")
	for axis in 0 ..< 3 {
		ui.com_boxes[axis] = physics_ui_text_box(row, fmt.tprintf("physics.vehicle.com%d", axis), "0")
	}
	row = physics_ui_row(column, "physics.vehicle.inertia.row")
	physics_ui_field_label(row, "physics.vehicle.inertia.label", "I diag")
	for axis in 0 ..< 3 {
		ui.inertia_boxes[axis] = physics_ui_text_box(row, fmt.tprintf("physics.vehicle.in%02d", axis), "0")
	}
	row = physics_ui_row(column, "physics.vehicle.weight.row")
	physics_ui_field_label(row, "physics.vehicle.wf.label", "W front")
	ui.weight_front_box = physics_ui_text_box(row, "physics.vehicle.wf.box", "0.5")
	physics_ui_field_label(row, "physics.vehicle.wr.label", "W rear")
	ui.weight_rear_box = physics_ui_text_box(row, "physics.vehicle.wr.box", "0.5")
	physics_ui_button(column, "physics.vehicle.apply_mass", "Apply Mass", physics_vehicle_on_apply_mass, true)

	physics_ui_header(column, "physics.vehicle.hdr.wheels", "Wheel Layout")
	ui.wheel_combo = physics_ui_combo(column, "physics.vehicle.wheel.combo", []string{"None"}, 0)
	row = physics_ui_row(column, "physics.vehicle.wheel.mount")
	physics_ui_field_label(row, "physics.vehicle.wheel.mount.label", "Mount")
	for axis in 0 ..< 3 {
		ui.wheel_mount[axis] = physics_ui_text_box(row, fmt.tprintf("physics.vehicle.wm%d", axis), "0")
	}
	row = physics_ui_row(column, "physics.vehicle.wheel.dims")
	physics_ui_field_label(row, "physics.vehicle.wheel.rad.label", "Radius")
	ui.wheel_radius = physics_ui_text_box(row, "physics.vehicle.wheel.rad.box", "0.35")
	physics_ui_field_label(row, "physics.vehicle.wheel.mass.label", "Mass")
	ui.wheel_mass = physics_ui_text_box(row, "physics.vehicle.wheel.mass.box", "30")
	row = physics_ui_row(column, "physics.vehicle.wheel.spring")
	physics_ui_field_label(row, "physics.vehicle.wheel.hz.label", "Spring")
	ui.wheel_spring = physics_ui_text_box(row, "physics.vehicle.wheel.hz.box", "7")
	physics_ui_field_label(row, "physics.vehicle.wheel.damp.label", "Damp")
	ui.wheel_damp = physics_ui_text_box(row, "physics.vehicle.wheel.damp.box", "0.55")
	row = physics_ui_row(column, "physics.vehicle.wheel.steer")
	physics_ui_field_label(row, "physics.vehicle.wheel.steer.label", "Steer")
	ui.wheel_steer = physics_ui_text_box(row, "physics.vehicle.wheel.steer.box", "0.5")
	row = physics_ui_row(column, "physics.vehicle.wheel.flags")
	ui.wheel_drive_chk = physics_ui_check(row, "physics.vehicle.wheel.drive", "Drive", false)
	ui.wheel_steer_chk = physics_ui_check(row, "physics.vehicle.wheel.swerve", "Steer", false)
	physics_ui_button(column, "physics.vehicle.wheel.apply", "Apply Wheel", physics_vehicle_on_apply_wheel, true)

	physics_ui_header(column, "physics.vehicle.hdr.curves", "Curves")
	ui.curve_combo = physics_ui_combo(column, "physics.vehicle.curve.combo", []string{"None"}, 0)
	row = physics_ui_row(column, "physics.vehicle.curve.kind.row")
	physics_ui_field_label(row, "physics.vehicle.curve.kind.label", "New Curve")
	ui.curve_kind_combo = physics_ui_combo(
		row, "physics.vehicle.curve.kind.combo", physics_vehicle_curve_kind_items(), 0,
	)
	physics_ui_button(row, "physics.vehicle.curve.new", "Add Curve", physics_vehicle_on_add_curve, true)
	row = physics_ui_row(column, "physics.vehicle.curve.point")
	physics_ui_field_label(row, "physics.vehicle.curve.idx.label", "Point")
	ui.curve_point_box = physics_ui_text_box(row, "physics.vehicle.curve.idx.box", "0")
	physics_ui_field_label(row, "physics.vehicle.curve.x.label", "X")
	ui.curve_x_box = physics_ui_text_box(row, "physics.vehicle.curve.x.box", "0")
	physics_ui_field_label(row, "physics.vehicle.curve.y.label", "Y")
	ui.curve_y_box = physics_ui_text_box(row, "physics.vehicle.curve.y.box", "0")
	row = physics_ui_row(column, "physics.vehicle.curve.actions")
	physics_ui_button(row, "physics.vehicle.curve.apply", "Apply Point", physics_vehicle_on_apply_curve_point, true)
	physics_ui_button(row, "physics.vehicle.curve.add", "Add Point", physics_vehicle_on_add_curve_point, true)
	ui.curve_preview = physics_ui_label(column, "physics.vehicle.curve.preview", "No curve selected.")

	physics_ui_header(column, "physics.vehicle.hdr.test", "Test Drive")
	row = physics_ui_row(column, "physics.vehicle.input1")
	physics_ui_field_label(row, "physics.vehicle.throttle.label", "Throttle")
	ui.input_throttle_box = physics_ui_text_box(row, "physics.vehicle.throttle.box", "0")
	physics_ui_field_label(row, "physics.vehicle.brake.label", "Brake")
	ui.input_brake_box = physics_ui_text_box(row, "physics.vehicle.brake.box", "0")
	row = physics_ui_row(column, "physics.vehicle.input2")
	physics_ui_field_label(row, "physics.vehicle.steering.label", "Steer")
	ui.input_steer_box = physics_ui_text_box(row, "physics.vehicle.steering.box", "0")
	physics_ui_field_label(row, "physics.vehicle.handbrake.label", "Hand")
	ui.input_handbrake_box = physics_ui_text_box(row, "physics.vehicle.handbrake.box", "0")
	row = physics_ui_row(column, "physics.vehicle.test.actions")
	physics_ui_button(row, "physics.vehicle.test.start", "Test Drive", physics_vehicle_on_test_start, true)
	physics_ui_button(row, "physics.vehicle.test.stop", "Stop", physics_vehicle_on_test_stop, true)
	physics_ui_button(row, "physics.vehicle.test.reset", "Reset", physics_vehicle_on_test_reset, true)
	row = physics_ui_row(column, "physics.vehicle.test.pause.row")
	physics_ui_button(row, "physics.vehicle.test.pause", "Pause", physics_vehicle_on_test_pause, true)
	physics_ui_button(row, "physics.vehicle.test.resume", "Resume", physics_vehicle_on_test_resume, true)
	row = physics_ui_row(column, "physics.vehicle.test.apply")
	physics_ui_button(row, "physics.vehicle.input.apply", "Apply Input", physics_vehicle_on_apply_input, true)
	ui.telemetry_label = physics_ui_label(column, "physics.vehicle.telemetry", "No vehicle telemetry.")
	ui.status_label = physics_ui_label(column, "physics.vehicle.status", "No vehicle asset loaded.")
}

@(private)
physics_vehicle_sync_combos :: proc() {
	ui := &EXT.vehicle_ui
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.wheel_item_count {
		if len(ui.wheel_items[i]) > 0 do delete(ui.wheel_items[i], allocator)
		ui.wheel_items[i] = ""
	}
	ui.wheel_item_count = 0
	wheels := EXT.vehicle_doc.asset.wheels
	count := min(len(wheels), PHYSICS_VEHICLE_MAX_ITEMS)
	for i in 0 ..< count {
		name := len(wheels[i].name) > 0 ? wheels[i].name : "wheel"
		ui.wheel_items[i] = fmt.aprintf("%d: %s", i, name, allocator = allocator)
		ui.wheel_item_count += 1
	}
	if ui.wheel_combo != 0 && EXT.widgets != nil && EXT.widgets.set_combo_items != nil {
		values: [PHYSICS_VEHICLE_MAX_ITEMS]CoreUI.UI_Widget_String
		if ui.wheel_item_count > 0 {
			for i in 0 ..< ui.wheel_item_count {
				text := ui.wheel_items[i]
				values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
			}
			_ = EXT.widgets.set_combo_items(
				EXT.widgets.instance, EXT.ui_ctx, ui.wheel_combo,
				&values[0], u32(ui.wheel_item_count),
			)
		} else {
			none_text := "None"
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = EXT.widgets.set_combo_items(EXT.widgets.instance, EXT.ui_ctx, ui.wheel_combo, &empty, 1)
		}
	}
	selected := EXT.vehicle_selected_wheel
	if selected < 0 || int(selected) >= ui.wheel_item_count {
		selected = ui.wheel_item_count > 0 ? 0 : -1
	}
	EXT.vehicle_selected_wheel = selected
	physics_ui_set_combo_selected(ui.wheel_combo, selected < 0 ? 0 : selected)

	for i in 0 ..< ui.curve_item_count {
		if len(ui.curve_items[i]) > 0 do delete(ui.curve_items[i], allocator)
		ui.curve_items[i] = ""
	}
	ui.curve_item_count = 0
	curves := EXT.vehicle_doc.asset.curves
	curve_count := min(len(curves), formats.BVEH_MAX_CURVES)
	for i in 0 ..< curve_count {
		ui.curve_items[i] = fmt.aprintf(
			"%d: %s", i, physics_vehicle_curve_kind_name(curves[i].kind), allocator = allocator,
		)
		ui.curve_item_count += 1
	}
	if ui.curve_combo != 0 && EXT.widgets != nil && EXT.widgets.set_combo_items != nil {
		values: [formats.BVEH_MAX_CURVES]CoreUI.UI_Widget_String
		if ui.curve_item_count > 0 {
			for i in 0 ..< ui.curve_item_count {
				text := ui.curve_items[i]
				values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
			}
			_ = EXT.widgets.set_combo_items(
				EXT.widgets.instance, EXT.ui_ctx, ui.curve_combo,
				&values[0], u32(ui.curve_item_count),
			)
		} else {
			none_text := "None"
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = EXT.widgets.set_combo_items(EXT.widgets.instance, EXT.ui_ctx, ui.curve_combo, &empty, 1)
		}
	}
	selected_curve := EXT.vehicle_selected_curve
	if selected_curve < 0 || int(selected_curve) >= ui.curve_item_count {
		selected_curve = ui.curve_item_count > 0 ? 0 : -1
	}
	EXT.vehicle_selected_curve = selected_curve
	physics_ui_set_combo_selected(ui.curve_combo, selected_curve < 0 ? 0 : selected_curve)
}

@(private)
physics_vehicle_load_fields :: proc() {
	ui := &EXT.vehicle_ui
	asset := &EXT.vehicle_doc.asset
	physics_ui_set_text_f32(ui.mass_box, asset.header.mass)
	for axis in 0 ..< 3 {
		physics_ui_set_text_f32(ui.com_boxes[axis], asset.header.center_of_mass[axis])
	}
	physics_ui_set_text_f32(ui.inertia_boxes[0], asset.header.inertia[0])
	physics_ui_set_text_f32(ui.inertia_boxes[1], asset.header.inertia[4])
	physics_ui_set_text_f32(ui.inertia_boxes[2], asset.header.inertia[8])
	physics_ui_set_text_f32(ui.weight_front_box, asset.header.weight_front)
	physics_ui_set_text_f32(ui.weight_rear_box, asset.header.weight_rear)

	if EXT.vehicle_selected_wheel >= 0 && int(EXT.vehicle_selected_wheel) < len(asset.wheels) {
		wheel := asset.wheels[EXT.vehicle_selected_wheel]
		for axis in 0 ..< 3 {
			physics_ui_set_text_f32(ui.wheel_mount[axis], wheel.local_mount[axis])
		}
		physics_ui_set_text_f32(ui.wheel_radius, wheel.radius)
		physics_ui_set_text_f32(ui.wheel_mass, wheel.unsprung_mass)
		physics_ui_set_text_f32(ui.wheel_spring, wheel.spring_hertz)
		physics_ui_set_text_f32(ui.wheel_damp, wheel.damping_ratio)
		physics_ui_set_text_f32(ui.wheel_steer, wheel.steer_limit)
		physics_ui_set_checked(ui.wheel_drive_chk, (wheel.flags & formats.BVEH_WHEEL_FLAG_DRIVE) != 0)
		physics_ui_set_checked(ui.wheel_steer_chk, (wheel.flags & formats.BVEH_WHEEL_FLAG_STEER) != 0)
	}
	if EXT.vehicle_selected_curve >= 0 && int(EXT.vehicle_selected_curve) < len(asset.curves) {
		points := physics_vehicle_doc_curve_points(&EXT.vehicle_doc, int(EXT.vehicle_selected_curve))
		if len(points) > 0 {
			physics_ui_set_text_f32(ui.curve_x_box, points[0].x)
			physics_ui_set_text_f32(ui.curve_y_box, points[0].y)
			mid := points[len(points) / 2]
			physics_ui_set_text(ui.curve_preview, fmt.tprintf(
				"%d points  p0(%.1f, %.2f)  mid(%.1f, %.2f)",
				len(points), points[0].x, points[0].y, mid.x, mid.y,
			))
		} else {
			physics_ui_set_text(ui.curve_preview, "Curve has no points.")
		}
	} else {
		physics_ui_set_text(ui.curve_preview, "No curve selected.")
	}
}

physics_vehicle_ui_step :: proc() {
	if !EXT.vehicle_built || EXT.widgets == nil do return
	ui := &EXT.vehicle_ui
	physics_ui_fit_column(ui.scroll, ui.column)
	sig := u64(len(EXT.vehicle_doc.asset.wheels)) * 2654435761 ~
		u64(len(EXT.vehicle_doc.asset.curves)) * 40503 ~
		u64(EXT.vehicle_selected_wheel + 1) << 8 ~
		u64(EXT.vehicle_selected_curve + 1) << 16 ~
		u64(EXT.vehicle_doc.asset.curves != nil ? 1 : 0)
	if sig != ui.loaded_signature {
		ui.loaded_signature = sig
		physics_vehicle_sync_combos()
		physics_vehicle_load_fields()
	}
	if ui.wheel_combo != 0 && ui.wheel_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.wheel_combo)
		if sel >= 0 && int(sel) < ui.wheel_item_count && sel != EXT.vehicle_selected_wheel {
			EXT.vehicle_selected_wheel = sel
			ui.loaded_signature = 0
		}
	}
	if ui.curve_combo != 0 && ui.curve_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.curve_combo)
		if sel >= 0 && int(sel) < ui.curve_item_count && sel != EXT.vehicle_selected_curve {
			EXT.vehicle_selected_curve = sel
			ui.loaded_signature = 0
			if ui.curve_point_box != 0 do physics_ui_set_text(ui.curve_point_box, "0")
		}
	}
	if EXT.vehicle_test_active && physics_vehicle_test_poll() {
		tel := &EXT.vehicle_telemetry
		text := fmt.tprintf(
			"speed %.2f  rpm %.0f  gear %d  wheels %d  lod %d",
			tel.speed, tel.rpm, tel.gear, tel.wheel_count, tel.lod,
		)
		if tel.wheel_count > 0 {
			w := tel.wheels[0]
			text = fmt.tprintf(
				"%s | w0 %s load %.0fN mat %d sink %.3f",
				text, w.contact ? "CT" : "AIR", w.load, w.surface_material, w.sinkage,
			)
		}
		physics_ui_set_text(ui.telemetry_label, text)
	} else {
		physics_ui_set_text(ui.telemetry_label, "No vehicle telemetry.")
	}
	physics_ui_set_text(
		ui.status_label,
		len(EXT.vehicle_status) > 0 ? EXT.vehicle_status : "No vehicle asset loaded.",
	)
}
