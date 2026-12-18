// Animation and Rig graph authoring extension for BF_Editor. The panels are
// CalcUI NodeGraph tabs in .Center, registering the Animation/Rig catalogs from
// the runtime BF_Graph module (single source of node definitions) and saving
// under assets/graphs/animation/ and assets/graphs/rig/. Validation and compiler
// diagnostics go through BF_Graph.Compile_Graph.
package BF_Editor_Anim

import "core:log"
import "core:mem"
import "../../Core"

import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version    = Core.LIB_API_VERSION,
	name           = "BF_Editor_Anim",
	version        = Core.Version{0, 1, 0},
	author         = "armscream",
	description    = "Animation and Rig graph authoring panels for BF_Editor.",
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
			name            = "BF_GPU",
			min_version     = Core.Version{0, 0, 1},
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
		{
			name            = "BF_Graph",
			min_version     = Core.Version{0, 0, 1},
			max_version     = Core.Version{9, 9, 9},
			has_min_version = true,
			has_max_version = true,
			optional        = false,
		},
	},
	dependency_count = 4,
}
// === END MODULE_IDENTITY ===

@(private)
Target_Decl :: struct {
	module:          string,
	min_version:     Core.Version,
	max_version:     Core.Version,
	has_min_version: bool,
	has_max_version: bool,
}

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

when #config(BUILDING_BF_EDITOR_ANIM_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

ANIM_GRAPH_MIN_WIDTH  :: f32(660)
ANIM_PLAYER_MIN_WIDTH :: f32(320)

EXT_STATE :: struct {
	allocator:  mem.Allocator,
	settings:   ^Core.Project_Settings,
	asset_db:   ^Core.Asset_DB,
	asset_root: string,
	services:  ^Core.Service_Registry,
	widgets:   ^CoreUI.UI_Widget_Service,
	ui:        ^CoreUI.UI_Service,
	dialogs:   ^CoreEditor.File_Dialog_Service_ABI,
	ep:        ^CoreEditor.Editor_Extension_Point,
	ui_ctx:    rawptr,

	animation_dialog_registered: bool,
	rig_dialog_registered:       bool,
	animation_save_dialog_registered: bool,
	rig_save_dialog_registered:       bool,
	animation_skeleton_dialog_registered: bool,
	rig_skeleton_dialog_registered:       bool,
}

EXT := EXT_STATE{}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.allocator = context.allocator
	log.info("[BF_Editor_Anim] loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	EXT.settings = Core.project_settings_from_lib(ctx)
	if raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_ASSET_DB,
		Core.ASSET_DB_API_VERSION,
	); raw != nil {
		EXT.asset_db = cast(^Core.Asset_DB)raw
	}
	anim_asset_root_resolve()
	reg := core_service_registry(ctx)
	EXT.services = reg
	// A DLL links its own Core: point the SDK service helpers at the host registry.
	if reg != nil do Core.engine_sdk_bind_registry(reg)
	if reg != nil {
		EXT.widgets = cast(^CoreUI.UI_Widget_Service)find_service(
			reg, CoreUI.UI_WIDGET_SERVICE_NAME,
		)
		EXT.ui = cast(^CoreUI.UI_Service)find_service(reg, CoreUI.UI_SERVICE_NAME)
		EXT.dialogs = cast(^CoreEditor.File_Dialog_Service_ABI)find_service(
			reg, CoreEditor.FILE_DIALOG_SERVICE_NAME,
		)
		EXT.ep = cast(^CoreEditor.Editor_Extension_Point)find_service(
			reg, CoreEditor.EDITOR_EXTENSION_POINT_SERVICE_NAME,
		)
	}

	if api_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	); api_raw != nil {
		api := cast(^Core.Component_Registration_API)api_raw
		if !api.add_system(ctx, Core.System_Registration {
			name    = "BF_Editor_Anim.UiStep",
			execute = anim_step,
			info    = Core.System_Info{
				stage  = .PostUpdate,
				domain = .Editor,
			},
		}) {
			log.warn("[BF_Editor_Anim] failed to register the animation UI system")
			return false
		}
	}
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	if EXT.ep == nil {
		log.warn("[BF_Editor_Anim] editor extension point not found; panels are disabled")
		return true
	}
	if anim_add_tool(
		ANIM_ANIMATION_GRAPH_TOOL_KEY, "Animation Graph", "Animation Graph",
		ANIM_GRAPH_MIN_WIDTH, anim_animation_graph_build,
	) == 0 {
		log.warn("[BF_Editor_Anim] failed to register the Animation Graph panel")
	}
	if anim_add_tool(
		ANIM_RIG_GRAPH_TOOL_KEY, "Rig Graph", "Rig Graph",
		ANIM_GRAPH_MIN_WIDTH, anim_rig_graph_build,
	) == 0 {
		log.warn("[BF_Editor_Anim] failed to register the Rig Graph panel")
	}
	if anim_add_tool(
		ANIM_PLAYER_TOOL_KEY, "Animation Player", "Animation Player",
		ANIM_PLAYER_MIN_WIDTH, anim_player_build,
	) == 0 {
		log.warn("[BF_Editor_Anim] failed to register the Animation Player panel")
	}
	EXT.animation_dialog_registered = anim_add_dialog(
		ANIM_DIALOG_ANIMATION_GRAPH, anim_graph_dialog, rawptr(&ANIM_ANIMATION_PANEL),
	)
	EXT.rig_dialog_registered = anim_add_dialog(
		ANIM_DIALOG_RIG_GRAPH, anim_graph_dialog, rawptr(&ANIM_RIG_PANEL),
	)
	EXT.animation_save_dialog_registered = anim_add_dialog(
		ANIM_DIALOG_ANIMATION_GRAPH_SAVE, anim_graph_save_dialog, rawptr(&ANIM_ANIMATION_PANEL),
	)
	EXT.rig_save_dialog_registered = anim_add_dialog(
		ANIM_DIALOG_RIG_GRAPH_SAVE, anim_graph_save_dialog, rawptr(&ANIM_RIG_PANEL),
	)
	EXT.animation_skeleton_dialog_registered = anim_add_dialog(
		ANIM_DIALOG_ANIMATION_SKELETON, anim_skeleton_dialog, rawptr(&ANIM_ANIMATION_PANEL),
	)
	EXT.rig_skeleton_dialog_registered = anim_add_dialog(
		ANIM_DIALOG_RIG_SKELETON, anim_skeleton_dialog, rawptr(&ANIM_RIG_PANEL),
	)
	log.info("[BF_Editor_Anim] activate: done")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	anim_remove_dialog(ANIM_DIALOG_ANIMATION_GRAPH, &EXT.animation_dialog_registered)
	anim_remove_dialog(ANIM_DIALOG_RIG_GRAPH, &EXT.rig_dialog_registered)
	anim_remove_dialog(ANIM_DIALOG_ANIMATION_GRAPH_SAVE, &EXT.animation_save_dialog_registered)
	anim_remove_dialog(ANIM_DIALOG_RIG_GRAPH_SAVE, &EXT.rig_save_dialog_registered)
	anim_remove_dialog(ANIM_DIALOG_ANIMATION_SKELETON, &EXT.animation_skeleton_dialog_registered)
	anim_remove_dialog(ANIM_DIALOG_RIG_SKELETON, &EXT.rig_skeleton_dialog_registered)
	anim_panel_free(&ANIM_ANIMATION_PANEL)
	anim_panel_free(&ANIM_RIG_PANEL)
	anim_player_free()
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	anim_panel_free(&ANIM_ANIMATION_PANEL)
	anim_panel_free(&ANIM_RIG_PANEL)
	anim_player_free()
	if len(EXT.asset_root) > 0 do delete(EXT.asset_root, EXT.allocator)
	EXT = {}
	log.info("[BF_Editor_Anim] unloaded")
}

@(private)
anim_step :: proc(_: rawptr) {
	anim_panel_step(&ANIM_ANIMATION_PANEL)
	anim_panel_step(&ANIM_RIG_PANEL)
	anim_player_step()
}

@(private)
editor_string :: proc(text: string) -> CoreEditor.Editor_String {
	return CoreEditor.Editor_String{data = raw_data(text), len = u32(len(text))}
}

@(private = "file")
core_service_registry :: proc(ctx: ^Core.Lib_Context) -> ^Core.Service_Registry {
	if ctx == nil do return nil
	raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY,
		Core.SERVICE_REGISTRY_API_VERSION,
	)
	if raw == nil do return nil
	return cast(^Core.Service_Registry)raw
}

@(private = "file")
find_service :: proc(reg: ^Core.Service_Registry, name: string) -> rawptr {
	if handle, found := Core.service_find(reg, name); found {
		return Core.service_get(reg, handle)
	}
	return nil
}

@(private)
anim_add_tool :: proc(
	key, title, menu: string,
	min_width: f32,
	build: CoreEditor.Editor_Tool_Build,
) -> u64 {
	desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(key),
		title      = editor_string(title),
		menu_label = editor_string(menu),
		dock       = .Center,
		default_on = false,
		min_width  = min_width,
		build      = build,
		user       = rawptr(&EXT),
	}
	return EXT.ep.add_tool(EXT.ep, &desc)
}

@(private)
anim_add_dialog :: proc(
	completion: u64,
	callback: CoreEditor.Editor_Dialog_Callback,
	user: rawptr,
) -> bool {
	if EXT.ep == nil do return false
	return EXT.ep.add_dialog_handler(EXT.ep, completion, callback, user)
}

@(private)
anim_remove_dialog :: proc(completion: u64, registered: ^bool) {
	if registered^ && EXT.ep != nil {
		EXT.ep.remove_dialog_handler(EXT.ep, completion)
		registered^ = false
	}
}
