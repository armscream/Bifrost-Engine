#+test
// Project/tests_ai_wander.odin
//
// Project-side AI_Wander integration with ECS Character_Movement and physics,
// using a stub nav service so the project owns and tests its wander policy.
package demo

import "core:math"
import "core:testing"
import Core "../../Engine/src/Core"
import CoreSchema "../../Engine/src/Core/Schema"
import mth "../../Engine/src/Core/BF_Math"
import ECS "../../Engine/src/Modules/BF_ECS"
import Physics "../../Engine/src/Modules/BF_Box3D_Physics"

@(private)
project_test_active_map_name :: proc() -> string {
	return "CCdemo"
}

@(private)
project_test_nav_world :: proc() -> Core.Nav_World_Handle {
	return Core.Nav_World_Handle(1)
}

@(private)
project_test_nav_create :: proc(desc: ^Core.Nav_Build_Desc) -> Core.Nav_World_Handle {
	return Core.Nav_World_Handle(1)
}

@(private)
project_test_nav_destroy :: proc(handle: Core.Nav_World_Handle) {}

@(private)
project_test_nav_rebuild :: proc(handle: Core.Nav_World_Handle, desc: ^Core.Nav_Build_Desc) -> bool {
	return true
}

@(private)
project_test_nav_status :: proc(handle: Core.Nav_World_Handle, out: ^Core.Nav_Status_Info) -> bool {
	if out == nil || handle == Core.NAV_WORLD_HANDLE_INVALID do return false
	out^ = Core.Nav_Status_Info{status = .Ready, progress = 1, revision = 1}
	return true
}

@(private)
project_test_nav_pump :: proc(handle: Core.Nav_World_Handle, budget_cells: u32) -> bool {
	return true
}

@(private)
project_test_nav_find_path :: proc(
	handle: Core.Nav_World_Handle,
	start, goal: mth.Vec3,
	filter: Core.Nav_Query_Filter,
	out: [^]mth.Vec3,
	capacity: u32,
	out_count: ^u32,
) -> bool {
	if out != nil && capacity >= 1 do out[0] = start
	if out != nil && capacity >= 2 do out[1] = goal
	if out_count != nil do out_count^ = 2
	return true
}

@(private)
project_test_nav_random_point :: proc(
	handle: Core.Nav_World_Handle,
	origin: mth.Vec3,
	radius: f32,
	seed: u64,
	filter: Core.Nav_Query_Filter,
	out: ^mth.Vec3,
) -> bool {
	if out == nil do return false
	h := seed
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	r_t := f32(h & 0xFFFF) / f32(0xFFFF)
	a_t := f32((h >> 16) & 0xFFFF) / f32(0xFFFF)
	r := max(radius * (0.25 + 0.75 * r_t), f32(1.0))
	angle := a_t * 2.0 * math.PI
	out^ = {origin[0] + f32(math.cos(f64(angle))) * r, origin[1], origin[2] + f32(math.sin(f64(angle))) * r}
	return true
}

@(private)
project_test_nav_nearest :: proc(
	handle: Core.Nav_World_Handle,
	point: mth.Vec3,
	max_distance: f32,
	filter: Core.Nav_Query_Filter,
	out: ^mth.Vec3,
) -> bool {
	if out == nil do return false
	out^ = point
	return true
}

@(private)
project_test_nav_is_walkable :: proc(
	handle: Core.Nav_World_Handle,
	point: mth.Vec3,
	filter: Core.Nav_Query_Filter,
) -> bool {
	return true
}

@(private)
project_test_nav_line_walkable :: proc(
	handle: Core.Nav_World_Handle,
	start, goal: mth.Vec3,
	filter: Core.Nav_Query_Filter,
) -> bool {
	return true
}

@(private = "file")
ai_wander_test_step :: proc(
	world: ^ECS.World,
	schemas: ^CoreSchema.Schema_Registry,
	dt: f32,
) {
	ECS.ecs_run_entity_systems(world, schemas, .PreUpdate, dt)
	ECS.ecs_run_entity_systems(world, schemas, .Update, dt)
}

@(private)
project_test_register_ecs :: proc(
	registry: ^Core.Service_Registry,
	abi: ^Core.ECS_Service_ABI,
) -> bool {
	abi^ = Core.ECS_Service_ABI{
		spawn_empty      = ECS.ecs_service_spawn_empty,
		spawn_archetype  = ECS.ecs_service_spawn_archetype,
		destroy_entity   = ECS.ecs_service_destroy_entity,
		entity_is_alive  = ECS.ecs_service_entity_is_alive,
		get_transform    = ECS.ecs_service_get_transform,
		set_transform    = ECS.ecs_service_set_transform,
		get_archetype    = ECS.ecs_service_get_archetype,
		component_has    = ECS.ecs_service_component_has,
		component_add    = ECS.ecs_service_component_add,
		component_set    = ECS.ecs_service_component_set,
		component_get    = ECS.ecs_service_component_get,
		component_remove = ECS.ecs_service_component_remove,
		component_query  = ECS.ecs_service_component_query,
		system_attachment_has = ECS.ecs_service_system_has,
		system_attachment_add = ECS.ecs_service_system_add,
		system_attachment_set = ECS.ecs_service_system_set,
		system_attachment_get = ECS.ecs_service_system_get,
		system_attachment_set_enabled = ECS.ecs_service_system_set_enabled,
		system_attachment_remove = ECS.ecs_service_system_remove,
		system_attachment_query = ECS.ecs_service_system_query,
		archetype_query = ECS.ecs_service_archetype_query,
		set_physics_body = ECS.ecs_service_set_physics_body,
		get_physics_body = ECS.ecs_service_get_physics_body,
	}
	_, ok := Core.service_register(
		registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{name = Core.ECS_SERVICE_NAME, instance = cast(rawptr)abi},
	)
	return ok
}

@(test)
ai_wander_project_system_drives_character_and_respects_possession :: proc(t: ^testing.T) {
	registry: Core.Service_Registry
	if !Core.service_registry_init(&registry, context.allocator) {
		testing.fail(t)
		return
	}
	defer Core.service_registry_destroy(&registry)
	defer Core.engine_sdk_bind_registry(nil)
	Core.engine_sdk_bind_registry(&registry)

	nav_abi := Core.Nav_Service_ABI{
		world_create = project_test_nav_create,
		world_destroy = project_test_nav_destroy,
		world_rebuild = project_test_nav_rebuild,
		world_status = project_test_nav_status,
		world_pump = project_test_nav_pump,
		find_path = project_test_nav_find_path,
		nearest_walkable = project_test_nav_nearest,
		random_reachable_point = project_test_nav_random_point,
		is_walkable = project_test_nav_is_walkable,
		line_walkable = project_test_nav_line_walkable,
		default_world = project_test_nav_world,
	}
	if _, ok := Core.service_register(
		&registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{name = Core.NAV_SERVICE_NAME, instance = cast(rawptr)&nav_abi},
	); !ok {
		testing.fail(t)
		return
	}
	map_abi := Core.Map_DB_Service_ABI{active_map_name = project_test_active_map_name}
	if _, ok := Core.service_register(
		&registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{name = Core.MAPDB_SERVICE_NAME, instance = cast(rawptr)&map_abi},
	); !ok {
		testing.fail(t)
		return
	}

	ecs_abi: Core.ECS_Service_ABI
	if !project_test_register_ecs(&registry, &ecs_abi) {
		testing.fail(t)
		return
	}

	if !Physics.physics_world_init() {
		testing.fail(t)
		return
	}
	defer Physics.physics_world_shutdown()
	physics_svc := Physics.physics_service_build()
	if _, ok := Core.service_register(
		&registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{name = Core.PHYSICS_SERVICE_NAME, instance = cast(rawptr)&physics_svc},
	); !ok {
		testing.fail(t)
		return
	}

	cells := u32(8)
	stride := int(cells) + 1
	heights := make([]f32, stride * stride, context.allocator)
	defer delete(heights, context.allocator)
	origin := [3]f32{-16, 0, -16}
	field, field_result := Core.engine_physics_heightfield_create(
		origin, 4.0, cells, raw_data(heights),
	)
	if field_result.error != .None || field == Core.PHYSICS_HEIGHTFIELD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_physics_heightfield_destroy(field)

	schemas: CoreSchema.Schema_Registry
	if !CoreSchema.schema_registry_init(&schemas, context.allocator) {
		testing.fail(t)
		return
	}
	defer CoreSchema.schema_registry_destroy(&schemas)
	if !CoreSchema.system_schema_bind_runtime(
		&schemas.systems,
		"ai_wander",
		"Project.AIWander",
		ai_wander_execute,
	) {
		testing.fail(t)
		return
	}
	if !CoreSchema.system_schema_bind_runtime(
		&schemas.systems,
		"character_movement",
		"BF_ECS.CharacterMovement",
		ECS.ecs_character_movement_execute,
	) {
		testing.fail(t)
		return
	}

	settings := ECS.WORLD_DEFAULT_SETTINGS
	settings.entities_capacity = 64
	settings.builtin_capacity = 64
	world := ECS.world_create(settings)
	if world == nil {
		testing.fail(t)
		return
	}
	prev_world := ECS.MODULE_STATE_VALUE.world
	prev_schemas := ECS.ECS_RUNTIME.schemas
	ECS.MODULE_STATE_VALUE.world = world
	ECS.ECS_RUNTIME.schemas = &schemas
	defer {
		ECS.MODULE_STATE_VALUE.world = prev_world
		ECS.ECS_RUNTIME.schemas = prev_schemas
	}
	defer ECS.world_destroy(world)
	defer Core.controller_subsystem_destroy()

	project_ai_wander_init()
	defer project_ai_wander_destroy()

	transform := Core.Map_DB_Transform{
		position = {0, 0, 0},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
	}
	entity := Core.engine_ecs_spawn_archetype("human-character", transform, true)
	if entity == Core.ENTITY_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_ecs_destroy_entity(entity)

	dt := f32(1.0 / 60.0)
	max_range := f32(0)
	max_step_speed := f32(0)
	prev_pos := [3]f32{0, 0, 0}
	min_y := f32(1.0e9)
	max_y := f32(-1.0e9)
	for _ in 0 ..< 180 {
		ai_wander_test_step(world, &schemas, dt)
		tr: Core.Map_DB_Transform
		if Core.engine_ecs_get_transform(entity, &tr) {
			range_x := f32(math.sqrt(f64(tr.position[0] * tr.position[0] + tr.position[2] * tr.position[2])))
			if range_x > max_range do max_range = range_x
			step_x := tr.position[0] - prev_pos[0]
			step_z := tr.position[2] - prev_pos[2]
			step_speed := f32(math.sqrt(f64(step_x * step_x + step_z * step_z))) / dt
			if step_speed > max_step_speed do max_step_speed = step_speed
			prev_pos = tr.position
			if tr.position[1] < min_y do min_y = tr.position[1]
			if tr.position[1] > max_y do max_y = tr.position[1]
		}
	}
	testing.expectf(t, max_range > 1.0, "character wandered xz range=%f", max_range)
	testing.expectf(t, max_step_speed > 4.0 && max_step_speed <= 5.0 * 1.25, "AI runs at character move speed=%f", max_step_speed)
	testing.expectf(t, min_y > -0.5 && max_y < 0.8, "character stayed on terrain y=[%f,%f]", min_y, max_y)

	controller := Core.engine_controller_local()
	if !Core.engine_controller_possess(controller, entity) {
		testing.fail(t)
		return
	}
	for _ in 0 ..< 20 do ai_wander_test_step(world, &schemas, dt)
	before: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &before))
	for _ in 0 ..< 60 do ai_wander_test_step(world, &schemas, dt)
	after: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &after))
	moved_while_possessed := f32(math.sqrt(
		f64((after.position[0] - before.position[0]) * (after.position[0] - before.position[0]) +
			(after.position[2] - before.position[2]) * (after.position[2] - before.position[2])),
	))
	testing.expectf(t, moved_while_possessed < 0.05, "possessed character stopped moved=%f", moved_while_possessed)

	Core.engine_controller_release(controller)
	resume_start: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &resume_start))
	for _ in 0 ..< 120 do ai_wander_test_step(world, &schemas, dt)
	resume_end: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &resume_end))
	moved_after_release := f32(math.sqrt(
		f64((resume_end.position[0] - resume_start.position[0]) * (resume_end.position[0] - resume_start.position[0]) +
			(resume_end.position[2] - resume_start.position[2]) * (resume_end.position[2] - resume_start.position[2])),
	))
	testing.expectf(t, moved_after_release > 0.5, "wandering resumed moved=%f", moved_after_release)

	// Disabling the authored system attachment stops movement; enabling resumes.
	testing.expect(t, Core.engine_ecs_system_set_enabled(entity, "ai_wander", false))
	for _ in 0 ..< 30 do ai_wander_test_step(world, &schemas, dt)
	disabled_start: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &disabled_start))
	for _ in 0 ..< 60 do ai_wander_test_step(world, &schemas, dt)
	disabled_end: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &disabled_end))
	moved_disabled := f32(math.sqrt(
		f64((disabled_end.position[0] - disabled_start.position[0]) * (disabled_end.position[0] - disabled_start.position[0]) +
			(disabled_end.position[2] - disabled_start.position[2]) * (disabled_end.position[2] - disabled_start.position[2])),
	))
	testing.expectf(t, moved_disabled < 0.05, "disabled AI stopped moved=%f", moved_disabled)

	testing.expect(t, Core.engine_ecs_system_set_enabled(entity, "ai_wander", true))
	enabled_start: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &enabled_start))
	for _ in 0 ..< 120 do ai_wander_test_step(world, &schemas, dt)
	enabled_end: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &enabled_end))
	moved_enabled := f32(math.sqrt(
		f64((enabled_end.position[0] - enabled_start.position[0]) * (enabled_end.position[0] - enabled_start.position[0]) +
			(enabled_end.position[2] - enabled_start.position[2]) * (enabled_end.position[2] - enabled_start.position[2])),
	))
	testing.expectf(t, moved_enabled > 0.5, "enabled AI resumed moved=%f", moved_enabled)
}
