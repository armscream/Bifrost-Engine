// Engine/src/Shared/Asset_Formats/socket.odin
//
// Authored socket records and the container/string helpers shared by `.bSK`
// (skeletal) and `.bmesh`/`.bSKM` (static) files.
//
// A socket is a named local transform attached to a joint (or the mesh root).
// Sockets live in additive SOCKETS sections and never participate in
// `skeleton_id`, so adding or removing one never invalidates clips.

package asset_formats

import "base:runtime"

// ASSET_SOCKET_ROOT marks a socket parented to the mesh/model root instead of
// a joint index.
ASSET_SOCKET_ROOT :: u32(0xFFFFFFFF)

// Asset_Socket is one authored socket record. `name_offset` indexes the owning
// file's STRINGS table; `parent` is a joint index or ASSET_SOCKET_ROOT.
// `rotation` is a quaternion in xyzw order.
Asset_Socket :: struct #packed {
	name_offset: u32,
	parent:      u32,
	position:    [3]f32,
	rotation:    [4]f32,
	scale:       [3]f32,
}

asset_socket_name :: #force_inline proc(strings_table: []u8, socket: Asset_Socket) -> string {
	return string_at(strings_table, socket.name_offset)
}

// Asset_Container_Replacement describes one section edit handed to
// asset_container_rewrite. `remove` drops the section; otherwise `data`
// replaces it or is appended when the section is new.
Asset_Container_Replacement :: struct {
	id:     u32,
	data:   []u8,
	remove: bool,
}

// asset_container_rewrite re-encodes an existing container with section
// replacements while preserving its original version, flags and every
// untouched section byte-for-byte. The caller owns the returned buffer.
asset_container_rewrite :: proc(
	data: []u8,
	magic: [4]u8,
	replacements: []Asset_Container_Replacement,
	allocator := context.allocator,
) -> (out: []u8, ok: bool) {
	container, parsed := container_parse(data, magic, context.temp_allocator)
	if !parsed do return nil, false
	defer container_destroy(&container, context.temp_allocator)

	handled := make([]bool, len(replacements), context.temp_allocator)
	defer delete(handled, context.temp_allocator)

	sections := make([dynamic]Container_Section_Data, 0, len(container.sections) + len(replacements), context.temp_allocator)
	defer delete(sections)

	for section in container.sections {
		matched := -1
		for replacement, ri in replacements {
			if replacement.id == section.id {
				matched = ri
				break
			}
		}
		if matched >= 0 && !handled[matched] {
			handled[matched] = true
			if replacements[matched].remove do continue
			append(&sections, Container_Section_Data {
				id   = section.id,
				data = replacements[matched].data,
			})
			continue
		}
		append(&sections, Container_Section_Data{id = section.id, data = section.data})
	}
	for replacement, ri in replacements {
		if handled[ri] || replacement.remove do continue
		append(&sections, Container_Section_Data{id = replacement.id, data = replacement.data})
	}

	return container_encode(
		container.header.magic,
		container.header.version,
		container.header.flags,
		sections[:],
		allocator,
	)
}

// Asset_String_Table is an owned, append-only STRINGS payload used when an
// editor rewrites a cooked file's socket names. Existing offsets stay valid
// because bytes are only appended.
Asset_String_Table :: struct {
	bytes:     [dynamic]u8,
	allocator: runtime.Allocator,
}

asset_string_table_init :: proc(
	table: ^Asset_String_Table,
	existing: []u8,
	allocator := context.allocator,
) {
	if table == nil do return
	table.allocator = allocator
	table.bytes = make([dynamic]u8, 0, len(existing) + 64, allocator)
	if len(existing) == 0 {
		// Offset 0 always resolves to the empty string.
		append(&table.bytes, 0)
		return
	}
	append(&table.bytes, ..existing)
	if table.bytes[len(table.bytes) - 1] != 0 do append(&table.bytes, 0)
}

asset_string_table_destroy :: proc(table: ^Asset_String_Table) {
	if table == nil do return
	delete(table.bytes)
	table^ = {}
}

asset_string_table_add :: proc(table: ^Asset_String_Table, text: string) -> u32 {
	if table == nil || len(text) == 0 do return 0
	if len(table.bytes) == 0 {
		append(&table.bytes, 0)
	} else if table.bytes[len(table.bytes) - 1] != 0 {
		append(&table.bytes, 0)
	}
	offset := u32(len(table.bytes))
	append(&table.bytes, text)
	append(&table.bytes, 0)
	return offset
}
