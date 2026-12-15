package Editor

import Core ".."

PREVIEW_ACTOR_SERVICE_NAME    :: "BF_GPU.PreviewActors"
PREVIEW_ACTOR_SERVICE_VERSION :: u32(1)

Preview_Actor_Handle :: distinct u64
PREVIEW_ACTOR_HANDLE_INVALID :: Preview_Actor_Handle(0)

Preview_Actor_Desc :: struct {
	model_source:    string,
	skeleton_source: string,
	transform:       [16]f32,
	visible:         bool,
}

Preview_Actor_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	create:        proc(instance: rawptr, desc: ^Preview_Actor_Desc) -> Preview_Actor_Handle,
	update:        proc(instance: rawptr, handle: Preview_Actor_Handle, desc: ^Preview_Actor_Desc) -> bool,
	destroy_actor: proc(instance: rawptr, handle: Preview_Actor_Handle),
	entity:        proc(instance: rawptr, handle: Preview_Actor_Handle) -> Core.Entity_Handle,
	bounds:        proc(
		instance: rawptr,
		handle: Preview_Actor_Handle,
		out_min: ^[3]f32,
		out_max: ^[3]f32,
	) -> bool,
}

@(private)
preview_actor_service :: proc() -> ^Preview_Actor_Service_ABI {
	return Core.service_abi(PREVIEW_ACTOR_SERVICE_NAME, Preview_Actor_Service_ABI)
}

engine_preview_actor_create :: proc(desc: ^Preview_Actor_Desc) -> Preview_Actor_Handle {
	svc := preview_actor_service()
	if desc == nil || svc == nil || svc.create == nil do return PREVIEW_ACTOR_HANDLE_INVALID
	return svc.create(svc.instance, desc)
}

engine_preview_actor_update :: proc(
	handle: Preview_Actor_Handle,
	desc: ^Preview_Actor_Desc,
) -> bool {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || desc == nil || svc == nil || svc.update == nil {
		return false
	}
	return svc.update(svc.instance, handle, desc)
}

engine_preview_actor_destroy :: proc(handle: Preview_Actor_Handle) {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || svc == nil || svc.destroy_actor == nil do return
	svc.destroy_actor(svc.instance, handle)
}

engine_preview_actor_entity :: proc(handle: Preview_Actor_Handle) -> Core.Entity_Handle {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || svc == nil || svc.entity == nil {
		return Core.ENTITY_HANDLE_INVALID
	}
	return svc.entity(svc.instance, handle)
}

engine_preview_actor_bounds :: proc(
	handle: Preview_Actor_Handle,
	out_min: ^[3]f32,
	out_max: ^[3]f32,
) -> bool {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || svc == nil || svc.bounds == nil do return false
	return svc.bounds(svc.instance, handle, out_min, out_max)
}
