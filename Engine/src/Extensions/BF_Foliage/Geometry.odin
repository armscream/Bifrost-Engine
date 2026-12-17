// Foliage geometry generation: hierarchical LOD geometry from the skeleton,
// with full leaf geometry, cards and hybrid representations. The output feeds
// both the map-free viewport preview and the glTF-independent cook API.
package BF_Foliage

import "core:math"
import "core:mem"
import "core:sync"
import "core:time"

Foliage_Material :: enum u8 {
	Bark,
	Leaves,
}

FOLIAGE_MATERIAL_COUNT :: 2

Foliage_Part :: enum u8 {
	Combined,
	Trunk,
	Branch,
}

foliage_material_name :: proc(material: Foliage_Material) -> string {
	switch material {
	case .Bark: return "bark"
	case .Leaves: return "leaves"
	}
	return ""
}

FOLIAGE_BARK_COLOR :: [4]f32{0.36, 0.25, 0.16, 1.0}
FOLIAGE_ROOT_COLOR :: [4]f32{0.27, 0.19, 0.12, 1.0}

Foliage_Vertex :: struct {
	position:   [3]f32,
	normal:     [3]f32,
	tangent:    [4]f32,
	uv:         [2]f32,
	color:      [4]f32,
	segment_id: u64, // source skeleton segment; used for skinning
}

Foliage_Submesh_Geometry :: struct {
	vertices: [dynamic]Foliage_Vertex,
	indices:  [dynamic]u32,
}

Foliage_Lod_Geometry :: struct {
	submeshes:  [FOLIAGE_MATERIAL_COUNT]Foliage_Submesh_Geometry,
	bounds_min: [3]f32,
	bounds_max: [3]f32,
	vertices:   int,
	triangles:  int,
}

Foliage_Generation_Stats :: struct {
	segments:         int,
	branches:         int,
	roots:            int,
	anchors:          int,
	sockets:          int,
	modular_attached: int,
	modular_fallback: int,
	lod_vertices:     [FOLIAGE_MAX_LODS]int,
	lod_triangles:    [FOLIAGE_MAX_LODS]int,
	memory_bytes:     int,
	generation_ns:    i64,
}

Foliage_Generation :: struct {
	ok:                  bool,
	cancelled:           bool,
	skeleton:            Foliage_Skeleton,
	sockets:             [dynamic]Foliage_Socket,
	lods:                [dynamic]Foliage_Lod_Geometry,
	bounds_min:          [3]f32,
	bounds_max:          [3]f32,
	stats:               Foliage_Generation_Stats,
	truncated_segments:  bool,
	truncated_branches:  bool,
	truncated_leaves:    bool,
	truncated_sockets:   bool,
	truncated_vertices:  bool,
	truncated_triangles: bool,
}

foliage_generation_cancelled :: proc(cancel: ^b32) -> bool {
	return cancel != nil && sync.atomic_load(cancel) != false
}

@(private)
foliage_generation_abort :: proc(
	generation: ^Foliage_Generation,
	allocator: mem.Allocator,
	start_time: time.Tick,
) {
	foliage_generation_free(generation, allocator)
	generation.cancelled = true
	generation.stats.generation_ns = time.duration_nanoseconds(time.tick_diff(start_time, time.tick_now()))
}

foliage_generation_memory_bytes :: proc(generation: ^Foliage_Generation) -> int {
	if generation == nil do return 0
	bytes := 0
	bytes += cap(generation.skeleton.segments) * size_of(Foliage_Segment)
	bytes += cap(generation.skeleton.anchors) * size_of(Foliage_Leaf_Anchor)
	bytes += cap(generation.sockets) * size_of(Foliage_Socket)
	for &socket in generation.sockets do bytes += len(socket.name)
	bytes += cap(generation.lods) * size_of(Foliage_Lod_Geometry)
	for &lod in generation.lods {
		for &submesh in lod.submeshes {
			bytes += cap(submesh.vertices) * size_of(Foliage_Vertex)
			bytes += cap(submesh.indices) * size_of(u32)
		}
	}
	return bytes
}

foliage_generation_free :: proc(
	generation: ^Foliage_Generation,
	allocator: mem.Allocator = context.allocator,
) {
	if generation == nil do return
	foliage_skeleton_free(&generation.skeleton, allocator)
	foliage_sockets_free(&generation.sockets, allocator)
	for &lod in generation.lods {
		for &submesh in lod.submeshes {
			if submesh.vertices != nil do delete(submesh.vertices)
			if submesh.indices != nil do delete(submesh.indices)
		}
	}
	if generation.lods != nil do delete(generation.lods)
	generation^ = {}
}

@(private)
Foliage_Builder :: struct {
	species:           ^Foliage_Species,
	geometry:          ^Foliage_Generation,
	lod_index:         u32,
	lod:               ^Foliage_Lod_Geometry,
	vertices:          int,
	triangles:         int,
	max_vertices:      int,
	max_triangles:     int,
}

@(private)
foliage_builder_check :: proc(b: ^Foliage_Builder, vertices, triangles: int) -> bool {
	if b.vertices + vertices > b.max_vertices {
		b.geometry.truncated_vertices = true
		return false
	}
	if b.triangles + triangles > b.max_triangles {
		b.geometry.truncated_triangles = true
		return false
	}
	return true
}

@(private)
foliage_builder_push :: proc(
	b: ^Foliage_Builder,
	submesh: ^Foliage_Submesh_Geometry,
	vertices: []Foliage_Vertex,
	indices: []u32,
) {
	if !foliage_builder_check(b, len(vertices), len(indices) / 3) do return
	append(&submesh.vertices, ..vertices)
	append(&submesh.indices, ..indices)
	b.vertices += len(vertices)
	b.triangles += len(indices) / 3
}

@(private)
foliage_lod_depth_limit :: proc(species: ^Foliage_Species, skeleton: ^Foliage_Skeleton, lod: u32) -> u32 {
	if lod == 0 do return species.branches.levels
	max_depth := min(species.branches.levels, species.limits.max_depth)
	_ = skeleton
	if lod >= max_depth do return 0
	return max_depth - lod
}

@(private)
foliage_lod_anchor_scale :: proc(lod: u32) -> f32 {
	switch lod {
	case 0: return 1.0
	case 1: return 0.66
	case 2: return 0.42
	case 3: return 0.25
	}
	return 0.2
}

@(private)
foliage_lod_leaf_rep :: proc(
	species: ^Foliage_Species,
	lod: u32,
	depth: u32,
) -> Foliage_Leaf_Rep {
	switch species.foliage.representation {
	case .Hybrid:
		if lod == 0 && depth <= 1 do return .Full
		return .Cards
	case .Full:
		if lod <= 1 do return .Full
		return .Cards
	case .Cards:
		return .Cards
	}
	return .Cards
}

@(private)
foliage_lod_segment_included :: proc(seg: ^Foliage_Segment, lod: u32, depth_limit: u32) -> bool {
	if seg.kind == .Root do return lod <= 1
	if seg.kind == .Trunk do return true
	return seg.depth <= depth_limit
}

@(private)
foliage_part_includes_segment :: proc(part: Foliage_Part, kind: Foliage_Segment_Kind) -> bool {
	switch part {
	case .Combined: return true
	case .Trunk: return kind != .Branch
	case .Branch: return kind == .Branch
	}
	return true
}

@(private)
foliage_append_tube :: proc(b: ^Foliage_Builder, seg: ^Foliage_Segment, sides: int) {
	submesh := &b.lod.submeshes[int(Foliage_Material.Bark)]
	side_count := max(sides, 3)
	if !foliage_builder_check(b, side_count * 2, side_count * 2) do return

	base := len(submesh.vertices)
	u := seg.normal
	v := seg.binormal
	if foliage_vec_len(foliage_vec_cross(u, v)) < 0.5 {
		u = foliage_vec_perp(seg.direction)
		v = foliage_vec_norm(foliage_vec_cross(seg.direction, u))
	}
	bark := FOLIAGE_BARK_COLOR
	if seg.kind == .Root do bark = FOLIAGE_ROOT_COLOR
	shade := 0.88 + 0.24 * f32(seg.id & 0xFF) / 255.0
	color := [4]f32{bark[0] * shade, bark[1] * shade, bark[2] * shade, 1}

	ring: [dynamic]Foliage_Vertex
	defer delete(ring)

	for i in 0 ..< side_count {
		angle := 2 * math.PI * f32(i) / f32(side_count)
		radial := foliage_vec_add(
			foliage_vec_scale(u, math.cos(angle)),
			foliage_vec_scale(v, math.sin(angle)),
		)
		as := f32(i) / f32(side_count)
		append(&ring, Foliage_Vertex {
			position = foliage_vec_add(seg.start, foliage_vec_scale(radial, seg.base_radius)),
			normal   = radial,
			tangent  = {seg.direction[0], seg.direction[1], seg.direction[2], 1},
			uv       = {as, 0},
			color    = color,
			segment_id = seg.id,
		})
	}
	for i in 0 ..< side_count {
		angle := 2 * math.PI * f32(i) / f32(side_count)
		radial := foliage_vec_add(
			foliage_vec_scale(u, math.cos(angle)),
			foliage_vec_scale(v, math.sin(angle)),
		)
		as := f32(i) / f32(side_count)
		append(&ring, Foliage_Vertex {
			position = foliage_vec_add(seg.end, foliage_vec_scale(radial, seg.tip_radius)),
			normal   = radial,
			tangent  = {seg.direction[0], seg.direction[1], seg.direction[2], 1},
			uv       = {as, 1},
			color    = color,
			segment_id = seg.id,
		})
	}

	indices: [dynamic]u32
	defer delete(indices)
	for i in 0 ..< side_count {
		next := (i + 1) % side_count
		a := u32(base + i)
		a_next := u32(base + next)
		c := u32(base + side_count + i)
		c_next := u32(base + side_count + next)
		append(&indices, a, a_next, c)
		append(&indices, a_next, c_next, c)
	}
	foliage_builder_push(b, submesh, ring[:], indices[:])
}

@(private)
foliage_append_double_quad :: proc(
	p0, p1, p2, p3: [3]f32,
	normal: [3]f32,
	tangent: [3]f32,
	color: [4]f32,
	segment_id: u64,
) -> (vertices: [4]Foliage_Vertex, indices: [12]u32) {
	vertices[0] = Foliage_Vertex {
		position = p0, normal = normal, tangent = {tangent[0], tangent[1], tangent[2], 1},
		uv = {0.5, 0}, color = color, segment_id = segment_id,
	}
	vertices[1] = Foliage_Vertex {
		position = p1, normal = normal, tangent = {tangent[0], tangent[1], tangent[2], 1},
		uv = {1, 0.5}, color = color, segment_id = segment_id,
	}
	vertices[2] = Foliage_Vertex {
		position = p2, normal = normal, tangent = {tangent[0], tangent[1], tangent[2], 1},
		uv = {0.5, 1}, color = color, segment_id = segment_id,
	}
	vertices[3] = Foliage_Vertex {
		position = p3, normal = normal, tangent = {tangent[0], tangent[1], tangent[2], 1},
		uv = {0, 0.5}, color = color, segment_id = segment_id,
	}
	indices = {0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2}
	return vertices, indices
}

@(private)
foliage_leaf_color :: proc(species: ^Foliage_Species, anchor_id: u64) -> [4]f32 {
	brightness := 0.78 + 0.34 * f32(anchor_id & 0xFF) / 255.0
	hue_jitter := (f32((anchor_id >> 8) & 0xFF) / 255.0 - 0.5) * 0.08
	c := species.foliage.color
	return {
		clamp(c[0] * brightness + hue_jitter, 0, 1),
		clamp(c[1] * brightness, 0, 1),
		clamp(c[2] * brightness - hue_jitter * 0.5, 0, 1),
		1,
	}
}

@(private)
foliage_append_full_leaves :: proc(
	b: ^Foliage_Builder,
	anchor: ^Foliage_Leaf_Anchor,
) {
	species := b.species
	submesh := &b.lod.submeshes[int(Foliage_Material.Leaves)]
	count := max(species.foliage.cluster_size, 1)
	if b.lod_index == 1 && count > 1 do count -= 1
	color := foliage_leaf_color(species, anchor.id)
	rng := foliage_rng_init(
		species.seed, species.generator_version, u64(0x7000) + u64(b.lod_index), anchor.id,
	)
	for i in 0 ..< count {
		if !foliage_builder_check(b, 4, 4) do return
		size_curve := foliage_curve_sample(&species.foliage.size_curve, anchor.t)
		variation := species.foliage.leaf_size_variation
		lo := f32(1) - variation
		hi := f32(1) + variation
		leaf_size := species.foliage.leaf_size * anchor.size_scale *
			foliage_rng_range(&rng, lo, hi) * size_curve
		if leaf_size <= 0.0005 do continue

		growth := foliage_vec_norm(
			foliage_vec_add(
				anchor.direction,
				foliage_vec_scale(anchor.normal, foliage_rng_signed(&rng) * 0.25),
			),
		)
		face_normal := anchor.normal
		side := foliage_vec_cross(growth, face_normal)
		if foliage_vec_len(side) <= 1e-4 {
			side = foliage_vec_perp(growth)
			face_normal = foliage_vec_norm(foliage_vec_cross(side, growth))
		} else {
			side = foliage_vec_norm(side)
		}
		yaw := anchor.rotation + f32(i) * 2.399_963_1 +
			foliage_rng_signed(&rng) * species.foliage.rotation_jitter
		side = foliage_vec_add(
			foliage_vec_scale(side, math.cos(yaw)),
			foliage_vec_scale(foliage_vec_cross(face_normal, side), math.sin(yaw)),
		)
		spread := leaf_size * 1.1
		offset := foliage_vec_add(
			foliage_vec_scale(anchor.tangent, foliage_rng_signed(&rng) * spread),
			foliage_vec_scale(anchor.normal, foliage_rng_signed(&rng) * spread),
		)
		base := foliage_vec_add(anchor.position, offset)
		mid := foliage_vec_add(base, foliage_vec_scale(growth, leaf_size * 0.45))
		tip := foliage_vec_add(base, foliage_vec_scale(growth, leaf_size))
		left := foliage_vec_sub(mid, foliage_vec_scale(side, leaf_size * species.foliage.leaf_width))
		right := foliage_vec_add(mid, foliage_vec_scale(side, leaf_size * species.foliage.leaf_width))
		verts, indices := foliage_append_double_quad(
			base, right, tip, left,
			face_normal, growth, color, anchor.segment_id,
		)
		foliage_builder_push(b, submesh, verts[:], indices[:])
	}
}

@(private)
foliage_append_card_cluster :: proc(
	b: ^Foliage_Builder,
	anchor: ^Foliage_Leaf_Anchor,
) {
	species := b.species
	submesh := &b.lod.submeshes[int(Foliage_Material.Leaves)]
	count := max(species.foliage.cards_per_cluster, 1)
	if b.lod_index >= 2 && count > 1 do count = 1
	color := foliage_leaf_color(species, anchor.id)
	rng := foliage_rng_init(
		species.seed, species.generator_version, u64(0x8000) + u64(b.lod_index), anchor.id,
	)
	for i in 0 ..< count {
		if !foliage_builder_check(b, 4, 4) do return
		size_curve := foliage_curve_sample(&species.foliage.size_curve, anchor.t)
		variation := species.foliage.card_size_variation
		lo := f32(1) - variation
		hi := f32(1) + variation
		if variation == 0.2 {
			lo = 0.8
			hi = 1.2
		}
		size := species.foliage.card_size * anchor.size_scale *
			foliage_rng_range(&rng, lo, hi) * size_curve
		if size <= 0.0005 do continue
		up := foliage_vec_norm(
			foliage_vec_add({0, 0.85, 0}, foliage_vec_scale(anchor.normal, 0.35)),
		)
		if species.foliage.card_tilt != 0 {
			angle := species.foliage.card_tilt
			c := math.cos(angle)
			s := math.sin(angle)
			axis := foliage_vec_norm(foliage_vec_cross(anchor.tangent, up))
			if foliage_vec_len(axis) > 1e-4 {
				up = foliage_vec_norm(foliage_vec_add(
					foliage_vec_scale(up, c),
					foliage_vec_scale(foliage_vec_cross(axis, up), s),
				))
			}
		}
		right := foliage_vec_cross(up, anchor.tangent)
		if foliage_vec_len(right) <= 1e-4 do right = foliage_vec_perp(up)
		right = foliage_vec_norm(right)
		yaw := anchor.rotation + f32(i) * math.PI / f32(count)
		rot_right := foliage_vec_norm(
			foliage_vec_add(
				foliage_vec_scale(right, math.cos(yaw)),
				foliage_vec_scale(up, math.sin(yaw)),
			),
		)
		half := size * 0.5
		half_v := half * species.foliage.card_aspect
		center := foliage_vec_add(
			anchor.position,
			foliage_vec_scale(anchor.normal, foliage_rng_signed(&rng) * size * 0.08),
		)
		p0 := foliage_vec_sub(foliage_vec_sub(center, foliage_vec_scale(rot_right, half)), foliage_vec_scale(up, half_v))
		p1 := foliage_vec_sub(foliage_vec_add(center, foliage_vec_scale(rot_right, half)), foliage_vec_scale(up, half_v))
		p2 := foliage_vec_add(foliage_vec_add(center, foliage_vec_scale(rot_right, half)), foliage_vec_scale(up, half_v))
		p3 := foliage_vec_add(foliage_vec_sub(center, foliage_vec_scale(rot_right, half)), foliage_vec_scale(up, half_v))
		normal := foliage_vec_norm(foliage_vec_cross(rot_right, up))
		verts, indices := foliage_append_double_quad(
			p0, p1, p2, p3, normal, rot_right, color, anchor.segment_id,
		)
		foliage_builder_push(b, submesh, verts[:], indices[:])
	}
}

@(private)
foliage_lod_compute_bounds :: proc(lod: ^Foliage_Lod_Geometry) {
	lod.bounds_min = {1e30, 1e30, 1e30}
	lod.bounds_max = {-1e30, -1e30, -1e30}
	lod.vertices = 0
	lod.triangles = 0
	have_any := false
	for &submesh in lod.submeshes {
		lod.vertices += len(submesh.vertices)
		lod.triangles += len(submesh.indices) / 3
		for vertex in submesh.vertices {
			have_any = true
			for axis in 0 ..< 3 {
				lod.bounds_min[axis] = min(lod.bounds_min[axis], vertex.position[axis])
				lod.bounds_max[axis] = max(lod.bounds_max[axis], vertex.position[axis])
			}
		}
	}
	if !have_any {
		lod.bounds_min = {}
		lod.bounds_max = {}
	}
}

foliage_generate :: proc(
	species: ^Foliage_Species,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Generation {
	return foliage_generate_with_root(species, "", allocator, cancel)
}

// foliage_generate_with_root resolves asset-root-relative modular attachment
// sources while generating. An empty root leaves modular bindings as
// procedural fallbacks.
foliage_generate_with_root :: proc(
	species: ^Foliage_Species,
	asset_root: string,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Generation {
	return foliage_generate_filtered(species, .Combined, asset_root, allocator, cancel)
}

// foliage_generate_part builds the shared skeleton but keeps geometry for only
// the trunk/roots side or the branch/leaf side. Split baking uses this so a
// reused part does not need its geometry regenerated.
foliage_generate_part :: proc(
	species: ^Foliage_Species,
	part: Foliage_Part,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Generation {
	return foliage_generate_filtered(species, part, "", allocator, cancel)
}

foliage_generate_part_with_root :: proc(
	species: ^Foliage_Species,
	part: Foliage_Part,
	asset_root: string,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Generation {
	return foliage_generate_filtered(species, part, asset_root, allocator, cancel)
}

@(private)
foliage_generate_filtered :: proc(
	species: ^Foliage_Species,
	part: Foliage_Part,
	asset_root: string,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Generation {
	generation: Foliage_Generation
	if species == nil do return generation
	start_time := time.tick_now()
	if foliage_generation_cancelled(cancel) {
		generation.cancelled = true
		return generation
	}

	generation.skeleton = foliage_build_skeleton(species, allocator, cancel)
	if foliage_generation_cancelled(cancel) {
		foliage_generation_abort(&generation, allocator, start_time)
		return generation
	}
	generation.truncated_segments = generation.skeleton.truncated_segments
	generation.truncated_branches = generation.skeleton.truncated_branches
	generation.truncated_leaves = generation.skeleton.truncated_leaves
	generation.stats.segments = len(generation.skeleton.segments)
	generation.stats.branches = generation.skeleton.branch_count
	generation.stats.roots = generation.skeleton.root_count
	generation.stats.anchors = len(generation.skeleton.anchors)
	generation.sockets, generation.truncated_sockets = foliage_sockets_build(
		species, &generation.skeleton, allocator, cancel,
	)
	if foliage_generation_cancelled(cancel) {
		foliage_generation_abort(&generation, allocator, start_time)
		return generation
	}
	generation.stats.sockets = len(generation.sockets)

	resolved_modular, modular_fallback := foliage_modular_resolve(
		species, asset_root, allocator, cancel,
	)
	defer foliage_modular_resolved_free(&resolved_modular, allocator)
	if foliage_generation_cancelled(cancel) {
		foliage_generation_abort(&generation, allocator, start_time)
		return generation
	}
	generation.stats.modular_fallback = modular_fallback

	replaced_leaf_anchors: map[u64]bool
	if len(resolved_modular) > 0 && len(generation.sockets) > 0 {
		for &socket in generation.sockets {
			if socket.kind != .Leaf_Cluster do continue
			if foliage_modular_replace_anchor(resolved_modular[:], &socket) {
				if replaced_leaf_anchors == nil {
					replaced_leaf_anchors = make(map[u64]bool, len(generation.sockets), allocator)
				}
				replaced_leaf_anchors[socket.owner_anchor_id] = true
			}
		}
	}
	defer if replaced_leaf_anchors != nil do delete(replaced_leaf_anchors)

	segment_kinds: map[u64]Foliage_Segment_Kind
	if part != .Combined {
		segment_kinds = make(map[u64]Foliage_Segment_Kind, len(generation.skeleton.segments), allocator)
		for &seg in generation.skeleton.segments do segment_kinds[seg.id] = seg.kind
	}
	defer if segment_kinds != nil do delete(segment_kinds)

	lod_count := clamp(species.lod.count, 1, FOLIAGE_MAX_LODS)
	generation.lods = make([dynamic]Foliage_Lod_Geometry, 0, int(lod_count), allocator)
	generation.bounds_min = {1e30, 1e30, 1e30}
	generation.bounds_max = {-1e30, -1e30, -1e30}
	have_bounds := false

	for lod_index in 0 ..< lod_count {
		if foliage_generation_cancelled(cancel) {
			foliage_generation_abort(&generation, allocator, start_time)
			return generation
		}
		append(&generation.lods, Foliage_Lod_Geometry{})
		lod := &generation.lods[len(generation.lods) - 1]
		for &submesh in lod.submeshes {
			submesh.vertices = make([dynamic]Foliage_Vertex, 0, 64, allocator)
			submesh.indices = make([dynamic]u32, 0, 128, allocator)
		}
		builder := Foliage_Builder {
			species       = species,
			geometry      = &generation,
			lod_index     = lod_index,
			lod           = lod,
			max_vertices  = int(species.limits.max_vertices),
			max_triangles = int(species.limits.max_triangles),
		}
		depth_limit := foliage_lod_depth_limit(species, &generation.skeleton, lod_index)
		for &seg in generation.skeleton.segments {
			if foliage_generation_cancelled(cancel) {
				foliage_generation_abort(&generation, allocator, start_time)
				return generation
			}
			if !foliage_part_includes_segment(part, seg.kind) do continue
			if !foliage_lod_segment_included(&seg, lod_index, depth_limit) do continue
			base_sides := 5
			switch seg.kind {
			case .Trunk: base_sides = 8
			case .Branch: base_sides = 5
			case .Root: base_sides = 4
			}
			sides := max(base_sides - int(lod_index), 3)
			foliage_append_tube(&builder, &seg, sides)
		}

		anchor_scale := foliage_lod_anchor_scale(lod_index)
		for &anchor in generation.skeleton.anchors {
			if foliage_generation_cancelled(cancel) {
				foliage_generation_abort(&generation, allocator, start_time)
				return generation
			}
			if anchor.depth > depth_limit do continue
			if replaced_leaf_anchors != nil {
				if _, replaced := replaced_leaf_anchors[anchor.id]; replaced do continue
			}
			if part != .Combined {
				kind, found := segment_kinds[anchor.segment_id]
				if !found || !foliage_part_includes_segment(part, kind) do continue
			}
			if lod_index > 0 {
				keep := f32(anchor.id & 0xFFFF) / 65535.0
				if keep >= anchor_scale do continue
			}
			switch foliage_lod_leaf_rep(species, lod_index, anchor.depth) {
			case .Full:
				foliage_append_full_leaves(&builder, &anchor)
			case .Cards, .Hybrid:
				foliage_append_card_cluster(&builder, &anchor)
			}
		}

		for &mesh in resolved_modular {
			if foliage_generation_cancelled(cancel) {
				foliage_generation_abort(&generation, allocator, start_time)
				return generation
			}
			for &socket in generation.sockets {
				if foliage_generation_cancelled(cancel) {
					foliage_generation_abort(&generation, allocator, start_time)
					return generation
				}
				if !foliage_modular_attachment_matches_socket(&mesh, &socket) do continue
				if part != .Combined {
					kind, found := segment_kinds[socket.owner_segment_id]
					if !found || !foliage_part_includes_segment(part, kind) do continue
				}
				if socket.kind == .Leaf_Cluster && lod_index > 0 {
					keep := f32(socket.owner_anchor_id & 0xFFFF) / 65535.0
					if keep >= anchor_scale do continue
				}
				if foliage_modular_append_mesh(&builder, &mesh, &socket) {
					if lod_index == 0 do generation.stats.modular_attached += 1
				}
			}
		}

		foliage_lod_compute_bounds(lod)
		generation.stats.lod_vertices[lod_index] = lod.vertices
		generation.stats.lod_triangles[lod_index] = lod.triangles
		if lod.vertices > 0 {
			have_bounds = true
			for axis in 0 ..< 3 {
				generation.bounds_min[axis] = min(generation.bounds_min[axis], lod.bounds_min[axis])
				generation.bounds_max[axis] = max(generation.bounds_max[axis], lod.bounds_max[axis])
			}
		}
	}
	if !have_bounds {
		generation.bounds_min = {}
		generation.bounds_max = {}
	}
	generation.ok = len(generation.skeleton.segments) > 0 && have_bounds
	generation.stats.memory_bytes = foliage_generation_memory_bytes(&generation)
	generation.stats.generation_ns = time.duration_nanoseconds(time.tick_diff(start_time, time.tick_now()))
	return generation
}
