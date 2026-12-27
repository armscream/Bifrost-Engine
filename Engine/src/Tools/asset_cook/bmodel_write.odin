// Engine/src/Tools/asset_cook/bmodel_write.odin
//
// .bmodel writer. A model groups the cooked primitives of one asset: each
// entry references one `.bmesh`, one `.bmat`, its primitive slot, LOD count and
// local bounds. Geometry stays in `.bmesh`.
//
// A merged cook emits one BMODEL_Model entry per spatial cell inside a single
// `.bmodel`. The runtime addresses a cell as `<source>#<index>`, so each cell
// streams, uploads and evicts independently while the file remains one asset on
// disk.
//
// The envelope is the shared container writer, so the section table is always
// consistent with the payloads it describes.

package asset_cook

import "core:fmt"
import "core:log"
import "core:mem"

import formats "../../Shared/Asset_Formats"

// Cook_Model_Group is one BMODEL_Model entry: a named group of mesh slots with
// its own bounds. A single-model cook uses one group; a merged cell cook uses
// one group per cell.
Cook_Model_Group :: struct {
	name:       string,
	bounds_min: [3]f32,
	bounds_max: [3]f32,
	meshes:     []Cook_Model_Mesh,
}

// cook_write_bmodel serializes one single-model manifest.
cook_write_bmodel :: proc(
	path: string,
	model_name: string,
	model_bounds_min, model_bounds_max: [3]f32,
	meshes: []Cook_Model_Mesh,
	skeleton_source: string = "",
	import_source: string = "",
	nodes: []Cook_Model_Node = nil,
	provenance: ^Cook_Model_Provenance = nil,
	wind: ^Cook_Model_Wind = nil,
) -> (ok: bool, message: string) {
	group := Cook_Model_Group {
		name       = model_name,
		bounds_min = model_bounds_min,
		bounds_max = model_bounds_max,
		meshes     = meshes,
	}
	return cook_write_bmodel_groups(path, {group}, skeleton_source, import_source, nodes, provenance, wind)
}

// cook_write_bmodel_groups serializes a manifest with one BMODEL_Model per
// group. Each group's meshes are flattened into the shared mesh list in order,
// so a group's `mesh_offset` is the running mesh count.
cook_write_bmodel_groups :: proc(
	path: string,
	groups: []Cook_Model_Group,
	skeleton_source: string = "",
	import_source: string = "",
	nodes: []Cook_Model_Node = nil,
	provenance: ^Cook_Model_Provenance = nil,
	wind: ^Cook_Model_Wind = nil,
) -> (ok: bool, message: string) {
	mesh_total := 0
	for group in groups do mesh_total += len(group.meshes)
	if len(groups) == 0 || mesh_total == 0 do return false, "empty model"

	strings: String_Table
	string_table_init(&strings)
	defer string_table_destroy(&strings)

	models := make([]formats.BMODEL_Model, len(groups), context.allocator)
	defer delete(models)
	mesh_records := make([]formats.BMODEL_Mesh, mesh_total, context.allocator)
	defer delete(mesh_records)

	mesh_cursor := 0
	any_skin := false
	for group, gi in groups {
		group_skinned := false
		for mesh, mi in group.meshes {
			bmesh_off := string_table_add(&strings, mesh.bmesh_source)
			mat_off: u32
			if len(mesh.material_source) > 0 {
				mat_off = string_table_add(&strings, mesh.material_source)
			}
			mesh_records[mesh_cursor + mi] = formats.BMODEL_Mesh {
				bmesh_source_offset    = bmesh_off,
				material_source_offset = mat_off,
				slot                   = mesh.slot,
				lod_count              = mesh.lod_count,
				bounds_min             = mesh.bounds_min,
				bounds_max             = mesh.bounds_max,
				skin_flag              = mesh.skin ? 1 : 0,
				material_index         = mesh.material_index,
			}
			if mesh.skin do group_skinned = true
		}
		model_flags := formats.BMODEL_FLAG_LITTLE_ENDIAN
		if group_skinned {
			model_flags |= formats.BMODEL_FLAG_SKINNED
			any_skin = true
		} else {
			model_flags |= formats.BMODEL_FLAG_STATIC
		}
		models[gi] = formats.BMODEL_Model {
			name_offset = string_table_add(&strings, group.name),
			mesh_offset = u32(mesh_cursor),
			mesh_count  = u32(len(group.meshes)),
			flags       = model_flags,
			bounds_min  = group.bounds_min,
			bounds_max  = group.bounds_max,
		}
		mesh_cursor += len(group.meshes)
	}

	// A skinned model indexes its skeleton entry by model index, so emit one
	// record per group (all pointing at the shared skeleton).
	skeleton_records := make([dynamic]formats.BMODEL_Skeleton, 0, len(groups), context.allocator)
	defer delete(skeleton_records)
	if len(skeleton_source) > 0 {
		off := string_table_add(&strings, skeleton_source)
		for _ in groups {
			append(&skeleton_records, formats.BMODEL_Skeleton{source_offset = off})
		}
	}

	import_record: formats.BMODEL_Import_Source
	if len(import_source) > 0 {
		import_record.source_offset = string_table_add(&strings, import_source)
	}

	// Named static nodes let a socket resolve to a node transform.
	node_records := make([]formats.BMODEL_Node, len(nodes), context.allocator)
	defer delete(node_records)
	for node, i in nodes {
		name_off: u32
		if len(node.name) > 0 do name_off = string_table_add(&strings, node.name)
		node_records[i] = formats.BMODEL_Node {
			name_offset = name_off,
			parent      = node.parent,
			position    = node.position,
			rotation    = node.rotation,
			scale       = node.scale,
		}
	}

	provenance_record: formats.BMODEL_Provenance
	if provenance != nil {
		if len(provenance.tool) > 0 {
			provenance_record.tool_offset = string_table_add(&strings, provenance.tool)
		}
		if len(provenance.tool_version) > 0 {
			provenance_record.tool_version_offset = string_table_add(&strings, provenance.tool_version)
		}
		if len(provenance.part) > 0 {
			provenance_record.part_offset = string_table_add(&strings, provenance.part)
		}
		provenance_record.generator_version = provenance.generator_version
		provenance_record.schema_version = provenance.schema_version
		provenance_record.seed = provenance.seed
		provenance_record.parameters_hash = provenance.parameters_hash
		provenance_record.source_id_lo = provenance.source_id_lo
		provenance_record.source_id_hi = provenance.source_id_hi
	}

	file_flags := formats.BMODEL_FLAG_LITTLE_ENDIAN
	if any_skin {
		file_flags |= formats.BMODEL_FLAG_SKINNED
	} else {
		file_flags |= formats.BMODEL_FLAG_STATIC
	}

	hinfo := formats.BMODEL_Header {
		model_count = u32(len(groups)),
		mesh_count  = u32(mesh_total),
	}

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_STRINGS, data = strings.bytes[:]},
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&hinfo)},
		formats.Container_Section_Data{id = formats.BMODEL_SECTION_MODELS, data = mem.slice_to_bytes(models)},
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
	if len(node_records) > 0 {
		append(&sections, formats.Container_Section_Data{
			id = formats.BMODEL_SECTION_NODES,
			data = mem.slice_to_bytes(node_records),
		})
	}
	if provenance != nil {
		append(&sections, formats.Container_Section_Data{
			id = formats.BMODEL_SECTION_PROVENANCE,
			data = mem.ptr_to_bytes(&provenance_record),
		})
	}
	wind_record: formats.BMODEL_Wind_Input
	if wind != nil {
		wind_record = formats.BMODEL_Wind_Input {
			direction = wind.direction,
			strength  = wind.strength,
			speed     = wind.speed,
			rolling   = wind.rolling,
			amplitude = wind.amplitude,
			phase     = wind.phase,
			flags     = wind.flags,
			droop     = wind.droop,
		}
		append(&sections, formats.Container_Section_Data{
			id = formats.BMODEL_SECTION_WIND,
			data = mem.ptr_to_bytes(&wind_record),
		})
	}

	if !formats.container_write_file(
		path,
		formats.BMODEL_MAGIC,
		formats.BMODEL_VERSION,
		file_flags,
		sections[:],
	) {
		return false, fmt.tprintf("write(%q) failed", path)
	}

	log.infof("[asset_cook] wrote %q (%d model(s), %d mesh slot(s))", path, len(groups), mesh_total)
	return true, ""
}
