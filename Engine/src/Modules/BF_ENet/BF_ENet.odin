package BF_ENet

import "core:log"
import "../../Core"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version      = Core.LIB_API_VERSION,
	name             = "BF_ENet",
	version          = Core.Version{0, 0, 1},
	author           = "armscream",
	description      = "Transport-agnostic networking: channels, secure handshake, MTU fragmentation, connection limits and GNS backend.",
	component_kind   = .Module,
	type             = .Other,
	flags            = {.Runtime, .Provides_Service},
	capabilities     = {.Networking},
	dependency_count = 0,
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

when #config(BUILDING_BF_ENET_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	log.info("[ENet] module loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = enet_register_service(ctx)
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	log.info("[ENet] active")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	log.info("[ENet] unloaded")
}
