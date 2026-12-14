// Engine/src/Core/preview_actor.odin
//
// Renderer-owned preview actors for editor mesh viewports.
//
// A preview actor is a render instance that is not part of the loaded .bmap.
// The editor opens a .bmodel in the Viewport without mutating the document:
// BF_GPU owns the instance, streams the asset, and exposes the backing entity
// so the animation and socket services work unchanged. A provider registers
// PREVIEW_ACTOR_SERVICE_NAME; a renderer without preview support simply leaves
// the service unregistered and these helpers return PREVIEW_ACTOR_HANDLE_INVALID.
package Core

PREVIEW_ACTOR_SERVICE_NAME    :: "BF_GPU.PreviewActors"
PREVIEW_ACTOR_SERVICE_VERSION :: u32(1)

Preview_Actor_Handle :: distinct u64
PREVIEW_ACTOR_HANDLE_INVALID :: Preview_Actor_Handle(0)

// Preview_Actor_Desc describes one preview instance. `model_source` is relative
// to the asset root. `skeleton_source` is empty for a static model or when the
// renderer should resolve the model's own .bSK. Strings are borrowed for the
// call and cloned by the provider. `transform` is a BF_Math column-major world
// matrix.
Preview_Actor_Desc :: struct {
	model_source:    string,
	skeleton_source: string,
	transform:       [16]f32,
	visible:         bool,
}

// Preview_Actor_Service_ABI is the renderer's preview vtable. `entity` returns
// the runtime entity that backs the actor; animation and socket services target
// it exactly as they target a map entity.
Preview_Actor_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	create:        proc(instance: rawptr, desc: ^Preview_Actor_Desc) -> Preview_Actor_Handle,
	update:        proc(instance: rawptr, handle: Preview_Actor_Handle, desc: ^Preview_Actor_Desc) -> bool,
	destroy_actor: proc(instance: rawptr, handle: Preview_Actor_Handle),
	entity:        proc(instance: rawptr, handle: Preview_Actor_Handle) -> Entity_Handle,
	bounds:        proc(
		instance: rawptr,
		handle: Preview_Actor_Handle,
		out_min: ^[3]f32,
		out_max: ^[3]f32,
	) -> bool,
}

@(private)
preview_actor_service :: proc() -> ^Preview_Actor_Service_ABI {
	return service_abi(PREVIEW_ACTOR_SERVICE_NAME, Preview_Actor_Service_ABI)
}

// engine_preview_actor_create opens a non-document render instance. Returns
// PREVIEW_ACTOR_HANDLE_INVALID when no renderer preview provider is registered.
engine_preview_actor_create :: proc(desc: ^Preview_Actor_Desc) -> Preview_Actor_Handle {
	svc := preview_actor_service()
	if desc == nil || svc == nil || svc.create == nil do return PREVIEW_ACTOR_HANDLE_INVALID
	return svc.create(svc.instance, desc)
}

// engine_preview_actor_update replaces the actor's model or transform. The
// provider may keep the previous GPU payload when the model source is unchanged.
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

// engine_preview_actor_destroy releases the actor and its render instance.
engine_preview_actor_destroy :: proc(handle: Preview_Actor_Handle) {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || svc == nil || svc.destroy_actor == nil do return
	svc.destroy_actor(svc.instance, handle)
}

// engine_preview_actor_entity returns the entity backing the actor, or
// ENTITY_HANDLE_INVALID when the provider has not created it yet.
engine_preview_actor_entity :: proc(handle: Preview_Actor_Handle) -> Entity_Handle {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || svc == nil || svc.entity == nil {
		return ENTITY_HANDLE_INVALID
	}
	return svc.entity(svc.instance, handle)
}

// engine_preview_actor_bounds returns the actor's world-space AABB for camera
// framing. False means the model is not resident yet.
engine_preview_actor_bounds :: proc(
	handle: Preview_Actor_Handle,
	out_min: ^[3]f32,
	out_max: ^[3]f32,
) -> bool {
	svc := preview_actor_service()
	if handle == PREVIEW_ACTOR_HANDLE_INVALID || svc == nil || svc.bounds == nil do return false
	return svc.bounds(svc.instance, handle, out_min, out_max)
}
