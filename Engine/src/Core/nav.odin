// Engine/src/Core/nav.odin
//
// Navigation + NPC agent SDK facade. BF_Agent implements Nav_Service_ABI under
// NAV_SERVICE_NAME (terrain-aware grid navmesh) and Agent_Service_ABI under
// AGENT_SERVICE_NAME (AI_Wander runtime queries/commands). Core only mirrors
// the vtables and provides safe wrappers; a missing module returns false /
// invalid handles instead of crashing.
package Core

import "core:log"
import mth "BF_Math"

NAV_SERVICE_NAME :: "BF_Agent.Nav"
NAV_SERVICE_VERSION :: u32(1)
AGENT_SERVICE_NAME :: "BF_Agent.Agent"
AGENT_SERVICE_VERSION :: u32(1)

Nav_World_Handle :: distinct u32
NAV_WORLD_HANDLE_INVALID :: Nav_World_Handle(0)

Nav_Status :: enum u32 {
	Building = 0,
	Ready    = 1,
	Failed   = 2,
}

NAV_DEFAULT_AGENT_RADIUS   :: f32(0.35)
NAV_DEFAULT_AGENT_HEIGHT   :: f32(1.8)
NAV_DEFAULT_WALKABLE_SLOPE :: f32(0.7853982) // 45 degrees
NAV_DEFAULT_STEP_HEIGHT    :: f32(0.35)
NAV_DEFAULT_AREA_MASK      :: u32(0xFFFF_FFFF)
NAV_DEFAULT_CELL_SIZE      :: f32(0.5)
NAV_AREA_WALKABLE          :: u32(1)

// Nav_Query_Filter describes the agent profile used for navigation queries.
// Zero values are replaced with the defaults above by nav_query_filter_normalized.
Nav_Query_Filter :: struct {
	agent_radius:   f32,
	agent_height:   f32,
	walkable_slope: f32, // radians, maximum walkable slope angle
	step_height:    f32,
	area_mask:      u32,
}

nav_query_filter_normalized :: proc(filter: Nav_Query_Filter) -> Nav_Query_Filter {
	out := filter
	if !(out.agent_radius > 0) do out.agent_radius = NAV_DEFAULT_AGENT_RADIUS
	if !(out.agent_height > 0) do out.agent_height = NAV_DEFAULT_AGENT_HEIGHT
	if !(out.walkable_slope > 0) do out.walkable_slope = NAV_DEFAULT_WALKABLE_SLOPE
	if out.walkable_slope > f32(1.553343) do out.walkable_slope = f32(1.553343) // < 89 deg
	if !(out.step_height > 0) do out.step_height = NAV_DEFAULT_STEP_HEIGHT
	if out.area_mask == 0 do out.area_mask = NAV_DEFAULT_AREA_MASK
	return out
}

// Nav_Static_Box is a static collider footprint used to rasterize obstacles
// into the nav grid. Vertical overlap is tested against the terrain surface.
Nav_Static_Box :: struct {
	center:       mth.Vec3,
	half_extents: mth.Vec3,
}

// Nav_Build_Desc requests a nav world build.
//
// When `heights` is non-nil the build samples the caller's explicit terrain
// ((cells + 1)^2 row-major world-Y samples); the data is copied before
// world_create/world_rebuild returns and remains caller-owned. When `heights`
// is nil the build reads the loaded map's authored terrain through the Core
// MapDB SDK and copies it into the world.
Nav_Build_Desc :: struct {
	origin:         [3]f32,
	cells:          u32,
	cell_size:      f32,
	heights:        [^]f32,
	nav_cell_size:  f32, // 0 -> NAV_DEFAULT_CELL_SIZE
	filter:         Nav_Query_Filter,
	obstacles:      [^]Nav_Static_Box,
	obstacle_count: u32,
}

// Nav_Status_Info reports the build/readiness state. `error` is borrowed from
// the nav world and stays valid until the next rebuild or destroy.
Nav_Status_Info :: struct {
	status:             Nav_Status,
	progress:           f32,
	grid_width:         u32,
	grid_height:        u32,
	cell_size:          f32,
	terrain_cells:      u32,
	terrain_cell_size:  f32,
	origin:             [3]f32,
	revision:           u64,
	error:              string,
}

// Nav_Service_ABI is append-only. Path results are copied into the caller's
// `out` buffer; when `out` is nil or too small `out_count` still receives the
// required point count. The caller owns the output storage.
Nav_Service_ABI :: struct {
	instance:      rawptr,
	destroy:       proc(instance: rawptr),

	world_create:  proc(desc: ^Nav_Build_Desc) -> Nav_World_Handle,
	world_destroy: proc(handle: Nav_World_Handle),
	world_rebuild: proc(handle: Nav_World_Handle, desc: ^Nav_Build_Desc) -> bool,
	world_status:  proc(handle: Nav_World_Handle, out: ^Nav_Status_Info) -> bool,
	// world_pump advances an in-flight build by at most budget_cells cells and
	// returns true once the world is Ready.
	world_pump:    proc(handle: Nav_World_Handle, budget_cells: u32) -> bool,

	find_path: proc(
		handle: Nav_World_Handle,
		start: mth.Vec3,
		goal: mth.Vec3,
		filter: Nav_Query_Filter,
		out: [^]mth.Vec3,
		capacity: u32,
		out_count: ^u32,
	) -> bool,
	nearest_walkable: proc(
		handle: Nav_World_Handle,
		point: mth.Vec3,
		max_distance: f32,
		filter: Nav_Query_Filter,
		out: ^mth.Vec3,
	) -> bool,
	random_reachable_point: proc(
		handle: Nav_World_Handle,
		origin: mth.Vec3,
		radius: f32,
		seed: u64,
		filter: Nav_Query_Filter,
		out: ^mth.Vec3,
	) -> bool,
	is_walkable: proc(
		handle: Nav_World_Handle,
		point: mth.Vec3,
		filter: Nav_Query_Filter,
	) -> bool,
	line_walkable: proc(
		handle: Nav_World_Handle,
		start: mth.Vec3,
		goal: mth.Vec3,
		filter: Nav_Query_Filter,
	) -> bool,

	// default_world returns BF_Agent's auto-managed nav world for the active
	// map terrain, or NAV_WORLD_HANDLE_INVALID when no map terrain is loaded.
	default_world: proc() -> Nav_World_Handle,

	api_version: u32,
}

@(private)
nav_service :: proc() -> ^Nav_Service_ABI {
	return service_abi(NAV_SERVICE_NAME, Nav_Service_ABI)
}

engine_nav_world_create :: proc(desc: Nav_Build_Desc = {}) -> Nav_World_Handle {
	svc := nav_service()
	if svc == nil || svc.world_create == nil do return NAV_WORLD_HANDLE_INVALID
	d := desc
	return svc.world_create(&d)
}

engine_nav_world_destroy :: proc(handle: Nav_World_Handle) {
	svc := nav_service()
	if svc == nil || svc.world_destroy == nil do return
	svc.world_destroy(handle)
}

engine_nav_world_rebuild :: proc(handle: Nav_World_Handle, desc: Nav_Build_Desc = {}) -> bool {
	svc := nav_service()
	if svc == nil || svc.world_rebuild == nil do return false
	d := desc
	return svc.world_rebuild(handle, &d)
}

engine_nav_world_status :: proc(handle: Nav_World_Handle) -> (info: Nav_Status_Info, ok: bool) {
	svc := nav_service()
	if svc == nil || svc.world_status == nil do return {}, false
	ok = svc.world_status(handle, &info)
	return info, ok
}

engine_nav_world_ready :: proc(handle: Nav_World_Handle) -> bool {
	info, ok := engine_nav_world_status(handle)
	return ok && info.status == .Ready
}

engine_nav_world_pump :: proc(
	handle: Nav_World_Handle,
	budget_cells: u32 = 16384,
) -> bool {
	svc := nav_service()
	if svc == nil || svc.world_pump == nil do return false
	return svc.world_pump(handle, budget_cells)
}

engine_nav_default_world :: proc() -> Nav_World_Handle {
	svc := nav_service()
	if svc == nil || svc.default_world == nil do return NAV_WORLD_HANDLE_INVALID
	return svc.default_world()
}

// engine_nav_find_path returns the path from start to goal. Points are copied
// into `out`; `count` is the full required point count, so callers can pass an
// empty slice first to size the buffer. `ok` is true when a path exists.
engine_nav_find_path :: proc(
	handle: Nav_World_Handle,
	start, goal: mth.Vec3,
	filter: Nav_Query_Filter = {},
	out: []mth.Vec3 = nil,
) -> (count: u32, ok: bool) {
	svc := nav_service()
	if svc == nil || svc.find_path == nil do return 0, false
	ptr: [^]mth.Vec3
	if len(out) > 0 do ptr = raw_data(out)
	ok = svc.find_path(handle, start, goal, filter, ptr, u32(len(out)), &count)
	return count, ok
}

// engine_nav_nearest_walkable snaps `point` to the nearest walkable grid cell
// center within `max_distance` metres. A non-positive `max_distance` defaults
// to 2 metres.
engine_nav_nearest_walkable :: proc(
	handle: Nav_World_Handle,
	point: mth.Vec3,
	max_distance: f32 = 2.0,
	filter: Nav_Query_Filter = {},
) -> (out: mth.Vec3, ok: bool) {
	svc := nav_service()
	if svc == nil || svc.nearest_walkable == nil do return {}, false
	ok = svc.nearest_walkable(handle, point, max_distance, filter, &out)
	return out, ok
}

// engine_nav_random_reachable_point picks a deterministic random walkable cell
// within `radius` of `origin` that is connected to the origin.
engine_nav_random_reachable_point :: proc(
	handle: Nav_World_Handle,
	origin: mth.Vec3,
	radius: f32,
	seed: u64,
	filter: Nav_Query_Filter = {},
) -> (out: mth.Vec3, ok: bool) {
	svc := nav_service()
	if svc == nil || svc.random_reachable_point == nil do return {}, false
	ok = svc.random_reachable_point(handle, origin, radius, seed, filter, &out)
	return out, ok
}

engine_nav_is_walkable :: proc(
	handle: Nav_World_Handle,
	point: mth.Vec3,
	filter: Nav_Query_Filter = {},
) -> bool {
	svc := nav_service()
	if svc == nil || svc.is_walkable == nil do return false
	return svc.is_walkable(handle, point, filter)
}

engine_nav_line_walkable :: proc(
	handle: Nav_World_Handle,
	start, goal: mth.Vec3,
	filter: Nav_Query_Filter = {},
) -> bool {
	svc := nav_service()
	if svc == nil || svc.line_walkable == nil do return false
	return svc.line_walkable(handle, start, goal, filter)
}

//* AI AGENT SERVICE

Agent_Status_Info :: struct {
	wandering:      bool,
	has_target:     bool,
	target:         mth.Vec3,
	path_points:    u32,
	path_index:     u32,
	idle_remaining: f32,
}

Agent_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	is_wandering:  proc(entity: Entity_Handle) -> bool,
	get_status:    proc(entity: Entity_Handle, out: ^Agent_Status_Info) -> bool,
	set_radius:    proc(entity: Entity_Handle, radius: f32) -> bool,
	set_waypoint:  proc(entity: Entity_Handle, waypoint: mth.Vec3) -> bool,
	clear_waypoint: proc(entity: Entity_Handle) -> bool,
	set_enabled:   proc(entity: Entity_Handle, enabled: bool) -> bool,
	force_repath:  proc(entity: Entity_Handle) -> bool,
	forget:        proc(entity: Entity_Handle),
	api_version:   u32,
}

@(private)
agent_service :: proc() -> ^Agent_Service_ABI {
	return service_abi(AGENT_SERVICE_NAME, Agent_Service_ABI)
}

engine_agent_is_wandering :: proc(entity: Entity_Handle) -> bool {
	svc := agent_service()
	if svc == nil || svc.is_wandering == nil do return false
	return svc.is_wandering(entity)
}

engine_agent_get_status :: proc(entity: Entity_Handle) -> (info: Agent_Status_Info, ok: bool) {
	svc := agent_service()
	if svc == nil || svc.get_status == nil do return {}, false
	ok = svc.get_status(entity, &info)
	return info, ok
}

engine_agent_set_radius :: proc(entity: Entity_Handle, radius: f32) -> bool {
	svc := agent_service()
	if svc == nil || svc.set_radius == nil do return false
	return svc.set_radius(entity, radius)
}

engine_agent_set_waypoint :: proc(entity: Entity_Handle, waypoint: mth.Vec3) -> bool {
	svc := agent_service()
	if svc == nil || svc.set_waypoint == nil do return false
	return svc.set_waypoint(entity, waypoint)
}

engine_agent_clear_waypoint :: proc(entity: Entity_Handle) -> bool {
	svc := agent_service()
	if svc == nil || svc.clear_waypoint == nil do return false
	return svc.clear_waypoint(entity)
}

engine_agent_set_enabled :: proc(entity: Entity_Handle, enabled: bool) -> bool {
	svc := agent_service()
	if svc == nil || svc.set_enabled == nil do return false
	return svc.set_enabled(entity, enabled)
}

engine_agent_force_repath :: proc(entity: Entity_Handle) -> bool {
	svc := agent_service()
	if svc == nil || svc.force_repath == nil do return false
	return svc.force_repath(entity)
}

engine_agent_forget :: proc(entity: Entity_Handle) {
	svc := agent_service()
	if svc == nil || svc.forget == nil do return
	svc.forget(entity)
}

@(private)
nav_sdk_warn_missing :: proc() {
	log.warn("[SDK] BF_Agent.Nav not registered")
}
