// Engine/src/Tools/asset_cook/mesh_optimize.odin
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

package asset_cook

import "core:c"
import "core:log"
import "core:math"
import "core:slice"

import meshopt "../../dependencies/meshoptimizer"
import formats "../../Shared/Asset_Formats"
import Core "../../Core"

// Vertex_Record is the interleaved vertex record handed to meshopt as a raw
// byte buffer with a known stride:
//
//   offset  0: position  f32 x3   (12 bytes)
//   offset 12: normal    f32 x3   (12 bytes)
//   offset 24: uv        f32 x2   ( 8 bytes)
//   offset 32: tangent   f32 x4   (16 bytes) - xyz + handedness (w)
//
// The struct is intentionally not #packed: meshopt requires the vertex stride
// to be a multiple of 4 (a 129-byte packed stride made simplify return garbage
// with a zero error, so every mesh baked bogus over-simplified LODs).
Vertex_Record :: struct {
	position: [3]f32,
	normal:   [3]f32,
	uv:       [2]f32,
	tangent:  [4]f32,
	// Skin binding stays in the same stream so meshopt's remap / reorder keeps
	// each vertex's joints and weights attached. Zero for static meshes.
	joints:   [4]u8,
	weights:  [4]f32,
	// Foliage GPU wind payload. Zero for non-wind meshes.
	wind_pivot:         [3]f32,
	wind_branch:        f32,
	wind_trunk:         f32,
	wind_droop:         f32,
	wind_phase:         f32,
	wind_flutter_phase: f32,
	wind_distance:      f32,
	wind_local_c:       f32,
	wind_local_s:       f32,
	wind_leaf_local:    f32,
	wind_local_c2:      f32,
	wind_local_s2:      f32,
	// Foliage clump shading: per-vertex interior shadow (1 = fully lit) and
	// leaf-card flag (grazing-angle fade). Zero/1 for non-foliage meshes.
	foliage_shade: f32,
	foliage_card:  u8,
}

VERTEX_RECORD_STRIDE :: int(size_of(Vertex_Record))
#assert(VERTEX_RECORD_STRIDE % 4 == 0)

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
		log.warn("[asset_cook] triangle stripification is requested but the runtime draw path only supports triangle lists; ignoring it")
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

// LOD_UNCAPPED_ERROR is passed on a retry when the configured target error
// forbids every collapse. It is large enough that the simplifier is gated by
// the target triangle count instead of the error, so a coarse level still gets
// baked; the achieved error is reported honestly and the runtime selector then
// uses it (and the LOD bias) to decide when the level is acceptable.
LOD_UNCAPPED_ERROR :: f32(1.0e6)

// lod_simplify runs one simplify pass. Passing attribute_count == 0 selects the
// position-only simplifier, which is the stable path for seam-heavy meshes.
@(private)
lod_simplify :: proc(
	dst:             [^]u32,
	prev_indices:    []u32,
	base_vertices:   []Vertex_Record,
	attributes:      []f32,
	weights:         []f32,
	attribute_count: int,
	target_index_count: int,
	target_error:    f32,
	flags:           u32,
) -> (n: int, err: f32) {
	if attribute_count > 0 {
		n = int(meshopt.simplifyWithAttributes(
			dst,
			raw_data(prev_indices),
			c.size_t(len(prev_indices)),
			cast([^]f32)raw_data(base_vertices),
			c.size_t(len(base_vertices)),
			c.size_t(VERTEX_RECORD_STRIDE),
			raw_data(attributes),
			c.size_t(8 * size_of(f32)),
			raw_data(weights),
			c.size_t(attribute_count),
			nil,
			c.size_t(target_index_count),
			target_error,
			flags,
			&err,
		))
	} else {
		n = int(meshopt.simplify(
			dst,
			raw_data(prev_indices),
			c.size_t(len(prev_indices)),
			cast([^]f32)raw_data(base_vertices),
			c.size_t(len(base_vertices)),
			c.size_t(VERTEX_RECORD_STRIDE),
			c.size_t(target_index_count),
			target_error,
			flags,
			&err,
		))
	}
	return
}

// lod_simplify_sloppy is the vertex-clustering fallback. The topology-aware
// simplifier refuses to collapse some seam-heavy / non-manifold meshes at any
// error budget; clustering always produces a smaller mesh, so the level still
// exists for the runtime LOD selector.
@(private)
lod_simplify_sloppy :: proc(
	dst:             [^]u32,
	prev_indices:    []u32,
	base_vertices:   []Vertex_Record,
	target_index_count: int,
	target_error:    f32,
) -> (n: int, err: f32) {
	n = int(meshopt.simplifySloppy(
		dst,
		raw_data(prev_indices),
		c.size_t(len(prev_indices)),
		cast([^]f32)raw_data(base_vertices),
		c.size_t(len(base_vertices)),
		c.size_t(VERTEX_RECORD_STRIDE),
		nil,
		c.size_t(target_index_count),
		target_error,
		&err,
	))
	return
}

// generate_lod_chain produces one LOD level per `cfg.count`, stopping early
// when a level cannot be reduced further.
//
// LOD 0 is the optimized base mesh. Every further level is produced with the
// position-only simplifier (meshopt_simplify). When a level's configured error
// budget forbids all collapses the level is retried uncapped, and if the
// topology-aware simplifier still refuses it is baked with the vertex-clustering
// fallback (meshopt_simplifySloppy) so large seam-heavy submeshes get real
// levels instead of blank slots.
//
// The attribute-aware simplifier (meshopt_simplifyWithAttributes) is
// available via `options.simplify_attributes`, but the shared converter
// leaves it off because the prebuilt meshoptimizer.lib corrupts the heap on
// real assets; position-only output is stable.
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
		target := target_tris * 3
		target_error := cfg.target_errors[min(level, int(len(cfg.target_errors)) - 1)]
		use_attributes := attribute_count

		// Stage 1: honor the configured error budget. This is the highest-quality
		// result and is accepted as soon as it reaches the triangle target.
		n, err := lod_simplify(
			raw_data(dst), prev_indices, base_vertices, attributes, weights[:],
			use_attributes, target, target_error, simplify_flags,
		)
		// The attribute-aware simplifier can return 0 on a bad input; fall back
		// to the position-only path before giving up on the level.
		if n == 0 && use_attributes > 0 {
			use_attributes = 0
			n, err = lod_simplify(
				raw_data(dst), prev_indices, base_vertices, attributes, weights[:],
				0, target, target_error, simplify_flags,
			)
		}
		// Stage 2: the configured error budget forbade too many collapses. Ignore
		// it so the level still reaches its triangle target.
		if n > target && target_error < LOD_UNCAPPED_ERROR {
			n, err = lod_simplify(
				raw_data(dst), prev_indices, base_vertices, attributes, weights[:],
				use_attributes, target, LOD_UNCAPPED_ERROR, simplify_flags,
			)
			if n > target && use_attributes > 0 {
				use_attributes = 0
				n, err = lod_simplify(
					raw_data(dst), prev_indices, base_vertices, attributes, weights[:],
					0, target, LOD_UNCAPPED_ERROR, simplify_flags,
				)
			}
		}
		// Stage 3: permissive simplification collapses across attribute seams and
		// disjoint topology, which is what large seam-heavy submeshes need to reach
		// the target instead of stalling one step below LOD 0.
		if n > target {
			permissive_flags := simplify_flags | u32(meshopt.Simplify_Options.Permissive)
			n, err = lod_simplify(
				raw_data(dst), prev_indices, base_vertices, attributes, weights[:],
				0, target, LOD_UNCAPPED_ERROR, permissive_flags,
			)
		}
		// Stage 4: vertex clustering always produces a smaller mesh, so the level
		// is baked instead of left empty even when the topology-aware simplifier is
		// completely stuck. It writes into a scratch buffer so a failed clustering
		// pass cannot discard an earlier partial reduction.
		if n > target {
			alt := make([dynamic]u32, len(prev_indices), allocator)
			n2, err2 := lod_simplify_sloppy(
				raw_data(alt), prev_indices, base_vertices, target,
				LOD_UNCAPPED_ERROR,
			)
			if n2 > 0 && n2 < n {
				delete(dst)
				dst = alt
				n = n2
				err = err2
			} else {
				delete(alt)
			}
		}

		if n == 0 {
			log.warnf("[asset_cook] LOD %d simplification returned 0 indices; stopping chain", level)
			delete(dst)
			break
		}
		if n >= len(prev_indices) {
			// The simplifier could not remove anything: stop rather than
			// emitting a duplicated level.
			log.warnf("[asset_cook] LOD %d simplification did not reduce the triangle count; stopping chain", level)
			delete(dst)
			break
		}

		resize(&dst, n)
		append(&lod_indices, dst[:])
		append(&lod_errors, err)

		prev_indices = dst[:]
		prev_tris = n / 3
	}

	// Do not pad missing levels: the runtime derives the usable count from the
	// entries that carry indices, and an honest `lod_count` lets the Inspector
	// list exactly the levels this asset baked. The GPU descriptor table is
	// padded to ASSET_LOD_SLOTS by the loader.

	ok = true
	return
}

// ============================================================================
// Meshlets
// ============================================================================

// Meshlet_Data owns one LOD's cluster payload. All offsets inside
// `descriptors` are relative to the returned arrays, so a caller that
// concatenates several LODs rebases them.
Meshlet_Data :: struct {
	descriptors:    []formats.Gpu_Meshlet_Descriptor,
	vertex_indices: [dynamic]u32,
	triangles:      [dynamic]u8,
	colliders:      []formats.Gpu_Meshlet_Collider,
	ok:             bool,
}

meshlet_data_destroy :: proc(data: ^Meshlet_Data, allocator := context.allocator) {
	if data == nil do return
	if data.descriptors != nil do delete(data.descriptors, allocator)
	if data.vertex_indices != nil do delete(data.vertex_indices)
	if data.triangles != nil do delete(data.triangles)
	if data.colliders != nil do delete(data.colliders, allocator)
	data^ = {}
}

// Meshlet_Limits clamps cook settings to the runtime mesh shader's output
// limits (Meshlet.mesh: max_vertices = 64, max_primitives = 64).
Meshlet_Limits :: struct {
	max_vertices:  u32,
	max_triangles: u32,
	cone_weight:   f32,
}

meshlet_limits_from_settings :: proc(s: Core.Asset_Pipeline_Settings) -> Meshlet_Limits {
	limits := Meshlet_Limits {
		max_vertices  = clamp(s.meshlet_max_vertices, 4, 64),
		max_triangles = clamp(s.meshlet_max_triangles, 1, 64),
		cone_weight   = clamp(s.meshlet_cone_weight, 0, 1),
	}
	// meshopt requires a multiple of 4.
	limits.max_vertices &~= 3
	if limits.max_vertices < 4 do limits.max_vertices = 4
	return limits
}

// generate_meshlets splits one LOD index list into mesh shader clusters.
// `records` is the whole submesh vertex stream; the LOD indices index it.
// The caller owns the returned arrays.
generate_meshlets :: proc(
	records: []Vertex_Record,
	indices: []u32,
	limits:  Meshlet_Limits,
	allocator := context.allocator,
) -> (data: Meshlet_Data) {
	if len(records) == 0 || len(indices) == 0 || len(indices) % 3 != 0 do return

	bound := int(meshopt.buildMeshletsBound(
		c.size_t(len(indices)),
		c.size_t(limits.max_vertices),
		c.size_t(limits.max_triangles),
	))
	if bound <= 0 do return

	meshlets := make([]meshopt.Meshlet, bound, allocator)
	defer delete(meshlets, allocator)
	vertex_indices := make([]u32, bound * int(limits.max_vertices), allocator)
	defer delete(vertex_indices, allocator)
	triangles := make([]u8, bound * int(limits.max_triangles) * 3, allocator)
	defer delete(triangles, allocator)

	count := int(meshopt.buildMeshlets(
		raw_data(meshlets),
		raw_data(vertex_indices),
		raw_data(triangles),
		raw_data(indices),
		c.size_t(len(indices)),
		cast([^]f32)raw_data(records),
		c.size_t(len(records)),
		c.size_t(VERTEX_RECORD_STRIDE),
		c.size_t(limits.max_vertices),
		c.size_t(limits.max_triangles),
		limits.cone_weight,
	))
	if count <= 0 do return

	data.vertex_indices = make([dynamic]u32, 0, bound * int(limits.max_vertices), allocator)
	data.triangles = make([dynamic]u8, 0, bound * int(limits.max_triangles) * 3, allocator)
	descriptors := make([dynamic]formats.Gpu_Meshlet_Descriptor, 0, count, allocator)
	colliders := make([dynamic]formats.Gpu_Meshlet_Collider, 0, count, allocator)
	defer delete(descriptors)
	defer delete(colliders)

	vertex_total := 0
	for m in 0 ..< count {
		m := meshlets[m]
		if m.vertex_count == 0 || m.triangle_count == 0 do continue

		vtx := vertex_indices[m.vertex_offset:]
		tri := triangles[m.triangle_offset:]
		meshopt.optimizeMeshlet(raw_data(vtx), raw_data(tri), c.size_t(m.triangle_count), c.size_t(m.vertex_count))

		bounds := meshopt.computeMeshletBounds(
			raw_data(vtx),
			raw_data(tri),
			c.size_t(m.triangle_count),
			cast([^]f32)raw_data(records),
			c.size_t(len(records)),
			c.size_t(VERTEX_RECORD_STRIDE),
		)

		aabb_min := [3]f32{1e30, 1e30, 1e30}
		aabb_max := [3]f32{-1e30, -1e30, -1e30}
		for i in 0 ..< int(m.vertex_count) {
			p := records[vtx[i]].position
			for axis in 0 ..< 3 {
				if p[axis] < aabb_min[axis] do aabb_min[axis] = p[axis]
				if p[axis] > aabb_max[axis] do aabb_max[axis] = p[axis]
			}
		}

		append(&descriptors, formats.Gpu_Meshlet_Descriptor {
			vertex_indices_offset   = u32(vertex_total),
			vertex_count            = m.vertex_count,
			triangle_indices_offset = u32(len(data.triangles)),
			triangle_count          = m.triangle_count,
		})
		append(&colliders, formats.Gpu_Meshlet_Collider {
			center   = {bounds.center[0], bounds.center[1], bounds.center[2]},
			radius   = bounds.radius,
			aabb_min = {aabb_min[0], aabb_min[1], aabb_min[2]},
			aabb_max = {aabb_max[0], aabb_max[1], aabb_max[2]},
			apex     = {bounds.cone_apex[0], bounds.cone_apex[1], bounds.cone_apex[2]},
			cutoff   = bounds.cone_cutoff,
			axis     = {bounds.cone_axis[0], bounds.cone_axis[1], bounds.cone_axis[2]},
		})

		for i in 0 ..< int(m.vertex_count) do append(&data.vertex_indices, vtx[i])
		for i in 0 ..< int(m.triangle_count) * 3 do append(&data.triangles, tri[i])
		vertex_total += int(m.vertex_count)
	}

	if len(descriptors) == 0 {
		meshlet_data_destroy(&data, allocator)
		return
	}
	data.descriptors = make([]formats.Gpu_Meshlet_Descriptor, len(descriptors), allocator)
	copy(data.descriptors, descriptors[:])
	data.colliders = make([]formats.Gpu_Meshlet_Collider, len(colliders), allocator)
	copy(data.colliders, colliders[:])

	// The meshlet optimizer reorders within a cluster; vertex indices were
	// copied after it ran, so the copies already reflect the new order.
	data.ok = true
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
