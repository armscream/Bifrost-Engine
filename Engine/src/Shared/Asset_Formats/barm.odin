// Engine/src/Shared/Asset_Formats/barm.odin
//
// .barm (Bifrost Armature) on-disk format + reader/writer.
//
// An armature is a named skeleton identity plus a bone rename map. It is a
// standalone data asset: a model imported with an armature bound to it is
// validated against the stored skeleton_id (hierarchy + rest pose, excluding
// names) and its joints are renamed before the .bSK is written. Joint order is
// unchanged, so clips and skin indices stay valid.
//
// Sections:
//   1 STRINGS  shared string table (armature name, rename sources and targets)
//   2 HEADER   BARM_Header
//   3 RENAMES  BARM_Rename[rename_count], source -> target joint name pairs

package asset_formats

import "base:runtime"
import "core:mem"
import "core:strings"

BARM_MAGIC :: [4]u8{'B', 'A', 'R', 'M'}

BARM_VERSION_MAJOR :: u32(1)
BARM_VERSION_MINOR :: u32(1)
BARM_VERSION_PATCH :: u32(0)

BARM_VERSION :: u32(
	(BARM_VERSION_MAJOR << 24) |
	(BARM_VERSION_MINOR << 16) |
	(BARM_VERSION_PATCH << 0),
)

BARM_FLAG_NONE          :: u32(0)
BARM_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BARM_SECTION_NONE    :: u32(0)
BARM_SECTION_STRINGS :: u32(1)
BARM_SECTION_HEADER  :: u32(2)
BARM_SECTION_RENAMES :: u32(3)

BARM_Header :: struct #packed {
	skeleton_id:  u64,
	name_offset:  u32,
	joint_count:  u32,
	rename_count: u32,
	flags:        u32,
}

BARM_Rename :: struct #packed {
	source_offset: u32,
	target_offset: u32,
}

Barm_View :: struct {
	container: Container,
	header:    BARM_Header,
	strings:   []u8,
	renames:   []BARM_Rename,
	allocator: runtime.Allocator,
}

barm_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Barm_View, ok: bool) {
	container, parsed := container_parse(data, BARM_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BARM_VERSION_MAJOR {
		barm_view_destroy(&view)
		return {}, false
	}
	if !read_struct_at(container_section(&container, BARM_SECTION_HEADER), &view.header) {
		barm_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BARM_SECTION_STRINGS)
	rename_bytes := container_section(&container, BARM_SECTION_RENAMES)
	if len(rename_bytes) % size_of(BARM_Rename) != 0 {
		barm_view_destroy(&view)
		return {}, false
	}
	count := len(rename_bytes) / size_of(BARM_Rename)
	if count != int(view.header.rename_count) {
		barm_view_destroy(&view)
		return {}, false
	}
	if count > 0 {
		view.renames = make([]BARM_Rename, count, allocator)
		runtime.mem_copy(raw_data(view.renames), raw_data(rename_bytes), len(rename_bytes))
	}
	return view, true
}

barm_view_destroy :: proc(view: ^Barm_View) {
	if view == nil do return
	if view.renames != nil do delete(view.renames, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

barm_name :: #force_inline proc(view: ^Barm_View) -> string {
	return string_at(view.strings, view.header.name_offset)
}

barm_skeleton_id :: #force_inline proc(view: ^Barm_View) -> u64 {
	return view.header.skeleton_id
}

barm_rename_source :: #force_inline proc(view: ^Barm_View, index: int) -> string {
	if view == nil || index < 0 || index >= len(view.renames) do return ""
	return string_at(view.strings, view.renames[index].source_offset)
}

barm_rename_target :: #force_inline proc(view: ^Barm_View, index: int) -> string {
	if view == nil || index < 0 || index >= len(view.renames) do return ""
	return string_at(view.strings, view.renames[index].target_offset)
}

barm_rename_lookup :: proc(view: ^Barm_View, source: string) -> (target: string, found: bool) {
	if view == nil || len(source) == 0 do return "", false
	for _, index in view.renames {
		if barm_rename_source(view, index) == source do return barm_rename_target(view, index), true
	}
	return "", false
}

// barm_strip_prefix_name removes `prefix` from `name` when present. An empty
// prefix, a non-match, or a result that would be empty returns `name` unchanged.
barm_strip_prefix_name :: proc(name, prefix: string) -> string {
	if len(prefix) == 0 || len(name) <= len(prefix) do return name
	if !strings.has_prefix(name, prefix) do return name
	trimmed := name[len(prefix):]
	if len(trimmed) == 0 do return name
	return trimmed
}

// barm_strip_suffix_name removes `suffix` from the end of `name` when present.
// An empty suffix, a non-match, or a result that would be empty returns `name`.
barm_strip_suffix_name :: proc(name, suffix: string) -> string {
	if len(suffix) == 0 || len(name) <= len(suffix) do return name
	if !strings.has_suffix(name, suffix) do return name
	trimmed := name[:len(name) - len(suffix)]
	if len(trimmed) == 0 do return name
	return trimmed
}

// barm_strip_affixes_name removes `prefix` then `suffix` from `name`.
barm_strip_affixes_name :: proc(name, prefix, suffix: string) -> string {
	return barm_strip_suffix_name(barm_strip_prefix_name(name, prefix), suffix)
}

// Barm_Rename_Spec is one rename handed to barm_write_file. Strings are
// borrowed for the call.
Barm_Rename_Spec :: struct {
	source: string,
	target: string,
}

// Barm_Data is the writer input. `renames` is borrowed for the call.
Barm_Data :: struct {
	name:        string,
	skeleton_id: u64,
	joint_count: u32,
	renames:     []Barm_Rename_Spec,
}

@(private)
barm_string_table_add :: proc(bytes: ^[dynamic]u8, s: string) -> u32 {
	if len(s) == 0 do return 0
	off := u32(len(bytes^))
	append(bytes, s)
	append(bytes, 0)
	return off
}

// barm_write_file writes a `.barm`. Empty rename sources/targets are rejected;
// no-op pairs are dropped; duplicate sources or targets are rejected so renaming
// can never collapse two bones into the same name.
barm_write_file :: proc(path: string, data: Barm_Data) -> bool {
	if len(data.name) == 0 do return false

	valid_renames := make([dynamic]Barm_Rename_Spec, 0, len(data.renames), context.allocator)
	defer delete(valid_renames)
	for entry in data.renames {
		if len(entry.source) == 0 || len(entry.target) == 0 do return false
		if entry.source == entry.target do continue
		for existing in valid_renames {
			if existing.source == entry.source || existing.target == entry.target do return false
		}
		append(&valid_renames, entry)
	}

	strings_buf := make([dynamic]u8, 0, 256, context.allocator)
	defer delete(strings_buf)
	append(&strings_buf, 0) // offset 0 is the empty string

	records := make([]BARM_Rename, len(valid_renames), context.allocator)
	defer delete(records)
	for entry, i in valid_renames {
		records[i] = BARM_Rename {
			source_offset = barm_string_table_add(&strings_buf, entry.source),
			target_offset = barm_string_table_add(&strings_buf, entry.target),
		}
	}

	header := BARM_Header {
		skeleton_id  = data.skeleton_id,
		name_offset  = barm_string_table_add(&strings_buf, data.name),
		joint_count  = data.joint_count,
		rename_count = u32(len(records)),
		flags        = BARM_FLAG_LITTLE_ENDIAN,
	}

	return container_write_file(
		path,
		BARM_MAGIC,
		BARM_VERSION,
		BARM_FLAG_LITTLE_ENDIAN,
		[]Container_Section_Data {
			{id = BARM_SECTION_STRINGS, data = strings_buf[:]},
			{id = BARM_SECTION_HEADER,  data = mem.ptr_to_bytes(&header)},
			{id = BARM_SECTION_RENAMES, data = mem.slice_to_bytes(records)},
		},
	)
}
