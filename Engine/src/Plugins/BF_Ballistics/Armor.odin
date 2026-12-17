// BF_Ballistics/Armor.odin
//
// Approximate armor/RHA resolution: penetration capacity from the projectile
// profile, effective RHA from the .barmor material (obliquity, overmatch,
// normalization, softness, hardness) and deterministic ricochet thresholds.

package BF_Ballistics

import "core:math"

import Core "../../Core"
import mth "../../Core/BF_Math"

@(private)
ballistics_dot :: #force_inline proc(a, b: mth.Vec3) -> f32 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

ballistics_energy :: #force_inline proc(mass, speed: f32) -> f32 {
	return 0.5 * mass * speed * speed
}

// ballistics_penetration_capacity_mm returns the RHA penetration capability
// of `profile` at `speed` (m/s). A valid profile curve maps speed -> RHA mm;
// otherwise the penetration model supplies an analytic approximation.
ballistics_penetration_capacity_mm :: proc(
	profile: ^Core.Ballistics_Projectile_Profile,
	material: ^Core.Ballistics_Material,
	speed: f32,
) -> f32 {
	_ = material
	if profile == nil do return 0
	spd := max(speed, f32(0))
	if profile.penetration_curve != Core.BALLISTICS_CURVE_NONE {
		if value, ok := ballistics_curve_sample_locked(profile.penetration_curve, spd); ok {
			return max(value, f32(0))
		}
	}
	caliber := max(profile.caliber_mm, f32(0))
	switch profile.penetration_model {
	case .Approximate_RHA, .Custom_Curve:
		return caliber * (spd / 1000.0) * 2.5
	case .Long_Rod:
		muzzle := max(profile.muzzle_velocity, f32(1))
		boost := 1.0 + clamp(spd / muzzle, f32(0), f32(2))
		return caliber * (spd / 1000.0) * 2.5 * boost
	case .Chemical:
		return caliber * 5.0
	}
	return caliber * (spd / 1000.0) * 2.5
}

// ballistics_material_critical_angle returns the ricochet critical angle in
// degrees. A valid critical-angle curve is sampled at impact speed.
ballistics_material_critical_angle :: proc(
	material: ^Core.Ballistics_Material,
	speed: f32,
) -> f32 {
	if material == nil do return 70
	if material.ricochet_angle_curve != Core.BALLISTICS_CURVE_NONE {
		if value, ok := ballistics_curve_sample_locked(material.ricochet_angle_curve, max(speed, f32(0))); ok {
			return clamp(value, f32(0), f32(89.5))
		}
	}
	return clamp(material.critical_angle_deg, f32(0), f32(89.5))
}

// ballistics_effective_rha_mm converts a line-of-sight penetration path into
// effective RHA millimetres using the material record.
ballistics_effective_rha_mm :: proc(
	profile: ^Core.Ballistics_Projectile_Profile,
	material: ^Core.Ballistics_Material,
	speed: f32,
	line_of_sight_mm: f32,
	angle_cos: f32,
) -> (effective_mm: f32) {
	if profile == nil || material == nil do return 0
	los := max(line_of_sight_mm, f32(0))
	cos_eff := clamp(angle_cos, f32(0), f32(1))
	if profile.penetration_model == .Chemical do cos_eff = 1
	normal_mm := los * cos_eff
	effective_mm = normal_mm * max(material.rha_per_mm, f32(0))
	effective_mm *= clamp(material.hardness, f32(0.25), f32(4.0))

	// Overmatch: a caliber much larger than the effective plate resists less.
	if material.overmatch > 0 && profile.caliber_mm > effective_mm * material.overmatch {
		effective_mm *= clamp(material.normalization, f32(0.1), f32(1.0))
	}
	// Softness eases penetration (mud, sand, snow).
	effective_mm *= clamp(1.0 - material.softness * 0.5, f32(0.05), f32(1.0))
	// Optional material penetration curve scales effective RHA at impact speed.
	if material.penetration_curve != Core.BALLISTICS_CURVE_NONE {
		if mod, ok := ballistics_curve_sample_locked(material.penetration_curve, max(speed, f32(0))); ok {
			if mod > 0 do effective_mm *= mod
		}
	}
	return max(effective_mm, f32(0))
}

// ballistics_ray_aabb_chord_m returns the line-of-sight chord length through an
// AABB for an infinite line along `dir` through `origin`, in metres.
ballistics_ray_aabb_chord_m :: proc(
	aabb: mth.AABB, origin, dir: mth.Vec3,
) -> f32 {
	tmin := f32(-1e30)
	tmax := f32(1e30)
	for axis in 0 ..< 3 {
		o := origin[axis]
		d := dir[axis]
		lo := aabb.min[axis]
		hi := aabb.max[axis]
		if abs(d) <= 1e-6 {
			if o < lo || o > hi do return 0
			continue
		}
		t1 := (lo - o) / d
		t2 := (hi - o) / d
		if t1 > t2 do t1, t2 = t2, t1
		if t1 > tmin do tmin = t1
		if t2 < tmax do tmax = t2
		if tmax <= tmin do return 0
	}
	return max(tmax - tmin, f32(0))
}

ballistics_body_chord_m :: proc(body: Core.Physics_Body_Handle, origin, dir: mth.Vec3) -> f32 {
	if body == Core.PHYSICS_BODY_HANDLE_INVALID do return 0
	aabb, ok := Core.engine_physics_body_aabb(body)
	if !ok do return 0
	return ballistics_ray_aabb_chord_m(aabb, origin, dir)
}

ballistics_reflect :: proc(dir, normal: mth.Vec3) -> mth.Vec3 {
	n := mth.vec3_norm(normal)
	d := ballistics_dot(dir, n)
	out := mth.Vec3 {
		dir.x - n.x * 2 * d,
		dir.y - n.y * 2 * d,
		dir.z - n.z * 2 * d,
	}
	if mth.vec3_len(out) <= 1e-6 do return dir
	return mth.vec3_norm(out)
}
