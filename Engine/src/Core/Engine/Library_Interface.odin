package Engine

import "core:log"

import Core ".."
import Schema "../Schema"

@(private)
Core_Lib_Context :: struct {
	manager:           rawptr,
	component_context: ^Core.Component_Context,
	project_settings:  ^Core.Project_Settings,
	engine_state:      ^Core.Engine_State,
	asset_db:          ^Core.Asset_DB,
}

@(private)
core_lib_query_interface :: proc(
	user_data: rawptr,
	interface_id: cstring,
	version: u32,
) -> rawptr {
	if interface_id == nil do return nil

	switch interface_id {
	case Core.CORE_LIB_INTERFACE_PROJECT_SETTINGS:
		if version != Core.PROJECT_SETTINGS_API_VERSION do return nil
		if user_data == nil do return nil
		core_ctx := cast(^Core_Lib_Context)user_data
		if core_ctx.project_settings == nil do return nil
		return cast(rawptr)core_ctx.project_settings

	case Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION:
		if version != Core.COMPONENT_REGISTRATION_API_VERSION do return nil
		return cast(rawptr)&GLOBAL_COMPONENT_REGISTRATION_API

	case Core.CORE_LIB_INTERFACE_COMPONENT_CONTEXT:
		if version != Core.COMPONENT_CONTEXT_API_VERSION do return nil
		if user_data == nil do return nil
		core_ctx := cast(^Core_Lib_Context)user_data
		if core_ctx.component_context == nil do return nil
		return cast(rawptr)core_ctx.component_context


	case Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY:
		if version != Core.SERVICE_REGISTRY_API_VERSION do return nil
		return cast(rawptr)&Core.GLOBAL_SERVICE_REGISTRY
	case Core.CORE_LIB_INTERFACE_RESOURCE_REGISTRY:
		if version != Core.RESOURCE_REGISTRY_API_VERSION do return nil
		return cast(rawptr)&Core.GLOBAL_RESOURCE_REGISTRY
	case Core.CORE_LIB_INTERFACE_EVENT_REGISTRY:
		if version != Core.EVENT_REGISTRY_API_VERSION do return nil
		return cast(rawptr)&Core.GLOBAL_EVENT_REGISTRY

	case Core.CORE_LIB_INTERFACE_ENGINE_STATE:
		if version != Core.ENGINE_STATE_API_VERSION do return nil
		if user_data == nil do return nil
		core_ctx := cast(^Core_Lib_Context)user_data
		if core_ctx.engine_state == nil do return nil
		return cast(rawptr)core_ctx.engine_state

	case Core.CORE_LIB_INTERFACE_ASSET_DB:
		if version != Core.ASSET_DB_API_VERSION do return nil
		if user_data == nil do return nil
		core_ctx := cast(^Core_Lib_Context)user_data
		if core_ctx.asset_db == nil do return nil
		return cast(rawptr)core_ctx.asset_db

	case Core.CORE_LIB_INTERFACE_SCHEMA_REGISTRY:
		if version != Core.SCHEMA_REGISTRY_API_VERSION do return nil
		return cast(rawptr)&Schema.GLOBAL_SCHEMAS
	}
	return nil
}

@(private)
CORE_LIB_CONTEXT_API: Core.Lib_Context_API = {
	api_version     = Core.LIB_CONTEXT_API_VERSION,
	query_interface = core_lib_query_interface,
}


@(private)
Dynamic_Library :: struct {
	handle: rawptr,
	path:   string,
	loaded: bool,
}


@(private)
Lib_Loader :: struct {
	library: Dynamic_Library,
	api:     ^Core.LIB_API,
}

@(private)
Loaded_Lib :: struct {
	loader: Lib_Loader,
	state:  Core.Component_State,
}



@(private)
lib_loader_load :: proc(loader: ^Lib_Loader, path: string) -> bool {
	if loader == nil do return false
	if loader.library.loaded do return false
	loader.api = nil

	library, ok := dynamic_library_open(path)
	if !ok {
		log.errorf("Bifrost LIB: failed to load: %s", path)
		return false
	}
	loader.library = library

	symbol := dynamic_library_symbol(&loader.library, Core.LIB_ENTRY_POINT_NAME)
	if symbol == nil {
		log.errorf("Bifrost LIB: failed to locate entry point: %s", Core.LIB_ENTRY_POINT_NAME)
		dynamic_library_close(&loader.library)
		return false
	}

	get_api := cast(Core.Lib_Get_API_Proc)symbol
	api := get_api()
	if api == nil {
		log.errorf("Bifrost LIB: entry point returned nil API: %s", path)
		dynamic_library_close(&loader.library)
		return false
	}

	if api.descriptor.api_version != Core.LIB_API_VERSION {
		log.error(
			"Bifrost LIB: Incompatible ABI version:",
			api.descriptor.api_version,
			"expected:",
			Core.LIB_API_VERSION,
		)
		dynamic_library_close(&loader.library)
		return false
	}

	if api.load == nil ||
	   api.register == nil ||
	   api.activate == nil ||
	   api.deactivate == nil ||
	   api.unload == nil {
		log.errorf("Bifrost LIB: Missing required proc pointer, check the LIB API.")
		dynamic_library_close(&loader.library)
		return false
	}

	loader.api = api
	log.info("[LIB] Loaded:", path)
	return true
}

@(private)
lib_loader_unload :: proc(loader: ^Lib_Loader) {
	if loader == nil || !loader.library.loaded do return
	loader.api = nil
	dynamic_library_close(&loader.library)
}

@(private)
lib_loader_get_api :: proc(loader: ^Lib_Loader) -> ^Core.LIB_API {
	if loader == nil do return nil
	return loader.api
}

@(private)
lib_loader_get_descriptor :: proc(loader: ^Lib_Loader) -> ^Core.Lib_Descriptor {
	if loader == nil || loader.api == nil do return nil
	return &loader.api.descriptor
}

@(private)
lib_loader_is_loaded :: proc(loader: ^Lib_Loader) -> bool {
	if loader == nil do return false
	return loader.library.loaded
}


@(private)
loaded_lib_load :: proc(lib: ^Loaded_Lib, ctx: ^Core.Lib_Context, path: string) -> bool {
	if lib == nil || ctx == nil do return false
	if lib.state != .Unloaded do return false

	if !Core.lib_context_is_valid(ctx) {
		log.errorf("Bifrost LIB: '%s' invalid context.", path)
		return false
	}
	if !lib_loader_load(&lib.loader, path) do return false

	api := lib.loader.api
	if api == nil {
		lib_loader_unload(&lib.loader)
		return false
	}
	if !api.load(ctx) {
		lib_loader_unload(&lib.loader)
		return false
	}

	lib.state = .Loaded
	return true
}

@(private)
loaded_lib_register :: proc(lib: ^Loaded_Lib, ctx: ^Core.Lib_Context) -> bool {
	if lib == nil do return false
	if lib.loader.api == nil do return false
	if lib.state != .Loaded || ctx == nil do return false
	if !lib.loader.api.register(ctx) do return false

	lib.state = .Registered
	return true
}

@(private)
loaded_lib_activate :: proc(lib: ^Loaded_Lib, ctx: ^Core.Lib_Context) -> bool {
	if lib == nil || lib.loader.api == nil do return false
	if lib.state != .Registered || ctx == nil do return false
	if !lib.loader.api.activate(ctx) do return false

	lib.state = .Active
	return true
}

@(private)
loaded_lib_deactivate :: proc(lib: ^Loaded_Lib, ctx: ^Core.Lib_Context) -> bool {
	if lib == nil || lib.loader.api == nil do return false
	if lib.state != .Active || ctx == nil do return false
	lib.loader.api.deactivate(ctx)

	lib.state = .Registered
	return true
}

@(private)
loaded_lib_unload :: proc(lib: ^Loaded_Lib, ctx: ^Core.Lib_Context) -> bool {
	if lib == nil || lib.loader.api == nil do return false
	if lib.state == .Active || ctx == nil do return false
	if lib.state != .Registered && lib.state != .Loaded do return false
	if lib.state == .Registered do lib.loader.api.unload(ctx)

	lib_loader_unload(&lib.loader)
	lib.state = .Unloaded
	return true
}

@(private)
loaded_lib_shutdown :: proc(lib: ^Loaded_Lib, ctx: ^Core.Lib_Context) {
	if lib == nil do return
	if lib.state == .Active do loaded_lib_deactivate(lib, ctx)
	if lib.state == .Registered || lib.state == .Loaded do loaded_lib_unload(lib, ctx)
}

@(private)
loaded_lib_is_loaded :: proc(lib: ^Loaded_Lib) -> bool {
	if lib == nil do return false
	return lib.state != .Unloaded
}

@(private)
loaded_lib_is_registered :: proc(lib: ^Loaded_Lib) -> bool {
	if lib == nil do return false
	return lib.state == .Registered || lib.state == .Active
}

@(private)
loaded_lib_is_active :: proc(lib: ^Loaded_Lib) -> bool {
	if lib == nil do return false
	return lib.state == .Active
}

@(private)
loaded_lib_get_api :: proc(lib: ^Loaded_Lib) -> ^Core.LIB_API {
	if lib == nil do return nil
	return lib.loader.api
}

@(private)
loaded_lib_get_descriptor :: proc(lib: ^Loaded_Lib) -> ^Core.Lib_Descriptor {
	if lib == nil do return nil
	return lib_loader_get_descriptor(&lib.loader)
}