// Foliage Generator editor extension. Authors tool-local species presets,
// generates deterministic vegetation geometry, previews through the map-free
// main viewport and bakes static/skeletal assets through the shared cook API.
package BF_Foliage

import "core:log"
import "core:mem"
import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version    = Core.LIB_API_VERSION,
	name           = "BF_Foliage",
	version        = Core.Version{0, 1, 0},
	author         = "armscream",
	description    = "Foliage generator tool extension for BF_Editor (species presets, deterministic vegetation geometry, preview and cooking).",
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
	},
	dependency_count = 3,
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

when #config(BUILDING_BF_FOLIAGE_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

EXT_STATE :: struct {
	allocator: mem.Allocator,
	settings:  ^Core.Project_Settings,
	services:  ^Core.Service_Registry,
	widgets:   ^CoreUI.UI_Widget_Service,
	ui:        ^CoreUI.UI_Service,
	renderer:  ^Core.Renderer_Service_ABI,
	ep:        ^CoreEditor.Editor_Extension_Point,
	ui_ctx:    rawptr,
	built:     bool,
	handles:   [FOLIAGE_PANEL_COUNT]u64,
}

EXT := EXT_STATE{}


module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.allocator = context.allocator
	log.info("[BF_Foliage] loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	EXT.settings = Core.project_settings_from_lib(ctx)
	reg := core_service_registry(ctx)
	EXT.services = reg
	if reg != nil do Core.engine_sdk_bind_registry(reg)
	if reg != nil {
		EXT.widgets = cast(^CoreUI.UI_Widget_Service)find_service(reg, CoreUI.UI_WIDGET_SERVICE_NAME)
		EXT.ui = cast(^CoreUI.UI_Service)find_service(reg, CoreUI.UI_SERVICE_NAME)
		EXT.renderer = cast(^Core.Renderer_Service_ABI)find_service(reg, Core.RENDERER_SERVICE_NAME)
		EXT.ep = cast(^CoreEditor.Editor_Extension_Point)find_service(
			reg, CoreEditor.EDITOR_EXTENSION_POINT_SERVICE_NAME,
		)
	}
	if EXT.ep == nil {
		log.warn("[BF_Foliage] editor extension point not found; Foliage Generator is disabled")
	}
	if api_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	); api_raw != nil {
		api := cast(^Core.Component_Registration_API)api_raw
		if !api.add_system(ctx, Core.System_Registration {
			name    = "BF_Foliage.Step",
			execute = foliage_step,
			info    = Core.System_Info{
				stage  = .PostUpdate,
				domain = .Editor,
			},
		}) {
			log.warn("[BF_Foliage] failed to register the foliage UI system")
		}
		if !api.add_system(ctx, Core.System_Registration {
			name    = FOLIAGE_JOB_SYSTEM_NAME,
			execute = foliage_job_step,
			info    = Core.System_Info{
				stage  = .Update,
				domain = .Editor,
			},
		}) {
			log.warn("[BF_Foliage] failed to register the foliage job system")
		}
	}
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	if EXT.ep == nil do return true
	registered := 0
	for def, i in FOLIAGE_PANEL_DEFS {
		handle: u64
		if len(def.tab_host) > 0 && EXT.ep.api_version >= 25 && EXT.ep.add_tool_tab != nil {
			handle = foliage_add_tool_tab(def.tab_host, def.key, def.title, def.build)
		} else {
			handle = foliage_add_tool(
				def.key, def.title, def.menu, def.dock, def.default_on,
				def.min_width, def.build,
			)
		}
		EXT.handles[i] = handle
		if handle == 0 {
			log.warnf("[BF_Foliage] failed to register the %s panel", def.title)
			continue
		}
		registered += 1
	}
	if registered > 0 do foliage_panels_ready()
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	foliage_ui_free()
	EXT.built = false
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	foliage_ui_unload()
	EXT = {}
	log.info("[BF_Foliage] unloaded")
}

@(private)
foliage_editor_string :: proc(text: string) -> CoreEditor.Editor_String {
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
foliage_add_tool_tab :: proc(
	host_key, key, title: string,
	build: CoreEditor.Editor_Tool_Build,
) -> u64 {
	desc := CoreEditor.Editor_Tool_Tab_Desc {
		host_key = foliage_editor_string(host_key),
		key      = foliage_editor_string(key),
		title    = foliage_editor_string(title),
		build    = build,
		user     = rawptr(&EXT),
	}
	return EXT.ep.add_tool_tab(EXT.ep, &desc)
}

@(private)
foliage_add_tool :: proc(
	key, title, menu: string,
	dock: CoreEditor.Editor_Dock,
	default_on: bool,
	min_width: f32,
	build: CoreEditor.Editor_Tool_Build,
) -> u64 {
	desc := CoreEditor.Editor_Tool_Desc {
		key        = foliage_editor_string(key),
		title      = foliage_editor_string(title),
		menu_label = foliage_editor_string(menu),
		dock       = dock,
		default_on = default_on,
		min_width  = min_width,
		build      = build,
		user       = rawptr(&EXT),
	}
	return EXT.ep.add_tool(EXT.ep, &desc)
}
