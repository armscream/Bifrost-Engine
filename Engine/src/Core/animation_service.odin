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
// The provider (BF_Anim, or BF_GPU while the runtime is small) registers
// ANIMATION_SERVICE_NAME. A missing provider makes every helper a safe no-op.
package Core

ANIMATION_SERVICE_NAME    :: "BF_Anim.Service"
ANIMATION_SERVICE_VERSION :: u32(1)

// Animation_Playback_Desc starts one clip by name. `start_time` is seconds into
// the clip; a negative value starts at 0. `loop == false` holds the final frame.
Animation_Playback_Desc :: struct {
	clip:       string,
	loop:       bool,
	speed:      f32,
	start_time: f32,
}

// Animation_Clip_Sample is one entry of a manual blend. The provider resolves
// names against the entity's model and normalises the weights.
Animation_Clip_Sample :: struct {
	clip:   string,
	weight: f32,
}

// Animation_Pose_Desc selects a saved .bpose (or a one-frame clip). `crossfade`
// blends from the current pose over that many seconds; 0 snaps.
Animation_Pose_Desc :: struct {
	source:    string,
	crossfade: f32,
}

// Animation_Service_ABI is the runtime animation vtable. Field order, types and
// sizes must stay in lockstep with the provider (the provider asserts layout).
Animation_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	// Direct clip playback.
	play_clip: proc(
		instance: rawptr,
		entity: Entity_Handle,
		desc: ^Animation_Playback_Desc,
	) -> bool,
	set_time:  proc(instance: rawptr, entity: Entity_Handle, seconds: f32) -> bool,
	pause:     proc(instance: rawptr, entity: Entity_Handle, paused: bool) -> bool,
	set_speed: proc(instance: rawptr, entity: Entity_Handle, speed: f32) -> bool,
	// blend_clips starts up to the palette's clip budget with explicit weights.
	blend_clips: proc(
		instance: rawptr,
		entity: Entity_Handle,
		samples: [^]Animation_Clip_Sample,
		count: u32,
		speed: f32,
	) -> bool,

	// Animation graph. An empty source clears the graph and returns the entity
	// to direct clip playback. Parameters are scalar; the graph catalog owns
	// their names and defaults.
	set_graph: proc(instance: rawptr, entity: Entity_Handle, source: string) -> bool,
	set_param: proc(
		instance: rawptr,
		entity: Entity_Handle,
		name: string,
		value: f32,
	) -> bool,
	get_param: proc(instance: rawptr, entity: Entity_Handle, name: string) -> f32,

	// Pose authoring and preview.
	set_pose:   proc(instance: rawptr, entity: Entity_Handle, desc: ^Animation_Pose_Desc) -> bool,
	clear_pose: proc(instance: rawptr, entity: Entity_Handle) -> bool,

	// Bone queries for editor overlays, socket placement and IK targets. The
	// names come from the cooked .bSK joint name table. Matrices are BF_Math
	// column-major 4x4 values; bone_world includes the entity's world transform.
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
}

@(private)
animation_service :: proc() -> ^Animation_Service_ABI {
	return service_abi(ANIMATION_SERVICE_NAME, Animation_Service_ABI)
}

// engine_anim_play_clip starts one named clip on an entity or preview actor.
engine_anim_play_clip :: proc(entity: Entity_Handle, desc: ^Animation_Playback_Desc) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.play_clip == nil {
		return false
	}
	return svc.play_clip(svc.instance, entity, desc)
}

// engine_anim_blend_clips starts a manual weighted blend. The caller owns
// `samples` for the call only.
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

// engine_anim_set_time seeks the current clip or pose. It is the editor scrub
// primitive; the value is clamped by the provider to the clip duration.
engine_anim_set_time :: proc(entity: Entity_Handle, seconds: f32) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_time == nil do return false
	return svc.set_time(svc.instance, entity, seconds)
}

// engine_anim_pause freezes or resumes playback without changing the seek time.
engine_anim_pause :: proc(entity: Entity_Handle, paused: bool) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.pause == nil do return false
	return svc.pause(svc.instance, entity, paused)
}

// engine_anim_set_speed scales playback rate. Zero is equivalent to pause for
// providers that compute time from a start clock.
engine_anim_set_speed :: proc(entity: Entity_Handle, speed: f32) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_speed == nil do return false
	return svc.set_speed(svc.instance, entity, speed)
}

// engine_anim_set_graph assigns a compiled animation graph asset (.bgraph).
// An empty source clears the graph and returns the entity to clip playback.
engine_anim_set_graph :: proc(entity: Entity_Handle, source: string) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.set_graph == nil do return false
	return svc.set_graph(svc.instance, entity, source)
}

// engine_anim_set_param drives one scalar graph parameter.
engine_anim_set_param :: proc(entity: Entity_Handle, name: string, value: f32) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.set_param == nil {
		return false
	}
	return svc.set_param(svc.instance, entity, name, value)
}

// engine_anim_get_param reads one scalar graph parameter. A missing provider or
// parameter reads as 0.
engine_anim_get_param :: proc(entity: Entity_Handle, name: string) -> f32 {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.get_param == nil {
		return 0
	}
	return svc.get_param(svc.instance, entity, name)
}

// engine_anim_set_pose applies a saved pose. The provider treats a .bpose as a
// one-frame clip, so crossfade follows the same path as clip blending.
engine_anim_set_pose :: proc(entity: Entity_Handle, desc: ^Animation_Pose_Desc) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.set_pose == nil {
		return false
	}
	return svc.set_pose(svc.instance, entity, desc)
}

// engine_anim_clear_pose returns the entity to the rest pose or active graph.
engine_anim_clear_pose :: proc(entity: Entity_Handle) -> bool {
	svc := animation_service()
	if entity == ENTITY_HANDLE_INVALID || svc == nil || svc.clear_pose == nil do return false
	return svc.clear_pose(svc.instance, entity)
}

// engine_anim_bone_world resolves a named joint to a world matrix for editor
// overlays, socket placement and IK targets. It is a read-only query; the
// runtime never stalls a frame for it. Providers may serve the last evaluated
// pose, which is one frame behind during playback.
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

// engine_anim_bone_local resolves a named joint to its local matrix. Local bone
// edits in the pose editor use this to seed the shared gizmo.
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
