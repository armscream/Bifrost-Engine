// BF_Ballistics/Explosion.odin
//
// Radial explosion impulse with optional line-of-sight checks and optional
// fragment projectiles spawned through the shared spread pipeline.

package BF_Ballistics

import Core "../../Core"
import mth "../../Core/BF_Math"

BALLISTICS_EXPLOSION_MAX_BODIES :: 64

ballistics_explode_locked :: proc(
	desc: Core.Ballistics_Explosion_Desc,
) -> Core.Physics_Service_Result {
	if !(desc.radius > 0) {
		return Core.Physics_Service_Result{error = .Invalid_Argument}
	}
	origin := desc.origin
	radius := desc.radius
	aabb := mth.AABB {
		min = {origin.x - radius, origin.y - radius, origin.z - radius},
		max = {origin.x + radius, origin.y + radius, origin.z + radius},
	}
	bodies: [BALLISTICS_EXPLOSION_MAX_BODIES]Core.Physics_Body_Handle
	count := Core.engine_physics_overlap_aabb(
		aabb,
		Core.Physics_Query_Filter{},
		&bodies[0],
		BALLISTICS_EXPLOSION_MAX_BODIES,
	)
	affected := u32(0)
	for i in 0 ..< int(min(count, BALLISTICS_EXPLOSION_MAX_BODIES)) {
		body := bodies[i]
		if body == Core.PHYSICS_BODY_HANDLE_INVALID do continue
		// Deduplicate earlier entries.
		dup := false
		for j in 0 ..< i {
			if bodies[j] == body {
				dup = true
				break
			}
		}
		if dup do continue
		pos, _, ok := Core.engine_physics_body_get_transform(body)
		if !ok do continue
		delta := mth.Vec3{pos.x - origin.x, pos.y - origin.y, pos.z - origin.z}
		dist := mth.vec3_len(delta)
		if desc.radius > 0 && dist > desc.radius do continue
		if desc.line_of_sight && dist > 1e-4 {
			hit := ballistics_closest_raycast(
				origin, delta, Core.PHYSICS_BODY_HANDLE_INVALID,
			)
			if hit.hit && hit.body != body && hit.fraction < 0.999 do continue
		}
		t := desc.radius > 0 ? clamp(dist / desc.radius, f32(0), f32(1)) : f32(1)
		falloff := 1.0 - t
		if desc.damage_curve != Core.BALLISTICS_CURVE_NONE {
			if sampled, ok := ballistics_curve_sample_locked(desc.damage_curve, t); ok {
				falloff = clamp(sampled, f32(0), f32(1))
			}
		}
		dir := mth.Vec3{}
		if dist > 1e-5 do dir = ballistics_vec3_scale(delta, 1.0 / dist)
		impulse := ballistics_vec3_scale(dir, desc.impulse * falloff)
		_ = Core.engine_physics_body_apply_impulse(body, impulse, pos, true)
		affected += 1
	}

	explosion_ev := Core.Ballistics_Event {
		kind     = .Explosion,
		position = origin,
		owner    = desc.owner_entity,
		speed    = desc.impulse,
		radius   = desc.radius,
		seed     = desc.seed,
		profile  = desc.fragment_profile,
	}
	_ = affected
	sink := Event_Sink{ring = true}
	ballistics_sink_emit(&sink, explosion_ev)

	if desc.fragment_profile != Core.ASSET_INVALID && desc.fragment_count > 0 {
		spread := desc.fragment_spread
		spread.count = desc.fragment_count
		if spread.pattern == .Single && desc.fragment_count > 1 {
			spread.pattern = .Sphere
		}
		base_dir := spread.axis
		if mth.vec3_len(base_dir) <= 1e-6 do base_dir = {0, 1, 0}
		seed := desc.seed
		if seed == 0 do seed = 0x9E3779B97F4A7C15 ~ (BALLISTICS.tick * 0xBF58476D1CE4E5B9)
		spread.seed = seed
		spawn_desc := Core.Ballistics_Spawn_Desc {
			profile           = desc.fragment_profile,
			origin            = origin,
			direction         = base_dir,
			owner_entity      = desc.owner_entity,
			group             = Core.BALLISTICS_GROUP_HANDLE_INVALID,
			spread            = spread,
			seed              = seed,
		}
		group, spawned, spawn_res := ballistics_spawn_locked(spawn_desc)
		if spawn_res.error != .None do return spawn_res
		// Emit one Fragment_Spawned event per spawned fragment with deterministic
		// directions so editor visualization and replication have identities.
		dirs: [Core.BALLISTICS_MAX_SPREAD_COUNT]mth.Vec3
		dir_count := int(ballistics_spread_generate(
			spread, base_dir, &dirs[0], Core.BALLISTICS_MAX_SPREAD_COUNT,
		))
		fragment_profile_slot, have_profile := ballistics_profile_ensure_locked(desc.fragment_profile)
		frag_speed: f32 = 0
		if have_profile do frag_speed = fragment_profile_slot.profile.muzzle_velocity
		for i in 0 ..< int(spawned) {
			dir := mth.Vec3{0, 1, 0}
			if i < dir_count do dir = dirs[i]
			ev := Core.Ballistics_Event {
				kind      = .Fragment_Spawned,
				group     = group,
				position  = origin,
				direction = dir,
				owner     = desc.owner_entity,
				speed     = frag_speed,
				profile   = desc.fragment_profile,
				seed      = seed ~ (u64(i + 1) * 0x9E3779B97F4A7C15),
			}
			ballistics_sink_emit(&sink, ev)
		}
	}
	return {}
}
