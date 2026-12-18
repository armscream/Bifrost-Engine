// BF_Editor_Physics/Panel_Flight.odin
//
// Flight editor tab: `.bflight` presets/classes, source list, shared curves,
// test-flight controls, environment presets and telemetry readout.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:strings"

import Core "../../Core"
import CoreUI "../../Core/UI"
import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"

PHYSICS_FLIGHT_MAX_SOURCE_ITEMS :: 32

Physics_Flight_UI :: struct {
	scroll: u64,
	column: u64,

	status_label:    u64,
	telemetry_label: u64,
	path_box:        u64,
	class_combo:     u64,
	source_combo:    u64,
	source_type_combo: u64,
	source_pos_boxes: [3]u64,
	source_thrust_box: u64,
	source_area_box:   u64,
	source_channel_combo: u64,
	source_drive_chk:  u64, // placeholder-free toggle for disabled flag
	source_disabled_chk: u64,

	curve_combo:     u64,
	curve_kind_combo: u64,
	curve_point_box: u64,
	curve_x_box:     u64,
	curve_y_box:     u64,
	curve_preview:   u64,

	input_pitch_box:   u64,
	input_roll_box:    u64,
	input_yaw_box:     u64,
	input_throttle_box: u64,
	env_combo:         u64,

	source_items:      [PHYSICS_FLIGHT_MAX_SOURCE_ITEMS]string,
	source_item_count: int,
	curve_items:       [formats.BFLT_MAX_CURVES]string,
	curve_item_count:  int,

	loaded_signature: u64,
}

@(private)
physics_flight_ui_free_items :: proc() {
	allocator := physics_editor_allocator()
	ui := &EXT.flight_ui
	for i in 0 ..< ui.source_item_count {
		if len(ui.source_items[i]) > 0 do delete(ui.source_items[i], allocator)
		ui.source_items[i] = ""
	}
	for i in 0 ..< ui.curve_item_count {
		if len(ui.curve_items[i]) > 0 do delete(ui.curve_items[i], allocator)
		ui.curve_items[i] = ""
	}
	ui.source_item_count = 0
	ui.curve_item_count = 0
}

physics_flight_deactivate :: proc() {
	physics_flight_test_stop()
	physics_flight_ui_free_items()
	physics_flight_doc_clear(&EXT.flight_doc)
	allocator := physics_editor_allocator()
	if len(EXT.flight_path) > 0 do delete(EXT.flight_path, allocator)
	if len(EXT.flight_status) > 0 do delete(EXT.flight_status, allocator)
	EXT.flight_path = ""
	EXT.flight_status = ""
	EXT.flight_ui = {}
	EXT.flight_built = false
	EXT.flight_selected_source = -1
	EXT.flight_selected_curve = -1
}

@(private)
physics_flight_set_status :: proc(text: string) {
	allocator := physics_editor_allocator()
	if len(EXT.flight_status) > 0 do delete(EXT.flight_status, allocator)
	EXT.flight_status = strings.clone(text, allocator)
}

@(private)
physics_flight_set_path :: proc() {
	allocator := physics_editor_allocator()
	buf: [260]u8
	text := strings.trim_space(physics_ui_get_text(EXT.flight_ui.path_box, buf[:]))
	if len(EXT.flight_path) > 0 do delete(EXT.flight_path, allocator)
	EXT.flight_path = len(text) > 0 ? strings.clone(text, allocator) : ""
}

@(private)
physics_flight_ui_shown :: proc() -> bool {
	if !EXT.flight_built do return false
	w := EXT.widgets
	if w == nil do return true
	if EXT.flight_panel == 0 do return true
	if w.get_shown != nil do return w.get_shown(w.instance, EXT.ui_ctx, EXT.flight_panel)
	if w.get_visible != nil do return w.get_visible(w.instance, EXT.ui_ctx, EXT.flight_panel)
	return true
}

@(private)
PHYSICS_FLIGHT_SOURCE_TYPE_ITEMS := [8]string{
	"Aero Surface", "Rotor", "Lift Fan", "Thruster",
	"RCS Nozzle", "Reaction Wheel", "Parachute", "Ground Effect",
}

@(private)
PHYSICS_FLIGHT_CHANNEL_ITEMS := [8]string{
	"None", "Throttle", "Pitch", "Roll", "Yaw", "Collective", "Cyclic X", "Cyclic Y",
}

@(private)
physics_flight_source_type_items :: proc() -> []string {
	return PHYSICS_FLIGHT_SOURCE_TYPE_ITEMS[:]
}

@(private)
physics_flight_channel_items :: proc() -> []string {
	return PHYSICS_FLIGHT_CHANNEL_ITEMS[:]
}

@(private)
physics_flight_curve_kind_name :: proc(kind: u8) -> string {
	switch kind {
	case formats.BFLT_CURVE_LIFT:       return "Lift"
	case formats.BFLT_CURVE_DRAG:       return "Drag"
	case formats.BFLT_CURVE_THRUST:     return "Thrust"
	case formats.BFLT_CURVE_ROTOR:      return "Rotor"
	case formats.BFLT_CURVE_TORQUE:     return "Torque"
	case formats.BFLT_CURVE_PITCH:      return "Pitch"
	case formats.BFLT_CURVE_DEPLOYMENT: return "Deployment"
	}
	return "Curve"
}

@(private)
physics_flight_preset_class_from_combo :: proc(widget: u64) -> formats.Flight_Class {
	sel := int(physics_ui_get_combo_selected(widget))
	if sel < 0 || sel > int(formats.Flight_Class.Hybrid) do sel = 0
	return formats.Flight_Class(sel)
}

@(private)
PHYSICS_FLIGHT_CURVE_KIND_ITEMS := [7]string{
	"Lift", "Drag", "Thrust", "Rotor", "Torque", "Pitch", "Deployment",
}

@(private)
physics_flight_curve_kind_items :: proc() -> []string {
	return PHYSICS_FLIGHT_CURVE_KIND_ITEMS[:]
}

// --- Callbacks -------------------------------------------------------------

@(private)
physics_flight_on_load :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_flight_set_path()
	if len(EXT.flight_path) == 0 {
		physics_flight_set_status("Load: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if !physics_flight_doc_load_file(&EXT.flight_doc, EXT.flight_path, allocator) {
		physics_flight_set_status("Load failed: invalid .bflight")
		return
	}
	physics_flight_test_stop()
	EXT.flight_selected_source = len(EXT.flight_doc.asset.sources) > 0 ? 0 : -1
	EXT.flight_selected_curve = len(EXT.flight_doc.asset.curves) > 0 ? 0 : -1
	EXT.flight_ui.loaded_signature = 0
	physics_flight_set_status(fmt.tprintf(
		"Loaded %v, %d sources, %d curves",
		formats.Flight_Class(EXT.flight_doc.asset.flight_class), len(EXT.flight_doc.asset.sources),
		len(EXT.flight_doc.asset.curves),
	))
}

@(private)
physics_flight_on_save :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_flight_set_path()
	if len(EXT.flight_path) == 0 {
		physics_flight_set_status("Save: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if physics_flight_doc_save_file(&EXT.flight_doc, EXT.flight_path, allocator) {
		physics_flight_set_status(fmt.tprintf("Saved %s", EXT.flight_path))
	} else {
		physics_flight_set_status("Save failed")
	}
}

@(private)
physics_flight_on_preset :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	class := physics_flight_preset_class_from_combo(EXT.flight_ui.class_combo)
	allocator := physics_editor_allocator()
	if physics_flight_doc_generate_preset(&EXT.flight_doc, class, allocator) {
		physics_flight_test_stop()
		EXT.flight_selected_source = 0
		EXT.flight_selected_curve = 0
		EXT.flight_ui.loaded_signature = 0
		physics_flight_set_status(fmt.tprintf("Generated %v preset", class))
	}
}

@(private)
physics_flight_on_add_source :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := physics_editor_allocator()
	sel := int(physics_ui_get_combo_selected(EXT.flight_ui.source_type_combo))
	if sel < 0 || sel > int(formats.Flight_Source_Type.Ground_Effect) do sel = 0
	index := physics_flight_doc_add_source(
		&EXT.flight_doc, formats.Flight_Source_Type(sel), allocator,
	)
	if index >= 0 {
		EXT.flight_selected_source = i32(index)
		EXT.flight_ui.loaded_signature = 0
		physics_flight_set_status("Added force source")
	}
}

@(private)
physics_flight_on_remove_source :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := int(EXT.flight_selected_source)
	if physics_flight_doc_remove_source(&EXT.flight_doc, index) {
		EXT.flight_selected_source = len(EXT.flight_doc.asset.sources) > 0 ? 0 : -1
		EXT.flight_ui.loaded_signature = 0
		physics_flight_set_status("Removed force source")
	}
}

@(private)
physics_flight_on_apply_source :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := int(EXT.flight_selected_source)
	if index < 0 || index >= len(EXT.flight_doc.asset.sources) do return
	source := &EXT.flight_doc.asset.sources[index]
	ui := &EXT.flight_ui
	type_sel := physics_ui_get_combo_selected(ui.source_type_combo)
	if type_sel >= 0 && type_sel <= i32(formats.Flight_Source_Type.Ground_Effect) {
		source.type = u8(type_sel)
	}
	for axis in 0 ..< 3 {
		source.local_position[axis] = physics_ui_read_f32(
			ui.source_pos_boxes[axis], source.local_position[axis],
		)
	}
	source.max_thrust = physics_ui_read_f32(ui.source_thrust_box, source.max_thrust)
	source.area = physics_ui_read_f32(ui.source_area_box, source.area)
	channel_sel := physics_ui_get_combo_selected(ui.source_channel_combo)
	if channel_sel >= 0 && channel_sel <= i32(formats.BFLT_CONTROL_CYCLIC_Y) {
		source.control_channel = u8(channel_sel)
	}
	if physics_ui_get_checked(ui.source_disabled_chk, (source.flags & formats.BFLT_SOURCE_FLAG_DISABLED) != 0) {
		source.flags |= formats.BFLT_SOURCE_FLAG_DISABLED
	} else {
		source.flags &= ~formats.BFLT_SOURCE_FLAG_DISABLED
	}
	ui.loaded_signature = 0
	physics_flight_set_status("Applied force source")
}

@(private)
physics_flight_on_apply_curve_point :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.flight_ui
	curve_index := physics_ui_get_combo_selected(ui.curve_combo)
	if curve_index < 0 do curve_index = EXT.flight_selected_curve
	if curve_index < 0 do return
	points := physics_flight_doc_curve_points(&EXT.flight_doc, int(curve_index))
	if len(points) == 0 do return
	point_index := int(physics_ui_read_u32(ui.curve_point_box, 0))
	if point_index < 0 || point_index >= len(points) {
		physics_flight_set_status(fmt.tprintf("Point index %d out of range (0..%d)", point_index, len(points) - 1))
		return
	}
	old := points[point_index]
	x := physics_ui_read_f32(ui.curve_x_box, old.x)
	y := physics_ui_read_f32(ui.curve_y_box, old.y)
	if physics_flight_doc_set_curve_point(&EXT.flight_doc, int(curve_index), point_index, x, y) {
		ui.loaded_signature = 0
		physics_flight_set_status("Edited curve point")
	}
}

@(private)
physics_flight_on_add_curve_point :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.flight_ui
	curve_index := physics_ui_get_combo_selected(ui.curve_combo)
	if curve_index < 0 do curve_index = EXT.flight_selected_curve
	if curve_index < 0 do return
	x := physics_ui_read_f32(ui.curve_x_box, 0)
	y := physics_ui_read_f32(ui.curve_y_box, 0)
	if physics_flight_doc_add_curve_point(&EXT.flight_doc, int(curve_index), x, y) {
		ui.loaded_signature = 0
		physics_flight_set_status("Added curve point")
	} else {
		physics_flight_set_status("Add curve point failed")
	}
}

@(private)
physics_flight_on_add_curve :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.flight_ui
	kind_sel := physics_ui_get_combo_selected(ui.curve_kind_combo)
	if kind_sel < 0 || kind_sel > i32(formats.BFLT_CURVE_DEPLOYMENT) do kind_sel = 0
	index := physics_flight_doc_add_curve(&EXT.flight_doc, u8(kind_sel))
	if index >= 0 {
		EXT.flight_selected_curve = i32(index)
		ui.loaded_signature = 0
		physics_flight_set_status("Added curve")
	} else {
		physics_flight_set_status("Add curve failed (limit reached)")
	}
}

@(private)
physics_flight_on_test_pause :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.flight_test_active do return
	EXT.flight_test_paused = true
	physics_flight_set_status("Test flight paused")
}

@(private)
physics_flight_on_test_resume :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !EXT.flight_test_active do return
	EXT.flight_test_paused = false
	physics_flight_set_status("Test flight running")
}

@(private)
physics_flight_on_apply_env :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	sel := int(physics_ui_get_combo_selected(EXT.flight_ui.env_combo))
	if sel < 0 || sel > 2 do sel = 0
	physics_flight_set_environment_preset(&EXT.flight_doc, sel)
	physics_flight_set_status("Applied environment preset")
}

@(private)
physics_flight_on_test_start :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_flight_set_path()
	if len(EXT.flight_path) == 0 {
		physics_flight_set_status("Test: empty asset path")
		return
	}
	allocator := physics_editor_allocator()
	if !physics_flight_doc_save_file(&EXT.flight_doc, EXT.flight_path, allocator) {
		physics_flight_set_status("Test failed: save the asset first")
		return
	}
	if physics_flight_test_start(&EXT.flight_doc, EXT.flight_path, allocator) {
		physics_flight_set_status("Test flight running")
	} else {
		physics_flight_set_status("Test flight failed")
	}
}

@(private)
physics_flight_on_test_stop :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_flight_test_stop()
	physics_flight_set_status("Test flight stopped")
}

@(private)
physics_flight_on_test_reset :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_flight_on_test_start(nil, 0)
}

@(private)
physics_flight_on_apply_input :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.flight_ui
	input := Core.Physics_Flight_Input {
		pitch    = physics_ui_read_f32(ui.input_pitch_box, EXT.flight_test_input.pitch),
		roll     = physics_ui_read_f32(ui.input_roll_box, EXT.flight_test_input.roll),
		yaw      = physics_ui_read_f32(ui.input_yaw_box, EXT.flight_test_input.yaw),
		throttle = physics_ui_read_f32(ui.input_throttle_box, EXT.flight_test_input.throttle),
	}
	physics_flight_test_apply_input(input)
	physics_flight_set_status("Applied flight input")
}

// --- Panel build/step ------------------------------------------------------

physics_flight_ui_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	physics_flight_ui_free_items()
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	EXT.flight_panel = panel
	EXT.flight_ui = {}
	EXT.flight_built = false
	if widgets == nil do return
	w := widgets

	scroll_name := "physics.flight.scroll"
	scroll_style := PHYSICS_SCROLL_STYLE
	scroll := w.make_scroll(
		w.instance, ui_ctx, panel, raw_data(scroll_name), u32(len(scroll_name)),
		{8, 8, -8, -8}, &scroll_style,
	)
	if scroll == 0 do scroll = panel
	column_name := "physics.flight.column"
	column_style := PHYSICS_COLUMN_STYLE
	column := w.make_vbox(
		w.instance, ui_ctx, scroll, raw_data(column_name), u32(len(column_name)),
		&column_style,
	)
	if column == 0 do column = scroll
	ui := &EXT.flight_ui
	ui.scroll = scroll
	ui.column = column
	EXT.flight_built = true

	physics_ui_header(column, "physics.flight.hdr", "Flight (.bflight)")
	row := physics_ui_row(column, "physics.flight.path.row")
	physics_ui_field_label(row, "physics.flight.path.label", "Asset")
	ui.path_box = physics_ui_text_box(row, "physics.flight.path.box", EXT.flight_path)
	row = physics_ui_row(column, "physics.flight.actions")
	physics_ui_button(row, "physics.flight.load", "Load", physics_flight_on_load, true)
	physics_ui_button(row, "physics.flight.save", "Save", physics_flight_on_save, true)

	physics_ui_header(column, "physics.flight.hdr.preset", "Class Preset")
	class_items := []string{"Fixed Wing", "Helicopter", "VTOL", "Spacecraft", "Hybrid"}
	ui.class_combo = physics_ui_combo(column, "physics.flight.class.combo", class_items, 0)
	physics_ui_button(column, "physics.flight.preset", "Generate Preset", physics_flight_on_preset, true)

	physics_ui_header(column, "physics.flight.hdr.sources", "Force Sources")
	ui.source_combo = physics_ui_combo(column, "physics.flight.source.combo", []string{"None"}, 0)
	ui.source_type_combo = physics_ui_combo(
		column, "physics.flight.source.type", physics_flight_source_type_items(), 0,
	)
	row = physics_ui_row(column, "physics.flight.source.pos")
	physics_ui_field_label(row, "physics.flight.source.pos.label", "Local Pos")
	for axis in 0 ..< 3 {
		ui.source_pos_boxes[axis] = physics_ui_text_box(
			row, fmt.tprintf("physics.flight.source.pos%d", axis), "0",
		)
	}
	row = physics_ui_row(column, "physics.flight.source.params")
	physics_ui_field_label(row, "physics.flight.source.thrust.label", "Thrust")
	ui.source_thrust_box = physics_ui_text_box(row, "physics.flight.source.thrust.box", "2000")
	physics_ui_field_label(row, "physics.flight.source.area.label", "Area")
	ui.source_area_box = physics_ui_text_box(row, "physics.flight.source.area.box", "4")
	row = physics_ui_row(column, "physics.flight.source.channel")
	physics_ui_field_label(row, "physics.flight.source.channel.label", "Channel")
	ui.source_channel_combo = physics_ui_combo(
		row, "physics.flight.source.channel.combo", physics_flight_channel_items(), 0,
	)
	ui.source_disabled_chk = physics_ui_check(row, "physics.flight.source.disabled", "Disabled", false)
	row = physics_ui_row(column, "physics.flight.source.actions")
	physics_ui_button(row, "physics.flight.source.add", "Add", physics_flight_on_add_source, true)
	physics_ui_button(row, "physics.flight.source.remove", "Remove", physics_flight_on_remove_source, true)
	physics_ui_button(row, "physics.flight.source.apply", "Apply Source", physics_flight_on_apply_source, true)

	physics_ui_header(column, "physics.flight.hdr.curves", "Shared Curves")
	ui.curve_combo = physics_ui_combo(column, "physics.flight.curve.combo", []string{"None"}, 0)
	row = physics_ui_row(column, "physics.flight.curve.kind.row")
	physics_ui_field_label(row, "physics.flight.curve.kind.label", "New Curve")
	ui.curve_kind_combo = physics_ui_combo(
		row, "physics.flight.curve.kind.combo", physics_flight_curve_kind_items(), 0,
	)
	physics_ui_button(row, "physics.flight.curve.new", "Add Curve", physics_flight_on_add_curve, true)
	row = physics_ui_row(column, "physics.flight.curve.point")
	physics_ui_field_label(row, "physics.flight.curve.idx.label", "Point")
	ui.curve_point_box = physics_ui_text_box(row, "physics.flight.curve.idx.box", "0")
	physics_ui_field_label(row, "physics.flight.curve.x.label", "X")
	ui.curve_x_box = physics_ui_text_box(row, "physics.flight.curve.x.box", "0")
	physics_ui_field_label(row, "physics.flight.curve.y.label", "Y")
	ui.curve_y_box = physics_ui_text_box(row, "physics.flight.curve.y.box", "0")
	row = physics_ui_row(column, "physics.flight.curve.actions")
	physics_ui_button(row, "physics.flight.curve.apply", "Apply Point", physics_flight_on_apply_curve_point, true)
	physics_ui_button(row, "physics.flight.curve.add", "Add Point", physics_flight_on_add_curve_point, true)
	ui.curve_preview = physics_ui_label(column, "physics.flight.curve.preview", "No curve selected.")

	physics_ui_header(column, "physics.flight.hdr.env", "Environment")
	ui.env_combo = physics_ui_combo(column, "physics.flight.env.combo", []string{"Sea Level", "High Altitude", "Vacuum"}, 0)
	physics_ui_button(column, "physics.flight.env.apply", "Apply Environment", physics_flight_on_apply_env, true)

	physics_ui_header(column, "physics.flight.hdr.test", "Test Flight")
	row = physics_ui_row(column, "physics.flight.input1")
	physics_ui_field_label(row, "physics.flight.throttle.label", "Throttle")
	ui.input_throttle_box = physics_ui_text_box(row, "physics.flight.throttle.box", "0")
	physics_ui_field_label(row, "physics.flight.pitch.label", "Pitch")
	ui.input_pitch_box = physics_ui_text_box(row, "physics.flight.pitch.box", "0")
	row = physics_ui_row(column, "physics.flight.input2")
	physics_ui_field_label(row, "physics.flight.roll.label", "Roll")
	ui.input_roll_box = physics_ui_text_box(row, "physics.flight.roll.box", "0")
	physics_ui_field_label(row, "physics.flight.yaw.label", "Yaw")
	ui.input_yaw_box = physics_ui_text_box(row, "physics.flight.yaw.box", "0")
	row = physics_ui_row(column, "physics.flight.test.actions")
	physics_ui_button(row, "physics.flight.test.start", "Test Flight", physics_flight_on_test_start, true)
	physics_ui_button(row, "physics.flight.test.stop", "Stop", physics_flight_on_test_stop, true)
	physics_ui_button(row, "physics.flight.test.reset", "Reset", physics_flight_on_test_reset, true)
	row = physics_ui_row(column, "physics.flight.test.pause.row")
	physics_ui_button(row, "physics.flight.test.pause", "Pause", physics_flight_on_test_pause, true)
	physics_ui_button(row, "physics.flight.test.resume", "Resume", physics_flight_on_test_resume, true)
	physics_ui_button(column, "physics.flight.input.apply", "Apply Input", physics_flight_on_apply_input, true)
	ui.telemetry_label = physics_ui_label(column, "physics.flight.telemetry", "No flight telemetry.")
	ui.status_label = physics_ui_label(column, "physics.flight.status", "No flight asset loaded.")
}

@(private)
physics_flight_sync_combos :: proc() {
	ui := &EXT.flight_ui
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.source_item_count {
		if len(ui.source_items[i]) > 0 do delete(ui.source_items[i], allocator)
		ui.source_items[i] = ""
	}
	ui.source_item_count = 0
	type_names := physics_flight_source_type_items()
	sources := EXT.flight_doc.asset.sources
	count := min(len(sources), PHYSICS_FLIGHT_MAX_SOURCE_ITEMS)
	for i in 0 ..< count {
		name := len(sources[i].name) > 0 ? sources[i].name : "source"
		type_name := "Source"
		if int(sources[i].type) < len(type_names) do type_name = type_names[int(sources[i].type)]
		ui.source_items[i] = fmt.aprintf("%d: %s [%s]", i, name, type_name, allocator = allocator)
		ui.source_item_count += 1
	}
	if ui.source_combo != 0 && EXT.widgets != nil && EXT.widgets.set_combo_items != nil {
		values: [PHYSICS_FLIGHT_MAX_SOURCE_ITEMS]CoreUI.UI_Widget_String
		if ui.source_item_count > 0 {
			for i in 0 ..< ui.source_item_count {
				text := ui.source_items[i]
				values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
			}
			_ = EXT.widgets.set_combo_items(
				EXT.widgets.instance, EXT.ui_ctx, ui.source_combo,
				&values[0], u32(ui.source_item_count),
			)
		} else {
			none_text := "None"
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = EXT.widgets.set_combo_items(EXT.widgets.instance, EXT.ui_ctx, ui.source_combo, &empty, 1)
		}
	}
	selected := EXT.flight_selected_source
	if selected < 0 || int(selected) >= ui.source_item_count {
		selected = ui.source_item_count > 0 ? 0 : -1
	}
	EXT.flight_selected_source = selected
	physics_ui_set_combo_selected(ui.source_combo, selected < 0 ? 0 : selected)

	for i in 0 ..< ui.curve_item_count {
		if len(ui.curve_items[i]) > 0 do delete(ui.curve_items[i], allocator)
		ui.curve_items[i] = ""
	}
	ui.curve_item_count = 0
	curves := EXT.flight_doc.asset.curves
	curve_count := min(len(curves), formats.BFLT_MAX_CURVES)
	for i in 0 ..< curve_count {
		ui.curve_items[i] = fmt.aprintf(
			"%d: %s", i, physics_flight_curve_kind_name(curves[i].kind), allocator = allocator,
		)
		ui.curve_item_count += 1
	}
	if ui.curve_combo != 0 && EXT.widgets != nil && EXT.widgets.set_combo_items != nil {
		values: [formats.BFLT_MAX_CURVES]CoreUI.UI_Widget_String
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
	selected_curve := EXT.flight_selected_curve
	if selected_curve < 0 || int(selected_curve) >= ui.curve_item_count {
		selected_curve = ui.curve_item_count > 0 ? 0 : -1
	}
	EXT.flight_selected_curve = selected_curve
	physics_ui_set_combo_selected(ui.curve_combo, selected_curve < 0 ? 0 : selected_curve)
}

@(private)
physics_flight_load_fields :: proc() {
	ui := &EXT.flight_ui
	asset := &EXT.flight_doc.asset
	physics_ui_set_combo_selected(ui.class_combo, i32(asset.flight_class))
	if EXT.flight_selected_source >= 0 && int(EXT.flight_selected_source) < len(asset.sources) {
		source := asset.sources[EXT.flight_selected_source]
		physics_ui_set_combo_selected(ui.source_type_combo, i32(source.type))
		for axis in 0 ..< 3 {
			physics_ui_set_text_f32(ui.source_pos_boxes[axis], source.local_position[axis])
		}
		physics_ui_set_text_f32(ui.source_thrust_box, source.max_thrust)
		physics_ui_set_text_f32(ui.source_area_box, source.area)
		physics_ui_set_combo_selected(ui.source_channel_combo, i32(source.control_channel))
		physics_ui_set_checked(ui.source_disabled_chk, (source.flags & formats.BFLT_SOURCE_FLAG_DISABLED) != 0)
	}
	if EXT.flight_selected_curve >= 0 && int(EXT.flight_selected_curve) < len(asset.curves) {
		points := physics_flight_doc_curve_points(&EXT.flight_doc, int(EXT.flight_selected_curve))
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

physics_flight_ui_step :: proc() {
	if !EXT.flight_built || EXT.widgets == nil do return
	ui := &EXT.flight_ui
	physics_ui_fit_column(ui.scroll, ui.column)
	sig := u64(len(EXT.flight_doc.asset.sources)) * 2654435761 ~
		u64(len(EXT.flight_doc.asset.curves)) * 40503 ~
		u64(EXT.flight_selected_source + 1) << 8 ~
		u64(EXT.flight_selected_curve + 1) << 16 ~
		u64(EXT.flight_doc.asset.flight_class) << 24
	if sig != ui.loaded_signature {
		ui.loaded_signature = sig
		physics_flight_sync_combos()
		physics_flight_load_fields()
	}
	if ui.source_combo != 0 && ui.source_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.source_combo)
		if sel >= 0 && int(sel) < ui.source_item_count && sel != EXT.flight_selected_source {
			EXT.flight_selected_source = sel
			ui.loaded_signature = 0
		}
	}
	if ui.curve_combo != 0 && ui.curve_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.curve_combo)
		if sel >= 0 && int(sel) < ui.curve_item_count && sel != EXT.flight_selected_curve {
			EXT.flight_selected_curve = sel
			ui.loaded_signature = 0
			if ui.curve_point_box != 0 do physics_ui_set_text(ui.curve_point_box, "0")
		}
	}
	if EXT.flight_test_active && physics_flight_test_poll() {
		tel := &EXT.flight_telemetry
		physics_ui_set_text(ui.telemetry_label, fmt.tprintf(
			"airspeed %.1f  aoa %.1f deg  slip %.1f deg  stall %.0f%%  rpm %.0f  rcs %.0f  lod %d  %dxL %.0fN T %.0fN",
			tel.airspeed, tel.aoa * 57.2958, tel.sideslip * 57.2958, tel.stall_fraction * 100.0,
			tel.rotor_rpm, tel.rcs_authority, tel.lod, tel.source_count,
			mth.vec3_len(tel.lift), mth.vec3_len(tel.thrust),
		))
	} else {
		physics_ui_set_text(ui.telemetry_label, "No flight telemetry.")
	}
	physics_ui_set_text(
		ui.status_label,
		len(EXT.flight_status) > 0 ? EXT.flight_status : "No flight asset loaded.",
	)
}
