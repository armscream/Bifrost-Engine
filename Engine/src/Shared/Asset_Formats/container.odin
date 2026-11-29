// Engine/src/Shared/Asset_Formats/container.odin
//
// Shared container parsing for Bifrost cooked asset files.
//
// Every cooked format (.bmesh / .bmat / .btex / .bmodel) uses the same
// on-disk envelope:
//
//   File_Header { magic: [4]u8, version: u32, flags: u32,
//                 section_count: u16, reserved: u16 }
//   Section_Header[section_count] { id: u32, length: u32, flags: u32 }
//   payloads, in section-table order, contiguously after the table
//
// Readers skip unknown section ids, so additive format changes do not
// need a version bump. The tools keep only writers; both the asset
// converter and the runtime loader share these definitions.

package asset_formats

import "base:runtime"

File_Header :: struct #packed {
	magic:         [4]u8,
	version:       u32,
	flags:         u32,
	section_count: u16,
	reserved:      u16,
}

Section_Header :: struct #packed {
	id:     u32,
	length: u32,
	flags:  u32,
}

Section :: struct {
	id:   u32,
	data: []u8, // slice into the source bytes
}

Container :: struct {
	header:   File_Header,
	sections: []Section, // owned by the container; free with container_destroy
}

CONTAINER_MAX_SECTIONS :: 4096

// container_version_major returns the major byte of a packed version.
container_version_major :: #force_inline proc(version: u32) -> u32 {
	return version >> 24
}

// container_parse validates the envelope and slices out every section.
// `data` must outlive the returned container (the section slices point
// into it). Returns false on a short/truncated file or a bad magic.
container_parse :: proc(
	data: []u8,
	expected_magic: [4]u8,
	allocator := context.allocator,
) -> (container: Container, ok: bool) {
	if len(data) < size_of(File_Header) do return {}, false

	header: File_Header
	runtime.mem_copy(&header, raw_data(data), size_of(File_Header))
	if header.magic != expected_magic do return {}, false
	if header.section_count > CONTAINER_MAX_SECTIONS do return {}, false

	table_start := size_of(File_Header)
	table_end := table_start + int(header.section_count) * size_of(Section_Header)
	if table_end > len(data) do return {}, false

	container.header = header
	container.sections = make([]Section, int(header.section_count), allocator)

	payload_cursor := table_end
	for i in 0 ..< int(header.section_count) {
		sh: Section_Header
		off := table_start + i * size_of(Section_Header)
		runtime.mem_copy(&sh, raw_data(data[off:]), size_of(Section_Header))

		length := int(sh.length)
		if payload_cursor + length > len(data) {
			container_destroy(&container)
			return {}, false
		}
		container.sections[i] = Section {
			id   = sh.id,
			data = data[payload_cursor:payload_cursor + length],
		}
		payload_cursor += length
	}
	return container, true
}

container_destroy :: proc(container: ^Container, allocator := context.allocator) {
	if container == nil do return
	if container.sections != nil do delete(container.sections, allocator)
	container^ = {}
}

// container_section returns the payload for `id`, or nil when absent.
container_section :: proc(container: ^Container, id: u32) -> []u8 {
	if container == nil do return nil
	for section in container.sections {
		if section.id == id do return section.data
	}
	return nil
}

// read_struct copies `size_of(T)` bytes at `offset` into `out`. Returns
// false when the range is out of bounds. Used instead of pointer casts so a
// truncated file can never produce an out-of-bounds read.
read_struct :: proc(data: []u8, offset: int, out: ^$T) -> bool {
	if out == nil do return false
	if offset < 0 || offset + size_of(T) > len(data) do return false
	runtime.mem_copy(out, raw_data(data[offset:]), size_of(T))
	return true
}

// read_struct_at copies a packed struct starting at the head of `data`.
read_struct_at :: proc(data: []u8, out: ^$T) -> bool {
	return read_struct(data, 0, out)
}

// string_at returns the NUL-terminated string at `offset` inside a string
// table. Offset 0 is the empty string in every writer. Never escapes the
// table.
string_at :: proc(table: []u8, offset: u32) -> string {
	if len(table) == 0 do return ""
	start := int(offset)
	if start < 0 || start >= len(table) do return ""
	end := start
	for end < len(table) && table[end] != 0 do end += 1
	return string(table[start:end])
}
