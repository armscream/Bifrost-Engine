// Engine/src/Shared/Asset_Formats/bflight_test.odin
package asset_formats

import "core:mem"
import "core:testing"

@(private = "file")
bflight_test_add_string :: proc(buf: ^[dynamic]u8, s: string) -> u32 {
	offset := u32(len(buf))
	append(buf, ..transmute([]u8)s)
	append(buf, 0)
	return offset
}

@(private = "file")
bflight_test_encode :: proc() -> []u8 {
	strings: [dynamic]u8
	defer delete(strings)
	append(&strings, 0)
	source_name := bflight_test_add_string(&strings, "wing")
	gear_name := bflight_test_add_string(&strings, "nose")
	import_name := bflight_test_add_string(&strings, "flight.gltf")

	header := BFLT_Header {
		flight_class   = u8(Flight_Class.Fixed_Wing),
		source_count   = 1,
		curve_count    = 2,
		control_count  = 1,
		gear_count     = 1,
		mass           = 1100,
		center_of_mass = {0, 0.1, 0},
		inertia        = {900, 0, 0, 0, 1200, 0, 0, 0, 900},
		half_extents   = {0.8, 0.4, 2.2},
		linear_damping = 0.02,
		angular_damping = 0.08,
	}
	sources := [1]BFLT_Source {
		{
			type            = u8(Flight_Source_Type.Aero_Surface),
			name_offset     = source_name,
			local_position  = {0, 0.2, 0.4},
			local_rotation  = {0, 0, 0, 1},
			area            = 16,
			span            = 11,
			chord           = 1.5,
			control_scale   = 0.25,
			control_channel = BFLT_CONTROL_PITCH,
			lift_curve      = 0,
			drag_curve      = 1,
			thrust_curve    = BFLT_CURVE_NONE,
			torque_curve    = BFLT_CURVE_NONE,
			params          = {15, 5, 0.06, 1},
		},
	}
	curves := [2]BFLT_Curve {
		{kind = BFLT_CURVE_LIFT, point_count = 3, point_offset = 0},
		{kind = BFLT_CURVE_DRAG, point_count = 2, point_offset = 3},
	}
	points := [5]BFLT_Curve_Point{{-10, -0.5}, {0, 0}, {10, 0.8}, {0, 0.05}, {15, 0.2}}
	controls := [1]BFLT_Control {
		{axis = BFLT_CONTROL_PITCH, source_index = 0, rate = 3, limit = 0.5, scale = 1},
	}
	stability := BFLT_Stability {
		angular_damping = {0.2, 0.2, 0.2},
		rate_limit      = {2.5, 3.5, 1.5},
		assist_gain     = {1.5, 2, 1.5},
		flags           = BFLT_STABILITY_FLAG_FLY_BY_WIRE | BFLT_STABILITY_FLAG_ASSIST,
		max_g           = 9,
	}
	environment := BFLT_Environment{air_density = 1.225, altitude_density_scale = 0.00012, altitude_ref = 1000}
	gear := [1]BFLT_Gear {
		{name_offset = gear_name, flags = BFLT_GEAR_FLAG_BRAKE | BFLT_GEAR_FLAG_STEER, local_position = {0, -0.55, 1.8}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25},
	}
	import_record := BPHYS_Import_Source{source_offset = import_name}

	sections := []Container_Section_Data {
		{id = BFLT_SECTION_STRINGS, data = strings[:]},
		{id = BFLT_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = BFLT_SECTION_SOURCES, data = mem.slice_to_bytes(sources[:])},
		{id = BFLT_SECTION_CURVES, data = mem.slice_to_bytes(curves[:])},
		{id = BFLT_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(points[:])},
		{id = BFLT_SECTION_CONTROLS, data = mem.slice_to_bytes(controls[:])},
		{id = BFLT_SECTION_STABILITY, data = mem.ptr_to_bytes(&stability)},
		{id = BFLT_SECTION_ENVIRONMENT, data = mem.ptr_to_bytes(&environment)},
		{id = BFLT_SECTION_GEAR, data = mem.slice_to_bytes(gear[:])},
		{id = BFLT_SECTION_IMPORT_SOURCE, data = mem.ptr_to_bytes(&import_record)},
	}
	data, ok := container_encode(BFLT_MAGIC, BFLT_VERSION, BFLT_FLAG_LITTLE_ENDIAN, sections)
	if !ok do return nil
	return data
}

@(test)
bflight_parse_sources_curves_and_optional_sections :: proc(t: ^testing.T) {
	data := bflight_test_encode()
	testing.expect(t, data != nil)
	defer delete(data)
	view, ok := bflight_view_parse(data)
	testing.expect(t, ok, "valid bflight parses")
	if !ok do return
	defer bflight_view_destroy(&view)

	testing.expect_value(t, Flight_Class(view.header.flight_class), Flight_Class.Fixed_Wing)
	testing.expect_value(t, view.header.mass, f32(1100))
	testing.expect_value(t, len(view.sources), 1)
	testing.expect_value(t, bflight_source_name(&view, 0), "wing")
	testing.expect_value(t, Flight_Source_Type(view.sources[0].type), Flight_Source_Type.Aero_Surface)
	testing.expect(t, view.has_environment)
	testing.expect_value(t, view.environment.air_density, f32(1.225))
	testing.expect_value(t, bflight_gear_name(&view, 0), "nose")
	testing.expect_value(t, bflight_import_source(&view), "flight.gltf")
	testing.expect_value(t, view.stability.flags, BFLT_STABILITY_FLAG_FLY_BY_WIRE | BFLT_STABILITY_FLAG_ASSIST)

	testing.expect(t, abs(bflight_curve_sample(&view, 0, 10) - 0.8) < 1e-4)
	testing.expect(t, abs(bflight_curve_sample(&view, 0, 5) - 0.4) < 1e-4)
	testing.expect(t, abs(bflight_curve_sample(&view, 1, 7.5) - 0.125) < 1e-4)
	control, found := bflight_find_control(&view, BFLT_CONTROL_PITCH)
	testing.expect(t, found)
	if found do testing.expect_value(t, control.source_index, u32(0))
}

@(test)
bflight_rejects_malformed_and_bad_curve_ranges :: proc(t: ^testing.T) {
	data := bflight_test_encode()
	testing.expect(t, data != nil)
	defer delete(data)

	_, truncated_ok := bflight_view_parse(data[:len(data) - 8])
	testing.expect(t, !truncated_ok, "truncated bflight is rejected")

	// Re-encode with a curve range pointing past the point table.
	strings: [dynamic]u8
	defer delete(strings)
	append(&strings, 0)
	header := BFLT_Header {
		flight_class  = u8(Flight_Class.VTOL),
		source_count  = 0,
		curve_count   = 1,
		control_count = 0,
		gear_count    = 0,
		mass          = 1000,
	}
	curves := [1]BFLT_Curve{{kind = BFLT_CURVE_THRUST, point_count = 4, point_offset = 2}}
	points := [1]BFLT_Curve_Point{{0, 0}}
	sections := []Container_Section_Data {
		{id = BFLT_SECTION_STRINGS, data = strings[:]},
		{id = BFLT_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = BFLT_SECTION_CURVES, data = mem.slice_to_bytes(curves[:])},
		{id = BFLT_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(points[:])},
	}
	bad_data, encoded := container_encode(BFLT_MAGIC, BFLT_VERSION, BFLT_FLAG_LITTLE_ENDIAN, sections)
	testing.expect(t, encoded)
	defer delete(bad_data)
	_, bad_ok := bflight_view_parse(bad_data)
	testing.expect(t, !bad_ok, "out-of-range curve references are rejected")
}
