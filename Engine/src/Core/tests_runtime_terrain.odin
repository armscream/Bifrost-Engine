#+test
// Engine/src/Core/tests_runtime_terrain.odin
//
// Runtime terrain height query: bilinear sampling, bounds and release.
package Core

import "core:testing"

@(test)
runtime_terrain_height_query_bilinear_and_bounds :: proc(t: ^testing.T) {
	prev := GLOBAL_RUNTIME_TERRAIN
	defer {
		engine_runtime_terrain_release()
		GLOBAL_RUNTIME_TERRAIN = prev
	}

	heights := make([]f32, 4, context.allocator)
	heights[0] = 0
	heights[1] = 1
	heights[2] = 2
	heights[3] = 3
	GLOBAL_RUNTIME_TERRAIN = Runtime_Terrain_State {
		handle    = PHYSICS_HEIGHTFIELD_HANDLE_INVALID,
		cells     = 1,
		cell_size = 10,
		origin    = {0, 0, 0},
		heights   = heights,
		allocator = context.allocator,
		active    = true,
	}

	expect_height :: proc(t: ^testing.T, x, z, want: f32) {
		got, ok := engine_runtime_terrain_height_at(x, z)
		testing.expect(t, ok)
		testing.expectf(t, abs(got - want) < 1e-4, "height(%f,%f)=%f want %f", x, z, got, want)
	}
	expect_height(t, 0, 0, 0)
	expect_height(t, 10, 0, 1)
	expect_height(t, 0, 10, 2)
	expect_height(t, 10, 10, 3)
	expect_height(t, 5, 5, 1.5)

	_, out_left := engine_runtime_terrain_height_at(-1, 0)
	_, out_top := engine_runtime_terrain_height_at(0, 11)
	testing.expect(t, !out_left && !out_top, "outside terrain returns false")
	testing.expect(t, engine_runtime_terrain_active())

	engine_runtime_terrain_release()
	testing.expect(t, !engine_runtime_terrain_active())
	_, ok_after := engine_runtime_terrain_height_at(5, 5)
	testing.expect(t, !ok_after)
}
