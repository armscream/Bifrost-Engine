// Engine/src/Shared/Asset_Formats/bvehicle_test.odin
package asset_formats

import "core:mem"
import "core:testing"

@(private = "file")
bvehicle_test_add_string :: proc(buf: ^[dynamic]u8, s: string) -> u32 {
	offset := u32(len(buf))
	append(buf, ..transmute([]u8)s)
	append(buf, 0)
	return offset
}

@(private = "file")
bvehicle_test_encode :: proc() -> []u8 {
	strings: [dynamic]u8
	defer delete(strings)
	append(&strings, 0)
	wheel_name := bvehicle_test_add_string(&strings, "front_left")
	surface_name := bvehicle_test_add_string(&strings, "Mud")
	import_name := bvehicle_test_add_string(&strings, "vehicle.gltf")

	header := BVEH_Header {
		flags               = BVEH_FLAG_LITTLE_ENDIAN,
		wheel_count         = 1,
		chassis_shape_count = 1,
		surface_count       = 1,
		curve_count         = 1,
		curve_point_count   = 3,
		mass                = 1200,
		center_of_mass      = {0, -0.2, 0},
		inertia             = {900, 0, 0, 0, 1500, 0, 0, 0, 900},
		weight_front        = 0.55,
		weight_rear         = 0.45,
		linear_damping      = 0.02,
		angular_damping     = 0.05,
	}
	chassis := [1]BPHYS_Shape {
		{
			type           = BPHYS_SHAPE_BOX,
			local_rotation = {0, 0, 0, 1},
			local_scale    = {1, 1, 1},
			params         = {0.9, 0.35, 2.0, 0, 0, 0, 0, 0},
			surface        = {0.8, 0.05, 0, 1},
			filter         = {1, ~u64(0), 0},
		},
	}
	wheels := [1]BVEH_Wheel {
		{
			name_offset         = wheel_name,
			flags               = BVEH_WHEEL_FLAG_DRIVE | BVEH_WHEEL_FLAG_STEER,
			local_mount         = {-0.8, -0.2, 1.3},
			suspension_axis     = {0, 1, 0},
			radius              = 0.38,
			width               = 0.25,
			unsprung_mass       = 30,
			wheel_inertia       = 3,
			spring_hertz        = 3,
			damping_ratio       = 0.55,
			lower_limit         = -0.08,
			upper_limit         = 0.25,
			steer_limit         = 0.55,
			steer_hertz         = 8,
			steer_damping_ratio = 0.65,
			max_steer_torque    = 400,
		},
	}
	engine := BVEH_Engine {
		max_torque   = 350,
		idle_rpm     = 800,
		max_rpm      = 6500,
		final_drive  = 3.7,
		clutch       = 1,
		gear_count   = 2,
		gears        = {3.2, 2.0, 0, 0, 0, 0, 0, 0},
		torque_curve = 0,
	}
	tire := BVEH_Tire{friction = 1.15, peak_slip = 0.12}
	surfaces := [1]BVEH_Surface {
		{name_offset = surface_name, material_id = 3, friction_scale = 0.55, rolling_resistance = 0.08, sinkage = 0.8, deformation = 0.35, drag = 0.01},
	}
	aero := BVEH_Aero{drag = 0.35, downforce = 0.5, frontal_area = 2.2}
	curves := [1]BVEH_Curve{{kind = BVEH_CURVE_TORQUE, point_count = 3, point_offset = 0}}
	points := [3]BVEH_Curve_Point{{1000, 180}, {3000, 300}, {5000, 320}}
	import_record := BPHYS_Import_Source{source_offset = import_name}

	sections := []Container_Section_Data {
		{id = BVEH_SECTION_STRINGS, data = strings[:]},
		{id = BVEH_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = BVEH_SECTION_CHASSIS, data = mem.slice_to_bytes(chassis[:])},
		{id = BVEH_SECTION_WHEELS, data = mem.slice_to_bytes(wheels[:])},
		{id = BVEH_SECTION_ENGINE, data = mem.ptr_to_bytes(&engine)},
		{id = BVEH_SECTION_TIRES, data = mem.ptr_to_bytes(&tire)},
		{id = BVEH_SECTION_SURFACES, data = mem.slice_to_bytes(surfaces[:])},
		{id = BVEH_SECTION_AERO, data = mem.ptr_to_bytes(&aero)},
		{id = BVEH_SECTION_CURVES, data = mem.slice_to_bytes(curves[:])},
		{id = BVEH_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(points[:])},
		{id = BVEH_SECTION_IMPORT_SOURCE, data = mem.ptr_to_bytes(&import_record)},
	}
	data, ok := container_encode(BVEH_MAGIC, BVEH_VERSION, BVEH_FLAG_LITTLE_ENDIAN, sections)
	if !ok do return nil
	return data
}

@(test)
bvehicle_parse_accessors_curve_and_surface :: proc(t: ^testing.T) {
	data := bvehicle_test_encode()
	testing.expect(t, data != nil)
	defer delete(data)
	view, ok := bvehicle_view_parse(data)
	testing.expect(t, ok, "valid bvehicle parses")
	if !ok do return
	defer bvehicle_view_destroy(&view)

	testing.expect_value(t, view.header.mass, f32(1200))
	testing.expect_value(t, view.header.center_of_mass[1], f32(-0.2))
	testing.expect_value(t, view.header.weight_front, f32(0.55))
	testing.expect_value(t, len(view.chassis), 1)
	testing.expect_value(t, len(view.wheels), 1)
	testing.expect_value(t, len(view.surfaces), 1)
	testing.expect_value(t, bvehicle_wheel_name(&view, 0), "front_left")
	testing.expect(t, bvehicle_wheel_drives(view.wheels[0]))
	testing.expect(t, bvehicle_wheel_steers(view.wheels[0]))
	testing.expect_value(t, bvehicle_surface_name(&view, 0), "Mud")
	testing.expect_value(t, bvehicle_import_source(&view), "vehicle.gltf")
	testing.expect(t, abs(bvehicle_curve_sample(&view, 0, 3000) - 300) < 1e-4)
	testing.expect(t, abs(bvehicle_curve_sample(&view, 0, 2000) - 240) < 1e-4)
	surface, found := bvehicle_surface_by_material(&view, 3)
	testing.expect(t, found)
	testing.expect_value(t, surface.sinkage, f32(0.8))
	_, missing := bvehicle_surface_by_material(&view, 99)
	testing.expect(t, !missing)
}

@(test)
bvehicle_rejects_malformed_and_oversized_headers :: proc(t: ^testing.T) {
	data := bvehicle_test_encode()
	testing.expect(t, data != nil)
	defer delete(data)

	truncated := data[:len(data) - 4]
	_, bad := bvehicle_view_parse(truncated)
	testing.expect(t, !bad, "truncated bvehicle is rejected")

	bad_magic := make([]u8, len(data))
	defer delete(bad_magic)
	copy(bad_magic, data)
	bad_magic[0] = 'X'
	_, magic_bad := bvehicle_view_parse(bad_magic)
	testing.expect(t, !magic_bad, "wrong magic is rejected")
}
