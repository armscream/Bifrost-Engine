// Engine/src/Core/sdk_core.odin
package Core

import "./UI"

// **SDK - Public engine API.
//
// Game code, modules, and plugins should use SDK procedures rather than
// reaching directly into engine implementation details. The SDK deliberately
// accepts `^Service_Registry` so it can be tested with isolated registries;
// the engine passes its globals through these entry points.
// ============================================================================

//* ENGINE
engine_is_editor :: proc() -> bool {
	if RUN_EDITOR do return true
	return SDK_ENGINE_STATE != nil && SDK_ENGINE_STATE.run_editor
}
engine_is_running :: proc() -> bool { return ENGINE_RUNNING }

// Request a graceful shutdown from game code; the engine loop exits on the
// next frame boundary.
engine_quit_request :: proc() {
	ENGINE_RUNNING = false
}

// engine_sdk_bind_registry points this module's SDK helpers at the engine-owned
// registry. A dynamically loaded module calls it once at registration, because
// each DLL links its own Core and therefore stores its own zero-valued
// `GLOBAL_SERVICE_REGISTRY`. The host leaves it nil and the helpers use their
// own registry.
engine_sdk_bind_registry :: proc(registry: ^Service_Registry) {
	SDK_BOUND_REGISTRY = registry
}

@(private)
SDK_BOUND_REGISTRY: ^Service_Registry

@(private="package")
sdk_service_registry :: proc() -> ^Service_Registry {
	if SDK_BOUND_REGISTRY != nil do return SDK_BOUND_REGISTRY
	return &GLOBAL_SERVICE_REGISTRY
}

// engine_service_registry exposes the registry this module's SDK helpers use,
// so game code and editor extensions can resolve optional extension services
// without importing their implementation packages.
engine_service_registry :: proc() -> ^Service_Registry {
	return sdk_service_registry()
}

service_abi :: proc(name: string, $T: typeid) -> ^T {
	registry := sdk_service_registry()
	handle, found := service_find(registry, name)
	if !found do return nil
	raw := service_get(registry, handle)
	if raw == nil do return nil
	return cast(^T)raw
}

// GAME_UI_ACTIVE lets a game HUD menu (which has no CalcUI widgets) suppress
// gameplay camera look/orbit and mouse capture while it is open.
@(private)
GAME_UI_ACTIVE: bool
@(private)
SDK_ENGINE_STATE: ^Engine_State

// engine_sdk_bind_engine_state lets module DLLs see the host's shared UI-capture
// flag; their Core globals are separate copies.
engine_sdk_bind_engine_state :: proc(state: ^Engine_State) {
	SDK_ENGINE_STATE = state
}

engine_ui_set_game_capture :: proc(active: bool) {
	GAME_UI_ACTIVE = active
	if SDK_ENGINE_STATE != nil do SDK_ENGINE_STATE.game_ui_active = active
}

engine_ui_wants_keyboard :: proc() -> bool {
	if GAME_UI_ACTIVE do return true
	if SDK_ENGINE_STATE != nil && SDK_ENGINE_STATE.game_ui_active do return true
	svc := service_abi(UI.UI_SERVICE_NAME, UI.UI_Service)
	if svc == nil || svc.wants_keyboard == nil do return false
	return svc.wants_keyboard(svc.instance)
}

engine_ui_wants_pointer :: proc() -> bool {
	svc := service_abi(UI.UI_SERVICE_NAME, UI.UI_Service)
	if svc == nil || svc.wants_pointer == nil do return false
	return svc.wants_pointer(svc.instance)
}


//* SERVICES
service_find :: proc(registry: ^Service_Registry, name: string) -> (ServiceHandle, bool) {
	if registry == nil || !registry.initialized do return INVALID_SERVICE_HANDLE, false
	if len(name) == 0 do return INVALID_SERVICE_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return INVALID_SERVICE_HANDLE, false
	if _, valid := service_registry_get(registry, handle); !valid do return INVALID_SERVICE_HANDLE, false
	return handle, true
}
// service_get returns the service instance for the given handle.
service_get :: proc(registry: ^Service_Registry, handle: ServiceHandle) -> rawptr {
	service, ok := service_registry_get(registry, handle)
	if !ok do return nil
	return service.instance
}

//* RESOURCES
resource_find :: proc(registry: ^Resource_Registry, name: string) -> (ResourceHandle, bool) {
	if registry == nil || !registry.initialized do return INVALID_RESOURCE_HANDLE, false
	if len(name) == 0 do return INVALID_RESOURCE_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return INVALID_RESOURCE_HANDLE, false
	if _, valid := resource_registry_get(registry, handle); !valid do return INVALID_RESOURCE_HANDLE, false
	return handle, true
}

resource_get :: proc(registry: ^Resource_Registry, handle: ResourceHandle) -> rawptr {
	resource, ok := resource_registry_get(registry, handle)
	if !ok do return nil
	return resource.instance
}

//* EVENTS
event_find :: proc(registry: ^Event_Registry, name: string) -> (EventHandle, bool) {
	if registry == nil || !registry.initialized do return INVALID_EVENT_HANDLE, false
	if len(name) == 0 do return INVALID_EVENT_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return INVALID_EVENT_HANDLE, false
	if _, valid := event_registry_get(registry, handle); !valid do return INVALID_EVENT_HANDLE, false
	return handle, true
}


