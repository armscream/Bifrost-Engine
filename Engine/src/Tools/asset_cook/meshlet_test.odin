// Engine/src/Tools/asset_cook/meshlet_test.odin
//
// Proves the meshlet builder on a deterministic grid: every cluster stays
// inside the shader limits, every stored index is in range, and the clusters
// cover the whole triangle list.

package asset_cook

import "core:testing"

@(test)
test_generate_meshlets_grid :: proc(t: ^testing.T) {
	n := 9 // 81 vertices, 128 triangles
	verts := make([]Vertex_Record, n * n)
	defer delete(verts)
	for z in 0 ..< n {
		for x in 0 ..< n {
			i := z * n + x
			verts[i] = Vertex_Record {
				position = {f32(x), 0, f32(z)},
				normal   = {0, 1, 0},
				uv       = {f32(x) / f32(n - 1), f32(z) / f32(n - 1)},
				tangent  = {1, 0, 0, 1},
			}
		}
	}

	indices := make([dynamic]u32, 0, (n - 1) * (n - 1) * 6)
	defer delete(indices)
	for z in 0 ..< n - 1 {
		for x in 0 ..< n - 1 {
			i0 := u32(z * n + x)
			i1 := i0 + 1
			i2 := i0 + u32(n)
			i3 := i2 + 1
			append(&indices, i0, i2, i1, i1, i2, i3)
		}
	}

	limits := Meshlet_Limits{max_vertices = 64, max_triangles = 64, cone_weight = 0.25}
	data := generate_meshlets(verts, indices[:], limits)
	defer meshlet_data_destroy(&data)

	testing.expect(t, data.ok)
	testing.expect(t, len(data.descriptors) > 0)
	if !data.ok || len(data.descriptors) == 0 do return

	total_triangles := 0
	for d in data.descriptors {
		testing.expectf(t, d.vertex_count <= 64, "vertex_count %d > 64", d.vertex_count)
		testing.expectf(t, d.triangle_count <= 64, "triangle_count %d > 64", d.triangle_count)
		testing.expect(t, int(d.vertex_indices_offset) + int(d.vertex_count) <= len(data.vertex_indices))
		testing.expect(t, int(d.triangle_indices_offset) + int(d.triangle_count) * 3 <= len(data.triangles))
		if int(d.vertex_indices_offset) + int(d.vertex_count) > len(data.vertex_indices) do continue

		for i in 0 ..< int(d.vertex_count) {
			v := data.vertex_indices[int(d.vertex_indices_offset) + i]
			testing.expectf(t, v < u32(len(verts)), "vertex index %d out of range", v)
		}
		for i in 0 ..< int(d.triangle_count) * 3 {
			v := data.triangles[int(d.triangle_indices_offset) + i]
			testing.expectf(t, int(v) < int(d.vertex_count), "local index %d >= %d", v, d.vertex_count)
		}
		total_triangles += int(d.triangle_count)
	}
	testing.expectf(t, total_triangles == len(indices) / 3,
		"clusters cover %d of %d triangles", total_triangles, len(indices) / 3)
}
