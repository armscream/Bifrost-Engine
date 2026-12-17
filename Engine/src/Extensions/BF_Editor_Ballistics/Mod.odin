// Engine/src/Extensions/BF_Editor_Ballistics/Mod.odin
//
// Editor extension: `.bballistic` profile editor, `.barmor` material editor,
// spread pattern preview/editor, test range and ballistic visualization.

package BF_Editor_Ballistics

import "base:runtime"
import "core:log"
import "core:mem"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"
import mth "../../Core/BF_Math"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version    = Core.LIB_API_VERSION,
	name           = "BF_Editor_Ballistics",
	version        = Core.Version{0, 1, 0},
	author         = "armscream",
	description    = "Ballistics editor: .bballistic profiles, .barmor materials, spread pattern preview, test range and visualization.",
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
		{
			name            = "BF_Ballistics",
			min_version     = Core.Version{0, 0, 1},
			max_version     = Core.Version{9, 9, 9},
			has_min_version = true,
			has_max_version = true,
			optional        = false,
		},
		{
			name            = "BF_Box3D_Physics",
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

when #config(BUILDING_BF_EDITOR_BALLISTICS_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

BALLISTICS_EDITOR_TOOL_KEY :: "ballistics_editor"
BALLISTICS_EDITOR_MIN_WIDTH :: f32(320)

EXT_STATE :: struct {
	allocator: mem.Allocator,
	settings:  ^Core.Project_Settings,
	services:  ^Core.Service_Registry,
	widgets:   ^CoreUI.UI_Widget_Service,
	renderer:  ^Core.Renderer_Service_ABI,
	ep:        ^CoreEditor.Editor_Extension_Point,
	ui_ctx:    rawptr,
	asset_db:  ^Core.Asset_DB,

	panel: u64,
	built: bool,
	ui:    Ballistics_UI,

	profile_doc:  Profile_Doc,
	material_doc: Material_Doc,

	temp_dir:                 [BALLISTICS_EDITOR_PATH_MAX]u8,
	temp_dir_len:             int,
	range_profile_path:       [BALLISTICS_EDITOR_PATH_MAX]u8,
	range_profile_path_len:   int,
	range_material_path:      [BALLISTICS_EDITOR_PATH_MAX]u8,
	range_material_path_len:  int,

	range_active:          bool,
	range_paused:          bool,
	range_origin:          mth.Vec3,
	range_direction:       mth.Vec3,
	range_explosion_origin: mth.Vec3,
	range_explosion_radius: f32,
	range_explosion_impulse: f32,
	range_fragment_count:  u16,
	range_line_of_sight:   bool,
	range_max_traces:      u32,
	range_max_active:      u32,
	range_wind_enabled:    bool,
	range_wind:            mth.Vec3,
	range_profile_asset:   Core.Asset_ID,
	range_material_asset:  Core.Asset_ID,
	range_material_id:     u32,
	range_targets:         [8]Core.Physics_Body_Handle,
	range_target_count:    int,
	range_groups:          [16]Core.Ballistics_Group_Handle,
	range_group_count:     int,
	range_events:          [128]Core.Ballistics_Event,
	range_event_count:     int,
	range_last_event:      Core.Ballistics_Event,
	range_has_last_event:  bool,
	range_status_buf:      [256]u8,
	range_status_len:      int,
	budget:                Core.Ballistics_Budget_Stats,

	preview_events:      [128]Core.Ballistics_Event,
	preview_event_count: int,
	path_origin:         mth.Vec3,
	path_points:         [64]mth.Vec3,
	path_point_count:    int,
	path_has_origin:     bool,

	spread_pattern:        Core.Ballistics_Spread_Pattern,
	spread_distribution:   Core.Ballistics_Distribution,
	spread_count:          u16,
	spread_inner_deg:      f32,
	spread_outer_deg:      f32,
	spread_radius:         f32,
	spread_roll_deg:       f32,
	spread_jitter_deg:     f32,
	spread_seed:           u64,
	spread_preview_dirs:   [64]mth.Vec3,
	spread_preview_count:  int,

	overlay_enabled:      bool,
	overlay_active:       bool,
	overlay_vertex_count: int,
	overlay_set_calls:    int,

	next_seed: u64,
}

EXT := EXT_STATE{}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.allocator = context.allocator
	editor_ballistics_reset_defaults()
	log.info("[BF_Editor_Ballistics] loaded")
	return true
}

editor_ballistics_reset_defaults :: proc() {
	EXT.profile_doc = profile_doc_default()
	EXT.material_doc = material_doc_default()
	EXT.temp_dir_len = 0
	EXT.range_profile_path_len = 0
	EXT.range_material_path_len = 0
	EXT.range_active = false
	EXT.range_paused = false
	EXT.range_origin = {0, 1.5, 0}
	EXT.range_direction = {1, 0, 0}
	EXT.range_explosion_origin = {3, 1.5, 0}
	EXT.range_explosion_radius = 6
	EXT.range_explosion_impulse = 20
	EXT.range_fragment_count = 0
	EXT.range_line_of_sight = true
	EXT.range_max_traces = Core.BALLISTICS_DEFAULT_MAX_TRACES_PER_TICK
	EXT.range_max_active = Core.BALLISTICS_DEFAULT_MAX_ACTIVE
	EXT.range_wind_enabled = false
	EXT.range_wind = {0, 0, 0}
	EXT.range_profile_asset = Core.ASSET_INVALID
	EXT.range_material_asset = Core.ASSET_INVALID
	EXT.range_material_id = 1
	EXT.range_target_count = 0
	EXT.range_group_count = 0
	EXT.range_event_count = 0
	EXT.range_has_last_event = false
	EXT.range_status_len = 0
	EXT.budget = {}
	EXT.preview_event_count = 0
	EXT.path_point_count = 0
	EXT.path_has_origin = false
	EXT.spread_pattern = .Cone
	EXT.spread_distribution = .Stratified
	EXT.spread_count = 8
	EXT.spread_inner_deg = 1
	EXT.spread_outer_deg = 12
	EXT.spread_radius = 0
	EXT.spread_roll_deg = 0
	EXT.spread_jitter_deg = 0
	EXT.spread_seed = 12345
	EXT.spread_preview_count = 0
	EXT.overlay_enabled = true
	EXT.overlay_active = false
	EXT.overlay_vertex_count = 0
	EXT.next_seed = 0
	EXT.built = false
	EXT.ui = {}
	editor_ballistics_preview_init()
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	EXT.settings = Core.project_settings_from_lib(ctx)
	reg := core_service_registry(ctx)
	EXT.services = reg
	if reg != nil {
		EXT.widgets = cast(^CoreUI.UI_Widget_Service)find_service(reg, CoreUI.UI_WIDGET_SERVICE_NAME)
		EXT.renderer = cast(^Core.Renderer_Service_ABI)find_service(reg, Core.RENDERER_SERVICE_NAME)
		EXT.ep = cast(^CoreEditor.Editor_Extension_Point)find_service(
			reg, CoreEditor.EDITOR_EXTENSION_POINT_SERVICE_NAME,
		)
	}
	if raw := Core.lib_context_query(ctx, Core.CORE_LIB_INTERFACE_ASSET_DB, Core.ASSET_DB_API_VERSION); raw != nil {
		EXT.asset_db = cast(^Core.Asset_DB)raw
	}
	if api_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	); api_raw != nil {
		api := cast(^Core.Component_Registration_API)api_raw
		if !api.add_system(ctx, Core.System_Registration {
			name    = "BF_Editor_Ballistics.UiStep",
			execute = ballistics_editor_step,
			info    = Core.System_Info {
				stage  = .PostUpdate,
				domain = .Editor,
			},
		}) {
			log.warn("[BF_Editor_Ballistics] failed to register editor step system")
			return false
		}
	}
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	editor_ballistics_reset_defaults()
	if EXT.ep == nil {
		log.warn("[BF_Editor_Ballistics] editor extension point not found; tool disabled")
		return true
	}
	desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(BALLISTICS_EDITOR_TOOL_KEY),
		title      = editor_string("Ballistics"),
		menu_label = editor_string("Ballistics"),
		dock       = .Right,
		default_on = false,
		min_width  = BALLISTICS_EDITOR_MIN_WIDTH,
		build      = ballistics_ui_build,
		user       = rawptr(&EXT),
	}
	EXT.panel = EXT.ep.add_tool(EXT.ep, &desc)
	if EXT.panel == 0 do log.warn("[BF_Editor_Ballistics] failed to register the Ballistics panel")
	log.info("[BF_Editor_Ballistics] activate: done")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	editor_ballistics_range_deactivate()
	editor_ballistics_overlay_clear()
	EXT.built = false
	EXT.panel = 0
	EXT.ui = {}
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	editor_ballistics_range_deactivate()
	EXT = {}
	log.info("[BF_Editor_Ballistics] unloaded")
}

@(private)
ballistics_editor_step :: proc(raw_ctx: rawptr) {
	dt: f32 = 1.0 / 60.0
	if ctx := cast(^Core.Scheduler_System_Context)raw_ctx; ctx != nil && ctx.frame != nil {
		if ctx.frame.dt > 0 do dt = ctx.frame.dt
	}
	if EXT.range_active && !EXT.range_paused {
		editor_ballistics_step(dt)
	}
	ballistics_ui_step()
	editor_ballistics_overlay_sync()
}

ballistics_editor_allocator :: proc() -> mem.Allocator {
	if EXT.allocator.procedure != nil do return EXT.allocator
	return context.allocator
}

@(private)
editor_string :: proc(text: string) -> CoreEditor.Editor_String {
	return CoreEditor.Editor_String{data = raw_data(text), len = u32(len(text))}
}

@(private = "file")
core_service_registry :: proc(ctx: ^Core.Lib_Context) -> ^Core.Service_Registry {
	if ctx == nil do return nil
	raw := Core.lib_context_query(ctx, Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY, Core.SERVICE_REGISTRY_API_VERSION)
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
