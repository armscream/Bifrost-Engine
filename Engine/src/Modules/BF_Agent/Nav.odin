// BF_Agent/Nav.odin
//
// Terrain-aware grid navmesh implementing Core.Nav_Service_ABI. Builds an
// 8-connected walkable cell graph from the map's authored terrain heightfield
// (or explicit caller-supplied heights) plus static box footprints, computes a
// clearance field for agent-radius erosion, and answers path / nearest /
// random-reachable / walkability queries with reused scratch storage. A* uses
// uniform distance for capsule profiles and optional slope/obstacle-density
// cost weights for wide profiles such as vehicles.
//
// Builds are incremental: world_create starts in .Building and world_pump /
// the BF_Agent.NavUpdate DAG system advances a bounded number of cells per
// frame. Queries fail safely until the world reaches .Ready.
package BF_Agent

import "base:runtime"
import "core:log"
import "core:math"
import "core:strings"
import Core "../../Core"
import mth "../../Core/BF_Math"

NAV_MAX_GRID_CELLS      :: 2_000_000
NAV_MAX_TERRAIN_SAMPLES :: 4_000_000
NAV_CLEARANCE_INF       :: f32(1.0e9)
NAV_SQRT2               :: f32(1.41421356)
NAV_PUMP_DEFAULT_BUDGET :: u32(16384)

Nav_Build_Phase :: enum u8 {
	Cells,
	Clearance_Forward,
	Clearance_Backward,
	Ready,
	Failed,
}

Nav_Cell :: struct {
	height:    f32,
	slope:     f32,
	clearance: f32,
	area:      u32,
}

Nav_Heap_Node :: struct {
	index: i32,
	f:     f32,
}

Nav_World :: struct {
	allocator: runtime.Allocator,
	handle:    Core.Nav_World_Handle,

	status:   Core.Nav_Status,
	phase:    Nav_Build_Phase,
	progress: f32,
	error:    string,
	revision: u64,

	filter:        Core.Nav_Query_Filter,
	obstacles:     [dynamic]Core.Nav_Static_Box,
	terrain_origin: [3]f32,
	terrain_cells:  u32,
	terrain_cell_size: f32,
	heights:       []f32,

	grid_w:         int,
	grid_h:         int,
	grid_origin:    [3]f32,
	grid_cell_size: f32,
	cells:          []Nav_Cell,

	cursor:    int,
	work_done: int,
	work_total: int,

	query_gen:    u32,
	a_star_g:     []f32,
	a_star_came:  []i32,
	a_star_visit: []u32,
	a_star_closed: []u32,
	heap:         [dynamic]Nav_Heap_Node,
	cell_path:    []i32,
	cell_path_cost: []f32,
}

Nav_Runtime :: struct {
	allocator: runtime.Allocator,
	worlds:    map[Core.Nav_World_Handle]^Nav_World,
	next_handle: u32,

	default_world:       Core.Nav_World_Handle,
	default_map_id:      u64,
	default_has_terrain: bool,
	default_cells:       u32,
	default_cell_size:   f32,
	default_origin:      [3]f32,
	default_tiled:       bool,
}

nav_runtime_init :: proc(rt: ^Nav_Runtime, allocator := context.allocator) {
	if rt == nil do return
	rt.allocator = allocator
	rt.worlds = make(map[Core.Nav_World_Handle]^Nav_World, allocator)
	rt.next_handle = 0
	rt.default_world = Core.NAV_WORLD_HANDLE_INVALID
	rt.default_has_terrain = false
}

nav_runtime_destroy :: proc(rt: ^Nav_Runtime) {
	if rt == nil do return
	for _, world in rt.worlds {
		nav_world_destroy_data(world)
	}
	delete(rt.worlds)
	rt.worlds = nil
	rt.next_handle = 0
	rt.default_world = Core.NAV_WORLD_HANDLE_INVALID
	rt.default_has_terrain = false
}

@(private = "file")
nav_runtime_alloc_handle :: proc(rt: ^Nav_Runtime) -> Core.Nav_World_Handle {
	rt.next_handle += 1
	if rt.next_handle == 0 do rt.next_handle = 1
	return Core.Nav_World_Handle(rt.next_handle)
}

@(private = "file")
nav_world_get :: proc(rt: ^Nav_Runtime, handle: Core.Nav_World_Handle) -> ^Nav_World {
	if rt == nil || handle == Core.NAV_WORLD_HANDLE_INVALID do return nil
	if world, ok := rt.worlds[handle]; ok do return world
	return nil
}

@(private = "file")
nav_world_set_error :: proc(world: ^Nav_World, message: string) {
	if world == nil do return
	if len(world.error) > 0 {
		delete(world.error, world.allocator)
		world.error = ""
	}
	if len(message) > 0 do world.error = strings.clone(message, world.allocator)
}

@(private = "file")
nav_world_clear_arrays :: proc(world: ^Nav_World) {
	if world == nil do return
	if world.heights != nil { delete(world.heights, world.allocator); world.heights = nil }
	if world.cells != nil { delete(world.cells, world.allocator); world.cells = nil }
	if world.a_star_g != nil { delete(world.a_star_g, world.allocator); world.a_star_g = nil }
	if world.a_star_came != nil { delete(world.a_star_came, world.allocator); world.a_star_came = nil }
	if world.a_star_visit != nil { delete(world.a_star_visit, world.allocator); world.a_star_visit = nil }
	if world.a_star_closed != nil { delete(world.a_star_closed, world.allocator); world.a_star_closed = nil }
	if world.heap != nil { delete(world.heap); world.heap = nil }
	if world.cell_path != nil { delete(world.cell_path, world.allocator); world.cell_path = nil }
	if world.cell_path_cost != nil { delete(world.cell_path_cost, world.allocator); world.cell_path_cost = nil }
	if world.obstacles != nil { delete(world.obstacles); world.obstacles = nil }
}

@(private = "file")
nav_world_destroy_data :: proc(world: ^Nav_World) {
	if world == nil do return
	nav_world_clear_arrays(world)
	if len(world.error) > 0 {
		delete(world.error, world.allocator)
		world.error = ""
	}
	free(world, world.allocator)
}

@(private = "file")
nav_world_fail :: proc(world: ^Nav_World, message: string) {
	if world == nil do return
	nav_world_clear_arrays(world)
	world.status = .Failed
	world.phase = .Failed
	world.progress = 1
	nav_world_set_error(world, message)
}

@(private = "file")
nav_sample_height :: proc(world: ^Nav_World, x, z: f32) -> (height: f32, ok: bool) {
	if world == nil || len(world.heights) == 0 || !(world.terrain_cell_size > 0) do return 0, false
	cells := f32(world.terrain_cells)
	fx := (x - world.terrain_origin[0]) / world.terrain_cell_size
	fz := (z - world.terrain_origin[2]) / world.terrain_cell_size
	if fx < 0 || fz < 0 || fx > cells || fz > cells do return 0, false
	width := int(world.terrain_cells) + 1
	x0 := int(math.floor(f64(fx)))
	z0 := int(math.floor(f64(fz)))
	x1 := min(x0 + 1, int(world.terrain_cells))
	z1 := min(z0 + 1, int(world.terrain_cells))
	tx := fx - f32(x0)
	tz := fz - f32(z0)
	h00 := world.heights[z0 * width + x0]
	h10 := world.heights[z0 * width + x1]
	h01 := world.heights[z1 * width + x0]
	h11 := world.heights[z1 * width + x1]
	top := mth.lerp(h00, h10, tx)
	bottom := mth.lerp(h01, h11, tx)
	return mth.lerp(top, bottom, tz), true
}

@(private = "file")
nav_build_cells_range :: proc(world: ^Nav_World, start, end: int) {
	cs := world.grid_cell_size
	filter := world.filter
	for index in start ..< end {
		cx := index % world.grid_w
		cz := index / world.grid_w
		x := world.grid_origin[0] + (f32(cx) + 0.5) * cs
		z := world.grid_origin[2] + (f32(cz) + 0.5) * cs
		cell := &world.cells[index]
		cell^ = Nav_Cell{clearance = NAV_CLEARANCE_INF}

		h, ok := nav_sample_height(world, x, z)
		if !ok {
			cell.area = 0
			cell.clearance = 0
			continue
		}
		cell.height = h

		delta := max(cs * 0.5, world.terrain_cell_size * 0.5)
		h_l, ok_l := nav_sample_height(world, x - delta, z)
		if !ok_l do h_l = h
		h_r, ok_r := nav_sample_height(world, x + delta, z)
		if !ok_r do h_r = h
		h_d, ok_d := nav_sample_height(world, x, z - delta)
		if !ok_d do h_d = h
		h_u, ok_u := nav_sample_height(world, x, z + delta)
		if !ok_u do h_u = h
		dhdx := (h_r - h_l) / (delta * 2.0)
		dhdz := (h_u - h_d) / (delta * 2.0)
		slope := f32(math.atan(math.sqrt(f64(dhdx * dhdx + dhdz * dhdz))))
		cell.slope = slope

		// Slope is evaluated per query filter (characters and wide profiles can
		// expose different limits); the build stores the slope for path cost and
		// walkability checks. Only static footprints block at build time.
		blocked := false
		for obs in world.obstacles {
			he := obs.half_extents
			if !(he[0] > 0) || !(he[1] > 0) || !(he[2] > 0) do continue
			if abs(x - obs.center[0]) > he[0] do continue
			if abs(z - obs.center[2]) > he[2] do continue
			if obs.center[1] + he[1] <= h do continue
			if obs.center[1] - he[1] >= h + filter.agent_height do continue
			blocked = true
			break
		}
		if blocked {
			cell.area = 0
			cell.clearance = 0
		} else {
			cell.area = Core.NAV_AREA_WALKABLE
			cell.clearance = NAV_CLEARANCE_INF
		}
	}
}

@(private = "file")
nav_clearance_forward_range :: proc(world: ^Nav_World, start, end: int) {
	cs := world.grid_cell_size
	w := world.grid_w
	for index in start ..< end {
		cell := &world.cells[index]
		if cell.area == 0 {
			cell.clearance = 0
			continue
		}
		best := cell.clearance
		cx := index % w
		cz := index / w
		if cx > 0 {
			d := world.cells[index - 1].clearance + cs
			if d < best do best = d
		}
		if cz > 0 {
			d := world.cells[index - w].clearance + cs
			if d < best do best = d
			if cx > 0 {
				d2 := world.cells[index - w - 1].clearance + cs * NAV_SQRT2
				if d2 < best do best = d2
			}
			if cx + 1 < w {
				d2 := world.cells[index - w + 1].clearance + cs * NAV_SQRT2
				if d2 < best do best = d2
			}
		}
		cell.clearance = best
	}
}

@(private = "file")
nav_clearance_backward_range :: proc(world: ^Nav_World, processed: int, count: int) {
	cs := world.grid_cell_size
	w := world.grid_w
	h := world.grid_h
	grid_cells := w * h
	for k in 0 ..< count {
		index := grid_cells - 1 - (processed + k)
		cell := &world.cells[index]
		if cell.area == 0 {
			cell.clearance = 0
			continue
		}
		best := cell.clearance
		cx := index % w
		cz := index / w
		if cx + 1 < w {
			d := world.cells[index + 1].clearance + cs
			if d < best do best = d
		}
		if cz + 1 < h {
			d := world.cells[index + w].clearance + cs
			if d < best do best = d
			if cx + 1 < w {
				d2 := world.cells[index + w + 1].clearance + cs * NAV_SQRT2
				if d2 < best do best = d2
			}
			if cx > 0 {
				d2 := world.cells[index + w - 1].clearance + cs * NAV_SQRT2
				if d2 < best do best = d2
			}
		}
		// Clearance is distance from the cell center to the nearest blocked
		// footprint edge or nav boundary. Chamfer propagation measured center
		// distances, so subtract half a cell to reach the blocked cell edge.
		boundary_cells := min(f32(cx) + 0.5, f32(w - cx) - 0.5)
		boundary_cells = min(boundary_cells, f32(cz) + 0.5)
		boundary_cells = min(boundary_cells, f32(h - cz) - 0.5)
		boundary := boundary_cells * cs
		if boundary < 0 do boundary = 0
		edge := boundary
		if best < NAV_CLEARANCE_INF * 0.5 {
			blocked_edge := max(best - cs * 0.5, f32(0))
			if blocked_edge < edge do edge = blocked_edge
		}
		cell.clearance = edge
	}
}

@(private = "file")
nav_world_alloc_scratch :: proc(world: ^Nav_World) -> bool {
	if world == nil do return false
	grid_cells := world.grid_w * world.grid_h
	if grid_cells <= 0 do return false
	world.a_star_g = make([]f32, grid_cells, world.allocator)
	world.a_star_came = make([]i32, grid_cells, world.allocator)
	world.a_star_visit = make([]u32, grid_cells, world.allocator)
	world.a_star_closed = make([]u32, grid_cells, world.allocator)
	world.heap = make([dynamic]Nav_Heap_Node, 0, grid_cells, world.allocator)
	world.cell_path = make([]i32, grid_cells, world.allocator)
	world.cell_path_cost = make([]f32, grid_cells, world.allocator)
	world.query_gen = 0
	if len(world.a_star_g) != grid_cells ||
	   len(world.a_star_came) != grid_cells ||
	   len(world.a_star_visit) != grid_cells ||
	   len(world.a_star_closed) != grid_cells ||
	   len(world.cell_path) != grid_cells ||
	   len(world.cell_path_cost) != grid_cells {
		return false
	}
	return true
}

@(private = "file")
nav_world_finish_build :: proc(world: ^Nav_World) {
	if world == nil do return
	if !nav_world_alloc_scratch(world) {
		nav_world_fail(world, "nav query scratch allocation failed")
		return
	}
	world.status = .Ready
	world.phase = .Ready
	world.progress = 1
	world.work_done = world.work_total
	world.revision += 1
}

@(private = "file")
nav_world_start_build :: proc(world: ^Nav_World, desc: Core.Nav_Build_Desc) -> bool {
	if world == nil do return false
	nav_world_clear_arrays(world)
	if len(world.error) > 0 {
		delete(world.error, world.allocator)
		world.error = ""
	}
	world.status = .Building
	world.phase = .Cells
	world.progress = 0
	world.cursor = 0
	world.work_done = 0
	world.work_total = 0
	world.filter = Core.nav_query_filter_normalized(desc.filter)
	world.grid_cell_size = desc.nav_cell_size > 0 ? desc.nav_cell_size : Core.NAV_DEFAULT_CELL_SIZE

	if desc.obstacles != nil && desc.obstacle_count > 0 {
		world.obstacles = make([dynamic]Core.Nav_Static_Box, 0, int(desc.obstacle_count), world.allocator)
		append(&world.obstacles, ..desc.obstacles[:desc.obstacle_count])
	}

	terrain_origin: [3]f32
	terrain_cells: u32
	terrain_cell_size: f32

	if desc.heights != nil && desc.cells > 0 && desc.cell_size > 0 {
		terrain_origin = desc.origin
		terrain_cells = desc.cells
		terrain_cell_size = desc.cell_size
		stride := int(terrain_cells) + 1
		samples := stride * stride
		if samples <= 0 || samples > NAV_MAX_TERRAIN_SAMPLES {
			nav_world_fail(world, "explicit terrain grid too large")
			return false
		}
		heights := make([]f32, samples, world.allocator)
		copy(heights, desc.heights[:samples])
		world.heights = heights
	} else {
		info: Core.Map_DB_Terrain_Info
		if !Core.engine_mapdb_has_map() || !Core.engine_mapdb_terrain_info(&info) ||
		   info.cells == 0 || !(info.cell_size > 0) {
			nav_world_fail(world, "map terrain unavailable")
			return false
		}
		terrain_origin = info.origin
		terrain_cells = info.cells
		terrain_cell_size = info.cell_size
		stride := int(terrain_cells) + 1
		samples := stride * stride
		if samples <= 0 || samples > NAV_MAX_TERRAIN_SAMPLES {
			nav_world_fail(world, "map terrain grid too large for navigation")
			return false
		}
		heights := make([]f32, samples, world.allocator)
		copied := false
		if info.tiled {
			copied = Core.engine_mapdb_terrain_materialize(raw_data(heights), u32(samples))
		} else {
			copied = Core.engine_mapdb_terrain_copy(raw_data(heights), u32(samples))
		}
		if !copied {
			delete(heights, world.allocator)
			nav_world_fail(world, "failed to read map terrain samples")
			return false
		}
		world.heights = heights
	}

	world.terrain_origin = terrain_origin
	world.terrain_cells = terrain_cells
	world.terrain_cell_size = terrain_cell_size
	world.grid_origin = terrain_origin

	extent := f32(terrain_cells) * terrain_cell_size
	world.grid_w = max(int(math.ceil(f64(extent / world.grid_cell_size))), 1)
	world.grid_h = world.grid_w
	grid_cells := world.grid_w * world.grid_h
	if grid_cells <= 0 || grid_cells > NAV_MAX_GRID_CELLS {
		nav_world_fail(world, "nav grid exceeds cell budget")
		return false
	}
	world.cells = make([]Nav_Cell, grid_cells, world.allocator)
	if len(world.cells) != grid_cells {
		nav_world_fail(world, "nav cell allocation failed")
		return false
	}
	world.work_total = grid_cells * 3
	return true
}

@(private = "file")
nav_world_pump_impl :: proc(world: ^Nav_World, budget_cells: u32) -> bool {
	if world == nil do return false
	if world.status != .Building do return world.status == .Ready
	remaining := int(budget_cells)
	if remaining <= 0 do remaining = int(NAV_PUMP_DEFAULT_BUDGET)
	grid_cells := world.grid_w * world.grid_h

	for remaining > 0 && world.status == .Building {
		#partial switch world.phase {
		case .Cells:
			n := min(remaining, grid_cells - world.cursor)
			if n > 0 {
				nav_build_cells_range(world, world.cursor, world.cursor + n)
				world.cursor += n
				world.work_done += n
				remaining -= n
			}
			if world.cursor >= grid_cells {
				world.phase = .Clearance_Forward
				world.cursor = 0
			}
		case .Clearance_Forward:
			n := min(remaining, grid_cells - world.cursor)
			if n > 0 {
				nav_clearance_forward_range(world, world.cursor, world.cursor + n)
				world.cursor += n
				world.work_done += n
				remaining -= n
			}
			if world.cursor >= grid_cells {
				world.phase = .Clearance_Backward
				world.cursor = 0
			}
		case .Clearance_Backward:
			n := min(remaining, grid_cells - world.cursor)
			if n > 0 {
				nav_clearance_backward_range(world, world.cursor, n)
				world.cursor += n
				world.work_done += n
				remaining -= n
			}
			if world.cursor >= grid_cells {
				nav_world_finish_build(world)
			}
		}
		if world.work_total > 0 {
			world.progress = clamp(f32(world.work_done) / f32(world.work_total), 0, 1)
		}
	}
	return world.status == .Ready
}

@(private = "file")
nav_world_create_impl :: proc(rt: ^Nav_Runtime, desc: Core.Nav_Build_Desc) -> Core.Nav_World_Handle {
	if rt == nil do return Core.NAV_WORLD_HANDLE_INVALID
	handle := nav_runtime_alloc_handle(rt)
	world := new(Nav_World, rt.allocator)
	if world == nil do return Core.NAV_WORLD_HANDLE_INVALID
	world.allocator = rt.allocator
	world.handle = handle
	world.status = .Building
	world.phase = .Cells
	rt.worlds[handle] = world
	_ = nav_world_start_build(world, desc)
	return handle
}

@(private = "file")
nav_world_rebuild_impl :: proc(rt: ^Nav_Runtime, handle: Core.Nav_World_Handle, desc: Core.Nav_Build_Desc) -> bool {
	world := nav_world_get(rt, handle)
	if world == nil do return false
	return nav_world_start_build(world, desc)
}

@(private = "file")
nav_world_destroy_impl :: proc(rt: ^Nav_Runtime, handle: Core.Nav_World_Handle) {
	if rt == nil || handle == Core.NAV_WORLD_HANDLE_INVALID do return
	world := nav_world_get(rt, handle)
	if world == nil do return
	delete_key(&rt.worlds, handle)
	if rt.default_world == handle do rt.default_world = Core.NAV_WORLD_HANDLE_INVALID
	nav_world_destroy_data(world)
}

//* CELL QUERIES

@(private = "file")
nav_cell_of_point :: proc(world: ^Nav_World, x, z: f32) -> (index: int, cx, cz: int, ok: bool) {
	if world == nil || !(world.grid_cell_size > 0) do return 0, 0, 0, false
	fx := (x - world.grid_origin[0]) / world.grid_cell_size
	fz := (z - world.grid_origin[2]) / world.grid_cell_size
	cx = int(math.floor(f64(fx)))
	cz = int(math.floor(f64(fz)))
	if cx < 0 || cz < 0 || cx >= world.grid_w || cz >= world.grid_h do return 0, 0, 0, false
	return cz * world.grid_w + cx, cx, cz, true
}

@(private = "file")
nav_cell_center :: proc(world: ^Nav_World, index: int) -> mth.Vec3 {
	cx := index % world.grid_w
	cz := index / world.grid_w
	return {
		world.grid_origin[0] + (f32(cx) + 0.5) * world.grid_cell_size,
		world.cells[index].height,
		world.grid_origin[2] + (f32(cz) + 0.5) * world.grid_cell_size,
	}
}

@(private = "file")
nav_cell_walkable :: proc(world: ^Nav_World, index: int, filter: Core.Nav_Query_Filter) -> bool {
	if world == nil || index < 0 || index >= len(world.cells) do return false
	cell := world.cells[index]
	if cell.area == 0 do return false
	if (cell.area & filter.area_mask) == 0 do return false
	if cell.slope > filter.walkable_slope do return false
	if cell.clearance + 0.001 < filter.agent_radius do return false
	return true
}

// nav_cell_traversal_cost returns the A* step multiplier for entering a cell.
// Zero cost weights give 1.0 (uniform shortest path). Positive weights add a
// slope penalty (normalized by the allowed slope) and an obstacle-density
// penalty when clearance is close to the agent radius.
nav_cell_traversal_cost :: proc(
	world: ^Nav_World,
	index: int,
	filter: Core.Nav_Query_Filter,
) -> f32 {
	cost := f32(1.0)
	cell := world.cells[index]
	if filter.slope_cost > 0 && filter.walkable_slope > 0 {
		ratio := clamp(cell.slope / filter.walkable_slope, 0, 1)
		cost += filter.slope_cost * ratio
	}
	if filter.obstacle_cost > 0 {
		margin := max(cell.clearance - filter.agent_radius, 0)
		comfort := max(filter.agent_radius * 2.0, world.grid_cell_size * 2.0)
		density := clamp(1.0 - margin / comfort, 0, 1)
		cost += filter.obstacle_cost * density
	}
	return cost
}

@(private = "file")
nav_step_allowed :: proc(h0, h1, horizontal_dist: f32, filter: Core.Nav_Query_Filter) -> bool {
	max_slope := math.tan(math.min(f64(filter.walkable_slope), f64(1.553343)))
	allowed := max(f64(filter.step_height), max_slope * f64(horizontal_dist) + 0.02)
	return abs(f64(h1 - h0)) <= allowed
}

@(private = "file")
nav_find_nearest_walkable_cell :: proc(
	world: ^Nav_World,
	point: mth.Vec3,
	max_distance: f32,
	filter: Core.Nav_Query_Filter,
) -> (index: int, ok: bool) {
	if world == nil || world.status != .Ready do return -1, false
	max_dist := max_distance > 0 ? max_distance : f32(2.0)
	cs := world.grid_cell_size
	center_cx := int(math.floor(f64((point[0] - world.grid_origin[0]) / cs)))
	center_cz := int(math.floor(f64((point[2] - world.grid_origin[2]) / cs)))
	radius_cells := int(math.ceil(f64(max_dist / cs)))
	if radius_cells < 1 do radius_cells = 1
	min_cx := max(center_cx - radius_cells, 0)
	max_cx := min(center_cx + radius_cells, world.grid_w - 1)
	min_cz := max(center_cz - radius_cells, 0)
	max_cz := min(center_cz + radius_cells, world.grid_h - 1)
	if min_cx > max_cx || min_cz > max_cz do return -1, false

	best_index := -1
	best_d2 := max_dist * max_dist
	for cz in min_cz ..= max_cz {
		for cx in min_cx ..= max_cx {
			idx := cz * world.grid_w + cx
			if !nav_cell_walkable(world, idx, filter) do continue
			center := nav_cell_center(world, idx)
			dx := center[0] - point[0]
			dz := center[2] - point[2]
			d2 := dx * dx + dz * dz
			if d2 <= max_dist * max_dist && (best_index < 0 || d2 < best_d2) {
				best_index = idx
				best_d2 = d2
			}
		}
	}
	return best_index, best_index >= 0
}

//* HEAP + A*

@(private = "file")
nav_heap_push :: proc(world: ^Nav_World, node: Nav_Heap_Node) {
	append(&world.heap, node)
	i := len(world.heap) - 1
	for i > 0 {
		parent := (i - 1) / 2
		if world.heap[parent].f <= world.heap[i].f do break
		world.heap[parent], world.heap[i] = world.heap[i], world.heap[parent]
		i = parent
	}
}

@(private = "file")
nav_heap_pop :: proc(world: ^Nav_World) -> (node: Nav_Heap_Node, ok: bool) {
	n := len(world.heap)
	if n == 0 do return {}, false
	node = world.heap[0]
	last := world.heap[n - 1]
	pop(&world.heap)
	if n > 1 {
		world.heap[0] = last
		i := 0
		for {
			l := i * 2 + 1
			r := l + 1
			smallest := i
			if l < len(world.heap) && world.heap[l].f < world.heap[smallest].f do smallest = l
			if r < len(world.heap) && world.heap[r].f < world.heap[smallest].f do smallest = r
			if smallest == i do break
			world.heap[i], world.heap[smallest] = world.heap[smallest], world.heap[i]
			i = smallest
		}
	}
	return node, true
}

@(private = "file")
nav_heuristic :: proc(world: ^Nav_World, from_idx, goal_idx: int) -> f32 {
	fx := from_idx % world.grid_w
	fz := from_idx / world.grid_w
	gx := goal_idx % world.grid_w
	gz := goal_idx / world.grid_w
	dx := abs(fx - gx)
	dz := abs(fz - gz)
	mn := min(dx, dz)
	mx := max(dx, dz)
	return (f32(mx - mn) + f32(mn) * NAV_SQRT2) * world.grid_cell_size
}

@(private = "file")
nav_next_query_gen :: proc(world: ^Nav_World) -> u32 {
	world.query_gen += 1
	if world.query_gen == 0 {
		for i in 0 ..< len(world.a_star_visit) {
			world.a_star_visit[i] = 0
			world.a_star_closed[i] = 0
		}
		world.query_gen = 1
	}
	return world.query_gen
}

@(private = "file")
nav_find_cell_path :: proc(
	world: ^Nav_World,
	start_idx, goal_idx: int,
	filter: Core.Nav_Query_Filter,
) -> int {
	if world == nil || world.status != .Ready do return 0
	if start_idx == goal_idx {
		world.cell_path[0] = i32(start_idx)
		return 1
	}
	gen := nav_next_query_gen(world)
	clear(&world.heap)

	world.a_star_visit[start_idx] = gen
	world.a_star_g[start_idx] = 0
	world.a_star_came[start_idx] = -1
	nav_heap_push(world, Nav_Heap_Node{
		index = i32(start_idx),
		f = nav_heuristic(world, start_idx, goal_idx),
	})

	w := world.grid_w
	h := world.grid_h
	cs := world.grid_cell_size
	dxs := [8]int{1, -1, 0, 0, 1, 1, -1, -1}
	dzs := [8]int{0, 0, 1, -1, 1, -1, 1, -1}
	found := false

	for {
		current, has := nav_heap_pop(world)
		if !has do break
		cur_idx := int(current.index)
		if world.a_star_closed[cur_idx] == gen do continue
		world.a_star_closed[cur_idx] = gen
		if cur_idx == goal_idx {
			found = true
			break
		}
		cur_cx := cur_idx % w
		cur_cz := cur_idx / w
		cur_h := world.cells[cur_idx].height
		cur_g := world.a_star_g[cur_idx]

		for dir in 0 ..< 8 {
			dx := dxs[dir]
			dz := dzs[dir]
			nx := cur_cx + dx
			nz := cur_cz + dz
			if nx < 0 || nz < 0 || nx >= w || nz >= h do continue
			n_idx := nz * w + nx
			if world.a_star_closed[n_idx] == gen do continue
			if !nav_cell_walkable(world, n_idx, filter) do continue
			diagonal := dx != 0 && dz != 0
			if diagonal {
				if !nav_cell_walkable(world, cur_cz * w + nx, filter) do continue
				if !nav_cell_walkable(world, nz * w + cur_cx, filter) do continue
			}
			step_dist := cs
			if diagonal do step_dist = cs * NAV_SQRT2
			if !nav_step_allowed(cur_h, world.cells[n_idx].height, step_dist, filter) do continue
			tentative := cur_g + step_dist * nav_cell_traversal_cost(world, n_idx, filter)
			if world.a_star_visit[n_idx] == gen && tentative >= world.a_star_g[n_idx] do continue
			world.a_star_visit[n_idx] = gen
			world.a_star_g[n_idx] = tentative
			world.a_star_came[n_idx] = i32(cur_idx)
			nav_heap_push(world, Nav_Heap_Node{
				index = i32(n_idx),
				f = tentative + nav_heuristic(world, n_idx, goal_idx),
			})
		}
	}

	if !found do return 0

	count := 0
	cur := i32(goal_idx)
	for {
		if count >= len(world.cell_path) do return 0
		world.cell_path[count] = cur
		count += 1
		if int(cur) == start_idx do break
		cur = world.a_star_came[cur]
		if cur < 0 do return 0
	}
	for i in 0 ..< count / 2 {
		j := count - 1 - i
		world.cell_path[i], world.cell_path[j] = world.cell_path[j], world.cell_path[i]
	}
	world.cell_path_cost[0] = 0
	for k in 1 ..< count {
		prev_cell := int(world.cell_path[k - 1])
		cur_cell := int(world.cell_path[k])
		prev_center := nav_cell_center(world, prev_cell)
		cur_center := nav_cell_center(world, cur_cell)
		dx := cur_center[0] - prev_center[0]
		dz := cur_center[2] - prev_center[2]
		dist := f32(math.sqrt(f64(dx * dx + dz * dz)))
		world.cell_path_cost[k] = world.cell_path_cost[k - 1] +
			dist * nav_cell_traversal_cost(world, cur_cell, filter)
	}
	return count
}

// nav_cells_line_traversal traces the grid cells crossed by the segment between
// two cell centers (DDA), checks walkability/corner cuts/step heights and
// accumulates traversal cost for the crossed cells.
@(private = "file")
nav_cells_line_traversal :: proc(
	world: ^Nav_World,
	start_idx, goal_idx: int,
	filter: Core.Nav_Query_Filter,
) -> (cost: f32, ok: bool) {
	if world == nil || world.status != .Ready do return 0, false
	if start_idx == goal_idx do return 0, nav_cell_walkable(world, start_idx, filter)
	if !nav_cell_walkable(world, start_idx, filter) do return 0, false
	if !nav_cell_walkable(world, goal_idx, filter) do return 0, false

	w := world.grid_w
	h := world.grid_h
	cs := world.grid_cell_size
	cx := start_idx % w
	cz := start_idx / w
	ex := goal_idx % w
	ez := goal_idx / w
	sx := cx
	sz := cz

	start_center := nav_cell_center(world, start_idx)
	goal_center := nav_cell_center(world, goal_idx)
	dx := goal_center[0] - start_center[0]
	dz := goal_center[2] - start_center[2]
	inf := f32(1.0e30)
	t_max_x := inf
	t_max_z := inf
	t_delta_x := inf
	t_delta_z := inf
	step_x := 0
	step_z := 0
	if dx > 0 {
		step_x = 1
		boundary := world.grid_origin[0] + f32(cx + 1) * cs
		t_max_x = (boundary - start_center[0]) / dx
		t_delta_x = cs / dx
	} else if dx < 0 {
		step_x = -1
		boundary := world.grid_origin[0] + f32(cx) * cs
		t_max_x = (boundary - start_center[0]) / dx
		t_delta_x = cs / -dx
	}
	if dz > 0 {
		step_z = 1
		boundary := world.grid_origin[2] + f32(cz + 1) * cs
		t_max_z = (boundary - start_center[2]) / dz
		t_delta_z = cs / dz
	} else if dz < 0 {
		step_z = -1
		boundary := world.grid_origin[2] + f32(cz) * cs
		t_max_z = (boundary - start_center[2]) / dz
		t_delta_z = cs / -dz
	}

	prev_idx := start_idx
	prev_h := world.cells[start_idx].height
	guard := 0
	for {
		guard += 1
		if guard > (w + h) * 2 do return 0, false
		next_cx := cx
		next_cz := cz
		diagonal := false
		if t_max_x < t_max_z {
			next_cx += step_x
			t_max_x += t_delta_x
		} else if t_max_z < t_max_x {
			next_cz += step_z
			t_max_z += t_delta_z
		} else {
			// Exact corner crossing: both orthogonal cells must be walkable.
			if step_x != 0 && step_z != 0 {
				if cx + step_x < 0 || cx + step_x >= w do return 0, false
				if cz + step_z < 0 || cz + step_z >= h do return 0, false
				orth_x := cz * w + (cx + step_x)
				orth_z := (cz + step_z) * w + cx
				if !nav_cell_walkable(world, orth_x, filter) do return 0, false
				if !nav_cell_walkable(world, orth_z, filter) do return 0, false
				next_cx += step_x
				next_cz += step_z
				t_max_x += t_delta_x
				t_max_z += t_delta_z
				diagonal = true
			} else if step_x != 0 {
				next_cx += step_x
				t_max_x += t_delta_x
			} else if step_z != 0 {
				next_cz += step_z
				t_max_z += t_delta_z
			} else {
				break
			}
		}
		if next_cx < 0 || next_cz < 0 || next_cx >= w || next_cz >= h do return 0, false
		n_idx := next_cz * w + next_cx
		if !nav_cell_walkable(world, n_idx, filter) do return 0, false
		step_dist := cs
		if diagonal do step_dist = cs * NAV_SQRT2
		if !nav_step_allowed(prev_h, world.cells[n_idx].height, step_dist, filter) do return 0, false
		cost += step_dist * nav_cell_traversal_cost(world, n_idx, filter)
		cx = next_cx
		cz = next_cz
		prev_idx = n_idx
		prev_h = world.cells[n_idx].height
		if cx == ex && cz == ez do return cost, true
	}
	return cost, prev_idx == goal_idx
}

@(private = "file")
nav_cells_line_walkable :: proc(
	world: ^Nav_World,
	start_idx, goal_idx: int,
	filter: Core.Nav_Query_Filter,
) -> bool {
	_, ok := nav_cells_line_traversal(world, start_idx, goal_idx, filter)
	return ok
}

//* PUBLIC QUERY SERVICE PROCS

nav_path_emit :: proc(
	world: ^Nav_World,
	index: int,
	out: [^]mth.Vec3,
	capacity: u32,
	total: ^u32,
) {
	point := nav_cell_center(world, index)
	if out != nil && total^ < capacity do out[total^] = point
	total^ += 1
}

@(private = "file")
nav_service_world_create :: proc(desc: ^Core.Nav_Build_Desc) -> Core.Nav_World_Handle {
	rt := &MODULE_STATE_VALUE.nav_runtime
	d: Core.Nav_Build_Desc
	if desc != nil do d = desc^
	return nav_world_create_impl(rt, d)
}

@(private = "file")
nav_service_world_destroy :: proc(handle: Core.Nav_World_Handle) {
	nav_world_destroy_impl(&MODULE_STATE_VALUE.nav_runtime, handle)
}

@(private = "file")
nav_service_world_rebuild :: proc(handle: Core.Nav_World_Handle, desc: ^Core.Nav_Build_Desc) -> bool {
	d: Core.Nav_Build_Desc
	if desc != nil do d = desc^
	return nav_world_rebuild_impl(&MODULE_STATE_VALUE.nav_runtime, handle, d)
}

@(private = "file")
nav_service_world_status :: proc(handle: Core.Nav_World_Handle, out: ^Core.Nav_Status_Info) -> bool {
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil || out == nil do return false
	out^ = Core.Nav_Status_Info{
		status            = world.status,
		progress          = world.progress,
		grid_width        = u32(world.grid_w),
		grid_height       = u32(world.grid_h),
		cell_size         = world.grid_cell_size,
		terrain_cells     = world.terrain_cells,
		terrain_cell_size = world.terrain_cell_size,
		origin            = world.grid_origin,
		revision          = world.revision,
		error             = world.error,
	}
	return true
}

@(private = "file")
nav_service_world_pump :: proc(handle: Core.Nav_World_Handle, budget_cells: u32) -> bool {
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil do return false
	return nav_world_pump_impl(world, budget_cells)
}

@(private = "file")
nav_service_find_path :: proc(
	handle: Core.Nav_World_Handle,
	start, goal: mth.Vec3,
	filter: Core.Nav_Query_Filter,
	out: [^]mth.Vec3,
	capacity: u32,
	out_count: ^u32,
) -> bool {
	if out_count != nil do out_count^ = 0
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil || world.status != .Ready do return false
	f := Core.nav_query_filter_normalized(filter)
	search := max(world.grid_cell_size * 4.0, f.agent_radius * 2.0 + world.grid_cell_size)
	start_idx, ok_start := nav_find_nearest_walkable_cell(world, start, search, f)
	if !ok_start do return false
	goal_idx, ok_goal := nav_find_nearest_walkable_cell(world, goal, search, f)
	if !ok_goal do return false

	count := nav_find_cell_path(world, start_idx, goal_idx, f)
	if count <= 0 do return false

	total: u32 = 0
	nav_path_emit(world, int(world.cell_path[0]), out, capacity, &total)
	anchor := 0
	for anchor < count - 1 {
		next := anchor + 1
		for j := count - 1; j > anchor + 1; j -= 1 {
			line_cost, line_ok := nav_cells_line_traversal(
				world,
				int(world.cell_path[anchor]),
				int(world.cell_path[j]),
				f,
			)
			if !line_ok do continue
			subpath_cost := world.cell_path_cost[j] - world.cell_path_cost[anchor]
			if line_cost <= subpath_cost + 0.001 {
				next = j
				break
			}
		}
		anchor = next
		nav_path_emit(world, int(world.cell_path[anchor]), out, capacity, &total)
	}
	if out_count != nil do out_count^ = total
	return true
}

@(private = "file")
nav_service_nearest_walkable :: proc(
	handle: Core.Nav_World_Handle,
	point: mth.Vec3,
	max_distance: f32,
	filter: Core.Nav_Query_Filter,
	out: ^mth.Vec3,
) -> bool {
	if out == nil do return false
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil || world.status != .Ready do return false
	f := Core.nav_query_filter_normalized(filter)
	distance := max_distance > 0 ? max_distance : f32(2.0)
	idx, ok := nav_find_nearest_walkable_cell(world, point, distance, f)
	if !ok do return false
	out^ = nav_cell_center(world, idx)
	return true
}

@(private = "file")
nav_service_random_reachable_point :: proc(
	handle: Core.Nav_World_Handle,
	origin: mth.Vec3,
	radius: f32,
	seed: u64,
	filter: Core.Nav_Query_Filter,
	out: ^mth.Vec3,
) -> bool {
	if out == nil || !(radius > 0) do return false
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil || world.status != .Ready do return false
	f := Core.nav_query_filter_normalized(filter)

	origin_idx := -1
	if idx, _, _, in_bounds := nav_cell_of_point(world, origin[0], origin[2]); in_bounds {
		if nav_cell_walkable(world, idx, f) do origin_idx = idx
	}
	if origin_idx < 0 {
		search := max(radius * 0.5, world.grid_cell_size * 6.0)
		if idx, ok := nav_find_nearest_walkable_cell(world, origin, search, f); ok {
			origin_idx = idx
		}
	}
	if origin_idx < 0 do return false

	state := seed
	if state == 0 do state = 0x9E3779B97F4A7C15

	for _ in 0 ..< 48 {
		u := nav_rng_unit(&state)
		v := nav_rng_unit(&state)
		angle := v * f32(2.0 * math.PI)
		dist := radius * f32(math.sqrt(f64(u)))
		cx := origin[0] + f32(math.cos(f64(angle))) * dist
		cz := origin[2] + f32(math.sin(f64(angle))) * dist
		cand_idx := -1
		if idx, _, _, in_bounds := nav_cell_of_point(world, cx, cz); in_bounds {
			if nav_cell_walkable(world, idx, f) do cand_idx = idx
		}
		if cand_idx < 0 {
			if idx, ok := nav_find_nearest_walkable_cell(
				world,
				{cx, origin[1], cz},
				world.grid_cell_size * 1.5,
				f,
			); ok {
				cand_idx = idx
			}
		}
		if cand_idx < 0 do continue
		point := nav_cell_center(world, cand_idx)
		dx := point[0] - origin[0]
		dz := point[2] - origin[2]
		if dx * dx + dz * dz > (radius + world.grid_cell_size * 0.75) * (radius + world.grid_cell_size * 0.75) {
			continue
		}
		if cand_idx != origin_idx {
			if nav_find_cell_path(world, origin_idx, cand_idx, f) <= 0 do continue
		}
		out^ = point
		return true
	}
	return false
}

@(private = "file")
nav_service_is_walkable :: proc(
	handle: Core.Nav_World_Handle,
	point: mth.Vec3,
	filter: Core.Nav_Query_Filter,
) -> bool {
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil || world.status != .Ready do return false
	f := Core.nav_query_filter_normalized(filter)
	idx, _, _, ok := nav_cell_of_point(world, point[0], point[2])
	if !ok do return false
	return nav_cell_walkable(world, idx, f)
}

@(private = "file")
nav_service_line_walkable :: proc(
	handle: Core.Nav_World_Handle,
	start, goal: mth.Vec3,
	filter: Core.Nav_Query_Filter,
) -> bool {
	world := nav_world_get(&MODULE_STATE_VALUE.nav_runtime, handle)
	if world == nil || world.status != .Ready do return false
	f := Core.nav_query_filter_normalized(filter)
	start_idx, _, _, ok_start := nav_cell_of_point(world, start[0], start[2])
	if !ok_start do return false
	goal_idx, _, _, ok_goal := nav_cell_of_point(world, goal[0], goal[2])
	if !ok_goal do return false
	return nav_cells_line_walkable(world, start_idx, goal_idx, f)
}

//* DEFAULT WORLD + FRAME UPDATE

nav_runtime_ensure_default :: proc(rt: ^Nav_Runtime) -> Core.Nav_World_Handle {
	if rt == nil do return Core.NAV_WORLD_HANDLE_INVALID
	has_terrain := false
	info: Core.Map_DB_Terrain_Info
	if Core.engine_mapdb_has_map() && Core.engine_mapdb_terrain_info(&info) &&
	   info.cells > 0 && info.cell_size > 0 {
		has_terrain = true
	}
	if !has_terrain {
		if rt.default_world != Core.NAV_WORLD_HANDLE_INVALID {
			nav_world_destroy_impl(rt, rt.default_world)
		}
		rt.default_world = Core.NAV_WORLD_HANDLE_INVALID
		rt.default_has_terrain = false
		return Core.NAV_WORLD_HANDLE_INVALID
	}

	map_id := Core.engine_active_map_id()
	changed := rt.default_world == Core.NAV_WORLD_HANDLE_INVALID ||
		!rt.default_has_terrain ||
		rt.default_map_id != map_id ||
		rt.default_cells != info.cells ||
		rt.default_cell_size != info.cell_size ||
		rt.default_origin != info.origin ||
		rt.default_tiled != info.tiled
	if changed {
		desc := Core.Nav_Build_Desc{}
		if rt.default_world != Core.NAV_WORLD_HANDLE_INVALID {
			_ = nav_world_rebuild_impl(rt, rt.default_world, desc)
		} else {
			rt.default_world = nav_world_create_impl(rt, desc)
		}
		rt.default_map_id = map_id
		rt.default_has_terrain = true
		rt.default_cells = info.cells
		rt.default_cell_size = info.cell_size
		rt.default_origin = info.origin
		rt.default_tiled = info.tiled
	}
	return rt.default_world
}

@(private = "file")
nav_service_default_world :: proc() -> Core.Nav_World_Handle {
	return nav_runtime_ensure_default(&MODULE_STATE_VALUE.nav_runtime)
}

nav_update_system :: proc(raw_ctx: rawptr) {
	_ = raw_ctx
	if !MODULE_STATE_VALUE.initialized do return
	rt := &MODULE_STATE_VALUE.nav_runtime
	handle := nav_runtime_ensure_default(rt)
	if handle != Core.NAV_WORLD_HANDLE_INVALID {
		world := nav_world_get(rt, handle)
		if world != nil && world.status == .Building {
			_ = nav_world_pump_impl(world, NAV_PUMP_DEFAULT_BUDGET)
		}
	}
}

//* SERVICE REGISTRATION

@(private = "file")
nav_service_destroy_from_registry :: proc(instance: rawptr) {
	if instance == nil do return
	free(cast(^Core.Nav_Service_ABI)instance, context.allocator)
}

nav_service_build_vtable :: proc(svc: ^Core.Nav_Service_ABI) {
	if svc == nil do return
	svc^ = Core.Nav_Service_ABI{
		instance      = rawptr(&MODULE_STATE_VALUE.nav_runtime),
		destroy       = nav_service_destroy_from_registry,
		world_create  = nav_service_world_create,
		world_destroy = nav_service_world_destroy,
		world_rebuild = nav_service_world_rebuild,
		world_status  = nav_service_world_status,
		world_pump    = nav_service_world_pump,
		find_path     = nav_service_find_path,
		nearest_walkable = nav_service_nearest_walkable,
		random_reachable_point = nav_service_random_reachable_point,
		is_walkable   = nav_service_is_walkable,
		line_walkable = nav_service_line_walkable,
		default_world = nav_service_default_world,
		api_version   = Core.NAV_SERVICE_VERSION,
	}
}

register_nav_service :: proc(ctx: ^Core.Lib_Context, api: ^Core.Component_Registration_API) -> bool {
	if ctx == nil || api == nil do return false
	svc := new(Core.Nav_Service_ABI, context.allocator)
	if svc == nil do return false
	nav_service_build_vtable(svc)
	if !api.add_service(ctx, Core.Service_Registration{
		name     = Core.NAV_SERVICE_NAME,
		instance = cast(rawptr)svc,
		destroy  = nav_service_destroy_from_registry,
	}) {
		free(svc, context.allocator)
		return false
	}
	MODULE_STATE_VALUE.nav_service = svc
	return true
}

nav_rng_next :: proc(state: ^u64) -> u64 {
	state^ += u64(0x9E3779B97F4A7C15)
	z := state^
	z = (z ~ (z >> 30)) * u64(0xBF58476D1CE4E5B9)
	z = (z ~ (z >> 27)) * u64(0x94D049BB133111EB)
	return z ~ (z >> 31)
}

nav_rng_unit :: proc(state: ^u64) -> f32 {
	return f32(nav_rng_next(state) >> 40) * (1.0 / f32(1 << 24))
}

@(private = "file")
nav_log_missing_service :: proc() {
	log.warn("[BF_Agent] navigation service not registered")
}
