// Project/ai_wander.odin
//
// Project-side AI wander behavior. The engine/Nav SDK owns navigation; this
// game code owns the wandering policy and entity state. It is bound to the
// authored "ai_wander" entity system schema from Project/main.odin.
package demo

import "base:runtime"
import "core:math"
import Core "../../Engine/src/Core"
import mth "../../Engine/src/Core/BF_Math"

AI_Wander_Config :: struct {
	radius:         f32,
	speed:          f32,
	idle_min:       f32,
	idle_max:       f32,
	arrival_radius: f32,
	seed:           i32,
}

AI_Wander_State :: struct {
	entity:              Core.Entity_Handle,
	initialized:         bool,
	has_anchor:          bool,
	anchor:              mth.Vec3,
	has_target:          bool,
	path:                [dynamic]mth.Vec3,
	path_index:          int,
	idle_timer:          f32,
	rng_state:           u64,
	last_seed:           i32,
}

AI_Wander_Runtime :: struct {
	allocator:     runtime.Allocator,
	initialized:   bool,
	states:        map[Core.Entity_Handle]^AI_Wander_State,
	prune_scratch: [dynamic]Core.Entity_Handle,
}

PROJECT_AI_WANDER := AI_Wander_Runtime{}

project_ai_wander_init :: proc(allocator := context.allocator) {
	rt := &PROJECT_AI_WANDER
	if rt.initialized do return
	rt.allocator = allocator
	rt.states = make(map[Core.Entity_Handle]^AI_Wander_State, allocator)
	rt.prune_scratch = make([dynamic]Core.Entity_Handle, 0, 16, allocator)
	rt.initialized = true
}

@(private = "file")
ai_state_destroy :: proc(rt: ^AI_Wander_Runtime, state: ^AI_Wander_State) {
	if rt == nil || state == nil do return
	if state.path != nil do delete(state.path)
	free(state, rt.allocator)
}

project_ai_wander_destroy :: proc() {
	rt := &PROJECT_AI_WANDER
	if !rt.initialized do return
	for _, state in rt.states do ai_state_destroy(rt, state)
	delete(rt.states)
	delete(rt.prune_scratch)
	rt^ = AI_Wander_Runtime{}
}

@(private = "file")
ai_state_find :: proc(rt: ^AI_Wander_Runtime, entity: Core.Entity_Handle) -> ^AI_Wander_State {
	if rt == nil || entity == Core.ENTITY_HANDLE_INVALID do return nil
	if state, ok := rt.states[entity]; ok do return state
	return nil
}

@(private = "file")
ai_state_ensure :: proc(rt: ^AI_Wander_Runtime, entity: Core.Entity_Handle) -> ^AI_Wander_State {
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
ai_state_remove :: proc(rt: ^AI_Wander_Runtime, entity: Core.Entity_Handle) {
	if rt == nil || entity == Core.ENTITY_HANDLE_INVALID do return
	if state, ok := rt.states[entity]; ok {
		delete_key(&rt.states, entity)
		ai_state_destroy(rt, state)
	}
}

project_ai_prune_dead :: proc() {
	rt := &PROJECT_AI_WANDER
	if !rt.initialized || len(rt.states) == 0 do return
	clear(&rt.prune_scratch)
	for entity, _ in rt.states {
		if !Core.engine_ecs_entity_is_alive(entity) {
			append(&rt.prune_scratch, entity)
		}
	}
	for entity in rt.prune_scratch {
		ai_state_remove(rt, entity)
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
ai_config :: proc(fields: []Core.Component_Field_Value) -> AI_Wander_Config {
	cfg := AI_Wander_Config{
		radius         = ai_field_f32(fields, "radius", 10.0),
		speed          = ai_field_f32(fields, "speed", 1.0),
		idle_min       = ai_field_f32(fields, "idle_min", 1.0),
		idle_max       = ai_field_f32(fields, "idle_max", 3.0),
		arrival_radius = ai_field_f32(fields, "arrival_radius", 0.5),
		seed           = ai_field_i32(fields, "seed", 0),
	}
	cfg.radius = max(cfg.radius, f32(0.1))
	cfg.speed = clamp(cfg.speed, f32(0), f32(1))
	cfg.idle_min = max(cfg.idle_min, f32(0))
	if cfg.idle_max < cfg.idle_min do cfg.idle_max = cfg.idle_min
	cfg.arrival_radius = max(cfg.arrival_radius, f32(0.05))
	return cfg
}

@(private = "file")
ai_character_filter :: proc(entity: Core.Entity_Handle) -> Core.Nav_Query_Filter {
	radius := Core.NAV_DEFAULT_AGENT_RADIUS
	half_height := f32(0.9)
	slope_limit := Core.NAV_DEFAULT_WALKABLE_SLOPE
	step_height := Core.NAV_DEFAULT_STEP_HEIGHT
	fields_buf: [16]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "character_mover", "", fields_buf[:])
	if ok && count > 0 {
		fields := fields_buf[:min(int(count), len(fields_buf))]
		radius = ai_field_f32(fields, "capsule_radius", radius)
		half_height = ai_field_f32(fields, "capsule_half_height", half_height)
		slope_limit = ai_field_f32(fields, "slope_limit", slope_limit)
		step_height = ai_field_f32(fields, "step_height", step_height)
	}
	return Core.nav_query_filter_character(radius, half_height, slope_limit, step_height)
}

@(private = "file")
ai_rng_next :: proc(state: ^u64) -> u64 {
	state^ += u64(0x9E3779B97F4A7C15)
	z := state^
	z = (z ~ (z >> 30)) * u64(0xBF58476D1CE4E5B9)
	z = (z ~ (z >> 27)) * u64(0x94D049BB133111EB)
	return z ~ (z >> 31)
}

@(private = "file")
ai_rng_unit :: proc(state: ^u64) -> f32 {
	return f32(ai_rng_next(state) >> 40) * (1.0 / f32(1 << 24))
}

@(private = "file")
ai_entity_seed_state :: proc(state: ^AI_Wander_State, entity: Core.Entity_Handle, seed: i32) {
	if state == nil do return
	entity_key := u64(i64(entity))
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

ai_wander_execute :: proc(ctx: ^Core.Entity_System_Context) {
	if ctx == nil || ctx.entity == Core.ENTITY_HANDLE_INVALID do return
	rt := &PROJECT_AI_WANDER
	if !rt.initialized do return
	if !Core.engine_ecs_entity_is_alive(ctx.entity) {
		ai_state_remove(rt, ctx.entity)
		return
	}

	if Core.engine_controller_is_possessed(ctx.entity) {
		if state := ai_state_find(rt, ctx.entity); state != nil {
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

	state := ai_state_ensure(rt, ctx.entity)
	if state == nil do return
	if !state.has_anchor {
		state.anchor = pos
		state.has_anchor = true
		state.idle_timer = 0
	}

	cfg := ai_config(ctx.config)
	ai_entity_seed_state(state, ctx.entity, cfg.seed)
	filter := ai_character_filter(ctx.entity)
	move_time_fraction := f32(1)

	if !state.has_target {
		if state.idle_timer > 0 {
			state.idle_timer -= ctx.dt
			if state.idle_timer > 0 do return
			// Preserve the remainder of this frame after the idle timer expired
			// so the next path start does not lose a frame at low frame rates.
			move_time_fraction = clamp(-state.idle_timer / ctx.dt, f32(0), f32(1))
			state.idle_timer = 0
		}
		goal: mth.Vec3
		has_goal := false
		seed := ai_rng_next(&state.rng_state)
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
		t := ai_rng_unit(&state.rng_state)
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
	scale := cfg.speed * move_time_fraction
	move_fields := [1]Core.Component_Field_Value {
		{
			name = "move_dir",
			value = Core.component_value_vec3({dir_x * scale, 0, dir_z * scale}),
		},
	}
	_ = Core.engine_ecs_component_set(
		ctx.entity,
		"character_move_intent",
		"",
		move_fields[:],
	)
}
