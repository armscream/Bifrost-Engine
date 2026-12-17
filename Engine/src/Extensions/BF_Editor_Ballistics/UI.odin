// BF_Editor_Ballistics/UI.odin
//
// Ballistics tool panel: profile/material field editors, spread pattern editor,
// test range controls and telemetry readouts.

package BF_Editor_Ballistics

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"

import Core "../../Core"
import CoreUI "../../Core/UI"
import mth "../../Core/BF_Math"

@(private)
BELL_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
BELL_HEADER_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 12, valign = 1, clip = true, overrun = 1},
}

@(private)
BELL_ROW_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 4,
	min_size       = {0, 18},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	shrink_weight  = 1,
}

@(private)
BELL_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {2, 1, 2, 1},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

@(private)
BELL_TEXT_BOX_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {2, 0, 2, 0},
	text          = {size = 11},
}

@(private)
BELL_COMBO_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
BELL_FIELD_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {72, 18},
	shrink_weight = 1,
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
BELL_CHECK_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
BELL_COLUMN_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 4,
	min_size       = {260, 0},
	shrink_weight  = 1,
}

@(private)
BELL_SCROLL_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 1, 1},
	blank       = true,
}

@(private)
BALLISTICS_FEATURE_LABELS := [11]string{
	"Gravity", "Drag", "BC", "Wind", "Penetration", "Ricochet",
	"Speed Degrade", "Material Pen", "Substep", "Swept Query", "Deterministic Spread",
}

@(private)
Ballistics_UI :: struct {
	scroll: u64,
	column: u64,

	// Profile.
	profile_path_box: u64,
	profile_name_box: u64,
	performance_combo: u64,
	feature_checks:   [11]u64,
	limit_boxes:      [6]u64,
	profile_boxes:    [15]u64, // mass,caliber,cross,bc,muzzle,gravity,wind,collision,speed_loss,ric_ret,ric_scatter,damage,impact,decal,tracer
	drag_combo:       u64,
	pen_model_combo:  u64,
	pen_point_boxes:  [3][2]u64,
	ric_point_boxes:  [2][2]u64,

	// Material.
	material_path_box: u64,
	material_name_box: u64,
	material_id_box:   u64,
	material_boxes:    [12]u64,
	// rha, hardness, density, softness, critical angle, retention, scatter,
	// overmatch, normalization, spall, exit modifier, nominal thickness

	// Spread.
	pattern_combo:      u64,
	distribution_combo: u64,
	spread_boxes:       [7]u64, // count, inner, outer, radius, roll, jitter, seed

	// Test range.
	origin_boxes:     [3]u64,
	explosion_boxes:  [3]u64, // radius, impulse, fragments
	wind_boxes:       [3]u64,
	budget_boxes:     [2]u64, // traces, active
	los_check:        u64,
	wind_check:       u64,
	range_status_lbl: u64,
	telemetry_lbl:    u64,
	event_log_lbl:    u64,
}

// --- Widget helpers --------------------------------------------------------

@(private)
bell_ui_row :: proc(parent: u64, name: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_hbox == nil do return 0
	style := BELL_ROW_STYLE
	return w.make_hbox(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), &style)
}

@(private)
bell_ui_label :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := BELL_LABEL_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
bell_ui_header :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := BELL_HEADER_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
bell_ui_field_label :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_label == nil do return 0
	style := BELL_FIELD_LABEL_STYLE
	return w.make_label(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style,
	)
}

@(private)
bell_ui_button :: proc(parent: u64, name, text: string, callback: CoreUI.UI_Widget_Pressed) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_button == nil do return 0
	style := BELL_BUTTON_STYLE
	return w.make_button(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style, callback, nil,
	)
}

@(private)
bell_ui_check :: proc(parent: u64, name, text: string, on: bool) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_check_box == nil do return 0
	style := BELL_CHECK_STYLE
	return w.make_check_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style, on,
	)
}

@(private)
bell_ui_text_box :: proc(parent: u64, name, text: string) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_text_box == nil do return 0
	style := BELL_TEXT_BOX_STYLE
	return w.make_text_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), &style, 64,
	)
}

@(private)
bell_ui_combo :: proc(parent: u64, name: string, items: []string, selected: i32) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_combo_box == nil do return 0
	style := BELL_COMBO_STYLE
	values := make([]CoreUI.UI_Widget_String, len(items), context.temp_allocator)
	for text, i in items do values[i] = CoreUI.UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	items_ptr: [^]CoreUI.UI_Widget_String
	if len(values) > 0 do items_ptr = raw_data(values)
	return w.make_combo_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, &style, items_ptr, u32(len(values)), selected,
	)
}

@(private)
bell_ui_set_text :: proc(widget: u64, text: string) {
	w := EXT.widgets
	if w == nil || w.set_text == nil || widget == 0 do return
	w.set_text(w.instance, EXT.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
bell_ui_set_f32 :: proc(widget: u64, value: f32) {
	if widget == 0 do return
	bell_ui_set_text(widget, fmt.tprintf("%.4g", value))
}

@(private)
bell_ui_set_i32 :: proc(widget: u64, value: i64) {
	if widget == 0 do return
	bell_ui_set_text(widget, fmt.tprintf("%d", value))
}

@(private)
bell_ui_get_text :: proc(widget: u64, buf: []u8) -> string {
	w := EXT.widgets
	if w == nil || w.get_text == nil || widget == 0 do return ""
	n := w.get_text(w.instance, EXT.ui_ctx, widget, raw_data(buf), u32(len(buf)))
	if n > u32(len(buf)) do n = u32(len(buf))
	return string(buf[:n])
}

@(private)
bell_ui_read_f32 :: proc(widget: u64, fallback: f32) -> f32 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := strings.trim_space(bell_ui_get_text(widget, buf[:]))
	if len(text) == 0 do return fallback
	if v, ok := strconv.parse_f32(text); ok do return v
	return fallback
}

@(private)
bell_ui_read_i64 :: proc(widget: u64, fallback: i64) -> i64 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := strings.trim_space(bell_ui_get_text(widget, buf[:]))
	if len(text) == 0 do return fallback
	if v, ok := strconv.parse_int(text); ok do return i64(v)
	return fallback
}

@(private)
bell_ui_read_u32 :: proc(widget: u64, fallback: u32) -> u32 {
	v := bell_ui_read_i64(widget, i64(fallback))
	if v < 0 do return fallback
	return u32(v)
}

@(private)
bell_ui_get_checked :: proc(widget: u64, fallback := false) -> bool {
	w := EXT.widgets
	if w == nil || w.get_checked == nil || widget == 0 do return fallback
	return w.get_checked(w.instance, EXT.ui_ctx, widget)
}

@(private)
bell_ui_get_combo :: proc(widget: u64, fallback := i32(0)) -> i32 {
	w := EXT.widgets
	if w == nil || w.get_selected == nil || widget == 0 do return fallback
	return w.get_selected(w.instance, EXT.ui_ctx, widget)
}

@(private)
bell_ui_set_combo :: proc(widget: u64, index: i32) {
	w := EXT.widgets
	if w == nil || w.set_selected == nil || widget == 0 do return
	w.set_selected(w.instance, EXT.ui_ctx, widget, index)
}

// --- Documentation sync ----------------------------------------------------

ballistics_editor_on_docs_changed :: proc() {
	if !EXT.built || EXT.widgets == nil do return
	ballistics_ui_refresh_doc_widgets()
	ballistics_ui_refresh_text()
}

@(private)
ballistics_ui_refresh_doc_widgets :: proc() {
	ui := &EXT.ui
	d := &EXT.profile_doc
	bell_ui_set_text(ui.profile_path_box, profile_doc_path(d))
	bell_ui_set_text(ui.profile_name_box, profile_doc_name(d))
	bell_ui_set_combo(ui.performance_combo, i32(d.performance))
	bell_ui_set_combo(ui.drag_combo, i32(d.drag_model))
	bell_ui_set_combo(ui.pen_model_combo, i32(d.penetration_model))
	for i in 0 ..< 11 {
		// Checkboxes are set through the widget service where available.
		w := EXT.widgets
		if w != nil && w.set_checked != nil && ui.feature_checks[i] != 0 {
			w.set_checked(w.instance, EXT.ui_ctx, ui.feature_checks[i], profile_doc_feature(d, i))
		}
	}
	limits := [?]f32{
		f32(d.limits.max_ricochets),
		f32(d.limits.max_penetrations),
		f32(d.limits.max_impacts),
		f32(d.limits.max_substeps),
		d.limits.max_distance,
		d.limits.max_time,
	}
	for i in 0 ..< len(limits) do bell_ui_set_f32(ui.limit_boxes[i], limits[i])
	profile_vals := [?]f32{
		d.mass, d.caliber_mm, d.cross_section, d.ballistic_coefficient,
		d.muzzle_velocity, d.gravity_scale, d.wind_response, d.collision_radius,
		d.speed_loss_per_mm_rha, d.ricochet_energy_retention, d.ricochet_scatter_deg,
		f32(d.damage_payload), f32(d.impact_effect), f32(d.impact_decal), f32(d.tracer_effect),
	}
	for i in 0 ..< len(profile_vals) do bell_ui_set_f32(ui.profile_boxes[i], profile_vals[i])
	if d.penetration_curve != -1 && int(d.penetration_curve) < d.curve_count {
		curve := &d.curves[int(d.penetration_curve)]
		for i in 0 ..< 3 {
			bell_ui_set_f32(ui.pen_point_boxes[i][0], curve.points[min(i, max(curve.point_count - 1, 0))].x)
			bell_ui_set_f32(ui.pen_point_boxes[i][1], curve.points[min(i, max(curve.point_count - 1, 0))].y)
		}
	}
	if d.ricochet_angle_curve != -1 && int(d.ricochet_angle_curve) < d.curve_count {
		curve := &d.curves[int(d.ricochet_angle_curve)]
		for i in 0 ..< 2 {
			bell_ui_set_f32(ui.ric_point_boxes[i][0], curve.points[min(i, max(curve.point_count - 1, 0))].x)
			bell_ui_set_f32(ui.ric_point_boxes[i][1], curve.points[min(i, max(curve.point_count - 1, 0))].y)
		}
	}

	m := &EXT.material_doc
	bell_ui_set_text(ui.material_path_box, material_doc_path(m))
	bell_ui_set_text(ui.material_name_box, material_doc_name(m))
	bell_ui_set_f32(ui.material_id_box, f32(m.material_id))
	mat_vals := [?]f32{
		m.rha_per_mm, m.hardness, m.density, m.softness, m.critical_angle_deg,
		m.energy_retention, m.scatter_deg, m.overmatch, m.normalization, m.spall,
		m.exit_modifier, m.nominal_thickness_mm,
	}
	for i in 0 ..< len(mat_vals) do bell_ui_set_f32(ui.material_boxes[i], mat_vals[i])

	spread_vals := [?]f32{
		f32(EXT.spread_count), EXT.spread_inner_deg, EXT.spread_outer_deg,
		EXT.spread_radius, EXT.spread_roll_deg, EXT.spread_jitter_deg,
	}
	for i in 0 ..< len(spread_vals) do bell_ui_set_f32(ui.spread_boxes[i], spread_vals[i])
	bell_ui_set_text(ui.spread_boxes[6], fmt.tprintf("%d", EXT.spread_seed))
	bell_ui_set_combo(ui.pattern_combo, i32(EXT.spread_pattern))
	bell_ui_set_combo(ui.distribution_combo, i32(EXT.spread_distribution))
	for i in 0 ..< 3 {
		bell_ui_set_f32(ui.origin_boxes[i], EXT.range_origin[i])
		bell_ui_set_f32(ui.wind_boxes[i], EXT.range_wind[i])
	}
	bell_ui_set_f32(ui.explosion_boxes[0], EXT.range_explosion_radius)
	bell_ui_set_f32(ui.explosion_boxes[1], EXT.range_explosion_impulse)
	bell_ui_set_f32(ui.explosion_boxes[2], f32(EXT.range_fragment_count))
	bell_ui_set_f32(ui.budget_boxes[0], f32(EXT.range_max_traces))
	bell_ui_set_f32(ui.budget_boxes[1], f32(EXT.range_max_active))
}

@(private)
ballistics_ui_refresh_text :: proc() {
	if !EXT.built || EXT.widgets == nil do return
	ui := &EXT.ui
	bell_ui_set_text(ui.range_status_lbl, doc_text(EXT.range_status_buf[:], EXT.range_status_len))
	telemetry := fmt.tprintf(
		"Active %d/%d  groups %d  traces %d/%d  tick %d",
		EXT.budget.active_projectiles, EXT.budget.max_active,
		EXT.budget.active_groups, EXT.budget.traces_this_tick,
		EXT.budget.max_traces_per_tick, EXT.budget.tick,
	)
	bell_ui_set_text(ui.telemetry_lbl, telemetry)
	if EXT.range_has_last_event {
		ev := EXT.range_last_event
		event_line := fmt.tprintf(
			"Last %v: mat %d speed %.1f pen %d ric %d rha %.1fmm",
			ev.kind, ev.material, ev.speed, ev.penetration_count, ev.ricochet_count,
			ev.effective_rha_mm,
		)
		bell_ui_set_text(ui.event_log_lbl, event_line)
	} else {
		bell_ui_set_text(ui.event_log_lbl, "No ballistics events yet.")
	}
}

ballistics_ui_step :: proc() {
	if !EXT.built || EXT.widgets == nil do return
	ballistics_ui_refresh_text()
}

// --- Panel callbacks -------------------------------------------------------

@(private)
bell_read_path :: proc(widget: u64, buf: []u8) -> string {
	buf2: [BALLISTICS_EDITOR_PATH_MAX]u8
	text := strings.trim_space(bell_ui_get_text(widget, buf2[:]))
	n := min(len(text), len(buf) - 1)
	for i in 0 ..< len(buf) do buf[i] = 0
	if n > 0 do copy(buf[:n], transmute([]u8)text[:n])
	return string(buf[:n])
}

@(private)
bell_on_profile_load :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	buf: [BALLISTICS_EDITOR_PATH_MAX]u8
	path := bell_read_path(EXT.ui.profile_path_box, buf[:])
	if len(path) == 0 do return
	if profile_doc_load(&EXT.profile_doc, path) {
		ballistics_editor_on_docs_changed()
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Profile loaded.")
	} else {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Profile load failed.")
	}
}

@(private)
bell_on_profile_save :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	buf: [BALLISTICS_EDITOR_PATH_MAX]u8
	path := bell_read_path(EXT.ui.profile_path_box, buf[:])
	if len(path) == 0 do return
	profile_doc_set_path(&EXT.profile_doc, path)
	if profile_doc_save(&EXT.profile_doc) {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Profile saved.")
	} else {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Profile save failed.")
	}
}

@(private)
bell_on_profile_apply :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.ui
	after := EXT.profile_doc
	buf: [BALLISTICS_EDITOR_PATH_MAX]u8
	path := bell_read_path(ui.profile_path_box, buf[:])
	if len(path) > 0 do profile_doc_set_path(&after, path)
	name_buf: [BALLISTICS_EDITOR_NAME_MAX]u8
	name := strings.trim_space(bell_ui_get_text(ui.profile_name_box, name_buf[:]))
	doc_set_text(after.name[:], &after.name_len, name)
	after.performance = u8(clamp(bell_ui_get_combo(ui.performance_combo, i32(after.performance)), 0, 4))
	after.drag_model = u8(clamp(bell_ui_get_combo(ui.drag_combo, i32(after.drag_model)), 0, 4))
	after.penetration_model = u8(clamp(bell_ui_get_combo(ui.pen_model_combo, i32(after.penetration_model)), 0, 3))
	after.feature_override = true
	mask := u16(0)
	for i in 0 ..< 11 {
		if bell_ui_get_checked(ui.feature_checks[i], profile_doc_feature(&after, i)) {
			mask |= u16(1) << u16(i)
		}
	}
	after.features = mask
	after.limits.max_ricochets = u8(clamp(bell_ui_read_i64(ui.limit_boxes[0], i64(after.limits.max_ricochets)), 0, 255))
	after.limits.max_penetrations = u8(clamp(bell_ui_read_i64(ui.limit_boxes[1], i64(after.limits.max_penetrations)), 0, 255))
	after.limits.max_impacts = u16(clamp(bell_ui_read_i64(ui.limit_boxes[2], i64(after.limits.max_impacts)), 0, 65535))
	after.limits.max_substeps = u8(clamp(bell_ui_read_i64(ui.limit_boxes[3], i64(after.limits.max_substeps)), 0, 255))
	after.limits.max_distance = bell_ui_read_f32(ui.limit_boxes[4], after.limits.max_distance)
	after.limits.max_time = bell_ui_read_f32(ui.limit_boxes[5], after.limits.max_time)
	after.mass = bell_ui_read_f32(ui.profile_boxes[0], after.mass)
	after.caliber_mm = bell_ui_read_f32(ui.profile_boxes[1], after.caliber_mm)
	after.cross_section = bell_ui_read_f32(ui.profile_boxes[2], after.cross_section)
	after.ballistic_coefficient = bell_ui_read_f32(ui.profile_boxes[3], after.ballistic_coefficient)
	after.muzzle_velocity = bell_ui_read_f32(ui.profile_boxes[4], after.muzzle_velocity)
	after.gravity_scale = bell_ui_read_f32(ui.profile_boxes[5], after.gravity_scale)
	after.wind_response = bell_ui_read_f32(ui.profile_boxes[6], after.wind_response)
	after.collision_radius = bell_ui_read_f32(ui.profile_boxes[7], after.collision_radius)
	after.speed_loss_per_mm_rha = bell_ui_read_f32(ui.profile_boxes[8], after.speed_loss_per_mm_rha)
	after.ricochet_energy_retention = bell_ui_read_f32(ui.profile_boxes[9], after.ricochet_energy_retention)
	after.ricochet_scatter_deg = bell_ui_read_f32(ui.profile_boxes[10], after.ricochet_scatter_deg)
	after.damage_payload = u32(max(bell_ui_read_i64(ui.profile_boxes[11], i64(after.damage_payload)), 0))
	after.impact_effect = u32(max(bell_ui_read_i64(ui.profile_boxes[12], i64(after.impact_effect)), 0))
	after.impact_decal = u32(max(bell_ui_read_i64(ui.profile_boxes[13], i64(after.impact_decal)), 0))
	after.tracer_effect = u32(max(bell_ui_read_i64(ui.profile_boxes[14], i64(after.tracer_effect)), 0))
	if after.penetration_curve != -1 && int(after.penetration_curve) < after.curve_count {
		curve := &after.curves[int(after.penetration_curve)]
		if curve.point_count < 3 do curve.point_count = 3
		for i in 0 ..< 3 {
			curve.points[i].x = bell_ui_read_f32(ui.pen_point_boxes[i][0], curve.points[i].x)
			curve.points[i].y = bell_ui_read_f32(ui.pen_point_boxes[i][1], curve.points[i].y)
		}
	}
	if after.ricochet_angle_curve != -1 && int(after.ricochet_angle_curve) < after.curve_count {
		curve := &after.curves[int(after.ricochet_angle_curve)]
		if curve.point_count < 2 do curve.point_count = 2
		for i in 0 ..< 2 {
			curve.points[i].x = bell_ui_read_f32(ui.ric_point_boxes[i][0], curve.points[i].x)
			curve.points[i].y = bell_ui_read_f32(ui.ric_point_boxes[i][1], curve.points[i].y)
		}
	}
	_ = editor_ballistics_apply_profile_doc(after)
	ballistics_editor_on_docs_changed()
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Profile applied.")
}

@(private)
bell_on_material_load :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	buf: [BALLISTICS_EDITOR_PATH_MAX]u8
	path := bell_read_path(EXT.ui.material_path_box, buf[:])
	if len(path) == 0 do return
	if material_doc_load(&EXT.material_doc, path) {
		ballistics_editor_on_docs_changed()
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Material loaded.")
	} else {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Material load failed.")
	}
}

@(private)
bell_on_material_save :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	buf: [BALLISTICS_EDITOR_PATH_MAX]u8
	path := bell_read_path(EXT.ui.material_path_box, buf[:])
	if len(path) == 0 do return
	material_doc_set_path(&EXT.material_doc, path)
	if material_doc_save(&EXT.material_doc) {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Material saved.")
	} else {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Material save failed.")
	}
}

@(private)
bell_on_material_apply :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.ui
	after := EXT.material_doc
	buf: [BALLISTICS_EDITOR_PATH_MAX]u8
	path := bell_read_path(ui.material_path_box, buf[:])
	if len(path) > 0 do material_doc_set_path(&after, path)
	name_buf: [BALLISTICS_EDITOR_NAME_MAX]u8
	name := strings.trim_space(bell_ui_get_text(ui.material_name_box, name_buf[:]))
	doc_set_text(after.name[:], &after.name_len, name)
	after.material_id = bell_ui_read_u32(ui.material_id_box, after.material_id)
	after.rha_per_mm = bell_ui_read_f32(ui.material_boxes[0], after.rha_per_mm)
	after.hardness = bell_ui_read_f32(ui.material_boxes[1], after.hardness)
	after.density = bell_ui_read_f32(ui.material_boxes[2], after.density)
	after.softness = bell_ui_read_f32(ui.material_boxes[3], after.softness)
	after.critical_angle_deg = bell_ui_read_f32(ui.material_boxes[4], after.critical_angle_deg)
	after.energy_retention = bell_ui_read_f32(ui.material_boxes[5], after.energy_retention)
	after.scatter_deg = bell_ui_read_f32(ui.material_boxes[6], after.scatter_deg)
	after.overmatch = bell_ui_read_f32(ui.material_boxes[7], after.overmatch)
	after.normalization = bell_ui_read_f32(ui.material_boxes[8], after.normalization)
	after.spall = bell_ui_read_f32(ui.material_boxes[9], after.spall)
	after.exit_modifier = bell_ui_read_f32(ui.material_boxes[10], after.exit_modifier)
	after.nominal_thickness_mm = bell_ui_read_f32(ui.material_boxes[11], after.nominal_thickness_mm)
	_ = editor_ballistics_apply_material_doc(after)
	ballistics_editor_on_docs_changed()
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Material applied.")
}

@(private)
bell_read_spread :: proc() {
	ui := &EXT.ui
	EXT.spread_pattern = Core.Ballistics_Spread_Pattern(clamp(bell_ui_get_combo(ui.pattern_combo, i32(EXT.spread_pattern)), 0, 8))
	EXT.spread_distribution = Core.Ballistics_Distribution(clamp(bell_ui_get_combo(ui.distribution_combo, i32(EXT.spread_distribution)), 0, 3))
	EXT.spread_count = u16(clamp(bell_ui_read_i64(ui.spread_boxes[0], i64(EXT.spread_count)), 0, Core.BALLISTICS_MAX_SPREAD_COUNT))
	EXT.spread_inner_deg = bell_ui_read_f32(ui.spread_boxes[1], EXT.spread_inner_deg)
	EXT.spread_outer_deg = bell_ui_read_f32(ui.spread_boxes[2], EXT.spread_outer_deg)
	EXT.spread_radius = bell_ui_read_f32(ui.spread_boxes[3], EXT.spread_radius)
	EXT.spread_roll_deg = bell_ui_read_f32(ui.spread_boxes[4], EXT.spread_roll_deg)
	EXT.spread_jitter_deg = bell_ui_read_f32(ui.spread_boxes[5], EXT.spread_jitter_deg)
	seed_value := bell_ui_read_i64(ui.spread_boxes[6], i64(EXT.spread_seed))
	EXT.spread_seed = u64(max(seed_value, i64(1)))
}

@(private)
bell_on_preview_spread :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	bell_read_spread()
	editor_ballistics_refresh_spread_preview()
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Spread preview updated.")
}

@(private)
bell_read_range_settings :: proc() {
	ui := &EXT.ui
	EXT.range_origin = {
		bell_ui_read_f32(ui.origin_boxes[0], EXT.range_origin.x),
		bell_ui_read_f32(ui.origin_boxes[1], EXT.range_origin.y),
		bell_ui_read_f32(ui.origin_boxes[2], EXT.range_origin.z),
	}
	EXT.range_explosion_radius = bell_ui_read_f32(ui.explosion_boxes[0], EXT.range_explosion_radius)
	EXT.range_explosion_impulse = bell_ui_read_f32(ui.explosion_boxes[1], EXT.range_explosion_impulse)
	EXT.range_fragment_count = u16(max(bell_ui_read_i64(ui.explosion_boxes[2], i64(EXT.range_fragment_count)), 0))
	EXT.range_max_traces = bell_ui_read_u32(ui.budget_boxes[0], EXT.range_max_traces)
	EXT.range_max_active = bell_ui_read_u32(ui.budget_boxes[1], EXT.range_max_active)
	EXT.range_line_of_sight = bell_ui_get_checked(ui.los_check, EXT.range_line_of_sight)
	EXT.range_wind_enabled = bell_ui_get_checked(ui.wind_check, EXT.range_wind_enabled)
	EXT.range_wind = {
		bell_ui_read_f32(ui.wind_boxes[0], EXT.range_wind.x),
		bell_ui_read_f32(ui.wind_boxes[1], EXT.range_wind.y),
		bell_ui_read_f32(ui.wind_boxes[2], EXT.range_wind.z),
	}
	editor_ballistics_apply_range_settings()
}

@(private)
bell_on_range_settings :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	bell_read_range_settings()
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Range settings applied.")
}

@(private)
bell_on_range_reset :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	editor_ballistics_range_setup()
}

@(private)
bell_on_fire_trace :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	bell_read_spread()
	bell_read_range_settings()
	_ = editor_ballistics_fire_trace()
}

@(private)
bell_on_fire_spread :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	bell_read_spread()
	bell_read_range_settings()
	_, _ = editor_ballistics_fire_spread()
}

@(private)
bell_on_fire_explosion :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	bell_read_spread()
	bell_read_range_settings()
	_ = editor_ballistics_fire_explosion()
}

@(private)
bell_on_range_step :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	editor_ballistics_step(1.0 / 60.0)
}

@(private)
bell_on_ensure_curves :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	profile_doc_ensure_curves(&EXT.profile_doc)
	profile_doc_refresh_curve_defaults(&EXT.profile_doc)
	ballistics_editor_on_docs_changed()
}

// --- Panel build -----------------------------------------------------------

ballistics_ui_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	EXT.panel = panel
	EXT.ui = {}
	EXT.built = false
	if widgets == nil do return
	w := widgets

	scroll_name := "ballistics.scroll"
	scroll_style := BELL_SCROLL_STYLE
	scroll := w.make_scroll(
		w.instance, ui_ctx, panel, raw_data(scroll_name), u32(len(scroll_name)),
		{8, 8, -8, -8}, &scroll_style,
	)
	if scroll == 0 do scroll = panel
	column_name := "ballistics.column"
	column_style := BELL_COLUMN_STYLE
	column := w.make_vbox(
		w.instance, ui_ctx, scroll, raw_data(column_name), u32(len(column_name)),
		&column_style,
	)
	if column == 0 do column = scroll
	ui := &EXT.ui
	ui.scroll = scroll
	ui.column = column
	EXT.built = true

	// --- Profile ----------------------------------------------------------
	bell_ui_header(column, "ballistics.profile.hdr", "Profile (.bballistic)")
	row := bell_ui_row(column, "ballistics.profile.path.row")
	bell_ui_field_label(row, "ballistics.profile.path.label", "File")
	ui.profile_path_box = bell_ui_text_box(row, "ballistics.profile.path.box", profile_doc_path(&EXT.profile_doc))
	row = bell_ui_row(column, "ballistics.profile.file.buttons")
	bell_ui_button(row, "ballistics.profile.load", "Load", bell_on_profile_load)
	bell_ui_button(row, "ballistics.profile.save", "Save", bell_on_profile_save)

	row = bell_ui_row(column, "ballistics.profile.name.row")
	bell_ui_field_label(row, "ballistics.profile.name.label", "Name")
	ui.profile_name_box = bell_ui_text_box(row, "ballistics.profile.name.box", profile_doc_name(&EXT.profile_doc))
	row = bell_ui_row(column, "ballistics.profile.enums.row")
	bell_ui_field_label(row, "ballistics.profile.perf.label", "Perf")
	ui.performance_combo = bell_ui_combo(row, "ballistics.profile.perf.combo",
		[]string{"Hitscan", "Cheap", "Standard", "Full", "Custom"}, i32(EXT.profile_doc.performance))
	bell_ui_field_label(row, "ballistics.profile.drag.label", "Drag")
	ui.drag_combo = bell_ui_combo(row, "ballistics.profile.drag.combo",
		[]string{"Sphere", "LongRod", "G1", "G7", "Custom"}, i32(EXT.profile_doc.drag_model))
	row = bell_ui_row(column, "ballistics.profile.penmodel.row")
	bell_ui_field_label(row, "ballistics.profile.penmodel.label", "Pen Model")
	ui.pen_model_combo = bell_ui_combo(row, "ballistics.profile.penmodel.combo",
		[]string{"Approx RHA", "Long Rod", "Chemical", "Custom Curve"}, i32(EXT.profile_doc.penetration_model))

	bell_ui_header(column, "ballistics.profile.features.hdr", "Feature Flags")
	for i in 0 ..< 11 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.profile.feat.row.%d", i))
		ui.feature_checks[i] = bell_ui_check(
			row, fmt.tprintf("ballistics.profile.feat.%d", i),
			BALLISTICS_FEATURE_LABELS[i], profile_doc_feature(&EXT.profile_doc, i),
		)
	}

	bell_ui_header(column, "ballistics.profile.limits.hdr", "Limits")
	limit_labels := [6]string{"Max Ricochets", "Max Penetrations", "Max Impacts", "Max Substeps", "Max Distance", "Max Time"}
	limit_vals := [6]f32{
		f32(EXT.profile_doc.limits.max_ricochets), f32(EXT.profile_doc.limits.max_penetrations),
		f32(EXT.profile_doc.limits.max_impacts), f32(EXT.profile_doc.limits.max_substeps),
		EXT.profile_doc.limits.max_distance, EXT.profile_doc.limits.max_time,
	}
	for i in 0 ..< 6 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.profile.limit.row.%d", i))
		bell_ui_field_label(row, fmt.tprintf("ballistics.profile.limit.label.%d", i), limit_labels[i])
		ui.limit_boxes[i] = bell_ui_text_box(row, fmt.tprintf("ballistics.profile.limit.%d", i), fmt.tprintf("%.4g", limit_vals[i]))
	}

	bell_ui_header(column, "ballistics.profile.values.hdr", "Projectile")
	profile_labels := [15]string{
		"Mass", "Caliber mm", "Cross Section", "Ballistic Coef", "Muzzle Velocity",
		"Gravity Scale", "Wind Response", "Collision Radius", "Speed Loss/mm",
		"Ricochet Retain", "Ricochet Scatter", "Damage Payload", "Impact Asset",
		"Decal Asset", "Tracer Asset",
	}
	profile_vals := [15]f32{
		EXT.profile_doc.mass, EXT.profile_doc.caliber_mm, EXT.profile_doc.cross_section,
		EXT.profile_doc.ballistic_coefficient, EXT.profile_doc.muzzle_velocity,
		EXT.profile_doc.gravity_scale, EXT.profile_doc.wind_response, EXT.profile_doc.collision_radius,
		EXT.profile_doc.speed_loss_per_mm_rha, EXT.profile_doc.ricochet_energy_retention,
		EXT.profile_doc.ricochet_scatter_deg, f32(EXT.profile_doc.damage_payload),
		f32(EXT.profile_doc.impact_effect), f32(EXT.profile_doc.impact_decal),
		f32(EXT.profile_doc.tracer_effect),
	}
	for i in 0 ..< 15 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.profile.val.row.%d", i))
		bell_ui_field_label(row, fmt.tprintf("ballistics.profile.val.label.%d", i), profile_labels[i])
		ui.profile_boxes[i] = bell_ui_text_box(row, fmt.tprintf("ballistics.profile.val.%d", i), fmt.tprintf("%.4g", profile_vals[i]))
	}

	bell_ui_header(column, "ballistics.profile.curves.hdr", "Curves")
	row = bell_ui_row(column, "ballistics.profile.curves.buttons")
	bell_ui_button(row, "ballistics.profile.curves.ensure", "Ensure Default Curves", bell_on_ensure_curves)
	for i in 0 ..< 3 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.profile.pen.curve.row.%d", i))
		bell_ui_field_label(row, fmt.tprintf("ballistics.profile.pen.label.%d", i), fmt.tprintf("Pen Pt %d", i))
		ui.pen_point_boxes[i][0] = bell_ui_text_box(row, fmt.tprintf("ballistics.profile.pen.x.%d", i), "0")
		ui.pen_point_boxes[i][1] = bell_ui_text_box(row, fmt.tprintf("ballistics.profile.pen.y.%d", i), "0")
	}
	for i in 0 ..< 2 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.profile.ric.curve.row.%d", i))
		bell_ui_field_label(row, fmt.tprintf("ballistics.profile.ric.label.%d", i), fmt.tprintf("Ric Pt %d", i))
		ui.ric_point_boxes[i][0] = bell_ui_text_box(row, fmt.tprintf("ballistics.profile.ric.x.%d", i), "0")
		ui.ric_point_boxes[i][1] = bell_ui_text_box(row, fmt.tprintf("ballistics.profile.ric.y.%d", i), "0")
	}
	row = bell_ui_row(column, "ballistics.profile.apply.row")
	bell_ui_button(row, "ballistics.profile.apply", "Apply Profile", bell_on_profile_apply)

	// --- Material ---------------------------------------------------------
	bell_ui_header(column, "ballistics.material.hdr", "Material (.barmor)")
	row = bell_ui_row(column, "ballistics.material.path.row")
	bell_ui_field_label(row, "ballistics.material.path.label", "File")
	ui.material_path_box = bell_ui_text_box(row, "ballistics.material.path.box", material_doc_path(&EXT.material_doc))
	row = bell_ui_row(column, "ballistics.material.file.buttons")
	bell_ui_button(row, "ballistics.material.load", "Load", bell_on_material_load)
	bell_ui_button(row, "ballistics.material.save", "Save", bell_on_material_save)
	row = bell_ui_row(column, "ballistics.material.name.row")
	bell_ui_field_label(row, "ballistics.material.name.label", "Name")
	ui.material_name_box = bell_ui_text_box(row, "ballistics.material.name.box", material_doc_name(&EXT.material_doc))
	bell_ui_field_label(row, "ballistics.material.id.label", "ID")
	ui.material_id_box = bell_ui_text_box(row, "ballistics.material.id.box", fmt.tprintf("%d", EXT.material_doc.material_id))

	material_labels := [12]string{
		"RHA/mm", "Hardness", "Density", "Softness", "Crit Angle", "Energy Retain",
		"Scatter", "Overmatch", "Normalization", "Spall", "Exit Mod", "Nominal mm",
	}
	material_vals := [12]f32{
		EXT.material_doc.rha_per_mm, EXT.material_doc.hardness, EXT.material_doc.density,
		EXT.material_doc.softness, EXT.material_doc.critical_angle_deg,
		EXT.material_doc.energy_retention, EXT.material_doc.scatter_deg,
		EXT.material_doc.overmatch, EXT.material_doc.normalization, EXT.material_doc.spall,
		EXT.material_doc.exit_modifier, EXT.material_doc.nominal_thickness_mm,
	}
	for i in 0 ..< 12 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.material.val.row.%d", i))
		bell_ui_field_label(row, fmt.tprintf("ballistics.material.val.label.%d", i), material_labels[i])
		ui.material_boxes[i] = bell_ui_text_box(row, fmt.tprintf("ballistics.material.val.%d", i), fmt.tprintf("%.4g", material_vals[i]))
	}
	row = bell_ui_row(column, "ballistics.material.apply.row")
	bell_ui_button(row, "ballistics.material.apply", "Apply Material", bell_on_material_apply)

	// --- Spread -----------------------------------------------------------
	bell_ui_header(column, "ballistics.spread.hdr", "Spread Pattern")
	row = bell_ui_row(column, "ballistics.spread.pattern.row")
	bell_ui_field_label(row, "ballistics.spread.pattern.label", "Pattern")
	ui.pattern_combo = bell_ui_combo(row, "ballistics.spread.pattern.combo",
		[]string{"Single", "Cone", "Circular", "Ring", "Hemisphere", "Sphere", "Grid", "Star", "Custom"},
		i32(EXT.spread_pattern))
	bell_ui_field_label(row, "ballistics.spread.dist.label", "Dist")
	ui.distribution_combo = bell_ui_combo(row, "ballistics.spread.dist.combo",
		[]string{"Uniform", "Random", "Gaussian", "Stratified"}, i32(EXT.spread_distribution))
	spread_labels := [7]string{"Count", "Inner Deg", "Outer Deg", "Radius", "Roll Deg", "Jitter Deg", "Seed"}
	spread_vals := [7]string{
		fmt.tprintf("%d", EXT.spread_count), fmt.tprintf("%.4g", EXT.spread_inner_deg),
		fmt.tprintf("%.4g", EXT.spread_outer_deg), fmt.tprintf("%.4g", EXT.spread_radius),
		fmt.tprintf("%.4g", EXT.spread_roll_deg), fmt.tprintf("%.4g", EXT.spread_jitter_deg),
		fmt.tprintf("%d", EXT.spread_seed),
	}
	for i in 0 ..< 7 {
		row = bell_ui_row(column, fmt.tprintf("ballistics.spread.row.%d", i))
		bell_ui_field_label(row, fmt.tprintf("ballistics.spread.label.%d", i), spread_labels[i])
		ui.spread_boxes[i] = bell_ui_text_box(row, fmt.tprintf("ballistics.spread.box.%d", i), spread_vals[i])
	}
	row = bell_ui_row(column, "ballistics.spread.preview.row")
	bell_ui_button(row, "ballistics.spread.preview", "Preview Spread", bell_on_preview_spread)

	// --- Test range -------------------------------------------------------
	bell_ui_header(column, "ballistics.range.hdr", "Test Range")
	row = bell_ui_row(column, "ballistics.range.origin.row")
	bell_ui_field_label(row, "ballistics.range.origin.label", "Origin")
	for i in 0 ..< 3 {
		ui.origin_boxes[i] = bell_ui_text_box(row, fmt.tprintf("ballistics.range.origin.%d", i), fmt.tprintf("%.4g", EXT.range_origin[i]))
	}
	row = bell_ui_row(column, "ballistics.range.explosion.row")
	bell_ui_field_label(row, "ballistics.range.radius.label", "Radius")
	ui.explosion_boxes[0] = bell_ui_text_box(row, "ballistics.range.radius.box", fmt.tprintf("%.4g", EXT.range_explosion_radius))
	bell_ui_field_label(row, "ballistics.range.impulse.label", "Impulse")
	ui.explosion_boxes[1] = bell_ui_text_box(row, "ballistics.range.impulse.box", fmt.tprintf("%.4g", EXT.range_explosion_impulse))
	bell_ui_field_label(row, "ballistics.range.frag.label", "Fragments")
	ui.explosion_boxes[2] = bell_ui_text_box(row, "ballistics.range.frag.box", fmt.tprintf("%d", EXT.range_fragment_count))
	row = bell_ui_row(column, "ballistics.range.wind.row")
	ui.wind_check = bell_ui_check(row, "ballistics.range.wind.check", "Wind", EXT.range_wind_enabled)
	ui.los_check = bell_ui_check(row, "ballistics.range.los.check", "Line Of Sight", EXT.range_line_of_sight)
	for i in 0 ..< 3 {
		ui.wind_boxes[i] = bell_ui_text_box(row, fmt.tprintf("ballistics.range.wind.%d", i), fmt.tprintf("%.4g", EXT.range_wind[i]))
	}
	row = bell_ui_row(column, "ballistics.range.budget.row")
	bell_ui_field_label(row, "ballistics.range.traces.label", "Max Traces")
	ui.budget_boxes[0] = bell_ui_text_box(row, "ballistics.range.traces.box", fmt.tprintf("%d", EXT.range_max_traces))
	bell_ui_field_label(row, "ballistics.range.active.label", "Max Active")
	ui.budget_boxes[1] = bell_ui_text_box(row, "ballistics.range.active.box", fmt.tprintf("%d", EXT.range_max_active))
	row = bell_ui_row(column, "ballistics.range.settings.row")
	bell_ui_button(row, "ballistics.range.apply", "Apply Settings", bell_on_range_settings)
	row = bell_ui_row(column, "ballistics.range.actions1")
	bell_ui_button(row, "ballistics.range.reset", "Reset Range", bell_on_range_reset)
	bell_ui_button(row, "ballistics.range.trace", "Fire Trace", bell_on_fire_trace)
	bell_ui_button(row, "ballistics.range.spread", "Spawn Spread", bell_on_fire_spread)
	row = bell_ui_row(column, "ballistics.range.actions2")
	bell_ui_button(row, "ballistics.range.explode", "Explode", bell_on_fire_explosion)
	bell_ui_button(row, "ballistics.range.step", "Step", bell_on_range_step)

	ui.range_status_lbl = bell_ui_label(column, "ballistics.range.status", "Range: idle.")
	ui.telemetry_lbl = bell_ui_label(column, "ballistics.range.telemetry", "Budget: idle.")
	ui.event_log_lbl = bell_ui_label(column, "ballistics.range.event", "No ballistics events yet.")

	ballistics_ui_refresh_doc_widgets()
	ballistics_ui_refresh_text()
}
