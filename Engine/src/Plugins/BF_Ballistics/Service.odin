// BF_Ballistics/Service.odin
//
// Plugin vtable mirroring Core.Ballistics_Service_ABI. Every entry point takes
// the plugin lock so spawn/step/poll can be called from game, server and editor
// ticks consistently.

package BF_Ballistics

import "core:sync"

import Core "../../Core"
import mth "../../Core/BF_Math"

Ballistics_Service :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	service_version: proc() -> u32,

	trace: proc(
		desc: Core.Ballistics_Spawn_Desc,
		out: [^]Core.Ballistics_Event,
		capacity: u32,
	) -> u32,
	spawn: proc(
		desc: Core.Ballistics_Spawn_Desc,
	) -> (Core.Ballistics_Group_Handle, u32, Core.Physics_Service_Result),
	cancel_group:      proc(group: Core.Ballistics_Group_Handle),
	cancel_projectile: proc(projectile: Core.Ballistics_Projectile_Handle),
	explode:           proc(desc: Core.Ballistics_Explosion_Desc) -> Core.Physics_Service_Result,
	set_wind:          proc(enabled: bool, wind: mth.Vec3),
	set_budget:        proc(max_traces_per_tick: u32, max_active: u32),
	poll_events:       proc(out: [^]Core.Ballistics_Event, capacity: u32) -> u32,

	step: proc(dt: f32),
	profile_load: proc(profile: Core.Asset_ID) -> Core.Physics_Service_Result,
	profile_get:  proc(profile: Core.Asset_ID, out: ^Core.Ballistics_Projectile_Profile) -> bool,
	material_load: proc(asset: Core.Asset_ID) -> (u32, Core.Physics_Service_Result),
	material_get:  proc(material_id: u32, out: ^Core.Ballistics_Material) -> bool,
	curve_register: proc(
		points: [^]Core.Ballistics_Curve_Point,
		count: u32,
	) -> Core.Ballistics_Curve_ID,
	curve_sample: proc(curve: Core.Ballistics_Curve_ID, x: f32) -> f32,
	budget_stats: proc(out: ^Core.Ballistics_Budget_Stats),
	reset:        proc(),
	spread_preview: proc(
		desc: Core.Ballistics_Spread_Desc,
		direction: mth.Vec3,
		out: [^]mth.Vec3,
		capacity: u32,
	) -> u32,
}

#assert(size_of(Ballistics_Service) == size_of(Core.Ballistics_Service_ABI))
#assert(offset_of(Ballistics_Service, spawn) == offset_of(Core.Ballistics_Service_ABI, spawn))
#assert(offset_of(Ballistics_Service, explode) == offset_of(Core.Ballistics_Service_ABI, explode))
#assert(offset_of(Ballistics_Service, poll_events) == offset_of(Core.Ballistics_Service_ABI, poll_events))
#assert(offset_of(Ballistics_Service, step) == offset_of(Core.Ballistics_Service_ABI, step))
#assert(offset_of(Ballistics_Service, spread_preview) == offset_of(Core.Ballistics_Service_ABI, spread_preview))

@(private)
ballistics_service_lock :: proc() -> bool {
	return BALLISTICS.initialized
}

@(private)
ballistics_service_err :: proc(error: Core.Physics_Service_Error, message := "") -> Core.Physics_Service_Result {
	return Core.Physics_Service_Result{error = error, message = message}
}

ballistics_service_service_version :: proc() -> u32 {
	return Core.BALLISTICS_SERVICE_VERSION
}

ballistics_service_trace :: proc(
	desc: Core.Ballistics_Spawn_Desc,
	out: [^]Core.Ballistics_Event,
	capacity: u32,
) -> u32 {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return 0
	return ballistics_trace_locked(desc, out, capacity)
}

ballistics_service_spawn :: proc(
	desc: Core.Ballistics_Spawn_Desc,
) -> (Core.Ballistics_Group_Handle, u32, Core.Physics_Service_Result) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() {
		return Core.BALLISTICS_GROUP_HANDLE_INVALID, 0,
			ballistics_service_err(.Not_Initialized)
	}
	return ballistics_spawn_locked(desc)
}

ballistics_service_cancel_group :: proc(group: Core.Ballistics_Group_Handle) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return
	ballistics_cancel_group_locked(group)
}

ballistics_service_cancel_projectile :: proc(projectile: Core.Ballistics_Projectile_Handle) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return
	ballistics_cancel_projectile_locked(projectile)
}

ballistics_service_explode :: proc(desc: Core.Ballistics_Explosion_Desc) -> Core.Physics_Service_Result {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return ballistics_service_err(.Not_Initialized)
	return ballistics_explode_locked(desc)
}

ballistics_service_set_wind :: proc(enabled: bool, wind: mth.Vec3) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return
	BALLISTICS.wind_enabled = enabled
	BALLISTICS.wind = wind
}

ballistics_service_set_budget :: proc(max_traces_per_tick: u32, max_active: u32) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return
	if max_traces_per_tick == 0 {
		BALLISTICS.max_traces_per_tick = Core.BALLISTICS_DEFAULT_MAX_TRACES_PER_TICK
	} else {
		BALLISTICS.max_traces_per_tick = max_traces_per_tick
	}
	if max_active == 0 {
		BALLISTICS.max_active = Core.BALLISTICS_DEFAULT_MAX_ACTIVE
	} else {
		BALLISTICS.max_active = clamp(max_active, 1, BALLISTICS_MAX_ACTIVE_CAPACITY)
	}
}

ballistics_service_poll_events :: proc(out: [^]Core.Ballistics_Event, capacity: u32) -> u32 {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return 0
	return ballistics_event_ring_drain(&BALLISTICS.events, out, capacity)
}

ballistics_service_step :: proc(dt: f32) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return
	ballistics_step_locked(dt)
}

ballistics_service_profile_load :: proc(profile: Core.Asset_ID) -> Core.Physics_Service_Result {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return ballistics_service_err(.Not_Initialized)
	if _, ok := ballistics_profile_ensure_locked(profile, true); !ok {
		return ballistics_service_err(.Invalid_Argument, "ballistic profile load failed")
	}
	return {}
}

ballistics_service_profile_get :: proc(
	profile: Core.Asset_ID,
	out: ^Core.Ballistics_Projectile_Profile,
) -> bool {
	if out == nil do return false
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return false
	slot, ok := ballistics_profile_ensure_locked(profile)
	if !ok do return false
	out^ = slot.profile
	return true
}

ballistics_service_material_load :: proc(
	asset: Core.Asset_ID,
) -> (u32, Core.Physics_Service_Result) {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return 0, ballistics_service_err(.Not_Initialized)
	material_id, ok := ballistics_material_ensure_locked(asset)
	if !ok do return 0, ballistics_service_err(.Invalid_Argument, "ballistic material load failed")
	return material_id, {}
}

ballistics_service_material_get :: proc(
	material_id: u32,
	out: ^Core.Ballistics_Material,
) -> bool {
	if out == nil do return false
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return false
	if material_id == 0 {
		out^ = ballistics_material_default()
		return true
	}
	if material, ok := ballistics_material_find_locked(material_id); ok {
		out^ = material
		return true
	}
	return false
}

ballistics_service_curve_register :: proc(
	points: [^]Core.Ballistics_Curve_Point,
	count: u32,
) -> Core.Ballistics_Curve_ID {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return Core.BALLISTICS_CURVE_NONE
	return ballistics_curve_register_locked(points, count)
}

ballistics_service_curve_sample :: proc(curve: Core.Ballistics_Curve_ID, x: f32) -> f32 {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return 0
	value, ok := ballistics_curve_sample_locked(curve, x)
	if !ok do return 0
	return value
}

ballistics_service_budget_stats :: proc(out: ^Core.Ballistics_Budget_Stats) {
	if out == nil do return
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	out^ = Core.Ballistics_Budget_Stats {
		active_projectiles  = BALLISTICS.active_count,
		active_groups       = BALLISTICS.active_groups,
		traces_this_tick    = BALLISTICS.traces_this_tick,
		max_traces_per_tick = BALLISTICS.max_traces_per_tick,
		max_active          = BALLISTICS.max_active,
		tick                = BALLISTICS.tick,
	}
}

ballistics_service_reset :: proc() {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return
	ballistics_reset_runtime_locked()
}

ballistics_service_spread_preview :: proc(
	desc: Core.Ballistics_Spread_Desc,
	direction: mth.Vec3,
	out: [^]mth.Vec3,
	capacity: u32,
) -> u32 {
	if out == nil || capacity == 0 do return 0
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	if !ballistics_service_lock() do return 0
	return ballistics_spread_generate(desc, direction, out, capacity)
}

ballistics_service_build :: proc() -> Ballistics_Service {
	return Ballistics_Service {
		instance = cast(rawptr)&BALLISTICS,
		destroy  = ballistics_world_destroy,
		service_version = ballistics_service_service_version,
		trace = ballistics_service_trace,
		spawn = ballistics_service_spawn,
		cancel_group = ballistics_service_cancel_group,
		cancel_projectile = ballistics_service_cancel_projectile,
		explode = ballistics_service_explode,
		set_wind = ballistics_service_set_wind,
		set_budget = ballistics_service_set_budget,
		poll_events = ballistics_service_poll_events,
		step = ballistics_service_step,
		profile_load = ballistics_service_profile_load,
		profile_get = ballistics_service_profile_get,
		material_load = ballistics_service_material_load,
		material_get = ballistics_service_material_get,
		curve_register = ballistics_service_curve_register,
		curve_sample = ballistics_service_curve_sample,
		budget_stats = ballistics_service_budget_stats,
		reset = ballistics_service_reset,
		spread_preview = ballistics_service_spread_preview,
	}
}

ballistics_world_destroy :: proc(instance: rawptr) {
	_ = instance
	ballistics_shutdown()
}

ballistics_service_destroy_wrapper :: proc(instance: rawptr) {
	if instance == nil do return
	s := cast(^Ballistics_Service)instance
	if s.destroy != nil do s.destroy(s.instance)
	free(s, context.allocator)
}
