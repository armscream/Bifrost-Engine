// Deterministic hashing and per-stream RNG for foliage generation. Every value
// derives from the species seed, generator version and a local stream/parent
// identity so changing an unrelated parameter does not reshuffle IDs.
package BF_Foliage

import "core:math"

foliage_hash64 :: proc(value: u64) -> u64 {
	x := value
	x = (x ~ (x >> 30)) * 0xBF58_476D_1CE4_E5B9
	x = (x ~ (x >> 27)) * 0x94D0_49BB_1331_11EB
	return x ~ (x >> 31)
}

foliage_hash_combine :: proc(a, b: u64) -> u64 {
	return foliage_hash64(a ~ (b + 0x9E37_79B9_7F4A_7C15 + (a << 6) + (a >> 2)))
}

Foliage_RNG :: struct {
	state: u64,
}

foliage_rng_init :: proc(seed: u64, version: u32, stream, parent: u64) -> Foliage_RNG {
	h := foliage_hash_combine(seed, u64(version))
	h = foliage_hash_combine(h, stream)
	h = foliage_hash_combine(h, parent)
	return Foliage_RNG{state = h ~ 0xA5A5_5A5A_C3C3_3C3C}
}

foliage_rng_next :: proc(rng: ^Foliage_RNG) -> u64 {
	rng.state += 0x9E37_79B9_7F4A_7C15
	return foliage_hash64(rng.state)
}

foliage_rng_unit :: proc(rng: ^Foliage_RNG) -> f32 {
	return f32(foliage_rng_next(rng) >> 40) / 16_777_216.0
}

foliage_rng_range :: proc(rng: ^Foliage_RNG, lo, hi: f32) -> f32 {
	return lo + (hi - lo) * foliage_rng_unit(rng)
}

foliage_rng_signed :: proc(rng: ^Foliage_RNG) -> f32 {
	return foliage_rng_unit(rng) * 2.0 - 1.0
}

foliage_stable_id :: proc(
	seed: u64,
	version: u32,
	stream: u64,
	parent: u64,
	index: u32,
) -> u64 {
	h := foliage_hash_combine(seed, u64(version))
	h = foliage_hash_combine(h, stream)
	h = foliage_hash_combine(h, parent)
	h = foliage_hash_combine(h, u64(index))
	if h == 0 do return 1
	return h
}

foliage_vec_dot :: proc(a, b: [3]f32) -> f32 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

foliage_vec_cross :: proc(a, b: [3]f32) -> [3]f32 {
	return {
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	}
}

foliage_vec_len :: proc(v: [3]f32) -> f32 {
	return math.sqrt(foliage_vec_dot(v, v))
}

foliage_vec_norm :: proc(v: [3]f32) -> [3]f32 {
	length := foliage_vec_len(v)
	if length <= 1e-6 do return {0, 1, 0}
	return {v[0] / length, v[1] / length, v[2] / length}
}

foliage_vec_add :: proc(a, b: [3]f32) -> [3]f32 {
	return {a[0] + b[0], a[1] + b[1], a[2] + b[2]}
}

foliage_vec_sub :: proc(a, b: [3]f32) -> [3]f32 {
	return {a[0] - b[0], a[1] - b[1], a[2] - b[2]}
}

foliage_vec_scale :: proc(v: [3]f32, s: f32) -> [3]f32 {
	return {v[0] * s, v[1] * s, v[2] * s}
}

foliage_vec_lerp :: proc(a, b: [3]f32, t: f32) -> [3]f32 {
	return {
		a[0] + (b[0] - a[0]) * t,
		a[1] + (b[1] - a[1]) * t,
		a[2] + (b[2] - a[2]) * t,
	}
}

foliage_vec_perp :: proc(v: [3]f32) -> [3]f32 {
	axis := [3]f32{1, 0, 0}
	if math.abs(v[0]) > 0.9 do axis = {0, 1, 0}
	return foliage_vec_norm(foliage_vec_cross(v, axis))
}
