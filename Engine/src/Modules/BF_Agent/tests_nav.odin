#+test
// Engine/src/Modules/BF_Agent/tests_nav.odin
//
// Grid nav service tests: incremental build safety, flat-terrain path and
// queries, obstacle rasterization + clearance erosion, slope rejection, and
// default-world refresh from map terrain.
package BF_Agent

import "core:math"
import "core:testing"
import Core "../../Core"
import mth "../../Core/BF_Math"

@(private)
Agent_Test_Map :: struct {
	active:    bool,
	cells:     u32,
	cell_size: f32,
	origin:    [3]f32,
	heights:   []f32,
	map_id:    u64,

	tiled:          bool,
	tiled_step:     u32,
	tiled_tile_cells: u32,
	tiled_tiles:    u32,
	tiled_gradient: f32,
}

@(private)
AGENT_TEST_MAP: Agent_Test_Map

@(private)
agent_test_map_has_map :: proc() -> bool {
	return AGENT_TEST_MAP.active
}

@(private)
agent_test_map_terrain_info :: proc(out: ^Core.Map_DB_Terrain_Info) -> bool {
	if out == nil || !AGENT_TEST_MAP.active || AGENT_TEST_MAP.cells == 0 do return false
	out^ = Core.Map_DB_Terrain_Info{
		cells        = AGENT_TEST_MAP.cells,
		cell_size    = AGENT_TEST_MAP.cell_size,
		height_scale = 1,
		origin       = AGENT_TEST_MAP.origin,
		samples      = AGENT_TEST_MAP.tiled ? 0 : u32(len(AGENT_TEST_MAP.heights)),
		tiled        = AGENT_TEST_MAP.tiled,
	}
	return true
}

@(private)
agent_test_map_terrain_copy :: proc(heights: [^]f32, samples: u32) -> bool {
	if heights == nil || len(AGENT_TEST_MAP.heights) == 0 do return false
	n := min(int(samples), len(AGENT_TEST_MAP.heights))
	if n <= 0 do return false
	for i in 0 ..< n do heights[i] = AGENT_TEST_MAP.heights[i]
	return true
}

@(private)
agent_test_map_terrain_materialize :: proc(heights: [^]f32, samples: u32) -> bool {
	return agent_test_map_terrain_copy(heights, samples)
}

@(private)
agent_test_tiled_height :: proc(m: ^Agent_Test_Map, wx, wz: int) -> f32 {
	_ = wz
	return f32(wx) * m.tiled_gradient
}

@(private)
agent_test_map_read_tile :: proc(user: rawptr, mip, tile: u32, out: [^]f32) -> bool {
	m := cast(^Agent_Test_Map)user
	if m == nil || !m.tiled || out == nil do return false
	if mip != 0 || m.tiled_tiles == 0 || m.tiled_tile_cells == 0 do return false
	if tile >= m.tiled_tiles * m.tiled_tiles do return false
	tc := int(m.tiled_tile_cells)
	step := int(m.tiled_step)
	if step <= 0 do return false
	axis := tc + 1
	tx := int(tile) % int(m.tiled_tiles)
	tz := int(tile) / int(m.tiled_tiles)
	cells := int(m.cells)
	for lz in 0 ..< axis {
		wz := min(tz * tc * step + lz * step, cells)
		for lx in 0 ..< axis {
			wx := min(tx * tc * step + lx * step, cells)
			out[lz * axis + lx] = agent_test_tiled_height(m, wx, wz)
		}
	}
	return true
}

@(private)
agent_test_map_terrain_source :: proc(out: ^Core.Terrain_Source_Desc) -> bool {
	if out == nil || !AGENT_TEST_MAP.active || !AGENT_TEST_MAP.tiled do return false
	cells := AGENT_TEST_MAP.cells
	tc := AGENT_TEST_MAP.tiled_tile_cells
	step := AGENT_TEST_MAP.tiled_step
	tiles := AGENT_TEST_MAP.tiled_tiles
	if cells == 0 || tc == 0 || step == 0 || tiles == 0 do return false
	out^ = Core.Terrain_Source_Desc{
		version      = 1,
		cells        = cells,
		cell_size    = AGENT_TEST_MAP.cell_size,
		height_scale = 1,
		origin       = AGENT_TEST_MAP.origin,
		mip_count    = 1,
		read_tile    = agent_test_map_read_tile,
		user         = rawptr(&AGENT_TEST_MAP),
	}
	out.mips[0] = Core.Terrain_Source_Mip{
		step       = step,
		tile_cells = tc,
		tiles_x    = tiles,
		tiles_z    = tiles,
		overlap    = 1,
		format     = .F32,
		tile_count = tiles * tiles,
	}
	return true
}

@(private)
agent_test_map_active_name :: proc() -> string {
	if !AGENT_TEST_MAP.active do return ""
	return "CCdemo"
}

@(private)
agent_test_map_active_id :: proc() -> u64 {
	return AGENT_TEST_MAP.map_id
}

@(private)
agent_test_set_flat_map :: proc(cells: u32, cell_size: f32, origin: [3]f32, height: f32) {
	if AGENT_TEST_MAP.heights != nil do delete(AGENT_TEST_MAP.heights)
	count := (int(cells) + 1) * (int(cells) + 1)
	heights := make([]f32, count, context.allocator)
	for &h in heights do h = height
	AGENT_TEST_MAP = Agent_Test_Map{
		active    = true,
		cells     = cells,
		cell_size = cell_size,
		origin    = origin,
		heights   = heights,
		map_id    = AGENT_TEST_MAP.map_id + 1,
	}
}

@(private)
agent_test_set_tiled_map :: proc(
	cells: u32,
	cell_size: f32,
	origin: [3]f32,
	step: u32,
	tile_cells: u32,
	tiles: u32,
	gradient: f32,
) {
	if AGENT_TEST_MAP.heights != nil {
		delete(AGENT_TEST_MAP.heights)
		AGENT_TEST_MAP.heights = nil
	}
	AGENT_TEST_MAP = Agent_Test_Map{
		active           = true,
		cells            = cells,
		cell_size        = cell_size,
		origin           = origin,
		map_id           = AGENT_TEST_MAP.map_id + 1,
		tiled            = true,
		tiled_step       = step,
		tiled_tile_cells = tile_cells,
		tiled_tiles      = tiles,
		tiled_gradient   = gradient,
	}
}

@(private)
agent_test_clear_map :: proc() {
	if AGENT_TEST_MAP.heights != nil {
		delete(AGENT_TEST_MAP.heights)
		AGENT_TEST_MAP.heights = nil
	}
	AGENT_TEST_MAP.active = false
	AGENT_TEST_MAP.cells = 0
}

@(private)
Agent_Test_Env :: struct {
	registry:       Core.Service_Registry,
	nav_svc:        Core.Nav_Service_ABI,
	map_abi:        Core.Map_DB_Service_ABI,
	initialized:    bool,
}

@(private)
agent_test_env_init :: proc(env: ^Agent_Test_Env) -> bool {
	if env == nil do return false
	MODULE_STATE_VALUE.allocator = context.allocator
	nav_runtime_init(&MODULE_STATE_VALUE.nav_runtime, context.allocator)
	MODULE_STATE_VALUE.initialized = true

	if !Core.service_registry_init(&env.registry, context.allocator) do return false
	env.map_abi = Core.Map_DB_Service_ABI{
		has_map             = agent_test_map_has_map,
		terrain_info        = agent_test_map_terrain_info,
		terrain_copy        = agent_test_map_terrain_copy,
		terrain_materialize = agent_test_map_terrain_materialize,
		terrain_source      = agent_test_map_terrain_source,
		active_map_name     = agent_test_map_active_name,
		active_map_id       = agent_test_map_active_id,
	}
	nav_service_build_vtable(&env.nav_svc)
	if _, ok := Core.service_register(
		&env.registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.NAV_SERVICE_NAME,
			instance = cast(rawptr)&env.nav_svc,
		},
	); !ok {
		return false
	}
	if _, ok := Core.service_register(
		&env.registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.MAPDB_SERVICE_NAME,
			instance = cast(rawptr)&env.map_abi,
		},
	); !ok {
		return false
	}
	Core.engine_sdk_bind_registry(&env.registry)
	env.initialized = true
	return true
}

@(private)
agent_test_env_destroy :: proc(env: ^Agent_Test_Env) {
	Core.engine_sdk_bind_registry(nil)
	if env.initialized {
		Core.service_registry_destroy(&env.registry)
		env.initialized = false
	}
	if MODULE_STATE_VALUE.initialized {
		nav_runtime_destroy(&MODULE_STATE_VALUE.nav_runtime)
		MODULE_STATE_VALUE.initialized = false
	}
}

@(private)
agent_test_pump_until_ready :: proc(
	handle: Core.Nav_World_Handle,
	budget: u32 = 512,
	max_iters := 10000,
) -> bool {
	for _ in 0 ..< max_iters {
		if Core.engine_nav_world_ready(handle) do return true
		if Core.engine_nav_world_pump(handle, budget) do return true
	}
	return Core.engine_nav_world_ready(handle)
}

@(test)
nav_grid_builds_async_and_answers_queries :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	cells := u32(16)
	cell_size := f32(2.0)
	origin := [3]f32{-16, 0, -16}
	stride := int(cells) + 1
	heights := make([]f32, stride * stride, context.allocator)
	defer delete(heights, context.allocator)

	world := Core.engine_nav_world_create(Core.Nav_Build_Desc{
		origin    = origin,
		cells     = cells,
		cell_size = cell_size,
		heights   = raw_data(heights),
	})
	if world == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_nav_world_destroy(world)

	status, ok := Core.engine_nav_world_status(world)
	testing.expect(t, ok)
	testing.expect_value(t, status.status, Core.Nav_Status.Building)

	// Queries fail safely while the build is pending.
	testing.expect(t, !Core.engine_nav_is_walkable(world, {0, 0, 0}))
	count, path_ok := Core.engine_nav_find_path(world, {-8, 0, -8}, {8, 0, 8})
	testing.expect(t, !path_ok)
	testing.expect_value(t, count, u32(0))

	Core.engine_nav_world_pump(world, 128)
	status, _ = Core.engine_nav_world_status(world)
	testing.expect_value(t, status.status, Core.Nav_Status.Building)
	testing.expect(t, status.progress > 0 && status.progress < 1)

	if !agent_test_pump_until_ready(world) {
		testing.fail(t)
		return
	}
	status, _ = Core.engine_nav_world_status(world)
	testing.expect_value(t, status.status, Core.Nav_Status.Ready)
	testing.expect_value(t, status.progress, f32(1))
	testing.expect_value(t, status.grid_width, u32(64))
	testing.expect_value(t, status.grid_height, u32(64))
	testing.expect(t, status.revision >= 1)

	testing.expect(t, Core.engine_nav_is_walkable(world, {0, 0, 0}))
	testing.expect(t, !Core.engine_nav_is_walkable(world, {100, 0, 100}))

	start := mth.Vec3{-12, 0, -12}
	goal := mth.Vec3{12, 0, 12}
	count, path_ok = Core.engine_nav_find_path(world, start, goal)
	testing.expect(t, path_ok)
	testing.expect(t, count >= 2)

	path := make([]mth.Vec3, int(count), context.allocator)
	defer delete(path, context.allocator)
	got, got_ok := Core.engine_nav_find_path(world, start, goal, {}, path)
	testing.expect(t, got_ok)
	testing.expect_value(t, got, count)
	testing.expectf(t, abs(path[0][0] - start[0]) <= 1.0, "path start x=%f", path[0][0])
	testing.expectf(t, abs(path[0][2] - start[2]) <= 1.0, "path start z=%f", path[0][2])
	last := path[len(path) - 1]
	testing.expectf(t, abs(last[0] - goal[0]) <= 1.0, "path end x=%f", last[0])
	testing.expectf(t, abs(last[2] - goal[2]) <= 1.0, "path end z=%f", last[2])
	for point in path {
		testing.expectf(t, abs(point[1]) < 0.01, "path stays on terrain y=%f", point[1])
	}

	// Border cells within the agent radius are eroded; the nearest walkable cell
	// center is one cell inward.
	near, near_ok := Core.engine_nav_nearest_walkable(world, {-17, 0, -17}, 3.0)
	testing.expect(t, near_ok)
	testing.expectf(t, abs(near[0] + 15.25) < 0.01, "nearest x=%f", near[0])
	testing.expectf(t, abs(near[2] + 15.25) < 0.01, "nearest z=%f", near[2])
	testing.expect(t, Core.engine_nav_is_walkable(world, near))

	random_a, random_ok := Core.engine_nav_random_reachable_point(world, {0, 0, 0}, 6.0, 42)
	testing.expect(t, random_ok)
	testing.expect(t, Core.engine_nav_is_walkable(world, random_a))
	dx := random_a[0]
	dz := random_a[2]
	testing.expectf(t, dx * dx + dz * dz <= 6.75 * 6.75, "random target within radius")
	random_b, random_b_ok := Core.engine_nav_random_reachable_point(world, {0, 0, 0}, 6.0, 42)
	testing.expect(t, random_b_ok)
	testing.expect_value(t, random_b, random_a)

	testing.expect(
		t,
		Core.engine_nav_line_walkable(world, {-4, 0, -4}, {4, 0, 4}),
	)
}

@(test)
nav_obstacles_erode_by_agent_radius :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	cells := u32(16)
	stride := int(cells) + 1
	heights := make([]f32, stride * stride, context.allocator)
	defer delete(heights, context.allocator)
	// Wall spanning the full Z extent at X = 0.
	wall := [1]Core.Nav_Static_Box {
		{center = {0, 2, 0}, half_extents = {1, 4, 16}},
	}
	world := Core.engine_nav_world_create(Core.Nav_Build_Desc{
		origin         = {-16, 0, -16},
		cells          = cells,
		cell_size      = 2.0,
		heights        = raw_data(heights),
		obstacles      = raw_data(wall[:]),
		obstacle_count = u32(len(wall)),
	})
	if world == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_nav_world_destroy(world)
	if !agent_test_pump_until_ready(world) {
		testing.fail(t)
		return
	}

	testing.expect(t, !Core.engine_nav_is_walkable(world, {0, 0, 0}))
	_, path_ok := Core.engine_nav_find_path(world, {-8, 0, 0}, {8, 0, 0})
	testing.expect(t, !path_ok, "wall blocks the only crossing")

	// Cell center at x=1.25 is adjacent to the wall: walkable for a tiny agent,
	// eroded away for the default 0.35 m radius.
	testing.expect(t, !Core.engine_nav_is_walkable(world, {1.25, 0, 0}))
	testing.expect(t, Core.engine_nav_is_walkable(
		world,
		{1.25, 0, 0},
		Core.Nav_Query_Filter{agent_radius = 0.1},
	))
}

@(test)
nav_rejects_steep_slope_and_rebuilds :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	cells := u32(8)
	stride := int(cells) + 1
	heights := make([]f32, stride * stride, context.allocator)
	defer delete(heights, context.allocator)
	// 3 m rise per 1 m horizontal cell -> far beyond the default 45° limit.
	for z in 0 ..< stride {
		for x in 0 ..< stride {
			heights[z * stride + x] = f32(x) * 6.0
		}
	}
	desc := Core.Nav_Build_Desc{
		origin    = {-4, 0, -4},
		cells     = cells,
		cell_size = 2.0,
		heights   = raw_data(heights),
	}
	world := Core.engine_nav_world_create(desc)
	if world == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_nav_world_destroy(world)
	if !agent_test_pump_until_ready(world) {
		testing.fail(t)
		return
	}
	testing.expect(t, !Core.engine_nav_is_walkable(world, {0, 0, 0}))

	// Rebuild with flat terrain using the same handle.
	for &h in heights do h = 0
	testing.expect(t, Core.engine_nav_world_rebuild(world, desc))
	status, ok := Core.engine_nav_world_status(world)
	testing.expect(t, ok)
	testing.expect_value(t, status.status, Core.Nav_Status.Building)
	if !agent_test_pump_until_ready(world) {
		testing.fail(t)
		return
	}
	testing.expect(t, Core.engine_nav_is_walkable(world, {0, 0, 0}))
	status, _ = Core.engine_nav_world_status(world)
	testing.expect(t, status.revision >= 2)
}

@(test)
nav_default_world_tracks_map_terrain_and_rebuilds :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	agent_test_set_flat_map(8, 4.0, {-16, 0, -16}, 0)

	handle := Core.engine_nav_default_world()
	if handle == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	status, ok := Core.engine_nav_world_status(handle)
	testing.expect(t, ok)
	testing.expect_value(t, status.status, Core.Nav_Status.Building)

	for _ in 0 ..< 32 {
		nav_update_system(nil)
		if Core.engine_nav_world_ready(handle) do break
	}
	testing.expect(t, Core.engine_nav_world_ready(handle))
	testing.expect(t, Core.engine_nav_is_walkable(handle, {0, 0, 0}))
	first_info, _ := Core.engine_nav_world_status(handle)
	first_revision := first_info.revision

	// A map change rebuilds the auto world asynchronously.
	AGENT_TEST_MAP.map_id += 1
	same_handle := Core.engine_nav_default_world()
	testing.expect_value(t, same_handle, handle)
	status, _ = Core.engine_nav_world_status(handle)
	testing.expect_value(t, status.status, Core.Nav_Status.Building)
	testing.expect(t, !Core.engine_nav_is_walkable(handle, {0, 0, 0}))

	for _ in 0 ..< 32 {
		nav_update_system(nil)
		if Core.engine_nav_world_ready(handle) do break
	}
	testing.expect(t, Core.engine_nav_world_ready(handle))
	second_info, _ := Core.engine_nav_world_status(handle)
	testing.expect(t, second_info.revision > first_revision)

	// Unloading the map drops the default world.
	AGENT_TEST_MAP.active = false
	testing.expect_value(t, Core.engine_nav_default_world(), Core.NAV_WORLD_HANDLE_INVALID)
	_, status_ok := Core.engine_nav_world_status(handle)
	testing.expect(t, !status_ok)
}

@(test)
nav_filter_normalizes_defaults :: proc(t: ^testing.T) {
	filter := Core.nav_query_filter_normalized(Core.Nav_Query_Filter{})
	testing.expect_value(t, filter.agent_radius, Core.NAV_DEFAULT_AGENT_RADIUS)
	testing.expect_value(t, filter.agent_height, Core.NAV_DEFAULT_AGENT_HEIGHT)
	testing.expect_value(t, filter.walkable_slope, Core.NAV_DEFAULT_WALKABLE_SLOPE)
	testing.expect_value(t, filter.step_height, Core.NAV_DEFAULT_STEP_HEIGHT)
	testing.expect_value(t, filter.area_mask, Core.NAV_DEFAULT_AREA_MASK)
	testing.expect_value(t, filter.slope_cost, f32(0))
	testing.expect_value(t, filter.obstacle_cost, f32(0))

	character := Core.nav_query_filter_character(0.4, 0.95, 0.6, 0.4)
	testing.expect_value(t, character.agent_radius, f32(0.4))
	testing.expect_value(t, character.agent_height, f32(1.9))
	testing.expect_value(t, character.slope_cost, f32(0))
	testing.expect_value(t, character.obstacle_cost, f32(0))

	vehicle := Core.nav_query_filter_vehicle(1.5, 3.0)
	testing.expect_value(t, vehicle.agent_radius, f32(1.5))
	testing.expect_value(t, vehicle.agent_height, f32(3.0))
	testing.expect(t, vehicle.slope_cost > 0)
	testing.expect(t, vehicle.obstacle_cost > 0)

	custom := Core.nav_query_filter_normalized(Core.Nav_Query_Filter{
		agent_radius   = 1.0,
		agent_height   = 2.5,
		walkable_slope = 0.5,
		step_height    = 0.6,
		area_mask      = 2,
		slope_cost     = -2,
	})
	testing.expect_value(t, custom.agent_radius, f32(1.0))
	testing.expect_value(t, custom.step_height, f32(0.6))
	testing.expect_value(t, custom.area_mask, u32(2))
	testing.expect_value(t, custom.slope_cost, f32(0))
}

@(private)
nav_test_path_length :: proc(path: []mth.Vec3) -> f32 {
	length := f32(0)
	for i in 1 ..< len(path) {
		dx := path[i][0] - path[i - 1][0]
		dz := path[i][2] - path[i - 1][2]
		length += f32(math.sqrt(f64(dx * dx + dz * dz)))
	}
	return length
}

@(test)
nav_vehicle_profile_prefers_flatter_terrain:: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	cells := u32(16)
	stride := int(cells) + 1
	heights := make([]f32, stride * stride, context.allocator)
	defer delete(heights, context.allocator)
	for z in 0 ..< stride {
		for x in 0 ..< stride {
			wx := f32(-16 + x * 2)
			wz := f32(-16 + z * 2)
			dist := f32(math.sqrt(f64(wx * wx + wz * wz)))
			heights[z * stride + x] = max(3.0 - 0.5 * dist, f32(0))
		}
	}
	world := Core.engine_nav_world_create(Core.Nav_Build_Desc{
		origin    = {-16, 0, -16},
		cells     = cells,
		cell_size = 2.0,
		heights   = raw_data(heights),
	})
	if world == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_nav_world_destroy(world)
	if !agent_test_pump_until_ready(world) {
		testing.fail(t)
		return
	}

	start := mth.Vec3{-13, 0, 0}
	goal := mth.Vec3{13, 0, 0}
	character_filter := Core.nav_query_filter_character()
	count, ok := Core.engine_nav_find_path(world, start, goal, character_filter)
	testing.expect(t, ok)
	character_path := make([]mth.Vec3, int(count), context.allocator)
	defer delete(character_path, context.allocator)
	_, ok = Core.engine_nav_find_path(world, start, goal, character_filter, character_path)
	testing.expect(t, ok)

	// Same width, slope preference only: vehicle detours around the hill.
	vehicle_filter := Core.nav_query_filter_vehicle(0.35, 1.8, 0.785398, 0.35, 8.0, 0.0)
	count, ok = Core.engine_nav_find_path(world, start, goal, vehicle_filter)
	testing.expect(t, ok)
	vehicle_path := make([]mth.Vec3, int(count), context.allocator)
	defer delete(vehicle_path, context.allocator)
	_, ok = Core.engine_nav_find_path(world, start, goal, vehicle_filter, vehicle_path)
	testing.expect(t, ok)

	char_len := nav_test_path_length(character_path)
	vehicle_len := nav_test_path_length(vehicle_path)
	testing.expectf(
		t,
		vehicle_len > char_len + 1.0,
		"vehicle should detour over flatter terrain (character=%f vehicle=%f)",
		char_len, vehicle_len,
	)
}

@(test)
nav_vehicle_profile_prefers_less_obstacle_dense_routes :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	cells := u32(32)
	stride := int(cells) + 1
	heights := make([]f32, stride * stride, context.allocator)
	defer delete(heights, context.allocator)
	// Two walls form a narrow 4 m corridor across the middle of the map.
	// The straight route through it is short but obstacle-dense; detouring
	// around the wall ends is slightly longer but stays in open space.
	obstacles := [2]Core.Nav_Static_Box {
		{center = {0, 2, 2.5}, half_extents = {12, 4, 0.5}},
		{center = {0, 2, -2.5}, half_extents = {12, 4, 0.5}},
	}
	world := Core.engine_nav_world_create(Core.Nav_Build_Desc{
		origin         = {-32, 0, -32},
		cells          = cells,
		cell_size      = 2.0,
		heights        = raw_data(heights),
		obstacles      = raw_data(obstacles[:]),
		obstacle_count = u32(len(obstacles)),
	})
	if world == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_nav_world_destroy(world)
	if !agent_test_pump_until_ready(world, 4096) {
		testing.fail(t)
		return
	}

	start := mth.Vec3{-16, 0, 0}
	goal := mth.Vec3{16, 0, 0}
	character_filter := Core.nav_query_filter_character()
	count, ok := Core.engine_nav_find_path(world, start, goal, character_filter)
	testing.expect(t, ok)
	character_path := make([]mth.Vec3, int(count), context.allocator)
	defer delete(character_path, context.allocator)
	_, ok = Core.engine_nav_find_path(world, start, goal, character_filter, character_path)
	testing.expect(t, ok)

	// Wider vehicle profile: prefers the open detour around the wall ends over
	// squeezing through the obstacle-dense corridor.
	vehicle_filter := Core.nav_query_filter_vehicle()
	count, ok = Core.engine_nav_find_path(world, start, goal, vehicle_filter)
	testing.expect(t, ok)
	vehicle_path := make([]mth.Vec3, int(count), context.allocator)
	defer delete(vehicle_path, context.allocator)
	_, ok = Core.engine_nav_find_path(world, start, goal, vehicle_filter, vehicle_path)
	testing.expect(t, ok)

	char_max_z := f32(0)
	for point in character_path {
		if abs(point[2]) > char_max_z do char_max_z = abs(point[2])
	}
	vehicle_max_z := f32(0)
	for point in vehicle_path {
		if abs(point[2]) > vehicle_max_z do vehicle_max_z = abs(point[2])
	}
	testing.expectf(
		t,
		vehicle_max_z > 2.0 && vehicle_max_z > char_max_z + 1.0,
		"vehicle should take the open route (character max z=%f vehicle max z=%f)",
		char_max_z, vehicle_max_z,
	)
}

@(test)
nav_paged_tiled_world_handles_large_terrain :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	// 1024 authored cells at 2 m with 0.5 m nav cells gives a 4096 x 4096 nav
	// grid (~16.7M cells), far above the legacy flat-grid budget.
	cells := u32(1024)
	cell_size := f32(2.0)
	origin := [3]f32{-1024, 0, -1024}
	agent_test_set_tiled_map(cells, cell_size, origin, 2, 64, 8, 0.01)

	handle := Core.engine_nav_default_world()
	if handle == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	if !agent_test_pump_until_ready(handle, 1024) {
		status, _ := Core.engine_nav_world_status(handle)
		testing.expectf(t, false, "paged nav build failed: %s", status.error)
		return
	}
	status, ok := Core.engine_nav_world_status(handle)
	testing.expect(t, ok)
	testing.expect_value(t, status.status, Core.Nav_Status.Ready)
	testing.expect_value(t, status.grid_width, u32(4096))
	testing.expect_value(t, status.grid_height, u32(4096))

	world := MODULE_STATE_VALUE.nav_runtime.worlds[handle]
	if world == nil {
		testing.fail(t)
		return
	}
	testing.expect(t, world.paged)
	testing.expect(t, world.terrain_tiled)
	testing.expect(t, len(world.cells) == 0, "paged world must not materialize cells")
	testing.expect(t, len(world.heights) == 0, "tiled world must not materialize heights")
	testing.expect(t, len(world.a_star_g) == 0, "paged world must not allocate grid A* scratch")

	testing.expect(t, Core.engine_nav_is_walkable(handle, {0, 0, 0}))
	testing.expect(t, !Core.engine_nav_is_walkable(handle, {3000, 0, 3000}))

	start := mth.Vec3{-100, 0, -100}
	goal := mth.Vec3{100, 0, 100}
	count, path_ok := Core.engine_nav_find_path(handle, start, goal)
	testing.expect(t, path_ok)
	testing.expect(t, count >= 2)
	path := make([]mth.Vec3, int(count), context.allocator)
	defer delete(path, context.allocator)
	got, got_ok := Core.engine_nav_find_path(handle, start, goal, {}, path)
	testing.expect(t, got_ok)
	testing.expect_value(t, got, count)
	last := path[len(path) - 1]
	testing.expectf(t, abs(last[0] - goal[0]) <= 1.0, "path end x=%f", last[0])
	testing.expectf(t, abs(last[2] - goal[2]) <= 1.0, "path end z=%f", last[2])
	testing.expect(t, Core.engine_nav_line_walkable(handle, {-20, 0, -20}, {20, 0, 20}))

	near, near_ok := Core.engine_nav_nearest_walkable(handle, {-1000, 0, 500}, 4.0)
	testing.expect(t, near_ok)
	testing.expect(t, Core.engine_nav_is_walkable(handle, near))

	// Page and tile caches stay bounded regardless of world size.
	valid_pages := 0
	for page in world.pages {
		if page.valid do valid_pages += 1
	}
	testing.expect(t, valid_pages > 0 && valid_pages <= NAV_PAGE_CAP)
	testing.expect(t, len(world.page_table) == valid_pages)
	valid_tiles := 0
	for tile in world.tile_pages {
		if tile.valid do valid_tiles += 1
	}
	testing.expect(t, valid_tiles > 0 && valid_tiles <= world.tile_page_cap)
	testing.expect(t, len(world.tile_table) == valid_tiles)
	testing.expect(t, len(world.paged_state) < 200_000, "sparse A* state stays local")

	// Obstacles rasterize and erode through the lazily built page halo.
	wall := [1]Core.Nav_Static_Box{
		{center = {0, 2, 0}, half_extents = {1, 4, 20}},
	}
	wall_world := Core.engine_nav_world_create(Core.Nav_Build_Desc{
		obstacles      = raw_data(wall[:]),
		obstacle_count = u32(len(wall)),
	})
	if wall_world == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_nav_world_destroy(wall_world)
	if !agent_test_pump_until_ready(wall_world, 1024) {
		testing.fail(t)
		return
	}
	testing.expect(t, !Core.engine_nav_is_walkable(wall_world, {1.25, 0, 0}))
	testing.expect(t, Core.engine_nav_is_walkable(
		wall_world,
		{1.25, 0, 0},
		Core.Nav_Query_Filter{agent_radius = 0.1},
	))

	// A map change rebuilds the default paged world and clears lazy caches.
	AGENT_TEST_MAP.map_id += 1
	same_handle := Core.engine_nav_default_world()
	testing.expect_value(t, same_handle, handle)
	status, _ = Core.engine_nav_world_status(handle)
	testing.expect_value(t, status.status, Core.Nav_Status.Building)
	if !agent_test_pump_until_ready(handle, 1024) {
		testing.fail(t)
		return
	}
	testing.expect(t, Core.engine_nav_is_walkable(handle, {0, 0, 0}))
}
