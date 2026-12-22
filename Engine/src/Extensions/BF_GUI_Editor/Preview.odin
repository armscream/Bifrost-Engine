// Engine/src/Extensions/BF_GUI_Editor/Preview.odin
//
// Live CalcUI preview, stage placement, canvas selection/handles and drag
// editing. The preview is instantiated from the canonical Scene_Doc into the
// stage panel; Design mode locks its input, Play mode unlocks it and forwards
// declarative signal connections into the event log.
package BF_GUI_Editor

import "base:runtime"
import "core:fmt"

import CoreUI "../../Core/UI"

@(private)
gui_editor_preview_map_clear :: proc() {
	if PANEL.preview_widgets != nil {
		delete(PANEL.preview_widgets)
		PANEL.preview_widgets = nil
	}
}

@(private)
gui_editor_zoom :: proc() -> f32 {
	if PANEL.zoom <= 0 do return 1
	return PANEL.zoom
}

@(private)
gui_editor_update_zoom_label :: proc() {
	if PANEL.zoom_button == 0 do return
	pct := i32(gui_editor_zoom() * 100 + 0.5)
	if pct == PANEL.zoom_shown do return
	PANEL.zoom_shown = pct
	gui_set_text(PANEL.zoom_button, fmt.tprintf("%d%%", pct))
}

@(private)
gui_editor_screen_offsets :: proc(offsets: [4]f32) -> [4]f32 {
	z := gui_editor_zoom()
	return [4]f32{offsets[0] * z, offsets[1] * z, offsets[2] * z, offsets[3] * z}
}

@(private)
gui_editor_doc_offsets :: proc(offsets: [4]f32) -> [4]f32 {
	z := gui_editor_zoom()
	if z <= 0 do return offsets
	return [4]f32{offsets[0] / z, offsets[1] / z, offsets[2] / z, offsets[3] / z}
}

@(private)
gui_editor_preview_release :: proc() {
	w := gw()
	if PANEL.preview_mode_play && w != nil && w.scene_set_signal_handler != nil &&
	   EXT.ui_ctx != nil {
		w.scene_set_signal_handler(w.instance, EXT.ui_ctx, nil, nil)
	}
	PANEL.preview_mode_play = false
	if PANEL.preview_root != 0 && w != nil && w.widget_free != nil &&
	   EXT.ui_ctx != nil && gui_widget_alive(PANEL.preview_root) {
		_ = w.widget_free(w.instance, EXT.ui_ctx, PANEL.preview_root)
	}
	PANEL.preview_root = 0
	PANEL.preview_zoom = 0
	if PANEL.preview_doc != 0 {
		if w != nil && w.scene_doc_destroy != nil && EXT.ui_ctx != nil {
			_ = w.scene_doc_destroy(w.instance, EXT.ui_ctx, PANEL.preview_doc)
		}
		PANEL.preview_doc = 0
	}
	gui_editor_preview_map_clear()
}

// Builds a private copy of the scene document whose pixel properties are scaled
// by `zoom`. Instantiating it into the stage gives a crisp zoomed preview with
// no transform pass in CalcUI layout or drawing.
@(private)
gui_editor_build_preview_doc :: proc(zoom: f32) -> u64 {
	w := gw()
	if w == nil || w.scene_doc_create == nil || w.scene_doc_add_node == nil ||
	   w.scene_doc_set_property == nil || EXT.ui_ctx == nil || PANEL.doc_handle == 0 {
		return 0
	}
	doc: u64
	if !w.scene_doc_create(w.instance, EXT.ui_ctx, &doc) || doc == 0 do return 0

	path_uid := make(map[string]u64, 32)
	defer delete(path_uid)
	root_uid: u64 = 0
	count := gui_editor_node_count()
	for i in 0 ..< count {
		info, ok := gui_editor_node_info(i)
		if !ok || info.uid == 0 do continue
		name := gui_editor_ws(info.name)
		typ := gui_editor_ws(info.type)
		path := gui_editor_ws(info.path)
		parent_uid: u64 = 0
		if info.parent.len > 0 {
			parent_index := gui_editor_node_parent_index(i, info)
			if parent_index >= 0 {
				pinfo, pok := gui_editor_node_info(parent_index)
				if pok do parent_uid = path_uid[gui_editor_ws(pinfo.path)]
			}
			if parent_uid == 0 do parent_uid = root_uid
		}
		if info.skipped {
			// A skipped node is absent from the preview; its children attach
			// where it would have left them, as in CalcUI instantiation.
			path_uid[path] = parent_uid
			continue
		}
		new_uid := w.scene_doc_add_node(
			w.instance, EXT.ui_ctx, doc, parent_uid,
			raw_data(name), u32(len(name)), raw_data(typ), u32(len(typ)),
		)
		if new_uid == 0 do continue
		if root_uid == 0 && parent_uid == 0 do root_uid = new_uid
		path_uid[path] = new_uid
		for pi in 0 ..< int(info.property_count) {
			prop, pok := gui_editor_node_property_at(i, pi)
			if !pok do continue
			key := gui_editor_ws(prop.key)
			if len(key) == 0 do continue
			raw := gui_editor_ws(prop.value)
			value := raw
			if zoom != 1 && gui_editor_property_scales_with_zoom(key) {
				value = gui_editor_scale_property_value(raw, zoom, context.temp_allocator)
			}
			_ = w.scene_doc_set_property(
				w.instance, EXT.ui_ctx, doc, new_uid,
				raw_data(key), u32(len(key)),
				raw_data(value), u32(len(value)),
			)
		}
	}

	if w.scene_doc_connection_count != nil && w.scene_doc_connection != nil &&
	   w.scene_doc_add_connection != nil {
		count_conn := int(w.scene_doc_connection_count(
			w.instance, EXT.ui_ctx, PANEL.doc_handle,
		))
		for ci in 0 ..< count_conn {
			c: CoreUI.UI_Scene_Connection
			if !w.scene_doc_connection(
				w.instance, EXT.ui_ctx, PANEL.doc_handle, u32(ci), &c,
			) {
				continue
			}
			sig := gui_editor_ws(c.signal)
			from := gui_editor_ws(c.from)
			to := gui_editor_ws(c.to)
			method := gui_editor_ws(c.method)
			_ = w.scene_doc_add_connection(
				w.instance, EXT.ui_ctx, doc,
				raw_data(sig), u32(len(sig)),
				raw_data(from), u32(len(from)),
				raw_data(to), u32(len(to)),
				raw_data(method), u32(len(method)),
			)
		}
	}
	return doc
}

@(private)
gui_editor_preview_rebuild :: proc() {
	gui_editor_preview_release()
	if PANEL.stage == 0 || PANEL.doc_handle == 0 do return
	w := gw()
	if w == nil || w.scene_instantiate_into == nil || EXT.ui_ctx == nil do return

	zoom := gui_editor_zoom()
	preview_doc := gui_editor_build_preview_doc(zoom)
	if preview_doc == 0 {
		gui_editor_set_status("Could not build the scene preview.")
		return
	}
	PANEL.preview_doc = preview_doc
	PANEL.preview_zoom = zoom

	root := w.scene_instantiate_into(w.instance, EXT.ui_ctx, preview_doc, PANEL.stage)
	if root == 0 {
		gui_editor_set_status("Could not instantiate the scene preview.")
		return
	}
	PANEL.preview_root = root
	PANEL.preview_widgets = make(map[u64]u64, 32, EXT.allocator)
	count := gui_editor_node_count()
	for i in 0 ..< count {
		info, ok := gui_editor_node_info(i)
		if !ok || info.uid == 0 || info.path.len == 0 do continue
		path := string(info.path.ptr[:info.path.len])
		if w.scene_find != nil {
			live := w.scene_find(w.instance, EXT.ui_ctx, root, raw_data(path), u32(len(path)))
			if live != 0 do PANEL.preview_widgets[info.uid] = live
		}
	}
	gui_editor_apply_preview_mode()
}

@(private)
gui_editor_apply_preview_mode :: proc() {
	w := gw()
	if w == nil || EXT.ui_ctx == nil do return
	play := PANEL.mode == .Play
	if PANEL.preview_root != 0 && w.set_input_enabled != nil {
		w.set_input_enabled(w.instance, EXT.ui_ctx, PANEL.preview_root, play)
	}
	if w.scene_set_signal_handler != nil {
		if play {
			w.scene_set_signal_handler(
				w.instance, EXT.ui_ctx, gui_editor_scene_signal, rawptr(&PANEL),
			)
		} else if PANEL.preview_mode_play {
			w.scene_set_signal_handler(w.instance, EXT.ui_ctx, nil, nil)
		}
	}
	PANEL.preview_mode_play = play
}

@(private)
gui_editor_preview_widget_for_uid :: proc(uid: u64) -> u64 {
	if uid == 0 do return 0
	return PANEL.preview_widgets[uid]
}

@(private)
gui_editor_uid_for_preview_widget :: proc(widget: u64) -> u64 {
	if widget == 0 do return 0
	for uid, live in PANEL.preview_widgets {
		if live == widget do return uid
	}
	return 0
}

@(private)
gui_editor_preview_widget_label :: proc(widget: u64) -> string {
	uid := gui_editor_uid_for_preview_widget(widget)
	if uid == 0 do return "?"
	info, ok := gui_editor_node_info(gui_editor_find_node_index(uid))
	if !ok do return "?"
	if info.name.len > 0 do return string(info.name.ptr[:info.name.len])
	if info.path.len > 0 do return string(info.path.ptr[:info.path.len])
	return "?"
}

@(private)
gui_editor_signal_value_text :: proc(value: ^CoreUI.UI_Custom_Signal_Value) -> string {
	if value == nil do return ""
	#partial switch value.kind {
	case .Bool:
		if value.bool_value do return "true"
		return "false"
	case .Int: return fmt.tprintf("%d", value.int_value)
	case .Float: return fmt.tprintf("%.4g", value.float_value)
	case .Vec2: return fmt.tprintf("{%.4g, %.4g}", value.vec2[0], value.vec2[1])
	case .Vec3:
		return fmt.tprintf("{%.4g, %.4g, %.4g}", value.vec3[0], value.vec3[1], value.vec3[2])
	case .Colour:
		return fmt.tprintf(
			"{%.4g, %.4g, %.4g, %.4g}",
			value.colour[0], value.colour[1], value.colour[2], value.colour[3],
		)
	case .String:
		if value.text != nil && value.text_len > 0 {
			return string(value.text[:value.text_len])
		}
		return ""
	}
	return ""
}

@(private)
gui_editor_scene_signal :: proc "c" (
	user: rawptr,
	source, target: u64,
	signal_ptr: [^]u8, signal_len: u32,
	method_ptr: [^]u8, method_len: u32,
	value: ^CoreUI.UI_Custom_Signal_Value,
) {
	context = runtime.default_context()
	_ = user
	if signal_ptr == nil || method_ptr == nil do return
	signal_name := string(signal_ptr[:signal_len])
	method_name := string(method_ptr[:method_len])
	source_name := gui_editor_preview_widget_label(source)
	target_name := gui_editor_preview_widget_label(target)
	value_text := gui_editor_signal_value_text(value)
	if len(value_text) > 0 {
		gui_editor_set_event(fmt.tprintf(
			"%s: %s -> %s.%s(%s)", signal_name, source_name, target_name, method_name, value_text,
		))
	} else {
		gui_editor_set_event(fmt.tprintf(
			"%s: %s -> %s.%s", signal_name, source_name, target_name, method_name,
		))
	}
}

// --- stage placement --------------------------------------------------------

@(private)
gui_editor_device_step :: proc() {
	if PANEL.device_combo == 0 do return
	w := gw()
	if w == nil || EXT.ui_ctx == nil do return
	selected := CoreUI.ui_editor_get_combo(
		w, EXT.ui_ctx, PANEL.device_combo, PANEL.device_last,
	)
	if selected == PANEL.device_last do return
	PANEL.device_last = selected
	if selected < 0 || int(selected) >= len(GUI_EDITOR_DEVICE_PRESETS) do return
	preset := GUI_EDITOR_DEVICE_PRESETS[selected]
	if PANEL.stage_w == preset.w && PANEL.stage_h == preset.h do return

	before := gui_editor_begin_edit()
	PANEL.stage_w = preset.w
	PANEL.stage_h = preset.h
	PANEL.pan = {0, 0}
	PANEL.zoom_auto = true
	if PANEL.doc_handle != 0 && w.scene_doc_set_viewport != nil {
		_ = w.scene_doc_set_viewport(
			w.instance, EXT.ui_ctx, PANEL.doc_handle, preset.w, preset.h,
		)
		_ = gui_editor_finish_edit(before, "Change stage size")
	} else if len(before) > 0 {
		delete(before, EXT.allocator)
	}
	gui_editor_stage_placement_invalidate()
	gui_editor_stage_place()
	gui_editor_set_status(fmt.tprintf("Stage: %s.", preset.label))
}

@(private)
gui_editor_stage_placement_invalidate :: proc() {
	PANEL.stage_offsets_valid = false
	PANEL.stage_origin_valid = false
	PANEL.viewport_rect_valid = false
}

@(private)
gui_editor_stage_place :: proc() {
	if PANEL.viewport == 0 || PANEL.stage == 0 do return
	vrect, ok := gui_widget_global_rect(PANEL.viewport)
	if !ok || vrect[2] <= 0 || vrect[3] <= 0 do return
	PANEL.viewport_rect = vrect
	PANEL.viewport_rect_valid = true

	sw := max(PANEL.stage_w, 1)
	sh := max(PANEL.stage_h, 1)
	zoom := PANEL.zoom
	if PANEL.zoom_auto {
		zoom = gui_editor_fit_zoom(vrect[2], vrect[3], sw, sh)
	} else {
		if zoom <= 0 do zoom = 1
		zoom = clamp(zoom, GUI_EDITOR_MIN_ZOOM, GUI_EDITOR_MAX_ZOOM)
	}
	PANEL.zoom = zoom

	zw := sw * zoom
	zh := sh * zoom
	sx := vrect[0] + (vrect[2] - zw) * 0.5 + PANEL.pan[0]
	sy := vrect[1] + (vrect[3] - zh) * 0.5 + PANEL.pan[1]
	PANEL.stage_origin = {sx, sy}
	PANEL.stage_origin_valid = true

	ox := sx - vrect[0]
	oy := sy - vrect[1]
	offsets := [4]f32{ox, oy, ox + zw, oy + zh}
	if !PANEL.stage_offsets_valid || offsets != PANEL.stage_offsets_last {
		gui_set_offsets(PANEL.stage, offsets)
		PANEL.stage_offsets_last = offsets
		PANEL.stage_offsets_valid = true
	}
	gui_editor_update_zoom_label()
	if PANEL.ready && PANEL.doc_handle != 0 &&
	   abs(PANEL.preview_zoom - zoom) > 0.0005 {
		if PANEL.drag.armed || PANEL.drag.active {
			gui_editor_drag_cancel_without_restore()
		}
		if PANEL.tree_dragging do gui_editor_tree_drag_cancel()
		gui_editor_preview_rebuild()
	}
}

@(private)
gui_editor_stage_rect :: proc() -> [4]f32 {
	z := gui_editor_zoom()
	return [4]f32{
		PANEL.stage_origin[0], PANEL.stage_origin[1], PANEL.stage_w * z, PANEL.stage_h * z,
	}
}

@(private)
gui_editor_stage_rect_valid :: proc() -> bool {
	if !PANEL.stage_origin_valid {
		gui_editor_stage_place()
	}
	return PANEL.stage_origin_valid && PANEL.stage_w > 0 && PANEL.stage_h > 0
}

@(private)
gui_editor_pointer_in_rect :: proc(rect: [4]f32, x, y: f32) -> bool {
	return x >= rect[0] && x <= rect[0] + rect[2] &&
	       y >= rect[1] && y <= rect[1] + rect[3]
}

// --- node geometry helpers ---------------------------------------------------

@(private)
gui_editor_root_uid :: proc() -> u64 {
	index := gui_editor_selection_root_index()
	info, ok := gui_editor_node_info(index)
	if ok do return info.uid
	return 0
}

@(private)
gui_editor_parent_uid :: proc(index: int, info: CoreUI.UI_Scene_Node_Info) -> u64 {
	parent_index := gui_editor_node_parent_index(index, info)
	pinfo, ok := gui_editor_node_info(parent_index)
	if ok do return pinfo.uid
	return 0
}

@(private)
gui_editor_node_is_container_child :: proc(index: int, info: CoreUI.UI_Scene_Node_Info) -> bool {
	if info.parent.len == 0 do return false
	parent_index := gui_editor_node_parent_index(index, info)
	if parent_index < 0 do return false
	pinfo, ok := gui_editor_node_info(parent_index)
	if !ok do return false
	p_type := string(pinfo.type.ptr[:pinfo.type.len])
	return gui_editor_type_is_layout_container(p_type)
}

@(private)
gui_editor_node_is_positionable :: proc(uid: u64) -> bool {
	index := gui_editor_find_node_index(uid)
	info, ok := gui_editor_node_info(index)
	if !ok do return false
	if gui_editor_node_is_container_child(index, info) do return false
	return true
}

@(private)
gui_editor_node_parent_rect :: proc(uid: u64) -> (rect: [4]f32, ok: bool) {
	index := gui_editor_find_node_index(uid)
	info, node_ok := gui_editor_node_info(index)
	if !node_ok do return {}, false
	if info.parent.len == 0 {
		if !gui_editor_stage_rect_valid() do return {}, false
		return gui_editor_stage_rect(), true
	}
	parent_uid := gui_editor_parent_uid(index, info)
	if parent_uid == 0 do return {}, false
	parent_live := gui_editor_preview_widget_for_uid(parent_uid)
	if parent_live == 0 do return {}, false
	return gui_widget_global_rect(parent_live)
}

@(private)
gui_editor_node_global_rect :: proc(uid: u64) -> (rect: [4]f32, ok: bool) {
	live := gui_editor_preview_widget_for_uid(uid)
	if live == 0 || !gui_widget_shown(live) do return {}, false
	rect, ok = gui_widget_global_rect(live)
	if ok && (rect[2] <= 0 || rect[3] <= 0) do return rect, false
	return
}

@(private)
gui_editor_node_parent_size :: proc(uid: u64) -> (w, h: f32, ok: bool) {
	index := gui_editor_find_node_index(uid)
	info, node_ok := gui_editor_node_info(index)
	if !node_ok do return 0, 0, false
	if info.parent.len == 0 {
		return PANEL.stage_w, PANEL.stage_h, PANEL.stage_w > 0 && PANEL.stage_h > 0
	}
	parent_rect, rect_ok := gui_editor_node_parent_rect(uid)
	if !rect_ok do return 0, 0, false
	z := gui_editor_zoom()
	return parent_rect[2] / z, parent_rect[3] / z, true
}

@(private)
gui_editor_rect_center :: proc(rect: [4]f32) -> [2]f32 {
	return {rect[0] + rect[2] * 0.5, rect[1] + rect[3] * 0.5}
}

// Returns the preview node under a main-window point, preferring the topmost
// (last in pre-order) visible widget. Empty stage space resolves to the root.
@(private)
gui_editor_pick_node :: proc(x, y: f32) -> u64 {
	count := gui_editor_node_count()
	for i := count - 1; i >= 0; i -= 1 {
		info, ok := gui_editor_node_info(i)
		if !ok || info.uid == 0 do continue
		rect, rect_ok := gui_editor_node_global_rect(info.uid)
		if !rect_ok do continue
		if gui_editor_pointer_in_rect(rect, x, y) do return info.uid
	}
	if gui_editor_stage_rect_valid() && gui_editor_pointer_in_rect(gui_editor_stage_rect(), x, y) {
		return gui_editor_root_uid()
	}
	return 0
}

// --- selection changes ------------------------------------------------------

@(private)
gui_editor_selection_changed :: proc(sync_inspector := true) {
	gui_editor_tree_sync_selection()
	if sync_inspector do gui_editor_inspector_rebuild()
}

// --- canvas handles and drag ------------------------------------------------

@(private)
gui_editor_handle_point :: proc(rect: [4]f32, index: int) -> [2]f32 {
	switch index {
	case 0: return {rect[0], rect[1]}
	case 1: return {rect[0] + rect[2] * 0.5, rect[1]}
	case 2: return {rect[0] + rect[2], rect[1]}
	case 3: return {rect[0] + rect[2], rect[1] + rect[3] * 0.5}
	case 4: return {rect[0] + rect[2], rect[1] + rect[3]}
	case 5: return {rect[0] + rect[2] * 0.5, rect[1] + rect[3]}
	case 6: return {rect[0], rect[1] + rect[3]}
	case 7: return {rect[0], rect[1] + rect[3] * 0.5}
	}
	return {rect[0], rect[1]}
}

@(private)
gui_editor_hit_handle :: proc(x, y: f32) -> int {
	if PANEL.selected_uid == 0 do return -1
	if !gui_editor_node_is_positionable(PANEL.selected_uid) do return -1
	rect, ok := gui_editor_node_global_rect(PANEL.selected_uid)
	if !ok do return -1
	for i in 0 ..< 8 {
		point := gui_editor_handle_point(rect, i)
		if abs(x - point[0]) <= GUI_EDITOR_HANDLE_HIT &&
		   abs(y - point[1]) <= GUI_EDITOR_HANDLE_HIT {
			return i
		}
	}
	return -1
}

@(private)
gui_editor_drag_push_line :: proc(lines: ^[dynamic]f32, value: f32) {
	for existing in lines^ {
		if abs(existing - value) < 0.5 do return
	}
	append(lines, value)
}

@(private)
gui_editor_drag_push_rect_lines :: proc(rect: [4]f32) {
	if rect[2] <= 0 || rect[3] <= 0 do return
	gui_editor_drag_push_line(&PANEL.drag.x_lines, rect[0])
	gui_editor_drag_push_line(&PANEL.drag.x_lines, rect[0] + rect[2] * 0.5)
	gui_editor_drag_push_line(&PANEL.drag.x_lines, rect[0] + rect[2])
	gui_editor_drag_push_line(&PANEL.drag.y_lines, rect[1])
	gui_editor_drag_push_line(&PANEL.drag.y_lines, rect[1] + rect[3] * 0.5)
	gui_editor_drag_push_line(&PANEL.drag.y_lines, rect[1] + rect[3])
}

@(private)
gui_editor_drag_uid_selected :: proc(uid: u64, list: []u64) -> bool {
	for id in list {
		if id == uid do return true
	}
	return false
}

@(private)
gui_editor_drag_gather :: proc(only_uid: u64) -> bool {
	drag := &PANEL.drag
	primary_parent_uid: u64 = 0
	has_primary_parent := false

	if only_uid != 0 {
		uid := only_uid
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if ok && gui_editor_node_is_positionable(uid) {
			live := gui_editor_preview_widget_for_uid(uid)
			start_rect, rect_ok := gui_editor_node_global_rect(uid)
			parent_rect, parent_ok := gui_editor_node_parent_rect(uid)
			if live != 0 && rect_ok && parent_ok {
				parent_uid := gui_editor_parent_uid(index, info)
				append(&drag.items, GUI_Editor_Drag_Item {
					uid         = uid,
					offsets     = gui_editor_screen_offsets(gui_editor_node_offsets(index)),
					anchors     = gui_editor_node_anchors(index),
					live        = live,
					start_rect  = start_rect,
					parent_rect = parent_rect,
					parent_uid  = parent_uid,
				})
				primary_parent_uid = parent_uid
				has_primary_parent = true
			}
		}
	} else {
		for uid in PANEL.selection {
			index := gui_editor_find_node_index(uid)
			info, ok := gui_editor_node_info(index)
			if !ok || !gui_editor_node_is_positionable(uid) do continue
			live := gui_editor_preview_widget_for_uid(uid)
			start_rect, rect_ok := gui_editor_node_global_rect(uid)
			parent_rect, parent_ok := gui_editor_node_parent_rect(uid)
			if live == 0 || !rect_ok || !parent_ok do continue
			parent_uid := gui_editor_parent_uid(index, info)
			append(&drag.items, GUI_Editor_Drag_Item {
				uid         = uid,
				offsets     = gui_editor_screen_offsets(gui_editor_node_offsets(index)),
				anchors     = gui_editor_node_anchors(index),
				live        = live,
				start_rect  = start_rect,
				parent_rect = parent_rect,
				parent_uid  = parent_uid,
			})
			if !has_primary_parent && uid == PANEL.selected_uid {
				primary_parent_uid = parent_uid
				has_primary_parent = true
			}
		}
	}
	if len(drag.items) == 0 do return false

	// Build snap lines from the primary item's siblings, its parent and the stage.
	clear(&drag.x_lines)
	clear(&drag.y_lines)
	if has_primary_parent || PANEL.selected_uid != 0 {
		if len(drag.items) > 0 {
			gui_editor_drag_push_rect_lines(drag.items[0].parent_rect)
		}
	}
	if gui_editor_stage_rect_valid() {
		gui_editor_drag_push_rect_lines(gui_editor_stage_rect())
	}
	primary_index := gui_editor_find_node_index(PANEL.selected_uid)
	primary_info, primary_ok := gui_editor_node_info(primary_index)
	if primary_ok {
		parent_name := string(primary_info.parent.ptr[:primary_info.parent.len])
		count := gui_editor_node_count()
		for i in 0 ..< count {
			info, ok := gui_editor_node_info(i)
			if !ok || info.uid == 0 do continue
			if string(info.parent.ptr[:info.parent.len]) != parent_name do continue
			if gui_editor_drag_uid_selected(info.uid, PANEL.selection[:]) do continue
			rect, rect_ok := gui_editor_node_global_rect(info.uid)
			if rect_ok do gui_editor_drag_push_rect_lines(rect)
		}
	}
	return true
}

@(private)
gui_editor_drag_begin :: proc(mode: GUI_Editor_Drag_Mode, handle: int, x, y: f32) -> bool {
	drag := &PANEL.drag
	gui_editor_drag_cancel_without_restore()
	if PANEL.doc_handle == 0 || len(PANEL.selection) == 0 do return false
	if mode == .Resize && PANEL.selected_uid == 0 do return false

	drag.mode = mode
	drag.handle = handle
	drag.start_pointer = {x, y}
	drag.armed = true
	drag.active = false
	drag.before_text = gui_editor_doc_text(EXT.allocator)
	if mode == .Resize {
		drag.label = "Resize widget"
	} else {
		drag.label = "Move widgets"
	}

	only_uid: u64 = 0
	if mode == .Resize do only_uid = PANEL.selected_uid
	if !gui_editor_drag_gather(only_uid) {
		gui_editor_drag_cancel_without_restore()
		return false
	}
	return true
}

@(private)
gui_editor_drag_clear_state :: proc() {
	drag := &PANEL.drag
	if len(drag.before_text) > 0 {
		delete(drag.before_text, EXT.allocator)
		drag.before_text = ""
	}
	clear(&drag.items)
	clear(&drag.x_lines)
	clear(&drag.y_lines)
	drag.armed = false
	drag.active = false
	drag.mode = .None
	drag.handle = 0
	drag.label = ""
	drag.guide_x_count = 0
	drag.guide_y_count = 0
	drag.last_dx = 0
	drag.last_dy = 0
	drag.dirty_visual = false
}

@(private)
gui_editor_drag_cancel_without_restore :: proc() {
	gui_editor_drag_clear_state()
}

@(private)
gui_editor_drag_cancel_and_restore :: proc() {
	if !PANEL.drag.active || len(PANEL.drag.before_text) == 0 {
		gui_editor_drag_clear_state()
		return
	}
	path := gui_editor_node_path_owned(gui_editor_find_node_index(PANEL.selected_uid))
	ok := gui_editor_restore_doc_text(PANEL.drag.before_text, path)
	if !ok {
		gui_editor_drag_clear_state()
		gui_editor_set_status("Could not cancel the edit.")
	} else {
		gui_editor_set_status("Edit cancelled.")
	}
}

@(private)
gui_editor_drag_apply_offsets :: proc(item: ^GUI_Editor_Drag_Item, offsets: [4]f32) {
	doc_offsets := gui_editor_doc_offsets(offsets)
	text := gui_editor_format_numbers(doc_offsets[:], context.temp_allocator)
	_ = gui_editor_doc_set_property(item.uid, GUI_EDITOR_PROP_OFFSETS, text)
	gui_set_offsets(item.live, offsets)
}

@(private)
gui_editor_drag_update :: proc(x, y: f32) {
	drag := &PANEL.drag
	if len(drag.items) == 0 do return
	dx := x - drag.start_pointer[0]
	dy := y - drag.start_pointer[1]
	drag.guide_x_count = 0
	drag.guide_y_count = 0

	switch drag.mode {
	case .Move:
		bounds: [4]f32
		has_bounds := false
		for item in drag.items {
			bounds, has_bounds = gui_editor_rect_union(bounds, item.start_rect, has_bounds, true)
		}
		if has_bounds {
			moved := [4]f32{bounds[0] + dx, bounds[1] + dy, bounds[2], bounds[3]}
			snap_dx, snap_dy, guide_x, guide_y, has_x, has_y := gui_editor_snap_rect(
				moved, drag.x_lines[:], drag.y_lines[:], GUI_EDITOR_SNAP_DISTANCE,
			)
			dx += snap_dx
			dy += snap_dy
			if has_x {
				drag.guide_x[0] = guide_x
				drag.guide_x_count = 1
			}
			if has_y {
				drag.guide_y[0] = guide_y
				drag.guide_y_count = 1
			}
		}
		for &item in drag.items {
			offsets := item.offsets
			offsets[0] += dx
			offsets[2] += dx
			offsets[1] += dy
			offsets[3] += dy
			gui_editor_drag_apply_offsets(&item, offsets)
		}
	case .Resize:
		item := &drag.items[0]
		left := item.start_rect[0]
		top := item.start_rect[1]
		right := item.start_rect[0] + item.start_rect[2]
		bottom := item.start_rect[1] + item.start_rect[3]
		move_left := drag.handle == 0 || drag.handle == 6 || drag.handle == 7
		move_right := drag.handle == 2 || drag.handle == 3 || drag.handle == 4
		move_top := drag.handle == 0 || drag.handle == 1 || drag.handle == 2
		move_bottom := drag.handle == 4 || drag.handle == 5 || drag.handle == 6

		if move_left {
			if adjust, guide, ok := gui_editor_snap_value(
				left + dx, drag.x_lines[:], GUI_EDITOR_SNAP_DISTANCE,
			); ok {
				dx += adjust
				drag.guide_x[0] = guide
				drag.guide_x_count = 1
			}
		} else if move_right {
			if adjust, guide, ok := gui_editor_snap_value(
				right + dx, drag.x_lines[:], GUI_EDITOR_SNAP_DISTANCE,
			); ok {
				dx += adjust
				drag.guide_x[0] = guide
				drag.guide_x_count = 1
			}
		}
		if move_top {
			if adjust, guide, ok := gui_editor_snap_value(
				top + dy, drag.y_lines[:], GUI_EDITOR_SNAP_DISTANCE,
			); ok {
				dy += adjust
				drag.guide_y[0] = guide
				drag.guide_y_count = 1
			}
		} else if move_bottom {
			if adjust, guide, ok := gui_editor_snap_value(
				bottom + dy, drag.y_lines[:], GUI_EDITOR_SNAP_DISTANCE,
			); ok {
				dy += adjust
				drag.guide_y[0] = guide
				drag.guide_y_count = 1
			}
		}

		offsets := item.offsets
		if move_left do offsets[0] += dx
		if move_right do offsets[2] += dx
		if move_top do offsets[1] += dy
		if move_bottom do offsets[3] += dy

		// Keep a minimum size in the parent's coordinate space.
		min_node := GUI_EDITOR_MIN_NODE * gui_editor_zoom()
		base_w := item.parent_rect[2] * (item.anchors[2] - item.anchors[0])
		min_diff_w := min_node - base_w
		if offsets[2] - offsets[0] < min_diff_w {
			if move_right {
				offsets[2] = offsets[0] + min_diff_w
			} else if move_left {
				offsets[0] = offsets[2] - min_diff_w
			}
		}
		base_h := item.parent_rect[3] * (item.anchors[3] - item.anchors[1])
		min_diff_h := min_node - base_h
		if offsets[3] - offsets[1] < min_diff_h {
			if move_bottom {
				offsets[3] = offsets[1] + min_diff_h
			} else if move_top {
				offsets[1] = offsets[3] - min_diff_h
			}
		}
		gui_editor_drag_apply_offsets(item, offsets)
	case .None, .Pan:
	}
	drag.last_dx = dx
	drag.last_dy = dy
}

@(private)
gui_editor_drag_finish :: proc() {
	if !PANEL.drag.active {
		gui_editor_drag_clear_state()
		return
	}
	before := PANEL.drag.before_text
	PANEL.drag.before_text = ""
	label := PANEL.drag.label
	gui_editor_drag_clear_state()
	if len(label) == 0 do label = "Edit widgets"
	_ = gui_editor_finish_edit(before, label)
	gui_editor_preview_rebuild()
	gui_editor_inspector_rebuild()
	gui_editor_refresh_diagnostics()
	gui_editor_set_status(fmt.tprintf("%s.", label))
}

// --- overlay painting -------------------------------------------------------

@(private)
gui_editor_canvas_rect :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32,
	rect: [4]f32, colour: [4]f32,
) {
	if w.canvas_add_rect == nil do return
	w.canvas_add_rect(
		w.instance, EXT.ui_ctx, canvas,
		{rect[0] - origin[0], rect[1] - origin[1]},
		{rect[2], rect[3]},
		colour,
	)
}

@(private)
gui_editor_canvas_outline :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32,
	rect: [4]f32, colour: [4]f32, thickness: f32,
) {
	if w.canvas_add_rect == nil do return
	t := max(thickness, 1)
	gui_editor_canvas_rect(w, canvas, origin, {rect[0], rect[1], rect[2], t}, colour)
	gui_editor_canvas_rect(
		w, canvas, origin, {rect[0], rect[1] + rect[3] - t, rect[2], t}, colour,
	)
	gui_editor_canvas_rect(w, canvas, origin, {rect[0], rect[1], t, rect[3]}, colour)
	gui_editor_canvas_rect(
		w, canvas, origin, {rect[0] + rect[2] - t, rect[1], t, rect[3]}, colour,
	)
}

@(private)
gui_editor_canvas_line :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32,
	from, to: [2]f32, colour: [4]f32,
) {
	if w.canvas_add_line == nil do return
	w.canvas_add_line(
		w.instance, EXT.ui_ctx, canvas,
		{from[0] - origin[0], from[1] - origin[1]},
		{to[0] - origin[0], to[1] - origin[1]},
		colour,
	)
}

@(private)
gui_editor_overlay_paint :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	if PANEL.mode != .Design do return
	w := gw()
	if w == nil || EXT.ui_ctx == nil || widget == 0 do return

	origin := [2]f32{}
	if rect, ok := gui_widget_global_rect(widget); ok {
		origin = {rect[0], rect[1]}
	}
	vrect := PANEL.viewport_rect
	has_vrect := PANEL.viewport_rect_valid
	if !has_vrect || vrect[2] <= 0 || vrect[3] <= 0 {
		if rect, ok := gui_widget_global_rect(PANEL.viewport); ok {
			vrect = rect
			has_vrect = rect[2] > 0 && rect[3] > 0
		}
	}
	if !has_vrect do return

	stage_valid := gui_editor_stage_rect_valid()
	stage := gui_editor_stage_rect()
	if stage_valid {
		// Subtle grid outside the stage and a frame around it.
		grid_colour := [4]f32{0.15, 0.18, 0.23, 0.75}
		step := f32(24)
		x := vrect[0] + step
		for x < vrect[0] + vrect[2] {
			if x < stage[0] - 1 || x > stage[0] + stage[2] + 1 {
				gui_editor_canvas_line(
					w, widget, origin, {x, vrect[1]}, {x, vrect[1] + vrect[3]}, grid_colour,
				)
			} else {
				if stage[1] > vrect[1] + 1 {
					gui_editor_canvas_line(
						w, widget, origin, {x, vrect[1]}, {x, stage[1]}, grid_colour,
					)
				}
				bottom := stage[1] + stage[3]
				if bottom < vrect[1] + vrect[3] - 1 {
					gui_editor_canvas_line(
						w, widget, origin, {x, bottom},
						{x, vrect[1] + vrect[3]}, grid_colour,
					)
				}
			}
			x += step
		}
		y := vrect[1] + step
		for y < vrect[1] + vrect[3] {
			if y < stage[1] - 1 || y > stage[1] + stage[3] + 1 {
				gui_editor_canvas_line(
					w, widget, origin, {vrect[0], y}, {vrect[0] + vrect[2], y}, grid_colour,
				)
			} else {
				if stage[0] > vrect[0] + 1 {
					gui_editor_canvas_line(
						w, widget, origin, {vrect[0], y}, {stage[0], y}, grid_colour,
					)
				}
				right := stage[0] + stage[2]
				if right < vrect[0] + vrect[2] - 1 {
					gui_editor_canvas_line(
						w, widget, origin, {right, y},
						{vrect[0] + vrect[2], y}, grid_colour,
					)
				}
			}
			y += step
		}
		gui_editor_canvas_outline(
			w, widget, origin,
			{stage[0] - 1, stage[1] - 1, stage[2] + 2, stage[3] + 2},
			{0.02, 0.03, 0.04, 0.95}, 1,
		)
		gui_editor_canvas_outline(
			w, widget, origin, stage, {0.38, 0.44, 0.55, 0.95}, 1,
		)
	}

	// Tree drag target highlight.
	if PANEL.tree_dragging && PANEL.tree_drag_hover_uid != 0 {
		if rect, ok := gui_editor_node_global_rect(PANEL.tree_drag_hover_uid); ok {
			gui_editor_canvas_outline(
				w, widget, origin, rect, {0.35, 0.92, 0.55, 0.95}, 2,
			)
		}
	}

	// Hover outline for the widget under the pointer.
	if PANEL.hover_uid != 0 && !gui_editor_selection_has(PANEL.hover_uid) &&
	   !PANEL.drag.active {
		if rect, ok := gui_editor_node_global_rect(PANEL.hover_uid); ok {
			gui_editor_canvas_outline(
				w, widget, origin, rect, {0.62, 0.74, 0.92, 0.65}, 1,
			)
		}
	}

	// Selection outlines.
	for uid in PANEL.selection {
		rect, ok := gui_editor_node_global_rect(uid)
		if !ok do continue
		primary := uid == PANEL.selected_uid
		colour := [4]f32{0.30, 0.55, 0.85, 0.82}
		thickness := f32(1)
		if primary {
			colour = {0.42, 0.78, 1, 0.98}
			thickness = 2
		}
		gui_editor_canvas_outline(w, widget, origin, rect, colour, thickness)
	}

	// Resize handles for the primary selection.
	if PANEL.selected_uid != 0 && gui_editor_node_is_positionable(PANEL.selected_uid) {
		if rect, ok := gui_editor_node_global_rect(PANEL.selected_uid); ok {
			for i in 0 ..< 8 {
				point := gui_editor_handle_point(rect, i)
				size := GUI_EDITOR_HANDLE_SIZE
				box := [4]f32{
					point[0] - size * 0.5, point[1] - size * 0.5, size, size,
				}
				dark := [4]f32{0.08, 0.12, 0.18, 1}
				gui_editor_canvas_rect(
					w, widget, origin,
					{box[0] - 1, box[1] - 1, box[2] + 2, box[3] + 2}, dark,
				)
				gui_editor_canvas_rect(w, widget, origin, box, {0.92, 0.96, 1, 1})
			}
		}
	}

	// Snap guides from the active drag.
	if PANEL.drag.active {
		guide_colour := [4]f32{0.96, 0.38, 0.72, 0.95}
		for i in 0 ..< PANEL.drag.guide_x_count {
			gx := PANEL.drag.guide_x[i]
			gui_editor_canvas_line(
				w, widget, origin, {gx, vrect[1]},
				{gx, vrect[1] + vrect[3]}, guide_colour,
			)
		}
		for i in 0 ..< PANEL.drag.guide_y_count {
			gy := PANEL.drag.guide_y[i]
			gui_editor_canvas_line(
				w, widget, origin, {vrect[0], gy},
				{vrect[0] + vrect[2], gy}, guide_colour,
			)
		}
	}
}

// --- canvas interaction step -------------------------------------------------

@(private)
gui_editor_canvas_step :: proc() {
	if PANEL.mode != .Design do return
	ptr := gui_pointer_state()
	if !ptr.known do return

	vrect := PANEL.viewport_rect
	has_vrect := PANEL.viewport_rect_valid
	in_viewport := has_vrect && gui_editor_pointer_in_rect(vrect, ptr.x, ptr.y)
	pan_changed := false
	zoom_changed := false

	// Right button: drag pans; a click without movement opens the context menu.
	if ptr.right_pressed && in_viewport && !PANEL.panning {
		PANEL.right_pan_armed = true
		PANEL.right_pan_active = false
		PANEL.right_pan_start = {ptr.x, ptr.y}
		PANEL.pan_last = {ptr.x, ptr.y}
		PANEL.right_click_uid = gui_editor_pick_node(ptr.x, ptr.y)
	}
	if PANEL.right_pan_armed {
		if ptr.right_down {
			if !PANEL.right_pan_active {
				dx := ptr.x - PANEL.right_pan_start[0]
				dy := ptr.y - PANEL.right_pan_start[1]
				if abs(dx) + abs(dy) >= GUI_EDITOR_DRAG_THRESHOLD {
					PANEL.right_pan_active = true
					PANEL.pan_last = {ptr.x, ptr.y}
				}
			}
			if PANEL.right_pan_active {
				PANEL.pan[0] += ptr.x - PANEL.pan_last[0]
				PANEL.pan[1] += ptr.y - PANEL.pan_last[1]
				PANEL.pan_last = {ptr.x, ptr.y}
				pan_changed = true
			}
		} else {
			if !PANEL.right_pan_active {
				target := PANEL.right_click_uid
				if target != 0 {
					if !gui_editor_selection_has(target) {
						gui_editor_selection_set_single(target)
						gui_editor_selection_changed()
					}
				} else if PANEL.selected_uid == 0 {
					root := gui_editor_root_uid()
					if root != 0 {
						gui_editor_selection_set_single(root)
						gui_editor_selection_changed()
					}
				}
				context_uid := target
				if context_uid == 0 do context_uid = PANEL.selected_uid
				if context_uid == 0 do context_uid = gui_editor_root_uid()
				gui_editor_context_open(ptr.x, ptr.y, context_uid)
			}
			PANEL.right_pan_armed = false
			PANEL.right_pan_active = false
		}
	}

	// Alt+left drag pans.
	if ptr.pressed && in_viewport && (ptr.mods & CoreUI.UI_MOD_ALT) != 0 && !PANEL.panning {
		PANEL.panning = true
		PANEL.pan_last = {ptr.x, ptr.y}
	}
	if PANEL.panning {
		if ptr.down {
			PANEL.pan[0] += ptr.x - PANEL.pan_last[0]
			PANEL.pan[1] += ptr.y - PANEL.pan_last[1]
			PANEL.pan_last = {ptr.x, ptr.y}
			pan_changed = true
		} else {
			PANEL.panning = false
		}
	}

	// Wheel: Ctrl zooms, otherwise pan the stage while over the viewport.
	if in_viewport && ptr.wheel != 0 && !PANEL.drag.active {
		if (ptr.mods & CoreUI.UI_MOD_CTRL) != 0 {
			z := gui_editor_zoom()
			if ptr.wheel > 0 {
				z *= 1.15
			} else {
				z /= 1.15
			}
			PANEL.zoom = clamp(z, GUI_EDITOR_MIN_ZOOM, GUI_EDITOR_MAX_ZOOM)
			PANEL.zoom_auto = false
			zoom_changed = true
		} else {
			if (ptr.mods & CoreUI.UI_MOD_SHIFT) != 0 {
				PANEL.pan[0] += ptr.wheel * 36
			} else {
				PANEL.pan[1] += ptr.wheel * 36
			}
			pan_changed = true
		}
	}

	// Left press: handles, selection and drag arming.
	if ptr.pressed && !PANEL.panning && (ptr.mods & CoreUI.UI_MOD_ALT) == 0 && !PANEL.drag.active {
		if in_viewport {
			if !PANEL.drag.armed {
				inside_stage := gui_editor_stage_rect_valid() &&
					gui_editor_pointer_in_rect(gui_editor_stage_rect(), ptr.x, ptr.y)
				if inside_stage {
					handle := gui_editor_hit_handle(ptr.x, ptr.y)
					if handle >= 0 {
						if gui_editor_drag_begin(.Resize, handle, ptr.x, ptr.y) {
							PANEL.drag.active = true
						}
					} else {
						picked := gui_editor_pick_node(ptr.x, ptr.y)
						if picked != 0 {
							ctrl := (ptr.mods & CoreUI.UI_MOD_CTRL) != 0
							shift := (ptr.mods & CoreUI.UI_MOD_SHIFT) != 0
							if ctrl {
								gui_editor_selection_toggle(picked)
								gui_editor_selection_changed()
							} else if shift {
								gui_editor_selection_add(picked)
								gui_editor_selection_changed()
							} else if gui_editor_selection_has(picked) && len(PANEL.selection) > 1 {
								PANEL.selected_uid = picked
								gui_editor_selection_changed()
							} else {
								gui_editor_selection_set_single(picked)
								gui_editor_selection_changed()
							}
							if len(PANEL.selection) > 0 {
								_ = gui_editor_drag_begin(.Move, 0, ptr.x, ptr.y)
							}
						} else {
							if len(PANEL.selection) > 0 {
								gui_editor_selection_clear()
								gui_editor_selection_changed()
							}
						}
					}
				} else {
					// Clicked the viewport around the stage.
					if len(PANEL.selection) > 0 {
						gui_editor_selection_clear()
						gui_editor_selection_changed()
					}
				}
			}
		}
	}

	// Active drag update / finish.
	if PANEL.drag.armed {
		if ptr.down {
			dx := ptr.x - PANEL.drag.start_pointer[0]
			dy := ptr.y - PANEL.drag.start_pointer[1]
			if !PANEL.drag.active {
				if abs(dx) + abs(dy) >= GUI_EDITOR_DRAG_THRESHOLD {
					PANEL.drag.active = true
				}
			}
			if PANEL.drag.active do gui_editor_drag_update(ptr.x, ptr.y)
		} else {
			if PANEL.drag.active {
				gui_editor_drag_finish()
			} else {
				gui_editor_drag_clear_state()
			}
		}
	}

	if zoom_changed {
		gui_editor_stage_placement_invalidate()
		gui_editor_stage_place()
	} else if pan_changed {
		gui_editor_stage_place()
	}

	if PANEL.mode == .Design && in_viewport && !PANEL.drag.active && !PANEL.panning {
		hover := gui_editor_pick_node(ptr.x, ptr.y)
		if hover != PANEL.hover_uid do PANEL.hover_uid = hover
	} else if PANEL.hover_uid != 0 {
		PANEL.hover_uid = 0
	}
}

// --- alignment --------------------------------------------------------------

@(private)
gui_editor_align_selection :: proc(action: GUI_Editor_Align_Action) {
	w := gw()
	if w == nil || w.scene_doc_set_property == nil || PANEL.doc_handle == 0 {
		return
	}
	if len(PANEL.selection) == 0 {
		gui_editor_set_status("Select widgets to align.")
		return
	}

	// Collect positionable selection items and their live rectangles.
	items: [dynamic]GUI_Editor_Drag_Item
	defer delete(items)
	bounds: [4]f32
	has_bounds := false
	for uid in PANEL.selection {
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if !ok || !gui_editor_node_is_positionable(uid) do continue
		live := gui_editor_preview_widget_for_uid(uid)
		start_rect, rect_ok := gui_editor_node_global_rect(uid)
		parent_rect, parent_ok := gui_editor_node_parent_rect(uid)
		if live == 0 || !rect_ok || !parent_ok do continue
		append(&items, GUI_Editor_Drag_Item {
			uid         = uid,
			offsets     = gui_editor_screen_offsets(gui_editor_node_offsets(index)),
			anchors     = gui_editor_node_anchors(index),
			live        = live,
			start_rect  = start_rect,
			parent_rect = parent_rect,
			parent_uid  = gui_editor_parent_uid(index, info),
		})
		bounds, has_bounds = gui_editor_rect_union(bounds, start_rect, has_bounds, true)
	}
	if len(items) == 0 || !has_bounds {
		gui_editor_set_status("Select positionable widgets to align.")
		return
	}
	// Align a single widget inside its parent.
	if len(items) == 1 {
		bounds = items[0].parent_rect
	}

	before := gui_editor_begin_edit()
	moved := 0
	for &item in items {
		rect := item.start_rect
		centre := gui_editor_rect_center(rect)
		dx, dy := f32(0), f32(0)
		switch action {
		case .Left:
			dx = bounds[0] - rect[0]
		case .HCenter:
			dx = (bounds[0] + bounds[2] * 0.5) - centre[0]
		case .Right:
			dx = (bounds[0] + bounds[2]) - (rect[0] + rect[2])
		case .Top:
			dy = bounds[1] - rect[1]
		case .VCenter:
			dy = (bounds[1] + bounds[3] * 0.5) - centre[1]
		case .Bottom:
			dy = (bounds[1] + bounds[3]) - (rect[1] + rect[3])
		}
		if dx == 0 && dy == 0 do continue
		offsets := item.offsets
		offsets[0] += dx
		offsets[2] += dx
		offsets[1] += dy
		offsets[3] += dy
		gui_editor_drag_apply_offsets(&item, offsets)
		moved += 1
	}
	if moved == 0 {
		delete(before, EXT.allocator)
		gui_editor_set_status("Already aligned.")
		return
	}
	_ = gui_editor_finish_edit(before, "Align widgets")
	gui_editor_preview_rebuild()
	gui_editor_inspector_rebuild()
	gui_editor_refresh_diagnostics()
	gui_editor_set_status(fmt.tprintf("Aligned %d widget(s).", moved))
}
