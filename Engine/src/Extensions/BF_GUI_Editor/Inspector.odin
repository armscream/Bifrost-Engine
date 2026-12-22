// Engine/src/Extensions/BF_GUI_Editor/Inspector.odin
//
// Data-driven inspector: descriptor-driven fields, raw custom properties,
// multi-selection application and declarative signal connections.
package BF_GUI_Editor

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"

import CoreUI "../../Core/UI"

@(private)
gui_editor_inspector_clear :: proc() {
	for field in PANEL.inspector_fields {
		if len(field.key) > 0 do delete(field.key, EXT.allocator)
		if len(field.initial_text) > 0 do delete(field.initial_text, EXT.allocator)
		if len(field.options) > 0 do delete(field.options, EXT.allocator)
	}
	clear(&PANEL.inspector_fields)
	PANEL.inspector_multi = false
	if len(PANEL.inspector_name_initial) > 0 {
		delete(PANEL.inspector_name_initial, EXT.allocator)
		PANEL.inspector_name_initial = ""
	}
	PANEL.name_box = 0
	PANEL.preset_combo = 0
	PANEL.preset_last = -1
	PANEL.type_label = 0
	PANEL.path_label = 0
	PANEL.prop_key_box = 0
	PANEL.prop_value_box = 0
	PANEL.add_prop_button = 0
	PANEL.connections_column = 0
	PANEL.conn_signal_box = 0
	PANEL.conn_from_box = 0
	PANEL.conn_to_box = 0
	PANEL.conn_method_box = 0
	PANEL.conn_add_button = 0
	PANEL.inspector_apply_button = 0
}

@(private)
gui_editor_split_options :: proc(
	options: string, allocator := context.temp_allocator,
) -> []string {
	parts := strings.split(options, ",", allocator)
	result := make([]string, len(parts), allocator)
	for part, i in parts {
		result[i] = strings.trim_space(part)
	}
	return result
}

@(private)
gui_editor_enum_index :: proc(options, value: string) -> i32 {
	values := gui_editor_split_options(options)
	trimmed := strings.trim_space(value)
	for option, i in values {
		if len(option) == 0 do continue
		if strings.equal_fold(option, trimmed) do return i32(i)
	}
	return -1
}

@(private)
gui_editor_enum_value :: proc(options: string, index: i32) -> (string, bool) {
	if index < 0 do return "", false
	values := gui_editor_split_options(options)
	if int(index) >= len(values) do return "", false
	if len(values[index]) == 0 do return "", false
	return values[index], true
}

@(private)
gui_editor_parse_bool_value :: proc(raw: string) -> bool {
	trimmed := strings.trim_space(raw)
	return trimmed == "true" || trimmed == "1" || strings.equal_fold(trimmed, "yes")
}

@(private)
gui_editor_display_string :: proc(kind: CoreUI.UI_Scene_Property_Kind, raw: string) -> string {
	if kind == .String || kind == .Multiline {
		return gui_editor_decode_string(raw, EXT.allocator)
	}
	return strings.clone(strings.trim_space(raw), EXT.allocator)
}

@(private)
gui_editor_value_valid :: proc(kind: CoreUI.UI_Scene_Property_Kind, text: string) -> bool {
	trimmed := strings.trim_space(text)
	switch kind {
	case .Int:
		_, ok := strconv.parse_int(trimmed)
		return ok
	case .Float:
		_, ok := strconv.parse_f32(trimmed)
		return ok
	case .Vec2, .Vec3, .Vec4, .Colour:
		if len(trimmed) == 0 do return false
		expected := 4
		if kind == .Vec2 do expected = 2
		else if kind == .Vec3 do expected = 3
		nums: [4]f32
		count := gui_editor_parse_numbers(trimmed, nums[:expected])
		return count == expected
	case .Bool, .String, .Multiline, .Enum:
		return true
	}
	return true
}

@(private)
gui_editor_value_for_edit :: proc(
	kind: CoreUI.UI_Scene_Property_Kind, text: string,
) -> string {
	if kind == .String || kind == .Multiline {
		return gui_editor_encode_string(text, context.temp_allocator)
	}
	return strings.trim_space(text)
}

@(private)
gui_editor_property_is_descriptor :: proc(key: string) -> bool {
	w := gw()
	if w == nil || w.scene_property_descriptor_by_key == nil do return false
	desc: CoreUI.UI_Scene_Property_Desc
	return w.scene_property_descriptor_by_key(
		w.instance, EXT.ui_ctx, raw_data(key), u32(len(key)), &desc,
	)
}

@(private)
gui_editor_property_applies_selection :: proc(
	fallback_type, key: string,
) -> bool {
	w := gw()
	if w == nil || w.scene_property_applies == nil || EXT.ui_ctx == nil do return true
	if len(PANEL.selection) == 0 {
		return w.scene_property_applies(
			w.instance, EXT.ui_ctx,
			raw_data(fallback_type), u32(len(fallback_type)),
			raw_data(key), u32(len(key)),
		)
	}
	for uid in PANEL.selection {
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if !ok do continue
		type_name := gui_editor_ws(info.type)
		if !w.scene_property_applies(
			w.instance, EXT.ui_ctx,
			raw_data(type_name), u32(len(type_name)),
			raw_data(key), u32(len(key)),
		) {
			return false
		}
	}
	return true
}

@(private)
gui_editor_descriptor_count :: proc() -> int {
	w := gw()
	if w == nil || w.scene_property_descriptor_count == nil do return 0
	return int(w.scene_property_descriptor_count(w.instance, EXT.ui_ctx))
}

@(private)
gui_editor_descriptor :: proc(
	index: int, out: ^CoreUI.UI_Scene_Property_Desc,
) -> bool {
	w := gw()
	if w == nil || w.scene_property_descriptor == nil do return false
	return w.scene_property_descriptor(w.instance, EXT.ui_ctx, u32(index), out)
}

@(private)
gui_editor_inspector_fit :: proc(force := false) {
	w := gw()
	if w == nil || EXT.ui_ctx == nil || PANEL.inspector_scroll == 0 ||
	   PANEL.inspector_column == 0 {
		return
	}
	rect, ok := gui_get_rect(PANEL.inspector_scroll)
	if !ok || rect[2] < 1 do return
	if !force && abs(rect[2] - PANEL.inspector_fit_width) < 0.5 do return
	PANEL.inspector_fit_width = rect[2]
	CoreUI.ui_editor_fit_column(
		w, EXT.ui_ctx, PANEL.inspector_scroll, PANEL.inspector_column,
		CoreUI.UI_EDITOR_CONTENT_MIN_W, CoreUI.UI_EDITOR_SCROLL_PAD,
	)
}

@(private)
gui_editor_connection_count :: proc() -> int {
	w := gw()
	if w == nil || w.scene_doc_connection_count == nil || PANEL.doc_handle == 0 {
		return 0
	}
	return int(w.scene_doc_connection_count(w.instance, EXT.ui_ctx, PANEL.doc_handle))
}

@(private)
gui_editor_connection :: proc(index: int) -> (CoreUI.UI_Scene_Connection, bool) {
	w := gw()
	if w == nil || w.scene_doc_connection == nil || PANEL.doc_handle == 0 || index < 0 {
		return {}, false
	}
	out: CoreUI.UI_Scene_Connection
	if !w.scene_doc_connection(w.instance, EXT.ui_ctx, PANEL.doc_handle, u32(index), &out) {
		return {}, false
	}
	return out, true
}

@(private)
gui_editor_inspector_build_connections :: proc(column: u64) {
	if column == 0 do return
	_ = gui_make_label(
		column, "ui_editor.conn.header", "Connections", &CoreUI.EDITOR_STYLE_HEADER,
	)
	count := gui_editor_connection_count()
	if count == 0 {
		_ = gui_make_label(
			column, "ui_editor.conn.empty", "No signal connections.",
			&CoreUI.EDITOR_STYLE_NOTE,
		)
	}
	for i in 0 ..< count {
		connection, ok := gui_editor_connection(i)
		if !ok do continue
		row := gui_make_hbox(
			column, fmt.tprintf("ui_editor.conn.row.%d", i), &GUI_EDITOR_FIELD_ROW_STYLE,
		)
		signal_name := gui_editor_ws(connection.signal)
		from_name := gui_editor_ws(connection.from)
		to_name := gui_editor_ws(connection.to)
		method_name := gui_editor_ws(connection.method)
		to_text := to_name
		if to_name == "." do to_text = "self"
		_ = gui_make_label(
			row, fmt.tprintf("ui_editor.conn.label.%d", i),
			fmt.tprintf("%s: %s -> %s.%s", signal_name, from_name, to_text, method_name),
			&CoreUI.EDITOR_STYLE_LABEL,
		)
		remove := gui_make_button(
			row, fmt.tprintf("ui_editor.conn.remove.%d", i), "x",
			gui_inspector_remove_connection_pressed,
			&GUI_EDITOR_ICON_BUTTON_STYLE, rawptr(uintptr(i + 1)),
		)
		gui_set_tooltip(remove, "Remove this signal connection.")
	}

	signal_row := gui_make_hbox(
		column, "ui_editor.conn.signal_row", &GUI_EDITOR_FIELD_ROW_STYLE,
	)
	PANEL.conn_signal_box = gui_make_text_box(
		signal_row, "ui_editor.conn.signal", "", &GUI_EDITOR_INPUT_STYLE, 48,
	)
	gui_set_tooltip(PANEL.conn_signal_box, "Signal name, for example pressed.")
	PANEL.conn_from_box = gui_make_text_box(
		signal_row, "ui_editor.conn.from", "", &GUI_EDITOR_INPUT_STYLE, 96,
	)
	gui_set_tooltip(PANEL.conn_from_box, "Source widget path, for example Root/Button.")

	target_row := gui_make_hbox(
		column, "ui_editor.conn.target_row", &GUI_EDITOR_FIELD_ROW_STYLE,
	)
	PANEL.conn_to_box = gui_make_text_box(
		target_row, "ui_editor.conn.to", "", &GUI_EDITOR_INPUT_STYLE, 96,
	)
	gui_set_tooltip(PANEL.conn_to_box, "Target widget path, or '.' for the scene root.")
	PANEL.conn_method_box = gui_make_text_box(
		target_row, "ui_editor.conn.method", "", &GUI_EDITOR_INPUT_STYLE, 64,
	)
	gui_set_tooltip(PANEL.conn_method_box, "Signal handler method name.")

	add_row := gui_make_hbox(
		column, "ui_editor.conn.add_row", &GUI_EDITOR_FIELD_ROW_STYLE,
	)
	PANEL.conn_add_button = gui_make_button(
		add_row, "ui_editor.conn.add", "Add Connection", gui_inspector_add_connection_pressed,
		&GUI_EDITOR_FULL_BUTTON_STYLE,
	)
}

@(private)
gui_editor_inspector_build_align :: proc(column: u64) {
	if column == 0 do return
	_ = gui_make_label(
		column, "ui_editor.inspector.align_header", "Alignment", &GUI_EDITOR_GROUP_STYLE,
	)
	h_labels := [?]string{"Left", "Center", "Right"}
	h_tips := [?]string{
		"Align left edges", "Align horizontal centres", "Align right edges",
	}
	h_actions := [?]GUI_Editor_Align_Action{.Left, .HCenter, .Right}
	h_row := gui_make_hbox(
		column, "ui_editor.inspector.align_h", &GUI_EDITOR_FIELD_ROW_STYLE,
	)
	_ = gui_make_label(
		h_row, "ui_editor.inspector.align_h.label", "Horizontal",
		&GUI_EDITOR_FIELD_LABEL_STYLE,
	)
	for label, i in h_labels {
		button := gui_editor_make_fixed_button(
			h_row, fmt.tprintf("ui_editor.inspector.align_h.%d", i), label,
			gui_align_pressed, 44, 18, rawptr(uintptr(int(h_actions[i]))),
		)
		gui_set_tooltip(button, h_tips[i])
	}
	v_labels := [?]string{"Top", "Middle", "Bottom"}
	v_tips := [?]string{
		"Align top edges", "Align vertical centres", "Align bottom edges",
	}
	v_actions := [?]GUI_Editor_Align_Action{.Top, .VCenter, .Bottom}
	v_row := gui_make_hbox(
		column, "ui_editor.inspector.align_v", &GUI_EDITOR_FIELD_ROW_STYLE,
	)
	_ = gui_make_label(
		v_row, "ui_editor.inspector.align_v.label", "Vertical",
		&GUI_EDITOR_FIELD_LABEL_STYLE,
	)
	for label, i in v_labels {
		button := gui_editor_make_fixed_button(
			v_row, fmt.tprintf("ui_editor.inspector.align_v.%d", i), label,
			gui_align_pressed, 44, 18, rawptr(uintptr(int(v_actions[i]))),
		)
		gui_set_tooltip(button, v_tips[i])
	}
}

@(private)
gui_editor_inspector_rebuild :: proc() {
	if PANEL.inspector_column == 0 do return
	gui_clear_container(PANEL.inspector_column)
	gui_editor_inspector_clear()
	column := PANEL.inspector_column
	if PANEL.doc_handle == 0 do return

	selected_count := len(PANEL.selection)
	primary_uid := PANEL.selected_uid
	if primary_uid == 0 && selected_count > 0 {
		primary_uid = PANEL.selection[selected_count - 1]
	}
	primary_index := gui_editor_find_node_index(primary_uid)
	primary_info, primary_ok := gui_editor_node_info(primary_index)
	if selected_count == 0 || !primary_ok {
		_ = gui_make_label(
			column, "ui_editor.inspector.empty", "Select a widget to edit.",
			&CoreUI.EDITOR_STYLE_LABEL,
		)
		gui_editor_inspector_build_connections(column)
		gui_editor_inspector_fit(true)
		return
	}

	PANEL.inspector_multi = selected_count > 1
	primary_type := gui_editor_ws(primary_info.type)
	primary_name := gui_editor_ws(primary_info.name)
	primary_path := gui_editor_ws(primary_info.path)

	header_text := fmt.tprintf("Widget: %s", primary_type)
	if PANEL.inspector_multi do header_text = fmt.tprintf("%d widgets selected", selected_count)
	_ = gui_make_label(
		column, "ui_editor.inspector.header", header_text, &CoreUI.EDITOR_STYLE_HEADER,
	)

	if !PANEL.inspector_multi {
		row := gui_make_hbox(
			column, "ui_editor.inspector.name_row", &GUI_EDITOR_FIELD_ROW_STYLE,
		)
		_ = gui_make_label(
			row, "ui_editor.inspector.name_label", "Name", &GUI_EDITOR_FIELD_LABEL_STYLE,
		)
		PANEL.name_box = gui_make_text_box(
			row, "ui_editor.inspector.name", primary_name, &GUI_EDITOR_INPUT_STYLE, 64,
		)
		PANEL.inspector_name_initial = strings.clone(primary_name, EXT.allocator)
		gui_set_tooltip(
			PANEL.name_box, "Widget name. Renames are applied when focus leaves the field.",
		)

		PANEL.type_label = gui_make_label(
			column, "ui_editor.inspector.type", fmt.tprintf("Type: %s", primary_type),
			&CoreUI.EDITOR_STYLE_NOTE,
		)
		PANEL.path_label = gui_make_label(
			column, "ui_editor.inspector.path", fmt.tprintf("Path: %s", primary_path),
			&CoreUI.EDITOR_STYLE_NOTE,
		)

		if gui_editor_node_is_positionable(primary_uid) {
			preset_row := gui_make_hbox(
				column, "ui_editor.inspector.preset_row", &GUI_EDITOR_FIELD_ROW_STYLE,
			)
			_ = gui_make_label(
				preset_row, "ui_editor.inspector.preset_label", "Preset",
				&GUI_EDITOR_FIELD_LABEL_STYLE,
			)
			anchors := gui_editor_node_anchors(primary_index)
			preset := gui_editor_preset_from_anchors(anchors)
			PANEL.preset_combo = gui_make_combo(
				preset_row, "ui_editor.inspector.preset", GUI_EDITOR_PRESET_NAMES[:],
				i32(preset), &CoreUI.EDITOR_STYLE_COMBO,
			)
			PANEL.preset_last = i32(preset)
			PANEL.preset_initial = anchors
			gui_set_tooltip(
				PANEL.preset_combo,
				"Layout preset. Converts the current anchors to the chosen preset while keeping the widget in place.",
			)
		}
	} else {
		PANEL.type_label = gui_make_label(
			column, "ui_editor.inspector.multi_note",
			"Shared properties apply to every selected widget that accepts them.",
			&CoreUI.EDITOR_STYLE_NOTE,
		)
	}

	gui_editor_inspector_build_align(column)

	_ = gui_make_label(
		column, "ui_editor.inspector.props_header", "Properties",
		&CoreUI.EDITOR_STYLE_HEADER,
	)

	descriptor_count := gui_editor_descriptor_count()
	last_group := ""
	for di in 0 ..< descriptor_count {
		desc: CoreUI.UI_Scene_Property_Desc
		if !gui_editor_descriptor(di, &desc) do continue
		key := gui_editor_ws(desc.key)
		if len(key) == 0 do continue
		if !gui_editor_property_applies_selection(primary_type, key) do continue

		group := gui_editor_ws(desc.group)
		if len(group) > 0 && group != last_group {
			_ = gui_make_label(
				column, fmt.tprintf("ui_editor.group.%d", di), group,
				&GUI_EDITOR_GROUP_STYLE,
			)
			last_group = group
		}

		label_text := gui_editor_ws(desc.label)
		if len(label_text) == 0 do label_text = key
		field := GUI_Editor_Inspector_Field {
			key  = strings.clone(key, EXT.allocator),
			kind = desc.kind,
		}
		field_idx := len(PANEL.inspector_fields)
		row := gui_make_hbox(
			column, fmt.tprintf("ui_editor.field.%d.row", field_idx),
			&GUI_EDITOR_FIELD_ROW_STYLE,
		)

		raw, has_property := gui_editor_node_property_value(primary_index, key)
		field.had_property = has_property
		value_raw := gui_editor_ws(desc.default_value)
		if has_property do value_raw = raw

		switch desc.kind {
		case .Bool:
			initial := gui_editor_parse_bool_value(value_raw)
			field.initial_checked = initial
			field.editor = gui_make_check(
				row, fmt.tprintf("ui_editor.field.%d.editor", field_idx),
				label_text, initial, &CoreUI.EDITOR_STYLE_CHECK,
			)
		case .Enum:
			_ = gui_make_label(
				row, fmt.tprintf("ui_editor.field.%d.label", field_idx),
				label_text, &GUI_EDITOR_FIELD_LABEL_STYLE,
			)
			options := gui_editor_ws(desc.options)
			field.options = strings.clone(options, EXT.allocator)
			items := gui_editor_split_options(options)
			selected := gui_editor_enum_index(options, value_raw)
			if selected < 0 && len(items) > 0 do selected = 0
			field.initial_selected = selected
			field.editor = gui_make_combo(
				row, fmt.tprintf("ui_editor.field.%d.editor", field_idx),
				items, selected, &CoreUI.EDITOR_STYLE_COMBO,
			)
		case .String, .Multiline:
			_ = gui_make_label(
				row, fmt.tprintf("ui_editor.field.%d.label", field_idx),
				label_text, &GUI_EDITOR_FIELD_LABEL_STYLE,
			)
			field.initial_text = gui_editor_display_string(desc.kind, value_raw)
			field.editor = gui_make_text_box(
				row, fmt.tprintf("ui_editor.field.%d.editor", field_idx),
				field.initial_text, &GUI_EDITOR_INPUT_STYLE, 512,
			)
		case .Int, .Float, .Vec2, .Vec3, .Vec4, .Colour:
			_ = gui_make_label(
				row, fmt.tprintf("ui_editor.field.%d.label", field_idx),
				label_text, &GUI_EDITOR_FIELD_LABEL_STYLE,
			)
			field.initial_text = gui_editor_display_string(desc.kind, value_raw)
			field.editor = gui_make_text_box(
				row, fmt.tprintf("ui_editor.field.%d.editor", field_idx),
				field.initial_text, &GUI_EDITOR_INPUT_STYLE, 512,
			)
		}

		if has_property {
			reset := gui_make_button(
				row, fmt.tprintf("ui_editor.field.%d.reset", field_idx), "Reset",
				gui_inspector_reset_pressed, &GUI_EDITOR_INLINE_BUTTON_STYLE,
				rawptr(uintptr(field_idx + 1)),
			)
			field.reset_button = reset
			gui_set_tooltip(reset, "Reset this property to the scene default.")
		}
		append(&PANEL.inspector_fields, field)
	}

	// Raw custom properties (single selection).
	if !PANEL.inspector_multi {
		custom_header := false
		property_count := int(primary_info.property_count)
		for pi in 0 ..< property_count {
			property, ok := gui_editor_node_property_at(primary_index, pi)
			if !ok do continue
			key := gui_editor_ws(property.key)
			if len(key) == 0 || gui_editor_property_is_descriptor(key) do continue
			if !custom_header {
				custom_header = true
				_ = gui_make_label(
					column, "ui_editor.inspector.custom_header", "Custom Properties",
					&CoreUI.EDITOR_STYLE_HEADER,
				)
			}
			value := gui_editor_ws(property.value)
			field_idx := len(PANEL.inspector_fields)
			row := gui_make_hbox(
				column, fmt.tprintf("ui_editor.custom.%d.row", field_idx),
				&GUI_EDITOR_FIELD_ROW_STYLE,
			)
			_ = gui_make_label(
				row, fmt.tprintf("ui_editor.custom.%d.label", field_idx),
				key, &GUI_EDITOR_FIELD_LABEL_STYLE,
			)
			field := GUI_Editor_Inspector_Field {
				key          = strings.clone(key, EXT.allocator),
				kind         = .String,
				had_property = true,
				is_custom    = true,
				initial_text = strings.clone(value, EXT.allocator),
			}
			field.editor = gui_make_text_box(
				row, fmt.tprintf("ui_editor.custom.%d.editor", field_idx),
				field.initial_text, &GUI_EDITOR_INPUT_STYLE, 512,
			)
			gui_set_tooltip(
				field.editor, "Raw scene value. Stored exactly as typed, including quotes.",
			)
			field.reset_button = gui_make_button(
				row, fmt.tprintf("ui_editor.custom.%d.remove", field_idx), "Remove",
				gui_inspector_reset_pressed, &GUI_EDITOR_INLINE_BUTTON_STYLE,
				rawptr(uintptr(field_idx + 1)),
			)
			gui_set_tooltip(field.reset_button, "Remove this custom property.")
			append(&PANEL.inspector_fields, field)
		}

		add_header := gui_make_label(
			column, "ui_editor.inspector.add_header", "Add Custom Property",
			&CoreUI.EDITOR_STYLE_HEADER,
		)
		_ = add_header
		add_row := gui_make_hbox(
			column, "ui_editor.inspector.add_row", &GUI_EDITOR_FIELD_ROW_STYLE,
		)
		PANEL.prop_key_box = gui_make_text_box(
			add_row, "ui_editor.inspector.prop_key", "", &GUI_EDITOR_INPUT_STYLE, 48,
		)
		gui_set_tooltip(PANEL.prop_key_box, "Property key, for example bg or shadow.")
		PANEL.prop_value_box = gui_make_text_box(
			add_row, "ui_editor.inspector.prop_value", "", &GUI_EDITOR_INPUT_STYLE, 256,
		)
		gui_set_tooltip(
			PANEL.prop_value_box,
			"Raw scene value, for example {0.1, 0.2, 0.3, 1} or \"Hello\".",
		)
		PANEL.add_prop_button = gui_make_button(
			add_row, "ui_editor.inspector.add_prop", "Add",
			gui_inspector_add_prop_pressed, &GUI_EDITOR_INLINE_BUTTON_STYLE,
		)
	}

	gui_editor_inspector_build_connections(column)
	gui_editor_inspector_fit(true)
}

// --- property commits -------------------------------------------------------

@(private)
gui_editor_apply_property_value :: proc(
	key, value, label: string, rebuild_tree := false,
) -> bool {
	w := gw()
	if w == nil || w.scene_doc_set_property == nil || PANEL.doc_handle == 0 {
		return false
	}
	before := gui_editor_begin_edit()
	applied := 0
	if len(PANEL.selection) > 0 {
		for uid in PANEL.selection {
			if w.scene_property_applies != nil {
				index := gui_editor_find_node_index(uid)
				info, ok := gui_editor_node_info(index)
				if !ok do continue
				type_name := gui_editor_ws(info.type)
				if !w.scene_property_applies(
					w.instance, EXT.ui_ctx,
					raw_data(type_name), u32(len(type_name)),
					raw_data(key), u32(len(key)),
				) {
					continue
				}
			}
			if gui_editor_doc_set_property(uid, key, value) do applied += 1
		}
	} else if PANEL.selected_uid != 0 {
		if gui_editor_doc_set_property(PANEL.selected_uid, key, value) do applied += 1
	}
	if applied == 0 {
		delete(before, EXT.allocator)
		gui_editor_set_status("The property was not changed.")
		return false
	}
	_ = gui_editor_finish_edit(before, label)
	gui_editor_preview_rebuild()
	if rebuild_tree do gui_editor_tree_rebuild()
	gui_editor_refresh_diagnostics()
	gui_editor_update_dirty()
	return true
}

@(private)
gui_editor_rename_primary :: proc(new_name: string) -> bool {
	w := gw()
	if w == nil || w.scene_doc_rename_node == nil || PANEL.doc_handle == 0 ||
	   PANEL.selected_uid == 0 {
		return false
	}
	old_path := gui_editor_node_path_owned(
		gui_editor_find_node_index(PANEL.selected_uid),
	)
	before := gui_editor_begin_edit()
	ok := w.scene_doc_rename_node(
		w.instance, EXT.ui_ctx, PANEL.doc_handle, PANEL.selected_uid,
		raw_data(new_name), u32(len(new_name)),
	)
	if !ok {
		delete(before, EXT.allocator)
		return false
	}
	_ = gui_editor_finish_edit(before, "Rename widget", old_path)
	gui_editor_rebuild_ui()
	return true
}

@(private)
gui_editor_apply_preset_selection :: proc(preset: GUI_Editor_Layout_Preset) -> bool {
	if preset == .Custom || PANEL.selected_uid == 0 do return false
	index := gui_editor_find_node_index(PANEL.selected_uid)
	info, ok := gui_editor_node_info(index)
	if !ok do return false
	parent_w, parent_h, size_ok := gui_editor_node_parent_size(PANEL.selected_uid)
	if !size_ok do return false
	anchors := gui_editor_node_anchors(index)
	offsets := gui_editor_node_offsets(index)
	new_anchors, new_offsets, applied := gui_editor_apply_preset(
		anchors, offsets, preset, parent_w, parent_h,
	)
	if !applied do return false

	before := gui_editor_begin_edit()
	anchors_out := new_anchors
	offsets_out := new_offsets
	anchors_text := gui_editor_format_numbers(anchors_out[:], context.temp_allocator)
	offsets_text := gui_editor_format_numbers(offsets_out[:], context.temp_allocator)
	ok_a := gui_editor_doc_set_property(PANEL.selected_uid, GUI_EDITOR_PROP_ANCHORS, anchors_text)
	ok_o := gui_editor_doc_set_property(PANEL.selected_uid, GUI_EDITOR_PROP_OFFSETS, offsets_text)
	if !ok_a && !ok_o {
		delete(before, EXT.allocator)
		return false
	}
	_ = gui_editor_finish_edit(before, "Apply layout preset")
	gui_editor_preview_rebuild()
	gui_editor_inspector_rebuild()
	gui_editor_refresh_diagnostics()
	gui_editor_update_dirty()
	return true
}

@(private)
gui_editor_inspector_step :: proc() {
	if PANEL.inspector_column == 0 do return
	gui_editor_inspector_fit()
	if PANEL.doc_handle == 0 do return
	w := gw()
	if w == nil || EXT.ui_ctx == nil do return
	focused := gui_focused_widget()

	// Name field.
	if PANEL.name_box != 0 && focused != PANEL.name_box {
		buf: [128]u8
		text := gui_get_text_raw(PANEL.name_box, buf[:])
		trimmed := strings.trim_space(text)
		if trimmed != PANEL.inspector_name_initial {
			if len(trimmed) == 0 {
				gui_set_text(PANEL.name_box, PANEL.inspector_name_initial)
			} else if gui_editor_rename_primary(trimmed) {
				gui_editor_set_status("Renamed widget.")
				return
			} else {
				gui_set_text(PANEL.name_box, PANEL.inspector_name_initial)
				gui_editor_set_status("Could not rename the widget; the name is empty or already in use.")
			}
		} else if text != PANEL.inspector_name_initial {
			gui_set_text(PANEL.name_box, PANEL.inspector_name_initial)
		}
	}

	// Layout preset.
	if PANEL.preset_combo != 0 && PANEL.preset_last >= 0 {
		selected := CoreUI.ui_editor_get_combo(
			w, EXT.ui_ctx, PANEL.preset_combo, PANEL.preset_last,
		)
		if selected != PANEL.preset_last {
			PANEL.preset_last = selected
			if selected >= 0 && int(selected) < len(GUI_EDITOR_PRESET_NAMES) {
				preset := GUI_Editor_Layout_Preset(selected)
				if preset != .Custom {
					if gui_editor_apply_preset_selection(preset) {
						gui_editor_set_status(fmt.tprintf("Applied the %s layout preset.", GUI_EDITOR_PRESET_NAMES[selected]))
						return
					}
					gui_editor_set_status("Could not apply the layout preset.")
					return
				}
			}
		}
	}

	// Descriptor and custom fields.
	for i in 0 ..< len(PANEL.inspector_fields) {
		field := &PANEL.inspector_fields[i]
		if field.editor == 0 do continue

		if field.is_custom {
			if focused == field.editor do continue
			buf: [1024]u8
			text := strings.trim_space(gui_get_text_raw(field.editor, buf[:]))
			if text == field.initial_text do continue
			if len(text) == 0 {
				gui_set_text(field.editor, field.initial_text)
				gui_editor_set_status("A custom property value cannot be empty.")
				continue
			}
			before := gui_editor_begin_edit()
			ok := gui_editor_doc_set_property(
				PANEL.selected_uid, field.key, text,
			)
			if !ok {
				delete(before, EXT.allocator)
				gui_set_text(field.editor, field.initial_text)
				gui_editor_set_status("Could not update the custom property.")
				continue
			}
			status_text := fmt.tprintf("Updated %s.", field.key)
			_ = gui_editor_finish_edit(before, "Edit custom property")
			gui_editor_preview_rebuild()
			gui_editor_refresh_diagnostics()
			gui_editor_update_dirty()
			if len(field.initial_text) > 0 do delete(field.initial_text, EXT.allocator)
			field.initial_text = strings.clone(text, EXT.allocator)
			gui_editor_set_status(status_text)
			return
		}

		switch field.kind {
		case .Bool:
			checked := CoreUI.ui_editor_get_checked(
				w, EXT.ui_ctx, field.editor, field.initial_checked,
			)
			if checked != field.initial_checked {
				value := "false"
				if checked do value = "true"
				status_text := fmt.tprintf("Updated %s.", field.key)
				if gui_editor_apply_property_value(field.key, value, "Set property") {
					field.initial_checked = checked
					gui_editor_set_status(status_text)
				} else {
					CoreUI.ui_editor_set_checked(
						w, EXT.ui_ctx, field.editor, field.initial_checked,
					)
				}
				return
			}
		case .Enum:
			selected := CoreUI.ui_editor_get_combo(
				w, EXT.ui_ctx, field.editor, field.initial_selected,
			)
			if selected != field.initial_selected {
				if value, ok := gui_editor_enum_value(field.options, selected); ok {
					status_text := fmt.tprintf("Updated %s.", field.key)
					if gui_editor_apply_property_value(field.key, value, "Set property") {
						field.initial_selected = selected
						gui_editor_set_status(status_text)
					} else {
						CoreUI.ui_editor_set_combo(
							w, EXT.ui_ctx, field.editor, field.initial_selected,
						)
					}
				}
				return
			}
		case .String, .Multiline:
			if focused == field.editor do continue
			buf: [1024]u8
			text := gui_get_text_raw(field.editor, buf[:])
			if text == field.initial_text do continue
			status_text := fmt.tprintf("Updated %s.", field.key)
			encoded := gui_editor_value_for_edit(field.kind, text)
			if gui_editor_apply_property_value(
				field.key, encoded, "Set property", field.key == GUI_EDITOR_PROP_VARIATION,
			) {
				if len(field.initial_text) > 0 do delete(field.initial_text, EXT.allocator)
				field.initial_text = strings.clone(text, EXT.allocator)
				gui_editor_set_status(status_text)
			} else {
				gui_set_text(field.editor, field.initial_text)
			}
			return
		case .Int, .Float, .Vec2, .Vec3, .Vec4, .Colour:
			if focused == field.editor do continue
			buf: [1024]u8
			text := strings.trim_space(gui_get_text_raw(field.editor, buf[:]))
			if text == field.initial_text do continue
			if !gui_editor_value_valid(field.kind, text) {
				gui_set_text(field.editor, field.initial_text)
				gui_editor_set_status(fmt.tprintf("Invalid value for %s.", field.key))
				continue
			}
			status_text := fmt.tprintf("Updated %s.", field.key)
			if gui_editor_apply_property_value(field.key, text, "Set property") {
				if len(field.initial_text) > 0 do delete(field.initial_text, EXT.allocator)
				field.initial_text = strings.clone(text, EXT.allocator)
				gui_editor_set_status(status_text)
			} else {
				gui_set_text(field.editor, field.initial_text)
			}
			return
		}
	}
}

// --- inspector callbacks ----------------------------------------------------

@(private)
gui_inspector_reset_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	index := int(uintptr(user)) - 1
	if index < 0 || index >= len(PANEL.inspector_fields) do return
	field := PANEL.inspector_fields[index]
	if PANEL.doc_handle == 0 || PANEL.selected_uid == 0 do return

	before := gui_editor_begin_edit()
	ok := false
	label := "Reset property"
	if field.is_custom {
		ok = gui_editor_doc_remove_property(PANEL.selected_uid, field.key)
		label = "Remove custom property"
	} else {
		desc: CoreUI.UI_Scene_Property_Desc
		w := gw()
		if w != nil && w.scene_property_descriptor_by_key != nil &&
		   w.scene_property_descriptor_by_key(
			w.instance, EXT.ui_ctx, raw_data(field.key), u32(len(field.key)), &desc,
		) {
			default_text := gui_editor_ws(desc.default_value)
			if (desc.kind == .String || desc.kind == .Multiline) && len(default_text) == 0 {
				default_text = gui_editor_encode_string("", context.temp_allocator)
			}
			ok = gui_editor_doc_set_property(PANEL.selected_uid, field.key, default_text)
		}
	}
	if !ok {
		delete(before, EXT.allocator)
		gui_editor_set_status("Could not reset the property.")
		return
	}
	_ = gui_editor_finish_edit(before, label)
	gui_editor_preview_rebuild()
	gui_editor_inspector_rebuild()
	gui_editor_refresh_diagnostics()
	gui_editor_update_dirty()
	if field.is_custom {
		gui_editor_set_status("Removed the custom property.")
	} else {
		gui_editor_set_status("Reset the property.")
	}
}

@(private)
gui_inspector_add_prop_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if PANEL.prop_key_box == 0 || PANEL.prop_value_box == 0 || PANEL.selected_uid == 0 {
		return
	}
	key_buf: [128]u8
	value_buf: [1024]u8
	key := strings.trim_space(gui_get_text_raw(PANEL.prop_key_box, key_buf[:]))
	value := strings.trim_space(gui_get_text_raw(PANEL.prop_value_box, value_buf[:]))
	if len(key) == 0 || len(value) == 0 {
		gui_editor_set_status("Enter both a property key and a raw value.")
		return
	}
	for i in 0 ..< len(key) {
		if key[i] == ' ' || key[i] == '\t' || key[i] == '\r' || key[i] == '\n' ||
		   key[i] == '=' || key[i] == '[' || key[i] == ']' || key[i] == '"' ||
		   key[i] == '#' {
			gui_editor_set_status("Property keys cannot contain spaces, quotes or section characters.")
			return
		}
	}
	before := gui_editor_begin_edit()
	if !gui_editor_doc_set_property(PANEL.selected_uid, key, value) {
		delete(before, EXT.allocator)
		gui_editor_set_status("Could not add the custom property.")
		return
	}
	_ = gui_editor_finish_edit(before, "Add custom property")
	gui_editor_preview_rebuild()
	gui_editor_inspector_rebuild()
	gui_editor_refresh_diagnostics()
	gui_editor_update_dirty()
	gui_editor_set_status(fmt.tprintf("Added %s.", key))
}

@(private)
gui_inspector_add_connection_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if PANEL.conn_signal_box == 0 || PANEL.conn_from_box == 0 ||
	   PANEL.conn_to_box == 0 || PANEL.conn_method_box == 0 {
		return
	}
	signal_buf, from_buf, to_buf, method_buf: [128]u8
	signal_name := strings.trim_space(gui_get_text_raw(PANEL.conn_signal_box, signal_buf[:]))
	from_name := strings.trim_space(gui_get_text_raw(PANEL.conn_from_box, from_buf[:]))
	to_name := strings.trim_space(gui_get_text_raw(PANEL.conn_to_box, to_buf[:]))
	method_name := strings.trim_space(gui_get_text_raw(PANEL.conn_method_box, method_buf[:]))
	if len(signal_name) == 0 || len(from_name) == 0 ||
	   len(to_name) == 0 || len(method_name) == 0 {
		gui_editor_set_status("Enter a signal, source, target and method.")
		return
	}
	w := gw()
	if w == nil || w.scene_doc_add_connection == nil || PANEL.doc_handle == 0 do return
	before := gui_editor_begin_edit()
	ok := w.scene_doc_add_connection(
		w.instance, EXT.ui_ctx, PANEL.doc_handle,
		raw_data(signal_name), u32(len(signal_name)),
		raw_data(from_name), u32(len(from_name)),
		raw_data(to_name), u32(len(to_name)),
		raw_data(method_name), u32(len(method_name)),
	)
	if !ok {
		delete(before, EXT.allocator)
		gui_editor_set_status("Could not add the signal connection.")
		return
	}
	_ = gui_editor_finish_edit(before, "Add signal connection")
	gui_editor_rebuild_ui()
	gui_editor_set_status("Added the signal connection.")
}

@(private)
gui_inspector_remove_connection_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	index := int(uintptr(user)) - 1
	if index < 0 do return
	w := gw()
	if w == nil || w.scene_doc_remove_connection == nil || PANEL.doc_handle == 0 do return
	before := gui_editor_begin_edit()
	if !w.scene_doc_remove_connection(w.instance, EXT.ui_ctx, PANEL.doc_handle, u32(index)) {
		delete(before, EXT.allocator)
		gui_editor_set_status("Could not remove the signal connection.")
		return
	}
	_ = gui_editor_finish_edit(before, "Remove signal connection")
	gui_editor_rebuild_ui()
	gui_editor_set_status("Removed the signal connection.")
}
