// Physics tool panel state, widget helpers, callbacks and per-frame sync.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"

import Core "../../Core"
import CoreUI "../../Core/UI"

@(private)
PHYSICS_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
PHYSICS_HEADER_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 12, valign = 1, clip = true, overrun = 1},
}

@(private)
PHYSICS_NOTE_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 14},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, clip = true, overrun = 1},
}

@(private)
PHYSICS_ROW_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 4,
	min_size       = {0, 18},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	shrink_weight  = 1,
}

@(private)
PHYSICS_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {4, 1, 4, 1},
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
PHYSICS_ROW_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {2, 1, 2, 1},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

@(private)
PHYSICS_TEXT_BOX_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {34, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {2, 0, 2, 0},
	clip          = true,
	text          = {size = 11, clip = true},
}

@(private)
PHYSICS_COMBO_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {100, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	clip          = true,
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
PHYSICS_FIELD_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {64, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
PHYSICS_AXIS_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {14, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, align = 1, clip = true, overrun = 1},
}

@(private)
PHYSICS_CHECK_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
PHYSICS_COLUMN_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 4,
	min_size       = {200, 0},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	shrink_weight  = 1,
}

@(private)
PHYSICS_SCROLL_STYLE := CoreUI.UI_Widget_Style {
	has_anchors   = true,
	anchors       = {0, 0, 1, 1},
	blank         = true,
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	clip          = true,
}

PHYSICS_SCROLL_PAD     :: f32(8)
PHYSICS_CONTENT_MIN_W  :: f32(200)

// physics_ui_fit_column sizes the scroll content column to the visible panel
// width (down to the column minimum), so rows shrink with the panel instead of
// sitting at a fixed preferred width.
@(private)
physics_ui_fit_column :: proc(scroll, column: u64) {
	w := EXT.widgets
	if w == nil || w.get_rect == nil || w.set_min_size == nil || w.set_max_size == nil {
		return
	}
	if scroll == 0 || column == 0 do return
	rect: [4]f32
	if !w.get_rect(w.instance, EXT.ui_ctx, scroll, &rect[0]) do return
	if rect[2] < 1 do return
	width := max(rect[2] - PHYSICS_SCROLL_PAD * 2, PHYSICS_CONTENT_MIN_W)
	w.set_min_size(w.instance, EXT.ui_ctx, column, width, 0)
	w.set_max_size(w.instance, EXT.ui_ctx, column, width, 0)
}

@(private)
PHYSICS_UI :: struct {
	scroll: u64,
	column: u64,

	preview_status: u64,
	stats_label:    u64,
	selected_label: u64,
	contact_label:  u64,
	collider_type_label: u64,

	fixed_dt_box: u64,
	gravity_boxes: [3]u64,

	body_type_combo: u64,
	mass_box: u64,
	gravity_scale_box: u64,
	linear_damp_box: u64,
	angular_damp_box: u64,

	collider_combo: u64,
	pos_boxes: [3]u64,
	rot_boxes: [4]u64,
	scale_boxes: [3]u64,
	param_boxes: [3]u64,
	friction_box: u64,
	restitution_box: u64,
	rolling_box: u64,
	density_box: u64,
	sensor_check: u64,
	contact_check: u64,
	hit_check: u64,

	overlay_check: u64,
	shapes_check: u64,
	joints_check: u64,
	contacts_check: u64,
	bounds_check: u64,
	normals_check: u64,
	com_check: u64,
	sensors_check: u64,
	inactive_check: u64,

	constraint_combo: u64,
	join_entity_box: u64,
	joint_type_combo: u64,
	limit_check: u64,
	motor_check: u64,
	spring_check: u64,
	collide_check: u64,
	lower_box: u64,
	upper_box: u64,
	motor_speed_box: u64,
	motor_force_box: u64,
	spring_hertz_box: u64,
	spring_damp_box: u64,
	break_force_box: u64,
	break_torque_box: u64,
	constraint_items: [16]string,
	constraint_item_count: int,
	constraint_combo_valid: bool,
	constraint_combo_rev: u64,
	constraint_combo_count: int,
	loaded_constraint: i32,
	loaded_constraint_rev: u64,

	collider_items: [Core.PHYSICS_MAX_SHAPES_PER_BODY]string,
	collider_item_count: int,
	combo_valid: bool,
	combo_entity: u32,
	combo_shape_count: int,

	loaded_entity: u32,
	loaded_shape: i32,
	loaded_signature: u64,
	last_doc_revision: u64,
}

@(private)
physics_ui_free :: proc() {
	allocator := physics_editor_allocator()
	for i in 0 ..< EXT.ui.collider_item_count {
		if len(EXT.ui.collider_items[i]) > 0 {
			delete(EXT.ui.collider_items[i], allocator)
		}
		EXT.ui.collider_items[i] = ""
	}
	EXT.ui.collider_item_count = 0
	for i in 0 ..< EXT.ui.constraint_item_count {
		if len(EXT.ui.constraint_items[i]) > 0 {
			delete(EXT.ui.constraint_items[i], allocator)
		}
		EXT.ui.constraint_items[i] = ""
	}
	EXT.ui.constraint_item_count = 0
	EXT.ui.constraint_combo_valid = false
	EXT.ui.constraint_combo_rev = 0
	EXT.ui.constraint_combo_count = 0
}

@(private)
physics_ui_vbox :: proc(parent: u64, name: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_vbox == nil do return 0
	style := PHYSICS_ROW_STYLE
	return w.make_vbox(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), &style)
}

@(private)
physics_ui_row :: proc(parent: u64, name: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_hbox == nil do return 0
	style := PHYSICS_ROW_STYLE
	return w.make_hbox(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), &style)
}

@(private)
physics_ui_label :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := PHYSICS_LABEL_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
physics_ui_header :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := PHYSICS_HEADER_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
physics_ui_field_label :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := PHYSICS_FIELD_LABEL_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
physics_ui_axis_label :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := PHYSICS_AXIS_LABEL_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
physics_ui_button :: proc(
	parent: u64, name, text: string, callback: CoreUI.UI_Widget_Pressed,
	row_style := false,
) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_button == nil do return 0
	style := row_style ? PHYSICS_ROW_BUTTON_STYLE : PHYSICS_BUTTON_STYLE
	return w.make_button(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style, callback, nil,
	)
}

@(private)
physics_ui_check :: proc(parent: u64, name, text: string, on: bool) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_check_box == nil do return 0
	style := PHYSICS_CHECK_STYLE
	return w.make_check_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style, on,
	)
}

@(private)
physics_ui_text_box :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_text_box == nil do return 0
	style := PHYSICS_TEXT_BOX_STYLE
	return w.make_text_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style, 48,
	)
}

@(private)
physics_ui_combo :: proc(
	parent: u64, name: string, items: []string, selected: i32,
) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_combo_box == nil do return 0
	style := PHYSICS_COMBO_STYLE
	values := make([]CoreUI.UI_Widget_String, len(items), context.temp_allocator)
	for text, i in items {
		values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	items_ptr: [^]CoreUI.UI_Widget_String
	if len(values) > 0 do items_ptr = raw_data(values)
	return w.make_combo_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, &style, items_ptr, u32(len(values)), selected,
	)
}

@(private)
physics_ui_set_text :: proc(widget: u64, text: string) {
	w := EXT.widgets
	if w == nil || w.set_text == nil || widget == 0 do return
	w.set_text(w.instance, EXT.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
physics_ui_set_text_f32 :: proc(widget: u64, value: f32) {
	if widget == 0 do return
	physics_ui_set_text(widget, fmt.tprintf("%.3f", value))
}

@(private)
physics_ui_get_text :: proc(widget: u64, buf: []u8) -> string {
	w := EXT.widgets
	if w == nil || w.get_text == nil || widget == 0 do return ""
	n := w.get_text(w.instance, EXT.ui_ctx, widget, raw_data(buf), u32(len(buf)))
	if n > u32(len(buf)) do n = u32(len(buf))
	return string(buf[:n])
}

@(private)
physics_ui_read_f32 :: proc(widget: u64, fallback: f32) -> f32 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := strings.trim_space(physics_ui_get_text(widget, buf[:]))
	if len(text) == 0 do return fallback
	if parsed, ok := strconv.parse_f32(text); ok do return parsed
	return fallback
}

@(private)
physics_ui_get_checked :: proc(widget: u64, fallback := false) -> bool {
	w := EXT.widgets
	if w == nil || w.get_checked == nil || widget == 0 do return fallback
	return w.get_checked(w.instance, EXT.ui_ctx, widget)
}

@(private)
physics_ui_set_checked :: proc(widget: u64, on: bool) {
	w := EXT.widgets
	if w == nil || w.set_checked == nil || widget == 0 do return
	w.set_checked(w.instance, EXT.ui_ctx, widget, on)
}

@(private)
physics_ui_set_combo_selected :: proc(widget: u64, index: i32) {
	w := EXT.widgets
	if w == nil || w.set_selected == nil || widget == 0 do return
	w.set_selected(w.instance, EXT.ui_ctx, widget, index)
}

@(private)
physics_ui_get_combo_selected :: proc(widget: u64) -> i32 {
	w := EXT.widgets
	if w == nil || w.get_selected == nil || widget == 0 do return -1
	return w.get_selected(w.instance, EXT.ui_ctx, widget)
}

@(private)
physics_ui_panel_shown :: proc() -> bool {
	if !EXT.built do return false
	w := EXT.widgets
	if w == nil do return true
	if EXT.panel == 0 do return true
	if w.get_shown != nil do return w.get_shown(w.instance, EXT.ui_ctx, EXT.panel)
	if w.get_visible != nil do return w.get_visible(w.instance, EXT.ui_ctx, EXT.panel)
	return true
}

@(private)
physics_ui_shape_type_name :: proc(type: u8) -> string {
	switch type {
	case u8(Core.Physics_Shape_Type.Sphere): return "Sphere"
	case u8(Core.Physics_Shape_Type.Capsule): return "Capsule"
	case u8(Core.Physics_Shape_Type.Box): return "Box"
	case u8(Core.Physics_Shape_Type.Convex): return "Convex"
	case u8(Core.Physics_Shape_Type.Mesh): return "Mesh"
	case u8(Core.Physics_Shape_Type.Heightfield): return "Heightfield"
	case u8(Core.Physics_Shape_Type.Compound): return "Compound"
	}
	return "Unknown"
}

@(private)
physics_ui_body_type_name :: proc(type: u8) -> string {
	switch type {
	case 0: return "Static"
	case 1: return "Kinematic"
	case 2: return "Dynamic"
	}
	return "Dynamic"
}

@(private)
physics_ui_joint_type_name :: proc(type: Core.Physics_Joint_Type) -> string {
	switch type {
	case .Fixed:    return "Fixed"
	case .Distance: return "Distance"
	case .Hinge:    return "Hinge"
	case .Slider:   return "Slider"
	case .Ball:     return "Ball"
	case .Wheel:    return "Wheel"
	case .Motor:    return "Motor"
	case .Parallel: return "Parallel"
	case .Filter:   return "Filter"
	}
	return "Joint"
}

@(private)
physics_ui_doc_revision :: proc() -> u64 {
	if EXT.mapdb != nil && EXT.mapdb.revision != nil {
		return EXT.mapdb.revision()
	}
	return 0
}

@(private)
physics_ui_reset_loaded :: proc() {
	ui := &EXT.ui
	ui.loaded_entity = 0xFFFFFFFF
	ui.loaded_shape = -1
	ui.loaded_signature = 0
	ui.loaded_constraint = -1
	ui.loaded_constraint_rev = 0
	ui.combo_valid = false
	ui.constraint_combo_valid = false
}

@(private)
physics_ui_after_mutation :: proc() {
	physics_ui_reset_loaded()
	physics_editor_preview_refresh_after_edit()
	EXT.ui.last_doc_revision = physics_ui_doc_revision()
}

@(private)
physics_ui_sync_collider_combo :: proc(
	info: ^Core.Map_DB_Entity_Info,
	shape_count: int,
) {
	ui := &EXT.ui
	if ui.collider_combo == 0 do return
	if ui.combo_valid && ui.combo_entity == EXT.selected_entity &&
	   ui.combo_shape_count == shape_count {
		return
	}
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.collider_item_count {
		if len(ui.collider_items[i]) > 0 do delete(ui.collider_items[i], allocator)
		ui.collider_items[i] = ""
	}
	ui.collider_item_count = 0

	count := clamp(shape_count, 0, Core.PHYSICS_MAX_SHAPES_PER_BODY)
	if info != nil && info.has_physics && info.physics_shapes != nil {
		count = min(count, int(info.physics_shape_count))
		
		for i in 0 ..< count {
			text := fmt.aprintf(
				"%d: %s", i, physics_ui_shape_type_name(info.physics_shapes[i].type),
				allocator = allocator,
			)
			ui.collider_items[i] = text
		}
		ui.collider_item_count = count
	}
	values: [Core.PHYSICS_MAX_SHAPES_PER_BODY]CoreUI.UI_Widget_String
	for i in 0 ..< ui.collider_item_count {
		text := ui.collider_items[i]
		values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	if w := EXT.widgets; w != nil && w.set_combo_items != nil {
		_ = w.set_combo_items(
			w.instance, EXT.ui_ctx, ui.collider_combo,
			&values[0], u32(ui.collider_item_count),
		)
	}
	selected := EXT.selected_shape
	if selected < 0 || int(selected) >= ui.collider_item_count {
		selected = ui.collider_item_count > 0 ? 0 : -1
	}
	physics_ui_set_combo_selected(ui.collider_combo, selected)
	ui.combo_valid = true
	ui.combo_entity = EXT.selected_entity
	ui.combo_shape_count = shape_count
}

@(private)
physics_ui_read_preview_config :: proc() {
	ui := &EXT.ui
	if ui.fixed_dt_box != 0 {
		dt := physics_ui_read_f32(ui.fixed_dt_box, EXT.fixed_dt)
		if dt > 0.0001 && dt <= 1.0 do EXT.fixed_dt = dt
	}
	gravity := EXT.gravity
	for axis in 0 ..< 3 {
		gravity[axis] = physics_ui_read_f32(ui.gravity_boxes[axis], gravity[axis])
	}
	EXT.gravity = gravity
}

@(private)
physics_ui_read_visualization :: proc() {
	ui := &EXT.ui
	if ui.overlay_check != 0 {
		EXT.overlay_enabled = physics_ui_get_checked(ui.overlay_check, EXT.overlay_enabled)
	}
	flags: Core.Physics_Debug_Draw_Flags
	if physics_ui_get_checked(ui.shapes_check, .Shapes in EXT.overlay_flags) do flags |= {.Shapes}
	if physics_ui_get_checked(ui.joints_check, .Joints in EXT.overlay_flags) do flags |= {.Joints}
	if physics_ui_get_checked(ui.contacts_check, .Contacts in EXT.overlay_flags) do flags |= {.Contacts}
	if physics_ui_get_checked(ui.bounds_check, .Bounds in EXT.overlay_flags) do flags |= {.Bounds}
	if physics_ui_get_checked(ui.normals_check, .Normals in EXT.overlay_flags) do flags |= {.Normals}
	if physics_ui_get_checked(ui.com_check, .Center_Of_Mass in EXT.overlay_flags) do flags |= {.Center_Of_Mass}
	if physics_ui_get_checked(ui.sensors_check, .Sensors in EXT.overlay_flags) do flags |= {.Sensors}
	if physics_ui_get_checked(ui.inactive_check, .Inactive in EXT.overlay_flags) do flags |= {.Inactive}
	EXT.overlay_flags = flags
}

@(private)
physics_ui_load_body_fields :: proc(info: ^Core.Map_DB_Entity_Info) {
	ui := &EXT.ui
	body_type := i32(2)
	mass := f32(1)
	gravity_scale := f32(1)
	linear_damping := f32(0)
	angular_damping := f32(0)
	if info != nil && info.has_physics {
		body_type = i32(clamp(info.physics.body_type, 0, 2))
		mass = info.physics.mass
		gravity_scale = info.physics.gravity_scale != 0 ? info.physics.gravity_scale : 1
		linear_damping = info.physics.linear_damping
		angular_damping = info.physics.angular_damping
	}
	physics_ui_set_combo_selected(ui.body_type_combo, body_type)
	physics_ui_set_text_f32(ui.mass_box, mass)
	physics_ui_set_text_f32(ui.gravity_scale_box, gravity_scale)
	physics_ui_set_text_f32(ui.linear_damp_box, linear_damping)
	physics_ui_set_text_f32(ui.angular_damp_box, angular_damping)
}

@(private)
physics_ui_load_collider_fields :: proc(
	info: ^Core.Map_DB_Entity_Info,
	shape_count: int,
) {
	ui := &EXT.ui
	index := EXT.selected_shape
	if info == nil || !info.has_physics || info.physics_shapes == nil ||
	   index < 0 || int(index) >= shape_count || int(index) >= int(info.physics_shape_count) {
		physics_ui_set_text(ui.collider_type_label, "Type: none")
		for axis in 0 ..< 3 {
			physics_ui_set_text(ui.pos_boxes[axis], "0")
			physics_ui_set_text(ui.scale_boxes[axis], "1")
			physics_ui_set_text(ui.param_boxes[axis], "0")
		}
		for axis in 0 ..< 4 do physics_ui_set_text(ui.rot_boxes[axis], axis == 3 ? "1" : "0")
		physics_ui_set_text(ui.friction_box, "0")
		physics_ui_set_text(ui.restitution_box, "0")
		physics_ui_set_text(ui.rolling_box, "0")
		physics_ui_set_text(ui.density_box, "0")
		physics_ui_set_checked(ui.sensor_check, false)
		physics_ui_set_checked(ui.contact_check, false)
		physics_ui_set_checked(ui.hit_check, false)
		return
	}
	shape := info.physics_shapes[index]
	physics_ui_set_text(
		ui.collider_type_label,
		fmt.tprintf("Type: %s", physics_ui_shape_type_name(shape.type)),
	)
	for axis in 0 ..< 3 {
		physics_ui_set_text_f32(ui.pos_boxes[axis], shape.local_position[axis])
		physics_ui_set_text_f32(ui.scale_boxes[axis], shape.local_scale[axis])
		physics_ui_set_text_f32(ui.param_boxes[axis], shape.params[axis])
	}
	for axis in 0 ..< 4 {
		physics_ui_set_text_f32(ui.rot_boxes[axis], shape.local_rotation[axis])
	}
	physics_ui_set_text_f32(ui.friction_box, shape.surface[0])
	physics_ui_set_text_f32(ui.restitution_box, shape.surface[1])
	physics_ui_set_text_f32(ui.rolling_box, shape.surface[2])
	physics_ui_set_text_f32(ui.density_box, shape.surface[3])
	physics_ui_set_checked(
		ui.sensor_check,
		(shape.flags & (u32(1) << u32(Core.Physics_Shape_Flag.Sensor))) != 0,
	)
	physics_ui_set_checked(
		ui.contact_check,
		(shape.flags & (u32(1) << u32(Core.Physics_Shape_Flag.Contact_Events))) != 0,
	)
	physics_ui_set_checked(
		ui.hit_check,
		(shape.flags & (u32(1) << u32(Core.Physics_Shape_Flag.Hit_Events))) != 0,
	)
}

@(private)
physics_ui_update_readouts :: proc(
	info: ^Core.Map_DB_Entity_Info,
	shape_count: int,
) {
	ui := &EXT.ui
	contact_count := u32(0)
	max_impulse := f32(0)
	if EXT.preview_active {
		Core.engine_physics_world_stats(&EXT.last_stats)
		contacts: [8]Core.Physics_Contact
		n := physics_editor_preview_selected_contacts(&contacts)
		contact_count = n
		for i in 0 ..< int(n) {
			if contacts[i].impulse > max_impulse do max_impulse = contacts[i].impulse
		}
	} else {
		EXT.last_stats = {}
	}
	EXT.last_contact_count = contact_count
	EXT.last_contact_impulse = max_impulse

	if EXT.preview_active {
		state := EXT.preview_paused ? "paused" : "running"
		physics_ui_set_text(
			ui.preview_status,
			fmt.tprintf(
				"Preview: %s  tick %d  bodies %d",
				state, Core.engine_physics_world_tick(), EXT.last_stats.body_count,
			),
		)
		physics_ui_set_text(
			ui.stats_label,
			fmt.tprintf(
				"Bodies %d  Shapes %d  Joints %d  Awake %d\nContacts %d  Step %.2f ms  Memory %d KB",
				EXT.last_stats.body_count, EXT.last_stats.shape_count,
				EXT.last_stats.joint_count, EXT.last_stats.awake_count,
				EXT.last_stats.contact_count, EXT.last_stats.step_ms,
				EXT.last_stats.box3d_bytes / 1024,
			),
		)
		physics_ui_set_text(
			ui.contact_label,
			fmt.tprintf("Selected contacts: %d  max impulse %.2f", contact_count, max_impulse),
		)
	} else {
		physics_ui_set_text(ui.preview_status, "Preview: off (authored colliders overlay)")
		physics_ui_set_text(ui.stats_label, "Authored collider overlay. Press Play to start preview.")
		physics_ui_set_text(ui.contact_label, "Selected contacts: preview off")
	}

	if !EXT.has_selected {
		physics_ui_set_text(ui.selected_label, "No entity selected.")
		return
	}
	if info == nil {
		physics_ui_set_text(ui.selected_label, "Selected entity unavailable.")
		return
	}
	name := "Entity"
	if info.name != nil && info.name_length > 0 {
		name = string(info.name[:info.name_length])
	}
	if !info.has_physics {
		physics_ui_set_text(ui.selected_label, fmt.tprintf("%s: no physics", name))
		return
	}
	physics_ui_set_text(
		ui.selected_label,
		fmt.tprintf(
			"%s: %s  mass %.2f  shapes %d",
			name, physics_ui_body_type_name(info.physics.body_type),
			info.physics.mass, shape_count,
		),
	)
}

// physics_ui_sync_constraint_combo rebuilds the joint list only when the
// document revision or constraint count changes. Calling it every frame would
// allocate fresh labels and overwrite the user's combo selection before the
// step can observe it.
@(private)
physics_ui_sync_constraint_combo :: proc(revision: u64) {
	ui := &EXT.ui
	if ui.constraint_combo == 0 do return
	total := int(Core.engine_mapdb_physics_constraint_count())
	if ui.constraint_combo_valid && ui.constraint_combo_rev == revision &&
	   ui.constraint_combo_count == total {
		return
	}
	ui.constraint_combo_valid = true
	ui.constraint_combo_rev = revision
	ui.constraint_combo_count = total
	allocator := physics_editor_allocator()
	for i in 0 ..< ui.constraint_item_count {
		if len(ui.constraint_items[i]) > 0 do delete(ui.constraint_items[i], allocator)
		ui.constraint_items[i] = ""
	}
	ui.constraint_item_count = 0
	count := min(total, len(ui.constraint_items))
	for i in 0 ..< count {
		c: Core.Map_DB_Physics_Constraint
		if Core.engine_mapdb_physics_constraint_at(u32(i), &c).error != .None do continue
		text := fmt.aprintf(
			"%d: %d -> %d (%s)", i, c.body_a_entity_index, c.body_b_entity_index,
			physics_ui_joint_type_name(c.type), allocator = allocator,
		)
		ui.constraint_items[ui.constraint_item_count] = text
		ui.constraint_item_count += 1
	}
	values: [16]CoreUI.UI_Widget_String
	for i in 0 ..< ui.constraint_item_count {
		text := ui.constraint_items[i]
		values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	if w := EXT.widgets; w != nil && w.set_combo_items != nil {
		if ui.constraint_item_count > 0 {
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.constraint_combo, &values[0], u32(ui.constraint_item_count))
		} else {
			none_text := "None"
			empty := CoreUI.UI_Widget_String{ptr = raw_data(none_text), len = 4}
			_ = w.set_combo_items(w.instance, EXT.ui_ctx, ui.constraint_combo, &empty, 1)
		}
	}
	if ui.constraint_item_count == 0 {
		EXT.selected_constraint = -1
		physics_ui_set_combo_selected(ui.constraint_combo, 0)
	} else {
		selected := EXT.selected_constraint
		if selected < 0 || int(selected) >= ui.constraint_item_count do selected = 0
		EXT.selected_constraint = selected
		physics_ui_set_combo_selected(ui.constraint_combo, selected)
	}
}

@(private)
physics_ui_load_constraint_fields :: proc() {
	ui := &EXT.ui
	if EXT.selected_constraint < 0 do return
	c: Core.Map_DB_Physics_Constraint
	if Core.engine_mapdb_physics_constraint_at(u32(EXT.selected_constraint), &c).error != .None do return
	physics_ui_set_combo_selected(ui.joint_type_combo, i32(c.type))
	physics_ui_set_checked(ui.collide_check, c.collide_connected)
	physics_ui_set_checked(ui.limit_check, c.enable_limit)
	physics_ui_set_checked(ui.motor_check, c.enable_motor)
	physics_ui_set_checked(ui.spring_check, c.enable_spring)
	physics_ui_set_text_f32(ui.lower_box, c.lower_limit)
	physics_ui_set_text_f32(ui.upper_box, c.upper_limit)
	physics_ui_set_text_f32(ui.motor_speed_box, c.motor_speed)
	physics_ui_set_text_f32(ui.motor_force_box, c.max_motor_force)
	physics_ui_set_text_f32(ui.spring_hertz_box, c.spring_hertz)
	physics_ui_set_text_f32(ui.spring_damp_box, c.spring_damping_ratio)
	physics_ui_set_text_f32(ui.break_force_box, c.break_force)
	physics_ui_set_text_f32(ui.break_torque_box, c.break_torque)
}

physics_ui_step :: proc() {
	if !EXT.built do return
	if EXT.widgets == nil do return
	ui := &EXT.ui
	physics_ui_fit_column(ui.scroll, ui.column)

	selected: u32
	has_selected := false
	if ep := EXT.ep; ep != nil && ep.selected_entity != nil {
		has_selected = ep.selected_entity(ep.instance, &selected)
	}
	if has_selected != EXT.has_selected ||
	   (has_selected && selected != EXT.selected_entity) {
		EXT.has_selected = has_selected
		EXT.selected_entity = has_selected ? selected : 0
		EXT.selected_shape = -1
		EXT.selected_constraint = -1
		physics_ui_reset_loaded()
	}

	revision := physics_ui_doc_revision()
	if revision != ui.last_doc_revision {
		ui.last_doc_revision = revision
		ui.loaded_entity = 0xFFFFFFFF
		ui.loaded_shape = -1
		ui.loaded_signature = 0
		ui.combo_valid = false
		ui.constraint_combo_valid = false
		physics_editor_preview_refresh_after_edit()
	}

	info: Core.Map_DB_Entity_Info
	have_info := false
	shape_count := 0
	if EXT.has_selected &&
	   Core.engine_mapdb_get_entity(EXT.selected_entity, &info).error == .None {
		have_info = true
		if info.has_physics && info.physics_shapes != nil {
			shape_count = min(int(info.physics_shape_count), Core.PHYSICS_MAX_SHAPES_PER_BODY)
		}
	}
	if shape_count <= 0 {
		EXT.selected_shape = -1
	} else if EXT.selected_shape < 0 || int(EXT.selected_shape) >= shape_count {
		EXT.selected_shape = 0
	}
	physics_ui_sync_collider_combo(have_info ? &info : nil, shape_count)
	if shape_count > 0 && ui.collider_combo != 0 {
		sel := physics_ui_get_combo_selected(ui.collider_combo)
		if sel >= 0 && int(sel) < shape_count && sel != EXT.selected_shape {
			EXT.selected_shape = sel
			ui.loaded_shape = -1
		}
	}

	physics_ui_read_preview_config()
	physics_ui_read_visualization()

	if EXT.has_selected && ui.loaded_entity != EXT.selected_entity {
		physics_ui_load_body_fields(have_info ? &info : nil)
		ui.loaded_entity = EXT.selected_entity
	}
	ui.loaded_entity = EXT.has_selected ? ui.loaded_entity : 0xFFFFFFFF

	signature := revision ~ (u64(EXT.selected_entity) << 32) ~ u64(EXT.selected_shape + 1)
	if ui.loaded_shape != EXT.selected_shape || ui.loaded_signature != signature {
		physics_ui_load_collider_fields(have_info ? &info : nil, shape_count)
		ui.loaded_shape = EXT.selected_shape
		ui.loaded_signature = signature
	}

	physics_ui_update_readouts(have_info ? &info : nil, shape_count)

	physics_ui_sync_constraint_combo(revision)
	if ui.constraint_combo != 0 && ui.constraint_item_count > 0 {
		sel := physics_ui_get_combo_selected(ui.constraint_combo)
		if sel >= 0 && int(sel) < ui.constraint_item_count && sel != EXT.selected_constraint {
			EXT.selected_constraint = sel
			ui.loaded_constraint = -1
		}
	}
	if EXT.selected_constraint != ui.loaded_constraint || ui.loaded_constraint_rev != revision {
		ui.loaded_constraint = EXT.selected_constraint
		ui.loaded_constraint_rev = revision
		physics_ui_load_constraint_fields()
	}
}

