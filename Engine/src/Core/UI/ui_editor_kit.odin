// Engine/src/Core/UI/ui_editor_kit.odin
//
// Shared editor-panel widgets, dense styles and text/number helpers. Each
// editor extension and BF_Editor compile this one source against the
// host-owned UI_Widget_Service instead of duplicating style blocks and
// wrapper procedures per DLL.
package UI

import "core:fmt"
import "core:strconv"
import "core:strings"

UI_EDITOR_SCROLL_PAD    :: f32(6)
UI_EDITOR_CONTENT_MIN_W :: f32(160)

// Canonical dense editor styles. Imported by BF_Editor and the extension tools
// so panels share one spacing/height scale.
EDITOR_STYLE_SCROLL: UI_Widget_Style = {
	has_anchors   = true,
	anchors       = {0, 0, 1, 1},
	blank         = true,
	size_flags_h  = UI_SIZE_FILL,
	size_flags_v  = UI_SIZE_FILL,
	shrink_weight = 1,
	clip          = true,
}

EDITOR_STYLE_COLUMN: UI_Widget_Style = {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	min_size       = {UI_EDITOR_CONTENT_MIN_W, 0},
	shrink_weight  = 1,
}

EDITOR_STYLE_LABEL: UI_Widget_Style = {
	no_margin     = true,
	min_size      = {0, 15},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

EDITOR_STYLE_NOTE: UI_Widget_Style = {
	no_margin     = true,
	min_size      = {0, 13},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, clip = true, overrun = 1},
}

EDITOR_STYLE_HEADER: UI_Widget_Style = {
	no_margin     = true,
	min_size      = {0, 16},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 12, valign = 1, clip = true, overrun = 1},
}

EDITOR_STYLE_FIELD_LABEL: UI_Widget_Style = {
	no_margin     = true,
	min_size      = {64, 15},
	shrink_weight = 1,
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

EDITOR_STYLE_AXIS_LABEL: UI_Widget_Style = {
	no_margin     = true,
	min_size      = {14, 15},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, align = 1, clip = true, overrun = 1},
}

EDITOR_STYLE_ROW: UI_Widget_Style = {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	min_size       = {0, 15},
	size_flags_h   = UI_SIZE_FILL,
	shrink_weight  = 1,
}

EDITOR_STYLE_BUTTON: UI_Widget_Style = {
	min_size      = {0, 15},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, clip = true, overrun = 1},
}

EDITOR_STYLE_ROW_BUTTON: UI_Widget_Style = {
	min_size      = {0, 15},
	size_flags_h  = UI_SIZE_FILL | UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

EDITOR_STYLE_TEXT_BOX: UI_Widget_Style = {
	min_size      = {0, 15},
	size_flags_h  = UI_SIZE_FILL | UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11},
}

EDITOR_STYLE_COMBO: UI_Widget_Style = {
	min_size      = {0, 18},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, clip = true, overrun = 1},
}

EDITOR_STYLE_CHECK: UI_Widget_Style = {
	min_size      = {0, 15},
	size_flags_h  = UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 11, clip = true, overrun = 1},
}

// --- widget construction ----------------------------------------------------

ui_editor_make_label :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	style: ^UI_Widget_Style,
	offsets := [4]f32{},
) -> u64 {
	if w == nil || w.make_label == nil do return 0
	return w.make_label(
		w.instance, ctx, parent, raw_data(name), u32(len(name)),
		offsets, raw_data(text), u32(len(text)), style,
	)
}

ui_editor_make_button :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	style: ^UI_Widget_Style,
	callback: UI_Widget_Pressed,
	user: rawptr = nil,
	offsets := [4]f32{},
) -> u64 {
	if w == nil || w.make_button == nil do return 0
	return w.make_button(
		w.instance, ctx, parent, raw_data(name), u32(len(name)),
		offsets, raw_data(text), u32(len(text)), style, callback, user,
	)
}

ui_editor_make_check :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	style: ^UI_Widget_Style,
	on: bool,
	offsets := [4]f32{},
) -> u64 {
	if w == nil || w.make_check_box == nil do return 0
	return w.make_check_box(
		w.instance, ctx, parent, raw_data(name), u32(len(name)),
		offsets, raw_data(text), u32(len(text)), style, on,
	)
}

ui_editor_make_text_box :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	style: ^UI_Widget_Style,
	max_length := i32(64),
	offsets := [4]f32{},
) -> u64 {
	if w == nil || w.make_text_box == nil do return 0
	return w.make_text_box(
		w.instance, ctx, parent, raw_data(name), u32(len(name)),
		offsets, raw_data(text), u32(len(text)), style, max_length,
	)
}

ui_editor_make_combo :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	items: []string,
	selected: i32,
	style: ^UI_Widget_Style,
	offsets := [4]f32{},
) -> u64 {
	if w == nil || w.make_combo_box == nil do return 0
	values: [64]UI_Widget_String
	count := len(items)
	views: []UI_Widget_String
	if count <= len(values) {
		views = values[:count]
	} else {
		views = make([]UI_Widget_String, count, context.temp_allocator)
	}
	for text, i in items {
		views[i] = UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	ptr: [^]UI_Widget_String
	if count > 0 do ptr = raw_data(views)
	return w.make_combo_box(
		w.instance, ctx, parent, raw_data(name), u32(len(name)),
		offsets, style, ptr, u32(count), selected,
	)
}

ui_editor_make_hbox :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	style: ^UI_Widget_Style,
) -> u64 {
	if w == nil || w.make_hbox == nil do return 0
	return w.make_hbox(w.instance, ctx, parent, raw_data(name), u32(len(name)), style)
}

ui_editor_make_vbox :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	style: ^UI_Widget_Style,
) -> u64 {
	if w == nil || w.make_vbox == nil do return 0
	return w.make_vbox(w.instance, ctx, parent, raw_data(name), u32(len(name)), style)
}

ui_editor_make_panel :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	offsets: [4]f32,
	style: ^UI_Widget_Style,
) -> u64 {
	if w == nil || w.make_panel == nil do return 0
	return w.make_panel(
		w.instance, ctx, parent, raw_data(name), u32(len(name)), offsets, style,
	)
}

ui_editor_make_scroll :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	offsets: [4]f32,
	style: ^UI_Widget_Style,
) -> u64 {
	if w == nil || w.make_scroll == nil do return 0
	return w.make_scroll(
		w.instance, ctx, parent, raw_data(name), u32(len(name)), offsets, style,
	)
}

ui_editor_make_slider :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	style: ^UI_Widget_Style,
	opts: ^UI_Slider_Opts,
	offsets := [4]f32{},
) -> u64 {
	if w == nil || w.make_slider == nil do return 0
	return w.make_slider(
		w.instance, ctx, parent, raw_data(name), u32(len(name)),
		offsets, style, opts,
	)
}

// --- styled convenience builders -------------------------------------------

ui_editor_label :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name, text: string,
) -> u64 {
	return ui_editor_make_label(w, ctx, parent, name, text, &EDITOR_STYLE_LABEL)
}

ui_editor_header :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name, text: string,
) -> u64 {
	return ui_editor_make_label(w, ctx, parent, name, text, &EDITOR_STYLE_HEADER)
}

ui_editor_note :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name, text: string,
) -> u64 {
	return ui_editor_make_label(w, ctx, parent, name, text, &EDITOR_STYLE_NOTE)
}

ui_editor_field_label :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name, text: string,
) -> u64 {
	return ui_editor_make_label(w, ctx, parent, name, text, &EDITOR_STYLE_FIELD_LABEL)
}

ui_editor_axis_label :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name, text: string,
) -> u64 {
	return ui_editor_make_label(w, ctx, parent, name, text, &EDITOR_STYLE_AXIS_LABEL)
}

ui_editor_row :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name: string,
) -> u64 {
	return ui_editor_make_hbox(w, ctx, parent, name, &EDITOR_STYLE_ROW)
}

ui_editor_vbox :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, parent: u64, name: string,
) -> u64 {
	return ui_editor_make_vbox(w, ctx, parent, name, &EDITOR_STYLE_ROW)
}

ui_editor_button :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	callback: UI_Widget_Pressed,
	user: rawptr = nil,
	row := false,
) -> u64 {
	style := row ? &EDITOR_STYLE_ROW_BUTTON : &EDITOR_STYLE_BUTTON
	return ui_editor_make_button(w, ctx, parent, name, text, style, callback, user)
}

ui_editor_check :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	on: bool,
) -> u64 {
	return ui_editor_make_check(w, ctx, parent, name, text, &EDITOR_STYLE_CHECK, on)
}

ui_editor_text_box :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name, text: string,
	max_length := i32(64),
) -> u64 {
	return ui_editor_make_text_box(w, ctx, parent, name, text, &EDITOR_STYLE_TEXT_BOX, max_length)
}

ui_editor_combo :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	parent: u64,
	name: string,
	items: []string,
	selected: i32,
) -> u64 {
	return ui_editor_make_combo(w, ctx, parent, name, items, selected, &EDITOR_STYLE_COMBO)
}

// --- value read/write -------------------------------------------------------

ui_editor_set_text :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, text: string) {
	if w == nil || w.set_text == nil || widget == 0 do return
	w.set_text(w.instance, ctx, widget, raw_data(text), u32(len(text)))
}

ui_editor_set_f32 :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, value: f32, format := "%.4g",
) {
	if widget == 0 do return
	buf: [48]u8
	text := fmt.bprintf(buf[:], format, value)
	ui_editor_set_text(w, ctx, widget, text)
}

ui_editor_set_i64 :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, value: i64) {
	if widget == 0 do return
	buf: [32]u8
	text, _ := strconv.write_int(buf[:], value, 10)
	ui_editor_set_text(w, ctx, widget, text)
}

ui_editor_get_text_raw :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, buf: []u8,
) -> string {
	if w == nil || w.get_text == nil || widget == 0 do return ""
	n := w.get_text(w.instance, ctx, widget, raw_data(buf), u32(len(buf)))
	if int(n) > len(buf) do n = u32(len(buf))
	return string(buf[:n])
}

ui_editor_get_text :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, buf: []u8,
) -> string {
	return strings.trim_space(ui_editor_get_text_raw(w, ctx, widget, buf))
}

// ui_editor_set_combo_items replaces a combo box's items from borrowed strings.
// The backing service clones them, so `texts` may be stack-allocated.
ui_editor_set_combo_items :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, texts: []string,
) -> bool {
	if w == nil || w.set_combo_items == nil || widget == 0 do return false
	items: [64]UI_Widget_String
	if len(texts) > len(items) do return false
	for text, i in texts {
		items[i] = UI_Widget_String{ptr = raw_data(text), len = u32(len(text))}
	}
	return w.set_combo_items(w.instance, ctx, widget, &items[0], u32(len(texts)))
}

ui_editor_read_f32 :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, fallback: f32,
) -> f32 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := ui_editor_get_text(w, ctx, widget, buf[:])
	if len(text) == 0 do return fallback
	if v, ok := strconv.parse_f32(text); ok do return v
	return fallback
}

ui_editor_read_i64 :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, fallback: i64,
) -> i64 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := ui_editor_get_text(w, ctx, widget, buf[:])
	if len(text) == 0 do return fallback
	if v, ok := strconv.parse_int(text); ok do return i64(v)
	return fallback
}

ui_editor_read_u32 :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, fallback: u32,
) -> u32 {
	v := ui_editor_read_i64(w, ctx, widget, i64(fallback))
	if v < 0 do return fallback
	return u32(v)
}

ui_editor_get_checked :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, fallback := false,
) -> bool {
	if w == nil || w.get_checked == nil || widget == 0 do return fallback
	return w.get_checked(w.instance, ctx, widget)
}

ui_editor_set_checked :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, on: bool) {
	if w == nil || w.set_checked == nil || widget == 0 do return
	w.set_checked(w.instance, ctx, widget, on)
}

ui_editor_get_combo :: proc(
	w: ^UI_Widget_Service, ctx: rawptr, widget: u64, fallback := i32(0),
) -> i32 {
	if w == nil || w.get_selected == nil || widget == 0 do return fallback
	return w.get_selected(w.instance, ctx, widget)
}

ui_editor_set_combo :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, index: i32) {
	if w == nil || w.set_selected == nil || widget == 0 do return
	w.set_selected(w.instance, ctx, widget, index)
}

ui_editor_get_slider :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64) -> f32 {
	if w == nil || w.get_slider == nil || widget == 0 do return 0
	return w.get_slider(w.instance, ctx, widget)
}

ui_editor_set_slider :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, value: f32) {
	if w == nil || w.set_slider == nil || widget == 0 do return
	w.set_slider(w.instance, ctx, widget, value)
}

ui_editor_set_visible :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, visible: bool) {
	if w == nil || w.set_visible == nil || widget == 0 do return
	w.set_visible(w.instance, ctx, widget, visible)
}

ui_editor_set_enabled :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, enabled: bool) {
	if w == nil || w.set_enabled == nil || widget == 0 do return
	w.set_enabled(w.instance, ctx, widget, enabled)
}

ui_editor_set_tooltip :: proc(w: ^UI_Widget_Service, ctx: rawptr, widget: u64, text: string) {
	if w == nil || w.set_tooltip == nil || widget == 0 do return
	w.set_tooltip(w.instance, ctx, widget, raw_data(text), u32(len(text)))
}

ui_editor_widget_shown :: proc(w: ^UI_Widget_Service, ctx: rawptr, panel: u64) -> bool {
	if panel == 0 do return true
	if w == nil do return true
	if w.get_shown != nil do return w.get_shown(w.instance, ctx, panel)
	if w.get_visible != nil do return w.get_visible(w.instance, ctx, panel)
	return true
}

// ui_editor_fit_column sizes a scroll content column to the visible scroll
// width (down to `min_width`) so rows shrink with the panel instead of
// overflowing a fixed preferred width.
ui_editor_fit_column :: proc(
	w: ^UI_Widget_Service,
	ctx: rawptr,
	scroll, column: u64,
	min_width := UI_EDITOR_CONTENT_MIN_W,
	pad := UI_EDITOR_SCROLL_PAD,
) {
	if w == nil || w.get_rect == nil || w.set_min_size == nil || w.set_max_size == nil {
		return
	}
	if scroll == 0 || column == 0 do return
	rect: [4]f32
	if !w.get_rect(w.instance, ctx, scroll, raw_data(&rect)) do return
	if rect[2] < 1 do return
	width := max(rect[2] - pad * 2, min_width)
	w.set_min_size(w.instance, ctx, column, width, 0)
	w.set_max_size(w.instance, ctx, column, width, 0)
}
