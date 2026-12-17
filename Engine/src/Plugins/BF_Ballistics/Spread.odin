// BF_Ballistics/Spread.odin
//
// Deterministic multi-shot spread patterns. Directions are generated once from
// `seed` and `count`, so the server and replay clients produce the same volley
// without replicating per-ray data.

package BF_Ballistics

import "core:math"

import Core "../../Core"
import mth "../../Core/BF_Math"

@(private)
ballistics_deg_to_rad :: #force_inline proc(deg: f32) -> f32 {
	return deg * (math.PI / 180.0)
}

@(private)
ballistics_mix64 :: proc(x: u64) -> u64 {
	z := x
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

@(private)
ballistics_hash_unit :: proc(seed: u64, index: u32, salt: u64) -> u64 {
	x := seed ~ (u64(index) * 0x9E3779B97F4A7C15) ~ salt
	return ballistics_mix64(x)
}

@(private)
ballistics_rand01 :: proc(seed: u64, index: u32, salt: u64) -> f64 {
	h := ballistics_hash_unit(seed, index, salt)
	return f64(h >> 11) / 9007199254740992.0
}

@(private)
ballistics_fract :: #force_inline proc(x: f64) -> f64 {
	return x - math.floor(x)
}

@(private)
ballistics_distribution_t :: proc(
	distribution: Core.Ballistics_Distribution,
	seed: u64,
	index, count: int,
	salt: u64,
) -> f32 {
	n := max(count, 1)
	switch distribution {
	case .Uniform:
		return f32((f64(index) + 0.5) / f64(n))
	case .Random:
		return f32(ballistics_rand01(seed, u32(index), salt))
	case .Gaussian:
		r1 := ballistics_rand01(seed, u32(index), salt + 1)
		r2 := ballistics_rand01(seed, u32(index), salt + 2)
		r3 := ballistics_rand01(seed, u32(index), salt + 3)
		t := 0.5 + (r1 + r2 + r3 - 1.5) * 0.25
		return f32(clamp(t, f64(0), f64(1)))
	case .Stratified:
		jitter := ballistics_rand01(seed, u32(index), salt)
		return f32(clamp((f64(index) + jitter) / f64(n), f64(0), f64(1)))
	}
	return 0.5
}

@(private)
ballistics_distribution_azimuth :: proc(
	distribution: Core.Ballistics_Distribution,
	seed: u64,
	index, count: int,
	salt: u64,
) -> f32 {
	switch distribution {
	case .Uniform:
		return f32(ballistics_fract(f64(index + 1) * 0.6180339887498949))
	case .Random:
		return f32(ballistics_rand01(seed, u32(index), salt))
	case .Gaussian:
		r1 := ballistics_rand01(seed, u32(index), salt + 11)
		r2 := ballistics_rand01(seed, u32(index), salt + 12)
		r3 := ballistics_rand01(seed, u32(index), salt + 13)
		t := 0.5 + (r1 + r2 + r3 - 1.5) * 0.25
		return f32(clamp(t, f64(0), f64(1)))
	case .Stratified:
		jitter := ballistics_rand01(seed, u32(index), salt)
		return f32(ballistics_fract((f64(index) + jitter) * 0.6180339887498949))
	}
	return 0.5
}

@(private)
ballistics_basis :: proc(forward: mth.Vec3) -> (right, up: mth.Vec3) {
	f := mth.vec3_norm(forward)
	reference := mth.Vec3{0, 1, 0}
	if abs(f.y) > 0.9 do reference = {1, 0, 0}
	right = mth.vec3_norm(mth.vec3_cross(reference, f))
	up = mth.vec3_norm(mth.vec3_cross(f, right))
	return
}

@(private)
ballistics_dir_from_polar :: proc(
	forward, right, up: mth.Vec3,
	polar_rad, azimuth_rad: f32,
) -> mth.Vec3 {
	sp := math.sin(polar_rad)
	cp := math.cos(polar_rad)
	ca := math.cos(azimuth_rad)
	sa := math.sin(azimuth_rad)
	out := mth.Vec3 {
		forward.x * cp + right.x * (sp * ca) + up.x * (sp * sa),
		forward.y * cp + right.y * (sp * ca) + up.y * (sp * sa),
		forward.z * cp + right.z * (sp * ca) + up.z * (sp * sa),
	}
	return mth.vec3_norm(out)
}

@(private)
ballistics_jitter_dir :: proc(dir: mth.Vec3, seed: u64, index: int, jitter_deg: f32) -> mth.Vec3 {
	if !(jitter_deg > 0) do return dir
	f := mth.vec3_norm(dir)
	right, up := ballistics_basis(f)
	u := ballistics_rand01(seed, u32(index), 0xA11CE1)
	v := ballistics_rand01(seed, u32(index), 0xA11CE2)
	jitter_rad := ballistics_deg_to_rad(jitter_deg)
	polar := jitter_rad * f32(math.sqrt(u))
	azimuth := 2 * math.PI * f32(v)
	// Perturb the existing forward vector inside its tangent cone.
	sp := math.sin(polar)
	cp := math.cos(polar)
	ca := math.cos(azimuth)
	sa := math.sin(azimuth)
	out := mth.Vec3 {
		f.x * cp + right.x * (sp * ca) + up.x * (sp * sa),
		f.y * cp + right.y * (sp * ca) + up.y * (sp * sa),
		f.z * cp + right.z * (sp * ca) + up.z * (sp * sa),
	}
	return mth.vec3_norm(out)
}

// ballistics_scatter_direction applies a deterministic angular scatter around
// `dir` (used for ricochet dispersion).
ballistics_scatter_direction :: proc(dir: mth.Vec3, seed: u64, salt: u32, scatter_deg: f32) -> mth.Vec3 {
	if !(scatter_deg > 0) do return dir
	f := mth.vec3_norm(dir)
	right, up := ballistics_basis(f)
	u := ballistics_rand01(seed, salt, 0x5CA77E1)
	v := ballistics_rand01(seed, salt, 0x5CA77E2)
	angle := ballistics_deg_to_rad(scatter_deg) * (f32(u) * 2 - 1)
	azimuth := 2 * math.PI * f32(v)
	// Rotate the direction around a random tangent axis.
	tangent := mth.Vec3 {
		right.x * math.cos(azimuth) + up.x * math.sin(azimuth),
		right.y * math.cos(azimuth) + up.y * math.sin(azimuth),
		right.z * math.cos(azimuth) + up.z * math.sin(azimuth),
	}
	rot_right := mth.vec3_norm(tangent)
	rot_up := mth.vec3_cross(f, rot_right)
	out := mth.Vec3 {
		f.x * math.cos(angle) + rot_up.x * math.sin(angle),
		f.y * math.cos(angle) + rot_up.y * math.sin(angle),
		f.z * math.cos(angle) + rot_up.z * math.sin(angle),
	}
	return mth.vec3_norm(out)
}

// ballistics_spread_generate fills `out` with `desc.count` deterministic
// directions around `base_direction` (see Core.Ballistics_Spread_Pattern).
ballistics_spread_generate :: proc(
	desc: Core.Ballistics_Spread_Desc,
	base_direction: mth.Vec3,
	out: [^]mth.Vec3,
	capacity: u32,
) -> u32 {
	if out == nil || capacity == 0 do return 0
	max_cap := min(int(capacity), Core.BALLISTICS_MAX_SPREAD_COUNT)
	if max_cap <= 0 do return 0

	forward := base_direction
	if mth.vec3_len(forward) <= 1e-6 {
		forward = desc.axis
		if mth.vec3_len(forward) <= 1e-6 do forward = {0, 0, 1}
	}
	forward = mth.vec3_norm(forward)
	roll := ballistics_deg_to_rad(desc.roll_deg)
	seed := desc.seed
	if seed == 0 do seed = 0x9E3779B97F4A7C15

	count := int(desc.count)
	if count <= 0 do count = 1
	switch desc.pattern {
	case .Single:
		count = 1
	case .Custom:
		c := int(desc.custom_count)
		if c <= 0 do return 0
		if int(desc.count) > 0 {
			count = min(int(desc.count), c)
		} else {
			count = c
		}
	case .Cone, .Circular, .Ring, .Hemisphere, .Sphere, .Grid, .Star:
	}
	count = clamp(count, 0, max_cap)
	if desc.pattern == .Custom && desc.custom_directions == nil do return 0

	right, up := ballistics_basis(forward)
	written := 0
	for i in 0 ..< count {
		dir: mth.Vec3
		switch desc.pattern {
		case .Single:
			dir = forward
		case .Cone:
			inner := clamp(desc.inner_angle_deg, 0, 180)
			outer := clamp(desc.outer_angle_deg, 0, 180)
			if outer < inner do outer = inner
			if outer <= 0 && inner <= 0 && desc.radius > 0 {
				outer = clamp(desc.radius, 0, 180)
			}
			t := ballistics_distribution_t(desc.distribution, seed, i, count, 0xC0DE1)
			polar := ballistics_deg_to_rad(inner + (outer - inner) * t)
			az := ballistics_distribution_azimuth(desc.distribution, seed, i, count, 0xC0DE2) *
				2 * math.PI + roll
			dir = ballistics_dir_from_polar(forward, right, up, polar, az)
		case .Circular, .Ring:
			angle := desc.outer_angle_deg
			if angle <= 0 do angle = desc.inner_angle_deg
			if angle <= 0 && desc.radius > 0 do angle = desc.radius
			if angle <= 0 do angle = 12
			angle = clamp(angle, 0, 180)
			az := 2 * math.PI * f32(i) / f32(count) + roll
			dir = ballistics_dir_from_polar(forward, right, up, ballistics_deg_to_rad(angle), az)
		case .Hemisphere:
			t := ballistics_distribution_t(desc.distribution, seed, i, count, 0x4E111)
			polar := math.acos(clamp(1 - t, f32(0), f32(1)))
			az := ballistics_distribution_azimuth(desc.distribution, seed, i, count, 0x4E112) *
				2 * math.PI + roll
			dir = ballistics_dir_from_polar(forward, right, up, polar, az)
		case .Sphere:
			t := ballistics_distribution_t(desc.distribution, seed, i, count, 0x5F1EE)
			polar := math.acos(clamp(1 - 2 * t, f32(-1), f32(1)))
			az := ballistics_distribution_azimuth(desc.distribution, seed, i, count, 0x5F1EF) *
				2 * math.PI + roll
			dir = ballistics_dir_from_polar(forward, right, up, polar, az)
		case .Grid:
			cols := int(math.ceil(math.sqrt(f32(count))))
			if cols < 1 do cols = 1
			rows := (count + cols - 1) / cols
			row := i / cols
			col := i % cols
			inner := clamp(desc.inner_angle_deg, 0, 180)
			outer := clamp(desc.outer_angle_deg, 0, 180)
			if outer < inner do outer = inner
			u := (f32(col) + 0.5) / f32(cols)
			v := (f32(row) + 0.5) / f32(rows)
			polar := ballistics_deg_to_rad(inner + (outer - inner) * u)
			span := max(outer, f32(10))
			az := ballistics_deg_to_rad((v - 0.5) * 2 * span) + roll
			dir = ballistics_dir_from_polar(forward, right, up, polar, az)
		case .Star:
			inner := desc.inner_angle_deg
			outer := desc.outer_angle_deg
			if outer <= 0 && desc.radius > 0 do outer = desc.radius
			if outer <= 0 do outer = 12
			if inner <= 0 do inner = outer * 0.5
			angle := (i % 2 == 0) ? outer : inner
			angle = clamp(angle, 0, 180)
			az := 2 * math.PI * f32(i) / f32(count) + roll
			dir = ballistics_dir_from_polar(forward, right, up, ballistics_deg_to_rad(angle), az)
		case .Custom:
			raw := desc.custom_directions[i]
			if mth.vec3_len(raw) <= 1e-6 {
				dir = forward
			} else {
				dir = mth.vec3_norm(raw)
			}
		}
		dir = ballistics_jitter_dir(dir, seed, i, desc.jitter_deg)
		out[written] = dir
		written += 1
	}
	return u32(written)
}
