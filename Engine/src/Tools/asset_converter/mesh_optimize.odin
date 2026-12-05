// Engine/src/Tools/asset_converter/mesh_optimize.odin
//
// Vertex cache / fetch / LOD generation pipeline built on top of
// zeux/meshoptimizer. Drives:
//
//   - vertex remap            (meshopt_generateVertexRemapMulti)
//   - degenerate triangle prune(meshopt_filterIndexBufferMulti)
//   - vertex cache reordering  (meshopt_optimizeVertexCache)
//   - vertex fetch reindexing  (meshopt_optimizeVertexFetch)
//   - overdraw reordering      (meshopt_optimizeOverdraw)
//   - LOD chain generation     (meshopt_simplifyWithAttributes)
//
// THE INTERLEAVED VERTEX STREAM IS THE POINT.
//
// The previous pipeline ran meshopt_optimizeVertexFetch on the POSITION
// array only, then indexed the normal / UV / tangent arrays with the
// remapped vertex index. Every mesh whose fetch pass changed the vertex
// order therefore had scrambled normals and UVs - which is exactly the
// "is it textured correctly" bug.
//
// Now every attribute lives in ONE Vertex_Record. The remap, the cache
// reorder, the fetch reorder and the simplifier all operate on that
// single stream, so the attributes cannot drift apart: there is only one
// index space and one vertex order.
//
// This pipeline is the only place meshopt is used -- the runtime
// renderer never links meshoptimizer. The .bmesh file is the
// hand-off.

package asset_converter

import "core:c"
import "core:log"
import "core:math"
import "core:slice"

import meshopt "../../dependencies/meshoptimizer"
import Core "../../Core"

// Vertex_Record is the interleaved vertex record.
//
// The layout is fixed so it can be handed to meshopt as a raw byte
// buffer with a known stride:
//
//   offset  0: position  f32 x3   (12 bytes)
//   offset 12: normal    f32 x3   (12 bytes)
//   offset 24: uv        f32 x2   ( 8 bytes)
//   offset 32: tangent   f32 x4   (16 bytes) - xyz + handedness (w)
//
// Total stride: 48 bytes.
Vertex_Record :: struct #packed {
	position: [3]f32,
	normal:   [3]f32,
	uv:       [2]f32,
	tangent:  [4]f32,
	// Skin binding stays in the same stream so meshopt's remap / reorder keeps
	// each vertex's joints and weights attached. Zero for static meshes.
	joints:   [4]u8,
	weights:  [4]f32,
}

VERTEX_RECORD_STRIDE :: int(size_of(Vertex_Record))

// Mesh_Opt_Options controls the optimization stages. Every flag comes
// from the project's [asset_pipeline] section.
Mesh_Opt_Options :: struct {
	vertex_cache_reordering:  bool,
	vertex_fetch_optimization: bool,
	overdraw_reordering:      bool,
	overdraw_threshold:       f32, // 0 disables overdraw optimization
	simplify_attributes:      bool,
	weight_normal:            f32,
	weight_uv:                f32,
	weight_tangent:           f32,
	lock_border:              bool,
	generate_tangents:        bool,
	triangle_stripification:  bool,
}

// LOD_Config describes the LOD chain to generate.
LOD_Config :: struct {
	count:          u32,
	ratio_mode:     Core.Lod_Ratio_Mode,
	simplification: f32,
	// target_errors holds one relative simplification error target per
	// level (index 0 = LOD 0, which is never simplified).
	target_errors: [Core.LOD_TARGET_ERROR_COUNT]f32,
}

// LOD_Level describes one generated LOD (kept for the cook report).
LOD_Level :: struct {
	target_ratio:  f32, // 0..1; ratio of the base triangle count
	target_error:  f32, // meshopt target_error (relative)
}

// ============================================================================
// Single-mesh optimization pass
// ============================================================================

// Optimize a triangle list in place: remap -> filter -> cache reorder ->
// fetch reorder -> optional overdraw reorder.
//
// `indices_in` and `vertices_in` describe the SOURCE mesh. The returned
// slices are freshly allocated; the caller owns them.
//
// Returns true on success.
optimize_mesh :: proc(
	indices_in:  []u32,
	vertices_in: []Vertex_Record,
	options:     Mesh_Opt_Options,
	allocator := context.allocator,
) -> (
	indices_out: []u32,
	vertices_out: []Vertex_Record,
	ok: bool,
) {
	if len(indices_in) == 0 || len(vertices_in) == 0 do return nil, nil, false
	if len(indices_in) % 3 != 0 do return nil, nil, false

	vertex_count := len(vertices_in)

	// -- 1. remap (deduplicate vertices, compact the index space) --
	// One stream: the interleaved record. Because every attribute is in
	// the record, a single remap keeps them aligned by construction.
	remap := make([]u32, vertex_count, allocator)
	defer delete(remap)

	streams: [1]meshopt.Stream
	streams[0] = meshopt.Stream {
		data   = raw_data(vertices_in),
		size   = c.size_t(VERTEX_RECORD_STRIDE),
		stride = c.size_t(VERTEX_RECORD_STRIDE),
	}

	unique := int(meshopt.generateVertexRemapMulti(
		raw_data(remap),
		raw_data(indices_in),
		c.size_t(len(indices_in)),
		c.size_t(vertex_count),
		raw_data(streams[:]),
		c.size_t(len(streams)),
	))
	if unique == 0 do return nil, nil, false

	remapped_vertices := make([dynamic]Vertex_Record, unique, allocator)
	defer if !ok { delete(remapped_vertices) }
	meshopt.remapVertexBuffer(
		raw_data(remapped_vertices),
		raw_data(vertices_in),
		c.size_t(vertex_count),
		c.size_t(VERTEX_RECORD_STRIDE),
		raw_data(remap),
	)

	remapped_indices := make([dynamic]u32, len(indices_in), allocator)
	defer if !ok { delete(remapped_indices) }
	meshopt.remapIndexBuffer(
		raw_data(remapped_indices),
		raw_data(indices_in),
		c.size_t(len(indices_in)),
		raw_data(remap),
	)

	// -- 2. drop degenerate / duplicate triangles --
	filtered := make([dynamic]u32, len(remapped_indices), allocator)
	defer if !ok { delete(filtered) }

	filtered_streams: [1]meshopt.Stream
	filtered_streams[0] = meshopt.Stream {
		data   = raw_data(remapped_vertices),
		size   = c.size_t(VERTEX_RECORD_STRIDE),
		stride = c.size_t(VERTEX_RECORD_STRIDE),
	}

	kept := int(meshopt.filterIndexBufferMulti(
		raw_data(filtered),
		raw_data(remapped_indices),
		c.size_t(len(remapped_indices)),
		c.size_t(unique),
		raw_data(filtered_streams[:]),
		c.size_t(len(filtered_streams)),
	))
	if kept == 0 do return nil, nil, false
	resize(&filtered, kept)

	// -- 3. vertex cache reorder --
	indices := make([dynamic]u32, kept, allocator)
	defer if !ok { delete(indices) }

	if options.vertex_cache_reordering {
		meshopt.optimizeVertexCache(
			raw_data(indices),
			raw_data(filtered),
			c.size_t(kept),
			c.size_t(unique),
		)
	} else {
		copy(indices[:], filtered[:])
	}

	// -- 4. vertex fetch reorder (also compacts) --
	// The vertex buffer AND the index buffer move together, so the
	// attributes stay attached to their vertex.
	vertices := make([dynamic]Vertex_Record, unique, allocator)
	defer if !ok { delete(vertices) }

	new_vc := int(meshopt.optimizeVertexFetch(
		raw_data(vertices),
		raw_data(indices),
		c.size_t(kept),
		raw_data(remapped_vertices),
		c.size_t(unique),
		c.size_t(VERTEX_RECORD_STRIDE),
	))
	if new_vc == 0 do return nil, nil, false
	resize(&vertices, new_vc)

	// -- 5. optional overdraw reorder --
	if options.overdraw_reordering && options.overdraw_threshold > 0 {
		over := make([]u32, kept, allocator)
		defer if !ok { delete(over) }
		meshopt.optimizeOverdraw(
			raw_data(over),
			raw_data(indices),
			c.size_t(kept),
			cast([^]f32)raw_data(vertices),
			c.size_t(new_vc),
			c.size_t(VERTEX_RECORD_STRIDE),
			options.overdraw_threshold,
		)
		copy(indices[:], over[:])
	}

	// -- 6. stripification is rejected --
	// The traditional draw path issues triangle lists and binds no strip
	// topology, so a stripped index buffer would render garbage. The
	// setting stays in the schema but the converter refuses it instead of
	// silently producing a broken mesh.
	if options.triangle_stripification {
		log.warn("[asset_converter] triangle stripification is requested but the runtime draw path only supports triangle lists; ignoring it")
	}

	indices_out = indices[:]
	vertices_out = vertices[:]
	ok = true
	return
}

// ============================================================================
// Tangent generation
// ============================================================================

// generate_vertex_tangents fills the tangent component of every record
// using meshopt_generateTangents. The position/normal/uv streams are
// passed with their own strides so the generator can be used on the
// interleaved record directly.
//
// IMPORTANT: the vendored meshoptimizer computes tangent vectors PER
// CORNER (4 floats per index, i.e. `index_count * 4`), not per vertex.
// A previous version allocated `vertex_count * 4` floats and treated the
// result as per-vertex; because a triangle mesh has about three corners
// per vertex that buffer overflowed the heap on the first primitive
// without source tangents (the 0xC0000374 crash). The per-corner result
// is now accumulated back onto the vertices here: `t.xyz * t.w` keeps
// mirrored UV seams from cancelling out, and the handedness is the sign
// of the summed orientation.
//
// Returns false when the mesh has no usable UVs or invalid indices (the
// caller then keeps the default tangent).
generate_vertex_tangents :: proc(
	vertices: []Vertex_Record,
	indices: []u32,
) -> bool {
	if len(vertices) == 0 || len(indices) == 0 do return false
	if len(indices) % 3 != 0 do return false

	// The generator writes one 4-float tangent per CORNER.
	tangents := make([]f32, len(indices) * 4, context.allocator)
	defer delete(tangents)

	base := uintptr(raw_data(vertices))
	positions_ptr := cast([^]f32)base
	normals_ptr   := cast([^]f32)(base + uintptr(offset_of(Vertex_Record, normal)))
	uvs_ptr       := cast([^]f32)(base + uintptr(offset_of(Vertex_Record, uv)))

	// Invalid indices would make meshopt read past the vertex buffer and
	// write past the tangent buffer; reject them before the call.
	for idx in indices {
		if int(idx) >= len(vertices) do return false
	}

	meshopt.generateTangents(
		raw_data(tangents),
		raw_data(indices),
		c.size_t(len(indices)),
		positions_ptr,
		c.size_t(len(vertices)),
		c.size_t(VERTEX_RECORD_STRIDE),
		normals_ptr,
		c.size_t(VERTEX_RECORD_STRIDE),
		uvs_ptr,
		c.size_t(VERTEX_RECORD_STRIDE),
		0,
	)

	// Accumulate the per-corner tangents onto their vertices.
	// `.w` is +/-1 (or 0 for degenerate corners); multiplying by it makes
	// mirrored UV corners agree before summation instead of cancelling.
	sums := make([][3]f32, len(vertices), context.allocator)
	defer delete(sums)
	sign := make([]f32, len(vertices), context.allocator)
	defer delete(sign)

	for corner in 0..<len(indices) {
		vi := int(indices[corner])
		t := tangents[corner * 4:][:4]
		s := sums[vi]
		s[0] += t[0] * t[3]
		s[1] += t[1] * t[3]
		s[2] += t[2] * t[3]
		sums[vi] = s
		sign[vi] += t[3]
	}

	for v in 0..<len(vertices) {
		s := sums[v]
		length := math.sqrt(s[0]*s[0] + s[1]*s[1] + s[2]*s[2])
		if length > 1e-8 {
			vertices[v].tangent = {
				s[0] / length,
				s[1] / length,
				s[2] / length,
				sign[v] >= 0 ? 1.0 : -1.0,
			}
		} else {
			// Degenerate / UV-less corner: keep a usable orthonormal frame.
			vertices[v].tangent = {1, 0, 0, 1}
		}
	}
	return true
}

// ============================================================================
// LOD chain generation
// ============================================================================

// generate_lod_chain produces exactly `cfg.count` LOD levels.
//
// LOD 0 is the optimized base mesh. Every further level is produced by
// meshopt_simplifyWithAttributes (or meshopt_simplify when the
// attribute-aware path is disabled) with the attribute weights from the
// project settings.
//
// The chain stops early when the simplifier reports an error above the
// level's target or when the index count stops decreasing; the missing
// levels are padded with empty index ranges so the descriptor table
// keeps its shape.
//
// The caller owns the returned `lod_indices[i]` slices.
generate_lod_chain :: proc(
	base_indices:  []u32,
	base_vertices: []Vertex_Record,
	cfg:           LOD_Config,
	options:       Mesh_Opt_Options,
	allocator := context.allocator,
) -> (
	lod_indices: [dynamic][]u32,
	lod_errors:  [dynamic]f32,
	ok: bool,
) {
	lod_indices = make([dynamic][]u32, allocator)
	lod_errors  = make([dynamic]f32, allocator)

	// LOD 0 = base mesh.
	append(&lod_indices, slice.clone(base_indices, allocator))
	append(&lod_errors, 0.0)

	if cfg.count <= 1 {
		ok = true
		return
	}

	// Attribute buffer for the attribute-aware simplifier:
	//   normal.xyz | uv.xy | tangent.xyz  (8 floats per vertex)
	attributes: []f32
	weights: [8]f32
	attribute_count := 0

	if options.simplify_attributes {
		attributes = make([]f32, len(base_vertices) * 8, allocator)
		defer delete(attributes)
		for v in 0..<len(base_vertices) {
			off := v * 8
			attributes[off + 0] = base_vertices[v].normal[0]
			attributes[off + 1] = base_vertices[v].normal[1]
			attributes[off + 2] = base_vertices[v].normal[2]
			attributes[off + 3] = base_vertices[v].uv[0]
			attributes[off + 4] = base_vertices[v].uv[1]
			attributes[off + 5] = base_vertices[v].tangent[0]
			attributes[off + 6] = base_vertices[v].tangent[1]
			attributes[off + 7] = base_vertices[v].tangent[2]
		}
		weights = {
			options.weight_normal,
			options.weight_normal,
			options.weight_normal,
			options.weight_uv,
			options.weight_uv,
			options.weight_tangent,
			options.weight_tangent,
			options.weight_tangent,
		}
		attribute_count = 8
	}

	simplify_flags: u32 = 0
	if options.lock_border do simplify_flags |= u32(meshopt.Simplify_Options.LockBorder)

	base_tris := len(base_indices) / 3
	prev_indices := base_indices
	prev_tris := base_tris

	for level in 1 ..< int(cfg.count) {
		if len(prev_indices) == 0 do break

		// The ratio is measured either from LOD 0 (BaseRelative) or from
		// the previous level (Sequential).
		ratio: f32
		switch cfg.ratio_mode {
		case .BaseRelative:
			ratio = 1.0
			for _ in 0 ..< level do ratio *= cfg.simplification
		case .Sequential:
			ratio = cfg.simplification
		}

		target_tris := int(f32(base_tris) * ratio)
		if cfg.ratio_mode == .Sequential {
			target_tris = int(f32(prev_tris) * ratio)
		}
		if target_tris < 1 do target_tris = 1
		if target_tris >= prev_tris {
			// Nothing left to remove: stop the chain.
			break
		}

		dst := make([dynamic]u32, len(prev_indices), allocator)
		err: f32
		n: int
		if attribute_count > 0 {
			n = int(meshopt.simplifyWithAttributes(
				raw_data(dst),
				raw_data(prev_indices),
				c.size_t(len(prev_indices)),
				cast([^]f32)raw_data(base_vertices),
				c.size_t(len(base_vertices)),
				c.size_t(VERTEX_RECORD_STRIDE),
				raw_data(attributes),
				c.size_t(8 * size_of(f32)),
				raw_data(weights[:]),
				c.size_t(attribute_count),
				nil,
				c.size_t(target_tris * 3),
				cfg.target_errors[min(level, int(len(cfg.target_errors)) - 1)],
				simplify_flags,
				&err,
			))
		} else {
			n = int(meshopt.simplify(
				raw_data(dst),
				raw_data(prev_indices),
				c.size_t(len(prev_indices)),
				cast([^]f32)raw_data(base_vertices),
				c.size_t(len(base_vertices)),
				c.size_t(VERTEX_RECORD_STRIDE),
				c.size_t(target_tris * 3),
				cfg.target_errors[min(level, int(len(cfg.target_errors)) - 1)],
				simplify_flags,
				&err,
			))
		}

		if n == 0 {
			log.warnf("[asset_converter] LOD %d simplification returned 0 indices; stopping chain", level)
			delete(dst)
			break
		}
		if n >= len(prev_indices) {
			// The simplifier could not remove anything: stop rather than
			// emitting a duplicated level.
			log.warnf("[asset_converter] LOD %d simplification did not reduce the triangle count; stopping chain", level)
			delete(dst)
			break
		}

		resize(&dst, n)
		append(&lod_indices, dst[:])
		append(&lod_errors, err)

		prev_indices = dst[:]
		prev_tris = n / 3
	}

	// Pad the missing levels so the descriptor table keeps a stable shape.
	for len(lod_indices) < int(cfg.count) {
		append(&lod_indices, nil)
		append(&lod_errors, 0.0)
	}

	ok = true
	return
}

// ============================================================================
// Stats (for the cook report)
// ============================================================================

Mesh_Stats :: struct {
	acmr: f32, // average cached mesh ratio (0.5..3.0)
	atvr: f32, // average transformed-to-vertex ratio (1.0..6.0)
	overfetch: f32,
	vertex_count: int,
	triangle_count: int,
	index_count: int,
}

compute_mesh_stats :: proc(indices: []u32, vertices: []Vertex_Record) -> Mesh_Stats {
	stats: Mesh_Stats
	stats.triangle_count = len(indices) / 3
	stats.index_count    = len(indices)
	stats.vertex_count   = len(vertices)
	if stats.vertex_count == 0 do return stats

	cache := meshopt.analyzeVertexCache(
		raw_data(indices),
		c.size_t(len(indices)),
		c.size_t(stats.vertex_count),
		meshopt.DEFAULT_CACHE_SIZE,
		meshopt.DEFAULT_WARP_SIZE,
		0,
	)
	stats.acmr = cache.acmr
	stats.atvr = cache.atvr

	fetch := meshopt.analyzeVertexFetch(
		raw_data(indices),
		c.size_t(len(indices)),
		c.size_t(stats.vertex_count),
		c.size_t(VERTEX_RECORD_STRIDE),
	)
	stats.overfetch = fetch.overfetch

	return stats
}
