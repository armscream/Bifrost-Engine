// Engine/src/Tools/asset_cook/collision_cook.odin
//
// glTF-independent collision cooking. Takes cooked submeshes and the project's
// collision settings and produces simple collision shapes for the additive
// `.bmesh` / `.bSKM` SIMPLE_COLLISION section. Collision always comes from the
// LOD0 mesh geometry, never from render LODs.

package asset_cook

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:slice"
import b3 "vendor:box3d"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"
import meshopt "../../dependencies/meshoptimizer"

Cooked_Collision_Shape :: struct {
	type:           u8,
	flags:          u8,
	submesh:        u16,
	local_position: [3]f32,
	local_rotation: [4]f32,
	local_scale:    [3]f32,
	params:         [8]f32,
	// Convex hull points or complex mesh vertices in cooked model space.
	points:         [][3]f32,
	// Complex mesh triangle indices local to `points`.
	indices:        []u32,
}

Cooked_Collision :: struct {
	allocator: runtime.Allocator,
	shapes:    [dynamic]Cooked_Collision_Shape,
	warnings:  [dynamic]string,
}

cooked_collision_destroy :: proc(c: ^Cooked_Collision) {
	if c == nil do return
	allocator := c.allocator
	for shape in c.shapes {
		if shape.points != nil do delete(shape.points, allocator)
		if shape.indices != nil do delete(shape.indices, allocator)
	}
	if c.shapes != nil do delete(c.shapes)
	for warning in c.warnings do delete(warning, allocator)
	if c.warnings != nil do delete(c.warnings)
	c^ = {}
}

// cook_mesh_collision generates collision for every submesh. A submesh that
// cannot be hulled or decomposed falls back to its bounds box so a valid mesh
// always exposes at least one simple collider; every fallback records a warning.
cook_mesh_collision :: proc(
	submeshes: []Cook_Submesh,
	ap: ^Core.Asset_Pipeline_Settings,
	allocator := context.allocator,
) -> (cooked: Cooked_Collision) {
	cooked.allocator = allocator
	cooked.shapes = make([dynamic]Cooked_Collision_Shape, 0, max(len(submeshes), 1), allocator)
	cooked.warnings = make([dynamic]string, 0, allocator)

	settings := Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	if ap != nil do settings = ap^

	if settings.collision_mode == .None {
		if len(submeshes) > 0 {
			collision_warn(&cooked, "collision disabled (collision_mode = None); no collision generated")
		}
		return
	}

	max_hulls := settings.collision_max_hulls
	if max_hulls < 1 {
		collision_warn(&cooked, "collision_max_hulls %d clamped to 1", max_hulls)
		max_hulls = 1
	} else if max_hulls > Core.ASSET_COLLISION_MAX_HULLS_LIMIT {
		collision_warn(
			&cooked,
			"collision_max_hulls %d exceeds cap %d; using cap",
			max_hulls, Core.ASSET_COLLISION_MAX_HULLS_LIMIT,
		)
		max_hulls = Core.ASSET_COLLISION_MAX_HULLS_LIMIT
	}
	max_vertices := settings.collision_max_vertices
	if max_vertices < 4 {
		collision_warn(&cooked, "collision_max_vertices %d clamped to 4", max_vertices)
		max_vertices = 4
	} else if max_vertices > Core.PHYSICS_MAX_CONVEX_HULL_VERTICES {
		collision_warn(
			&cooked,
			"collision_max_vertices %d exceeds cap %d; using cap",
			max_vertices, Core.PHYSICS_MAX_CONVEX_HULL_VERTICES,
		)
		max_vertices = Core.PHYSICS_MAX_CONVEX_HULL_VERTICES
	}

	for submesh, submesh_index in submeshes {
		records := submesh.records
		if len(records) == 0 {
			collision_warn(&cooked, "submesh %d has no vertices; no collision", submesh_index)
			continue
		}
		min_p, max_p, bounds_ok := collision_records_bounds(records)
		if !bounds_ok do continue

		before := len(cooked.shapes)
		switch settings.collision_mode {
		case .None:
		case .Bounds_Box:
			append(&cooked.shapes, collision_bounds_box(u16(submesh_index), min_p, max_p))
		case .Bounds_Sphere:
			append(&cooked.shapes, collision_bounds_sphere(u16(submesh_index), min_p, max_p))
		case .Bounds_Capsule:
			append(&cooked.shapes, collision_bounds_capsule(u16(submesh_index), min_p, max_p))
		case .Convex_Hull:
			if shape, ok := collision_convex_hull_shape(records, submesh_index, max_vertices, allocator); ok {
				append(&cooked.shapes, shape)
			} else {
				collision_warn(&cooked, "submesh %d convex hull failed; using bounds box", submesh_index)
			}
		case .Convex_Decomposition:
			collision_decompose_submesh(
				&cooked, submesh, submesh_index, max_hulls, max_vertices, settings,
				allocator,
			)
		case .Complex_Mesh:
			if shape, ok := collision_complex_mesh_shape(
				records, collision_lod0_indices(submesh), submesh_index, settings.collision_simplify,
				allocator,
			); ok {
				append(&cooked.shapes, shape)
			} else {
				collision_warn(&cooked, "submesh %d complex mesh failed; using bounds box", submesh_index)
			}
		}

		if len(cooked.shapes) == before {
			append(&cooked.shapes, collision_bounds_box(u16(submesh_index), min_p, max_p))
		}
	}
	return
}

// --- Serialization ---------------------------------------------------------

Serialized_Collision :: struct {
	allocator: runtime.Allocator,
	header:    formats.BMESH_Simple_Collision_Header,
	shapes:    [dynamic]formats.BMESH_Collision_Shape,
	points:    [dynamic][3]i16,
	indices:   [dynamic]u32,
	payload:   []u8,
}

serialized_collision_destroy :: proc(s: ^Serialized_Collision) {
	if s == nil do return
	allocator := s.allocator
	if s.shapes != nil do delete(s.shapes)
	if s.points != nil do delete(s.points)
	if s.indices != nil do delete(s.indices)
	if s.payload != nil do delete(s.payload, allocator)
	s^ = {}
}

@(private)
Serialized_Ref :: struct {
	point_offset: u32,
	point_count:  u32,
	index_offset: u32,
	index_count:  u32,
}

@(private)
collision_hash_bytes :: proc(hash: u64, data: []u8) -> u64 {
	h := hash
	for b in data {
		h = (h ~ u64(b)) * 1099511628211
	}
	return h
}

// collision_serialize quantizes the cooked points once, shares identical
// quantized hulls by content hash, and packs the section payload.
collision_serialize :: proc(
	cooked: ^Cooked_Collision,
	allocator := context.allocator,
) -> (out: Serialized_Collision) {
	out.allocator = allocator
	out.shapes = make([dynamic]formats.BMESH_Collision_Shape, 0, len(cooked.shapes), allocator)
	out.points = make([dynamic][3]i16, 0, 64, allocator)
	out.indices = make([dynamic]u32, 0, 64, allocator)
	if cooked == nil do return

	total_points := 0
	for shape in cooked.shapes do total_points += len(shape.points)
	flat := make([][3]f32, total_points, allocator)
	defer delete(flat, allocator)
	cursor := 0
	for shape in cooked.shapes {
		copy(flat[cursor:], shape.points)
		cursor += len(shape.points)
	}
	scale, bias := formats.collision_quantize_bounds(flat)

	refs := make(map[u64]Serialized_Ref, allocator)
	defer delete(refs)

	for shape in cooked.shapes {
		record := formats.BMESH_Collision_Shape {
			type           = shape.type,
			flags          = shape.flags,
			submesh        = shape.submesh,
			local_position = shape.local_position,
			local_rotation = shape.local_rotation,
			local_scale    = shape.local_scale,
			params         = shape.params,
		}
		if len(shape.points) > 0 {
			qpoints := make([][3]i16, len(shape.points), allocator)
			defer delete(qpoints, allocator)
			for p, i in shape.points {
				qpoints[i] = formats.collision_quantize_point(scale, bias, p)
			}

			hash: u64 = 1469598103934665603
			hash = collision_hash_bytes(hash, mem.slice_to_bytes(qpoints))
			if len(shape.indices) > 0 {
				hash = collision_hash_bytes(hash, mem.slice_to_bytes(shape.indices))
			}

			reused := false
			if ref, found := refs[hash]; found && int(ref.point_count) == len(qpoints) {
				stored := out.points[ref.point_offset:][:ref.point_count]
				same := slice.equal(stored, qpoints)
				if same && len(shape.indices) > 0 {
					stored_idx := out.indices[ref.index_offset:][:ref.index_count]
					same = slice.equal(stored_idx, shape.indices)
				}
				if same {
					record.point_offset = ref.point_offset
					record.point_count = u32(len(qpoints))
					record.index_offset = ref.index_offset
					record.index_count = u32(len(shape.indices))
					record.hash = hash
					reused = true
				}
			}
			if !reused {
				ref := Serialized_Ref {
					point_offset = u32(len(out.points)),
					point_count  = u32(len(qpoints)),
					index_offset = u32(len(out.indices)),
					index_count  = u32(len(shape.indices)),
				}
				append(&out.points, ..qpoints)
				if len(shape.indices) > 0 do append(&out.indices, ..shape.indices)
				record.point_offset = ref.point_offset
				record.point_count = ref.point_count
				record.index_offset = ref.index_offset
				record.index_count = ref.index_count
				record.hash = hash
				refs[hash] = ref
			}
		}
		append(&out.shapes, record)
	}

	out.header = formats.BMESH_Simple_Collision_Header {
		shape_count = u32(len(out.shapes)),
		point_count = u32(len(out.points)),
		index_count = u32(len(out.indices)),
		flags       = formats.BMESH_COLLISION_FLAG_QUANTIZED_I16,
		point_scale = scale,
		point_bias  = bias,
	}

	total := size_of(formats.BMESH_Simple_Collision_Header) +
		len(out.shapes) * size_of(formats.BMESH_Collision_Shape) +
		len(out.points) * size_of([3]i16) +
		len(out.indices) * size_of(u32)
	out.payload = make([]u8, total, allocator)
	offset := 0
	mem.copy(raw_data(out.payload[offset:]), &out.header, size_of(out.header))
	offset += size_of(out.header)
	if len(out.shapes) > 0 {
		shape_bytes := mem.slice_to_bytes(out.shapes[:])
		mem.copy(raw_data(out.payload[offset:]), raw_data(shape_bytes), len(shape_bytes))
		offset += len(shape_bytes)
	}
	if len(out.points) > 0 {
		point_bytes := mem.slice_to_bytes(out.points[:])
		mem.copy(raw_data(out.payload[offset:]), raw_data(point_bytes), len(point_bytes))
		offset += len(point_bytes)
	}
	if len(out.indices) > 0 {
		index_bytes := mem.slice_to_bytes(out.indices[:])
		mem.copy(raw_data(out.payload[offset:]), raw_data(index_bytes), len(index_bytes))
	}
	return
}

// --- Generation helpers ----------------------------------------------------

@(private)
collision_warn :: proc(c: ^Cooked_Collision, format: string, args: ..any) {
	append(&c.warnings, fmt.aprintf(format, ..args, allocator = c.allocator))
}

@(private)
collision_lod0_indices :: proc(submesh: Cook_Submesh) -> []u32 {
	if len(submesh.lod_indices) > 0 && len(submesh.lod_indices[0]) > 0 {
		return submesh.lod_indices[0]
	}
	return submesh.indices
}

@(private)
collision_records_bounds :: proc(records: []Vertex_Record) -> (min_p, max_p: [3]f32, ok: bool) {
	if len(records) == 0 do return {}, {}, false
	min_p = records[0].position
	max_p = records[0].position
	for rec in records[1:] {
		for axis in 0 ..< 3 {
			if rec.position[axis] < min_p[axis] do min_p[axis] = rec.position[axis]
			if rec.position[axis] > max_p[axis] do max_p[axis] = rec.position[axis]
		}
	}
	return min_p, max_p, true
}

@(private)
collision_bounds_box :: proc(submesh: u16, min_p, max_p: [3]f32) -> Cooked_Collision_Shape {
	center: [3]f32
	half: [3]f32
	for axis in 0 ..< 3 {
		center[axis] = (min_p[axis] + max_p[axis]) * 0.5
		half[axis] = (max_p[axis] - min_p[axis]) * 0.5
	}
	return Cooked_Collision_Shape {
		type           = formats.COLLISION_SHAPE_BOX,
		submesh        = submesh,
		local_position = center,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {half[0], half[1], half[2], 0, 0, 0, 0, 0},
	}
}

@(private)
collision_bounds_sphere :: proc(submesh: u16, min_p, max_p: [3]f32) -> Cooked_Collision_Shape {
	center: [3]f32
	half: [3]f32
	for axis in 0 ..< 3 {
		center[axis] = (min_p[axis] + max_p[axis]) * 0.5
		half[axis] = (max_p[axis] - min_p[axis]) * 0.5
	}
	radius := math.sqrt(half[0] * half[0] + half[1] * half[1] + half[2] * half[2])
	return Cooked_Collision_Shape {
		type           = formats.COLLISION_SHAPE_SPHERE,
		submesh        = submesh,
		local_position = center,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {radius, 0, 0, 0, 0, 0, 0, 0},
	}
}

@(private)
collision_bounds_capsule :: proc(submesh: u16, min_p, max_p: [3]f32) -> Cooked_Collision_Shape {
	center: [3]f32
	half: [3]f32
	for axis in 0 ..< 3 {
		center[axis] = (min_p[axis] + max_p[axis]) * 0.5
		half[axis] = (max_p[axis] - min_p[axis]) * 0.5
	}
	axis := 0
	if half[1] > half[axis] do axis = 1
	if half[2] > half[axis] do axis = 2
	j := (axis + 1) % 3
	k := (axis + 2) % 3
	radius := math.sqrt(half[j] * half[j] + half[k] * half[k])
	params: [8]f32
	params[0] = radius
	params[1 + axis] = half[axis]
	return Cooked_Collision_Shape {
		type           = formats.COLLISION_SHAPE_CAPSULE,
		submesh        = submesh,
		local_position = center,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = params,
	}
}

@(private)
collision_unique_positions :: proc(
	records: []Vertex_Record,
	allocator: runtime.Allocator,
) -> [dynamic][3]f32 {
	out := make([dynamic][3]f32, 0, len(records), allocator)
	seen := make(map[[3]f32]bool, len(records), allocator)
	defer delete(seen)
	for rec in records {
		if seen[rec.position] do continue
		seen[rec.position] = true
		append(&out, rec.position)
	}
	return out
}

@(private)
collision_point_less :: proc(a, b: [3]f32) -> bool {
	if a[0] != b[0] do return a[0] < b[0]
	if a[1] != b[1] do return a[1] < b[1]
	return a[2] < b[2]
}

// collision_build_hull runs b3.CreateHull and copies the resulting hull points
// sorted into a canonical order. The box3d hull is destroyed before returning.
@(private)
collision_build_hull :: proc(
	points: [][3]f32,
	max_vertices: u32,
	allocator: runtime.Allocator,
) -> (hull_points: [][3]f32, volume: f32, ok: bool) {
	if len(points) < 4 do return nil, 0, false
	for p in points {
		for axis in 0 ..< 3 {
			if math.is_nan(p[axis]) || math.is_inf(p[axis]) do return nil, 0, false
		}
	}
	converted := make([]b3.Vec3, len(points), allocator)
	defer delete(converted, allocator)
	for p, i in points do converted[i] = b3.Vec3{p[0], p[1], p[2]}

	hull := b3.CreateHull(raw_data(converted), c.int(len(converted)), c.int(max_vertices))
	if hull == nil do return nil, 0, false
	defer b3.DestroyHull(hull)

	count := int(hull.vertexCount)
	if count < 4 || count > int(max_vertices) do return nil, 0, false
	if hull.pointOffset == 0 do return nil, 0, false
	raw_points := cast([^]b3.Vec3)(uintptr(hull) + uintptr(hull.pointOffset))

	out := make([][3]f32, count, allocator)
	for i in 0 ..< count {
		p := raw_points[i]
		out[i] = {p[0], p[1], p[2]}
	}
	slice.sort_by(out, collision_point_less)
	return out, hull.volume, true
}

@(private)
collision_convex_hull_shape :: proc(
	records: []Vertex_Record,
	submesh_index: int,
	max_vertices: u32,
	allocator: runtime.Allocator,
) -> (shape: Cooked_Collision_Shape, ok: bool) {
	points := collision_unique_positions(records, allocator)
	defer delete(points)
	hull_points, _, hull_ok := collision_build_hull(points[:], max_vertices, allocator)
	if !hull_ok do return {}, false
	return Cooked_Collision_Shape {
		type           = formats.COLLISION_SHAPE_CONVEX,
		submesh        = u16(submesh_index),
		local_position = {0, 0, 0},
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		points         = hull_points,
	}, true
}

@(private)
Collision_Cluster :: struct {
	points:      [dynamic][3]f32,
	hull_points: [][3]f32,
	centroid:    [3]f32,
	volume:      f32,
	alive:       bool,
}

@(private)
collision_cluster_centroid :: proc(points: [][3]f32) -> [3]f32 {
	if len(points) == 0 do return {}
	sum: [3]f32
	for p in points {
		for axis in 0 ..< 3 do sum[axis] += p[axis]
	}
	inv := 1.0 / f32(len(points))
	return {sum[0] * inv, sum[1] * inv, sum[2] * inv}
}

@(private)
collision_cluster_rebuild_hull :: proc(
	cluster: ^Collision_Cluster,
	max_vertices: u32,
	allocator: runtime.Allocator,
) -> bool {
	hull_points, volume, ok := collision_build_hull(cluster.points[:], max_vertices, allocator)
	if !ok do return false
	if cluster.hull_points != nil do delete(cluster.hull_points, allocator)
	cluster.hull_points = hull_points
	cluster.volume = volume
	cluster.centroid = collision_cluster_centroid(cluster.points[:])
	return true
}

@(private)
collision_cluster_merge :: proc(
	dst, src: ^Collision_Cluster,
	max_vertices: u32,
	allocator: runtime.Allocator,
) -> bool {
	if !dst.alive || !src.alive do return false
	combined := make([dynamic][3]f32, 0, len(dst.points) + len(src.points), allocator)
	append(&combined, ..dst.points[:])
	append(&combined, ..src.points[:])
	hull_points, volume, ok := collision_build_hull(combined[:], max_vertices, allocator)
	if !ok {
		delete(combined)
		return false
	}
	if dst.hull_points != nil do delete(dst.hull_points, allocator)
	delete(dst.points)
	dst.points = combined
	dst.hull_points = hull_points
	dst.volume = volume
	dst.centroid = collision_cluster_centroid(dst.points[:])

	if src.hull_points != nil do delete(src.hull_points, allocator)
	delete(src.points)
	src.hull_points = nil
	src.points = nil
	src.alive = false
	return true
}

@(private)
collision_uf_find :: proc(parent: []u32, x: u32) -> u32 {
	root := x
	for parent[root] != root do root = parent[root]
	cur := x
	for parent[cur] != root {
		next := parent[cur]
		parent[cur] = root
		cur = next
	}
	return root
}

@(private)
collision_decompose_submesh :: proc(
	cooked: ^Cooked_Collision,
	submesh: Cook_Submesh,
	submesh_index: int,
	max_hulls: u32,
	max_vertices: u32,
	settings: Core.Asset_Pipeline_Settings,
	allocator: runtime.Allocator,
) {
	records := submesh.records
	indices := collision_lod0_indices(submesh)

	// Map record positions to unique point ids.
	record_to_pos := make([]u32, len(records), allocator)
	defer delete(record_to_pos, allocator)
	pos_points := make([dynamic][3]f32, 0, len(records), allocator)
	defer delete(pos_points)
	pos_map := make(map[[3]f32]u32, len(records), allocator)
	defer delete(pos_map)
	for rec, i in records {
		id, found := pos_map[rec.position]
		if !found {
			id = u32(len(pos_points))
			pos_map[rec.position] = id
			append(&pos_points, rec.position)
		}
		record_to_pos[i] = id
	}

	triangles := make([dynamic][3]u32, 0, len(indices) / 3, allocator)
	defer delete(triangles)
	for i := 0; i + 2 < len(indices); i += 3 {
		a, b, c := indices[i], indices[i + 1], indices[i + 2]
		if int(a) >= len(records) || int(b) >= len(records) || int(c) >= len(records) do continue
		pa, pb, pc := record_to_pos[a], record_to_pos[b], record_to_pos[c]
		if pa == pb || pb == pc || pa == pc do continue
		append(&triangles, [3]u32{pa, pb, pc})
	}

	if len(triangles) == 0 {
		hull_points, _, hull_ok := collision_build_hull(pos_points[:], max_vertices, allocator)
		if hull_ok {
			append(&cooked.shapes, Cooked_Collision_Shape {
				type           = formats.COLLISION_SHAPE_CONVEX,
				submesh        = u16(submesh_index),
				local_rotation = {0, 0, 0, 1},
				local_scale    = {1, 1, 1},
				points         = hull_points,
			})
		}
		return
	}

	// Connected components over shared positions.
	parent := make([]u32, len(pos_points), allocator)
	defer delete(parent, allocator)
	for i in 0 ..< len(parent) do parent[i] = u32(i)
	for tri in triangles {
		ra := collision_uf_find(parent, tri[0])
		rb := collision_uf_find(parent, tri[1])
		rc := collision_uf_find(parent, tri[2])
		if rb != ra do parent[rb] = ra
		rc_root := collision_uf_find(parent, rc)
		if rc_root != ra do parent[rc_root] = ra
	}

	cluster_of_root := make(map[u32]u32, allocator)
	defer delete(cluster_of_root)
	pos_added := make([]bool, len(pos_points), allocator)
	defer delete(pos_added, allocator)
	clusters := make([dynamic]Collision_Cluster, 0, allocator)
	defer {
		for &cluster in clusters {
			if cluster.points != nil do delete(cluster.points)
			if cluster.hull_points != nil do delete(cluster.hull_points, allocator)
		}
		delete(clusters)
	}

	for tri in triangles {
		root := collision_uf_find(parent, tri[0])
		cluster_index, found := cluster_of_root[root]
		if !found {
			cluster_index = u32(len(clusters))
			cluster_of_root[root] = cluster_index
			append(&clusters, Collision_Cluster {
				points = make([dynamic][3]f32, 0, 16, allocator),
				alive  = true,
			})
		}
		cluster := &clusters[cluster_index]
		// A position belongs to exactly one connected component.
		for pos_id in tri {
			if pos_added[pos_id] do continue
			pos_added[pos_id] = true
			append(&cluster.points, pos_points[pos_id])
		}
	}

	for &cluster in clusters {
		if !collision_cluster_rebuild_hull(&cluster, max_vertices, allocator) {
			cluster.alive = false
		}
	}

	// Merge hulls below the minimum volume into their nearest neighbour.
	if settings.collision_merge && settings.collision_min_hull_volume > 0 {
		for {
			smallest := -1
			smallest_volume: f32
			for &cluster, i in clusters {
				if !cluster.alive do continue
				if cluster.volume < settings.collision_min_hull_volume {
					if smallest < 0 || cluster.volume < smallest_volume {
						smallest = i
						smallest_volume = cluster.volume
					}
				}
			}
			if smallest < 0 do break
			alive_count := 0
			for cluster in clusters do if cluster.alive do alive_count += 1
			if alive_count <= 1 do break

			nearest := -1
			nearest_dist: f32
			for &cluster, i in clusters {
				if !cluster.alive || i == smallest do continue
				dist := collision_distance_sq(cluster.centroid, clusters[smallest].centroid)
				if nearest < 0 || dist < nearest_dist {
					nearest = i
					nearest_dist = dist
				}
			}
			if nearest < 0 do break
			if collision_cluster_merge(&clusters[nearest], &clusters[smallest], max_vertices, allocator) do continue
			collision_warn(cooked, "submesh %d dropped a hull that could not be merged", submesh_index)
			clusters[smallest].alive = false
		}
	}

	// Enforce the hull cap.
	capped := false
	for {
		alive_count := 0
		for cluster in clusters do if cluster.alive do alive_count += 1
		if alive_count <= int(max_hulls) do break
		capped = true

		best_a := -1
		best_b := -1
		best_dist: f32
		for &cluster_a, i in clusters {
			if !cluster_a.alive do continue
			for &cluster_b, j in clusters {
				if !cluster_b.alive || j <= i do continue
				dist := collision_distance_sq(cluster_a.centroid, cluster_b.centroid)
				if best_a < 0 || dist < best_dist {
					best_a = i
					best_b = j
					best_dist = dist
				}
			}
		}
		if best_a < 0 do break
		if collision_cluster_merge(&clusters[best_a], &clusters[best_b], max_vertices, allocator) do continue
		// Fallback: drop the smaller hull so the cap always holds.
		if clusters[best_a].volume >= clusters[best_b].volume {
			clusters[best_b].alive = false
		} else {
			clusters[best_a].alive = false
		}
	}
	if capped {
		collision_warn(
			cooked,
			"submesh %d decomposition capped at %d hull(s)",
			submesh_index, max_hulls,
		)
	}

	alive := 0
	for &cluster in clusters {
		if !cluster.alive || cluster.hull_points == nil do continue
		append(&cooked.shapes, Cooked_Collision_Shape {
			type           = formats.COLLISION_SHAPE_CONVEX,
			submesh        = u16(submesh_index),
			local_rotation = {0, 0, 0, 1},
			local_scale    = {1, 1, 1},
			points         = cluster.hull_points,
		})
		cluster.hull_points = nil
		alive += 1
	}
	if alive == 0 {
		collision_warn(cooked, "submesh %d decomposition produced no hulls; using bounds box", submesh_index)
		// Caller appends the bounds-box fallback when nothing was added.
	}
}

@(private)
collision_distance_sq :: proc(a, b: [3]f32) -> f32 {
	dx := a[0] - b[0]
	dy := a[1] - b[1]
	dz := a[2] - b[2]
	return dx * dx + dy * dy + dz * dz
}

@(private)
collision_complex_mesh_shape :: proc(
	records: []Vertex_Record,
	indices: []u32,
	submesh_index: int,
	simplify: f32,
	allocator: runtime.Allocator,
) -> (shape: Cooked_Collision_Shape, ok: bool) {
	positions := make([dynamic][3]f32, 0, len(records), allocator)
	tri_indices := make([dynamic]u32, 0, len(indices), allocator)
	defer {
		if !ok {
			if positions != nil do delete(positions)
			if tri_indices != nil do delete(tri_indices)
		}
	}
	record_to_pos := make([]u32, len(records), allocator)
	defer delete(record_to_pos, allocator)
	for &id in record_to_pos do id = 0xFFFFFFFF
	pos_map := make(map[[3]f32]u32, len(records), allocator)
	defer delete(pos_map)
	pos_of_record :: proc(
		records: []Vertex_Record,
		record_to_pos: []u32,
		pos_map: ^map[[3]f32]u32,
		positions: ^[dynamic][3]f32,
		record_index: u32,
	) -> u32 {
		if record_to_pos[record_index] != 0xFFFFFFFF do return record_to_pos[record_index]
		p := records[record_index].position
		id, found := pos_map^[p]
		if !found {
			id = u32(len(positions^))
			pos_map^[p] = id
			append(positions, p)
		}
		record_to_pos[record_index] = id
		return id
	}

	for i := 0; i + 2 < len(indices); i += 3 {
		a, b, c := indices[i], indices[i + 1], indices[i + 2]
		if int(a) >= len(records) || int(b) >= len(records) || int(c) >= len(records) do continue
		pa := pos_of_record(records, record_to_pos, &pos_map, &positions, a)
		pb := pos_of_record(records, record_to_pos, &pos_map, &positions, b)
		pc := pos_of_record(records, record_to_pos, &pos_map, &positions, c)
		if pa == pb || pb == pc || pa == pc do continue
		append(&tri_indices, pa, pb, pc)
	}
	if len(tri_indices) < 3 do return {}, false

	if simplify > 0 && len(tri_indices) > 6 {
		ratio := 1.0 - clamp(simplify, 0, 1)
		target := int(f32(len(tri_indices)) * ratio)
		target -= target % 3
		if target < 3 do target = 3
		if target < len(tri_indices) {
			dest := make([]u32, len(tri_indices), allocator)
			result_error: f32
			n := int(meshopt.simplify(
				raw_data(dest),
				raw_data(tri_indices[:]),
				c.size_t(len(tri_indices)),
				cast([^]f32)raw_data(positions[:]),
				c.size_t(len(positions)),
				c.size_t(size_of([3]f32)),
				c.size_t(target),
				1e-3,
				0,
				&result_error,
			))
			if n >= 3 && n % 3 == 0 && n < len(tri_indices) {
				delete(tri_indices)
				tri_indices = make([dynamic]u32, 0, n, allocator)
				append(&tri_indices, ..dest[:n])
			}
			delete(dest, allocator)
		}
	}

	shape = Cooked_Collision_Shape {
		type           = formats.COLLISION_SHAPE_MESH,
		flags          = formats.BMESH_COLLISION_SHAPE_FLAG_STATIC_ONLY,
		submesh        = u16(submesh_index),
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		points         = positions[:],
		indices        = tri_indices[:],
	}
	positions = nil
	tri_indices = nil
	return shape, true
}
