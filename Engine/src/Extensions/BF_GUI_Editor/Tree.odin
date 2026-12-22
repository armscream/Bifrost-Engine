// Engine/src/Extensions/BF_GUI_Editor/Tree.odin
//
// Hierarchy tree: rebuilds rows from the canonical Scene_Doc, mirrors the
// canvas selection, handles right-click context actions and drag-reparenting.
package BF_GUI_Editor

import "base:runtime"
import "core:fmt"
import "core:strings"

import CoreUI "../../Core/UI"

@(private)
gui_editor_tree_clear_labels :: proc() {
	// Tree items borrow their labels, so clear the rows before freeing them.
	if PANEL.tree != 0 && gui_widget_alive(PANEL.tree) do gui_tree_clear(PANEL.tree)
	for label in PANEL.tree_labels {
		if len(label) > 0 do delete(label, EXT.allocator)
	}
	clear(&PANEL.tree_labels)
	clear(&PANEL.tree_uids)
	PANEL.tree_last_selected = -1
}

@(private)
gui_editor_tree_drag_cancel :: proc() {
	if len(PANEL.tree_drag_before) > 0 {
		delete(PANEL.tree_drag_before, EXT.allocator)
		PANEL.tree_drag_before = ""
	}
	PANEL.tree_drag_uid = 0
	PANEL.tree_drag_hover_uid = 0
	PANEL.tree_dragging = false
}

@(private)
gui_editor_tree_label :: proc(info: CoreUI.UI_Scene_Node_Info) -> string {
	name := string(info.name.ptr[:info.name.len])
	variation := string(info.variation.ptr[:info.variation.len])
	if info.skipped {
		if len(variation) > 0 {
			return fmt.aprintf("%s [%s] (skipped)", name, variation, allocator = EXT.allocator)
		}
		return fmt.aprintf("%s (skipped)", name, allocator = EXT.allocator)
	}
	if len(variation) > 0 {
		return fmt.aprintf("%s [%s]", name, variation, allocator = EXT.allocator)
	}
	return strings.clone(name, EXT.allocator)
}

@(private)
gui_editor_tree_rebuild :: proc() {
	if PANEL.tree == 0 do return
	gui_tree_clear(PANEL.tree)
	gui_editor_tree_clear_labels()
	count := gui_editor_node_count()
	if count == 0 do return

	info_array := make([]CoreUI.UI_Scene_Node_Info, count, context.temp_allocator)
	for i in 0 ..< count {
		info, ok := gui_editor_node_info(i)
		if ok do info_array[i] = info
	}

	// Resolve parent indices by name (first matching node owns the name).
	parent_idx := make([]int, count, context.temp_allocator)
	for i in 0 ..< count {
		info := info_array[i]
		parent_idx[i] = -1
		parent_name := string(info.parent.ptr[:info.parent.len])
		if len(parent_name) == 0 do continue
		for j in 0 ..< count {
			if j == i do continue
			name := string(info_array[j].name.ptr[:info_array[j].name.len])
			if name == parent_name {
				parent_idx[i] = j
				break
			}
		}
	}

	// Build a CSR child list in document order.
	child_count := make([]int, count, context.temp_allocator)
	for i in 0 ..< count {
		p := parent_idx[i]
		if p >= 0 do child_count[p] += 1
	}
	child_start := make([]int, count + 1, context.temp_allocator)
	for i in 0 ..< count {
		child_start[i + 1] = child_start[i] + child_count[i]
	}
	child_fill := make([]int, count, context.temp_allocator)
	copy(child_fill, child_start[:count])
	children := make([]int, child_start[count], context.temp_allocator)
	for i in 0 ..< count {
		p := parent_idx[i]
		if p >= 0 {
			children[child_fill[p]] = i
			child_fill[p] += 1
		}
	}

	visited := make([]bool, count, context.temp_allocator)
	stack_nodes := make([dynamic]int, 0, count, context.temp_allocator)
	stack_parents := make([dynamic]i32, 0, count, context.temp_allocator)

	// Push roots in reverse so popping preserves document order.
	for i := count - 1; i >= 0; i -= 1 {
		if parent_idx[i] < 0 {
			append(&stack_nodes, i)
			append(&stack_parents, -1)
		}
	}

	outer: for {
		for len(stack_nodes) > 0 {
			idx := stack_nodes[len(stack_nodes) - 1]
			resize(&stack_nodes, len(stack_nodes) - 1)
			parent_row := stack_parents[len(stack_parents) - 1]
			resize(&stack_parents, len(stack_parents) - 1)
			if visited[idx] do continue
			visited[idx] = true

			info := info_array[idx]
			label := gui_editor_tree_label(info)
			append(&PANEL.tree_labels, label)
			append(&PANEL.tree_uids, info.uid)
			row := gui_tree_add(PANEL.tree, label, parent_row)
			if row < 0 do row = i32(len(PANEL.tree_uids) - 1)

			start := child_start[idx]
			end := start + child_count[idx]
			for k := end - 1; k >= start; k -= 1 {
				child := children[k]
				if !visited[child] {
					append(&stack_nodes, child)
					append(&stack_parents, row)
				}
			}
		}
		next := -1
		for i in 0 ..< count {
			if !visited[i] {
				next = i
				break
			}
		}
		if next < 0 do break outer
		append(&stack_nodes, next)
		append(&stack_parents, -1)
	}

	gui_editor_tree_sync_selection()
}

@(private)
gui_editor_tree_sync_selection :: proc() {
	if PANEL.tree == 0 do return
	row := i32(-1)
	if PANEL.selected_uid != 0 {
		for uid, i in PANEL.tree_uids {
			if uid == PANEL.selected_uid {
				row = i32(i)
				break
			}
		}
	}
	gui_tree_set_selected(PANEL.tree, row)
	PANEL.tree_last_selected = row
}

@(private)
gui_editor_tree_range_select :: proc(end_row: i32) {
	len_uids := len(PANEL.tree_uids)
	selected_row := -1
	if PANEL.selected_uid != 0 {
		for uid, i in PANEL.tree_uids {
			if uid == PANEL.selected_uid {
				selected_row = i
				break
			}
		}
	}
	end := int(end_row)
	if selected_row < 0 || selected_row >= len_uids {
		if end >= 0 && end < len_uids do gui_editor_selection_set_single(PANEL.tree_uids[end])
		return
	}
	lo := min(selected_row, end)
	hi := max(selected_row, end)
	uids := make([]u64, hi - lo + 1, context.temp_allocator)
	for i in lo ..= hi {
		uids[i - lo] = PANEL.tree_uids[i]
	}
	primary := PANEL.tree_uids[end]
	gui_editor_selection_set_list(uids, primary)
}

@(private)
gui_editor_uid_is_descendant :: proc(ancestor_uid, uid: u64) -> bool {
	if ancestor_uid == 0 || uid == 0 do return false
	cur := uid
	for steps in 0 ..< 1024 {
		index := gui_editor_find_node_index(cur)
		info, ok := gui_editor_node_info(index)
		if !ok || info.parent.len == 0 do return false
		parent_uid := gui_editor_parent_uid(index, info)
		if parent_uid == 0 do return false
		if parent_uid == ancestor_uid do return true
		cur = parent_uid
	}
	return false
}

@(private)
gui_editor_tree_row_at :: proc(x, y: f32) -> i32 {
	// CalcUI's own tree hit-testing compares the pointer against w.rect in the
	// same window-local space, so the pointer coordinates pass straight through.
	return gui_tree_item_at_point(PANEL.tree, x, y)
}

@(private)
gui_editor_tree_step :: proc() {
	if PANEL.tree == 0 do return
	ptr := gui_pointer_state()

	// Mirror the tree widget's own selection into the editor selection.
	sel := gui_tree_selected(PANEL.tree)
	if sel != PANEL.tree_last_selected {
		PANEL.tree_last_selected = sel
		if sel >= 0 && int(sel) < len(PANEL.tree_uids) {
			uid := PANEL.tree_uids[sel]
			mods: u32 = 0
			if ptr.known do mods = ptr.mods
			ctrl := (mods & CoreUI.UI_MOD_CTRL) != 0
			shift := (mods & CoreUI.UI_MOD_SHIFT) != 0
			if ctrl {
				gui_editor_selection_toggle(uid)
			} else if shift {
				gui_editor_tree_range_select(sel)
			} else {
				gui_editor_selection_set_single(uid)
			}
			gui_editor_selection_changed()
		}
	}

	if !ptr.known do return

	// Right click opens the context menu on the row under the pointer.
	if ptr.right_pressed {
		tree_rect, ok := gui_widget_global_rect(PANEL.tree)
		if ok && gui_editor_pointer_in_rect(tree_rect, ptr.x, ptr.y) {
			row := gui_editor_tree_row_at(ptr.x, ptr.y)
			target: u64 = 0
			if row >= 0 && int(row) < len(PANEL.tree_uids) {
				target = PANEL.tree_uids[row]
			}
			if target != 0 && !gui_editor_selection_has(target) {
				gui_editor_selection_set_single(target)
				gui_editor_selection_changed()
			} else if target != 0 {
				PANEL.selected_uid = target
				gui_editor_selection_changed()
			}
			context_target := target
			if context_target == 0 do context_target = PANEL.selected_uid
			if context_target == 0 do context_target = gui_editor_root_uid()
			gui_editor_context_open(ptr.x, ptr.y, context_target)
		}
	}

	// Left drag in the tree reparents a node.
	if ptr.pressed && !ptr.right_pressed && !ptr.right_down && PANEL.mode == .Design &&
	   PANEL.tree_drag_uid == 0 && !PANEL.tree_dragging {
		tree_rect, ok := gui_widget_global_rect(PANEL.tree)
		if ok && gui_editor_pointer_in_rect(tree_rect, ptr.x, ptr.y) {
			row := gui_editor_tree_row_at(ptr.x, ptr.y)
			if row >= 0 && int(row) < len(PANEL.tree_uids) {
				PANEL.tree_drag_uid = PANEL.tree_uids[row]
				PANEL.tree_drag_start = {ptr.x, ptr.y}
				PANEL.tree_dragging = false
				PANEL.tree_drag_hover_uid = 0
			}
		}
	}

	if PANEL.tree_drag_uid != 0 {
		if !ptr.down || ptr.released {
			uid := PANEL.tree_drag_uid
			target := PANEL.tree_drag_hover_uid
			dragging := PANEL.tree_dragging
			before := PANEL.tree_drag_before
			PANEL.tree_drag_before = ""
			gui_editor_tree_drag_cancel()

			if dragging && target != 0 && target != uid && len(before) > 0 {
				old_path := gui_editor_node_path_owned(gui_editor_find_node_index(uid))
				w := gw()
				reparented := false
				if w != nil && w.scene_doc_reparent_node != nil {
					reparented = w.scene_doc_reparent_node(
						w.instance, EXT.ui_ctx, PANEL.doc_handle, uid, target,
					)
				}
				if reparented {
					new_path := gui_editor_node_path_owned(gui_editor_find_node_index(uid))
					_ = gui_editor_undo_push(before, "Reparent widget", new_path, old_path)
					delete(before, EXT.allocator)
					gui_editor_selection_set_single(uid)
					gui_editor_rebuild_ui()
					gui_editor_set_status("Reparented widget.")
				} else {
					delete(before, EXT.allocator)
					gui_editor_set_status("Cannot reparent the widget there.")
				}
			} else if len(before) > 0 {
				delete(before, EXT.allocator)
			}
		} else {
			dx := ptr.x - PANEL.tree_drag_start[0]
			dy := ptr.y - PANEL.tree_drag_start[1]
			if !PANEL.tree_dragging &&
			   abs(dx) + abs(dy) >= GUI_EDITOR_DRAG_THRESHOLD {
				PANEL.tree_dragging = true
				PANEL.tree_drag_before = gui_editor_doc_text(EXT.allocator)
			}
			if PANEL.tree_dragging {
				hover: u64 = 0
				row := gui_editor_tree_row_at(ptr.x, ptr.y)
				if row >= 0 && int(row) < len(PANEL.tree_uids) {
					candidate := PANEL.tree_uids[row]
					if candidate != PANEL.tree_drag_uid &&
					   !gui_editor_uid_is_descendant(PANEL.tree_drag_uid, candidate) {
						hover = candidate
					}
				}
				PANEL.tree_drag_hover_uid = hover
				if hover != 0 {
					drag_row := -1
					for uid, i in PANEL.tree_uids {
						if uid == PANEL.tree_drag_uid {
							drag_row = i
							break
						}
					}
					if drag_row >= 0 {
						gui_editor_set_status(fmt.tprintf(
							"Reparent %s under %s.",
							PANEL.tree_labels[drag_row], PANEL.tree_labels[row],
						))
					}
				} else {
					gui_editor_set_status("Drag onto another widget to reparent.")
				}
			}
		}
	}
}

// --- context menu -----------------------------------------------------------

@(private)
gui_editor_menu_item :: proc(text: string, disabled: bool) -> CoreUI.UI_Menu_Item {
	flags: u32 = 0
	if disabled do flags = CoreUI.UI_MENU_ITEM_DISABLED
	return CoreUI.UI_Menu_Item {
		text     = raw_data(text),
		text_len = u32(len(text)),
		flags    = flags,
	}
}

@(private)
gui_editor_context_open :: proc(x, y: f32, target_uid: u64) {
	if PANEL.context_menu == 0 do return
	w := gw()
	if w == nil || w.context_menu_set_items == nil || w.context_menu_open == nil do return
	PANEL.context_uid = target_uid

	target_index := gui_editor_find_node_index(target_uid)
	target_info, target_ok := gui_editor_node_info(target_index)
	target_is_root := target_ok && target_info.parent.len == 0

	has_non_root_selection := false
	for uid in PANEL.selection {
		index := gui_editor_find_node_index(uid)
		info, ok := gui_editor_node_info(index)
		if ok && info.parent.len > 0 {
			has_non_root_selection = true
			break
		}
	}

	items := [GUI_EDITOR_CONTEXT_ACTION_COUNT]CoreUI.UI_Menu_Item {
		gui_editor_menu_item("Duplicate", !has_non_root_selection),
		gui_editor_menu_item("Delete", !has_non_root_selection),
		gui_editor_menu_item("Move Up", target_is_root),
		gui_editor_menu_item("Move Down", target_is_root),
		gui_editor_menu_item("Add Panel", target_uid == 0),
		gui_editor_menu_item("Add Label", target_uid == 0),
		gui_editor_menu_item("Add Button", target_uid == 0),
	}
	w.context_menu_set_items(w.instance, EXT.ui_ctx, PANEL.context_menu, &items[0], u32(len(items)))
	w.context_menu_open(w.instance, EXT.ui_ctx, PANEL.context_menu, x, y)
}

@(private)
gui_editor_context_selected :: proc "c" (user: rawptr, widget: u64, index: i32) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if index < 0 || int(index) >= GUI_EDITOR_CONTEXT_ACTION_COUNT do return
	action := GUI_Editor_Context_Action(index)
	switch action {
	case .Duplicate:
		gui_editor_duplicate_selection()
	case .Delete:
		gui_editor_delete_selection()
	case .Move_Up:
		gui_editor_move_selection(-1)
	case .Move_Down:
		gui_editor_move_selection(1)
	case .Add_Panel:
		gui_editor_add_widget("Panel", PANEL.context_uid)
	case .Add_Label:
		gui_editor_add_widget("Label", PANEL.context_uid)
	case .Add_Button:
		gui_editor_add_widget("Button", PANEL.context_uid)
	}
	if PANEL.context_menu != 0 {
		w := gw()
		if w != nil && w.context_menu_close != nil && EXT.ui_ctx != nil {
			w.context_menu_close(w.instance, EXT.ui_ctx, PANEL.context_menu)
		}
	}
}
