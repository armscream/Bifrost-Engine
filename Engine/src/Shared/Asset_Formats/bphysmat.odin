// Engine/src/Shared/Asset_Formats/bphysmat.odin
//
// .bphysmat (Bifrost Physics Surface Material) on-disk format and runtime reader.
//
// Sections:
//   1 STRINGS  shared string table (material name)
//   2 HEADER   BPHYSMAT_Header
//
// Combine rule values match Core.Physics_Material_Combine.

package asset_formats

import "base:runtime"
import "core:mem"
import "core:os"

BPHYSMAT_MAGIC :: [4]u8{'B', 'P', 'M', 'T'}

BPHYSMAT_VERSION_MAJOR :: u32(1)
BPHYSMAT_VERSION_MINOR :: u32(0)
BPHYSMAT_VERSION_PATCH :: u32(0)
BPHYSMAT_VERSION :: u32(
	(BPHYSMAT_VERSION_MAJOR << 24) |
	(BPHYSMAT_VERSION_MINOR << 16) |
	(BPHYSMAT_VERSION_PATCH << 0),
)

BPHYSMAT_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BPHYSMAT_SECTION_NONE   :: u32(0)
BPHYSMAT_SECTION_STRINGS :: u32(1)
BPHYSMAT_SECTION_HEADER :: u32(2)

BPHYSMAT_COMBINE_DEFAULT  :: u8(0)
BPHYSMAT_COMBINE_AVERAGE  :: u8(1)
BPHYSMAT_COMBINE_MINIMUM  :: u8(2)
BPHYSMAT_COMBINE_MAXIMUM  :: u8(3)
BPHYSMAT_COMBINE_MULTIPLY :: u8(4)

BPHYSMAT_Header :: struct #packed {
	name_offset:        u32,
	flags:              u32,
	friction:           f32,
	restitution:        f32,
	rolling_friction:   f32,
	density:            f32,
	friction_combine:   u8,
	restitution_combine: u8,
	reserved:           u16,
}

Bphysmat_View :: struct {
	container: Container,
	header:    BPHYSMAT_Header,
	strings:   []u8,
	allocator: runtime.Allocator,
}

Bphysmat_Data :: struct {
	name:                string,
	flags:               u32,
	friction:            f32,
	restitution:         f32,
	rolling_friction:    f32,
	density:             f32,
	friction_combine:    u8,
	restitution_combine: u8,
}

bphysmat_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bphysmat_View, ok: bool) {
	container, parsed := container_parse(data, BPHYSMAT_MAGIC, allocator)
	if !parsed do return {}, false
	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BPHYSMAT_VERSION_MAJOR {
		bphysmat_view_destroy(&view)
		return {}, false
	}
	if !read_struct_at(container_section(&container, BPHYSMAT_SECTION_HEADER), &view.header) {
		bphysmat_view_destroy(&view)
		return {}, false
	}
	view.strings = container_section(&container, BPHYSMAT_SECTION_STRINGS)
	if !bphysmat_validate(&view) {
		bphysmat_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
bphysmat_validate :: proc(view: ^Bphysmat_View) -> bool {
	if view == nil do return false
	h := view.header
	if h.friction_combine > BPHYSMAT_COMBINE_MULTIPLY do return false
	if h.restitution_combine > BPHYSMAT_COMBINE_MULTIPLY do return false
	if h.friction < 0 || h.restitution < 0 || h.rolling_friction < 0 || h.density < 0 do return false
	return true
}

bphysmat_view_destroy :: proc(view: ^Bphysmat_View) {
	if view == nil do return
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bphysmat_name :: proc(view: ^Bphysmat_View) -> string {
	if view == nil do return ""
	return string_at(view.strings, view.header.name_offset)
}

bphysmat_data_default :: proc() -> Bphysmat_Data {
	return Bphysmat_Data {
		friction            = 0.6,
		restitution         = 0.1,
		rolling_friction    = 0.0,
		density             = 1.0,
		friction_combine    = BPHYSMAT_COMBINE_DEFAULT,
		restitution_combine = BPHYSMAT_COMBINE_DEFAULT,
	}
}

bphysmat_encode :: proc(
	data: ^Bphysmat_Data,
	allocator := context.allocator,
) -> (out: []u8, ok: bool) {
	if data == nil do return nil, false
	if data.friction_combine > BPHYSMAT_COMBINE_MULTIPLY ||
	   data.restitution_combine > BPHYSMAT_COMBINE_MULTIPLY {
		return nil, false
	}
	if data.friction < 0 || data.restitution < 0 || data.rolling_friction < 0 || data.density < 0 {
		return nil, false
	}
	strings_buf: [dynamic]u8
	defer delete(strings_buf)
	append(&strings_buf, 0)
	name_offset := u32(0)
	if len(data.name) > 0 {
		name_offset = u32(len(strings_buf))
		append(&strings_buf, ..transmute([]u8)data.name)
		append(&strings_buf, 0)
	}
	header := BPHYSMAT_Header {
		name_offset         = name_offset,
		flags               = data.flags,
		friction            = data.friction,
		restitution         = data.restitution,
		rolling_friction    = data.rolling_friction,
		density             = data.density,
		friction_combine    = data.friction_combine,
		restitution_combine = data.restitution_combine,
	}
	sections := [?]Container_Section_Data {
		{id = BPHYSMAT_SECTION_STRINGS, data = strings_buf[:]},
		{id = BPHYSMAT_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
	}
	return container_encode(
		BPHYSMAT_MAGIC, BPHYSMAT_VERSION, BPHYSMAT_FLAG_LITTLE_ENDIAN, sections[:], allocator,
	)
}

bphysmat_write_file :: proc(
	path: string,
	data: ^Bphysmat_Data,
	allocator := context.allocator,
) -> bool {
	if len(path) == 0 do return false
	out, ok := bphysmat_encode(data, allocator)
	if !ok do return false
	defer delete(out, allocator)
	if err := os.write_entire_file(path, out); err != nil do return false
	return true
}
