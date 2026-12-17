// BF_Ballistics/Projectile.odin
//
// Fixed-capacity projectile pool, performance buckets, immediate trace and
// spread-group spawn, and per-step integration. All spatial queries go through
// the cached physics vtable; the plugin never links Box3D.

package BF_Ballistics

import "core:math"

import Core "../../Core"
import mth "../../Core/BF_Math"

Projectile_Slot :: struct {
	generation:    u32,
	active:        bool,
	handle:        Core.Ballistics_Projectile_Handle,
	group:         Core.Ballistics_Group_Handle,
	profile_asset: Core.Asset_ID,
	profile_index: int,
	performance:   Core.Ballistics_Performance,
	owner:         Core.Entity_Handle,
	position:      mth.Vec3,
	velocity:      mth.Vec3,
	age:           f32,
	distance:      f32,
	seed:          u64,
	ricochets:     u8,
	penetrations:  u8,
	impacts:       u16,
	ignore_body:   Core.Physics_Body_Handle,
	bucket_next:   u32, // node = slot_index + 1; 0 = end
	bucket_prev:   u32,
}

Group_Slot :: struct {
	generation:    u32,
	active:        bool,
	handle:        Core.Ballistics_Group_Handle,
	seed:          u64,
	owner:         Core.Entity_Handle,
	profile_asset: Core.Asset_ID,
	count:         u32,
	spawned:       u64,
	group_max:     u32,
}

@(private)
ballistics_make_handle :: #force_inline proc(index: int, generation: u32) -> u64 {
	return (u64(generation) << 32) | u64(index + 1)
}

@(private)
ballistics_projectile_slot_by_handle_locked :: proc(
	handle: Core.Ballistics_Projectile_Handle,
) -> (index: int, slot: ^Projectile_Slot, ok: bool) {
	h := u64(handle)
	if h == 0 do return 0, nil, false
	low := u32(h & 0xFFFFFFFF)
	if low == 0 do return 0, nil, false
	idx := int(low) - 1
	if idx < 0 || idx >= BALLISTICS_MAX_ACTIVE_CAPACITY do return 0, nil, false
	gen := u32(h >> 32)
	s := &BALLISTICS.projectile_slots[idx]
	if !s.active || s.generation != gen do return 0, nil, false
	return idx, s, true
}

@(private)
ballistics_group_slot_by_handle_locked :: proc(
	handle: Core.Ballistics_Group_Handle,
) -> (index: int, slot: ^Group_Slot, ok: bool) {
	h := u64(handle)
	if h == 0 do return 0, nil, false
	low := u32(h & 0xFFFFFFFF)
	if low == 0 do return 0, nil, false
	idx := int(low) - 1
	if idx < 0 || idx >= BALLISTICS_MAX_GROUPS do return 0, nil, false
	gen := u32(h >> 32)
	s := &BALLISTICS.group_slots[idx]
	if !s.active || s.generation != gen do return 0, nil, false
	return idx, s, true
}

@(private)
ballistics_bucket_insert_locked :: proc(index: int) {
	slot := &BALLISTICS.projectile_slots[index]
	b := int(slot.performance)
	if b < 0 || b >= len(BALLISTICS.bucket_heads) do b = int(Core.Ballistics_Performance.Custom)
	node := u32(index + 1)
	old_head := BALLISTICS.bucket_heads[b]
	slot.bucket_prev = 0
	slot.bucket_next = old_head
	if old_head != 0 do BALLISTICS.projectile_slots[old_head - 1].bucket_prev = node
	BALLISTICS.bucket_heads[b] = node
}

@(private)
ballistics_bucket_remove_locked :: proc(index: int) {
	slot := &BALLISTICS.projectile_slots[index]
	b := int(slot.performance)
	if b < 0 || b >= len(BALLISTICS.bucket_heads) do b = int(Core.Ballistics_Performance.Custom)
	prev := slot.bucket_prev
	next := slot.bucket_next
	if prev != 0 {
		BALLISTICS.projectile_slots[prev - 1].bucket_next = next
	} else if BALLISTICS.bucket_heads[b] == u32(index + 1) {
		BALLISTICS.bucket_heads[b] = next
	}
	if next != 0 do BALLISTICS.projectile_slots[next - 1].bucket_prev = prev
	slot.bucket_next = 0
	slot.bucket_prev = 0
}

@(private)
ballistics_deactivate_slot_locked :: proc(index: int) {
	slot := &BALLISTICS.projectile_slots[index]
	if !slot.active do return
	ballistics_bucket_remove_locked(index)
	if group_idx, group, ok := ballistics_group_slot_by_handle_locked(slot.group); ok {
		_ = group_idx
		if group.count > 0 do group.count -= 1
	}
	slot.active = false
	slot.handle = Core.BALLISTICS_PROJECTILE_HANDLE_INVALID
	slot.bucket_next = 0
	slot.bucket_prev = 0
	if BALLISTICS.active_count > 0 do BALLISTICS.active_count -= 1
	if BALLISTICS.projectile_free_count < BALLISTICS_MAX_ACTIVE_CAPACITY {
		BALLISTICS.projectile_free[BALLISTICS.projectile_free_count] = u32(index)
		BALLISTICS.projectile_free_count += 1
	}
}

@(private)
ballistics_alloc_projectile_slot_locked :: proc() -> (index: int, slot: ^Projectile_Slot, ok: bool) {
	if BALLISTICS.projectile_free_count == 0 do return 0, nil, false
	if BALLISTICS.active_count >= BALLISTICS.max_active do return 0, nil, false
	BALLISTICS.projectile_free_count -= 1
	idx := int(BALLISTICS.projectile_free[BALLISTICS.projectile_free_count])
	slot = &BALLISTICS.projectile_slots[idx]
	gen := slot.generation + 1
	if gen == 0 do gen = 1
	slot^ = {}
	slot.generation = gen
	slot.active = true
	slot.handle = Core.Ballistics_Projectile_Handle(ballistics_make_handle(idx, gen))
	BALLISTICS.active_count += 1
	return idx, slot, true
}

@(private)
ballistics_alloc_group_slot_locked :: proc() -> (index: int, slot: ^Group_Slot, ok: bool) {
	if BALLISTICS.group_free_count == 0 do return 0, nil, false
	if BALLISTICS.active_groups >= BALLISTICS_MAX_GROUPS do return 0, nil, false
	BALLISTICS.group_free_count -= 1
	idx := int(BALLISTICS.group_free[BALLISTICS.group_free_count])
	slot = &BALLISTICS.group_slots[idx]
	gen := slot.generation + 1
	if gen == 0 do gen = 1
	slot^ = {}
	slot.generation = gen
	slot.active = true
	slot.handle = Core.Ballistics_Group_Handle(ballistics_make_handle(idx, gen))
	BALLISTICS.active_groups += 1
	return idx, slot, true
}

@(private)
ballistics_free_group_slot_locked :: proc(index: int) {
	slot := &BALLISTICS.group_slots[index]
	if !slot.active do return
	slot.active = false
	slot.handle = Core.BALLISTICS_GROUP_HANDLE_INVALID
	if BALLISTICS.active_groups > 0 do BALLISTICS.active_groups -= 1
	if BALLISTICS.group_free_count < BALLISTICS_MAX_GROUPS {
		BALLISTICS.group_free[BALLISTICS.group_free_count] = u32(index)
		BALLISTICS.group_free_count += 1
	}
}

// --- Shot working state ----------------------------------------------------

Ballistics_Shot :: struct {
	handle:        Core.Ballistics_Projectile_Handle,
	group:         Core.Ballistics_Group_Handle,
	owner:         Core.Entity_Handle,
	seed:          u64,
	profile:       ^Core.Ballistics_Projectile_Profile,
	profile_asset: Core.Asset_ID,
	position:      mth.Vec3,
	direction:     mth.Vec3,
	speed:         f32,
	remaining:     f32,
	distance:      f32,
	age:           f32,
	ricochets:     u8,
	penetrations:  u8,
	impacts:       u16,
	ignore_body:   Core.Physics_Body_Handle,
	active:        bool,
}

@(private)
ballistics_shot_event :: proc(
	shot: ^Ballistics_Shot,
	kind: Core.Ballistics_Event_Kind,
	position, normal, direction: mth.Vec3,
	material_id: u32,
	thickness_mm, effective_rha_mm: f32,
) -> Core.Ballistics_Event {
	return Core.Ballistics_Event {
		kind              = kind,
		projectile        = shot.handle,
		group             = shot.group,
		position          = position,
		normal            = normal,
		direction         = direction,
		owner             = shot.owner,
		material          = material_id,
		speed             = shot.speed,
		energy            = ballistics_energy(shot.profile.mass, shot.speed),
		thickness_mm      = thickness_mm,
		effective_rha_mm  = effective_rha_mm,
		penetration_count = shot.penetrations,
		ricochet_count    = shot.ricochets,
		profile           = shot.profile_asset,
		seed              = shot.seed,
		damage_payload    = shot.profile.damage_payload,
	}
}

@(private)
ballistics_closest_raycast :: proc(
	origin, translation: mth.Vec3,
	ignore_body: Core.Physics_Body_Handle,
) -> Core.Physics_Ray_Hit {
	hits: [16]Core.Physics_Ray_Hit
	count := Core.engine_physics_raycast_all(
		origin,
		translation,
		Core.Physics_Query_Filter{ignore_body = ignore_body},
		&hits[0],
		16,
	)
	best: Core.Physics_Ray_Hit
	found := false
	for i in 0 ..< int(min(count, 16)) {
		h := hits[i]
		if !h.hit do continue
		if !found || h.fraction < best.fraction {
			best = h
			found = true
		}
	}
	if !found do return {}
	best.hit = true
	return best
}

@(private)
ballistics_vec3_scale :: #force_inline proc(v: mth.Vec3, s: f32) -> mth.Vec3 {
	return {v.x * s, v.y * s, v.z * s}
}

@(private)
ballistics_vec3_add :: #force_inline proc(a, b: mth.Vec3) -> mth.Vec3 {
	return {a.x + b.x, a.y + b.y, a.z + b.z}
}

// ballistics_travel_locked advances one shot up to `shot.remaining` metres,
// resolving hits, penetrations and ricochets. The caller must hold the
// ballistics lock.
ballistics_travel_locked :: proc(shot: ^Ballistics_Shot, sink: ^Event_Sink) -> bool {
	if shot == nil || shot.profile == nil do return false
	profile := shot.profile
	features := profile.features
	limits := profile.limits
	guard := 0
	for shot.active && shot.remaining > 1e-5 && guard < 48 {
		guard += 1
		if limits.max_time > 0 && shot.age > limits.max_time {
			ev := ballistics_shot_event(shot, .Stopped, shot.position, {}, shot.direction, 0, 0, 0)
			ballistics_sink_emit(sink, ev)
			shot.active = false
			break
		}
		max_dist := limits.max_distance
		if max_dist > 0 && shot.distance >= max_dist - 1e-4 {
			ev := ballistics_shot_event(shot, .Stopped, shot.position, {}, shot.direction, 0, 0, 0)
			ballistics_sink_emit(sink, ev)
			shot.active = false
			break
		}
		rem := shot.remaining
		if max_dist > 0 {
			allowed := max_dist - shot.distance
			if allowed < rem do rem = allowed
		}
		if rem <= 1e-5 do break
		if mth.vec3_len(shot.direction) <= 1e-6 do break
		shot.direction = mth.vec3_norm(shot.direction)
		translation := ballistics_vec3_scale(shot.direction, rem)
		filter := Core.Physics_Query_Filter{ignore_body = shot.ignore_body}
		hit: Core.Physics_Ray_Hit
		if .Swept_Query in features && profile.collision_radius > 0 {
			hit = Core.engine_physics_spherecast(
				shot.position, translation, profile.collision_radius, filter,
			)
		} else {
			hit = ballistics_closest_raycast(shot.position, translation, shot.ignore_body)
		}
		if !hit.hit {
			shot.position = ballistics_vec3_add(shot.position, translation)
			shot.distance += rem
			shot.remaining -= rem
			if .Speed_Degradation in features {
				loss := profile.speed_loss_per_mm_rha * 0.001 * rem
				if loss > 0 do shot.speed = max(shot.speed - loss, f32(0))
			}
			if max_dist > 0 && shot.distance >= max_dist - 1e-4 {
				ev := ballistics_shot_event(shot, .Stopped, shot.position, {}, shot.direction, 0, 0, 0)
				ballistics_sink_emit(sink, ev)
				shot.active = false
			}
			break
		}

		hit_dist := clamp(hit.fraction, f32(0), f32(1)) * rem
		hit_pos := ballistics_vec3_add(shot.position, ballistics_vec3_scale(shot.direction, hit_dist))
		if mth.vec3_len(hit.point) > 1e-6 do hit_pos = hit.point
		normal := hit.normal
		if mth.vec3_len(normal) <= 1e-6 do normal = ballistics_vec3_scale(shot.direction, -1)
		normal = mth.vec3_norm(normal)

		shot.position = hit_pos
		shot.distance += hit_dist
		shot.remaining = max(shot.remaining - hit_dist, f32(0))
		shot.impacts += 1

		material := ballistics_material_for_hit_locked(hit.user, hit.body)
		calc_material := material
		if .Material_Penetration not_in features {
			calc_material = ballistics_material_default()
		}
		chord_m := ballistics_body_chord_m(hit.body, hit_pos, shot.direction)
		thickness_mm := max(chord_m, f32(0)) * 1000
		if thickness_mm <= 1e-4 do thickness_mm = max(calc_material.nominal_thickness_mm, f32(0.1))
		angle_cos := clamp(abs(ballistics_dot(shot.direction, normal)), f32(0), f32(1))
		angle_deg := math.acos(angle_cos) * (180.0 / math.PI)
		effective_mm := ballistics_effective_rha_mm(
			profile, &calc_material, shot.speed, thickness_mm, angle_cos,
		)
		pen_capacity := ballistics_penetration_capacity_mm(profile, &calc_material, shot.speed)

		hit_ev := ballistics_shot_event(
			shot, .Hit, hit_pos, normal, shot.direction, material.material_id,
			thickness_mm, effective_mm,
		)
		hit_ev.body = hit.body
		hit_ev.shape = hit.shape
		ballistics_sink_emit(sink, hit_ev)

		// Ricochet decision first: at high obliquity the plate deflects.
		critical := ballistics_material_critical_angle(&calc_material, shot.speed)
		can_ricochet := .Ricochet in features &&
			shot.ricochets < limits.max_ricochets &&
			angle_deg >= critical &&
			angle_deg < 89.0 &&
			shot.speed > 1.0
		if can_ricochet {
			shot.ricochets += 1
			reflected := ballistics_reflect(shot.direction, normal)
			retention := profile.ricochet_energy_retention
			if !(retention > 0) do retention = calc_material.energy_retention
			if !(retention > 0) do retention = 0.6
			retention = clamp(retention, f32(0), f32(1))
			shot.speed *= retention
			scatter := profile.ricochet_scatter_deg
			if !(scatter > 0) do scatter = calc_material.scatter_deg
			if scatter > 0 {
				reflected = ballistics_scatter_direction(
					reflected, shot.seed, u32(shot.ricochets), scatter,
				)
			}
			shot.direction = reflected
			shot.ignore_body = Core.PHYSICS_BODY_HANDLE_INVALID
			shot.position = ballistics_vec3_add(hit_pos, ballistics_vec3_scale(reflected, 0.002))
			ev := ballistics_shot_event(
				shot, .Ricochet, hit_pos, normal, reflected, material.material_id,
				thickness_mm, effective_mm,
			)
			ev.body = hit.body
			ev.shape = hit.shape
			ballistics_sink_emit(sink, ev)
			if shot.speed <= 1.0 {
				stop_ev := ballistics_shot_event(
					shot, .Stopped, shot.position, normal, shot.direction, material.material_id,
					thickness_mm, effective_mm,
				)
				ballistics_sink_emit(sink, stop_ev)
				shot.active = false
			}
			continue
		}

		// Penetration resolution.
		can_penetrate := .Penetration in features &&
			shot.penetrations < limits.max_penetrations &&
			pen_capacity > effective_mm &&
			shot.speed > 1.0
		if can_penetrate {
			shot.penetrations += 1
			loss := effective_mm * max(profile.speed_loss_per_mm_rha, f32(0))
			shot.speed = max(shot.speed - loss, f32(0))
			exit_adv := max(chord_m, calc_material.nominal_thickness_mm / 1000.0)
			if exit_adv <= 1e-4 do exit_adv = 0.01
			shot.position = ballistics_vec3_add(hit_pos, ballistics_vec3_scale(shot.direction, exit_adv))
			consume := min(exit_adv, shot.remaining)
			shot.remaining -= consume
			shot.distance += exit_adv
			shot.ignore_body = hit.body
			ev := ballistics_shot_event(
				shot, .Penetrated, shot.position, normal, shot.direction,
				material.material_id, thickness_mm, effective_mm,
			)
			ev.body = hit.body
			ev.shape = hit.shape
			ballistics_sink_emit(sink, ev)
			if shot.speed <= 1.0 {
				stop_ev := ballistics_shot_event(
					shot, .Stopped, shot.position, normal, shot.direction, material.material_id,
					thickness_mm, effective_mm,
				)
				ballistics_sink_emit(sink, stop_ev)
				shot.active = false
			}
			continue
		}

		// Stopped by the surface.
		shot.remaining = 0
		ev := ballistics_shot_event(
			shot, .Stopped, hit_pos, normal, shot.direction, material.material_id,
			thickness_mm, effective_mm,
		)
		ev.body = hit.body
		ev.shape = hit.shape
		ballistics_sink_emit(sink, ev)
		shot.active = false
	}
	return shot.active
}

// --- Trace -----------------------------------------------------------------

ballistics_trace_locked :: proc(
	desc: Core.Ballistics_Spawn_Desc,
	out: [^]Core.Ballistics_Event,
	capacity: u32,
) -> u32 {
	if BALLISTICS.traces_this_tick >= BALLISTICS.max_traces_per_tick do return 0
	profile_slot, ok := ballistics_profile_ensure_locked(desc.profile)
	if !ok do return 0
	profile := &profile_slot.profile
	speed := desc.speed > 0 ? desc.speed : profile.muzzle_velocity
	if !(speed > 0) do return 0
	dir := desc.direction
	if mth.vec3_len(dir) <= 1e-6 do dir = desc.spread.axis
	if mth.vec3_len(dir) <= 1e-6 do dir = {0, 0, 1}
	dir = mth.vec3_norm(dir)
	velocity := ballistics_vec3_add(ballistics_vec3_scale(dir, speed), desc.inherited_velocity)
	speed = mth.vec3_len(velocity)
	if speed <= 1e-6 do return 0
	dir = ballistics_vec3_scale(velocity, 1.0 / speed)

	BALLISTICS.traces_this_tick += 1
	max_dist := profile.limits.max_distance
	if max_dist <= 0 do max_dist = 4000
	shot := Ballistics_Shot {
		handle        = Core.BALLISTICS_PROJECTILE_HANDLE_INVALID,
		group         = desc.group,
		owner         = desc.owner_entity,
		seed          = desc.seed,
		profile       = profile,
		profile_asset = desc.profile,
		position      = desc.origin,
		direction     = dir,
		speed         = speed,
		remaining     = max_dist,
		active        = true,
		ignore_body   = Core.PHYSICS_BODY_HANDLE_INVALID,
	}
	sink := Event_Sink{ring = false, out = out, capacity = capacity}
	ballistics_travel_locked(&shot, &sink)
	return sink.count
}

// --- Spawn -----------------------------------------------------------------

ballistics_spawn_locked :: proc(
	desc: Core.Ballistics_Spawn_Desc,
) -> (Core.Ballistics_Group_Handle, u32, Core.Physics_Service_Result) {
	profile_slot, ok := ballistics_profile_ensure_locked(desc.profile)
	if !ok {
		return Core.BALLISTICS_GROUP_HANDLE_INVALID, 0,
			Core.Physics_Service_Result{error = .Invalid_Argument}
	}
	profile := &profile_slot.profile
	profile_index := int((uintptr(profile_slot) - uintptr(&BALLISTICS.profiles[0])) / size_of(Profile_Slot))

	base_seed := desc.seed
	if base_seed == 0 do base_seed = desc.spread.seed
	if base_seed == 0 do base_seed = 0x9E3779B97F4A7C15 ~ (BALLISTICS.tick * 0xBF58476D1CE4E5B9)

	spread := desc.spread
	spread.seed = base_seed
	dirs: [Core.BALLISTICS_MAX_SPREAD_COUNT]mth.Vec3
	dir_count := int(ballistics_spread_generate(
		spread, desc.direction, &dirs[0], Core.BALLISTICS_MAX_SPREAD_COUNT,
	))
	if dir_count == 0 {
		return Core.BALLISTICS_GROUP_HANDLE_INVALID, 0,
			Core.Physics_Service_Result{error = .Invalid_Argument}
	}

	// Resolve or create the group.
	group_index := -1
	group: ^Group_Slot
	group_handle := desc.group
	if group_handle == Core.BALLISTICS_GROUP_HANDLE_INVALID {
		gi, gs, gok := ballistics_alloc_group_slot_locked()
		if !gok {
			return Core.BALLISTICS_GROUP_HANDLE_INVALID, 0,
				Core.Physics_Service_Result{error = .Create_Failed}
		}
		group_index = gi
		group = gs
		group.seed = base_seed
		group.owner = desc.owner_entity
		group.profile_asset = desc.profile
		group.group_max = Core.BALLISTICS_MAX_PROJECTILES_PER_GROUP
		group_handle = group.handle
	} else {
		gi, gs, gok := ballistics_group_slot_by_handle_locked(group_handle)
		if !gok {
			return Core.BALLISTICS_GROUP_HANDLE_INVALID, 0,
				Core.Physics_Service_Result{error = .Invalid_Argument}
		}
		group_index = gi
		group = gs
	}
	_ = group_index

	performance := profile.performance
	max_dist := profile.limits.max_distance
	if max_dist <= 0 do max_dist = 4000

	spawned := u32(0)
	if performance == .Hitscan {
		// Hitscan never allocates a projectile: each shot resolves immediately.
		for i in 0 ..< dir_count {
			if group.count >= group.group_max do break
			if BALLISTICS.traces_this_tick >= BALLISTICS.max_traces_per_tick do break
			speed := desc.speed > 0 ? desc.speed : profile.muzzle_velocity
			if !(speed > 0) do continue
			velocity := ballistics_vec3_add(
				ballistics_vec3_scale(dirs[i], speed), desc.inherited_velocity,
			)
			shot_speed := mth.vec3_len(velocity)
			if shot_speed <= 1e-6 do continue
			shot_dir := ballistics_vec3_scale(velocity, 1.0 / shot_speed)
			BALLISTICS.traces_this_tick += 1
			shot := Ballistics_Shot {
				handle        = Core.BALLISTICS_PROJECTILE_HANDLE_INVALID,
				group         = group_handle,
				owner         = desc.owner_entity,
				seed          = base_seed ~ (u64(i + 1) * 0x9E3779B97F4A7C15),
				profile       = profile,
				profile_asset = desc.profile,
				position      = desc.origin,
				direction     = shot_dir,
				speed         = shot_speed,
				remaining     = max_dist,
				active        = true,
				ignore_body   = Core.PHYSICS_BODY_HANDLE_INVALID,
			}
			sink := Event_Sink{ring = true}
			ballistics_travel_locked(&shot, &sink)
			spawned += 1
			group.count += 1
			group.spawned += 1
		}
		return group_handle, spawned, {}
	}

	group_remaining := group.group_max - min(group.count, group.group_max)
	global_remaining := BALLISTICS.max_active - min(BALLISTICS.active_count, BALLISTICS.max_active)
	limit := min(dir_count, int(group_remaining))
	limit = min(limit, int(global_remaining))
	limit = min(limit, int(BALLISTICS.projectile_free_count))
	for i in 0 ..< limit {
		idx, slot, alloc_ok := ballistics_alloc_projectile_slot_locked()
		if !alloc_ok do break
		speed := desc.speed > 0 ? desc.speed : profile.muzzle_velocity
		if !(speed > 0) do speed = profile.muzzle_velocity
		velocity := ballistics_vec3_add(
			ballistics_vec3_scale(dirs[i], speed), desc.inherited_velocity,
		)
		slot.group = group_handle
		slot.profile_asset = desc.profile
		slot.profile_index = profile_index
		slot.performance = profile.performance
		slot.owner = desc.owner_entity
		slot.position = desc.origin
		slot.velocity = velocity
		slot.age = 0
		slot.distance = 0
		slot.seed = base_seed ~ (u64(i + 1) * 0x9E3779B97F4A7C15)
		slot.ricochets = 0
		slot.penetrations = 0
		slot.impacts = 0
		slot.ignore_body = Core.PHYSICS_BODY_HANDLE_INVALID
		ballistics_bucket_insert_locked(idx)
		spawned += 1
		group.count += 1
		group.spawned += 1
	}
	return group_handle, spawned, {}
}

// --- Step ------------------------------------------------------------------

@(private)
ballistics_apply_drag_locked :: proc(
	profile: ^Core.Ballistics_Projectile_Profile,
	velocity: ^mth.Vec3,
	dt: f32,
) {
	features := profile.features
	has_drag := .Drag in features || .Ballistic_Coefficient in features
	has_wind := .Wind in features && BALLISTICS.wind_enabled
	if !has_drag && !has_wind do return
	rel := velocity^
	if has_wind {
		w := ballistics_vec3_scale(BALLISTICS.wind, profile.wind_response)
		rel = ballistics_vec3_add(rel, ballistics_vec3_scale(w, -1))
	}
	if has_drag {
		vmag := mth.vec3_len(rel)
		if vmag <= 1e-4 do return
		cd_a := profile.cross_section / max(profile.mass, f32(1e-4))
		if .Ballistic_Coefficient in features {
			cd_a /= max(profile.ballistic_coefficient, f32(0.01))
		}
		k := 0.5 * 1.225 * cd_a * vmag
		accel := ballistics_vec3_scale(rel, -k)
		velocity^ = ballistics_vec3_add(velocity^, ballistics_vec3_scale(accel, dt))
	} else if has_wind {
		// Wind-only coupling: converge lightly toward the wind-with-response.
		target := ballistics_vec3_scale(BALLISTICS.wind, profile.wind_response)
		delta := ballistics_vec3_add(target, ballistics_vec3_scale(velocity^, -1))
		blend := min(dt * 0.5, f32(1))
		velocity^ = ballistics_vec3_add(velocity^, ballistics_vec3_scale(delta, blend))
	}
}

@(private)
ballistics_slot_emit_zero_speed_locked :: proc(
	index: int,
	profile: ^Core.Ballistics_Projectile_Profile,
) {
	slot := &BALLISTICS.projectile_slots[index]
	sink := Event_Sink{ring = true}
	shot := Ballistics_Shot {
		handle = slot.handle, group = slot.group, owner = slot.owner,
		seed = slot.seed, profile = profile, profile_asset = slot.profile_asset,
		position = slot.position, direction = {0, 0, 1}, speed = 0,
		ricochets = slot.ricochets, penetrations = slot.penetrations,
		impacts = slot.impacts, age = slot.age, distance = slot.distance,
		active = true, ignore_body = slot.ignore_body,
	}
	ev := ballistics_shot_event(&shot, .Stopped, slot.position, {}, {}, 0, 0, 0)
	ballistics_sink_emit(&sink, ev)
	ballistics_deactivate_slot_locked(index)
}

@(private)
ballistics_slot_travel_once_locked :: proc(
	index: int,
	profile: ^Core.Ballistics_Projectile_Profile,
	sub_dt: f32,
) {
	slot := &BALLISTICS.projectile_slots[index]
	if !slot.active do return
	speed := mth.vec3_len(slot.velocity)
	if speed <= 1e-3 {
		ballistics_slot_emit_zero_speed_locked(index, profile)
		return
	}
	dir := ballistics_vec3_scale(slot.velocity, 1.0 / speed)
	shot := Ballistics_Shot {
		handle        = slot.handle,
		group         = slot.group,
		owner         = slot.owner,
		seed          = slot.seed,
		profile       = profile,
		profile_asset = slot.profile_asset,
		position      = slot.position,
		direction     = dir,
		speed         = speed,
		remaining     = speed * sub_dt,
		distance      = slot.distance,
		age           = slot.age,
		ricochets     = slot.ricochets,
		penetrations  = slot.penetrations,
		impacts       = slot.impacts,
		ignore_body   = slot.ignore_body,
		active        = true,
	}
	sink := Event_Sink{ring = true}
	ballistics_travel_locked(&shot, &sink)
	slot.position = shot.position
	slot.velocity = ballistics_vec3_scale(shot.direction, shot.speed)
	slot.distance = shot.distance
	slot.age = shot.age
	slot.ricochets = shot.ricochets
	slot.penetrations = shot.penetrations
	slot.impacts = shot.impacts
	slot.ignore_body = shot.ignore_body
	if !shot.active {
		ballistics_deactivate_slot_locked(index)
	}
}

@(private)
ballistics_simulate_slot_locked :: proc(index: int, dt: f32, gravity: mth.Vec3) {
	slot := &BALLISTICS.projectile_slots[index]
	if !slot.active do return
	if slot.profile_index < 0 || slot.profile_index >= BALLISTICS_MAX_PROFILES {
		ballistics_deactivate_slot_locked(index)
		return
	}
	profile_slot := &BALLISTICS.profiles[slot.profile_index]
	if !profile_slot.active {
		ballistics_deactivate_slot_locked(index)
		return
	}
	profile := &profile_slot.profile
	features := profile.features
	slot.age += dt
	if profile.limits.max_time > 0 && slot.age > profile.limits.max_time {
		sink := Event_Sink{ring = true}
		shot := Ballistics_Shot {
			handle = slot.handle, group = slot.group, owner = slot.owner,
			seed = slot.seed, profile = profile, profile_asset = slot.profile_asset,
			position = slot.position,
			direction = mth.vec3_norm(slot.velocity),
			speed = mth.vec3_len(slot.velocity),
			ricochets = slot.ricochets, penetrations = slot.penetrations,
			impacts = slot.impacts, age = slot.age, distance = slot.distance,
			active = true, ignore_body = slot.ignore_body,
		}
		ev := ballistics_shot_event(&shot, .Stopped, slot.position, {}, shot.direction, 0, 0, 0)
		ballistics_sink_emit(&sink, ev)
		ballistics_deactivate_slot_locked(index)
		return
	}

	substeps := 1
	if .Substep in features {
		substeps = clamp(int(profile.limits.max_substeps), 1, 8)
	}
	sub_dt := dt / f32(substeps)
	for _ in 0 ..< substeps {
		if !slot.active do break
		if .Gravity in features {
			g := ballistics_vec3_scale(gravity, profile.gravity_scale)
			slot.velocity = ballistics_vec3_add(slot.velocity, ballistics_vec3_scale(g, sub_dt))
		}
		ballistics_apply_drag_locked(profile, &slot.velocity, sub_dt)
		ballistics_slot_travel_once_locked(index, profile, sub_dt)
	}
}

@(private)
ballistics_slot_batchable_locked :: proc(index: int, dt: f32) -> bool {
	slot := &BALLISTICS.projectile_slots[index]
	if !slot.active do return false
	if slot.profile_index < 0 || slot.profile_index >= BALLISTICS_MAX_PROFILES do return false
	profile_slot := &BALLISTICS.profiles[slot.profile_index]
	if !profile_slot.active do return false
	profile := &profile_slot.profile
	if .Substep in profile.features {
		substeps := clamp(int(profile.limits.max_substeps), 1, 8)
		if substeps > 1 do return false
	}
	if profile.limits.max_time > 0 && slot.age + dt > profile.limits.max_time {
		return false
	}
	return true
}

@(private)
ballistics_flush_batch_locked :: proc(indices: []int, dt: f32, gravity: mth.Vec3) {
	if len(indices) == 0 do return
	slot0 := &BALLISTICS.projectile_slots[indices[0]]
	profile := &BALLISTICS.profiles[slot0.profile_index].profile
	features := profile.features
	vx, vy, vz: [8]f32
	for idx, i in indices {
		slot := &BALLISTICS.projectile_slots[idx]
		slot.age += dt
		vx[i] = slot.velocity.x
		vy[i] = slot.velocity.y
		vz[i] = slot.velocity.z
	}
	has_drag := .Drag in features || .Ballistic_Coefficient in features
	has_wind := .Wind in features && BALLISTICS.wind_enabled
	ballistics_integrate_velocities(
		&vx[0], &vy[0], &vz[0], len(indices), dt, gravity, profile.gravity_scale,
		.Gravity in features, has_drag, has_wind,
		.Ballistic_Coefficient in features,
		BALLISTICS.wind, profile.wind_response,
		profile.cross_section, profile.mass, profile.ballistic_coefficient,
	)
	for idx, i in indices {
		slot := &BALLISTICS.projectile_slots[idx]
		slot.velocity = {vx[i], vy[i], vz[i]}
		ballistics_slot_travel_once_locked(idx, profile, dt)
	}
}

ballistics_step_locked :: proc(dt: f32) {
	BALLISTICS.traces_this_tick = 0
	BALLISTICS.tick += 1
	if !(dt > 0) do return
	gravity := mth.Vec3{0, -9.81, 0}
	if physics := ballistics_runtime_physics_locked(); physics != nil && physics.world_gravity != nil {
		gravity = physics.world_gravity()
	}
	for bucket in 0 ..< len(BALLISTICS.bucket_heads) {
		node := BALLISTICS.bucket_heads[bucket]
		batch: [8]int
		batch_count := 0
		batch_profile := -1
		for node != 0 {
			idx := int(node - 1)
			next := BALLISTICS.projectile_slots[idx].bucket_next
			if BALLISTICS.projectile_slots[idx].active {
				if ballistics_slot_batchable_locked(idx, dt) {
					profile_index := BALLISTICS.projectile_slots[idx].profile_index
					if batch_count > 0 &&
					   (profile_index != batch_profile || batch_count == len(batch)) {
						ballistics_flush_batch_locked(batch[:batch_count], dt, gravity)
						batch_count = 0
					}
					if batch_count == 0 do batch_profile = profile_index
					batch[batch_count] = idx
					batch_count += 1
				} else {
					if batch_count > 0 {
						ballistics_flush_batch_locked(batch[:batch_count], dt, gravity)
						batch_count = 0
					}
					ballistics_simulate_slot_locked(idx, dt, gravity)
				}
			}
			node = next
		}
		if batch_count > 0 {
			ballistics_flush_batch_locked(batch[:batch_count], dt, gravity)
		}
	}
}

ballistics_cancel_group_locked :: proc(group: Core.Ballistics_Group_Handle) {
	group_index, _, ok := ballistics_group_slot_by_handle_locked(group)
	if !ok do return
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY {
		slot := &BALLISTICS.projectile_slots[i]
		if slot.active && slot.group == group {
			ballistics_deactivate_slot_locked(i)
		}
	}
	ballistics_free_group_slot_locked(group_index)
}

ballistics_cancel_projectile_locked :: proc(projectile: Core.Ballistics_Projectile_Handle) {
	idx, _, ok := ballistics_projectile_slot_by_handle_locked(projectile)
	if !ok do return
	ballistics_deactivate_slot_locked(idx)
}
