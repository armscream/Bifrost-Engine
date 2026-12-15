
package Core

import "core:log"
import "core:math"
import "core:strings"

import mth "BF_Math"
import hm "core:container/handle_map"

Socket_Attachment :: struct {
	entity: Entity_Handle,
	target: Entity_Handle,
	socket: string,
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

engine_socket_is_attached :: proc(entity: Entity_Handle) -> bool {
	if !GLOBAL_SOCKETS_INITIALIZED do return false
	for attachment in GLOBAL_SOCKETS {
		if attachment.entity == entity do return true
	}
	return false
}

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

@(private)
socket_warn_registration_failed :: proc() {
	log.warn("[Sockets] failed to register Engine.Sockets system")
}

engine_socket_subsystem_init :: proc() -> bool {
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

engine_socket_subsystem_destroy :: proc() {
	if !GLOBAL_SOCKETS_INITIALIZED do return
	for &attachment in GLOBAL_SOCKETS do delete(attachment.socket, context.allocator)
	delete(GLOBAL_SOCKETS)
	GLOBAL_SOCKETS = nil
	GLOBAL_SOCKETS_INITIALIZED = false
}

Camera_Socket_Handle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_CAMERA_SOCKET_HANDLE :: Camera_Socket_Handle{}

Camera_Socket_Config :: struct {
	camera:                  Camera_Handle,
	target:                  Entity_Handle,
	socket:                  string,
	local_offset:            [3]f32,
	local_rotation:          quaternion128,
	inherit_socket_rotation: bool,
	use_view_angles:         bool,
}

@(private)
Camera_Socket_State :: struct {
	handle:                  Camera_Socket_Handle,
	camera:                  Camera_Handle,
	target:                  Entity_Handle,
	socket:                  string,
	local_offset:            [3]f32,
	local_rotation:          quaternion128,
	inherit_socket_rotation: bool,
	use_view_angles:         bool,
}

@(private)
GLOBAL_CAMERA_SOCKETS: hm.Dynamic_Handle_Map(Camera_Socket_State, Camera_Socket_Handle)
@(private)
GLOBAL_CAMERA_SOCKETS_INITIALIZED := false

@(private)
camera_socket_registry_ensure :: proc() -> bool {
	if GLOBAL_CAMERA_SOCKETS_INITIALIZED do return true
	hm.dynamic_init(&GLOBAL_CAMERA_SOCKETS, context.allocator)
	GLOBAL_CAMERA_SOCKETS_INITIALIZED = true
	return true
}

camera_socket_registry_destroy :: proc() {
	if !GLOBAL_CAMERA_SOCKETS_INITIALIZED do return
	it := hm.dynamic_iterator_make(&GLOBAL_CAMERA_SOCKETS)
	for _, handle in hm.iterate(&it) {
		if state, ok := hm.get(&GLOBAL_CAMERA_SOCKETS, handle); ok {
			if len(state.socket) > 0 do delete(state.socket, context.allocator)
		}
	}
	hm.dynamic_destroy(&GLOBAL_CAMERA_SOCKETS)
	GLOBAL_CAMERA_SOCKETS_INITIALIZED = false
}

@(private)
camera_socket_normalize_rotation :: proc(q: quaternion128) -> quaternion128 {
	if q.w == 0 && q.x == 0 && q.y == 0 && q.z == 0 {
		return quaternion(w = 1, x = 0, y = 0, z = 0)
	}
	return q
}

@(private)
camera_quat_rotation_matrix :: proc(q: quaternion128) -> mth.Mat4 {
	return mth.mat4_from_trs({}, q, {1, 1, 1})
}

@(private)
camera_quat_forward :: proc(q: quaternion128) -> mth.Vec3 {
	m := camera_quat_rotation_matrix(q)
	return mth.vec3_norm({-m[8], -m[9], -m[10]})
}

camera_resolve_target_world :: proc(
	target: Entity_Handle,
	socket: string,
	out_world: ^[16]f32,
) -> bool {
	if out_world == nil || target == ENTITY_HANDLE_INVALID do return false
	if len(socket) > 0 && engine_socket_world_transform(target, socket, out_world) {
		return true
	}
	tr: Map_DB_Transform
	if engine_ecs_get_transform(target, &tr) {
		scale := tr.scale
		if scale == {} do scale = {1, 1, 1}
		rot := camera_socket_normalize_rotation(tr.rotation)
		out_world^ = mth.mat4_from_trs(tr.position, rot, scale)
		return true
	}
	return false
}

engine_camera_attach_socket :: proc(
	camera: Camera_Handle,
	config: Camera_Socket_Config,
) -> Camera_Socket_Handle {
	if !engine_camera_is_valid(camera) do return INVALID_CAMERA_SOCKET_HANDLE
	if config.target == ENTITY_HANDLE_INVALID do return INVALID_CAMERA_SOCKET_HANDLE
	if !camera_socket_registry_ensure() do return INVALID_CAMERA_SOCKET_HANDLE

	if cam_state, ok := camera_state(camera); ok {
		cam_state.config.auto_step = false
	}
	state := Camera_Socket_State {
		camera                  = camera,
		target                  = config.target,
		socket                  = len(config.socket) > 0 ? strings.clone(config.socket, context.allocator) : "",
		local_offset            = config.local_offset,
		local_rotation          = camera_socket_normalize_rotation(config.local_rotation),
		inherit_socket_rotation = config.inherit_socket_rotation,
		use_view_angles         = config.use_view_angles,
	}
	handle, err := hm.add(&GLOBAL_CAMERA_SOCKETS, state)
	if err != nil {
		if len(state.socket) > 0 do delete(state.socket, context.allocator)
		return INVALID_CAMERA_SOCKET_HANDLE
	}
	return handle
}

engine_camera_socket_is_valid :: proc(handle: Camera_Socket_Handle) -> bool {
	if !GLOBAL_CAMERA_SOCKETS_INITIALIZED || handle == INVALID_CAMERA_SOCKET_HANDLE do return false
	_, ok := hm.get(&GLOBAL_CAMERA_SOCKETS, handle)
	return ok
}

engine_camera_socket_destroy :: proc(handle: Camera_Socket_Handle) -> bool {
	if !GLOBAL_CAMERA_SOCKETS_INITIALIZED || handle == INVALID_CAMERA_SOCKET_HANDLE do return false
	state, ok := hm.get(&GLOBAL_CAMERA_SOCKETS, handle)
	if !ok do return false
	if len(state.socket) > 0 do delete(state.socket, context.allocator)
	_, _ = hm.remove(&GLOBAL_CAMERA_SOCKETS, handle)
	return true
}

@(private)
camera_socket_update :: proc(state: ^Camera_Socket_State) {
	if state == nil do return
	cam_state, ok := camera_state(state.camera)
	if !ok || !cam_state.active do return

	world: [16]f32
	if !camera_resolve_target_world(state.target, state.socket, &world) do return
	position := mth.mat4_transform_point(world, state.local_offset)

	forward: mth.Vec3
	if state.use_view_angles {
		cp := f32(math.cos(f64(cam_state.pitch)))
		forward = mth.vec3_norm({
			f32(math.sin(f64(cam_state.yaw))) * cp,
			f32(math.sin(f64(cam_state.pitch))),
			-f32(math.cos(f64(cam_state.yaw))) * cp,
		})
	} else {
		_, socket_rot, _ := mth.mat4_decompose_trs(world)
		rot := socket_rot if state.inherit_socket_rotation else quaternion(w = 1, x = 0, y = 0, z = 0)
		rot = mth.quat_mul(rot, state.local_rotation)
		forward = camera_quat_forward(rot)
	}

	cam_state.desc.position = position
	cam_state.desc.target = position + forward
	cam_state.auto_frame_done = true
	if !state.use_view_angles do camera_sync_angles(cam_state)
	camera_apply(cam_state)
}

camera_sockets_step :: proc(_: f32) {
	if !GLOBAL_CAMERA_SOCKETS_INITIALIZED do return
	it := hm.dynamic_iterator_make(&GLOBAL_CAMERA_SOCKETS)
	for _, handle in hm.iterate(&it) {
		if state, ok := hm.get(&GLOBAL_CAMERA_SOCKETS, handle); ok {
			camera_socket_update(state)
		}
	}
}
