package BF_Math

import "core:math"

Vec2 :: [2]f32
Vec3 :: [3]f32
Vec4 :: [4]f32
Mat4 :: [16]f32

MAT4_IDENTITY :: Mat4{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}

vec3_sub :: proc(a, b: Vec3) -> Vec3 {
	return {a[0] - b[0], a[1] - b[1], a[2] - b[2]}
}

vec3_cross :: proc(a, b: Vec3) -> Vec3 {
	return {
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	}
}

vec3_len :: proc(v: Vec3) -> f32 {
	return math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
}

vec3_norm :: proc(v: Vec3) -> Vec3 {
	inv := 1.0 / max(vec3_len(v), f32(1e-4))
	return {v[0] * inv, v[1] * inv, v[2] * inv}
}

// aabb_center_radius returns the AABB centre and its bounding-sphere radius.
aabb_center_radius :: proc(lo, hi: Vec3) -> (center: Vec3, radius: f32) {
	extent := vec3_sub(hi, lo)
	return {lo[0] + extent[0] * 0.5, lo[1] + extent[1] * 0.5, lo[2] + extent[2] * 0.5},
		max(vec3_len(extent) * 0.5, f32(1.0))
}

quat_mul :: proc(a, b: quaternion128) -> quaternion128 {
	return quaternion(
		w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
		x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
		y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
		z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
	)
}

quat_conjugate :: proc(q: quaternion128) -> quaternion128 {
	return quaternion(w = q.w, x = -q.x, y = -q.y, z = -q.z)
}

mat4_transform_point :: proc(m: Mat4, p: Vec3) -> Vec3 {
	return {
		m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
		m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
		m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14],
	}
}

mat4_mul :: proc(a, b: Mat4) -> Mat4 {
	out: Mat4
	for c in 0 ..< 4 {
		for r in 0 ..< 4 {
			sum: f32 = 0
			for k in 0 ..< 4 {
				sum += a[k * 4 + r] * b[c * 4 + k]
			}
			out[c * 4 + r] = sum
		}
	}
	return out
}

mat4_from_trs :: proc(position: Vec3, rotation: quaternion128, scale: Vec3) -> Mat4 {
	x, y, z, w := rotation.x, rotation.y, rotation.z, rotation.w
	xx, yy, zz := x * x, y * y, z * z
	xy, xz, yz := x * y, x * z, y * z
	wx, wy, wz := w * x, w * y, w * z

	out: Mat4
	out[0] = (1 - 2 * (yy + zz)) * scale.x
	out[1] = (2 * (xy + wz)) * scale.x
	out[2] = (2 * (xz - wy)) * scale.x

	out[4] = (2 * (xy - wz)) * scale.y
	out[5] = (1 - 2 * (xx + zz)) * scale.y
	out[6] = (2 * (yz + wx)) * scale.y

	out[8] = (2 * (xz + wy)) * scale.z
	out[9] = (2 * (yz - wx)) * scale.z
	out[10] = (1 - 2 * (xx + yy)) * scale.z

	out[12], out[13], out[14] = position.x, position.y, position.z
	out[15] = 1
	return out
}

// mat4_inverse inverts a general 4x4 matrix. Column-major, matching the rest of
// this package. `ok` is false when the matrix is singular.
mat4_inverse :: proc(m: Mat4) -> (inv: Mat4, ok: bool) {
	inv[0] =  m[5]*m[10]*m[15] - m[5]*m[11]*m[14] - m[9]*m[6]*m[15] + m[9]*m[7]*m[14] + m[13]*m[6]*m[11] - m[13]*m[7]*m[10]
	inv[4] = -m[4]*m[10]*m[15] + m[4]*m[11]*m[14] + m[8]*m[6]*m[15] - m[8]*m[7]*m[14] - m[12]*m[6]*m[11] + m[12]*m[7]*m[10]
	inv[8] =  m[4]*m[9]*m[15] - m[4]*m[11]*m[13] - m[8]*m[5]*m[15] + m[8]*m[7]*m[13] + m[12]*m[5]*m[11] - m[12]*m[7]*m[9]
	inv[12] = -m[4]*m[9]*m[14] + m[4]*m[10]*m[13] + m[8]*m[5]*m[14] - m[8]*m[6]*m[13] - m[12]*m[5]*m[10] + m[12]*m[6]*m[9]
	inv[1] = -m[1]*m[10]*m[15] + m[1]*m[11]*m[14] + m[9]*m[2]*m[15] - m[9]*m[3]*m[14] - m[13]*m[2]*m[11] + m[13]*m[3]*m[10]
	inv[5] =  m[0]*m[10]*m[15] - m[0]*m[11]*m[14] - m[8]*m[2]*m[15] + m[8]*m[3]*m[14] + m[12]*m[2]*m[11] - m[12]*m[3]*m[10]
	inv[9] = -m[0]*m[9]*m[15] + m[0]*m[11]*m[13] + m[8]*m[1]*m[15] - m[8]*m[3]*m[13] - m[12]*m[1]*m[11] + m[12]*m[3]*m[9]
	inv[13] = m[0]*m[9]*m[14] - m[0]*m[10]*m[13] - m[8]*m[1]*m[14] + m[8]*m[2]*m[13] + m[12]*m[1]*m[10] - m[12]*m[2]*m[9]
	inv[2] =  m[1]*m[6]*m[15] - m[1]*m[7]*m[14] - m[5]*m[2]*m[15] + m[5]*m[3]*m[14] + m[13]*m[2]*m[7] - m[13]*m[3]*m[6]
	inv[6] = -m[0]*m[6]*m[15] + m[0]*m[7]*m[14] + m[4]*m[2]*m[15] - m[4]*m[3]*m[14] - m[12]*m[2]*m[7] + m[12]*m[3]*m[6]
	inv[10] = m[0]*m[5]*m[15] - m[0]*m[7]*m[13] - m[4]*m[1]*m[15] + m[4]*m[3]*m[13] + m[12]*m[1]*m[7] - m[12]*m[3]*m[5]
	inv[14] = -m[0]*m[5]*m[14] + m[0]*m[6]*m[13] + m[4]*m[1]*m[14] - m[4]*m[2]*m[13] - m[12]*m[1]*m[6] + m[12]*m[2]*m[5]
	inv[3] = -m[1]*m[6]*m[11] + m[1]*m[7]*m[10] + m[5]*m[2]*m[11] - m[5]*m[3]*m[10] - m[9]*m[2]*m[7] + m[9]*m[3]*m[6]
	inv[7] =  m[0]*m[6]*m[11] - m[0]*m[7]*m[10] - m[4]*m[2]*m[11] + m[4]*m[3]*m[10] + m[8]*m[2]*m[7] - m[8]*m[3]*m[6]
	inv[11] = -m[0]*m[5]*m[11] + m[0]*m[7]*m[9] + m[4]*m[1]*m[11] - m[4]*m[3]*m[9] - m[8]*m[1]*m[7] + m[8]*m[3]*m[5]
	inv[15] = m[0]*m[5]*m[10] - m[0]*m[6]*m[9] - m[4]*m[1]*m[10] + m[4]*m[2]*m[9] + m[8]*m[1]*m[6] - m[8]*m[2]*m[5]

	det := m[0]*inv[0] + m[1]*inv[4] + m[2]*inv[8] + m[3]*inv[12]
	if det > -1e-12 && det < 1e-12 do return MAT4_IDENTITY, false
	det = 1 / det
	for i in 0 ..< 16 do inv[i] *= det
	return inv, true
}

World_Transform :: struct {
    local: Transform,
    world: Transform,
    scale: Vec3,
    dirty: bool,
}
Transform :: struct {
    pos: Vec3,
    rot: quaternion128,
    scale: Vec3,
}

AABB :: struct {
    min: Vec3,
    max: Vec3,
}

Spatial_Bounds :: struct {
    local: AABB,
    world: AABB,
}