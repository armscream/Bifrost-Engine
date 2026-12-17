// Engine/src/Shared/Asset_Formats/mesh_collision.odin
//
// Simplest collision payload shared by `.bmesh` and `.bSKM`
// (BMESH_SECTION_SIMPLE_COLLISION). The section is additive: files without it
// simply expose no collision. Layout inside the section payload:
//
//   BMESH_Simple_Collision_Header
//   BMESH_Collision_Shape[shape_count]
//   [3]i16[point_count]            quantized shared points
//   u32[index_count]               complex mesh triangle indices
//
// Shapes store their local TRS and primitive parameters. Sphere, capsule and
// box shapes need no point range. Convex hulls and complex meshes reference the
// shared quantized point array; complex meshes also reference the shared index
// array (indices are local to the shape's point range). Identical hulls share
// one point range (their `hash` field records the content hash).

package asset_formats

import "core:math"

COLLISION_SHAPE_SPHERE :: u8(0)
COLLISION_SHAPE_CAPSULE :: u8(1)
COLLISION_SHAPE_BOX :: u8(2)
COLLISION_SHAPE_CONVEX :: u8(3)
COLLISION_SHAPE_MESH :: u8(4)

BMESH_COLLISION_FLAG_NONE :: u32(0)
// Points are quantized [3]i16 mapped through header.point_bias/point_scale.
BMESH_COLLISION_FLAG_QUANTIZED_I16 :: u32(1 << 0)

BMESH_COLLISION_SHAPE_FLAG_STATIC_ONLY :: u8(1 << 0)

BMESH_Simple_Collision_Header :: struct #packed {
	shape_count: u32,
	point_count: u32,
	index_count: u32,
	flags:       u32,
	// Dequantization: value = point_bias[axis] + (q + 32768) * point_scale[axis].
	point_scale: [3]f32,
	point_bias:  [3]f32,
}

BMESH_Collision_Shape :: struct #packed {
	type:           u8,
	flags:          u8,
	submesh:        u16,
	local_position: [3]f32,
	local_rotation: [4]f32,
	local_scale:    [3]f32,
	// Shape-specific parameters:
	//   sphere  params[0] = radius (center is local_position)
	//   capsule params[0] = radius, params[1..3] = endpoint offset from center
	//   box     params[0..2] = half extents (center is local_position)
	params:         [8]f32,
	point_offset:   u32,
	point_count:    u32,
	index_offset:   u32,
	index_count:    u32,
	hash:           u64,
}

// collision_quantize_bounds computes the shared dequantization scale and bias
// for a set of collision points. A degenerate axis has zero scale.
collision_quantize_bounds :: proc(points: [][3]f32) -> (scale, bias: [3]f32) {
	if len(points) == 0 do return {}, {}
	lo := points[0]
	hi := points[0]
	for p in points[1:] {
		for axis in 0 ..< 3 {
			if p[axis] < lo[axis] do lo[axis] = p[axis]
			if p[axis] > hi[axis] do hi[axis] = p[axis]
		}
	}
	for axis in 0 ..< 3 {
		bias[axis] = lo[axis]
		range := hi[axis] - lo[axis]
		scale[axis] = range > 0 ? range / 65535.0 : 0
	}
	return
}

collision_quantize_point :: proc(scale, bias: [3]f32, p: [3]f32) -> [3]i16 {
	out: [3]i16
	for axis in 0 ..< 3 {
		s := scale[axis]
		if !(s > 0) {
			out[axis] = -32768
			continue
		}
		t := (p[axis] - bias[axis]) / s
		t = clamp(t, 0, 65535)
		q := i32(math.floor(t + 0.5)) - 32768
		q = clamp(q, -32768, 32767)
		out[axis] = i16(q)
	}
	return out
}

collision_dequantize_point :: proc(scale, bias: [3]f32, q: [3]i16) -> [3]f32 {
	out: [3]f32
	for axis in 0 ..< 3 {
		out[axis] = bias[axis] + (f32(q[axis]) + 32768.0) * scale[axis]
	}
	return out
}
