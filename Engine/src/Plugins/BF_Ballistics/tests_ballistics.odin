// Engine/src/Plugins/BF_Ballistics/tests_ballistics.odin
//
// Headless plugin coverage using a small in-process fake physics service, so
// the plugin test binary never links vendor:box3d.

package BF_Ballistics

import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"

@(private)
BALLISTICS_TEST_LOCK: sync.Mutex

@(private)
Fake_Body :: struct {
	active:      bool,
	handle:      Core.Physics_Body_Handle,
	aabb:        mth.AABB,
	position:    mth.Vec3,
	rotation:    quaternion128,
	velocity:    mth.Vec3,
	mass:        f32,
	material_id: u32,
}

@(private)
Fake_Physics :: struct {
	bodies:       [32]Fake_Body,
	count:        int,
	gravity:      mth.Vec3,
	impulse_calls: int,
}

@(private)
FAKE: Fake_Physics

@(private)
Test_Env :: struct {
	registry:        Core.Service_Registry,
	physics_service: Core.Physics_Service_ABI,
	ballistics:      Ballistics_Service,
	asset_db:        Core.Asset_DB,
	dir:             string,
	paths:           [16]string,
	path_count:      int,
}

@(private)
test_near :: proc(a, b, eps: f32) -> bool {
	return abs(a - b) <= eps
}

@(private)
fake_add_box :: proc(center, half_extents: mth.Vec3, material_id: u32, mass: f32) -> Core.Physics_Body_Handle {
	if FAKE.count >= len(FAKE.bodies) do return Core.PHYSICS_BODY_HANDLE_INVALID
	idx := FAKE.count
	FAKE.count += 1
	FAKE.bodies[idx] = Fake_Body {
		active      = true,
		handle      = Core.Physics_Body_Handle(idx + 1),
		aabb = mth.AABB {
			min = {center.x - half_extents.x, center.y - half_extents.y, center.z - half_extents.z},
			max = {center.x + half_extents.x, center.y + half_extents.y, center.z + half_extents.z},
		},
		position    = center,
		rotation    = quaternion(w = 1, x = 0, y = 0, z = 0),
		mass        = mass,
		material_id = material_id,
	}
	return FAKE.bodies[idx].handle
}

@(private)
fake_body_by_handle :: proc(handle: Core.Physics_Body_Handle) -> ^Fake_Body {
	if handle == Core.PHYSICS_BODY_HANDLE_INVALID do return nil
	idx := int(u64(handle)) - 1
	if idx < 0 || idx >= FAKE.count do return nil
	body := &FAKE.bodies[idx]
	if !body.active do return nil
	return body
}

@(private)
fake_ray_aabb :: proc(
	aabb: mth.AABB, origin, translation: mth.Vec3,
) -> (hit: bool, fraction: f32, normal: mth.Vec3) {
	tmin := f32(-1e30)
	tmax := f32(1e30)
	hit_axis := -1
	hit_sign := f32(1)
	for axis in 0 ..< 3 {
		o := origin[axis]
		d := translation[axis]
		lo := aabb.min[axis]
		hi := aabb.max[axis]
		if abs(d) <= 1e-6 {
			if o < lo || o > hi do return false, 0, {}
			continue
		}
		t1 := (lo - o) / d
		t2 := (hi - o) / d
		if t1 > t2 {
			t1, t2 = t2, t1
			if t1 > tmin {
				tmin = t1
				hit_axis = axis
				hit_sign = 1
			}
		} else {
			if t1 > tmin {
				tmin = t1
				hit_axis = axis
				hit_sign = -1
			}
		}
		if t2 < tmax do tmax = t2
		if tmax < tmin do return false, 0, {}
	}
	if tmax < 0 || tmin > 1 do return false, 0, {}
	f := max(tmin, f32(0))
	normal = {}
	if hit_axis >= 0 {
		// Box3D-style outward normal points against the ray direction.
		dir_sign := translation[hit_axis] >= 0 ? f32(1) : f32(-1)
		normal[hit_axis] = -dir_sign * hit_sign
	}
	return true, f, normal
}

@(private)
fake_raycast_all :: proc(
	origin, translation: mth.Vec3,
	filter: Core.Physics_Query_Filter,
	out: [^]Core.Physics_Ray_Hit,
	capacity: u32,
) -> u32 {
	if out == nil || capacity == 0 do return 0
	count := u32(0)
	for i in 0 ..< FAKE.count {
		body := &FAKE.bodies[i]
		if !body.active do continue
		if body.handle == filter.ignore_body do continue
		hit, fraction, normal := fake_ray_aabb(body.aabb, origin, translation)
		if !hit do continue
		if count >= capacity do break
		point := mth.Vec3 {
			origin.x + translation.x * fraction,
			origin.y + translation.y * fraction,
			origin.z + translation.z * fraction,
		}
		out[count] = Core.Physics_Ray_Hit {
			hit      = true,
			point    = point,
			position = point,
			normal   = normal,
			fraction = fraction,
			body     = body.handle,
			shape    = Core.Physics_Shape_Handle(u64(body.handle) * 10),
			user     = rawptr(uintptr(body.material_id)),
		}
		count += 1
	}
	return count
}

@(private)
fake_spherecast :: proc(
	origin, translation: mth.Vec3,
	radius: f32,
	filter: Core.Physics_Query_Filter,
) -> Core.Physics_Ray_Hit {
	best: Core.Physics_Ray_Hit
	found := false
	for i in 0 ..< FAKE.count {
		body := &FAKE.bodies[i]
		if !body.active do continue
		if body.handle == filter.ignore_body do continue
		expanded := mth.AABB {
			min = {
				body.aabb.min.x - radius,
				body.aabb.min.y - radius,
				body.aabb.min.z - radius,
			},
			max = {
				body.aabb.max.x + radius,
				body.aabb.max.y + radius,
				body.aabb.max.z + radius,
			},
		}
		hit, fraction, normal := fake_ray_aabb(expanded, origin, translation)
		if !hit do continue
		if found && fraction >= best.fraction do continue
		point := mth.Vec3 {
			origin.x + translation.x * fraction,
			origin.y + translation.y * fraction,
			origin.z + translation.z * fraction,
		}
		best = Core.Physics_Ray_Hit {
			hit      = true,
			point    = point,
			position = point,
			normal   = normal,
			fraction = fraction,
			body     = body.handle,
			shape    = Core.Physics_Shape_Handle(u64(body.handle) * 10),
			user     = rawptr(uintptr(body.material_id)),
		}
		found = true
	}
	return best
}

@(private)
fake_overlap_aabb :: proc(
	aabb: mth.AABB,
	filter: Core.Physics_Query_Filter,
	out: [^]Core.Physics_Body_Handle,
	capacity: u32,
) -> u32 {
	if out == nil || capacity == 0 do return 0
	count := u32(0)
	for i in 0 ..< FAKE.count {
		body := &FAKE.bodies[i]
		if !body.active do continue
		if body.handle == filter.ignore_body do continue
		overlap := body.aabb.min.x <= aabb.max.x && body.aabb.max.x >= aabb.min.x &&
			body.aabb.min.y <= aabb.max.y && body.aabb.max.y >= aabb.min.y &&
			body.aabb.min.z <= aabb.max.z && body.aabb.max.z >= aabb.min.z
		if !overlap do continue
		if count >= capacity do break
		out[count] = body.handle
		count += 1
	}
	return count
}

@(private)
fake_world_gravity :: proc() -> mth.Vec3 {
	return FAKE.gravity
}

@(private)
fake_body_aabb :: proc(handle: Core.Physics_Body_Handle) -> (aabb: mth.AABB, ok: bool) {
	body := fake_body_by_handle(handle)
	if body == nil do return {}, false
	return body.aabb, true
}

@(private)
fake_body_get_transform :: proc(
	handle: Core.Physics_Body_Handle,
) -> (position: mth.Vec3, rotation: quaternion128, ok: bool) {
	body := fake_body_by_handle(handle)
	if body == nil do return {}, {}, false
	return body.position, body.rotation, true
}

@(private)
fake_body_apply_impulse :: proc(
	handle: Core.Physics_Body_Handle,
	impulse: mth.Vec3,
	point: mth.Vec3,
	wake: bool,
) -> Core.Physics_Service_Result {
	_ = point
	_ = wake
	body := fake_body_by_handle(handle)
	if body == nil do return Core.Physics_Service_Result{error = .Invalid_Argument}
	inv_mass := 1.0 / max(body.mass, f32(1e-4))
	body.velocity.x += impulse.x * inv_mass
	body.velocity.y += impulse.y * inv_mass
	body.velocity.z += impulse.z * inv_mass
	FAKE.impulse_calls += 1
	return {}
}

@(private)
fake_physics_build :: proc() -> Core.Physics_Service_ABI {
	return Core.Physics_Service_ABI {
		world_gravity      = fake_world_gravity,
		raycast_all        = fake_raycast_all,
		spherecast         = fake_spherecast,
		overlap_aabb       = fake_overlap_aabb,
		body_aabb          = fake_body_aabb,
		body_get_transform = fake_body_get_transform,
		body_apply_impulse = fake_body_apply_impulse,
	}
}

@(private)
test_env_init :: proc(t: ^testing.T) -> (env: ^Test_Env, ok: bool) {
	env = new(Test_Env, context.allocator)
	FAKE = {}
	FAKE.gravity = {0, -9.81, 0}
	env.physics_service = fake_physics_build()
	if !Core.service_registry_init(&env.registry, context.allocator) {
		testing.fail_now(t, "registry init")
	}
	if _, reg_ok := Core.service_register(
		&env.registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.PHYSICS_SERVICE_NAME,
			instance = rawptr(&env.physics_service),
		},
	); !reg_ok {
		testing.fail_now(t, "physics service register")
	}
	Core.engine_sdk_bind_registry(&env.registry)
	if !Core.asset_db_init(&env.asset_db, context.allocator) {
		testing.fail_now(t, "asset db init")
	}
	if !ballistics_init() {
		testing.fail_now(t, "ballistics init")
	}
	ballistics_set_asset_db(&env.asset_db)
	env.ballistics = ballistics_service_build()
	if _, reg_ok := Core.service_register(
		&env.registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.BALLISTICS_SERVICE_NAME,
			instance = rawptr(&env.ballistics),
		},
	); !reg_ok {
		testing.fail_now(t, "ballistics service register")
	}
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil {
		testing.fail_now(t, "temp dir")
	}
	env.dir = dir
	return env, true
}

@(private)
test_env_destroy :: proc(env: ^Test_Env) {
	if env == nil do return
	Core.engine_ballistics_reset()
	ballistics_set_asset_db(nil)
	ballistics_shutdown()
	Core.engine_sdk_bind_registry(nil)
	Core.service_registry_destroy(&env.registry)
	Core.asset_db_destroy(&env.asset_db)
	for i in 0 ..< env.path_count {
		if len(env.paths[i]) > 0 {
			_ = os.remove(env.paths[i])
			delete(env.paths[i], context.allocator)
		}
	}
	if len(env.dir) > 0 do delete(env.dir, context.allocator)
	free(env, context.allocator)
}

@(private)
test_temp_path :: proc(env: ^Test_Env, name: string) -> (string, bool) {
	path, err := filepath.join({env.dir, name}, context.allocator)
	if err != nil do return "", false
	if env.path_count < len(env.paths) {
		env.paths[env.path_count] = path
		env.path_count += 1
	}
	return path, true
}

@(private)
test_write_profile :: proc(
	env: ^Test_Env,
	name: string,
	data: ^formats.Bballistic_Data,
) -> (Core.Asset_ID, bool) {
	path, ok := test_temp_path(env, name)
	if !ok do return Core.ASSET_INVALID, false
	if !formats.bballistic_write_file(path, data) do return Core.ASSET_INVALID, false
	id := Core.asset_intern(&env.asset_db, .Ballistic_Profile, name)
	if id == Core.ASSET_INVALID do return Core.ASSET_INVALID, false
	// Asset records only accept relative sources; tests use an absolute temp path.
	if record := Core.asset_get(&env.asset_db, id); record != nil {
		delete(record.source, env.asset_db.allocator)
		record.source = strings.clone(path, env.asset_db.allocator)
	}
	return id, true
}

@(private)
test_write_material :: proc(
	env: ^Test_Env,
	name: string,
	data: ^formats.Barmor_Data,
) -> (Core.Asset_ID, bool) {
	path, ok := test_temp_path(env, name)
	if !ok do return Core.ASSET_INVALID, false
	if !formats.barmor_write_file(path, data) do return Core.ASSET_INVALID, false
	id := Core.asset_intern(&env.asset_db, .Armor_Material, name)
	if id == Core.ASSET_INVALID do return Core.ASSET_INVALID, false
	if record := Core.asset_get(&env.asset_db, id); record != nil {
		delete(record.source, env.asset_db.allocator)
		record.source = strings.clone(path, env.asset_db.allocator)
	}
	return id, true
}

@(private)
test_profile_off :: proc(performance: u8, feature_mask: u16, limits: formats.BBAL_Limits) -> formats.Bballistic_Data {
	data := formats.bballistic_data_default(performance)
	data.feature_override = true
	data.features = feature_mask
	data.limits = limits
	return data
}

// --- Tests -----------------------------------------------------------------

@(test)
test_ballistics_spread_patterns_and_seeds :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	dirs: [Core.BALLISTICS_MAX_SPREAD_COUNT]mth.Vec3
	forward := mth.Vec3{0, 0, 1}

	// Cone: count, bounds and deterministic seeds.
	cone := Core.Ballistics_Spread_Desc {
		pattern         = .Cone,
		distribution    = .Stratified,
		count           = 8,
		inner_angle_deg = 5,
		outer_angle_deg = 25,
		seed            = 1234,
	}
	n := Core.engine_ballistics_spread_preview(cone, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(8))
	for i in 0 ..< int(n) {
		d := dirs[i]
		testing.expect(t, test_near(mth.vec3_len(d), 1, 1e-4), "cone dir normalized")
		angle := math.acos(clamp(d.z, f32(-1), f32(1))) * (180.0 / math.PI)
		testing.expectf(t, angle >= 4.9 && angle <= 25.1, "cone angle %f", angle)
	}
	again: [Core.BALLISTICS_MAX_SPREAD_COUNT]mth.Vec3
	n2 := Core.engine_ballistics_spread_preview(cone, forward, &again[0], len(again))
	testing.expect_value(t, n2, n)
	for i in 0 ..< int(n) {
		testing.expectf(t, mth.vec3_len(mth.vec3_sub(dirs[i], again[i])) < 1e-5, "seed deterministic %d", i)
	}
	cone_diff := cone
	cone_diff.seed = 999
	_ = Core.engine_ballistics_spread_preview(cone_diff, forward, &again[0], len(again))
	different := false
	for i in 0 ..< int(n) {
		if mth.vec3_len(mth.vec3_sub(dirs[i], again[i])) > 1e-4 {
			different = true
			break
		}
	}
	testing.expect(t, different, "different seed changes directions")

	// Circular: evenly spaced ring at the angle.
	circular := Core.Ballistics_Spread_Desc {
		pattern         = .Circular,
		count           = 6,
		outer_angle_deg = 20,
		roll_deg        = 15,
		seed            = 42,
	}
	n = Core.engine_ballistics_spread_preview(circular, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(6))
	for i in 0 ..< int(n) {
		angle := math.acos(clamp(dirs[i].z, f32(-1), f32(1))) * (180.0 / math.PI)
		testing.expectf(t, test_near(angle, 20, 0.05), "circular angle %f", angle)
	}

	// Hemisphere: frontal 180-degree arc only.
	hemi := Core.Ballistics_Spread_Desc {
		pattern      = .Hemisphere,
		distribution = .Stratified,
		count        = 16,
		seed         = 77,
	}
	n = Core.engine_ballistics_spread_preview(hemi, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(16))
	for i in 0 ..< int(n) {
		testing.expectf(t, dirs[i].z >= -1e-4, "hemisphere forward z=%f", dirs[i].z)
	}

	// Sphere: omni-directional.
	sphere := Core.Ballistics_Spread_Desc {
		pattern      = .Sphere,
		distribution = .Random,
		count        = 24,
		seed         = 0xBEEF,
	}
	n = Core.engine_ballistics_spread_preview(sphere, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(24))
	min_z := f32(1)
	max_z := f32(-1)
	for i in 0 ..< int(n) {
		min_z = min(min_z, dirs[i].z)
		max_z = max(max_z, dirs[i].z)
	}
	testing.expectf(t, min_z < -0.5 && max_z > 0.5, "sphere covers both sides (%f..%f)", min_z, max_z)

	// Grid and Star counts.
	grid := Core.Ballistics_Spread_Desc {
		pattern         = .Grid,
		count           = 9,
		inner_angle_deg = 2,
		outer_angle_deg = 18,
		seed            = 5,
	}
	n = Core.engine_ballistics_spread_preview(grid, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(9))
	star := Core.Ballistics_Spread_Desc {
		pattern         = .Star,
		count           = 8,
		inner_angle_deg = 6,
		outer_angle_deg = 18,
		seed            = 5,
	}
	n = Core.engine_ballistics_spread_preview(star, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(8))

	// Custom directions and Single clamp.
	custom_dirs := [2]mth.Vec3{{1, 0, 0}, {0, 1, 0}}
	custom := Core.Ballistics_Spread_Desc {
		pattern           = .Custom,
		count             = 2,
		custom_directions = &custom_dirs[0],
		custom_count      = 2,
	}
	n = Core.engine_ballistics_spread_preview(custom, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(2))
	testing.expect(t, test_near(dirs[0].x, 1, 1e-4) && test_near(dirs[1].y, 1, 1e-4))
	single := Core.Ballistics_Spread_Desc{pattern = .Single, count = 8, seed = 1}
	n = Core.engine_ballistics_spread_preview(single, forward, &dirs[0], len(dirs))
	testing.expect_value(t, n, u32(1))
}

@(test)
test_ballistics_spawn_groups_budget_and_feature_flags :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	limits := formats.BBAL_Limits {
		max_ricochets = 0, max_penetrations = 0, max_substeps = 1,
		max_impacts = 1, max_distance = 500, max_time = 10,
	}
	cheap_data := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_CHEAP)
	cheap_data.feature_override = true
	cheap_data.features = formats.BBAL_FEATURE_PENETRATION // no gravity, no drag
	cheap_data.limits = limits
	cheap_data.muzzle_velocity = 100
	cheap_id, cheap_ok := test_write_profile(env, "cheap.bballistic", &cheap_data)
	testing.expect(t, cheap_ok, "write cheap profile")

	std_data := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_STANDARD)
	std_data.feature_override = true
	std_data.features = formats.BBAL_FEATURE_GRAVITY
	std_data.gravity_scale = 1
	std_data.limits = limits
	std_data.muzzle_velocity = 100
	std_id, std_ok := test_write_profile(env, "std.bballistic", &std_data)
	testing.expect(t, std_ok, "write standard profile")

	// Shotgun cone spawns count projectiles under one group.
	shotgun := Core.Ballistics_Spawn_Desc {
		profile   = cheap_id,
		origin    = {0, 0, 0},
		direction = {0, 0, 1},
		speed     = 50,
		spread = Core.Ballistics_Spread_Desc {
			pattern         = .Cone,
			distribution    = .Stratified,
			count           = 8,
			inner_angle_deg = 1,
			outer_angle_deg = 12,
			seed            = 55,
		},
		seed = 55,
	}
	group, spawned, res := Core.engine_ballistics_spawn(shotgun)
	testing.expect(t, res.error == .None)
	testing.expect(t, group != Core.BALLISTICS_GROUP_HANDLE_INVALID)
	testing.expect_value(t, spawned, u32(8))
	stats: Core.Ballistics_Budget_Stats
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(8))
	testing.expect_value(t, stats.active_groups, u32(1))
	Core.engine_ballistics_cancel_group(group)
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(0))
	testing.expect_value(t, stats.active_groups, u32(0))

	// Per-group/per-call cap: at most BALLISTICS_MAX_SPREAD_COUNT directions.
	big := shotgun
	big.spread.count = 200
	big_group, big_spawned, big_res := Core.engine_ballistics_spawn(big)
	testing.expect(t, big_res.error == .None)
	testing.expect_value(t, big_spawned, u32(Core.BALLISTICS_MAX_SPREAD_COUNT))
	Core.engine_ballistics_cancel_group(big_group)

	// Global active budget clamps spawns.
	Core.engine_ballistics_set_budget(256, 4)
	group, spawned, res = Core.engine_ballistics_spawn(shotgun)
	testing.expect(t, res.error == .None)
	testing.expect_value(t, spawned, u32(4))
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(4))
	_, spawned2, _ := Core.engine_ballistics_spawn(shotgun)
	testing.expect_value(t, spawned2, u32(0))
	Core.engine_ballistics_cancel_group(group)
	Core.engine_ballistics_set_budget(256, 1024)

	// Trace budget resets on step.
	Core.engine_ballistics_set_budget(2, 1024)
	trace_desc := Core.Ballistics_Spawn_Desc {
		profile = cheap_id, origin = {0, 0, 0}, direction = {0, 0, 1}, speed = 100, seed = 1,
	}
	events: [8]Core.Ballistics_Event
	Core.engine_ballistics_trace(trace_desc, &events[0], 8)
	Core.engine_ballistics_trace(trace_desc, &events[0], 8)
	Core.engine_ballistics_trace(trace_desc, &events[0], 8) // over budget
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.traces_this_tick, u32(2))
	Core.engine_ballistics_step(0)
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.traces_this_tick, u32(0))
	Core.engine_ballistics_set_budget(0, 0)

	// Per-projectile feature flags: same shot, gravity on vs off.
	Core.engine_ballistics_reset()
	spawn_desc := Core.Ballistics_Spawn_Desc {
		profile = cheap_id, origin = {0, 0, 0}, direction = {0, 0, 1}, speed = 0, seed = 9,
		spread = Core.Ballistics_Spread_Desc{pattern = .Single, seed = 9},
	}
	g1, c1, r1 := Core.engine_ballistics_spawn(spawn_desc)
	testing.expect(t, r1.error == .None && c1 == 1)
	spawn_std := spawn_desc
	spawn_std.profile = std_id
	g2, c2, r2 := Core.engine_ballistics_spawn(spawn_std)
	testing.expect(t, r2.error == .None && c2 == 1)
	for _ in 0 ..< 60 do Core.engine_ballistics_step(1.0 / 60.0)
	// Cheap: no gravity -> y stays 0. Standard: gravity -> y drops.
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(2))
	cheap_slot: ^Projectile_Slot
	std_slot: ^Projectile_Slot
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY {
		s := &BALLISTICS.projectile_slots[i]
		if !s.active do continue
		if s.group == g1 do cheap_slot = s
		if s.group == g2 do std_slot = s
	}
	if cheap_slot == nil || std_slot == nil {
		testing.expect(t, false, "spawned projectile slots missing")
	} else {
		testing.expectf(t, abs(cheap_slot.position.y) < 1e-3, "cheap y=%f", cheap_slot.position.y)
		testing.expectf(t, std_slot.position.y < -1.0, "standard y=%f", std_slot.position.y)
	}
	Core.engine_ballistics_cancel_group(g1)
	Core.engine_ballistics_cancel_group(g2)
}

@(test)
test_ballistics_armor_penetration_and_ricochet :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	// Thin armor plate (100 mm nominal, 0.2 RHA/mm => 20 mm effective).
	material := formats.barmor_data_default(7)
	material.name = "thin"
	material.rha_per_mm = 0.2
	material.hardness = 1
	material.softness = 0
	material.ricochet.critical_angle_deg = 65
	material.ricochet.energy_retention = 0.5
	material.ricochet.scatter_deg = 0
	material.penetration.overmatch = 0
	material.penetration.normalization = 1
	material.penetration.nominal_thickness_mm = 100
	mat_id, mat_ok := test_write_material(env, "thin.barmor", &material)
	testing.expect(t, mat_ok, "write thin armor")
	loaded_id, load_res := Core.engine_ballistics_material_load(mat_id)
	testing.expect(t, load_res.error == .None)
	testing.expect_value(t, loaded_id, u32(7))
	mat_out: Core.Ballistics_Material
	testing.expect(t, Core.engine_ballistics_material_get(7, &mat_out))
	testing.expect(t, test_near(mat_out.rha_per_mm, 0.2, 1e-5))

	limits := formats.BBAL_Limits {
		max_ricochets = 0, max_penetrations = 1, max_substeps = 1,
		max_impacts = 4, max_distance = 100, max_time = 10,
	}
	pen_data := test_profile_off(formats.BBAL_PERFORMANCE_CUSTOM,
		formats.BBAL_FEATURE_PENETRATION | formats.BBAL_FEATURE_MATERIAL_PENETRATION,
		limits)
	pen_data.caliber_mm = 20
	pen_data.muzzle_velocity = 1000
	pen_data.speed_loss_per_mm_rha = 10
	pen_data.feature_override = true
	pen_id, pen_ok := test_write_profile(env, "pen.bballistic", &pen_data)
	testing.expect(t, pen_ok, "write pen profile")

	// 100 mm plate along x: AABB 5..5.1.
	plate := fake_add_box({5.05, 0, 0}, {0.05, 2, 2}, 7, 10)
	events: [16]Core.Ballistics_Event
	desc := Core.Ballistics_Spawn_Desc {
		profile = pen_id, origin = {0, 0, 0}, direction = {1, 0, 0}, speed = 1000, seed = 11,
	}
	ev_count := Core.engine_ballistics_trace(desc, &events[0], 16)
	kinds: [16]Core.Ballistics_Event_Kind
	for i in 0 ..< int(ev_count) do kinds[i] = events[i].kind
	testing.expect(t, ev_count >= 2, "trace emits events")
	testing.expect_value(t, kinds[0], Core.Ballistics_Event_Kind.Hit)
	penetrated := false
	pen_speed := f32(0)
	pen_eff := f32(0)
	for i in 0 ..< int(ev_count) {
		if events[i].kind == .Penetrated {
			penetrated = true
			pen_speed = events[i].speed
			pen_eff = events[i].effective_rha_mm
			testing.expect_value(t, events[i].penetration_count, u8(1))
			testing.expect_value(t, events[i].material, u32(7))
		}
	}
	testing.expect(t, penetrated, "thin plate penetrated")
	testing.expectf(t, pen_eff > 10 && pen_eff < 40, "effective RHA %f", pen_eff)
	// Speed loss = effective_mm * speed_loss_per_mm_rha.
	testing.expectf(t, test_near(1000 - pen_speed, pen_eff * 10, 1), "speed loss %f vs %f", 1000 - pen_speed, pen_eff * 10)

	// Thick armor (2.0 RHA/mm) must stop the same round.
	material_thick := material
	material_thick.name = "thick"
	material_thick.material_id = 8
	material_thick.rha_per_mm = 2.0
	thick_asset, thick_ok := test_write_material(env, "thick.barmor", &material_thick)
	testing.expect(t, thick_ok)
	_, thick_res := Core.engine_ballistics_material_load(thick_asset)
	testing.expect(t, thick_res.error == .None)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	_ = fake_add_box({5.05, 0, 0}, {0.05, 2, 2}, 8, 10)
	ev_count = Core.engine_ballistics_trace(desc, &events[0], 16)
	stopped := false
	pen2 := false
	for i in 0 ..< int(ev_count) {
		if events[i].kind == .Stopped do stopped = true
		if events[i].kind == .Penetrated do pen2 = true
	}
	testing.expect(t, stopped && !pen2, "thick plate stops round")

	// Material penetration disabled: default material (rha 1.0) vs 100mm = 100 > 50 stop.
	no_mat_data := pen_data
	no_mat_data.feature_override = true
	no_mat_data.features = formats.BBAL_FEATURE_PENETRATION
	no_mat_id, nm_ok := test_write_profile(env, "nomat.bballistic", &no_mat_data)
	testing.expect(t, nm_ok)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	_ = fake_add_box({5.05, 0, 0}, {0.05, 2, 2}, 7, 10)
	no_mat_desc := desc
	no_mat_desc.profile = no_mat_id
	ev_count = Core.engine_ballistics_trace(no_mat_desc, &events[0], 16)
	nom_pen := false
	for i in 0 ..< int(ev_count) {
		if events[i].kind == .Penetrated do nom_pen = true
	}
	testing.expect(t, !nom_pen, "Material_Penetration off ignores armor record")

	// Ricochet at grazing incidence: shoot down at the top face.
	ric_data := test_profile_off(formats.BBAL_PERFORMANCE_CUSTOM,
		formats.BBAL_FEATURE_RICOCHET | formats.BBAL_FEATURE_MATERIAL_PENETRATION,
		limits)
	ric_data.caliber_mm = 7.62
	ric_data.ricochet_energy_retention = 0.5
	ric_data.ricochet_scatter_deg = 0
	_ = ric_data
	ric_limits := formats.BBAL_Limits {
		max_ricochets = 1, max_penetrations = 0, max_substeps = 1,
		max_impacts = 4, max_distance = 100, max_time = 10,
	}
	ric_data.limits = ric_limits
	ric_id, ric_ok := test_write_profile(env, "ric.bballistic", &ric_data)
	testing.expect(t, ric_ok)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	_ = fake_add_box({20, 0, 0}, {5, 0.5, 5}, 7, 10)
	// Origin (0, 1, 0) aimed at (20, 0.5, 0): shallow descent.
	ric_desc := Core.Ballistics_Spawn_Desc {
		profile = ric_id,
		origin = {0, 1, 0},
		direction = {20, -0.5, 0},
		speed = 800,
		seed = 3,
	}
	ev_count = Core.engine_ballistics_trace(ric_desc, &events[0], 16)
	ricochet := false
	ric_dir := mth.Vec3{}
	for i in 0 ..< int(ev_count) {
		if events[i].kind == .Ricochet {
			ricochet = true
			ric_dir = events[i].direction
		}
	}
	testing.expect(t, ricochet, "grazing hit ricochets")
	testing.expect(t, ric_dir.y > 0, "ricochet reflects upward")

	// Removing Ricochet feature stops the shot at the same angle.
	stop_data := ric_data
	stop_data.features = formats.BBAL_FEATURE_MATERIAL_PENETRATION
	stop_id, stop_ok := test_write_profile(env, "stop.bballistic", &stop_data)
	testing.expect(t, stop_ok)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	_ = fake_add_box({20, 0, 0}, {5, 0.5, 5}, 7, 10)
	ric_desc.profile = stop_id
	ev_count = Core.engine_ballistics_trace(ric_desc, &events[0], 16)
	stopped2 := false
	for i in 0 ..< int(ev_count) {
		if events[i].kind == .Stopped do stopped2 = true
	}
	testing.expect(t, stopped2, "no ricochet when feature off")
	_ = plate
}

@(test)
test_ballistics_explosion_los_and_fragments :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	frag_data := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_CHEAP)
	frag_data.feature_override = true
	frag_data.features = formats.BBAL_FEATURE_PENETRATION
	frag_data.limits = formats.BBAL_Limits {
		max_ricochets = 0, max_penetrations = 0, max_substeps = 1,
		max_impacts = 1, max_distance = 50, max_time = 2,
	}
	frag_data.muzzle_velocity = 30
	frag_id, frag_ok := test_write_profile(env, "frag.bballistic", &frag_data)
	testing.expect(t, frag_ok)

	// Blocker between origin and target.
	_ = fake_add_box({2.5, 0, 0}, {0.25, 1, 1}, 1, 10)
	target := fake_add_box({5, 0, 0}, {0.5, 0.5, 0.5}, 2, 1)
	blocker := fake_body_by_handle(Core.Physics_Body_Handle(1))

	desc := Core.Ballistics_Explosion_Desc {
		origin        = {0, 0, 0},
		radius        = 10,
		impulse       = 100,
		line_of_sight = true,
		owner_entity  = 0,
		seed          = 5,
	}
	res := Core.engine_ballistics_explode(desc)
	testing.expect(t, res.error == .None)
	target_body := fake_body_by_handle(target)
	testing.expect(t, target_body != nil)
	if target_body != nil {
		testing.expectf(t, mth.vec3_len(target_body.velocity) < 1e-4, "blocked target vel %v", target_body.velocity)
	}
	testing.expect(t, blocker != nil)
	if blocker != nil {
		testing.expect(t, mth.vec3_len(blocker.velocity) > 0, "blocker receives impulse")
	}

	// Line of sight off: target receives impulse too.
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	_ = fake_add_box({2.5, 0, 0}, {0.25, 1, 1}, 1, 10)
	target = fake_add_box({5, 0, 0}, {0.5, 0.5, 0.5}, 2, 1)
	desc.line_of_sight = false
	Core.engine_ballistics_reset()
	res = Core.engine_ballistics_explode(desc)
	testing.expect(t, res.error == .None)
	target_body = fake_body_by_handle(target)
	if target_body != nil {
		testing.expect(t, mth.vec3_len(target_body.velocity) > 0, "unblocked target receives impulse")
	}

	// Explosion events drain from the ring.
	ev_buf: [32]Core.Ballistics_Event
	n := Core.engine_ballistics_poll_events(&ev_buf[0], 32)
	explosion_ev := false
	for i in 0 ..< int(n) {
		if ev_buf[i].kind == .Explosion do explosion_ev = true
	}
	testing.expect(t, explosion_ev, "explosion event queued")

	// Damage curve falloff at edge zeroes impulse.
	curve_pts := [2]Core.Ballistics_Curve_Point{{0, 1}, {0.5, 0}}
	curve_id := Core.engine_ballistics_curve_register(curve_pts[:])
	testing.expect(t, curve_id != Core.BALLISTICS_CURVE_NONE)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	target = fake_add_box({5, 0, 0}, {0.5, 0.5, 0.5}, 2, 1)
	desc.line_of_sight = false
	desc.damage_curve = curve_id
	Core.engine_ballistics_reset()
	Core.engine_ballistics_explode(desc) // distance 5 / radius 10 = 0.5 -> curve 0
	target_body = fake_body_by_handle(target)
	if target_body != nil {
		testing.expect(t, mth.vec3_len(target_body.velocity) < 1e-5, "damage curve zero at half radius")
	}

	// Omni fragments spawn from the same API and emit Fragment_Spawned.
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	Core.engine_ballistics_reset()
	desc.damage_curve = Core.BALLISTICS_CURVE_NONE
	desc.fragment_profile = frag_id
	desc.fragment_count = 6
	desc.fragment_spread = Core.Ballistics_Spread_Desc{
		pattern      = .Sphere,
		distribution = .Random,
		seed         = 99,
	}
	desc.seed = 99
	res = Core.engine_ballistics_explode(desc)
	testing.expect(t, res.error == .None)
	stats: Core.Ballistics_Budget_Stats
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(6))
	n = Core.engine_ballistics_poll_events(&ev_buf[0], 32)
	frag_events := 0
	explosion_ev = false
	frag_group := Core.BALLISTICS_GROUP_HANDLE_INVALID
	for i in 0 ..< int(n) {
		if ev_buf[i].kind == .Fragment_Spawned {
			frag_events += 1
			frag_group = ev_buf[i].group
		}
		if ev_buf[i].kind == .Explosion do explosion_ev = true
	}
	testing.expect_value(t, frag_events, 6)
	testing.expect(t, explosion_ev)
	testing.expect(t, frag_group != Core.BALLISTICS_GROUP_HANDLE_INVALID)
	Core.engine_ballistics_cancel_group(frag_group)
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(0))
}

@(test)
test_ballistics_projectile_step_events_and_cancel :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	prof := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_STANDARD)
	prof.feature_override = true
	prof.features = formats.BBAL_FEATURE_GRAVITY
	prof.limits = formats.BBAL_Limits {
		max_ricochets = 0, max_penetrations = 0, max_substeps = 1,
		max_impacts = 2, max_distance = 100, max_time = 10,
	}
	prof.muzzle_velocity = 100
	id, ok2 := test_write_profile(env, "proj.bballistic", &prof)
	testing.expect(t, ok2)

	_ = fake_add_box({10, 0, 0}, {0.5, 5, 5}, 1, 10)
	spawn_desc := Core.Ballistics_Spawn_Desc {
		profile = id, origin = {0, 0, 0}, direction = {1, 0, 0}, speed = 100,
		seed = 17, spread = Core.Ballistics_Spread_Desc{pattern = .Single, seed = 17},
	}
	group, spawned, res := Core.engine_ballistics_spawn(spawn_desc)
	testing.expect(t, res.error == .None)
	testing.expect_value(t, spawned, u32(1))
	testing.expect(t, group != Core.BALLISTICS_GROUP_HANDLE_INVALID)

	for _ in 0 ..< 30 do Core.engine_ballistics_step(1.0 / 60.0)
	ev_buf: [32]Core.Ballistics_Event
	n := Core.engine_ballistics_poll_events(&ev_buf[0], 32)
	hit_found := false
	stop_found := false
	for i in 0 ..< int(n) {
		if ev_buf[i].kind == .Hit do hit_found = true
		if ev_buf[i].kind == .Stopped do stop_found = true
	}
	testing.expect(t, hit_found, "projectile hits wall")
	testing.expect(t, stop_found, "projectile stops on wall")
	stats: Core.Ballistics_Budget_Stats
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(0))
	Core.engine_ballistics_cancel_group(group)

	// Cancel projectile mid-flight.
	Core.engine_ballistics_reset()
	group, spawned, _ = Core.engine_ballistics_spawn(spawn_desc)
	testing.expect_value(t, spawned, u32(1))
	Core.engine_ballistics_step(1.0 / 60.0)
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(1))
	handle := Core.BALLISTICS_PROJECTILE_HANDLE_INVALID
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY {
		if BALLISTICS.projectile_slots[i].active {
			handle = BALLISTICS.projectile_slots[i].handle
			break
		}
	}
	testing.expect(t, handle != Core.BALLISTICS_PROJECTILE_HANDLE_INVALID)
	Core.engine_ballistics_cancel_projectile(handle)
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect_value(t, stats.active_projectiles, u32(0))
	Core.engine_ballistics_cancel_group(group)
}

@(test)
test_ballistics_profile_resolution_and_wind :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	data := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_STANDARD)
	data.name = "wind_test"
	data.feature_override = false // preset Standard features
	data.mass = 0.02
	data.cross_section = 0.001
	data.muzzle_velocity = 100
	data.wind_response = 1
	data.limits = formats.BBAL_Limits {
		max_ricochets = 1, max_penetrations = 1, max_substeps = 2,
		max_impacts = 4, max_distance = 500, max_time = 5,
	}
	id, wok := test_write_profile(env, "wind.bballistic", &data)
	testing.expect(t, wok, "write wind profile")

	prof_out: Core.Ballistics_Projectile_Profile
	testing.expect(t, Core.engine_ballistics_profile_get(id, &prof_out))
	testing.expect_value(t, Core.engine_ballistics_name_string(prof_out.name[:]), "wind_test")
	testing.expect(t, .Gravity in prof_out.features, "preset features resolve")
	testing.expect(t, .Drag in prof_out.features, "preset drag resolves")
	testing.expect_value(t, prof_out.caliber_mm, data.caliber_mm)
	testing.expect_value(t, prof_out.limits.max_substeps, u8(2))

	// Invalid asset fails cleanly.
	bad := Core.engine_ballistics_profile_load(Core.Asset_ID(9999))
	testing.expect(t, bad.error == .Invalid_Argument)

	// Wind affects a projectile only when wind feature is enabled and set.
	wind_data := data
	wind_data.feature_override = true
	wind_data.features = formats.BBAL_FEATURE_WIND
	wind_data.gravity_scale = 1
	wind_data.limits = formats.BBAL_Limits {
		max_ricochets = 0, max_penetrations = 0, max_substeps = 1,
		max_impacts = 1, max_distance = 500, max_time = 5,
	}
	wind_id, wind_ok := test_write_profile(env, "wind_only.bballistic", &wind_data)
	testing.expect(t, wind_ok)
	Core.engine_ballistics_set_wind(true, {10, 0, 0})
	desc := Core.Ballistics_Spawn_Desc {
		profile = wind_id, origin = {0, 0, 0}, direction = {0, 0, 1}, speed = 50,
		seed = 4, spread = Core.Ballistics_Spread_Desc{pattern = .Single, seed = 4},
	}
	group, spawned, _ := Core.engine_ballistics_spawn(desc)
	testing.expect_value(t, spawned, u32(1))
	for _ in 0 ..< 30 do Core.engine_ballistics_step(1.0 / 60.0)
	x_pos := f32(0)
	for i in 0 ..< BALLISTICS_MAX_ACTIVE_CAPACITY {
		if BALLISTICS.projectile_slots[i].active && BALLISTICS.projectile_slots[i].group == group {
			x_pos = BALLISTICS.projectile_slots[i].position.x
		}
	}
	testing.expectf(t, x_pos > 0.1, "wind pushes projectile x=%f", x_pos)
	Core.engine_ballistics_cancel_group(group)
}
