// Physics authoring backed by the MapDB document. Every mutation captures the
// entity's physics header/shapes/points, writes the new state through the SDK
// and pushes an external undo command that re-applies either snapshot.
package BF_Editor_Physics

import "base:runtime"
import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"

Physics_Authoring_Snapshot :: struct {
	entity_index: u32,
	has_physics:  bool,
	physics:      Core.Map_DB_Physics,
	shapes:       []Core.Map_DB_Physics_Shape,
	points:       [][3]f32,
}

@(private)
Physics_Undo_Command :: struct {
	before: Physics_Authoring_Snapshot,
	after:  Physics_Authoring_Snapshot,
}

@(private)
physics_authoring_snapshot_capture :: proc(
	entity_index: u32,
	allocator: mem.Allocator,
) -> (snap: Physics_Authoring_Snapshot, ok: bool) {
	info: Core.Map_DB_Entity_Info
	if Core.engine_mapdb_get_entity(entity_index, &info).error != .None {
		return {}, false
	}
	snap.entity_index = entity_index
	snap.has_physics = info.has_physics
	if !info.has_physics do return snap, true
	snap.physics = info.physics
	snap.shapes, snap.points = Core.map_db_physics_shapes_clone(&info, allocator)
	snap.physics.shape_count = u16(len(snap.shapes))
	snap.physics.shape_offset = 0
	return snap, true
}

@(private)
physics_authoring_snapshot_clone :: proc(
	snap: ^Physics_Authoring_Snapshot,
	allocator: mem.Allocator,
) -> Physics_Authoring_Snapshot {
	out: Physics_Authoring_Snapshot
	if snap == nil do return out
	out.entity_index = snap.entity_index
	out.has_physics = snap.has_physics
	out.physics = snap.physics
	if !snap.has_physics do return out
	if len(snap.shapes) > 0 {
		out.shapes = make([]Core.Map_DB_Physics_Shape, len(snap.shapes), allocator)
		copy(out.shapes, snap.shapes)
	}
	if len(snap.points) > 0 {
		out.points = make([][3]f32, len(snap.points), allocator)
		copy(out.points, snap.points)
	}
	return out
}

@(private)
physics_authoring_snapshot_destroy :: proc(
	snap: ^Physics_Authoring_Snapshot,
	allocator: mem.Allocator,
) {
	if snap == nil do return
	Core.map_db_physics_shapes_destroy(snap.shapes, snap.points, allocator)
	snap.shapes = nil
	snap.points = nil
}

@(private)
physics_authoring_snapshot_apply :: proc(snap: ^Physics_Authoring_Snapshot) -> bool {
	if snap == nil do return false
	if !snap.has_physics {
		return Core.engine_mapdb_remove_entity_physics(snap.entity_index).error == .None
	}
	header := snap.physics
	header.shape_count = u16(len(snap.shapes))
	header.shape_offset = 0
	return Core.engine_mapdb_set_entity_physics(
		snap.entity_index, header, snap.shapes, snap.points,
	).error == .None
}

@(private)
physics_authoring_command_free :: proc(cmd: ^Physics_Undo_Command) {
	if cmd == nil do return
	allocator := physics_editor_allocator()
	physics_authoring_snapshot_destroy(&cmd.before, allocator)
	physics_authoring_snapshot_destroy(&cmd.after, allocator)
	free(cmd, allocator)
}

@(private)
physics_undo_apply :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Physics_Undo_Command)user
	if cmd == nil do return false
	return physics_authoring_snapshot_apply(&cmd.after)
}

@(private)
physics_undo_revert :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Physics_Undo_Command)user
	if cmd == nil do return false
	return physics_authoring_snapshot_apply(&cmd.before)
}

@(private)
physics_undo_drop :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	physics_authoring_command_free(cast(^Physics_Undo_Command)user)
}

// physics_authoring_commit applies `after`, then transfers both snapshots to
// the editor undo stack. On apply failure both snapshots are released.
@(private)
physics_authoring_commit :: proc(
	before, after: Physics_Authoring_Snapshot,
	label: string,
) -> bool {
	allocator := physics_editor_allocator()
	after_local := after
	if !physics_authoring_snapshot_apply(&after_local) {
		before_local := before
		physics_authoring_snapshot_destroy(&before_local, allocator)
		physics_authoring_snapshot_destroy(&after_local, allocator)
		return false
	}
	ep := EXT.ep
	if ep == nil || ep.push_external_command == nil {
		before_local := before
		after_local2 := after
		physics_authoring_snapshot_destroy(&before_local, allocator)
		physics_authoring_snapshot_destroy(&after_local2, allocator)
		return true
	}
	cmd := new(Physics_Undo_Command, allocator)
	if cmd == nil {
		before_local := before
		after_local2 := after
		physics_authoring_snapshot_destroy(&before_local, allocator)
		physics_authoring_snapshot_destroy(&after_local2, allocator)
		return true
	}
	cmd.before = before
	cmd.after = after
	desc := CoreEditor.Editor_External_Command {
		owner  = rawptr(&EXT),
		user   = rawptr(cmd),
		label  = editor_string(label),
		apply  = physics_undo_apply,
		revert = physics_undo_revert,
		drop   = physics_undo_drop,
	}
	if !ep.push_external_command(ep.instance, &desc) {
		physics_authoring_command_free(cmd)
	}
	return true
}

@(private)
physics_authoring_begin_change :: proc(
	entity_index: u32,
	allocator: mem.Allocator,
) -> (before, working: Physics_Authoring_Snapshot, ok: bool) {
	before, ok = physics_authoring_snapshot_capture(entity_index, allocator)
	if !ok do return {}, {}, false
	working = physics_authoring_snapshot_clone(&before, allocator)
	return before, working, true
}

@(private)
physics_authoring_abort :: proc(before, working: ^Physics_Authoring_Snapshot) {
	allocator := physics_editor_allocator()
	physics_authoring_snapshot_destroy(before, allocator)
	physics_authoring_snapshot_destroy(working, allocator)
}

physics_authoring_default_body :: proc(
	body_type := Core.Physics_Body_Type.Dynamic,
) -> Core.Map_DB_Physics {
	return Core.Map_DB_Physics {
		body_type     = u8(body_type),
		gravity_scale = 1.0,
		mass          = 1.0,
	}
}

physics_authoring_default_shape :: proc(
	type: Core.Physics_Shape_Type,
) -> Core.Map_DB_Physics_Shape {
	shape := Core.Map_DB_Physics_Shape {
		type           = u8(type),
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		surface        = {0.6, 0.1, 0.0, 1.0},
		filter         = {Core.PHYSICS_DEFAULT_CATEGORY_BITS, Core.PHYSICS_DEFAULT_MASK_BITS, 0},
		flags          = 0,
	}
	switch type {
	case .Sphere:
		shape.params[0] = 0.5
	case .Capsule:
		shape.params[0] = 0.3
		shape.params[1] = 1.0
	case .Box:
		shape.params[0] = 0.5
		shape.params[1] = 0.5
		shape.params[2] = 0.5
	case .Convex, .Mesh, .Heightfield, .Compound:
	}
	return shape
}

physics_authoring_default_convex_points :: proc() -> [4][3]f32 {
	return {
		{0.5, 0.5, 0.5},
		{-0.5, -0.5, 0.5},
		{-0.5, 0.5, -0.5},
		{0.5, -0.5, -0.5},
	}
}

@(private)
physics_authoring_append_shape :: proc(
	working: ^Physics_Authoring_Snapshot,
	shape: Core.Map_DB_Physics_Shape,
	points: [][3]f32,
	allocator: mem.Allocator,
) -> bool {
	if working == nil do return false
	if len(working.shapes) >= Core.PHYSICS_MAX_SHAPES_PER_BODY do return false
	new_shape := shape
	if len(points) > 0 {
		start := len(working.points)
		combined := make([][3]f32, start + len(points), allocator)
		if start > 0 do copy(combined, working.points)
		copy(combined[start:], points)
		if working.points != nil do delete(working.points, allocator)
		working.points = combined
		new_shape.point_offset = u32(start)
		new_shape.point_count = u32(len(points))
	}
	new_shapes := make([]Core.Map_DB_Physics_Shape, len(working.shapes) + 1, allocator)
	if len(working.shapes) > 0 do copy(new_shapes, working.shapes)
	new_shapes[len(working.shapes)] = new_shape
	if working.shapes != nil do delete(working.shapes, allocator)
	working.shapes = new_shapes
	working.physics.shape_count = u16(len(working.shapes))
	working.physics.shape_offset = 0
	return true
}

physics_authoring_add_shape :: proc(
	entity_index: u32,
	shape: Core.Map_DB_Physics_Shape,
	points: [][3]f32 = nil,
	label := "Add collider",
) -> bool {
	allocator := physics_editor_allocator()
	before, working, ok := physics_authoring_begin_change(entity_index, allocator)
	if !ok do return false
	if !working.has_physics {
		working.has_physics = true
		working.physics = physics_authoring_default_body()
	}
	if !physics_authoring_append_shape(&working, shape, points, allocator) {
		physics_authoring_abort(&before, &working)
		return false
	}
	return physics_authoring_commit(before, working, label)
}

physics_authoring_add_default_shape :: proc(
	entity_index: u32,
	shape_type: Core.Physics_Shape_Type,
	label := "Add collider",
) -> bool {
	shape := physics_authoring_default_shape(shape_type)
	if shape_type == .Convex {
		points := physics_authoring_default_convex_points()
		return physics_authoring_add_shape(entity_index, shape, points[:], label)
	}
	return physics_authoring_add_shape(entity_index, shape, nil, label)
}

physics_authoring_remove_shape :: proc(
	entity_index: u32,
	index: int,
	label := "Remove collider",
) -> bool {
	allocator := physics_editor_allocator()
	before, working, ok := physics_authoring_begin_change(entity_index, allocator)
	if !ok do return false
	if !working.has_physics || index < 0 || index >= len(working.shapes) {
		physics_authoring_abort(&before, &working)
		return false
	}
	new_shapes := make([]Core.Map_DB_Physics_Shape, len(working.shapes) - 1, allocator)
	if index > 0 do copy(new_shapes[:index], working.shapes[:index])
	if index + 1 < len(working.shapes) {
		copy(new_shapes[index:], working.shapes[index + 1:])
	}
	if working.shapes != nil do delete(working.shapes, allocator)
	working.shapes = new_shapes
	working.physics.shape_count = u16(len(working.shapes))
	working.physics.shape_offset = 0
	return physics_authoring_commit(before, working, label)
}

physics_authoring_edit_shape :: proc(
	entity_index: u32,
	index: int,
	updated: Core.Map_DB_Physics_Shape,
	label := "Edit collider",
) -> bool {
	allocator := physics_editor_allocator()
	before, working, ok := physics_authoring_begin_change(entity_index, allocator)
	if !ok do return false
	if !working.has_physics || index < 0 || index >= len(working.shapes) {
		physics_authoring_abort(&before, &working)
		return false
	}
	value := updated
	old := working.shapes[index]
	if value.type == old.type && old.type == u8(Core.Physics_Shape_Type.Convex) &&
	   value.point_count == 0 {
		value.point_offset = old.point_offset
		value.point_count = old.point_count
	}
	working.shapes[index] = value
	working.physics.shape_count = u16(len(working.shapes))
	working.physics.shape_offset = 0
	return physics_authoring_commit(before, working, label)
}

physics_authoring_add_body :: proc(
	entity_index: u32,
	body_type := Core.Physics_Body_Type.Dynamic,
	label := "Add physics body",
) -> bool {
	allocator := physics_editor_allocator()
	before, working, ok := physics_authoring_begin_change(entity_index, allocator)
	if !ok do return false
	if working.has_physics {
		physics_authoring_abort(&before, &working)
		return false
	}
	working.has_physics = true
	working.physics = physics_authoring_default_body(body_type)
	return physics_authoring_commit(before, working, label)
}

physics_authoring_set_body :: proc(
	entity_index: u32,
	body_type: Core.Physics_Body_Type,
	mass, gravity_scale, linear_damping, angular_damping: f32,
	label := "Edit body",
) -> bool {
	allocator := physics_editor_allocator()
	before, working, ok := physics_authoring_begin_change(entity_index, allocator)
	if !ok do return false
	if !working.has_physics {
		working.has_physics = true
		working.physics = physics_authoring_default_body(body_type)
	}
	working.physics.body_type = u8(body_type)
	working.physics.mass = mass
	working.physics.gravity_scale = gravity_scale
	working.physics.linear_damping = linear_damping
	working.physics.angular_damping = angular_damping
	working.physics.shape_count = u16(len(working.shapes))
	working.physics.shape_offset = 0
	return physics_authoring_commit(before, working, label)
}

physics_authoring_remove_physics :: proc(
	entity_index: u32,
	label := "Remove physics",
) -> bool {
	allocator := physics_editor_allocator()
	before, working, ok := physics_authoring_begin_change(entity_index, allocator)
	if !ok do return false
	if !working.has_physics {
		physics_authoring_abort(&before, &working)
		return false
	}
	if working.shapes != nil do delete(working.shapes, allocator)
	if working.points != nil do delete(working.points, allocator)
	working.shapes = nil
	working.points = nil
	working.has_physics = false
	working.physics = {}
	return physics_authoring_commit(before, working, label)
}

// --- Bake from cooked mesh collision ---------------------------------------

@(private)
physics_bake_quat_normalize :: proc(q: quaternion128) -> quaternion128 {
	length_sq := q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z
	if !(length_sq > 1e-12) do return quaternion(w = 1, x = 0, y = 0, z = 0)
	inv := 1.0 / math.sqrt(length_sq)
	return quaternion(w = q.w * inv, x = q.x * inv, y = q.y * inv, z = q.z * inv)
}

@(private)
physics_bake_quat_from_y_to :: proc(axis: [3]f32) -> quaternion128 {
	dot := clamp(axis[1], -1.0, 1.0)
	if dot > 0.9999 do return quaternion(w = 1, x = 0, y = 0, z = 0)
	if dot < -0.9999 do return quaternion(w = 0, x = 1, y = 0, z = 0)
	cx := axis[2]
	cz := -axis[0]
	return physics_bake_quat_normalize(quaternion(w = 1.0 + dot, x = cx, y = 0, z = cz))
}

@(private)
physics_bake_quat_from_array :: proc(r: [4]f32) -> quaternion128 {
	return quaternion(w = r[3], x = r[0], y = r[1], z = r[2])
}

@(private)
physics_bake_quat_to_array :: proc(q: quaternion128) -> [4]f32 {
	return {q.x, q.y, q.z, q.w}
}

// physics_bake_append_bmesh_collision converts a bmesh's SIMPLE_COLLISION
// shapes into MapDB collider records and point storage. Returns how many shapes
// were appended.
physics_bake_append_bmesh_collision :: proc(
	view: ^formats.Bmesh_View,
	shapes: ^[dynamic]Core.Map_DB_Physics_Shape,
	points: ^[dynamic][3]f32,
	allocator: mem.Allocator,
) -> int {
	if view == nil || !view.has_collision || len(view.collision_shapes) == 0 {
		return 0
	}
	appended := 0
	for bshape in view.collision_shapes {
		switch bshape.type {
		case formats.COLLISION_SHAPE_SPHERE:
			shape := physics_authoring_default_shape(.Sphere)
			physics_bake_fill_trs(&shape, bshape)
			shape.params[0] = bshape.params[0]
			append(shapes, shape)
			appended += 1
		case formats.COLLISION_SHAPE_BOX:
			shape := physics_authoring_default_shape(.Box)
			physics_bake_fill_trs(&shape, bshape)
			shape.params[0] = bshape.params[0]
			shape.params[1] = bshape.params[1]
			shape.params[2] = bshape.params[2]
			append(shapes, shape)
			appended += 1
		case formats.COLLISION_SHAPE_CAPSULE:
			radius := max(bshape.params[0], f32(0.001))
			offset := [3]f32{bshape.params[1], bshape.params[2], bshape.params[3]}
			length := mth.vec3_len(offset)
			shape := physics_authoring_default_shape(.Capsule)
			physics_bake_fill_trs(&shape, bshape)
			shape.params[0] = radius
			shape.params[1] = length > 1e-4 ? length + radius : radius
			if length > 1e-4 {
				axis := mth.vec3_norm(offset)
				align := physics_bake_quat_from_y_to(axis)
				base := physics_bake_quat_from_array(bshape.local_rotation)
				shape.local_rotation = physics_bake_quat_to_array(
					physics_bake_quat_normalize(mth.quat_mul(base, align)),
				)
			}
			append(shapes, shape)
			appended += 1
		case formats.COLLISION_SHAPE_CONVEX:
			count := int(bshape.point_count)
			if count < 4 do continue
			shape := physics_authoring_default_shape(.Convex)
			physics_bake_fill_trs(&shape, bshape)
			start := len(points^)
			for i in 0 ..< count {
				append(points, formats.bmesh_collision_shape_point(view, bshape, i))
			}
			shape.point_offset = u32(start)
			shape.point_count = u32(count)
			append(shapes, shape)
			appended += 1
		case formats.COLLISION_SHAPE_MESH:
			// Complex mesh collision is static-only in Box3D and has no runtime
			// primitive shape here; skip it rather than synthesizing a bad hull.
		}
	}
	return appended
}

@(private)
physics_bake_fill_trs :: proc(
	shape: ^Core.Map_DB_Physics_Shape,
	bshape: formats.BMESH_Collision_Shape,
) {
	shape.local_position = bshape.local_position
	shape.local_rotation = bshape.local_rotation
	if bshape.local_scale[0] != 0 || bshape.local_scale[1] != 0 || bshape.local_scale[2] != 0 {
		shape.local_scale = bshape.local_scale
	}
}

@(private)
physics_bake_resolve_path :: proc(
	root, source: string,
	allocator: mem.Allocator,
) -> (path: string, ok: bool) {
	if len(source) == 0 do return "", false
	if filepath.is_abs(source) do return strings.clone(source, allocator), true
	if len(root) == 0 do return strings.clone(source, allocator), true
	joined, err := filepath.join({root, source}, allocator)
	if err != nil do return "", false
	return joined, true
}

@(private)
physics_bake_flatten_dynamic :: proc(
	shapes: ^[dynamic]Core.Map_DB_Physics_Shape,
	points: ^[dynamic][3]f32,
	allocator: mem.Allocator,
) -> (out_shapes: []Core.Map_DB_Physics_Shape, out_points: [][3]f32) {
	if len(shapes^) > 0 {
		out_shapes = make([]Core.Map_DB_Physics_Shape, len(shapes^), allocator)
		copy(out_shapes, shapes^[:])
	}
	if len(points^) > 0 {
		out_points = make([][3]f32, len(points^), allocator)
		copy(out_points, points^[:])
	}
	return out_shapes, out_points
}

// physics_bake_shapes_from_model loads a cooked .bmodel (or legacy .bmesh),
// converts its collision payloads into MapDB shapes, and falls back to the
// model bounds box when the file has no converted collision shapes.
physics_bake_shapes_from_model :: proc(
	model_source, root: string,
	allocator: mem.Allocator,
) -> (out_shapes: []Core.Map_DB_Physics_Shape, out_points: [][3]f32, ok: bool) {
	resolved, path_ok := physics_bake_resolve_path(root, model_source, allocator)
	if !path_ok do return nil, nil, false
	defer delete(resolved, allocator)

	data, read_err := os.read_entire_file(resolved, allocator)
	if read_err != nil || len(data) == 0 {
		if data != nil do delete(data, allocator)
		return nil, nil, false
	}
	defer delete(data, allocator)

	shapes := make([dynamic]Core.Map_DB_Physics_Shape, 0, 4, allocator)
	points := make([dynamic][3]f32, 0, 16, allocator)
	defer {
		delete(shapes)
		delete(points)
	}

	if model_view, parsed := formats.bmodel_view_parse(data, allocator); parsed {
		defer formats.bmodel_view_destroy(&model_view)
		for model in model_view.models {
			mesh_start := int(model.mesh_offset)
			mesh_count := int(model.mesh_count)
			if mesh_start < 0 || mesh_count <= 0 ||
			   mesh_start + mesh_count > len(model_view.meshes) {
				continue
			}
			for mesh in model_view.meshes[mesh_start:][:mesh_count] {
				mesh_source := formats.bmodel_mesh_source(&model_view, mesh)
				mesh_path, mesh_path_ok := physics_bake_resolve_path(root, mesh_source, allocator)
				if !mesh_path_ok do continue
				mesh_data, mesh_err := os.read_entire_file(mesh_path, allocator)
				delete(mesh_path, allocator)
				if mesh_err != nil || len(mesh_data) == 0 {
					if mesh_data != nil do delete(mesh_data, allocator)
					continue
				}
				mesh_view, mesh_ok := formats.bmesh_view_parse(mesh_data, allocator)
				delete(mesh_data, allocator)
				if !mesh_ok do continue
				_ = physics_bake_append_bmesh_collision(&mesh_view, &shapes, &points, allocator)
				formats.bmesh_view_destroy(&mesh_view)
			}
		}
		if len(shapes) == 0 {
			// Fallback: use the cooked model bounds as one box collider.
			have_bounds := false
			lo, hi: [3]f32
			for model in model_view.models {
				for axis in 0 ..< 3 {
					if model.bounds_max[axis] <= model.bounds_min[axis] do continue
					if !have_bounds {
						lo[axis] = model.bounds_min[axis]
						hi[axis] = model.bounds_max[axis]
					} else {
						lo[axis] = min(lo[axis], model.bounds_min[axis])
						hi[axis] = max(hi[axis], model.bounds_max[axis])
					}
				}
				have_bounds = true
			}
			box := physics_authoring_default_shape(.Box)
			if have_bounds {
				for axis in 0 ..< 3 {
					box.local_position[axis] = (lo[axis] + hi[axis]) * 0.5
					box.params[axis] = max((hi[axis] - lo[axis]) * 0.5, f32(0.01))
				}
			}
			append(&shapes, box)
		}
		flat_shapes, flat_points := physics_bake_flatten_dynamic(&shapes, &points, allocator)
		return flat_shapes, flat_points, true
	}

	if mesh_view, mesh_ok := formats.bmesh_view_parse(data, allocator); mesh_ok {
		defer formats.bmesh_view_destroy(&mesh_view)
		_ = physics_bake_append_bmesh_collision(&mesh_view, &shapes, &points, allocator)
		if len(shapes) == 0 do return nil, nil, false
		flat_shapes, flat_points := physics_bake_flatten_dynamic(&shapes, &points, allocator)
		return flat_shapes, flat_points, true
	}
	return nil, nil, false
}

physics_editor_authoring_bake_from_model :: proc(
	entity_index: u32,
	model_source, root: string,
	label := "Bake colliders from mesh",
) -> bool {
	if len(model_source) == 0 do return false
	allocator := physics_editor_allocator()
	shapes, points, ok := physics_bake_shapes_from_model(model_source, root, allocator)
	if !ok do return false

	before, working, begin_ok := physics_authoring_begin_change(entity_index, allocator)
	if !begin_ok {
		if shapes != nil do delete(shapes, allocator)
		if points != nil do delete(points, allocator)
		return false
	}
	if working.shapes != nil do delete(working.shapes, allocator)
	if working.points != nil do delete(working.points, allocator)
	working.shapes = shapes
	working.points = points
	if !working.has_physics {
		working.has_physics = true
		working.physics = physics_authoring_default_body()
	}
	working.physics.shape_count = u16(len(working.shapes))
	working.physics.shape_offset = 0
	return physics_authoring_commit(before, working, label)
}

// --- Stage 5 constraint authoring ------------------------------------------

Physics_Constraint_Snapshot :: struct {
	items: [dynamic]Core.Map_DB_Physics_Constraint,
}

@(private)
Physics_Constraint_Undo_Command :: struct {
	before: Physics_Constraint_Snapshot,
	after:  Physics_Constraint_Snapshot,
}

@(private)
physics_constraint_snapshot_clone :: proc(
	snap: ^Physics_Constraint_Snapshot,
	allocator: mem.Allocator,
) -> Physics_Constraint_Snapshot {
	out: Physics_Constraint_Snapshot
	if snap == nil do return out
	out.items = make([dynamic]Core.Map_DB_Physics_Constraint, 0, len(snap.items), allocator)
	for item in snap.items do append(&out.items, item)
	return out
}

@(private)
physics_constraint_snapshot_capture :: proc(
	allocator: mem.Allocator,
) -> Physics_Constraint_Snapshot {
	count := Core.engine_mapdb_physics_constraint_count()
	out := Physics_Constraint_Snapshot {
		items = make([dynamic]Core.Map_DB_Physics_Constraint, 0, int(count), allocator),
	}
	for i in 0 ..< count {
		item: Core.Map_DB_Physics_Constraint
		if Core.engine_mapdb_physics_constraint_at(i, &item).error == .None {
			append(&out.items, item)
		}
	}
	return out
}

@(private)
physics_constraint_snapshot_apply :: proc(snap: ^Physics_Constraint_Snapshot) -> bool {
	if snap == nil do return false
	// Replace the whole flat constraint array so undo/redo restores indexes.
	for count := Core.engine_mapdb_physics_constraint_count(); count > 0; count -= 1 {
		if Core.engine_mapdb_physics_constraint_remove(0).error != .None do return false
	}
	for item in snap.items {
		res, _ := Core.engine_mapdb_physics_constraint_add(item)
		if res.error != .None do return false
	}
	return true
}

@(private)
physics_constraint_command_free :: proc(cmd: ^Physics_Constraint_Undo_Command) {
	if cmd == nil do return
	allocator := physics_editor_allocator()
	if cmd.before.items != nil do delete(cmd.before.items)
	if cmd.after.items != nil do delete(cmd.after.items)
	free(cmd, allocator)
}

@(private)
physics_constraint_undo_apply :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Physics_Constraint_Undo_Command)user
	if cmd == nil do return false
	return physics_constraint_snapshot_apply(&cmd.after)
}

@(private)
physics_constraint_undo_revert :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Physics_Constraint_Undo_Command)user
	if cmd == nil do return false
	return physics_constraint_snapshot_apply(&cmd.before)
}

@(private)
physics_constraint_undo_drop :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	physics_constraint_command_free(cast(^Physics_Constraint_Undo_Command)user)
}

@(private)
physics_constraint_commit :: proc(
	before, after: Physics_Constraint_Snapshot,
	label: string,
) -> bool {
	allocator := physics_editor_allocator()
	after_local := after
	if !physics_constraint_snapshot_apply(&after_local) {
		before_local := before
		if before_local.items != nil do delete(before_local.items)
		if after_local.items != nil do delete(after_local.items)
		return false
	}
	ep := EXT.ep
	if ep == nil || ep.push_external_command == nil {
		if before.items != nil do delete(before.items)
		if after.items != nil do delete(after.items)
		return true
	}
	cmd := new(Physics_Constraint_Undo_Command, allocator)
	if cmd == nil {
		if before.items != nil do delete(before.items)
		if after.items != nil do delete(after.items)
		return true
	}
	cmd.before = before
	cmd.after = after
	desc := CoreEditor.Editor_External_Command {
		owner  = rawptr(&EXT),
		user   = rawptr(cmd),
		label  = editor_string(label),
		apply  = physics_constraint_undo_apply,
		revert = physics_constraint_undo_revert,
		drop   = physics_constraint_undo_drop,
	}
	if !ep.push_external_command(ep.instance, &desc) {
		physics_constraint_command_free(cmd)
	}
	return true
}

physics_authoring_default_constraint :: proc(
	entity_a, entity_b: u32,
) -> Core.Map_DB_Physics_Constraint {
	return Core.Map_DB_Physics_Constraint {
		type                = .Hinge,
		body_a_entity_index = entity_a,
		body_b_entity_index = entity_b,
		local_frame_a       = Core.Physics_Transform{rotation = quaternion(w = 1, x = 0, y = 0, z = 0)},
		local_frame_b       = Core.Physics_Transform{rotation = quaternion(w = 1, x = 0, y = 0, z = 0)},
		enable_limit        = true,
		lower_limit         = -0.5,
		upper_limit         = 0.5,
	}
}

physics_authoring_add_constraint :: proc(
	constraint: Core.Map_DB_Physics_Constraint,
	label := "Add constraint",
) -> bool {
	allocator := physics_editor_allocator()
	before := physics_constraint_snapshot_capture(allocator)
	after := physics_constraint_snapshot_clone(&before, allocator)
	append(&after.items, constraint)
	return physics_constraint_commit(before, after, label)
}

physics_authoring_edit_constraint :: proc(
	index: u32,
	constraint: Core.Map_DB_Physics_Constraint,
	label := "Edit constraint",
) -> bool {
	allocator := physics_editor_allocator()
	before := physics_constraint_snapshot_capture(allocator)
	if int(index) >= len(before.items) {
		if before.items != nil do delete(before.items)
		return false
	}
	after := physics_constraint_snapshot_clone(&before, allocator)
	after.items[index] = constraint
	return physics_constraint_commit(before, after, label)
}

physics_authoring_remove_constraint :: proc(
	index: u32,
	label := "Remove constraint",
) -> bool {
	allocator := physics_editor_allocator()
	before := physics_constraint_snapshot_capture(allocator)
	if int(index) >= len(before.items) {
		if before.items != nil do delete(before.items)
		return false
	}
	after := physics_constraint_snapshot_clone(&before, allocator)
	ordered_remove(&after.items, int(index))
	return physics_constraint_commit(before, after, label)
}

// --- Stage 5 physics asset binding undo ------------------------------------

@(private)
Physics_Asset_Binding_Undo :: struct {
	entity_index: u32,
	before_source: string,
	before_hash:   u64,
	after_source:  string,
	after_hash:    u64,
}

@(private)
physics_asset_binding_apply :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Physics_Asset_Binding_Undo)user
	if cmd == nil do return false
	return Core.engine_mapdb_set_entity_physics_asset(
		cmd.entity_index, cmd.after_source, cmd.after_hash,
	).error == .None
}

@(private)
physics_asset_binding_revert :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Physics_Asset_Binding_Undo)user
	if cmd == nil do return false
	return Core.engine_mapdb_set_entity_physics_asset(
		cmd.entity_index, cmd.before_source, cmd.before_hash,
	).error == .None
}

@(private)
physics_asset_binding_drop :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	cmd := cast(^Physics_Asset_Binding_Undo)user
	if cmd == nil do return
	allocator := physics_editor_allocator()
	if len(cmd.before_source) > 0 do delete(cmd.before_source, allocator)
	if len(cmd.after_source) > 0 do delete(cmd.after_source, allocator)
	free(cmd, allocator)
}

physics_authoring_assign_physics_asset :: proc(
	entity_index: u32,
	source: string,
	skeleton_hash: u64,
	label := "Assign physics asset",
) -> bool {
	allocator := physics_editor_allocator()
	info: Core.Map_DB_Entity_Info
	if Core.engine_mapdb_get_entity(entity_index, &info).error != .None do return false
	before_source := ""
	if info.has_physics_asset && info.physics_asset_source != nil && info.physics_asset_source_length > 0 {
		before_source = strings.clone(
			string(info.physics_asset_source[:info.physics_asset_source_length]), allocator,
		)
	}
	before_hash := info.has_physics_asset ? info.physics_asset_skeleton_hash : 0

	result := Core.engine_mapdb_set_entity_physics_asset(entity_index, source, skeleton_hash)
	if result.error != .None {
		if len(before_source) > 0 do delete(before_source, allocator)
		return false
	}
	ep := EXT.ep
	if ep == nil || ep.push_external_command == nil {
		if len(before_source) > 0 do delete(before_source, allocator)
		return true
	}
	cmd := new(Physics_Asset_Binding_Undo, allocator)
	if cmd == nil {
		if len(before_source) > 0 do delete(before_source, allocator)
		return true
	}
	cmd.entity_index = entity_index
	cmd.before_source = before_source
	cmd.before_hash = before_hash
	if len(source) > 0 do cmd.after_source = strings.clone(source, allocator)
	cmd.after_hash = skeleton_hash
	desc := CoreEditor.Editor_External_Command {
		owner  = rawptr(&EXT),
		user   = rawptr(cmd),
		label  = editor_string(label),
		apply  = physics_asset_binding_apply,
		revert = physics_asset_binding_revert,
		drop   = physics_asset_binding_drop,
	}
	if !ep.push_external_command(ep.instance, &desc) {
		physics_asset_binding_drop(cmd)
	}
	return true
}
