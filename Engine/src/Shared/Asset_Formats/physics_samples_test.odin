// Engine/src/Shared/Asset_Formats/physics_samples_test.odin
//
// Validates the sample physics assets committed under Project/import/physics.
package asset_formats

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

@(private = "file")
physics_samples_test_dir :: proc(t: ^testing.T) -> string {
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
physics_sample_read :: proc(t: ^testing.T, dir, name: string) -> []u8 {
	path, join_err := filepath.join({dir, name}, context.allocator)
	if join_err != nil {
		testing.expect(t, false, "sample path join failed")
		return nil
	}
	defer delete(path)
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		testing.expect(t, false, "could not read sample asset")
		return nil
	}
	return data
}

@(test)
physics_samples_parse_round_trip :: proc(t: ^testing.T) {
	dir := physics_samples_test_dir(t)
	if len(dir) == 0 do return
	defer delete(dir, context.allocator)

	// Ragdoll rig.
	{
		data := physics_sample_read(t, dir, "humanoid_ragdoll.bphys")
		if data == nil do return
		defer delete(data)
		view, parsed := bphys_view_parse(data)
		testing.expect(t, parsed, "sample bphys parses")
		if !parsed do return
		defer bphys_view_destroy(&view)
		testing.expect_value(t, view.header.skeleton_hash, u64(0x5341_4D50_4C45_0001))
		testing.expect_value(t, len(view.bodies), 8)
		testing.expect_value(t, len(view.constraints), 7)
		testing.expect(t, bphys_has_hitboxes(&view), "ragdoll sample includes hitboxes")
		testing.expect_value(t, bphys_body_name(&view, 0), "pelvis")
		testing.expect_value(t, bphys_body_name(&view, 7), "leg_r")
		testing.expect(t, len(bphys_body_shapes(&view, 0)) > 0, "sample body has shapes")
	}

	// Default vehicle.
	{
		data := physics_sample_read(t, dir, "sample_car.bvehicle")
		if data == nil do return
		defer delete(data)
		view, parsed := bvehicle_view_parse(data)
		testing.expect(t, parsed, "sample bvehicle parses")
		if !parsed do return
		defer bvehicle_view_destroy(&view)
		testing.expect_value(t, view.header.mass, f32(1200))
		testing.expect_value(t, len(view.chassis), 1)
		testing.expect_value(t, len(view.wheels), 4)
		testing.expect_value(t, len(view.surfaces), 4)
		testing.expect_value(t, bvehicle_wheel_name(&view, 0), "front_left")
		testing.expect(t, bvehicle_wheel_steers(view.wheels[0]))
		testing.expect(t, bvehicle_wheel_drives(view.wheels[2]))
	}

	// Flight presets.
	flight_samples := [?]struct {
		file:  string,
		class: Flight_Class,
	} {
		{"sample_fixed_wing.bflight", .Fixed_Wing},
		{"sample_helicopter.bflight", .Helicopter},
	}
	for sample in flight_samples {
		data := physics_sample_read(t, dir, sample.file)
		if data == nil do return
		view, parsed := bflight_view_parse(data)
		testing.expect(t, parsed, "sample bflight parses")
		if !parsed {
			delete(data)
			continue
		}
		testing.expect_value(t, Flight_Class(view.header.flight_class), sample.class)
		testing.expect(t, len(view.sources) > 0, "flight sample has force sources")
		testing.expect(t, view.has_environment, "flight sample carries atmosphere data")
		if sample.class == .Helicopter {
			rotors := 0
			for source in view.sources {
				if Flight_Source_Type(source.type) == .Rotor do rotors += 1
			}
			testing.expect(t, rotors >= 2, "helicopter sample has main and tail rotors")
		}
		bflight_view_destroy(&view)
		delete(data)
	}

	// Ballistic profile.
	{
		data := physics_sample_read(t, dir, "rifle_556.bballistic")
		if data == nil do return
		defer delete(data)
		view, parsed := bballistic_view_parse(data)
		testing.expect(t, parsed, "sample bballistic parses")
		if !parsed do return
		defer bballistic_view_destroy(&view)
		testing.expect_value(t, bballistic_name(&view), "rifle_556")
		testing.expect_value(t, view.header.performance, BBAL_PERFORMANCE_STANDARD)
		testing.expect_value(t, view.header.feature_override, u8(1))
		testing.expect(t, (view.header.features & BBAL_FEATURE_RICOCHET) != 0)
		testing.expect_value(t, len(view.curves), 2)
		testing.expect_value(t, view.header.penetration_curve, i32(0))
		testing.expect_value(t, view.header.ricochet_angle_curve, i32(1))
		testing.expect(t, abs(view.header.caliber_mm - 5.56) < 1e-4)
		testing.expect(t, abs(bballistic_curve_sample(&view, 0, 750) - 9.5) < 1e-4)
	}

	// Physics surface material.
	{
		data := physics_sample_read(t, dir, "rubber.bphysmat")
		if data == nil do return
		defer delete(data)
		view, parsed := bphysmat_view_parse(data)
		testing.expect(t, parsed, "sample bphysmat parses")
		if !parsed do return
		defer bphysmat_view_destroy(&view)
		testing.expect_value(t, bphysmat_name(&view), "rubber")
		testing.expect(t, abs(view.header.friction - 1.0) < 1e-4)
		testing.expect(t, abs(view.header.restitution - 0.8) < 1e-4)
		testing.expect_value(t, view.header.friction_combine, BPHYSMAT_COMBINE_AVERAGE)
		testing.expect_value(t, view.header.restitution_combine, BPHYSMAT_COMBINE_MAXIMUM)
	}

	// Armor material.
	{
		data := physics_sample_read(t, dir, "steel_rha.barmor")
		if data == nil do return
		defer delete(data)
		view, parsed := barmor_view_parse(data)
		testing.expect(t, parsed, "sample barmor parses")
		if !parsed do return
		defer barmor_view_destroy(&view)
		testing.expect_value(t, barmor_name(&view), "steel_rha")
		testing.expect_value(t, view.header.material_id, u32(1))
		testing.expect(t, abs(view.header.rha_per_mm - 1.15) < 1e-4)
		testing.expect_value(t, view.ricochet.critical_angle_curve, i32(0))
		testing.expect_value(t, len(view.curves), 1)
		testing.expect(t, abs(barmor_curve_sample(&view, 0, 500) - 68) < 1e-4)
	}
}
