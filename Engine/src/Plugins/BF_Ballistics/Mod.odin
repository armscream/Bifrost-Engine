// Engine/src/Plugins/BF_Ballistics/Mod.odin
//
// BF_Ballistics is an optional runtime plugin that provides ballistic
// profiles, armor materials, multi-shot spread groups, penetration/ricochet
// resolution, explosions and events on top of BF_Box3D_Physics. It never links
// vendor:box3d: every spatial query goes through the cached physics vtable.

package BF_Ballistics

import "core:log"
import "core:sync"

import Core "../../Core"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version      = Core.LIB_API_VERSION,
	name             = "BF_Ballistics",
	version          = Core.Version{0, 0, 1},
	author           = "armscream",
	description      = "Optional ballistics plugin: profiles, armor materials, spread groups, penetration/ricochet, explosions and events.",
	component_kind   = .Plugin,
	type             = .Physics,
	flags            = {.Runtime, .Provides_Service},
	capabilities     = {.Physics, .Custom},
	dependencies     = {
		{
			name            = "BF_Box3D_Physics",
			min_version     = Core.Version{0, 0, 1},
			max_version     = Core.Version{9, 9, 9},
			has_max_version = true,
			has_min_version = true,
			optional        = false,
		},
		{
			name            = "BF_ECS",
			min_version     = Core.Version{0, 0, 1},
			max_version     = Core.Version{9, 9, 9},
			has_max_version = true,
			has_min_version = true,
			optional        = false,
		},
		{
			name            = "BF_REP",
			min_version     = Core.Version{0, 0, 1},
			max_version     = Core.Version{9, 9, 9},
			has_max_version = true,
			has_min_version = true,
			optional        = true,
		},
	},
	dependency_count = 3,
}
// === END MODULE_IDENTITY ===

MODULE_API := Core.LIB_API {
	descriptor = IDENTITY,
	load       = module_load,
	register   = module_register,
	activate   = module_activate,
	deactivate = module_deactivate,
	unload     = module_unload,
}

when #config(BUILDING_BF_BALLISTICS_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	if !ballistics_init() {
		log.error("[BALLISTICS] init failed")
		return false
	}
	log.info("[BALLISTICS] loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	// Bind the host project settings (asset root) and service registry so the
	// plugin's Core copies resolve assets and cache the physics vtable.
	_ = Core.project_settings_from_lib(ctx)
	if registry_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY,
		Core.SERVICE_REGISTRY_API_VERSION,
	); registry_raw != nil {
		Core.engine_sdk_bind_registry(cast(^Core.Service_Registry)registry_raw)
	}
	if asset_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_ASSET_DB,
		Core.ASSET_DB_API_VERSION,
	); asset_raw != nil {
		ballistics_set_asset_db(cast(^Core.Asset_DB)asset_raw)
	}
	BALLISTICS.physics = Core.engine_physics_service_abi()

	api_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	)
	if api_raw == nil {
		log.error("[BALLISTICS] component registration interface unavailable")
		return false
	}
	api := cast(^Core.Component_Registration_API)api_raw
	service := new(Ballistics_Service, context.allocator)
	if service == nil {
		log.error("[BALLISTICS] failed to allocate service vtable")
		return false
	}
	service^ = ballistics_service_build()
	if !api.add_service(ctx, Core.Service_Registration {
		name     = Core.BALLISTICS_SERVICE_NAME,
		instance = cast(rawptr)service,
		destroy  = ballistics_service_destroy_wrapper,
	}) {
		log.error("[BALLISTICS] failed to register ballistics service")
		free(service, context.allocator)
		return false
	}
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	api_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	)
	if api_raw == nil {
		log.warn("[BALLISTICS] component registration interface unavailable; step system skipped")
		return true
	}
	api := cast(^Core.Component_Registration_API)api_raw
	system := Core.System_Registration {
		name    = "BF_Ballistics.Step",
		execute = ballistics_step_system,
		info    = Core.System_Info {
			stage  = .Update,
			domain = .Game,
		},
	}
	if !api.add_system(ctx, system) {
		log.error("[BALLISTICS] failed to register step system")
		return false
	}
	log.info("[BALLISTICS] activated")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	sync.mutex_lock(&BALLISTICS.lock)
	if BALLISTICS.initialized do ballistics_reset_runtime_locked()
	sync.mutex_unlock(&BALLISTICS.lock)
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	ballistics_shutdown()
	log.info("[BALLISTICS] unloaded")
}

@(private)
ballistics_step_system :: proc(raw_ctx: rawptr) {
	dt := f32(1.0 / 60.0)
	if ctx := cast(^Core.Scheduler_System_Context)raw_ctx; ctx != nil && ctx.frame != nil {
		if ctx.frame.dt > 0 do dt = ctx.frame.dt
	}
	ballistics_service_step(dt)
}
