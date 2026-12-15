// BF_Agent/AI_Wander.odin
//
// AI_Wander entity system: unpossessed characters carrying the "ai_wander"
// attachment pick random reachable nav waypoints around their spawn anchor,
// path to them through the nav service, and write Character_Move_Intent.
// Possessed characters are skipped; wandering resumes when possession is
// released. Per-entity path storage is reused to avoid per-frame allocations.
package BF_Agent

import "base:runtime"
import "core:math"
import Core "../../Core"
import CoreSchema "../../Core/Schema"
import mth "../../Core/BF_Math"

AI_Wander_Config :: struct {
	radius:         f32,
	speed:          f32,
	idle_min:       f32,
	idle_max:       f32,
	arrival_radius: f32,
	seed:           i32,
}

AI_Wander_State :: struct {
	entity:                Core.Entity_Handle,
	initialized:           bool,
	has_anchor:            bool,
	anchor:                mth.Vec3,
	has_target:            bool,
	target:                mth.Vec3,
	has_forced_waypoint:   bool,
	forced_waypoint:       mth.Vec3,
	path:                  [dynamic]mth.Vec3,
	path_index:            int,
	idle_timer:            f32,
	rng_state:             u64,
	last_seed:             i32,
}

Agent_Runtime :: struct {
	allocator:     runtime.Allocator,
	states:        map[Core.Entity_Handle]^AI_Wander_State,
	prune_scratch: [dynamic]Core.Entity_Handle,
}

agent_runtime_init :: proc(rt: ^Agent_Runtime, allocator := context.allocator) {
	if rt == nil do return
	rt.allocator = allocator
	rt.states = make(map[Core.Entity_Handle]^AI_Wander_State, allocator)
	rt.prune_scratch = make([dynamic]Core.Entity_Handle, 0, 16, allocator)
}

agent_state_destroy :: proc(rt: ^Agent_Runtime, state: ^AI_Wander_State) {
	if rt == nil || state == nil do return
	if state.path != nil do delete(state.path)
	free(state, rt.allocator)
}

agent_runtime_destroy :: proc(rt: ^Agent_Runtime) {
	if rt == nil do return
	for _, state in rt.states do agent_state_destroy(rt, state)
	delete(rt.states)
	delete(rt.prune_scratch)
	rt.states = nil
	rt.prune_scratch = nil
}

@(private = "file")
agent_state_find :: proc(rt: ^Agent_Runtime, entity: Core.Entity_Handle) -> ^AI_Wander_State {
	if rt == nil || entity == Core.ENTITY_HANDLE_INVALID do return nil
	if state, ok := rt.states[entity]; ok do return state
	return nil
}

@(private = "file")
agent_state_ensure :: proc(rt: ^Agent_Runtime, entity: Core.Entity_Handle) -> ^AI_Wander_State {
	if rt == nil || entity == Core.ENTITY_HANDLE_INVALID do return nil
	if state, ok := rt.states[entity]; ok && state != nil do return state
	state := new(AI_Wander_State, rt.allocator)
	if state == nil do return nil
	state.entity = entity
	state.path = make([dynamic]mth.Vec3, 0, 32, rt.allocator)
	rt.states[entity] = state
	return state
}

@(private = "file")
agent_state_remove :: proc(rt: ^Agent_Runtime, entity: Core.Entity_Handle) {
	if rt == nil || entity == Core.ENTITY_HANDLE_INVALID do return
	if state, ok := rt.states[entity]; ok {
		delete_key(&rt.states, entity)
		agent_state_destroy(rt, state)
	}
}

agent_runtime_prune_dead :: proc(rt: ^Agent_Runtime) {
	if rt == nil || len(rt.states) == 0 do return
	clear(&rt.prune_scratch)
	for entity, _ in rt.states {
		if !Core.engine_ecs_entity_is_alive(entity) {
			append(&rt.prune_scratch, entity)
		}
	}
	for entity in rt.prune_scratch {
		agent_state_remove(rt, entity)
	}
	clear(&rt.prune_scratch)
}

@(private = "file")
ai_field_f32 :: proc(fields: []Core.Component_Field_Value, name: string, default: f32) -> f32 {
	if value, ok := Core.component_field_values_find(fields, name); ok {
		if value.value.type == .F32 do return value.value.f32_value
		if value.value.type == .I32 do return f32(value.value.i32_value)
	}
	return default
}

@(private = "file")
ai_field_i32 :: proc(fields: []Core.Component_Field_Value, name: string, default: i32) -> i32 {
	if value, ok := Core.component_field_values_find(fields, name); ok {
		if value.value.type == .I32 do return value.value.i32_value
		if value.value.type == .F32 do return i32(value.value.f32_value)
	}
	return default
}

@(private = "file")
ai_wander_config :: proc(fields: []Core.Component_Field_Value) -> AI_Wander_Config {
	cfg := AI_Wander_Config{
		radius         = ai_field_f32(fields, "radius", 10.0),
		speed          = ai_field_f32(fields, "speed", 2.0),
		idle_min       = ai_field_f32(fields, "idle_min", 1.0),
		idle_max       = ai_field_f32(fields, "idle_max", 3.0),
		arrival_radius = ai_field_f32(fields, "arrival_radius", 0.5),
		seed           = ai_field_i32(fields, "seed", 0),
	}
	cfg.radius = max(cfg.radius, f32(0.1))
	cfg.speed = max(cfg.speed, f32(0))
	cfg.idle_min = max(cfg.idle_min, f32(0))
	if cfg.idle_max < cfg.idle_min do cfg.idle_max = cfg.idle_min
	cfg.arrival_radius = max(cfg.arrival_radius, f32(0.05))
	return cfg
}

@(private = "file")
ai_query_filter_for_entity :: proc(entity: Core.Entity_Handle) -> Core.Nav_Query_Filter {
	filter := Core.Nav_Query_Filter{}
	fields_buf: [16]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "character_mover", "", fields_buf[:])
	if ok && count > 0 {
		fields := fields_buf[:min(int(count), len(fields_buf))]
		filter.agent_radius = ai_field_f32(fields, "capsule_radius", Core.NAV_DEFAULT_AGENT_RADIUS)
		half_height := ai_field_f32(fields, "capsule_half_height", 0.9)
		filter.agent_height = half_height * 2.0
		filter.walkable_slope = ai_field_f32(fields, "slope_limit", Core.NAV_DEFAULT_WALKABLE_SLOPE)
		filter.step_height = ai_field_f32(fields, "step_height", Core.NAV_DEFAULT_STEP_HEIGHT)
	}
	return Core.nav_query_filter_normalized(filter)
}

@(private = "file")
ai_entity_seed_state :: proc(state: ^AI_Wander_State, entity: Core.Entity_Handle, seed: i32) {
	if state == nil do return
	entity_key := u64(transmute(i64)entity)
	seed_value := u64(u32(seed)) ~ (entity_key * u64(0x9E3779B97F4A7C15))
	if seed_value == 0 do seed_value = u64(0x9E3779B97F4A7C15)
	if !state.initialized || state.last_seed != seed {
		state.rng_state = seed_value
		state.last_seed = seed
		state.initialized = true
	}
}

@(private = "file")
ai_clear_navigation_state :: proc(state: ^AI_Wander_State) {
	if state == nil do return
	state.has_target = false
	state.path_index = 0
	clear(&state.path)
}

@(private = "file")
ai_pause_wander :: proc(state: ^AI_Wander_State) {
	if state == nil do return
	ai_clear_navigation_state(state)
	state.idle_timer = 0
}

ai_wander_execute :: proc(ctx: ^CoreSchema.System_Entity_Context) {
	if ctx == nil || ctx.entity == Core.ENTITY_HANDLE_INVALID do return
	rt := &MODULE_STATE_VALUE.agent_runtime
	if !Core.engine_ecs_entity_is_alive(ctx.entity) {
		agent_state_remove(rt, ctx.entity)
		return
	}

	if Core.engine_controller_is_possessed(ctx.entity) {
		if state := agent_state_find(rt, ctx.entity); state != nil {
			ai_pause_wander(state)
		}
		return
	}
	if !(ctx.dt > 0) do return

	nav_handle := Core.engine_nav_default_world()
	if nav_handle == Core.NAV_WORLD_HANDLE_INVALID do return
	if !Core.engine_nav_world_ready(nav_handle) do return

	transform: Core.Map_DB_Transform
	if !Core.engine_ecs_get_transform(ctx.entity, &transform) do return
	pos := transform.position

	state := agent_state_ensure(rt, ctx.entity)
	if state == nil do return
	if !state.has_anchor {
		state.anchor = pos
		state.has_anchor = true
		state.idle_timer = 0
	}

	cfg := ai_wander_config(ctx.config)
	ai_entity_seed_state(state, ctx.entity, cfg.seed)
	filter := ai_query_filter_for_entity(ctx.entity)

	if !state.has_target {
		if state.idle_timer > 0 {
			state.idle_timer -= ctx.dt
			if state.idle_timer > 0 do return
		}
		goal: mth.Vec3
		has_goal := false
		if state.has_forced_waypoint {
			goal = state.forced_waypoint
			has_goal = true
		} else {
			seed := nav_rng_next(&state.rng_state)
			if point, ok := Core.engine_nav_random_reachable_point(
				nav_handle,
				state.anchor,
				cfg.radius,
				seed,
				filter,
			); ok {
				goal = point
				has_goal = true
			}
		}
		if !has_goal {
			state.idle_timer = max(cfg.idle_min, f32(0.25))
			return
		}

		count, ok := Core.engine_nav_find_path(nav_handle, pos, goal, filter, state.path[:])
		if !ok || count == 0 {
			state.idle_timer = max(cfg.idle_min, f32(0.25))
			return
		}
		if int(count) > len(state.path) {
			resize(&state.path, int(count))
			count, ok = Core.engine_nav_find_path(nav_handle, pos, goal, filter, state.path[:])
			if !ok || count == 0 || int(count) > len(state.path) {
				state.idle_timer = max(cfg.idle_min, f32(0.25))
				return
			}
		}
		resize(&state.path, int(count))
		if len(state.path) == 0 {
			state.idle_timer = max(cfg.idle_min, f32(0.25))
			return
		}
		state.path_index = 0
		state.has_target = true
		state.target = goal
	}

	for state.path_index < len(state.path) {
		point := state.path[state.path_index]
		dx := point[0] - pos[0]
		dz := point[2] - pos[2]
		if dx * dx + dz * dz <= cfg.arrival_radius * cfg.arrival_radius {
			state.path_index += 1
			continue
		}
		break
	}
	if state.path_index >= len(state.path) {
		ai_clear_navigation_state(state)
		state.has_forced_waypoint = false
		t := nav_rng_unit(&state.rng_state)
		state.idle_timer = cfg.idle_min + (cfg.idle_max - cfg.idle_min) * t
		return
	}
	if cfg.speed <= 0 do return

	point := state.path[state.path_index]
	dx := point[0] - pos[0]
	dz := point[2] - pos[2]
	dist := f32(math.sqrt(f64(dx * dx + dz * dz)))
	if dist <= 1e-5 do return
	dir_x := dx / dist
	dir_z := dz / dist
	move_fields := [1]Core.Component_Field_Value {
		{
			name = "move_dir",
			value = Core.component_value_vec3({dir_x * cfg.speed, 0, dir_z * cfg.speed}),
		},
	}
	_ = Core.engine_ecs_component_set(
		ctx.entity,
		"character_move_intent",
		"",
		move_fields[:],
	)
}

agent_bind_schema :: proc(registry: ^CoreSchema.Schema_Registry) -> bool {
	if registry == nil do return false
	return CoreSchema.system_schema_bind_runtime(
		&registry.systems,
		"ai_wander",
		"BF_Agent.AIWander",
		ai_wander_execute,
		nil,
	)
}

//* AGENT SERVICE PROCS

@(private = "file")
agent_service_is_wandering :: proc(entity: Core.Entity_Handle) -> bool {
	state := agent_state_find(&MODULE_STATE_VALUE.agent_runtime, entity)
	return state != nil && state.has_target
}

@(private = "file")
agent_service_get_status :: proc(entity: Core.Entity_Handle, out: ^Core.Agent_Status_Info) -> bool {
	if out == nil do return false
	state := agent_state_find(&MODULE_STATE_VALUE.agent_runtime, entity)
	if state == nil do return false
	out^ = Core.Agent_Status_Info{
		wandering      = state.has_target,
		has_target     = state.has_target,
		target         = state.target,
		path_points    = u32(len(state.path)),
		path_index     = u32(max(state.path_index, 0)),
		idle_remaining = max(state.idle_timer, f32(0)),
	}
	return true
}

@(private = "file")
agent_service_set_radius :: proc(entity: Core.Entity_Handle, radius: f32) -> bool {
	if !Core.engine_ecs_entity_is_alive(entity) do return false
	fields_buf: [16]Core.Component_Field_Value
	count, enabled, ok := Core.engine_ecs_system_get(entity, "ai_wander", fields_buf[:])
	if !ok do return false
	n := min(int(count), len(fields_buf))
	found := false
	for i in 0 ..< n {
		if fields_buf[i].name != "radius" do continue
		fields_buf[i].value = Core.component_value_f32(max(radius, f32(0.1)))
		found = true
		break
	}
	if !found {
		if n >= len(fields_buf) do return false
		fields_buf[n] = Core.Component_Field_Value{
			name = "radius",
			value = Core.component_value_f32(max(radius, f32(0.1))),
		}
		n += 1
	}
	return Core.engine_ecs_system_set(entity, "ai_wander", enabled, fields_buf[:n])
}

@(private = "file")
agent_service_set_waypoint :: proc(entity: Core.Entity_Handle, waypoint: mth.Vec3) -> bool {
	if !Core.engine_ecs_entity_is_alive(entity) do return false
	state := agent_state_ensure(&MODULE_STATE_VALUE.agent_runtime, entity)
	if state == nil do return false
	state.has_forced_waypoint = true
	state.forced_waypoint = waypoint
	ai_clear_navigation_state(state)
	state.idle_timer = 0
	return true
}

@(private = "file")
agent_service_clear_waypoint :: proc(entity: Core.Entity_Handle) -> bool {
	state := agent_state_find(&MODULE_STATE_VALUE.agent_runtime, entity)
	if state == nil do return false
	state.has_forced_waypoint = false
	ai_clear_navigation_state(state)
	state.idle_timer = 0
	return true
}

@(private = "file")
agent_service_set_enabled :: proc(entity: Core.Entity_Handle, enabled: bool) -> bool {
	if !Core.engine_ecs_system_set_enabled(entity, "ai_wander", enabled) do return false
	if state := agent_state_find(&MODULE_STATE_VALUE.agent_runtime, entity); state != nil {
		if !enabled do ai_pause_wander(state)
	}
	return true
}

@(private = "file")
agent_service_force_repath :: proc(entity: Core.Entity_Handle) -> bool {
	if !Core.engine_ecs_entity_is_alive(entity) do return false
	state := agent_state_ensure(&MODULE_STATE_VALUE.agent_runtime, entity)
	if state == nil do return false
	ai_clear_navigation_state(state)
	state.idle_timer = 0
	return true
}

@(private = "file")
agent_service_forget :: proc(entity: Core.Entity_Handle) {
	agent_state_remove(&MODULE_STATE_VALUE.agent_runtime, entity)
}

@(private = "file")
agent_service_destroy_from_registry :: proc(instance: rawptr) {
	if instance == nil do return
	free(cast(^Core.Agent_Service_ABI)instance, context.allocator)
}

agent_service_build_vtable :: proc(svc: ^Core.Agent_Service_ABI) {
	if svc == nil do return
	svc^ = Core.Agent_Service_ABI{
		instance       = rawptr(&MODULE_STATE_VALUE.agent_runtime),
		destroy        = agent_service_destroy_from_registry,
		is_wandering   = agent_service_is_wandering,
		get_status     = agent_service_get_status,
		set_radius     = agent_service_set_radius,
		set_waypoint   = agent_service_set_waypoint,
		clear_waypoint = agent_service_clear_waypoint,
		set_enabled    = agent_service_set_enabled,
		force_repath   = agent_service_force_repath,
		forget         = agent_service_forget,
		api_version    = Core.AGENT_SERVICE_VERSION,
	}
}

register_agent_service :: proc(ctx: ^Core.Lib_Context, api: ^Core.Component_Registration_API) -> bool {
	if ctx == nil || api == nil do return false
	svc := new(Core.Agent_Service_ABI, context.allocator)
	if svc == nil do return false
	agent_service_build_vtable(svc)
	if !api.add_service(ctx, Core.Service_Registration{
		name     = Core.AGENT_SERVICE_NAME,
		instance = cast(rawptr)svc,
		destroy  = agent_service_destroy_from_registry,
	}) {
		free(svc, context.allocator)
		return false
	}
	MODULE_STATE_VALUE.agent_service = svc
	return true
}
