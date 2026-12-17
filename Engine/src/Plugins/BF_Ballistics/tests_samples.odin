// Engine/src/Plugins/BF_Ballistics/tests_samples.odin
//
// Stage 11 coverage: the shipped sample `.bballistic` profile and `.barmor`
// material resolve through the plugin and spawn a live projectile.
package BF_Ballistics

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"

import Core "../../Core"

@(private = "file")
ballistics_samples_dir :: proc(t: ^testing.T) -> string {
	candidates := [?]string {
		"Project/import/physics",
		"../Project/import/physics",
		"../../Project/import/physics",
		"../../../Project/import/physics",
		"../../../../Project/import/physics",
	}
	for candidate in candidates {
		if os.is_directory(candidate) do return strings.clone(candidate, context.allocator)
	}
	testing.expect(t, false, "shipped physics sample assets not found")
	return ""
}

@(private = "file")
ballistics_sample_path :: proc(t: ^testing.T, dir, name: string) -> string {
	path, join_err := filepath.join({dir, name}, context.allocator)
	if join_err != nil {
		testing.expect(t, false, "sample path join failed")
		return ""
	}
	return path
}

@(private = "file")
ballistics_sample_intern :: proc(
	env: ^Test_Env,
	kind: Core.Asset_Type,
	key: string,
	abs_path: string,
) -> Core.Asset_ID {
	id := Core.asset_intern(&env.asset_db, kind, key)
	if id == Core.ASSET_INVALID do return Core.ASSET_INVALID
	if record := Core.asset_get(&env.asset_db, id); record != nil {
		delete(record.source, env.asset_db.allocator)
		record.source = strings.clone(abs_path, env.asset_db.allocator)
	}
	return id
}

@(test)
test_shipped_ballistics_samples_resolve_and_spawn :: proc(t: ^testing.T) {
	sync.mutex_lock(&BALLISTICS_TEST_LOCK)
	defer sync.mutex_unlock(&BALLISTICS_TEST_LOCK)
	env, ok := test_env_init(t)
	if !ok do return
	defer test_env_destroy(env)

	dir := ballistics_samples_dir(t)
	if len(dir) == 0 do return
	defer delete(dir, context.allocator)

	profile_path := ballistics_sample_path(t, dir, "rifle_556.bballistic")
	if len(profile_path) == 0 do return
	defer delete(profile_path)
	profile_id := ballistics_sample_intern(
		env, .Ballistic_Profile, "physics/rifle_556.bballistic", profile_path,
	)
	testing.expect(t, profile_id != Core.ASSET_INVALID)
	if profile_id != Core.ASSET_INVALID {
		res := Core.engine_ballistics_profile_load(profile_id)
		testing.expect_value(t, res.error, Core.Physics_Service_Error.None)
		profile: Core.Ballistics_Projectile_Profile
		testing.expect(t, Core.engine_ballistics_profile_get(profile_id, &profile))
		testing.expect_value(t, string(profile.name[:profile.name_len]), "rifle_556")
		testing.expect_value(t, profile.performance, Core.Ballistics_Performance.Standard)
		testing.expect(t, .Ricochet in profile.features, "sample profile enables ricochet")
		testing.expect(t, .Penetration in profile.features, "sample profile enables penetration")
		testing.expect(t, abs(profile.caliber_mm - 5.56) < 1e-4)
		testing.expect(t, abs(profile.muzzle_velocity - 920) < 1e-3)
		testing.expect_value(t, profile.limits.max_penetrations, u8(2))
	}

	material_path := ballistics_sample_path(t, dir, "steel_rha.barmor")
	if len(material_path) == 0 do return
	defer delete(material_path)
	material_asset := ballistics_sample_intern(
		env, .Armor_Material, "physics/steel_rha.barmor", material_path,
	)
	testing.expect(t, material_asset != Core.ASSET_INVALID)
	if material_asset != Core.ASSET_INVALID {
		material_id, mres := Core.engine_ballistics_material_load(material_asset)
		testing.expect_value(t, mres.error, Core.Physics_Service_Error.None)
		testing.expect_value(t, material_id, u32(1))
		material: Core.Ballistics_Material
		testing.expect(t, Core.engine_ballistics_material_get(material_id, &material))
		testing.expect_value(t, string(material.name[:material.name_len]), "steel_rha")
		testing.expect(t, abs(material.rha_per_mm - 1.15) < 1e-4)
		testing.expect(t, abs(material.nominal_thickness_mm - 20) < 1e-3)
		testing.expect(t, material.ricochet_angle_curve != Core.BALLISTICS_CURVE_NONE)
	}

	// Spawn from the sample profile so the plugin exercises a real projectile.
	if profile_id != Core.ASSET_INVALID {
		FAKE = Fake_Physics{gravity = {0, -9.81, 0}}
		Core.engine_ballistics_set_budget(0, 1024)
		group, spawned, res := Core.engine_ballistics_spawn(Core.Ballistics_Spawn_Desc {
			profile   = profile_id,
			origin    = {0, 2, 0},
			direction = {0, 0, 1},
			speed     = 920,
			seed      = 42,
		})
		testing.expect_value(t, res.error, Core.Physics_Service_Error.None)
		testing.expect_value(t, spawned, u32(1))
		if group != Core.BALLISTICS_GROUP_HANDLE_INVALID {
			Core.engine_ballistics_step(1.0 / 60.0)
			stats: Core.Ballistics_Budget_Stats
			testing.expect(t, Core.engine_ballistics_budget_stats(&stats))
			testing.expect_value(t, stats.active_projectiles, u32(1))
			Core.engine_ballistics_cancel_group(group)
		}
	}
}
