// Preview world lifecycle for the Physics tool. The editor runs no .Game
// systems, so this extension owns the module's single world while previewing:
// enter/reset calls world_reset and rebuilds bodies from the MapDB document,
// stepping advances one fixed tick at a time, and exit clears the world.
package BF_Editor_Physics

import "base:runtime"
import "core:mem"

import Core "../../Core"
import mth "../../Core/BF_Math"

@(private)
physics_editor_default_filter :: proc() -> Core.Physics_Collision_Filter {
	return Core.Physics_Collision_Filter {
		category_bits = Core.PHYSICS_DEFAULT_CATEGORY_BITS,
		mask_bits     = Core.PHYSICS_DEFAULT_MASK_BITS,
	}
}

@(private)
physics_editor_collect_entities :: proc(allocator: mem.Allocator) -> [dynamic]u32 {
	out := make([dynamic]u32, 0, 16, allocator)
	root_total := Core.engine_mapdb_roots(nil, 0)
	if root_total == 0 do return out
	roots := make([]u32, root_total, allocator)
	defer delete(roots, allocator)
	root_n := Core.engine_mapdb_roots(raw_data(roots), u32(len(roots)))

	seen := make(map[u32]bool, int(root_total) * 2, allocator)
	defer delete(seen)
	stack := make([dynamic]u32, 0, root_total, allocator)
	defer delete(stack)
	for i in 0 ..< min(int(root_n), len(roots)) {
		e := roots[i]
		if seen[e] do continue
		seen[e] = true
		append(&stack, e)
	}
	children := make([dynamic]u32, 0, 16, allocator)
	defer delete(children)
	for len(stack) > 0 {
		entity := pop(&stack)
		append(&out, entity)
		count := Core.engine_mapdb_children(entity, nil, 0)
		if count == 0 do continue
		resize(&children, int(count))
		got := Core.engine_mapdb_children(entity, raw_data(children), u32(len(children)))
		for i in 0 ..< min(int(got), len(children)) {
			child := children[i]
			if seen[child] do continue
			seen[child] = true
			append(&stack, child)
		}
	}
	return out
}

@(private)
physics_editor_clear_preview_maps :: proc() {
	if EXT.body_map != nil do clear(&EXT.body_map)
	if EXT.entity_body != nil do clear(&EXT.entity_body)
}

physics_editor_preview_desc :: proc() -> Core.Physics_World_Desc {
	fixed := EXT.fixed_dt > 0 ? EXT.fixed_dt : 1.0 / 60.0
	gravity := EXT.gravity
	if gravity[0] == 0 && gravity[1] == 0 && gravity[2] == 0 {
		gravity = {0, -9.81, 0}
	}
	return Core.Physics_World_Desc {
		gravity           = gravity,
		fixed_dt          = fixed,
		max_substeps      = EXT.max_substeps > 0 ? EXT.max_substeps : 4,
		worker_count      = 1,
		enable_sleep      = true,
		enable_continuous = false,
	}
}

@(private)
physics_editor_preview_build_bodies :: proc() {
	allocator := physics_editor_allocator()
	physics_editor_clear_preview_maps()
	if EXT.body_map == nil do EXT.body_map = make(map[Core.Physics_Body_Handle]u32, 16, allocator)
	if EXT.entity_body == nil do EXT.entity_body = make(map[u32]Core.Physics_Body_Handle, 16, allocator)
	entities := physics_editor_collect_entities(allocator)
	defer delete(entities)

	descs: [Core.PHYSICS_MAX_SHAPES_PER_BODY]Core.Physics_Shape_Desc
	for entity in entities {
		info: Core.Map_DB_Entity_Info
		if Core.engine_mapdb_get_entity(entity, &info).error != .None do continue
		if !info.has_physics do continue
		shape_count := Core.engine_mapdb_physics_shape_descs(
			entity, &descs[0], u32(len(descs)),
		)
		if shape_count == 0 do continue

		position := mth.Vec3{0, 0, 0}
		rotation: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
		if info.has_world {
			position = info.world_position
			rotation = info.world_rotation
		} else if info.has_transform {
			position = info.transform.position
			rotation = info.transform.rotation
		}
		body_type := Core.Physics_Body_Type.Static
		if info.physics.body_type <= u8(Core.Physics_Body_Type.Dynamic) {
			body_type = Core.Physics_Body_Type(info.physics.body_type)
		}
		gravity_scale := info.physics.gravity_scale != 0 ? info.physics.gravity_scale : 1.0
		desc := Core.Physics_Body_Desc {
			entity          = Core.ENTITY_HANDLE_INVALID,
			body_type       = body_type,
			position        = position,
			rotation        = rotation,
			shapes          = &descs[0],
			shape_count     = shape_count,
			linear_damping  = info.physics.linear_damping,
			angular_damping = info.physics.angular_damping,
			gravity_scale   = gravity_scale,
			mass            = info.physics.mass,
			allow_sleep     = true,
		}
		handle := Core.engine_physics_body_create(desc)
		if handle == Core.PHYSICS_BODY_HANDLE_INVALID do continue
		EXT.body_map[handle] = entity
		EXT.entity_body[entity] = handle
	}
}

physics_editor_preview_enter :: proc() -> bool {
	physics_asset_test_stop()
	physics_asset_ragdoll_stop()
	physics_vehicle_test_stop()
	physics_flight_test_stop()
	desc := physics_editor_preview_desc()
	if Core.engine_physics_world_reset(&desc).error != .None {
		physics_editor_log("[BF_Editor_Physics] preview: physics world reset failed\n", true)
		return false
	}
	physics_editor_clear_preview_maps()
	EXT.preview_accum = 0
	EXT.preview_paused = false
	EXT.preview_active = true
	EXT.preview_tick = Core.engine_physics_world_tick()
	physics_editor_preview_build_bodies()
	return true
}

physics_editor_preview_exit :: proc() {
	if !EXT.preview_active {
		physics_editor_clear_preview_maps()
		EXT.preview_accum = 0
		EXT.preview_paused = false
		return
	}
	Core.engine_physics_world_clear()
	_ = Core.engine_physics_world_reset()
	physics_editor_clear_preview_maps()
	EXT.preview_active = false
	EXT.preview_paused = false
	EXT.preview_accum = 0
	EXT.preview_tick = 0
}

physics_editor_preview_reset :: proc() -> bool {
	if !EXT.preview_active {
		return physics_editor_preview_enter()
	}
	desc := physics_editor_preview_desc()
	if Core.engine_physics_world_reset(&desc).error != .None {
		return false
	}
	physics_editor_clear_preview_maps()
	EXT.preview_accum = 0
	EXT.preview_tick = Core.engine_physics_world_tick()
	physics_editor_preview_build_bodies()
	return true
}

// physics_editor_preview_refresh_after_edit keeps a live preview in sync with
// document mutations (adding/removing/editing colliders). It clears the world
// so no stale body handles survive and rebuilds from the new authored data.
physics_editor_preview_refresh_after_edit :: proc() {
	if !EXT.preview_active do return
	Core.engine_physics_world_clear()
	physics_editor_clear_preview_maps()
	EXT.preview_accum = 0
	physics_editor_preview_build_bodies()
}

physics_editor_preview_step_once :: proc() {
	if !EXT.preview_active do return
	fixed := EXT.fixed_dt > 0 ? EXT.fixed_dt : 1.0 / 60.0
	Core.engine_physics_world_step(fixed, 1)
	EXT.preview_tick = Core.engine_physics_world_tick()
}

physics_editor_preview_entity_for_body :: proc(
	handle: Core.Physics_Body_Handle,
) -> (entity_index: u32, found: bool) {
	if handle == Core.PHYSICS_BODY_HANDLE_INVALID do return 0, false
	entity_index, found = EXT.body_map[handle]
	return entity_index, found
}

physics_editor_preview_selected_contacts :: proc(
	out: ^[8]Core.Physics_Contact,
) -> u32 {
	if out == nil || !EXT.preview_active || !EXT.has_selected do return 0
	handle, found := EXT.entity_body[EXT.selected_entity]
	if !found do return 0
	return Core.engine_physics_body_contacts(handle, &out[0], 8)
}

@(private)
physics_editor_pick_entity :: proc "c" (
	user: rawptr,
	origin: [3]f32,
	direction: [3]f32,
	max_distance: f32,
	out_entity_index: ^u32,
) -> bool {
	context = runtime.default_context()
	_ = user
	if out_entity_index == nil || !EXT.preview_active do return false
	if mth.vec3_len(direction) <= 1e-6 do return false
	dir := mth.vec3_norm(direction)
	limit := max_distance > 0 ? max_distance : 1000.0
	translation := mth.Vec3{dir[0] * limit, dir[1] * limit, dir[2] * limit}
	hit := Core.engine_physics_raycast(
		origin, translation, physics_editor_default_filter(),
	)
	if !hit.hit || hit.body == Core.PHYSICS_BODY_HANDLE_INVALID do return false
	entity, found := physics_editor_preview_entity_for_body(hit.body)
	if !found do return false
	out_entity_index^ = entity
	return true
}
