// Engine/src/Core/map_service.odin
//
// Shared map state: map-change subscriptions, map-scoped system filters and the
// main-thread travel pump. The state is normally registered into the engine's
// Service_Registry so modules (BF_Editor, BF_UI, BF_ECS) observe the same
// subscriptions and scope table as the host; tests without an Engine fall back
// to the package-local instance.
package Core

import "core:log"
import "core:mem"
import "core:strings"

MAP_STATE_SERVICE_NAME :: "Core.MapState"

Map_Subscription_Handle :: distinct u64
MAP_SUBSCRIPTION_INVALID :: Map_Subscription_Handle(0)

Map_Change_Phase :: enum u32 {
	Travel_Started,
	Travel_Ready,
	Map_Swapped,
	Travel_Failed,
}

Map_Change_Event :: struct {
	phase:    Map_Change_Phase,
	old_name: string,
	new_name: string,
	old_id:   u64,
	new_id:   u64,
	error:    Map_DB_Service_Error,
	message:  string,
}

Map_Change_Callback :: proc "c" (event: Map_Change_Event, user_data: rawptr)

@(private)
Map_Subscription :: struct {
	handle:    Map_Subscription_Handle,
	callback:  Map_Change_Callback,
	user_data: rawptr,
}

@(private)
System_Map_Scope :: struct {
	include: []string,
	exclude: []string,
}

@(private)
Map_State :: struct {
	allocator:          mem.Allocator,
	initialized:        bool,
	subscriptions:      [dynamic]Map_Subscription,
	next_subscription:  u64,
	scopes:             map[string]System_Map_Scope,
	travel_serial:      u64,
	travel_ready_sent:  bool,
	travel_failed_sent: bool,
}

@(private)
GLOBAL_MAP_STATE: Map_State

@(private)
map_state_ensure :: proc() -> ^Map_State {
	st := &GLOBAL_MAP_STATE
	if st.initialized do return st
	st.allocator = context.allocator
	st.subscriptions = make([dynamic]Map_Subscription, 0, 8, st.allocator)
	st.scopes = make(map[string]System_Map_Scope, st.allocator)
	st.initialized = true
	return st
}

@(private)
map_state :: proc() -> ^Map_State {
	if svc := service_abi(MAP_STATE_SERVICE_NAME, Map_State); svc != nil {
		if svc.initialized do return svc
	}
	return map_state_ensure()
}

// engine_map_state_register publishes the host-owned state through the service
// registry before modules load. Called once by Engine.init.
engine_map_state_register :: proc(registry: ^Service_Registry) -> bool {
	if registry == nil do return false
	st := map_state_ensure()
	if _, found := service_find(registry, MAP_STATE_SERVICE_NAME); found do return true
	_, ok := service_register(registry, {}, Service_Registration {
		name     = MAP_STATE_SERVICE_NAME,
		instance = rawptr(st),
	})
	return ok
}

engine_map_subscribe :: proc(
	callback: Map_Change_Callback,
	user_data: rawptr = nil,
) -> Map_Subscription_Handle {
	if callback == nil do return MAP_SUBSCRIPTION_INVALID
	st := map_state()
	st.next_subscription += 1
	handle := Map_Subscription_Handle(st.next_subscription)
	append(&st.subscriptions, Map_Subscription {
		handle    = handle,
		callback  = callback,
		user_data = user_data,
	})
	return handle
}

engine_map_unsubscribe :: proc(handle: Map_Subscription_Handle) -> bool {
	if handle == MAP_SUBSCRIPTION_INVALID do return false
	st := map_state()
	for sub, i in st.subscriptions {
		if sub.handle != handle do continue
		ordered_remove(&st.subscriptions, i)
		return true
	}
	return false
}

@(private)
map_emit_change_event :: proc(
	phase: Map_Change_Phase,
	old_name, new_name: string,
	old_id, new_id: u64,
	error: Map_DB_Service_Error,
	message: string,
) {
	st := map_state()
	if len(st.subscriptions) == 0 do return

	old_owned := strings.clone(old_name, st.allocator)
	new_owned := strings.clone(new_name, st.allocator)
	msg_owned := strings.clone(message, st.allocator)
	defer {
		delete(old_owned, st.allocator)
		delete(new_owned, st.allocator)
		delete(msg_owned, st.allocator)
	}

	event := Map_Change_Event {
		phase    = phase,
		old_name = old_owned,
		new_name = new_owned,
		old_id   = old_id,
		new_id   = new_id,
		error    = error,
		message  = msg_owned,
	}
	// Callbacks may unsubscribe or subscribe; dispatch the registration-order
	// snapshot that existed when the event was raised.
	snapshot := make([]Map_Subscription, len(st.subscriptions), st.allocator)
	defer delete(snapshot, st.allocator)
	copy(snapshot, st.subscriptions[:])
	for sub in snapshot {
		if sub.callback != nil do sub.callback(event, sub.user_data)
	}
}

// map_scope_allows_name implements the map-scope rule: an empty include list
// allows every map; a non-empty list requires an exact include match; an
// exclude match always rejects. Allocation-free.
map_scope_allows_name :: proc(
	active: string,
	include: []string,
	exclude: []string,
) -> bool {
	if len(include) > 0 {
		matched := false
		for name in include {
			if name == active {
				matched = true
				break
			}
		}
		if !matched do return false
	}
	for name in exclude {
		if name == active do return false
	}
	return true
}

engine_map_scope_allows :: proc(include: []string, exclude: []string) -> bool {
	if len(include) == 0 && len(exclude) == 0 do return true
	return map_scope_allows_name(engine_active_map_name(), include, exclude)
}

engine_map_active_name :: proc() -> string {
	return engine_active_map_name()
}

//* SYSTEM MAP SCOPE
//
// Scopes are stored by system name and cloned once. Engine.scheduler_build
// copies the slices into the compiled System_Entry; BF_DAG stores the same
// slices on Task and checks them against the cached active map name.

engine_system_set_map_scope :: proc(
	system_name: string,
	include: []string,
	exclude: []string,
) -> bool {
	if len(system_name) == 0 do return false
	st := map_state()
	if existing, found := st.scopes[system_name]; found {
		for s in existing.include do delete(s, st.allocator)
		for s in existing.exclude do delete(s, st.allocator)
		if len(existing.include) > 0 do delete(existing.include, st.allocator)
		if len(existing.exclude) > 0 do delete(existing.exclude, st.allocator)
		delete_key(&st.scopes, system_name)
	}
	if len(include) == 0 && len(exclude) == 0 do return true

	scope := System_Map_Scope{}
	if len(include) > 0 {
		scope.include = make([]string, len(include), st.allocator)
		for s, i in include do scope.include[i] = strings.clone(s, st.allocator)
	}
	if len(exclude) > 0 {
		scope.exclude = make([]string, len(exclude), st.allocator)
		for s, i in exclude do scope.exclude[i] = strings.clone(s, st.allocator)
	}
	st.scopes[system_name] = scope
	return true
}

engine_system_map_scope :: proc(system_name: string) -> (include, exclude: []string, found: bool) {
	if len(system_name) == 0 do return nil, nil, false
	st := map_state()
	scope, ok := st.scopes[system_name]
	if !ok do return nil, nil, false
	return scope.include, scope.exclude, true
}

//* TRAVEL API

engine_map_travel :: proc(
	map_name_or_path: string,
	options: Map_Travel_Options = {},
) -> bool {
	svc := map_db_service()
	if svc == nil || svc.travel_start == nil do return false
	res := svc.travel_start(map_name_or_path, options)
	if res.error != .None do return false

	info: Map_Travel_Status_Info
	if svc.travel_status != nil && svc.travel_status(&info) {
		st := map_state()
		st.travel_serial = info.travel_id
		st.travel_ready_sent = false
		st.travel_failed_sent = false
		map_emit_change_event(
			.Travel_Started,
			info.old_name,
			info.new_name,
			info.old_id,
			0,
			.None,
			"",
		)
	}
	return true
}

engine_map_travel_status :: proc() -> Map_Travel_Status_Info {
	out: Map_Travel_Status_Info
	svc := map_db_service()
	if svc == nil || svc.travel_status == nil do return out
	_ = svc.travel_status(&out)
	return out
}

engine_map_travel_cancel :: proc() {
	svc := map_db_service()
	if svc == nil || svc.travel_cancel == nil do return
	_ = svc.travel_cancel()
	st := map_state()
	st.travel_serial = 0
	st.travel_ready_sent = true
	st.travel_failed_sent = true
}

engine_active_map_name :: proc() -> string {
	svc := map_db_service()
	if svc == nil || svc.active_map_name == nil do return ""
	return svc.active_map_name()
}

engine_active_map_id :: proc() -> u64 {
	svc := map_db_service()
	if svc == nil || svc.active_map_id == nil do return 0
	return svc.active_map_id()
}

engine_map_is_active :: proc(name: string) -> bool {
	return engine_active_map_name() == name
}

// engine_map_mount_renderer_terrain publishes the active map's terrain to the
// renderer's instance 0. The game path uses this after a boot or travel swap.
// Tiled maps publish their lazy source; flat maps copy their height field.
engine_map_mount_renderer_terrain :: proc() -> bool {
	if !engine_mapdb_has_map() do return false
	src: Terrain_Source_Desc
	if engine_mapdb_terrain_source(&src) {
		desc := Terrain_Mesh_Desc {
			cell_size = src.cell_size,
			origin    = src.origin,
			source    = &src,
		}
		return engine_renderer_terrain_mesh_set_at(0, &desc)
	}

	info: Map_DB_Terrain_Info
	if !engine_mapdb_terrain_info(&info) do return false
	if info.cells == 0 || !(info.cell_size > 0) do return false
	samples := int(info.cells + 1) * int(info.cells + 1)
	heights := make([]f32, samples, context.temp_allocator)
	defer delete(heights, context.temp_allocator)
	copied := false
	if info.tiled {
		copied = engine_mapdb_terrain_materialize(raw_data(heights), u32(samples))
	} else {
		copied = engine_mapdb_terrain_copy(raw_data(heights), u32(samples))
	}
	if !copied do return false
	desc := Terrain_Mesh_Desc {
		heights      = raw_data(heights),
		height_width = info.cells + 1,
		cell_size    = info.cell_size,
		origin       = info.origin,
	}
	return engine_renderer_terrain_mesh_set_at(0, &desc)
}

// engine_map_travel_pump advances an in-flight travel at a main-thread safe
// point. Engine.run calls it after scheduler wait and before present.
engine_map_travel_pump :: proc() {
	svc := map_db_service()
	if svc == nil || svc.travel_status == nil do return

	info: Map_Travel_Status_Info
	if !svc.travel_status(&info) do return

	st := map_state()
	if info.travel_id != 0 && info.travel_id != st.travel_serial {
		st.travel_serial = info.travel_id
		st.travel_ready_sent = false
		st.travel_failed_sent = false
		if info.status == .Loading || info.status == .Ready {
			map_emit_change_event(
				.Travel_Started,
				info.old_name,
				info.new_name,
				info.old_id,
				0,
				.None,
				"",
			)
		}
	}

	#partial switch info.status {
	case .Idle, .Loading:
		return
	case .Ready:
		if !st.travel_ready_sent {
			st.travel_ready_sent = true
			map_emit_change_event(
				.Travel_Ready,
				info.old_name,
				info.new_name,
				info.old_id,
				0,
				.None,
				"",
			)
		}
		if svc.travel_swap == nil do return

		old_name := info.old_name
		old_id := info.old_id
		new_name := info.new_name

		// The old document owns the renderer's terrain source and the runtime
		// heightfield; drop both before the swap releases it.
		engine_runtime_terrain_release()
		engine_renderer_terrain_mesh_clear()

		swap_res := svc.travel_swap()
		if swap_res.error != .None {
			st.travel_failed_sent = true
			if !engine_is_editor() {
				_ = engine_runtime_terrain_mount()
				_ = engine_map_mount_renderer_terrain()
			}
			map_emit_change_event(
				.Travel_Failed,
				old_name,
				new_name,
				old_id,
				0,
				swap_res.error,
				swap_res.message,
			)
			return
		}

		if !project_settings_get().spatial_settings.stream_enabled && svc.stream_all != nil {
			if res := svc.stream_all(); res.error != .None {
				log.warnf("[Map] travel stream_all failed: %v (%s)", res.error, res.message)
			}
		}
		if !engine_is_editor() {
			_ = engine_runtime_terrain_mount()
			_ = engine_map_mount_renderer_terrain()
		}
		active_name := ""
		if svc.active_map_name != nil do active_name = svc.active_map_name()
		active_id: u64 = 0
		if svc.active_map_id != nil do active_id = svc.active_map_id()
		map_emit_change_event(
			.Map_Swapped,
			old_name,
			active_name,
			old_id,
			active_id,
			.None,
			"",
		)
	case .Failed:
		if !st.travel_failed_sent {
			st.travel_failed_sent = true
			map_emit_change_event(
				.Travel_Failed,
				info.old_name,
				info.new_name,
				info.old_id,
				0,
				info.error,
				info.message,
			)
		}
	}
}
