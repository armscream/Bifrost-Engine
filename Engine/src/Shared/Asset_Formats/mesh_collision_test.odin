// Engine/src/Shared/Asset_Formats/mesh_collision_test.odin
//
// Pins the collision point quantization and the bmesh SIMPLE_COLLISION reader.

package asset_formats

import "core:mem"
import "core:testing"

@(test)
test_collision_quantize_roundtrip :: proc(t: ^testing.T) {
	points := [][3]f32{
		{-2.5, 0.25, 10},
		{3.5, 4.0, -6},
		{0, -1.5, 2.25},
		{1, 2, 3},
	}
	scale, bias := collision_quantize_bounds(points)
	q0 := collision_quantize_point(scale, bias, points[0])
	q1 := collision_quantize_point(scale, bias, points[0])
	testing.expect_value(t, q0, q1)

	for p in points {
		q := collision_quantize_point(scale, bias, p)
		d := collision_dequantize_point(scale, bias, q)
		for axis in 0 ..< 3 {
			err := d[axis] - p[axis]
			if err < 0 do err = -err
			tolerance := scale[axis] * 0.51 + 1e-5
			testing.expectf(t, err <= tolerance, "axis %d error %g > %g", axis, err, tolerance)
		}
	}
}

@(test)
test_bmesh_collision_section_roundtrip :: proc(t: ^testing.T) {
	hinfo := BMESH_Header_Info {
		vertex_count  = 1,
		vertex_stride = 16,
	}
	pos := [1]Gpu_Vertex_Position{{packed = {0, 0}}}
	attr := [1]Gpu_Vertex_Attributes{{packed = {0, 0}}}

	points := [][3]f32{
		{-1, -1, -1},
		{1, -1, -1},
		{1, 1, 1},
		{-1, 1, 1},
	}
	scale, bias := collision_quantize_bounds(points)
	qpoints: [4][3]i16
	for p, i in points do qpoints[i] = collision_quantize_point(scale, bias, p)

	shape := BMESH_Collision_Shape {
		type           = COLLISION_SHAPE_CONVEX,
		submesh        = 3,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		point_offset   = 0,
		point_count    = u32(len(qpoints)),
		hash           = 0x1234,
	}
	header := BMESH_Simple_Collision_Header {
		shape_count = 1,
		point_count = u32(len(qpoints)),
		flags       = BMESH_COLLISION_FLAG_QUANTIZED_I16,
		point_scale = scale,
		point_bias  = bias,
	}
	total := size_of(header) + size_of(shape) + len(qpoints) * size_of([3]i16)
	payload := make([]u8, total)
	defer delete(payload)
	offset := 0
	mem.copy(raw_data(payload[offset:]), &header, size_of(header))
	offset += size_of(header)
	mem.copy(raw_data(payload[offset:]), &shape, size_of(shape))
	offset += size_of(shape)
	point_bytes := mem.slice_to_bytes(qpoints[:])
	mem.copy(raw_data(payload[offset:]), raw_data(point_bytes), len(point_bytes))

	sections := [?]Container_Section_Data {
		{id = BMESH_SECTION_HEADER_INFO, data = mem.ptr_to_bytes(&hinfo)},
		{id = BMESH_SECTION_GPU_POSITIONS, data = mem.slice_to_bytes(pos[:])},
		{id = BMESH_SECTION_GPU_ATTRIBUTES, data = mem.slice_to_bytes(attr[:])},
		{id = BMESH_SECTION_SIMPLE_COLLISION, data = payload},
	}
	data, encoded := container_encode(BMESH_MAGIC, BMESH_VERSION, BMESH_FLAG_LITTLE_ENDIAN, sections[:])
	testing.expect(t, encoded)
	if !encoded do return
	defer delete(data)

	view, parsed := bmesh_view_parse(data, context.allocator)
	testing.expect(t, parsed)
	if !parsed do return
	defer bmesh_view_destroy(&view)

	testing.expect(t, bmesh_has_collision(&view))
	testing.expect_value(t, len(view.collision_shapes), 1)
	testing.expect_value(t, len(view.collision_points), 4)
	if len(view.collision_shapes) != 1 do return
	got := view.collision_shapes[0]
	testing.expect_value(t, got.type, COLLISION_SHAPE_CONVEX)
	testing.expect_value(t, got.submesh, u16(3))
	for p, i in points {
		got_p := bmesh_collision_shape_point(&view, got, i)
		for axis in 0 ..< 3 {
			err := got_p[axis] - p[axis]
			if err < 0 do err = -err
			testing.expect(t, err <= 1e-4, "dequantized point matches")
		}
	}
}

@(test)
test_bmesh_rejects_truncated_collision :: proc(t: ^testing.T) {
	hinfo := BMESH_Header_Info {
		vertex_count  = 1,
		vertex_stride = 16,
	}
	pos := [1]Gpu_Vertex_Position{{packed = {0, 0}}}
	attr := [1]Gpu_Vertex_Attributes{{packed = {0, 0}}}
	truncated := [size_of(BMESH_Simple_Collision_Header) + 3]u8{}
	header := BMESH_Simple_Collision_Header{shape_count = 1}
	mem.copy(&truncated[0], &header, size_of(header))

	sections := [?]Container_Section_Data {
		{id = BMESH_SECTION_HEADER_INFO, data = mem.ptr_to_bytes(&hinfo)},
		{id = BMESH_SECTION_GPU_POSITIONS, data = mem.slice_to_bytes(pos[:])},
		{id = BMESH_SECTION_GPU_ATTRIBUTES, data = mem.slice_to_bytes(attr[:])},
		{id = BMESH_SECTION_SIMPLE_COLLISION, data = truncated[:]},
	}
	data, encoded := container_encode(BMESH_MAGIC, BMESH_VERSION, BMESH_FLAG_LITTLE_ENDIAN, sections[:])
	testing.expect(t, encoded)
	if !encoded do return
	defer delete(data)

	view, parsed := bmesh_view_parse(data, context.allocator)
	testing.expect(t, !parsed, "truncated collision section is rejected")
	if parsed do bmesh_view_destroy(&view)
}
