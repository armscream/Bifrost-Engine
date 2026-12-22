package Core


LIB_API_VERSION      :: u32(1)
LIB_CONTEXT_API_VERSION :: u32(1)
LIB_ENTRY_POINT_NAME :: "bifrost_lib_get_api"


Component_Kind :: enum u32 {
	Module    = 0,
	Extension = 1,
	Plugin    = 2,
}


Lib_Load_Proc      :: proc(ctx: ^Lib_Context) -> bool
Lib_Register_Proc  :: proc(ctx: ^Lib_Context) -> bool
Lib_Activate_Proc  :: proc(ctx: ^Lib_Context) -> bool
Lib_Deactivate_Proc:: proc(ctx: ^Lib_Context)
Lib_Unload_Proc    :: proc(ctx: ^Lib_Context)

LIB_API :: struct {
	descriptor: Lib_Descriptor,
	load:       Lib_Load_Proc,
	register:   Lib_Register_Proc,
	activate:   Lib_Activate_Proc,
	deactivate: Lib_Deactivate_Proc,
	unload:     Lib_Unload_Proc,
}

Lib_Get_API_Proc :: proc() -> ^LIB_API

Component_State :: enum u32 {
	Unloaded,
	Loaded,
	Registered,
	Active,
	Failed,
}


Lib_Type :: enum u32 {
	Engine,
	Renderer,
	Scheduler,
	Input,
	ECS,
	Physics,
	Audio,
	UI,
	Scripting,
	Replication,
	Editor,
	Debug,
	Renderer_Extension,
	Other,
}

Lib_Flags :: bit_set[Lib_Flag]

Lib_Flag :: enum u32 {
	None,
	Editor_Only,
	Runtime,
	Optional,
	Hot_Reloadable,
	Provides_Service,
	Provides_Systems,
	Game_Only,
}

Component_Capabilities :: bit_set[Component_Capability]

Component_Capability :: enum u32 {
	Renderer,
	Input,
	ECS,
	Physics,
	Audio,
	UI,
	Scripting,
	Replication,
	Editor,
	Debug,
	Networking,
	GPU,
	Materials,
	Textures,
	Animation,
	Particles,
	Navigation,
	Custom,
}


Lib_Descriptor :: struct {
	api_version:      u32,
	name:             cstring,
	version:          Version,
	author:           cstring,
	description:      cstring,
	component_kind:   Component_Kind,
	type:             Lib_Type,
	flags:            Lib_Flags,
	capabilities:     Component_Capabilities,
	dependencies:     []Lib_Dependency,
	dependency_count: u32,
	metadata:         rawptr,
}

Lib_Dependency :: struct {
	name:            cstring,
	min_version:     Version,
	max_version:     Version,
	has_min_version: bool,
	has_max_version: bool,
	optional:        bool,
}


Lib_Context :: struct {
	api:       ^Lib_Context_API,
	user_data: rawptr,
}

Lib_Context_API :: struct {
	api_version: u32,
	query_interface: proc(user_data: rawptr, interface_id: cstring, version: u32) -> rawptr,
}

lib_context_is_valid :: proc(ctx: ^Lib_Context) -> bool {
	if ctx == nil || ctx.api == nil do return false
	if ctx.api.api_version != LIB_CONTEXT_API_VERSION do return false
	return true
}

lib_context_query :: proc(ctx: ^Lib_Context, interface_id: cstring, version: u32) -> rawptr {
	if !lib_context_is_valid(ctx) do return nil
	if ctx.api.query_interface == nil do return nil
	return ctx.api.query_interface(ctx.user_data, interface_id, version)
}

CORE_LIB_INTERFACE_COMPONENT_REGISTRATION :: "component_registration"
CORE_LIB_INTERFACE_COMPONENT_CONTEXT       :: "component_context"

CORE_LIB_INTERFACE_SERVICE_REGISTRY        :: "service_registry"
CORE_LIB_INTERFACE_RESOURCE_REGISTRY       :: "resource_registry"
CORE_LIB_INTERFACE_EVENT_REGISTRY          :: "event_registry"
CORE_LIB_INTERFACE_PROJECT_SETTINGS        :: "project_settings"
CORE_LIB_INTERFACE_ENGINE_STATE            :: "engine_state"
CORE_LIB_INTERFACE_ASSET_DB                :: "asset_db"
CORE_LIB_INTERFACE_SCHEMA_REGISTRY         :: "schema_registry"

COMPONENT_REGISTRATION_API_VERSION :: u32(1)
COMPONENT_CONTEXT_API_VERSION      :: u32(1)

SERVICE_REGISTRY_API_VERSION       :: u32(1)
RESOURCE_REGISTRY_API_VERSION      :: u32(1)
EVENT_REGISTRY_API_VERSION         :: u32(1)
PROJECT_SETTINGS_API_VERSION       :: u32(9)
ENGINE_STATE_API_VERSION           :: u32(5)
ASSET_DB_API_VERSION               :: u32(1)
SCHEMA_REGISTRY_API_VERSION        :: u32(1)

Platform_Pump_Proc :: proc()
Quit_Request_Proc :: proc() -> bool
Register_Quit_Provider_Proc :: proc(name: string, request: Quit_Request_Proc) -> bool
Unregister_Quit_Provider_Proc :: proc(name: string) -> bool

Engine_State :: struct {
	quit_requested: b32,

	pump_count:    int,
	pump_names:    [dynamic]string,
	pump_procs:    [dynamic]Platform_Pump_Proc,

	register_pump: proc(name: string, pump: Platform_Pump_Proc) -> bool,
	session_config: Session_Config,

	register_quit_provider:   Register_Quit_Provider_Proc,
	unregister_quit_provider: Unregister_Quit_Provider_Proc,

	// Shared across module DLLs (each has its own Core globals) so game HUD
	// menus can suppress camera look and mouse capture everywhere.
	game_ui_active: bool,

	// Host build domain. Module DLLs compile their own Core with RUN_EDITOR
	// false, so they read this instead (see Core.engine_is_editor).
	run_editor: bool,
}
