// Engine/src/Modules/BF_Graph/BF_Graph.odin
//
// Runtime node-graph module. Owns the GUI-free graph document, the Script node
// catalog and the script VM. Catalog registration is explicit (triggered here
// and lazily by Graph_Catalog); there are no @(init) globals. The editor loads
// `.bgraph` files written by CalcUI and the runtime parses the same text.
package BF_Graph

import "core:log"
import "../../Core"

// === MODULE_IDENTITY (parsed by rbs) ===
IDENTITY :: Core.Lib_Descriptor {
	api_version      = Core.LIB_API_VERSION,
	name             = "BF_Graph",
	version          = Core.Version{0, 0, 1},
	author           = "armscream",
	description      = "Runtime node-graph evaluator and Script VM with a GUI-free `.bgraph` document model.",
	component_kind   = .Module,
	type             = .Scripting,
	flags            = {.Runtime},
	capabilities     = {.Scripting},
	dependencies     = {},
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

when #config(BUILDING_BF_GRAPH_DLL, false) {
	@(export)
	bifrost_lib_get_api :: proc() -> ^Core.LIB_API {
		return &MODULE_API
	}
}

module_load :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	context.logger = log.create_console_logger()
	Graph_Catalog()
	log.info("[Graph] loaded")
	return true
}

module_register :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	Graph_Catalog()
	return true
}

module_activate :: proc(ctx: ^Core.Lib_Context) -> bool {
	_ = ctx
	log.info("[Graph] activated")
	return true
}

module_deactivate :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
}

module_unload :: proc(ctx: ^Core.Lib_Context) {
	_ = ctx
	Graph_Catalog_Shutdown()
	log.info("[Graph] unloaded")
}
