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
ANIMATION_SERVICE_VERSION :: u32(1)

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
