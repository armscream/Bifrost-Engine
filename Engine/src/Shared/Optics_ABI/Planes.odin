// Engine/src/Shared/Optics_ABI/Planes.odin
//
// Plane-attached optics masks. A mask is a world-space rectangle (with either a
// circular tube aperture or the full quad) that clips the NVG, thermal and scope
// outputs. The runtime projects the plane through the main camera, so the optic
// image appears where the plane is in the world (PiP without an auxiliary camera
// when the scope samples the main HDR).
package Optics

import "core:math"

OPTICS_MAX_PLANES :: 8

Optics_Plane_Shape :: enum u8 {
	Circle,
	Quad,
}

Optics_Plane_Mask :: struct {
	enabled:     bool,
	// Outputs clipped to this plane. A plane with no role set clips all three.
	nvg:         bool,
	thermal:     bool,
	scope:       bool,
	shape:       Optics_Plane_Shape,
	// World-space plane frame. `right`/`up` are unit axes; `center` is midpoint.
	center:      [3]f32,
	right:       [3]f32,
	up:          [3]f32,
	half_width:  f32,
	half_height: f32,
	// Feather width in local plane units (0 = hard edge, 0.5 = full falloff).
	softness:    f32,
}

optics_plane_mask_default :: proc() -> Optics_Plane_Mask {
	return Optics_Plane_Mask {
		shape      = .Circle,
		center     = {0, 0, 0},
		right      = {1, 0, 0},
		up         = {0, 1, 0},
		half_width = 0.5,
		half_height = 0.5,
		softness   = 0.06,
	}
}

@(private)
plane_dot3 :: proc(a, b: [3]f32) -> f32 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

@(private)
plane_vec_len :: proc(a: [3]f32) -> f32 {
	return math.sqrt(plane_dot3(a, a))
}

@(private)
plane_vec_normalize :: proc(a: [3]f32, fallback: [3]f32) -> [3]f32 {
	l := plane_vec_len(a)
	if !(l > 1.0e-5) || math.is_nan(l) || math.is_inf(l) do return fallback
	return {a[0] / l, a[1] / l, a[2] / l}
}

// optics_plane_mask_sanitize clamps a mask and rebuilds an orthonormal basis so
// the shader can intersect it without degenerate divisions.
optics_plane_mask_sanitize :: proc(m: Optics_Plane_Mask) -> Optics_Plane_Mask {
	out := m
	switch out.shape {
	case .Circle, .Quad:
	case:
		out.shape = .Circle
	}
	if !out.enabled do return out
	right := plane_vec_normalize(out.right, {1, 0, 0})
	up := out.up
	// Re-orthogonalize up against right.
	up = {
		up[0] - right[0] * plane_dot3(right, up),
		up[1] - right[1] * plane_dot3(right, up),
		up[2] - right[2] * plane_dot3(right, up),
	}
	if plane_vec_len(up) < 1.0e-4 {
		fallback: [3]f32 = {0, 1, 0}
		if math.abs(right[1]) > 0.99 do fallback = {0, 0, 1}
		cross := [3]f32{
			right[1] * fallback[2] - right[2] * fallback[1],
			right[2] * fallback[0] - right[0] * fallback[2],
			right[0] * fallback[1] - right[1] * fallback[0],
		}
		up = plane_vec_normalize(cross, {0, 1, 0})
	} else {
		up = plane_vec_normalize(up, {0, 1, 0})
	}
	out.right = right
	out.up = up
	for i in 0 ..< 3 {
		v := out.center[i]
		if math.is_nan(v) || math.is_inf(v) do out.center[i] = 0.0
	}
	if !(out.half_width > 1.0e-4) || math.is_nan(out.half_width) || math.is_inf(out.half_width) {
		out.half_width = 0.5
	}
	if !(out.half_height > 1.0e-4) || math.is_nan(out.half_height) || math.is_inf(out.half_height) {
		out.half_height = 0.5
	}
	out.half_width = clamp(out.half_width, 0.001, 10000.0)
	out.half_height = clamp(out.half_height, 0.001, 10000.0)
	if !(out.softness >= 0.0) || math.is_nan(out.softness) || math.is_inf(out.softness) {
		out.softness = 0.06
	}
	out.softness = clamp(out.softness, 0.0, 0.5)
	if !out.nvg && !out.thermal && !out.scope {
		out.nvg = true
		out.thermal = true
		out.scope = true
	}
	return out
}
