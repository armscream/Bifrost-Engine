// Engine/src/Shared/Asset_Formats/btex.odin
//
// .btex (Bifrost Texture) on-disk format + reader.
//
// Sections:
//   1 STRINGS    shared string table
//   2 HEADER     BTEX_Header_Info followed by BTEX_Mip_Entry[mip_count]
//   3 SAMPLER    BTEX_Sampler
//   4 MIP_CHAIN  tightly packed mip chain, mip 0 first

package asset_formats

import "base:runtime"

BTEX_MAGIC :: [4]u8{'B', 'T', 'E', 'X'}

BTEX_VERSION_MAJOR :: u32(1)
BTEX_VERSION_MINOR :: u32(0)
BTEX_VERSION_PATCH :: u32(0)

BTEX_VERSION :: u32(
	(BTEX_VERSION_MAJOR << 24) |
	(BTEX_VERSION_MINOR << 16) |
	(BTEX_VERSION_PATCH << 0),
)

BTEX_FLAG_NONE          :: u32(0)
BTEX_FLAG_LITTLE_ENDIAN :: u32(1 << 0)
BTEX_FLAG_SRGB          :: u32(1 << 1)
BTEX_FLAG_HAS_MIPS      :: u32(1 << 2)
// Cooked at full resolution instead of the max_texture_size clamp; a
// virtual-texture candidate the loader may serve from a tile pool.
BTEX_FLAG_VIRTUAL_TEXTURE :: u32(1 << 3)

BTEX_FORMAT_UNDEFINED :: u32(0)
BTEX_FORMAT_RGBA8     :: u32(1)
BTEX_FORMAT_BC7       :: u32(2)
BTEX_FORMAT_BC5       :: u32(3)
BTEX_FORMAT_BC1       :: u32(4)

BTEX_SECTION_NONE      :: u32(0)
BTEX_SECTION_STRINGS   :: u32(1)
BTEX_SECTION_HEADER    :: u32(2)
BTEX_SECTION_SAMPLER   :: u32(3)
BTEX_SECTION_MIP_CHAIN :: u32(4)

BTEX_File_Header :: File_Header
BTEX_Section_Header :: Section_Header

BTEX_Header_Info :: struct #packed {
	width:           u32,
	height:          u32,
	mip_count:       u32,
	format:          u32,
	bytes_per_block: u32,
	reserved:        u32,
}

BTEX_Mip_Entry :: struct #packed {
	width:           u32,
	height:          u32,
	offset:          u32,
	size:            u32,
	block_row_pitch: u32,
	reserved:        u32,
}

BTEX_Sampler :: struct #packed {
	min_filter:     u32,
	mag_filter:     u32,
	mipmap_mode:    u32,
	address_u:      u32,
	address_v:      u32,
	address_w:      u32,
	max_anisotropy: f32,
	min_lod:        f32,
	max_lod:        f32,
}

BTEX_SAMPLER_DEFAULT :: BTEX_Sampler {
	min_filter     = 1,
	mag_filter     = 1,
	mipmap_mode    = 1,
	address_u      = 0,
	address_v      = 0,
	address_w      = 0,
	max_anisotropy = 1.0,
	min_lod        = 0.0,
	max_lod        = 0.0,
}

// btex_bytes_per_block returns the storage granularity for a format.
btex_bytes_per_block :: proc(format: u32) -> u32 {
	switch format {
	case BTEX_FORMAT_RGBA8: return 4
	case BTEX_FORMAT_BC1:   return 8
	case BTEX_FORMAT_BC7, BTEX_FORMAT_BC5: return 16
	}
	return 4
}

// btex_mip_storage_size returns the byte size of one mip level.
btex_mip_storage_size :: proc(width, height: u32, format: u32) -> u32 {
	bpb := btex_bytes_per_block(format)
	if bpb == 4 do return width * height * bpb
	wb := (width + 3) / 4
	hb := (height + 3) / 4
	return wb * hb * bpb
}

// btex_is_virtual reports whether the file header marks the texture as a
// virtual-texture candidate.
btex_is_virtual :: #force_inline proc(flags: u32) -> bool {
	return (flags & BTEX_FLAG_VIRTUAL_TEXTURE) != 0
}

Btex_View :: struct {
	container:   Container,
	header:      BTEX_Header_Info,
	sampler:     BTEX_Sampler,
	strings:     []u8,
	mips:        []BTEX_Mip_Entry,
	mip_chain:   []u8,
	flags:       u32,
	allocator:   runtime.Allocator,
}

btex_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Btex_View, ok: bool) {
	container, parsed := container_parse(data, BTEX_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	view.flags = container.header.flags
	if container_version_major(container.header.version) != BTEX_VERSION_MAJOR {
		btex_view_destroy(&view)
		return {}, false
	}

	header_bytes := container_section(&container, BTEX_SECTION_HEADER)
	if !read_struct_at(header_bytes, &view.header) {
		btex_view_destroy(&view)
		return {}, false
	}
	if view.header.mip_count == 0 || view.header.width == 0 || view.header.height == 0 {
		btex_view_destroy(&view)
		return {}, false
	}

	mip_count := int(view.header.mip_count)
	mip_bytes := mip_count * size_of(BTEX_Mip_Entry)
	if size_of(BTEX_Header_Info) + mip_bytes > len(header_bytes) {
		btex_view_destroy(&view)
		return {}, false
	}
	view.mips = make([]BTEX_Mip_Entry, mip_count, allocator)
	runtime.mem_copy(
		raw_data(view.mips),
		raw_data(header_bytes[size_of(BTEX_Header_Info):]),
		mip_bytes,
	)

	if !read_struct_at(container_section(&container, BTEX_SECTION_SAMPLER), &view.sampler) {
		view.sampler = BTEX_SAMPLER_DEFAULT
	}

	view.strings = container_section(&container, BTEX_SECTION_STRINGS)
	view.mip_chain = container_section(&container, BTEX_SECTION_MIP_CHAIN)
	if len(view.mip_chain) == 0 {
		btex_view_destroy(&view)
		return {}, false
	}
	return view, true
}

btex_view_destroy :: proc(view: ^Btex_View) {
	if view == nil do return
	if view.mips != nil do delete(view.mips, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}
