// BF_Ballistics/Runtime.odin
//
// Global runtime state for the optional ballistics plugin: fixed-capacity
// projectile/group pools, profile/material/curve caches, the event ring and the
// cached physics vtable. Everything in steady state uses preallocated storage.

package BF_Ballistics

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"

import Core "../../Core"
import mth "../../Core/BF_Math"

BALLISTICS_MAX_ACTIVE_CAPACITY :: 8192
BALLISTICS_MAX_GROUPS          :: 512
BALLISTICS_MAX_PROFILES        :: 64
BALLISTICS_MAX_MATERIALS       :: 64
BALLISTICS_MAX_CURVES          :: 64
BALLISTICS_CURVE_MAX_POINTS    :: 64
BALLISTICS_EVENT_RING_CAPACITY :: 4096

Ballistics_Curve_Slot :: struct {
	active: bool,
	count:  u32,
	points: [BALLISTICS_CURVE_MAX_POINTS]Core.Ballistics_Curve_Point,
}

Profile_Slot :: struct {
	active:    bool,
	asset:     Core.Asset_ID,
	profile:   Core.Ballistics_Projectile_Profile,
	resolved:  bool,
}

Material_Slot :: struct {
	active:   bool,
	material: Core.Ballistics_Material,
}

Ballistics_Event_Ring :: struct {
	items: [BALLISTICS_EVENT_RING_CAPACITY]Core.Ballistics_Event,
	head:  u32,
	tail:  u32,
	count: u32,
}

ballistics_event_ring_push :: proc(ring: ^Ballistics_Event_Ring, event: Core.Ballistics_Event) -> bool {
	if ring == nil do return false
	if ring.count >= BALLISTICS_EVENT_RING_CAPACITY do return false
	ring.items[ring.tail] = event
	ring.tail = (ring.tail + 1) % BALLISTICS_EVENT_RING_CAPACITY
	ring.count += 1
	return true
}

ballistics_event_ring_drain :: proc(
	ring: ^Ballistics_Event_Ring,
	out: [^]Core.Ballistics_Event,
	capacity: u32,
) -> u32 {
	if ring == nil || out == nil || capacity == 0 do return 0
	written := u32(0)
	for written < capacity && ring.count > 0 {
		out[written] = ring.items[ring.head]
		ring.items[ring.head] = {}
		ring.head = (ring.head + 1) % BALLISTICS_EVENT_RING_CAPACITY
		ring.count -= 1
		written += 1
	}
	return written
}

ballistics_event_ring_clear :: proc(ring: ^Ballistics_Event_Ring) {
	if ring == nil do return
	ring.head = 0
	ring.tail = 0
	ring.count = 0
}

Ballistics_Runtime :: struct {
	lock:      sync.Mutex,
	initialized: bool,
	physics:   ^Core.Physics_Service_ABI,
	asset_db:  ^Core.Asset_DB,

	tick:                u64,
	wind_enabled:        bool,
	wind:                mth.Vec3,
	max_traces_per_tick: u32,
	max_active:          u32,
	traces_this_tick:    u32,

	next_projectile_serial: u64,
	next_group_serial:      u64,

	active_count:   u32,
	active_groups:  u32,

	// Projectile pool. Handle = (generation << 32) | (slot_index + 1).
	projectile_slots:      [BALLISTICS_MAX_ACTIVE_CAPACITY]Projectile_Slot,
	projectile_free:       [BALLISTICS_MAX_ACTIVE_CAPACITY]u32,
	projectile_free_count: u32,
	bucket_heads:          [5]u32,

	group_slots:      [BALLISTICS_MAX_GROUPS]Group_Slot,
	group_free:       [BALLISTICS_MAX_GROUPS]u32,
	group_free_count: u32,

	profiles:  [BALLISTICS_MAX_PROFILES]Profile_Slot,
	materials: [BALLISTICS_MAX_MATERIALS]Material_Slot,
	curves:    [BALLISTICS_MAX_CURVES]Ballistics_Curve_Slot,

	events: Ballistics_Event_Ring,
}

@(private)
BALLISTICS: Ballistics_Runtime

ballistics_runtime_physics_locked :: proc() -> ^Core.Physics_Service_ABI {
	if BALLISTICS.physics == nil {
		BALLISTICS.physics = Core.engine_physics_service_abi()
	}
	return BALLISTICS.physics
}

ballistics_init :: proc() -> bool {
	BALLISTICS = {}
	BALLISTICS.physics = Core.engine_physics_service_abi()
	BALLISTICS.asset_db = Core.engine_asset_db()
	BALLISTICS.max_traces_per_tick = Core.BALLISTICS_DEFAULT_MAX_TRACES_PER_TICK
	BALLISTICS.max_active = Core.BALLISTICS_DEFAULT_MAX_ACTIVE
	BALLISTICS.projectile_free_count = BALLISTICS_MAX_ACTIVE_CAPACITY
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY do BALLISTICS.projectile_free[i] = u32(i)
	BALLISTICS.group_free_count = BALLISTICS_MAX_GROUPS
	for i in 0 ..< BALLISTICS_MAX_GROUPS do BALLISTICS.group_free[i] = u32(i)
	BALLISTICS.initialized = true
	return true
}

ballistics_set_asset_db :: proc(db: ^Core.Asset_DB) {
	if db != nil do BALLISTICS.asset_db = db
}

ballistics_shutdown :: proc() {
	sync.mutex_lock(&BALLISTICS.lock)
	defer sync.mutex_unlock(&BALLISTICS.lock)
	ballistics_reset_locked()
	BALLISTICS.initialized = false
	BALLISTICS.physics = nil
}

ballistics_reset_locked :: proc() {
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY {
		BALLISTICS.projectile_slots[i] = {}
	}
	for i in 0 ..< BALLISTICS_MAX_GROUPS {
		BALLISTICS.group_slots[i] = {}
	}
	BALLISTICS.projectile_free_count = BALLISTICS_MAX_ACTIVE_CAPACITY
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY do BALLISTICS.projectile_free[i] = u32(i)
	BALLISTICS.group_free_count = BALLISTICS_MAX_GROUPS
	for i in 0 ..< BALLISTICS_MAX_GROUPS do BALLISTICS.group_free[i] = u32(i)
	for i in 0 ..< 5 do BALLISTICS.bucket_heads[i] = 0
	BALLISTICS.active_count = 0
	BALLISTICS.active_groups = 0
	BALLISTICS.traces_this_tick = 0
	BALLISTICS.next_projectile_serial = 0
	BALLISTICS.next_group_serial = 0
	BALLISTICS.wind_enabled = false
	BALLISTICS.wind = {}
	ballistics_event_ring_clear(&BALLISTICS.events)
}

// ballistics_reset_runtime clears only transient state (projectiles, groups,
// events, budget counters) and keeps loaded profiles/materials/curves.
ballistics_reset_runtime_locked :: proc() {
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY {
		BALLISTICS.projectile_slots[i] = {}
	}
	for i in 0 ..< BALLISTICS_MAX_GROUPS {
		BALLISTICS.group_slots[i] = {}
	}
	BALLISTICS.projectile_free_count = BALLISTICS_MAX_ACTIVE_CAPACITY
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY do BALLISTICS.projectile_free[i] = u32(i)
	BALLISTICS.group_free_count = BALLISTICS_MAX_GROUPS
	for i in 0 ..< BALLISTICS_MAX_GROUPS do BALLISTICS.group_free[i] = u32(i)
	for i in 0 ..< 5 do BALLISTICS.bucket_heads[i] = 0
	BALLISTICS.active_count = 0
	BALLISTICS.active_groups = 0
	BALLISTICS.traces_this_tick = 0
	ballistics_event_ring_clear(&BALLISTICS.events)
}

ballistics_resolve_asset_path :: proc(source: string, allocator := context.allocator) -> (string, bool) {
	if len(source) == 0 do return "", false
	if filepath.is_abs(source) || os.exists(source) {
		return strings.clone(source, allocator), true
	}
	if root := Core.engine_get_asset_root(); len(root) > 0 {
		if joined, err := filepath.join({root, source}, allocator); err == nil {
			if os.exists(joined) do return joined, true
			delete(joined, allocator)
		}
	}
	if os.exists(source) do return strings.clone(source, allocator), true
	return "", false
}

// Sink routes events either to the ring (spawn/step/explosion) or to a caller
// buffer (trace).
Event_Sink :: struct {
	ring:     bool,
	out:      [^]Core.Ballistics_Event,
	capacity: u32,
	count:    u32,
	overflow: bool,
}

ballistics_sink_emit :: proc(sink: ^Event_Sink, event: Core.Ballistics_Event) {
	if sink == nil do return
	if sink.ring {
		if !ballistics_event_ring_push(&BALLISTICS.events, event) do sink.overflow = true
		return
	}
	if sink.out == nil || sink.capacity == 0 {
		sink.count += 1
		return
	}
	if sink.count >= sink.capacity {
		sink.overflow = true
		return
	}
	sink.out[sink.count] = event
	sink.count += 1
}
