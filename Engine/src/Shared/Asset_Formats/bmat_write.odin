// Engine/src/Shared/Asset_Formats/bmat_write.odin
//
// Shared `.bmat` writer and merge helper. The texture baker owns the offline
// cook format; the editor uses this to rebake one material graph back into
// `materials/materials.bmat` without disturbing the other entries.
package asset_formats

import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"

Bmat_Material_Input :: struct {
	name:               string,
	texture_sources:    [BMAT_SLOT_COUNT]string,
	import_source:      string,
	base_color_factor:  [4]f32,
	emissive_factor:    [3]f32,
	emissive_strength:  f32,
	metallic_factor:    f32,
	roughness_factor:   f32,
	occlusion_strength: f32,
	subsurface_colour:  [3]f32,
	double_sided:       bool,
	transparent:        bool,
	alpha_tested:       bool,
	alpha_to_coverage:  bool,
	async_load:         bool,
}

BMAT_MATERIAL_INPUT_DEFAULT :: Bmat_Material_Input {
	base_color_factor  = {1, 1, 1, 1},
	emissive_factor    = {0, 0, 0},
	emissive_strength  = 1,
	metallic_factor    = 1,
	roughness_factor   = 1,
	occlusion_strength = 1,
}

bmat_material_input_from_record :: proc(
	view: ^Bmat_View,
	material: ^BMAT_Material,
) -> Bmat_Material_Input {
	input := BMAT_MATERIAL_INPUT_DEFAULT
	if view == nil || material == nil do return input
	input.name = bmat_material_name(view, material)
	for slot in 0 ..< BMAT_SLOT_COUNT {
		input.texture_sources[slot] = bmat_texture_source(view, material, slot)
	}
	if len(view.material_sources) > 0 {
		for &candidate, i in view.materials {
			if &candidate == material {
				input.import_source = bmat_material_import_source(view, i)
				break
			}
		}
	}
	input.base_color_factor  = material.base_color_factor
	input.emissive_factor    = material.emissive_factor
	input.emissive_strength  = material.emissive_strength
	input.metallic_factor    = material.metallic_factor
	input.roughness_factor   = material.roughness_factor
	input.occlusion_strength = material.occlusion_strength
	input.subsurface_colour  = material.subsurface_colour
	input.double_sided       = material.double_sided != 0
	input.transparent        = material.transparent != 0
	input.alpha_tested       = material.alpha_tested != 0
	input.alpha_to_coverage  = material.alpha_to_coverage != 0
	input.async_load         = material.async_load != 0
	return input
}

bmat_material_input_from_graph_source :: proc(
	src: ^Material_Graph_Source,
) -> Bmat_Material_Input {
	input := BMAT_MATERIAL_INPUT_DEFAULT
	if src == nil do return input
	input.name = src.name
	for slot in 0 ..< BMAT_SLOT_COUNT {
		input.texture_sources[slot] = src.texture_sources[slot]
	}
	input.base_color_factor  = src.base_color_factor
	input.emissive_factor    = src.emissive_factor
	input.emissive_strength  = src.emissive_strength
	input.metallic_factor    = src.metallic_factor
	input.roughness_factor   = src.roughness_factor
	input.occlusion_strength = src.occlusion_strength
	input.subsurface_colour  = src.subsurface_colour
	input.double_sided       = src.double_sided
	input.transparent        = src.transparent
	input.alpha_tested       = src.alpha_tested
	input.alpha_to_coverage  = src.alpha_to_coverage
	for slot in 0 ..< BMAT_SLOT_COUNT {
		if slot != BMAT_SLOT_BASE_COLOR && len(src.texture_sources[slot]) > 0 {
			input.async_load = true
			break
		}
	}
	return input
}

@(private)
bmat_material_record :: proc(
	input: Bmat_Material_Input,
	name_offset: u32,
	texture_offsets: [BMAT_SLOT_COUNT]u32,
) -> BMAT_Material {
	rec: BMAT_Material
	rec.name_offset = name_offset
	rec.texture_sources = texture_offsets
	rec.base_color_factor  = input.base_color_factor
	rec.emissive_factor    = input.emissive_factor
	rec.emissive_strength  = input.emissive_strength
	rec.metallic_factor    = input.metallic_factor
	rec.roughness_factor   = input.roughness_factor
	rec.occlusion_strength = input.occlusion_strength
	rec.subsurface_colour  = input.subsurface_colour
	rec.double_sided       = input.double_sided ? 1 : 0
	rec.transparent        = input.transparent ? 1 : 0
	rec.alpha_tested       = input.alpha_tested ? 1 : 0
	rec.async_load         = input.async_load ? 1 : 0
	rec.alpha_to_coverage  = input.alpha_to_coverage ? 1 : 0
	return rec
}

// bmat_encode_materials serializes a material list into the `.bmat` envelope.
// The caller owns the returned bytes.
bmat_encode_materials :: proc(
	materials: []Bmat_Material_Input,
	file_async_load := false,
	allocator := context.allocator,
) -> (data: []u8, ok: bool) {
	table: Asset_String_Table
	asset_string_table_init(&table, nil, allocator)
	defer asset_string_table_destroy(&table)

	name_offsets := make([]u32, len(materials), allocator)
	defer delete(name_offsets, allocator)
	tex_offsets := make([][BMAT_SLOT_COUNT]u32, len(materials), allocator)
	defer delete(tex_offsets, allocator)
	source_offsets := make([]u32, len(materials), allocator)
	defer delete(source_offsets, allocator)

	has_sources := false
	for mat, i in materials {
		name_offsets[i] = asset_string_table_add(&table, mat.name)
		for slot in 0 ..< BMAT_SLOT_COUNT {
			source := mat.texture_sources[slot]
			if len(source) > 0 {
				tex_offsets[i][slot] = asset_string_table_add(&table, source)
			}
		}
		if len(mat.import_source) > 0 {
			source_offsets[i] = asset_string_table_add(&table, mat.import_source)
			has_sources = true
		}
	}

	records := make([]BMAT_Material, len(materials), allocator)
	defer delete(records, allocator)
	for mat, i in materials {
		records[i] = bmat_material_record(mat, name_offsets[i], tex_offsets[i])
	}

	header := BMAT_Header_Info {
		material_count = u32(len(materials)),
		async_load     = file_async_load ? 1 : 0,
		reserved       = 0,
	}
	sections: [4]Container_Section_Data
	count := 3
	sections[0] = {id = BMAT_SECTION_STRINGS, data = table.bytes[:]}
	sections[1] = {id = BMAT_SECTION_HEADER, data = mem.ptr_to_bytes(&header)}
	sections[2] = {id = BMAT_SECTION_MATERIALS, data = mem.slice_to_bytes(records)}
	if has_sources {
		sections[3] = {id = BMAT_SECTION_MATERIAL_SOURCES, data = mem.slice_to_bytes(source_offsets)}
		count = 4
	}
	return container_encode(BMAT_MAGIC, BMAT_VERSION, BMAT_FLAG_LITTLE_ENDIAN, sections[:count], allocator)
}

// bmat_write_materials_file writes the material container atomically. The
// destination directory is created when missing.
bmat_write_materials_file :: proc(
	path: string,
	materials: []Bmat_Material_Input,
	file_async_load := false,
	allocator := context.allocator,
) -> bool {
	if len(path) == 0 do return false
	data, encoded := bmat_encode_materials(materials, file_async_load, allocator)
	if !encoded do return false
	defer delete(data, allocator)

	if dir := filepath.dir(path); len(dir) > 0 {
		if os.make_directory_all(dir) != nil do return false
	}
	tmp := fmt.aprintf("%s.tmp", path, allocator = allocator)
	defer delete(tmp, allocator)
	if err := os.write_entire_file(tmp, data); err != nil {
		_ = os.remove(tmp)
		return false
	}
	if err := os.rename(tmp, path); err != nil {
		_ = os.remove(tmp)
		return false
	}
	return true
}

// bmat_file_upsert_material replaces the entry with the same material name (or
// appends it) while preserving every other entry in the container. A corrupt
// existing file is left untouched.
bmat_file_upsert_material :: proc(
	path: string,
	material: Bmat_Material_Input,
	allocator := context.allocator,
) -> bool {
	if len(path) == 0 do return false

	inputs := make([dynamic]Bmat_Material_Input, 0, 16, allocator)
	defer delete(inputs)

	existing_data: []u8
	existing_view: Bmat_View
	have_existing := false
	if os.exists(path) {
		data, read_err := os.read_entire_file(path, allocator)
		if read_err != nil do return false
		view, parsed := bmat_view_parse(data, allocator)
		if !parsed {
			delete(data, allocator)
			return false
		}
		existing_data = data
		existing_view = view
		have_existing = true
	}
	defer if have_existing {
		bmat_view_destroy(&existing_view)
		delete(existing_data, allocator)
	}

	file_async_load := false
	if have_existing {
		file_async_load = existing_view.header.async_load != 0
		for &existing in existing_view.materials {
			append(&inputs, bmat_material_input_from_record(&existing_view, &existing))
		}
	}

	replaced := false
	for &existing in inputs {
		if existing.name == material.name {
			replacement := material
			if len(replacement.import_source) == 0 do replacement.import_source = existing.import_source
			existing = replacement
			replaced = true
			break
		}
	}
	if !replaced do append(&inputs, material)
	return bmat_write_materials_file(path, inputs[:], file_async_load, allocator)
}
