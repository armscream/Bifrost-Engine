// Engine/src/Core/socket.odin
//
// Socket attachment.
//
// A socket is a named transform on a mesh: a joint for a skinned model, or a
// named node for a static model. Attaching an entity to a socket constrains it
// to that transform each frame (the inverse of an unconstrained camera);
// detaching releases it. The actual pose lookup lives in the renderer, which
// owns the skeleton palette and the static node transforms.
//
// The engine keeps the durable attachment list and drives it from the
// .Update pass, calling the renderer for each socket's world matrix. The
// renderer applies the matrix as a per-frame transform override, so a skinned
// socket follows the animated pose without a CPU-side skeleton evaluation.

package Core

import "core:log"
import "core:strings"

// Socket_Attachment is one live attachment. `socket` is owned by the registry.
Socket_Attachment :: struct {
	entity: Entity_Handle,
	target: Entity_Handle,
	socket: string,
	// preserve_scale keeps the attached entity's own scale and takes only the
	// socket's position and rotation. clear it to inherit the target's scale
	// (for example a centimetre-authored mesh).
	preserve_scale: bool,
}

@(private)
GLOBAL_SOCKETS: [dynamic]Socket_Attachment
@(private)
GLOBAL_SOCKETS_INITIALIZED := false

@(private)
socket_registry_init :: proc() {
	if GLOBAL_SOCKETS_INITIALIZED do return
	GLOBAL_SOCKETS = make([dynamic]Socket_Attachment, 0, 16, context.allocator)
	GLOBAL_SOCKETS_INITIALIZED = true
}

// engine_entity_attach_to_socket constrains `entity` to the named socket on
// `target`'s mesh. Re-attaching an entity replaces its previous socket. The
// socket is resolved each frame, so attaching before the model is resident is
// fine; it starts following as soon as the renderer can resolve the name.
// preserve_scale uses only the socket's position and rotation, keeping the
// entity's own scale; pass false to inherit the target mesh's scale.
engine_entity_attach_to_socket :: proc(
	entity, target: Entity_Handle,
	socket: string,
	preserve_scale := true,
) -> bool {
	if entity == ENTITY_HANDLE_INVALID do return false
	if target == ENTITY_HANDLE_INVALID do return false
	if len(socket) == 0 do return false
	socket_registry_init()

	for &attachment in GLOBAL_SOCKETS {
		if attachment.entity != entity do continue
		delete(attachment.socket, context.allocator)
		attachment.target = target
		attachment.socket = strings.clone(socket, context.allocator)
		attachment.preserve_scale = preserve_scale
		return true
	}

	append(&GLOBAL_SOCKETS, Socket_Attachment{
		entity = entity,
		target = target,
		socket = strings.clone(socket, context.allocator),
		preserve_scale = preserve_scale,
	})
	return true
}

// engine_entity_detach_from_socket frees `entity` from its socket, if any.
engine_entity_detach_from_socket :: proc(entity: Entity_Handle) -> bool {
	if !GLOBAL_SOCKETS_INITIALIZED do return false
	for &attachment, i in GLOBAL_SOCKETS {
		if attachment.entity != entity do continue
		delete(attachment.socket, context.allocator)
		ordered_remove(&GLOBAL_SOCKETS, i)
		return true
	}
	return false
}

// engine_socket_is_attached reports whether an entity has a socket attachment.
engine_socket_is_attached :: proc(entity: Entity_Handle) -> bool {
	if !GLOBAL_SOCKETS_INITIALIZED do return false
	for attachment in GLOBAL_SOCKETS {
		if attachment.entity == entity do return true
	}
	return false
}

// engine_socket_world_transform resolves a socket name on `target` to a world
// matrix. Returns false when the renderer cannot resolve it yet (model not
// resident, wrong name, or renderer without socket support).
engine_socket_world_transform :: proc(
	target: Entity_Handle,
	socket: string,
	out: ^[16]f32,
) -> bool {
	if out == nil || len(socket) == 0 do return false
	svc := renderer_service()
	if svc == nil || svc.socket_world_transform == nil do return false
	return svc.socket_world_transform(target, socket, out)
}

// socket_system_step drives every attachment. It runs at .PostUpdate, after
// ECS.TransformPropagation, so its world override survives parenting and is the
// value the render extraction reads. The pose is the renderer's most recent
// evaluation (one frame of latency for a skinned socket, which is standard).
@(private)
socket_system_step :: proc(raw_ctx: rawptr) {
	_ = raw_ctx
	if !GLOBAL_SOCKETS_INITIALIZED do return
	svc := renderer_service()
	if svc == nil do return
	if svc.socket_world_transform == nil || svc.set_entity_world_transform == nil do return

	for attachment in GLOBAL_SOCKETS {
		world: [16]f32
		if !svc.socket_world_transform(attachment.target, attachment.socket, &world) do continue
		_ = svc.set_entity_world_transform(attachment.entity, &world, attachment.preserve_scale)
	}
}

// Kept as a separate proc so `core:log` stays used in headless builds too.
@(private)
socket_warn_registration_failed :: proc() {
	log.warn("[Sockets] failed to register Engine.Sockets system")
}

// socket_subsystem_init creates the attachment registry and registers the
// engine socket system (game builds only; the editor drives its own scene).
@(private)
socket_subsystem_init :: proc() -> bool {
	socket_registry_init()
	when !RUN_HEADLESS {
		if !RUN_EDITOR {
			if !engine_register_system(
				"Engine.Sockets",
				socket_system_step,
				System_Info{stage = .PostUpdate, domain = .Game},
			) {
				socket_warn_registration_failed()
			}
		}
	}
	return true
}

@(private)
socket_subsystem_destroy :: proc() {
	if !GLOBAL_SOCKETS_INITIALIZED do return
	for &attachment in GLOBAL_SOCKETS do delete(attachment.socket, context.allocator)
	delete(GLOBAL_SOCKETS)
	GLOBAL_SOCKETS = nil
	GLOBAL_SOCKETS_INITIALIZED = false
}
