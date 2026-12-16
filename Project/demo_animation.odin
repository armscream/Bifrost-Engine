// Project/demo_animation.odin
//
// Chooses the Ch36 locomotion clip for every human-character from its
// horizontal speed since the previous rendered frame. The character movement
// system writes the transform in Update; this system runs in PreRender before the
// renderer extracts the pose.

package Project

import "core:math"
import Core "../Engine/src/Core"

DEMO_ANIM_IDLE_CLIP :: "Idle"
DEMO_ANIM_RUN_CLIP  :: "Run"
// The cooked Idle clip is a static rest/T-pose, so idle holds the Run clip's
// first frame instead of switching to Idle.
DEMO_ANIM_IDLE_POSE_CLIP :: DEMO_ANIM_RUN_CLIP
DEMO_ANIM_MOVE_SPEED :: f32(0.15)
DEMO_ANIM_REFERENCE_SPEED :: f32(5.0)
DEMO_ANIM_MIN_RUN_RATE :: f32(0.5)
DEMO_ANIM_MAX_RUN_RATE :: f32(2.0)

Demo_Anim_Clip :: enum u8 {
	Unknown,
	Idle,
	Run,
}

Demo_Anim_Entity_State :: struct {
	last_pos: [3]f32,
	has_pos:  bool,
	clip:     Demo_Anim_Clip,
	applied:  bool,
	rate:     f32,
}

Demo_Animation_State :: struct {
	initialized: bool,
	states:      map[Core.Entity_Handle]Demo_Anim_Entity_State,
	entities:    [dynamic]Core.Entity_Handle,
	dead:        [dynamic]Core.Entity_Handle,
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
project_demo_animation_clip_for_speed :: proc(speed: f32) -> Demo_Anim_Clip {
	if speed > DEMO_ANIM_MOVE_SPEED do return .Run
	return .Idle
}

@(private)
project_demo_animation_rate_for_clip :: proc(clip: Demo_Anim_Clip, speed: f32) -> f32 {
	if clip != .Run do return 1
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

project_demo_animation_tick :: proc() {
	st := &PROJECT_DEMO_ANIMATION
	if !st.initialized do return
	if !Core.engine_map_is_active(DEMO_MAP_NAME) {
		project_demo_animation_prune(st)
		return
	}

	total := Core.engine_ecs_archetype_query("human-character", nil)
	if total == 0 {
		project_demo_animation_prune(st)
		return
	}
	if int(total) > len(st.entities) {
		resize(&st.entities, int(total))
	}
	count := min(Core.engine_ecs_archetype_query("human-character", st.entities[:int(total)]), u32(len(st.entities)))
	dt := PROJECT_DEMO_FRAME_DT

	for i in 0 ..< int(count) {
		entity := st.entities[i]
		if !Core.engine_ecs_entity_is_alive(entity) do continue
		transform: Core.Map_DB_Transform
		if !Core.engine_ecs_get_transform(entity, &transform) do continue

		state, has_state := st.states[entity]
		if !has_state do state = Demo_Anim_Entity_State{}

		pos := transform.position
		speed := f32(0)
		if state.has_pos do speed = project_demo_animation_speed(state.last_pos, pos, dt)
		state.last_pos = pos
		state.has_pos = true

		desired := project_demo_animation_clip_for_speed(speed)
		rate := project_demo_animation_rate_for_clip(desired, speed)
		if !state.applied || state.clip != desired {
			desc := Core.Animation_Playback_Desc {
				clip  = desired == .Run ? DEMO_ANIM_RUN_CLIP : DEMO_ANIM_IDLE_POSE_CLIP,
				loop  = true,
				speed = desired == .Run ? rate : 1,
			}
			if Core.engine_anim_play_clip(entity, &desc) {
				if desired == .Idle {
					_ = Core.engine_anim_set_time(entity, 0)
					_ = Core.engine_anim_pause(entity, true)
				}
				state.clip = desired
				state.applied = true
				state.rate = rate
			}
		} else if desired == .Run && abs(state.rate - rate) > 0.02 {
			if Core.engine_anim_set_speed(entity, rate) do state.rate = rate
		}
		st.states[entity] = state
	}

	project_demo_animation_prune(st)
}
