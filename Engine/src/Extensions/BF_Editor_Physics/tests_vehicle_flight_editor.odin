// Engine/src/Extensions/BF_Editor_Physics/tests_vehicle_flight_editor.odin
//
// Stage 6 editor coverage: vehicle/flight document round-trip, mass/COM/inertia
// and source/curve editing, terrain surface provider hookup, test-drive and
// test-flight telemetry, and force-visualization line output.
package BF_Editor_Physics

import "core:os"
import "core:path/filepath"
import "core:sync"
import "core:testing"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"

@(private = "file")
stage6_temp_asset_root :: proc(t: ^testing.T) -> (string, bool) {
	base, base_err := os.temp_directory(context.allocator)
	if base_err != nil {
		testing.fail(t)
		return "", false
	}
	root, join_err := filepath.join({base, "bf_stage6_editor_assets"}, context.allocator)
	delete(base, context.allocator)
	if join_err != nil {
		testing.fail(t)
		return "", false
	}
	for sub in ([]string{"", "vehicle", "flight"}) {
		if len(sub) == 0 {
			_ = os.make_directory_all(root)
			continue
		}
		if path, err := filepath.join({root, sub}, context.allocator); err == nil {
			_ = os.make_directory_all(path)
			delete(path, context.allocator)
		}
	}
	return root, true
}

@(private = "file")
Stage6_Surface_Fake :: struct {
	calls: int,
}

@(private = "file")
stage6_fake_terrain_surface_at :: proc(
	instance: rawptr,
	x, z: f32,
	out: ^Core.Physics_Surface_Sample,
) -> bool {
	st := cast(^Stage6_Surface_Fake)instance
	_ = x
	_ = z
	if st == nil || out == nil do return false
	st.calls += 1
	out^ = Core.Physics_Surface_Sample {
		friction_scale     = 0.7,
		rolling_resistance = 0.05,
		sinkage            = 0.5,
		drag               = 0.01,
		softness           = 0.5,
		material_id        = 9,
	}
	return true
}

@(test)
test_vehicle_editor_doc_curves_surface_and_test_drive :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	root, root_ok := stage6_temp_asset_root(t)
	if !root_ok do return
	EXT.asset_root = root
	defer {
		delete(EXT.asset_root, physics_editor_allocator())
		EXT.asset_root = ""
	}
	allocator := physics_editor_allocator()

	testing.expect(t, physics_vehicle_doc_init(&EXT.vehicle_doc, allocator))
	defer physics_vehicle_doc_clear(&EXT.vehicle_doc)
	asset := &EXT.vehicle_doc.asset
	testing.expect_value(t, len(asset.wheels), 4)
	testing.expect_value(t, asset.header.mass, f32(1200))
	testing.expect_value(t, asset.wheels[0].spring_hertz, f32(7))

	// Edit mass/COM/inertia/weight, wheel layout and flags, then round-trip.
	asset.header.mass = 1350
	asset.header.center_of_mass = {0, -0.25, 0.1}
	asset.header.inertia[0] = 1000
	asset.header.inertia[4] = 1700
	asset.header.inertia[8] = 950
	asset.header.weight_front = 0.58
	asset.header.weight_rear = 0.42
	asset.wheels[0].local_mount = {-0.9, -0.2, 1.45}
	asset.wheels[0].radius = 0.42
	asset.wheels[0].spring_hertz = 8
	asset.wheels[0].flags |= formats.BVEH_WHEEL_FLAG_DRIVE

	// Curve editor operations.
	testing.expect_value(t, len(physics_vehicle_doc_curve_points(&EXT.vehicle_doc, 0)), 4)
	testing.expect(t, physics_vehicle_doc_set_curve_point(&EXT.vehicle_doc, 0, 1, 2500, 330))
	testing.expect(t, physics_vehicle_doc_add_curve_point(&EXT.vehicle_doc, 0, 7000, 190))
	testing.expect_value(t, len(physics_vehicle_doc_curve_points(&EXT.vehicle_doc, 0)), 5)
	testing.expect(t, abs(physics_vehicle_doc_curve_sample(&EXT.vehicle_doc, 0, 2500) - 330) < 1e-4)
	testing.expect(t, abs(physics_vehicle_doc_curve_sample(&EXT.vehicle_doc, 0, 7000) - 190) < 1e-4)
	curve_count_before := len(EXT.vehicle_doc.asset.curves)
	added_curve := physics_vehicle_doc_add_curve(&EXT.vehicle_doc, formats.BVEH_CURVE_TIRE_LOAD)
	testing.expect_value(t, added_curve, curve_count_before)
	testing.expect_value(t, len(EXT.vehicle_doc.asset.curves), curve_count_before + 1)
	testing.expect(t, physics_vehicle_doc_add_curve_point(&EXT.vehicle_doc, added_curve, 1, 100))
	testing.expect_value(t, len(physics_vehicle_doc_curve_points(&EXT.vehicle_doc, added_curve)), 1)

	testing.expect(
		t,
		physics_vehicle_doc_save_file(&EXT.vehicle_doc, "vehicle/car.bvehicle", allocator),
		"save edited vehicle",
	)
	testing.expect(t, physics_vehicle_doc_init(&EXT.vehicle_doc, allocator))
	testing.expect(
		t,
		physics_vehicle_doc_load_file(&EXT.vehicle_doc, "vehicle/car.bvehicle", allocator),
		"load edited vehicle",
	)
	asset = &EXT.vehicle_doc.asset
	testing.expect_value(t, asset.header.mass, f32(1350))
	testing.expect(t, abs(asset.header.center_of_mass.y + 0.25) < 1e-5)
	testing.expect(t, abs(asset.header.inertia[4] - 1700) < 1e-4)
	testing.expect(t, abs(asset.header.weight_front - 0.58) < 1e-5)
	testing.expect(t, abs(asset.wheels[0].radius - 0.42) < 1e-5)
	testing.expect(t, abs(asset.wheels[0].spring_hertz - 8) < 1e-5)
	testing.expect(t, (asset.wheels[0].flags & formats.BVEH_WHEEL_FLAG_DRIVE) != 0)
	testing.expect_value(t, len(physics_vehicle_doc_curve_points(&EXT.vehicle_doc, 0)), 5)
	testing.expect(t, abs(physics_vehicle_doc_curve_sample(&EXT.vehicle_doc, 0, 2500) - 330) < 1e-4)

	// Register a fake level authoring service so the test drive installs the
	// terrain-softness surface provider.
	fake_level_state: Stage6_Surface_Fake
	fake_level := CoreEditor.Level_Service_ABI {
		instance             = rawptr(&fake_level_state),
		api_version          = CoreEditor.LEVEL_AUTHORING_SERVICE_VERSION,
		terrain_surface_at   = stage6_fake_terrain_surface_at,
	}
	_, registered := Core.service_register(
		&TEST_REGISTRY, Core.INVALID_COMPONENT_HANDLE, Core.Service_Registration{
			name     = CoreEditor.LEVEL_AUTHORING_SERVICE_NAME,
			instance = rawptr(&fake_level),
		},
	)
	testing.expect(t, registered)
	EXT.services = &TEST_REGISTRY

	testing.expect(
		t,
		physics_vehicle_test_start(&EXT.vehicle_doc, "vehicle/car.bvehicle", allocator),
		"test drive starts",
	)
	testing.expect(t, EXT.vehicle_test_active)
	testing.expect(t, EXT.vehicle_handle != Core.PHYSICS_VEHICLE_HANDLE_INVALID)
	testing.expect(t, physics_vehicle_test_poll())
	physics_vehicle_test_apply_input(Core.Physics_Vehicle_Input{throttle = 1})
	for _ in 0 ..< 150 do Core.engine_physics_world_step(1.0 / 60.0)
	testing.expect(t, physics_vehicle_test_poll())
	testing.expect(t, EXT.vehicle_telemetry.speed > 1, "test-drive vehicle moves")
	testing.expect_value(t, EXT.vehicle_telemetry.wheel_count, u32(4))
	testing.expect(t, EXT.vehicle_telemetry.wheels[0].contact)
	testing.expect_value(t, EXT.vehicle_telemetry.wheels[0].surface_material, u32(9))
	testing.expect(t, EXT.vehicle_telemetry.wheels[0].softness > 0.4, "terrain softness reaches wheels")
	testing.expect(t, EXT.vehicle_telemetry.mass > 1200, "edited mass active")

	// Overlay emits wheel/suspension/COM/load lines.
	buffer: [512]Core.Overlay_Line_Vertex
	builder := physics_overlay_builder_init(&buffer[0], len(buffer))
	physics_vehicle_overlay_draw(&builder)
	testing.expect(t, builder.count > 0, "vehicle overlay emits lines")

	physics_vehicle_test_stop()
	testing.expect(t, !EXT.vehicle_test_active)
	testing.expect_value(t, EXT.vehicle_handle, Core.PHYSICS_VEHICLE_HANDLE_INVALID)
}

@(private = "file")
stage6_flight_type_counts :: proc(asset: ^Physics_Flight_Doc) -> [8]int {
	counts: [8]int
	for source in asset.asset.sources {
		if int(source.type) < len(counts) do counts[int(source.type)] += 1
	}
	return counts
}

@(test)
test_flight_editor_presets_sources_curves_and_test_flight :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	root, root_ok := stage6_temp_asset_root(t)
	if !root_ok do return
	EXT.asset_root = root
	defer {
		delete(EXT.asset_root, physics_editor_allocator())
		EXT.asset_root = ""
	}
	allocator := physics_editor_allocator()

	testing.expect(t, physics_flight_doc_init(&EXT.flight_doc, allocator))
	defer physics_flight_doc_clear(&EXT.flight_doc)

	classes := []formats.Flight_Class {
		.Fixed_Wing, .Helicopter, .VTOL, .Spacecraft, .Hybrid,
	}
	for class in classes {
		testing.expect(t, physics_flight_doc_generate_preset(&EXT.flight_doc, class, allocator))
		testing.expect_value(t, formats.Flight_Class(EXT.flight_doc.asset.flight_class), class)
		testing.expect(t, len(EXT.flight_doc.asset.sources) > 0)
		testing.expect(
			t,
			physics_flight_doc_save_file(&EXT.flight_doc, "flight/preset.bflight", allocator),
		)
		testing.expect(
			t,
			physics_flight_doc_load_file(&EXT.flight_doc, "flight/preset.bflight", allocator),
		)
		testing.expect_value(t, formats.Flight_Class(EXT.flight_doc.asset.flight_class), class)
		counts := stage6_flight_type_counts(&EXT.flight_doc)
		switch class {
		case .Fixed_Wing:
			testing.expect(t, counts[int(formats.Flight_Source_Type.Aero_Surface)] >= 2)
		case .Helicopter:
			testing.expect(t, counts[int(formats.Flight_Source_Type.Rotor)] >= 2)
		case .VTOL:
			testing.expect(t, counts[int(formats.Flight_Source_Type.Lift_Fan)] >= 4)
		case .Spacecraft:
			testing.expect(t, counts[int(formats.Flight_Source_Type.RCS_Nozzle)] >= 4)
		case .Hybrid:
			testing.expect(t, counts[int(formats.Flight_Source_Type.Thruster)] >= 1)
		}
	}

	// Source list and curve editing round-trip.
	testing.expect(t, physics_flight_doc_generate_preset(&EXT.flight_doc, .Fixed_Wing, allocator))
	source_count := len(EXT.flight_doc.asset.sources)
	added := physics_flight_doc_add_source(&EXT.flight_doc, .Parachute, allocator)
	testing.expect_value(t, added, source_count)
	testing.expect_value(t, len(EXT.flight_doc.asset.sources), source_count + 1)
	EXT.flight_doc.asset.sources[added].max_thrust = 1234
	EXT.flight_doc.asset.sources[0].max_thrust = 4321
	testing.expect(t, physics_flight_doc_remove_source(&EXT.flight_doc, 0))
	testing.expect_value(t, len(EXT.flight_doc.asset.sources), source_count)
	testing.expect(t, abs(EXT.flight_doc.asset.sources[source_count - 1].max_thrust - 1234) < 1e-3)

	curve_points_before := len(physics_flight_doc_curve_points(&EXT.flight_doc, 2))
	testing.expect(t, physics_flight_doc_set_curve_point(&EXT.flight_doc, 2, 1, 0.35, 0.42))
	testing.expect(t, physics_flight_doc_add_curve_point(&EXT.flight_doc, 2, 1.2, 1.05))
	testing.expect_value(
		t, len(physics_flight_doc_curve_points(&EXT.flight_doc, 2)), curve_points_before + 1,
	)
	testing.expect(t, abs(physics_flight_doc_curve_sample(&EXT.flight_doc, 2, 0.35) - 0.42) < 1e-4)
	flight_curve_count := len(EXT.flight_doc.asset.curves)
	flight_added_curve := physics_flight_doc_add_curve(&EXT.flight_doc, formats.BFLT_CURVE_DEPLOYMENT)
	testing.expect_value(t, flight_added_curve, flight_curve_count)
	testing.expect(t, physics_flight_doc_add_curve_point(&EXT.flight_doc, flight_added_curve, 0.5, 1))
	testing.expect_value(t, len(physics_flight_doc_curve_points(&EXT.flight_doc, flight_added_curve)), 1)

	physics_flight_set_environment_preset(&EXT.flight_doc, 2)
	testing.expect(t, EXT.flight_doc.asset.has_environment)
	testing.expect(t, EXT.flight_doc.asset.environment.spaceflight != 0)
	testing.expect_value(t, EXT.flight_doc.asset.environment.air_density, f32(0))

	testing.expect(
		t,
		physics_flight_doc_save_file(&EXT.flight_doc, "flight/edited.bflight", allocator),
	)
	testing.expect(
		t,
		physics_flight_doc_load_file(&EXT.flight_doc, "flight/edited.bflight", allocator),
	)
	testing.expect_value(t, len(EXT.flight_doc.asset.sources), source_count)
	testing.expect(t, abs(EXT.flight_doc.asset.sources[source_count - 1].max_thrust - 1234) < 1e-3)
	testing.expect(t, abs(physics_flight_doc_curve_sample(&EXT.flight_doc, 2, 0.35) - 0.42) < 1e-4)
	testing.expect(t, abs(physics_flight_doc_curve_sample(&EXT.flight_doc, 2, 1.2) - 1.05) < 1e-4)
	testing.expect(t, EXT.flight_doc.asset.environment.spaceflight != 0)

	// Test flight on a fresh fixed-wing preset.
	testing.expect(t, physics_flight_doc_generate_preset(&EXT.flight_doc, .Fixed_Wing, allocator))
	testing.expect(t, physics_flight_doc_save_file(&EXT.flight_doc, "flight/test.bflight", allocator))
	testing.expect(
		t,
		physics_flight_test_start(&EXT.flight_doc, "flight/test.bflight", allocator),
		"test flight starts",
	)
	testing.expect(t, EXT.flight_test_active)
	testing.expect(t, EXT.flight_handle != Core.PHYSICS_FLIGHT_HANDLE_INVALID)
	testing.expect(t, physics_flight_test_poll())
	physics_flight_test_apply_input(Core.Physics_Flight_Input{throttle = 1, pitch = 0.2})
	for _ in 0 ..< 20 do Core.engine_physics_world_step(1.0 / 60.0)
	testing.expect(t, physics_flight_test_poll())
	testing.expect(t, EXT.flight_telemetry.source_count > 0)
	testing.expect(t, EXT.flight_telemetry.thrust[2] > 1, "thruster produces forward force")

	buffer: [512]Core.Overlay_Line_Vertex
	builder := physics_overlay_builder_init(&buffer[0], len(buffer))
	physics_flight_overlay_draw(&builder)
	testing.expect(t, builder.count > 0, "flight force overlay emits lines")

	physics_flight_test_stop()
	testing.expect(t, !EXT.flight_test_active)
	testing.expect_value(t, EXT.flight_handle, Core.PHYSICS_FLIGHT_HANDLE_INVALID)
}
