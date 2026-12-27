// Engine/src/Shared/Optics_ABI/Scope.odin
//
// Auxiliary scope view configuration owned by the optics extension.
package Optics

import "core:math"

SCOPE_VIEW_MAX_DIMENSION :: u32(2048)

Renderer_Scope_Mode :: enum u8 {
	Off,
	Screen_Space,
	Auxiliary,
	Hybrid,
}

Renderer_Scope_Settings :: struct {
	mode:          Renderer_Scope_Mode,
	magnification: f32,
	// Apply the NVG tube transfer inside the scope image.
	nvg:           bool,
	// 0 selects the default for the magnification (256/384/512/768).
	resolution:    u32,
	// Screen-space lens mask in normalized window coordinates, aspect-corrected
	// like the NVG tube mask.
	lens_center:   [2]f32,
	lens_radius:   f32,
	lens_softness: f32,
	// 0 inherits the main camera near plane. A positive value clears
	// camera-mounted viewmodels from the auxiliary view.
	aux_near_plane: f32,
	// Optical lens effects applied to the scope overlay. The NVG path only
	// performs the image-intensifier transfer; lens distortion and the reticle
	// belong to the scope regardless of whether NVG is active inside it.
	lens_distortion:      f32,
	chromatic_aberration: f32,
	edge_blur:            f32,
	// Global optical defocus blur on the scope lens; 0 is sharp and 1 is
	// strongly out of focus.
	focus:                f32,
	// NVG depth-of-field focus plane in metres. 0 disables depth-dependent
	// focus; positive values blur samples whose scene depth differs from this
	// distance (thin-lens defocus in dioptre space).
	focus_distance:       f32,
	vignette:             f32,
	eye_relief:           f32,
	parallax:             f32,
	reticle_brightness:   f32,
	// Eye-box motion in lens space (x right, y up), used by the reticle parallax
	// and eye-relief shading so both respond to camera rotation and footsteps.
	motion:               [2]f32,
}

renderer_scope_settings_default :: proc() -> Renderer_Scope_Settings {
	return Renderer_Scope_Settings{
		mode           = .Off,
		magnification  = 1.0,
		nvg            = false,
		resolution     = 0,
		lens_center    = {0.5, 0.5},
		lens_radius    = 0.46,
		lens_softness  = 0.035,
		aux_near_plane = 0.0,
		lens_distortion      = 0.06,
		chromatic_aberration = 0.0012,
		edge_blur            = 0.002,
		focus                = 0.0,
		focus_distance       = 0.0,
		vignette             = 0.35,
		eye_relief           = 0.35,
		parallax             = 0.35,
		reticle_brightness   = 0.0,
		motion               = {0.0, 0.0},
	}
}

// scope_screen_source_uv maps a screen-space scope display UV to the main target
// UV it represents. The scope display spans 2 * lens_radius height units magnified
// by the optical zoom, so a display UV delta of d spans d * 2r / magn in height
// units, divided by the screen aspect in x.
scope_screen_source_uv :: proc(
	settings: Renderer_Scope_Settings,
	aspect: f32,
	uv: [2]f32,
) -> [2]f32 {
	r := max(settings.lens_radius, 0.01)
	mag := settings.magnification * (1.0 / max(2.0 * r, 0.01))
	inv_mag := 1.0 / max(mag, 1.0e-4)
	a := max(aspect, 1.0e-4)
	return {
		settings.lens_center[0] + (uv[0] - 0.5) * inv_mag / a,
		settings.lens_center[1] + (uv[1] - 0.5) * inv_mag,
	}
}

// scope_source_px_per_display_px converts display pixels to source target pixels
// for one scope pass. Auxiliary targets are already magnified and lens-centred;
// screen-space targets are the main scene magnified by the optical zoom.
scope_source_px_per_display_px :: proc(
	settings: Renderer_Scope_Settings,
	resolution: u32,
	render_h, swap_h: f32,
	aux: bool,
) -> f32 {
	r := max(settings.lens_radius, 0.01)
	if aux {
		return f32(max(resolution, 1)) / (2.0 * r * max(swap_h, 1.0))
	}
	return max(render_h, 1.0) / (max(settings.magnification, 1.0) * max(swap_h, 1.0))
}

// renderer_scope_settings_sanitize clamps hand-edited or UI-authored scope
// parameters and resolves resolution 0 to the magnification default.
renderer_scope_settings_sanitize :: proc(settings: Renderer_Scope_Settings) -> Renderer_Scope_Settings {
	s := settings
	if math.is_nan(s.magnification) || s.magnification < 1.0 do s.magnification = 1.0
	if s.magnification > 64.0 do s.magnification = 64.0

	res := s.resolution
	if res == 0 {
		switch {
		case s.magnification <= 2.0: res = 256
		case s.magnification <= 4.0: res = 384
		case s.magnification <= 6.0: res = 512
		case:                       res = 768
		}
	}
	s.resolution = clamp(res, 64, SCOPE_VIEW_MAX_DIMENSION)

	if math.is_nan(s.lens_radius) || s.lens_radius <= 0.0 do s.lens_radius = 0.46
	if s.lens_radius > 2.0 do s.lens_radius = 2.0
	if math.is_nan(s.lens_softness) || s.lens_softness <= 0.0 do s.lens_softness = 0.035
	for i in 0 ..< 2 {
		v := s.lens_center[i]
		if math.is_nan(v) || math.is_inf(v) do s.lens_center[i] = 0.5
	}
	if math.is_nan(s.aux_near_plane) || s.aux_near_plane < 0.0 do s.aux_near_plane = 0.0
	if !(s.lens_distortion >= -0.2 && s.lens_distortion <= 0.4) do s.lens_distortion = 0.0
	if !(s.chromatic_aberration >= 0.0 && s.chromatic_aberration <= 0.05) do s.chromatic_aberration = 0.0
	if !(s.edge_blur >= 0.0 && s.edge_blur <= 0.05) do s.edge_blur = 0.0
	if !(s.focus >= 0.0 && s.focus <= 1.0) do s.focus = 0.0
	if !(s.focus_distance >= 0.0 && s.focus_distance <= 10000.0) do s.focus_distance = 0.0
	if !(s.vignette >= 0.0 && s.vignette <= 1.0) do s.vignette = 0.0
	if !(s.eye_relief >= 0.0 && s.eye_relief <= 1.0) do s.eye_relief = 0.0
	if !(s.parallax >= 0.0 && s.parallax <= 1.0) do s.parallax = 0.0
	if !(s.reticle_brightness >= 0.0 && s.reticle_brightness <= 1.0) do s.reticle_brightness = 0.0
	for i in 0 ..< 2 {
		if math.is_nan(s.motion[i]) || math.is_inf(s.motion[i]) do s.motion[i] = 0.0
		s.motion[i] = clamp(s.motion[i], -2.0, 2.0)
	}
	return s
}
