// Physics Asset Editor document model: load/save `.bphys`, generate a default
// rig from a `.bSK`, edit bodies/shapes/constraints/hitboxes, copy opposite
// limbs and bind the asset to a `.bSKM` entity by skeleton content hash.
package BF_Editor_Physics

import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"
import cook "../../Tools/asset_cook"

PHYSICS_ASSET_EDITOR_TOOL_KEY :: "physics_asset_editor"

Physics_Asset_Body_Doc :: struct {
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

Physics_Asset_Profile_Doc :: struct {
	name:     string,
	category: u64,
	collides: u64,
	blocks:   u64,
}

Physics_Asset_Doc :: struct {
	skeleton_hash: u64,
	flags:         u32,
	import_source: string,
	bodies:        [dynamic]Physics_Asset_Body_Doc,
	shapes:        [dynamic]formats.BPHYS_Shape,
	points:        [dynamic][3]f32,
	constraints:   [dynamic]formats.BPHYS_Constraint,
	profiles:      [dynamic]Physics_Asset_Profile_Doc,
}

physics_asset_doc_init :: proc(doc: ^Physics_Asset_Doc, allocator: mem.Allocator) {
	if doc == nil do return
	doc.bodies = make([dynamic]Physics_Asset_Body_Doc, 0, 8, allocator)
	doc.shapes = make([dynamic]formats.BPHYS_Shape, 0, 16, allocator)
	doc.points = make([dynamic][3]f32, 0, 16, allocator)
	doc.constraints = make([dynamic]formats.BPHYS_Constraint, 0, 8, allocator)
	doc.profiles = make([dynamic]Physics_Asset_Profile_Doc, 0, 2, allocator)
}

physics_asset_doc_clear :: proc(doc: ^Physics_Asset_Doc, allocator: mem.Allocator) {
	if doc == nil do return
	for body in doc.bodies {
		if len(body.name) > 0 do delete(body.name, allocator)
	}
	for profile in doc.profiles {
		if len(profile.name) > 0 do delete(profile.name, allocator)
	}
	if len(doc.import_source) > 0 do delete(doc.import_source, allocator)
	if doc.bodies != nil do delete(doc.bodies)
	if doc.shapes != nil do delete(doc.shapes)
	if doc.points != nil do delete(doc.points)
	if doc.constraints != nil do delete(doc.constraints)
	if doc.profiles != nil do delete(doc.profiles)
	doc^ = {}
}

physics_asset_abs_path :: proc(source: string, allocator: mem.Allocator) -> (string, bool) {
	if len(source) == 0 do return "", false
	if filepath.is_abs(source) do return strings.clone(source, allocator), true
	if len(EXT.asset_root) > 0 {
		if joined, err := filepath.join({EXT.asset_root, source}, allocator); err == nil {
			return joined, true
		}
	}
	if os.exists(source) do return strings.clone(source, allocator), true
	return "", false
}

@(private)
physics_asset_doc_from_view :: proc(
	doc: ^Physics_Asset_Doc,
	view: ^formats.Bphys_View,
	allocator: mem.Allocator,
) {
	physics_asset_doc_clear(doc, allocator)
	physics_asset_doc_init(doc, allocator)
	doc.skeleton_hash = view.header.skeleton_hash
	doc.flags = view.header.flags
	if source := formats.bphys_import_source(view); len(source) > 0 {
		doc.import_source = strings.clone(source, allocator)
	}
	for body, i in view.bodies {
		name := formats.bphys_body_name(view, i)
		append(&doc.bodies, Physics_Asset_Body_Doc {
			bone_index      = body.bone_index,
			name            = len(name) > 0 ? strings.clone(name, allocator) : "",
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
		})
	}
	for shape in view.shapes do append(&doc.shapes, shape)
	for point in view.points do append(&doc.points, point)
	for constraint in view.constraints do append(&doc.constraints, constraint)
	for profile, i in view.profiles {
		name := formats.bphys_profile_name(view, i)
		append(&doc.profiles, Physics_Asset_Profile_Doc {
			name     = len(name) > 0 ? strings.clone(name, allocator) : "",
			category = profile.category,
			collides = profile.collides,
			blocks   = profile.blocks,
		})
	}
}

physics_asset_doc_load_file :: proc(
	doc: ^Physics_Asset_Doc,
	source: string,
	allocator: mem.Allocator,
) -> bool {
	abs, ok := physics_asset_abs_path(source, allocator)
	if !ok do return false
	defer delete(abs, allocator)
	data, read_err := os.read_entire_file(abs, allocator)
	if read_err != nil do return false
	defer delete(data, allocator)
	view, parsed := formats.bphys_view_parse(data, allocator)
	if !parsed do return false
	defer formats.bphys_view_destroy(&view)
	physics_asset_doc_from_view(doc, &view, allocator)
	return true
}

@(private)
physics_asset_doc_to_cook :: proc(
	doc: ^Physics_Asset_Doc,
	allocator: mem.Allocator,
) -> (asset: cook.Cook_Physics_Asset, ok: bool) {
	if doc == nil do return {}, false
	bodies := make([]cook.Cook_Physics_Body, len(doc.bodies), allocator)
	for body, i in doc.bodies {
		bodies[i] = cook.Cook_Physics_Body {
			bone_index      = body.bone_index,
			name            = body.name,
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
	profiles := make([]cook.Cook_Physics_Profile, len(doc.profiles), allocator)
	for profile, i in doc.profiles {
		profiles[i] = cook.Cook_Physics_Profile {
			name     = profile.name,
			category = profile.category,
			collides = profile.collides,
			blocks   = profile.blocks,
		}
	}
	return cook.Cook_Physics_Asset {
		skeleton_hash = doc.skeleton_hash,
		flags         = doc.flags,
		import_source = doc.import_source,
		bodies        = bodies,
		shapes        = doc.shapes[:],
		points        = doc.points[:],
		constraints   = doc.constraints[:],
		profiles      = profiles,
	}, true
}

physics_asset_doc_save_file :: proc(
	doc: ^Physics_Asset_Doc,
	source: string,
	allocator: mem.Allocator,
) -> bool {
	abs, ok := physics_asset_abs_path(source, allocator)
	if !ok do return false
	defer delete(abs, allocator)
	temp := context.temp_allocator
	asset, built := physics_asset_doc_to_cook(doc, temp)
	if !built do return false
	write := cook.cook_write_bphys(abs, &asset)
	return write.ok
}

physics_asset_doc_generate_from_skeleton :: proc(
	doc: ^Physics_Asset_Doc,
	skeleton_source: string,
	allocator: mem.Allocator,
) -> bool {
	abs, ok := physics_asset_abs_path(skeleton_source, allocator)
	if !ok do return false
	defer delete(abs, allocator)
	data, read_err := os.read_entire_file(abs, allocator)
	if read_err != nil do return false
	defer delete(data, allocator)
	view, parsed := formats.bsk_view_parse(data, allocator)
	if !parsed do return false
	defer formats.bsk_view_destroy(&view)

	joint_count := len(view.joints)
	joints := make([]cook.Cook_Skeleton_Joint, joint_count, context.temp_allocator)
	for i in 0 ..< joint_count {
		local := view.local[i]
		rot: quaternion128 = quaternion(
			w = local.rotation[3], x = local.rotation[0], y = local.rotation[1], z = local.rotation[2],
		)
		joints[i] = cook.Cook_Skeleton_Joint {
			node_index   = view.joints[i].node_index,
			parent       = view.joints[i].parent,
			local        = mth.mat4_from_trs(
				mth.Vec3{local.position[0], local.position[1], local.position[2]}, rot,
				mth.Vec3{local.scale[0], local.scale[1], local.scale[2]},
			),
			inverse_bind = mth.Mat4(view.inverse_bind[i].m),
			name         = formats.bsk_joint_name(&view, i),
		}
	}
	skeleton := cook.Cook_Skeleton {
		name          = formats.bsk_name(&view),
		id            = view.header.skeleton_id,
		joints        = joints,
		import_source = formats.bsk_import_source(&view),
	}
	asset, generated := cook.cook_generate_bphys_from_skeleton(&skeleton)
	if !generated do return false
	defer cook.cook_physics_asset_destroy(&asset)

	physics_asset_doc_clear(doc, allocator)
	physics_asset_doc_init(doc, allocator)
	doc.skeleton_hash = asset.skeleton_hash
	doc.flags = asset.flags
	if len(asset.import_source) > 0 do doc.import_source = strings.clone(asset.import_source, allocator)
	for body in asset.bodies {
		append(&doc.bodies, Physics_Asset_Body_Doc {
			bone_index      = body.bone_index,
			name            = len(body.name) > 0 ? strings.clone(body.name, allocator) : "",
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
		})
	}
	for shape in asset.shapes do append(&doc.shapes, shape)
	for point in asset.points do append(&doc.points, point)
	for constraint in asset.constraints do append(&doc.constraints, constraint)
	for profile in asset.profiles {
		append(&doc.profiles, Physics_Asset_Profile_Doc {
			name     = len(profile.name) > 0 ? strings.clone(profile.name, allocator) : "",
			category = profile.category,
			collides = profile.collides,
			blocks   = profile.blocks,
		})
	}
	return true
}

// --- Body/shape/constraint edits -------------------------------------------

physics_asset_doc_rebuild_shape_spans :: proc(doc: ^Physics_Asset_Doc) {
	if doc == nil do return
	cursor := u32(0)
	for &body in doc.bodies {
		body.shape_offset = cursor
		if cursor + body.shape_count > u32(len(doc.shapes)) {
			body.shape_count = u32(len(doc.shapes)) - min(cursor, u32(len(doc.shapes)))
		}
		cursor += body.shape_count
	}
}

physics_asset_doc_set_body_shapes :: proc(
	doc: ^Physics_Asset_Doc,
	body_index: int,
	shapes: []formats.BPHYS_Shape,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return false
	new_shapes := make([dynamic]formats.BPHYS_Shape, 0, len(doc.shapes) + len(shapes), allocator)
	for body, i in doc.bodies {
		start := u32(len(new_shapes))
		if i == body_index {
			for shape in shapes do append(&new_shapes, shape)
		} else {
			old_start := int(body.shape_offset)
			count := int(body.shape_count)
			if old_start >= 0 && count >= 0 && old_start + count <= len(doc.shapes) {
				for shape in doc.shapes[old_start:old_start + count] do append(&new_shapes, shape)
			}
		}
		doc.bodies[i].shape_offset = start
		doc.bodies[i].shape_count = u32(len(new_shapes)) - start
	}
	if doc.shapes != nil do delete(doc.shapes)
	doc.shapes = new_shapes
	return true
}

physics_asset_doc_body_shapes :: proc(
	doc: ^Physics_Asset_Doc,
	body_index: int,
) -> []formats.BPHYS_Shape {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return nil
	body := doc.bodies[body_index]
	start := int(body.shape_offset)
	count := int(body.shape_count)
	if start < 0 || count < 0 || start + count > len(doc.shapes) do return nil
	return doc.shapes[start:start + count]
}

physics_asset_default_shape :: proc(type := u8(formats.BPHYS_SHAPE_CAPSULE)) -> formats.BPHYS_Shape {
	return formats.BPHYS_Shape {
		type           = type,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {0.1, 0.3, 0, 0, 0, 0, 0, 0},
		surface        = {0.6, 0.05, 0, 1},
		filter         = {1, ~u64(0), 0},
	}
}

physics_asset_doc_add_body :: proc(doc: ^Physics_Asset_Doc, allocator: mem.Allocator) -> int {
	if doc == nil do return -1
	index := len(doc.bodies)
	append(&doc.bodies, Physics_Asset_Body_Doc {
		bone_index      = formats.BPHYS_BONE_NONE,
		name            = strings.clone("body", allocator),
		body_type       = formats.BPHYS_BODY_TYPE_DYNAMIC,
		mass            = 1,
		linear_damping  = 0.05,
		angular_damping = 0.1,
		gravity_scale   = 1,
		rotation        = {0, 0, 0, 1},
		position        = {0, 1, 0},
	})
	shape := physics_asset_default_shape()
	physics_asset_doc_set_body_shapes(doc, index, []formats.BPHYS_Shape{shape}, allocator)
	return index
}

physics_asset_doc_remove_body :: proc(doc: ^Physics_Asset_Doc, body_index: int, allocator: mem.Allocator) -> bool {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return false
	body := doc.bodies[body_index]
	start := int(body.shape_offset)
	count := int(body.shape_count)
	if len(body.name) > 0 do delete(body.name, allocator)
	ordered_remove(&doc.bodies, body_index)
	if start >= 0 && count >= 0 && start + count <= len(doc.shapes) {
		// Swap-free ordered removal keeps shape reads simple for small documents.
		for i in 0 ..< count {
			ordered_remove(&doc.shapes, start)
		}
	}
	// Drop constraints touching the body and remap remaining body indices.
	for i := len(doc.constraints) - 1; i >= 0; i -= 1 {
		c := &doc.constraints[i]
		if int(c.body_a) == body_index || int(c.body_b) == body_index {
			ordered_remove(&doc.constraints, i)
			continue
		}
		if int(c.body_a) > body_index do c.body_a -= 1
		if int(c.body_b) > body_index do c.body_b -= 1
	}
	physics_asset_doc_rebuild_shape_spans(doc)
	return true
}

physics_asset_doc_copy_opposite :: proc(
	doc: ^Physics_Asset_Doc,
	body_index: int,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return false
	mirror_index := physics_asset_mirror_body(doc, body_index)
	if mirror_index < 0 || mirror_index == body_index do return false
	source_shapes := physics_asset_doc_body_shapes(doc, body_index)
	if len(source_shapes) == 0 do return false
	copied := make([dynamic]formats.BPHYS_Shape, 0, len(source_shapes), allocator)
	for shape in source_shapes {
		mirrored := shape
		mirrored.local_position[0] = -mirrored.local_position[0]
		mirrored.local_rotation[1] = -mirrored.local_rotation[1]
		mirrored.local_rotation[2] = -mirrored.local_rotation[2]
		append(&copied, mirrored)
	}
	ok := physics_asset_doc_set_body_shapes(doc, mirror_index, copied[:], allocator)
	delete(copied)
	return ok
}

physics_asset_doc_autofit_body_shape :: proc(
	doc: ^Physics_Asset_Doc,
	body_index: int,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return false
	shape := physics_asset_default_shape()
	body := doc.bodies[body_index]
	// Fit a capsule from the body origin along its local Y with a radius derived
	// from the body mass; the generated rig already carries per-bone fits.
	radius := clamp(math.sqrt(max(body.mass, f32(0.01))) * 0.08, f32(0.03), f32(0.35))
	shape.params[0] = radius
	shape.params[1] = radius * 2.5
	return physics_asset_doc_set_body_shapes(doc, body_index, []formats.BPHYS_Shape{shape}, allocator)
}

physics_asset_doc_add_constraint :: proc(doc: ^Physics_Asset_Doc, body_index: int) -> int {
	if doc == nil || len(doc.bodies) < 2 do return -1
	other := body_index > 0 ? body_index - 1 : 1
	if other == body_index do return -1
	append(&doc.constraints, formats.BPHYS_Constraint {
		body_a               = u32(other),
		body_b               = u32(body_index),
		joint_type           = formats.BPHYS_JOINT_BALL,
		enable_limit         = 1,
		local_rotation_a     = {0, 0, 0, 1},
		local_rotation_b     = {0, 0, 0, 1},
		lower_limit          = -0.35,
		upper_limit          = 0.7,
	})
	return len(doc.constraints) - 1
}

physics_asset_doc_remove_constraint :: proc(doc: ^Physics_Asset_Doc, index: int) -> bool {
	if doc == nil || index < 0 || index >= len(doc.constraints) do return false
	ordered_remove(&doc.constraints, index)
	return true
}

physics_asset_doc_set_shape_hitbox :: proc(doc: ^Physics_Asset_Doc, shape_index: int, on: bool) -> bool {
	if doc == nil || shape_index < 0 || shape_index >= len(doc.shapes) do return false
	shape := &doc.shapes[shape_index]
	if on {
		shape.flags |= formats.BPHYS_SHAPE_FLAG_QUERY_ONLY
	} else {
		shape.flags &= ~formats.BPHYS_SHAPE_FLAG_QUERY_ONLY
	}
	return true
}

physics_asset_doc_edit_body :: proc(
	doc: ^Physics_Asset_Doc,
	body_index: int,
	body_type: u8,
	mass, gravity_scale, linear_damping, angular_damping: f32,
) -> bool {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return false
	if body_type > formats.BPHYS_BODY_TYPE_DYNAMIC do return false
	body := &doc.bodies[body_index]
	body.body_type = body_type
	body.mass = max(mass, f32(0.01))
	body.gravity_scale = gravity_scale
	body.linear_damping = max(linear_damping, f32(0))
	body.angular_damping = max(angular_damping, f32(0))
	return true
}

physics_asset_doc_edit_shape :: proc(
	doc: ^Physics_Asset_Doc,
	shape_index: int,
	updated: formats.BPHYS_Shape,
) -> bool {
	if doc == nil || shape_index < 0 || shape_index >= len(doc.shapes) do return false
	if updated.type > formats.BPHYS_SHAPE_COMPOUND do return false
	value := updated
	old := doc.shapes[shape_index]
	if value.type == old.type && old.type == formats.BPHYS_SHAPE_CONVEX &&
	   value.point_count == 0 {
		value.point_offset = old.point_offset
		value.point_count = old.point_count
	}
	if value.type != formats.BPHYS_SHAPE_CONVEX {
		value.point_offset = 0
		value.point_count = 0
	}
	doc.shapes[shape_index] = value
	return true
}

@(private)
physics_asset_mirror_name :: proc(name: string, allocator: mem.Allocator) -> (string, bool) {
	lower := strings.to_lower(name, context.temp_allocator)
	pairs := [][2]string {
		{"_left", "_right"},
		{"_right", "_left"},
		{"_l", "_r"},
		{"_r", "_l"},
		{".l", ".r"},
		{".r", ".l"},
		{"left", "right"},
		{"right", "left"},
	}
	for pair in pairs {
		if strings.has_suffix(lower, pair[0]) {
			prefix := name[:len(name) - len(pair[0])]
			return strings.concatenate({prefix, pair[1]}, allocator), true
		}
	}
	return "", false
}

physics_asset_mirror_body :: proc(doc: ^Physics_Asset_Doc, body_index: int) -> int {
	if doc == nil || body_index < 0 || body_index >= len(doc.bodies) do return -1
	name := doc.bodies[body_index].name
	if len(name) == 0 do return -1
	mirror, ok := physics_asset_mirror_name(name, context.temp_allocator)
	if !ok do return -1
	for body, i in doc.bodies {
		if i != body_index && strings.equal_fold(body.name, mirror) do return i
	}
	return -1
}

// --- Skeleton binding ------------------------------------------------------

@(private)
physics_asset_resolve_skeleton_hash_from_path :: proc(
	skeleton_source: string,
	allocator: mem.Allocator,
) -> (hash: u64, ok: bool) {
	abs, abs_ok := physics_asset_abs_path(skeleton_source, allocator)
	if !abs_ok do return 0, false
	defer delete(abs, allocator)
	data, read_err := os.read_entire_file(abs, allocator)
	if read_err != nil do return 0, false
	defer delete(data, allocator)
	view, parsed := formats.bsk_view_parse(data, allocator)
	if !parsed do return 0, false
	defer formats.bsk_view_destroy(&view)
	return view.header.skeleton_id, view.header.skeleton_id != 0
}

physics_asset_entity_skeleton_hash :: proc(
	entity_index: u32,
	allocator: mem.Allocator,
) -> (hash: u64, ok: bool) {
	info: Core.Map_DB_Entity_Info
	if Core.engine_mapdb_get_entity(entity_index, &info).error != .None do return 0, false
	model_source := ""
	if info.has_render_model && info.model != nil && info.model_length > 0 {
		model_source = string(info.model[:info.model_length])
	} else if info.asset_source != nil && info.asset_source_length > 0 {
		model_source = string(info.asset_source[:info.asset_source_length])
	}
	if len(model_source) == 0 do return 0, false
	lower := strings.to_lower(model_source, context.temp_allocator)
	if strings.has_suffix(lower, ".bsk") {
		return physics_asset_resolve_skeleton_hash_from_path(model_source, allocator)
	}
	abs, abs_ok := physics_asset_abs_path(model_source, allocator)
	if !abs_ok do return 0, false
	data, read_err := os.read_entire_file(abs, allocator)
	delete(abs, allocator)
	if read_err != nil do return 0, false
	defer delete(data, allocator)

	if strings.has_suffix(lower, ".bmodel") {
		view, parsed := formats.bmodel_view_parse(data, allocator)
		if !parsed do return 0, false
		defer formats.bmodel_view_destroy(&view)
		skeleton_source := formats.bmodel_skeleton_source(&view, 0)
		if len(skeleton_source) == 0 do return 0, false
		return physics_asset_resolve_skeleton_hash_from_path(skeleton_source, allocator)
	}
	// `.bSKM`: fall back to the conventional skeletons/<stem>.bSK layout.
	if strings.has_suffix(lower, ".bskm") {
		stem := filepath.stem(model_source)
		candidate := strings.concatenate({"skeletons/", stem, ".bSK"}, context.temp_allocator)
		return physics_asset_resolve_skeleton_hash_from_path(candidate, allocator)
	}
	return 0, false
}

physics_asset_doc_assign_to_entity :: proc(
	doc: ^Physics_Asset_Doc,
	entity_index: u32,
	asset_source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || doc.skeleton_hash == 0 do return false
	entity_hash, ok := physics_asset_entity_skeleton_hash(entity_index, allocator)
	if !ok || entity_hash != doc.skeleton_hash do return false
	return physics_authoring_assign_physics_asset(entity_index, asset_source, doc.skeleton_hash)
}

physics_asset_doc_unassign_entity :: proc(entity_index: u32) -> bool {
	return physics_authoring_assign_physics_asset(entity_index, "", 0, "Unassign physics asset")
}

// --- Test simulation -------------------------------------------------------

physics_asset_test_stop :: proc() {
	if EXT.asset_rig != Core.PHYSICS_RIG_HANDLE_INVALID {
		_ = Core.engine_physics_rig_destroy(EXT.asset_rig)
		EXT.asset_rig = Core.PHYSICS_RIG_HANDLE_INVALID
	}
	if EXT.asset_test_active {
		Core.engine_physics_world_clear()
		_ = Core.engine_physics_world_reset()
	}
	EXT.asset_test_active = false
	EXT.asset_test_paused = false
	EXT.preview_accum = 0
}

physics_asset_test_start :: proc(
	doc: ^Physics_Asset_Doc,
	asset_source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(asset_source) == 0 do return false
	physics_asset_ragdoll_stop()
	physics_asset_test_stop()
	physics_vehicle_test_stop()
	physics_flight_test_stop()
	if EXT.preview_active do physics_editor_preview_exit()
	abs, abs_ok := physics_asset_abs_path(asset_source, allocator)
	if !abs_ok do return false
	defer delete(abs, allocator)
	desc := physics_editor_preview_desc()
	if Core.engine_physics_world_reset(&desc).error != .None do return false
	rig, res := Core.engine_physics_rig_create(
		abs, {0, 1.5, 0},
		quaternion(w = 1, x = 0, y = 0, z = 0), doc.skeleton_hash,
	)
	if res.error != .None || rig == Core.PHYSICS_RIG_HANDLE_INVALID {
		_ = Core.engine_physics_world_reset()
		return false
	}
	EXT.asset_rig = rig
	EXT.asset_test_active = true
	EXT.asset_test_paused = false
	EXT.preview_accum = 0
	return true
}

// --- Ragdoll / physical animation preview -----------------------------------

physics_asset_ragdoll_refresh_info :: proc() -> bool {
	if EXT.asset_ragdoll_handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID do return false
	info: Core.Physics_Ragdoll_Info
	if !Core.engine_physics_ragdoll_info(EXT.asset_ragdoll_handle, &info) do return false
	EXT.asset_ragdoll_info = info
	return true
}

physics_asset_ragdoll_stop :: proc() {
	if EXT.asset_ragdoll_handle != Core.PHYSICS_RAGDOLL_HANDLE_INVALID {
		_ = Core.engine_physics_ragdoll_destroy(EXT.asset_ragdoll_handle)
		EXT.asset_ragdoll_handle = Core.PHYSICS_RAGDOLL_HANDLE_INVALID
	}
	if EXT.asset_ragdoll_active {
		Core.engine_physics_world_clear()
		_ = Core.engine_physics_world_reset()
	}
	EXT.asset_ragdoll_active = false
	EXT.asset_ragdoll_paused = false
	EXT.asset_ragdoll_info = {}
	EXT.asset_ragdoll_last_bone = -1
	EXT.preview_accum = 0
}

physics_asset_ragdoll_set_mode :: proc(mode: Core.Physics_Ragdoll_Mode) {
	EXT.asset_ragdoll_mode = mode
}

physics_asset_ragdoll_set_blend :: proc(blend: f32) -> bool {
	EXT.asset_ragdoll_blend = clamp(blend, f32(0), f32(1))
	if EXT.asset_ragdoll_handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID do return false
	res := Core.engine_physics_ragdoll_set_blend(EXT.asset_ragdoll_handle, EXT.asset_ragdoll_blend)
	if res.error != .None do return false
	_ = physics_asset_ragdoll_refresh_info()
	return true
}

physics_asset_ragdoll_start :: proc(
	doc: ^Physics_Asset_Doc,
	asset_source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(asset_source) == 0 do return false
	physics_asset_ragdoll_stop()
	physics_asset_test_stop()
	physics_vehicle_test_stop()
	physics_flight_test_stop()
	if EXT.preview_active do physics_editor_preview_exit()
	abs, abs_ok := physics_asset_abs_path(asset_source, allocator)
	if !abs_ok do return false
	defer delete(abs, allocator)
	desc := physics_editor_preview_desc()
	if Core.engine_physics_world_reset(&desc).error != .None do return false
	rd := Core.Physics_Ragdoll_Desc {
		asset_source  = abs,
		skeleton_hash = doc.skeleton_hash,
		position      = {0, 1.5, 0},
		rotation      = quaternion(w = 1, x = 0, y = 0, z = 0),
		mode          = EXT.asset_ragdoll_mode,
		blend         = EXT.asset_ragdoll_blend,
		strength      = EXT.asset_ragdoll_strength,
		damping       = EXT.asset_ragdoll_damping,
		kinematic     = EXT.asset_ragdoll_kinematic,
		allow_sleep   = true,
	}
	handle: Core.Physics_Ragdoll_Handle
	res: Core.Physics_Service_Result
	if EXT.asset_ragdoll_mode == .Physical_Animation {
		handle, res = Core.engine_physics_physical_animation_create(&rd)
	} else {
		handle, res = Core.engine_physics_ragdoll_create(&rd)
	}
	if res.error != .None || handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID {
		_ = Core.engine_physics_world_reset()
		return false
	}
	EXT.asset_ragdoll_handle = handle
	EXT.asset_ragdoll_active = true
	EXT.asset_ragdoll_paused = false
	EXT.asset_ragdoll_last_bone = -1
	EXT.preview_accum = 0
	_ = physics_asset_ragdoll_refresh_info()
	return true
}

physics_asset_ragdoll_get_up :: proc(duration: f32 = 0.4) -> bool {
	if EXT.asset_ragdoll_handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID do return false
	res := Core.engine_physics_ragdoll_get_up(EXT.asset_ragdoll_handle, duration)
	if res.error != .None do return false
	_ = physics_asset_ragdoll_refresh_info()
	return true
}

physics_asset_ragdoll_sample_clip :: proc(clip_source: string, time: f32) -> bool {
	if EXT.asset_ragdoll_handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID do return false
	if len(clip_source) == 0 do return false
	res := Core.engine_physics_ragdoll_sample_clip(EXT.asset_ragdoll_handle, clip_source, time)
	if res.error != .None do return false
	_ = physics_asset_ragdoll_refresh_info()
	return true
}

physics_asset_ragdoll_hit_test :: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	out_bone: ^i32 = nil,
	out_hit: ^Core.Physics_Ray_Hit = nil,
) -> bool {
	if EXT.asset_ragdoll_handle == Core.PHYSICS_RAGDOLL_HANDLE_INVALID do return false
	bone: i32 = -1
	hit: Core.Physics_Ray_Hit
	ok := Core.engine_physics_ragdoll_hit(EXT.asset_ragdoll_handle, origin, translation, &bone, &hit)
	if ok {
		EXT.asset_ragdoll_last_bone = bone
		_ = physics_asset_ragdoll_refresh_info()
	}
	if out_bone != nil do out_bone^ = bone
	if out_hit != nil do out_hit^ = hit
	return ok
}
