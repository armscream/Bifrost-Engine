// Engine/src/Tools/asset_cook/bmesh_write.odin
//
// Low-level .bmesh writer. One .bmesh holds every cooked primitive: each
// primitive is a submesh with its own material, vertex range, index range and
// LOD chain. The vertex / index / dequant / collider sections are
// concatenations; SUBMESHES records where each primitive starts.
//
// Section order written:
//
//   STRINGS       -- shared material / mesh name table
//   HEADER_INFO   -- counts + per-channel quantization + num_lods
//   SUBMESHES     -- one BMESH_Submesh_Header per primitive
//   LOD_CHAIN     -- one BMESH_LOD_Entry per LOD level, grouped per submesh
//   INDICES       -- U16 or U32 per project settings
//   JOINT_INDICES -- only when BMESH_FLAG_HAS_SKIN is set
//   WEIGHTS       -- only when BMESH_FLAG_HAS_SKIN is set
//   GPU_POSITIONS -- compact quantized positions
//   GPU_ATTRIBUTES-- compact quantized attributes
//   MESH_COLLIDER -- one Gpu_Mesh_Collider per submesh
//   LOD_DESCRIPTORS -- one Gpu_LOD_Descriptor per LOD level
//   DEQUANT       -- one Gpu_Mesh_Dequant per submesh
//
// The whole file is assembled through the shared container writer, so the
// envelope matches .bmodel / .bSK / .bANIM and the editor sidecars.

package asset_cook

import "core:fmt"
import "core:log"
import "core:math"
import "core:mem"
import cstrings "core:strings"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"

// cook_write_bmesh writes the whole .bmesh file. `submeshes` must be ordered
// the same way the .bmodel entries index them.
cook_write_bmesh :: proc(
	output_path: string,
	submeshes: []Cook_Submesh,
	ap: ^Core.Asset_Pipeline_Settings,
	emit_skin: bool,
	import_source: string = "",
) -> Write_Result {
	if len(submeshes) == 0 do return {false, "no submeshes to write"}

	total_vertices := 0
	for s in submeshes do total_vertices += len(s.records)
	if total_vertices == 0 do return {false, "no vertices to write"}

	// The index format is resolved once over the WHOLE file: a U16 index
	// references the shared vertex array, not the primitive's local range.
	index_format := resolve_index_format(ap.index_buffer_format, total_vertices)
	index_stride := u32(2) if index_format == .U16 else u32(4)

	vq := Core.vertex_quantization_view(ap)
	stride := compute_vertex_stride(vq, ap.oct_encoded_normals)
	gpu_quant := gpu_quant_settings_from(ap)

	sub_headers := make([]formats.BMESH_Submesh_Header, len(submeshes), context.allocator)
	defer delete(sub_headers)
	dequants := make([]formats.Gpu_Mesh_Dequant, len(submeshes), context.allocator)
	defer delete(dequants)
	colliders := make([]formats.Gpu_Mesh_Collider, len(submeshes), context.allocator)
	defer delete(colliders)
	descriptors := make([dynamic]formats.Gpu_LOD_Descriptor, 0, len(submeshes) * 4, context.allocator)
	defer delete(descriptors)
	lod_records := make([dynamic]formats.BMESH_LOD_Entry, 0, len(submeshes) * 4, context.allocator)
	defer delete(lod_records)

	// Meshlet payload (opt-in). The cook clamps the vertex / triangle caps to
	// what Meshlet.mesh declares; the runtime loader uploads these arrays as-is.
	meshlet_available := ap != nil && ap.meshlet_build
	meshlet_limits: Meshlet_Limits
	if meshlet_available do meshlet_limits = meshlet_limits_from_settings(ap^)
	meshlet_subs := make([]formats.BMESH_Meshlet_Submesh, len(submeshes), context.allocator)
	defer delete(meshlet_subs)
	meshlet_descriptors := make([dynamic]formats.Gpu_Meshlet_Descriptor, 0, 256, context.allocator)
	defer delete(meshlet_descriptors)
	meshlet_vertices := make([dynamic]u32, 0, 1024, context.allocator)
	defer delete(meshlet_vertices)
	meshlet_triangles := make([dynamic]u8, 0, 1024, context.allocator)
	defer delete(meshlet_triangles)
	meshlet_draws := make([dynamic]formats.Gpu_Meshlet_Draw_Descriptor, 0, len(submeshes) * 4, context.allocator)
	defer delete(meshlet_draws)
	meshlet_colliders := make([dynamic]formats.Gpu_Meshlet_Collider, 0, 256, context.allocator)
	defer delete(meshlet_colliders)

	gpu_positions := make([dynamic]formats.Gpu_Vertex_Position, 0, total_vertices, context.allocator)
	defer delete(gpu_positions)
	gpu_attributes := make([dynamic]formats.Gpu_Vertex_Attributes, 0, total_vertices, context.allocator)
	defer delete(gpu_attributes)
	gpu_wind := make([dynamic]formats.Gpu_Vertex_Wind, 0, total_vertices, context.allocator)
	defer delete(gpu_wind)
	has_wind := false
	skin_indices := make([dynamic]formats.Skin_Joint_Indices, 0, total_vertices, context.allocator)
	defer delete(skin_indices)
	skin_weights := make([dynamic]formats.Skin_Weights, 0, total_vertices, context.allocator)
	defer delete(skin_weights)
	indices_data := make([dynamic]u8, 0, total_vertices * int(index_stride), context.allocator)
	defer delete(indices_data)

	strings: String_Table
	string_table_init(&strings)
	defer string_table_destroy(&strings)

	running_vertex: u32 = 0
	num_lods: u16 = 0
	triangle_count: u32 = 0

	for s, si in submeshes {
		vc := len(s.records)
		if vc == 0 do return {false, fmt.tprintf("submesh %d has no vertices", si)}

		// -- per-submesh dequantization --
		formats_dequant := formats.Gpu_Mesh_Dequant {
			position_scale = {
				s.bounds.pos_max[0] - s.bounds.pos_min[0],
				s.bounds.pos_max[1] - s.bounds.pos_min[1],
				s.bounds.pos_max[2] - s.bounds.pos_min[2],
				0,
			},
			position_bias = {
				s.bounds.pos_min[0],
				s.bounds.pos_min[1],
				s.bounds.pos_min[2],
				0,
			},
			uv_scale = {
				s.bounds.uv_max[0] - s.bounds.uv_min[0],
				s.bounds.uv_max[1] - s.bounds.uv_min[1],
				0,
				0,
			},
			uv_bias = {
				s.bounds.uv_min[0],
				s.bounds.uv_min[1],
				0,
				0,
			},
		}
		dequants[si] = formats_dequant

		// -- compact GPU vertex arrays --
		for rec in s.records {
			if rec.wind_branch != 0 || rec.wind_trunk != 0 || rec.wind_droop != 0 {
				has_wind = true
			}
			append(&gpu_wind, formats.gpu_vertex_wind_pack(
				rec.wind_pivot, rec.wind_branch, rec.wind_trunk, rec.wind_droop, rec.wind_phase,
				rec.foliage_shade, rec.foliage_card != 0, rec.wind_flutter_phase,
				rec.wind_distance, rec.wind_local_c, rec.wind_local_s, rec.wind_leaf_local,
				rec.wind_local_c2, rec.wind_local_s2,
			))
			px := encode_unorm_u16(normalized(rec.position[0], s.bounds.pos_min[0], s.bounds.pos_max[0]), gpu_quant.position_bits)
			py := encode_unorm_u16(normalized(rec.position[1], s.bounds.pos_min[1], s.bounds.pos_max[1]), gpu_quant.position_bits)
			pz := encode_unorm_u16(normalized(rec.position[2], s.bounds.pos_min[2], s.bounds.pos_max[2]), gpu_quant.position_bits)

			append(&gpu_positions, formats.Gpu_Vertex_Position {
				packed = {
					(u32(px) << 16) | u32(py),
					(u32(pz) << 16) | u32(si & 0xFFFF),
				},
			})

			normal_oct := encode_octahedral(rec.normal)
			tangent_oct := encode_octahedral({rec.tangent[0], rec.tangent[1], rec.tangent[2]})

			handedness: u8 = 1 if rec.tangent.w >= 0 else 0
			tangent_y := (encode_unorm_oct_u8(tangent_oct[1]) & 0xFE) | handedness

			uvx := encode_unorm_u16(normalized(rec.uv[0], s.bounds.uv_min[0], s.bounds.uv_max[0]), gpu_quant.uv_bits)
			uvy := encode_unorm_u16(normalized(rec.uv[1], s.bounds.uv_min[1], s.bounds.uv_max[1]), gpu_quant.uv_bits)

			append(&gpu_attributes, formats.Gpu_Vertex_Attributes {
				packed = {
					u32(encode_unorm_oct_u8(normal_oct[0])) |
						(u32(encode_unorm_oct_u8(normal_oct[1])) << 8) |
						(u32(encode_unorm_oct_u8(tangent_oct[0])) << 16) |
						(u32(tangent_y) << 24),
					u32(uvx) | (u32(uvy) << 16),
				},
			})
		}

		// -- AABB collider for this submesh --
		center: [3]f32
		half: [3]f32
		for i in 0 ..< 3 {
			center[i] = (s.bounds.pos_min[i] + s.bounds.pos_max[i]) * 0.5
			half[i] = (s.bounds.pos_max[i] - s.bounds.pos_min[i]) * 0.5
		}
		radius := math.sqrt(half[0] * half[0] + half[1] * half[1] + half[2] * half[2])
		colliders[si] = formats.Gpu_Mesh_Collider {
			center   = {center[0], center[1], center[2]},
			radius   = radius,
			aabb_min = {s.bounds.pos_min[0], s.bounds.pos_min[1], s.bounds.pos_min[2]},
			aabb_max = {s.bounds.pos_max[0], s.bounds.pos_max[1], s.bounds.pos_max[2]},
		}

		// -- LOD chain: rebase each index into the shared vertex array --
		lod_offset := u32(len(lod_records))
		lod0_byte: u32 = 0
		lod0_count: u32 = 0
		for lod_i in 0 ..< len(s.lod_indices) {
			idx := s.lod_indices[lod_i]
			err_v: f32 = 0
			if lod_i < len(s.lod_errors) do err_v = s.lod_errors[lod_i]

			entry_byte := u32(len(indices_data))
			entry_count: u32 = 0
			if len(idx) > 0 {
				if len(idx) % 3 != 0 {
					return {false, fmt.tprintf("submesh %d LOD %d index count %d not a multiple of 3", si, lod_i, len(idx))}
				}
				entry_count = u32(len(idx))
				switch index_format {
				case .U16:
					for x in idx {
						rebased := x + running_vertex
						if rebased > 0xFFFF {
							return {false, fmt.tprintf(
								"submesh %d LOD %d has index %d > 65535; switch project settings to U32 indices",
								si, lod_i, rebased,
							)}
						}
						v: u16 = u16(rebased)
						buf: [2]u8 = transmute([2]u8)v
						for b in buf do append(&indices_data, b)
					}
				case .U32, .Auto:
					for x in idx {
						rebased := x + running_vertex
						buf: [4]u8 = transmute([4]u8)rebased
						for b in buf do append(&indices_data, b)
					}
				}
			}

			if lod_i == 0 {
				lod0_byte = entry_byte
				lod0_count = entry_count
			}
			append(&lod_records, formats.BMESH_LOD_Entry {
				index_offset = entry_byte,
				index_count  = entry_count,
				target_error = err_v,
			})
			append(&descriptors, formats.Gpu_LOD_Descriptor {
				index_offset  = entry_byte,
				index_count   = entry_count,
				vertex_offset = i32(running_vertex),
				target_error  = err_v,
			})
		}

		sub_headers[si] = formats.BMESH_Submesh_Header {
			material_name_offset = string_table_add(&strings, s.material_name),
			index_offset         = lod0_byte,
			index_count          = lod0_count,
			vertex_offset        = running_vertex,
			vertex_count         = u32(vc),
			lod_offset           = lod_offset,
			lod_count            = u32(len(s.lod_indices)),
		}

		if u16(len(s.lod_indices)) > num_lods do num_lods = u16(len(s.lod_indices))
		triangle_count += lod0_count / 3
		running_vertex += u32(vc)
	}

	flags := formats.BMESH_FLAG_LITTLE_ENDIAN
	if ap.oct_encoded_normals do flags |= formats.BMESH_FLAG_OCT_NORMALS
	if emit_skin do flags |= formats.BMESH_FLAG_HAS_SKIN | formats.BMESH_FLAG_SKIN_PACKED

	// -- meshlets: one cluster set per LOD, concatenated per submesh --
	if meshlet_available {
		for s, si in submeshes {
			vtx_base := u32(len(meshlet_vertices))
			tri_base := u32(len(meshlet_triangles))
			mesh_base := u32(len(meshlet_descriptors))
			draw_base := u32(len(meshlet_draws))

			for lod_i in 0 ..< len(s.lod_indices) {
				idx := s.lod_indices[lod_i]
				if len(idx) == 0 do continue
				md := generate_meshlets(s.records, idx, meshlet_limits)
				if !md.ok {
					meshlet_data_destroy(&md)
					return {false, fmt.tprintf("submesh %d LOD %d meshlet build failed", si, lod_i)}
				}

				lod_mesh_start := u32(len(meshlet_descriptors))
				for d in md.descriptors {
					d := d
					d.vertex_indices_offset += vtx_base
					d.triangle_indices_offset += tri_base
					append(&meshlet_descriptors, d)
				}
				for c in md.colliders do append(&meshlet_colliders, c)
				for v in md.vertex_indices do append(&meshlet_vertices, v)
				for t in md.triangles do append(&meshlet_triangles, t)
				append(&meshlet_draws, formats.Gpu_Meshlet_Draw_Descriptor {
					meshlet_offset = lod_mesh_start - mesh_base,
					meshlet_count  = u32(len(md.descriptors)),
					material_index = u32(si),
				})
				meshlet_data_destroy(&md)
			}

			meshlet_subs[si] = formats.BMESH_Meshlet_Submesh {
				vertex_index_offset   = vtx_base,
				vertex_index_count    = u32(len(meshlet_vertices)) - vtx_base,
				triangle_index_offset = tri_base,
				triangle_index_count  = u32(len(meshlet_triangles)) - tri_base,
				meshlet_offset        = mesh_base,
				meshlet_count         = u32(len(meshlet_descriptors)) - mesh_base,
				draw_offset           = draw_base,
				draw_count            = u32(len(meshlet_draws)) - draw_base,
			}
		}
		if len(meshlet_descriptors) > 0 {
			flags |= formats.BMESH_FLAG_MESHLETS
		}
	}

	hinfo := formats.BMESH_Header_Info {
		position_quant = quant_level_to_u8(ap.vertex_quant_position),
		normal_quant   = quant_level_to_u8(ap.vertex_quant_tangent),
		uv_quant       = quant_level_to_u8(ap.vertex_quant_uv),
		tangent_quant  = quant_level_to_u8(ap.vertex_quant_tangent),
		index_format   = index_format_to_u8(index_format),
		num_lods       = num_lods,
		num_submeshes  = u16(len(submeshes)),
		vertex_count   = running_vertex,
		triangle_count = triangle_count,
		vertex_stride  = u16(stride),
		reserved       = 0,
	}

	if emit_skin {
		for s in submeshes {
			for rec in s.records {
				append(&skin_indices, formats.Skin_Joint_Indices{indices = formats.skin_pack_indices(rec.joints)})
				append(&skin_weights, formats.Skin_Weights{weights = formats.skin_pack_weights(rec.weights)})
			}
		}
	}

	import_record: formats.BMESH_Import_Source
	has_import_source := len(import_source) > 0
	if has_import_source do import_record.source_offset = string_table_add(&strings, import_source)

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BMESH_SECTION_STRINGS, data = strings.bytes[:]},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_HEADER_INFO, data = mem.ptr_to_bytes(&hinfo)},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_SUBMESHES, data = mem.slice_to_bytes(sub_headers)},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_LOD_CHAIN, data = mem.slice_to_bytes(lod_records[:])},

		formats.Container_Section_Data{id = formats.BMESH_SECTION_INDICES, data = indices_data[:]},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_GPU_POSITIONS, data = mem.slice_to_bytes(gpu_positions[:])},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_GPU_ATTRIBUTES, data = mem.slice_to_bytes(gpu_attributes[:])},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_MESH_COLLIDER, data = mem.slice_to_bytes(colliders)},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_LOD_DESCRIPTORS, data = mem.slice_to_bytes(descriptors[:])},
		formats.Container_Section_Data{id = formats.BMESH_SECTION_DEQUANT, data = mem.slice_to_bytes(dequants)},
	)
	if has_import_source {
		append(&sections, formats.Container_Section_Data{
			id = formats.BMESH_SECTION_IMPORT_SOURCE,
			data = mem.ptr_to_bytes(&import_record),
		})
	}
	if has_wind {
		append(&sections, formats.Container_Section_Data{
			id = formats.BMESH_SECTION_VERTEX_WIND,
			data = mem.slice_to_bytes(gpu_wind[:]),
		})
	}
	if emit_skin {
		append(&sections,
			formats.Container_Section_Data{id = formats.BMESH_SECTION_JOINT_INDICES, data = mem.slice_to_bytes(skin_indices[:])},
			formats.Container_Section_Data{id = formats.BMESH_SECTION_WEIGHTS, data = mem.slice_to_bytes(skin_weights[:])},
		)
	}
	if (flags & formats.BMESH_FLAG_MESHLETS) != 0 {
		append(&sections,
			formats.Container_Section_Data{id = formats.BMESH_SECTION_MESHLET_SUBMESH, data = mem.slice_to_bytes(meshlet_subs)},
			formats.Container_Section_Data{id = formats.BMESH_SECTION_MESHLET_DESCRIPTORS, data = mem.slice_to_bytes(meshlet_descriptors[:])},
			formats.Container_Section_Data{id = formats.BMESH_SECTION_MESHLET_VERTICES, data = mem.slice_to_bytes(meshlet_vertices[:])},
			formats.Container_Section_Data{id = formats.BMESH_SECTION_MESHLET_TRIANGLES, data = meshlet_triangles[:]},
			formats.Container_Section_Data{id = formats.BMESH_SECTION_MESHLET_DRAWS, data = mem.slice_to_bytes(meshlet_draws[:])},
			formats.Container_Section_Data{id = formats.BMESH_SECTION_MESHLET_COLLIDERS, data = mem.slice_to_bytes(meshlet_colliders[:])},
		)
	}

	collision := cook_mesh_collision(submeshes, ap, context.allocator)
	defer cooked_collision_destroy(&collision)
	serialized_collision := collision_serialize(&collision, context.allocator)
	defer serialized_collision_destroy(&serialized_collision)
	for warning in collision.warnings {
		log.warnf("[asset_cook] %q: %s", output_path, warning)
	}
	if ap.cook_report {
		log.infof(
			"[asset_cook] %q collision: %d shape(s), %d point(s), %d index(es)",
			output_path, len(serialized_collision.shapes), len(serialized_collision.points),
			len(serialized_collision.indices),
		)
	}
	if len(serialized_collision.shapes) > 0 && len(serialized_collision.payload) > 0 {
		append(&sections, formats.Container_Section_Data {
			id   = formats.BMESH_SECTION_SIMPLE_COLLISION,
			data = serialized_collision.payload,
		})
	}

	if !formats.container_write_file(
		output_path,
		formats.BMESH_MAGIC,
		formats.BMESH_VERSION,
		flags,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}

	parts: [dynamic]string
	defer delete(parts)
	for s, si in submeshes {
		append(&parts, fmt.tprintf("S%d=%d", si, len(s.records)))
	}
	submesh_summary := cstrings.join(parts[:], " ")
	defer delete(submesh_summary)

	log.infof(
		"[asset_cook] wrote %q (%d vertices, %d submesh(es), %s, %s indices)",
		output_path,
		running_vertex,
		len(submeshes),
		submesh_summary,
		index_format == .U16 ? "u16" : "u32",
	)
	return {true, ""}
}

// normalized maps `v` from [lo, hi] onto [0, 1]. A degenerate range maps
// everything onto 0.
@(private)
normalized :: proc(v, lo, hi: f32) -> f32 {
	if hi <= lo do return 0.0
	t := (v - lo) / (hi - lo)
	return math.clamp(t, 0.0, 1.0)
}

@(private)
quant_level_to_u8 :: proc(q: Core.Quantization_Level) -> u8 {
	switch q {
	case .U8:  return 0
	case .U16: return 1
	case .F32: return 2
	}
	return 2
}

@(private)
index_format_to_u8 :: proc(f: Core.Index_Buffer_Format) -> u8 {
	switch f {
	case .U16: return 0
	case .U32: return 1
	case .Auto: return 1
	}
	return 1
}

// resolve_index_format turns the configured index format into a concrete one.
// `Auto` picks U16 when the vertex count fits in 16 bits and U32 otherwise; it
// never truncates.
resolve_index_format :: proc(requested: Core.Index_Buffer_Format, vertex_count: int) -> Core.Index_Buffer_Format {
	switch requested {
	case .U16:
		return .U16
	case .U32:
		return .U32
	case .Auto:
		if vertex_count <= 0xFFFF do return .U16
		return .U32
	}
	return .U32
}
