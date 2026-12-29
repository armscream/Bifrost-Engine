package Engine

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"
import "core:time"

import hm "core:container/handle_map"

import Core ".."
import Schema "../Schema"
import Project_IO "../Project_IO"

@(private)
GLOBAL_MODULE_MANAGER:    Component_Manager
@(private)
GLOBAL_EXTENSION_MANAGER: Component_Manager
@(private)
GLOBAL_PLUGIN_MANAGER:    Component_Manager

Rollback_Op :: struct {
	kind:   registry_kind,
	target: rawptr,
}

@(private)
GLOBAL_APP_INTERFACE: ^Core.Engine_App_Interface


// Points NVIDIA's shader disk cache at the executable's shader_cache
// directory. The default per-app cache lives in the user profile; a stale or
// corrupt entry there makes the driver's background compiler thread crash
// while parsing cached shader data. Must run before any graphics library loads.
@(private)
configure_driver_shader_cache :: proc() {
	if _, has := os.lookup_env_alloc("__GL_SHADER_DISK_CACHE_PATH", context.temp_allocator); has do return
	exe_dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil || exe_dir == "" do return
	path, join_err := os.join_path({exe_dir, "shader_cache", "nvidia"}, context.temp_allocator)
	if join_err != nil do return
	_ = os.make_directory_all(path)
	if set_err := os.set_env("__GL_SHADER_DISK_CACHE_PATH", path); set_err == nil {
		log.infof("[Engine] NVIDIA driver shader cache: %s", path)
	}
}

init :: proc(app: ^Core.Engine_App_Interface, run_editor: bool) -> bool {
	context.logger = log.create_console_logger()
	configure_driver_shader_cache()
	Project_IO.inject_default_project_settings()

	engine_state_init(context.allocator)

	if !Core.asset_db_init(&Core.GLOBAL_ASSET_DB, context.allocator) {
		log.error("[Engine] asset database init failed")
		return false
	}

	if !Schema.schema_registry_init(&Schema.GLOBAL_SCHEMAS, context.allocator) {
		Core.asset_db_destroy(&Core.GLOBAL_ASSET_DB)
		log.error("[Engine] schema registry init failed")
		return false
	}

	Core.RUN_EDITOR = run_editor
	if GLOBAL_ENGINE_STATE != nil {
		GLOBAL_ENGINE_STATE.run_editor = run_editor
	}
	GLOBAL_APP_INTERFACE = app

	when ODIN_OS == .Windows {
		if !Core.RUN_EDITOR {
			engine_crash_install()
		}
	}

	fmt.println("")
	fmt.println("========================================")
	fmt.println(" ENGINE INIT")
	fmt.println("========================================")

	rollback := make([dynamic]Rollback_Op, 0, context.allocator)
	defer {
		if !Core.ENGINE_RUNNING {
			engine_runtime_shutdown()
			Core.engine_camera_subsystem_destroy()
			Core.engine_socket_subsystem_destroy()
			Core.controller_subsystem_destroy()
			for i := len(rollback) - 1; i >= 0; i -= 1 {
				op := rollback[i]
				switch op.kind {
				case .RK_Module, .RK_Extension, .RK_Plugin:
					component_manager_destroy(cast(^Component_Manager)op.target)
				case .RK_Service:
					Core.service_registry_destroy(cast(^Core.Service_Registry)op.target)
				case .RK_Resource:
					Core.resource_registry_destroy(cast(^Core.Resource_Registry)op.target)
				case .RK_Event:
					Core.event_registry_destroy(cast(^Core.Event_Registry)op.target)
				case .RK_EngineState:
					engine_state_destroy()
					Schema.schema_registry_destroy(&Schema.GLOBAL_SCHEMAS)
					Core.asset_db_destroy(&Core.GLOBAL_ASSET_DB)
				}
			}
		}
		delete(rollback)
	}

	if !Core.engine_camera_subsystem_init() {
		log.error("[Engine] camera subsystem init failed")
		return false
	}

	if !Core.engine_socket_subsystem_init() {
		log.error("[Engine] socket subsystem init failed")
		return false
	}

	if !Project_IO.load_project_settings_toml() {
		Project_IO.setup_default_project_settings_toml()
	}

	if GLOBAL_ENGINE_STATE != nil {
		GLOBAL_ENGINE_STATE.session_config = engine_session_config(run_editor)
		log.infof("[Engine] session mode: %s", Core.session_mode_name(GLOBAL_ENGINE_STATE.session_config.mode))
	}

	if !registry_init_with_rollback(&rollback, rawptr(&GLOBAL_MODULE_MANAGER), context.allocator, .RK_Module) do return false
	if !registry_init_with_rollback(&rollback, rawptr(&GLOBAL_EXTENSION_MANAGER), context.allocator, .RK_Extension) do return false
	if !registry_init_with_rollback(&rollback, rawptr(&GLOBAL_PLUGIN_MANAGER), context.allocator, .RK_Plugin) do return false
	if !registry_init_with_rollback(&rollback, rawptr(&Core.GLOBAL_SERVICE_REGISTRY), context.allocator, .RK_Service) do return false
	if !registry_init_with_rollback(&rollback, rawptr(&Core.GLOBAL_RESOURCE_REGISTRY), context.allocator, .RK_Resource) do return false
	if !registry_init_with_rollback(&rollback, rawptr(&Core.GLOBAL_EVENT_REGISTRY), context.allocator, .RK_Event) do return false

	if !Core.engine_map_state_register(&Core.GLOBAL_SERVICE_REGISTRY) {
		log.warn("[Engine] map state service registration failed")
	}
	if !Core.engine_anim_event_state_register(&Core.GLOBAL_SERVICE_REGISTRY) {
		log.warn("[Engine] animation event state service registration failed")
	}
	if !Core.engine_camera_state_register(&Core.GLOBAL_SERVICE_REGISTRY) {
		log.warn("[Engine] camera state service registration failed")
	}
	if !Core.engine_controller_state_register(&Core.GLOBAL_SERVICE_REGISTRY) {
		log.warn("[Engine] controller state service registration failed")
	}
	if !Core.engine_runtime_terrain_state_register(&Core.GLOBAL_SERVICE_REGISTRY) {
		log.warn("[Engine] runtime terrain state service registration failed")
	}
	Core.engine_quit_providers_init()

	if !engine_runtime_init(context.allocator) || !engine_runtime_register() {
		log.error("[Engine] runtime service init failed")
		return false
	}

	// Load and register every component before activating anything. Extensions
	// register through module services (for example BF_GPU's renderer extension
	// point) during module_register, so they must be registered before the
	// renderer module activates and initializes its backend.
	if !component_manager_load_project(&GLOBAL_MODULE_MANAGER, Core.GLOBAL_PROJECT_SETTINGS.modules) do return false

	// Plugins are runtime components and may provide services consumed by editor
	// extensions, so load them before extensions.
	if !component_manager_load_project(&GLOBAL_PLUGIN_MANAGER, Core.GLOBAL_PROJECT_SETTINGS.plugins) do return false

	if !component_manager_load_project(&GLOBAL_EXTENSION_MANAGER, Core.GLOBAL_PROJECT_SETTINGS.extensions) do return false

	if !component_manager_resolve(&GLOBAL_MODULE_MANAGER) do return false
	if !component_manager_resolve(&GLOBAL_PLUGIN_MANAGER) do return false
	if !component_manager_resolve(&GLOBAL_EXTENSION_MANAGER) do return false

	if !component_manager_activate_all(&GLOBAL_MODULE_MANAGER) do return false
	if !component_manager_activate_all(&GLOBAL_PLUGIN_MANAGER) do return false
	if !component_manager_activate_all(&GLOBAL_EXTENSION_MANAGER) do return false

	if !Core.RUN_EDITOR {
		engine_boot_load_map()
	}
	Core.engine_debug_view_subsystem_init()

	if app != nil && app.on_init != nil {
		log.info("[Engine] Engine_App_Interface.on_init()")
		app.on_init()
	}

	engine_bootstrap_replication_session()

	if world_raw := engine_get_ecs_world(); world_raw != nil {
		engine_world_handle = Core.World_Handle{ptr = world_raw}
	}
	engine_self_handle = Core.Engine_Handle{ptr = rawptr(&Core.ENGINE_RUNNING)}

	if !scheduler_build() do return false
	if !scheduler_start_workers() do return false

	fmt.println("")
	fmt.println("Engine initialization complete.")
	Core.ENGINE_RUNNING = true
	return true
}

registry_kind :: enum {
	RK_Module,
	RK_Extension,
	RK_Plugin,
	RK_Service,
	RK_Resource,
	RK_Event,
	RK_EngineState,
}

registry_init_with_rollback :: proc(
	rollback: ^[dynamic]Rollback_Op,
	target: rawptr,
	allocator: mem.Allocator,
	kind: registry_kind,
) -> bool {
	ok := false
	switch kind {
	case .RK_Module:
		cm := cast(^Component_Manager)target
		ok = component_manager_init(cm, allocator, .Module)
	case .RK_Extension:
		cm := cast(^Component_Manager)target
		ok = component_manager_init(cm, allocator, .Extension)
	case .RK_Plugin:
		cm := cast(^Component_Manager)target
		ok = component_manager_init(cm, allocator, .Plugin)
	case .RK_Service:
		sr := cast(^Core.Service_Registry)target
		ok = Core.service_registry_init(sr, allocator)
	case .RK_Resource:
		rr := cast(^Core.Resource_Registry)target
		ok = Core.resource_registry_init(rr, allocator)
	case .RK_Event:
		er := cast(^Core.Event_Registry)target
		ok = Core.event_registry_init(er, allocator)
	case .RK_EngineState:
		ok = true
	}
	if !ok do return false
	append(rollback, Rollback_Op{kind = kind, target = target})
	return true
}

// bind_entity_system_runtime binds a schema-authored entity system (for example
// "ai_wander") to a game/project runtime callback. The editor uses the same
// binding to determine whether the system is available.
bind_entity_system_runtime :: proc(
	system_key, runtime_system: string,
	execute: Core.Entity_System_Execute_Proc,
	user_data: rawptr = nil,
) -> bool {
	return Schema.system_schema_bind_runtime(
		&Schema.GLOBAL_SCHEMAS.systems,
		system_key,
		runtime_system,
		execute,
		user_data,
	)
}

engine_quit :: proc() {
	Core.ENGINE_RUNNING = false
}


@(private)
GLOBAL_ENGINE_STATE: ^Core.Engine_State

@(private)
ENGINE_STATE_ALLOCATOR: mem.Allocator

engine_state_get :: proc() -> ^Core.Engine_State {
	return GLOBAL_ENGINE_STATE
}

@(private)
engine_bootstrap_replication_session :: proc() {
	if GLOBAL_ENGINE_STATE == nil do return
	config := GLOBAL_ENGINE_STATE.session_config
	switch config.mode {
	case .Offline:
		return
	case .Dedicated_Server:
		if !Core.engine_replication_start_dedicated_server(config) {
			log.warn("[Engine] dedicated replication session failed to start")
		}
	case .Listen_Server:
		if !Core.engine_replication_start_listen_server(config) {
			log.warn("[Engine] listen replication session failed to start")
		}
	case .Client:
		if !Core.engine_replication_connect_client(config) {
			log.warn("[Engine] client replication session failed to start")
		}
	}
}

@(private)
engine_session_config :: proc(run_editor: bool) -> Core.Session_Config {
	config := Core.session_config_default()
	if ps := Core.project_settings_get(); ps != nil {
		settings := ps.network_settings
		config.mode = settings.default_mode
		if settings.port > 0 do config.port = settings.port
		if settings.max_players > 0 do config.max_players = settings.max_players
		config.server_name = settings.server_name
		config.map_key = ps.startup_map
	}
	when Core.RUN_HEADLESS {
		config.mode = .Dedicated_Server
	} else {
		if run_editor do config.mode = .Offline
	}
	config = Core.session_config_parse_env(config)
	if len(os.args) > 1 {
		config = Core.session_config_parse_args(os.args[1:], config)
	}
	return config
}

@(private)
engine_state_init :: proc(allocator: mem.Allocator) -> bool {
	if GLOBAL_ENGINE_STATE != nil do return false
	GLOBAL_ENGINE_STATE = new(Core.Engine_State, allocator)
	GLOBAL_ENGINE_STATE.quit_requested = false
	GLOBAL_ENGINE_STATE.pump_names     = make([dynamic]string, allocator)
	GLOBAL_ENGINE_STATE.pump_procs     = make([dynamic]Core.Platform_Pump_Proc, allocator)
	GLOBAL_ENGINE_STATE.pump_count     = 0
	GLOBAL_ENGINE_STATE.register_pump  = engine_register_platform_pump
	GLOBAL_ENGINE_STATE.register_quit_provider = Core.engine_register_quit_provider
	GLOBAL_ENGINE_STATE.unregister_quit_provider = Core.engine_unregister_quit_provider
	Core.engine_sdk_bind_engine_state(GLOBAL_ENGINE_STATE)
	ENGINE_STATE_ALLOCATOR              = allocator
	return true
}

@(private)
engine_state_destroy :: proc() {
	if GLOBAL_ENGINE_STATE == nil do return
	Core.engine_sdk_bind_engine_state(nil)
	delete(GLOBAL_ENGINE_STATE.pump_names)
	delete(GLOBAL_ENGINE_STATE.pump_procs)
	free(GLOBAL_ENGINE_STATE, ENGINE_STATE_ALLOCATOR)
	GLOBAL_ENGINE_STATE = nil
}

engine_register_platform_pump :: proc(name: string, pump: Core.Platform_Pump_Proc) -> bool {
	if GLOBAL_ENGINE_STATE == nil do return false
	if len(name) == 0 || pump == nil do return false
	for n in GLOBAL_ENGINE_STATE.pump_names {
		if n == name do return false
	}
	append(&GLOBAL_ENGINE_STATE.pump_names, name)
	append(&GLOBAL_ENGINE_STATE.pump_procs, pump)
	GLOBAL_ENGINE_STATE.pump_count = len(GLOBAL_ENGINE_STATE.pump_procs)
	return true
}

@(private)
engine_run_platform_pumps :: proc() {
	if GLOBAL_ENGINE_STATE == nil do return
	for p in GLOBAL_ENGINE_STATE.pump_procs {
		if p != nil do p()
	}
}

@(private)
engine_target_frame_ms :: proc() -> f32 {
	rs := &Core.GLOBAL_PROJECT_SETTINGS.renderer_settings
	if rs.frame_rate_limit > 0 {
		return 1000.0 / f32(rs.frame_rate_limit)
	}
	return 1000.0 / 60.0
}

run :: proc() {
	fmt.println("")
	fmt.println("========================================")
	fmt.println(" ENGINE RUN")
	fmt.println("========================================")

	if GLOBAL_SCHEDULER_SERVICE == nil {
		fmt.println("[Engine] No scheduler service; running on_pre_tick / on_present only.")
	}

	last_tick := time.tick_now()

	frame_index: u64 = 0

	ENGINE_MAX_DT_S :: f32(1.0 / 30.0)

	first_frame := true

	ENGINE_RUN: for Core.ENGINE_RUNNING {
		engine_run_platform_pumps()

		if GLOBAL_ENGINE_STATE != nil && GLOBAL_ENGINE_STATE.quit_requested {
			break ENGINE_RUN
		}
		if Core.engine_poll_quit() {
			break ENGINE_RUN
		}

		now_tick := time.tick_now()
		if first_frame {
			last_tick = now_tick
			first_frame = false
		}
		d := time.tick_diff(last_tick, now_tick)
		last_tick = now_tick

		dt := f32(time.duration_seconds(d))
		if dt > ENGINE_MAX_DT_S do dt = ENGINE_MAX_DT_S
		if dt < 0 do dt = 0

		frame := Core.Scheduler_Frame {
			world       = engine_world_handle,
			engine      = engine_self_handle,
			dt          = dt,
			frame_index = frame_index,
			target_frame_ms = engine_target_frame_ms(),
		}

		if GLOBAL_SCHEDULER_SERVICE != nil {
			GLOBAL_SCHEDULER_SERVICE.begin_frame(GLOBAL_SCHEDULER_SERVICE, rawptr(&frame))
		}

		if GLOBAL_APP_INTERFACE != nil && GLOBAL_APP_INTERFACE.on_pre_tick != nil {
			GLOBAL_APP_INTERFACE.on_pre_tick(dt, frame_index)
		}

		if GLOBAL_SCHEDULER_SERVICE != nil {
			GLOBAL_SCHEDULER_SERVICE.run(GLOBAL_SCHEDULER_SERVICE)
		}

		if GLOBAL_SCHEDULER_SERVICE != nil {
			GLOBAL_SCHEDULER_SERVICE.wait(GLOBAL_SCHEDULER_SERVICE)
		}

		// Safe main-thread point: all workers have quiesced for this frame.
		engine_runtime_pump()
		Core.engine_map_travel_pump()

		if GLOBAL_APP_INTERFACE != nil && GLOBAL_APP_INTERFACE.on_present != nil {
			GLOBAL_APP_INTERFACE.on_present(dt, frame_index)
		}

		frame_index += 1
	}

	fmt.println("ENGINE RUN EXITED")
}

destroy :: proc() -> bool {
	Project_IO.cleanup_project_settings(Core.project_settings_get())
	fmt.println("")
	fmt.println("========================================")
	fmt.println(" ENGINE DESTROY")
	fmt.println("========================================")

	Core.ENGINE_RUNNING = false

	if GLOBAL_APP_INTERFACE != nil && GLOBAL_APP_INTERFACE.on_shutdown != nil {
		log.info("[Engine] Engine_App_Interface.on_shutdown()")
		GLOBAL_APP_INTERFACE.on_shutdown()
	}

	engine_runtime_shutdown()

	Core.engine_camera_subsystem_destroy()
	Core.engine_socket_subsystem_destroy()
	Core.controller_subsystem_destroy()

	Core.engine_runtime_terrain_release()

	log.info("[Engine] deactivate extensions")
	component_manager_deactivate_all(&GLOBAL_EXTENSION_MANAGER)
	log.info("[Engine] deactivate plugins")
	component_manager_deactivate_all(&GLOBAL_PLUGIN_MANAGER)
	log.info("[Engine] deactivate modules")
	component_manager_deactivate_all(&GLOBAL_MODULE_MANAGER)

	log.info("[Engine] scheduler shutdown")
	scheduler_shutdown()

	log.info("[Engine] unload extensions")
	component_manager_unload_all(&GLOBAL_EXTENSION_MANAGER)
	log.info("[Engine] unload plugins")
	component_manager_unload_all(&GLOBAL_PLUGIN_MANAGER)
	log.info("[Engine] unload modules")
	component_manager_unload_all(&GLOBAL_MODULE_MANAGER)

	log.info("[Engine] destroy registries")
	Core.event_registry_destroy(&Core.GLOBAL_EVENT_REGISTRY)
	Core.engine_anim_event_state_destroy()
	Core.resource_registry_destroy(&Core.GLOBAL_RESOURCE_REGISTRY)
	Core.service_registry_destroy(&Core.GLOBAL_SERVICE_REGISTRY)

	log.info("[Engine] destroy managers")
	component_manager_destroy(&GLOBAL_MODULE_MANAGER)
	component_manager_destroy(&GLOBAL_EXTENSION_MANAGER)
	component_manager_destroy(&GLOBAL_PLUGIN_MANAGER)

	engine_world_handle = {}
	engine_self_handle = {}
	Core.engine_quit_providers_destroy()
	GLOBAL_APP_INTERFACE = nil

	Schema.schema_registry_destroy(&Schema.GLOBAL_SCHEMAS)
	Core.asset_db_destroy(&Core.GLOBAL_ASSET_DB)
	engine_state_destroy()

	log.destroy_console_logger(context.logger)
	return true
}


GLOBAL_SCHEDULER_SERVICE: ^Core.Scheduler_Service

@(private)
engine_world_handle: Core.World_Handle
@(private)
engine_self_handle: Core.Engine_Handle

@(private)
system_runs_in_build :: proc(info: Core.System_Info) -> bool {
	return system_runs_in_build_ex(info, Core.RUN_EDITOR, Core.RUN_HEADLESS, PIE_ACTIVE)
}

@(private)
system_runs_in_build_ex :: proc(
	info: Core.System_Info,
	editor, headless, pie: bool,
) -> bool {
	if headless && .GPU in info.flags do return false
	switch info.domain {
	case .Any:
		return true
	case .Editor:
		return editor
	case .Game:
		return !editor || pie
	}
	return false
}

@(private)
build_domain_label :: proc() -> string {
	when Core.RUN_HEADLESS {
		return "headless"
	} else {
		return Core.RUN_EDITOR ? "editor" : "game"
	}
}

@(private)
system_domain_name :: proc(domain: Core.System_Domain) -> string {
	switch domain {
	case .Any:
		return "any"
	case .Editor:
		return "editor"
	case .Game:
		return "game"
	}
	return "unknown"
}

@(private)
system_skip_reason :: proc(info: Core.System_Info) -> string {
	when Core.RUN_HEADLESS {
		if .GPU in info.flags do return "gpu (headless)"
	}
	return system_domain_name(info.domain)
}

@(private)
scheduler_tally_manager :: proc(
	manager: ^Component_Manager,
	build: string,
	compiled: ^[3]int,
	skipped: ^int,
) -> int {
	registry := &manager.registry
	kind := component_kind_name(registry.kind)
	total := 0

	it := hm.dynamic_iterator_make(&registry.slots)
	for component, _ in hm.iterate(&it) {
		included := 0
		for reg_sys in component.registration.systems {
			if !system_runs_in_build(reg_sys.info) {
				skipped^ += 1
				log.infof(
					"[Scheduler] %s build skips '%s' from '%s' (reason=%s)",
					build, reg_sys.name, component.id_name,
					system_skip_reason(reg_sys.info),
				)
				continue
			}
			included += 1
			compiled[int(reg_sys.info.domain)] += 1
			log.debugf(
				"[Scheduler] %s build runs '%s' from '%s' (domain=%s)",
				build, reg_sys.name, component.id_name,
				system_domain_name(reg_sys.info.domain),
			)
		}
		if len(component.registration.systems) > 0 {
			log.infof(
				"[Scheduler] %s %s contributes %d/%d systems",
				kind, component.id_name, included, len(component.registration.systems),
			)
		}
		total += included
	}
	return total
}

@(private)
scheduler_collect_manager :: proc(
	manager: ^Component_Manager,
	combined: [dynamic]Core.System_Entry,
	name_index: ^map[string]int,
	next_id: ^u32,
) {
	registry := &manager.registry
	it := hm.dynamic_iterator_make(&registry.slots)
	for component, _ in hm.iterate(&it) {
		for reg_sys in component.registration.systems {
			if !system_runs_in_build(reg_sys.info) do continue
			info := reg_sys.info
			Core.engine_system_scope_apply(reg_sys.name, &info)
			slot := next_id^ - 1
			combined[slot] = Core.System_Entry {
				name     = reg_sys.name,
				callback = reg_sys.execute,
				info     = info,
				id       = Core.System_ID(next_id^),
			}
			name_index^[reg_sys.name] = int(slot)
			next_id^ += 1
		}
	}
}

scheduler_build :: proc() -> bool {
	handle, ok := Core.service_find(&Core.GLOBAL_SERVICE_REGISTRY, Core.BF_DAG_SCHEDULER_SERVICE_NAME)
	if !ok {
		log.warn("[Scheduler] BF_DAG.Scheduler service not registered — running without a scheduler.")
		return true
	}

	instance := Core.service_get(&Core.GLOBAL_SERVICE_REGISTRY, handle)
	if instance == nil {
		log.error("[Scheduler] BF_DAG.Scheduler service instance is nil.")
		return false
	}

	service := cast(^Core.Scheduler_Service)instance
	GLOBAL_SCHEDULER_SERVICE = service

	Core.game_registry_init_if_needed()
	game_systems := Core.GLOBAL_GAME_SYSTEMS[:]

	build := build_domain_label()
	compiled := [3]int{}
	skipped := 0

	game_total := 0
	for sys in game_systems {
		if !system_runs_in_build(sys.info) {
			skipped += 1
			log.infof(
				"[Scheduler] %s build skips '%s' (reason=%s)",
				build, sys.name, system_skip_reason(sys.info),
			)
			continue
		}
		game_total += 1
		compiled[int(sys.info.domain)] += 1
		log.debugf(
			"[Scheduler] %s build runs '%s' (domain=%s)",
			build, sys.name, system_domain_name(sys.info.domain),
		)
	}

	module_total := scheduler_tally_manager(&GLOBAL_MODULE_MANAGER, build, &compiled, &skipped)
	plugin_total := scheduler_tally_manager(&GLOBAL_PLUGIN_MANAGER, build, &compiled, &skipped)
	extension_total := scheduler_tally_manager(&GLOBAL_EXTENSION_MANAGER, build, &compiled, &skipped)

	dynamic_snapshot := engine_runtime_dynamic_systems(context.allocator)
	defer if dynamic_snapshot != nil do delete(dynamic_snapshot)
	dynamic_total := 0
	for sys in dynamic_snapshot {
		if !system_runs_in_build(sys.info) {
			skipped += 1
			continue
		}
		dynamic_total += 1
		compiled[int(sys.info.domain)] += 1
	}

	total := game_total + module_total + plugin_total + extension_total + dynamic_total
	if total == 0 {
		log.infof("[Scheduler] %s build: no systems registered.", build)
		return true
	}

	next_id: u32 = 1

	combined := make([dynamic]Core.System_Entry, total, context.allocator)
	defer delete(combined)

	name_index := make(map[string]int, total, context.allocator)
	defer delete(name_index)

	for &sys, _ in game_systems {
		if !system_runs_in_build(sys.info) do continue
		Core.engine_system_scope_apply(sys.name, &sys.info)
		sys.id = Core.System_ID(next_id)
		combined[next_id - 1] = sys
		name_index[sys.name] = int(next_id - 1)
		next_id += 1
	}

	scheduler_collect_manager(&GLOBAL_MODULE_MANAGER, combined, &name_index, &next_id)
	scheduler_collect_manager(&GLOBAL_PLUGIN_MANAGER, combined, &name_index, &next_id)
	scheduler_collect_manager(&GLOBAL_EXTENSION_MANAGER, combined, &name_index, &next_id)

	for sys in dynamic_snapshot {
		if !system_runs_in_build(sys.info) do continue
		if _, exists := name_index[sys.name]; exists {
			log.warnf("[Scheduler] dynamic system '%s' collides with a registered system", sys.name)
			continue
		}
		info := sys.info
		Core.engine_system_scope_apply(sys.name, &info)
		combined[next_id - 1] = Core.System_Entry{
			name     = sys.name,
			callback = sys.execute,
			info     = info,
			id       = Core.System_ID(next_id),
		}
		name_index[sys.name] = int(next_id - 1)
		next_id += 1
	}
	resize(&combined, int(next_id - 1))

	deps := make([dynamic]Core.System_Dependency, len(Core.GLOBAL_GAME_DEPENDENCIES), context.allocator)
	defer delete(deps)
	dropped_deps := 0

	for dep in Core.GLOBAL_GAME_DEPENDENCIES {
		before_idx, ok1 := name_index[dep.before_name]
		after_idx,  ok2 := name_index[dep.after_name]
		if !ok1 || !ok2 {
			dropped_deps += 1
			log.warnf(
				"[Scheduler] dropping unresolved dependency '%s' -> '%s'",
				dep.before_name,
				dep.after_name,
			)
			continue
		}
		append(&deps, Core.System_Dependency{
			before = combined[before_idx].id,
			after  = combined[after_idx].id,
		})
	}

	systems_ptr := rawptr(&combined[0]) if len(combined) > 0 else nil
	deps_ptr    := rawptr(&deps[0])    if len(deps)    > 0 else nil

	ok_build := service.build(
		service,
		systems_ptr,
		len(combined),
		deps_ptr,
		len(deps),
		context.allocator,
	)

	if !ok_build {
		log.error("[Scheduler] BF_DAG build failed.")
		return false
	}

	log.infof(
		"[Scheduler] %s build: compiled %d system(s) (any=%d editor=%d game=%d; registry=%d, modules=%d, extensions=%d, dynamic=%d), skipped=%d, dropped_deps=%d",
		build, len(combined),
		compiled[int(Core.System_Domain.Any)],
		compiled[int(Core.System_Domain.Editor)],
		compiled[int(Core.System_Domain.Game)],
		game_total, module_total, extension_total, dynamic_total, skipped, dropped_deps,
	)
	return true
}

scheduler_start_workers :: proc() -> bool {
	if GLOBAL_SCHEDULER_SERVICE == nil do return true
	GLOBAL_SCHEDULER_SERVICE.start_workers(GLOBAL_SCHEDULER_SERVICE)
	return true
}

scheduler_shutdown :: proc() {
	if GLOBAL_SCHEDULER_SERVICE == nil do return
	if GLOBAL_SCHEDULER_SERVICE.destroy != nil {
		GLOBAL_SCHEDULER_SERVICE.destroy(GLOBAL_SCHEDULER_SERVICE)
	}
	GLOBAL_SCHEDULER_SERVICE = nil
}

engine_scheduler_get :: proc() -> ^Core.Scheduler_Service {
	return GLOBAL_SCHEDULER_SERVICE
}

engine_get_ecs_world :: proc() -> rawptr {
	handle, ok := Core.service_find(&Core.GLOBAL_SERVICE_REGISTRY, "BF_ECS.World")
	if !ok do return nil
	return Core.service_get(&Core.GLOBAL_SERVICE_REGISTRY, handle)
}
