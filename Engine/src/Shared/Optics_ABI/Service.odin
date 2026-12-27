// Engine/src/Shared/Optics_ABI/Service.odin
//
// Optics extension service contract. The runtime BF_GPU_Optics extension
// registers this ABI in the engine Service_Registry; projects and editor
// extensions resolve it without importing the implementation package.
package Optics

import Core "../../Core"

OPTICS_SERVICE_NAME :: "Optics.Service"

// Display-referred optics post look. Kept separate from the renderer's
// generic post settings so BF_GPU carries no NVG/thermal vocabulary.
Optics_Post_Settings :: struct {
	anti_gamma_black_floor:    f32,
	anti_gamma_noise_strength: f32,
	anti_gamma_noise_knee:     f32,
	nvg_overlay:               bool,
	nvg_preset:                NVG_Tube_Preset,
	nvg_phosphor:              NVG_Phosphor,
	nvg_gain:                  f32,
	nvg_gain_nominal:          f32,
	nvg_snr:                   f32,
	nvg_ebi_lux:               f32,
	nvg_black_floor:           f32,
	nvg_output_max:            f32,
	nvg_autogate_knee:         f32,
	nvg_input_scale:           f32,
	nvg_dc_input_max:          f32,
	nvg_d_min:                 f32,
	nvg_tau_attack:            f32,
	nvg_tau_release:           f32,
	nvg_gate_noise:            f32,
	nvg_resolution_lp:         f32,
	nvg_decay_ms:              f32,
	nvg_decay_slow_ms:         f32,
	nvg_decay_slow_mix:        f32,
	nvg_ion_strike_sensitivity: f32,
	nvg_autogate_enabled:      bool,
	nvg_gate_flicker:          f32,
	nvg_flicker_hz:            f32,
	nvg_gate_hunting:          f32,
	nvg_bright_threshold:      f32,
	nvg_blackout_strength:     f32,
	nvg_halo_strength:         f32,
	nvg_fixed_pattern:         f32,
	nvg_grain_size:            f32,
	nvg_blemish_strength:      f32,
	nvg_tube_mask_radius:      f32,
	nvg_tube_mask_softness:    f32,
	nvg_eye_adapt_seconds:     f32,
	nvg_outside_darken:        f32,
	nvg_afterimage_strength:   f32,

	thermal_mode:              Thermal_Overlay_Mode,
	thermal_polarity:          Thermal_Polarity,
	thermal_sensor:            Thermal_Sensor_Preset,
	// Crops the thermal field of view relative to the host view (1 keeps the
	// host FOV; smaller values zoom the sensor toward its optical axis).
	thermal_fov_scale:         f32,
	thermal_rect_enabled:      bool,
	thermal_rect:              [4]f32,
	thermal_color:             [3]f32,
	thermal_outline_threshold: f32,
	thermal_outline_thickness: f32,
	thermal_patrol_threshold:  f32,
	thermal_patrol_band:       f32,
	thermal_fusion_blend:      f32,
	thermal_gain:              f32,
	thermal_misalignment:      f32,
	thermal_misalignment_dir:  [2]f32,
	thermal_sensor_noise:      f32,
	thermal_column_noise:      f32,
	thermal_dead_pixels:       f32,
	thermal_nuc_interval:      f32,
	thermal_nuc_flash:         f32,
	// Microbolometer temporal integration time constant (seconds) and hysteresis
	// deadband (normalized temperature). 0 disables each stage.
	thermal_integration:       f32,
	thermal_hysteresis:        f32,
	// World-space plane masks that clip the NVG/thermal/scope output.
	masks:                     [OPTICS_MAX_PLANES]Optics_Plane_Mask,
}

Optics_Service_ABI :: struct {
	instance:                    rawptr,
	destroy:                     proc(instance: rawptr),
	post_settings:               proc(out: ^Optics_Post_Settings),
	set_post_settings:           proc(settings: ^Optics_Post_Settings),
	scope_settings:              proc(out: ^Renderer_Scope_Settings),
	set_scope_settings:          proc(settings: ^Renderer_Scope_Settings),
	set_terrain_shader_source:   proc(source: [^]u8, len: u32) -> bool,
}

optics_service_from_registry :: proc(reg: ^Core.Service_Registry) -> ^Optics_Service_ABI {
	if reg == nil do return nil
	handle, found := Core.service_find(reg, OPTICS_SERVICE_NAME)
	if !found do return nil
	return cast(^Optics_Service_ABI)Core.service_get(reg, handle)
}

// Null-terminated helper for DLL callers that only have a cstring.
optics_pointer_string :: proc(data: [^]u8, len: u32) -> string {
	if data == nil || len == 0 do return ""
	return string(data[:len])
}