// Deterministic tree/branch/root skeleton generation and leaf placement
// anchors. The skeleton is the shared intermediate representation for mesh
// generation, skinning, LOD reduction and the debug overlay.
package BF_Foliage

import "core:math"
import "core:mem"

Foliage_Segment_Kind :: enum u8 {
	Trunk,
	Branch,
	Root,
}

// Trunk/roots and branches draw from independent seed streams so regenerating
// one part does not reshuffle the other part's stable IDs or growth jitter.
FOLIAGE_SEED_STREAM_TRUNK  :: u64(0x7472_756E_6B00_0001)
FOLIAGE_SEED_STREAM_BRANCH :: u64(0x6272_616E_6368_0002)

foliage_part_seed :: proc(species: ^Foliage_Species, kind: Foliage_Segment_Kind) -> u64 {
	if species == nil do return 0
	stream := FOLIAGE_SEED_STREAM_TRUNK
	if kind == .Branch do stream = FOLIAGE_SEED_STREAM_BRANCH
	return foliage_hash_combine(species.seed, stream)
}

Foliage_Segment :: struct {
	id:          u64,
	parent_id:   u64,
	kind:        Foliage_Segment_Kind,
	start:       [3]f32,
	end:         [3]f32,
	direction:   [3]f32,
	normal:      [3]f32,
	binormal:    [3]f32,
	length:      f32,
	base_radius: f32,
	tip_radius:  f32,
	depth:       u32,
	order:       u32,
	t_start:     f32,
	t_end:       f32,
	terminal:    bool,
	split:       bool,
	pruned:      bool,
	dead:        bool,
}

Foliage_Leaf_Anchor :: struct {
	id:         u64,
	segment_id: u64,
	position:   [3]f32,
	normal:     [3]f32,
	tangent:    [3]f32,
	direction:  [3]f32,
	t:          f32,
	size_scale: f32,
	rotation:   f32,
	depth:      u32,
}

Foliage_Skeleton :: struct {
	segments:           [dynamic]Foliage_Segment,
	anchors:            [dynamic]Foliage_Leaf_Anchor,
	truncated_segments: bool,
	truncated_branches: bool,
	truncated_leaves:   bool,
	branch_count:       int,
	root_count:         int,
}

foliage_skeleton_free :: proc(skeleton: ^Foliage_Skeleton, allocator: mem.Allocator = context.allocator) {
	if skeleton == nil do return
	if skeleton.segments != nil do delete(skeleton.segments)
	if skeleton.anchors != nil do delete(skeleton.anchors)
	skeleton^ = {}
}

@(private)
Foliage_Branch_Base :: struct {
	position: [3]f32,
	depth:    u32,
}

@(private)
Foliage_Build_State :: struct {
	species:           ^Foliage_Species,
	cancel:            ^b32,
	allocator:         mem.Allocator,
	skeleton:          ^Foliage_Skeleton,
	max_depth:         u32,
	max_segments:      u32,
	max_branches:      u32,
	max_leaves:        u32,
	branch_started:    u32,
	branch_bases:      [dynamic]Foliage_Branch_Base,
	segment_overflow:  bool,
	branch_overflow:   bool,
	leaf_overflow:     bool,
}

@(private)
foliage_radius_at :: proc(species: ^Foliage_Species, t: f32) -> f32 {
	tt := clamp(t, 0, 1)
	return max(species.trunk.radius * (1.0 - species.trunk.taper * tt), f32(0.001))
}

@(private)
foliage_skeleton_push :: proc(
	state: ^Foliage_Build_State,
	segment: Foliage_Segment,
) -> (index: int, ok: bool) {
	if len(state.skeleton.segments) >= int(state.max_segments) {
		state.segment_overflow = true
		state.skeleton.truncated_segments = true
		return -1, false
	}
	append(&state.skeleton.segments, segment)
	return len(state.skeleton.segments) - 1, true
}

@(private)
foliage_branch_base_allowed :: proc(
	state: ^Foliage_Build_State,
	position: [3]f32,
	depth: u32,
) -> bool {
	separation := clamp(state.species.branches.min_separation, 0, 100)
	if separation <= 0 do return true
	separation_sq := separation * separation
	for base in state.branch_bases {
		if base.depth != depth do continue
		delta := foliage_vec_sub(position, base.position)
		if foliage_vec_dot(delta, delta) < separation_sq do return false
	}
	return true
}

@(private)
foliage_segment_closest_point :: proc(p, a, b: [3]f32) -> (closest: [3]f32, distance_sq: f32) {
	ab := foliage_vec_sub(b, a)
	len_sq := foliage_vec_dot(ab, ab)
	t := f32(0)
	if len_sq > 1e-12 {
		t = clamp(foliage_vec_dot(foliage_vec_sub(p, a), ab) / len_sq, 0, 1)
	}
	closest = foliage_vec_add(a, foliage_vec_scale(ab, t))
	delta := foliage_vec_sub(p, closest)
	return closest, foliage_vec_dot(delta, delta)
}

@(private)
foliage_segment_spawned_split :: proc(skeleton: ^Foliage_Skeleton, parent_id: u64) {
	if parent_id == 0 do return
	for &seg in skeleton.segments {
		if seg.id == parent_id {
			seg.split = true
			return
		}
	}
}

@(private)
foliage_trunk_direction :: proc(
	species: ^Foliage_Species,
	initial: [3]f32,
	noise_phase: f32,
	t: f32,
) -> [3]f32 {
	lean := [3]f32{species.trunk.lean[0], 0, species.trunk.lean[1]}
	curve := [3]f32{
		math.sin(noise_phase + t * 2.1),
		math.sin(noise_phase * 0.7 + t * 1.3) * 0.35,
		math.cos(noise_phase + t * 1.7),
	}
	dir := foliage_vec_add(initial, foliage_vec_scale(lean, t))
	dir = foliage_vec_add(dir, foliage_vec_scale(curve, species.trunk.curvature * 0.55))
	if species.generator == .Fallen_Log {
		dir = foliage_vec_add(dir, {0, 0.08 * t, 0})
	}
	return foliage_vec_norm(dir)
}

@(private)
foliage_build_segment_chain :: proc(
	state: ^Foliage_Build_State,
	start: [3]f32,
	initial_dir: [3]f32,
	length: f32,
	base_radius: f32,
	tip_radius: f32,
	segments: u32,
	kind: Foliage_Segment_Kind,
	depth: u32,
	order: u32,
	stream: u64,
	seed: u64,
	parent_id: u64,
	seed_phase: f32,
	curl: f32,
	droop: f32,
	ids: ^[dynamic]u64,
	points: ^[dynamic][3]f32,
) -> bool {
	if length <= 1e-5 || segments == 0 do return false
	if len(state.skeleton.segments) >= int(state.max_segments) {
		state.segment_overflow = true
		state.skeleton.truncated_segments = true
		return false
	}
	seg_count := clamp(segments, 1, FOLIAGE_MAX_BRANCH_SEGMENTS)
	seg_len := length / f32(seg_count)
	chain_start_index := len(state.skeleton.segments)
	pos := start
	parent := parent_id
	added := false
	dir_base := initial_dir
	if foliage_vec_len(dir_base) <= 1e-6 do dir_base = {0, 1, 0}
	dir_base = foliage_vec_norm(dir_base)
	for i in 0 ..< seg_count {
		if foliage_generation_cancelled(state.cancel) do break
		t0 := f32(i) / f32(seg_count)
		t1 := f32(i + 1) / f32(seg_count)
		dir := foliage_trunk_direction(state.species, dir_base, seed_phase, t0)
		if kind != .Trunk {
			noise := [3]f32 {
				math.sin(seed_phase + t0 * 3.0 + f32(order)),
				0,
				math.cos(seed_phase * 1.3 + t0 * 2.4),
			}
			curl_use := curl
			if kind == .Branch {
				curl_use = curl * foliage_curve_sample(&state.species.branches.curl_curve, t0)
			}
			dir = foliage_vec_add(dir, foliage_vec_scale(noise, curl_use * 0.35))
			if droop > 0 {
				droop_use := droop
				if kind == .Branch {
					droop_use = droop * foliage_curve_sample(&state.species.branches.droop_curve, t0)
				}
				dir = foliage_vec_add(dir, {0, -droop_use * t0, 0})
			}
			if kind == .Branch && state.species.branches.gravity != 0 {
			dir = foliage_vec_add(dir, {0, -state.species.branches.gravity * t0 * t0, 0})
		}
			if kind == .Branch && state.species.branches.light_bias != 0 {
				bias := clamp(state.species.branches.light_bias, -2, 2)
				dir = foliage_vec_add(dir, {0, bias * (0.35 + 0.65 * t0), 0})
			}
			if kind == .Branch && state.species.branches.collision_avoidance > 0 {
				strength := clamp(state.species.branches.collision_avoidance, 0, 1)
				push := [3]f32{}
				seg_radius := max(base_radius, 0.005)
				for j in 0 ..< chain_start_index {
					other := &state.skeleton.segments[j]
					closest, distance_sq := foliage_segment_closest_point(pos, other.start, other.end)
					clearance := (seg_radius + other.tip_radius) * 3.0
					if distance_sq >= clearance * clearance do continue
					distance := math.sqrt(distance_sq)
					away: [3]f32
					if distance > 1e-5 {
						away = foliage_vec_scale(foliage_vec_sub(pos, closest), 1.0 / distance)
					} else {
						away = foliage_vec_perp(other.direction)
					}
					push = foliage_vec_add(push, foliage_vec_scale(away, 1.0 - distance / clearance))
				}
				if foliage_vec_len(push) > 1e-5 {
					dir = foliage_vec_add(dir, foliage_vec_scale(push, strength))
				}
			}
			dir = foliage_vec_norm(dir)
		}
		next := foliage_vec_add(pos, foliage_vec_scale(dir, seg_len))
		base_r := base_radius + (tip_radius - base_radius) * t0
		tip_r := base_radius + (tip_radius - base_radius) * t1
		if kind == .Trunk {
			base_r = base_r * foliage_curve_sample(&state.species.trunk.radius_curve, t0)
			tip_r = tip_r * foliage_curve_sample(&state.species.trunk.radius_curve, t1)
		} else if kind == .Branch {
			base_r = base_r * foliage_curve_sample(&state.species.branches.radius_curve, t0)
			tip_r = tip_r * foliage_curve_sample(&state.species.branches.radius_curve, t1)
		}
		normal := foliage_vec_perp(dir)
		binormal := foliage_vec_norm(foliage_vec_cross(dir, normal))
		if kind == .Branch && state.species.branches.twist != 0 {
			tw := state.species.branches.twist * t0
			c := math.cos(tw)
			s := math.sin(tw)
			n0 := normal
			b0 := binormal
			normal = foliage_vec_norm(foliage_vec_add(foliage_vec_scale(n0, c), foliage_vec_scale(b0, s)))
			binormal = foliage_vec_norm(foliage_vec_add(foliage_vec_scale(b0, c), foliage_vec_scale(n0, -s)))
		}
		id := foliage_stable_id(
			seed, state.species.generator_version, stream, parent, u32(i),
		)
		seg := Foliage_Segment {
			id          = id,
			parent_id   = parent,
			kind        = kind,
			start       = pos,
			end         = next,
			direction   = dir,
			normal      = normal,
			binormal    = binormal,
			length      = seg_len,
			base_radius = max(base_r, 0.0005),
			tip_radius  = max(tip_r, 0.0003),
			depth       = depth,
			order       = order,
			t_start     = t0,
			t_end       = t1,
			terminal    = i == seg_count - 1,
		}
		_, ok := foliage_skeleton_push(state, seg)
		if !ok do break
		if ids != nil do append(ids, id)
		if points != nil {
			if len(points^) == 0 do append(points, pos)
			append(points, next)
		}
		if i > 0 do state.skeleton.segments[len(state.skeleton.segments) - 2].terminal = false
		parent = id
		pos = next
		added = true
	}
	return added
}

@(private)
foliage_chain_point_at :: proc(points: [] [3]f32, t: f32) -> [3]f32 {
	if len(points) == 0 do return {}
	if len(points) == 1 do return points[0]
	clamped := clamp(t, 0, 1) * f32(len(points) - 1)
	i := int(clamped)
	if i >= len(points) - 1 do return points[len(points) - 1]
	return foliage_vec_lerp(points[i], points[i + 1], clamped - f32(i))
}

@(private)
foliage_chain_segment_id_at :: proc(ids: []u64, t: f32) -> u64 {
	if len(ids) == 0 do return 0
	index := int(clamp(t, 0, 1) * f32(len(ids)))
	if index >= len(ids) do index = len(ids) - 1
	return ids[index]
}

@(private)
foliage_spawn_branches :: proc(
	state: ^Foliage_Build_State,
	parent_ids: []u64,
	parent_points: [] [3]f32,
	parent_branch_length: f32,
	depth: u32,
	parent_stream_base: u64,
	order: u32,
	spawn_count: u32,
	t_lo: f32,
) {
	species := state.species
	if depth > state.max_depth || spawn_count == 0 do return
	branch_seed := foliage_part_seed(species, .Branch)
	if len(parent_ids) == 0 || len(parent_points) < 2 do return

	effective := spawn_count
	if depth == 1 && species.branches.whorl_spacing > 0.01 {
		span := species.trunk.height * max(1.0 - species.branches.start_height, f32(0.05))
		spacing_count := int(span / species.branches.whorl_spacing) + 1
		effective = min(effective, u32(max(spacing_count, 1)))
	}

	for branch_index in 0 ..< effective {
		if foliage_generation_cancelled(state.cancel) do return
		if state.branch_started >= state.max_branches {
			state.branch_overflow = true
			state.skeleton.truncated_branches = true
			return
		}
		t_base: f32
		if depth == 1 {
			frac := (f32(branch_index) + 0.5) / f32(effective)
			t_base = species.branches.start_height +
				(1.0 - species.branches.start_height) * frac
		} else {
			frac := (f32(branch_index) + 0.5) / f32(max(effective, 1))
			t_base = t_lo + (0.95 - t_lo) * frac
		}
		parent_id := foliage_chain_segment_id_at(parent_ids, t_base)
		start := foliage_chain_point_at(parent_points, t_base)
		parent_dir := foliage_vec_norm(
			foliage_vec_sub(
				foliage_chain_point_at(parent_points, min(t_base + 0.05, 1)),
				p_start_or_zero(parent_points, t_base),
			),
		)
		if foliage_vec_len(parent_dir) <= 1e-5 do parent_dir = {0, 1, 0}

		if species.branches.prune_interior > 0 && depth == 1 && t_base > 0.25 && t_base < 0.75 {
			prune_hash := foliage_hash_combine(
				branch_seed, parent_id ~ (u64(branch_index + 1) * 0x9E37_79B9_7F4A_7C15),
			)
			if f32(prune_hash & 0xFFFF) / 65535.0 < species.branches.prune_interior do continue
		}
		if !foliage_branch_base_allowed(state, start, depth) do continue
		angle_scale := foliage_curve_sample(&species.branches.angle_curve, t_base)
		length_scale := foliage_curve_sample(&species.branches.length_curve, t_base)

		rng := foliage_rng_init(
			branch_seed, species.generator_version,
			parent_stream_base + u64(depth) * 0x100 + u64(branch_index), parent_id,
		)
		angle_jitter := foliage_rng_signed(&rng) * species.branches.angle_variation * 25
		angle_deg := clamp((species.branches.angle_deg + angle_jitter) * angle_scale, 5, 88)
		angle := angle_deg * math.PI / 180.0
		u := foliage_vec_perp(parent_dir)
		v := foliage_vec_norm(foliage_vec_cross(parent_dir, u))
		azimuth := f32(branch_index) * 2.399_963_1 +
			foliage_rng_signed(&rng) * species.branches.angle_variation * 1.5
		radial := foliage_vec_add(
			foliage_vec_scale(u, math.cos(azimuth)),
			foliage_vec_scale(v, math.sin(azimuth)),
		)
		dir := foliage_vec_norm(
			foliage_vec_add(
				foliage_vec_scale(parent_dir, math.cos(angle)),
				foliage_vec_scale(radial, math.sin(angle)),
			),
		)
		if species.branches.up_bias != 0 {
			dir = foliage_vec_norm(foliage_vec_add(dir, {0, species.branches.up_bias, 0}))
		}

		parent_radius := species.trunk.radius
		if depth > 1 {
			parent_radius = species.trunk.radius * 0.45 * foliage_radius_at(species, 0.5)
		}
		radius_ratio := depth == 1 ? species.branches.start_radius_ratio : species.branches.child_radius_ratio
		base_radius := max(parent_radius * radius_ratio, f32(0.003))
		variation := 1.0 + foliage_rng_signed(&rng) * species.branches.length_variation
		length := max(parent_branch_length * species.branches.length_ratio * variation * length_scale, f32(0.05))
		if depth == 1 {
			remaining := species.trunk.height * max(1.0 - t_base, f32(0.1))
			length = max(remaining * species.branches.length_ratio * variation * length_scale, f32(0.08))
		}
		tip_radius := max(base_radius * (1.0 - species.branches.taper), f32(0.001))

		ids: [dynamic]u64
		points: [dynamic][3]f32
		defer delete(ids)
		defer delete(points)
		stream := parent_stream_base + u64(depth) * 0x1000 + u64(branch_index) * 0x10
		if !foliage_build_segment_chain(
			state, start, dir, length, base_radius, tip_radius,
			species.branches.segments, .Branch, depth, order,
			stream, branch_seed, parent_id, foliage_rng_unit(&rng) * 6.283,
			species.branches.curl, species.branches.droop * f32(depth),
			&ids, &points,
		) {
			if state.segment_overflow do return
			continue
		}
		state.branch_started += 1
		state.skeleton.branch_count += 1
		append(&state.branch_bases, Foliage_Branch_Base{position = start, depth = depth})
		foliage_segment_spawned_split(state.skeleton, parent_id)

		if depth < state.max_depth {
			allow_children := true
			split_probability := clamp(species.branches.split_probability, 0, 1)
			if split_probability < 1 {
				child_id := ids[len(ids) - 1]
				split_rng := foliage_rng_init(
					branch_seed, species.generator_version, 0x4900 + u64(depth), child_id,
				)
				if foliage_rng_unit(&split_rng) >= split_probability do allow_children = false
			}
			if allow_children {
				sub_count := max(spawn_count / 2, u32(1))
				if depth >= 2 do sub_count = max(sub_count / 2, u32(1))
				foliage_spawn_branches(
					state, ids[:], points[:], length, depth + 1,
					parent_stream_base + u64(branch_index) * 0x20, order + 1,
					sub_count, 0.3,
				)
				if state.segment_overflow || state.branch_overflow do return
			}
		}
	}
}

@(private)
p_start_or_zero :: proc(points: [] [3]f32, t: f32) -> [3]f32 {
	return foliage_chain_point_at(points, max(t - 0.05, 0))
}

@(private)
foliage_build_leaves :: proc(state: ^Foliage_Build_State) {
	species := state.species
	if species.foliage.density <= 0 do return
	skeleton := state.skeleton
	for segment in skeleton.segments {
		if foliage_generation_cancelled(state.cancel) do return
		if segment.kind == .Root do continue
		if segment.depth < species.foliage.start_depth do continue
		density := species.foliage.density
		if segment.terminal do density *= max(species.foliage.terminal_density, 0)
		expected := segment.length * density
		anchor_seed := foliage_part_seed(species, segment.kind)
		rng := foliage_rng_init(
			anchor_seed, species.generator_version, 0x5000 + u64(segment.depth), segment.id,
		)
		count := int(expected)
		frac := expected - f32(count)
		if foliage_rng_unit(&rng) < frac do count += 1
		if count < 1 && segment.terminal && species.foliage.start_depth == 0 && density > 0 {
			count = 1
		}
		for j in 0 ..< count {
			if foliage_generation_cancelled(state.cancel) do return
			if len(state.skeleton.anchors) >= int(state.max_leaves) {
				state.leaf_overflow = true
				state.skeleton.truncated_leaves = true
				return
			}
			t := (f32(j) + 0.5 + foliage_rng_signed(&rng) * 0.15) / f32(max(count, 1))
			t = clamp(t, 0, 1)
			pos := foliage_vec_lerp(segment.start, segment.end, t)
			side_angle := foliage_rng_unit(&rng) * 2 * math.PI
			u := segment.normal
			v := segment.binormal
			radial := foliage_vec_add(
				foliage_vec_scale(u, math.cos(side_angle)),
				foliage_vec_scale(v, math.sin(side_angle)),
			)
			normal := foliage_vec_norm(
				foliage_vec_add(radial, foliage_vec_scale(segment.direction, 0.25)),
			)
			droop_amount := species.foliage.droop * foliage_curve_sample(&species.foliage.droop_curve, t)
			growth := foliage_vec_norm(
				foliage_vec_add(
					foliage_vec_add(radial, {0, -droop_amount, 0}),
					foliage_vec_scale(segment.direction, 0.4),
				),
			)
			id := foliage_stable_id(
				anchor_seed, species.generator_version,
				0x6000 + u64(segment.depth), segment.id, u32(j),
			)
			append(&state.skeleton.anchors, Foliage_Leaf_Anchor {
				id         = id,
				segment_id = segment.id,
				position   = pos,
				normal     = normal,
				tangent    = segment.direction,
				direction  = growth,
				t          = t,
				size_scale = 0.75 + foliage_rng_unit(&rng) * 0.5,
				rotation   = foliage_rng_unit(&rng) * 2 * math.PI,
				depth      = segment.depth,
			})
		}
	}
}

foliage_build_skeleton :: proc(
	species: ^Foliage_Species,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> Foliage_Skeleton {
	skeleton: Foliage_Skeleton
	if species == nil do return skeleton

	state := Foliage_Build_State {
		species      = species,
		cancel       = cancel,
		allocator    = allocator,
		skeleton     = &skeleton,
		max_depth    = min(species.branches.levels, species.limits.max_depth),
		max_segments = min(species.limits.max_segments, u32(1 << 16)),
		max_branches = min(species.limits.max_branches, u32(1 << 14)),
		max_leaves   = min(species.limits.max_leaves, u32(1 << 18)),
	}
	skeleton.segments = make([dynamic]Foliage_Segment, 0, 64, allocator)
	skeleton.anchors = make([dynamic]Foliage_Leaf_Anchor, 0, 128, allocator)
	state.branch_bases = make([dynamic]Foliage_Branch_Base, 0, 16, allocator)
	defer delete(state.branch_bases)

	stem_count := clamp(species.trunk.stem_count, 1, min(FOLIAGE_MAX_STEMS, state.max_segments))
	if stem_count != species.trunk.stem_count {
		skeleton.truncated_segments = true
	}

	trunk_segments := clamp(species.trunk.segments, 1, FOLIAGE_MAX_TRUNK_SEGMENTS)
	spread := f32(0)
	if stem_count > 1 {
		spread = max(species.trunk.radius * 2.0, species.trunk.height * 0.08)
	}

	all_trunk_ids: [dynamic]u64
	all_trunk_points: [dynamic][3]f32
	defer delete(all_trunk_ids)
	defer delete(all_trunk_points)
	trunk_seed := foliage_part_seed(species, .Trunk)

	for stem_index in 0 ..< stem_count {
		if foliage_generation_cancelled(cancel) do break
		stem_rng := foliage_rng_init(
			trunk_seed, species.generator_version, 0x1000 + u64(stem_index), 0,
		)
		angle := f32(stem_index) * 2 * math.PI / f32(max(stem_count, 1)) +
			foliage_rng_signed(&stem_rng) * 0.35
		base := [3]f32{math.cos(angle) * spread, 0, math.sin(angle) * spread}
		initial := [3]f32{
			species.trunk.lean[0] * 0.4 + math.cos(angle) * 0.12 * (stem_count > 1 ? 1 : 0),
			1,
			species.trunk.lean[1] * 0.4 + math.sin(angle) * 0.12 * (stem_count > 1 ? 1 : 0),
		}
		if species.generator == .Fallen_Log {
			base.y = species.trunk.radius
			initial = {1, 0, 0.15}
		}
		initial = foliage_vec_norm(initial)

		stem_height := species.trunk.height
		if stem_count > 1 {
			variation := 1.0 + foliage_rng_signed(&stem_rng) * species.trunk.stem_height_variation
			stem_height *= variation
			base.y = max(base.y, 0)
		}

		ids: [dynamic]u64
		points: [dynamic][3]f32
		defer delete(ids)
		defer delete(points)

		stream := 0x2000 + u64(stem_index)
		base_radius := max(species.trunk.radius * (1.0 + species.roots.flare * 0.35), 0.002)
		tip_radius := max(species.trunk.radius * (1.0 - species.trunk.taper), 0.001)
		foliage_build_segment_chain(
			&state, base, initial, stem_height, base_radius, tip_radius,
			trunk_segments, .Trunk, 0, 0, stream, trunk_seed, 0,
			foliage_rng_unit(&stem_rng) * 6.283, 0, 0,
			&ids, &points,
		)
		if len(ids) == 0 do continue
		for id in ids do append(&all_trunk_ids, id)
		for p in points do append(&all_trunk_points, p)

		if state.max_depth > 0 && species.branches.count > 0 && !state.segment_overflow {
			foliage_spawn_branches(
				&state, ids[:], points[:], stem_height, 1,
				stream, 1, species.branches.count, species.branches.start_height,
			)
		}
	}

	if species.roots.enabled && species.roots.count > 0 && !foliage_generation_cancelled(cancel) {
		root_count := min(species.roots.count, state.max_branches + 1)
		for i in 0 ..< root_count {
			if foliage_generation_cancelled(cancel) do break
			rng := foliage_rng_init(
				trunk_seed, species.generator_version, 0x3000 + u64(i), 0,
			)
			angle := f32(i) * 2 * math.PI / f32(max(root_count, 1)) +
				foliage_rng_signed(&rng) * 0.4
			initial := foliage_vec_norm({
				math.cos(angle) * species.roots.spread,
				-0.35,
				math.sin(angle) * species.roots.spread,
			})
			start := [3]f32{
				math.cos(angle) * species.trunk.radius * 0.6,
				0.05,
				math.sin(angle) * species.trunk.radius * 0.6,
			}
			length := species.roots.length * (1.0 + foliage_rng_signed(&rng) * species.roots.length_variation)
			base_r := max(species.roots.radius * (1.0 + species.roots.flare), 0.002)
			ids: [dynamic]u64
			points: [dynamic][3]f32
			defer delete(ids)
			defer delete(points)
			if foliage_build_segment_chain(
				&state, start, initial, length, base_r, base_r * 0.2,
				max(species.roots.segments, u32(2)), .Root, 0, 0,
				0x3500 + u64(i), trunk_seed, 0, foliage_rng_unit(&rng) * 6.283,
				species.roots.curl, species.roots.droop, &ids, &points,
			) {
				state.skeleton.root_count += 1
			}
		}
	}

	if !foliage_generation_cancelled(cancel) do foliage_build_leaves(&state)
	skeleton.truncated_segments = state.segment_overflow || skeleton.truncated_segments
	skeleton.truncated_branches = state.branch_overflow || skeleton.truncated_branches
	skeleton.truncated_leaves = state.leaf_overflow || skeleton.truncated_leaves
	return skeleton
}
