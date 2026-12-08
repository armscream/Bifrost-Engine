// Engine/src/Shared/Asset_Formats/container_test.odin
//
// The shared container writer is now the only envelope writer for cook output
// and the editor sidecars, so its table/payload agreement is worth a direct
// round trip.
package asset_formats

import "core:testing"

@(test)
container_writer_round_trips_sections :: proc(t: ^testing.T) {
	string_payload := []u8{0, 'a', 'b', 0}
	empty: []u8
	body := []u8{1, 2, 3, 4, 5, 6, 7}

	data, ok := container_encode(
		[4]u8{'T', 'E', 'S', 'T'},
		0x01000000,
		0x2,
		[]Container_Section_Data {
			{id = 7, data = string_payload},
			{id = 8, data = empty},
			{id = 9, data = body},
		},
	)
	testing.expect(t, ok, "encode should succeed")
	if !ok do return
	defer delete(data)

	container, parsed := container_parse(data, [4]u8{'T', 'E', 'S', 'T'})
	testing.expect(t, parsed, "the written envelope should parse")
	if !parsed do return
	defer container_destroy(&container)

	testing.expect_value(t, container.header.section_count, u16(3))
	testing.expect_value(t, container.header.flags, u32(0x2))

	got_strings := container_section(&container, 7)
	testing.expect_value(t, len(got_strings), len(string_payload))
	for b, i in string_payload do testing.expect_value(t, got_strings[i], b)

	testing.expect_value(t, len(container_section(&container, 8)), 0)

	got_body := container_section(&container, 9)
	testing.expect_value(t, len(got_body), len(body))
	for b, i in body do testing.expect_value(t, got_body[i], b)
}
