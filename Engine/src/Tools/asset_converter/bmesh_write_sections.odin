// Engine/src/Tools/asset_converter/bmesh_write_sections.odin
//
// Low-level .bmesh section writer. Called by bmesh_writer.odin's
// convert_primitive with the optimized + quantized vertex/index data.
//
// Section order written (one or more of each, depending on flags):
//
//   STRINGS       -- shared material / mesh name table
//   HEADER_INFO   -- counts + per-channel quantization + num_lods
//   SUBMESHES     -- one BMESH_Submesh_Header per primitive
//   LOD_CHAIN     -- one BMESH_LOD_Entry per LOD level
//   VERTICES      -- legacy CPU-side quantized vertex records
//   INDICES       -- U16 or U32 per project settings
//   JOINT_INDICES -- only when BMESH_FLAG_HAS_SKIN is set
//   WEIGHTS       -- only when BMESH_FLAG_HAS_SKIN is set
//   GPU_POSITIONS -- compact quantized positions
//   GPU_ATTRIBUTES-- compact quantized attributes
//   MESH_COLLIDER -- one Gpu_Mesh_Collider
//   LOD_DESCRIPTORS -- one Gpu_LOD_Descriptor per LOD level
//   DEQUANT       -- one Gpu_Mesh_Dequant (the per-mesh decode metadata)
//
// The GPU sections hold the COMPACT layout the shader reads: 8 bytes of
// position and 8 bytes of attributes per vertex, decoded on the GPU
// through the DEQUANT metadata. See Shared/Asset_Formats/bmesh.odin.

package asset_converter

import "core:fmt"
import "core:log"
import "core:math"
import "core:mem"
import "core:os"
import cstrings "core:strings"

import Core "../../Core"
import gltf "../../dependencies/gltf"

@(private)
Write_Result :: struct {
	ok:      bool,
	message: string,
}

// write_bmesh writes the full .bmesh file for a single primitive.
// The function is internal -- it's invoked from convert_primitive in
// bmesh_writer.odin.
@(private)
write_bmesh :: proc(
	doc: ^gltf.GLTF_Document,
	prim: ^gltf.GLTF_Primitive,
	output_path: string,
	primitive_index: int,
	ap: ^Core.Asset_Pipeline_Settings,
	base_indices: []u32,
	base_vertices: []Vertex_Record,
	lod_indices: [][]u32,
	lod_errors:  []f32,
	bounds: Mesh_Bounds,
	emit_skin:   bool,
) -> Write_Result {
	// -- 1. resolve material name --
	material_name := resolve_material_name(doc, prim.material)

	vc := len(base_vertices)
	if vc == 0 {
		return {false, "no vertices to write"}
	}

	// -- 2. legacy CPU-side vertex section --
	// The runtime does not read this section (it consumes the GPU
	// sections directly), but it documents the CPU-side quantization and
	// keeps the file self-describing for tooling.
	vq := Core.vertex_quantization_view(ap)
	stride := compute_vertex_stride(vq, ap.oct_encoded_normals)

	vw: Vertex_Writer
	vertex_writer_init(
		&vw,
		vq,
		ap.oct_encoded_normals,
		bounds.pos_min, bounds.pos_max,
		bounds.uv_min,  bounds.uv_max,
	)
	defer vertex_writer_destroy(&vw)

	for vi in 0..<vc {
		rec := base_vertices[vi]
		tan3: [3]f32 = {rec.tangent[0], rec.tangent[1], rec.tangent[2]}
		write_vertex(&vw, rec.position, rec.normal, tan3, rec.uv, rec.tangent[3])
	}

	vertices_data := vw.data[:]

	// -- 3. build the compact GPU-ready vertex arrays --
	gpu_quant := gpu_quant_settings_from(ap)

	// The compact encoder stores `t = (v - min) / (max - min)` scaled to
	// 0..65535. The shader reconstructs `v = q / 65535 * scale + bias`, so
	// `scale` must be the RAW extent. Dividing the extent by 65535 here
	// made the shader divide twice, collapsing every mesh to 1/65535 of
	// its size (sub-pixel, hence "no mesh").
	dequant := Gpu_Mesh_Dequant {
		position_scale = {
			bounds.pos_max[0] - bounds.pos_min[0],
			bounds.pos_max[1] - bounds.pos_min[1],
			bounds.pos_max[2] - bounds.pos_min[2],
			0,
		},
		position_bias = {
			bounds.pos_min[0],
			bounds.pos_min[1],
			bounds.pos_min[2],
			0,
		},
		uv_scale = {
			bounds.uv_max[0] - bounds.uv_min[0],
			bounds.uv_max[1] - bounds.uv_min[1],
			0,
			0,
		},
		uv_bias = {
			bounds.uv_min[0],
			bounds.uv_min[1],
			0,
			0,
		},
	}

	gpu_positions := make([]Gpu_Vertex_Position, vc, context.allocator)
	defer delete(gpu_positions)
	gpu_attributes := make([]Gpu_Vertex_Attributes, vc, context.allocator)
	defer delete(gpu_attributes)

	for vi in 0..<vc {
		rec := base_vertices[vi]

		// -- position: 16-bit unorm over the mesh AABB --
		px := encode_unorm_u16(normalized(rec.position[0], bounds.pos_min[0], bounds.pos_max[0]), gpu_quant.position_bits)
		py := encode_unorm_u16(normalized(rec.position[1], bounds.pos_min[1], bounds.pos_max[1]), gpu_quant.position_bits)
		pz := encode_unorm_u16(normalized(rec.position[2], bounds.pos_min[2], bounds.pos_max[2]), gpu_quant.position_bits)

		gpu_positions[vi] = Gpu_Vertex_Position {
			packed = {
				(u32(px) << 16) | u32(py),
				(u32(pz) << 16) | u32(primitive_index & 0xFFFF),
			},
		}

		// -- attributes: oct normals / tangents + unorm UVs --
		normal_oct := encode_octahedral(rec.normal)
		tangent_oct := encode_octahedral({rec.tangent[0], rec.tangent[1], rec.tangent[2]})

		// The handedness lives in bit 0 of the tangent Y byte; the
		// octahedral value uses the upper 7 bits.
		handedness: u8 = 1 if rec.tangent.w >= 0 else 0
		tangent_y := (encode_unorm_oct_u8(tangent_oct[1]) & 0xFE) | handedness

		uvx := encode_unorm_u16(normalized(rec.uv[0], bounds.uv_min[0], bounds.uv_max[0]), gpu_quant.uv_bits)
		uvy := encode_unorm_u16(normalized(rec.uv[1], bounds.uv_min[1], bounds.uv_max[1]), gpu_quant.uv_bits)

		gpu_attributes[vi] = Gpu_Vertex_Attributes {
			packed = {
				u32(encode_unorm_oct_u8(normal_oct[0])) |
					(u32(encode_unorm_oct_u8(normal_oct[1])) << 8) |
					(u32(encode_unorm_oct_u8(tangent_oct[0])) << 16) |
					(u32(tangent_y) << 24),
				u32(uvx) | (u32(uvy) << 16),
			},
		}
	}

	// Mesh collider from the local AABB. The model packer recomputes
	// global colliders when it concatenates primitives.
	center: [3]f32
	half: [3]f32
	for i in 0 ..< 3 {
		center[i] = (bounds.pos_min[i] + bounds.pos_max[i]) * 0.5
		half[i] = (bounds.pos_max[i] - bounds.pos_min[i]) * 0.5
	}
	radius := math.sqrt(half[0] * half[0] + half[1] * half[1] + half[2] * half[2])
	mesh_collider := Gpu_Mesh_Collider {
		center   = {center[0], center[1], center[2]},
		radius   = radius,
		aabb_min = {bounds.pos_min[0], bounds.pos_min[1], bounds.pos_min[2]},
		aabb_max = {bounds.pos_max[0], bounds.pos_max[1], bounds.pos_max[2]},
	}

	// -- 4. flatten LOD index buffer into a single INDICES section --
	// Each LOD's index range is recorded in LOD_CHAIN; the INDICES
	// section concatenates them.
	//
	// The index format is resolved here: `Auto` picks U16 when the
	// model's vertex count fits in 16 bits and U32 otherwise. It never
	// truncates.
	index_format := resolve_index_format(ap.index_buffer_format, vc)

	indices_data, lod_records, err := flatten_lod_indices(
		lod_indices, lod_errors,
		index_format,
	)
	defer delete(indices_data)
	defer delete(lod_records)
	if len(err) > 0 {
		return {false, err}
	}

	// -- 5. compute header info flags --
	flags := BMESH_FLAG_LITTLE_ENDIAN
	if ap.oct_encoded_normals do flags |= BMESH_FLAG_OCT_NORMALS
	if emit_skin do flags |= BMESH_FLAG_HAS_SKIN

	hinfo := BMESH_Header_Info {
		position_quant = quant_level_to_u8(ap.vertex_quant_position),
		normal_quant   = quant_level_to_u8(ap.vertex_quant_tangent),
		uv_quant       = quant_level_to_u8(ap.vertex_quant_uv),
		tangent_quant  = quant_level_to_u8(ap.vertex_quant_tangent),
		index_format   = index_format_to_u8(index_format),
		num_lods       = u16(len(lod_records)),
		num_submeshes  = 1, // one primitive per .bmesh in v1
		vertex_count   = u32(vc),
		triangle_count = u32(lod_records[0].index_count / 3),
		vertex_stride  = u16(stride),
		reserved       = 0,
	}

	// -- 6. build the section payloads (lazy; written below) --
	strings: String_Table
	string_table_init(&strings)
	defer string_table_destroy(&strings)
	mat_off := string_table_add(&strings, material_name)
	mesh_off := string_table_add(&strings, doc.meshes[0].name)

	submesh := BMESH_Submesh_Header {
		material_name_offset = mat_off,
		index_offset         = 0,
		index_count          = u32(lod_records[0].index_count),
	}

	_ = mesh_off // reserved for future top-level mesh name lookup

	// -- 7. open output file and write --
	out, open_err := os.open(output_path, {.Write, .Create, .Trunc})
	if open_err != nil {
		return {false, fmt.tprintf("open(%q): %v", output_path, open_err)}
	}
	defer os.close(out)

	// --- 7a. file header ---
	// The section table is fully known before the first payload byte: every
	// length is derived from an already-built array. Write header + table in
	// one pass so there is no seek/backpatch step (which previously wrote
	// pointer-sized garbage into the table).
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
	sh[index] = {id = BMESH_SECTION_SUBMESHES, length = u32(size_of(BMESH_Submesh_Header))}; index += 1
	sh[index] = {id = BMESH_SECTION_LOD_CHAIN, length = u32(len(lod_records) * size_of(BMESH_LOD_Entry))}; index += 1
	sh[index] = {id = BMESH_SECTION_VERTICES, length = u32(len(vertices_data))}; index += 1
	sh[index] = {id = BMESH_SECTION_INDICES, length = u32(len(indices_data))}; index += 1
	sh[index] = {id = BMESH_SECTION_GPU_POSITIONS, length = u32(len(gpu_positions) * size_of(Gpu_Vertex_Position))}; index += 1
	sh[index] = {id = BMESH_SECTION_GPU_ATTRIBUTES, length = u32(len(gpu_attributes) * size_of(Gpu_Vertex_Attributes))}; index += 1
	sh[index] = {id = BMESH_SECTION_MESH_COLLIDER, length = u32(size_of(Gpu_Mesh_Collider))}; index += 1
	sh[index] = {id = BMESH_SECTION_LOD_DESCRIPTORS, length = u32(len(lod_records) * size_of(Gpu_LOD_Descriptor))}; index += 1
	sh[index] = {id = BMESH_SECTION_DEQUANT, length = u32(size_of(Gpu_Mesh_Dequant))}; index += 1
	if emit_sink_needed(emit_skin) {
		sh[index] = {id = BMESH_SECTION_JOINT_INDICES, length = 0}; index += 1
		sh[index] = {id = BMESH_SECTION_WEIGHTS, length = 0}; index += 1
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

	// --- 7b. write each payload in table order ---
	slot: int = 0
	// 1. STRINGS
	sh[slot].id = BMESH_SECTION_STRINGS
	if w_err := write_bytes(out, strings.bytes[:]); w_err != nil {
		return {false, fmt.tprintf("write STRINGS: %v", w_err)}
	}
	sh[slot].length = u32(len(strings.bytes))
	slot += 1

	// 2. HEADER_INFO
	sh[slot].id = BMESH_SECTION_HEADER_INFO
	if w_err := write_struct(out, &hinfo); w_err != nil {
		return {false, fmt.tprintf("write HEADER_INFO: %v", w_err)}
	}
	sh[slot].length = u32(size_of(BMESH_Header_Info))
	slot += 1

	// 3. SUBMESHES
	sh[slot].id = BMESH_SECTION_SUBMESHES
	if w_err := write_struct(out, &submesh); w_err != nil {
		return {false, fmt.tprintf("write SUBMESHES: %v", w_err)}
	}
	sh[slot].length = u32(size_of(BMESH_Submesh_Header))
	slot += 1

	// 4. LOD_CHAIN
	sh[slot].id = BMESH_SECTION_LOD_CHAIN
	sh[slot].length = u32(len(lod_records) * size_of(BMESH_LOD_Entry))
	if w_err := write_struct_array(out, lod_records[:]); w_err != nil {
		return {false, fmt.tprintf("write LOD_CHAIN: %v", w_err)}
	}
	slot += 1

	// 5. VERTICES
	sh[slot].id = BMESH_SECTION_VERTICES
	if w_err := write_bytes(out, vertices_data); w_err != nil {
		return {false, fmt.tprintf("write VERTICES: %v", w_err)}
	}
	sh[slot].length = u32(len(vertices_data))
	slot += 1

	// 6. INDICES
	sh[slot].id = BMESH_SECTION_INDICES
	if w_err := write_bytes(out, indices_data[:]); w_err != nil {
		return {false, fmt.tprintf("write INDICES: %v", w_err)}
	}
	sh[slot].length = u32(len(indices_data))
	slot += 1

	// 7. GPU_VERTEX_POSITIONS
	sh[slot].id = BMESH_SECTION_GPU_POSITIONS
	{
		bytes := mem.slice_to_bytes(gpu_positions)
		if w_err := write_bytes(out, bytes); w_err != nil {
			return {false, fmt.tprintf("write GPU_POSITIONS: %v", w_err)}
		}
		sh[slot].length = u32(len(bytes))
	}
	slot += 1

	// 8. GPU_VERTEX_ATTRIBUTES
	sh[slot].id = BMESH_SECTION_GPU_ATTRIBUTES
	{
		bytes := mem.slice_to_bytes(gpu_attributes)
		if w_err := write_bytes(out, bytes); w_err != nil {
			return {false, fmt.tprintf("write GPU_ATTRIBUTES: %v", w_err)}
		}
		sh[slot].length = u32(len(bytes))
	}
	slot += 1

	// 9. MESH_COLLIDER
	sh[slot].id = BMESH_SECTION_MESH_COLLIDER
	{
		collider := mesh_collider
		if w_err := write_struct(out, &collider); w_err != nil {
			return {false, fmt.tprintf("write MESH_COLLIDER: %v", w_err)}
		}
		sh[slot].length = u32(size_of(Gpu_Mesh_Collider))
	}
	slot += 1

	// 10. LOD_DESCRIPTORS
	sh[slot].id = BMESH_SECTION_LOD_DESCRIPTORS
	{
		descriptors := make([]Gpu_LOD_Descriptor, len(lod_records), context.allocator)
		defer delete(descriptors)
		for entry, i in lod_records {
			descriptors[i] = Gpu_LOD_Descriptor {
				index_offset  = entry.index_offset,
				index_count   = entry.index_count,
				vertex_offset = 0,
				target_error  = entry.target_error,
			}
		}
		bytes := mem.slice_to_bytes(descriptors)
		if w_err := write_bytes(out, bytes); w_err != nil {
			return {false, fmt.tprintf("write LOD_DESCRIPTORS: %v", w_err)}
		}
		sh[slot].length = u32(len(bytes))
	}
	slot += 1

	// 11. DEQUANT
	sh[slot].id = BMESH_SECTION_DEQUANT
	{
		dequant_data := dequant
		if w_err := write_struct(out, &dequant_data); w_err != nil {
			return {false, fmt.tprintf("write DEQUANT: %v", w_err)}
		}
		sh[slot].length = u32(size_of(Gpu_Mesh_Dequant))
	}
	slot += 1

	// (Optional) 12. JOINT_INDICES + 13. WEIGHTS
	if emit_sink_needed(emit_skin) {
		// TODO(skin): pull JOINTS_0 + WEIGHTS_0 from the primitive,
		// quantize per `bone_weight_format`, write both sections.
		sh[slot].id = BMESH_SECTION_JOINT_INDICES
		sh[slot].length = 0
		slot += 1
		sh[slot].id = BMESH_SECTION_WEIGHTS
		sh[slot].length = 0
		slot += 1
	}

	// The section table was written before the payloads; nothing to patch.

	// LOD summary: the triangle count per level is the evidence that the
	// chain actually reduces.
	parts: [dynamic]string
	defer delete(parts)
	for entry, i in lod_records {
		append(&parts, fmt.tprintf("L%d=%d", i, entry.index_count / 3))
	}
	lod_summary := cstrings.join(parts[:], " ")

	log.infof(
		"[asset_converter] wrote %q (%d bytes, %d vertices, %s, %s indices)",
		output_path,
		file_offset(out),
		vc,
		lod_summary,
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
// LOD index flattening
// ============================================================================

@(private)
flatten_lod_indices :: proc(
	lod_indices: [][]u32,
	lod_errors:  []f32,
	format: Core.Index_Buffer_Format,
) -> (
	data: [dynamic]u8,
	lods: [dynamic]BMESH_LOD_Entry,
	err: string,
) {
	data = make([dynamic]u8, context.allocator)
	lods = make([dynamic]BMESH_LOD_Entry, context.allocator)

	stride := u32(2) if format == .U16 else u32(4)
	off: u32 = 0

	for lod_i in 0..<len(lod_indices) {
		idx := lod_indices[lod_i]
		if len(idx) == 0 {
			// A padded (empty) LOD level: keep the descriptor so the
			// table keeps its shape, but contribute no indices.
			err_v: f32 = 0
			if lod_i < len(lod_errors) do err_v = lod_errors[lod_i]
			append(&lods, BMESH_LOD_Entry {
				index_offset = off,
				index_count  = 0,
				target_error = err_v,
			})
			continue
		}
		if len(idx) % 3 != 0 {
			delete(data); delete(lods)
			return {}, {}, fmt.tprintf("LOD %d index count %d not a multiple of 3", lod_i, len(idx))
		}

		err_v: f32 = 0
		if lod_i < len(lod_errors) do err_v = lod_errors[lod_i]

		switch format {
		case .U16:
			for x in idx {
				if x > 0xFFFF {
					delete(data); delete(lods)
					return {}, {}, fmt.tprintf(
						"LOD %d has index %d > 65535; switch project settings to U32 indices",
						lod_i, x,
					)
				}
				v: u16 = u16(x)
				buf: [2]u8 = transmute([2]u8)v
				for b in buf do append(&data, b)
			}
		case .U32, .Auto:
			for x in idx {
				buf: [4]u8 = transmute([4]u8)x
				for b in buf do append(&data, b)
			}
		}

		append(&lods, BMESH_LOD_Entry {
			index_offset = off,
			index_count  = u32(len(idx)),
			target_error = err_v,
		})
		off += u32(len(idx)) * stride
	}

	return data, lods, ""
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
