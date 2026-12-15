// Engine/src/Modules/BF_Agent/Mod.odin
//
// NPC AI and navigation module. Registers BF_Agent.Nav (grid navmesh) and
// BF_Agent.Agent (AI_Wander runtime commands) services, binds the built-in
// "ai_wander" system schema to the module's runtime implementation, and drives
// asynchronous nav builds from a .PreUpdate DAG system.
package BF_Agent

import "base:runtime"
import "core:log"
import "../../Core"
import CoreSchema "../../Core/Schema"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version      = Core.LIB_API_VERSION,
	name             = "BF_Agent",
	version          = Core.Version{0, 0, 1},
	author           = "armscream",
	description      = "NPC AI and navigation: terrain-aware grid navmesh service and AI_Wander entity system.",
	component_kind   = .Module,
	type             = .Other,
	flags            = {.Runtime, .Provides_Service},
	capabilities     = {.Navigation},
	dependencies     = {
		{
			name            = "BF_DAG",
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
			optional        = true,
		},
	},
	dependency_count = 2,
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

when #config(BUILDING_BF_AGENT_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

@(private)
MODULE_STATE :: struct {
	allocator:    runtime.Allocator,
	service_reg:  ^Core.Service_Registry,
	schema_reg:   ^CoreSchema.Schema_Registry,
	nav_service:  ^Core.Nav_Service_ABI,
	agent_service: ^Core.Agent_Service_ABI,
	nav_runtime:  Nav_Runtime,
	agent_runtime: Agent_Runtime,
	initialized:  bool,
}

@(private)
MODULE_STATE_VALUE := MODULE_STATE{}

@(private = "file")
component_registration_api :: proc(ctx: ^Core.Lib_Context) -> ^Core.Component_Registration_API {
	if ctx == nil do return nil
	raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	)
	if raw == nil do return nil
	return cast(^Core.Component_Registration_API)raw
}

@(private = "file")
service_registry_from_lib :: proc(ctx: ^Core.Lib_Context) -> ^Core.Service_Registry {
	if ctx == nil do return nil
	raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY,
		Core.SERVICE_REGISTRY_API_VERSION,
	)
	if raw == nil do return nil
	return cast(^Core.Service_Registry)raw
}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	context.logger = log.create_console_logger()
	log.info("[BF_Agent] loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	MODULE_STATE_VALUE.allocator = context.allocator
	MODULE_STATE_VALUE.service_reg = service_registry_from_lib(ctx)
	if MODULE_STATE_VALUE.service_reg != nil {
		Core.engine_sdk_bind_registry(MODULE_STATE_VALUE.service_reg)
	}
	if !MODULE_STATE_VALUE.initialized {
		nav_runtime_init(&MODULE_STATE_VALUE.nav_runtime, MODULE_STATE_VALUE.allocator)
		agent_runtime_init(&MODULE_STATE_VALUE.agent_runtime, MODULE_STATE_VALUE.allocator)
		MODULE_STATE_VALUE.initialized = true
	}

	// Bind the core-authored "ai_wander" schema to this module's runtime. When
	// BF_Agent is not loaded, execute_entity stays nil and the editor flags the
	// system unavailable; the entity runner skips it safely.
	if raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_SCHEMA_REGISTRY,
		Core.SCHEMA_REGISTRY_API_VERSION,
	); raw != nil {
		MODULE_STATE_VALUE.schema_reg = cast(^CoreSchema.Schema_Registry)raw
		if !agent_bind_schema(MODULE_STATE_VALUE.schema_reg) {
			log.warn("[BF_Agent] schema registry missing ai_wander; runtime binding skipped")
		}
	} else {
		log.warn("[BF_Agent] schema_registry interface unavailable; ai_wander runtime binding skipped")
	}

	api := component_registration_api(ctx)
	if api == nil {
		log.warn("[BF_Agent] component_registration interface unavailable; services not registered")
		return true
	}
	if !register_nav_service(ctx, api) {
		log.error("[BF_Agent] failed to register BF_Agent.Nav")
		return false
	}
	if !register_agent_service(ctx, api) {
		log.error("[BF_Agent] failed to register BF_Agent.Agent")
		return false
	}
	log.info("[BF_Agent] services registered (Nav + Agent)")
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	api := component_registration_api(ctx)
	if api == nil {
		log.warn("[BF_Agent] component_registration interface unavailable; nav update system skipped")
		return true
	}
	reg := Core.System_Registration{
		name = NAV_UPDATE_SYSTEM_NAME,
		execute = nav_update_system,
		info = Core.System_Info {
			stage = .PreUpdate,
		},
	}
	if !api.add_system(ctx, reg) {
		log.error("[BF_Agent] failed to register BF_Agent.NavUpdate")
		return false
	}
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	if MODULE_STATE_VALUE.initialized {
		nav_runtime_destroy(&MODULE_STATE_VALUE.nav_runtime)
		agent_runtime_destroy(&MODULE_STATE_VALUE.agent_runtime)
		MODULE_STATE_VALUE.initialized = false
	}
	MODULE_STATE_VALUE.nav_service = nil
	MODULE_STATE_VALUE.agent_service = nil
	MODULE_STATE_VALUE.schema_reg = nil
	MODULE_STATE_VALUE.service_reg = nil
	log.info("[BF_Agent] unloaded")
}

NAV_UPDATE_SYSTEM_NAME :: "BF_Agent.NavUpdate"
