// Engine/src/Shared/Optics_ABI/Post_Settings.odin
//
// Display-referred optics post look: defaults, reference constants and
// sanitization. Shared by the optics extension and any game/editor UI that
// authors NVG, thermal or scope parameters through Optics.Service.
package Optics


ANTI_GAMMA_BLACK_FLOOR_DEFAULT :: f32(0.0)
ANTI_GAMMA_NOISE_STRENGTH_DEFAULT :: f32(0.0)
ANTI_GAMMA_NOISE_KNEE_DEFAULT :: f32(0.08)

NVG_PHOSPHOR_DEFAULT :: NVG_Phosphor.P43_Green
NVG_PRESET_DEFAULT :: NVG_Tube_Preset.Gen3_Filmed
NVG_GAIN_DEFAULT :: f32(50000.0)
NVG_GAIN_NOMINAL_DEFAULT :: f32(50000.0)
NVG_SNR_DEFAULT :: f32(25.0)
NVG_EBI_LUX_DEFAULT :: f32(2.0e-11)
NVG_BLACK_FLOOR_DEFAULT :: f32(0.03)
NVG_OUTPUT_MAX_DEFAULT :: f32(2500.0)
NVG_AUTOGATE_KNEE_DEFAULT :: f32(0.8)
NVG_INPUT_SCALE_DEFAULT :: f32(0.1)
NVG_DC_INPUT_MAX_DEFAULT :: f32(5.0e-3)
NVG_D_MIN_DEFAULT :: f32(0.001)
NVG_TAU_ATTACK_DEFAULT :: f32(0.010)
NVG_TAU_RELEASE_DEFAULT :: f32(0.100)
NVG_GATE_NOISE_DEFAULT :: f32(0.5)
NVG_RESOLUTION_LP_DEFAULT :: f32(68.0)
NVG_DECAY_MS_DEFAULT :: f32(3.0)
NVG_DECAY_SLOW_MS_DEFAULT :: f32(0.0)
NVG_DECAY_SLOW_MIX_DEFAULT :: f32(0.0)
NVG_ION_STRIKE_SENSITIVITY_DEFAULT :: f32(0.35)
NVG_AUTOGATE_ENABLED_DEFAULT :: true
NVG_GATE_FLICKER_DEFAULT :: f32(0.05)
NVG_FLICKER_HZ_DEFAULT :: f32(18.0)
NVG_GATE_HUNTING_DEFAULT :: f32(0.12)
NVG_BRIGHT_THRESHOLD_DEFAULT :: f32(0.85)
NVG_BLACKOUT_STRENGTH_DEFAULT :: f32(0.75)
NVG_HALO_STRENGTH_DEFAULT :: f32(0.35)
NVG_FIXED_PATTERN_DEFAULT :: f32(0.35)
NVG_GRAIN_SIZE_DEFAULT :: f32(1.0)
NVG_BLEMISH_STRENGTH_DEFAULT :: f32(0.25)
NVG_TUBE_MASK_RADIUS_DEFAULT :: f32(0.46)
NVG_TUBE_MASK_SOFTNESS_DEFAULT :: f32(0.035)
NVG_EYE_ADAPT_SECONDS_DEFAULT :: f32(1.5)
	NVG_OUTSIDE_DARKEN_DEFAULT :: f32(0.90)
NVG_AFTERIMAGE_STRENGTH_DEFAULT :: f32(1.0)

THERMAL_MODE_DEFAULT :: Thermal_Overlay_Mode.Off
THERMAL_POLARITY_DEFAULT :: Thermal_Polarity.White_Hot
THERMAL_SENSOR_DEFAULT :: Thermal_Sensor_Preset.COTI
THERMAL_FOV_SCALE_DEFAULT :: f32(1.0)
// Centered inset covering 40% of the screen area (0.75 * 0.5333 = 0.40).
THERMAL_RECT_DEFAULT :: [4]f32{0.125, 0.2333333, 0.75, 0.5333333}
THERMAL_COLOR_DEFAULT :: [3]f32{1.0, 0.6, 0.0}
THERMAL_OUTLINE_THRESHOLD_DEFAULT :: f32(0.08)
THERMAL_OUTLINE_THICKNESS_DEFAULT :: f32(1.0)
THERMAL_PATROL_THRESHOLD_DEFAULT :: f32(0.25)
THERMAL_PATROL_BAND_DEFAULT :: f32(0.15)
THERMAL_FUSION_BLEND_DEFAULT :: f32(0.65)
THERMAL_GAIN_DEFAULT :: f32(1.0)
THERMAL_MISALIGNMENT_DEFAULT :: f32(0.0)
THERMAL_MISALIGNMENT_DIR_DEFAULT :: [2]f32{0.8, -0.6}
THERMAL_SENSOR_NOISE_DEFAULT :: f32(0.03)
THERMAL_COLUMN_NOISE_DEFAULT :: f32(0.02)
THERMAL_DEAD_PIXELS_DEFAULT :: f32(0.0005)
THERMAL_NUC_INTERVAL_DEFAULT :: f32(8.0)
THERMAL_NUC_FLASH_DEFAULT :: f32(0.35)
THERMAL_INTEGRATION_DEFAULT :: f32(0.12)
THERMAL_HYSTERESIS_DEFAULT :: f32(0.02)

optics_post_settings_default :: #force_inline proc() -> Optics_Post_Settings {
	return Optics_Post_Settings {
		anti_gamma_black_floor = ANTI_GAMMA_BLACK_FLOOR_DEFAULT,
		anti_gamma_noise_strength = ANTI_GAMMA_NOISE_STRENGTH_DEFAULT,
		anti_gamma_noise_knee = ANTI_GAMMA_NOISE_KNEE_DEFAULT,
		nvg_overlay = false,
		nvg_preset = NVG_PRESET_DEFAULT,
		nvg_phosphor = NVG_PHOSPHOR_DEFAULT,
		nvg_gain = NVG_GAIN_DEFAULT,
		nvg_gain_nominal = NVG_GAIN_NOMINAL_DEFAULT,
		nvg_snr = NVG_SNR_DEFAULT,
		nvg_ebi_lux = NVG_EBI_LUX_DEFAULT,
		nvg_black_floor = NVG_BLACK_FLOOR_DEFAULT,
		nvg_output_max = NVG_OUTPUT_MAX_DEFAULT,
		nvg_autogate_knee = NVG_AUTOGATE_KNEE_DEFAULT,
		nvg_input_scale = NVG_INPUT_SCALE_DEFAULT,
		nvg_dc_input_max = NVG_DC_INPUT_MAX_DEFAULT,
		nvg_d_min = NVG_D_MIN_DEFAULT,
		nvg_tau_attack = NVG_TAU_ATTACK_DEFAULT,
		nvg_tau_release = NVG_TAU_RELEASE_DEFAULT,
		nvg_gate_noise = NVG_GATE_NOISE_DEFAULT,
		nvg_resolution_lp = NVG_RESOLUTION_LP_DEFAULT,
		nvg_decay_ms = NVG_DECAY_MS_DEFAULT,
		nvg_decay_slow_ms = NVG_DECAY_SLOW_MS_DEFAULT,
		nvg_decay_slow_mix = NVG_DECAY_SLOW_MIX_DEFAULT,
		nvg_ion_strike_sensitivity = NVG_ION_STRIKE_SENSITIVITY_DEFAULT,
		nvg_autogate_enabled = NVG_AUTOGATE_ENABLED_DEFAULT,
		nvg_gate_flicker = NVG_GATE_FLICKER_DEFAULT,
		nvg_flicker_hz = NVG_FLICKER_HZ_DEFAULT,
		nvg_gate_hunting = NVG_GATE_HUNTING_DEFAULT,
		nvg_bright_threshold = NVG_BRIGHT_THRESHOLD_DEFAULT,
		nvg_blackout_strength = NVG_BLACKOUT_STRENGTH_DEFAULT,
		nvg_halo_strength = NVG_HALO_STRENGTH_DEFAULT,
		nvg_fixed_pattern = NVG_FIXED_PATTERN_DEFAULT,
		nvg_grain_size = NVG_GRAIN_SIZE_DEFAULT,
		nvg_blemish_strength = NVG_BLEMISH_STRENGTH_DEFAULT,
		nvg_tube_mask_radius = NVG_TUBE_MASK_RADIUS_DEFAULT,
		nvg_tube_mask_softness = NVG_TUBE_MASK_SOFTNESS_DEFAULT,
		nvg_eye_adapt_seconds = NVG_EYE_ADAPT_SECONDS_DEFAULT,
		nvg_outside_darken = NVG_OUTSIDE_DARKEN_DEFAULT,
		nvg_afterimage_strength = NVG_AFTERIMAGE_STRENGTH_DEFAULT,
		thermal_mode = THERMAL_MODE_DEFAULT,
		thermal_polarity = THERMAL_POLARITY_DEFAULT,
		thermal_sensor = THERMAL_SENSOR_DEFAULT,
		thermal_fov_scale = THERMAL_FOV_SCALE_DEFAULT,
		thermal_rect_enabled = false,
		thermal_rect = THERMAL_RECT_DEFAULT,
		thermal_color = THERMAL_COLOR_DEFAULT,
		thermal_outline_threshold = THERMAL_OUTLINE_THRESHOLD_DEFAULT,
		thermal_outline_thickness = THERMAL_OUTLINE_THICKNESS_DEFAULT,
		thermal_patrol_threshold = THERMAL_PATROL_THRESHOLD_DEFAULT,
		thermal_patrol_band = THERMAL_PATROL_BAND_DEFAULT,
		thermal_fusion_blend = THERMAL_FUSION_BLEND_DEFAULT,
		thermal_gain = THERMAL_GAIN_DEFAULT,
		thermal_misalignment = THERMAL_MISALIGNMENT_DEFAULT,
		thermal_misalignment_dir = THERMAL_MISALIGNMENT_DIR_DEFAULT,
		thermal_sensor_noise = THERMAL_SENSOR_NOISE_DEFAULT,
		thermal_column_noise = THERMAL_COLUMN_NOISE_DEFAULT,
		thermal_dead_pixels = THERMAL_DEAD_PIXELS_DEFAULT,
		thermal_nuc_interval = THERMAL_NUC_INTERVAL_DEFAULT,
		thermal_nuc_flash = THERMAL_NUC_FLASH_DEFAULT,
		thermal_integration = THERMAL_INTEGRATION_DEFAULT,
		thermal_hysteresis = THERMAL_HYSTERESIS_DEFAULT,
	}
}

// optics_post_settings_sanitize clamps hand-edited or UI-authored values so
// the overlay shader can never see a degenerate parameter.
optics_post_settings_sanitize :: proc(settings: Optics_Post_Settings) -> Optics_Post_Settings {
	out := settings
	if !(out.anti_gamma_black_floor >= 0.0) do out.anti_gamma_black_floor = ANTI_GAMMA_BLACK_FLOOR_DEFAULT
	out.anti_gamma_black_floor = clamp(out.anti_gamma_black_floor, 0.0, 1.0)
	if !(out.anti_gamma_noise_strength >= 0.0) do out.anti_gamma_noise_strength = ANTI_GAMMA_NOISE_STRENGTH_DEFAULT
	out.anti_gamma_noise_strength = clamp(out.anti_gamma_noise_strength, 0.0, 1.0)
	if !(out.anti_gamma_noise_knee > 0.0) do out.anti_gamma_noise_knee = ANTI_GAMMA_NOISE_KNEE_DEFAULT
	out.anti_gamma_noise_knee = clamp(out.anti_gamma_noise_knee, 0.0, 1.0)
	if out.anti_gamma_noise_knee <= out.anti_gamma_black_floor {
		out.anti_gamma_noise_knee = min(out.anti_gamma_black_floor + 0.01, 1.0)
	}
	switch out.nvg_phosphor {
	case .P43_Green, .P45_White, .P20_Legacy, .P45_Blue:
	case:
		out.nvg_phosphor = NVG_PHOSPHOR_DEFAULT
	}
	switch out.nvg_preset {
	case .Gen2_Plus, .Gen3_Filmed, .Gen3_Filmless, .Gen3_White, .PVS_504_Gen2_P20, .Gen3_White_Blue, .PVS_504_Gen3_Upgrade, .Custom:
	case:
		out.nvg_preset = NVG_PRESET_DEFAULT
	}
	if !(out.nvg_gain > 0.0 && out.nvg_gain <= 200000.0) do out.nvg_gain = NVG_GAIN_DEFAULT
	if !(out.nvg_gain_nominal > 0.0 && out.nvg_gain_nominal <= 200000.0) do out.nvg_gain_nominal = NVG_GAIN_NOMINAL_DEFAULT
	if !(out.nvg_snr > 0.0 && out.nvg_snr <= 200.0) do out.nvg_snr = NVG_SNR_DEFAULT
	if !(out.nvg_ebi_lux >= 0.0 && out.nvg_ebi_lux <= 1.0e-6) do out.nvg_ebi_lux = NVG_EBI_LUX_DEFAULT
	if !(out.nvg_black_floor >= 0.0) do out.nvg_black_floor = NVG_BLACK_FLOOR_DEFAULT
	out.nvg_black_floor = clamp(out.nvg_black_floor, 0.0, 1.0)
	if !(out.nvg_output_max > 0.0 && out.nvg_output_max <= 100000.0) do out.nvg_output_max = NVG_OUTPUT_MAX_DEFAULT
	if !(out.nvg_autogate_knee > 0.0 && out.nvg_autogate_knee <= 1.0) do out.nvg_autogate_knee = NVG_AUTOGATE_KNEE_DEFAULT
	out.nvg_autogate_knee = clamp(out.nvg_autogate_knee, 0.05, 0.98)
	if !(out.nvg_input_scale > 0.0 && out.nvg_input_scale <= 1000.0) do out.nvg_input_scale = NVG_INPUT_SCALE_DEFAULT
	if !(out.nvg_dc_input_max > 0.0 && out.nvg_dc_input_max <= 100.0) do out.nvg_dc_input_max = NVG_DC_INPUT_MAX_DEFAULT
	if !(out.nvg_d_min > 0.0 && out.nvg_d_min <= 0.5) do out.nvg_d_min = NVG_D_MIN_DEFAULT
	if !(out.nvg_tau_attack > 0.0 && out.nvg_tau_attack <= 2.0) do out.nvg_tau_attack = NVG_TAU_ATTACK_DEFAULT
	if !(out.nvg_tau_release > 0.0 && out.nvg_tau_release <= 2.0) do out.nvg_tau_release = NVG_TAU_RELEASE_DEFAULT
	if !(out.nvg_gate_noise >= 0.0 && out.nvg_gate_noise <= 4.0) do out.nvg_gate_noise = NVG_GATE_NOISE_DEFAULT
	if !(out.nvg_resolution_lp > 0.0 && out.nvg_resolution_lp <= 200.0) do out.nvg_resolution_lp = NVG_RESOLUTION_LP_DEFAULT
	out.nvg_resolution_lp = clamp(out.nvg_resolution_lp, 1.0, 200.0)
	if !(out.nvg_decay_ms >= 0.0 && out.nvg_decay_ms <= 500.0) do out.nvg_decay_ms = NVG_DECAY_MS_DEFAULT
	if !(out.nvg_decay_slow_ms >= 0.0 && out.nvg_decay_slow_ms <= 500.0) do out.nvg_decay_slow_ms = NVG_DECAY_SLOW_MS_DEFAULT
	if !(out.nvg_decay_slow_mix >= 0.0 && out.nvg_decay_slow_mix <= 1.0) do out.nvg_decay_slow_mix = NVG_DECAY_SLOW_MIX_DEFAULT
	if !(out.nvg_ion_strike_sensitivity >= 0.0 && out.nvg_ion_strike_sensitivity <= 1.0) do out.nvg_ion_strike_sensitivity = NVG_ION_STRIKE_SENSITIVITY_DEFAULT
	if !(out.nvg_gate_flicker >= 0.0 && out.nvg_gate_flicker <= 1.0) do out.nvg_gate_flicker = NVG_GATE_FLICKER_DEFAULT
	if !(out.nvg_flicker_hz >= 0.0 && out.nvg_flicker_hz <= 200.0) do out.nvg_flicker_hz = NVG_FLICKER_HZ_DEFAULT
	if !(out.nvg_gate_hunting >= 0.0 && out.nvg_gate_hunting <= 1.0) do out.nvg_gate_hunting = NVG_GATE_HUNTING_DEFAULT
	if !(out.nvg_bright_threshold > 0.0 && out.nvg_bright_threshold <= 4.0) do out.nvg_bright_threshold = NVG_BRIGHT_THRESHOLD_DEFAULT
	if !(out.nvg_blackout_strength >= 0.0 && out.nvg_blackout_strength <= 1.0) do out.nvg_blackout_strength = NVG_BLACKOUT_STRENGTH_DEFAULT
	if !(out.nvg_halo_strength >= 0.0 && out.nvg_halo_strength <= 4.0) do out.nvg_halo_strength = NVG_HALO_STRENGTH_DEFAULT
	if !(out.nvg_fixed_pattern >= 0.0 && out.nvg_fixed_pattern <= 1.0) do out.nvg_fixed_pattern = NVG_FIXED_PATTERN_DEFAULT
	if !(out.nvg_grain_size > 0.0 && out.nvg_grain_size <= 8.0) do out.nvg_grain_size = NVG_GRAIN_SIZE_DEFAULT
	if !(out.nvg_blemish_strength >= 0.0 && out.nvg_blemish_strength <= 1.0) do out.nvg_blemish_strength = NVG_BLEMISH_STRENGTH_DEFAULT
	if !(out.nvg_tube_mask_radius > 0.0 && out.nvg_tube_mask_radius <= 1.5) do out.nvg_tube_mask_radius = NVG_TUBE_MASK_RADIUS_DEFAULT
	out.nvg_tube_mask_radius = clamp(out.nvg_tube_mask_radius, 0.05, 1.5)
	if !(out.nvg_tube_mask_softness >= 0.0 && out.nvg_tube_mask_softness <= 0.5) do out.nvg_tube_mask_softness = NVG_TUBE_MASK_SOFTNESS_DEFAULT
	if !(out.nvg_eye_adapt_seconds >= 0.0 && out.nvg_eye_adapt_seconds <= 10.0) do out.nvg_eye_adapt_seconds = NVG_EYE_ADAPT_SECONDS_DEFAULT
	if !(out.nvg_outside_darken >= 0.0 && out.nvg_outside_darken <= 1.0) do out.nvg_outside_darken = NVG_OUTSIDE_DARKEN_DEFAULT
	if !(out.nvg_afterimage_strength >= 0.0 && out.nvg_afterimage_strength <= 2.0) do out.nvg_afterimage_strength = NVG_AFTERIMAGE_STRENGTH_DEFAULT
	if !(out.thermal_sensor_noise >= 0.0 && out.thermal_sensor_noise <= 1.0) do out.thermal_sensor_noise = THERMAL_SENSOR_NOISE_DEFAULT
	if !(out.thermal_column_noise >= 0.0 && out.thermal_column_noise <= 1.0) do out.thermal_column_noise = THERMAL_COLUMN_NOISE_DEFAULT
	if !(out.thermal_dead_pixels >= 0.0 && out.thermal_dead_pixels <= 0.1) do out.thermal_dead_pixels = THERMAL_DEAD_PIXELS_DEFAULT
	if !(out.thermal_nuc_interval >= 0.0 && out.thermal_nuc_interval <= 120.0) do out.thermal_nuc_interval = THERMAL_NUC_INTERVAL_DEFAULT
	if !(out.thermal_nuc_flash >= 0.0 && out.thermal_nuc_flash <= 1.0) do out.thermal_nuc_flash = THERMAL_NUC_FLASH_DEFAULT
	if !(out.thermal_integration >= 0.0 && out.thermal_integration <= 2.0) do out.thermal_integration = THERMAL_INTEGRATION_DEFAULT
	out.thermal_integration = clamp(out.thermal_integration, 0.0, 2.0)
	if !(out.thermal_hysteresis >= 0.0 && out.thermal_hysteresis <= 0.5) do out.thermal_hysteresis = THERMAL_HYSTERESIS_DEFAULT
	out.thermal_hysteresis = clamp(out.thermal_hysteresis, 0.0, 0.5)
	for i in 0 ..< OPTICS_MAX_PLANES {
		out.masks[i] = optics_plane_mask_sanitize(out.masks[i])
	}
	switch out.thermal_mode {
	case .Off, .Full_Thermal, .Patrol, .Outline:
	case:
		out.thermal_mode = THERMAL_MODE_DEFAULT
	}
	switch out.thermal_polarity {
	case .White_Hot, .Black_Hot:
	case:
		out.thermal_polarity = THERMAL_POLARITY_DEFAULT
	}
	switch out.thermal_sensor {
	case .COTI, .ECOTI, .ENVG_B, .PSQ_42:
	case:
		out.thermal_sensor = THERMAL_SENSOR_DEFAULT
	}
	if !(out.thermal_fov_scale >= 0.1 && out.thermal_fov_scale <= 4.0) do out.thermal_fov_scale = THERMAL_FOV_SCALE_DEFAULT
	out.thermal_fov_scale = clamp(out.thermal_fov_scale, 0.1, 4.0)
	default_rect := THERMAL_RECT_DEFAULT
	for i in 0 ..< len(out.thermal_rect) {
		v := out.thermal_rect[i]
		if !(v >= 0.0 && v <= 1.0) do v = default_rect[i]
		out.thermal_rect[i] = clamp(v, 0.0, 1.0)
	}
	if out.thermal_rect_enabled && out.thermal_rect[2] <= 0.0 do out.thermal_rect[2] = default_rect[2]
	if out.thermal_rect_enabled && out.thermal_rect[3] <= 0.0 do out.thermal_rect[3] = default_rect[3]
	default_thermal_color := THERMAL_COLOR_DEFAULT
	for i in 0 ..< len(out.thermal_color) {
		c := out.thermal_color[i]
		if !(c >= 0.0 && c <= 4.0) do c = default_thermal_color[i]
		out.thermal_color[i] = clamp(c, 0.0, 4.0)
	}
	if !(out.thermal_outline_threshold > 0.0 && out.thermal_outline_threshold <= 1.0) do out.thermal_outline_threshold = THERMAL_OUTLINE_THRESHOLD_DEFAULT
	if !(out.thermal_outline_thickness >= 0.0 && out.thermal_outline_thickness <= 8.0) do out.thermal_outline_thickness = THERMAL_OUTLINE_THICKNESS_DEFAULT
	if !(out.thermal_patrol_threshold >= 0.0 && out.thermal_patrol_threshold <= 1.0) do out.thermal_patrol_threshold = THERMAL_PATROL_THRESHOLD_DEFAULT
	if !(out.thermal_patrol_band > 0.0 && out.thermal_patrol_band <= 1.0) do out.thermal_patrol_band = THERMAL_PATROL_BAND_DEFAULT
	if !(out.thermal_fusion_blend >= 0.0 && out.thermal_fusion_blend <= 1.0) do out.thermal_fusion_blend = THERMAL_FUSION_BLEND_DEFAULT
	if !(out.thermal_gain > 0.0 && out.thermal_gain <= 100.0) do out.thermal_gain = THERMAL_GAIN_DEFAULT
	if !(out.thermal_misalignment >= 0.0 && out.thermal_misalignment <= 1.0) do out.thermal_misalignment = THERMAL_MISALIGNMENT_DEFAULT
	if !(out.thermal_misalignment_dir[0] >= -1.0 && out.thermal_misalignment_dir[0] <= 1.0) do out.thermal_misalignment_dir[0] = 0.8
	if !(out.thermal_misalignment_dir[1] >= -1.0 && out.thermal_misalignment_dir[1] <= 1.0) do out.thermal_misalignment_dir[1] = -0.6
	return out
}
