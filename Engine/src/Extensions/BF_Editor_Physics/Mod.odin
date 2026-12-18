// BF_Editor_Physics is the editor's physics authoring tool: a preview world
// driven from the MapDB document, collider/body authoring with undo, a viewport
// debug overlay and a physics pick provider.
package BF_Editor_Physics

import "base:runtime"
import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import Core "../../Core"

import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"
import mth "../../Core/BF_Math"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version    = Core.LIB_API_VERSION,
	name           = "BF_Editor_Physics",
	version        = Core.Version{0, 1, 0},
	author         = "armscream",
	description    = "Physics authoring tool extension for BF_Editor (preview world, collider editing, overlay, bake from mesh).",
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
			name            = "BF_MapDB",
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
		{
			name            = "BF_ECS",
			min_version     = Core.Version{0, 0, 1},
			max_version     = Core.Version{9, 9, 9},
			has_min_version = true,
			has_max_version = true,
			optional        = false,
		},
	},
	dependency_count = 6,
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

when #config(BUILDING_BF_EDITOR_PHYSICS_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

PHYSICS_EDITOR_TOOL_KEY :: "physics_editor"
PHYSICS_EDITOR_MIN_WIDTH :: f32(320)
PHYSICS_PANEL_MIN_WIDTH  :: f32(400)

EXT_STATE :: struct {
	allocator: mem.Allocator,
	settings:  ^Core.Project_Settings,
	services:  ^Core.Service_Registry,
	widgets:   ^CoreUI.UI_Widget_Service,
	renderer:  ^Core.Renderer_Service_ABI,
	mapdb:     ^Core.Map_DB_Service_ABI,
	ep:        ^CoreEditor.Editor_Extension_Point,
	ui_ctx:    rawptr,
	asset_root: string,

	// Panel state.
	panel: u64,
	built: bool,
	ui:    PHYSICS_UI,

	// Preview configuration and lifecycle.
	preview_active:  bool,
	preview_paused:  bool,
	preview_accum:   f32,
	fixed_dt:        f32,
	gravity:         mth.Vec3,
	max_substeps:    u32,
	preview_tick:    u64,
	body_map:        map[Core.Physics_Body_Handle]u32,
	entity_body:     map[u32]Core.Physics_Body_Handle,

	// Selection mirrored for the panel/overlay/pick provider.
	selected_entity: u32,
	has_selected:    bool,
	selected_shape:  i32,
	selected_constraint: i32,

	// Overlay settings and state.
	overlay_enabled: bool,
	overlay_flags:   Core.Physics_Debug_Draw_Flags,
	overlay_active:  bool,
	overlay_count:   int,

	// Last stats/contact snapshot for the panel readout.
	last_stats:            Core.Physics_World_Stats,
	last_contact_count:    u32,
	last_contact_impulse:  f32,

	// Stage 5 physics asset editor state.
	asset_panel:         u64,
	asset_built:         bool,
	asset_ui:            Physics_Asset_UI,
	asset_doc:           Physics_Asset_Doc,
	asset_path:          string,
	asset_skel_path:     string,
	asset_status:        string,
	asset_selected_body: i32,
	asset_selected_shape: i32,
	asset_selected_constraint: i32,
	asset_test_active:   bool,
	asset_test_paused:   bool,
	asset_rig:           Core.Physics_Rig_Handle,
	asset_ragdoll_active:   bool,
	asset_ragdoll_paused:   bool,
	asset_ragdoll_mode:     Core.Physics_Ragdoll_Mode,
	asset_ragdoll_blend:    f32,
	asset_ragdoll_strength: f32,
	asset_ragdoll_damping:  f32,
	asset_ragdoll_kinematic: bool,
	asset_ragdoll_handle:   Core.Physics_Ragdoll_Handle,
	asset_ragdoll_info:     Core.Physics_Ragdoll_Info,
	asset_ragdoll_last_bone: i32,
	asset_clip_path:        string,
	asset_clip_time:        f32,

	// Stage 6 vehicle editor state.
	vehicle_panel:         u64,
	vehicle_built:         bool,
	vehicle_ui:            Physics_Vehicle_UI,
	vehicle_doc:           Physics_Vehicle_Doc,
	vehicle_path:          string,
	vehicle_status:        string,
	vehicle_selected_wheel: i32,
	vehicle_selected_curve: i32,
	vehicle_test_active:   bool,
	vehicle_test_paused:   bool,
	vehicle_handle:        Core.Physics_Vehicle_Handle,
	vehicle_test_input:    Core.Physics_Vehicle_Input,
	vehicle_telemetry:     Core.Physics_Vehicle_Telemetry,

	// Stage 6 flight editor state.
	flight_panel:          u64,
	flight_built:          bool,
	flight_ui:             Physics_Flight_UI,
	flight_doc:            Physics_Flight_Doc,
	flight_path:           string,
	flight_status:         string,
	flight_selected_source: i32,
	flight_selected_curve: i32,
	flight_test_active:    bool,
	flight_test_paused:    bool,
	flight_handle:         Core.Physics_Flight_Handle,
	flight_test_input:     Core.Physics_Flight_Input,
	flight_telemetry:      Core.Physics_Flight_Telemetry,

	// Stage 8 replay editor state.
	replay_panel:            u64,
	replay_built:            bool,
	replay_ui:               Physics_Replay_UI,
	replay_handle:           Core.Physics_Replay_Handle,
	replay_path:             string,
	replay_status:           string,
	replay_playing:          bool,
	replay_accum:            f32,
	replay_worker_count:     u32,
	replay_selected_body:    i32,
	replay_flags:            Core.Physics_Debug_Draw_Flags,
	replay_info:             Core.Physics_Replay_Info,
	replay_body_info:        Core.Physics_Replay_Body_Info,
	replay_recording:        Core.Physics_Recording_Handle,
	replay_recording_active: bool,
	replay_recording_path:   string,
	replay_recording_status: string,
}

EXT := EXT_STATE{}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.allocator = context.allocator
	physics_editor_reset_defaults()
	log.info("[BF_Editor_Physics] loaded")
	return true
}

physics_editor_reset_defaults :: proc() {
	EXT.fixed_dt = 1.0 / 60.0
	EXT.gravity = {0, -9.81, 0}
	EXT.max_substeps = 4
	EXT.overlay_enabled = true
	EXT.overlay_flags = {.Shapes, .Contacts}
	if EXT.selected_shape == 0 && !EXT.has_selected do EXT.selected_shape = -1
	EXT.selected_constraint = -1
	EXT.asset_selected_body = -1
	EXT.asset_selected_shape = -1
	EXT.asset_selected_constraint = -1
	EXT.asset_rig = Core.PHYSICS_RIG_HANDLE_INVALID
	EXT.asset_ragdoll_mode = .Ragdoll
	EXT.asset_ragdoll_blend = 1
	EXT.asset_ragdoll_strength = 1
	EXT.asset_ragdoll_damping = 1
	EXT.asset_ragdoll_kinematic = false
	EXT.asset_ragdoll_handle = Core.PHYSICS_RAGDOLL_HANDLE_INVALID
	EXT.asset_ragdoll_last_bone = -1
	EXT.asset_clip_time = 0
	EXT.vehicle_selected_wheel = -1
	EXT.vehicle_selected_curve = -1
	EXT.vehicle_handle = Core.PHYSICS_VEHICLE_HANDLE_INVALID
	EXT.flight_selected_source = -1
	EXT.flight_selected_curve = -1
	EXT.flight_handle = Core.PHYSICS_FLIGHT_HANDLE_INVALID
	EXT.replay_handle = Core.PHYSICS_REPLAY_HANDLE_INVALID
	EXT.replay_accum = 0
	EXT.replay_selected_body = -1
	EXT.replay_worker_count = 1
	EXT.replay_flags = {.Shapes, .Bounds}
	EXT.replay_recording = Core.PHYSICS_RECORDING_HANDLE_INVALID
	EXT.replay_recording_active = false
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	EXT.settings = Core.project_settings_from_lib(ctx)
	physics_editor_asset_root_resolve()
	reg := core_service_registry(ctx)
	EXT.services = reg
	// A DLL links its own Core: point the SDK service helpers at the host registry.
	if reg != nil do Core.engine_sdk_bind_registry(reg)
	if reg != nil {
		EXT.widgets = cast(^CoreUI.UI_Widget_Service)find_service(
			reg, CoreUI.UI_WIDGET_SERVICE_NAME,
		)
		EXT.renderer = cast(^Core.Renderer_Service_ABI)find_service(
			reg, Core.RENDERER_SERVICE_NAME,
		)
		EXT.mapdb = cast(^Core.Map_DB_Service_ABI)find_service(
			reg, Core.MAPDB_SERVICE_NAME,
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
			name    = "BF_Editor_Physics.UiStep",
			execute = physics_editor_step,
			info    = Core.System_Info{
				stage  = .PostUpdate,
				domain = .Editor,
			},
		}) {
			log.warn("[BF_Editor_Physics] failed to register the physics editor system")
			return false
		}
	}
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	physics_editor_reset_defaults()
	if EXT.ep == nil {
		log.warn("[BF_Editor_Physics] editor extension point not found; tool disabled")
		return true
	}
	desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(PHYSICS_EDITOR_TOOL_KEY),
		title      = editor_string("Physics"),
		menu_label = editor_string("Physics"),
		dock       = .Right,
		default_on = false,
		min_width  = PHYSICS_EDITOR_MIN_WIDTH,
		build      = physics_ui_build,
		user       = rawptr(&EXT),
	}
	EXT.panel = EXT.ep.add_tool(EXT.ep, &desc)
	if EXT.panel == 0 do log.warn("[BF_Editor_Physics] failed to register the Physics panel")

	asset_desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(PHYSICS_ASSET_EDITOR_TOOL_KEY),
		title      = editor_string("Physics Asset Editor"),
		menu_label = editor_string("Physics Asset"),
		dock       = .Center,
		default_on = false,
		min_width  = PHYSICS_PANEL_MIN_WIDTH,
		build      = physics_asset_ui_build,
		user       = rawptr(&EXT),
	}
	EXT.asset_panel = EXT.ep.add_tool(EXT.ep, &asset_desc)
	if EXT.asset_panel == 0 do log.warn("[BF_Editor_Physics] failed to register the Physics Asset panel")

	vehicle_desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(PHYSICS_VEHICLE_EDITOR_TOOL_KEY),
		title      = editor_string("Vehicle Editor"),
		menu_label = editor_string("Vehicle"),
		dock       = .Center,
		default_on = false,
		min_width  = PHYSICS_PANEL_MIN_WIDTH,
		build      = physics_vehicle_ui_build,
		user       = rawptr(&EXT),
	}
	EXT.vehicle_panel = EXT.ep.add_tool(EXT.ep, &vehicle_desc)
	if EXT.vehicle_panel == 0 do log.warn("[BF_Editor_Physics] failed to register the Vehicle panel")

	flight_desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(PHYSICS_FLIGHT_EDITOR_TOOL_KEY),
		title      = editor_string("Flight Editor"),
		menu_label = editor_string("Flight"),
		dock       = .Center,
		default_on = false,
		min_width  = PHYSICS_PANEL_MIN_WIDTH,
		build      = physics_flight_ui_build,
		user       = rawptr(&EXT),
	}
	EXT.flight_panel = EXT.ep.add_tool(EXT.ep, &flight_desc)
	if EXT.flight_panel == 0 do log.warn("[BF_Editor_Physics] failed to register the Flight panel")

	replay_desc := CoreEditor.Editor_Tool_Desc {
		key        = editor_string(PHYSICS_REPLAY_EDITOR_TOOL_KEY),
		title      = editor_string("Replay"),
		menu_label = editor_string("Replay"),
		dock       = .Center,
		default_on = false,
		min_width  = PHYSICS_PANEL_MIN_WIDTH,
		build      = physics_replay_ui_build,
		user       = rawptr(&EXT),
	}
	EXT.replay_panel = EXT.ep.add_tool(EXT.ep, &replay_desc)
	if EXT.replay_panel == 0 do log.warn("[BF_Editor_Physics] failed to register the Replay panel")

	if EXT.ep.api_version >= 29 && EXT.ep.add_pick_provider != nil {
		if !EXT.ep.add_pick_provider(
			EXT.ep.instance, rawptr(&EXT), physics_editor_pick_entity,
		) {
			log.warn("[BF_Editor_Physics] failed to register the physics pick provider")
		}
	}
	log.info("[BF_Editor_Physics] activate: done")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	physics_editor_deactivate()
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	physics_editor_deactivate()
	if len(EXT.asset_root) > 0 do delete(EXT.asset_root, physics_editor_allocator())
	EXT = {}
	log.info("[BF_Editor_Physics] unloaded")
}

@(private)
physics_editor_deactivate :: proc() {
	if EXT.ep != nil && EXT.ep.api_version >= 29 && EXT.ep.remove_pick_provider != nil {
		_ = EXT.ep.remove_pick_provider(EXT.ep.instance, rawptr(&EXT))
	}
	if EXT.ep != nil && EXT.ep.drop_external_commands != nil {
		EXT.ep.drop_external_commands(EXT.ep.instance, rawptr(&EXT))
	}
	physics_editor_preview_exit()
	physics_asset_ragdoll_stop()
	physics_asset_test_stop()
	physics_vehicle_deactivate()
	physics_flight_deactivate()
	physics_replay_deactivate()
	physics_asset_deactivate()
	physics_overlay_clear()
	physics_asset_ragdoll_stop()
	physics_editor_clear_preview_maps()
	EXT.built = false
	EXT.asset_built = false
	EXT.vehicle_built = false
	EXT.flight_built = false
	EXT.replay_built = false
	EXT.panel = 0
	EXT.asset_panel = 0
	EXT.vehicle_panel = 0
	EXT.flight_panel = 0
	EXT.replay_panel = 0
	physics_ui_free()
	EXT.ui = {}
	EXT.selected_shape = -1
	EXT.selected_constraint = -1
	EXT.vehicle_selected_wheel = -1
	EXT.vehicle_selected_curve = -1
	EXT.flight_selected_source = -1
	EXT.flight_selected_curve = -1
	EXT.selected_entity = 0
	EXT.has_selected = false
}

@(private)
physics_editor_step :: proc(raw_ctx: rawptr) {
	dt: f32 = 1.0 / 60.0
	if ctx := cast(^Core.Scheduler_System_Context)raw_ctx; ctx != nil && ctx.frame != nil {
		if ctx.frame.dt > 0 do dt = ctx.frame.dt
	}
	stepping := (EXT.preview_active && !EXT.preview_paused) ||
		(EXT.asset_test_active && !EXT.asset_test_paused) ||
		(EXT.asset_ragdoll_active && !EXT.asset_ragdoll_paused) ||
		(EXT.vehicle_test_active && !EXT.vehicle_test_paused) ||
		(EXT.flight_test_active && !EXT.flight_test_paused)
	if stepping {
		fixed := EXT.fixed_dt > 0 ? EXT.fixed_dt : 1.0 / 60.0
		max_sub := int(EXT.max_substeps > 0 ? EXT.max_substeps : 4)
		EXT.preview_accum += dt
		steps := 0
		for EXT.preview_accum >= fixed && steps < max_sub {
			EXT.preview_accum -= fixed
			Core.engine_physics_world_step(fixed, 1)
			steps += 1
		}
		if EXT.preview_accum > fixed do EXT.preview_accum = 0
	} else if !EXT.preview_active && !EXT.asset_test_active &&
		!EXT.asset_ragdoll_active && !EXT.vehicle_test_active && !EXT.flight_test_active {
		EXT.preview_accum = 0
	}
	if EXT.replay_playing && EXT.replay_handle != Core.PHYSICS_REPLAY_HANDLE_INVALID {
		frame_dt := EXT.replay_info.fixed_dt > 0 ? EXT.replay_info.fixed_dt : f32(1.0 / 60.0)
		EXT.replay_accum += dt
		steps := 0
		for EXT.replay_accum >= frame_dt && steps < 8 {
			EXT.replay_accum -= frame_dt
			steps += 1
			if !physics_replay_step_once() {
				EXT.replay_accum = 0
				break
			}
		}
		if EXT.replay_accum > frame_dt do EXT.replay_accum = 0
	}
	physics_ui_step()
	physics_asset_ui_step()
	physics_vehicle_ui_step()
	physics_flight_ui_step()
	physics_replay_ui_step()
	physics_overlay_sync()
}

@(private)
physics_editor_allocator :: proc() -> mem.Allocator {
	if EXT.allocator.procedure != nil do return EXT.allocator
	return context.allocator
}

@(private)
physics_editor_log :: proc(text: string, reveal := false) {
	log.info(text)
	ep := EXT.ep
	if ep == nil do return
	if reveal && ep.reveal_terminal != nil do ep.reveal_terminal(ep.instance)
	if ep.log != nil {
		ep.log(ep.instance, CoreEditor.Editor_String{data = raw_data(text), len = u32(len(text))})
	}
}

@(private)
editor_string :: proc(text: string) -> CoreEditor.Editor_String {
	return CoreEditor.Editor_String{data = raw_data(text), len = u32(len(text))}
}

@(private)
physics_editor_asset_root_resolve :: proc() {
	if len(EXT.asset_root) > 0 {
		delete(EXT.asset_root, physics_editor_allocator())
		EXT.asset_root = ""
	}
	if EXT.settings != nil && len(EXT.settings.asset_root_absolute) > 0 &&
	   os.is_directory(EXT.settings.asset_root_absolute) {
		EXT.asset_root = strings.clone(EXT.settings.asset_root_absolute, physics_editor_allocator())
		return
	}
	root, ok := physics_editor_project_root(context.temp_allocator)
	if !ok do return
	candidates := [?]string{"import", "bin/Debug/import", "bin/Release/import", "assets"}
	for sub in candidates {
		path, err := filepath.join({root, sub}, context.temp_allocator)
		if err == nil && os.is_directory(path) {
			EXT.asset_root = strings.clone(path, physics_editor_allocator())
			return
		}
	}
}

@(private)
physics_editor_project_root :: proc(allocator := context.allocator) -> (string, bool) {
	exe_dir, dir_err := os.get_executable_directory(allocator)
	if dir_err != nil do return "", false
	defer delete(exe_dir, allocator)
	root, root_err := filepath.join({exe_dir, "..", ".."}, allocator)
	if root_err != nil do return "", false
	cleaned, clean_err := filepath.clean(root, allocator)
	if clean_err != nil do return root, true
	delete(root, allocator)
	return cleaned, true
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
