// Engine/src/Tools/asset_cook/bphys_write.odin
//
// Cook-side `.bphys` writer and skeletal rig generation. The generator is
// glTF-independent: it takes a cooked `Cook_Skeleton` (`.bSK`) and builds a
// ragdoll rig with one body per joint, capsule shapes fitted between each joint
// and its parent, hierarchy constraints and query-only hitbox marks.

package asset_cook

import "core:fmt"
import "core:math"
import "core:mem"
import "core:strings"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"

Cook_Physics_Body :: struct {
	bone_index:      u32,
	name:            string,
	body_type:       u8,
	flags:           u8,
	mass:            f32,
	linear_damping:  f32,
	angular_damping: f32,
	gravity_scale:   f32,
	profile:         u32,
	shape_offset:    u32,
	shape_count:     u32,
	position:        [3]f32,
	rotation:        [4]f32,
}

Cook_Physics_Profile :: struct {
	name:     string,
	category: u64,
	collides: u64,
	blocks:   u64,
}

Cook_Physics_Asset :: struct {
	skeleton_hash: u64,
	flags:         u32,
	import_source: string,
	bodies:        []Cook_Physics_Body,
	shapes:        []formats.BPHYS_Shape,
	points:        [][3]f32,
	constraints:   []formats.BPHYS_Constraint,
	profiles:      []Cook_Physics_Profile,
}

Cook_Physics_Generate_Options :: struct {
	capsule_radius_scale: f32,
	min_radius:           f32,
	max_radius:           f32,
	disable_hitboxes:     bool,
	// Extra bone names (case-insensitive) that also get a query-only hitbox.
	hitbox_names:         []string,
}

cook_physics_generate_default_options :: proc() -> Cook_Physics_Generate_Options {
	return Cook_Physics_Generate_Options {
		capsule_radius_scale = 0.28,
		min_radius           = 0.025,
		max_radius           = 0.35,
	}
}

cook_physics_asset_destroy :: proc(asset: ^Cook_Physics_Asset, allocator := context.allocator) {
	if asset == nil do return
	for body in asset.bodies {
		if len(body.name) > 0 do delete(body.name, allocator)
	}
	for profile in asset.profiles {
		if len(profile.name) > 0 do delete(profile.name, allocator)
	}
	if asset.bodies != nil do delete(asset.bodies, allocator)
	if asset.shapes != nil do delete(asset.shapes, allocator)
	if asset.points != nil do delete(asset.points, allocator)
	if asset.constraints != nil do delete(asset.constraints, allocator)
	if asset.profiles != nil do delete(asset.profiles, allocator)
	asset^ = {}
}

cook_write_bphys :: proc(output_path: string, asset: ^Cook_Physics_Asset) -> Write_Result {
	if asset == nil do return {false, "nil physics asset"}
	if len(asset.bodies) == 0 do return {false, "physics asset has no bodies"}
	if len(asset.bodies) > formats.BPHYS_MAX_BODIES ||
	   len(asset.shapes) > formats.BPHYS_MAX_SHAPES ||
	   len(asset.constraints) > formats.BPHYS_MAX_CONSTRAINTS ||
	   len(asset.points) > formats.BPHYS_MAX_POINTS ||
	   len(asset.profiles) > formats.BPHYS_MAX_PROFILES {
		return {false, "physics asset exceeds format caps"}
	}

	string_bytes: [dynamic]u8
	defer delete(string_bytes)
	append(&string_bytes, 0)
	add_string :: proc(buf: ^[dynamic]u8, text: string) -> u32 {
		if len(text) == 0 do return 0
		offset := u32(len(buf))
		append(buf, ..transmute([]u8)text)
		append(buf, 0)
		return offset
	}

	bodies := make([]formats.BPHYS_Body, len(asset.bodies), context.allocator)
	defer delete(bodies)
	for body, i in asset.bodies {
		if body.shape_count > formats.BPHYS_MAX_SHAPES_PER_BODY {
			return {false, "body exceeds the shape cap"}
		}
		if int(body.shape_offset) + int(body.shape_count) > len(asset.shapes) {
			return {false, "body shape range out of bounds"}
		}
		bodies[i] = formats.BPHYS_Body {
			bone_index      = body.bone_index,
			name_offset     = add_string(&string_bytes, body.name),
			body_type       = body.body_type,
			flags           = body.flags,
			mass            = body.mass,
			linear_damping  = body.linear_damping,
			angular_damping = body.angular_damping,
			gravity_scale   = body.gravity_scale,
			profile         = body.profile,
			shape_offset    = body.shape_offset,
			shape_count     = body.shape_count,
			position        = body.position,
			rotation        = body.rotation,
		}
	}

	for constraint in asset.constraints {
		if int(constraint.body_a) >= len(asset.bodies) || int(constraint.body_b) >= len(asset.bodies) ||
		   constraint.body_a == constraint.body_b {
			return {false, "constraint body index out of bounds"}
		}
	}
	for shape in asset.shapes {
		if shape.point_count > 0 && int(shape.point_offset) + int(shape.point_count) > len(asset.points) {
			return {false, "shape point range out of bounds"}
		}
	}

	profiles := make([]formats.BPHYS_Profile, len(asset.profiles), context.allocator)
	defer delete(profiles)
	for profile, i in asset.profiles {
		profiles[i] = formats.BPHYS_Profile {
			name_offset = add_string(&string_bytes, profile.name),
			category    = profile.category,
			collides    = profile.collides,
			blocks      = profile.blocks,
		}
	}

	import_record: formats.BPHYS_Import_Source
	has_import_source := len(asset.import_source) > 0
	if has_import_source do import_record.source_offset = add_string(&string_bytes, asset.import_source)

	flags := formats.BPHYS_FLAG_LITTLE_ENDIAN | asset.flags
	for shape in asset.shapes {
		if (shape.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0 {
			flags |= formats.BPHYS_FLAG_HAS_HITBOXES
		}
	}
	header := formats.BPHYS_Header {
		skeleton_hash    = asset.skeleton_hash,
		body_count       = u32(len(asset.bodies)),
		shape_count      = u32(len(asset.shapes)),
		constraint_count = u32(len(asset.constraints)),
		point_count      = u32(len(asset.points)),
		profile_count    = u32(len(asset.profiles)),
		flags            = flags,
	}

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BPHYS_SECTION_STRINGS,     data = string_bytes[:]},
		formats.Container_Section_Data{id = formats.BPHYS_SECTION_HEADER,      data = mem.ptr_to_bytes(&header)},
	)
	if len(bodies) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BPHYS_SECTION_BODIES, data = mem.slice_to_bytes(bodies),
	})
	if len(asset.shapes) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BPHYS_SECTION_SHAPES, data = mem.slice_to_bytes(asset.shapes),
	})
	if len(asset.points) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BPHYS_SECTION_POINTS, data = mem.slice_to_bytes(asset.points),
	})
	if len(asset.constraints) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BPHYS_SECTION_CONSTRAINTS, data = mem.slice_to_bytes(asset.constraints),
	})
	if len(profiles) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BPHYS_SECTION_PROFILES, data = mem.slice_to_bytes(profiles),
	})
	if has_import_source do append(&sections, formats.Container_Section_Data {
		id = formats.BPHYS_SECTION_IMPORT_SOURCE, data = mem.ptr_to_bytes(&import_record),
	})

	if !formats.container_write_file(
		output_path,
		formats.BPHYS_MAGIC,
		formats.BPHYS_VERSION,
		formats.BPHYS_FLAG_LITTLE_ENDIAN,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}
	return {true, "ok"}
}

// --- Skeleton rig generation ----------------------------------------------

@(private)
bphys_quat_from_mat4 :: proc(m: mth.Mat4) -> (q: quaternion128) {
	_, rot, _ := mth.mat4_decompose_trs(m)
	return rot
}

@(private)
bphys_quat_normalize :: proc(q: quaternion128) -> quaternion128 {
	l2 := q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z
	if !(l2 > 1e-12) do return quaternion(w = 1, x = 0, y = 0, z = 0)
	inv := 1.0 / math.sqrt(l2)
	return quaternion(w = q.w * inv, x = q.x * inv, y = q.y * inv, z = q.z * inv)
}

@(private)
bphys_quat_conj :: proc(q: quaternion128) -> quaternion128 {
	return quaternion(w = q.w, x = -q.x, y = -q.y, z = -q.z)
}

@(private)
bphys_quat_rotate :: proc(q: quaternion128, v: mth.Vec3) -> mth.Vec3 {
	tx := 2.0 * (q.y * v[2] - q.z * v[1])
	ty := 2.0 * (q.z * v[0] - q.x * v[2])
	tz := 2.0 * (q.x * v[1] - q.y * v[0])
	return {
		v[0] + q.w * tx + (q.y * tz - q.z * ty),
		v[1] + q.w * ty + (q.z * tx - q.x * tz),
		v[2] + q.w * tz + (q.x * ty - q.y * tx),
	}
}

@(private)
bphys_quat_from_y_to :: proc(axis: mth.Vec3) -> quaternion128 {
	dir := mth.vec3_norm(axis)
	dot := clamp(dir[1], -1.0, 1.0)
	if dot > 0.9999 do return quaternion(w = 1, x = 0, y = 0, z = 0)
	if dot < -0.9999 do return quaternion(w = 0, x = 1, y = 0, z = 0)
	// Cross((0,1,0), dir) = (dir.z, 0, -dir.x)
	return bphys_quat_normalize(quaternion(w = 1.0 + dot, x = dir[2], y = 0, z = -dir[0]))
}

@(private)
bphys_quat_to_array :: proc(q: quaternion128) -> [4]f32 {
	return {q.x, q.y, q.z, q.w}
}

@(private)
bphys_quat_from_array :: proc(r: [4]f32) -> quaternion128 {
	return bphys_quat_normalize(quaternion(w = r[3], x = r[0], y = r[1], z = r[2]))
}

@(private)
bphys_name_is_hitbox :: proc(name: string, extra: []string) -> bool {
	for candidate in extra {
		if len(candidate) > 0 && len(candidate) == len(name) && strings.equal_fold(candidate, name) {
			return true
		}
	}
	return false
}

// cook_generate_bphys_from_skeleton builds a ragdoll rig from the skeleton's
// rest pose. The caller owns the result and releases it with
// cook_physics_asset_destroy.
cook_generate_bphys_from_skeleton :: proc(
	skeleton: ^Cook_Skeleton,
	options: Cook_Physics_Generate_Options = {},
	allocator := context.allocator,
) -> (asset: Cook_Physics_Asset, ok: bool) {
	if skeleton == nil || len(skeleton.joints) == 0 do return {}, false
	opts := options
	defaults := cook_physics_generate_default_options()
	if !(opts.capsule_radius_scale > 0) do opts.capsule_radius_scale = defaults.capsule_radius_scale
	if !(opts.min_radius > 0) do opts.min_radius = defaults.min_radius
	if !(opts.max_radius > 0) do opts.max_radius = defaults.max_radius
	if opts.max_radius < opts.min_radius do opts.max_radius = opts.min_radius

	joint_count := len(skeleton.joints)
	world_mats := make([]mth.Mat4, joint_count, allocator)
	defer delete(world_mats, allocator)
	child_counts := make([]int, joint_count, allocator)
	defer delete(child_counts, allocator)
	resolved := make([]bool, joint_count, allocator)
	defer delete(resolved, allocator)

	resolve_world :: proc(
		joints: []Cook_Skeleton_Joint,
		index: int,
		world_mats: []mth.Mat4,
		resolved: []bool,
	) -> mth.Mat4 {
		if index < 0 || index >= len(joints) do return mth.MAT4_IDENTITY
		if resolved[index] do return world_mats[index]
		joint := joints[index]
		local := joint.local
		if joint.parent != formats.BSK_JOINT_ROOT && int(joint.parent) < len(joints) {
			parent := resolve_world(joints, int(joint.parent), world_mats, resolved)
			world_mats[index] = mth.mat4_mul(parent, local)
		} else {
			world_mats[index] = local
		}
		resolved[index] = true
		return world_mats[index]
	}

	for i in 0 ..< joint_count {
		joint := skeleton.joints[i]
		_ = resolve_world(skeleton.joints, i, world_mats, resolved)
		if joint.parent != formats.BSK_JOINT_ROOT && int(joint.parent) < joint_count {
			child_counts[joint.parent] += 1
		}
	}

	// Pre-count shapes so the flat arrays are sized once.
	shape_count := joint_count
	if !opts.disable_hitboxes {
		for i in 0 ..< joint_count {
			is_leaf := child_counts[i] == 0
			if is_leaf || bphys_name_is_hitbox(skeleton.joints[i].name, opts.hitbox_names) {
				shape_count += 1
			}
		}
	}
	if shape_count > formats.BPHYS_MAX_SHAPES || shape_count > joint_count * formats.BPHYS_MAX_SHAPES_PER_BODY {
		return {}, false
	}

	constraint_count := 0
	for i in 0 ..< joint_count {
		p := skeleton.joints[i].parent
		if p != formats.BSK_JOINT_ROOT && int(p) < joint_count && int(p) != i do constraint_count += 1
	}

	bodies := make([]Cook_Physics_Body, joint_count, allocator)
	shapes := make([]formats.BPHYS_Shape, shape_count, allocator)
	constraints := make([]formats.BPHYS_Constraint, constraint_count, allocator)
	shape_cursor := 0
	constraint_cursor := 0
	profiles := make([]Cook_Physics_Profile, 1, allocator)
	profiles[0] = Cook_Physics_Profile {
		name     = strings.clone("Default", allocator),
		category = 1,
		collides = ~u64(0),
		blocks   = ~u64(0),
	}
	success := false
	defer if !success {
		for body in bodies do if len(body.name) > 0 do delete(body.name, allocator)
		delete(bodies, allocator)
		delete(shapes, allocator)
		delete(constraints, allocator)
		for profile in profiles do if len(profile.name) > 0 do delete(profile.name, allocator)
		delete(profiles, allocator)
	}

	for i in 0 ..< joint_count {
		joint := skeleton.joints[i]
		pos, rot, _ := mth.mat4_decompose_trs(world_mats[i])
		body_pos := [3]f32{pos.x, pos.y, pos.z}
		body_rot := bphys_quat_normalize(rot)

		// Pick the bone segment: joint -> parent, or joint -> first child for
		// roots/leaves, or a short fallback segment.
		start := pos
		end := mth.Vec3{pos.x, pos.y + 0.15, pos.z}
		has_end := false
		if joint.parent != formats.BSK_JOINT_ROOT && int(joint.parent) < joint_count {
			p_pos, _, _ := mth.mat4_decompose_trs(world_mats[int(joint.parent)])
			if mth.vec3_len(mth.vec3_sub(p_pos, start)) > 1e-4 {
				end = p_pos
				has_end = true
			}
		}
		if !has_end {
			for c in 0 ..< joint_count {
				if c == i do continue
				if int(skeleton.joints[c].parent) == i {
					c_pos, _, _ := mth.mat4_decompose_trs(world_mats[c])
					if mth.vec3_len(mth.vec3_sub(c_pos, start)) > 1e-4 {
						end = c_pos
						has_end = true
						break
					}
				}
			}
		}
		segment := mth.vec3_sub(end, start)
		length := mth.vec3_len(segment)
		radius := clamp(length * opts.capsule_radius_scale, opts.min_radius, opts.max_radius)
		if length <= 1e-4 {
			length = 0.1
			radius = opts.min_radius
			segment = {0, length, 0}
		}
		mid := mth.Vec3{(start[0] + end[0]) * 0.5, (start[1] + end[1]) * 0.5, (start[2] + end[2]) * 0.5}
		local_center := bphys_quat_rotate(bphys_quat_conj(body_rot), mth.vec3_sub(mid, start))
		local_dir := bphys_quat_rotate(bphys_quat_conj(body_rot), mth.vec3_norm(segment))
		shape_rot := bphys_quat_from_y_to(local_dir)
		half_height := length * 0.5 + radius

		volume := math.PI * radius * radius * (length + (4.0 / 3.0) * radius)
		mass := max(volume * 900.0, f32(0.25))

		is_leaf := child_counts[i] == 0
		get_hitbox := !opts.disable_hitboxes &&
			(is_leaf || bphys_name_is_hitbox(joint.name, opts.hitbox_names))

		body_shape_start := u32(shape_cursor)
		shapes[shape_cursor] = formats.BPHYS_Shape {
			type           = formats.BPHYS_SHAPE_CAPSULE,
			local_position = {local_center[0], local_center[1], local_center[2]},
			local_rotation = bphys_quat_to_array(shape_rot),
			local_scale    = {1, 1, 1},
			params         = {radius, half_height, 0, 0, 0, 0, 0, 0},
			surface        = {0.6, 0.05, 0, 1},
			filter         = {1, ~u64(0), 0},
			flags          = 0,
		}
		shape_cursor += 1
		if get_hitbox {
			hitbox_radius := max(radius, f32(0.05))
			shapes[shape_cursor] = formats.BPHYS_Shape {
				type           = formats.BPHYS_SHAPE_SPHERE,
				local_position = {local_center[0], local_center[1], local_center[2]},
				local_rotation = {0, 0, 0, 1},
				local_scale    = {1, 1, 1},
				params         = {hitbox_radius, 0, 0, 0, 0, 0, 0, 0},
				surface        = {0, 0, 0, 0},
				filter         = {1, ~u64(0), 0},
				flags          = formats.BPHYS_SHAPE_FLAG_QUERY_ONLY,
			}
			shape_cursor += 1
		}

		bodies[i] = Cook_Physics_Body {
			bone_index      = u32(i),
			name            = strings.clone(joint.name, allocator),
			body_type       = formats.BPHYS_BODY_TYPE_DYNAMIC,
			mass            = mass,
			linear_damping  = 0.05,
			angular_damping = 0.1,
			gravity_scale   = 1,
			profile         = 0,
			shape_offset    = body_shape_start,
			shape_count     = u32(shape_cursor) - body_shape_start,
			position        = body_pos,
			rotation        = bphys_quat_to_array(body_rot),
		}

		if joint.parent != formats.BSK_JOINT_ROOT && int(joint.parent) < joint_count && int(joint.parent) != i {
			parent_index := int(joint.parent)
			parent_pos, parent_rot_raw, _ := mth.mat4_decompose_trs(world_mats[parent_index])
			parent_rot := bphys_quat_normalize(parent_rot_raw)
			anchor_a := bphys_quat_rotate(bphys_quat_conj(parent_rot), mth.vec3_sub(pos, parent_pos))
			rel_rot := bphys_quat_normalize(mth.quat_mul(bphys_quat_conj(parent_rot), body_rot))
			branching := child_counts[parent_index] > 1 || child_counts[i] > 1
			joint_type := branching ? formats.BPHYS_JOINT_BALL : formats.BPHYS_JOINT_HINGE
			lower: f32 = branching ? -0.35 : -0.75
			upper: f32 = branching ? 0.7 : 0.75
			constraints[constraint_cursor] = formats.BPHYS_Constraint {
				body_a               = u32(parent_index),
				body_b               = u32(i),
				joint_type           = joint_type,
				collide_connected    = 0,
				enable_limit         = 1,
				enable_motor         = 0,
				enable_spring        = 0,
				local_position_a     = {anchor_a[0], anchor_a[1], anchor_a[2]},
				local_rotation_a     = bphys_quat_to_array(rel_rot),
				local_position_b     = {0, 0, 0},
				local_rotation_b     = {0, 0, 0, 1},
				lower_limit          = lower,
				upper_limit          = upper,
				spring_hertz         = 0,
				spring_damping_ratio = 0,
				length               = length,
				min_length           = 0,
				max_length           = 0,
			}
			constraint_cursor += 1
		}
	}

	asset = Cook_Physics_Asset {
		skeleton_hash = skeleton.id,
		flags         = 0,
		import_source = skeleton.import_source,
		bodies        = bodies,
		shapes        = shapes,
		points        = nil,
		constraints   = constraints,
		profiles      = profiles,
	}
	success = true
	return asset, true
}
