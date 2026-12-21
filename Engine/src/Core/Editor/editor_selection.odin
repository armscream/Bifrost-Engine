// Engine/src/Core/Editor/editor_selection.odin
//
// Shared selection-list helpers for extension-owned authoring objects. They
// avoid per-extension copies of add/clear/find/has/prune/set/toggle.
package Editor

import "core:mem"

Editor_Selection_Valid :: proc(id: Level_Object_ID) -> bool

editor_selection_ensure :: proc(ids: ^[dynamic]Level_Object_ID, allocator: mem.Allocator) {
	if ids^ == nil do ids^ = make([dynamic]Level_Object_ID, 0, 8, allocator)
}

editor_selection_clear :: proc(ids: ^[dynamic]Level_Object_ID, primary: ^Level_Object_ID) {
	clear(ids)
	primary^ = LEVEL_OBJECT_ID_INVALID
}

editor_selection_clear_primary :: proc(primary: ^Level_Object_ID) {
	primary^ = LEVEL_OBJECT_ID_INVALID
}

editor_selection_find :: proc(ids: []Level_Object_ID, id: Level_Object_ID) -> int {
	for existing, i in ids {
		if existing == id do return i
	}
	return -1
}

editor_selection_has :: proc(ids: []Level_Object_ID, id: Level_Object_ID) -> bool {
	return id != LEVEL_OBJECT_ID_INVALID && editor_selection_find(ids, id) >= 0
}

editor_selection_add :: proc(
	ids: ^[dynamic]Level_Object_ID,
	primary: ^Level_Object_ID,
	id: Level_Object_ID,
	valid: Editor_Selection_Valid,
	allocator: mem.Allocator,
) -> bool {
	if id == LEVEL_OBJECT_ID_INVALID || valid == nil || !valid(id) do return false
	editor_selection_ensure(ids, allocator)
	if !editor_selection_has(ids^[:], id) do append(ids, id)
	primary^ = id
	return true
}

editor_selection_set :: proc(
	ids: ^[dynamic]Level_Object_ID,
	primary: ^Level_Object_ID,
	id: Level_Object_ID,
	valid: Editor_Selection_Valid,
	allocator: mem.Allocator,
) -> bool {
	if id == LEVEL_OBJECT_ID_INVALID || valid == nil || !valid(id) {
		editor_selection_clear(ids, primary)
		return false
	}
	editor_selection_ensure(ids, allocator)
	clear(ids)
	append(ids, id)
	primary^ = id
	return true
}

editor_selection_toggle :: proc(
	ids: ^[dynamic]Level_Object_ID,
	primary: ^Level_Object_ID,
	id: Level_Object_ID,
	valid: Editor_Selection_Valid,
	allocator: mem.Allocator,
) -> bool {
	if id == LEVEL_OBJECT_ID_INVALID || valid == nil do return false
	if index := editor_selection_find(ids^[:], id); index >= 0 {
		ordered_remove(ids, index)
		if primary^ == id {
			if len(ids^) > 0 {
				primary^ = ids[len(ids^) - 1]
			} else {
				primary^ = LEVEL_OBJECT_ID_INVALID
			}
		}
		return primary^ == id
	}
	return editor_selection_add(ids, primary, id, valid, allocator)
}

editor_selection_prune :: proc(
	ids: ^[dynamic]Level_Object_ID,
	primary: ^Level_Object_ID,
	valid: Editor_Selection_Valid,
) {
	if valid == nil do return
	for i := len(ids^) - 1; i >= 0; i -= 1 {
		if !valid(ids^[i]) do ordered_remove(ids, i)
	}
	if primary^ != LEVEL_OBJECT_ID_INVALID && !valid(primary^) {
		primary^ = LEVEL_OBJECT_ID_INVALID
	}
	if primary^ == LEVEL_OBJECT_ID_INVALID && len(ids^) > 0 {
		primary^ = ids[len(ids^) - 1]
	}
}

editor_selection_set_primary :: proc(
	primary: ^Level_Object_ID,
	id: Level_Object_ID,
	valid: Editor_Selection_Valid,
) -> bool {
	if id == LEVEL_OBJECT_ID_INVALID || valid == nil || !valid(id) {
		primary^ = LEVEL_OBJECT_ID_INVALID
		return false
	}
	primary^ = id
	return true
}

editor_selection_prune_primary :: proc(
	primary: ^Level_Object_ID,
	valid: Editor_Selection_Valid,
) {
	if primary^ == LEVEL_OBJECT_ID_INVALID || valid == nil do return
	if !valid(primary^) do primary^ = LEVEL_OBJECT_ID_INVALID
}
