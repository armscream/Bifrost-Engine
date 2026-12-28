// Engine/src/Extensions/BF_GUI_Editor/Mod.odin
//
// CalcUI scene editor for BF_Editor. The panel edits a canonical Scene_Doc
// through the BF_UI scene-document service, with a live preview, hierarchy
// tree, data-driven inspector, declarative signal connections and host undo.
package BF_GUI_Editor

import "base:runtime"
import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version    = Core.LIB_API_VERSION,
	name           = "BF_GUI_Editor",
	version        = Core.Version{0, 1, 0},
	author         = "armscream",
	description    = "CalcUI scene authoring panel for BF_Editor.",
	component_kind = .Extension,
	type           = .Editor,
	flags          = {.Editor_Only},
	capabilities   = {.Editor},
	dependencies   = {
		{
			name            = "BF_Editor",
			min_version     = Core.Version{0, 2, 0},
			max_version     = Core.Version{9, 9, 9},
			has_min_version = true,
			has_max_version = true,
			optional        = false,
		},
		{
			name            = "BF_UI",
			min_version     = Core.Version{0, 2, 0},
			max_version     = Core.Version{9, 9, 9},
			has_min_version = true,
			has_max_version = true,
			optional        = false,
		},
	},
	dependency_count = 2,
}
// === END MODULE_IDENTITY ===

@(private)
Target_Decl :: CoreEditor.Target_Decl

// === TARGETS (parsed by rbs) ===
TARGETS := [?]Target_Decl {
	{
		module          = "BF_Editor",
		min_version     = Core.Version{0, 2, 0},
		max_version     = Core.Version{9, 9, 9},
		has_min_version = true,
		has_max_version = true,
	},
}
// === END TARGETS ===

MODULE_API := Core.LIB_API {
	descriptor = IDENTITY,
	load       = module_load,
	register   = module_register,
	activate   = module_activate,
	deactivate = module_deactivate,
	unload     = module_unload,
}

when #config(BUILDING_BF_GUI_EDITOR_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

GUI_EDITOR_MIN_WIDTH :: f32(480)

GUI_Editor_Hotkey_Action :: enum u8 {
	Toggle_Play,
	New_Scene,
	Open_Scene,
	Save_Scene,
	Save_Scene_As,
	Undo,
	Redo,
	Duplicate,
	Delete,
	Fit,
}

@(private)
GUI_EDITOR_HOTKEY_DEFS := [?]struct {
	key, label, default_spec: string,
	action:                   GUI_Editor_Hotkey_Action,
} {
	{
		"gui_editor_play", "UI Editor: Toggle Play mode", "F5",
		.Toggle_Play,
	},
	{
		"gui_editor_new", "UI Editor: New scene", "Ctrl+Alt+N",
		.New_Scene,
	},
	{
		"gui_editor_open", "UI Editor: Open scene", "Ctrl+Alt+O",
		.Open_Scene,
	},
	{
		"gui_editor_save", "UI Editor: Save scene", "Ctrl+Alt+S",
		.Save_Scene,
	},
	{
		"gui_editor_save_as", "UI Editor: Save scene as", "Ctrl+Alt+Shift+S",
		.Save_Scene_As,
	},
	{
		"gui_editor_undo", "UI Editor: Undo scene edit", "Ctrl+Alt+Z",
		.Undo,
	},
	{
		"gui_editor_redo", "UI Editor: Redo scene edit", "Ctrl+Alt+Y",
		.Redo,
	},
	{
		"gui_editor_duplicate", "UI Editor: Duplicate widgets", "Ctrl+Alt+D",
		.Duplicate,
	},
	{
		"gui_editor_delete", "UI Editor: Delete widgets", "Ctrl+Alt+Delete",
		.Delete,
	},
	{
		"gui_editor_fit", "UI Editor: Fit stage", "Ctrl+Alt+F",
		.Fit,
	},
}

EXT_STATE :: struct {
	allocator: mem.Allocator,
	settings:  ^Core.Project_Settings,
	services:  ^Core.Service_Registry,
	widgets:   ^CoreUI.UI_Widget_Service,
	ui:        ^CoreUI.UI_Service,
	dialogs:   ^CoreEditor.File_Dialog_Service_ABI,
	ep:        ^CoreEditor.Editor_Extension_Point,
	ui_ctx:    rawptr,

	active:              bool,
	step_registered:     bool,
	hotkeys_registered:  bool,
	dialog_open_registered: bool,
	dialog_save_registered: bool,
	cancel_registered:   bool,
	asset_open_registered: bool,
	pending_open:        string, // owned; opened once the panel is built
}

EXT := EXT_STATE{}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.allocator = context.allocator
	EXT.pending_open = ""
	log.info("[BF_GUI_Editor] loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	EXT.settings = Core.project_settings_from_lib(ctx)
	reg := CoreEditor.editor_service_registry(ctx)
	EXT.services = reg
	if reg != nil do Core.engine_sdk_bind_registry(reg)
	if reg != nil {
		EXT.widgets = cast(^CoreUI.UI_Widget_Service)CoreEditor.editor_find_service(
			reg, CoreUI.UI_WIDGET_SERVICE_NAME,
		)
		EXT.ui = cast(^CoreUI.UI_Service)CoreEditor.editor_find_service(
			reg, CoreUI.UI_SERVICE_NAME,
		)
		EXT.dialogs = cast(^CoreEditor.File_Dialog_Service_ABI)CoreEditor.editor_find_service(
			reg, CoreEditor.FILE_DIALOG_SERVICE_NAME,
		)
		EXT.ep = cast(^CoreEditor.Editor_Extension_Point)CoreEditor.editor_find_service(
			reg, CoreEditor.EDITOR_EXTENSION_POINT_SERVICE_NAME,
		)
	}
	if EXT.ep != nil && EXT.ep.api_version >= 32 && EXT.ep.add_step != nil {
		if !EXT.ep.add_step(EXT.ep, rawptr(&EXT), gui_editor_step) {
			log.warn("[BF_GUI_Editor] failed to register the editor step")
			return false
		}
		EXT.step_registered = true
	}
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.active = true
	if EXT.ep == nil {
		log.warn("[BF_GUI_Editor] editor extension point not found; UI Editor is disabled")
		return true
	}
	if CoreEditor.editor_add_tool(
		EXT.ep,
		GUI_EDITOR_TOOL_KEY, GUI_EDITOR_TITLE, GUI_EDITOR_TITLE,
		.Center, false, GUI_EDITOR_MIN_WIDTH,
		gui_editor_build, rawptr(&EXT),
	) == 0 {
		log.warn("[BF_GUI_Editor] failed to register the UI Editor panel")
	}
	gui_editor_register_dock_pages()
	gui_editor_register_workspace()
	EXT.dialog_open_registered = gui_editor_add_dialog(
		GUI_EDITOR_DIALOG_OPEN, gui_editor_open_dialog_result,
	)
	EXT.dialog_save_registered = gui_editor_add_dialog(
		GUI_EDITOR_DIALOG_SAVE, gui_editor_save_dialog_result,
	)
	gui_editor_register_cancel_handler()
	gui_editor_register_asset_open_handler()
	gui_editor_register_hotkeys()
	log.info("[BF_GUI_Editor] activate: done")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	EXT.active = false
	gui_editor_unregister_hotkeys()
	gui_editor_remove_dialog(GUI_EDITOR_DIALOG_OPEN, &EXT.dialog_open_registered)
	gui_editor_remove_dialog(GUI_EDITOR_DIALOG_SAVE, &EXT.dialog_save_registered)
	gui_editor_clear_cancel_handler()
	gui_editor_clear_asset_open_handler()
	// BF_Editor deactivates after this extension and destroys the shared
	// BF_UI context, so every widget/document release must happen here while
	// the context is still alive. module_unload runs later and must not
	// touch it.
	gui_editor_panel_unload()
	EXT.ui_ctx = nil
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	EXT.active = false
	if EXT.ep != nil && EXT.ep.remove_step != nil && EXT.step_registered {
		_ = EXT.ep.remove_step(EXT.ep, rawptr(&EXT))
		EXT.step_registered = false
	}
	gui_editor_unregister_hotkeys()
	gui_editor_remove_dialog(GUI_EDITOR_DIALOG_OPEN, &EXT.dialog_open_registered)
	gui_editor_remove_dialog(GUI_EDITOR_DIALOG_SAVE, &EXT.dialog_save_registered)
	gui_editor_clear_cancel_handler()
	gui_editor_clear_asset_open_handler()
	if len(EXT.pending_open) > 0 {
		delete(EXT.pending_open, EXT.allocator)
		EXT.pending_open = ""
	}
	gui_editor_panel_unload()
	EXT = {}
	log.info("[BF_GUI_Editor] unloaded")
}

// --- editor-extension point registration ------------------------------------

@(private)
gui_editor_register_dock_pages :: proc() {
	ep := EXT.ep
	if ep == nil || ep.api_version < 25 || ep.add_tool_tab == nil do return
	hierarchy := CoreEditor.Editor_Tool_Tab_Desc {
		host_key = CoreEditor.editor_string(GUI_EDITOR_HOST_KEY),
		key      = CoreEditor.editor_string(GUI_EDITOR_HIERARCHY_KEY),
		title    = CoreEditor.editor_string("UI Hierarchy"),
		build    = gui_editor_build_hierarchy,
		user     = rawptr(&EXT),
	}
	if ep.add_tool_tab(ep, &hierarchy) == 0 {
		log.warn("[BF_GUI_Editor] failed to register the UI Hierarchy page")
	}
	inspector := CoreEditor.Editor_Tool_Tab_Desc {
		host_key = CoreEditor.editor_string(GUI_EDITOR_INSPECTOR_HOST),
		key      = CoreEditor.editor_string(GUI_EDITOR_INSPECTOR_KEY),
		title    = CoreEditor.editor_string("UI"),
		build    = gui_editor_build_inspector,
		user     = rawptr(&EXT),
	}
	if ep.add_tool_tab(ep, &inspector) == 0 {
		log.warn("[BF_GUI_Editor] failed to register the UI Inspector page")
	}
}

@(private)
gui_editor_register_workspace :: proc() {
	if EXT.ep == nil do return
	triggers := [?]CoreEditor.Editor_Tab_Ref {
		CoreEditor.editor_tab_ref(CoreEditor.EDITOR_TAB_HOST_VIEWPORT, GUI_EDITOR_TOOL_KEY),
		CoreEditor.editor_tab_ref(GUI_EDITOR_HOST_KEY, GUI_EDITOR_HIERARCHY_KEY),
		CoreEditor.editor_tab_ref(CoreEditor.EDITOR_TAB_HOST_INSPECTOR, GUI_EDITOR_INSPECTOR_KEY),
	}
	side_tabs := [?]CoreEditor.Editor_Tab_Ref {
		CoreEditor.editor_tab_ref(GUI_EDITOR_HOST_KEY, GUI_EDITOR_HIERARCHY_KEY),
		CoreEditor.editor_tab_ref(CoreEditor.EDITOR_TAB_HOST_INSPECTOR, GUI_EDITOR_INSPECTOR_KEY),
	}
	viewports := [?]string{GUI_EDITOR_TOOL_KEY}
	_ = CoreEditor.editor_add_workspace(EXT.ep, triggers[:], viewports[:], side_tabs[:])
}

@(private)
gui_editor_add_dialog :: proc(
	key: string,
	callback: CoreEditor.Editor_Dialog_Callback,
) -> bool {
	if EXT.ep == nil || EXT.ep.add_dialog_handler == nil do return false
	return EXT.ep.add_dialog_handler(
		EXT.ep, CoreEditor.editor_dialog_id(key), callback, rawptr(&EXT),
	)
}

@(private)
gui_editor_remove_dialog :: proc(key: string, registered: ^bool) {
	if registered^ && EXT.ep != nil && EXT.ep.remove_dialog_handler != nil {
		EXT.ep.remove_dialog_handler(EXT.ep, CoreEditor.editor_dialog_id(key))
	}
	registered^ = false
}

@(private)
gui_editor_register_cancel_handler :: proc() {
	if EXT.cancel_registered || EXT.ep == nil do return
	if EXT.ep.api_version < 18 || EXT.ep.set_cancel_handler == nil do return
	if EXT.ep.set_cancel_handler(EXT.ep, rawptr(&EXT), gui_editor_cancel_action) {
		EXT.cancel_registered = true
	}
}

@(private)
gui_editor_clear_cancel_handler :: proc() {
	if EXT.cancel_registered && EXT.ep != nil && EXT.ep.set_cancel_handler != nil {
		_ = EXT.ep.set_cancel_handler(EXT.ep, rawptr(&EXT), nil)
	}
	EXT.cancel_registered = false
}

@(private)
gui_editor_register_asset_open_handler :: proc() {
	if EXT.asset_open_registered || EXT.ep == nil do return
	if EXT.ep.api_version < 30 || EXT.ep.set_asset_open_handler == nil do return
	if EXT.ep.set_asset_open_handler(EXT.ep, rawptr(&EXT), gui_editor_asset_open) {
		EXT.asset_open_registered = true
	}
}

@(private)
gui_editor_clear_asset_open_handler :: proc() {
	if EXT.asset_open_registered && EXT.ep != nil && EXT.ep.set_asset_open_handler != nil {
		_ = EXT.ep.set_asset_open_handler(EXT.ep, rawptr(&EXT), nil)
	}
	EXT.asset_open_registered = false
}

@(private)
gui_editor_hotkey_action :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	action := GUI_Editor_Hotkey_Action(uintptr(user))
	switch action {
	case .Toggle_Play:
		gui_editor_toggle_play_mode()
	case .New_Scene:
		gui_editor_new_scene()
	case .Open_Scene:
		gui_editor_request_file(.Open)
	case .Save_Scene:
		if len(PANEL.path) > 0 {
			_ = gui_editor_save_to_path(PANEL.path)
		} else {
			gui_editor_request_file(.Save)
		}
	case .Save_Scene_As:
		gui_editor_request_file(.Save)
	case .Undo:
		ep := EXT.ep
		if ep == nil || ep.edit_undo == nil || !ep.edit_undo(ep.instance) {
			gui_editor_set_status("Nothing to undo.")
		}
	case .Redo:
		ep := EXT.ep
		if ep == nil || ep.edit_redo == nil || !ep.edit_redo(ep.instance) {
			gui_editor_set_status("Nothing to redo.")
		}
	case .Duplicate:
		gui_editor_duplicate_selection()
	case .Delete:
		gui_editor_delete_selection()
	case .Fit:
		PANEL.pan = {0, 0}
		PANEL.zoom_auto = true
		gui_editor_stage_placement_invalidate()
		gui_editor_stage_place()
		gui_editor_set_status("Fitted the stage to the viewport.")
	}
}

@(private)
gui_editor_register_hotkeys :: proc() {
	if EXT.hotkeys_registered || EXT.ep == nil || EXT.ep.add_hotkey == nil do return
	for def in GUI_EDITOR_HOTKEY_DEFS {
		_ = EXT.ep.add_hotkey(
			EXT.ep,
			CoreEditor.editor_string(def.key),
			CoreEditor.editor_string(def.label),
			CoreEditor.editor_string(def.default_spec),
			gui_editor_hotkey_action,
			rawptr(uintptr(def.action)),
		)
	}
	EXT.hotkeys_registered = true
}

@(private)
gui_editor_unregister_hotkeys :: proc() {
	if !EXT.hotkeys_registered do return
	if EXT.ep != nil && EXT.ep.remove_hotkey != nil {
		for def in GUI_EDITOR_HOTKEY_DEFS {
			EXT.ep.remove_hotkey(EXT.ep, CoreEditor.editor_string(def.key))
		}
	}
	EXT.hotkeys_registered = false
}

// --- cancel and asset open --------------------------------------------------

@(private)
gui_editor_cancel_action :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	_ = user
	if !PANEL.ready do return
	if PANEL.drag.armed || PANEL.drag.active {
		gui_editor_drag_cancel_and_restore()
		gui_editor_set_status("Edit cancelled.")
		return
	}
	if PANEL.tree_dragging || PANEL.tree_drag_uid != 0 {
		gui_editor_tree_drag_cancel()
		gui_editor_set_status("Reparent cancelled.")
		return
	}
	if PANEL.panning || PANEL.right_pan_armed || PANEL.right_pan_active {
		PANEL.panning = false
		PANEL.right_pan_armed = false
		PANEL.right_pan_active = false
		gui_editor_set_status("Panning stopped.")
		return
	}
	if PANEL.context_menu != 0 {
		w := EXT.widgets
		if w != nil && w.context_menu_is_open != nil && EXT.ui_ctx != nil {
			if w.context_menu_is_open(w.instance, EXT.ui_ctx, PANEL.context_menu) {
				if w.context_menu_close != nil {
					w.context_menu_close(w.instance, EXT.ui_ctx, PANEL.context_menu)
				}
				return
			}
		}
	}
	if len(PANEL.selection) > 0 {
		gui_editor_selection_clear()
		gui_editor_selection_changed()
		gui_editor_set_status("Selection cleared.")
	}
}

@(private)
gui_editor_asset_open :: proc "c" (
	user: rawptr,
	source: CoreEditor.Editor_String,
) -> bool {
	context = runtime.default_context()
	_ = user
	if source.len == 0 || source.data == nil do return false
	source_text := string(source.data[:source.len])
	ext := filepath.ext(source_text)
	if !strings.equal_fold(ext, ".scene") && !strings.equal_fold(ext, ".txt") {
		return false
	}
	root := CoreEditor.editor_resolve_asset_root(EXT.settings, EXT.allocator)
	if len(root) == 0 do return false
	defer delete(root, EXT.allocator)
	joined, join_err := filepath.join({root, source_text}, EXT.allocator)
	if join_err != nil do return false
	defer delete(joined, EXT.allocator)
	if !os.exists(joined) do return false

	path_copy := strings.clone(joined, EXT.allocator)
	if EXT.ep != nil && EXT.ep.set_tool_visible != nil {
		_ = EXT.ep.set_tool_visible(
			EXT.ep.instance, CoreEditor.editor_string(GUI_EDITOR_TOOL_KEY), true,
		)
	}
	if PANEL.ready && EXT.ui_ctx != nil {
		ok := gui_editor_open_path(path_copy)
		delete(path_copy, EXT.allocator)
		return ok
	}
	if len(EXT.pending_open) > 0 do delete(EXT.pending_open, EXT.allocator)
	EXT.pending_open = path_copy
	return true
}
