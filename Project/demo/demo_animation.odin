// Project/demo_animation.odin
//
// Chooses and blends the Ch36 locomotion clips for every human-character from
// its horizontal speed since the previous rendered frame. Idle is the baked
// Idle.fbx clip; movement ramps the blend weight toward the Run clip. The
// character movement system writes the transform in Update; this system runs in
// PreRender before the renderer extracts the pose.

package demo

import "core:fmt"
import "core:math"
import Core "../../Engine/src/Core"

DEMO_ANIM_IDLE_CLIP :: "Idle"
DEMO_ANIM_RUN_CLIP  :: "Run"
DEMO_ANIM_MOVE_SPEED :: f32(0.15)
DEMO_ANIM_BLEND_SPEED :: f32(2.0)
DEMO_ANIM_REFERENCE_SPEED :: f32(5.0)
DEMO_ANIM_MIN_RUN_RATE :: f32(0.5)
DEMO_ANIM_MAX_RUN_RATE :: f32(2.0)

Demo_Anim_Clip :: enum u8 {
	Unknown,
	Idle,
	Run,
	Blend,
}

Demo_Anim_Entity_State :: struct {
	last_pos:   [3]f32,
	has_pos:    bool,
	clip:       Demo_Anim_Clip,
	applied:    bool,
	rate:       f32,
	run_weight: f32,
}

Demo_Animation_State :: struct {
	initialized:           bool,
	interpolation_enabled: bool,
	states:                map[Core.Entity_Handle]Demo_Anim_Entity_State,
	entities:              [dynamic]Core.Entity_Handle,
	dead:                  [dynamic]Core.Entity_Handle,
}

PROJECT_DEMO_ANIMATION := Demo_Animation_State{}
PROJECT_DEMO_FRAME_DT: f32

@(private)
project_demo_animation_speed :: proc(last_pos, pos: [3]f32, dt: f32) -> f32 {
	if dt <= 1e-5 do return 0
	dx := pos[0] - last_pos[0]
	dz := pos[2] - last_pos[2]
	return f32(math.sqrt(f64(dx * dx + dz * dz))) / dt
}

@(private)
project_demo_animation_run_weight :: proc(speed: f32) -> f32 {
	if speed <= DEMO_ANIM_MOVE_SPEED do return 0
	if speed >= DEMO_ANIM_BLEND_SPEED do return 1
	return clamp(
		(speed - DEMO_ANIM_MOVE_SPEED) / (DEMO_ANIM_BLEND_SPEED - DEMO_ANIM_MOVE_SPEED),
		0,
		1,
	)
}

@(private)
project_demo_animation_clip_for_speed :: proc(speed: f32) -> Demo_Anim_Clip {
	if speed > DEMO_ANIM_MOVE_SPEED do return .Run
	return .Idle
}

@(private)
project_demo_animation_rate_for_clip :: proc(clip: Demo_Anim_Clip, speed: f32) -> f32 {
	if clip != .Run && clip != .Blend do return 1
	return clamp(
		speed / DEMO_ANIM_REFERENCE_SPEED,
		DEMO_ANIM_MIN_RUN_RATE,
		DEMO_ANIM_MAX_RUN_RATE,
	)
}

project_demo_animation_init :: proc() {
	st := &PROJECT_DEMO_ANIMATION
	if st.initialized do return
	st.states = make(map[Core.Entity_Handle]Demo_Anim_Entity_State, context.allocator)
	st.entities = make([dynamic]Core.Entity_Handle, 0, 16, context.allocator)
	st.dead = make([dynamic]Core.Entity_Handle, 0, 16, context.allocator)
	st.initialized = true
}

project_demo_animation_shutdown :: proc() {
	st := &PROJECT_DEMO_ANIMATION
	if !st.initialized do return
	delete(st.states)
	delete(st.entities)
	delete(st.dead)
	st^ = Demo_Animation_State{}
}

@(private = "file")
project_demo_animation_prune :: proc(st: ^Demo_Animation_State) {
	clear(&st.dead)
	for entity, _ in st.states {
		if !Core.engine_ecs_entity_is_alive(entity) do append(&st.dead, entity)
	}
	for entity in st.dead do delete_key(&st.states, entity)
}

// project_demo_animation_present_transform uses the replication session's
// interpolated presentation pose when available and falls back to the
// authoritative ECS transform for local-only entities.
project_demo_animation_present_transform :: proc(
	entity: Core.Entity_Handle,
	out: ^Core.Map_DB_Transform,
) -> bool {
	if out == nil do return false
	if Core.engine_replication_sample_present_transform(entity, out) do return true
	return Core.engine_ecs_get_transform(entity, out)
}

project_demo_animation_tick :: proc() {
	st := &PROJECT_DEMO_ANIMATION
	if !st.initialized do return
	if !project_demo_map_is_active() {
		project_demo_animation_prune(st)
		return
	}
	if !st.interpolation_enabled {
		st.interpolation_enabled = Core.engine_replication_set_interpolation(true)
	}

	total := Core.engine_ecs_component_query("character_mover", nil)
	if total == 0 {
		project_demo_animation_prune(st)
		return
	}
	if int(total) > len(st.entities) {
		resize(&st.entities, int(total))
	}
	count := min(Core.engine_ecs_component_query("character_mover", st.entities[:int(total)]), u32(len(st.entities)))
	dt := PROJECT_DEMO_FRAME_DT

	for i in 0 ..< int(count) {
		entity := st.entities[i]
		if !Core.engine_ecs_entity_is_alive(entity) do continue
		transform: Core.Map_DB_Transform
		if !project_demo_animation_present_transform(entity, &transform) do continue

		state, has_state := st.states[entity]
		if !has_state do state = Demo_Anim_Entity_State{}

		pos := transform.position
		speed := f32(0)
		if state.has_pos do speed = project_demo_animation_speed(state.last_pos, pos, dt)
		state.last_pos = pos
		state.has_pos = true

		run_weight := project_demo_animation_run_weight(speed)
		rate := project_demo_animation_rate_for_clip(.Blend, speed)
		if run_weight <= 0 {
			if !state.applied || state.clip != .Idle {
				desc := Core.Animation_Playback_Desc {
					clip  = DEMO_ANIM_IDLE_CLIP,
					loop  = true,
					speed = 1,
				}
				if Core.engine_anim_play_clip(entity, &desc) {
					state.clip = .Idle
					state.applied = true
					state.rate = 1
					state.run_weight = 0
				}
			}
		} else if run_weight >= 1 {
			if !state.applied || state.clip != .Run {
				desc := Core.Animation_Playback_Desc {
					clip  = DEMO_ANIM_RUN_CLIP,
					loop  = true,
					speed = rate,
				}
				if Core.engine_anim_play_clip(entity, &desc) {
					state.clip = .Run
					state.applied = true
					state.rate = rate
					state.run_weight = 1
				}
			} else if abs(state.rate - rate) > 0.02 {
				if Core.engine_anim_set_speed(entity, rate) {
					state.rate = rate
				}
			}
		} else {
			needs_update := !state.applied ||
				state.clip != .Blend ||
				abs(state.run_weight - run_weight) > 0.005 ||
				abs(state.rate - rate) > 0.02
			if needs_update {
				samples := [2]Core.Animation_Clip_Sample {
					{clip = DEMO_ANIM_IDLE_CLIP, weight = 1 - run_weight},
					{clip = DEMO_ANIM_RUN_CLIP, weight = run_weight},
				}
				if Core.engine_anim_blend_clips(entity, samples[:], rate) {
					state.clip = .Blend
					state.applied = true
					state.rate = rate
					state.run_weight = run_weight
				}
			}
		}
		st.states[entity] = state
	}

	project_demo_animation_prune(st)
	DEBUG_DUMP_FRAMES += 1
	if DEBUG_DUMP_FRAMES % 120 == 0 {
		fmt.printfln("[DemoAnim] count=%d", count)
		for i in 0 ..< int(count) {
			entity := st.entities[i]
			t: Core.Map_DB_Transform
			if !project_demo_animation_present_transform(entity, &t) do continue
			s := st.states[entity]
			fmt.printfln("[DemoAnim] e=%v pos=%.1f,%.1f,%.1f clip=%v applied=%v rate=%.2f rw=%.2f", entity, t.position.x, t.position.y, t.position.z, s.clip, s.applied, s.rate, s.run_weight)
		}
	}
}

@(private = "file")
DEBUG_DUMP_FRAMES: int
