// Engine/src/Core/sdk_nvg.odin
//
// NVG tube and thermal sensor reference data plus the post-process enums the
// renderer consumes. Presets are built-in reference points, not exhaustive
// model tables: a game can override any renderer field after applying one.
package Core

NVG_Phosphor :: enum u8 {
	P43_Green,
	P45_White,
	P20_Legacy,
	// White phosphor with the cool blue pigment some Gen 3 white tubes show.
	P45_Blue,
}

NVG_Tube_Preset :: enum u8 {
	Gen2_Plus,
	Gen3_Filmed,
	Gen3_Filmless,
	Gen3_White,
	PVS_504_Gen2_P20,
	Gen3_White_Blue,
	PVS_504_Gen3_Upgrade,
	Custom,
}

NVG_Tube_Spec :: struct {
	name:                  string,
	phosphor:              NVG_Phosphor,
	gain:                  f32,
	snr:                   f32,
	resolution_lp:         f32,
	ebi_lux:               f32,
	fom:                   u32,
	output_max:            f32,
	autogate_knee:         f32,
	decay_ms:              f32, // Fast component time to 10% phosphor afterglow.
	decay_slow_ms:         f32, // Slow phosphor tail time to 10% afterglow; 0 disables.
	decay_slow_mix:        f32, // Fraction of afterglow carried by the slow tail [0, 1].
	ion_strike_sensitivity: f32,
	dc_input_max:          f32,
	d_min:                 f32,
	tau_attack:            f32,
	tau_release:           f32,
	autogate_enabled:      bool,
	gate_flicker:          f32,
	flicker_hz:            f32,
	gate_hunting:          f32,
	bright_threshold:      f32,
	blackout_strength:     f32,
	halo_strength:         f32,
	fixed_pattern:         f32,
	grain_size:            f32,
	blemish_strength:     f32,
}

// Reference values for the common image-intensifier generations. `Custom`
// returns the Gen 3 filmed baseline and is skipped by nvg_apply_tube_preset.
nvg_tube_spec :: proc(preset: NVG_Tube_Preset) -> NVG_Tube_Spec {
	switch preset {
	case .Gen2_Plus:
		return NVG_Tube_Spec {
			name = "Gen 2+ (Photonis class)", phosphor = .P43_Green,
			gain = 25000.0, snr = 22.0, resolution_lp = 56.0, ebi_lux = 5.0e-11,
			fom = 1100, output_max = 2200.0, autogate_knee = 0.80, decay_ms = 3.0,
			ion_strike_sensitivity = 0.10, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.010, tau_release = 0.100,
			autogate_enabled = false, gate_flicker = 0.02, flicker_hz = 0.0,
			gate_hunting = 0.05, bright_threshold = 0.85, blackout_strength = 0.30,
			halo_strength = 0.55, fixed_pattern = 0.40, grain_size = 1.25,
			blemish_strength = 0.32,
		}
	case .Gen3_Filmed:
		return NVG_Tube_Spec {
			name = "Gen 3 filmed (MX-11769 class)", phosphor = .P43_Green,
			gain = 60000.0, snr = 26.5, resolution_lp = 68.0, ebi_lux = 2.5e-11,
			fom = 1800, output_max = 2500.0, autogate_knee = 0.80, decay_ms = 3.0,
			ion_strike_sensitivity = 0.35, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.010, tau_release = 0.100,
			autogate_enabled = true, gate_flicker = 0.05, flicker_hz = 18.0,
			gate_hunting = 0.12, bright_threshold = 0.85, blackout_strength = 0.75,
			halo_strength = 0.35, fixed_pattern = 0.35, grain_size = 1.0,
			blemish_strength = 0.22,
		}
	case .Gen3_Filmless:
		return NVG_Tube_Spec {
			name = "Gen 3 filmless (ITT 272692-35 class)", phosphor = .P43_Green,
			gain = 65000.0, snr = 30.5, resolution_lp = 72.0, ebi_lux = 2.5e-11,
			fom = 2400, output_max = 2500.0, autogate_knee = 0.80, decay_ms = 3.0,
			ion_strike_sensitivity = 0.80, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.010, tau_release = 0.100,
			autogate_enabled = true, gate_flicker = 0.07, flicker_hz = 22.0,
			gate_hunting = 0.16, bright_threshold = 0.85, blackout_strength = 0.80,
			halo_strength = 0.30, fixed_pattern = 0.30, grain_size = 0.9,
			blemish_strength = 0.12,
		}
	case .Gen3_White:
		return NVG_Tube_Spec {
			name = "Gen 3 white phosphor (AN/PVS-31C class)", phosphor = .P45_White,
			gain = 55000.0, snr = 29.0, resolution_lp = 68.0, ebi_lux = 2.5e-11,
			fom = 2376, output_max = 1500.0, autogate_knee = 0.80, decay_ms = 3.0,
			ion_strike_sensitivity = 0.70, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.010, tau_release = 0.100,
			autogate_enabled = true, gate_flicker = 0.04, flicker_hz = 16.0,
			gate_hunting = 0.10, bright_threshold = 0.85, blackout_strength = 0.75,
			halo_strength = 0.32, fixed_pattern = 0.30, grain_size = 0.95,
			blemish_strength = 0.15,
		}
	case .Gen3_White_Blue:
		return NVG_Tube_Spec {
			name = "Gen 3 white phosphor, blue pigment (PVS-31C class)", phosphor = .P45_Blue,
			gain = 55000.0, snr = 29.0, resolution_lp = 68.0, ebi_lux = 2.5e-11,
			fom = 2376, output_max = 1500.0, autogate_knee = 0.80, decay_ms = 3.0,
			ion_strike_sensitivity = 0.70, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.010, tau_release = 0.100,
			autogate_enabled = true, gate_flicker = 0.04, flicker_hz = 16.0,
			gate_hunting = 0.10, bright_threshold = 0.85, blackout_strength = 0.75,
			halo_strength = 0.32, fixed_pattern = 0.30, grain_size = 0.95,
			blemish_strength = 0.15,
		}
	case .PVS_504_Gen2_P20:
		return NVG_Tube_Spec {
			name = "PVS-504 Gen 2 P20 (original)", phosphor = .P20_Legacy,
			gain = 20000.0, snr = 17.5, resolution_lp = 38.0, ebi_lux = 1.0e-10,
			fom = 0, output_max = 1800.0, autogate_knee = 0.75,
			decay_ms = 12.0, decay_slow_ms = 120.0, decay_slow_mix = 0.35,
			ion_strike_sensitivity = 0.15, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.012, tau_release = 0.120,
			autogate_enabled = false, gate_flicker = 0.015, flicker_hz = 0.0,
			gate_hunting = 0.05, bright_threshold = 0.85, blackout_strength = 0.0,
			halo_strength = 1.0, fixed_pattern = 0.50, grain_size = 1.6,
			blemish_strength = 0.45,
		}
	case .PVS_504_Gen3_Upgrade:
		return NVG_Tube_Spec {
			name = "PVS-504 Gen 3 upgrade (hypothetical)", phosphor = .P43_Green,
			gain = 60000.0, snr = 26.5, resolution_lp = 68.0, ebi_lux = 2.5e-11,
			fom = 1800, output_max = 2500.0, autogate_knee = 0.80, decay_ms = 3.0,
			decay_slow_ms = 0.0, decay_slow_mix = 0.0,
			ion_strike_sensitivity = 0.35, dc_input_max = 5.0e-3, d_min = 0.001,
			tau_attack = 0.010, tau_release = 0.100,
			// Original non-gated housing/electronics; the upgraded tube only
			// changes the intensifier characteristics.
			autogate_enabled = false, gate_flicker = 0.02, flicker_hz = 0.0,
			gate_hunting = 0.05, bright_threshold = 0.85, blackout_strength = 0.0,
			halo_strength = 0.45, fixed_pattern = 0.35, grain_size = 1.0,
			blemish_strength = 0.22,
		}
	case .Custom:
		return nvg_tube_spec(.Gen3_Filmed)
	}
	return nvg_tube_spec(.Gen3_Filmed)
}

// nvg_apply_tube_preset copies a tube's renderer-facing parameters into the
// post settings. It leaves enable flags and the anti-gamma guard untouched.
nvg_apply_tube_preset :: proc(settings: ^Renderer_Post_Settings, preset: NVG_Tube_Preset) {
	if settings == nil do return
	if preset == .Custom {
		settings.nvg_preset = .Custom
		return
	}
	spec := nvg_tube_spec(preset)
	settings.nvg_preset = preset
	settings.nvg_phosphor = spec.phosphor
	settings.nvg_gain = spec.gain
	// Preset gain is the reference point for high-gain scintillation noise.
	settings.nvg_gain_nominal = spec.gain
	settings.nvg_snr = spec.snr
	settings.nvg_ebi_lux = spec.ebi_lux
	settings.nvg_output_max = spec.output_max
	settings.nvg_autogate_knee = spec.autogate_knee
	settings.nvg_dc_input_max = spec.dc_input_max
	settings.nvg_d_min = spec.d_min
	settings.nvg_tau_attack = spec.tau_attack
	settings.nvg_tau_release = spec.tau_release
	settings.nvg_resolution_lp = spec.resolution_lp
	settings.nvg_decay_ms = spec.decay_ms
	settings.nvg_decay_slow_ms = spec.decay_slow_ms
	settings.nvg_decay_slow_mix = spec.decay_slow_mix
	settings.nvg_ion_strike_sensitivity = spec.ion_strike_sensitivity
	settings.nvg_autogate_enabled = spec.autogate_enabled
	settings.nvg_gate_flicker = spec.gate_flicker
	settings.nvg_flicker_hz = spec.flicker_hz
	settings.nvg_gate_hunting = spec.gate_hunting
	settings.nvg_bright_threshold = spec.bright_threshold
	settings.nvg_blackout_strength = spec.blackout_strength
	settings.nvg_halo_strength = spec.halo_strength
	settings.nvg_fixed_pattern = spec.fixed_pattern
	settings.nvg_grain_size = spec.grain_size
	settings.nvg_blemish_strength = spec.blemish_strength
}

Thermal_Sensor_Preset :: enum u8 {
	COTI,
	ECOTI,
	ENVG_B,
	PSQ_42,
}

Thermal_Sensor_Spec :: struct {
	name:             string,
	resolution_w:     u32,
	resolution_h:     u32,
	pixel_pitch_um:   f32,
	frame_rate_hz:    f32,
	fov_deg:          f32,
	detection_range_m: f32,
}

thermal_sensor_spec :: proc(preset: Thermal_Sensor_Preset) -> Thermal_Sensor_Spec {
	switch preset {
	case .COTI:
		return Thermal_Sensor_Spec {
			name = "COTI (AN/PAS-29A)", resolution_w = 320, resolution_h = 240,
			pixel_pitch_um = 30.0, frame_rate_hz = 30.0, fov_deg = 20.0,
			detection_range_m = 500.0,
		}
	case .ECOTI:
		return Thermal_Sensor_Spec {
			name = "ECOTI (AN/PAS-29B)", resolution_w = 640, resolution_h = 480,
			pixel_pitch_um = 12.0, frame_rate_hz = 60.0, fov_deg = 30.0,
			detection_range_m = 1500.0,
		}
	case .ENVG_B:
		return Thermal_Sensor_Spec {
			name = "ENVG-B thermal channel", resolution_w = 640, resolution_h = 480,
			pixel_pitch_um = 12.0, frame_rate_hz = 60.0, fov_deg = 40.0,
			detection_range_m = 1500.0,
		}
	case .PSQ_42:
		return Thermal_Sensor_Spec {
			name = "AN/PSQ-42", resolution_w = 640, resolution_h = 512,
			pixel_pitch_um = 10.0, frame_rate_hz = 60.0, fov_deg = 40.0,
			detection_range_m = 1500.0,
		}
	}
	return thermal_sensor_spec(.ECOTI)
}

Thermal_Overlay_Mode :: enum u8 {
	Off,
	Full_Thermal,
	Patrol,
	Outline,
}

Thermal_Polarity :: enum u8 {
	White_Hot,
	Black_Hot,
}
