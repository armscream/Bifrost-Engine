package Editor

import Core ".."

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
		entity: Core.Entity_Handle,
		desc: ^Animation_Playback_Desc,
	) -> bool,
	set_time:  proc(instance: rawptr, entity: Core.Entity_Handle, seconds: f32) -> bool,
	pause:     proc(instance: rawptr, entity: Core.Entity_Handle, paused: bool) -> bool,
	set_speed: proc(instance: rawptr, entity: Core.Entity_Handle, speed: f32) -> bool,
	blend_clips: proc(
		instance: rawptr,
		entity: Core.Entity_Handle,
		samples: [^]Animation_Clip_Sample,
		count: u32,
		speed: f32,
	) -> bool,

	set_graph: proc(instance: rawptr, entity: Core.Entity_Handle, source: string) -> bool,
	set_param: proc(
		instance: rawptr,
		entity: Core.Entity_Handle,
		name: string,
		value: f32,
	) -> bool,
	get_param: proc(instance: rawptr, entity: Core.Entity_Handle, name: string) -> f32,

	set_pose:   proc(instance: rawptr, entity: Core.Entity_Handle, desc: ^Animation_Pose_Desc) -> bool,
	clear_pose: proc(instance: rawptr, entity: Core.Entity_Handle) -> bool,

	bone_world: proc(
		instance: rawptr,
		entity: Core.Entity_Handle,
		bone: string,
		out: ^[16]f32,
	) -> bool,
	bone_local: proc(
		instance: rawptr,
		entity: Core.Entity_Handle,
		bone: string,
		out: ^[16]f32,
	) -> bool,
}

@(private)
animation_service :: proc() -> ^Animation_Service_ABI {
	return Core.service_abi(ANIMATION_SERVICE_NAME, Animation_Service_ABI)
}

engine_anim_play_clip :: proc(entity: Core.Entity_Handle, desc: ^Animation_Playback_Desc) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.play_clip == nil {
		return false
	}
	return svc.play_clip(svc.instance, entity, desc)
}

engine_anim_blend_clips :: proc(
	entity: Core.Entity_Handle,
	samples: []Animation_Clip_Sample,
	speed: f32 = 1,
) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || len(samples) == 0 || svc == nil || svc.blend_clips == nil {
		return false
	}
	return svc.blend_clips(svc.instance, entity, raw_data(samples), u32(len(samples)), speed)
}

engine_anim_set_time :: proc(entity: Core.Entity_Handle, seconds: f32) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || svc == nil || svc.set_time == nil do return false
	return svc.set_time(svc.instance, entity, seconds)
}

engine_anim_pause :: proc(entity: Core.Entity_Handle, paused: bool) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || svc == nil || svc.pause == nil do return false
	return svc.pause(svc.instance, entity, paused)
}

engine_anim_set_speed :: proc(entity: Core.Entity_Handle, speed: f32) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || svc == nil || svc.set_speed == nil do return false
	return svc.set_speed(svc.instance, entity, speed)
}

engine_anim_set_graph :: proc(entity: Core.Entity_Handle, source: string) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || svc == nil || svc.set_graph == nil do return false
	return svc.set_graph(svc.instance, entity, source)
}

engine_anim_set_param :: proc(entity: Core.Entity_Handle, name: string, value: f32) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.set_param == nil {
		return false
	}
	return svc.set_param(svc.instance, entity, name, value)
}

engine_anim_get_param :: proc(entity: Core.Entity_Handle, name: string) -> f32 {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || len(name) == 0 || svc == nil || svc.get_param == nil {
		return 0
	}
	return svc.get_param(svc.instance, entity, name)
}

engine_anim_set_pose :: proc(entity: Core.Entity_Handle, desc: ^Animation_Pose_Desc) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || desc == nil || svc == nil || svc.set_pose == nil {
		return false
	}
	return svc.set_pose(svc.instance, entity, desc)
}

engine_anim_clear_pose :: proc(entity: Core.Entity_Handle) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || svc == nil || svc.clear_pose == nil do return false
	return svc.clear_pose(svc.instance, entity)
}

engine_anim_bone_world :: proc(
	entity: Core.Entity_Handle,
	bone: string,
	out: ^[16]f32,
) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || len(bone) == 0 || out == nil || svc == nil {
		return false
	}
	if svc.bone_world == nil do return false
	return svc.bone_world(svc.instance, entity, bone, out)
}

engine_anim_bone_local :: proc(
	entity: Core.Entity_Handle,
	bone: string,
	out: ^[16]f32,
) -> bool {
	svc := animation_service()
	if entity == Core.ENTITY_HANDLE_INVALID || len(bone) == 0 || out == nil || svc == nil {
		return false
	}
	if svc.bone_local == nil do return false
	return svc.bone_local(svc.instance, entity, bone, out)
}
