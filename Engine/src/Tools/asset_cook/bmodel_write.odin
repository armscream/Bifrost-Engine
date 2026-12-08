// Engine/src/Tools/asset_cook/bmodel_write.odin
//
// .bmodel writer. A model groups the cooked primitives of one asset: each
// entry references one `.bmesh`, one `.bmat`, its primitive slot, LOD count and
// local bounds. Geometry stays in `.bmesh`.
//
// The envelope is the shared container writer, so the section table is always
// consistent with the payloads it describes.

package asset_cook

import "core:fmt"
import "core:log"
import "core:mem"

import formats "../../Shared/Asset_Formats"

// cook_write_bmodel serializes one model manifest. `model_bounds_min/max` are
// the union of the mesh-slot bounds in model-local space.
cook_write_bmodel :: proc(
	path: string,
	model_name: string,
	model_bounds_min, model_bounds_max: [3]f32,
	meshes: []Cook_Model_Mesh,
	skeleton_source: string = "",
	import_source: string = "",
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
	skeleton_records := make([dynamic]formats.BMODEL_Skeleton, 0, 1, context.allocator)
	defer delete(skeleton_records)
	if len(skeleton_source) > 0 {
		append(&skeleton_records, formats.BMODEL_Skeleton {
			source_offset = string_table_add(&strings, skeleton_source),
		})
	}

	import_record: formats.BMODEL_Import_Source
	if len(import_source) > 0 {
		import_record.source_offset = string_table_add(&strings, import_source)
	}

	flags := formats.BMODEL_FLAG_LITTLE_ENDIAN
	for mesh in meshes {
		if mesh.skin do flags |= formats.BMODEL_FLAG_SKINNED
	}
	if flags & formats.BMODEL_FLAG_SKINNED == 0 do flags |= formats.BMODEL_FLAG_STATIC

	models := [1]formats.BMODEL_Model {
		{
			name_offset = name_off,
			mesh_offset = 0,
			mesh_count  = u32(len(meshes)),
			flags       = flags,
			bounds_min  = model_bounds_min,
			bounds_max  = model_bounds_max,
		},
	}

	mesh_records := make([]formats.BMODEL_Mesh, len(meshes), context.allocator)
	defer delete(mesh_records)
	for mesh, i in meshes {
		mesh_records[i] = formats.BMODEL_Mesh {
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

	hinfo := formats.BMODEL_Header {
		model_count = 1,
		mesh_count  = u32(len(meshes)),
	}

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_STRINGS, data = strings.bytes[:]},
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&hinfo)},
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_MODELS, data = mem.slice_to_bytes(models[:])},
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_MESHES, data = mem.slice_to_bytes(mesh_records)},
	)
	if len(skeleton_records) > 0 {
		append(&sections, formats.Container_Section_Data{
			id = formats.BMODEL_SECTION_SKELETONS,
			data = mem.slice_to_bytes(skeleton_records[:]),
		})
	}
	if len(import_source) > 0 {
		append(&sections, formats.Container_Section_Data{
			id = formats.BMODEL_SECTION_IMPORT_SOURCE,
			data = mem.ptr_to_bytes(&import_record),
		})
	}

	if !formats.container_write_file(
		path,
		formats.BMODEL_MAGIC,
		formats.BMODEL_VERSION,
		flags,
		sections[:],
	) {
		return false, fmt.tprintf("write(%q) failed", path)
	}

	log.infof("[asset_cook] wrote %q (%d mesh slot(s))", path, len(meshes))
	return true, ""
}
