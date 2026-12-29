// Project/demo/nvg_overlay.odin
//
// Demo test harness for the core renderer's anti-gamma guard, NVG tube presets
// and thermal overlay modes.
//   N: toggle NVG (inside the scope when scoped, full-screen otherwise)
//   G: toggle anti-gamma guard       Z: toggle 2x scope
//   T: cycle combined presets        V: cycle tube preset
//   P: toggle thermal polarity
//   [ / ]: adjust NVG gain           < / >: adjust NVG focus distance
package demo

import "core:math"
import "core:os"
import "core:strconv"
import Core "../../Engine/src/Core"
import Optics "../../Engine/src/Shared/Optics_ABI"
import mth "../../Engine/src/Core/BF_Math"

// PVS-14 camera-aligned test model. Tune these constants against the cooked
// mesh: the model's optical axis runs along its +X with the eyepiece at -X.
PVS_MODEL_SOURCE :: "models/Sketchfab_model.bmodel"
// The cooked glTF carries a 0.01 root scale but its source units are mm, so the
// mesh arrives ~10x too large; 0.10 puts the scope at a real PVS-14's ~11 cm.
PVS_MODEL_SCALE :: f32(0.38)
// Keeps the eyepiece glass in front of the 0.05 m near plane while the rear cup
// clips behind the camera, so the tube frames the scope lens circle.
PVS_MODEL_FORWARD :: f32(0.215)
PVS_MODEL_RIGHT :: f32(-0.0013)
PVS_MODEL_UP :: f32(0.0155)
// Source +X is the optical axis; yaw it onto the camera's -Z forward.
PVS_MODEL_LOCAL_YAW_DEG :: f32(90.0)
// PVS-14 eyepiece glass in model-local space: +X optical axis, +Y up, +Z right.
PVS_GLASS_LOCAL_CENTER :: [3]f32{-0.35, -0.0408, 0.00342}
PVS_GLASS_LOCAL_RADIUS :: f32(0.062)
// Optional deterministic sway for validating that the lens mask follows the housing.
PVS_SWAY_AMPLITUDE :: f32(0.02)
PVS_SWAY_STEP :: f32(0.05)

SCOPE_MAGNIFICATION :: f32(2.0)
SCOPE_ZOOM_MIN :: f32(1.0)
SCOPE_ZOOM_MAX :: f32(16.0)
// Eye-box sway produced by camera rotation and footsteps. Target values are
// clamped to SCOPE_SWAY_MAX and passed to the scope shader.
SCOPE_SWAY_YAW_GAIN :: f32(0.32)
SCOPE_SWAY_PITCH_GAIN :: f32(0.28)
SCOPE_SWAY_STRAFE_GAIN :: f32(0.15)
SCOPE_SWAY_VERTICAL_GAIN :: f32(0.08)
// Near-critically damped spring: sharp movements displace the eye box hard,
// then stabilise quickly once the view is still.
SCOPE_SWAY_STIFFNESS :: f32(300.0)
SCOPE_SWAY_DAMPING :: f32(34.0)
SCOPE_SWAY_MAX :: f32(1.5)
SCOPE_FOOTSTEP_PHASE_PER_METER :: f32(4.4)
SCOPE_FOOTSTEP_SPEED_REF :: f32(3.0)
SCOPE_FOOTSTEP_LATERAL_AMP :: f32(0.20)
SCOPE_FOOTSTEP_VERTICAL_AMP :: f32(0.24)
SCOPE_LENS_MARGIN :: f32(0.02)
NVG_GAIN_STEP :: f32(1.10)
// Focus ring moves in dioptres so near and far subjects are both reachable;
// positive focus input moves the focus plane farther away.
NVG_FOCUS_DIOPTER_STEP :: f32(0.02)
NVG_FOCUS_MIN_DISTANCE :: f32(0.25)
NVG_FOCUS_MAX_DISTANCE :: f32(200.0)
// A PVS-14 is normally focused near infinity; focusing closer is an explicit
// player action.
NVG_FOCUS_DEFAULT_DISTANCE :: f32(120.0)
NVG_GAIN_MIN :: f32(1000.0)
NVG_GAIN_MAX :: f32(200000.0)
NVG_ADJUST_REPEAT_DELAY :: f32(0.25)
NVG_ADJUST_REPEAT_INTERVAL :: f32(0.05)
// Fallback when the model or camera projection is unavailable.
SCOPE_LENS_FALLBACK_CENTER :: [2]f32{0.5, 0.5}
SCOPE_LENS_RADIUS :: f32(0.21)
SCOPE_LENS_SOFTNESS :: f32(0.012)
SCOPE_LENS_SOFTNESS_RATIO :: SCOPE_LENS_SOFTNESS / SCOPE_LENS_RADIUS
// Highest-quality PiP target: supersample the lens circle at 2x its output
// pixel diameter, quantised to 128 px to avoid per-frame reallocations.
SCOPE_AUX_SUPERSAMPLE :: f32(2.0)
SCOPE_AUX_MIN_RESOLUTION :: u32(512)
SCOPE_AUX_MAX_RESOLUTION :: u32(2048)
SCOPE_AUX_RESOLUTION_QUANTUM :: u32(128)
// Clears the camera-mounted PVS-14 mesh from the auxiliary scope view.
SCOPE_AUX_NEAR_PLANE :: f32(0.5)
// Sparse fixed microbolometer dead/stuck dots and a slight COTI clamp parallax.
DEMO_THERMAL_DEAD_PIXELS :: f32(0.0005)
DEMO_THERMAL_MISALIGNMENT :: f32(0.25)

Demo_Nvg_Preset :: struct {
	name:             string,
	tube:             Optics.NVG_Tube_Preset,
	thermal_mode:     Optics.Thermal_Overlay_Mode,
	thermal_polarity: Optics.Thermal_Polarity,
}

Demo_Nvg_Overlay_State :: struct {
	initialized:         bool,
	nvg_enabled:         bool,
	scope_enabled:       bool,
	gamma_guard_enabled: bool,
	pvs_model_enabled:   bool,
	preset_index:        int,
	tube_preset:         Optics.NVG_Tube_Preset,
	thermal_mode:        Optics.Thermal_Overlay_Mode,
	thermal_polarity:    Optics.Thermal_Polarity,
	thermal_sensor:      Optics.Thermal_Sensor_Preset,
	thermal_fov_scale:   f32,
	thermal_integration: f32,
	thermal_hysteresis:  f32,
	plane_mask_enabled:  bool,
	model_entity:        Core.Entity_Handle,
	lens_center:         [2]f32,
	lens_radius:         f32,
	lens_softness:       f32,
	nvg_gain:            f32,
	focus_distance:      f32,
}

PROJECT_NVG_OVERLAY := Demo_Nvg_Overlay_State{
	pvs_model_enabled = false,
	scope_enabled     = false,
	preset_index      = 3,
	tube_preset       = .Gen3_White,
	thermal_mode      = .Off,
	thermal_polarity  = .White_Hot,
	thermal_sensor    = Optics.THERMAL_SENSOR_DEFAULT,
	thermal_fov_scale = Optics.THERMAL_FOV_SCALE_DEFAULT,
	thermal_integration = Optics.THERMAL_INTEGRATION_DEFAULT,
	thermal_hysteresis  = Optics.THERMAL_HYSTERESIS_DEFAULT,
	plane_mask_enabled  = true,
	model_entity      = Core.ENTITY_HANDLE_INVALID,
	lens_center       = SCOPE_LENS_FALLBACK_CENTER,
	lens_radius       = SCOPE_LENS_RADIUS,
	lens_softness     = SCOPE_LENS_SOFTNESS,
	nvg_gain          = 55000.0,
	focus_distance    = NVG_FOCUS_DEFAULT_DISTANCE,
}

Demo_Scope_Motion_State :: struct {
	have_prev:      bool,
	prev_yaw:       f32,
	prev_pitch:     f32,
	prev_position:  [3]f32,
	sway:           [2]f32,
	sway_velocity:  [2]f32,
	step_phase:     f32,
}

// Camera basis derived once per frame from the renderer view-projection; both
// the scope sway and the PVS model transform consume it instead of inverting
// the matrix twice.
Demo_Camera_Frame :: struct {
	valid:      bool,
	position:   [3]f32,
	forward:    [3]f32,
	right:      [3]f32,
	up:         [3]f32,
	view_proj:  [16]f32,
	tan_half_x: f32,
	tan_half_y: f32,
}

@(private = "file")
CAMERA_FRAME: Demo_Camera_Frame

@(private = "file")
SCOPE_MOTION: Demo_Scope_Motion_State

@(private = "file")
NVG_FRAME_COUNT: int
@(private = "file")
NVG_AUTO_OFF_FRAME: int = -1
@(private = "file")
PVS_SWAY_ENABLED: bool
@(private = "file")
SCOPE_FORCE_SCREEN_SPACE: bool
@(private = "file")
PVS_SWAY_PHASE: f32
@(private = "file")
NVG_GAIN_REPEAT_TIMER: f32
@(private = "file")
NVG_FOCUS_REPEAT_TIMER: f32

@(private = "file")
NVG_TUBE_CYCLE := [7]Optics.NVG_Tube_Preset {
	.Gen2_Plus,
	.Gen3_Filmed,
	.Gen3_Filmless,
	.Gen3_White,
	.Gen3_White_Blue,
	.PVS_504_Gen2_P20,
	.PVS_504_Gen3_Upgrade,
}

@(private = "file")
NVG_PRESET_CYCLE := [?]Demo_Nvg_Preset {
	{"PVS-14 P43", .Gen3_Filmed, .Off, .White_Hot},
	{"Gen 2+ P43", .Gen2_Plus, .Off, .White_Hot},
	{"Gen 3 Filmless P43", .Gen3_Filmless, .Off, .White_Hot},
	{"PVS-31C White", .Gen3_White, .Off, .White_Hot},
	{"PVS-31C Blue-White", .Gen3_White_Blue, .Off, .White_Hot},
	{"PVS-31C + COTI Outline", .Gen3_White, .Outline, .White_Hot},
	{"ENVG-B White + Full Thermal", .Gen3_White, .Full_Thermal, .White_Hot},
	{"ENVG-B White + Patrol", .Gen3_White, .Patrol, .White_Hot},
	{"PVS-504 Gen 2 P20", .PVS_504_Gen2_P20, .Off, .White_Hot},
	{"PVS-504 Gen 3 upgrade", .PVS_504_Gen3_Upgrade, .Off, .White_Hot},
}

// Builds a camera-facing synthetic plane that projects to the requested
// screen-space lens circle so the demo exercises the plane-attached mask path.
@(private = "file")
project_nvg_plane_mask :: proc(center: [2]f32, radius: f32, softness: f32) -> (mask: Optics.Optics_Plane_Mask, ok: bool) {
	if !CAMERA_FRAME.valid do return {}, false
	dist := f32(0.5)
	x_ndc := 2.0 * center[0] - 1.0
	y_ndc := 1.0 - 2.0 * center[1]
	off_r := x_ndc * dist * CAMERA_FRAME.tan_half_x
	off_u := y_ndc * dist * CAMERA_FRAME.tan_half_y
	pos := CAMERA_FRAME.position
	fwd := CAMERA_FRAME.forward
	rgt := CAMERA_FRAME.right
	upv := CAMERA_FRAME.up
	world_center := [3]f32{
		pos[0] + fwd[0] * dist + rgt[0] * off_r + upv[0] * off_u,
		pos[1] + fwd[1] * dist + rgt[1] * off_r + upv[1] * off_u,
		pos[2] + fwd[2] * dist + rgt[2] * off_r + upv[2] * off_u,
	}
	half := radius * 2.0 * dist * CAMERA_FRAME.tan_half_y
	mask = Optics.optics_plane_mask_default()
	mask.enabled = true
	mask.nvg = true
	mask.thermal = true
	mask.scope = true
	mask.shape = .Circle
	mask.center = world_center
	mask.right = rgt
	mask.up = upv
	mask.half_width = max(half, 1.0e-3)
	mask.half_height = max(half, 1.0e-3)
	mask.softness = clamp(softness / max(radius, 1.0e-4), 0.001, 0.5)
	return mask, true
}

@(private = "file")
project_nvg_overlay_apply :: proc(force_off := false) {
	optics := Optics.optics_service_from_registry(Core.engine_service_registry())
	if optics == nil || optics.post_settings == nil || optics.set_post_settings == nil do return
	settings: Optics.Optics_Post_Settings
	optics.post_settings(&settings)

	st := &PROJECT_NVG_OVERLAY
	nvg_active := st.nvg_enabled && !force_off
	black_floor: f32 = 0.0
	noise_strength: f32 = 0.0
	if nvg_active && st.gamma_guard_enabled {
		black_floor = 0.002
		noise_strength = 0.015
	}
	spec := Optics.nvg_tube_spec(st.tube_preset)
	desired_masks: [Optics.OPTICS_MAX_PLANES]Optics.Optics_Plane_Mask
	if st.plane_mask_enabled && (nvg_active || (st.scope_enabled && !force_off)) {
		if mask, mask_ok := project_nvg_plane_mask(st.lens_center, st.lens_radius, st.lens_softness); mask_ok {
			desired_masks[0] = mask
		}
	}
	demo_rect := [4]f32{0.125, 0.2333333, 0.75, 0.5333333}
	// The fused thermal modes belong to the NVG presets; without the tube the
	// normal view must not carry any NVG/thermal post overlay.
	effective_thermal := nvg_active ? st.thermal_mode : Optics.Thermal_Overlay_Mode.Off
	desired_thermal_rect_enabled := effective_thermal != .Off
	desired_gain_nominal := st.tube_preset != .Custom ? spec.gain : settings.nvg_gain_nominal
	if (!settings.nvg_overlay &&
	    settings.nvg_preset == st.tube_preset &&
	    settings.nvg_phosphor == spec.phosphor &&
	    settings.nvg_gain == st.nvg_gain &&
	    settings.nvg_gain_nominal == desired_gain_nominal &&
	    settings.nvg_snr == spec.snr &&
	    settings.nvg_resolution_lp == spec.resolution_lp &&
	    settings.nvg_decay_ms == spec.decay_ms &&
	    settings.nvg_decay_slow_ms == spec.decay_slow_ms &&
	    settings.nvg_decay_slow_mix == spec.decay_slow_mix &&
	    settings.nvg_ion_strike_sensitivity == spec.ion_strike_sensitivity &&
	    settings.nvg_tube_mask_radius == 0.46 &&
	    settings.nvg_tube_mask_softness == 0.035 &&
	    settings.nvg_eye_adapt_seconds == 1.5 &&
	    settings.nvg_outside_darken == 0.90 &&
	    settings.nvg_afterimage_strength == 0.75 &&
	settings.thermal_mode == effective_thermal &&
	settings.thermal_polarity == st.thermal_polarity &&
	settings.thermal_sensor == st.thermal_sensor &&
	settings.thermal_fov_scale == st.thermal_fov_scale &&
	settings.thermal_integration == st.thermal_integration &&
	settings.thermal_hysteresis == st.thermal_hysteresis &&
	settings.masks == desired_masks &&
	settings.thermal_rect_enabled == desired_thermal_rect_enabled &&
	    settings.thermal_rect == demo_rect &&
	    settings.thermal_fusion_blend == 0.65 &&
	    settings.thermal_misalignment == DEMO_THERMAL_MISALIGNMENT &&
	    settings.thermal_sensor_noise == 0.03 &&
	    settings.thermal_column_noise == 0.02 &&
	    settings.thermal_dead_pixels == DEMO_THERMAL_DEAD_PIXELS &&
	    settings.thermal_nuc_interval == 8.0 &&
	    settings.thermal_nuc_flash == 0.35 &&
	    settings.anti_gamma_black_floor == black_floor &&
	    settings.anti_gamma_noise_strength == noise_strength &&
	    settings.anti_gamma_noise_knee == 0.08) {
		return
	}

	// NVG is composed inside the auxiliary scope view and only overlaid in the
	// glass circle, so the full-screen NVG overlay stays disabled.
	settings.nvg_overlay = false
	if st.tube_preset != .Custom {
		Optics.nvg_apply_tube_preset(&settings, st.tube_preset)
	} else {
		settings.nvg_preset = .Custom
	}
	settings.nvg_gain = st.nvg_gain
	settings.nvg_gain_nominal = desired_gain_nominal
	settings.nvg_tube_mask_radius = 0.46
	settings.nvg_tube_mask_softness = 0.035
	settings.nvg_eye_adapt_seconds = 1.5
	settings.nvg_outside_darken = 0.90
	settings.nvg_afterimage_strength = 0.75
	settings.anti_gamma_black_floor = black_floor
	settings.anti_gamma_noise_strength = noise_strength
	settings.anti_gamma_noise_knee = 0.08

	settings.thermal_mode = effective_thermal
	settings.thermal_polarity = st.thermal_polarity
	settings.thermal_sensor = st.thermal_sensor
	settings.thermal_fov_scale = st.thermal_fov_scale
	settings.thermal_integration = st.thermal_integration
	settings.thermal_hysteresis = st.thermal_hysteresis
	settings.masks = desired_masks
	settings.thermal_rect_enabled = desired_thermal_rect_enabled
	// Centered inset with 40% of the screen area: 0.75 * 0.5333333 = 0.40.
	settings.thermal_rect = demo_rect
	settings.thermal_color = {1.0, 0.6, 0.0}
	settings.thermal_outline_threshold = 0.08
	settings.thermal_outline_thickness = 1.0
	settings.thermal_patrol_threshold = 0.25
	settings.thermal_patrol_band = 0.15
	settings.thermal_fusion_blend = 0.65
	settings.thermal_gain = 1.0
	settings.thermal_misalignment = DEMO_THERMAL_MISALIGNMENT
	settings.thermal_sensor_noise = 0.03
	settings.thermal_column_noise = 0.02
	settings.thermal_dead_pixels = DEMO_THERMAL_DEAD_PIXELS
	settings.thermal_nuc_interval = 8.0
	settings.thermal_nuc_flash = 0.35
	optics.set_post_settings(&settings)
}

@(private = "file")
project_nvg_scope_calibration :: proc(st: ^Demo_Nvg_Overlay_State) -> (distortion, vignette: f32) {
	spec := Optics.nvg_tube_spec(st.tube_preset)
	quality := clamp((spec.snr - 17.5) / (30.5 - 17.5), 0.0, 1.0)
	distortion = 0.2 + (0.1 - 0.2) * quality
	if st.tube_preset == .PVS_504_Gen2_P20 {
		vignette = 1.0
	} else {
		// Gen 2+ and newer map from 0.68 (worst non-legacy) to 0.33 (best).
		non_legacy := clamp((spec.snr - 22.0) / (30.5 - 22.0), 0.0, 1.0)
		vignette = 0.68 + (0.33 - 0.68) * non_legacy
	}
	return
}

@(private = "file")
project_scope_apply :: proc(force_off := false) {
	optics := Optics.optics_service_from_registry(Core.engine_service_registry())
	if optics == nil || optics.set_scope_settings == nil do return
	st := &PROJECT_NVG_OVERLAY
	scope := Optics.renderer_scope_settings_default()
	scope_on := st.scope_enabled && !force_off
	nvg_on := st.nvg_enabled && !force_off
	thermal_active := nvg_on && st.thermal_mode != .Off
	zoom := clamp(PROJECT_DEMO_OPTIONS.scope_zoom, SCOPE_ZOOM_MIN, SCOPE_ZOOM_MAX)
	aux_res := project_scope_aux_resolution()
	// An attached mask plane makes the optic true PiP from the main HDR, so it
	// does not need the auxiliary camera. BF_NVG_NO_PLANE restores the aux path.
	use_screen_space := SCOPE_FORCE_SCREEN_SPACE || PROJECT_NVG_OVERLAY.plane_mask_enabled
	switch {
	case scope_on:
		// Auxiliary renders a dedicated scene view; screen-space samples the
		// main target around the attached mask plane (PiP without a second camera).
		scope.mode = use_screen_space ? .Screen_Space : .Auxiliary
		scope.magnification = zoom
		scope.resolution = aux_res
	case nvg_on:
		scope.mode = use_screen_space ? .Screen_Space : .Auxiliary
		// The NVG-only glass uses the same optical zoom as the scope, with
		// the engine's circular-mask magnification compensation.
		scope.magnification = zoom
		scope.resolution = aux_res
	case:
		scope.mode = .Off
		scope.magnification = 1.0
		scope.resolution = 0
	}

	// Optical effects scale with magnification: 1x keeps only a hint of the
	// lens, while the default 2x reaches the calibrated preset values.
	zoom_effect := clamp(
		(1.0 - 1.0 / max(zoom, 1.0)) / (1.0 - 1.0 / SCOPE_MAGNIFICATION),
		0.0,
		2.0,
	)
	effect_scale := 0.15 + 0.85 * zoom_effect
	distortion_base: f32 = 0.16
	ca_base: f32 = 0.0024
	edge_base: f32 = 0.005
	vignette_base: f32 = 0.42
	if nvg_on {
		distortion_base, vignette_base = project_nvg_scope_calibration(st)
		ca_base = 0.0018
		edge_base = 0.0035
	}
	if thermal_active do vignette_base = 0.0

	scope.nvg = nvg_on
	scope.lens_center = st.lens_center
	scope.lens_radius = st.lens_radius
	scope.lens_softness = st.lens_softness
	scope.focus = 0.0
	scope.focus_distance = st.focus_distance
	scope.aux_near_plane = SCOPE_AUX_NEAR_PLANE
	scope.lens_distortion = clamp(distortion_base * effect_scale, -0.2, 0.4)
	scope.chromatic_aberration = ca_base * effect_scale
	scope.edge_blur = edge_base * effect_scale
	scope.vignette = clamp(vignette_base * effect_scale, 0.0, 1.0)
	scope.eye_relief = clamp(0.45 * effect_scale, 0.0, 1.0)
	scope.parallax = clamp(0.65 * effect_scale, 0.0, 1.0)
	scope.reticle_brightness = scope_on ? 0.85 : 0.0
	scope.motion = SCOPE_MOTION.sway
	optics.set_scope_settings(&scope)
}

@(private = "file")
project_nvg_env_enabled :: proc(name: string) -> bool {
	v, ok := os.lookup_env_alloc(name, context.temp_allocator)
	return ok && len(v) > 0 && v != "0"
}

@(private = "file")
project_nvg_env_int :: proc(name: string, fallback: int) -> int {
	v, ok := os.lookup_env_alloc(name, context.temp_allocator)
	if !ok do return fallback
	if n, parsed := strconv.parse_int(v); parsed do return n
	return fallback
}

project_nvg_overlay_init :: proc() {
	st := &PROJECT_NVG_OVERLAY
	if st.initialized do return
	st.initialized = true
	project_scope_motion_reset()
	project_nvg_overlay_apply_preset(project_nvg_env_int("BF_NVG_PRESET", 3))
	// Optional env hooks so CI / captures can exercise each mode directly.
	if project_nvg_env_enabled("BF_NVG") do st.nvg_enabled = true
	if v, ok := os.lookup_env_alloc("BF_NVG_FOCUS", context.temp_allocator); ok {
		if d, parsed := strconv.parse_f32(v); parsed && d > 0 {
			st.focus_distance = clamp(d, NVG_FOCUS_MIN_DISTANCE, NVG_FOCUS_MAX_DISTANCE)
		}
	}
	if project_nvg_env_enabled("BF_NVG_GAMMA_GUARD") do st.gamma_guard_enabled = true
	if project_nvg_env_enabled("BF_NVG_NO_PLANE") do st.plane_mask_enabled = false
	SCOPE_FORCE_SCREEN_SPACE = project_nvg_env_enabled("BF_NVG_SCREEN_SPACE")
	if v, ok := os.lookup_env_alloc("BF_NVG_THERMAL_INTEGRATION", context.temp_allocator); ok {
		if f, parsed := strconv.parse_f32(v); parsed && f >= 0 {
			st.thermal_integration = clamp(f, 0.0, 2.0)
		}
	}
	if v, ok := os.lookup_env_alloc("BF_NVG_THERMAL_HYSTERESIS", context.temp_allocator); ok {
		if f, parsed := strconv.parse_f32(v); parsed && f >= 0 {
			st.thermal_hysteresis = clamp(f, 0.0, 0.5)
		}
	}
	if v, ok := os.lookup_env_alloc("BF_NVG_THERMAL", context.temp_allocator); ok {
		if n, parsed := strconv.parse_int(v); parsed {
			st.thermal_mode = Optics.Thermal_Overlay_Mode(clamp(n, 0, 3))
		}
	}
	if v, ok := os.lookup_env_alloc("BF_NVG_THERMAL_SENSOR", context.temp_allocator); ok {
		if n, parsed := strconv.parse_int(v); parsed {
			st.thermal_sensor = Optics.Thermal_Sensor_Preset(clamp(n, 0, 3))
		}
	}
	if v, ok := os.lookup_env_alloc("BF_NVG_THERMAL_FOV", context.temp_allocator); ok {
		if f, parsed := strconv.parse_f32(v); parsed {
			st.thermal_fov_scale = clamp(f, 0.1, 4.0)
		}
	}
	// The PVS-14 test mesh is disabled for now; BF_NVG_MODEL opts back in for captures.
	if project_nvg_env_enabled("BF_NVG_MODEL") do st.pvs_model_enabled = true
	if project_nvg_env_enabled("BF_NVG_NO_MODEL") do st.pvs_model_enabled = false
	if project_nvg_env_enabled("BF_SCOPE") do st.scope_enabled = true
	PVS_SWAY_ENABLED = project_nvg_env_enabled("BF_PVS_SWAY")
	NVG_AUTO_OFF_FRAME = project_nvg_env_int("BF_NVG_OFF_FRAME", -1)
	project_camera_frame_update()
	project_nvg_model_update()
	project_nvg_overlay_apply()
	project_scope_apply()
}

project_nvg_overlay_shutdown :: proc() {
	st := &PROJECT_NVG_OVERLAY
	if !st.initialized do return
	project_nvg_model_destroy()
	project_scope_motion_reset()
	st^ = Demo_Nvg_Overlay_State{model_entity = Core.ENTITY_HANDLE_INVALID}
	project_nvg_lens_reset()
	project_nvg_overlay_apply(true)
	project_scope_apply(true)
}

@(private = "file")
project_nvg_model_destroy :: proc() {
	st := &PROJECT_NVG_OVERLAY
	if st.model_entity == Core.ENTITY_HANDLE_INVALID do return
	if Core.engine_ecs_entity_is_alive(st.model_entity) {
		_ = Core.engine_ecs_destroy_entity(st.model_entity)
	}
	st.model_entity = Core.ENTITY_HANDLE_INVALID
}

@(private = "file")
project_nvg_model_ensure :: proc() -> Core.Entity_Handle {
	st := &PROJECT_NVG_OVERLAY
	if st.model_entity != Core.ENTITY_HANDLE_INVALID {
		if Core.engine_ecs_entity_is_alive(st.model_entity) do return st.model_entity
		st.model_entity = Core.ENTITY_HANDLE_INVALID
	}
	entity := Core.engine_ecs_spawn_empty()
	if entity == Core.ENTITY_HANDLE_INVALID do return entity
	fields := [2]Core.Component_Field_Value {
		{name = "model", value = Core.component_value_asset(PVS_MODEL_SOURCE, .Model)},
		// Visible + Dynamic (no shadow casting from a viewmodel).
		{name = "flags", value = Core.component_value_i32(17)},
	}
	if !Core.engine_ecs_component_add(entity, "render_model", "", fields[:]) {
		_ = Core.engine_ecs_destroy_entity(entity)
		return Core.ENTITY_HANDLE_INVALID
	}
	st.model_entity = entity
	return entity
}

@(private = "file")
project_nvg_lens_center_for_side :: proc(side: Demo_Lens_Side, radius: f32, aspect: f32) -> [2]f32 {
	a := max(aspect, 0.01)
	half_w := a * 0.5
	// Offset from the screen centre in aspect-corrected height units. The inner
	// edge of the circle sits on the vertical centreline, while outer_limit keeps
	// the far edge on-screen on narrow aspect ratios.
	outer_limit := max(half_w - SCOPE_LENS_MARGIN - radius, 0.0)
	center_offset := min(radius, outer_limit)
	switch side {
	case .Left:
		return {0.5 - center_offset / a, 0.5}
	case .Right:
		return {0.5 + center_offset / a, 0.5}
	case .Middle:
	}
	return SCOPE_LENS_FALLBACK_CENTER
}

@(private = "file")
project_nvg_lens_reset :: proc() {
	st := &PROJECT_NVG_OVERLAY
	radius := clamp(
		PROJECT_DEMO_OPTIONS.lens_radius,
		DEMO_OPTIONS_LENS_RADIUS_MIN,
		DEMO_OPTIONS_LENS_RADIUS_MAX,
	)
	st.lens_radius = radius
	st.lens_center = project_nvg_lens_center_for_side(
		PROJECT_DEMO_OPTIONS.scope_side,
		radius,
		project_nvg_render_aspect(),
	)
	st.lens_softness = clamp(radius * SCOPE_LENS_SOFTNESS_RATIO, 0.0005, 0.25)
}

@(private = "file")
project_scope_aux_resolution :: proc() -> u32 {
	height := f32(0)
	stats: Core.Renderer_Stats
	if Core.engine_renderer_stats(&stats) && stats.viewport_h > 0 {
		height = stats.viewport_h
	} else if _, h, ok := Core.engine_hud_window_size(); ok && h > 0 {
		height = h
	}
	if height <= 0 do return 1024
	radius := clamp(
		PROJECT_NVG_OVERLAY.lens_radius,
		DEMO_OPTIONS_LENS_RADIUS_MIN,
		DEMO_OPTIONS_LENS_RADIUS_MAX,
	)
	lens_px := 2.0 * radius * height
	res := u32(lens_px * SCOPE_AUX_SUPERSAMPLE + 0.999)
	res = ((res + SCOPE_AUX_RESOLUTION_QUANTUM - 1) / SCOPE_AUX_RESOLUTION_QUANTUM) * SCOPE_AUX_RESOLUTION_QUANTUM
	return clamp(res, SCOPE_AUX_MIN_RESOLUTION, SCOPE_AUX_MAX_RESOLUTION)
}

@(private = "file")
project_nvg_render_aspect :: proc() -> f32 {
	stats: Core.Renderer_Stats
	if Core.engine_renderer_stats(&stats) && stats.viewport_w > 0 && stats.viewport_h > 0 {
		return stats.viewport_w / stats.viewport_h
	}
	if w, h, ok := Core.engine_hud_window_size(); ok && w > 0 && h > 0 {
		return w / h
	}
	return 1.0
}

@(private = "file")
project_nvg_project_uv :: proc(view_proj: mth.Mat4, world: mth.Vec3) -> (uv: [2]f32, ok: bool) {
	ndc, w := mth.mat4_project_point(view_proj, world)
	if w <= 1e-6 do return {}, false
	uv = {ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5}
	if math.is_nan(uv[0]) || math.is_nan(uv[1]) || math.is_inf(uv[0]) || math.is_inf(uv[1]) {
		return {}, false
	}
	return uv, true
}

@(private = "file")
project_nvg_glass_lens_update :: proc(transform: Core.Map_DB_Transform, view_proj: mth.Mat4) {
	st := &PROJECT_NVG_OVERLAY
	scale := transform.scale
	if scale[0] == 0 && scale[1] == 0 && scale[2] == 0 do scale = {1, 1, 1}
	world := mth.mat4_from_trs(transform.position, transform.rotation, scale)

	center_local := PVS_GLASS_LOCAL_CENTER
	up_local := center_local
	up_local[1] += PVS_GLASS_LOCAL_RADIUS
	right_local := center_local
	right_local[2] += PVS_GLASS_LOCAL_RADIUS

	center_uv, center_ok := project_nvg_project_uv(view_proj, mth.mat4_transform_point(world, center_local))
	up_uv, up_ok := project_nvg_project_uv(view_proj, mth.mat4_transform_point(world, up_local))
	right_uv, right_ok := project_nvg_project_uv(view_proj, mth.mat4_transform_point(world, right_local))
	if !center_ok || !up_ok || !right_ok {
		project_nvg_lens_reset()
		return
	}

	aspect := project_nvg_render_aspect()
	up_dx := (up_uv[0] - center_uv[0]) * aspect
	up_dy := up_uv[1] - center_uv[1]
	right_dx := (right_uv[0] - center_uv[0]) * aspect
	right_dy := right_uv[1] - center_uv[1]
	radius_y := f32(math.sqrt(f64(up_dx * up_dx + up_dy * up_dy)))
	radius_z := f32(math.sqrt(f64(right_dx * right_dx + right_dy * right_dy)))
	radius := (radius_y + radius_z) * 0.5
	if math.is_nan(radius) || math.is_inf(radius) || radius <= 0.005 || radius > 1.5 {
		project_nvg_lens_reset()
		return
	}
	st.lens_center = center_uv
	st.lens_radius = clamp(radius, 0.01, 1.5)
	st.lens_softness = clamp(st.lens_radius * SCOPE_LENS_SOFTNESS_RATIO, 0.0005, 0.25)
}

// Refreshes the per-frame camera basis once; call before sway/model updates.
@(private = "file")
project_camera_frame_update :: proc() -> bool {
	view_proj_arr: [16]f32
	cam_pos: [3]f32
	if !Core.engine_renderer_view_projection(&view_proj_arr, &cam_pos) {
		CAMERA_FRAME.valid = false
		return false
	}
	inverse, inv_ok := mth.mat4_inverse(mth.Mat4(view_proj_arr))
	if !inv_ok {
		CAMERA_FRAME.valid = false
		return false
	}
	near := mth.mat4_unproject_point(inverse, {0, 0, 0, 1})
	far := mth.mat4_unproject_point(inverse, {0, 0, 1, 1})
	forward := mth.vec3_norm(mth.vec3_sub(far, near))
	// Sample two points at the same depth so screen-right stays perpendicular
	// to forward; a near/mid-depth pair skews the basis and the quaternion.
	left_pt := mth.mat4_unproject_point(inverse, {-1, 0, 0.5, 1})
	right_pt := mth.mat4_unproject_point(inverse, {1, 0, 0.5, 1})
	right := mth.vec3_norm(mth.vec3_sub(right_pt, left_pt))
	if mth.vec3_len(right) < 1e-5 do right = {1, 0, 0}
	up := mth.vec3_norm(mth.vec3_cross(right, forward))

	// Derive the projection half-extents from the unprojected screen axes at a
	// fixed NDC depth, so they stay independent of camera pitch and yaw.
	center_pt := mth.mat4_unproject_point(inverse, {0, 0, 0.5, 1})
	edge_r := mth.mat4_unproject_point(inverse, {1, 0, 0.5, 1})
	edge_u := mth.mat4_unproject_point(inverse, {0, 1, 0.5, 1})
	center_d := mth.vec3_sub(center_pt, cam_pos)
	depth := center_d[0] * forward[0] + center_d[1] * forward[1] + center_d[2] * forward[2]
	right_d := mth.vec3_sub(edge_r, center_pt)
	up_d := mth.vec3_sub(edge_u, center_pt)
	tan_half_x := (right_d[0] * right[0] + right_d[1] * right[1] + right_d[2] * right[2]) / max(depth, 1e-4)
	tan_half_y := (up_d[0] * up[0] + up_d[1] * up[1] + up_d[2] * up[2]) / max(depth, 1e-4)
	if !(depth > 1e-4) || !(tan_half_x > 1e-4) || !(tan_half_y > 1e-4) ||
	   math.is_inf(tan_half_x) || math.is_inf(tan_half_y) {
		CAMERA_FRAME.valid = false
		return false
	}
	CAMERA_FRAME = Demo_Camera_Frame{
		valid      = true,
		position   = cam_pos,
		forward    = forward,
		right      = right,
		up         = up,
		view_proj  = view_proj_arr,
		tan_half_x = tan_half_x,
		tan_half_y = tan_half_y,
	}
	return true
}

@(private = "file")
project_nvg_model_update :: proc() {
	st := &PROJECT_NVG_OVERLAY
	if !(st.scope_enabled || st.nvg_enabled) || !st.pvs_model_enabled {
		project_nvg_model_destroy()
		project_nvg_lens_reset()
		return
	}
	if !CAMERA_FRAME.valid {
		project_nvg_lens_reset()
		return
	}
	cam_pos := CAMERA_FRAME.position
	forward := CAMERA_FRAME.forward
	right := CAMERA_FRAME.right
	up := CAMERA_FRAME.up
	back := [3]f32{-forward[0], -forward[1], -forward[2]}
	camera_rotation := mth.quat_from_basis(
		right[0], up[0], back[0],
		right[1], up[1], back[1],
		right[2], up[2], back[2],
	)
	half_yaw := f32(PVS_MODEL_LOCAL_YAW_DEG * 3.14159265 / 360.0)
	local_rotation := quaternion(w = f32(math.cos(f64(half_yaw))), x = 0, y = f32(math.sin(f64(half_yaw))), z = 0)
	rotation := mth.quat_mul(camera_rotation, local_rotation)
	right_offset := PVS_MODEL_RIGHT
	up_offset := PVS_MODEL_UP
	if PVS_SWAY_ENABLED {
		// Time-based so the sway speed does not depend on framerate.
		PVS_SWAY_PHASE += PVS_SWAY_STEP * (PROJECT_DEMO_FRAME_DT * 60.0)
		right_offset += f32(math.sin(f64(PVS_SWAY_PHASE))) * PVS_SWAY_AMPLITUDE
		up_offset += f32(math.cos(f64(PVS_SWAY_PHASE * 0.7))) * PVS_SWAY_AMPLITUDE
	}
	position := [3]f32 {
		cam_pos[0] + forward[0] * PVS_MODEL_FORWARD + right[0] * right_offset + up[0] * up_offset,
		cam_pos[1] + forward[1] * PVS_MODEL_FORWARD + right[1] * right_offset + up[1] * up_offset,
		cam_pos[2] + forward[2] * PVS_MODEL_FORWARD + right[2] * right_offset + up[2] * up_offset,
	}
	entity := project_nvg_model_ensure()
	if entity == Core.ENTITY_HANDLE_INVALID {
		project_nvg_lens_reset()
		return
	}
	transform := Core.Map_DB_Transform {
		position = position,
		rotation = rotation,
		scale    = {PVS_MODEL_SCALE, PVS_MODEL_SCALE, PVS_MODEL_SCALE},
	}
	_ = Core.engine_ecs_set_transform(entity, transform)
	_ = Core.engine_ecs_assign_spawn_chunk(entity, position)
	project_nvg_glass_lens_update(transform, mth.Mat4(CAMERA_FRAME.view_proj))
}

@(private = "file")
project_nvg_overlay_cycle_tube :: proc() {
	st := &PROJECT_NVG_OVERLAY
	next := NVG_TUBE_CYCLE[0]
	for preset, i in NVG_TUBE_CYCLE {
		if preset == st.tube_preset {
			next = NVG_TUBE_CYCLE[(i + 1) % len(NVG_TUBE_CYCLE)]
			break
		}
	}
	st.tube_preset = next
	st.nvg_gain = Optics.nvg_tube_spec(st.tube_preset).gain
}

@(private = "file")
project_nvg_overlay_apply_preset :: proc(index: int) {
	st := &PROJECT_NVG_OVERLAY
	if len(NVG_PRESET_CYCLE) == 0 do return
	i := ((index % len(NVG_PRESET_CYCLE)) + len(NVG_PRESET_CYCLE)) % len(NVG_PRESET_CYCLE)
	preset := NVG_PRESET_CYCLE[i]
	st.preset_index = i
	st.tube_preset = preset.tube
	st.nvg_gain = Optics.nvg_tube_spec(st.tube_preset).gain
	st.thermal_mode = preset.thermal_mode
	st.thermal_polarity = preset.thermal_polarity
}

@(private = "file")
project_nvg_overlay_cycle_preset :: proc() {
	project_nvg_overlay_apply_preset(PROJECT_NVG_OVERLAY.preset_index + 1)
}

@(private = "file")
project_wrap_angle :: proc(angle: f32) -> f32 {
	pi := f32(3.141592653589793)
	a := angle
	for a > pi do a -= 2.0 * pi
	for a < -pi do a += 2.0 * pi
	return a
}

@(private = "file")
project_scope_motion_reset :: proc() {
	SCOPE_MOTION = {}
}

@(private = "file")
project_scope_motion_update :: proc(dt: f32) {
	if dt <= 0 do return
	if !CAMERA_FRAME.valid {
		project_scope_motion_reset()
		return
	}
	cam_pos := CAMERA_FRAME.position
	forward := CAMERA_FRAME.forward

	horizontal_len := f32(math.sqrt(f64(forward[0] * forward[0] + forward[2] * forward[2])))
	horizontal_forward: mth.Vec3 = {0, 0, -1}
	if horizontal_len > 1e-4 {
		horizontal_forward = {forward[0] / horizontal_len, 0, forward[2] / horizontal_len}
	}
	horizontal_right: mth.Vec3 = {-horizontal_forward[2], 0, horizontal_forward[0]}

	yaw := f32(math.atan2(f64(forward[0]), f64(-forward[2])))
	pitch := f32(math.asin(f64(clamp(forward[1], f32(-1), f32(1)))))

	if !SCOPE_MOTION.have_prev {
		SCOPE_MOTION.have_prev = true
		SCOPE_MOTION.prev_yaw = yaw
		SCOPE_MOTION.prev_pitch = pitch
		SCOPE_MOTION.prev_position = cam_pos
		SCOPE_MOTION.sway = {}
		SCOPE_MOTION.sway_velocity = {}
		return
	}

	step_dt := clamp(dt, f32(1.0 / 240.0), f32(1.0 / 20.0))
	dyaw := project_wrap_angle(yaw - SCOPE_MOTION.prev_yaw)
	dpitch := pitch - SCOPE_MOTION.prev_pitch
	yaw_velocity := dyaw / step_dt
	pitch_velocity := dpitch / step_dt
	velocity := [3]f32{
		(cam_pos[0] - SCOPE_MOTION.prev_position[0]) / step_dt,
		(cam_pos[1] - SCOPE_MOTION.prev_position[1]) / step_dt,
		(cam_pos[2] - SCOPE_MOTION.prev_position[2]) / step_dt,
	}
	planar_speed := f32(math.sqrt(f64(velocity[0] * velocity[0] + velocity[2] * velocity[2])))
	strafe_speed := velocity[0] * horizontal_right[0] + velocity[2] * horizontal_right[2]

	if planar_speed > 0.05 {
		SCOPE_MOTION.step_phase += planar_speed * step_dt * SCOPE_FOOTSTEP_PHASE_PER_METER
		if SCOPE_MOTION.step_phase > 6283.185 do SCOPE_MOTION.step_phase -= 6283.185
	}
	step_weight := clamp(planar_speed / SCOPE_FOOTSTEP_SPEED_REF, f32(0), f32(1.4))
	step_lateral := f32(math.sin(f64(SCOPE_MOTION.step_phase)))
	step_vertical := f32(math.sin(f64(SCOPE_MOTION.step_phase * 2.0)))

	// Footstep lateral sway is perpendicular to the horizontal travel direction,
	// so strafing and forward walking feel different under the optic.
	lateral_screen := f32(0)
	if planar_speed > 0.05 {
		move_x := velocity[0] / planar_speed
		move_z := velocity[2] / planar_speed
		perp_x := -move_z
		perp_z := move_x
		lateral_screen = perp_x * horizontal_right[0] + perp_z * horizontal_right[2]
	}

	target := [2]f32{
		-yaw_velocity * SCOPE_SWAY_YAW_GAIN + strafe_speed * SCOPE_SWAY_STRAFE_GAIN +
			step_lateral * step_weight * SCOPE_FOOTSTEP_LATERAL_AMP * lateral_screen,
		-pitch_velocity * SCOPE_SWAY_PITCH_GAIN + velocity[1] * SCOPE_SWAY_VERTICAL_GAIN +
			step_vertical * step_weight * SCOPE_FOOTSTEP_VERTICAL_AMP,
	}
	target[0] = clamp(target[0], -SCOPE_SWAY_MAX, SCOPE_SWAY_MAX)
	target[1] = clamp(target[1], -SCOPE_SWAY_MAX, SCOPE_SWAY_MAX)

	// Semi-implicit damped spring, substepped so a long frame stays stable.
	remaining := step_dt
	for _ in 0 ..< 4 {
		if remaining <= 0 do break
		h := min(remaining, f32(1.0 / 60.0))
		for axis in 0 ..< 2 {
			accel := (target[axis] - SCOPE_MOTION.sway[axis]) * SCOPE_SWAY_STIFFNESS -
				SCOPE_MOTION.sway_velocity[axis] * SCOPE_SWAY_DAMPING
			SCOPE_MOTION.sway_velocity[axis] += accel * h
			SCOPE_MOTION.sway[axis] += SCOPE_MOTION.sway_velocity[axis] * h
		}
		remaining -= h
	}
	SCOPE_MOTION.sway[0] = clamp(SCOPE_MOTION.sway[0], -SCOPE_SWAY_MAX, SCOPE_SWAY_MAX)
	SCOPE_MOTION.sway[1] = clamp(SCOPE_MOTION.sway[1], -SCOPE_SWAY_MAX, SCOPE_SWAY_MAX)
	// Snap back to an exact rest pose rather than leaving a residual offset.
	if math.abs(target[0]) < 0.001 && math.abs(target[1]) < 0.001 &&
	   math.abs(SCOPE_MOTION.sway[0]) < 0.002 && math.abs(SCOPE_MOTION.sway[1]) < 0.002 {
		SCOPE_MOTION.sway = {}
		SCOPE_MOTION.sway_velocity = {}
	}
	SCOPE_MOTION.prev_yaw = yaw
	SCOPE_MOTION.prev_pitch = pitch
	SCOPE_MOTION.prev_position = cam_pos
}

@(private = "file")
project_nvg_adjust_axis :: proc(down_action, up_action: string, timer: ^f32) -> int {
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, down_action) {
		timer^ = NVG_ADJUST_REPEAT_DELAY
		return -1
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, up_action) {
		timer^ = NVG_ADJUST_REPEAT_DELAY
		return 1
	}
	down := Core.engine_input_action_bool(DEMO_INPUT_PLAYER, down_action)
	up := Core.engine_input_action_bool(DEMO_INPUT_PLAYER, up_action)
	if !down && !up {
		timer^ = 0
		return 0
	}
	timer^ -= PROJECT_DEMO_FRAME_DT
	if timer^ <= 0 {
		timer^ = NVG_ADJUST_REPEAT_INTERVAL
		return up ? 1 : -1
	}
	return 0
}

project_nvg_overlay_system :: proc(_raw: rawptr) {
	if !project_demo_controls_allowed() {
		project_nvg_model_destroy()
		project_scope_motion_reset()
		project_nvg_lens_reset()
		// Publish the inactive state even while menus or map travel suspend
		// controls, so stale thermal/NVG/scope effects never linger behind UI.
		project_nvg_overlay_apply(true)
		project_scope_apply(true)
		return
	}
	NVG_FRAME_COUNT += 1
	if NVG_AUTO_OFF_FRAME >= 0 && NVG_FRAME_COUNT >= NVG_AUTO_OFF_FRAME {
		PROJECT_NVG_OVERLAY.nvg_enabled = false
		PROJECT_NVG_OVERLAY.thermal_mode = .Off
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.ToggleNVG") {
		PROJECT_NVG_OVERLAY.nvg_enabled = !PROJECT_NVG_OVERLAY.nvg_enabled
		if !PROJECT_NVG_OVERLAY.nvg_enabled do PROJECT_NVG_OVERLAY.thermal_mode = .Off
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.ToggleScope") {
		PROJECT_NVG_OVERLAY.scope_enabled = !PROJECT_NVG_OVERLAY.scope_enabled
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.ToggleGammaGuard") {
		PROJECT_NVG_OVERLAY.gamma_guard_enabled = !PROJECT_NVG_OVERLAY.gamma_guard_enabled
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.CycleNVGTube") {
		project_nvg_overlay_cycle_tube()
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.CycleNVGPreset") {
		project_nvg_overlay_cycle_preset()
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.ToggleThermalPolarity") {
		PROJECT_NVG_OVERLAY.thermal_polarity = PROJECT_NVG_OVERLAY.thermal_polarity == .White_Hot ? .Black_Hot : .White_Hot
	}
	if gain_dir := project_nvg_adjust_axis("Player.NVGGainDown", "Player.NVGGainUp", &NVG_GAIN_REPEAT_TIMER); gain_dir != 0 {
		gain := PROJECT_NVG_OVERLAY.nvg_gain
		if gain_dir > 0 {
			gain *= NVG_GAIN_STEP
		} else {
			gain /= NVG_GAIN_STEP
		}
		PROJECT_NVG_OVERLAY.nvg_gain = clamp(gain, NVG_GAIN_MIN, NVG_GAIN_MAX)
	}
	if focus_dir := project_nvg_adjust_axis("Player.NVGFocusDown", "Player.NVGFocusUp", &NVG_FOCUS_REPEAT_TIMER); focus_dir != 0 {
		distance := clamp(
			PROJECT_NVG_OVERLAY.focus_distance,
			NVG_FOCUS_MIN_DISTANCE,
			NVG_FOCUS_MAX_DISTANCE,
		)
		diopter := 1.0 / distance - f32(focus_dir) * NVG_FOCUS_DIOPTER_STEP
		diopter = clamp(diopter, 1.0 / NVG_FOCUS_MAX_DISTANCE, 1.0 / NVG_FOCUS_MIN_DISTANCE)
		PROJECT_NVG_OVERLAY.focus_distance = 1.0 / diopter
	}
	project_camera_frame_update()
	if PROJECT_NVG_OVERLAY.scope_enabled || PROJECT_NVG_OVERLAY.nvg_enabled {
		project_scope_motion_update(PROJECT_DEMO_FRAME_DT)
	} else {
		project_scope_motion_reset()
	}
	// Model transform and glass projection must run before the scope settings
	// are published so the lens mask tracks the housing this frame.
	project_nvg_model_update()
	project_nvg_overlay_apply()
	project_scope_apply()
}
