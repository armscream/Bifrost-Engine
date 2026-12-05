// Engine/src/Tools/asset_converter/bmodel_writer.odin
//
// .bmodel writer. A model groups the cooked primitives of one glTF mesh:
// each entry references one `.bmesh`, one `.bmat`, its primitive slot, its
// LOD count, and local bounds. Geometry stays in `.bmesh`.
//
// The whole file is assembled in memory and written once; no seek/backpatch
// step, so a failed write cannot leave a header that disagrees with the
// section table.

package asset_converter

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"
import formats "../../Shared/Asset_Formats"

BMODEL_MAGIC               :: formats.BMODEL_MAGIC
BMODEL_VERSION             :: formats.BMODEL_VERSION
BMODEL_VERSION_MAJOR       :: formats.BMODEL_VERSION_MAJOR
BMODEL_SECTION_STRINGS     :: formats.BMODEL_SECTION_STRINGS
BMODEL_SECTION_HEADER      :: formats.BMODEL_SECTION_HEADER
BMODEL_SECTION_MODELS      :: formats.BMODEL_SECTION_MODELS
BMODEL_SECTION_MESHES      :: formats.BMODEL_SECTION_MESHES
BMODEL_SECTION_SKELETONS   :: formats.BMODEL_SECTION_SKELETONS
BMODEL_FLAG_STATIC         :: formats.BMODEL_FLAG_STATIC
BMODEL_FLAG_SKINNED        :: formats.BMODEL_FLAG_SKINNED
BMODEL_FLAG_LITTLE_ENDIAN  :: formats.BMODEL_FLAG_LITTLE_ENDIAN
BMODEL_Header              :: formats.BMODEL_Header
BMODEL_Model               :: formats.BMODEL_Model
BMODEL_Mesh                :: formats.BMODEL_Mesh
BMODEL_Skeleton            :: formats.BMODEL_Skeleton
BMODEL_Section_Header      :: formats.BMODEL_Section_Header
BMODEL_File_Header         :: formats.BMODEL_File_Header

Model_Mesh_Input :: struct {
	bmesh_source:    string,
	material_source: string,
	slot:            u32,
	lod_count:       u32,
	bounds_min:      [3]f32,
	bounds_max:      [3]f32,
	skin:            bool,
	// material_index is the slot of this mesh's material inside the
	// shared .bmat container. The loader resolves BY INDEX first, so a
	// name mismatch cannot silently bind material slot 0.
	//
	// MATERIAL_INDEX_INVALID means "the container does not know this
	// material"; the loader then falls back to the name and reports a
	// warning if that fails too.
	material_index:  u32,
}

// MATERIAL_INDEX_INVALID marks a mesh whose material could not be located
// in the shared .bmat container (for example when the container has not
// been baked yet). The loader then falls back to the name and reports a
// warning if that fails too.
MATERIAL_INDEX_INVALID :: u32(0xFFFFFFFF)

// sanitize_asset_name makes a filesystem-safe stem from a glTF name.
sanitize_asset_name :: proc(name: string) -> string {
	out := make([dynamic]u8, 0, len(name), context.allocator)
	for c in name {
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '-':
			append(&out, u8(c))
		case ' ', '.', '/', '\\', ':':
			append(&out, '_')
		case:
		}
	}
	if len(out) == 0 do append(&out, 'u')
	return string(out[:])
}

append_struct :: proc(buf: ^[dynamic]u8, value: $T) {
	local := value
	bytes := mem.ptr_to_bytes(&local)
	for b in bytes do append(buf, b)
}

append_slice :: proc(buf: ^[dynamic]u8, bytes: []u8) {
	for b in bytes do append(buf, b)
}

// write_bmodel serializes one model manifest. `model_bounds_min/max` are the
// union of the mesh-slot bounds in model-local space.
write_bmodel :: proc(
	path: string,
	model_name: string,
	model_bounds_min, model_bounds_max: [3]f32,
	meshes: []Model_Mesh_Input,
	skeleton_source: string = "",
) -> (ok: bool, message: string) {
	if len(meshes) == 0 do return false, "empty model"

	strings: String_Table
	string_table_init(&strings)
	defer string_table_destroy(&strings)

	name_off := string_table_add(&strings, model_name)
	bmesh_offs := make([]u32, len(meshes), context.allocator)
	defer delete(bmesh_offs)
	mat_offs := make([]u32, len(meshes), context.allocator)
	defer delete(mat_offs)
	for mesh, i in meshes {
		bmesh_offs[i] = string_table_add(&strings, mesh.bmesh_source)
		if len(mesh.material_source) > 0 {
			mat_offs[i] = string_table_add(&strings, mesh.material_source)
		}
	}
	skeleton_records := make([dynamic]BMODEL_Skeleton, 0, 1, context.allocator)
	defer delete(skeleton_records)
	if len(skeleton_source) > 0 {
		append(&skeleton_records, BMODEL_Skeleton {
			source_offset = string_table_add(&strings, skeleton_source),
		})
	}

	flags := BMODEL_FLAG_LITTLE_ENDIAN
	for mesh in meshes {
		if mesh.skin do flags |= BMODEL_FLAG_SKINNED
	}
	if flags & BMODEL_FLAG_SKINNED == 0 do flags |= BMODEL_FLAG_STATIC

	models := [1]BMODEL_Model {
		{
			name_offset = name_off,
			mesh_offset = 0,
			mesh_count  = u32(len(meshes)),
			flags       = flags,
			bounds_min  = model_bounds_min,
			bounds_max  = model_bounds_max,
		},
	}

	mesh_records := make([]BMODEL_Mesh, len(meshes), context.allocator)
	defer delete(mesh_records)
	for mesh, i in meshes {
		mesh_records[i] = BMODEL_Mesh {
			bmesh_source_offset    = bmesh_offs[i],
			material_source_offset = mat_offs[i],
			slot                   = mesh.slot,
			lod_count              = mesh.lod_count,
			bounds_min             = mesh.bounds_min,
			bounds_max             = mesh.bounds_max,
			skin_flag              = mesh.skin ? 1 : 0,
			material_index         = mesh.material_index,
		}
	}

	hinfo := BMODEL_Header {
		model_count = 1,
		mesh_count  = u32(len(meshes)),
	}

	// Section table, then payloads in table order.
	table := make([dynamic]BMODEL_Section_Header, 0, 5, context.allocator)
	defer delete(table)
	append(&table,
		BMODEL_Section_Header{id = BMODEL_SECTION_STRINGS, length = u32(len(strings.bytes))},
		BMODEL_Section_Header{id = BMODEL_SECTION_HEADER,  length = u32(size_of(BMODEL_Header))},
		BMODEL_Section_Header{id = BMODEL_SECTION_MODELS,  length = u32(size_of(BMODEL_Model))},
		BMODEL_Section_Header{id = BMODEL_SECTION_MESHES,  length = u32(len(mesh_records) * size_of(BMODEL_Mesh))},
	)
	if len(skeleton_records) > 0 {
		append(&table, BMODEL_Section_Header{
			id = BMODEL_SECTION_SKELETONS,
			length = u32(len(skeleton_records) * size_of(BMODEL_Skeleton)),
		})
	}

	file_header := BMODEL_File_Header {
		magic         = BMODEL_MAGIC,
		version       = BMODEL_VERSION,
		flags         = flags,
		section_count = u16(len(table)),
	}

	buf := make([dynamic]u8, 0, 4096, context.allocator)
	defer delete(buf)

	append_struct(&buf, file_header)
	for section in table do append_struct(&buf, section)
	append_slice(&buf, strings.bytes[:])
	append_struct(&buf, hinfo)
	for model in models do append_struct(&buf, model)
	for record in mesh_records do append_struct(&buf, record)
	for record in skeleton_records do append_struct(&buf, record)

	// Truncate through deletion so a shorter manifest cannot leave stale
	// bytes from a previous cook behind the section table.
	_ = os.remove(path)
	out, open_err := os.open(path, {.Write, .Create, .Trunc})
	if open_err != nil {
		return false, fmt.tprintf("open(%q): %v", path, open_err)
	}
	defer os.close(out)

	if _, write_err := os.write(out, buf[:]); write_err != nil {
		return false, fmt.tprintf("write(%q): %v", path, write_err)
	}

	log.infof("[asset_converter] wrote %q (%d mesh slot(s))", path, len(meshes))
	return true, ""
}
