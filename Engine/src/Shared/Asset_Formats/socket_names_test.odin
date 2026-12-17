// Engine/src/Shared/Asset_Formats/socket_names_test.odin
//
// Socket names ride in additive sections (.bSK JOINT_NAMES, .bmodel NODES), so a
// round trip pins the offsets and the lookup helpers. A reader that predates the
// section must simply see no names.
package asset_formats

import "core:mem"
import "core:testing"

@(test)
bmodel_nodes_round_trip_names :: proc(t: ^testing.T) {
	// "" | "Root" | "hand_socket"
	strings := []u8{0, 'R', 'o', 'o', 't', 0, 'h', 'a', 'n', 'd', '_', 's', 'o', 'c', 'k', 'e', 't', 0}
	header := BMODEL_Header{model_count = 0, mesh_count = 0}
	nodes := [2]BMODEL_Node {
		{name_offset = 1, parent = BMODEL_NODE_ROOT, position = {1, 2, 3}, rotation = {0, 0, 0, 1}, scale = {1, 1, 1}},
		{name_offset = 6, parent = 0, position = {4, 5, 6}, rotation = {0, 0, 0, 1}, scale = {1, 1, 1}},
	}

	data, ok := container_encode(
		BMODEL_MAGIC,
		BMODEL_VERSION,
		BMODEL_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BMODEL_SECTION_STRINGS, data = strings},
			{id = BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
			{id = BMODEL_SECTION_NODES, data = mem.slice_to_bytes(nodes[:])},
		},
	)
	testing.expect(t, ok, "encode should succeed")
	if !ok do return
	defer delete(data)

	view, parsed := bmodel_view_parse(data)
	testing.expect(t, parsed, "the model with nodes should parse")
	if !parsed do return
	defer bmodel_view_destroy(&view)

	testing.expect_value(t, len(view.nodes), 2)
	testing.expect_value(t, bmodel_node_name(&view, 0), "Root")
	testing.expect_value(t, bmodel_node_name(&view, 1), "hand_socket")
	testing.expect_value(t, bmodel_find_node(&view, "hand_socket"), 1)
	testing.expect_value(t, bmodel_find_node(&view, "missing"), -1)
	testing.expect_value(t, view.nodes[1].parent, u32(0))
}

@(test)
bmodel_without_nodes_has_no_sockets :: proc(t: ^testing.T) {
	header := BMODEL_Header{model_count = 0, mesh_count = 0}
	data, ok := container_encode(
		BMODEL_MAGIC,
		BMODEL_VERSION,
		BMODEL_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BMODEL_SECTION_STRINGS, data = []u8{0}},
			{id = BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		},
	)
	testing.expect(t, ok)
	if !ok do return
	defer delete(data)

	view, parsed := bmodel_view_parse(data)
	testing.expect(t, parsed)
	if !parsed do return
	defer bmodel_view_destroy(&view)
	testing.expect_value(t, len(view.nodes), 0)
	testing.expect_value(t, bmodel_node_name(&view, 0), "")
}

@(test)
bmodel_provenance_round_trip :: proc(t: ^testing.T) {
	// "" | "BF_Foliage" | "0.1.0" | "trunk"
	strings := []u8{
		0,
		'B', 'F', '_', 'F', 'o', 'l', 'i', 'a', 'g', 'e', 0,
		'0', '.', '1', '.', '0', 0,
		't', 'r', 'u', 'n', 'k', 0,
	}
	header := BMODEL_Header{model_count = 0, mesh_count = 0}
	provenance := BMODEL_Provenance{
		tool_offset         = 1,
		tool_version_offset = 12,
		part_offset         = 18,
		generator_version   = 3,
		schema_version      = 2,
		seed                = 0xDEAD_BEEF,
		parameters_hash     = 0x1122_3344_5566_7788,
		source_id_lo        = 7,
		source_id_hi        = 9,
	}
	data, ok := container_encode(
		BMODEL_MAGIC,
		BMODEL_VERSION,
		BMODEL_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BMODEL_SECTION_STRINGS, data = strings},
			{id = BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
			{id = BMODEL_SECTION_PROVENANCE, data = mem.ptr_to_bytes(&provenance)},
		},
	)
	testing.expect(t, ok)
	if !ok do return
	defer delete(data)

	view, parsed := bmodel_view_parse(data)
	testing.expect(t, parsed)
	if !parsed do return
	defer bmodel_view_destroy(&view)
	testing.expect(t, view.has_provenance)
	testing.expect_value(t, bmodel_provenance_tool(&view), "BF_Foliage")
	testing.expect_value(t, bmodel_provenance_tool_version(&view), "0.1.0")
	testing.expect_value(t, bmodel_provenance_part(&view), "trunk")
	got, found := bmodel_provenance(&view)
	testing.expect(t, found)
	testing.expect_value(t, got.generator_version, u32(3))
	testing.expect_value(t, got.schema_version, u32(2))
	testing.expect_value(t, got.seed, u64(0xDEAD_BEEF))
	testing.expect_value(t, got.parameters_hash, u64(0x1122_3344_5566_7788))
	testing.expect_value(t, got.source_id_lo, u64(7))
	testing.expect_value(t, got.source_id_hi, u64(9))
}

@(test)
bmodel_without_provenance_has_none :: proc(t: ^testing.T) {
	header := BMODEL_Header{model_count = 0, mesh_count = 0}
	data, ok := container_encode(
		BMODEL_MAGIC,
		BMODEL_VERSION,
		BMODEL_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BMODEL_SECTION_STRINGS, data = []u8{0}},
			{id = BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		},
	)
	testing.expect(t, ok)
	if !ok do return
	defer delete(data)

	view, parsed := bmodel_view_parse(data)
	testing.expect(t, parsed)
	if !parsed do return
	defer bmodel_view_destroy(&view)
	_, found := bmodel_provenance(&view)
	testing.expect(t, !found)
	testing.expect_value(t, bmodel_provenance_tool(&view), "")
	testing.expect_value(t, bmodel_provenance_part(&view), "")
}

@(test)
bsk_joint_names_round_trip :: proc(t: ^testing.T) {
	// "" | "Skel" | "Hip" | "Hand" | "OldHip" | "OldHand"
	strings := []u8{
		0,
		'S', 'k', 'e', 'l', 0,
		'H', 'i', 'p', 0,
		'H', 'a', 'n', 'd', 0,
		'O', 'l', 'd', 'H', 'i', 'p', 0,
		'O', 'l', 'd', 'H', 'a', 'n', 'd', 0,
	}
	header := BSK_Header {
		skeleton_id = 42,
		name_offset = 1,
		joint_count = 2,
		flags       = BSK_FLAG_LITTLE_ENDIAN,
	}
	joints := [2]BSK_Joint {
		{parent = BSK_JOINT_ROOT},
		{parent = 0},
	}
	locals := [2]BSK_Transform {
		{rotation = {0, 0, 0, 1}, scale = {1, 1, 1}},
		{rotation = {0, 0, 0, 1}, scale = {1, 1, 1}},
	}
	binds := [2]BSK_Mat4 {
		{m = MAT4_IDENTITY_LOCAL},
		{m = MAT4_IDENTITY_LOCAL},
	}
	name_offsets := [2]u32{6, 10}
	alias_offsets := [2]u32{15, 22}

	data, ok := container_encode(
		BSK_MAGIC,
		BSK_VERSION,
		BSK_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BSK_SECTION_STRINGS, data = strings},
			{id = BSK_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
			{id = BSK_SECTION_JOINTS, data = mem.slice_to_bytes(joints[:])},
			{id = BSK_SECTION_LOCAL, data = mem.slice_to_bytes(locals[:])},
			{id = BSK_SECTION_INVERSE_BIND, data = mem.slice_to_bytes(binds[:])},
			{id = BSK_SECTION_JOINT_NAMES, data = mem.slice_to_bytes(name_offsets[:])},
			{id = BSK_SECTION_JOINT_ALIASES, data = mem.slice_to_bytes(alias_offsets[:])},
		},
	)
	testing.expect(t, ok, "encode should succeed")
	if !ok do return
	defer delete(data)

	view, parsed := bsk_view_parse(data)
	testing.expect(t, parsed, "the rig with joint names should parse")
	if !parsed do return
	defer bsk_view_destroy(&view)

	testing.expect_value(t, len(view.joint_name_offsets), 2)
	testing.expect_value(t, bsk_joint_name(&view, 0), "Hip")
	testing.expect_value(t, bsk_joint_name(&view, 1), "Hand")
	testing.expect_value(t, bsk_find_joint(&view, "Hand"), 1)
	testing.expect_value(t, bsk_find_joint(&view, "missing"), -1)
	testing.expect_value(t, len(view.joint_alias_offsets), 2)
	testing.expect_value(t, bsk_joint_alias(&view, 0), "OldHip")
	testing.expect_value(t, bsk_joint_alias(&view, 1), "OldHand")
}

@(test)
bsk_without_aliases_has_no_aliases :: proc(t: ^testing.T) {
	strings := []u8{0, 'H', 'i', 'p', 0}
	header := BSK_Header {
		skeleton_id = 7,
		name_offset = 0,
		joint_count = 1,
		flags       = BSK_FLAG_LITTLE_ENDIAN,
	}
	joints := [1]BSK_Joint{{parent = BSK_JOINT_ROOT}}
	locals := [1]BSK_Transform{{rotation = {0, 0, 0, 1}, scale = {1, 1, 1}}}
	binds := [1]BSK_Mat4{{m = MAT4_IDENTITY_LOCAL}}
	name_offsets := [1]u32{1}

	data, ok := container_encode(
		BSK_MAGIC,
		BSK_VERSION,
		BSK_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BSK_SECTION_STRINGS, data = strings},
			{id = BSK_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
			{id = BSK_SECTION_JOINTS, data = mem.slice_to_bytes(joints[:])},
			{id = BSK_SECTION_LOCAL, data = mem.slice_to_bytes(locals[:])},
			{id = BSK_SECTION_INVERSE_BIND, data = mem.slice_to_bytes(binds[:])},
			{id = BSK_SECTION_JOINT_NAMES, data = mem.slice_to_bytes(name_offsets[:])},
		},
	)
	testing.expect(t, ok, "encode should succeed")
	if !ok do return
	defer delete(data)

	view, parsed := bsk_view_parse(data)
	testing.expect(t, parsed, "the rig without aliases should parse")
	if !parsed do return
	defer bsk_view_destroy(&view)
	testing.expect_value(t, len(view.joint_alias_offsets), 0)
	testing.expect_value(t, bsk_joint_alias(&view, 0), "")
}

// MAT4_IDENTITY_LOCAL keeps the test self-contained (the shared MAT4 is in
// BF_Math, which the format package does not import).
MAT4_IDENTITY_LOCAL :: [16]f32{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}
