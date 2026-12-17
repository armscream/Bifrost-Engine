// Engine/src/Tools/asset_cook/collision_test.odin
//
// Cook-side collision tests: bounds modes, convex hull determinism and sharing,
// decomposition merge/caps, complex mesh simplification, and the .bmesh/.bSKM
// collision section round trip.

package asset_cook

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"

@(private)
Collision_Test_Mesh :: struct {
	records: []Vertex_Record,
	indices: []u32,
	submesh: Cook_Submesh,
}

@(private)
collision_test_mesh_destroy :: proc(m: ^Collision_Test_Mesh) {
	if m.records != nil do delete(m.records)
	if m.indices != nil do delete(m.indices)
	m^ = {}
}

@(private)
collision_test_append_box :: proc(
	records: ^[dynamic]Vertex_Record,
	indices: ^[dynamic]u32,
	lo, hi: [3]f32,
) {
	base := u32(len(records^))
	corners := [8][3]f32{
		{lo[0], lo[1], lo[2]},
		{hi[0], lo[1], lo[2]},
		{hi[0], hi[1], lo[2]},
		{lo[0], hi[1], lo[2]},
		{lo[0], lo[1], hi[2]},
		{hi[0], lo[1], hi[2]},
		{hi[0], hi[1], hi[2]},
		{lo[0], hi[1], hi[2]},
	}
	for corner in corners {
		append(records, Vertex_Record {
			position = corner,
			normal   = {0, 1, 0},
			uv       = {0, 0},
			tangent  = {1, 0, 0, 1},
		})
	}
	local := [36]u32{
		0, 2, 1, 0, 3, 2,
		4, 5, 6, 4, 6, 7,
		0, 1, 5, 0, 5, 4,
		3, 7, 6, 3, 6, 2,
		0, 4, 7, 0, 7, 3,
		1, 2, 6, 1, 6, 5,
	}
	for idx in local do append(indices, idx + base)
}

@(private)
collision_test_finish_mesh :: proc(
	records: [dynamic]Vertex_Record,
	indices: [dynamic]u32,
	material_name := "test",
) -> Collision_Test_Mesh {
	rec_slice := records[:]
	idx_slice := indices[:]
	bounds := compute_mesh_bounds_records(rec_slice)
	return Collision_Test_Mesh {
		records = rec_slice,
		indices = idx_slice,
		submesh = Cook_Submesh {
			indices       = idx_slice,
			records       = rec_slice,
			bounds        = bounds,
			material_name = material_name,
		},
	}
}

@(private)
collision_test_box_mesh :: proc(lo, hi: [3]f32) -> Collision_Test_Mesh {
	records := make([dynamic]Vertex_Record, 0, 8, context.allocator)
	indices := make([dynamic]u32, 0, 36, context.allocator)
	collision_test_append_box(&records, &indices, lo, hi)
	return collision_test_finish_mesh(records, indices)
}

@(private)
collision_test_two_box_mesh :: proc() -> Collision_Test_Mesh {
	records := make([dynamic]Vertex_Record, 0, 16, context.allocator)
	indices := make([dynamic]u32, 0, 72, context.allocator)
	collision_test_append_box(&records, &indices, {0, 0, 0}, {1, 1, 1})
	collision_test_append_box(&records, &indices, {2, 0, 0}, {3, 1, 1})
	return collision_test_finish_mesh(records, indices)
}

@(private)
collision_test_has_warning :: proc(c: ^Cooked_Collision, needle: string) -> bool {
	for warning in c.warnings {
		if strings.contains(warning, needle) do return true
	}
	return false
}

@(private)
collision_test_points_bounds :: proc(points: [][3]f32) -> (min_p, max_p: [3]f32, ok: bool) {
	if len(points) == 0 do return {}, {}, false
	min_p = points[0]
	max_p = points[0]
	for p in points[1:] {
		for axis in 0 ..< 3 {
			if p[axis] < min_p[axis] do min_p[axis] = p[axis]
			if p[axis] > max_p[axis] do max_p[axis] = p[axis]
		}
	}
	return min_p, max_p, true
}

@(private)
collision_test_near :: proc(a, b, eps: f32) -> bool {
	d := a - b
	if d < 0 do d = -d
	return d <= eps
}

@(test)
test_collision_bounds_modes :: proc(t: ^testing.T) {
	mesh := collision_test_box_mesh({-1, 0, -1}, {1, 2, 1})
	defer collision_test_mesh_destroy(&mesh)
	ap := Core.DEFAULT_ASSET_PIPELINE_SETTINGS

	// Box
	ap.collision_mode = .Bounds_Box
	cooked := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	testing.expect_value(t, len(cooked.shapes), 1)
	if len(cooked.shapes) == 1 {
		s := cooked.shapes[0]
		testing.expect_value(t, s.type, formats.COLLISION_SHAPE_BOX)
		testing.expect_value(t, s.local_position, [3]f32{0, 1, 0})
		testing.expect_value(t, s.params[0], f32(1))
		testing.expect_value(t, s.params[1], f32(1))
		testing.expect_value(t, s.params[2], f32(1))
	}
	cooked_collision_destroy(&cooked)

	// Sphere
	ap.collision_mode = .Bounds_Sphere
	cooked = cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	testing.expect_value(t, len(cooked.shapes), 1)
	if len(cooked.shapes) == 1 {
		s := cooked.shapes[0]
		testing.expect_value(t, s.type, formats.COLLISION_SHAPE_SPHERE)
		testing.expect(t, collision_test_near(s.params[0], 1.7320508, 1e-4), "sphere radius covers the box")
	}
	cooked_collision_destroy(&cooked)

	// Capsule
	ap.collision_mode = .Bounds_Capsule
	cooked = cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	testing.expect_value(t, len(cooked.shapes), 1)
	if len(cooked.shapes) == 1 {
		s := cooked.shapes[0]
		testing.expect_value(t, s.type, formats.COLLISION_SHAPE_CAPSULE)
		testing.expect(t, collision_test_near(s.params[0], 1.4142135, 1e-4), "capsule radius covers the cross-section")
		testing.expect_value(t, s.params[1], f32(1))
	}
	cooked_collision_destroy(&cooked)

	// Convex hull
	ap.collision_mode = .Convex_Hull
	cooked = cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	testing.expect_value(t, len(cooked.shapes), 1)
	if len(cooked.shapes) == 1 {
		s := cooked.shapes[0]
		testing.expect_value(t, s.type, formats.COLLISION_SHAPE_CONVEX)
		testing.expect(t, len(s.points) >= 4 && len(s.points) <= 64, "hull point count stays within caps")
		min_p, max_p, ok := collision_test_points_bounds(s.points)
		testing.expect(t, ok)
		for axis in 0 ..< 3 {
			testing.expect(t, collision_test_near(min_p[axis], -1 if axis != 1 else 0, 1e-3))
			testing.expect(t, collision_test_near(max_p[axis], 1 if axis != 1 else 2, 1e-3))
		}
	}
	cooked_collision_destroy(&cooked)
}

@(test)
test_collision_hull_deterministic_and_shared :: proc(t: ^testing.T) {
	mesh := collision_test_box_mesh({-1, 0, -1}, {1, 2, 1})
	defer collision_test_mesh_destroy(&mesh)
	ap := Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	ap.collision_mode = .Convex_Hull

	cooked := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked)
	serialized_a := collision_serialize(&cooked)
	defer serialized_collision_destroy(&serialized_a)
	serialized_b := collision_serialize(&cooked)
	defer serialized_collision_destroy(&serialized_b)

	testing.expect_value(t, len(serialized_a.payload), len(serialized_b.payload))
	for i in 0 ..< min(len(serialized_a.payload), len(serialized_b.payload)) {
		if serialized_a.payload[i] != serialized_b.payload[i] {
			testing.expectf(t, false, "payload differs at byte %d", i)
			return
		}
	}

	// Two identical submeshes share one hull point range.
	mesh2 := collision_test_box_mesh({-1, 0, -1}, {1, 2, 1})
	defer collision_test_mesh_destroy(&mesh2)
	cooked_two := cook_mesh_collision([]Cook_Submesh{mesh.submesh, mesh2.submesh}, &ap)
	defer cooked_collision_destroy(&cooked_two)
	serialized_two := collision_serialize(&cooked_two)
	defer serialized_collision_destroy(&serialized_two)
	testing.expect_value(t, len(serialized_two.shapes), 2)
	if len(serialized_two.shapes) == 2 {
		a := serialized_two.shapes[0]
		b := serialized_two.shapes[1]
		testing.expect_value(t, a.point_offset, b.point_offset)
		testing.expect_value(t, a.point_count, b.point_count)
		testing.expect_value(t, a.hash, b.hash)
		testing.expect_value(t, u32(len(serialized_two.points)), a.point_count)
	}
}

@(test)
test_collision_decomposition_merge_and_caps :: proc(t: ^testing.T) {
	mesh := collision_test_two_box_mesh()
	defer collision_test_mesh_destroy(&mesh)
	ap := Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	ap.collision_mode = .Convex_Decomposition
	ap.collision_max_hulls = 8

	cooked := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked)
	testing.expect_value(t, len(cooked.shapes), 2)
	if len(cooked.shapes) == 2 {
		for s, i in cooked.shapes {
			testing.expect_value(t, s.type, formats.COLLISION_SHAPE_CONVEX)
			min_p, max_p, ok := collision_test_points_bounds(s.points)
			testing.expect(t, ok)
			expected_min := f32(0) if i == 0 else f32(2)
			testing.expect(t, collision_test_near(min_p[0], expected_min, 1e-3))
			testing.expect(t, collision_test_near(max_p[0], expected_min + 1, 1e-3))
		}
	}

	// Hull cap: one hull for two components, with a warning.
	ap.collision_max_hulls = 1
	cooked_cap := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked_cap)
	testing.expect_value(t, len(cooked_cap.shapes), 1)
	testing.expect(t, collision_test_has_warning(&cooked_cap, "capped at 1"), "cap warning is reported")

	// Volume merge also collapses to one hull.
	ap.collision_max_hulls = 8
	ap.collision_min_hull_volume = 1e9
	cooked_merge := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked_merge)
	testing.expect_value(t, len(cooked_merge.shapes), 1)

	// Oversized settings clamp with warnings.
	ap.collision_min_hull_volume = 0
	ap.collision_max_hulls = 999
	ap.collision_max_vertices = 999
	cooked_clamped := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked_clamped)
	testing.expect(t, collision_test_has_warning(&cooked_clamped, "collision_max_hulls"))
	testing.expect(t, collision_test_has_warning(&cooked_clamped, "collision_max_vertices"))
	testing.expect(t, len(cooked_clamped.shapes) >= 1)
}

@(test)
test_collision_complex_mesh_and_disabled :: proc(t: ^testing.T) {
	mesh := collision_test_box_mesh({0, 0, 0}, {1, 1, 1})
	defer collision_test_mesh_destroy(&mesh)
	ap := Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	ap.collision_mode = .Complex_Mesh

	cooked := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked)
	testing.expect_value(t, len(cooked.shapes), 1)
	if len(cooked.shapes) == 1 {
		s := cooked.shapes[0]
		testing.expect_value(t, s.type, formats.COLLISION_SHAPE_MESH)
		testing.expect(t, (s.flags & formats.BMESH_COLLISION_SHAPE_FLAG_STATIC_ONLY) != 0, "mesh collision is static-only")
		testing.expect(t, len(s.points) == 8)
		testing.expect(t, len(s.indices) == 36)
	}

	// Simplification reduces the complex mesh triangle count.
	ap.collision_simplify = 0.5
	cooked_simplified := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked_simplified)
	testing.expect_value(t, len(cooked_simplified.shapes), 1)
	if len(cooked_simplified.shapes) == 1 {
		indices := len(cooked_simplified.shapes[0].indices)
		testing.expect(t, indices >= 3 && indices % 3 == 0)
		testing.expect(t, indices <= 36)
	}

	ap.collision_mode = .None
	cooked_none := cook_mesh_collision([]Cook_Submesh{mesh.submesh}, &ap)
	defer cooked_collision_destroy(&cooked_none)
	testing.expect_value(t, len(cooked_none.shapes), 0)
	testing.expect(t, collision_test_has_warning(&cooked_none, "collision disabled"))
}

@(test)
test_collision_bmesh_and_skm_roundtrip :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	mesh := collision_test_box_mesh({-1, 0, -1}, {1, 2, 1})
	defer collision_test_mesh_destroy(&mesh)
	ap := Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	ap.collision_mode = .Convex_Hull

	check_file :: proc(t: ^testing.T, dir, name: string, submesh: Cook_Submesh, ap: ^Core.Asset_Pipeline_Settings, emit_skin: bool) {
		path, join_err := filepath.join({dir, name}, context.allocator)
		if join_err != nil do return
		defer {
			delete(path, context.allocator)
			_ = os.remove(path)
		}
		write := cook_write_bmesh(path, []Cook_Submesh{submesh}, ap, emit_skin)
		if !write.ok {
			testing.expectf(t, false, "bmesh write failed: %s", write.message)
			return
		}
		data, read_err := os.read_entire_file(path, context.allocator)
		if read_err != nil {
			testing.expect(t, false, "written mesh is readable")
			return
		}
		defer delete(data, context.allocator)

		view, parsed := formats.bmesh_view_parse(data, context.allocator)
		if !parsed {
			testing.expect(t, false, "written mesh parses")
			return
		}
		defer formats.bmesh_view_destroy(&view)

		testing.expect(t, formats.bmesh_has_collision(&view), "collision section is parsed")
		testing.expect_value(t, len(view.collision_shapes), 1)
		if len(view.collision_shapes) == 0 do return
		shape := view.collision_shapes[0]
		testing.expect_value(t, shape.type, formats.COLLISION_SHAPE_CONVEX)
		testing.expect(t, shape.point_count >= 4, "hull points are stored")
		min_p: [3]f32 = {1e30, 1e30, 1e30}
		max_p: [3]f32 = {-1e30, -1e30, -1e30}
		for i in 0 ..< int(shape.point_count) {
			p := formats.bmesh_collision_shape_point(&view, shape, i)
			for axis in 0 ..< 3 {
				if p[axis] < min_p[axis] do min_p[axis] = p[axis]
				if p[axis] > max_p[axis] do max_p[axis] = p[axis]
			}
		}
		for axis in 0 ..< 3 {
			lo := f32(-1) if axis != 1 else f32(0)
			hi := f32(1) if axis != 1 else f32(2)
			testing.expect(t, collision_test_near(min_p[axis], lo, 1e-3))
			testing.expect(t, collision_test_near(max_p[axis], hi, 1e-3))
		}
	}

	check_file(t, dir, "bf_collision_roundtrip.bmesh", mesh.submesh, &ap, false)
	check_file(t, dir, "bf_collision_roundtrip.bSKM", mesh.submesh, &ap, true)
}
