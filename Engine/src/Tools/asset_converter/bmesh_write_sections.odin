// Engine/src/Tools/asset_converter/bmesh_write_sections.odin
//
// Low-level .bmesh section writer. Called by bmesh_writer.odin's
// convert_asset with one cooked input per submesh.
//
// One .bmesh holds every primitive of a glTF file. Each primitive is a
// submesh: its own material, vertex range, index range and LOD chain. The
// vertex / index / dequant / collider sections are concatenations, and the
// SUBMESHES section records where each primitive starts.
//
// Section order written:
//
//   STRINGS       -- shared material / mesh name table
//   HEADER_INFO   -- counts + per-channel quantization + num_lods
//   SUBMESHES     -- one BMESH_Submesh_Header per primitive
//   LOD_CHAIN     -- one BMESH_LOD_Entry per LOD level, grouped per submesh
//   VERTICES      -- legacy CPU-side quantized vertex records
//   INDICES       -- U16 or U32 per project settings
//   JOINT_INDICES -- only when BMESH_FLAG_HAS_SKIN is set
//   WEIGHTS       -- only when BMESH_FLAG_HAS_SKIN is set
//   GPU_POSITIONS -- compact quantized positions
//   GPU_ATTRIBUTES-- compact quantized attributes
//   MESH_COLLIDER -- one Gpu_Mesh_Collider per submesh
//   LOD_DESCRIPTORS -- one Gpu_LOD_Descriptor per LOD level
//   DEQUANT       -- one Gpu_Mesh_Dequant per submesh
//
// The GPU sections hold the COMPACT layout the shader reads: 8 bytes of
// position and 8 bytes of attributes per vertex, decoded on the GPU
// through the per-submesh DEQUANT metadata. See Shared/Asset_Formats/bmesh.odin.

package asset_converter

import "core:fmt"
import "core:log"
import "core:math"
import "core:mem"
import "core:os"
import cstrings "core:strings"

import Core "../../Core"

@(private)
Write_Result :: struct {
	ok:      bool,
	message: string,
}

// Submesh_Input is one cooked primitive. The slices are borrowed from the
// caller and stay valid until write_bmesh returns.
@(private)
Submesh_Input :: struct {
	indices:       []u32,
	records:       []Vertex_Record,
	lod_indices:   [][]u32,
	lod_errors:    []f32,
	bounds:        Mesh_Bounds,
	material_name: string,
}

// write_bmesh writes the whole .bmesh file. `submeshes` must be ordered the
// same way the .bmodel entries index them.
@(private)
write_bmesh :: proc(
	output_path: string,
	submeshes: []Submesh_Input,
	ap: ^Core.Asset_Pipeline_Settings,
	emit_skin: bool,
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

	sub_headers := make([]BMESH_Submesh_Header, len(submeshes), context.allocator)
	defer delete(sub_headers)
	dequants := make([]Gpu_Mesh_Dequant, len(submeshes), context.allocator)
	defer delete(dequants)
	colliders := make([]Gpu_Mesh_Collider, len(submeshes), context.allocator)
	defer delete(colliders)
	descriptors := make([dynamic]Gpu_LOD_Descriptor, 0, len(submeshes) * 4, context.allocator)
	defer delete(descriptors)
	lod_records := make([dynamic]BMESH_LOD_Entry, 0, len(submeshes) * 4, context.allocator)
	defer delete(lod_records)
	legacy_vertices := make([dynamic]u8, 0, total_vertices * stride, context.allocator)
	defer delete(legacy_vertices)
	gpu_positions := make([dynamic]Gpu_Vertex_Position, 0, total_vertices, context.allocator)
	defer delete(gpu_positions)
	gpu_attributes := make([dynamic]Gpu_Vertex_Attributes, 0, total_vertices, context.allocator)
	defer delete(gpu_attributes)
	skin_indices := make([dynamic]Skin_Joint_Indices, 0, total_vertices, context.allocator)
	defer delete(skin_indices)
	skin_weights := make([dynamic]Skin_Weights, 0, total_vertices, context.allocator)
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

		// -- legacy CPU-side vertex section --
		vw: Vertex_Writer
		vertex_writer_init(
			&vw,
			vq,
			ap.oct_encoded_normals,
			s.bounds.pos_min, s.bounds.pos_max,
			s.bounds.uv_min,  s.bounds.uv_max,
		)
		for rec in s.records {
			tan3: [3]f32 = {rec.tangent[0], rec.tangent[1], rec.tangent[2]}
			write_vertex(&vw, rec.position, rec.normal, tan3, rec.uv, rec.tangent[3])
		}
		append(&legacy_vertices, ..vw.data[:])
		vertex_writer_destroy(&vw)

		// -- per-submesh dequantization --
		dequant := Gpu_Mesh_Dequant {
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
		dequants[si] = dequant

		// -- compact GPU vertex arrays --
		for rec in s.records {
			px := encode_unorm_u16(normalized(rec.position[0], s.bounds.pos_min[0], s.bounds.pos_max[0]), gpu_quant.position_bits)
			py := encode_unorm_u16(normalized(rec.position[1], s.bounds.pos_min[1], s.bounds.pos_max[1]), gpu_quant.position_bits)
			pz := encode_unorm_u16(normalized(rec.position[2], s.bounds.pos_min[2], s.bounds.pos_max[2]), gpu_quant.position_bits)

			append(&gpu_positions, Gpu_Vertex_Position {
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

			append(&gpu_attributes, Gpu_Vertex_Attributes {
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
		colliders[si] = Gpu_Mesh_Collider {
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
			append(&lod_records, BMESH_LOD_Entry {
				index_offset = entry_byte,
				index_count  = entry_count,
				target_error = err_v,
			})
			append(&descriptors, Gpu_LOD_Descriptor {
				index_offset  = entry_byte,
				index_count   = entry_count,
				vertex_offset = i32(running_vertex),
				target_error  = err_v,
			})
		}

		sub_headers[si] = BMESH_Submesh_Header {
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

	flags := BMESH_FLAG_LITTLE_ENDIAN
	if ap.oct_encoded_normals do flags |= BMESH_FLAG_OCT_NORMALS
	if emit_skin do flags |= BMESH_FLAG_HAS_SKIN

	hinfo := BMESH_Header_Info {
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

	// -- open output file and write --
	out, open_err := os.open(output_path, {.Write, .Create, .Trunc})
	if open_err != nil {
		return {false, fmt.tprintf("open(%q): %v", output_path, open_err)}
	}
	defer os.close(out)

	if emit_skin {
		for s in submeshes {
			for rec in s.records {
				indices: [4]u32
				for k in 0 ..< 4 do indices[k] = u32(rec.joints[k])
				append(&skin_indices, Skin_Joint_Indices{indices = indices})
				append(&skin_weights, Skin_Weights{weights = rec.weights})
			}
		}
	}

	section_count: u16 = 11
	if emit_sink_needed(emit_skin) do section_count += 2

	file_hdr := BMESH_File_Header {
		magic         = BMESH_MAGIC,
		version       = BMESH_VERSION,
		flags         = flags,
		section_count = section_count,
		reserved      = 0,
	}

	sh := make([]BMESH_Section_Header, int(section_count), context.allocator)
	defer delete(sh)
	index: int = 0
	sh[index] = {id = BMESH_SECTION_STRINGS, length = u32(len(strings.bytes))}; index += 1
	sh[index] = {id = BMESH_SECTION_HEADER_INFO, length = u32(size_of(BMESH_Header_Info))}; index += 1
	sh[index] = {id = BMESH_SECTION_SUBMESHES, length = u32(len(sub_headers) * size_of(BMESH_Submesh_Header))}; index += 1
	sh[index] = {id = BMESH_SECTION_LOD_CHAIN, length = u32(len(lod_records) * size_of(BMESH_LOD_Entry))}; index += 1
	sh[index] = {id = BMESH_SECTION_VERTICES, length = u32(len(legacy_vertices))}; index += 1
	sh[index] = {id = BMESH_SECTION_INDICES, length = u32(len(indices_data))}; index += 1
	sh[index] = {id = BMESH_SECTION_GPU_POSITIONS, length = u32(len(gpu_positions) * size_of(Gpu_Vertex_Position))}; index += 1
	sh[index] = {id = BMESH_SECTION_GPU_ATTRIBUTES, length = u32(len(gpu_attributes) * size_of(Gpu_Vertex_Attributes))}; index += 1
	sh[index] = {id = BMESH_SECTION_MESH_COLLIDER, length = u32(len(colliders) * size_of(Gpu_Mesh_Collider))}; index += 1
	sh[index] = {id = BMESH_SECTION_LOD_DESCRIPTORS, length = u32(len(descriptors) * size_of(Gpu_LOD_Descriptor))}; index += 1
	sh[index] = {id = BMESH_SECTION_DEQUANT, length = u32(len(dequants) * size_of(Gpu_Mesh_Dequant))}; index += 1
	if emit_sink_needed(emit_skin) {
		sh[index] = {id = BMESH_SECTION_JOINT_INDICES, length = u32(len(skin_indices) * size_of(Skin_Joint_Indices))}; index += 1
		sh[index] = {id = BMESH_SECTION_WEIGHTS, length = u32(len(skin_weights) * size_of(Skin_Weights))}; index += 1
	}

	if w_err := write_struct(out, &file_hdr); w_err != nil {
		return {false, fmt.tprintf("write header: %v", w_err)}
	}
	{
		table_bytes := mem.slice_to_bytes(sh)
		if w_err := write_bytes(out, table_bytes); w_err != nil {
			return {false, fmt.tprintf("write section table: %v", w_err)}
		}
	}

	// Payloads in table order.
	if w_err := write_bytes(out, strings.bytes[:]); w_err != nil do return {false, fmt.tprintf("write STRINGS: %v", w_err)}
	if w_err := write_struct(out, &hinfo); w_err != nil do return {false, fmt.tprintf("write HEADER_INFO: %v", w_err)}
	if w_err := write_struct_array(out, sub_headers); w_err != nil do return {false, fmt.tprintf("write SUBMESHES: %v", w_err)}
	if w_err := write_struct_array(out, lod_records[:]); w_err != nil do return {false, fmt.tprintf("write LOD_CHAIN: %v", w_err)}
	if w_err := write_bytes(out, legacy_vertices[:]); w_err != nil do return {false, fmt.tprintf("write VERTICES: %v", w_err)}
	if w_err := write_bytes(out, indices_data[:]); w_err != nil do return {false, fmt.tprintf("write INDICES: %v", w_err)}
	if w_err := write_struct_array(out, gpu_positions[:]); w_err != nil do return {false, fmt.tprintf("write GPU_POSITIONS: %v", w_err)}
	if w_err := write_struct_array(out, gpu_attributes[:]); w_err != nil do return {false, fmt.tprintf("write GPU_ATTRIBUTES: %v", w_err)}
	if w_err := write_struct_array(out, colliders); w_err != nil do return {false, fmt.tprintf("write MESH_COLLIDER: %v", w_err)}
	if w_err := write_struct_array(out, descriptors[:]); w_err != nil do return {false, fmt.tprintf("write LOD_DESCRIPTORS: %v", w_err)}
	if w_err := write_struct_array(out, dequants); w_err != nil do return {false, fmt.tprintf("write DEQUANT: %v", w_err)}
	if emit_sink_needed(emit_skin) {
		if w_err := write_struct_array(out, skin_indices[:]); w_err != nil do return {false, fmt.tprintf("write JOINT_INDICES: %v", w_err)}
		if w_err := write_struct_array(out, skin_weights[:]); w_err != nil do return {false, fmt.tprintf("write WEIGHTS: %v", w_err)}
	}

	parts: [dynamic]string
	defer delete(parts)
	for s, si in submeshes {
		append(&parts, fmt.tprintf("S%d=%d", si, len(s.records)))
	}
	submesh_summary := cstrings.join(parts[:], " ")

	log.infof(
		"[asset_converter] wrote %q (%d bytes, %d vertices, %d submesh(es), %s, %s indices)",
		output_path,
		file_offset(out),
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
emit_sink_needed :: proc(emit_skin: bool) -> bool {
	return emit_skin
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

// resolve_index_format turns the configured index format into a concrete
// one. `Auto` picks U16 when the vertex count fits in 16 bits and U32
// otherwise; it never truncates.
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

// ============================================================================
// Low-level file write helpers
// ============================================================================

@(private)
write_struct :: proc(h: ^os.File, s: ^$T) -> os.Error {
	data := mem.ptr_to_bytes(s)
	_, err := os.write(h, data)
	return err
}

@(private)
write_struct_array :: proc(h: ^os.File, arr: []$T) -> os.Error {
	if len(arr) == 0 do return nil
	data := mem.slice_to_bytes(arr)
	_, err := os.write(h, data)
	return err
}

@(private)
write_bytes :: proc(h: ^os.File, b: []u8) -> os.Error {
	if len(b) == 0 do return nil
	_, err := os.write(h, b)
	return err
}

@(private)
file_offset :: proc(h: ^os.File) -> int {
	pos, err := os.seek(h, 0, .Current)
	if err != nil do return -1
	return int(pos)
}
