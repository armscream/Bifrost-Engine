// Engine/src/Core/sdk_scope.odin
//
// Auxiliary scope view configuration. The renderer exposes it through the
// renderer service so games and editor panels can drive optics live.
package Core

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
