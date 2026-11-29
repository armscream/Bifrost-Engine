// Engine/src/Shared/Asset_Formats/tests_formats.odin
//
// Round-trip / rejection tests for the shared cooked-format readers.
//
// Run:
//   odin test Engine/src/Shared/Asset_Formats

package asset_formats

import "base:runtime"
import "core:testing"

@(private)
Section_Input :: struct {
	id:   u32,
	data: []u8,
}

@(private)
build_container :: proc(
	magic: [4]u8,
	version: u32,
	flags: u32,
	sections: []Section_Input,
) -> []u8 {
	size := size_of(File_Header) + len(sections) * size_of(Section_Header)
	for section in sections do size += len(section.data)

	out := make([]u8, size)
	header := File_Header {
		magic         = magic,
		version       = version,
		flags         = flags,
		section_count = u16(len(sections)),
	}
	runtime.mem_copy(raw_data(out), &header, size_of(File_Header))

	table := size_of(File_Header)
	for section, i in sections {
		sh := Section_Header{id = section.id, length = u32(len(section.data))}
		runtime.mem_copy(raw_data(out[table + i * size_of(Section_Header):]), &sh, size_of(Section_Header))
	}
	cursor := table + len(sections) * size_of(Section_Header)
	for section in sections {
		if len(section.data) > 0 {
			runtime.mem_copy(raw_data(out[cursor:]), raw_data(section.data), len(section.data))
		}
		cursor += len(section.data)
	}
	return out
}

@(private)
bytes_of :: proc($T: typeid, value: ^T) -> []u8 {
	return ([^]u8)(value)[:size_of(T)]
}

@(test)
test_container_rejects_bad_magic_and_truncation :: proc(t: ^testing.T) {
	bytes := build_container(BMESH_MAGIC, BMESH_VERSION, 0, nil)
	defer delete(bytes)

	_, ok := container_parse(bytes, BMOdel_MAGIC_SUB, context.allocator)
	testing.expect(t, !ok, "wrong magic rejected")

	truncated := bytes[:size_of(File_Header) - 1]
	_, ok = container_parse(truncated, BMESH_MAGIC, context.allocator)
	testing.expect(t, !ok, "truncated header rejected")

	// A section that claims more bytes than the file holds must fail.
	bad := build_container(BMESH_MAGIC, BMESH_VERSION, 0, []Section_Input{{id = 1, data = nil}})
	defer delete(bad)
	runtime.mem_copy(raw_data(bad[size_of(File_Header):]), &Section_Header{id = 1, length = 9999}, size_of(Section_Header))
	_, ok = container_parse(bad, BMESH_MAGIC, context.allocator)
	testing.expect(t, !ok, "section overrun rejected")
}

// Local alias so the bad-magic test cannot accidentally reuse the right magic.
@(private)
BMOdel_MAGIC_SUB :: [4]u8{'B', 'M', 'O', 'X'}

@(test)
test_bmesh_view_parses_gpu_sections :: proc(t: ^testing.T) {
	info := BMESH_Header_Info {
		position_quant = 0,
		normal_quant   = 0,
		uv_quant       = 0,
		tangent_quant  = 0,
		index_format   = 1, // u32
		num_lods       = 1,
		num_submeshes  = 0,
		vertex_count   = 1,
		triangle_count = 1,
		vertex_stride  = 48,
	}
	position := Gpu_Vertex_Position{position = Vec3{1, 2, 3}, packed_index = 7}
	attribute := Gpu_Vertex_Attributes{normal = Vec3{0, 1, 0}, uv_x = 0.25, tangent = Vec3{1, 0, 0}, uv_y = 0.75}
	indices := [3]u32{0, 0, 0}
	strings := []u8{'h', 'e', 'r', 'o', 0}
	lods := [1]BMESH_LOD_Entry{{index_offset = 0, index_count = 3, target_error = 0.5}}

	bytes := build_container(BMESH_MAGIC, BMESH_VERSION, 0, []Section_Input{
		{id = BMESH_SECTION_STRINGS, data = strings},
		{id = BMESH_SECTION_HEADER_INFO, data = bytes_of(BMESH_Header_Info, &info)},
		{id = BMESH_SECTION_LOD_CHAIN, data = bytes_of(BMESH_LOD_Entry, &lods[0])},
		{id = BMESH_SECTION_INDICES, data = bytes_of([3]u32, &indices)},
		{id = BMESH_SECTION_GPU_POSITIONS, data = bytes_of(Gpu_Vertex_Position, &position)},
		{id = BMESH_SECTION_GPU_ATTRIBUTES, data = bytes_of(Gpu_Vertex_Attributes, &attribute)},
	})
	defer delete(bytes)

	view, ok := bmesh_view_parse(bytes, context.allocator)
	testing.expect(t, ok, "parse bmesh")
	defer bmesh_view_destroy(&view)

	testing.expect_value(t, view.info.vertex_count, u32(1))
	testing.expect_value(t, view.info.index_format, u8(1))
	testing.expect_value(t, len(view.lods), 1)
	testing.expect_value(t, view.lods[0].index_count, u32(3))
	testing.expect_value(t, string_at(view.strings, 0), "hero")
	testing.expect_value(t, bmesh_index_stride(&view), u32(4))
	testing.expect_value(t, len(view.gpu_positions), size_of(Gpu_Vertex_Position))
	testing.expect_value(t, len(view.gpu_attributes), size_of(Gpu_Vertex_Attributes))
}

@(test)
test_bmesh_rejects_missing_gpu_sections :: proc(t: ^testing.T) {
	info := BMESH_Header_Info{vertex_count = 1, index_format = 1}
	bytes := build_container(BMESH_MAGIC, BMESH_VERSION, 0, []Section_Input{
		{id = BMESH_SECTION_HEADER_INFO, data = bytes_of(BMESH_Header_Info, &info)},
	})
	defer delete(bytes)
	view, ok := bmesh_view_parse(bytes, context.allocator)
	testing.expect(t, !ok, "missing GPU sections rejected")
	bmesh_view_destroy(&view)
}

@(test)
test_bmodel_view_groups_model_meshes :: proc(t: ^testing.T) {
	header := BMODEL_Header{model_count = 1, mesh_count = 2}
	model := BMODEL_Model {
		name_offset = 1,
		mesh_offset = 0,
		mesh_count  = 2,
		flags       = BMODEL_FLAG_STATIC | BMODEL_FLAG_LITTLE_ENDIAN,
		bounds_min  = [3]f32{-1, 0, -1},
		bounds_max  = [3]f32{1, 2, 1},
	}
	meshes := [2]BMODEL_Mesh {
		{bmesh_source_offset = 6, material_source_offset = 48, slot = 0, lod_count = 1},
		{bmesh_source_offset = 27, material_source_offset = 48, slot = 1, lod_count = 1},
	}
	raw_strings := string("\x00hero\x00meshes/hero_m0.bmesh\x00meshes/hero_m1.bmesh\x00materials/hero.bmat\x00")
	strings := transmute([]u8)raw_strings

	bytes := build_container(BMODEL_MAGIC, BMODEL_VERSION, 0, []Section_Input{
		{id = BMODEL_SECTION_STRINGS, data = strings},
		{id = BMODEL_SECTION_HEADER, data = bytes_of(BMODEL_Header, &header)},
		{id = BMODEL_SECTION_MODELS, data = bytes_of(BMODEL_Model, &model)},
		{id = BMODEL_SECTION_MESHES, data = bytes_of([2]BMODEL_Mesh, &meshes)},
	})
	defer delete(bytes)

	view, ok := bmodel_view_parse(bytes, context.allocator)
	testing.expect(t, ok, "parse bmodel")
	defer bmodel_view_destroy(&view)

	testing.expect_value(t, len(view.models), 1)
	testing.expect_value(t, len(view.meshes), 2)
	testing.expect_value(t, bmodel_name(&view, view.models[0]), "hero")
	testing.expect_value(t, bmodel_mesh_source(&view, view.meshes[0]), "meshes/hero_m0.bmesh")
	testing.expect_value(t, bmodel_material_source(&view, view.meshes[1]), "materials/hero.bmat")
	testing.expect_value(t, view.models[0].bounds_max[1], f32(2))
}

@(test)
test_bmodel_rejects_out_of_range_mesh_slice :: proc(t: ^testing.T) {
	header := BMODEL_Header{model_count = 1, mesh_count = 1}
	model := BMODEL_Model{mesh_offset = 0, mesh_count = 5}
	mesh := BMODEL_Mesh{}
	bytes := build_container(BMODEL_MAGIC, BMODEL_VERSION, 0, []Section_Input{
		{id = BMODEL_SECTION_HEADER, data = bytes_of(BMODEL_Header, &header)},
		{id = BMODEL_SECTION_MODELS, data = bytes_of(BMODEL_Model, &model)},
		{id = BMODEL_SECTION_MESHES, data = bytes_of(BMODEL_Mesh, &mesh)},
	})
	defer delete(bytes)
	view, ok := bmodel_view_parse(bytes, context.allocator)
	testing.expect(t, !ok, "out-of-range model mesh slice rejected")
	bmodel_view_destroy(&view)
}
