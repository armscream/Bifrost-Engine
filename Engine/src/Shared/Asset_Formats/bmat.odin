// Engine/src/Shared/Asset_Formats/bmat.odin
//
// .bmat (Bifrost Material) on-disk format + reader.
//
// Sections:
//   1 STRINGS   shared string table
//   2 HEADER    BMAT_Header_Info
//   3 MATERIALS BMAT_Material[material_count]
//
// Texture slots store source strings, never texture ids; the loader interns
// them into the Core asset database.

package asset_formats

import "base:runtime"

BMAT_MAGIC :: [4]u8{'B', 'M', 'A', 'T'}

BMAT_VERSION_MAJOR :: u32(1)
BMAT_VERSION_MINOR :: u32(0)
BMAT_VERSION_PATCH :: u32(0)

BMAT_VERSION :: u32(
	(BMAT_VERSION_MAJOR << 24) |
	(BMAT_VERSION_MINOR << 16) |
	(BMAT_VERSION_PATCH << 0),
)

BMAT_FLAG_NONE          :: u32(0)
BMAT_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BMAT_SLOT_BASE_COLOR         :: 0
BMAT_SLOT_NORMAL             :: 1
BMAT_SLOT_METALLIC_ROUGHNESS :: 2
BMAT_SLOT_EMISSIVE           :: 3
BMAT_SLOT_OCCLUSION          :: 4
BMAT_SLOT_COUNT              :: 5

BMAT_SECTION_NONE      :: u32(0)
BMAT_SECTION_STRINGS   :: u32(1)
BMAT_SECTION_HEADER    :: u32(2)
BMAT_SECTION_MATERIALS :: u32(3)

BMAT_File_Header :: File_Header
BMAT_Section_Header :: Section_Header

BMAT_Header_Info :: struct #packed {
	material_count: u32,
	async_load:     u32,
	reserved:       u64,
}

BMAT_Material :: struct #packed {
	name_offset:         u32,
	texture_sources:     [BMAT_SLOT_COUNT]u32,
	base_color_factor:   [4]f32,
	emissive_factor:     [3]f32,
	emissive_strength:   f32,
	metallic_factor:     f32,
	roughness_factor:    f32,
	occlusion_strength:  f32,
	double_sided:        u32,
	transparent:         u32,
	alpha_tested:        u32,
	async_load:          u32,
	// Was a reserved word; now the per-material alpha-to-coverage opt-in.
	// Repurposed in place so existing cooked assets (0) stay valid.
	alpha_to_coverage:   u32,
}

Bmat_View :: struct {
	container: Container,
	header:    BMAT_Header_Info,
	strings:   []u8,
	materials: []BMAT_Material,
	allocator: runtime.Allocator,
}

bmat_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bmat_View, ok: bool) {
	container, parsed := container_parse(data, BMAT_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BMAT_VERSION_MAJOR {
		bmat_view_destroy(&view)
		return {}, false
	}

	if !read_struct_at(container_section(&container, BMAT_SECTION_HEADER), &view.header) {
		bmat_view_destroy(&view)
		return {}, false
	}

	material_bytes := container_section(&container, BMAT_SECTION_MATERIALS)
	if len(material_bytes) % size_of(BMAT_Material) != 0 {
		bmat_view_destroy(&view)
		return {}, false
	}
	count := len(material_bytes) / size_of(BMAT_Material)
	if view.header.material_count != 0 && int(view.header.material_count) != count {
		bmat_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BMAT_SECTION_STRINGS)
	view.materials = make([]BMAT_Material, count, allocator)
	if count > 0 {
		runtime.mem_copy(raw_data(view.materials), raw_data(material_bytes), len(material_bytes))
	}
	return view, true
}

bmat_view_destroy :: proc(view: ^Bmat_View) {
	if view == nil do return
	if view.materials != nil do delete(view.materials, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bmat_material_name :: #force_inline proc(view: ^Bmat_View, material: ^BMAT_Material) -> string {
	return string_at(view.strings, material.name_offset)
}

bmat_texture_source :: #force_inline proc(view: ^Bmat_View, material: ^BMAT_Material, slot: int) -> string {
	if slot < 0 || slot >= BMAT_SLOT_COUNT do return ""
	return string_at(view.strings, material.texture_sources[slot])
}
