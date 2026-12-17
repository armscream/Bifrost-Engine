// The Foliage Generator panel: species library, parameter inspector, live
// map-free preview on layered overlay slots 3 and baked asset export.
package BF_Foliage

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"

FOLIAGE_PAD :: f32(8)
FOLIAGE_HEADER :: CoreUI.UI_WIDGET_HEADER_HEIGHT
FOLIAGE_PREVIEW_MESH_LAYER :: u32(3)
FOLIAGE_PREVIEW_LINE_LAYER :: u32(3)
FOLIAGE_PREVIEW_MESH_CAP :: 180000
FOLIAGE_PREVIEW_LINE_CAP :: 60000

Foliage_Panel :: enum u8 {
	Presets,
	Inspector,
	Output,
	Diagnostics,
}

FOLIAGE_PANEL_COUNT :: 4

Foliage_Panel_Def :: struct {
	kind:       Foliage_Panel,
	key:        string,
	title:      string,
	menu:       string,
	// Non-empty tab_host registers the page as a tab of an existing editor
	// tool (the Inspector) instead of a standalone dock tool.
	tab_host:   string,
	dock:       CoreEditor.Editor_Dock,
	default_on: bool,
	min_width:  f32,
	build:      CoreEditor.Editor_Tool_Build,
}

@(private)
FOLIAGE_PANEL_DEFS := [FOLIAGE_PANEL_COUNT]Foliage_Panel_Def {
	{
		kind = .Presets, key = "foliage_generator",
		title = "Foliage Generator", menu = "Foliage Generator",
		dock = .Top, default_on = false, min_width = 260,
		build = foliage_build_presets_panel,
	},
	{
		kind = .Inspector, key = "foliage_inspector",
		title = "Foliage Inspector", menu = "Foliage Inspector",
		tab_host = "inspector",
		dock = .Right, default_on = false, min_width = 280,
		build = foliage_build_inspector_panel,
	},
	{
		kind = .Output, key = "foliage_output",
		title = "Foliage Output", menu = "Foliage Output",
		dock = .Bottom, default_on = false, min_width = 280,
		build = foliage_build_output_panel,
	},
	{
		kind = .Diagnostics, key = "foliage_diagnostics",
		title = "Foliage Diagnostics", menu = "Foliage Diagnostics",
		dock = .Bottom, default_on = false, min_width = 240,
		build = foliage_build_diagnostics_panel,
	},
}

@(private)
FOLIAGE_SCROLL_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 1, 1},
	blank       = true,
}

@(private)
FOLIAGE_COLUMN_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 4,
	min_size       = {160, 0},
}

@(private)
FOLIAGE_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin    = true,
	min_size     = {0, 13},
	size_flags_h = CoreUI.UI_SIZE_FILL,
	text         = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
FOLIAGE_GROUP_STYLE := CoreUI.UI_Widget_Style {
	no_margin    = true,
	min_size     = {0, 15},
	size_flags_h = CoreUI.UI_SIZE_FILL,
	text         = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
FOLIAGE_NOTE_STYLE := CoreUI.UI_Widget_Style {
	no_margin    = true,
	min_size     = {0, 11},
	size_flags_h = CoreUI.UI_SIZE_FILL,
	text         = {size = 10, valign = 1, clip = true, overrun = 1},
}

@(private)
FOLIAGE_CONTROL_STYLE := CoreUI.UI_Widget_Style {
	min_size     = {0, 16},
	size_flags_h = CoreUI.UI_SIZE_FILL,
	has_margin   = true,
	margin       = {4, 1, 4, 1},
	text         = {size = 11},
}

@(private)
FOLIAGE_ROW_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 4,
	min_size       = {0, 16},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
}

@(private)
FOLIAGE_ROW_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin = true,
	min_size  = {86, 16},
	text      = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
FOLIAGE_CHECK_STYLE := CoreUI.UI_Widget_Style {
	min_size     = {0, 16},
	size_flags_h = CoreUI.UI_SIZE_FILL,
	has_margin   = true,
	margin       = {0, 0, 0, 0},
	text         = {size = 11},
}

@(private)
FOLIAGE_SLIDER_F32 :: struct {
	widget:  u64,
	readout: u64,
	value:   ^f32,
	format:  string,
}

@(private)
FOLIAGE_SLIDER_U32 :: struct {
	widget:  u64,
	readout: u64,
	value:   ^u32,
	format:  string,
}

@(private)
FOLIAGE_EDITOR_STATE :: struct {
	panels:      [FOLIAGE_PANEL_COUNT]u64,
	initialized: bool,
	built:       bool,
	species:    Foliage_Species,
	generation: Foliage_Generation,
	next_id:    u64,

	float_binds: [dynamic]FOLIAGE_SLIDER_F32,
	uint_binds:  [dynamic]FOLIAGE_SLIDER_U32,

	status_label: u64,
	diag_label:   u64,

	library_combo:  u64,
	library_names:  [dynamic]string,
	library_paths:  [dynamic]string,
	library_last:   i32,
	loaded_path:    string,

	variation_species:   Foliage_Species,
	variation_generation: Foliage_Generation,
	variant_active:      bool,
	variant_index:       u32,
	variant_status_label: u64,
	seed_policy_combo:   u64,
	seed_policy_last:    i32,
	lock_checks:         [FOLIAGE_PARAMETER_COUNT]u64,

	species_name_box:  u64,
	output_name_box:   u64,
	seed_box:          u64,
	profile_combo:     u64,
	profile_last:      i32,
	leaf_rep_combo:    u64,
	leaf_rep_last:     i32,
	output_kind_combo: u64,
	output_kind_last:  i32,
	parts_split_check: u64,
	trunk_reuse_box:   u64,
	branch_reuse_box:  u64,
	modular_leaf_box:  u64,
	modular_leaf_replace_check: u64,
	modular_branch_box: u64,
	modular_trunk_box:  u64,
	preview_lod_combo: u64,
	preview_lod_last:  i32,
	preview_lod:       i32,

	roots_check:      u64,
	write_lods_check: u64,
	preview_check:    u64,
	skeleton_check:   u64,
	sockets_check:    u64,
	constraint_enabled_check: u64,
	constraint_style_combo:   u64,
	constraint_style_last:    i32,

	show_preview:       bool,
	show_skeleton:      bool,
	show_sockets:       bool,
	preview_dirty:      bool,
	buffers_dirty:      bool,
	validation_ok:      bool,
	generation_request: u64,
	preview_mode_owned: bool,
	mode_active:        bool,
	mode_camera_saved:  bool,
	saved_camera_position: [3]f32,
	saved_camera_target:   [3]f32,
	saved_preview_mode:    bool,
	pending_frame:      bool,
	mesh_published: bool,
	line_published: bool,

	preview_mesh_verts: [dynamic]Core.Overlay_Line_Vertex,
	preview_line_verts: [dynamic]Core.Overlay_Line_Vertex,
	mesh_publish_cap:   int,
	line_publish_cap:   int,
}

FOLIAGE_EDITOR: FOLIAGE_EDITOR_STATE

@(private)
foliage_widgets :: proc() -> ^CoreUI.UI_Widget_Service {
	return EXT.widgets
}

foliage_active_species :: proc() -> ^Foliage_Species {
	if FOLIAGE_EDITOR.variant_active do return &FOLIAGE_EDITOR.variation_species
	return &FOLIAGE_EDITOR.species
}

foliage_active_generation :: proc() -> ^Foliage_Generation {
	if FOLIAGE_EDITOR.variant_active do return &FOLIAGE_EDITOR.variation_generation
	return &FOLIAGE_EDITOR.generation
}

@(private)
foliage_clear_generations :: proc() {
	heap := runtime.heap_allocator()
	foliage_generation_free(&FOLIAGE_EDITOR.generation, heap)
	FOLIAGE_EDITOR.generation = {}
	foliage_generation_free(&FOLIAGE_EDITOR.variation_generation, heap)
	FOLIAGE_EDITOR.variation_generation = {}
	FOLIAGE_EDITOR.buffers_dirty = true
}

@(private)
foliage_variant_clear :: proc() {
	allocator := EXT.allocator
	if allocator.procedure == nil do allocator = context.allocator
	FOLIAGE_EDITOR.generation_request += 1
	foliage_jobs_cancel_preview()
	foliage_species_free(&FOLIAGE_EDITOR.variation_species, allocator)
	foliage_generation_free(&FOLIAGE_EDITOR.variation_generation, runtime.heap_allocator())
	FOLIAGE_EDITOR.variation_species = {}
	FOLIAGE_EDITOR.variation_generation = {}
	FOLIAGE_EDITOR.variant_active = false
	FOLIAGE_EDITOR.variant_index = 0
	if FOLIAGE_EDITOR.variant_status_label != 0 {
		foliage_set_text(FOLIAGE_EDITOR.variant_status_label, "")
	}
}

foliage_panel_visible :: proc() -> bool {
	for panel in FOLIAGE_EDITOR.panels {
		if panel == 0 do continue
		if foliage_widget_visible(panel) do return true
	}
	return false
}

// foliage_preview_tool_visible reports the dedicated foliage tool panels. The
// Foliage Inspector lives as a tab of the built-in Inspector, so its page can
// stay shown after the generator tool itself is closed; it must not keep the
// map-free preview mode alive on its own.
foliage_preview_tool_visible :: proc() -> bool {
	for def in FOLIAGE_PANEL_DEFS {
		if def.kind == .Inspector do continue
		panel := FOLIAGE_EDITOR.panels[int(def.kind)]
		if panel == 0 do continue
		if foliage_widget_visible(panel) do return true
	}
	return false
}

@(private)
foliage_widget_visible :: proc(widget: u64) -> bool {
	w := foliage_widgets()
	if w == nil || widget == 0 || EXT.ui_ctx == nil do return false
	if w.api_version >= 43 && w.get_shown != nil {
		return w.get_shown(w.instance, EXT.ui_ctx, widget)
	}
	if w.get_visible == nil do return false
	return w.get_visible(w.instance, EXT.ui_ctx, widget)
}

@(private)
foliage_label :: proc(parent: u64, name, text: string, style: ^CoreUI.UI_Widget_Style) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_label == nil || EXT.ui_ctx == nil do return 0
	return w.make_label(
		w.instance, EXT.ui_ctx, parent,
		raw_data(name), u32(len(name)), {0, 0, 0, 0}, raw_data(text), u32(len(text)), style,
	)
}

@(private)
foliage_panel :: proc(parent: u64, name: string, offsets: [4]f32, style: ^CoreUI.UI_Widget_Style) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_panel == nil || EXT.ui_ctx == nil do return 0
	return w.make_panel(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), offsets, style)
}

@(private)
foliage_scroll :: proc(parent: u64, name: string, offsets: [4]f32, style: ^CoreUI.UI_Widget_Style) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_scroll == nil || EXT.ui_ctx == nil do return 0
	return w.make_scroll(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), offsets, style)
}

@(private)
foliage_vbox :: proc(parent: u64, name: string, style: ^CoreUI.UI_Widget_Style) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_vbox == nil || EXT.ui_ctx == nil do return 0
	return w.make_vbox(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), style)
}

@(private)
foliage_hbox :: proc(parent: u64, name: string, style: ^CoreUI.UI_Widget_Style) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_hbox == nil || EXT.ui_ctx == nil do return 0
	return w.make_hbox(w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)), style)
}

@(private)
foliage_button :: proc(
	parent: u64,
	name, text: string,
	style: ^CoreUI.UI_Widget_Style,
	callback: CoreUI.UI_Widget_Pressed,
) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_button == nil || EXT.ui_ctx == nil do return 0
	return w.make_button(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), style, callback, nil,
	)
}

@(private)
foliage_check :: proc(
	parent: u64,
	name, text: string,
	style: ^CoreUI.UI_Widget_Style,
	on: bool,
) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_check_box == nil || EXT.ui_ctx == nil do return 0
	return w.make_check_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), style, on,
	)
}

@(private)
foliage_text_box :: proc(
	parent: u64,
	name, text: string,
	style: ^CoreUI.UI_Widget_Style,
	max_length: i32,
) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_text_box == nil || EXT.ui_ctx == nil do return 0
	return w.make_text_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)), style, max_length,
	)
}

@(private)
foliage_combo :: proc(
	parent: u64,
	name: string,
	style: ^CoreUI.UI_Widget_Style,
	items: []CoreUI.UI_Widget_String,
	selected: i32,
) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_combo_box == nil || EXT.ui_ctx == nil do return 0
	return w.make_combo_box(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, style, raw_data(items), u32(len(items)), selected,
	)
}

@(private)
foliage_slider :: proc(
	parent: u64,
	name: string,
	style: ^CoreUI.UI_Widget_Style,
	opts: ^CoreUI.UI_Slider_Opts,
) -> u64 {
	w := foliage_widgets()
	if w == nil || w.make_slider == nil || EXT.ui_ctx == nil do return 0
	return w.make_slider(
		w.instance, EXT.ui_ctx, parent, raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, style, opts,
	)
}

@(private)
foliage_tip :: proc(widget: u64, text: string) {
	w := foliage_widgets()
	if w == nil || w.set_tooltip == nil || widget == 0 || EXT.ui_ctx == nil do return
	w.set_tooltip(w.instance, EXT.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
foliage_get_text :: proc(widget: u64, buf: []u8) -> string {
	w := foliage_widgets()
	if w == nil || w.get_text == nil || widget == 0 || EXT.ui_ctx == nil do return ""
	n := w.get_text(w.instance, EXT.ui_ctx, widget, raw_data(buf), u32(len(buf)))
	return string(buf[:n])
}

@(private)
foliage_set_text :: proc(widget: u64, text: string) {
	w := foliage_widgets()
	if w == nil || w.set_text == nil || widget == 0 || EXT.ui_ctx == nil do return
	w.set_text(w.instance, EXT.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
foliage_get_slider :: proc(widget: u64) -> f32 {
	w := foliage_widgets()
	if w == nil || w.get_slider == nil || widget == 0 || EXT.ui_ctx == nil do return 0
	return w.get_slider(w.instance, EXT.ui_ctx, widget)
}

@(private)
foliage_set_slider :: proc(widget: u64, value: f32) {
	w := foliage_widgets()
	if w == nil || w.set_slider == nil || widget == 0 || EXT.ui_ctx == nil do return
	w.set_slider(w.instance, EXT.ui_ctx, widget, value)
}

@(private)
foliage_get_checked :: proc(widget: u64) -> bool {
	w := foliage_widgets()
	if w == nil || w.get_checked == nil || widget == 0 || EXT.ui_ctx == nil do return false
	return w.get_checked(w.instance, EXT.ui_ctx, widget)
}

@(private)
foliage_set_checked :: proc(widget: u64, on: bool) {
	w := foliage_widgets()
	if w == nil || w.set_checked == nil || widget == 0 || EXT.ui_ctx == nil do return
	w.set_checked(w.instance, EXT.ui_ctx, widget, on)
}

@(private)
foliage_get_selected :: proc(widget: u64) -> i32 {
	w := foliage_widgets()
	if w == nil || w.get_selected == nil || widget == 0 || EXT.ui_ctx == nil do return -1
	return w.get_selected(w.instance, EXT.ui_ctx, widget)
}

@(private)
foliage_set_selected :: proc(widget: u64, index: i32) {
	w := foliage_widgets()
	if w == nil || w.set_selected == nil || widget == 0 || EXT.ui_ctx == nil do return
	w.set_selected(w.instance, EXT.ui_ctx, widget, index)
}

@(private)
foliage_focused :: proc() -> u64 {
	w := foliage_widgets()
	if w == nil || w.focused_widget == nil || EXT.ui_ctx == nil do return 0
	return w.focused_widget(w.instance, EXT.ui_ctx)
}

@(private)
foliage_centered_slider_row :: proc(
	parent: u64,
	key, label_text: string,
	opts: CoreUI.UI_Slider_Opts,
	format: string,
	value: ^f32,
) {
	foliage_label(parent, fmt.tprintf("foliage.%s.label", key), label_text, &FOLIAGE_LABEL_STYLE)
	opts_local := opts
	slider := foliage_slider(parent, fmt.tprintf("foliage.%s", key), &FOLIAGE_CONTROL_STYLE, &opts_local)
	readout := foliage_label(parent, fmt.tprintf("foliage.%s.value", key), "", &FOLIAGE_NOTE_STYLE)
	append(&FOLIAGE_EDITOR.float_binds, FOLIAGE_SLIDER_F32 {
		widget = slider, readout = readout, value = value, format = format,
	})
}

@(private)
foliage_uint_slider_row :: proc(
	parent: u64,
	key, label_text: string,
	opts: CoreUI.UI_Slider_Opts,
	format: string,
	value: ^u32,
) {
	foliage_label(parent, fmt.tprintf("foliage.%s.label", key), label_text, &FOLIAGE_LABEL_STYLE)
	opts_local := opts
	slider := foliage_slider(parent, fmt.tprintf("foliage.%s", key), &FOLIAGE_CONTROL_STYLE, &opts_local)
	readout := foliage_label(parent, fmt.tprintf("foliage.%s.value", key), "", &FOLIAGE_NOTE_STYLE)
	append(&FOLIAGE_EDITOR.uint_binds, FOLIAGE_SLIDER_U32 {
		widget = slider, readout = readout, value = value, format = format,
	})
}

@(private)
foliage_curve_editor :: proc(
	parent: u64, key, label_text: string, curve: ^Foliage_Curve,
) {
	if curve == nil do return
	foliage_label(parent, fmt.tprintf("foliage.%s.label", key), label_text, &FOLIAGE_LABEL_STYLE)
	for row_index in 0 ..< 2 {
		row := foliage_hbox(parent, fmt.tprintf("foliage.%s.row.%d", key, row_index), &FOLIAGE_ROW_STYLE)
		for slot in 0 ..< 4 {
			point := row_index * 4 + slot
			opts := CoreUI.UI_Slider_Opts {
				min = 0, max = 2, value = curve.points[point], step = 0.01,
			}
			slider := foliage_slider(
				row, fmt.tprintf("foliage.%s.%d", key, point), &FOLIAGE_CONTROL_STYLE, &opts,
			)
			foliage_tip(slider, "Curve profile sample: 0 = base, 7 = tip. 1.0 is neutral.")
			append(&FOLIAGE_EDITOR.float_binds, FOLIAGE_SLIDER_F32 {
				widget = slider, readout = 0, value = &curve.points[point], format = "%.2f",
			})
		}
	}
}

@(private)
foliage_labeled_text :: proc(
	parent: u64, key, label_text, initial: string, max_length: i32,
) -> u64 {
	row := foliage_hbox(parent, fmt.tprintf("foliage.%s.row", key), &FOLIAGE_ROW_STYLE)
	foliage_label(row, fmt.tprintf("foliage.%s.label", key), label_text, &FOLIAGE_ROW_LABEL_STYLE)
	return foliage_text_box(row, fmt.tprintf("foliage.%s.box", key), initial, &FOLIAGE_CONTROL_STYLE, max_length)
}

@(private)
foliage_combo_items :: proc(names: []string, items: []CoreUI.UI_Widget_String) {
	for name, i in names {
		items[i] = CoreUI.UI_Widget_String{ptr = raw_data(name), len = u32(len(name))}
	}
}

@(private)
foliage_combo_strings :: proc(names: []string) -> [dynamic]CoreUI.UI_Widget_String {
	items := make([dynamic]CoreUI.UI_Widget_String, 0, len(names), context.temp_allocator)
	for name in names {
		append(&items, CoreUI.UI_Widget_String{ptr = raw_data(name), len = u32(len(name))})
	}
	return items
}

@(private)
foliage_set_owned :: proc(target: ^string, value: string, allocator: mem.Allocator) {
	if len(target^) > 0 do delete(target^, allocator)
	target^ = ""
	if len(value) > 0 do target^ = strings.clone(value, allocator)
}

@(private)
foliage_project_root :: proc(allocator: mem.Allocator) -> (string, bool) {
	exe_dir, dir_err := os.get_executable_directory(allocator)
	if dir_err != nil do return "", false
	root, root_err := filepath.join({exe_dir, "..", ".."}, allocator)
	if root_err != nil do return "", false
	cleaned, clean_err := filepath.clean(root, allocator)
	if clean_err != nil do return root, true
	return cleaned, true
}

@(private)
foliage_asset_root :: proc(allocator: mem.Allocator) -> (string, bool) {
	if EXT.settings != nil && len(EXT.settings.asset_root_absolute) > 0 {
		cleaned, err := filepath.clean(EXT.settings.asset_root_absolute, allocator)
		if err == nil do return cleaned, true
		return strings.clone(EXT.settings.asset_root_absolute, allocator), true
	}
	root, ok := foliage_project_root(allocator)
	if !ok do return "", false
	asset_root := "import"
	if EXT.settings != nil && len(EXT.settings.asset_root) > 0 {
		asset_root = EXT.settings.asset_root
	}
	joined, join_err := filepath.join({root, asset_root}, allocator)
	if join_err != nil do return "", false
	return joined, true
}

@(private)
foliage_species_dir :: proc(allocator: mem.Allocator) -> (string, bool) {
	root, ok := foliage_project_root(allocator)
	if !ok do return "", false
	dir, join_err := filepath.join({root, "assets", "foliage", "species"}, allocator)
	if join_err != nil do return "", false
	return dir, true
}

@(private)
foliage_safe_stem :: proc(name: string, allocator: mem.Allocator) -> string {
	buf: [dynamic]u8
	defer delete(buf)
	for i in 0 ..< len(name) {
		c := name[i]
		if c >= 'A' && c <= 'Z' do c += 'a' - 'A'
		if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' {
			append(&buf, c)
		} else if c == ' ' || c == '.' || c == '/' || c == '\\' {
			if len(buf) > 0 && buf[len(buf) - 1] != '_' do append(&buf, '_')
		}
	}
	if len(buf) == 0 do return strings.clone("foliage", allocator)
	return strings.clone(string(buf[:]), allocator)
}

@(private)
foliage_library_free :: proc(allocator: mem.Allocator) {
	for name in FOLIAGE_EDITOR.library_names {
		if len(name) > 0 do delete(name, allocator)
	}
	for path in FOLIAGE_EDITOR.library_paths {
		if len(path) > 0 do delete(path, allocator)
	}
	FOLIAGE_EDITOR.library_names = nil
	FOLIAGE_EDITOR.library_paths = nil
}

@(private)
foliage_library_sort :: proc() {
	for i in 1 ..< len(FOLIAGE_EDITOR.library_names) {
		j := i
		for j > 0 && strings.compare(FOLIAGE_EDITOR.library_names[j - 1], FOLIAGE_EDITOR.library_names[j]) > 0 {
			FOLIAGE_EDITOR.library_names[j - 1], FOLIAGE_EDITOR.library_names[j] =
				FOLIAGE_EDITOR.library_names[j], FOLIAGE_EDITOR.library_names[j - 1]
			FOLIAGE_EDITOR.library_paths[j - 1], FOLIAGE_EDITOR.library_paths[j] =
				FOLIAGE_EDITOR.library_paths[j], FOLIAGE_EDITOR.library_paths[j - 1]
			j -= 1
		}
	}
}

@(private)
foliage_refresh_library :: proc() {
	allocator := EXT.allocator
	if allocator.procedure == nil do allocator = context.allocator
	foliage_library_free(allocator)
	FOLIAGE_EDITOR.library_names = make([dynamic]string, 0, 8, allocator)
	FOLIAGE_EDITOR.library_paths = make([dynamic]string, 0, 8, allocator)

	dir, ok := foliage_species_dir(allocator)
	if ok {
		defer delete(dir, allocator)
		entries, read_err := os.read_all_directory_by_path(dir, allocator)
		if read_err == nil {
			defer {
				for entry in entries do os.file_info_delete(entry, allocator)
				delete(entries, allocator)
			}
			for entry in entries {
				if entry.type != .Regular do continue
				if !strings.has_suffix(entry.name, ".bspecies") do continue
				stem := strings.clone(entry.name[:len(entry.name) - len(".bspecies")], allocator)
				full, join_err := filepath.join({dir, entry.name}, allocator)
				if join_err != nil {
					delete(stem, allocator)
					continue
				}
				append(&FOLIAGE_EDITOR.library_names, stem)
				append(&FOLIAGE_EDITOR.library_paths, full)
			}
		}
	}
	foliage_library_sort()
	if FOLIAGE_EDITOR.library_combo != 0 {
		items := foliage_combo_strings(FOLIAGE_EDITOR.library_names[:])
		w := foliage_widgets()
		if w != nil && w.set_combo_items != nil && EXT.ui_ctx != nil {
			w.set_combo_items(
				w.instance, EXT.ui_ctx, FOLIAGE_EDITOR.library_combo,
				raw_data(items), u32(len(items)),
			)
		}
		selected: i32 = -1
		if len(FOLIAGE_EDITOR.loaded_path) > 0 {
			for path, index in FOLIAGE_EDITOR.library_paths {
				if path == FOLIAGE_EDITOR.loaded_path {
					selected = i32(index)
					break
				}
			}
		}
		foliage_set_selected(FOLIAGE_EDITOR.library_combo, selected)
		FOLIAGE_EDITOR.library_last = selected
	}
}

@(private)
foliage_controls_from_species :: proc() {
	species := &FOLIAGE_EDITOR.species
	for &bind in FOLIAGE_EDITOR.float_binds {
		foliage_set_slider(bind.widget, bind.value^)
	}
	for &bind in FOLIAGE_EDITOR.uint_binds {
		foliage_set_slider(bind.widget, f32(bind.value^))
	}
	if FOLIAGE_EDITOR.species_name_box != 0 do foliage_set_text(FOLIAGE_EDITOR.species_name_box, species.name)
	if FOLIAGE_EDITOR.output_name_box != 0 do foliage_set_text(FOLIAGE_EDITOR.output_name_box, species.output.name)
	if FOLIAGE_EDITOR.seed_box != 0 {
		seed_text := fmt.tprintf("%v", species.seed)
		foliage_set_text(FOLIAGE_EDITOR.seed_box, seed_text)
	}
	if FOLIAGE_EDITOR.profile_combo != 0 {
		FOLIAGE_EDITOR.profile_last = i32(species.generator)
		foliage_set_selected(FOLIAGE_EDITOR.profile_combo, FOLIAGE_EDITOR.profile_last)
	}
	if FOLIAGE_EDITOR.leaf_rep_combo != 0 {
		FOLIAGE_EDITOR.leaf_rep_last = i32(species.foliage.representation)
		foliage_set_selected(FOLIAGE_EDITOR.leaf_rep_combo, FOLIAGE_EDITOR.leaf_rep_last)
	}
	if FOLIAGE_EDITOR.output_kind_combo != 0 {
		FOLIAGE_EDITOR.output_kind_last = i32(species.output.kind)
		foliage_set_selected(FOLIAGE_EDITOR.output_kind_combo, FOLIAGE_EDITOR.output_kind_last)
	}
	if FOLIAGE_EDITOR.seed_policy_combo != 0 {
		FOLIAGE_EDITOR.seed_policy_last = i32(species.seed_policy)
		foliage_set_selected(FOLIAGE_EDITOR.seed_policy_combo, FOLIAGE_EDITOR.seed_policy_last)
	}
	for param in 0 ..< FOLIAGE_PARAMETER_COUNT {
		if FOLIAGE_EDITOR.lock_checks[param] == 0 do continue
		foliage_set_checked(
			FOLIAGE_EDITOR.lock_checks[param],
			Foliage_Parameter(param) in species.variation.locks,
		)
	}
	if FOLIAGE_EDITOR.parts_split_check != 0 {
		foliage_set_checked(FOLIAGE_EDITOR.parts_split_check, species.parts.separate_trunk_branches)
	}
	if FOLIAGE_EDITOR.trunk_reuse_box != 0 {
		foliage_set_text(FOLIAGE_EDITOR.trunk_reuse_box, species.parts.trunk_reuse.source)
	}
	if FOLIAGE_EDITOR.branch_reuse_box != 0 {
		foliage_set_text(FOLIAGE_EDITOR.branch_reuse_box, species.parts.branch_reuse.source)
	}
	leaf_modular := foliage_modular_find_kind(species, .Leaf_Cluster)
	if FOLIAGE_EDITOR.modular_leaf_box != 0 {
		source := ""
		if leaf_modular >= 0 do source = species.modular.attachments[leaf_modular].asset.source
		foliage_set_text(FOLIAGE_EDITOR.modular_leaf_box, source)
	}
	if FOLIAGE_EDITOR.modular_leaf_replace_check != 0 {
		replace := true
		if leaf_modular >= 0 do replace = species.modular.attachments[leaf_modular].replace_procedural
		foliage_set_checked(FOLIAGE_EDITOR.modular_leaf_replace_check, replace)
	}
	if FOLIAGE_EDITOR.modular_branch_box != 0 {
		source := ""
		if index := foliage_modular_find_kind(species, .Branch_Tip); index >= 0 {
			source = species.modular.attachments[index].asset.source
		}
		foliage_set_text(FOLIAGE_EDITOR.modular_branch_box, source)
	}
	if FOLIAGE_EDITOR.modular_trunk_box != 0 {
		source := ""
		if index := foliage_modular_find_kind(species, .Trunk_Top); index >= 0 {
			source = species.modular.attachments[index].asset.source
		}
		foliage_set_text(FOLIAGE_EDITOR.modular_trunk_box, source)
	}
	if FOLIAGE_EDITOR.sockets_check != 0 {
		foliage_set_checked(FOLIAGE_EDITOR.sockets_check, FOLIAGE_EDITOR.show_sockets)
	}
	if FOLIAGE_EDITOR.constraint_enabled_check != 0 {
		foliage_set_checked(FOLIAGE_EDITOR.constraint_enabled_check, species.constraints.enabled)
	}
	if FOLIAGE_EDITOR.constraint_style_combo != 0 {
		FOLIAGE_EDITOR.constraint_style_last = i32(species.constraints.bone_style)
		foliage_set_selected(FOLIAGE_EDITOR.constraint_style_combo, FOLIAGE_EDITOR.constraint_style_last)
	}
	if FOLIAGE_EDITOR.roots_check != 0 do foliage_set_checked(FOLIAGE_EDITOR.roots_check, species.roots.enabled)
	if FOLIAGE_EDITOR.write_lods_check != 0 do foliage_set_checked(FOLIAGE_EDITOR.write_lods_check, species.output.write_lods)
	if FOLIAGE_EDITOR.preview_lod_combo != 0 {
		FOLIAGE_EDITOR.preview_lod = 0
		FOLIAGE_EDITOR.preview_lod_last = 0
		foliage_set_selected(FOLIAGE_EDITOR.preview_lod_combo, 0)
	}
	FOLIAGE_EDITOR.preview_dirty = true
	if FOLIAGE_EDITOR.mode_active do FOLIAGE_EDITOR.pending_frame = true
}

@(private)
foliage_clear_preview_publish :: proc() {
	renderer := EXT.renderer
	if renderer == nil do return
	if FOLIAGE_EDITOR.mesh_published && renderer.overlay_layer_mesh_clear != nil {
		renderer.overlay_layer_mesh_clear(FOLIAGE_PREVIEW_MESH_LAYER)
	}
	if FOLIAGE_EDITOR.line_published && renderer.overlay_layer_lines_clear != nil {
		renderer.overlay_layer_lines_clear(FOLIAGE_PREVIEW_LINE_LAYER)
	}
	FOLIAGE_EDITOR.mesh_published = false
	FOLIAGE_EDITOR.line_published = false
}

@(private)
foliage_preview_bounds :: proc() -> (bounds_min, bounds_max: [3]f32) {
	generation := foliage_active_generation()
	if generation.ok && generation.bounds_max.x > generation.bounds_min.x &&
	   generation.bounds_max.y > generation.bounds_min.y &&
	   generation.bounds_max.z > generation.bounds_min.z {
		return generation.bounds_min, generation.bounds_max
	}
	species := foliage_active_species()
	height := max(species.trunk.height, f32(0.5))
	radius := max(species.trunk.radius * 2.0, height * 0.3)
	return {-radius, 0, -radius}, {radius, height, radius}
}

@(private)
foliage_reframe_camera :: proc() {
	ep := EXT.ep
	if ep == nil || ep.frame_bounds == nil do return
	bounds_min, bounds_max := foliage_preview_bounds()
	size := [3]f32{
		bounds_max.x - bounds_min.x,
		bounds_max.y - bounds_min.y,
		bounds_max.z - bounds_min.z,
	}
	margin := max(max(size.x, size.y, size.z) * 0.06, f32(0.05))
	bounds_min = {bounds_min.x - margin, bounds_min.y - margin, bounds_min.z - margin}
	bounds_max = {bounds_max.x + margin, bounds_max.y + margin, bounds_max.z + margin}
	_ = ep.frame_bounds(ep.instance, bounds_min, bounds_max)
	FOLIAGE_EDITOR.pending_frame = false
}

@(private)
foliage_append_ground_plane :: proc(bounds_min, bounds_max: [3]f32) {
	extent := max(abs(bounds_min.x), abs(bounds_max.x), abs(bounds_min.z), abs(bounds_max.z), f32(1.5)) * 1.25
	cells := 10
	step := (extent * 2.0) / f32(cells)
	color_a := [4]f32{0.16, 0.19, 0.14, 1}
	color_b := [4]f32{0.19, 0.23, 0.16, 1}
	for z in 0 ..< cells {
		for x in 0 ..< cells {
			x0 := -extent + f32(x) * step
			x1 := x0 + step
			z0 := -extent + f32(z) * step
			z1 := z0 + step
			color := color_a
			if ((x + z) & 1) == 1 do color = color_b
			p00 := [3]f32{x0, 0, z0}
			p10 := [3]f32{x1, 0, z0}
			p01 := [3]f32{x0, 0, z1}
			p11 := [3]f32{x1, 0, z1}
			append(&FOLIAGE_EDITOR.preview_mesh_verts,
				Core.Overlay_Line_Vertex{position = p00, color = color},
				Core.Overlay_Line_Vertex{position = p10, color = color},
				Core.Overlay_Line_Vertex{position = p11, color = color},
				Core.Overlay_Line_Vertex{position = p00, color = color},
				Core.Overlay_Line_Vertex{position = p11, color = color},
				Core.Overlay_Line_Vertex{position = p01, color = color},
			)
		}
	}
}

@(private)
foliage_enter_viewport_mode :: proc() {
	if FOLIAGE_EDITOR.mode_active do return
	ep := EXT.ep
	if ep != nil && ep.preview_mode != nil {
		FOLIAGE_EDITOR.saved_preview_mode = ep.preview_mode(ep.instance)
	}
	if ep != nil && ep.get_camera_pose != nil && ep.api_version >= 22 {
		position, target: [3]f32
		if ep.get_camera_pose(ep.instance, &position, &target) {
			FOLIAGE_EDITOR.saved_camera_position = position
			FOLIAGE_EDITOR.saved_camera_target = target
			FOLIAGE_EDITOR.mode_camera_saved = true
		}
	}
	if ep != nil && ep.set_preview_mode != nil {
		if ep.set_preview_mode(ep.instance, true) do FOLIAGE_EDITOR.preview_mode_owned = true
	}
	FOLIAGE_EDITOR.mode_active = true
	FOLIAGE_EDITOR.pending_frame = true
	FOLIAGE_EDITOR.preview_dirty = true
}

@(private)
foliage_exit_viewport_mode :: proc() {
	if !FOLIAGE_EDITOR.mode_active do return
	foliage_clear_preview_publish()
	ep := EXT.ep
	if ep != nil {
		if FOLIAGE_EDITOR.mode_camera_saved && ep.set_camera_pose != nil {
			_ = ep.set_camera_pose(
				ep.instance,
				FOLIAGE_EDITOR.saved_camera_position,
				FOLIAGE_EDITOR.saved_camera_target,
			)
		}
		if FOLIAGE_EDITOR.preview_mode_owned && ep.set_preview_mode != nil {
			_ = ep.set_preview_mode(ep.instance, FOLIAGE_EDITOR.saved_preview_mode)
		}
	}
	FOLIAGE_EDITOR.preview_mode_owned = false
	FOLIAGE_EDITOR.mode_active = false
	FOLIAGE_EDITOR.mode_camera_saved = false
	FOLIAGE_EDITOR.saved_preview_mode = false
	FOLIAGE_EDITOR.pending_frame = false
}

@(private)
foliage_rebuild_preview_buffers :: proc() {
	clear(&FOLIAGE_EDITOR.preview_mesh_verts)
	clear(&FOLIAGE_EDITOR.preview_line_verts)
	FOLIAGE_EDITOR.buffers_dirty = false
	bounds_min, bounds_max := foliage_preview_bounds()
	foliage_append_ground_plane(bounds_min, bounds_max)
	generation := foliage_active_generation()
	if !generation.ok || len(generation.lods) == 0 do return
	lod_index := int(clamp(FOLIAGE_EDITOR.preview_lod, 0, i32(len(generation.lods) - 1)))
	lod := &generation.lods[lod_index]

	mesh_cap := FOLIAGE_PREVIEW_MESH_CAP
	if len(FOLIAGE_EDITOR.preview_mesh_verts) == 0 && FOLIAGE_EDITOR.mesh_publish_cap > 0 {
		mesh_cap = FOLIAGE_EDITOR.mesh_publish_cap
	}
	for &submesh in lod.submeshes {
		for index in submesh.indices {
			if int(index) >= len(submesh.vertices) do continue
			if len(FOLIAGE_EDITOR.preview_mesh_verts) + 1 > mesh_cap do break
			vertex := submesh.vertices[int(index)]
			append(&FOLIAGE_EDITOR.preview_mesh_verts, Core.Overlay_Line_Vertex {
				position = vertex.position,
				color    = vertex.color,
			})
		}
		if len(FOLIAGE_EDITOR.preview_mesh_verts) >= mesh_cap do break
	}

	line_cap := FOLIAGE_PREVIEW_LINE_CAP
	depth_limit := foliage_lod_depth_limit(
		foliage_active_species(), &generation.skeleton, u32(lod_index),
	)
	for &segment in generation.skeleton.segments {
		if !foliage_lod_segment_included(&segment, u32(lod_index), depth_limit) do continue
		if len(FOLIAGE_EDITOR.preview_line_verts) + 2 > line_cap do break
		color := [4]f32{1.2, 0.85, 0.45, 1}
		switch segment.kind {
		case .Trunk: color = {1.2, 0.78, 0.35, 1}
		case .Branch: color = {1.0, 0.95, 0.55, 1}
		case .Root: color = {0.75, 0.55, 0.35, 1}
		}
		append(&FOLIAGE_EDITOR.preview_line_verts,
			Core.Overlay_Line_Vertex{position = segment.start, color = color},
			Core.Overlay_Line_Vertex{position = segment.end, color = color},
		)
	}
	if FOLIAGE_EDITOR.show_sockets {
		for &socket in generation.sockets {
			if len(FOLIAGE_EDITOR.preview_line_verts) + 6 > line_cap do break
			origin, x, y, z := foliage_socket_basis(&socket)
			length := f32(0.18)
			if socket.kind == .Leaf_Cluster do length = 0.10
			append(&FOLIAGE_EDITOR.preview_line_verts,
				Core.Overlay_Line_Vertex{position = origin, color = {1.6, 0.3, 0.3, 1}},
				Core.Overlay_Line_Vertex{position = foliage_vec_add(origin, foliage_vec_scale(x, length)), color = {1.6, 0.3, 0.3, 1}},
				Core.Overlay_Line_Vertex{position = origin, color = {0.3, 1.6, 0.3, 1}},
				Core.Overlay_Line_Vertex{position = foliage_vec_add(origin, foliage_vec_scale(y, length)), color = {0.3, 1.6, 0.3, 1}},
				Core.Overlay_Line_Vertex{position = origin, color = {0.3, 0.6, 1.9, 1}},
				Core.Overlay_Line_Vertex{position = foliage_vec_add(origin, foliage_vec_scale(z, length)), color = {0.3, 0.6, 1.9, 1}},
			)
		}
	}
}

@(private)
foliage_clamp_preview_lod :: proc() {
	generation := foliage_active_generation()
	if FOLIAGE_EDITOR.preview_lod >= i32(len(generation.lods)) {
		FOLIAGE_EDITOR.preview_lod = max(i32(len(generation.lods)) - 1, 0)
		if FOLIAGE_EDITOR.preview_lod_combo != 0 {
			foliage_set_selected(FOLIAGE_EDITOR.preview_lod_combo, FOLIAGE_EDITOR.preview_lod)
			FOLIAGE_EDITOR.preview_lod_last = FOLIAGE_EDITOR.preview_lod
		}
	}
}

@(private)
foliage_update_generation_status :: proc(species: ^Foliage_Species, generation: ^Foliage_Generation) {
	if FOLIAGE_EDITOR.status_label == 0 do return
	if species == nil || generation == nil || !generation.ok {
		foliage_set_text(FOLIAGE_EDITOR.status_label, "Foliage: no geometry")
		return
	}
	stats := &generation.stats
	text := fmt.tprintf(
		"Foliage %s: %d seg, %d branches, %d anchors, %d sockets | LOD0 %d v / %d tri | %.1f ms, %.1f KB",
		foliage_profile_name(species.generator),
		stats.segments, stats.branches, stats.anchors, stats.sockets,
		stats.lod_vertices[0], stats.lod_triangles[0],
		f32(stats.generation_ns) / 1.0e6,
		f32(stats.memory_bytes) / 1024.0,
	)
	if stats.modular_attached > 0 || stats.modular_fallback > 0 {
		text = fmt.tprintf(
			"%s | modular %d attached, %d fallback",
			text, stats.modular_attached, stats.modular_fallback,
		)
	}
	if generation.truncated_segments || generation.truncated_branches ||
	   generation.truncated_leaves || generation.truncated_sockets ||
	   generation.truncated_vertices || generation.truncated_triangles {
		text = fmt.tprintf("%s (truncated by limits)", text)
	}
	foliage_set_text(FOLIAGE_EDITOR.status_label, text)
}

@(private)
foliage_preview_finish :: proc(job: ^Foliage_Job) {
	heap := runtime.heap_allocator()
	gen := job.generation
	job.generation = {}
	job.have_generation = false
	if job.request_id != FOLIAGE_EDITOR.generation_request || job.cancelled || gen.cancelled {
		foliage_generation_free(&gen, heap)
		return
	}
	target := &FOLIAGE_EDITOR.generation
	if job.variant_active do target = &FOLIAGE_EDITOR.variation_generation
	foliage_generation_free(target, heap)
	target^ = gen
	foliage_clamp_preview_lod()
	foliage_update_generation_status(&job.species, target)
	FOLIAGE_EDITOR.buffers_dirty = true
}

@(private)
foliage_bake_finish :: proc(job: ^Foliage_Job) {
	heap := runtime.heap_allocator()
	result := job.bake_result
	job.bake_result = {}
	job.have_bake = false
	defer foliage_bake_result_free(&result, heap)
	if job.cancelled || result.message == "cancelled" {
		foliage_log("foliage: bake cancelled\n", reveal = true)
		return
	}
	if !result.ok {
		foliage_log(fmt.tprintf("foliage: bake failed: %s\n", result.message), reveal = true)
		return
	}
	if job.bake.split {
		trunk_info := result.trunk_model_path
		if result.trunk_reused {
			trunk_info = fmt.tprintf("reused %s", result.trunk_reuse_source)
		}
		branch_info := result.branch_model_path
		if result.branch_reused {
			branch_info = fmt.tprintf("reused %s", result.branch_reuse_source)
		}
		foliage_log(
			fmt.tprintf(
				"foliage: baked %s split (%d v, %d tri, %d LODs, %d materials, %d bones) trunk=%s branch=%s\n",
				job.bake.stem, result.vertex_count, result.triangle_count, result.lod_count,
				result.material_count, result.joint_count, trunk_info, branch_info,
			),
			reveal = true,
		)
	} else {
		foliage_log(
			fmt.tprintf(
				"foliage: baked %s (%d v, %d tri, %d LODs, %d materials, %d bones) -> %s\n",
				job.bake.stem, result.vertex_count, result.triangle_count, result.lod_count,
				result.material_count, result.joint_count, result.model_path,
			),
			reveal = true,
		)
	}
	foliage_apply_baked_lod_profile(
		&job.species,
		job.bake.model_source, job.bake.trunk_model_source, job.bake.branch_model_source,
		&result, job.bake.split,
	)
	refreshed := false
	if ep := EXT.ep; ep != nil && ep.api_version >= 19 && ep.refresh_asset_browser != nil {
		refreshed = ep.refresh_asset_browser(ep.instance)
	}
	if !refreshed do foliage_log("foliage: use Asset Browser Refresh to see the new model\n")
}

@(private)
foliage_validate_and_report :: proc() {
	allocator := EXT.allocator
	if allocator.procedure == nil do allocator = context.allocator
	heap := runtime.heap_allocator()
	validation := foliage_species_validate(&FOLIAGE_EDITOR.species, allocator)
	defer foliage_validation_free(&validation, allocator)

	builder: strings.Builder
	defer strings.builder_destroy(&builder)
	for &diag in validation.diagnostics {
		if diag.severity == .Info do continue
		if strings.builder_len(builder) > 0 do strings.write_string(&builder, "; ")
		if diag.severity == .Error {
			strings.write_string(&builder, "Error: ")
		} else {
			strings.write_string(&builder, "Warning: ")
		}
		strings.write_string(&builder, diag.text)
	}
	if FOLIAGE_EDITOR.diag_label != 0 {
		foliage_set_text(FOLIAGE_EDITOR.diag_label, strings.to_string(builder))
	}

	FOLIAGE_EDITOR.preview_dirty = false
	if !validation.ok {
		FOLIAGE_EDITOR.validation_ok = false
		FOLIAGE_EDITOR.generation_request += 1
		foliage_jobs_cancel_preview()
		foliage_generation_free(&FOLIAGE_EDITOR.generation, heap)
		FOLIAGE_EDITOR.generation = {}
		foliage_generation_free(&FOLIAGE_EDITOR.variation_generation, heap)
		FOLIAGE_EDITOR.variation_generation = {}
		foliage_species_free(&FOLIAGE_EDITOR.variation_species, allocator)
		FOLIAGE_EDITOR.variation_species = {}
		FOLIAGE_EDITOR.variant_active = false
		FOLIAGE_EDITOR.variant_index = 0
		if FOLIAGE_EDITOR.variant_status_label != 0 {
			foliage_set_text(FOLIAGE_EDITOR.variant_status_label, "")
		}
		if FOLIAGE_EDITOR.status_label != 0 {
			foliage_set_text(FOLIAGE_EDITOR.status_label, "Foliage: fix the validation errors")
		}
		FOLIAGE_EDITOR.buffers_dirty = true
		foliage_rebuild_preview_buffers()
		return
	}
	FOLIAGE_EDITOR.validation_ok = true

	if FOLIAGE_EDITOR.variant_active {
		count := clamp(FOLIAGE_EDITOR.species.variation.count, 1, FOLIAGE_MAX_VARIANTS)
		if FOLIAGE_EDITOR.variant_index >= count {
			FOLIAGE_EDITOR.variant_index = count - 1
		}
		foliage_species_free(&FOLIAGE_EDITOR.variation_species, allocator)
		FOLIAGE_EDITOR.variation_species = foliage_variant_species(
			&FOLIAGE_EDITOR.species, FOLIAGE_EDITOR.variant_index, allocator,
		)
	} else {
		foliage_species_free(&FOLIAGE_EDITOR.variation_species, allocator)
		FOLIAGE_EDITOR.variation_species = {}
		foliage_generation_free(&FOLIAGE_EDITOR.variation_generation, heap)
		FOLIAGE_EDITOR.variation_generation = {}
	}

	if FOLIAGE_EDITOR.variant_status_label != 0 {
		if FOLIAGE_EDITOR.variant_active {
			count := clamp(FOLIAGE_EDITOR.species.variation.count, 1, FOLIAGE_MAX_VARIANTS)
			foliage_set_text(
				FOLIAGE_EDITOR.variant_status_label,
				fmt.tprintf(
					"Variant %d/%d | seed %v",
					FOLIAGE_EDITOR.variant_index + 1, count,
					FOLIAGE_EDITOR.variation_species.seed,
				),
			)
		} else {
			foliage_set_text(FOLIAGE_EDITOR.variant_status_label, "Base species")
		}
	}

	FOLIAGE_EDITOR.generation_request += 1
	request_id := FOLIAGE_EDITOR.generation_request
	if FOLIAGE_EDITOR.status_label != 0 {
		foliage_set_text(FOLIAGE_EDITOR.status_label, "Foliage: generating...")
	}
	asset_root, have_asset_root := foliage_asset_root(allocator)
	defer if have_asset_root do delete(asset_root, allocator)
	preview_root := ""
	if have_asset_root do preview_root = asset_root
	foliage_preview_request(
		foliage_active_species(), FOLIAGE_EDITOR.variant_active,
		FOLIAGE_EDITOR.variant_index, request_id, preview_root,
	)
}

@(private)
foliage_load_species_path :: proc(path: string) -> bool {
	loaded, ok := foliage_species_load(path, EXT.allocator)
	if !ok {
		foliage_log(fmt.tprintf("foliage: could not load %s\n", filepath.base(path)), reveal = true)
		return false
	}
	foliage_variant_clear()
	foliage_clear_generations()
	foliage_species_free(&FOLIAGE_EDITOR.species, EXT.allocator)
	FOLIAGE_EDITOR.species = loaded
	if FOLIAGE_EDITOR.species.id == 0 {
		FOLIAGE_EDITOR.next_id += 1
		FOLIAGE_EDITOR.species.id = CoreEditor.Level_Object_ID(FOLIAGE_EDITOR.next_id)
	}
	foliage_set_owned(&FOLIAGE_EDITOR.loaded_path, path, EXT.allocator)
	foliage_controls_from_species()
	FOLIAGE_EDITOR.preview_dirty = true
	foliage_log(fmt.tprintf("foliage: loaded species %s\n", FOLIAGE_EDITOR.species.name))
	return true
}

@(private)
foliage_log :: proc(text: string, reveal := false) {
	ep := EXT.ep
	if ep == nil do return
	if reveal && ep.reveal_terminal != nil do ep.reveal_terminal(ep.instance)
	if ep.log == nil do return
	ep.log(ep.instance, CoreEditor.Editor_String{data = raw_data(text), len = u32(len(text))})
}

@(private)
foliage_new_species :: proc(profile: Foliage_Profile) {
	foliage_variant_clear()
	foliage_clear_generations()
	foliage_species_free(&FOLIAGE_EDITOR.species, EXT.allocator)
	FOLIAGE_EDITOR.species = foliage_species_default(profile, EXT.allocator)
	FOLIAGE_EDITOR.next_id += 1
	FOLIAGE_EDITOR.species.id = CoreEditor.Level_Object_ID(FOLIAGE_EDITOR.next_id)
	foliage_set_owned(&FOLIAGE_EDITOR.loaded_path, "", EXT.allocator)
	foliage_controls_from_species()
	foliage_validate_and_report()
}

@(private)
foliage_apply_profile :: proc(profile: Foliage_Profile) {
	species := &FOLIAGE_EDITOR.species
	defaults := foliage_species_default(profile, EXT.allocator)
	defer foliage_species_free(&defaults, EXT.allocator)
	// Keep the preset identity, seed, library binding and output policy while
	// swapping the profile's generation parameters.
	defaults.id = species.id
	defaults.seed = species.seed
	defaults.seed_policy = species.seed_policy
	defaults.variation = species.variation
	if len(species.name) > 0 {
		if len(defaults.name) > 0 do delete(defaults.name, EXT.allocator)
		defaults.name = strings.clone(species.name, EXT.allocator)
	}
	if len(species.output.name) > 0 {
		if len(defaults.output.name) > 0 do delete(defaults.output.name, EXT.allocator)
		defaults.output.name = strings.clone(species.output.name, EXT.allocator)
	}
	if len(species.output.material_source) > 0 {
		if len(defaults.output.material_source) > 0 do delete(defaults.output.material_source, EXT.allocator)
		defaults.output.material_source = strings.clone(species.output.material_source, EXT.allocator)
	}
	defaults.output.kind = species.output.kind
	defaults.output.write_lods = species.output.write_lods
	defaults.output.write_collision = species.output.write_collision
	for &ref in species.materials {
		if len(ref.source) > 0 do delete(ref.source, EXT.allocator)
	}
	if species.materials != nil do delete(species.materials, EXT.allocator)
	kept_parts := species.parts
	species.parts.trunk_reuse.source = ""
	species.parts.branch_reuse.source = ""
	kept_modular := species.modular
	species.modular = {}
	foliage_species_free(species, EXT.allocator)
	foliage_variant_clear()
	foliage_clear_generations()
	species^ = defaults
	species.parts = kept_parts
	species.modular = kept_modular
	defaults = {}
	foliage_controls_from_species()
	FOLIAGE_EDITOR.preview_dirty = true
}

@(private)
foliage_new_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	foliage_new_species(.Tree)
}

@(private)
foliage_duplicate_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	foliage_variant_clear()
	foliage_clear_generations()
	clone := foliage_species_clone(&FOLIAGE_EDITOR.species, EXT.allocator)
	FOLIAGE_EDITOR.next_id += 1
	clone.id = CoreEditor.Level_Object_ID(FOLIAGE_EDITOR.next_id)
	foliage_set_owned(&clone.name, fmt.tprintf("%s Copy", FOLIAGE_EDITOR.species.name), EXT.allocator)
	foliage_species_free(&FOLIAGE_EDITOR.species, EXT.allocator)
	FOLIAGE_EDITOR.species = clone
	foliage_set_owned(&FOLIAGE_EDITOR.loaded_path, "", EXT.allocator)
	foliage_controls_from_species()
	foliage_validate_and_report()
}

@(private)
foliage_save_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	allocator := EXT.allocator
	dir, ok := foliage_species_dir(allocator)
	if !ok {
		foliage_log("foliage: could not resolve the project species folder\n", reveal = true)
		return
	}
	defer delete(dir, allocator)
	if err := os.make_directory_all(dir); err != nil {
		foliage_log(fmt.tprintf("foliage: could not create %s\n", dir), reveal = true)
		return
	}
	stem := foliage_safe_stem(len(FOLIAGE_EDITOR.species.name) > 0 ? FOLIAGE_EDITOR.species.name : "species", allocator)
	defer delete(stem, allocator)
	path, join_err := filepath.join({dir, fmt.aprintf("%s.bspecies", stem, allocator = context.temp_allocator)}, allocator)
	if join_err != nil {
		foliage_log("foliage: could not build species path\n", reveal = true)
		return
	}
	defer delete(path, allocator)
	if !foliage_species_save(path, &FOLIAGE_EDITOR.species, allocator) {
		foliage_log(fmt.tprintf("foliage: could not save %s\n", path), reveal = true)
		return
	}
	foliage_set_owned(&FOLIAGE_EDITOR.loaded_path, path, allocator)
	foliage_refresh_library()
	foliage_log(fmt.tprintf("foliage: saved species %s\n", path), reveal = true)
}

@(private)
foliage_delete_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if len(FOLIAGE_EDITOR.loaded_path) == 0 {
		foliage_log("foliage: load a species preset before deleting\n", reveal = true)
		return
	}
	if err := os.remove(FOLIAGE_EDITOR.loaded_path); err != nil {
		foliage_log(fmt.tprintf("foliage: could not delete %s\n", FOLIAGE_EDITOR.loaded_path), reveal = true)
		return
	}
	foliage_log(fmt.tprintf("foliage: deleted species %s\n", FOLIAGE_EDITOR.loaded_path), reveal = true)
	foliage_set_owned(&FOLIAGE_EDITOR.loaded_path, "", EXT.allocator)
	foliage_refresh_library()
}

@(private)
foliage_randomize_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	FOLIAGE_EDITOR.species.seed = foliage_hash64(FOLIAGE_EDITOR.species.seed + 0x9E37_79B9_7F4A_7C15)
	if FOLIAGE_EDITOR.seed_box != 0 {
		foliage_set_text(FOLIAGE_EDITOR.seed_box, fmt.tprintf("%v", FOLIAGE_EDITOR.species.seed))
	}
	FOLIAGE_EDITOR.preview_dirty = true
	foliage_validate_and_report()
}

@(private)
foliage_variant_activate :: proc(index: u32) {
	count := clamp(FOLIAGE_EDITOR.species.variation.count, 1, FOLIAGE_MAX_VARIANTS)
	FOLIAGE_EDITOR.variant_active = true
	FOLIAGE_EDITOR.variant_index = index % count
	FOLIAGE_EDITOR.preview_dirty = true
	foliage_validate_and_report()
}

@(private)
foliage_variant_compare_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	count := clamp(FOLIAGE_EDITOR.species.variation.count, 1, FOLIAGE_MAX_VARIANTS)
	if count <= 1 {
		foliage_log("foliage: raise Variant count above 1 to compare variants\n", reveal = true)
		return
	}
	foliage_variant_activate(1)
}

@(private)
foliage_variant_prev_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !FOLIAGE_EDITOR.variant_active {
		foliage_variant_activate(1)
		return
	}
	count := clamp(FOLIAGE_EDITOR.species.variation.count, 1, FOLIAGE_MAX_VARIANTS)
	index := (FOLIAGE_EDITOR.variant_index + count - 1) % count
	foliage_variant_activate(index)
}

@(private)
foliage_variant_next_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !FOLIAGE_EDITOR.variant_active {
		foliage_variant_activate(1)
		return
	}
	count := clamp(FOLIAGE_EDITOR.species.variation.count, 1, FOLIAGE_MAX_VARIANTS)
	foliage_variant_activate((FOLIAGE_EDITOR.variant_index + 1) % count)
}

@(private)
foliage_variant_apply_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !FOLIAGE_EDITOR.variant_active do return
	if FOLIAGE_EDITOR.preview_dirty do foliage_validate_and_report()
	if !FOLIAGE_EDITOR.validation_ok {
		foliage_log("foliage: no valid variant to apply\n", reveal = true)
		return
	}
	foliage_species_adopt_variant_parameters(
		&FOLIAGE_EDITOR.species, &FOLIAGE_EDITOR.variation_species,
	)
	foliage_variant_clear()
	foliage_clear_generations()
	foliage_controls_from_species()
	foliage_validate_and_report()
	foliage_log("foliage: applied variant parameters to the species\n", reveal = true)
}

@(private)
foliage_variant_exit_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if !FOLIAGE_EDITOR.variant_active do return
	foliage_variant_clear()
	foliage_clear_generations()
	FOLIAGE_EDITOR.preview_dirty = true
	foliage_validate_and_report()
}

@(private)
foliage_apply_baked_lod_profile :: proc(
	species: ^Foliage_Species,
	model_source, trunk_source, branch_source: string,
	result: ^Foliage_Bake_Result,
	is_split: bool,
) {
	renderer := EXT.renderer
	if renderer == nil || renderer.set_asset_lod == nil do return
	profile := Core.Asset_LOD_Settings{}
	foliage_lod_populate_profile(species, &profile)
	if is_split {
		if !result.trunk_reused && len(trunk_source) > 0 {
			_ = renderer.set_asset_lod(raw_data(trunk_source), u32(len(trunk_source)), &profile)
		}
		if !result.branch_reused && len(branch_source) > 0 {
			_ = renderer.set_asset_lod(raw_data(branch_source), u32(len(branch_source)), &profile)
		}
	} else if len(model_source) > 0 {
		_ = renderer.set_asset_lod(raw_data(model_source), u32(len(model_source)), &profile)
	}
}

@(private)
foliage_bake_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if FOLIAGE_EDITOR.preview_dirty do foliage_validate_and_report()
	if !FOLIAGE_EDITOR.validation_ok {
		foliage_log("foliage: nothing to bake (fix validation errors first)\n", reveal = true)
		return
	}
	if foliage_jobs_bake_busy() {
		foliage_log("foliage: a bake is already running\n", reveal = true)
		return
	}
	asset_root, root_ok := foliage_asset_root(EXT.allocator)
	if !root_ok {
		foliage_log("foliage: could not resolve the asset root\n", reveal = true)
		return
	}
	defer delete(asset_root, EXT.allocator)
	if !foliage_bake_request(foliage_active_species(), asset_root) {
		foliage_log("foliage: could not build the bake output paths\n", reveal = true)
		return
	}
	if foliage_jobs_bake_busy() do foliage_log("foliage: baking...\n", reveal = true)
}

@(private)
foliage_bake_cancel_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if foliage_jobs_cancel_bake() {
		foliage_log("foliage: cancelling bake...\n", reveal = true)
	} else {
		foliage_log("foliage: no bake is running\n")
	}
}

@(private)
foliage_sync_sliders :: proc() -> bool {
	changed := false
	for &bind in FOLIAGE_EDITOR.float_binds {
		if bind.widget == 0 do continue
		current := foliage_get_slider(bind.widget)
		if abs(current - bind.value^) > 0.0001 {
			bind.value^ = current
			changed = true
		}
		if bind.readout != 0 do foliage_set_text(bind.readout, fmt.tprintf(bind.format, current))
	}
	for &bind in FOLIAGE_EDITOR.uint_binds {
		if bind.widget == 0 do continue
		current := foliage_get_slider(bind.widget)
		value := u32(max(current + 0.5, 0))
		if value != bind.value^ {
			bind.value^ = value
			changed = true
		}
		if bind.readout != 0 do foliage_set_text(bind.readout, fmt.tprintf(bind.format, current))
	}
	return changed
}

@(private)
foliage_sync_combos :: proc() -> bool {
	changed := false
	if idx := foliage_get_selected(FOLIAGE_EDITOR.profile_combo); idx != FOLIAGE_EDITOR.profile_last {
		if idx >= 0 && int(idx) < FOLIAGE_PROFILE_COUNT {
			FOLIAGE_EDITOR.profile_last = idx
			foliage_apply_profile(foliage_profile_from_index(idx))
			changed = true
		} else {
			foliage_set_selected(FOLIAGE_EDITOR.profile_combo, FOLIAGE_EDITOR.profile_last)
		}
	}
	if idx := foliage_get_selected(FOLIAGE_EDITOR.leaf_rep_combo); idx != FOLIAGE_EDITOR.leaf_rep_last {
		if idx >= 0 && idx <= i32(Foliage_Leaf_Rep.Hybrid) {
			FOLIAGE_EDITOR.leaf_rep_last = idx
			FOLIAGE_EDITOR.species.foliage.representation = Foliage_Leaf_Rep(idx)
			changed = true
		} else {
			foliage_set_selected(FOLIAGE_EDITOR.leaf_rep_combo, FOLIAGE_EDITOR.leaf_rep_last)
		}
	}
	if idx := foliage_get_selected(FOLIAGE_EDITOR.output_kind_combo); idx != FOLIAGE_EDITOR.output_kind_last {
		if idx >= 0 && idx <= i32(Foliage_Output_Kind.Skeletal) {
			FOLIAGE_EDITOR.output_kind_last = idx
			FOLIAGE_EDITOR.species.output.kind = Foliage_Output_Kind(idx)
			changed = true
		} else {
			foliage_set_selected(FOLIAGE_EDITOR.output_kind_combo, FOLIAGE_EDITOR.output_kind_last)
		}
	}
	if idx := foliage_get_selected(FOLIAGE_EDITOR.seed_policy_combo); idx != FOLIAGE_EDITOR.seed_policy_last {
		if idx >= 0 && idx <= i32(Foliage_Seed_Policy.Vary) {
			FOLIAGE_EDITOR.seed_policy_last = idx
			FOLIAGE_EDITOR.species.seed_policy = Foliage_Seed_Policy(idx)
			changed = true
		} else {
			foliage_set_selected(FOLIAGE_EDITOR.seed_policy_combo, FOLIAGE_EDITOR.seed_policy_last)
		}
	}
	if idx := foliage_get_selected(FOLIAGE_EDITOR.preview_lod_combo); idx != FOLIAGE_EDITOR.preview_lod_last {
		if idx >= 0 && int(idx) < FOLIAGE_MAX_LODS {
			FOLIAGE_EDITOR.preview_lod_last = idx
			FOLIAGE_EDITOR.preview_lod = idx
			FOLIAGE_EDITOR.buffers_dirty = true
		} else {
			foliage_set_selected(FOLIAGE_EDITOR.preview_lod_combo, FOLIAGE_EDITOR.preview_lod_last)
		}
	}
	if idx := foliage_get_selected(FOLIAGE_EDITOR.constraint_style_combo); idx != FOLIAGE_EDITOR.constraint_style_last {
		if idx >= 0 && idx <= i32(Foliage_Bone_Style.Relative) {
			FOLIAGE_EDITOR.constraint_style_last = idx
			FOLIAGE_EDITOR.species.constraints.bone_style = Foliage_Bone_Style(idx)
			changed = true
		} else {
			foliage_set_selected(FOLIAGE_EDITOR.constraint_style_combo, FOLIAGE_EDITOR.constraint_style_last)
		}
	}
	return changed
}

@(private)
foliage_sync_library :: proc() {
	if FOLIAGE_EDITOR.library_combo == 0 do return
	selected := foliage_get_selected(FOLIAGE_EDITOR.library_combo)
	if selected == FOLIAGE_EDITOR.library_last do return
	FOLIAGE_EDITOR.library_last = selected
	if selected < 0 || int(selected) >= len(FOLIAGE_EDITOR.library_paths) do return
	_ = foliage_load_species_path(FOLIAGE_EDITOR.library_paths[int(selected)])
}

@(private)
foliage_sync_checks :: proc() -> bool {
	changed := false
	if FOLIAGE_EDITOR.roots_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.roots_check)
		if on != FOLIAGE_EDITOR.species.roots.enabled {
			FOLIAGE_EDITOR.species.roots.enabled = on
			changed = true
		}
	}
	if FOLIAGE_EDITOR.write_lods_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.write_lods_check)
		if on != FOLIAGE_EDITOR.species.output.write_lods {
			FOLIAGE_EDITOR.species.output.write_lods = on
			changed = true
		}
	}
	if FOLIAGE_EDITOR.parts_split_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.parts_split_check)
		if on != FOLIAGE_EDITOR.species.parts.separate_trunk_branches {
			FOLIAGE_EDITOR.species.parts.separate_trunk_branches = on
			changed = true
		}
	}
	if FOLIAGE_EDITOR.preview_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.preview_check)
		if on != FOLIAGE_EDITOR.show_preview do FOLIAGE_EDITOR.show_preview = on
	}
	if FOLIAGE_EDITOR.skeleton_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.skeleton_check)
		if on != FOLIAGE_EDITOR.show_skeleton {
			FOLIAGE_EDITOR.show_skeleton = on
			FOLIAGE_EDITOR.buffers_dirty = true
		}
	}
	if FOLIAGE_EDITOR.sockets_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.sockets_check)
		if on != FOLIAGE_EDITOR.show_sockets {
			FOLIAGE_EDITOR.show_sockets = on
			FOLIAGE_EDITOR.buffers_dirty = true
		}
	}
	if FOLIAGE_EDITOR.constraint_enabled_check != 0 {
		on := foliage_get_checked(FOLIAGE_EDITOR.constraint_enabled_check)
		if on != FOLIAGE_EDITOR.species.constraints.enabled {
			FOLIAGE_EDITOR.species.constraints.enabled = on
			changed = true
		}
	}
	for param in 0 ..< FOLIAGE_PARAMETER_COUNT {
		widget := FOLIAGE_EDITOR.lock_checks[param]
		if widget == 0 do continue
		on := foliage_get_checked(widget)
		locks := &FOLIAGE_EDITOR.species.variation.locks
		locked := Foliage_Parameter(param) in locks^
		if on == locked do continue
		raw := transmute(u64)locks^
		bit := u64(1) << u64(param)
		if on {
			raw |= bit
		} else {
			raw &= ~bit
		}
		locks^ = transmute(Foliage_Parameter_Locks)raw
		changed = true
	}
	return changed
}

@(private)
foliage_sync_text_boxes :: proc() -> bool {
	changed := false
	focused := foliage_focused()
	if FOLIAGE_EDITOR.species_name_box != 0 {
		buf: [256]u8
		text := foliage_get_text(FOLIAGE_EDITOR.species_name_box, buf[:])
		if text != FOLIAGE_EDITOR.species.name {
			foliage_set_owned(&FOLIAGE_EDITOR.species.name, text, EXT.allocator)
			changed = true
		}
	}
	if FOLIAGE_EDITOR.output_name_box != 0 {
		buf: [256]u8
		text := foliage_get_text(FOLIAGE_EDITOR.output_name_box, buf[:])
		if text != FOLIAGE_EDITOR.species.output.name {
			foliage_set_owned(&FOLIAGE_EDITOR.species.output.name, text, EXT.allocator)
			changed = true
		}
	}
	if FOLIAGE_EDITOR.trunk_reuse_box != 0 {
		buf: [256]u8
		text := foliage_get_text(FOLIAGE_EDITOR.trunk_reuse_box, buf[:])
		if text != FOLIAGE_EDITOR.species.parts.trunk_reuse.source {
			foliage_set_owned(&FOLIAGE_EDITOR.species.parts.trunk_reuse.source, text, EXT.allocator)
			FOLIAGE_EDITOR.species.parts.trunk_reuse.kind = .Model
			changed = true
		}
	}
	if FOLIAGE_EDITOR.branch_reuse_box != 0 {
		buf: [256]u8
		text := foliage_get_text(FOLIAGE_EDITOR.branch_reuse_box, buf[:])
		if text != FOLIAGE_EDITOR.species.parts.branch_reuse.source {
			foliage_set_owned(&FOLIAGE_EDITOR.species.parts.branch_reuse.source, text, EXT.allocator)
			FOLIAGE_EDITOR.species.parts.branch_reuse.kind = .Model
			changed = true
		}
	}
	if FOLIAGE_EDITOR.modular_leaf_box != 0 || FOLIAGE_EDITOR.modular_leaf_replace_check != 0 {
		replace := true
		if FOLIAGE_EDITOR.modular_leaf_replace_check != 0 {
			replace = foliage_get_checked(FOLIAGE_EDITOR.modular_leaf_replace_check)
		}
		if FOLIAGE_EDITOR.modular_leaf_box != 0 {
			buf: [256]u8
			text := foliage_get_text(FOLIAGE_EDITOR.modular_leaf_box, buf[:])
			index := foliage_modular_find_kind(&FOLIAGE_EDITOR.species, .Leaf_Cluster)
			existing := ""
			existing_replace := true
			if index >= 0 {
				existing = FOLIAGE_EDITOR.species.modular.attachments[index].asset.source
				existing_replace = FOLIAGE_EDITOR.species.modular.attachments[index].replace_procedural
			}
			if text != existing || replace != existing_replace {
				if foliage_modular_set_asset(
					&FOLIAGE_EDITOR.species, .Leaf_Cluster, text, replace, EXT.allocator,
				) {
					changed = true
				}
			}
		}
	}
	if FOLIAGE_EDITOR.modular_branch_box != 0 {
		buf: [256]u8
		text := foliage_get_text(FOLIAGE_EDITOR.modular_branch_box, buf[:])
		index := foliage_modular_find_kind(&FOLIAGE_EDITOR.species, .Branch_Tip)
		existing := ""
		if index >= 0 do existing = FOLIAGE_EDITOR.species.modular.attachments[index].asset.source
		if text != existing {
			if foliage_modular_set_asset(
				&FOLIAGE_EDITOR.species, .Branch_Tip, text, false, EXT.allocator,
			) {
				changed = true
			}
		}
	}
	if FOLIAGE_EDITOR.modular_trunk_box != 0 {
		buf: [256]u8
		text := foliage_get_text(FOLIAGE_EDITOR.modular_trunk_box, buf[:])
		index := foliage_modular_find_kind(&FOLIAGE_EDITOR.species, .Trunk_Top)
		existing := ""
		if index >= 0 do existing = FOLIAGE_EDITOR.species.modular.attachments[index].asset.source
		if text != existing {
			if foliage_modular_set_asset(
				&FOLIAGE_EDITOR.species, .Trunk_Top, text, false, EXT.allocator,
			) {
				changed = true
			}
		}
	}
	if FOLIAGE_EDITOR.seed_box != 0 && FOLIAGE_EDITOR.seed_box == focused {
		buf: [64]u8
		text := foliage_get_text(FOLIAGE_EDITOR.seed_box, buf[:])
		if len(text) > 0 {
			if parsed, ok := strconv.parse_u64(text); ok && parsed != FOLIAGE_EDITOR.species.seed {
				FOLIAGE_EDITOR.species.seed = parsed
				changed = true
			}
		}
	}
	return changed
}

@(private)
foliage_sync_ui :: proc() {
	foliage_sync_library()
	changed := foliage_sync_sliders()
	if foliage_sync_combos() do changed = true
	if foliage_sync_checks() do changed = true
	if foliage_sync_text_boxes() do changed = true
	if changed do FOLIAGE_EDITOR.preview_dirty = true
}

@(private)
foliage_apply_scene_clip :: proc(renderer: ^Core.Renderer_Service_ABI) {
	if renderer == nil || renderer.set_scene_clip == nil do return
	ep := EXT.ep
	if ep == nil || ep.viewport_rect == nil do return
	rect: [4]f32
	if !ep.viewport_rect(ep.instance, &rect) do return
	ptr := CoreUI.UI_Pointer_State{}
	if w := foliage_widgets(); w != nil && w.pointer_state != nil && EXT.ui_ctx != nil {
		ptr = w.pointer_state(w.instance, EXT.ui_ctx)
	}
	if ptr.width <= 1 || ptr.height <= 1 {
		renderer.set_scene_clip({0, 0, 1, 1})
		return
	}
	renderer.set_scene_clip({
		rect[0] / ptr.width,
		rect[1] / ptr.height,
		rect[2] / ptr.width,
		rect[3] / ptr.height,
	})
}

@(private)
foliage_publish_preview :: proc() {
	renderer := EXT.renderer
	if renderer == nil do return
	if FOLIAGE_EDITOR.buffers_dirty do foliage_rebuild_preview_buffers()

	if len(FOLIAGE_EDITOR.preview_mesh_verts) > 0 && renderer.overlay_layer_mesh_set != nil {
		if renderer.overlay_layer_mesh_set(
			FOLIAGE_PREVIEW_MESH_LAYER,
			raw_data(FOLIAGE_EDITOR.preview_mesh_verts),
			u32(len(FOLIAGE_EDITOR.preview_mesh_verts)),
		) {
			FOLIAGE_EDITOR.mesh_published = true
		}
	} else if FOLIAGE_EDITOR.mesh_published && renderer.overlay_layer_mesh_clear != nil {
		renderer.overlay_layer_mesh_clear(FOLIAGE_PREVIEW_MESH_LAYER)
		FOLIAGE_EDITOR.mesh_published = false
	}

	if FOLIAGE_EDITOR.show_skeleton && len(FOLIAGE_EDITOR.preview_line_verts) > 0 &&
	   renderer.overlay_layer_lines_set != nil {
		if renderer.overlay_layer_lines_set(
			FOLIAGE_PREVIEW_LINE_LAYER,
			raw_data(FOLIAGE_EDITOR.preview_line_verts),
			u32(len(FOLIAGE_EDITOR.preview_line_verts)),
		) {
			FOLIAGE_EDITOR.line_published = true
		}
	} else if FOLIAGE_EDITOR.line_published && renderer.overlay_layer_lines_clear != nil {
		renderer.overlay_layer_lines_clear(FOLIAGE_PREVIEW_LINE_LAYER)
		FOLIAGE_EDITOR.line_published = false
	}
}

foliage_reframe_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	foliage_reframe_camera()
}

foliage_step :: proc(_: rawptr) {
	if !FOLIAGE_EDITOR.built do return
	visible := foliage_panel_visible()
	preview_tool_visible := foliage_preview_tool_visible()
	viewport_active := true
	if EXT.ep != nil && EXT.ep.viewport_active != nil {
		viewport_active = EXT.ep.viewport_active(EXT.ep.instance)
	}

	if visible {
		foliage_sync_ui()
		if FOLIAGE_EDITOR.preview_dirty do foliage_validate_and_report()
	}

	want_mode := preview_tool_visible && FOLIAGE_EDITOR.show_preview && viewport_active
	if want_mode {
		if !FOLIAGE_EDITOR.mode_active do foliage_enter_viewport_mode()
		if FOLIAGE_EDITOR.mode_active {
			if FOLIAGE_EDITOR.pending_frame && FOLIAGE_EDITOR.generation.ok {
				foliage_reframe_camera()
			}
			foliage_apply_scene_clip(EXT.renderer)
			foliage_publish_preview()
		}
	} else if FOLIAGE_EDITOR.mode_active {
		foliage_exit_viewport_mode()
	}
}

@(private)
foliage_group_label :: proc(parent: u64, text: string) {
	label := foliage_label(parent, fmt.tprintf("foliage.group.%s", text), text, &FOLIAGE_GROUP_STYLE)
	foliage_tip(label, text)
}

@(private)
foliage_panel_begin :: proc(
	kind: Foliage_Panel,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	if !FOLIAGE_EDITOR.initialized {
		FOLIAGE_EDITOR.initialized = true
		FOLIAGE_EDITOR.next_id = 1
		FOLIAGE_EDITOR.species = foliage_species_default(.Tree, EXT.allocator)
		FOLIAGE_EDITOR.next_id += 1
		FOLIAGE_EDITOR.species.id = CoreEditor.Level_Object_ID(FOLIAGE_EDITOR.next_id)
		FOLIAGE_EDITOR.show_preview = true
		FOLIAGE_EDITOR.show_skeleton = false
		FOLIAGE_EDITOR.buffers_dirty = true
		FOLIAGE_EDITOR.validation_ok = false
		FOLIAGE_EDITOR.float_binds = make([dynamic]FOLIAGE_SLIDER_F32, 0, 128, EXT.allocator)
		FOLIAGE_EDITOR.uint_binds = make([dynamic]FOLIAGE_SLIDER_U32, 0, 16, EXT.allocator)
		FOLIAGE_EDITOR.preview_mesh_verts = make([dynamic]Core.Overlay_Line_Vertex, 0, 1024, EXT.allocator)
		FOLIAGE_EDITOR.preview_line_verts = make([dynamic]Core.Overlay_Line_Vertex, 0, 256, EXT.allocator)
	}
	FOLIAGE_EDITOR.panels[int(kind)] = panel
}

@(private)
foliage_panel_column :: proc(panel: u64, key: string) -> u64 {
	scroll := foliage_scroll(
		panel, fmt.tprintf("foliage.%s.scroll", key),
		{FOLIAGE_PAD, FOLIAGE_PAD, -FOLIAGE_PAD, -FOLIAGE_PAD}, &FOLIAGE_SCROLL_STYLE,
	)
	if scroll == 0 do return 0
	return foliage_vbox(scroll, fmt.tprintf("foliage.%s.column", key), &FOLIAGE_COLUMN_STYLE)
}

@(private)
foliage_build_presets_panel :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	foliage_panel_begin(.Presets, panel, ui_ctx, widgets)
	column := foliage_panel_column(panel, "presets")
	if column == 0 do return

	foliage_group_label(column, "Species Preset")
	FOLIAGE_EDITOR.library_combo = foliage_combo(column, "foliage.library", &FOLIAGE_CONTROL_STYLE, nil, -1)
	foliage_tip(FOLIAGE_EDITOR.library_combo, "Tool-local .bspecies presets under assets/foliage/species.")
	row := foliage_hbox(column, "foliage.library.buttons", &FOLIAGE_ROW_STYLE)
	foliage_button(row, "foliage.new", "New", &FOLIAGE_CONTROL_STYLE, foliage_new_pressed)
	foliage_button(row, "foliage.duplicate", "Duplicate", &FOLIAGE_CONTROL_STYLE, foliage_duplicate_pressed)
	foliage_button(row, "foliage.save", "Save", &FOLIAGE_CONTROL_STYLE, foliage_save_pressed)
	foliage_button(row, "foliage.delete", "Delete", &FOLIAGE_CONTROL_STYLE, foliage_delete_pressed)
	FOLIAGE_EDITOR.species_name_box = foliage_labeled_text(column, "name", "Species name", FOLIAGE_EDITOR.species.name, 128)
	FOLIAGE_EDITOR.output_name_box = foliage_labeled_text(column, "output_name", "Model name", FOLIAGE_EDITOR.species.output.name, 128)
	FOLIAGE_EDITOR.seed_box = foliage_labeled_text(column, "seed", "Seed", "1337", 64)
	row = foliage_hbox(column, "foliage.seed.row", &FOLIAGE_ROW_STYLE)
	foliage_button(row, "foliage.randomize", "Randomize Seed", &FOLIAGE_CONTROL_STYLE, foliage_randomize_pressed)

	foliage_label(column, "foliage.profile.label", "Profile", &FOLIAGE_LABEL_STYLE)
	profile_items := make([]CoreUI.UI_Widget_String, FOLIAGE_PROFILE_COUNT, context.temp_allocator)
	foliage_combo_items(FOLIAGE_PROFILE_NAMES[:], profile_items)
	FOLIAGE_EDITOR.profile_combo = foliage_combo(
		column, "foliage.profile", &FOLIAGE_CONTROL_STYLE, profile_items, i32(FOLIAGE_EDITOR.species.generator),
	)
	FOLIAGE_EDITOR.profile_last = i32(FOLIAGE_EDITOR.species.generator)
}

@(private)
foliage_build_inspector_panel :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	foliage_panel_begin(.Inspector, panel, ui_ctx, widgets)
	column := foliage_panel_column(panel, "inspector")
	if column == 0 do return

	foliage_group_label(column, "Variants")
	foliage_uint_slider_row(
		column, "variant_count", "Variant count",
		CoreUI.UI_Slider_Opts{min = 1, max = f32(FOLIAGE_MAX_VARIANTS), value = f32(FOLIAGE_EDITOR.species.variation.count), step = 1},
		"%.0f", &FOLIAGE_EDITOR.species.variation.count,
	)
	foliage_centered_slider_row(
		column, "variant_spread", "Variation spread",
		CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.variation.spread, step = 0.01},
		"%.2f", &FOLIAGE_EDITOR.species.variation.spread,
	)
	foliage_label(column, "foliage.seed_policy.label", "Seed policy", &FOLIAGE_LABEL_STYLE)
	seed_policy_names := [2]string{"Fixed", "Vary"}
	seed_policy_items := make([]CoreUI.UI_Widget_String, 2, context.temp_allocator)
	foliage_combo_items(seed_policy_names[:], seed_policy_items)
	FOLIAGE_EDITOR.seed_policy_combo = foliage_combo(
		column, "foliage.seed_policy", &FOLIAGE_CONTROL_STYLE, seed_policy_items,
		i32(FOLIAGE_EDITOR.species.seed_policy),
	)
	FOLIAGE_EDITOR.seed_policy_last = i32(FOLIAGE_EDITOR.species.seed_policy)
	foliage_tip(FOLIAGE_EDITOR.seed_policy_combo, "Fixed keeps the base seed across variants; Vary derives a new seed per variant index.")
	variant_row := foliage_hbox(column, "foliage.variants.row", &FOLIAGE_ROW_STYLE)
	foliage_button(variant_row, "foliage.variants.compare", "Compare", &FOLIAGE_CONTROL_STYLE, foliage_variant_compare_pressed)
	foliage_button(variant_row, "foliage.variants.apply", "Apply", &FOLIAGE_CONTROL_STYLE, foliage_variant_apply_pressed)
	foliage_button(variant_row, "foliage.variants.exit", "Exit", &FOLIAGE_CONTROL_STYLE, foliage_variant_exit_pressed)
	variant_nav := foliage_hbox(column, "foliage.variants.nav", &FOLIAGE_ROW_STYLE)
	foliage_button(variant_nav, "foliage.variants.prev", "Previous", &FOLIAGE_CONTROL_STYLE, foliage_variant_prev_pressed)
	foliage_button(variant_nav, "foliage.variants.next", "Next", &FOLIAGE_CONTROL_STYLE, foliage_variant_next_pressed)
	FOLIAGE_EDITOR.variant_status_label = foliage_label(column, "foliage.variants.status", "Base species", &FOLIAGE_NOTE_STYLE)
	foliage_group_label(column, "Variation Locks")
	for lock_offset in 0 ..< FOLIAGE_PARAMETER_COUNT {
		if (lock_offset & 1) == 0 {
			lock_row := foliage_hbox(
				column, fmt.tprintf("foliage.locks.%d", lock_offset / 2), &FOLIAGE_ROW_STYLE,
			)
			for slot in 0 ..< 2 {
				index := lock_offset + slot
				if index >= FOLIAGE_PARAMETER_COUNT do break
				param := Foliage_Parameter(index)
				widget := foliage_check(
					lock_row,
					fmt.tprintf("foliage.lock.%d", index),
					FOLIAGE_PARAMETER_NAMES[index],
					&FOLIAGE_CHECK_STYLE,
					param in FOLIAGE_EDITOR.species.variation.locks,
				)
				foliage_tip(widget, "Locked parameters stay fixed while previewing variants.")
				FOLIAGE_EDITOR.lock_checks[index] = widget
			}
		}
	}

	foliage_group_label(column, "Trunk")
	foliage_centered_slider_row(column, "trunk_height", "Height", CoreUI.UI_Slider_Opts{min = 0.1, max = 30, value = FOLIAGE_EDITOR.species.trunk.height, step = 0.05}, "%.2f m", &FOLIAGE_EDITOR.species.trunk.height)
	foliage_centered_slider_row(column, "trunk_radius", "Radius", CoreUI.UI_Slider_Opts{min = 0.005, max = 1, value = FOLIAGE_EDITOR.species.trunk.radius, step = 0.005}, "%.3f m", &FOLIAGE_EDITOR.species.trunk.radius)
	foliage_centered_slider_row(column, "trunk_taper", "Taper", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.trunk.taper, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.trunk.taper)
	foliage_centered_slider_row(column, "trunk_curvature", "Curvature", CoreUI.UI_Slider_Opts{min = 0, max = 1.5, value = FOLIAGE_EDITOR.species.trunk.curvature, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.trunk.curvature)
	foliage_centered_slider_row(column, "trunk_lean_x", "Lean X", CoreUI.UI_Slider_Opts{min = -2, max = 2, value = FOLIAGE_EDITOR.species.trunk.lean[0], step = 0.02}, "%.2f", &FOLIAGE_EDITOR.species.trunk.lean[0])
	foliage_centered_slider_row(column, "trunk_lean_z", "Lean Z", CoreUI.UI_Slider_Opts{min = -2, max = 2, value = FOLIAGE_EDITOR.species.trunk.lean[1], step = 0.02}, "%.2f", &FOLIAGE_EDITOR.species.trunk.lean[1])
	foliage_centered_slider_row(column, "trunk_height_var", "Stem height variation", CoreUI.UI_Slider_Opts{min = 0, max = 0.8, value = FOLIAGE_EDITOR.species.trunk.stem_height_variation, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.trunk.stem_height_variation)
	foliage_uint_slider_row(column, "trunk_segments", "Segments", CoreUI.UI_Slider_Opts{min = 1, max = 24, value = f32(FOLIAGE_EDITOR.species.trunk.segments), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.trunk.segments)
	foliage_uint_slider_row(column, "trunk_stems", "Stems", CoreUI.UI_Slider_Opts{min = 1, max = 20, value = f32(FOLIAGE_EDITOR.species.trunk.stem_count), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.trunk.stem_count)
	foliage_curve_editor(column, "trunk_radius_curve", "Trunk radius curve", &FOLIAGE_EDITOR.species.trunk.radius_curve)

	foliage_group_label(column, "Roots")
	FOLIAGE_EDITOR.roots_check = foliage_check(column, "foliage.roots", "Exposed roots", &FOLIAGE_CHECK_STYLE, FOLIAGE_EDITOR.species.roots.enabled)
	foliage_centered_slider_row(column, "root_length", "Length", CoreUI.UI_Slider_Opts{min = 0, max = 10, value = FOLIAGE_EDITOR.species.roots.length, step = 0.05}, "%.2f m", &FOLIAGE_EDITOR.species.roots.length)
	foliage_centered_slider_row(column, "root_radius", "Radius", CoreUI.UI_Slider_Opts{min = 0.001, max = 0.5, value = FOLIAGE_EDITOR.species.roots.radius, step = 0.002}, "%.3f m", &FOLIAGE_EDITOR.species.roots.radius)
	foliage_centered_slider_row(column, "root_flare", "Flare", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.roots.flare, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.roots.flare)
	foliage_centered_slider_row(column, "root_length_var", "Length variation", CoreUI.UI_Slider_Opts{min = 0, max = 0.8, value = FOLIAGE_EDITOR.species.roots.length_variation, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.roots.length_variation)
	foliage_centered_slider_row(column, "root_curl", "Curl", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.roots.curl, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.roots.curl)
	foliage_centered_slider_row(column, "root_droop", "Droop", CoreUI.UI_Slider_Opts{min = 0, max = 2, value = FOLIAGE_EDITOR.species.roots.droop, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.roots.droop)
	foliage_uint_slider_row(column, "root_count", "Count", CoreUI.UI_Slider_Opts{min = 0, max = 20, value = f32(FOLIAGE_EDITOR.species.roots.count), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.roots.count)

	foliage_group_label(column, "Branches")
	foliage_uint_slider_row(column, "branch_levels", "Levels", CoreUI.UI_Slider_Opts{min = 0, max = 4, value = f32(FOLIAGE_EDITOR.species.branches.levels), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.branches.levels)
	foliage_uint_slider_row(column, "branch_count", "Count", CoreUI.UI_Slider_Opts{min = 0, max = 30, value = f32(FOLIAGE_EDITOR.species.branches.count), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.branches.count)
	foliage_centered_slider_row(column, "branch_spacing", "Whorl spacing", CoreUI.UI_Slider_Opts{min = 0.05, max = 5, value = FOLIAGE_EDITOR.species.branches.whorl_spacing, step = 0.05}, "%.2f m", &FOLIAGE_EDITOR.species.branches.whorl_spacing)
	foliage_centered_slider_row(column, "branch_start", "Start height", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.branches.start_height, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.start_height)
	foliage_centered_slider_row(column, "branch_angle", "Angle", CoreUI.UI_Slider_Opts{min = 5, max = 88, value = FOLIAGE_EDITOR.species.branches.angle_deg, step = 1}, "%.0f deg", &FOLIAGE_EDITOR.species.branches.angle_deg)
	foliage_centered_slider_row(column, "branch_length_ratio", "Length ratio", CoreUI.UI_Slider_Opts{min = 0.05, max = 1, value = FOLIAGE_EDITOR.species.branches.length_ratio, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.length_ratio)
	foliage_centered_slider_row(column, "branch_taper", "Taper", CoreUI.UI_Slider_Opts{min = 0, max = 0.95, value = FOLIAGE_EDITOR.species.branches.taper, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.taper)
	foliage_centered_slider_row(column, "branch_curl", "Curl", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.branches.curl, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.curl)
	foliage_centered_slider_row(column, "branch_length_var", "Length variation", CoreUI.UI_Slider_Opts{min = 0, max = 0.8, value = FOLIAGE_EDITOR.species.branches.length_variation, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.length_variation)
	foliage_centered_slider_row(column, "branch_angle_var", "Angle variation", CoreUI.UI_Slider_Opts{min = 0, max = 0.8, value = FOLIAGE_EDITOR.species.branches.angle_variation, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.angle_variation)
	foliage_centered_slider_row(column, "branch_droop", "Droop", CoreUI.UI_Slider_Opts{min = 0, max = 1.5, value = FOLIAGE_EDITOR.species.branches.droop, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.droop)
	foliage_centered_slider_row(column, "branch_gravity", "Gravity", CoreUI.UI_Slider_Opts{min = 0, max = 2, value = FOLIAGE_EDITOR.species.branches.gravity, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.gravity)
	foliage_centered_slider_row(column, "branch_twist", "Twist", CoreUI.UI_Slider_Opts{min = -1, max = 1, value = FOLIAGE_EDITOR.species.branches.twist, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.twist)
	foliage_centered_slider_row(column, "branch_up_bias", "Up bias", CoreUI.UI_Slider_Opts{min = -1, max = 1, value = FOLIAGE_EDITOR.species.branches.up_bias, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.up_bias)
	foliage_centered_slider_row(column, "branch_start_radius", "Start radius ratio", CoreUI.UI_Slider_Opts{min = 0.1, max = 1, value = FOLIAGE_EDITOR.species.branches.start_radius_ratio, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.start_radius_ratio)
	foliage_centered_slider_row(column, "branch_child_radius", "Child radius ratio", CoreUI.UI_Slider_Opts{min = 0.1, max = 1, value = FOLIAGE_EDITOR.species.branches.child_radius_ratio, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.child_radius_ratio)
	foliage_centered_slider_row(column, "branch_prune", "Prune interior", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.branches.prune_interior, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.prune_interior)
	foliage_centered_slider_row(column, "branch_split", "Split probability", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.branches.split_probability, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.split_probability)
	foliage_centered_slider_row(column, "branch_separation", "Min separation", CoreUI.UI_Slider_Opts{min = 0, max = 5, value = FOLIAGE_EDITOR.species.branches.min_separation, step = 0.05}, "%.2f m", &FOLIAGE_EDITOR.species.branches.min_separation)
	foliage_centered_slider_row(column, "branch_collision", "Collision avoidance", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.branches.collision_avoidance, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.collision_avoidance)
	foliage_centered_slider_row(column, "branch_light", "Light bias", CoreUI.UI_Slider_Opts{min = -2, max = 2, value = FOLIAGE_EDITOR.species.branches.light_bias, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.branches.light_bias)
	foliage_uint_slider_row(column, "branch_segments", "Segments", CoreUI.UI_Slider_Opts{min = 1, max = 8, value = f32(FOLIAGE_EDITOR.species.branches.segments), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.branches.segments)
	foliage_curve_editor(column, "branch_length_curve", "Branch length curve", &FOLIAGE_EDITOR.species.branches.length_curve)
	foliage_curve_editor(column, "branch_angle_curve", "Branch angle curve", &FOLIAGE_EDITOR.species.branches.angle_curve)
	foliage_curve_editor(column, "branch_curl_curve", "Branch curl curve", &FOLIAGE_EDITOR.species.branches.curl_curve)
	foliage_curve_editor(column, "branch_droop_curve", "Branch droop curve", &FOLIAGE_EDITOR.species.branches.droop_curve)
	foliage_curve_editor(column, "branch_radius_curve", "Branch radius curve", &FOLIAGE_EDITOR.species.branches.radius_curve)

	foliage_group_label(column, "Foliage")
	foliage_centered_slider_row(column, "leaf_density", "Density", CoreUI.UI_Slider_Opts{min = 0, max = 12, value = FOLIAGE_EDITOR.species.foliage.density, step = 0.05}, "%.2f / m", &FOLIAGE_EDITOR.species.foliage.density)
	foliage_centered_slider_row(column, "leaf_terminal_density", "Terminal density", CoreUI.UI_Slider_Opts{min = 0, max = 4, value = FOLIAGE_EDITOR.species.foliage.terminal_density, step = 0.01}, "%.2f x", &FOLIAGE_EDITOR.species.foliage.terminal_density)
	foliage_uint_slider_row(column, "leaf_cluster", "Cluster size", CoreUI.UI_Slider_Opts{min = 1, max = 10, value = f32(FOLIAGE_EDITOR.species.foliage.cluster_size), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.foliage.cluster_size)
	foliage_centered_slider_row(column, "leaf_size", "Leaf size", CoreUI.UI_Slider_Opts{min = 0.01, max = 1, value = FOLIAGE_EDITOR.species.foliage.leaf_size, step = 0.005}, "%.3f m", &FOLIAGE_EDITOR.species.foliage.leaf_size)
	foliage_centered_slider_row(column, "card_size", "Card size", CoreUI.UI_Slider_Opts{min = 0.05, max = 2, value = FOLIAGE_EDITOR.species.foliage.card_size, step = 0.01}, "%.2f m", &FOLIAGE_EDITOR.species.foliage.card_size)
	foliage_uint_slider_row(column, "cards_per_cluster", "Cards per cluster", CoreUI.UI_Slider_Opts{min = 1, max = 8, value = f32(FOLIAGE_EDITOR.species.foliage.cards_per_cluster), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.foliage.cards_per_cluster)
	foliage_uint_slider_row(column, "leaf_start_depth", "Start branch depth", CoreUI.UI_Slider_Opts{min = 0, max = 4, value = f32(FOLIAGE_EDITOR.species.foliage.start_depth), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.foliage.start_depth)
	foliage_centered_slider_row(column, "leaf_droop", "Droop", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.foliage.droop, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.droop)
	foliage_centered_slider_row(column, "leaf_width", "Leaf width", CoreUI.UI_Slider_Opts{min = 0.05, max = 0.95, value = FOLIAGE_EDITOR.species.foliage.leaf_width, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.leaf_width)
	foliage_centered_slider_row(column, "leaf_size_var", "Leaf variation", CoreUI.UI_Slider_Opts{min = 0, max = 0.8, value = FOLIAGE_EDITOR.species.foliage.leaf_size_variation, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.leaf_size_variation)
	foliage_centered_slider_row(column, "card_size_var", "Card variation", CoreUI.UI_Slider_Opts{min = 0, max = 0.8, value = FOLIAGE_EDITOR.species.foliage.card_size_variation, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.card_size_variation)
	foliage_centered_slider_row(column, "card_aspect", "Card aspect", CoreUI.UI_Slider_Opts{min = 0.25, max = 2, value = FOLIAGE_EDITOR.species.foliage.card_aspect, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.card_aspect)
	foliage_centered_slider_row(column, "card_tilt", "Card tilt", CoreUI.UI_Slider_Opts{min = -1, max = 1, value = FOLIAGE_EDITOR.species.foliage.card_tilt, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.card_tilt)
	foliage_centered_slider_row(column, "leaf_rotation_jitter", "Rotation jitter", CoreUI.UI_Slider_Opts{min = 0, max = 2, value = FOLIAGE_EDITOR.species.foliage.rotation_jitter, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.rotation_jitter)
	foliage_curve_editor(column, "leaf_droop_curve", "Leaf droop curve", &FOLIAGE_EDITOR.species.foliage.droop_curve)
	foliage_curve_editor(column, "leaf_size_curve", "Leaf size curve", &FOLIAGE_EDITOR.species.foliage.size_curve)
	foliage_centered_slider_row(column, "leaf_color_r", "Leaf colour R", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.foliage.color[0], step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.color[0])
	foliage_centered_slider_row(column, "leaf_color_g", "Leaf colour G", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.foliage.color[1], step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.color[1])
	foliage_centered_slider_row(column, "leaf_color_b", "Leaf colour B", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.foliage.color[2], step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.foliage.color[2])
}

@(private)
foliage_build_output_panel :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	foliage_panel_begin(.Output, panel, ui_ctx, widgets)
	column := foliage_panel_column(panel, "output")
	if column == 0 do return

	foliage_group_label(column, "Output")
	foliage_label(column, "foliage.leaf_rep.label", "Foliage representation", &FOLIAGE_LABEL_STYLE)
	leaf_items := make([]CoreUI.UI_Widget_String, len(FOLIAGE_LEAF_REP_NAMES), context.temp_allocator)
	foliage_combo_items(FOLIAGE_LEAF_REP_NAMES[:], leaf_items)
	FOLIAGE_EDITOR.leaf_rep_combo = foliage_combo(
		column, "foliage.leaf_rep", &FOLIAGE_CONTROL_STYLE, leaf_items, i32(FOLIAGE_EDITOR.species.foliage.representation),
	)
	FOLIAGE_EDITOR.leaf_rep_last = i32(FOLIAGE_EDITOR.species.foliage.representation)
	foliage_label(column, "foliage.output_kind.label", "Output", &FOLIAGE_LABEL_STYLE)
	output_items := make([]CoreUI.UI_Widget_String, len(FOLIAGE_OUTPUT_KIND_NAMES), context.temp_allocator)
	foliage_combo_items(FOLIAGE_OUTPUT_KIND_NAMES[:], output_items)
	FOLIAGE_EDITOR.output_kind_combo = foliage_combo(
		column, "foliage.output_kind", &FOLIAGE_CONTROL_STYLE, output_items, i32(FOLIAGE_EDITOR.species.output.kind),
	)
	FOLIAGE_EDITOR.output_kind_last = i32(FOLIAGE_EDITOR.species.output.kind)
	FOLIAGE_EDITOR.write_lods_check = foliage_check(column, "foliage.write_lods", "Write LOD chain", &FOLIAGE_CHECK_STYLE, FOLIAGE_EDITOR.species.output.write_lods)

	foliage_group_label(column, "Viewport")
	FOLIAGE_EDITOR.preview_check = foliage_check(column, "foliage.preview", "Foliage editor viewport", &FOLIAGE_CHECK_STYLE, FOLIAGE_EDITOR.show_preview)
	foliage_tip(FOLIAGE_EDITOR.preview_check, "Switches the main viewport to the dedicated map-free foliage viewport with a ground plane and close-up framing while this panel is visible; exiting restores the level view and camera.")
	FOLIAGE_EDITOR.skeleton_check = foliage_check(column, "foliage.skeleton", "Show skeleton lines", &FOLIAGE_CHECK_STYLE, FOLIAGE_EDITOR.show_skeleton)
	foliage_tip(FOLIAGE_EDITOR.skeleton_check, "Draws the generated branch skeleton on overlay line layer 3.")
	FOLIAGE_EDITOR.sockets_check = foliage_check(column, "foliage.sockets", "Show socket frames", &FOLIAGE_CHECK_STYLE, FOLIAGE_EDITOR.show_sockets)
	foliage_tip(FOLIAGE_EDITOR.sockets_check, "Draws the foliage socket catalog axes (X red, Y forward green, Z normal blue) on overlay line layer 3.")
	camera_row := foliage_hbox(column, "foliage.camera.row", &FOLIAGE_ROW_STYLE)
	foliage_button(camera_row, "foliage.reframe", "Reframe Camera", &FOLIAGE_CONTROL_STYLE, foliage_reframe_pressed)
	foliage_tip(camera_row, "Frames the species close up again on the foliage ground plane.")
	foliage_label(column, "foliage.preview_lod.label", "Preview LOD", &FOLIAGE_LABEL_STYLE)
	lod_names := [FOLIAGE_MAX_LODS]string{"LOD 0", "LOD 1", "LOD 2", "LOD 3"}
	lod_items := make([]CoreUI.UI_Widget_String, FOLIAGE_MAX_LODS, context.temp_allocator)
	foliage_combo_items(lod_names[:], lod_items)
	FOLIAGE_EDITOR.preview_lod_combo = foliage_combo(column, "foliage.preview_lod", &FOLIAGE_CONTROL_STYLE, lod_items, 0)
	FOLIAGE_EDITOR.preview_lod_last = 0
	FOLIAGE_EDITOR.preview_lod = 0

	foliage_group_label(column, "Output Parts")
	FOLIAGE_EDITOR.parts_split_check = foliage_check(column, "foliage.parts_split", "Separate trunk/branch meshes", &FOLIAGE_CHECK_STYLE, FOLIAGE_EDITOR.species.parts.separate_trunk_branches)
	foliage_tip(FOLIAGE_EDITOR.parts_split_check, "Cooks the trunk (including roots) and branches (including leaves) as separate reusable assets instead of one combined mesh.")
	FOLIAGE_EDITOR.trunk_reuse_box = foliage_labeled_text(column, "trunk_reuse", "Trunk reuse", FOLIAGE_EDITOR.species.parts.trunk_reuse.source, 192)
	foliage_tip(FOLIAGE_EDITOR.trunk_reuse_box, "Optional asset-root-relative baked trunk asset to reuse instead of regenerating it.")
	FOLIAGE_EDITOR.branch_reuse_box = foliage_labeled_text(column, "branch_reuse", "Branch reuse", FOLIAGE_EDITOR.species.parts.branch_reuse.source, 192)
	foliage_tip(FOLIAGE_EDITOR.branch_reuse_box, "Optional asset-root-relative baked branch asset to reuse instead of regenerating it.")

	foliage_group_label(column, "Modular Assets")
	FOLIAGE_EDITOR.modular_leaf_box = foliage_labeled_text(column, "modular_leaf", "Leaf asset", "", 192)
	foliage_tip(FOLIAGE_EDITOR.modular_leaf_box, "Optional asset-root-relative .bmodel attached at leaf cluster sockets; missing assets fall back to procedural leaves.")
	FOLIAGE_EDITOR.modular_leaf_replace_check = foliage_check(column, "foliage.modular_leaf_replace", "Replace procedural leaves", &FOLIAGE_CHECK_STYLE, true)
	foliage_tip(FOLIAGE_EDITOR.modular_leaf_replace_check, "When checked, resolved leaf cluster assets replace procedural leaves; otherwise modular geometry is added on top.")
	FOLIAGE_EDITOR.modular_branch_box = foliage_labeled_text(column, "modular_branch", "Branch tip asset", "", 192)
	foliage_tip(FOLIAGE_EDITOR.modular_branch_box, "Optional asset-root-relative .bmodel attached at terminal branch tip sockets.")
	FOLIAGE_EDITOR.modular_trunk_box = foliage_labeled_text(column, "modular_trunk", "Trunk top asset", "", 192)
	foliage_tip(FOLIAGE_EDITOR.modular_trunk_box, "Optional asset-root-relative .bmodel attached at terminal trunk top sockets.")

	foliage_group_label(column, "LOD and Skeleton")
	foliage_uint_slider_row(column, "lod_count", "LOD count", CoreUI.UI_Slider_Opts{min = 1, max = 4, value = f32(FOLIAGE_EDITOR.species.lod.count), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.lod.count)
	foliage_centered_slider_row(column, "lod_distance_1", "LOD 1 start", CoreUI.UI_Slider_Opts{min = 0.1, max = 500, value = FOLIAGE_EDITOR.species.lod.distances[1], step = 0.5}, "%.1f m", &FOLIAGE_EDITOR.species.lod.distances[1])
	foliage_centered_slider_row(column, "lod_distance_2", "LOD 2 start", CoreUI.UI_Slider_Opts{min = 0.1, max = 500, value = FOLIAGE_EDITOR.species.lod.distances[2], step = 0.5}, "%.1f m", &FOLIAGE_EDITOR.species.lod.distances[2])
	foliage_centered_slider_row(column, "lod_distance_3", "LOD 3 start", CoreUI.UI_Slider_Opts{min = 0.1, max = 500, value = FOLIAGE_EDITOR.species.lod.distances[3], step = 0.5}, "%.1f m", &FOLIAGE_EDITOR.species.lod.distances[3])
	foliage_uint_slider_row(column, "bone_limit", "Bone limit", CoreUI.UI_Slider_Opts{min = 1, max = 255, value = f32(FOLIAGE_EDITOR.species.animation.bone_limit), step = 1}, "%.0f", &FOLIAGE_EDITOR.species.animation.bone_limit)
	foliage_centered_slider_row(column, "sway_amplitude", "Sway amplitude", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.animation.sway_amplitude, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.animation.sway_amplitude)

	foliage_group_label(column, "Skeletal Constraints")
	FOLIAGE_EDITOR.constraint_enabled_check = foliage_check(
		column, "foliage.constraints", "Enable bone constraints", &FOLIAGE_CHECK_STYLE,
		FOLIAGE_EDITOR.species.constraints.enabled,
	)
	foliage_tip(
		FOLIAGE_EDITOR.constraint_enabled_check,
		"Writes per-bone stiffness, swing/twist limits and breakability into the cooked .bSK rig.",
	)
	foliage_label(column, "foliage.constraint_style.label", "Bone style", &FOLIAGE_LABEL_STYLE)
	constraint_style_names := [2]string{"Absolute", "Relative"}
	constraint_style_items := make([]CoreUI.UI_Widget_String, 2, context.temp_allocator)
	foliage_combo_items(constraint_style_names[:], constraint_style_items)
	FOLIAGE_EDITOR.constraint_style_combo = foliage_combo(
		column, "foliage.constraint_style", &FOLIAGE_CONTROL_STYLE, constraint_style_items,
		i32(FOLIAGE_EDITOR.species.constraints.bone_style),
	)
	FOLIAGE_EDITOR.constraint_style_last = i32(FOLIAGE_EDITOR.species.constraints.bone_style)
	foliage_centered_slider_row(column, "constraint_stiffness", "Stiffness", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.constraints.stiffness, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.constraints.stiffness)
	foliage_centered_slider_row(column, "constraint_damping", "Damping", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.constraints.damping, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.constraints.damping)
	foliage_centered_slider_row(column, "constraint_bend", "Bend limit", CoreUI.UI_Slider_Opts{min = 0, max = 180, value = FOLIAGE_EDITOR.species.constraints.bend_limit_deg, step = 1}, "%.0f deg", &FOLIAGE_EDITOR.species.constraints.bend_limit_deg)
	foliage_centered_slider_row(column, "constraint_twist", "Twist limit", CoreUI.UI_Slider_Opts{min = 0, max = 180, value = FOLIAGE_EDITOR.species.constraints.twist_limit_deg, step = 1}, "%.0f deg", &FOLIAGE_EDITOR.species.constraints.twist_limit_deg)
	foliage_centered_slider_row(column, "constraint_radial", "Radial scalar", CoreUI.UI_Slider_Opts{min = 0, max = 4, value = FOLIAGE_EDITOR.species.constraints.radial_scalar, step = 0.05}, "%.2f", &FOLIAGE_EDITOR.species.constraints.radial_scalar)
	foliage_centered_slider_row(column, "constraint_length", "Length scalar", CoreUI.UI_Slider_Opts{min = 0, max = 4, value = FOLIAGE_EDITOR.species.constraints.length_scalar, step = 0.05}, "%.2f", &FOLIAGE_EDITOR.species.constraints.length_scalar)
	foliage_centered_slider_row(column, "constraint_density", "Constraint density", CoreUI.UI_Slider_Opts{min = 0, max = 4, value = FOLIAGE_EDITOR.species.constraints.density, step = 0.05}, "%.2f", &FOLIAGE_EDITOR.species.constraints.density)
	foliage_centered_slider_row(column, "constraint_breakable", "Breakable chance", CoreUI.UI_Slider_Opts{min = 0, max = 1, value = FOLIAGE_EDITOR.species.constraints.breakable_chance, step = 0.01}, "%.2f", &FOLIAGE_EDITOR.species.constraints.breakable_chance)

	foliage_group_label(column, "Export")
	row := foliage_hbox(column, "foliage.export.row", &FOLIAGE_ROW_STYLE)
	foliage_button(row, "foliage.bake", "Bake Model", &FOLIAGE_CONTROL_STYLE, foliage_bake_pressed)
	row = foliage_hbox(column, "foliage.bake.cancel.row", &FOLIAGE_ROW_STYLE)
	cancel_bake := foliage_button(row, "foliage.bake_cancel", "Cancel Bake", &FOLIAGE_CONTROL_STYLE, foliage_bake_cancel_pressed)
	foliage_tip(cancel_bake, "Cancels a running foliage bake job and discards its result.")
}

@(private)
foliage_build_diagnostics_panel :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	foliage_panel_begin(.Diagnostics, panel, ui_ctx, widgets)
	column := foliage_panel_column(panel, "diagnostics")
	if column == 0 do return

	foliage_group_label(column, "Diagnostics")
	FOLIAGE_EDITOR.status_label = foliage_label(column, "foliage.status", "Foliage: initializing", &FOLIAGE_NOTE_STYLE)
	FOLIAGE_EDITOR.diag_label = foliage_label(column, "foliage.diagnostics", "", &FOLIAGE_NOTE_STYLE)
}

foliage_panels_ready :: proc() {
	if !FOLIAGE_EDITOR.initialized do return
	foliage_refresh_library()
	foliage_controls_from_species()
	FOLIAGE_EDITOR.built = true
	foliage_validate_and_report()
}

foliage_ui_free :: proc() {
	allocator := EXT.allocator
	if allocator.procedure == nil do allocator = context.allocator
	foliage_jobs_cancel_work()
	foliage_exit_viewport_mode()
	foliage_clear_preview_publish()
	foliage_species_free(&FOLIAGE_EDITOR.species, allocator)
	foliage_generation_free(&FOLIAGE_EDITOR.generation, runtime.heap_allocator())
	foliage_species_free(&FOLIAGE_EDITOR.variation_species, allocator)
	foliage_generation_free(&FOLIAGE_EDITOR.variation_generation, runtime.heap_allocator())
	foliage_library_free(allocator)
	foliage_set_owned(&FOLIAGE_EDITOR.loaded_path, "", allocator)
	delete(FOLIAGE_EDITOR.float_binds)
	delete(FOLIAGE_EDITOR.uint_binds)
	delete(FOLIAGE_EDITOR.preview_mesh_verts)
	delete(FOLIAGE_EDITOR.preview_line_verts)
	FOLIAGE_EDITOR = {}
}

foliage_ui_unload :: proc() {
	foliage_ui_free()
	foliage_jobs_shutdown()
}
