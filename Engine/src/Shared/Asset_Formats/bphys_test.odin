// Engine/src/Shared/Asset_Formats/bphys_test.odin
package asset_formats

import "core:mem"
import "core:testing"

@(private = "file")
bphys_test_add_string :: proc(buf: ^[dynamic]u8, s: string) -> u32 {
	offset := u32(len(buf))
	append(buf, ..transmute([]u8)s)
	append(buf, 0)
	return offset
}

@(private = "file")
bphys_test_bytes :: proc() -> []u8 {
	strings: [dynamic]u8
	append(&strings, 0)
	root_offset := bphys_test_add_string(&strings, "root")
	hand_offset := bphys_test_add_string(&strings, "hand")
	profile_offset := bphys_test_add_string(&strings, "Default")
	import_offset := bphys_test_add_string(&strings, "hero.gltf")
	defer delete(strings)

	header := BPHYS_Header {
		skeleton_hash    = 0x123456789ABCDEF0,
		body_count       = 2,
		shape_count      = 2,
		constraint_count = 1,
		point_count      = 1,
		profile_count    = 1,
		flags            = BPHYS_FLAG_LITTLE_ENDIAN | BPHYS_FLAG_HAS_HITBOXES,
	}

	bodies := [2]BPHYS_Body {
		{
			bone_index      = 0,
			name_offset     = root_offset,
			body_type       = BPHYS_BODY_TYPE_DYNAMIC,
			mass            = 4,
			linear_damping  = 0.1,
			angular_damping = 0.2,
			gravity_scale   = 1,
			profile         = 0,
			shape_offset    = 0,
			shape_count     = 1,
			position        = {0, 1, 0},
			rotation        = {0, 0, 0, 1},
		},
		{
			bone_index  = 1,
			name_offset = hand_offset,
			body_type   = BPHYS_BODY_TYPE_DYNAMIC,
			mass        = 1,
			profile     = 0,
			shape_offset = 1,
			shape_count  = 1,
			position    = {0, 2, 0},
			rotation    = {0, 0, 0, 1},
		},
	}

	shapes := [2]BPHYS_Shape {
		{
			type           = BPHYS_SHAPE_CAPSULE,
			local_position = {0, 0, 0},
			local_rotation = {0, 0, 0, 1},
			local_scale    = {1, 1, 1},
			params         = {0.2, 0.6, 0, 0, 0, 0, 0, 0},
			surface        = {0.7, 0.1, 0, 1},
			filter         = {1, 0xFFFFFFFFFFFFFFFF, 0},
			flags          = 0,
		},
		{
			type           = BPHYS_SHAPE_SPHERE,
			local_position = {0, 0.1, 0},
			local_rotation = {0, 0, 0, 1},
			local_scale    = {1, 1, 1},
			params         = {0.08, 0, 0, 0, 0, 0, 0, 0},
			surface        = {0.7, 0.1, 0, 0},
			filter         = {1, 0xFFFFFFFFFFFFFFFF, 0},
			flags          = BPHYS_SHAPE_FLAG_QUERY_ONLY,
			point_offset   = 0,
			point_count    = 1,
		},
	}

	points := [1][3]f32{{0.25, 0.5, -0.25}}

	constraints := [1]BPHYS_Constraint {
		{
			body_a               = 0,
			body_b               = 1,
			joint_type           = BPHYS_JOINT_HINGE,
			collide_connected    = 1,
			enable_limit         = 1,
			enable_motor         = 1,
			enable_spring        = 1,
			local_position_a     = {0, 0.5, 0},
			local_rotation_a     = {0, 0, 0, 1},
			local_position_b     = {0, 0, 0},
			local_rotation_b     = {0, 0, 0, 1},
			lower_limit          = -0.5,
			upper_limit          = 0.75,
			motor_speed          = 2,
			max_motor_force      = 10,
			spring_hertz          = 4,
			spring_damping_ratio = 0.6,
			target_angle         = 0.1,
			length               = 1,
			min_length           = 0.5,
			max_length           = 2,
			break_force          = 100,
			break_torque         = 50,
		},
	}

	profiles := [1]BPHYS_Profile {
		{
			name_offset = profile_offset,
			category    = 1,
			collides    = 2,
			blocks      = 4,
		},
	}

	import_source := BPHYS_Import_Source{source_offset = import_offset}
	sections := []Container_Section_Data {
		{id = BPHYS_SECTION_STRINGS, data = strings[:]},
		{id = BPHYS_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = BPHYS_SECTION_BODIES, data = mem.slice_to_bytes(bodies[:])},
		{id = BPHYS_SECTION_SHAPES, data = mem.slice_to_bytes(shapes[:])},
		{id = BPHYS_SECTION_POINTS, data = mem.slice_to_bytes(points[:])},
		{id = BPHYS_SECTION_CONSTRAINTS, data = mem.slice_to_bytes(constraints[:])},
		{id = BPHYS_SECTION_PROFILES, data = mem.slice_to_bytes(profiles[:])},
		{id = BPHYS_SECTION_IMPORT_SOURCE, data = mem.ptr_to_bytes(&import_source)},
	}
	data, ok := container_encode(BPHYS_MAGIC, BPHYS_VERSION, BPHYS_FLAG_LITTLE_ENDIAN, sections)
	if !ok do return nil
	return data
}

@(test)
bphys_round_trip_and_accessors :: proc(t: ^testing.T) {
	data := bphys_test_bytes()
	testing.expect(t, data != nil)
	if data == nil do return
	defer delete(data)

	view, ok := bphys_view_parse(data)
	testing.expect(t, ok, "bphys parses")
	if !ok do return
	defer bphys_view_destroy(&view)

	testing.expect_value(t, view.header.skeleton_hash, u64(0x123456789ABCDEF0))
	testing.expect_value(t, len(view.bodies), 2)
	testing.expect_value(t, len(view.shapes), 2)
	testing.expect_value(t, len(view.constraints), 1)
	testing.expect_value(t, len(view.profiles), 1)
	testing.expect_value(t, bphys_body_name(&view, 0), "root")
	testing.expect_value(t, bphys_body_name(&view, 1), "hand")
	testing.expect_value(t, bphys_import_source(&view), "hero.gltf")
	testing.expect_value(t, bphys_profile_name(&view, 0), "Default")
	testing.expect(t, bphys_has_hitboxes(&view))
	testing.expect(t, bphys_skeleton_matches(&view, 0x123456789ABCDEF0))
	testing.expect(t, !bphys_skeleton_matches(&view, 7))

	shapes := bphys_body_shapes(&view, 1)
	testing.expect_value(t, len(shapes), 1)
	if len(shapes) == 1 {
		testing.expect_value(t, shapes[0].type, BPHYS_SHAPE_SPHERE)
		testing.expect(t, bphys_shape_is_query_only(shapes[0]))
		testing.expect_value(t, shapes[0].flags, BPHYS_SHAPE_FLAG_QUERY_ONLY)
	}

	hand_points := bphys_shape_points(&view, shapes[0])
	testing.expect_value(t, len(hand_points), 1)
	if len(hand_points) == 1 do testing.expect_value(t, hand_points[0], [3]f32{0.25, 0.5, -0.25})

	c := view.constraints[0]
	testing.expect_value(t, c.joint_type, BPHYS_JOINT_HINGE)
	testing.expect_value(t, c.lower_limit, f32(-0.5))
	testing.expect_value(t, c.upper_limit, f32(0.75))
	testing.expect_value(t, c.motor_speed, f32(2))
	testing.expect_value(t, c.max_motor_force, f32(10))
	testing.expect_value(t, c.spring_hertz, f32(4))
	testing.expect_value(t, c.spring_damping_ratio, f32(0.6))
	testing.expect_value(t, c.break_force, f32(100))
	testing.expect_value(t, c.break_torque, f32(50))
}

@(test)
bphys_rejects_malformed_sections :: proc(t: ^testing.T) {
	data := bphys_test_bytes()
	testing.expect(t, data != nil)
	if data == nil do return
	defer delete(data)

	// Wrong magic.
	bad_magic := make([]u8, len(data))
	defer delete(bad_magic)
	copy(bad_magic, data)
	bad_magic[0] = 'X'
	_, ok := bphys_view_parse(bad_magic)
	testing.expect(t, !ok)

	// Out-of-range body shape span.
	header := BPHYS_Header {
		skeleton_hash = 1,
		body_count    = 1,
		shape_count   = 0,
	}
	body := BPHYS_Body{shape_offset = 0, shape_count = 2}
	sections := []Container_Section_Data {
		{id = BPHYS_SECTION_STRINGS, data = []u8{0}},
		{id = BPHYS_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = BPHYS_SECTION_BODIES, data = mem.slice_to_bytes(([]BPHYS_Body{body})[:])},
	}
	bad_bytes, encoded := container_encode(BPHYS_MAGIC, BPHYS_VERSION, 0, sections)
	testing.expect(t, encoded)
	if encoded {
		defer delete(bad_bytes)
		_, bad_ok := bphys_view_parse(bad_bytes)
		testing.expect(t, !bad_ok)
	}

	// Constraint referencing a missing body rejects.
	header2 := BPHYS_Header {
		skeleton_hash    = 1,
		body_count       = 1,
		constraint_count = 1,
	}
	body2 := BPHYS_Body{}
	constraint := BPHYS_Constraint{body_a = 0, body_b = 1}
	sections2 := []Container_Section_Data {
		{id = BPHYS_SECTION_STRINGS, data = []u8{0}},
		{id = BPHYS_SECTION_HEADER, data = mem.ptr_to_bytes(&header2)},
		{id = BPHYS_SECTION_BODIES, data = mem.slice_to_bytes(([]BPHYS_Body{body2})[:])},
		{id = BPHYS_SECTION_CONSTRAINTS, data = mem.slice_to_bytes(([]BPHYS_Constraint{constraint})[:])},
	}
	bad2, encoded2 := container_encode(BPHYS_MAGIC, BPHYS_VERSION, 0, sections2)
	testing.expect(t, encoded2)
	if encoded2 {
		defer delete(bad2)
		_, bad2_ok := bphys_view_parse(bad2)
		testing.expect(t, !bad2_ok)
	}
}
