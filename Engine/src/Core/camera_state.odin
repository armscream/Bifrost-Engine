// Engine/src/Core/camera_state.odin
//
// Shared camera runtime state: open cameras, camera socket attachments and
// camera booms. The host registers this state into the engine Service_Registry
// so modules (BF_ECS) create cameras/attachments that the host's camera systems
// step, and tests without an Engine fall back to the package-local instance.
package Core

import hm "core:container/handle_map"

CAMERA_STATE_SERVICE_NAME :: "Core.CameraState"

Camera_Runtime :: struct {
	cameras_initialized: bool,
	cameras:             hm.Dynamic_Handle_Map(Camera_State, Camera_Handle),
	sockets_initialized: bool,
	sockets:             hm.Dynamic_Handle_Map(Camera_Socket_State, Camera_Socket_Handle),
	booms_initialized:   bool,
	booms:               hm.Dynamic_Handle_Map(Camera_Boom_State, Camera_Boom_Handle),
}

@(private)
GLOBAL_CAMERA_RUNTIME: Camera_Runtime

@(private)
camera_runtime :: proc() -> ^Camera_Runtime {
	if svc := service_abi(CAMERA_STATE_SERVICE_NAME, Camera_Runtime); svc != nil {
		return svc
	}
	return &GLOBAL_CAMERA_RUNTIME
}

// engine_camera_state_register publishes the host-owned camera runtime through
// the service registry before modules load. Called once by Engine.init.
engine_camera_state_register :: proc(registry: ^Service_Registry) -> bool {
	if registry == nil do return false
	if _, found := service_find(registry, CAMERA_STATE_SERVICE_NAME); found do return true
	_, ok := service_register(registry, {}, Service_Registration {
		name     = CAMERA_STATE_SERVICE_NAME,
		instance = rawptr(&GLOBAL_CAMERA_RUNTIME),
	})
	return ok
}
