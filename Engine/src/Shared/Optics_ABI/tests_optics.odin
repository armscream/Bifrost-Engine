// Engine/src/Shared/Optics_ABI/tests_optics.odin
//
// CPU-only optics ABI tests: presets, defaults and sanitisation shared by the
// runtime optics extension and game/editor UI.
package Optics

import "core:testing"

@(test)
optics_presets_and_thermal_settings_sanitize :: proc(t: ^testing.T) {
	def := optics_post_settings_default()
	testing.expect_value(t, def.nvg_phosphor, NVG_PHOSPHOR_DEFAULT)
	testing.expect_value(t, def.thermal_mode, THERMAL_MODE_DEFAULT)
	testing.expect_value(t, def.nvg_output_max, NVG_OUTPUT_MAX_DEFAULT)

	settings: Optics_Post_Settings
	nvg_apply_tube_preset(&settings, .Gen3_White)
	testing.expect_value(t, settings.nvg_phosphor, NVG_Phosphor.P45_White)
	testing.expect_value(t, settings.nvg_output_max, f32(1500.0))
	testing.expect_value(t, settings.nvg_resolution_lp, f32(68.0))
	testing.expect_value(t, settings.nvg_decay_ms, f32(3.0))
	testing.expect_value(t, settings.nvg_ion_strike_sensitivity, f32(0.70))
	testing.expect_value(t, settings.nvg_gain_nominal, f32(55000.0))
	testing.expect_value(t, nvg_tube_spec(.PVS_504_Gen2_P20).phosphor, NVG_Phosphor.P20_Legacy)
	testing.expect_value(t, nvg_tube_spec(.PVS_504_Gen2_P20).decay_slow_ms, f32(120.0))
	testing.expect_value(t, nvg_tube_spec(.PVS_504_Gen3_Upgrade).phosphor, NVG_Phosphor.P43_Green)
	testing.expect(
		t,
		nvg_tube_spec(.Gen3_Filmless).blemish_strength <
		nvg_tube_spec(.Gen3_Filmed).blemish_strength &&
		nvg_tube_spec(.Gen3_Filmed).blemish_strength <
		nvg_tube_spec(.PVS_504_Gen2_P20).blemish_strength,
	)
	testing.expect_value(t, thermal_sensor_spec(.ECOTI).resolution_w, u32(640))

	out := optics_post_settings_sanitize(Optics_Post_Settings {
		nvg_gain = -1.0,
		nvg_gain_nominal = -1.0,
		nvg_snr = 0.0,
		nvg_autogate_knee = 2.0,
		nvg_resolution_lp = -1.0,
		nvg_decay_ms = -1.0,
		nvg_decay_slow_ms = -1.0,
		nvg_decay_slow_mix = 2.0,
		nvg_ion_strike_sensitivity = 2.0,
		nvg_gate_flicker = 3.0,
		nvg_tube_mask_radius = -1.0,
		nvg_eye_adapt_seconds = -1.0,
		nvg_afterimage_strength = 5.0,
		nvg_phosphor = NVG_Phosphor(9),
		thermal_mode = Thermal_Overlay_Mode(9),
		thermal_polarity = Thermal_Polarity(9),
		thermal_rect = {-1.0, -1.0, -1.0, -1.0},
		thermal_outline_threshold = -2.0,
		thermal_fusion_blend = 3.0,
		thermal_misalignment = -1.0,
	})
	testing.expect_value(t, out.nvg_gain, NVG_GAIN_DEFAULT)
	testing.expect_value(t, out.nvg_gain_nominal, NVG_GAIN_NOMINAL_DEFAULT)
	testing.expect_value(t, out.nvg_snr, NVG_SNR_DEFAULT)
	testing.expect_value(t, out.nvg_autogate_knee, NVG_AUTOGATE_KNEE_DEFAULT)
	testing.expect_value(t, out.nvg_resolution_lp, NVG_RESOLUTION_LP_DEFAULT)
	testing.expect_value(t, out.nvg_decay_ms, NVG_DECAY_MS_DEFAULT)
	testing.expect_value(t, out.nvg_decay_slow_ms, NVG_DECAY_SLOW_MS_DEFAULT)
	testing.expect_value(t, out.nvg_decay_slow_mix, NVG_DECAY_SLOW_MIX_DEFAULT)
	testing.expect_value(t, out.nvg_ion_strike_sensitivity, NVG_ION_STRIKE_SENSITIVITY_DEFAULT)
	testing.expect_value(t, out.nvg_gate_flicker, NVG_GATE_FLICKER_DEFAULT)
	testing.expect_value(t, out.nvg_tube_mask_radius, NVG_TUBE_MASK_RADIUS_DEFAULT)
	testing.expect_value(t, out.nvg_eye_adapt_seconds, NVG_EYE_ADAPT_SECONDS_DEFAULT)
	testing.expect_value(t, out.nvg_afterimage_strength, NVG_AFTERIMAGE_STRENGTH_DEFAULT)
	testing.expect_value(t, out.nvg_phosphor, NVG_PHOSPHOR_DEFAULT)
	testing.expect_value(t, out.thermal_mode, THERMAL_MODE_DEFAULT)
	testing.expect_value(t, out.thermal_polarity, THERMAL_POLARITY_DEFAULT)
	testing.expect_value(t, out.thermal_rect, THERMAL_RECT_DEFAULT)
	testing.expect_value(t, out.thermal_outline_threshold, THERMAL_OUTLINE_THRESHOLD_DEFAULT)
	testing.expect_value(t, out.thermal_fusion_blend, THERMAL_FUSION_BLEND_DEFAULT)
	testing.expect_value(t, out.thermal_misalignment, THERMAL_MISALIGNMENT_DEFAULT)
}

@(test)
optics_anti_gamma_sanitize_guards_range :: proc(t: ^testing.T) {
	out := optics_post_settings_sanitize(Optics_Post_Settings {
		anti_gamma_black_floor = -1.0,
		anti_gamma_noise_strength = 5.0,
		anti_gamma_noise_knee = -1.0,
	})
	testing.expect_value(t, out.anti_gamma_black_floor, ANTI_GAMMA_BLACK_FLOOR_DEFAULT)
	testing.expect_value(t, out.anti_gamma_noise_strength, f32(1.0))
	testing.expect_value(t, out.anti_gamma_noise_knee, ANTI_GAMMA_NOISE_KNEE_DEFAULT)
}
