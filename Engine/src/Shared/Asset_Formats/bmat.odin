// Engine/src/Shared/Asset_Formats/bmat.odin
//
// .bmat (Bifrost Material) on-disk format + reader.
//
// Sections:
//   1 STRINGS   shared string table
//   2 HEADER    BMAT_Header_Info
//   3 MATERIALS BMAT_Material[material_count]
//   4 MATERIAL_SOURCES u32[material_count] (optional; per-material import source)
//
// Texture slots store source strings, never texture ids; the loader interns
// them into the Core asset database.

package asset_formats

import "base:runtime"

BMAT_MAGIC :: [4]u8{'B', 'M', 'A', 'T'}

BMAT_VERSION_MAJOR :: u32(1)
BMAT_VERSION_MINOR :: u32(3)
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
BMAT_SLOT_CUSTOM_0       :: 5
BMAT_SLOT_METALLIC           :: 6
BMAT_SLOT_ROUGHNESS          :: 7
BMAT_SLOT_COUNT              :: 8
BMAT_SLOT_COUNT_V2           :: 6
BMAT_SLOT_COUNT_V1           :: 5


BMAT_SECTION_NONE      :: u32(0)
BMAT_SECTION_STRINGS   :: u32(1)
BMAT_SECTION_HEADER    :: u32(2)
BMAT_SECTION_MATERIALS :: u32(3)
// MATERIAL_SOURCES is additive: one STRINGS offset per material recording the
// scene (glTF/GLB) it was baked from, so the editor can reimport materials
// without a file picker. Older containers omit it and read as empty.
BMAT_SECTION_MATERIAL_SOURCES :: u32(4)

BMAT_File_Header :: File_Header
BMAT_Section_Header :: Section_Header

BMAT_Header_Info :: struct #packed {
	material_count: u32,
	async_load:     u32,
	reserved:       u64,
}

// BMAT_Material_V1 is the pre-thermal-mask on-disk record (five texture slots).
// The reader accepts both sizes and expands V1 records with an empty mask slot.
BMAT_Material_V1 :: struct #packed {
	name_offset:         u32,
	texture_sources:     [BMAT_SLOT_COUNT_V1]u32,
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
	alpha_to_coverage:   u32,
}

// BMAT_Material_V2 is the pre-subsurface record (92 bytes): the custom texture
// slot and the alpha-to-coverage opt-in are present, subsurface is not.
BMAT_Material_V2 :: struct #packed {
	name_offset:         u32,
	texture_sources:     [BMAT_SLOT_COUNT_V2]u32,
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

// BMAT_Material_V3 is the pre-separate-metallic-roughness record (104 bytes).
BMAT_Material_V3 :: struct #packed {
	name_offset:         u32,
	texture_sources:     [BMAT_SLOT_COUNT_V2]u32,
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
	// Linear thin-surface transmission tint; zero disables subsurface scattering.
	subsurface_colour:   [3]f32,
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
	// Linear thin-surface transmission tint; zero disables subsurface scattering.
	subsurface_colour:   [3]f32,
}

Bmat_View :: struct {
	container: Container,
	header:    BMAT_Header_Info,
	strings:   []u8,
	materials: []BMAT_Material,
	// material_sources holds one STRINGS offset per material when the file
	// carries MATERIAL_SOURCES; nil on older containers.
	material_sources: []u32,
	allocator:        runtime.Allocator,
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
	new_count := len(material_bytes) / size_of(BMAT_Material) if len(material_bytes) % size_of(BMAT_Material) == 0 else -1
	v3_count := len(material_bytes) / size_of(BMAT_Material_V3) if len(material_bytes) % size_of(BMAT_Material_V3) == 0 else -1
	v2_count := len(material_bytes) / size_of(BMAT_Material_V2) if len(material_bytes) % size_of(BMAT_Material_V2) == 0 else -1
	v1_count := len(material_bytes) / size_of(BMAT_Material_V1) if len(material_bytes) % size_of(BMAT_Material_V1) == 0 else -1

	// Match the header's material count to pick the record layout: a byte size
	// can divide evenly by more than one historical record size at some counts.
	record_kind := 0
	count := -1
	if view.header.material_count != 0 {
		expected := int(view.header.material_count)
		switch {
		case new_count == expected: count = new_count; record_kind = 4
		case v3_count == expected:  count = v3_count;  record_kind = 3
		case v2_count == expected:  count = v2_count;  record_kind = 2
		case v1_count == expected:  count = v1_count;  record_kind = 1
		}
	} else {
		switch {
		case new_count >= 0: count = new_count; record_kind = 4
		case v3_count >= 0:  count = v3_count;  record_kind = 3
		case v2_count >= 0:  count = v2_count;  record_kind = 2
		case v1_count >= 0:  count = v1_count;  record_kind = 1
		}
	}
	if count < 0 {
		bmat_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BMAT_SECTION_STRINGS)
	view.materials = make([]BMAT_Material, count, allocator)
	if count > 0 {
		switch record_kind {
		case 4:
			runtime.mem_copy(raw_data(view.materials), raw_data(material_bytes), len(material_bytes))
		case 3:
			old := cast([^]BMAT_Material_V3)raw_data(material_bytes)
			for i in 0 ..< count {
				src := old[i]
				dst := &view.materials[i]
				dst.name_offset = src.name_offset
				for s in 0 ..< BMAT_SLOT_COUNT_V2 do dst.texture_sources[s] = src.texture_sources[s]
				dst.texture_sources[BMAT_SLOT_METALLIC] = 0
				dst.texture_sources[BMAT_SLOT_ROUGHNESS] = 0
				dst.base_color_factor = src.base_color_factor
				dst.emissive_factor = src.emissive_factor
				dst.emissive_strength = src.emissive_strength
				dst.metallic_factor = src.metallic_factor
				dst.roughness_factor = src.roughness_factor
				dst.occlusion_strength = src.occlusion_strength
				dst.double_sided = src.double_sided
				dst.transparent = src.transparent
				dst.alpha_tested = src.alpha_tested
				dst.async_load = src.async_load
				dst.alpha_to_coverage = src.alpha_to_coverage
				dst.subsurface_colour = src.subsurface_colour
			}
		case 2:
			old := cast([^]BMAT_Material_V2)raw_data(material_bytes)
			for i in 0 ..< count {
				src := old[i]
				dst := &view.materials[i]
				dst.name_offset = src.name_offset
				for s in 0 ..< BMAT_SLOT_COUNT_V2 do dst.texture_sources[s] = src.texture_sources[s]
				dst.texture_sources[BMAT_SLOT_METALLIC] = 0
				dst.texture_sources[BMAT_SLOT_ROUGHNESS] = 0
				dst.base_color_factor = src.base_color_factor
				dst.emissive_factor = src.emissive_factor
				dst.emissive_strength = src.emissive_strength
				dst.metallic_factor = src.metallic_factor
				dst.roughness_factor = src.roughness_factor
				dst.occlusion_strength = src.occlusion_strength
				dst.double_sided = src.double_sided
				dst.transparent = src.transparent
				dst.alpha_tested = src.alpha_tested
				dst.async_load = src.async_load
				dst.alpha_to_coverage = src.alpha_to_coverage
				dst.subsurface_colour = {}
			}
		case 1:
			old := cast([^]BMAT_Material_V1)raw_data(material_bytes)
			for i in 0 ..< count {
				src := old[i]
				dst := &view.materials[i]
				dst.name_offset = src.name_offset
				for s in 0 ..< BMAT_SLOT_COUNT_V1 do dst.texture_sources[s] = src.texture_sources[s]
				dst.texture_sources[BMAT_SLOT_CUSTOM_0] = 0
				dst.texture_sources[BMAT_SLOT_METALLIC] = 0
				dst.texture_sources[BMAT_SLOT_ROUGHNESS] = 0
				dst.base_color_factor = src.base_color_factor
				dst.emissive_factor = src.emissive_factor
				dst.emissive_strength = src.emissive_strength
				dst.metallic_factor = src.metallic_factor
				dst.roughness_factor = src.roughness_factor
				dst.occlusion_strength = src.occlusion_strength
				dst.double_sided = src.double_sided
				dst.transparent = src.transparent
				dst.alpha_tested = src.alpha_tested
				dst.async_load = src.async_load
				dst.alpha_to_coverage = src.alpha_to_coverage
				dst.subsurface_colour = {}
			}
		}
	}
	if source_bytes := container_section(&container, BMAT_SECTION_MATERIAL_SOURCES);
	   count > 0 && len(source_bytes) >= count * size_of(u32) {
		view.material_sources = make([]u32, count, allocator)
		runtime.mem_copy(raw_data(view.material_sources), raw_data(source_bytes), count * size_of(u32))
	}
	return view, true
}

bmat_view_destroy :: proc(view: ^Bmat_View) {
	if view == nil do return
	if view.materials != nil do delete(view.materials, view.allocator)
	if view.material_sources != nil do delete(view.material_sources, view.allocator)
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

// bmat_material_import_source returns the scene path recorded for one material,
// or "" when the container predates MATERIAL_SOURCES.
bmat_material_import_source :: proc(view: ^Bmat_View, material_index: int) -> string {
	if view == nil || material_index < 0 || material_index >= len(view.material_sources) do return ""
	return string_at(view.strings, view.material_sources[material_index])
}
