// Engine/src/Plugins/BF_Ballistics/tests_benchmarks.odin
//
// Stage 10 ballistics hardening: SIMD integration equivalence + throughput,
// budgeted multi-projectile benchmark, no steady-state allocation and soak.
package BF_Ballistics

import "core:log"
import "core:math"
import "core:mem"
import "core:sync"
import "core:testing"
import "core:time"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"

BALLISTICS_BENCH_STEP_BUDGET_MS :: f32(100.0)
BALLISTICS_BENCH_SIMD_BUDGET_MS :: f32(1000.0)

// Reference matrix runs are opt-in so the normal CI suite stays fast. Enable
// with -define:BF_PHYSICS_REFERENCE_BENCH=true.
BF_PHYSICS_REFERENCE_BENCH :: #config(BF_PHYSICS_REFERENCE_BENCH, false)

@(private)
ballistics_bench_simd_run :: proc(
	use_simd: bool,
	iterations: int,
) -> (ms: f32, vx: [64]f32, vy: [64]f32, vz: [64]f32) {
	for i in 0 ..< 64 {
		vx[i] = 80.0 + f32(i) * 5.0
		vy[i] = 5.0 - f32(i) * 0.2
		vz[i] = 10.0 - f32(i) * 0.5
	}
	dt := f32(1.0 / 60.0)
	gravity := mth.Vec3{0, -9.81, 0}
	wind := mth.Vec3{8, 0, -4}
	start := time.tick_now()
	for _ in 0 ..< iterations {
		ballistics_integrate_velocities(
			&vx[0], &vy[0], &vz[0], 64, dt, gravity, 1.0,
			true, true, true, true, wind, 1.0, 0.001, 0.02, 0.35, use_simd,
		)
	}
	ms = f32(time.duration_milliseconds(time.tick_since(start)))
	return
}

@(test)
test_ballistics_simd_integration_equivalence :: proc(t: ^testing.T) {
	scalar_ms, sx, sy, sz := ballistics_bench_simd_run(false, 1)
	simd_ms, vx, vy, vz := ballistics_bench_simd_run(true, 1)
	for i in 0 ..< 64 {
		testing.expectf(t, abs(sx[i] - vx[i]) < 1e-3, "integrate x mismatch at %d: %f vs %f", i, sx[i], vx[i])
		testing.expectf(t, abs(sy[i] - vy[i]) < 1e-3, "integrate y mismatch at %d", i)
		testing.expectf(t, abs(sz[i] - vz[i]) < 1e-3, "integrate z mismatch at %d", i)
	}
	_ = scalar_ms
	_ = simd_ms

	sim_scalar_ms, _, _, _ := ballistics_integrate_bench(false)
	sim_vector_ms, _, _, _ := ballistics_integrate_bench(true)
	log.infof("[BENCH] ballistics_simd scalar_ms=%.3f simd_ms=%.3f iterations=5000 x=64", sim_scalar_ms, sim_vector_ms)
	testing.expectf(
		t, sim_vector_ms <= sim_scalar_ms * 2.0 + 0.5,
		"SIMD integrate %.2f ms regressed against scalar %.2f ms", sim_vector_ms, sim_scalar_ms,
	)
	testing.expectf(t, sim_vector_ms <= BALLISTICS_BENCH_SIMD_BUDGET_MS, "SIMD integrate over budget")
}

@(private)
ballistics_integrate_bench :: proc(
	use_simd: bool,
) -> (ms: f32, vx: [64]f32, vy: [64]f32, vz: [64]f32) {
	return ballistics_bench_simd_run(use_simd, 5000)
}

@(private)
ballistics_bench_profile :: proc(
	env: ^Test_Env,
	features: u16,
) -> (Core.Asset_ID, bool) {
	prof := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_STANDARD)
	prof.feature_override = true
	prof.features = features
	prof.mass = 0.02
	prof.cross_section = 0.001
	prof.ballistic_coefficient = 0.35
	prof.muzzle_velocity = 120
	prof.gravity_scale = 1
	prof.limits = formats.BBAL_Limits {
		max_ricochets       = 0,
		max_penetrations    = 0,
		max_substeps        = 1,
		max_impacts         = 1,
		max_distance        = 400,
		max_time            = 4,
	}
	return test_write_profile(env, "bench.bballistic", &prof)
}

@(test)
test_ballistics_benchmark_multi_projectile_budget :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	prof_id, prof_ok := ballistics_bench_profile(
		env, formats.BBAL_FEATURE_GRAVITY | formats.BBAL_FEATURE_DRAG |
			formats.BBAL_FEATURE_BALLISTIC_COEFFICIENT | formats.BBAL_FEATURE_DETERMINISTIC_SPREAD,
	)
	testing.expect(t, prof_ok)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	Core.engine_ballistics_set_budget(0, 1024)

	groups: [16]Core.Ballistics_Group_Handle
	spawned_total := 0
	for i in 0 ..< 16 {
		desc := Core.Ballistics_Spawn_Desc {
			profile   = prof_id,
			origin    = {f32(i) * 2.0, 2.0, 0},
			direction = {0, 0, 1},
			speed     = 120,
			seed      = u64(i + 1) * 7919,
			spread    = Core.Ballistics_Spread_Desc {
				pattern      = .Cone,
				distribution = .Random,
				count        = 64,
				outer_angle_deg = 12,
				seed         = u64(i + 1) * 7919,
			},
		}
		group, spawned, res := Core.engine_ballistics_spawn(desc)
		testing.expect_value(t, res.error, Core.Physics_Service_Error.None)
		groups[i] = group
		spawned_total += int(spawned)
	}
	testing.expect(t, spawned_total >= 1000, "benchmark spawns a full active pool")

	dt := f32(1.0 / 60.0)
	start := time.tick_now()
	ticks := 20
	for _ in 0 ..< ticks do Core.engine_ballistics_step(dt)
	elapsed_ms := f32(time.duration_milliseconds(time.tick_since(start)))
	avg_ms := elapsed_ms / f32(ticks)
	stats: Core.Ballistics_Budget_Stats
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	log.infof("[BENCH] ballistics active=%d spawned=%d avg_step_ms=%.3f budget_ms=%.1f",
		stats.active_projectiles, spawned_total, avg_ms, BALLISTICS_BENCH_STEP_BUDGET_MS)
	testing.expectf(
		t, avg_ms <= BALLISTICS_BENCH_STEP_BUDGET_MS,
		"active=%d avg step %.2f ms exceeds %.1f ms budget",
		stats.active_projectiles, avg_ms, BALLISTICS_BENCH_STEP_BUDGET_MS,
	)
	for group in groups {
		if group != Core.BALLISTICS_GROUP_HANDLE_INVALID do Core.engine_ballistics_cancel_group(group)
	}
}

@(test)
test_ballistics_soak_no_steady_state_allocation :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	prof_id, prof_ok := ballistics_bench_profile(
		env, formats.BBAL_FEATURE_GRAVITY | formats.BBAL_FEATURE_DRAG |
			formats.BBAL_FEATURE_BALLISTIC_COEFFICIENT | formats.BBAL_FEATURE_DETERMINISTIC_SPREAD,
	)
	testing.expect(t, prof_ok)
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
	_ = Core.engine_ballistics_profile_load(prof_id)
	Core.engine_ballistics_set_budget(0, 1024)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	old_allocator := context.allocator
	context.allocator = mem.tracking_allocator(&track)

	dt := f32(1.0 / 60.0)
	active_mid := u32(0)
	for tick in 0 ..< 240 {
		if tick < 120 {
			desc := Core.Ballistics_Spawn_Desc {
				profile   = prof_id,
				origin    = {0, 2, 0},
				direction = {0, 0, 1},
				speed     = 120,
				seed      = u64(tick + 1) * 104729,
				spread    = Core.Ballistics_Spread_Desc {
					pattern      = .Cone,
					distribution = .Random,
					count        = 8,
					outer_angle_deg = 8,
					seed         = u64(tick + 1) * 104729,
				},
			}
			group, _, res := Core.engine_ballistics_spawn(desc)
			_ = group
			if res.error != .None do break
		}
		Core.engine_ballistics_step(dt)
		if tick == 119 {
			stats: Core.Ballistics_Budget_Stats
			_ = Core.engine_ballistics_budget_stats(&stats)
			active_mid = stats.active_projectiles
		}
		if tick % 8 == 7 {
			ev_buf: [64]Core.Ballistics_Event
			_ = Core.engine_ballistics_poll_events(&ev_buf[0], 64)
		}
	}
	total_allocs := track.total_allocation_count
	context.allocator = old_allocator

	testing.expect(t, active_mid > 0, "soak keeps projectiles alive")
	testing.expectf(t, total_allocs == 0, "ballistics steady state allocated %d times", total_allocs)
	stats: Core.Ballistics_Budget_Stats
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	testing.expect(t, stats.active_projectiles <= stats.max_active)
}

@(private)
ballistics_reference_scale_run :: proc(
	t: ^testing.T,
	prof_id: Core.Asset_ID,
	target: int,
) {
	Core.engine_ballistics_reset()
	Core.engine_ballistics_set_budget(0, u32(target))
	FAKE = Fake_Physics{gravity = {0, -9.81, 0}}

	groups: [128]Core.Ballistics_Group_Handle
	spawned_total := 0
	for spawned_total < target {
		count := min(Core.BALLISTICS_MAX_PROJECTILES_PER_GROUP, target - spawned_total)
		group_index := spawned_total / Core.BALLISTICS_MAX_PROJECTILES_PER_GROUP
		if group_index >= len(groups) do break
		seed := u64(group_index + 1) * 7919
		group, spawned, res := Core.engine_ballistics_spawn(Core.Ballistics_Spawn_Desc {
			profile   = prof_id,
			origin    = {f32(group_index) * 2.0, 2.0, 0},
			direction = {0, 0, 1},
			speed     = 120,
			seed      = seed,
			spread    = Core.Ballistics_Spread_Desc {
				pattern         = .Cone,
				distribution    = .Random,
				count           = u16(count),
				outer_angle_deg = 4,
				seed            = seed,
			},
		})
		if res.error != .None || spawned == 0 do break
		groups[group_index] = group
		spawned_total += int(spawned)
	}
	testing.expectf(t, spawned_total >= target, "spawned %d of %d reference projectiles", spawned_total, target)

	dt := f32(1.0 / 60.0)
	for _ in 0 ..< 2 do Core.engine_ballistics_step(dt)
	start := time.tick_now()
	ticks := 20
	for _ in 0 ..< ticks do Core.engine_ballistics_step(dt)
	avg_ms := f32(time.duration_milliseconds(time.tick_since(start))) / f32(ticks)

	stats: Core.Ballistics_Budget_Stats
	testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
	budget_ms := max(f32(20.0), f32(target) * 0.01)
	log.infof(
		"[BENCH] reference_ballistics requested=%d active=%d groups=%d avg_step_ms=%.3f budget_ms=%.1f",
		target, stats.active_projectiles, stats.active_groups, avg_ms, budget_ms,
	)
	testing.expectf(
		t, avg_ms <= budget_ms,
		"reference projectiles=%d avg step %.2f ms exceeds %.1f ms budget",
		target, avg_ms, budget_ms,
	)
	for i in 0 ..< (spawned_total + Core.BALLISTICS_MAX_PROJECTILES_PER_GROUP - 1) / Core.BALLISTICS_MAX_PROJECTILES_PER_GROUP {
		if groups[i] != Core.BALLISTICS_GROUP_HANDLE_INVALID do Core.engine_ballistics_cancel_group(groups[i])
	}
}

@(test)
test_ballistics_reference_scale_projectiles_100_1k_8k :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	if !BF_PHYSICS_REFERENCE_BENCH {
		log.info("[BENCH] reference ballistics skipped (run with -define:BF_PHYSICS_REFERENCE_BENCH=true)")
		return
	}
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	prof_id, prof_ok := ballistics_bench_profile(
		env, formats.BBAL_FEATURE_GRAVITY | formats.BBAL_FEATURE_DRAG |
			formats.BBAL_FEATURE_BALLISTIC_COEFFICIENT | formats.BBAL_FEATURE_DETERMINISTIC_SPREAD,
	)
	testing.expect(t, prof_ok)
	if !prof_ok do return
	scales := [?]int{100, 1000, 8000}
	for scale in scales {
		ballistics_reference_scale_run(t, prof_id, scale)
	}
}
