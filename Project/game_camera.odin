// Project/game_camera.odin
//
// Camera bootstrap and free-look for the game build. The editor build leaves
// the camera entirely to BF_Editor (Modules/BF_Editor/camera.odin); these procs
// are only invoked from the `when !RUN_EDITOR` branches in main.odin.
package Project

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import Engine "../Engine/src/Core"
import mth "../Engine/src/Core/BF_Math"

// Set when the boot map is Bistro so the default view frames the cafe facade
// instead of the full (much larger) street block.
CURRENT_MAP_IS_BISTRO: bool

CAMERA_HANDLE:   Engine.Entity_Handle
CAMERA_READY:    bool
CAMERA_DESC:     Engine.Camera_Desc
CAMERA_SPEED:    f32 = 12.0
// Bounds the camera was last framed to. Reframing is driven by the scene AABB
// changing, not by the model count: a skinned model can resolve against a store
// whose count already includes it, so a count guard latches the first fit.
CAMERA_FRAME_MIN: [3]f32
CAMERA_FRAME_MAX: [3]f32
CAMERA_HAS_FRAME: bool
// Frames spent waiting for the streaming queue before framing anyway.
CAMERA_SETTLE_FRAMES: u32
CAMERA_SETTLE_MAX_FRAMES :: u32(240)

// RMB captures the pointer and feeds relative motion into yaw/pitch; the
// target is reconstructed from the angles so the view distance stays constant.
CAMERA_MOUSE_SENSITIVITY: f32 = 0.003
CAMERA_LOOK_ACTIVE: bool
CAMERA_LOOK_HELD: bool
CAMERA_LOOK_SKIP_DELTA: bool
CAMERA_YAW: f32
CAMERA_PITCH: f32

// BF_BENCH_CAM=0.5 scales the fitted distance and BF_BENCH_CAM_SPIN=1 orbits
// the camera around the scene centre. Lazy env flags: -1 = unread, 0 = off, 1 = on.
BENCH_CAM: i8 = -1
BENCH_CAM_DIST_FACTOR: f32 = 0.25
BENCH_CAM_SPIN: i8 = -1
BENCH_CAM_ANGLE: f32
READBACK_CAM_LOCK: i8 = -1

bind_camera_input :: proc() {
	ok := true
	ok = Engine.engine_input_bind_key("Camera.Forward", u32(Engine.Input_Key.W)) && ok
	ok = Engine.engine_input_bind_key("Camera.Back", u32(Engine.Input_Key.S)) && ok
	ok = Engine.engine_input_bind_key("Camera.Left", u32(Engine.Input_Key.A)) && ok
	ok = Engine.engine_input_bind_key("Camera.Right", u32(Engine.Input_Key.D)) && ok
	when ODIN_DEBUG {
		ok = Engine.engine_input_bind_key("Camera.Down", u32(Engine.Input_Key.L)) && ok
		ok = Engine.engine_input_bind_key("Camera.DownAlt", u32(Engine.Input_Key.LeftShift)) && ok
		ok = Engine.engine_input_bind_key("Camera.Up", u32(Engine.Input_Key.Space)) && ok
		ok = Engine.engine_input_bind_key("Debug.Next", u32(Engine.Input_Key.F1)) && ok
		ok = Engine.engine_input_bind_key("Debug.Prev", u32(Engine.Input_Key.F2)) && ok
		ok = Engine.engine_input_bind_key("Debug.Off",  u32(Engine.Input_Key.F3)) && ok
		if ok do fmt.println("[App] editor camera: WASD + L/Shift/Space, RMB look; debug views: F1/F2/F3")
	}
	if !ok do fmt.println("[App] camera input binding failed")
}

readback_cam_lock :: proc() -> bool {
	if READBACK_CAM_LOCK < 0 do READBACK_CAM_LOCK = env_enabled("BF_GPU_READBACK") ? 1 : 0
	return READBACK_CAM_LOCK != 0
}

bench_cam_requested :: proc() -> bool {
	if BENCH_CAM < 0 {
		value := os.get_env("BF_BENCH_CAM", context.allocator)
		defer delete(value)
		BENCH_CAM = len(value) > 0 && value != "0" ? 1 : 0
		if BENCH_CAM != 0 {
			if factor, ok := strconv.parse_f32(value); ok && factor > 0 && factor < 1 {
				BENCH_CAM_DIST_FACTOR = factor
			}
			fmt.println("[App] bench camera: framing distance factor ", BENCH_CAM_DIST_FACTOR)
		}
	}
	return BENCH_CAM != 0
}

create_camera_from_scene_bounds :: proc() {
	stats: Engine.Renderer_Stats
	// The model asset count is populated by the renderer's upload step, so it is
	// still zero in the frame-start hook that runs the camera. Instances prove a
	// live scene just as well and are available before the first upload.
	if !Engine.engine_renderer_stats(&stats) || (stats.models == 0 && stats.instances == 0) do return
	// Readback parity needs the first framed camera so both paths see the same bounds.
	if CAMERA_READY && readback_cam_lock() do return
	lo, hi: [3]f32
	if !Engine.engine_scene_bounds(&lo, &hi) do return
	// Wait for real model bounds. A degenerate box means the model has not
	// resolved yet; framing it would lock the camera to the origin.
	if mth.vec3_len(mth.vec3_sub(hi, lo)) < 1e-4 do return
	// The first fit waits for the streaming queue to settle: fitting a partially
	// resident scene leaves the camera on a subset of it. Bounded so a stuck
	// asset cannot suppress framing forever, and skipped under readback where
	// both visibility arms must freeze the same frame.
	if !CAMERA_READY && stats.pending_assets > 0 && !readback_cam_lock() {
		if CAMERA_SETTLE_FRAMES < CAMERA_SETTLE_MAX_FRAMES {
			CAMERA_SETTLE_FRAMES += 1
			return
		}
	}
	if CAMERA_READY && camera_bounds_close(lo, hi) do return
	center, radius := mth.aabb_center_radius(lo, hi)

	// Fit the bounding sphere at the vertical FOV, sitting on +Z (the glTF
	// samples face +Z) with a slight lift so the silhouette reads head-on.
	fov_y := f32(60.0 * 3.14159265 / 180.0)
	dist := radius / f32(math.tan(f64(fov_y) * 0.5)) * 1.2

	if bench_cam_requested() do dist *= BENCH_CAM_DIST_FACTOR
	position := center + mth.vec3_norm([3]f32{0.0, 0.0, 1.0}) * dist + mth.Vec3{0.0, radius * 0.02, 0.0}
	target := center
	if override_pos, override_target, overridden := bistro_camera_override(center, dist); overridden {
		position = override_pos
		target = override_target
	}
	desc := Engine.Camera_Desc {
		position    = position,
		target      = target,
		up          = {0, 1, 0},
		fov_y       = fov_y,
		near_plane  = 0.1,
		far_plane   = 5000.0,
		exposure    = 1.0,
		make_active = true,
		make_main   = true,
	}
	if !CAMERA_READY {
		CAMERA_HANDLE = Engine.engine_camera_create(&desc)
		CAMERA_READY = CAMERA_HANDLE != Engine.ENTITY_HANDLE_INVALID
	} else {
		_ = Engine.engine_camera_update(CAMERA_HANDLE, &desc)
	}
	if CAMERA_READY {
		CAMERA_DESC = desc
		CAMERA_FRAME_MIN = lo
		CAMERA_FRAME_MAX = hi
		CAMERA_HAS_FRAME = true
		CAMERA_SETTLE_FRAMES = 0
		camera_sync_angles_from_desc()
		fmt.println(
			"[App] camera framed ", stats.models, " model(s): pos=", desc.position,
			" target=", desc.target,
		)
	}
}

// bistro_camera_override returns the authored showcase view for the Bistro
// map: look at the cafe from the sunlit +X/+Z side, closer than the fitted
// distance.
@(private)
bistro_camera_override :: proc(center: mth.Vec3, dist: f32) -> (position, target: mth.Vec3, ok: bool) {
	if !CURRENT_MAP_IS_BISTRO do return {}, {}, false
	target = center
	dir := mth.vec3_norm([3]f32{0.10, 0.12, 0.99})
	return target + dir * (dist * 0.45), target, true
}

// camera_bounds_close ignores sub-5%-of-radius drift so a walking character does
// not re-fit the camera every frame, while a streamed level (which changes the
// extent materially) still triggers a reframe.
camera_bounds_close :: proc(lo, hi: [3]f32) -> bool {
	if !CAMERA_HAS_FRAME do return false
	center0, radius0 := mth.aabb_center_radius(CAMERA_FRAME_MIN, CAMERA_FRAME_MAX)
	center1, radius1 := mth.aabb_center_radius(lo, hi)
	tolerance := max(radius0, f32(1e-3)) * 0.05
	return mth.vec3_len(mth.vec3_sub(center0, center1)) <= tolerance &&
	       abs(radius1 - radius0) <= tolerance
}

camera_sync_angles_from_desc :: proc() {
	forward := mth.vec3_norm(mth.vec3_sub(CAMERA_DESC.target, CAMERA_DESC.position))
	CAMERA_PITCH = f32(math.asin(f64(max(-1.0, min(1.0, forward[1])))))
	CAMERA_YAW = f32(math.atan2(f64(forward[0]), f64(-forward[2])))
}

update_camera_editor_look :: proc() {
	when ODIN_DEBUG {
		if !CAMERA_READY do return

		// BF_Input normalises SDL buttons to 0-based: 0 = LMB, 1 = MMB, 2 = RMB.
		right_down := Engine.engine_input_mouse_button_down(2)
		if !right_down {
			CAMERA_LOOK_HELD = false
			if CAMERA_LOOK_ACTIVE {
				CAMERA_LOOK_ACTIVE = false
				_ = Engine.engine_input_set_mouse_capture(false)
			}
			return
		}
		if !CAMERA_LOOK_HELD {
			CAMERA_LOOK_HELD = true
			CAMERA_LOOK_ACTIVE = true
			CAMERA_LOOK_SKIP_DELTA = true
			camera_sync_angles_from_desc()
			_ = Engine.engine_input_set_mouse_capture(true)
		}
		if !CAMERA_LOOK_ACTIVE do return

		dx, dy := Engine.engine_input_mouse_delta()
		if CAMERA_LOOK_SKIP_DELTA {
			// The first relative event after capture can carry a huge jump.
			dx = 0
			dy = 0
			CAMERA_LOOK_SKIP_DELTA = false
		}
		if dx == 0 && dy == 0 do return

		CAMERA_YAW += dx * CAMERA_MOUSE_SENSITIVITY
		CAMERA_PITCH -= dy * CAMERA_MOUSE_SENSITIVITY
		limit := f32(89.0 * 3.14159265 / 180.0)
		CAMERA_PITCH = max(-limit, min(limit, CAMERA_PITCH))

		cp := f32(math.cos(f64(CAMERA_PITCH)))
		forward := [3]f32{
			f32(math.sin(f64(CAMERA_YAW))) * cp,
			f32(math.sin(f64(CAMERA_PITCH))),
			-f32(math.cos(f64(CAMERA_YAW))) * cp,
		}
		dist := mth.vec3_len(mth.vec3_sub(CAMERA_DESC.position, CAMERA_DESC.target))
		if dist <= 0.0001 do dist = 1
		CAMERA_DESC.target = CAMERA_DESC.position + forward * dist
		Engine.engine_camera_update(CAMERA_HANDLE, &CAMERA_DESC)
	}
}

bench_cam_spin_requested :: proc() -> bool {
	if BENCH_CAM_SPIN < 0 {
		BENCH_CAM_SPIN = env_enabled("BF_BENCH_CAM_SPIN") ? 1 : 0
		if BENCH_CAM_SPIN != 0 do fmt.println("[App] bench camera spin enabled")
	}
	return BENCH_CAM_SPIN != 0
}

update_bench_cam_spin :: proc() {
	if !bench_cam_spin_requested() || !CAMERA_READY || CAMERA_LOOK_ACTIVE do return
	BENCH_CAM_ANGLE += 0.005
	if BENCH_CAM_ANGLE > 6.28318530718 do BENCH_CAM_ANGLE -= 6.28318530718

	rel := mth.vec3_sub(CAMERA_DESC.position, CAMERA_DESC.target)
	c := f32(math.cos(f64(BENCH_CAM_ANGLE)))
	s := f32(math.sin(f64(BENCH_CAM_ANGLE)))
	CAMERA_DESC.position = {
		CAMERA_DESC.target[0] + rel[0] * c - rel[2] * s,
		CAMERA_DESC.target[1] + rel[1],
		CAMERA_DESC.target[2] + rel[0] * s + rel[2] * c,
	}
	Engine.engine_camera_update(CAMERA_HANDLE, &CAMERA_DESC)
}

update_camera_wasd :: proc(dt: f32) {
	if !CAMERA_READY do return

	forward := mth.vec3_norm(mth.vec3_sub(CAMERA_DESC.target, CAMERA_DESC.position))
	right := mth.vec3_norm(mth.vec3_cross(forward, CAMERA_DESC.up))

	move := [3]f32{}
	if Engine.engine_input_bool("Camera.Forward") do move += forward
	if Engine.engine_input_bool("Camera.Back") do move -= forward
	if Engine.engine_input_bool("Camera.Right") do move += right
	if Engine.engine_input_bool("Camera.Left") do move -= right
	when ODIN_DEBUG {
		if Engine.engine_input_bool("Camera.Up") do move[1] += 1
		if Engine.engine_input_bool("Camera.Down") || Engine.engine_input_bool("Camera.DownAlt") do move[1] -= 1
	}

	if mth.vec3_len(move) <= 0.0001 do return
	move = mth.vec3_norm(move)
	step := CAMERA_SPEED * min(dt, 0.1)
	CAMERA_DESC.position += move * step
	CAMERA_DESC.target += move * step
	Engine.engine_camera_update(CAMERA_HANDLE, &CAMERA_DESC)
}
