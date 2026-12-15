package Core

import "core:math"
import "core:strings"

import mth "BF_Math"
import hm "core:container/handle_map"

Camera_Boom_Handle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_CAMERA_BOOM_HANDLE :: Camera_Boom_Handle{}

Camera_Boom_Config :: struct {
	camera:                Camera_Handle,
	target:                Entity_Handle,
	socket:                string,
	socket_offset:         [3]f32,
	yaw:                   f32,
	pitch:                 f32,
	arm_length:            f32,
	min_arm_length:        f32,
	max_arm_length:        f32,
	zoom_step:             f32,
	spring_enabled:        bool,
	spring_stiffness:      f32,
	spring_damping:        f32,
	follow_socket_rotation: bool,
	orbit_sensitivity:     f32,
}

@(private)
Camera_Boom_State :: struct {
	handle:              Camera_Boom_Handle,
	config:              Camera_Boom_Config,
	socket:              string,
	snapped:             bool,
	current_anchor:      mth.Vec3,
	current_arm_length:  f32,
	anchor_velocity:     mth.Vec3,
	arm_velocity:        f32,
}

@(private)
GLOBAL_CAMERA_BOOMS: hm.Dynamic_Handle_Map(Camera_Boom_State, Camera_Boom_Handle)
@(private)
GLOBAL_CAMERA_BOOMS_INITIALIZED := false

@(private)
camera_boom_registry_ensure :: proc() -> bool {
	if GLOBAL_CAMERA_BOOMS_INITIALIZED do return true
	hm.dynamic_init(&GLOBAL_CAMERA_BOOMS, context.allocator)
	GLOBAL_CAMERA_BOOMS_INITIALIZED = true
	return true
}

camera_boom_registry_destroy :: proc() {
	if !GLOBAL_CAMERA_BOOMS_INITIALIZED do return
	it := hm.dynamic_iterator_make(&GLOBAL_CAMERA_BOOMS)
	for _, handle in hm.iterate(&it) {
		if state, ok := hm.get(&GLOBAL_CAMERA_BOOMS, handle); ok {
			if len(state.socket) > 0 do delete(state.socket, context.allocator)
		}
	}
	hm.dynamic_destroy(&GLOBAL_CAMERA_BOOMS)
	GLOBAL_CAMERA_BOOMS_INITIALIZED = false
}

@(private)
camera_boom_state :: proc(handle: Camera_Boom_Handle) -> (^Camera_Boom_State, bool) {
	if !GLOBAL_CAMERA_BOOMS_INITIALIZED || handle == INVALID_CAMERA_BOOM_HANDLE do return nil, false
	return hm.get(&GLOBAL_CAMERA_BOOMS, handle)
}

@(private)
camera_boom_clamp_pitch :: proc(pitch: f32) -> f32 {
	return max(-CAMERA_PITCH_LIMIT, min(CAMERA_PITCH_LIMIT, pitch))
}

@(private)
camera_boom_config_normalized :: proc(cfg: Camera_Boom_Config) -> Camera_Boom_Config {
	out := cfg
	out.pitch = camera_boom_clamp_pitch(out.pitch)
	if out.min_arm_length < 0 do out.min_arm_length = 0
	if out.max_arm_length < out.min_arm_length do out.max_arm_length = out.min_arm_length
	if out.arm_length <= 0 do out.arm_length = 4.0
	if out.max_arm_length <= 0 do out.max_arm_length = max(out.arm_length, out.min_arm_length)
	out.min_arm_length = min(out.min_arm_length, out.max_arm_length)
	out.arm_length = max(out.min_arm_length, min(out.max_arm_length, out.arm_length))
	if out.zoom_step <= 0 do out.zoom_step = 0.5
	if out.spring_stiffness <= 0 do out.spring_stiffness = 12.0
	if out.spring_damping < 0 do out.spring_damping = 0.8
	if out.orbit_sensitivity <= 0 do out.orbit_sensitivity = 0.003
	return out
}

@(private)
camera_boom_rotate_vec3 :: proc(q: quaternion128, v: mth.Vec3) -> mth.Vec3 {
	m := mth.mat4_from_trs({}, q, {1, 1, 1})
	return {
		m[0] * v[0] + m[4] * v[1] + m[8] * v[2],
		m[1] * v[0] + m[5] * v[1] + m[9] * v[2],
		m[2] * v[0] + m[6] * v[1] + m[10] * v[2],
	}
}

@(private)
camera_boom_forward :: proc(yaw, pitch: f32) -> mth.Vec3 {
	cp := f32(math.cos(f64(pitch)))
	return mth.vec3_norm({
		f32(math.sin(f64(yaw))) * cp,
		-f32(math.sin(f64(pitch))),
		-f32(math.cos(f64(yaw))) * cp,
	})
}

@(private)
camera_boom_compute_target :: proc(
	state: ^Camera_Boom_State,
	out_anchor: ^mth.Vec3,
	out_arm: ^f32,
	out_forward: ^mth.Vec3,
) -> bool {
	if state == nil do return false
	world: [16]f32
	if !camera_resolve_target_world(state.config.target, state.socket, &world) do return false
	anchor := mth.mat4_transform_point(world, state.config.socket_offset)
	forward := camera_boom_forward(state.config.yaw, state.config.pitch)
	if state.config.follow_socket_rotation {
		_, socket_rot, _ := mth.mat4_decompose_trs(world)
		forward = mth.vec3_norm(camera_boom_rotate_vec3(socket_rot, forward))
	}
	if out_anchor != nil do out_anchor^ = anchor
	if out_arm != nil do out_arm^ = state.config.arm_length
	if out_forward != nil do out_forward^ = forward
	return true
}

@(private)
camera_boom_apply_pose :: proc(
	state: ^Camera_Boom_State,
	anchor: mth.Vec3,
	arm_length: f32,
	forward: mth.Vec3,
) {
	if state == nil do return
	cam_state, ok := camera_state(state.config.camera)
	if !ok || !cam_state.active do return
	position := anchor - forward * arm_length
	cam_state.desc.position = position
	cam_state.desc.target = anchor
	cam_state.auto_frame_done = true
	camera_sync_angles(cam_state)
	camera_apply(cam_state)
}

engine_camera_boom_create :: proc(
	camera: Camera_Handle,
	config: Camera_Boom_Config,
) -> Camera_Boom_Handle {
	if !engine_camera_is_valid(camera) do return INVALID_CAMERA_BOOM_HANDLE
	if !camera_boom_registry_ensure() do return INVALID_CAMERA_BOOM_HANDLE
	cfg := camera_boom_config_normalized(config)
	cfg.camera = camera
	if cam_state, ok := camera_state(camera); ok do cam_state.config.auto_step = false
	state := Camera_Boom_State {
		config = cfg,
		socket = len(cfg.socket) > 0 ? strings.clone(cfg.socket, context.allocator) : "",
	}
	handle, err := hm.add(&GLOBAL_CAMERA_BOOMS, state)
	if err != nil {
		if len(state.socket) > 0 do delete(state.socket, context.allocator)
		return INVALID_CAMERA_BOOM_HANDLE
	}
	return handle
}

engine_camera_boom_is_valid :: proc(handle: Camera_Boom_Handle) -> bool {
	_, ok := camera_boom_state(handle)
	return ok
}

engine_camera_boom_destroy :: proc(handle: Camera_Boom_Handle) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	if len(state.socket) > 0 do delete(state.socket, context.allocator)
	_, _ = hm.remove(&GLOBAL_CAMERA_BOOMS, handle)
	return true
}

engine_camera_boom_attach :: proc(
	handle: Camera_Boom_Handle,
	target: Entity_Handle,
	socket: string = "",
	socket_offset: [3]f32 = {},
) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok || target == ENTITY_HANDLE_INVALID do return false
	if len(state.socket) > 0 {
		delete(state.socket, context.allocator)
		state.socket = ""
	}
	if len(socket) > 0 do state.socket = strings.clone(socket, context.allocator)
	state.config.target = target
	state.config.socket = state.socket
	state.config.socket_offset = socket_offset
	state.snapped = false
	return true
}

engine_camera_boom_detach :: proc(handle: Camera_Boom_Handle) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	state.config.target = ENTITY_HANDLE_INVALID
	state.snapped = false
	return true
}

engine_camera_boom_set_yaw_pitch :: proc(handle: Camera_Boom_Handle, yaw, pitch: f32) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	state.config.yaw = yaw
	state.config.pitch = camera_boom_clamp_pitch(pitch)
	return true
}

engine_camera_boom_get_yaw_pitch :: proc(handle: Camera_Boom_Handle) -> (yaw, pitch: f32, ok: bool) {
	state, valid := camera_boom_state(handle)
	if !valid do return 0, 0, false
	return state.config.yaw, state.config.pitch, true
}

engine_camera_boom_orbit :: proc(handle: Camera_Boom_Handle, dx, dy: f32) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	state.config.yaw += dx * state.config.orbit_sensitivity
	state.config.pitch = camera_boom_clamp_pitch(
		state.config.pitch + dy * state.config.orbit_sensitivity,
	)
	return true
}

engine_camera_boom_set_arm_length :: proc(handle: Camera_Boom_Handle, length: f32) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	clamped := max(state.config.min_arm_length, min(state.config.max_arm_length, length))
	state.config.arm_length = clamped
	if !state.config.spring_enabled {
		state.current_arm_length = clamped
		state.arm_velocity = 0
	}
	return true
}

engine_camera_boom_get_arm_length :: proc(handle: Camera_Boom_Handle) -> f32 {
	state, ok := camera_boom_state(handle)
	if !ok do return 0
	return state.config.arm_length
}

engine_camera_boom_zoom :: proc(handle: Camera_Boom_Handle, delta: f32) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	return engine_camera_boom_set_arm_length(handle, state.config.arm_length + delta)
}

engine_camera_boom_set_zoom_limits :: proc(handle: Camera_Boom_Handle, min_length, max_length: f32) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	lo := max(min_length, f32(0))
	hi := max(max_length, lo)
	state.config.min_arm_length = lo
	state.config.max_arm_length = hi
	state.config.arm_length = max(lo, min(hi, state.config.arm_length))
	if !state.config.spring_enabled {
		state.current_arm_length = state.config.arm_length
	}
	return true
}

engine_camera_boom_set_spring :: proc(
	handle: Camera_Boom_Handle,
	enabled: bool,
	stiffness: f32 = 0,
	damping: f32 = 0,
) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	state.config.spring_enabled = enabled
	if stiffness > 0 do state.config.spring_stiffness = stiffness
	if damping > 0 do state.config.spring_damping = damping
	if !enabled do state.snapped = false
	return true
}

engine_camera_boom_snap :: proc(handle: Camera_Boom_Handle) -> bool {
	state, ok := camera_boom_state(handle)
	if !ok do return false
	anchor: mth.Vec3
	arm: f32
	forward: mth.Vec3
	if !camera_boom_compute_target(state, &anchor, &arm, &forward) do return false
	state.current_anchor = anchor
	state.current_arm_length = arm
	state.anchor_velocity = {}
	state.arm_velocity = 0
	state.snapped = true
	camera_boom_apply_pose(state, anchor, arm, forward)
	return true
}

engine_camera_boom_step :: proc(handle: Camera_Boom_Handle, dt: f32) {
	state, ok := camera_boom_state(handle)
	if !ok do return
	anchor_target: mth.Vec3
	arm_target: f32
	forward: mth.Vec3
	if !camera_boom_compute_target(state, &anchor_target, &arm_target, &forward) do return

	if !state.snapped || !state.config.spring_enabled {
		state.current_anchor = anchor_target
		state.current_arm_length = arm_target
		state.anchor_velocity = {}
		state.arm_velocity = 0
		state.snapped = true
	} else {
		step := max(min(dt, f32(0.1)), f32(0))
		if step > 0 {
			stiffness := state.config.spring_stiffness
			damping := 2.0 * state.config.spring_damping * f32(math.sqrt(f64(stiffness)))
			for i in 0 ..< 3 {
				acc := (anchor_target[i] - state.current_anchor[i]) * stiffness -
					state.anchor_velocity[i] * damping
				state.anchor_velocity[i] += acc * step
				state.current_anchor[i] += state.anchor_velocity[i] * step
			}
			arm_acc := (arm_target - state.current_arm_length) * stiffness -
				state.arm_velocity * damping
			state.arm_velocity += arm_acc * step
			state.current_arm_length += state.arm_velocity * step
		}
	}
	camera_boom_apply_pose(state, state.current_anchor, state.current_arm_length, forward)
}

camera_booms_step :: proc(dt: f32) {
	if !GLOBAL_CAMERA_BOOMS_INITIALIZED do return
	it := hm.dynamic_iterator_make(&GLOBAL_CAMERA_BOOMS)
	for _, handle in hm.iterate(&it) {
		engine_camera_boom_step(handle, dt)
	}
}
