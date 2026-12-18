// Engine/src/Tools/asset_cook/physics_samples.odin
//
// Deterministic sample physics assets. The generator writes one file for each
// physics-facing format under the given asset directory:
//
//   humanoid_ragdoll.bphys
//   sample_car.bvehicle
//   sample_fixed_wing.bflight
//   sample_helicopter.bflight
//   rifle_556.bballistic
//   steel_rha.barmor
//   rubber.bphysmat
//
// The ragdoll sample is bound to a built-in eight-joint humanoid skeleton whose
// content hash is COOK_SAMPLE_RAGDOLL_SKELETON_HASH. Pass skeleton_hash 0 to
// bind the asset to any skeleton, or this hash to prove the skeleton binding.

package asset_cook

import "core:fmt"
import "core:os"
import "core:path/filepath"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"

COOK_SAMPLE_RAGDOLL_SKELETON_HASH :: u64(0x5341_4D50_4C45_0001)

@(private)
cook_sample_humanoid_skeleton :: proc(allocator := context.allocator) -> Cook_Skeleton {
	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	joints := make([]Cook_Skeleton_Joint, 8, allocator)
	joint_defs := [8]struct {
		name:   string,
		parent: u32,
		local:  [3]f32,
	} {
		{"pelvis",      formats.BSK_JOINT_ROOT, {0, 1.0, 0}},
		{"spine",       0,                      {0, 0.25, 0}},
		{"chest",       1,                      {0, 0.25, 0}},
		{"head",        2,                      {0, 0.28, 0}},
		{"upper_arm_l", 2,                      {0.25, 0.05, 0}},
		{"upper_arm_r", 2,                      {-0.25, 0.05, 0}},
		{"leg_l",       0,                      {0.12, -0.5, 0}},
		{"leg_r",       0,                      {-0.12, -0.5, 0}},
	}
	for def, i in joint_defs {
		joints[i] = Cook_Skeleton_Joint {
			node_index = u32(i),
			parent     = def.parent,
			local      = mth.mat4_from_trs(
				mth.Vec3{def.local[0], def.local[1], def.local[2]}, identity,
				mth.Vec3{1, 1, 1},
			),
			name       = def.name,
		}
	}
	return Cook_Skeleton {
		name          = "SampleHumanoid",
		id            = COOK_SAMPLE_RAGDOLL_SKELETON_HASH,
		joints        = joints,
		import_source = "sample_humanoid",
	}
}

@(private)
cook_sample_path :: proc(dir, name: string, allocator := context.allocator) -> (string, bool) {
	path, join_err := filepath.join({dir, name}, allocator)
	if join_err != nil do return "", false
	return path, true
}

// cook_write_physics_sample_assets writes every sample asset into `output_dir`,
// creating it when missing. Output bytes are deterministic for identical input.
cook_write_physics_sample_assets :: proc(
	output_dir: string,
	allocator := context.allocator,
) -> Write_Result {
	if len(output_dir) == 0 do return {false, "empty sample output directory"}
	if !os.is_directory(output_dir) {
		if mk_err := os.make_directory_all(output_dir); mk_err != nil {
			return {false, fmt.tprintf("could not create sample directory %q", output_dir)}
		}
	}

	// Ragdoll rig generated from the built-in sample humanoid.
	{
		path, ok := cook_sample_path(output_dir, "humanoid_ragdoll.bphys", allocator)
		if !ok do return {false, "could not join ragdoll sample path"}
		defer delete(path, allocator)
		skeleton := cook_sample_humanoid_skeleton(allocator)
		defer delete(skeleton.joints, allocator)
		asset, generated := cook_generate_bphys_from_skeleton(&skeleton, {}, allocator)
		if !generated do return {false, "ragdoll sample generation failed"}
		defer cook_physics_asset_destroy(&asset, allocator)
		if write := cook_write_bphys(path, &asset); !write.ok do return write
	}

	// Default vehicle (four-wheel drive/steer car).
	{
		path, ok := cook_sample_path(output_dir, "sample_car.bvehicle", allocator)
		if !ok do return {false, "could not join car sample path"}
		defer delete(path, allocator)
		asset := cook_generate_default_vehicle(allocator)
		defer cook_vehicle_asset_destroy(&asset, allocator)
		if write := cook_write_bvehicle(path, &asset); !write.ok do return write
	}

	// Fixed-wing and helicopter flight presets.
	flight_samples := [?]struct {
		file:  string,
		class: formats.Flight_Class,
	} {
		{"sample_fixed_wing.bflight",   .Fixed_Wing},
		{"sample_helicopter.bflight",   .Helicopter},
	}
	for sample in flight_samples {
		path, ok := cook_sample_path(output_dir, sample.file, allocator)
		if !ok do return {false, "could not join flight sample path"}
		defer delete(path, allocator)
		asset, generated := cook_generate_bflight_preset(sample.class, allocator)
		if !generated do return {false, "flight sample generation failed"}
		defer cook_flight_asset_destroy(&asset, allocator)
		if write := cook_write_bflight(path, &asset); !write.ok do return write
	}

	// Rifle ballistic profile with penetration and ricochet curves.
	{
		path, ok := cook_sample_path(output_dir, "rifle_556.bballistic", allocator)
		if !ok do return {false, "could not join ballistic sample path"}
		defer delete(path, allocator)
		pen_points := [4]formats.BBAL_Curve_Point{{0, 0}, {500, 7}, {1000, 12}, {1500, 15}}
		ric_points := [3]formats.BBAL_Curve_Point{{0, 72}, {600, 68}, {1000, 58}}
		curves := [2]formats.Bballistic_Curve_Data {
			{kind = formats.BBAL_CURVE_PENETRATION, points = pen_points[:]},
			{kind = formats.BBAL_CURVE_RICOCHET, points = ric_points[:]},
		}
		profile := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_STANDARD)
		profile.name = "rifle_556"
		profile.feature_override = true
		profile.features = formats.BBAL_FEATURE_GRAVITY |
			formats.BBAL_FEATURE_DRAG |
			formats.BBAL_FEATURE_BALLISTIC_COEFFICIENT |
			formats.BBAL_FEATURE_PENETRATION |
			formats.BBAL_FEATURE_RICOCHET |
			formats.BBAL_FEATURE_SPEED_DEGRADATION |
			formats.BBAL_FEATURE_DETERMINISTIC_SPREAD
		profile.drag_model = formats.BBAL_DRAG_G7
		profile.penetration_model = formats.BBAL_PENETRATION_CUSTOM_CURVE
		profile.limits = formats.BBAL_Limits {
			max_ricochets    = 1,
			max_penetrations = 2,
			max_substeps     = 2,
			max_impacts      = 4,
			max_distance     = 1200,
			max_time         = 4,
		}
		profile.mass = 0.004
		profile.caliber_mm = 5.56
		profile.cross_section = 0.000024
		profile.ballistic_coefficient = 0.31
		profile.muzzle_velocity = 920
		profile.gravity_scale = 1
		profile.wind_response = 0.4
		profile.collision_radius = 0.006
		profile.penetration_curve = 0
		profile.ricochet_angle_curve = 1
		profile.speed_loss_per_mm_rha = 9
		profile.ricochet_energy_retention = 0.55
		profile.ricochet_scatter_deg = 2
		profile.damage_payload = 35
		profile.curves = curves[:]
		if !formats.bballistic_write_file(path, &profile, allocator) {
			return {false, fmt.tprintf("write(%q) failed", path)}
		}
	}

	// Rubber surface material with average friction and maximum restitution.
	{
		path, ok := cook_sample_path(output_dir, "rubber.bphysmat", allocator)
		if !ok do return {false, "could not join physics material sample path"}
		defer delete(path, allocator)
		material := formats.bphysmat_data_default()
		material.name = "rubber"
		material.friction = 1.0
		material.restitution = 0.8
		material.rolling_friction = 0.05
		material.density = 1.1
		material.friction_combine = formats.BPHYSMAT_COMBINE_AVERAGE
		material.restitution_combine = formats.BPHYSMAT_COMBINE_MAXIMUM
		if !formats.bphysmat_write_file(path, &material, allocator) {
			return {false, fmt.tprintf("write(%q) failed", path)}
		}
	}

	// Steel RHA armor material with a ricochet-angle curve.
	{
		path, ok := cook_sample_path(output_dir, "steel_rha.barmor", allocator)
		if !ok do return {false, "could not join armor sample path"}
		defer delete(path, allocator)
		angle_points := [3]formats.BARMOR_Curve_Point{{0, 72}, {500, 68}, {1000, 58}}
		curves := [1]formats.Barmor_Curve_Data {
			{kind = formats.BARMOR_CURVE_RICOCHET, points = angle_points[:]},
		}
		material := formats.barmor_data_default(1)
		material.name = "steel_rha"
		material.rha_per_mm = 1.15
		material.hardness = 1.25
		material.density = 7.85
		material.softness = 0.15
		material.ricochet.critical_angle_deg = 70
		material.ricochet.energy_retention = 0.6
		material.ricochet.scatter_deg = 3
		material.ricochet.critical_angle_curve = 0
		material.penetration.overmatch = 1.8
		material.penetration.normalization = 0.75
		material.penetration.nominal_thickness_mm = 20
		material.curves = curves[:]
		if !formats.barmor_write_file(path, &material, allocator) {
			return {false, fmt.tprintf("write(%q) failed", path)}
		}
	}

	return {true, "ok"}
}
