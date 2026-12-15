// Engine/src/Core/camera.odin
//
// Engine-provided cameras.
//
// A camera is just a transform plus a projection: it is not parented to a
// socket and has no constraint, so nothing stops it from moving anywhere in the
// world. The engine owns the object, the input binding and the per-frame motion;
// a game only creates a camera, maps keys to it and (optionally) frames the
// scene. This keeps camera boilerplate out of every project.
//
// Auto-step: unit unless a camera sets `auto_step = false`, `Engine.Camera`
// steps every live camera once per frame at .Update (after BF_Input.Update has
// resolved this frame's actions and mouse delta). A game that wants to drive a
// camera itself can call engine_camera_step and turn auto-step off.
package Core

import "core:log"
import "core:math"

import mth "BF_Math"
import hm "core:container/handle_map"

// ============================================================================
// TYPES
// ============================================================================

// Camera_Handle identifies an engine camera. 0/0 is the invalid sentinel.
Camera_Handle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_CAMERA_HANDLE :: Camera_Handle{}

// CAMERA_PITCH_LIMIT keeps the look axis just shy of straight up/down so the
// forward vector never becomes parallel to `up`.
CAMERA_PITCH_LIMIT :: f32(89.0 * math.PI / 180.0)

// Camera_Input_Map maps the camera's navigation actions to key scancodes. The
// action names are fixed ("Camera.Forward", ...) so the whole engine agrees on
// them; the keys are per camera and can be rebound through the input service.
Camera_Input_Map :: struct {
	forward:  u32,
	back:     u32,
	left:     u32,
	right:    u32,
	up:       u32,
	down:     u32,
	down_alt: u32,
}

CAMERA_DEFAULT_INPUT_MAP :: Camera_Input_Map {
	forward  = u32(Input_Key.W),
	back     = u32(Input_Key.S),
	left     = u32(Input_Key.A),
	right    = u32(Input_Key.D),
	up       = u32(Input_Key.Space),
	down     = u32(Input_Key.L),
	down_alt = u32(Input_Key.LeftShift),
}

// Camera_Config authorises a camera. Build one with
// engine_camera_default_config() and override what the game cares about; numeric
// fields left at <= 0 fall back to the defaults in engine_camera_open.
Camera_Config :: struct {
	position:      [3]f32,
	target:        [3]f32,
	up:            [3]f32,
	fov_y:         f32,
	near_plane:    f32,
	far_plane:     f32,
	// speed is metres per second; sensitivity is radians per pixel of look.
	speed:         f32,
	sensitivity:   f32,
	// look_button is the 0-based mouse button that grabs look when held.
	look_button:   u32,
	capture_mouse: bool,
	vertical:      bool,
	// auto_step lets the engine's .Update pass move the camera. Set false to
	// drive it explicitly with engine_camera_step.
	auto_step:     bool,
	// auto_frame frames the scene once bounds become valid and the player has
	// not moved the camera. Off by default: a camera should not hijack the view.
	auto_frame:    bool,
	make_active:   bool,
	make_main:     bool,
}

// Camera_State is the engine's per-camera bookkeeping. Its contents are an
// implementation detail; game code reaches a camera through its handle.
@(private)
Camera_State :: struct {
	// handle is the map-owned identity. core:handle_map now requires the stored
	// item to carry its own handle (it writes it on add/reuse).
	handle:         Camera_Handle,
	entity:         Entity_Handle,
	desc:           Camera_Desc,
	config:         Camera_Config,
	yaw:            f32,
	pitch:          f32,
	looking:        bool,
	look_held:      bool,
	skip_delta:     bool,
	auto_frame_done: bool,
	active:         bool,
}

@(private)
GLOBAL_CAMERAS: hm.Dynamic_Handle_Map(Camera_State, Camera_Handle)

@(private)
GLOBAL_CAMERAS_INITIALIZED := false

// ============================================================================
// CONFIG
// ============================================================================

// engine_camera_default_config returns the standard camera setup: 60 degree
// vertical FOV, 12 m/s move speed, RMB look with pointer capture, WASD plus
// Space/L/Shift vertical, and engine auto-step.
engine_camera_default_config :: proc() -> Camera_Config {
	return Camera_Config {
		position      = {0, 0, 0},
		target        = {0, 0, -1},
		up            = {0, 1, 0},
		fov_y         = f32(60.0 * math.PI / 180.0),
		near_plane    = 0.1,
		far_plane     = 5000.0,
		speed         = 12.0,
		sensitivity   = 0.003,
		look_button   = 2, // RMB
		capture_mouse = true,
		vertical      = true,
		auto_step     = true,
		auto_frame    = false,
		make_active   = true,
		make_main     = true,
	}
}

@(private)
camera_config_normalized :: proc(config: Camera_Config) -> Camera_Config {
	cfg := config
	def := engine_camera_default_config()
	if cfg.up[0] == 0 && cfg.up[1] == 0 && cfg.up[2] == 0 do cfg.up = def.up
	if cfg.fov_y <= 0 do cfg.fov_y = def.fov_y
	if cfg.near_plane <= 0 do cfg.near_plane = def.near_plane
	if cfg.far_plane <= 0 do cfg.far_plane = def.far_plane
	if cfg.speed <= 0 do cfg.speed = def.speed
	if cfg.sensitivity <= 0 do cfg.sensitivity = def.sensitivity
	if cfg.position == cfg.target do cfg.target = cfg.position + [3]f32{0, 0, -1}
	return cfg
}

// ============================================================================
// LIFECYCLE
// ============================================================================

@(private)
camera_registry_ensure :: proc() -> bool {
	if GLOBAL_CAMERAS_INITIALIZED do return true
	hm.dynamic_init(&GLOBAL_CAMERAS, context.allocator)
	GLOBAL_CAMERAS_INITIALIZED = true
	return true
}

@(private)
camera_state :: proc(handle: Camera_Handle) -> (^Camera_State, bool) {
	if !GLOBAL_CAMERAS_INITIALIZED do return nil, false
	if handle == INVALID_CAMERA_HANDLE do return nil, false
	return hm.get(&GLOBAL_CAMERAS, handle)
}

// engine_camera_open creates a camera and its renderer entity. Pass
// engine_camera_default_config() (adjusted as needed) for the usual setup.
engine_camera_open :: proc(config: Camera_Config) -> Camera_Handle {
	if !camera_registry_ensure() do return INVALID_CAMERA_HANDLE

	cfg := camera_config_normalized(config)
	desc := Camera_Desc {
		position    = cfg.position,
		target      = cfg.target,
		up          = cfg.up,
		fov_y       = cfg.fov_y,
		near_plane  = cfg.near_plane,
		far_plane   = cfg.far_plane,
		exposure    = 1.0,
		make_active = cfg.make_active,
		make_main   = cfg.make_main,
	}
	entity := engine_camera_create(&desc)
	if entity == ENTITY_HANDLE_INVALID do return INVALID_CAMERA_HANDLE

	state := Camera_State {
		entity  = entity,
		desc    = desc,
		config  = cfg,
		active  = true,
	}
	camera_sync_angles(&state)

	handle, alloc_err := hm.add(&GLOBAL_CAMERAS, state)
	if alloc_err != nil {
		_ = engine_camera_destroy(entity)
		log.errorf("[Camera] failed to register camera: %v", alloc_err)
		return INVALID_CAMERA_HANDLE
	}
	return handle
}

// engine_camera_close destroys a camera and its renderer entity.
engine_camera_close :: proc(handle: Camera_Handle) -> bool {
	state, ok := camera_state(handle)
	if !ok do return false
	if state.active do _ = engine_camera_destroy(state.entity)
	_, _ = hm.remove(&GLOBAL_CAMERAS, handle)
	return true
}

// engine_camera_is_valid reports whether a handle refers to a live camera.
engine_camera_is_valid :: proc(handle: Camera_Handle) -> bool {
	_, ok := camera_state(handle)
	return ok
}

// engine_camera_entity returns the underlying renderer entity.
engine_camera_entity :: proc(handle: Camera_Handle) -> Entity_Handle {
	state, ok := camera_state(handle)
	if !ok do return ENTITY_HANDLE_INVALID
	return state.entity
}

// ============================================================================
// INPUT
// ============================================================================

// engine_camera_bind_input maps keys to the camera's navigation actions. The
// bindings are created (or repointed, if they already exist) on the input
// service. Vertical keys are skipped when the camera is configured without
// vertical motion.
engine_camera_bind_input :: proc(
	handle: Camera_Handle,
	keys: Camera_Input_Map = CAMERA_DEFAULT_INPUT_MAP,
) -> bool {
	state, ok := camera_state(handle)
	if !ok do return false

	ctx := engine_input_context_ensure("Engine.Camera", 0, 0)
	if ctx == INPUT_CONTEXT_HANDLE_INVALID do return false

	bound := true
	bound = engine_input_action_rebind(ctx, "Camera.Forward", keys.forward) && bound
	bound = engine_input_action_rebind(ctx, "Camera.Back", keys.back) && bound
	bound = engine_input_action_rebind(ctx, "Camera.Left", keys.left) && bound
	bound = engine_input_action_rebind(ctx, "Camera.Right", keys.right) && bound
	if state.config.vertical {
		bound = engine_input_action_rebind(ctx, "Camera.Up", keys.up) && bound
		bound = engine_input_action_rebind(ctx, "Camera.Down", keys.down) && bound
		bound = engine_input_action_rebind(ctx, "Camera.DownAlt", keys.down_alt) && bound
	}
	return bound
}

// ============================================================================
// POSE / FRAMING
// ============================================================================

// engine_camera_set_pose places the camera and points it at `target`.
engine_camera_set_pose :: proc(
	handle: Camera_Handle,
	position, target: [3]f32,
) -> bool {
	state, ok := camera_state(handle)
	if !ok || !state.active do return false
	target_pt := target
	if position == target_pt do target_pt = position + [3]f32{0, 0, -1}
	state.desc.position = position
	state.desc.target = target_pt
	camera_sync_angles(state)
	camera_apply(state)
	state.auto_frame_done = true
	return true
}

// engine_camera_frame_bounds fits the camera to an axis-aligned box.
engine_camera_frame_bounds :: proc(
	handle: Camera_Handle,
	min, max: [3]f32,
) -> bool {
	state, ok := camera_state(handle)
	if !ok || !state.active do return false
	return camera_frame_bounds_state(state, min, max)
}

// engine_camera_frame_scene fits the camera to the current scene bounds.
engine_camera_frame_scene :: proc(handle: Camera_Handle) -> bool {
	state, ok := camera_state(handle)
	if !ok || !state.active do return false
	lo, hi: [3]f32
	if !engine_scene_bounds(&lo, &hi) do return false
	if mth.vec3_len(mth.vec3_sub(hi, lo)) < 1e-4 do return false
	return camera_frame_bounds_state(state, lo, hi)
}

@(private)
camera_frame_bounds_state :: proc(state: ^Camera_State, lo, hi: [3]f32) -> bool {
	center, radius := mth.aabb_center_radius(lo, hi)
	if radius <= 0 do return false
	fov_y := state.desc.fov_y
	if fov_y <= 0 do fov_y = f32(60.0 * math.PI / 180.0)

	// Fit the bounding sphere at the vertical FOV, sitting on +Z with a slight
	// lift so the silhouette reads head-on.
	dist := radius / f32(math.tan(f64(fov_y) * 0.5)) * 1.2
	state.desc.position = center + mth.vec3_norm([3]f32{0, 0.22, 1}) * dist
	state.desc.target = center
	camera_sync_angles(state)
	camera_apply(state)
	state.auto_frame_done = true
	return true
}

// ============================================================================
// STEP
// ============================================================================

// engine_camera_step reads this frame's input and moves the camera. It is only
// needed when the camera is configured with auto_step = false.
engine_camera_step :: proc(handle: Camera_Handle, dt: f32) {
	state, ok := camera_state(handle)
	if !ok || !state.active do return
	camera_step_state(state, dt)
}

@(private)
camera_step_state :: proc(state: ^Camera_State, dt: f32) {
	if state == nil || !state.active do return
	camera_look_state(state)
	// A focused text field owns the keyboard; movement yields to it. Look is
	// held on the mouse button, so it is unaffected.
	if !engine_ui_wants_keyboard() do camera_move_state(state, dt)
	camera_auto_frame_state(state)
}

@(private)
camera_look_state :: proc(state: ^Camera_State) {
	cfg := &state.config
	down := engine_input_mouse_button_down(cfg.look_button)
	if !down {
		state.look_held = false
		if state.looking {
			state.looking = false
			if cfg.capture_mouse do _ = engine_input_set_mouse_capture(false)
		}
		return
	}
	if !state.look_held {
		state.look_held = true
		state.looking = true
		state.skip_delta = true
		camera_sync_angles(state)
		if cfg.capture_mouse do _ = engine_input_set_mouse_capture(true)
	}
	if !state.looking do return

	dx, dy := engine_input_mouse_delta()
	if state.skip_delta {
		// The first relative event after capture can carry a huge jump.
		dx = 0
		dy = 0
		state.skip_delta = false
	}
	if dx == 0 && dy == 0 do return

	state.yaw += dx * cfg.sensitivity
	state.pitch -= dy * cfg.sensitivity
	state.pitch = max(-CAMERA_PITCH_LIMIT, min(CAMERA_PITCH_LIMIT, state.pitch))

	forward := camera_forward(state)
	dist := mth.vec3_len(mth.vec3_sub(state.desc.position, state.desc.target))
	if dist <= 0.0001 do dist = 1
	state.desc.target = state.desc.position + forward * dist
	camera_apply(state)
	state.auto_frame_done = true
}

@(private)
camera_move_state :: proc(state: ^Camera_State, dt: f32) {
	cfg := &state.config
	forward := camera_forward(state)
	right := mth.vec3_norm(mth.vec3_cross(forward, state.desc.up))
	if mth.vec3_len(right) < 1e-6 do right = [3]f32{1, 0, 0}

	move := [3]f32{}
	if engine_input_bool("Camera.Forward") do move += forward
	if engine_input_bool("Camera.Back") do move -= forward
	if engine_input_bool("Camera.Right") do move += right
	if engine_input_bool("Camera.Left") do move -= right
	if cfg.vertical {
		if engine_input_bool("Camera.Up") do move[1] += 1
		if engine_input_bool("Camera.Down") || engine_input_bool("Camera.DownAlt") do move[1] -= 1
	}
	if mth.vec3_len(move) <= 0.0001 do return

	move = mth.vec3_norm(move)
	step := cfg.speed * min(dt, 0.1)
	state.desc.position += move * step
	state.desc.target += move * step
	camera_apply(state)
	state.auto_frame_done = true
}

@(private)
camera_auto_frame_state :: proc(state: ^Camera_State) {
	if !state.config.auto_frame || state.auto_frame_done do return
	lo, hi: [3]f32
	if !engine_scene_bounds(&lo, &hi) do return
	if mth.vec3_len(mth.vec3_sub(hi, lo)) < 1e-4 do return
	_ = camera_frame_bounds_state(state, lo, hi)
}

@(private)
camera_apply :: proc(state: ^Camera_State) {
	_ = engine_camera_update(state.entity, &state.desc)
}

@(private)
camera_sync_angles :: proc(state: ^Camera_State) {
	forward := mth.vec3_norm(mth.vec3_sub(state.desc.target, state.desc.position))
	if mth.vec3_len(forward) < 1e-6 {
		state.yaw = 0
		state.pitch = 0
		return
	}
	state.pitch = f32(math.asin(f64(max(-1.0, min(1.0, forward[1])))))
	state.yaw = f32(math.atan2(f64(forward[0]), f64(-forward[2])))
}

@(private)
camera_forward :: proc(state: ^Camera_State) -> [3]f32 {
	cp := f32(math.cos(f64(state.pitch)))
	return [3]f32{
		f32(math.sin(f64(state.yaw))) * cp,
		f32(math.sin(f64(state.pitch))),
		-f32(math.cos(f64(state.yaw))) * cp,
	}
}

// ============================================================================
// ENGINE WIRING
// ============================================================================

// camera_system_step drives every auto-step camera. It runs at .Update, after
// BF_Input.Update has resolved this frame's actions.
@(private)
camera_system_step :: proc(raw_ctx: rawptr) {
	dt: f32
	if ctx := cast(^Scheduler_System_Context)raw_ctx; ctx != nil && ctx.frame != nil {
		dt = ctx.frame.dt
	}
	if !GLOBAL_CAMERAS_INITIALIZED do return
	it := hm.dynamic_iterator_make(&GLOBAL_CAMERAS)
	for _, handle in hm.iterate(&it) {
		state, ok := hm.get(&GLOBAL_CAMERAS, handle)
		if !ok || !state.active do continue
		if state.config.auto_step do camera_step_state(state, dt)
	}
}

// camera_subsystem_init creates the registry and registers the engine camera
// system. Game builds only: an editor build drives its own viewport camera and a
// headless build has no renderer.
@(private)
camera_subsystem_init :: proc() -> bool {
	if !camera_registry_ensure() do return false
	when !RUN_HEADLESS {
		if !RUN_EDITOR {
			if !engine_register_system(
				"Engine.Camera",
				camera_system_step,
				System_Info{stage = .Update, domain = .Game},
			) {
				log.warn("[Camera] failed to register Engine.Camera system")
			}
		}
	}
	return true
}

// camera_subsystem_destroy destroys every camera and releases the registry.
@(private)
camera_subsystem_destroy :: proc() {
	if !GLOBAL_CAMERAS_INITIALIZED do return
	it := hm.dynamic_iterator_make(&GLOBAL_CAMERAS)
	for _, handle in hm.iterate(&it) {
		if state, ok := hm.get(&GLOBAL_CAMERAS, handle); ok {
			if state.active do _ = engine_camera_destroy(state.entity)
		}
	}
	hm.dynamic_destroy(&GLOBAL_CAMERAS)
	GLOBAL_CAMERAS_INITIALIZED = false
}
