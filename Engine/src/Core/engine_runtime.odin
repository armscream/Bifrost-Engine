package Core

// Engine-owned runtime service used by modules and the editor to request
// scheduler changes between frames and to drive in-editor PIE sessions without
// spawning a child process.

ENGINE_RUNTIME_SERVICE_NAME :: "Engine.Runtime"

Engine_PIE_State :: enum u8 {
	Stopped = 0,
	Starting,
	Running,
	Stopping,
	Failed,
}

Engine_PIE_State_Name :: proc(state: Engine_PIE_State) -> string {
	switch state {
	case .Stopped:  return "stopped"
	case .Starting: return "starting"
	case .Running:  return "running"
	case .Stopping: return "stopping"
	case .Failed:   return "failed"
	}
	return "unknown"
}

Engine_Runtime_Deferred_Proc :: proc(user_data: rawptr)

Engine_Runtime_ABI :: struct {
	instance: rawptr,
	// Dynamic scheduler systems are appended/removed between frames; the
	// engine rebuilds its frame DAG before the next begin_frame.
	add_system:       proc(instance: rawptr, registration: System_Registration) -> bool,
	remove_system:    proc(instance: rawptr, name: string) -> bool,
	request_rebuild:  proc(instance: rawptr) -> bool,
	// In-editor PIE runs a local-only listen session in the editor process on
	// its current authoritative ECS world.
	pie_request_start: proc(instance: rawptr, config: ^Session_Config) -> bool,
	pie_request_stop:  proc(instance: rawptr) -> bool,
	pie_state:         proc(instance: rawptr) -> Engine_PIE_State,
	pie_error:         proc(instance: rawptr) -> string,

	// Runs a callback on the main thread between frames, after scheduler waits
	// and before the next frame begins. Use for session start/stop and other
	// operations that must not race with DAG workers.
	defer_action: proc(
		instance: rawptr,
		action: Engine_Runtime_Deferred_Proc,
		user_data: rawptr,
	) -> bool,
}

engine_runtime_abi_for :: proc(registry: ^Service_Registry) -> ^Engine_Runtime_ABI {
	if registry == nil do return nil
	handle, found := service_find(registry, ENGINE_RUNTIME_SERVICE_NAME)
	if !found do return nil
	raw := service_get(registry, handle)
	if raw == nil do return nil
	return cast(^Engine_Runtime_ABI)raw
}

engine_runtime_abi :: proc() -> ^Engine_Runtime_ABI {
	return service_abi(ENGINE_RUNTIME_SERVICE_NAME, Engine_Runtime_ABI)
}

engine_runtime_add_system :: proc(registration: System_Registration) -> bool {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.add_system == nil do return false
	return runtime.add_system(runtime.instance, registration)
}

engine_runtime_remove_system :: proc(name: string) -> bool {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.remove_system == nil do return false
	return runtime.remove_system(runtime.instance, name)
}

engine_runtime_request_rebuild :: proc() -> bool {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.request_rebuild == nil do return false
	return runtime.request_rebuild(runtime.instance)
}

engine_runtime_defer :: proc(
	action: Engine_Runtime_Deferred_Proc,
	user_data: rawptr = nil,
) -> bool {
	if action == nil do return false
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.defer_action == nil do return false
	return runtime.defer_action(runtime.instance, action, user_data)
}

engine_pie_request_start :: proc(config: Session_Config) -> bool {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.pie_request_start == nil do return false
	local := config
	return runtime.pie_request_start(runtime.instance, &local)
}

engine_pie_request_stop :: proc() -> bool {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.pie_request_stop == nil do return false
	return runtime.pie_request_stop(runtime.instance)
}

engine_pie_state :: proc() -> Engine_PIE_State {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.pie_state == nil do return .Stopped
	return runtime.pie_state(runtime.instance)
}

engine_pie_error :: proc() -> string {
	runtime := engine_runtime_abi()
	if runtime == nil || runtime.pie_error == nil do return ""
	return runtime.pie_error(runtime.instance)
}

engine_pie_is_busy :: proc() -> bool {
	state := engine_pie_state()
	return state == .Starting || state == .Running || state == .Stopping
}
