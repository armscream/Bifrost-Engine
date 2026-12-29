
package Core

import "core:log"
import "core:math"
import "core:mem"
import mth "BF_Math"

// Match the editor's tiled authoring cap so large worlds (e.g. the 10 km
// StressField map at 2500 cells) still get a runtime physics collider.
RUNTIME_TERRAIN_MATERIALIZE_MAX_CELLS :: u32(4096)
RUNTIME_TERRAIN_STATE_SERVICE_NAME :: "Core.RuntimeTerrain"

@(private)
Runtime_Terrain_State :: struct {
	handle:    Physics_Heightfield_Handle,
	cells:     u32,
	cell_size: f32,
	origin:    [3]f32,
	heights:   []f32,
	allocator: mem.Allocator,
	active:    bool,
}

@(private)
GLOBAL_RUNTIME_TERRAIN: Runtime_Terrain_State

// runtime_terrain_state resolves the host-owned state through the service
// registry. Module DLLs link their own Core copy, so without this they would
// read an unmounted local global instead of the host's resident heightfield.
@(private)
runtime_terrain_state :: proc() -> ^Runtime_Terrain_State {
	if svc := service_abi(RUNTIME_TERRAIN_STATE_SERVICE_NAME, Runtime_Terrain_State); svc != nil {
		return svc
	}
	return &GLOBAL_RUNTIME_TERRAIN
}

// engine_runtime_terrain_state_register publishes the host-owned runtime
// terrain state before modules load.
engine_runtime_terrain_state_register :: proc(registry: ^Service_Registry) -> bool {
	if registry == nil do return false
	if _, found := service_find(registry, RUNTIME_TERRAIN_STATE_SERVICE_NAME); found do return true
	_, ok := service_register(registry, {}, Service_Registration {
		name     = RUNTIME_TERRAIN_STATE_SERVICE_NAME,
		instance = rawptr(&GLOBAL_RUNTIME_TERRAIN),
	})
	return ok
}

engine_runtime_terrain_release :: proc() {
	state := runtime_terrain_state()
	if !state.active {
		if state.heights != nil {
			delete(state.heights, state.allocator)
			state.heights = nil
		}
		return
	}
	if state.handle != PHYSICS_HEIGHTFIELD_HANDLE_INVALID {
		_ = engine_physics_heightfield_destroy(state.handle)
	}
	if state.heights != nil do delete(state.heights, state.allocator)
	allocator := state.allocator
	state^ = Runtime_Terrain_State{allocator = allocator}
}

engine_runtime_terrain_mount :: proc() -> bool {
	engine_runtime_terrain_release()
	if !engine_mapdb_has_map() do return false

	info: Map_DB_Terrain_Info
	if !engine_mapdb_terrain_info(&info) do return false
	if info.cells == 0 || !(info.cell_size > 0) do return false
	if info.tiled && info.cells > RUNTIME_TERRAIN_MATERIALIZE_MAX_CELLS {
		log.warnf(
			"[RuntimeTerrain] tiled terrain %d cells exceeds physics materialize cap %d; terrain collision disabled",
			info.cells, RUNTIME_TERRAIN_MATERIALIZE_MAX_CELLS,
		)
		return false
	}

	width := int(info.cells) + 1
	sample_count := width * width
	allocator := context.allocator
	heights := make([]f32, sample_count, allocator)
	copied := false
	if info.tiled {
		copied = engine_mapdb_terrain_materialize(raw_data(heights), u32(sample_count))
	} else {
		copied = engine_mapdb_terrain_copy(raw_data(heights), u32(sample_count))
	}
	if !copied {
		delete(heights, allocator)
		log.warn("[RuntimeTerrain] failed to read map terrain samples")
		return false
	}

	handle, result := engine_physics_heightfield_create(
		info.origin,
		info.cell_size,
		info.cells,
		raw_data(heights),
	)
	collider_ok := result.error == .None && handle != PHYSICS_HEIGHTFIELD_HANDLE_INVALID
	runtime_terrain_state()^ = Runtime_Terrain_State {
		handle    = collider_ok ? handle : PHYSICS_HEIGHTFIELD_HANDLE_INVALID,
		cells     = info.cells,
		cell_size = info.cell_size,
		origin    = info.origin,
		heights   = heights,
		allocator = allocator,
		active    = true,
	}
	if !collider_ok {
		log.warnf("[RuntimeTerrain] physics heightfield unavailable (%v)", result.error)
		return false
	}
	log.infof(
		"[RuntimeTerrain] mounted terrain collider: %d cells, cell %.2f m",
		info.cells, info.cell_size,
	)
	return true
}

engine_runtime_terrain_active :: proc() -> bool {
	state := runtime_terrain_state()
	return state.active && len(state.heights) > 0
}

engine_runtime_terrain_collider :: proc() -> Physics_Heightfield_Handle {
	state := runtime_terrain_state()
	if !state.active do return PHYSICS_HEIGHTFIELD_HANDLE_INVALID
	return state.handle
}

engine_runtime_terrain_height_at :: proc(x, z: f32) -> (height: f32, ok: bool) {
	state := runtime_terrain_state()
	if !state.active || len(state.heights) == 0 || !(state.cell_size > 0) do return 0, false
	cells := f32(state.cells)
	fx := (x - state.origin[0]) / state.cell_size
	fz := (z - state.origin[2]) / state.cell_size
	if fx < 0 || fz < 0 || fx > cells || fz > cells do return 0, false

	width := int(state.cells) + 1
	x0 := int(math.floor(f64(fx)))
	z0 := int(math.floor(f64(fz)))
	x1 := min(x0 + 1, int(state.cells))
	z1 := min(z0 + 1, int(state.cells))
	tx := fx - f32(x0)
	tz := fz - f32(z0)

	h00 := state.heights[z0 * width + x0]
	h10 := state.heights[z0 * width + x1]
	h01 := state.heights[z1 * width + x0]
	h11 := state.heights[z1 * width + x1]
	top := mth.lerp(h00, h10, tx)
	bottom := mth.lerp(h01, h11, tx)
	return mth.lerp(top, bottom, tz), true
}
