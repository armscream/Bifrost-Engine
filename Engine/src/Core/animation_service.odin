// Engine/src/Core/animation_service.odin
//
// Runtime animation service ABI.
//
// The runtime owns playback, graph evaluation, pose selection and bone queries;
// the editor and gameplay code are clients. `Entity_Handle` is a map entity or
// the entity returned by engine_preview_actor_entity, so preview actors and live
// characters share one animation path. Clip, graph and pose sources are
// asset-root-relative and are resolved by the provider.
//
// The provider (BF_GPU while the runtime is small) registers
// ANIMATION_SERVICE_NAME. A missing provider makes every helper a safe no-op.
package Core

ANIMATION_SERVICE_NAME    :: "BF_Anim.Service"
ANIMATION_SERVICE_VERSION :: u32(2)

Animation_Param_Kind :: enum u32 {
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
}

// Animation_Param is a typed graph parameter value. The f32-only `set_param` /
// `get_param` calls above stay for old callers; new code uses the typed pair.
Animation_Param :: struct {
	kind:        Animation_Param_Kind,
	bool_value:  bool,
	int_value:   i32,
	float_value: f32,
	vec2:        [2]f32,
	vec3:        [3]f32,
}

ANIMATION_ROOT_MOTION_TRANSLATION :: u32(1 << 0)
ANIMATION_ROOT_MOTION_ROTATION    :: u32(1 << 1)
ANIMATION_ROOT_MOTION_LOOPED      :: u32(1 << 2)

Animation_Root_Motion :: struct {
	translation: [3]f32,
	rotation:    [4]f32, // xyzw
	delta_time:  f32,
	flags:       u32,
}

Animation_Event_Kind :: enum u32 {
	Instant,
	Begin,
	End,
}

Animation_Event_Payload_Kind :: enum u32 {
	None,
	Float,
	Int,
	Bool,
	String,
	Vector,
	Asset,
}

// Animation_Event is one queued clip/graph/montage event. `name` and `text`
// are borrowed from the provider and stay valid until the next poll call.
Animation_Event :: struct {
	id:           u64,
	name:         string,
	time:         f32,
	kind:         Animation_Event_Kind,
	payload_kind: Animation_Event_Payload_Kind,
	float_value:  f32,
	int_value:    i32,
	bool_value:   bool,
	vector:       [3]f32,
	text:         string,
}

Animation_Montage_Desc :: struct {
	clip:             string,
	slot:             string,
	blend_in:         f32,
	blend_out:        f32,
	loop:             bool,
	root_motion_mode: u32,
}

Animation_Character_State :: struct {
	grounded:        bool,
	velocity:        [3]f32,
	planar_speed:    f32,
	vertical_speed:  f32,
	ground_normal:   [3]f32,
	slope_rad:       f32,
	turn_rate:       f32,
	air_time:        f32,
	ragdoll:         bool,
	floor_distance:  f32,
}

ANIMATION_REPLICATION_MAX_PARAMS :: 16

Animation_Named_Param :: struct {
	name:  string,
	value: Animation_Param,
}

// Animation_Replication_State is the compact graph state replicated through
// BF_REP: graph asset identity, parameter snapshot and state-machine cursor.
// Poses, palettes and clip samples never travel in it.
Animation_Replication_State :: struct {
	graph_source:         string,
	current_state:        u32,
	previous_state:       u32,
	transition_elapsed:   f32,
	transition_duration:  f32,
	state_time:           f32,
	root_motion_mode:     u32,
	param_count:          u32,
	params:               [ANIMATION_REPLICATION_MAX_PARAMS]Animation_Named_Param,
}

Animation_Playback_Desc :: struct {
	clip:       string,
	loop:       bool,
	speed:      f32,
	start_time: f32,
}

Animation_Clip_Sample :: struct {
	clip:   string,
	weight: f32,
}

Animation_Pose_Desc :: struct {
	source:    string,
	crossfade: f32,
}

Animation_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	play_clip: proc(
		instance: rawptr,
		entity: Entity_Handle,
		desc: ^Animation_Playback_Desc,
	) -> bool,
	set_time:  proc(instance: rawptr, entity: Entity_Handle, seconds: f32) -> bool,
	pause:     proc(instance: rawptr, entity: Entity_Handle, paused: bool) -> bool,
	set_speed: proc(instance: rawptr, entity: Entity_Handle, speed: f32) -> bool,
	blend_clips: proc(
		instance: rawptr,
		entity: Entity_Handle,
		samples: [^]Animation_Clip_Sample,
		count: u32,
		speed: f32,
	) -> bool,

	set_graph: proc(instance: rawptr, entity: Entity_Handle, source: string) -> bool,
	set_param: proc(
		instance: rawptr,
		entity: Entity_Handle,
		name: string,
		value: f32,
	) -> bool,
	get_param: proc(instance: rawptr, entity: Entity_Handle, name: string) -> f32,

	set_pose:   proc(instance: rawptr, entity: Entity_Handle, desc: ^Animation_Pose_Desc) -> bool,
	clear_pose: proc(instance: rawptr, entity: Entity_Handle) -> bool,

	bone_world: proc(
		instance: rawptr,
		entity: Entity_Handle,
		bone: string,
		out: ^[16]f32,
	) -> bool,
	bone_local: proc(
		instance: rawptr,
		entity: Entity_Handle,
		bone: string,
		out: ^[16]f32,
	) -> bool,
	// Hide vertices primarily weighted to `bone` for one entity; an empty bone
	// clears the override. Appended so the ABI stays append-only.
	set_hidden_bone: proc(
		instance: rawptr,
		entity: Entity_Handle,
		bone: string,
	) -> bool,
	set_hidden_bones: proc(
		instance: rawptr,
		entity: Entity_Handle,
		bones: [^]string,
		count: u32,
	) -> bool,
	// Drives the skeletal look-at chain (head, neck, upper back) toward a
	// world-space direction. A zero weight clears the look-at override.
	set_look_at: proc(
		instance: rawptr,
		entity: Entity_Handle,
		direction: [3]f32,
		weight: f32,
	) -> bool,
	// Typed parameter, root motion, event, montage, character-state and
	// replication hooks. Appended so the ABI stays append-only.
	set_param_typed: proc(
		instance: rawptr,
		entity: Entity_Handle,
		name: string,
		value: ^Animation_Param,
	) -> bool,
	get_param_typed: proc(
		instance: rawptr,
		entity: Entity_Handle,
		name: string,
		out: ^Animation_Param,
	) -> bool,
	consume_root_motion: proc(
		instance: rawptr,
		entity: Entity_Handle,
		out: ^Animation_Root_Motion,
	) -> bool,
	poll_events: proc(
		instance: rawptr,
		entity: Entity_Handle,
		out: [^]Animation_Event,
		capacity: u32,
	) -> u32,
	play_montage: proc(
		instance: rawptr,
		entity: Entity_Handle,
		desc: ^Animation_Montage_Desc,
	) -> bool,
	stop_montage: proc(
		instance: rawptr,
		entity: Entity_Handle,
		slot: string,
	) -> bool,
	set_character_state: proc(
		instance: rawptr,
		entity: Entity_Handle,
		state: ^Animation_Character_State,
	) -> bool,
	get_replication_state: proc(
		instance: rawptr,
		entity: Entity_Handle,
		out: ^Animation_Replication_State,
	) -> bool,
	apply_replication_state: proc(
		instance: rawptr,
		entity: Entity_Handle,
		state: ^Animation_Replication_State,
	) -> bool,
}

@(private)
animation_service :: proc() -> ^Animation_Service_ABI {
	return service_abi(ANIMATION_SERVICE_NAME, Animation_Service_ABI)
}

engine_anim_play_clip :: proc(entity: Entity_Handle, desc: ^Animation_Playback_Desc) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.play_clip == nil {
		return false
	}
	return svc.play_clip(svc.instance, entity, desc)
}

engine_anim_blend_clips :: proc(
	entity: Entity_Handle,
	samples: []Animation_Clip_Sample,
	speed: f32 = 1,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(samples) == 0 || svc == nil || svc.blend_clips == nil {
		return false
	}
	return svc.blend_clips(svc.instance, entity, raw_data(samples), u32(len(samples)), speed)
}

engine_anim_set_time :: proc(entity: Entity_Handle, seconds: f32) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_time == nil do return false
	return svc.set_time(svc.instance, entity, seconds)
}

engine_anim_pause :: proc(entity: Entity_Handle, paused: bool) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.pause == nil do return false
	return svc.pause(svc.instance, entity, paused)
}

engine_anim_set_speed :: proc(entity: Entity_Handle, speed: f32) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_speed == nil do return false
	return svc.set_speed(svc.instance, entity, speed)
}

engine_anim_set_graph :: proc(entity: Entity_Handle, source: string) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_graph == nil do return false
	return svc.set_graph(svc.instance, entity, source)
}

engine_anim_set_param :: proc(entity: Entity_Handle, name: string, value: f32) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.set_param == nil {
		return false
	}
	return svc.set_param(svc.instance, entity, name, value)
}

engine_anim_get_param :: proc(entity: Entity_Handle, name: string) -> f32 {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.get_param == nil {
		return 0
	}
	return svc.get_param(svc.instance, entity, name)
}

engine_anim_set_pose :: proc(entity: Entity_Handle, desc: ^Animation_Pose_Desc) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.set_pose == nil {
		return false
	}
	return svc.set_pose(svc.instance, entity, desc)
}

engine_anim_clear_pose :: proc(entity: Entity_Handle) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.clear_pose == nil do return false
	return svc.clear_pose(svc.instance, entity)
}

engine_anim_bone_world :: proc(
	entity: Entity_Handle,
	bone: string,
	out: ^[16]f32,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(bone) == 0 || out == nil || svc == nil {
		return false
	}
	if svc.bone_world == nil do return false
	return svc.bone_world(svc.instance, entity, bone, out)
}

engine_anim_set_hidden_bone :: proc(entity: Entity_Handle, bone: string) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_hidden_bone == nil {
		return false
	}
	return svc.set_hidden_bone(svc.instance, entity, bone)
}

engine_anim_clear_hidden_bone :: proc(entity: Entity_Handle) -> bool {
	return engine_anim_set_hidden_bone(entity, "")
}

engine_anim_set_hidden_bones :: proc(entity: Entity_Handle, bones: []string) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil do return false
	if svc.set_hidden_bones != nil {
		return svc.set_hidden_bones(svc.instance, entity, raw_data(bones), u32(len(bones)))
	}
	if len(bones) == 0 do return engine_anim_clear_hidden_bone(entity)
	return engine_anim_set_hidden_bone(entity, bones[0])
}

engine_anim_clear_hidden_bones :: proc(entity: Entity_Handle) -> bool {
	return engine_anim_set_hidden_bones(entity, nil)
}

engine_anim_set_look_at :: proc(
	entity: Entity_Handle,
	direction: [3]f32,
	weight: f32 = 1,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_look_at == nil do return false
	return svc.set_look_at(svc.instance, entity, direction, weight)
}

engine_anim_bone_local :: proc(
	entity: Entity_Handle,
	bone: string,
	out: ^[16]f32,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(bone) == 0 || out == nil || svc == nil {
		return false
	}
	if svc.bone_local == nil do return false
	return svc.bone_local(svc.instance, entity, bone, out)
}

engine_anim_set_param_typed :: proc(
	entity: Entity_Handle,
	name: string,
	value: Animation_Param,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.set_param_typed == nil {
		return false
	}
	local := value
	return svc.set_param_typed(svc.instance, entity, name, &local)
}

engine_anim_get_param_typed :: proc(
	entity: Entity_Handle,
	name: string,
	out: ^Animation_Param,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(name) == 0 || out == nil || svc == nil {
		return false
	}
	if svc.get_param_typed == nil do return false
	return svc.get_param_typed(svc.instance, entity, name, out)
}

engine_anim_consume_root_motion :: proc(
	entity: Entity_Handle,
	out: ^Animation_Root_Motion,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || out == nil || svc == nil {
		return false
	}
	if svc.consume_root_motion == nil do return false
	return svc.consume_root_motion(svc.instance, entity, out)
}

engine_anim_poll_events :: proc(
	entity: Entity_Handle,
	events: []Animation_Event,
) -> int {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(events) == 0 || svc == nil || svc.poll_events == nil {
		return 0
	}
	return int(svc.poll_events(svc.instance, entity, raw_data(events), u32(len(events))))
}

engine_anim_play_montage :: proc(
	entity: Entity_Handle,
	desc: ^Animation_Montage_Desc,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.play_montage == nil {
		return false
	}
	return svc.play_montage(svc.instance, entity, desc)
}

engine_anim_stop_montage :: proc(entity: Entity_Handle, slot: string) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(slot) == 0 || svc == nil || svc.stop_montage == nil {
		return false
	}
	return svc.stop_montage(svc.instance, entity, slot)
}

engine_anim_set_character_state :: proc(
	entity: Entity_Handle,
	state: ^Animation_Character_State,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || state == nil || svc == nil || svc.set_character_state == nil {
		return false
	}
	return svc.set_character_state(svc.instance, entity, state)
}

engine_anim_get_replication_state :: proc(
	entity: Entity_Handle,
	out: ^Animation_Replication_State,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || out == nil || svc == nil {
		return false
	}
	if svc.get_replication_state == nil do return false
	return svc.get_replication_state(svc.instance, entity, out)
}

engine_anim_apply_replication_state :: proc(
	entity: Entity_Handle,
	state: ^Animation_Replication_State,
) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || state == nil || svc == nil {
		return false
	}
	if svc.apply_replication_state == nil do return false
	return svc.apply_replication_state(svc.instance, entity, state)
}
