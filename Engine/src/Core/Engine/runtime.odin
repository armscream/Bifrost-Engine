package Engine

import "core:log"
import "core:mem"
import "core:strings"
import "core:sync"

import Core ".."

// Engine-owned runtime service: dynamic scheduler systems and in-editor PIE.
// All scheduler mutations are posted to the main loop and applied between
// frames, where the DAG workers are quiescent.

@(private)
Runtime_System :: struct {
	name:    string,
	execute: proc(rawptr),
	info:    Core.System_Info,
}

@(private)
PIE_Runtime_State :: struct {
	allocator:       mem.Allocator,
	mutex:           sync.Mutex,
	state:           Core.Engine_PIE_State,
	error_buffer:    [256]u8,
	error_len:       int,
	config:          Core.Session_Config,
	config_owned:    bool,
	// Worlds captured before PIE swaps the renderer onto the local client view.
	previous_render_world: rawptr,
	previous_ecs_world:    rawptr,
	pending_start:   bool,
	pending_stop:    bool,
	rebuild_pending: bool,
	dynamic_systems: [dynamic]Runtime_System,
	deferred:        [dynamic]Deferred_Action,
}

@(private)
Deferred_Action :: struct {
	action:    Core.Engine_Runtime_Deferred_Proc,
	user_data: rawptr,
}

@(private)
PIE_RUNTIME: ^PIE_Runtime_State

// True while PIE runs so the scheduler build includes .Game systems.
@(private)
PIE_ACTIVE: bool

@(private)
RUNTIME_SERVICE_HANDLE: Core.ServiceHandle

@(private)
RUNTIME_ABI: Core.Engine_Runtime_ABI

engine_runtime_init :: proc(allocator: mem.Allocator) -> bool {
	if PIE_RUNTIME != nil do return true
	state := new(PIE_Runtime_State, allocator)
	if state == nil do return false
	state^ = PIE_Runtime_State{
		allocator       = allocator,
		state           = .Stopped,
		dynamic_systems = make([dynamic]Runtime_System, 0, 8, allocator),
		deferred        = make([dynamic]Deferred_Action, 0, 4, allocator),
	}
	PIE_RUNTIME = state
	return true
}

engine_runtime_register :: proc() -> bool {
	if PIE_RUNTIME == nil do return false
	RUNTIME_ABI = Core.Engine_Runtime_ABI{
		instance          = rawptr(PIE_RUNTIME),
		add_system        = runtime_abi_add_system,
		remove_system     = runtime_abi_remove_system,
		request_rebuild   = runtime_abi_request_rebuild,
		pie_request_start = runtime_abi_pie_request_start,
		pie_request_stop  = runtime_abi_pie_request_stop,
		pie_state         = runtime_abi_pie_state,
		pie_error         = runtime_abi_pie_error,
		defer_action      = runtime_abi_defer_action,
	}
	handle, ok := Core.service_register(
		&Core.GLOBAL_SERVICE_REGISTRY,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.ENGINE_RUNTIME_SERVICE_NAME,
			instance = rawptr(&RUNTIME_ABI),
		},
	)
	if !ok {
		log.error("[Engine] failed to register Engine.Runtime service")
		return false
	}
	RUNTIME_SERVICE_HANDLE = handle
	return true
}

@(private)
pie_config_release_locked :: proc(state: ^PIE_Runtime_State) {
	if state == nil || !state.config_owned do return
	if len(state.config.host) > 0 do delete(state.config.host, state.allocator)
	if len(state.config.server_name) > 0 do delete(state.config.server_name, state.allocator)
	if len(state.config.map_key) > 0 do delete(state.config.map_key, state.allocator)
	if len(state.config.password) > 0 do delete(state.config.password, state.allocator)
	state.config = Core.Session_Config{}
	state.config_owned = false
}

@(private)
pie_config_store_locked :: proc(state: ^PIE_Runtime_State, config: Core.Session_Config) {
	pie_config_release_locked(state)
	state.config = config
	if len(config.host) > 0 do state.config.host = strings.clone(config.host, state.allocator)
	if len(config.server_name) > 0 {
		state.config.server_name = strings.clone(config.server_name, state.allocator)
	}
	if len(config.map_key) > 0 do state.config.map_key = strings.clone(config.map_key, state.allocator)
	if len(config.password) > 0 do state.config.password = strings.clone(config.password, state.allocator)
	state.config_owned = true
}

@(private)
pie_set_error :: proc(state: ^PIE_Runtime_State, message: string) {
	state.error_len = 0
	if len(message) > 0 {
		n := min(len(message), len(state.error_buffer) - 1)
		copy(state.error_buffer[:n], transmute([]u8)message[:n])
		state.error_len = n
	}
	state.state = .Failed
}

@(private)
pie_clear_error :: proc(state: ^PIE_Runtime_State) {
	state.error_len = 0
	state.error_buffer = {}
}

runtime_abi_add_system :: proc(instance: rawptr, registration: Core.System_Registration) -> bool {
	state := cast(^PIE_Runtime_State)instance
	if state == nil || len(registration.name) == 0 || registration.execute == nil do return false
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	for existing in state.dynamic_systems {
		if existing.name == registration.name do return false
	}
	name := strings.clone(registration.name, state.allocator)
	append(&state.dynamic_systems, Runtime_System{
		name    = name,
		execute = registration.execute,
		info    = registration.info,
	})
	state.rebuild_pending = true
	return true
}

runtime_abi_remove_system :: proc(instance: rawptr, name: string) -> bool {
	state := cast(^PIE_Runtime_State)instance
	if state == nil || len(name) == 0 do return false
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	for existing, i in state.dynamic_systems {
		if existing.name != name do continue
		delete(existing.name, state.allocator)
		ordered_remove(&state.dynamic_systems, i)
		state.rebuild_pending = true
		return true
	}
	return false
}

runtime_abi_request_rebuild :: proc(instance: rawptr) -> bool {
	state := cast(^PIE_Runtime_State)instance
	if state == nil do return false
	sync.mutex_lock(&state.mutex)
	state.rebuild_pending = true
	sync.mutex_unlock(&state.mutex)
	return true
}

runtime_abi_defer_action :: proc(
	instance: rawptr,
	action: Core.Engine_Runtime_Deferred_Proc,
	user_data: rawptr,
) -> bool {
	state := cast(^PIE_Runtime_State)instance
	if state == nil || action == nil do return false
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	append(&state.deferred, Deferred_Action{action = action, user_data = user_data})
	return true
}

runtime_abi_pie_request_start :: proc(instance: rawptr, config: ^Core.Session_Config) -> bool {
	state := cast(^PIE_Runtime_State)instance
	if state == nil || config == nil do return false
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	switch state.state {
	case .Starting, .Running, .Stopping:
		return false
	case .Stopped, .Failed:
	}
	state.pending_start = true
	state.pending_stop = false
	state.state = .Starting
	pie_clear_error(state)
	pie_config_store_locked(state, config^)
	return true
}

runtime_abi_pie_request_stop :: proc(instance: rawptr) -> bool {
	state := cast(^PIE_Runtime_State)instance
	if state == nil do return false
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	if state.state == .Stopped && !state.pending_start && !state.pending_stop do return false
	state.pending_start = false
	state.pending_stop = true
	if state.state == .Starting || state.state == .Running do state.state = .Stopping
	return true
}

runtime_abi_pie_state :: proc(instance: rawptr) -> Core.Engine_PIE_State {
	state := cast(^PIE_Runtime_State)instance
	if state == nil do return .Stopped
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	return state.state
}

runtime_abi_pie_error :: proc(instance: rawptr) -> string {
	state := cast(^PIE_Runtime_State)instance
	if state == nil do return ""
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	return string(state.error_buffer[:state.error_len])
}

@(private)
pie_apply_start :: proc(state: ^PIE_Runtime_State) {
	sync.mutex_lock(&state.mutex)
	config := state.config
	sync.mutex_unlock(&state.mutex)

	state.previous_render_world = Core.engine_renderer_active_world()
	state.previous_ecs_world = Core.engine_ecs_active_world()
	PIE_ACTIVE = true
	if !Core.engine_replication_start_listen_server(config) {
		_ = Core.engine_replication_stop()
		pie_restore_render_world(state)
		PIE_ACTIVE = false
		_ = scheduler_build()
		sync.mutex_lock(&state.mutex)
		pie_config_release_locked(state)
		pie_set_error(state, "in-process listen session failed to start")
		state.rebuild_pending = false
		sync.mutex_unlock(&state.mutex)
		log.warn("[Engine] PIE failed: session start failed")
		return
	}
	// BF_REP built an isolated simulation world and its local client view;
	// render the local view while the session is running.
	if !pie_swap_render_world(state, Core.engine_replication_local_world()) {
		_ = Core.engine_replication_stop()
		pie_restore_render_world(state)
		PIE_ACTIVE = false
		_ = scheduler_build()
		sync.mutex_lock(&state.mutex)
		pie_config_release_locked(state)
		pie_set_error(state, "local client view world unavailable")
		state.rebuild_pending = false
		sync.mutex_unlock(&state.mutex)
		log.warn("[Engine] PIE failed: no local client view world")
		return
	}
	// BF_REP registered its tick system dynamically during start; rebuild the
	// DAG with .Game systems alongside the editor systems.
	if !scheduler_build() {
		_ = Core.engine_replication_stop()
		pie_restore_render_world(state)
		PIE_ACTIVE = false
		_ = scheduler_build()
		sync.mutex_lock(&state.mutex)
		pie_config_release_locked(state)
		pie_set_error(state, "scheduler rebuild failed")
		state.rebuild_pending = false
		sync.mutex_unlock(&state.mutex)
		log.warn("[Engine] PIE failed: scheduler rebuild failed")
		return
	}
	sync.mutex_lock(&state.mutex)
	pie_clear_error(state)
	state.state = .Running
	state.rebuild_pending = false
	sync.mutex_unlock(&state.mutex)
	log.info("[Engine] PIE session running (in-process listen server, local client view)")
}

@(private)
pie_swap_render_world :: proc(state: ^PIE_Runtime_State, world: rawptr) -> bool {
	if world == nil do return false
	if state.previous_render_world == nil {
		log.warn("[Engine] PIE renderer unavailable; running without local client view rendering")
		return true
	}
	ok := Core.engine_renderer_set_world(world)
	if !ok {
		log.warn("[Engine] PIE could not switch the renderer to the local client world")
		return false
	}
	return true
}

@(private)
pie_restore_render_world :: proc(state: ^PIE_Runtime_State) {
	if state.previous_render_world != nil {
		_ = Core.engine_renderer_set_world(state.previous_render_world)
	}
	if state.previous_ecs_world != nil {
		_, _ = Core.engine_ecs_set_active_world(state.previous_ecs_world)
	}
	state.previous_render_world = nil
	state.previous_ecs_world = nil
}

@(private)
pie_apply_stop :: proc(state: ^PIE_Runtime_State) {
	_ = Core.engine_replication_stop()
	pie_restore_render_world(state)
	PIE_ACTIVE = false
	if GLOBAL_SCHEDULER_SERVICE != nil {
		_ = scheduler_build()
	}
	sync.mutex_lock(&state.mutex)
	pie_config_release_locked(state)
	pie_clear_error(state)
	state.state = .Stopped
	state.rebuild_pending = false
	sync.mutex_unlock(&state.mutex)
	log.info("[Engine] PIE session stopped")
}

// engine_runtime_pump applies posted PIE requests and scheduler rebuilds at a
// safe point between frames. Call after scheduler wait and before the next
// begin_frame.
engine_runtime_pump :: proc() {
	state := PIE_RUNTIME
	if state == nil do return

	sync.mutex_lock(&state.mutex)
	pending := make([dynamic]Deferred_Action, len(state.deferred), state.allocator)
	copy(pending[:], state.deferred[:])
	clear(&state.deferred)
	sync.mutex_unlock(&state.mutex)
	for action in pending {
		action.action(action.user_data)
	}
	delete(pending)

	sync.mutex_lock(&state.mutex)
	do_stop := state.pending_stop
	if do_stop do state.pending_stop = false
	do_start := state.pending_start && !do_stop
	if do_start do state.pending_start = false
	sync.mutex_unlock(&state.mutex)

	if do_stop do pie_apply_stop(state)
	if do_start do pie_apply_start(state)

	sync.mutex_lock(&state.mutex)
	do_rebuild := state.rebuild_pending && !do_start && !do_stop
	if do_rebuild do state.rebuild_pending = false
	sync.mutex_unlock(&state.mutex)

	if do_rebuild && GLOBAL_SCHEDULER_SERVICE != nil {
		_ = scheduler_build()
	}
}

// engine_runtime_dynamic_systems returns a snapshot slice owned by the caller.
engine_runtime_dynamic_systems :: proc(allocator: mem.Allocator) -> []Runtime_System {
	state := PIE_RUNTIME
	if state == nil do return nil
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	if len(state.dynamic_systems) == 0 do return nil
	out := make([]Runtime_System, len(state.dynamic_systems), allocator)
	copy(out, state.dynamic_systems[:])
	return out
}

engine_runtime_shutdown :: proc() {
	state := PIE_RUNTIME
	if state == nil do return
	if state.state == .Running || state.state == .Starting || state.state == .Stopping {
		_ = Core.engine_replication_stop()
		pie_restore_render_world(state)
	}
	PIE_ACTIVE = false
	if RUNTIME_SERVICE_HANDLE != Core.INVALID_SERVICE_HANDLE {
		Core.service_unregister(&Core.GLOBAL_SERVICE_REGISTRY, RUNTIME_SERVICE_HANDLE)
		RUNTIME_SERVICE_HANDLE = Core.INVALID_SERVICE_HANDLE
	}
	pie_config_release_locked(state)
	for sys in state.dynamic_systems {
		delete(sys.name, state.allocator)
	}
	delete(state.dynamic_systems)
	delete(state.deferred)
	free(state, state.allocator)
	PIE_RUNTIME = nil
}
