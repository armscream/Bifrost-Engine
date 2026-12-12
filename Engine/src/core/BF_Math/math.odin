package BF_Math

import "core:math"
import "core:simd"

Vec2 :: [2]f32
Vec3 :: [3]f32
Vec4 :: [4]f32
Mat4 :: [16]f32

MAT4_IDENTITY :: Mat4{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}

vec2_len :: proc(v: Vec2) -> f32 {
	return math.sqrt(v[0] * v[0] + v[1] * v[1])
}

lerp :: proc(a, b, t: f32) -> f32 {
	return a + (b - a) * t
}

// bilinear interpolates the (a, b) top row and (c, d) bottom row along x by
// `tx`, then between rows by `ty`.
bilinear :: proc(a, b, c, d, tx, ty: f32) -> f32 {
	return lerp(lerp(a, b, tx), lerp(c, d, tx), ty)
}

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

// mat4_compose_chain multiplies a root-to-leaf list of local matrices into a
// world matrix.
mat4_compose_chain :: proc(chain: []Mat4) -> Mat4 {
	out := MAT4_IDENTITY
	for i := len(chain) - 1; i >= 0; i -= 1 {
		out = mat4_mul(out, chain[i])
	}
	return out
}

// mat4_column_scale returns the length of each basis column.
mat4_column_scale :: proc(m: Mat4) -> Vec3 {
	return {
		math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]),
		math.sqrt(m[4] * m[4] + m[5] * m[5] + m[6] * m[6]),
		math.sqrt(m[8] * m[8] + m[9] * m[9] + m[10] * m[10]),
	}
}

// quat_from_basis extracts a rotation from an orthonormal 3x3 basis given in
// row-major order (r00 r01 r02 / r10 r11 r12 / r20 r21 r22).
quat_from_basis :: proc(
	r00, r01, r02, r10, r11, r12, r20, r21, r22: f32,
) -> quaternion128 {
	trace := r00 + r11 + r22
	if trace > 0 {
		s := math.sqrt(trace + 1.0) * 2
		return quaternion(
			w = 0.25 * s,
			x = (r21 - r12) / s,
			y = (r02 - r20) / s,
			z = (r10 - r01) / s,
		)
	}
	if r00 > r11 && r00 > r22 {
		s := math.sqrt(1.0 + r00 - r11 - r22) * 2
		return quaternion(
			w = (r21 - r12) / s,
			x = 0.25 * s,
			y = (r01 + r10) / s,
			z = (r02 + r20) / s,
		)
	}
	if r11 > r22 {
		s := math.sqrt(1.0 + r11 - r00 - r22) * 2
		return quaternion(
			w = (r02 - r20) / s,
			x = (r01 + r10) / s,
			y = 0.25 * s,
			z = (r12 + r21) / s,
		)
	}
	s := math.sqrt(1.0 + r22 - r00 - r11) * 2
	return quaternion(
		w = (r10 - r01) / s,
		x = (r02 + r20) / s,
		y = (r12 + r21) / s,
		z = 0.25 * s,
	)
}

// mat4_decompose_trs splits an affine matrix into position, rotation and
// column scale. Collapsed columns yield scale 1 and identity rotation.
mat4_decompose_trs :: proc(m: Mat4) -> (position: Vec3, rotation: quaternion128, scale: Vec3) {
	position = {m[12], m[13], m[14]}
	rotation = quaternion(w = 1, x = 0, y = 0, z = 0)
	scale = mat4_column_scale(m)
	if scale.x <= 0 || scale.y <= 0 || scale.z <= 0 {
		scale = {1, 1, 1}
		return
	}
	sx, sy, sz := 1 / scale.x, 1 / scale.y, 1 / scale.z
	rotation = quat_from_basis(
		m[0] * sx, m[4] * sy, m[8] * sz,
		m[1] * sx, m[5] * sy, m[9] * sz,
		m[2] * sx, m[6] * sy, m[10] * sz,
	)
	return
}

// mat4_transform_vec4 applies a matrix to a homogeneous vector without
// dividing by w.
mat4_transform_vec4 :: proc(m: Mat4, v: Vec4) -> Vec4 {
	return {
		m[0] * v[0] + m[4] * v[1] + m[8] * v[2] + m[12] * v[3],
		m[1] * v[0] + m[5] * v[1] + m[9] * v[2] + m[13] * v[3],
		m[2] * v[0] + m[6] * v[1] + m[10] * v[2] + m[14] * v[3],
		m[3] * v[0] + m[7] * v[1] + m[11] * v[2] + m[15] * v[3],
	}
}

// mat4_project_point projects a world point into normalized device coordinates.
// `w` is the homogeneous depth before the divide; callers reject w <= 0 (behind
// the camera) before using `ndc`.
mat4_project_point :: proc(m: Mat4, p: Vec3) -> (ndc: Vec3, w: f32) {
	clip := mat4_transform_vec4(m, {p[0], p[1], p[2], 1})
	w = clip[3]
	if abs(w) <= 1e-8 do return {}, w
	return {clip[0] / w, clip[1] / w, clip[2] / w}, w
}

// mat4_unproject_point applies `inv` to a homogeneous point and divides by w.
// Returns zero when w is ~0 (point at infinity).
mat4_unproject_point :: proc(inv: Mat4, v: Vec4) -> Vec3 {
	x := inv[0] * v[0] + inv[4] * v[1] + inv[8] * v[2] + inv[12] * v[3]
	y := inv[1] * v[0] + inv[5] * v[1] + inv[9] * v[2] + inv[13] * v[3]
	z := inv[2] * v[0] + inv[6] * v[1] + inv[10] * v[2] + inv[14] * v[3]
	w := inv[3] * v[0] + inv[7] * v[1] + inv[11] * v[2] + inv[15] * v[3]
	if abs(w) <= 1e-8 do return {}
	return {x / w, y / w, z / w}
}

@(private = "file")
splat4 :: #force_inline proc(v: f32) -> #simd[4]f32 {
	return simd.from_array([4]f32{v, v, v, v})
}

// mat4_mul is column-major: out column c = a * b column c, i.e.
//   out[4c..4c+4] = sum_k a_column(k) * b[4c + k]
// Vectorised over the four rows of a column with SIMD; core:simd lowers to
// scalar arithmetic on targets without vector support.
mat4_mul :: proc(a, b: Mat4) -> Mat4 {
	a0 := simd.from_array([4]f32{a[0], a[1], a[2], a[3]})
	a1 := simd.from_array([4]f32{a[4], a[5], a[6], a[7]})
	a2 := simd.from_array([4]f32{a[8], a[9], a[10], a[11]})
	a3 := simd.from_array([4]f32{a[12], a[13], a[14], a[15]})

	out: Mat4
	for c in 0 ..< 4 {
		col := a0 * splat4(b[c * 4 + 0])
		col = col + a1 * splat4(b[c * 4 + 1])
		col = col + a2 * splat4(b[c * 4 + 2])
		col = col + a3 * splat4(b[c * 4 + 3])
		values := simd.to_array(col)
		out[c * 4 + 0] = values[0]
		out[c * 4 + 1] = values[1]
		out[c * 4 + 2] = values[2]
		out[c * 4 + 3] = values[3]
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