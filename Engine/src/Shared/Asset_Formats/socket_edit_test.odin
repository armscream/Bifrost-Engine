// Engine/src/Shared/Asset_Formats/socket_edit_test.odin
//
// Authored sockets live in additive sections and are written by the editor's
// container rewriter. These tests pin the section round trips, malformed
// section rejection and the byte-preserving rewrite used when saving.
package asset_formats

import "core:mem"
import "core:testing"

@(test)
bsk_sockets_round_trip_and_lookup :: proc(t: ^testing.T) {
	// "" | "Root" | "Hand" | "hand_socket" | "root_socket"
	strings := []u8{
		0,
		'R', 'o', 'o', 't', 0,
		'H', 'a', 'n', 'd', 0,
		'h', 'a', 'n', 'd', '_', 's', 'o', 'c', 'k', 'e', 't', 0,
		'r', 'o', 'o', 't', '_', 's', 'o', 'c', 'k', 'e', 't', 0,
	}
	header := BSK_Header {
		skeleton_id = 42,
		name_offset = 1,
		joint_count = 2,
		flags       = BSK_FLAG_LITTLE_ENDIAN,
	}
	joints := [2]BSK_Joint {{parent = BSK_JOINT_ROOT}, {parent = 0}}
	locals := [2]BSK_Transform {
		{rotation = {0, 0, 0, 1}, scale = {1, 1, 1}},
		{rotation = {0, 0, 0, 1}, scale = {1, 1, 1}},
	}
	binds := [2]BSK_Mat4 {{m = MAT4_IDENTITY_LOCAL}, {m = MAT4_IDENTITY_LOCAL}}
	name_offsets := [2]u32{1, 6}
	sockets := [2]Asset_Socket {
		{
			name_offset = 11,
			parent      = 1,
			position    = {1, 2, 3},
			rotation    = {0, 0, 0, 1},
			scale       = {1, 1, 1},
		},
		{
			name_offset = 23,
			parent      = ASSET_SOCKET_ROOT,
			position    = {4, 5, 6},
			rotation    = {0, 0, 0, 1},
			scale       = {2, 2, 2},
		},
	}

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
			{id = BSK_SECTION_SOCKETS, data = mem.slice_to_bytes(sockets[:])},
		},
	)
	if !testing.expect(t, ok, "encode should succeed") do return
	defer delete(data)

	view, parsed := bsk_view_parse(data)
	if !testing.expect(t, parsed, "skeleton with sockets should parse") do return
	defer bsk_view_destroy(&view)

	testing.expect_value(t, len(view.sockets), 2)
	testing.expect_value(t, bsk_socket_name(&view, 0), "hand_socket")
	testing.expect_value(t, bsk_socket_name(&view, 1), "root_socket")
	testing.expect_value(t, bsk_find_socket(&view, "hand_socket"), 0)
	testing.expect_value(t, bsk_find_socket(&view, "root_socket"), 1)
	testing.expect_value(t, bsk_find_socket(&view, "missing"), -1)
	testing.expect_value(t, view.sockets[0].parent, u32(1))
	testing.expect_value(t, view.sockets[1].parent, ASSET_SOCKET_ROOT)
	testing.expect_value(t, view.sockets[0].position, [3]f32{1, 2, 3})
	testing.expect_value(t, view.sockets[1].scale, [3]f32{2, 2, 2})
	testing.expect_value(t, view.header.skeleton_id, u64(42))
}

@(test)
bmesh_sockets_round_trip_and_lookup :: proc(t: ^testing.T) {
	// "" | "Root" | "Door" | "arm_l"
	strings := []u8{
		0,
		'R', 'o', 'o', 't', 0,
		'D', 'o', 'o', 'r', 0,
		'a', 'r', 'm', '_', 'l', 0,
	}
	info := BMESH_Header_Info{vertex_count = 3, triangle_count = 1, num_submeshes = 1}
	sockets := [2]Asset_Socket {
		{
			name_offset = 6,
			parent      = ASSET_SOCKET_ROOT,
			position    = {1, 2, 3},
			rotation    = {0, 0, 0, 1},
			scale       = {1, 1, 1},
		},
		{
			name_offset = 11,
			parent      = ASSET_SOCKET_ROOT,
			position    = {-1, -2, -3},
			rotation    = {0, 0, 0, 1},
			scale       = {1, 1, 1},
		},
	}

	data, ok := container_encode(
		BMESH_MAGIC,
		BMESH_VERSION,
		BMESH_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BMESH_SECTION_STRINGS, data = strings},
			{id = BMESH_SECTION_HEADER_INFO, data = mem.ptr_to_bytes(&info)},
			{id = BMESH_SECTION_GPU_POSITIONS, data = []u8{1}},
			{id = BMESH_SECTION_GPU_ATTRIBUTES, data = []u8{1}},
			{id = BMESH_SECTION_SOCKETS, data = mem.slice_to_bytes(sockets[:])},
		},
	)
	if !testing.expect(t, ok, "encode should succeed") do return
	defer delete(data)

	view, parsed := bmesh_view_parse(data)
	if !testing.expect(t, parsed, "mesh with sockets should parse") do return
	defer bmesh_view_destroy(&view)

	testing.expect_value(t, len(view.sockets), 2)
	testing.expect_value(t, bmesh_socket_name(&view, 0), "Door")
	testing.expect_value(t, bmesh_socket_name(&view, 1), "arm_l")
	testing.expect_value(t, view.sockets[0].position, [3]f32{1, 2, 3})
	testing.expect_value(t, view.sockets[1].position, [3]f32{-1, -2, -3})
}

@(test)
socket_sections_reject_malformed_payloads :: proc(t: ^testing.T) {
	header := BSK_Header{skeleton_id = 7, joint_count = 0, flags = BSK_FLAG_LITTLE_ENDIAN}
	bad_bsk, ok := container_encode(
		BSK_MAGIC,
		BSK_VERSION,
		BSK_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BSK_SECTION_STRINGS, data = []u8{0}},
			{id = BSK_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
			{id = BSK_SECTION_SOCKETS, data = []u8{1, 2, 3}},
		},
	)
	if testing.expect(t, ok) {
		defer delete(bad_bsk)
		_, parsed := bsk_view_parse(bad_bsk)
		testing.expect(t, !parsed, "truncated socket record is rejected")
	}

	info := BMESH_Header_Info{}
	bad_bmesh, ok2 := container_encode(
		BMESH_MAGIC,
		BMESH_VERSION,
		BMESH_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BMESH_SECTION_STRINGS, data = []u8{0}},
			{id = BMESH_SECTION_HEADER_INFO, data = mem.ptr_to_bytes(&info)},
			{id = BMESH_SECTION_GPU_POSITIONS, data = []u8{1}},
			{id = BMESH_SECTION_GPU_ATTRIBUTES, data = []u8{1}},
			{id = BMESH_SECTION_SOCKETS, data = []u8{1, 2, 3}},
		},
	)
	if testing.expect(t, ok2) {
		defer delete(bad_bmesh)
		_, parsed := bmesh_view_parse(bad_bmesh)
		testing.expect(t, !parsed, "truncated mesh socket record is rejected")
	}
}

@(test)
asset_container_rewrite_replaces_adds_and_removes_sections :: proc(t: ^testing.T) {
	header := BSK_Header{skeleton_id = 123, joint_count = 0, flags = BSK_FLAG_LITTLE_ENDIAN}
	untouched := []u8{9, 8, 7, 6}
	original, ok := container_encode(
		BSK_MAGIC,
		BSK_VERSION,
		BSK_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BSK_SECTION_STRINGS, data = []u8{0, 'O', 'l', 'd', 0}},
			{id = BSK_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
			{id = 77, data = untouched},
		},
	)
	if !testing.expect(t, ok, "encode should succeed") do return
	defer delete(original)

	new_strings := []u8{0, 'N', 'e', 'w', 0}
	new_sockets := [1]Asset_Socket {
		{
			name_offset = 1,
			parent      = ASSET_SOCKET_ROOT,
			position    = {7, 8, 9},
			rotation    = {0, 0, 0, 1},
			scale       = {1, 1, 1},
		},
	}
	rewritten, ok2 := asset_container_rewrite(
		original,
		BSK_MAGIC,
		[]Asset_Container_Replacement {
			{id = BSK_SECTION_STRINGS, data = new_strings},
			{id = BSK_SECTION_SOCKETS, data = mem.slice_to_bytes(new_sockets[:])},
		},
	)
	if !testing.expect(t, ok2, "rewrite should succeed") do return
	defer delete(rewritten)

	view, parsed := bsk_view_parse(rewritten)
	if !testing.expect(t, parsed, "rewritten skeleton should parse") do return
	defer bsk_view_destroy(&view)
	testing.expect_value(t, view.header.skeleton_id, u64(123))
	testing.expect_value(t, len(view.sockets), 1)
	testing.expect_value(t, bsk_socket_name(&view, 0), "New")
	testing.expect_value(t, view.sockets[0].position, [3]f32{7, 8, 9})
	testing.expect_value(t, container_version_major(view.container.header.version), BSK_VERSION_MAJOR)
	testing.expect_value(t, view.container.header.flags, BSK_FLAG_LITTLE_ENDIAN)
	kept := container_section(&view.container, 77)
	testing.expect_value(t, len(kept), len(untouched))
	for b, i in untouched do testing.expect_value(t, kept[i], b)

	removed, ok3 := asset_container_rewrite(
		rewritten,
		BSK_MAGIC,
		[]Asset_Container_Replacement {
			{id = BSK_SECTION_SOCKETS, remove = true},
		},
	)
	if !testing.expect(t, ok3, "socket removal rewrite should succeed") do return
	defer delete(removed)
	view2, parsed2 := bsk_view_parse(removed)
	if !testing.expect(t, parsed2) do return
	defer bsk_view_destroy(&view2)
	testing.expect_value(t, len(view2.sockets), 0)
	testing.expect_value(t, view2.header.skeleton_id, u64(123))
	kept2 := container_section(&view2.container, 77)
	testing.expect_value(t, len(kept2), len(untouched))
	for b, i in untouched do testing.expect_value(t, kept2[i], b)
}

@(test)
asset_string_table_appends_preserving_existing_offsets :: proc(t: ^testing.T) {
	existing := []u8{0, 'A', 0}
	table: Asset_String_Table
	asset_string_table_init(&table, existing)
	defer asset_string_table_destroy(&table)

	testing.expect_value(t, string_at(table.bytes[:], 1), "A")
	added := asset_string_table_add(&table, "B")
	testing.expect(t, added > 0, "appended string gets a non-zero offset")
	testing.expect_value(t, string_at(table.bytes[:], 1), "A")
	testing.expect_value(t, string_at(table.bytes[:], added), "B")
	testing.expect_value(t, asset_string_table_add(&table, ""), u32(0))
}
