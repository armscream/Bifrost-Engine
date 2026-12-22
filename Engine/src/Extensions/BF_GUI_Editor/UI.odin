// Engine/src/Extensions/BF_GUI_Editor/UI.odin
//
// The WYSIWYG CalcUI scene editor panel. The canonical document is a
// BF_UI/CalcUI Scene_Doc; a live preview is instantiated into a stage panel,
// and the tree, inspector, overlay canvas and host history all edit that same
// document.
package BF_GUI_Editor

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

GUI_EDITOR_TOOL_KEY       :: "gui_editor"
GUI_EDITOR_TITLE          :: "UI Editor"
GUI_EDITOR_HIERARCHY_KEY  :: "gui_editor_hierarchy"
GUI_EDITOR_INSPECTOR_KEY  :: "gui_editor"
GUI_EDITOR_HOST_KEY       :: "level_editor"
GUI_EDITOR_INSPECTOR_HOST :: "inspector"
GUI_EDITOR_DIALOG_OPEN    :: "gui_editor/open"
GUI_EDITOR_DIALOG_SAVE    :: "gui_editor/save"
GUI_EDITOR_ADD_TREE_ROW   :: f32(18)

@(private)
GUI_EDITOR_FILE_FILTERS := [?]CoreEditor.File_Dialog_Filter {
	{name = cstring("CalcUI scene"), pattern = cstring("scene")},
	{name = cstring("Text scene"), pattern = cstring("txt")},
	{name = cstring("All files"), pattern = cstring("*")},
}

GUI_Editor_Mode :: enum u8 {
	Design,
	Play,
}

GUI_Editor_Drag_Mode :: enum u8 {
	None,
	Move,
	Resize,
	Pan,
}

GUI_Editor_Align_Action :: enum u8 {
	Left,
	HCenter,
	Right,
	Top,
	VCenter,
	Bottom,
}

GUI_Editor_Context_Action :: enum u8 {
	Duplicate,
	Delete,
	Move_Up,
	Move_Down,
	Add_Panel,
	Add_Label,
	Add_Button,
}

GUI_EDITOR_CONTEXT_ACTION_COUNT :: 7

GUI_Editor_Inspector_Field :: struct {
	key:              string, // owned
	kind:             CoreUI.UI_Scene_Property_Kind,
	editor:           u64,
	reset_button:     u64,
	had_property:     bool,
	is_custom:        bool,
	initial_text:     string, // owned display text at build time
	initial_checked:  bool,
	initial_selected: i32,
	options:          string, // owned comma-separated choices for Enum
}

GUI_Editor_Drag_Item :: struct {
	uid:         u64,
	offsets:     [4]f32,
	anchors:     [4]f32,
	live:        u64,
	start_rect:  [4]f32,
	parent_rect: [4]f32,
	parent_uid:  u64,
	positionable: bool,
}

GUI_Editor_Drag :: struct {
	armed:        bool,
	active:       bool,
	mode:         GUI_Editor_Drag_Mode,
	handle:       int,
	start_pointer:[2]f32,
	before_text:  string, // owned snapshot for undo/cancel
	label:        string,
	items:        [dynamic]GUI_Editor_Drag_Item,
	x_lines:      [dynamic]f32,
	y_lines:      [dynamic]f32,
	guide_x:      [4]f32,
	guide_y:      [4]f32,
	guide_x_count: int,
	guide_y_count: int,
	last_dx:      f32,
	last_dy:      f32,
	dirty_visual: bool,
}

GUI_Editor_Panel :: struct {
	ready:       bool,
	panel_handle:u64,
	root_widget: u64,

	doc_handle:  u64,
	path:        string, // owned
	saved_text:  string, // owned
	modified:    bool,
	mode:        GUI_Editor_Mode,

	selection:   [dynamic]u64,
	selected_uid:u64,

	// Widgets: toolbar
	title_label: u64,
	play_button: u64,
	device_combo:u64,
	device_last: i32,
	widget_tree: u64,
	widget_tree_scroll: u64,
	widget_tree_types: [dynamic]string,
	add_button:  u64,
	was_shown:   bool,

	// Tree
	tree:        u64,
	tree_labels: [dynamic]string,
	tree_uids:   [dynamic]u64,
	tree_last_selected: i32,
	tree_drag_uid: u64,
	tree_drag_start: [2]f32,
	tree_dragging: bool,
	tree_drag_hover_uid: u64,
	tree_drag_before: string, // owned snapshot for undo
	context_menu: u64,
	context_uid: u64,

	// Stage viewport
	viewport:    u64,
	stage:       u64,
	overlay:     u64,
	preview_root:u64,
	preview_doc: u64, // derived document with geometry scaled by the zoom
	preview_zoom:f32,
	preview_mode_play: bool,
	stage_w:     f32,
	stage_h:     f32,
	zoom:        f32,
	zoom_auto:   bool,
	hover_uid:   u64,
	pan:         [2]f32,
	scroll_drag_active: bool,
	scroll_drag_axis:   int,
	scroll_drag_grab:   f32,
	stage_offsets_last: [4]f32,
	stage_offsets_valid: bool,
	viewport_rect: [4]f32,
	viewport_rect_valid: bool,
	stage_origin: [2]f32,
	stage_origin_valid: bool,

	// Inspector
	inspector_scroll: u64,
	inspector_column: u64,
	inspector_apply_button: u64,
	inspector_fit_width: f32,
	inspector_fields: [dynamic]GUI_Editor_Inspector_Field,
	inspector_multi: bool,
	inspector_name_initial: string, // owned
	inspector_name_widget: u64,
	name_box:    u64,
	preset_combo:u64,
	preset_last: i32,
	preset_initial: [4]f32,
	type_label:  u64,
	path_label:  u64,
	prop_key_box: u64,
	prop_value_box: u64,
	add_prop_button: u64,

	// Status and logs
	status_label: u64,
	issue_label:  u64,
	event_label:  u64,

	// Connections editor (built inside the inspector column)
	connections_column: u64,
	conn_signal_box:    u64,
	conn_from_box:      u64,
	conn_to_box:        u64,
	conn_method_box:    u64,
	conn_add_button:    u64,

	// Live preview handles keyed by Scene_Doc node uid
	preview_widgets: map[u64]u64,

	// Pointer interaction
	drag: GUI_Editor_Drag,
	panning: bool,
	pan_last: [2]f32,
	right_pan_armed:  bool,
	right_pan_active: bool,
	right_pan_start:  [2]f32,
	right_click_uid:  u64,
}

@(private)
PANEL: GUI_Editor_Panel

// --- widget helpers ---------------------------------------------------------

@(private)
gw :: proc() -> ^CoreUI.UI_Widget_Service {
	return EXT.widgets
}

@(private)
gui_make_panel :: proc(
	parent: u64, name: string, offsets: [4]f32, style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	w := gw()
	if w == nil || w.make_panel == nil || EXT.ui_ctx == nil do return 0
	return w.make_panel(
		w.instance, EXT.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets, style,
	)
}

@(private)
gui_make_label :: proc(
	parent: u64, name, text: string, style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	return CoreUI.ui_editor_make_label(gw(), EXT.ui_ctx, parent, name, text, style)
}

@(private)
gui_make_button :: proc(
	parent: u64, name, text: string,
	callback: CoreUI.UI_Widget_Pressed,
	style: ^CoreUI.UI_Widget_Style,
	user: rawptr = nil,
) -> u64 {
	return CoreUI.ui_editor_make_button(
		gw(), EXT.ui_ctx, parent, name, text, style, callback, user,
	)
}

@(private)
gui_editor_make_toolbar_button :: proc(
	parent: u64, name, text: string,
	callback: CoreUI.UI_Widget_Pressed,
	width: f32, user: rawptr = nil,
) -> u64 {
	return gui_editor_make_fixed_button(parent, name, text, callback, width, 20, user)
}

@(private)
gui_editor_make_fixed_button :: proc(
	parent: u64, name, text: string,
	callback: CoreUI.UI_Widget_Pressed,
	width, height: f32, user: rawptr = nil,
) -> u64 {
	style := GUI_EDITOR_TOOLBAR_BUTTON_STYLE
	style.min_size = {width, height}
	return gui_make_button(parent, name, text, callback, &style, user)
}

@(private)
gui_make_text_box :: proc(
	parent: u64, name, text: string, style: ^CoreUI.UI_Widget_Style, max_len: i32,
) -> u64 {
	return CoreUI.ui_editor_make_text_box(gw(), EXT.ui_ctx, parent, name, text, style, max_len)
}

@(private)
gui_make_combo :: proc(
	parent: u64, name: string, items: []string, selected: i32,
	style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	return CoreUI.ui_editor_make_combo(gw(), EXT.ui_ctx, parent, name, items, selected, style)
}

@(private)
gui_make_check :: proc(
	parent: u64, name, text: string, on: bool, style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	return CoreUI.ui_editor_make_check(gw(), EXT.ui_ctx, parent, name, text, style, on)
}

@(private)
gui_make_vbox :: proc(parent: u64, name: string, style: ^CoreUI.UI_Widget_Style) -> u64 {
	return CoreUI.ui_editor_make_vbox(gw(), EXT.ui_ctx, parent, name, style)
}

@(private)
gui_make_hbox :: proc(parent: u64, name: string, style: ^CoreUI.UI_Widget_Style) -> u64 {
	return CoreUI.ui_editor_make_hbox(gw(), EXT.ui_ctx, parent, name, style)
}

@(private)
gui_make_scroll :: proc(
	parent: u64, name: string, offsets: [4]f32, style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	return CoreUI.ui_editor_make_scroll(gw(), EXT.ui_ctx, parent, name, offsets, style)
}

@(private)
gui_make_tree :: proc(parent: u64, name: string, style: ^CoreUI.UI_Widget_Style) -> u64 {
	w := gw()
	if w == nil || w.make_tree == nil || EXT.ui_ctx == nil do return 0
	return w.make_tree(
		w.instance, EXT.ui_ctx, parent,
		raw_data(name), u32(len(name)), {0, 0, 0, 0}, style,
	)
}

@(private)
gui_make_context_menu :: proc(
	parent: u64, name: string, style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	w := gw()
	if w == nil || w.make_context_menu == nil || EXT.ui_ctx == nil do return 0
	return w.make_context_menu(
		w.instance, EXT.ui_ctx, parent,
		raw_data(name), u32(len(name)), style,
		gui_editor_context_selected, rawptr(&PANEL),
	)
}

@(private)
gui_set_text :: proc(widget: u64, text: string) {
	if widget == 0 do return
	CoreUI.ui_editor_set_text(gw(), EXT.ui_ctx, widget, text)
}

@(private)
gui_set_enabled :: proc(widget: u64, enabled: bool) {
	if widget == 0 do return
	CoreUI.ui_editor_set_enabled(gw(), EXT.ui_ctx, widget, enabled)
}

@(private)
gui_set_visible :: proc(widget: u64, visible: bool) {
	if widget == 0 do return
	w := gw()
	if w == nil || w.set_visible == nil || EXT.ui_ctx == nil do return
	w.set_visible(w.instance, EXT.ui_ctx, widget, visible)
}

@(private)
gui_get_text_raw :: proc(widget: u64, buf: []u8) -> string {
	w := gw()
	if w == nil || w.get_text == nil || EXT.ui_ctx == nil || widget == 0 do return ""
	n := w.get_text(w.instance, EXT.ui_ctx, widget, raw_data(buf), u32(len(buf)))
	if int(n) > len(buf) do n = u32(len(buf))
	return string(buf[:n])
}

@(private)
gui_clear_container :: proc(container: u64) {
	w := gw()
	if w == nil || w.widget_child_count == nil || w.widget_child == nil ||
	   w.widget_free == nil || container == 0 || EXT.ui_ctx == nil {
		return
	}
	count := int(w.widget_child_count(w.instance, EXT.ui_ctx, container))
	if count <= 0 do return
	children := make([]u64, count, context.temp_allocator)
	for i in 0 ..< count {
		children[i] = w.widget_child(w.instance, EXT.ui_ctx, container, i32(i))
	}
	for child in children {
		if child != 0 do _ = w.widget_free(w.instance, EXT.ui_ctx, child)
	}
}

@(private)
gui_make_canvas :: proc(
	parent: u64, name: string, style: ^CoreUI.UI_Widget_Style,
	paint: CoreUI.UI_Widget_Canvas_Paint, user: rawptr,
) -> u64 {
	w := gw()
	if w == nil || w.make_canvas == nil || EXT.ui_ctx == nil do return 0
	return w.make_canvas(
		w.instance, EXT.ui_ctx, parent,
		raw_data(name), u32(len(name)), {0, 0, 0, 0}, style, 0, paint, user,
	)
}


@(private)
gui_set_tooltip :: proc(widget: u64, text: string) {
	w := gw()
	if w == nil || w.set_tooltip == nil || EXT.ui_ctx == nil || widget == 0 do return
	w.set_tooltip(w.instance, EXT.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
gui_set_mouse_filter :: proc(widget: u64, filter: CoreUI.UI_Mouse_Filter) {
	w := gw()
	if w == nil || w.set_mouse_filter == nil || EXT.ui_ctx == nil || widget == 0 do return
	w.set_mouse_filter(w.instance, EXT.ui_ctx, widget, filter)
}

@(private)
gui_set_offsets :: proc(widget: u64, offsets: [4]f32) {
	w := gw()
	if w == nil || w.set_offsets == nil || EXT.ui_ctx == nil || widget == 0 do return
	w.set_offsets(w.instance, EXT.ui_ctx, widget, offsets)
}

@(private)
gui_set_anchors :: proc(widget: u64, anchors: [4]f32) {
	w := gw()
	if w == nil || w.set_anchors == nil || EXT.ui_ctx == nil || widget == 0 do return
	w.set_anchors(w.instance, EXT.ui_ctx, widget, anchors)
}

@(private)
gui_get_rect :: proc(widget: u64) -> (rect: [4]f32, ok: bool) {
	w := gw()
	if w == nil || w.get_rect == nil || EXT.ui_ctx == nil || widget == 0 do return {}, false
	ok = w.get_rect(w.instance, EXT.ui_ctx, widget, &rect[0])
	return
}

@(private)
gui_widget_global_rect :: proc(widget: u64) -> (rect: [4]f32, ok: bool) {
	w := gw()
	if w == nil || w.widget_global_rect == nil || EXT.ui_ctx == nil || widget == 0 {
		return {}, false
	}
	ok = w.widget_global_rect(w.instance, EXT.ui_ctx, widget, &rect[0])
	return
}

@(private)
gui_widget_alive :: proc(widget: u64) -> bool {
	w := gw()
	if w == nil || w.widget_alive == nil || EXT.ui_ctx == nil || widget == 0 do return false
	return w.widget_alive(w.instance, EXT.ui_ctx, widget)
}

@(private)
gui_widget_shown :: proc(widget: u64) -> bool {
	w := gw()
	if w == nil || EXT.ui_ctx == nil do return false
	if w.get_shown != nil do return w.get_shown(w.instance, EXT.ui_ctx, widget)
	if w.get_visible != nil do return w.get_visible(w.instance, EXT.ui_ctx, widget)
	return widget != 0
}

@(private)
gui_pointer_state :: proc() -> CoreUI.UI_Pointer_State {
	w := gw()
	if w == nil || w.pointer_state == nil || EXT.ui_ctx == nil do return {}
	return w.pointer_state(w.instance, EXT.ui_ctx)
}

@(private)
gui_focused_widget :: proc() -> u64 {
	w := gw()
	if w == nil || w.focused_widget == nil || EXT.ui_ctx == nil do return 0
	return w.focused_widget(w.instance, EXT.ui_ctx)
}

@(private)
gui_tree_clear :: proc(tree: u64) {
	w := gw()
	if w == nil || w.tree_clear == nil || EXT.ui_ctx == nil || tree == 0 do return
	w.tree_clear(w.instance, EXT.ui_ctx, tree)
}

@(private)
gui_tree_add :: proc(tree: u64, text: string, parent: i32) -> i32 {
	w := gw()
	if w == nil || w.tree_add == nil || EXT.ui_ctx == nil || tree == 0 do return -1
	return w.tree_add(w.instance, EXT.ui_ctx, tree, raw_data(text), u32(len(text)), parent)
}

@(private)
gui_tree_selected :: proc(tree: u64) -> i32 {
	w := gw()
	if w == nil || w.tree_selected == nil || EXT.ui_ctx == nil || tree == 0 do return -1
	return w.tree_selected(w.instance, EXT.ui_ctx, tree)
}

@(private)
gui_tree_set_selected :: proc(tree: u64, index: i32) {
	w := gw()
	if w == nil || w.tree_set_selected == nil || EXT.ui_ctx == nil || tree == 0 do return
	w.tree_set_selected(w.instance, EXT.ui_ctx, tree, index)
}

@(private)
gui_tree_set_expanded :: proc(tree: u64, index: i32, expanded: bool) {
	w := gw()
	if w == nil || w.tree_set_expanded == nil || EXT.ui_ctx == nil || tree == 0 do return
	w.tree_set_expanded(w.instance, EXT.ui_ctx, tree, index, expanded)
}

@(private)
gui_tree_expanded :: proc(tree: u64, index: i32) -> bool {
	w := gw()
	if w == nil || w.tree_expanded == nil || EXT.ui_ctx == nil || tree == 0 do return false
	return w.tree_expanded(w.instance, EXT.ui_ctx, tree, index)
}

@(private)
gui_set_min_size :: proc(widget: u64, width, height: f32) {
	w := gw()
	if w == nil || w.set_min_size == nil || EXT.ui_ctx == nil || widget == 0 do return
	w.set_min_size(w.instance, EXT.ui_ctx, widget, width, height)
}

@(private)
gui_tree_item_at_point :: proc(tree: u64, x, y: f32) -> i32 {
	w := gw()
	if w == nil || w.tree_item_at_point == nil || EXT.ui_ctx == nil || tree == 0 do return -1
	return w.tree_item_at_point(w.instance, EXT.ui_ctx, tree, x, y)
}

@(private)
gui_tree_set_selected_top :: proc(tree: u64, index: i32) {
	w := gw()
	if w == nil || EXT.ui_ctx == nil || tree == 0 do return
	if w.tree_set_selected_top != nil {
		w.tree_set_selected_top(w.instance, EXT.ui_ctx, tree, index)
	} else if w.tree_set_selected != nil {
		w.tree_set_selected(w.instance, EXT.ui_ctx, tree, index)
	}
}

// --- selection --------------------------------------------------------------

@(private)
gui_editor_selection_has :: proc(uid: u64) -> bool {
	if uid == 0 do return false
	for id in PANEL.selection {
		if id == uid do return true
	}
	return false
}

@(private)
gui_editor_selection_clear :: proc() {
	clear(&PANEL.selection)
	PANEL.selected_uid = 0
}

@(private)
gui_editor_selection_set_single :: proc(uid: u64) {
	clear(&PANEL.selection)
	if uid != 0 {
		append(&PANEL.selection, uid)
		PANEL.selected_uid = uid
	} else {
		PANEL.selected_uid = 0
	}
}

@(private)
gui_editor_selection_toggle :: proc(uid: u64) {
	if uid == 0 do return
	for id, i in PANEL.selection {
		if id == uid {
			ordered_remove(&PANEL.selection, i)
			if PANEL.selected_uid == uid {
				if len(PANEL.selection) > 0 {
					PANEL.selected_uid = PANEL.selection[len(PANEL.selection) - 1]
				} else {
					PANEL.selected_uid = 0
				}
			}
			return
		}
	}
	append(&PANEL.selection, uid)
	PANEL.selected_uid = uid
}

@(private)
gui_editor_selection_add :: proc(uid: u64) {
	if uid == 0 || gui_editor_selection_has(uid) do return
	append(&PANEL.selection, uid)
	PANEL.selected_uid = uid
}

@(private)
gui_editor_selection_set_list :: proc(uids: []u64, primary: u64 = 0) {
	clear(&PANEL.selection)
	for uid in uids {
		if uid != 0 do append(&PANEL.selection, uid)
	}
	if primary != 0 && gui_editor_selection_has(primary) {
		PANEL.selected_uid = primary
	} else if len(PANEL.selection) > 0 {
		PANEL.selected_uid = PANEL.selection[len(PANEL.selection) - 1]
	} else {
		PANEL.selected_uid = 0
	}
}

@(private)
gui_editor_selection_root_index :: proc() -> int {
	if PANEL.doc_handle == 0 do return -1
	count := gui_editor_node_count()
	for i in 0 ..< count {
		info, ok := gui_editor_node_info(i)
		if ok && info.parent.len == 0 do return i
	}
	if count > 0 do return 0
	return -1
}

@(private)
gui_editor_select_path :: proc(path: string) -> u64 {
	if PANEL.doc_handle == 0 do return 0
	count := gui_editor_node_count()
	if len(path) > 0 {
		for i in 0 ..< count {
			info, ok := gui_editor_node_info(i)
			if ok && gui_editor_ws(info.path) == path do return info.uid
		}
	}
	root := gui_editor_selection_root_index()
	if root >= 0 {
		info, ok := gui_editor_node_info(root)
		if ok do return info.uid
	}
	return 0
}

// --- document access --------------------------------------------------------

@(private)
gui_editor_node_count :: proc() -> int {
	w := gw()
	if w == nil || w.scene_doc_node_count == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 {
		return 0
	}
	return int(w.scene_doc_node_count(w.instance, EXT.ui_ctx, PANEL.doc_handle))
}

@(private)
gui_editor_node_info :: proc(index: int) -> (CoreUI.UI_Scene_Node_Info, bool) {
	w := gw()
	if w == nil || w.scene_doc_node_info == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 || index < 0 {
		return {}, false
	}
	info: CoreUI.UI_Scene_Node_Info
	if !w.scene_doc_node_info(w.instance, EXT.ui_ctx, PANEL.doc_handle, u32(index), &info) {
		return {}, false
	}
	return info, true
}

@(private)
gui_editor_find_node_index :: proc(uid: u64) -> int {
	w := gw()
	if w == nil || w.scene_doc_find_node == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 || uid == 0 {
		return -1
	}
	return int(w.scene_doc_find_node(w.instance, EXT.ui_ctx, PANEL.doc_handle, uid))
}

@(private)
gui_editor_node_property :: proc(
	index: int,
	key: string,
) -> (CoreUI.UI_Scene_Property, bool) {
	w := gw()
	if w == nil || w.scene_doc_node_property == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 || index < 0 {
		return {}, false
	}
	info, ok := gui_editor_node_info(index)
	if !ok do return {}, false
	for p in 0 ..< int(info.property_count) {
		property: CoreUI.UI_Scene_Property
		if !w.scene_doc_node_property(
			w.instance, EXT.ui_ctx, PANEL.doc_handle, u32(index), u32(p), &property,
		) {
			continue
		}
		if gui_editor_ws(property.key) == key {
			return property, true
		}
	}
	return {}, false
}

@(private)
gui_editor_node_property_value :: proc(index: int, key: string) -> (string, bool) {
	property, ok := gui_editor_node_property(index, key)
	if !ok do return "", false
	return gui_editor_ws(property.value), true
}

@(private)
gui_editor_node_property_at :: proc(
	index: int, property_index: int,
) -> (CoreUI.UI_Scene_Property, bool) {
	w := gw()
	if w == nil || w.scene_doc_node_property == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 || index < 0 || property_index < 0 {
		return {}, false
	}
	out: CoreUI.UI_Scene_Property
	if !w.scene_doc_node_property(
		w.instance, EXT.ui_ctx, PANEL.doc_handle, u32(index), u32(property_index), &out,
	) {
		return {}, false
	}
	return out, true
}

@(private)
gui_editor_ws :: proc(value: CoreUI.UI_Widget_String) -> string {
	if value.ptr == nil || value.len == 0 do return ""
	return string(value.ptr[:value.len])
}

@(private)
gui_editor_node_vec :: proc(
	index: int,
	key: string,
	out: []f32,
	allow_scalar := false,
) -> bool {
	raw, ok := gui_editor_node_property_value(index, key)
	if !ok do return false
	count := gui_editor_parse_numbers(raw, out)
	if count == len(out) {
		return true
	}
	if allow_scalar && count == 1 {
		for i in 1 ..< len(out) do out[i] = out[0]
		return true
	}
	return false
}

@(private)
gui_editor_node_anchors :: proc(index: int) -> [4]f32 {
	anchors := [4]f32{0, 0, 1, 1}
	if gui_editor_node_vec(index, GUI_EDITOR_PROP_ANCHORS, anchors[:]) do return anchors
	return anchors
}

@(private)
gui_editor_node_offsets :: proc(index: int) -> [4]f32 {
	offsets: [4]f32
	if gui_editor_node_vec(index, GUI_EDITOR_PROP_OFFSETS, offsets[:]) do return offsets
	return offsets
}

@(private)
gui_editor_node_parent_index :: proc(index: int, info: CoreUI.UI_Scene_Node_Info) -> int {
	parent := string(info.parent.ptr[:info.parent.len])
	if len(parent) == 0 do return -1
	count := gui_editor_node_count()
	for i in 0 ..< count {
		child, ok := gui_editor_node_info(i)
		if !ok do continue
		if string(child.name.ptr[:child.name.len]) == parent do return i
	}
	return -1
}

@(private)
gui_editor_decode_string :: proc(raw: string, allocator := EXT.allocator) -> string {
	w := gw()
	if w == nil || w.scene_string_decode == nil || EXT.ui_ctx == nil do return ""
	n := w.scene_string_decode(w.instance, EXT.ui_ctx, raw_data(raw), u32(len(raw)), nil, 0)
	if n == 0 do return ""
	buf := make([]u8, int(n), allocator)
	_ = w.scene_string_decode(
		w.instance, EXT.ui_ctx, raw_data(raw), u32(len(raw)), raw_data(buf), n,
	)
	return string(buf)
}

@(private)
gui_editor_encode_string :: proc(value: string, allocator := EXT.allocator) -> string {
	w := gw()
	if w == nil || w.scene_string_encode == nil || EXT.ui_ctx == nil do return ""
	n := w.scene_string_encode(w.instance, EXT.ui_ctx, raw_data(value), u32(len(value)), nil, 0)
	if n == 0 do return ""
	buf := make([]u8, int(n), allocator)
	_ = w.scene_string_encode(
		w.instance, EXT.ui_ctx, raw_data(value), u32(len(value)), raw_data(buf), n,
	)
	return string(buf)
}

@(private)
gui_editor_doc_set_property :: proc(uid: u64, key, value: string) -> bool {
	w := gw()
	if w == nil || w.scene_doc_set_property == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 {
		return false
	}
	return w.scene_doc_set_property(
		w.instance, EXT.ui_ctx, PANEL.doc_handle, uid,
		raw_data(key), u32(len(key)), raw_data(value), u32(len(value)),
	)
}

@(private)
gui_editor_doc_remove_property :: proc(uid: u64, key: string) -> bool {
	w := gw()
	if w == nil || w.scene_doc_remove_property == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 {
		return false
	}
	return w.scene_doc_remove_property(
		w.instance, EXT.ui_ctx, PANEL.doc_handle, uid, raw_data(key), u32(len(key)),
	)
}

@(private)
gui_editor_doc_text :: proc(allocator := EXT.allocator) -> string {
	w := gw()
	if w == nil || w.scene_doc_save == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 {
		return ""
	}
	n := w.scene_doc_save(w.instance, EXT.ui_ctx, PANEL.doc_handle, nil, 0)
	if n == 0 do return ""
	buf := make([]u8, int(n), allocator)
	_ = w.scene_doc_save(w.instance, EXT.ui_ctx, PANEL.doc_handle, raw_data(buf), n)
	return string(buf)
}

@(private)
gui_editor_node_path_owned :: proc(index: int, allocator := context.temp_allocator) -> string {
	info, ok := gui_editor_node_info(index)
	if !ok do return ""
	return strings.clone(string(info.path.ptr[:info.path.len]), allocator)
}

@(private)
gui_editor_selection_paths :: proc(allocator := context.temp_allocator) -> []string {
	paths := make([]string, len(PANEL.selection), allocator)
	for uid, i in PANEL.selection {
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if ok do paths[i] = strings.clone(string(info.path.ptr[:info.path.len]), allocator)
	}
	return paths
}

// --- status, title and diagnostics -----------------------------------------

@(private)
gui_editor_set_status :: proc(text: string) {
	gui_set_text(PANEL.status_label, text)
}

@(private)
gui_editor_set_event :: proc(text: string) {
	if PANEL.event_label == 0 do return
	has_text := len(text) > 0
	gui_set_visible(PANEL.event_label, has_text)
	if has_text do gui_set_text(PANEL.event_label, text)
}

@(private)
gui_editor_set_path :: proc(path: string) {
	if len(PANEL.path) > 0 do delete(PANEL.path, EXT.allocator)
	PANEL.path = ""
	if len(path) > 0 do PANEL.path = strings.clone(path, EXT.allocator)
}

@(private)
gui_editor_refresh_title :: proc() {
	if PANEL.title_label == 0 do return
	name := "Untitled scene"
	if len(PANEL.path) > 0 do name = filepath.base(PANEL.path)
	mark := ""
	if PANEL.modified do mark = " *"
	mode := ""
	if PANEL.mode == .Play do mode = "  [Play]"
	gui_set_text(PANEL.title_label, fmt.tprintf("%s%s%s", name, mark, mode))
}

@(private)
gui_editor_update_dirty :: proc() -> bool {
	if PANEL.doc_handle == 0 {
		PANEL.modified = false
		return false
	}
	text := gui_editor_doc_text(context.temp_allocator)
	PANEL.modified = text != PANEL.saved_text
	gui_editor_refresh_title()
	return PANEL.modified
}

@(private)
gui_editor_remember_saved_text :: proc() {
	text := gui_editor_doc_text(EXT.allocator)
	if len(PANEL.saved_text) > 0 do delete(PANEL.saved_text, EXT.allocator)
	PANEL.saved_text = text
	PANEL.modified = false
	gui_editor_refresh_title()
}

@(private)
gui_editor_refresh_diagnostics :: proc() {
	w := gw()
	if w == nil || w.scene_report_count == nil || w.scene_report_entry == nil ||
	   EXT.ui_ctx == nil {
		return
	}
	if w.scene_doc_validate != nil && PANEL.doc_handle != 0 {
		_ = w.scene_doc_validate(w.instance, EXT.ui_ctx, PANEL.doc_handle)
	}
	count := int(w.scene_report_count(w.instance, EXT.ui_ctx))
	if count == 0 {
		gui_set_text(PANEL.issue_label, "")
		gui_set_visible(PANEL.issue_label, false)
		return
	}
	gui_set_visible(PANEL.issue_label, true)
	first_index := 0
	first: CoreUI.UI_Scene_Diagnostic
	for i in 0 ..< count {
		entry: CoreUI.UI_Scene_Diagnostic
		if !w.scene_report_entry(w.instance, EXT.ui_ctx, u32(i), &entry) do continue
		if i == 0 {
			first = entry
			first_index = i
		} else if first.severity != .Error && entry.severity == .Error {
			first = entry
			first_index = i
		}
		if first.severity == .Error do break
	}
	_ = first_index
	severity := "issue"
	switch first.severity {
	case .Note:    severity = "note"
	case .Warning: severity = "warning"
	case .Error:   severity = "error"
	}
	message := string(first.message.ptr[:first.message.len])
	node := string(first.node.ptr[:first.node.len])
	if len(node) > 0 {
		gui_set_text(
			PANEL.issue_label,
			fmt.tprintf("%d issue(s): %s: %s (%s)", count, severity, message, node),
		)
	} else {
		gui_set_text(
			PANEL.issue_label,
			fmt.tprintf("%d issue(s): %s: %s", count, severity, message),
		)
	}
}

// --- undo history (host-backed) --------------------------------------------

GUI_Editor_Undo_Command :: struct {
	before:             string, // owned
	after:              string, // owned
	select_path:        string, // owned; selection restored on apply (redo)
	revert_select_path: string, // owned; selection restored on revert (undo)
}

@(private)
gui_editor_clear_undo :: proc() {
	ep := EXT.ep
	if ep == nil || ep.drop_external_commands == nil do return
	ep.drop_external_commands(ep.instance, rawptr(&EXT))
}

@(private)
gui_editor_undo_drop :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	if user == nil do return
	cmd := cast(^GUI_Editor_Undo_Command)user
	allocator := EXT.allocator
	if allocator.procedure == nil do allocator = context.allocator
	if len(cmd.before) > 0 do delete(cmd.before, allocator)
	if len(cmd.after) > 0 do delete(cmd.after, allocator)
	if len(cmd.select_path) > 0 do delete(cmd.select_path, allocator)
	if len(cmd.revert_select_path) > 0 do delete(cmd.revert_select_path, allocator)
	free(cmd, allocator)
}

@(private)
gui_editor_undo_apply :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	if user == nil do return false
	cmd := cast(^GUI_Editor_Undo_Command)user
	return gui_editor_restore_doc_text(cmd.after, cmd.select_path)
}

@(private)
gui_editor_undo_revert :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	if user == nil do return false
	cmd := cast(^GUI_Editor_Undo_Command)user
	path := cmd.revert_select_path
	if len(path) == 0 do path = cmd.select_path
	return gui_editor_restore_doc_text(cmd.before, path)
}

@(private)
gui_editor_undo_push :: proc(
	before: string,
	label: string,
	select_path := "",
	revert_select_path := "",
) -> bool {
	if len(before) == 0 do return false
	after := gui_editor_doc_text(EXT.allocator)
	if before == after {
		if len(after) > 0 do delete(after, EXT.allocator)
		return false
	}
	cmd := new(GUI_Editor_Undo_Command, EXT.allocator)
	if cmd == nil {
		delete(after, EXT.allocator)
		return false
	}
	cmd^ = GUI_Editor_Undo_Command{
		before      = strings.clone(before, EXT.allocator),
		after       = after,
	}
	if len(select_path) > 0 {
		cmd.select_path = strings.clone(select_path, EXT.allocator)
	}
	if len(revert_select_path) > 0 {
		cmd.revert_select_path = strings.clone(revert_select_path, EXT.allocator)
	}
	if !CoreEditor.editor_push_external_command(
		EXT.ep, rawptr(&EXT), rawptr(cmd), label,
		gui_editor_undo_apply, gui_editor_undo_revert, gui_editor_undo_drop,
	) {
		gui_editor_undo_drop(cmd)
		return false
	}
	gui_editor_update_dirty()
	return true
}

// Snapshots the document before an edit and pushes the undo command after it.
@(private)
gui_editor_begin_edit :: proc() -> string {
	return gui_editor_doc_text(EXT.allocator)
}

@(private)
gui_editor_finish_edit :: proc(before: string, label: string, revert_path := "") -> bool {
	path := gui_editor_node_path_owned(gui_editor_find_node_index(PANEL.selected_uid))
	ok := gui_editor_undo_push(before, label, path, revert_path)
	if len(before) > 0 do delete(before, EXT.allocator)
	gui_editor_update_dirty()
	return ok
}

// --- document replacement ---------------------------------------------------

@(private)
gui_editor_restore_doc_text :: proc(text: string, select_path: string) -> bool {
	w := gw()
	if w == nil || w.scene_parse == nil || w.scene_doc_destroy == nil ||
	   EXT.ui_ctx == nil || len(text) == 0 {
		return false
	}
	new_doc: u64
	if !w.scene_parse(
		w.instance, EXT.ui_ctx, raw_data(text), u32(len(text)), &new_doc,
	) || new_doc == 0 {
		return false
	}
	gui_editor_replace_document(new_doc, select_path)
	gui_editor_set_status("Restored the scene.")
	return true
}

// Swaps in a parsed/created document handle, keeping the saved file state.
@(private)
gui_editor_replace_document :: proc(new_doc: u64, select_path: string) {
	if new_doc == 0 do return
	w := gw()
	old := PANEL.doc_handle
	PANEL.doc_handle = new_doc
	if old != 0 && old != new_doc && w != nil && w.scene_doc_destroy != nil {
		_ = w.scene_doc_destroy(w.instance, EXT.ui_ctx, old)
	}
	gui_editor_reset_interaction()
	if gui_editor_read_doc_viewport() {
		gui_editor_stage_placement_invalidate()
	}
	selected := gui_editor_select_path(select_path)
	gui_editor_selection_set_single(selected)
	gui_editor_rebuild_ui()
	gui_editor_sync_device_combo()
	gui_editor_update_dirty()
	gui_editor_refresh_title()
}

// Adopts a newly opened/created document as the saved file.
@(private)
gui_editor_adopt_document :: proc(new_doc: u64, path: string, select_path: string) {
	if new_doc == 0 do return
	gui_editor_clear_undo()
	gui_editor_set_path(path)
	gui_editor_replace_document(new_doc, select_path)
	gui_editor_remember_saved_text()
	gui_editor_sync_device_combo()
}

@(private)
gui_editor_rebuild_ui :: proc() {
	if EXT.ui_ctx == nil || EXT.widgets == nil do return
	// Validate first so repaired nodes are unskipped before the preview and
	// hierarchy are built from them.
	gui_editor_refresh_diagnostics()
	gui_editor_preview_rebuild()
	gui_editor_tree_rebuild()
	gui_editor_inspector_rebuild()
	// Instantiation replaces the shared report; restore validation diagnostics.
	gui_editor_refresh_diagnostics()
}

@(private)
gui_editor_context_menu_release :: proc() {
	if PANEL.context_menu == 0 do return
	w := gw()
	if w != nil && EXT.ui_ctx != nil {
		if w.context_menu_close != nil {
			w.context_menu_close(w.instance, EXT.ui_ctx, PANEL.context_menu)
		}
		if w.widget_free != nil && gui_widget_alive(PANEL.context_menu) {
			_ = w.widget_free(w.instance, EXT.ui_ctx, PANEL.context_menu)
		}
	}
	PANEL.context_menu = 0
}

@(private)
gui_editor_select_dock_tab :: proc(host_key, tab_key: string) -> bool {
	ep := EXT.ep
	if ep == nil || ep.select_tool_tab == nil || ep.api_version < 25 do return false
	return ep.select_tool_tab(
		ep, CoreEditor.editor_string(host_key), CoreEditor.editor_string(tab_key),
	)
}

@(private)
gui_editor_focus_workspace :: proc() {
	_ = gui_editor_select_dock_tab(GUI_EDITOR_HOST_KEY, GUI_EDITOR_HIERARCHY_KEY)
	_ = gui_editor_select_dock_tab(GUI_EDITOR_INSPECTOR_HOST, GUI_EDITOR_INSPECTOR_KEY)
}

@(private)
gui_editor_reset_interaction :: proc() {
	gui_editor_drag_cancel_without_restore()
	PANEL.panning = false
	PANEL.right_pan_armed = false
	PANEL.right_pan_active = false
	PANEL.scroll_drag_active = false
	PANEL.scroll_drag_axis = 0
	PANEL.scroll_drag_grab = 0
	gui_editor_tree_drag_cancel()
	if PANEL.context_menu != 0 && EXT.widgets != nil && EXT.widgets.context_menu_close != nil {
		EXT.widgets.context_menu_close(EXT.widgets.instance, EXT.ui_ctx, PANEL.context_menu)
	}
}

// --- new / open / save ------------------------------------------------------

@(private)
gui_editor_create_blank_doc :: proc() -> u64 {
	w := gw()
	if w == nil || w.scene_doc_create == nil || w.scene_doc_add_node == nil ||
	   EXT.ui_ctx == nil {
		return 0
	}
	doc: u64
	if !w.scene_doc_create(w.instance, EXT.ui_ctx, &doc) || doc == 0 do return 0
	root_name: string = "Root"
	root_type: string = "Panel"
	root := w.scene_doc_add_node(
		w.instance, EXT.ui_ctx, doc, 0,
		raw_data(root_name), u32(len(root_name)),
		raw_data(root_type), u32(len(root_type)),
	)
	if root == 0 do return doc
	anchors_key: string = GUI_EDITOR_PROP_ANCHORS
	offsets_key: string = GUI_EDITOR_PROP_OFFSETS
	bg_key: string = "bg"
	anchors_value: string = "{0, 0, 1, 1}"
	offsets_value: string = "{0, 0, 0, 0}"
	bg_value: string = "{0.10, 0.11, 0.14, 1}"
	_ = w.scene_doc_set_property(
		w.instance, EXT.ui_ctx, doc, root,
		raw_data(anchors_key), u32(len(anchors_key)),
		raw_data(anchors_value), u32(len(anchors_value)),
	)
	_ = w.scene_doc_set_property(
		w.instance, EXT.ui_ctx, doc, root,
		raw_data(offsets_key), u32(len(offsets_key)),
		raw_data(offsets_value), u32(len(offsets_value)),
	)
	_ = w.scene_doc_set_property(
		w.instance, EXT.ui_ctx, doc, root,
		raw_data(bg_key), u32(len(bg_key)),
		raw_data(bg_value), u32(len(bg_value)),
	)
	if w.scene_doc_set_viewport != nil {
		_ = w.scene_doc_set_viewport(
			w.instance, EXT.ui_ctx, doc,
			GUI_EDITOR_DEFAULT_STAGE_W, GUI_EDITOR_DEFAULT_STAGE_H,
		)
	}
	return doc
}

gui_editor_new_scene :: proc() {
	if EXT.widgets == nil || EXT.ui_ctx == nil do return
	doc := gui_editor_create_blank_doc()
	if doc == 0 {
		gui_editor_set_status("Could not create a new UI scene.")
		return
	}
	gui_editor_adopt_document(doc, "", "")
	PANEL.stage_w = GUI_EDITOR_DEFAULT_STAGE_W
	PANEL.stage_h = GUI_EDITOR_DEFAULT_STAGE_H
	PANEL.pan = {0, 0}
	PANEL.zoom_auto = true
	gui_editor_stage_placement_invalidate()
	gui_editor_preview_rebuild()
	gui_editor_set_status("New UI scene.")
	gui_editor_set_event("")
}

@(private)
gui_editor_sync_device_combo :: proc() {
	if PANEL.device_combo == 0 do return
	if gui_editor_read_doc_viewport() {
		// Device combo is refreshed by reading the current stage size below.
	}
	PANEL.device_last = -1
	for preset, i in GUI_EDITOR_DEVICE_PRESETS {
		if abs(preset.w - PANEL.stage_w) < 0.5 && abs(preset.h - PANEL.stage_h) < 0.5 {
			PANEL.device_last = i32(i)
			break
		}
	}
	CoreUI.ui_editor_set_combo(gw(), EXT.ui_ctx, PANEL.device_combo, PANEL.device_last)
}

@(private)
gui_editor_read_doc_viewport :: proc() -> bool {
	w := gw()
	if w == nil || w.scene_doc_dock == nil || EXT.ui_ctx == nil ||
	   PANEL.doc_handle == 0 {
		return false
	}
	dock: CoreUI.UI_Scene_Dock
	if !w.scene_doc_dock(w.instance, EXT.ui_ctx, PANEL.doc_handle, &dock) do return false
	if dock.has_viewport && dock.viewport[2] > 0 && dock.viewport[3] > 0 {
		PANEL.stage_w = dock.viewport[2]
		PANEL.stage_h = dock.viewport[3]
		return true
	}
	return false
}

gui_editor_open_path :: proc(path: string) -> bool {
	w := gw()
	if w == nil || w.scene_parse == nil || EXT.ui_ctx == nil || len(path) == 0 {
		return false
	}
	data, read_err := os.read_entire_file(path, EXT.allocator)
	if read_err != nil {
		gui_editor_set_status(fmt.tprintf("Could not read %s.", path))
		return false
	}
	defer delete(data, EXT.allocator)

	new_doc: u64
	if !w.scene_parse(
		w.instance, EXT.ui_ctx, raw_data(data), u32(len(data)), &new_doc,
	) || new_doc == 0 {
		gui_editor_set_status(fmt.tprintf("Could not parse %s.", path))
		return false
	}
	PANEL.stage_w = GUI_EDITOR_DEFAULT_STAGE_W
	PANEL.stage_h = GUI_EDITOR_DEFAULT_STAGE_H
	_ = gui_editor_read_doc_viewport()
	PANEL.pan = {0, 0}
	PANEL.zoom_auto = true
	gui_editor_adopt_document(new_doc, path, "")
	gui_editor_stage_placement_invalidate()
	gui_editor_preview_rebuild()
	gui_editor_set_status(fmt.tprintf("Opened %s.", path))
	gui_editor_set_event("")
	return true
}

gui_editor_save_to_path :: proc(path: string) -> bool {
	if len(path) == 0 || PANEL.doc_handle == 0 do return false
	save_path := path
	allocated := false
	if len(filepath.ext(path)) == 0 {
		save_path = fmt.aprintf("%s.scene", path, allocator = EXT.allocator)
		allocated = true
	}
	defer if allocated do delete(save_path, EXT.allocator)

	text := gui_editor_doc_text(EXT.allocator)
	if len(text) == 0 {
		gui_editor_set_status("Could not serialize the UI scene.")
		return false
	}
	ok, message := CoreEditor.editor_write_text_atomic(save_path, text, "UI scene")
	if !ok {
		delete(text, EXT.allocator)
		if len(message) > 0 {
			gui_editor_set_status(message)
		} else {
			gui_editor_set_status("Could not save the UI scene.")
		}
		return false
	}
	gui_editor_set_path(save_path)
	if len(PANEL.saved_text) > 0 do delete(PANEL.saved_text, EXT.allocator)
	PANEL.saved_text = text
	PANEL.modified = false
	gui_editor_refresh_title()
	if len(message) > 0 {
		gui_editor_set_status(message)
	} else {
		gui_editor_set_status(fmt.tprintf("Saved %s.", save_path))
	}
	return true
}

@(private)
gui_editor_request_file :: proc(kind: CoreEditor.File_Dialog_Kind) {
	key := GUI_EDITOR_DIALOG_SAVE
	if kind == .Open do key = GUI_EDITOR_DIALOG_OPEN
	location := CoreEditor.editor_file_dialog_location("assets/ui")
	err := CoreEditor.editor_file_dialog_request(
		EXT.dialogs, CoreEditor.editor_dialog_id(key),
		GUI_EDITOR_FILE_FILTERS[:], location, kind,
	)
	if err != .None {
		gui_editor_set_status(fmt.tprintf(
			"File dialog: %s", CoreEditor.editor_file_dialog_error_text(err),
		))
	}
}

// --- toolbar callbacks ------------------------------------------------------

@(private)
gui_new_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_new_scene()
}

@(private)
gui_open_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_request_file(.Open)
}

@(private)
gui_save_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if len(PANEL.path) > 0 {
		_ = gui_editor_save_to_path(PANEL.path)
	} else {
		gui_editor_request_file(.Save)
	}
}

@(private)
gui_save_as_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_request_file(.Save)
}

@(private)
gui_undo_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ep := EXT.ep
	if ep == nil || ep.edit_undo == nil || !ep.edit_undo(ep.instance) {
		gui_editor_set_status("Nothing to undo.")
	}
}

@(private)
gui_redo_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ep := EXT.ep
	if ep == nil || ep.edit_redo == nil || !ep.edit_redo(ep.instance) {
		gui_editor_set_status("Nothing to redo.")
	}
}

@(private)
gui_play_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_toggle_play_mode()
}

gui_editor_toggle_play_mode :: proc() {
	if PANEL.mode == .Play {
		PANEL.mode = .Design
	} else {
		PANEL.mode = .Play
	}
	PANEL.hover_uid = 0
	gui_editor_reset_interaction()
	gui_editor_apply_preview_mode()
	play_text := "Play"
	if PANEL.mode == .Play do play_text = "Stop"
	gui_set_text(PANEL.play_button, play_text)
	gui_editor_refresh_title()
	if PANEL.mode == .Play {
		gui_editor_set_status("Play mode: interact with the preview; scene signals appear below.")
		gui_editor_set_event("Play mode active.")
	} else {
		gui_editor_set_status("Design mode.")
		gui_editor_set_event("")
	}
	gui_editor_preview_rebuild()
	gui_editor_inspector_step()
}

@(private)
gui_editor_zoom_apply :: proc(zoom: f32, auto: bool) {
	z := zoom
	if z <= 0 do z = 1
	PANEL.zoom = clamp(z, GUI_EDITOR_MIN_ZOOM, GUI_EDITOR_MAX_ZOOM)
	PANEL.zoom_auto = auto
	gui_editor_stage_placement_invalidate()
	gui_editor_stage_place()
	if !PANEL.zoom_auto {
		gui_editor_set_status(fmt.tprintf("Zoom: %d%%.", i32(PANEL.zoom * 100 + 0.5)))
	}
}


@(private)
gui_delete_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_delete_selection()
}

@(private)
gui_duplicate_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_duplicate_selection()
}

@(private)
gui_move_up_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_move_selection(-1)
}

@(private)
gui_move_down_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	gui_editor_move_selection(1)
}

@(private)
gui_align_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	action := GUI_Editor_Align_Action(uintptr(user))
	gui_editor_align_selection(action)
}

gui_editor_delete_selection :: proc() {
	if PANEL.doc_handle == 0 || len(PANEL.selection) == 0 {
		gui_editor_set_status("Select a non-root widget to delete.")
		return
	}
	w := gw()
	if w == nil || w.scene_doc_remove_node == nil do return
	before := gui_editor_begin_edit()
	uids := make([]u64, len(PANEL.selection), context.temp_allocator)
	copy(uids, PANEL.selection[:])
	fallback: u64 = 0
	removed := 0
	for uid in uids {
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if !ok || info.parent.len == 0 do continue
		parent := gui_editor_ws(info.parent)
		parent_uid: u64 = 0
		for i in 0 ..< gui_editor_node_count() {
			pinfo, pok := gui_editor_node_info(i)
			if pok && string(pinfo.name.ptr[:pinfo.name.len]) == parent {
				parent_uid = pinfo.uid
				break
			}
		}
		if w.scene_doc_remove_node(w.instance, EXT.ui_ctx, PANEL.doc_handle, uid) {
			removed += 1
			if fallback == 0 do fallback = parent_uid
		}
	}
	if removed == 0 {
		delete(before, EXT.allocator)
		gui_editor_set_status("Select a non-root widget to delete.")
		return
	}
	selected := fallback
	if gui_editor_find_node_index(fallback) < 0 do selected = gui_editor_select_path("")
	gui_editor_selection_set_single(selected)
	gui_editor_finish_edit(before, "Delete widgets")
	gui_editor_rebuild_ui()
	gui_editor_set_status(fmt.tprintf("Deleted %d widget(s).", removed))
}

gui_editor_duplicate_selection :: proc() {
	w := gw()
	if w == nil || w.scene_doc_duplicate_node == nil || len(PANEL.selection) == 0 {
		gui_editor_set_status("Select a non-root widget to duplicate.")
		return
	}
	previous_path := gui_editor_node_path_owned(gui_editor_find_node_index(PANEL.selected_uid))
	before := gui_editor_begin_edit()
	uids := make([]u64, len(PANEL.selection), context.temp_allocator)
	copy(uids, PANEL.selection[:])
	created: [dynamic]u64
	defer delete(created)
	for uid in uids {
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if !ok || info.parent.len == 0 do continue
		dup := w.scene_doc_duplicate_node(w.instance, EXT.ui_ctx, PANEL.doc_handle, uid)
		if dup != 0 do append(&created, dup)
	}
	if len(created) == 0 {
		delete(before, EXT.allocator)
		gui_editor_set_status("Select a non-root widget to duplicate.")
		return
	}
	gui_editor_selection_set_list(created[:], created[len(created) - 1])
	gui_editor_finish_edit(before, "Duplicate widgets", previous_path)
	gui_editor_rebuild_ui()
	gui_editor_set_status(fmt.tprintf("Duplicated %d widget(s).", len(created)))
}

gui_editor_move_selection :: proc(delta: int) {
	w := gw()
	if w == nil || w.scene_doc_move_node == nil do return
	if PANEL.selected_uid == 0 {
		gui_editor_set_status("Select a widget to move.")
		return
	}
	before := gui_editor_begin_edit()
	if !w.scene_doc_move_node(
		w.instance, EXT.ui_ctx, PANEL.doc_handle, PANEL.selected_uid, i32(delta),
	) {
		delete(before, EXT.allocator)
		if delta < 0 {
			gui_editor_set_status("Cannot move the widget up.")
		} else {
			gui_editor_set_status("Cannot move it down.")
		}
		return
	}
	if delta < 0 {
		gui_editor_finish_edit(before, "Move widget up")
	} else {
		gui_editor_finish_edit(before, "Move widget down")
	}
	gui_editor_rebuild_ui()
	if delta < 0 {
		gui_editor_set_status("Moved widget up.")
	} else {
		gui_editor_set_status("Moved widget down.")
	}
}

// --- inspector apply helper -------------------------------------------------

@(private)
gui_panel_set_path :: proc(path: string) {
	gui_editor_set_path(path)
}

// File-dialog completions, registered by Mod.odin.
gui_editor_open_dialog_result :: proc "c" (user: rawptr, path: [^]u8, path_len: u32) {
	context = runtime.default_context()
	_ = user
	if path_len == 0 do return
	gui_editor_open_path(string(path[:path_len]))
}

gui_editor_save_dialog_result :: proc "c" (user: rawptr, path: [^]u8, path_len: u32) {
	context = runtime.default_context()
	_ = user
	if path_len == 0 do return
	_ = gui_editor_save_to_path(string(path[:path_len]))
}

// --- panel construction -----------------------------------------------------

@(private)
GUI_EDITOR_FRAME_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 1, 1},
	blank       = true,
	no_margin   = true,
	clip        = true,
}

@(private)
GUI_EDITOR_ROOT_STYLE := CoreUI.UI_Widget_Style {
	has_anchors    = true,
	anchors        = {0, 0, 1, 1},
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	size_flags_v   = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight  = 1,
	clip           = true,
}

@(private)
GUI_EDITOR_TOOLBAR_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	min_size       = {0, 20},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	size_flags_v   = CoreUI.UI_SIZE_FILL,
	shrink_weight  = 1,
	clip           = true,
}

@(private)
GUI_EDITOR_TOOLBAR_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 20},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_SPACER_STYLE := CoreUI.UI_Widget_Style {
	blank         = true,
	no_margin     = true,
	min_size      = {0, 0},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
}

@(private)
GUI_EDITOR_FULL_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 18},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_TITLE_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text = {
		size = 11,
		valign = 1,
		clip = true,
		overrun = 1,
		colour = {0.68, 0.74, 0.86, 1},
	},
}

@(private)
GUI_EDITOR_TAB_ROOT_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 1, 1},
	blank       = true,
	no_margin   = true,
	clip        = true,
}

@(private)
GUI_EDITOR_HIERARCHY_COLUMN_STYLE := CoreUI.UI_Widget_Style {
	has_anchors    = true,
	anchors        = {0, 0, 1, 1},
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	size_flags_v   = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight  = 1,
	clip           = true,
}

@(private)
GUI_EDITOR_VIEWPORT_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {240, 0},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	size_flags_v  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_box       = true,
	bg            = {0.298, 0.298, 0.298, 1},
	border        = {0.175, 0.175, 0.175, 1},
	border_width  = 1,
	no_margin     = true,
	clip          = true,
}

@(private)
GUI_EDITOR_STAGE_STYLE := CoreUI.UI_Widget_Style {
	has_anchors  = true,
	anchors      = {0, 0, 0, 0},
	blank        = true,
	no_margin    = true,
	clip         = true,
	has_box      = true,
	bg           = {0.262, 0.262, 0.262, 1},
	border       = {0.20, 0.20, 0.20, 1},
	border_width = 1,
}

@(private)
GUI_EDITOR_OVERLAY_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 1, 1},
	blank       = true,
	no_margin   = true,
	clip        = true,
	text        = {size = 10, align = 0, valign = 0},
}

@(private)
GUI_EDITOR_ADD_HEADING_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	text = {
		size = 10,
		valign = 1,
		clip = true,
		overrun = 1,
		colour = {0.58, 0.66, 0.80, 1},
	},
}

@(private)
GUI_EDITOR_ADD_TREE_PANEL_STYLE := CoreUI.UI_Widget_Style {
	has_box       = true,
	bg            = {0.11, 0.12, 0.15, 1},
	border        = {0.24, 0.26, 0.31, 1},
	border_width  = 1,
	corner_radius = 2,
	min_size      = {0, 80},
	max_size      = {0, 132},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	clip          = true,
}

@(private)
GUI_EDITOR_ADD_TREE_STYLE := CoreUI.UI_Widget_Style {
	blank         = true,
	no_margin     = true,
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	clip          = true,
	text = {
		size = 11,
		clip = true,
		overrun = 1,
		colour = {0.86, 0.89, 0.94, 1},
	},
}

@(private)
GUI_EDITOR_TREE_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 80},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	clip          = true,
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_SCROLL_STYLE := CoreUI.UI_Widget_Style {
	has_anchors   = true,
	anchors       = {0, 0, 1, 1},
	blank         = true,
	no_margin     = true,
	min_size      = {0, 80},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	clip          = true,
}

@(private)
GUI_EDITOR_COLUMN_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	min_size       = {CoreUI.UI_EDITOR_CONTENT_MIN_W, 0},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	size_flags_v   = CoreUI.UI_SIZE_FILL,
	shrink_weight  = 1,
}

@(private)
GUI_EDITOR_STATUS_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 14},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, clip = true, overrun = 1, colour = {0.62, 0.68, 0.78, 1}},
}

@(private)
GUI_EDITOR_ISSUE_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 13},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, clip = true, overrun = 1, colour = {0.95, 0.72, 0.34, 1}},
}

@(private)
GUI_EDITOR_EVENT_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 13},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text          = {size = 10, valign = 1, clip = true, overrun = 1, colour = {0.55, 0.82, 0.96, 1}},
}

@(private)
GUI_EDITOR_MENU_STYLE := CoreUI.UI_Widget_Style {
	no_margin = true,
}

@(private)
GUI_EDITOR_DEVICE_COMBO_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {112, 20},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	size_flags_v  = CoreUI.UI_SIZE_FILL,
	clip          = true,
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_GROUP_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 14},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	shrink_weight = 1,
	text = {
		size = 10,
		valign = 1,
		clip = true,
		overrun = 1,
		colour = {0.58, 0.66, 0.80, 1},
	},
}

@(private)
GUI_EDITOR_FIELD_ROW_STYLE := CoreUI.UI_Widget_Style {
	blank          = true,
	no_margin      = true,
	has_separation = true,
	separation     = 3,
	min_size       = {0, 18},
	size_flags_h   = CoreUI.UI_SIZE_FILL,
	shrink_weight  = 1,
	clip           = true,
}

@(private)
GUI_EDITOR_FIELD_LABEL_STYLE := CoreUI.UI_Widget_Style {
	no_margin     = true,
	min_size      = {0, 16},
	text          = {size = 11, valign = 1, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_INPUT_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {0, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
	shrink_weight = 1,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_INLINE_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {50, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

@(private)
GUI_EDITOR_ICON_BUTTON_STYLE := CoreUI.UI_Widget_Style {
	min_size      = {24, 16},
	size_flags_h  = CoreUI.UI_SIZE_FILL,
	has_margin    = true,
	margin        = {3, 0, 3, 0},
	text          = {size = 11, align = 1, clip = true, overrun = 1},
}

@(private)
gui_editor_panel_init :: proc() {
	if EXT.allocator.procedure == nil do EXT.allocator = context.allocator
	if PANEL.selection == nil {
		PANEL.selection = make([dynamic]u64, 0, 8, EXT.allocator)
	}
	if PANEL.tree_labels == nil {
		PANEL.tree_labels = make([dynamic]string, 0, 32, EXT.allocator)
	}
	if PANEL.tree_uids == nil {
		PANEL.tree_uids = make([dynamic]u64, 0, 32, EXT.allocator)
	}
	if PANEL.widget_tree_types == nil {
		PANEL.widget_tree_types = make([dynamic]string, 0, 80, EXT.allocator)
	}
	if PANEL.inspector_fields == nil {
		PANEL.inspector_fields = make([dynamic]GUI_Editor_Inspector_Field, 0, 24, EXT.allocator)
	}
	if PANEL.drag.items == nil {
		PANEL.drag.items = make([dynamic]GUI_Editor_Drag_Item, 0, 8, EXT.allocator)
	}
	if PANEL.drag.x_lines == nil {
		PANEL.drag.x_lines = make([dynamic]f32, 0, 16, EXT.allocator)
	}
	if PANEL.drag.y_lines == nil {
		PANEL.drag.y_lines = make([dynamic]f32, 0, 16, EXT.allocator)
	}
}

@(private)
gui_editor_add_widget :: proc(type_name: string, parent_uid: u64) -> bool {
	w := gw()
	if w == nil || w.scene_doc_add_node == nil || EXT.ui_ctx == nil || PANEL.doc_handle == 0 {
		return false
	}
	parent := parent_uid
	if parent == 0 || gui_editor_find_node_index(parent) < 0 {
		parent = gui_editor_root_uid()
	}
	if parent == 0 do return false

	previous_path := gui_editor_node_path_owned(gui_editor_find_node_index(PANEL.selected_uid))
	before := gui_editor_begin_edit()
	new_uid := w.scene_doc_add_node(
		w.instance, EXT.ui_ctx, PANEL.doc_handle, parent,
		raw_data(type_name), u32(len(type_name)),
		raw_data(type_name), u32(len(type_name)),
	)
	if new_uid == 0 {
		delete(before, EXT.allocator)
		gui_editor_set_status(fmt.tprintf("Could not add a %s widget.", type_name))
		return false
	}

	width := 140
	height := 32
	if type_name == "Panel" {
		width = 180
		height = 120
	} else if type_name == "Label" {
		width = 120
		height = 24
	} else if type_name == "Button" {
		width = 120
		height = 28
	}
	_ = gui_editor_doc_set_property(new_uid, GUI_EDITOR_PROP_ANCHORS, "{0, 0, 0, 0}")
	_ = gui_editor_doc_set_property(
		new_uid, GUI_EDITOR_PROP_OFFSETS,
		fmt.tprintf("{%d, %d, %d, %d}", 24, 24, 24 + width, 24 + height),
	)
	if gui_editor_type_has_text(type_name) {
		encoded := gui_editor_encode_string(type_name, context.temp_allocator)
		_ = gui_editor_doc_set_property(new_uid, GUI_EDITOR_PROP_TEXT, encoded)
	}

	gui_editor_selection_set_single(new_uid)
	_ = gui_editor_finish_edit(before, "Add widget", previous_path)
	gui_editor_rebuild_ui()
	gui_editor_set_status(fmt.tprintf("Added %s.", type_name))
	return true
}

@(private)
gui_add_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	w := gw()
	if w == nil || w.scene_doc_add_node == nil || PANEL.doc_handle == 0 do return
	row := gui_tree_selected(PANEL.widget_tree)
	if row < 0 || int(row) >= len(PANEL.widget_tree_types) {
		gui_editor_set_status("Select a widget type to add.")
		return
	}
	type_name := PANEL.widget_tree_types[row]
	if len(type_name) == 0 {
		gui_editor_set_status("Expand a category and select a widget type to add.")
		return
	}
	parent := PANEL.selected_uid
	if parent == 0 do parent = gui_editor_root_uid()
	_ = gui_editor_add_widget(type_name, parent)
}

@(private)
gui_editor_widget_tree_sync :: proc() {
	if PANEL.widget_tree == 0 || !gui_widget_alive(PANEL.widget_tree) do return
	visible := 0
	count := len(PANEL.widget_tree_types)
	i := 0
	for i < count {
		visible += 1
		expanded := gui_tree_expanded(PANEL.widget_tree, i32(i))
		i += 1
		for i < count && len(PANEL.widget_tree_types[i]) > 0 {
			if expanded do visible += 1
			i += 1
		}
	}
	width := f32(180)
	if rect, ok := gui_get_rect(PANEL.widget_tree_scroll); ok && rect[2] > 8 {
		width = rect[2] - 8
	}
	gui_set_min_size(PANEL.widget_tree, width, f32(visible) * GUI_EDITOR_ADD_TREE_ROW)
}

@(private)
gui_editor_build_hierarchy :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	EXT.ui_ctx = ui_ctx
	if widgets != nil do EXT.widgets = widgets
	if EXT.allocator.procedure == nil do EXT.allocator = context.allocator
	if panel == 0 || EXT.widgets == nil do return
	gui_editor_panel_init()

	// The page is a tab of the left tool host, so the dock owns the frame and
	// the editor keeps its own copy of the widget tree and add controls here.
	root := gui_make_panel(
		panel, "ui_editor.hierarchy_root", {5, 5, -5, -5}, &GUI_EDITOR_TAB_ROOT_STYLE,
	)
	if root == 0 do return
	column := gui_make_vbox(
		root, "ui_editor.hierarchy_column", &GUI_EDITOR_HIERARCHY_COLUMN_STYLE,
	)
	if column == 0 do return

	PANEL.title_label = gui_make_label(
		column, "ui_editor.title", GUI_EDITOR_TITLE, &GUI_EDITOR_TITLE_STYLE,
	)
	gui_editor_refresh_title()

	add_row := gui_make_hbox(column, "ui_editor.add_row", &GUI_EDITOR_TOOLBAR_STYLE)
	_ = gui_make_label(
		add_row, "ui_editor.add_heading", "Add Widget", &GUI_EDITOR_ADD_HEADING_STYLE,
	)
	_ = gui_make_label(add_row, "ui_editor.add_spacer", "", &GUI_EDITOR_SPACER_STYLE)
	PANEL.add_button = gui_editor_make_toolbar_button(
		add_row, "ui_editor.add", "Add", gui_add_pressed, 0,
	)
	gui_set_tooltip(
		PANEL.add_button,
		"Add the selected widget type under the current selection.",
	)

	PANEL.widget_tree_scroll = gui_make_scroll(
		column, "ui_editor.widget_tree_scroll", {0, 0, 0, 0},
		&GUI_EDITOR_ADD_TREE_PANEL_STYLE,
	)
	if PANEL.widget_tree_scroll != 0 {
		PANEL.widget_tree = gui_make_tree(
			PANEL.widget_tree_scroll, "ui_editor.widget_tree", &GUI_EDITOR_ADD_TREE_STYLE,
		)
		if PANEL.widget_tree != 0 {
			gui_set_tooltip(
				PANEL.widget_tree,
				"Widget types to add. Expand a category, select a type, then press Add.",
			)
			clear(&PANEL.widget_tree_types)
			for category, ci in GUI_EDITOR_WIDGET_CATEGORIES {
				category_row := gui_tree_add(PANEL.widget_tree, category.name, -1)
				if category_row < 0 do continue
				append(&PANEL.widget_tree_types, "")
				for type_name in category.types {
					row := gui_tree_add(PANEL.widget_tree, type_name, category_row)
					if row < 0 do continue
					append(&PANEL.widget_tree_types, type_name)
				}
				gui_tree_set_expanded(PANEL.widget_tree, category_row, ci == 0)
			}
			gui_editor_widget_tree_sync()
		}
	}

	PANEL.tree = gui_make_tree(column, "ui_editor.tree", &GUI_EDITOR_TREE_STYLE)
	gui_set_tooltip(
		PANEL.tree,
		"Widget hierarchy. Click to select, drag to reparent, right-click for actions.",
	)
	actions_row := gui_make_hbox(column, "ui_editor.actions", &GUI_EDITOR_TOOLBAR_STYLE)
	duplicate := gui_editor_make_toolbar_button(
		actions_row, "ui_editor.duplicate", "Duplicate", gui_duplicate_pressed, 0,
	)
	gui_set_tooltip(duplicate, "Duplicate the selected widget.")
	delete_button := gui_editor_make_toolbar_button(
		actions_row, "ui_editor.delete", "Delete", gui_delete_pressed, 0,
	)
	gui_set_tooltip(delete_button, "Delete the selected widget (not the root).")
	up_button := gui_editor_make_toolbar_button(
		actions_row, "ui_editor.up", "Up", gui_move_up_pressed, 0,
	)
	gui_set_tooltip(up_button, "Move the selected widget up among its siblings.")
	down_button := gui_editor_make_toolbar_button(
		actions_row, "ui_editor.down", "Down", gui_move_down_pressed, 0,
	)
	gui_set_tooltip(down_button, "Move the selected widget down among its siblings.")

	if PANEL.doc_handle != 0 do gui_editor_tree_rebuild()
}

@(private)
gui_editor_build_inspector :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	EXT.ui_ctx = ui_ctx
	if widgets != nil do EXT.widgets = widgets
	if EXT.allocator.procedure == nil do EXT.allocator = context.allocator
	if panel == 0 || EXT.widgets == nil do return
	gui_editor_panel_init()

	PANEL.inspector_scroll = gui_make_scroll(
		panel, "ui_editor.inspector_scroll", {5, 5, -5, -5}, &GUI_EDITOR_SCROLL_STYLE,
	)
	if PANEL.inspector_scroll == 0 do return
	PANEL.inspector_column = gui_make_vbox(
		PANEL.inspector_scroll, "ui_editor.inspector_column", &GUI_EDITOR_COLUMN_STYLE,
	)
	if PANEL.inspector_column == 0 do return
	if PANEL.doc_handle != 0 do gui_editor_inspector_rebuild()
}

@(private)
gui_editor_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	EXT.ui_ctx = ui_ctx
	if widgets != nil do EXT.widgets = widgets
	if EXT.allocator.procedure == nil do EXT.allocator = context.allocator
	w := EXT.widgets
	if w == nil || ui_ctx == nil do return
	gui_editor_panel_init()

	// Tear down a previous canvas tree, preserving the document and file state.
	gui_editor_reset_interaction()
	gui_editor_preview_release()
	gui_editor_context_menu_release()
	gui_editor_inspector_clear()
	gui_editor_tree_clear_labels()
	if PANEL.root_widget != 0 && gui_widget_alive(PANEL.root_widget) &&
	   w.widget_free != nil {
		_ = w.widget_free(w.instance, ui_ctx, PANEL.root_widget)
	}
	PANEL.root_widget = 0
	PANEL.ready = false
	PANEL.panel_handle = panel
	PANEL.play_button = 0
	PANEL.device_combo = 0
	PANEL.device_last = -1
	PANEL.viewport = 0
	PANEL.stage = 0
	PANEL.overlay = 0
	PANEL.preview_root = 0
	PANEL.preview_doc = 0
	PANEL.preview_zoom = 0
	PANEL.hover_uid = 0
	PANEL.status_label = 0
	PANEL.issue_label = 0
	PANEL.event_label = 0
	if PANEL.zoom <= 0 {
		PANEL.zoom = 1
		PANEL.zoom_auto = true
	}

	PANEL.root_widget = gui_make_panel(
		panel, "ui_editor.root", {0, 0, 0, 0}, &GUI_EDITOR_FRAME_STYLE,
	)
	if PANEL.root_widget == 0 do return
	root := PANEL.root_widget
	column := gui_make_vbox(root, "ui_editor.column", &GUI_EDITOR_ROOT_STYLE)
	if column == 0 do return

	// Single compact toolbar: file, history, canvas zoom, play and device.
	toolbar := gui_make_hbox(column, "ui_editor.toolbar", &GUI_EDITOR_TOOLBAR_STYLE)
	_ = gui_editor_make_toolbar_button(toolbar, "ui_editor.new", "New", gui_new_pressed, 0)
	_ = gui_editor_make_toolbar_button(toolbar, "ui_editor.open", "Open", gui_open_pressed, 0)
	_ = gui_editor_make_toolbar_button(toolbar, "ui_editor.save", "Save", gui_save_pressed, 0)
	_ = gui_editor_make_toolbar_button(toolbar, "ui_editor.save_as", "Save As", gui_save_as_pressed, 0)
	_ = gui_editor_make_toolbar_button(toolbar, "ui_editor.undo", "Undo", gui_undo_pressed, 0)
	_ = gui_editor_make_toolbar_button(toolbar, "ui_editor.redo", "Redo", gui_redo_pressed, 0)
	_ = gui_make_label(toolbar, "ui_editor.toolbar.spacer", "", &GUI_EDITOR_SPACER_STYLE)
	PANEL.play_button = gui_editor_make_toolbar_button(
		toolbar, "ui_editor.play", "Play", gui_play_pressed, 0,
	)
	gui_set_tooltip(
		PANEL.play_button,
		"Toggle Play mode. Play lets the preview take input and logs scene signals.",
	)
	PANEL.device_combo = gui_make_combo(
		toolbar, "ui_editor.device", GUI_EDITOR_DEVICE_NAMES[:], -1,
		&GUI_EDITOR_DEVICE_COMBO_STYLE,
	)
	gui_set_tooltip(
		PANEL.device_combo,
		"Stage device size. Saved in the scene [dock] viewport.",
	)

	PANEL.viewport = gui_make_panel(
		column, "ui_editor.viewport", {0, 0, 0, 0}, &GUI_EDITOR_VIEWPORT_STYLE,
	)
	if PANEL.viewport != 0 {
		PANEL.stage = gui_make_panel(
			PANEL.viewport, "ui_editor.stage", {0, 0, 0, 0}, &GUI_EDITOR_STAGE_STYLE,
		)
		gui_set_mouse_filter(PANEL.stage, .Ignore)
		PANEL.overlay = gui_make_canvas(
			PANEL.viewport, "ui_editor.overlay", &GUI_EDITOR_OVERLAY_STYLE,
			gui_editor_overlay_paint, rawptr(&PANEL),
		)
		gui_set_mouse_filter(PANEL.overlay, .Ignore)
	}

	// Status and logs. Empty diagnostic rows are hidden instead of reserving room.
	PANEL.status_label = gui_make_label(
		column, "ui_editor.status", "Ready.", &GUI_EDITOR_STATUS_STYLE,
	)
	PANEL.issue_label = gui_make_label(
		column, "ui_editor.issues", "", &GUI_EDITOR_ISSUE_STYLE,
	)
	PANEL.event_label = gui_make_label(
		column, "ui_editor.events", "", &GUI_EDITOR_EVENT_STYLE,
	)
	gui_set_visible(PANEL.issue_label, false)
	gui_set_visible(PANEL.event_label, false)

	// Context menu lives on the host root so it is not clipped by any dock cell.
	menu_parent := root
	if EXT.ep != nil && EXT.ep.root != nil {
		host_root := EXT.ep.root(EXT.ep.instance)
		if host_root != 0 do menu_parent = host_root
	}
	PANEL.context_menu = gui_make_context_menu(
		menu_parent, "ui_editor.context_menu", &GUI_EDITOR_MENU_STYLE,
	)

	PANEL.ready = true
	if PANEL.doc_handle == 0 {
		PANEL.stage_w = GUI_EDITOR_DEFAULT_STAGE_W
		PANEL.stage_h = GUI_EDITOR_DEFAULT_STAGE_H
		PANEL.pan = {0, 0}
		PANEL.zoom_auto = true
		doc := gui_editor_create_blank_doc()
		if doc == 0 {
			gui_editor_set_status("Could not create a new UI scene.")
		} else {
			gui_editor_adopt_document(doc, "", "")
			gui_editor_set_status("New UI scene.")
		}
	} else {
		gui_editor_stage_placement_invalidate()
		gui_editor_rebuild_ui()
		gui_editor_sync_device_combo()
	}
	if len(EXT.pending_open) > 0 {
		pending := EXT.pending_open
		EXT.pending_open = ""
		_ = gui_editor_open_path(pending)
		if len(pending) > 0 do delete(pending, EXT.allocator)
	}
	play_text := "Play"
	if PANEL.mode == .Play do play_text = "Stop"
	gui_set_text(PANEL.play_button, play_text)
	gui_editor_refresh_title()
	gui_editor_set_event("")
}

@(private)
gui_editor_step :: proc "c" (user: rawptr, dt: f32) {
	context = runtime.default_context()
	_ = user
	_ = dt
	if !EXT.active || !PANEL.ready || PANEL.root_widget == 0 do return
	if EXT.widgets == nil || EXT.ui_ctx == nil do return
	if !gui_widget_alive(PANEL.root_widget) do return
	gui_editor_widget_tree_sync()
	shown := gui_widget_shown(PANEL.root_widget)
	if shown {
		if !PANEL.was_shown {
			PANEL.was_shown = true
			gui_editor_focus_workspace()
		}
		gui_editor_device_step()
		gui_editor_stage_place()
		if PANEL.mode == .Design {
			gui_editor_tree_step()
			gui_editor_canvas_step()
		}
		gui_editor_inspector_step()
		return
	}
	PANEL.was_shown = false
	PANEL.hover_uid = 0

	// The hierarchy and inspector live in host panels that can stay visible
	// while another centre tab is active.
	if PANEL.mode == .Design && PANEL.tree != 0 && gui_widget_alive(PANEL.tree) &&
	   gui_widget_shown(PANEL.tree) {
		gui_editor_tree_step()
	}
	if PANEL.inspector_column != 0 && gui_widget_alive(PANEL.inspector_column) &&
	   gui_widget_shown(PANEL.inspector_column) {
		gui_editor_inspector_step()
	}
}

@(private)
gui_editor_panel_unload :: proc() {
	gui_editor_clear_undo()
	gui_editor_drag_cancel_without_restore()
	gui_editor_tree_drag_cancel()
	gui_editor_preview_release()
	gui_editor_context_menu_release()
	gui_editor_inspector_clear()
	gui_editor_tree_clear_labels()
	if PANEL.doc_handle != 0 {
		w := gw()
		if w != nil && w.scene_doc_destroy != nil && EXT.ui_ctx != nil {
			_ = w.scene_doc_destroy(w.instance, EXT.ui_ctx, PANEL.doc_handle)
		}
		PANEL.doc_handle = 0
	}
	if len(PANEL.path) > 0 do delete(PANEL.path, EXT.allocator)
	if len(PANEL.saved_text) > 0 do delete(PANEL.saved_text, EXT.allocator)
	if PANEL.selection != nil do delete(PANEL.selection)
	if PANEL.tree_labels != nil do delete(PANEL.tree_labels)
	if PANEL.tree_uids != nil do delete(PANEL.tree_uids)
	if PANEL.widget_tree_types != nil do delete(PANEL.widget_tree_types)
	if PANEL.inspector_fields != nil do delete(PANEL.inspector_fields)
	if PANEL.drag.items != nil do delete(PANEL.drag.items)
	if PANEL.drag.x_lines != nil do delete(PANEL.drag.x_lines)
	if PANEL.drag.y_lines != nil do delete(PANEL.drag.y_lines)
	PANEL = {}
}
