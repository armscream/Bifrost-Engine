#+test
// Engine/src/Modules/BF_Agent/tests_ai_wander.odin
//
// End-to-end AI_Wander integration with ECS Character_Movement and physics:
// unpossessed characters wander on terrain, possession pauses them and release
// resumes, and the Agent_Service_ABI radius/enable commands take effect.
package BF_Agent

import "core:math"
import "core:testing"
import Core "../../Core"
import CoreSchema "../../Core/Schema"
import ECS "../BF_ECS"
import Physics "../BF_Box3D_Physics"

@(private)
ai_test_register_ecs_service :: proc(
	registry: ^Core.Service_Registry,
	abi: ^Core.ECS_Service_ABI,
) -> bool {
	abi^ = Core.ECS_Service_ABI{
		spawn_empty     = ECS.ecs_service_spawn_empty,
		spawn_archetype = ECS.ecs_service_spawn_archetype,
		destroy_entity  = ECS.ecs_service_destroy_entity,
		entity_is_alive = ECS.ecs_service_entity_is_alive,
		get_transform   = ECS.ecs_service_get_transform,
		set_transform   = ECS.ecs_service_set_transform,
		get_archetype   = ECS.ecs_service_get_archetype,
		component_has   = ECS.ecs_service_component_has,
		component_add   = ECS.ecs_service_component_add,
		component_set   = ECS.ecs_service_component_set,
		component_get   = ECS.ecs_service_component_get,
		component_remove = ECS.ecs_service_component_remove,
		component_query = ECS.ecs_service_component_query,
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
		Core.Service_Registration{
			name     = Core.ECS_SERVICE_NAME,
			instance = cast(rawptr)abi,
		},
	)
	return ok
}

@(test)
ai_wander_executes_on_terrain_and_responds_to_possession :: proc(t: ^testing.T) {
	env: Agent_Test_Env
	if !agent_test_env_init(&env) {
		testing.fail(t)
		return
	}
	defer agent_test_env_destroy(&env)
	defer agent_test_clear_map()

	agent_test_set_flat_map(8, 4.0, {-16, 0, -16}, 0)
	if !Physics.physics_world_init() {
		testing.fail(t)
		return
	}
	defer Physics.physics_world_shutdown()
	physics_svc := Physics.physics_service_build()
	if _, ok := Core.service_register(
		&env.registry,
		Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.PHYSICS_SERVICE_NAME,
			instance = cast(rawptr)&physics_svc,
		},
	); !ok {
		testing.fail(t)
		return
	}
	field, field_result := Core.engine_physics_heightfield_create(
		AGENT_TEST_MAP.origin,
		AGENT_TEST_MAP.cell_size,
		AGENT_TEST_MAP.cells,
		raw_data(AGENT_TEST_MAP.heights),
	)
	if field_result.error != .None || field == Core.PHYSICS_HEIGHTFIELD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	defer Core.engine_physics_heightfield_destroy(field)

	ecs_abi: Core.ECS_Service_ABI
	if !ai_test_register_ecs_service(&env.registry, &ecs_abi) {
		testing.fail(t)
		return
	}

	schemas: CoreSchema.Schema_Registry
	if !CoreSchema.schema_registry_init(&schemas, context.allocator) {
		testing.fail(t)
		return
	}
	defer CoreSchema.schema_registry_destroy(&schemas)
	if !agent_bind_schema(&schemas) {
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

	nav_handle := Core.engine_nav_default_world()
	if nav_handle == Core.NAV_WORLD_HANDLE_INVALID {
		testing.fail(t)
		return
	}
	if !agent_test_pump_until_ready(nav_handle, 4096) {
		testing.fail(t)
		return
	}

	dt := f32(1.0 / 60.0)
	max_range := f32(0)
	min_y := f32(1.0e9)
	max_y := f32(-1.0e9)
	saw_wandering := false
	for _ in 0 ..< 240 {
		ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
		tr: Core.Map_DB_Transform
		if Core.engine_ecs_get_transform(entity, &tr) {
			range_x := f32(math.sqrt(f64(tr.position[0] * tr.position[0] + tr.position[2] * tr.position[2])))
			if range_x > max_range do max_range = range_x
			if tr.position[1] < min_y do min_y = tr.position[1]
			if tr.position[1] > max_y do max_y = tr.position[1]
		}
		if Core.engine_agent_is_wandering(entity) do saw_wandering = true
	}
	testing.expect(t, saw_wandering, "AI_Wander selected targets")
	testing.expectf(t, max_range > 1.0, "character wandered xz range=%f", max_range)
	testing.expectf(t, min_y > -0.5 && max_y < 0.8, "character stayed on terrain y=[%f,%f]", min_y, max_y)

	controller := Core.engine_controller_local()
	if !Core.engine_controller_possess(controller, entity) {
		testing.fail(t)
		return
	}
	for _ in 0 ..< 20 do ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
	before: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &before))
	testing.expect(t, !Core.engine_agent_is_wandering(entity))
	for _ in 0 ..< 60 do ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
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
	for _ in 0 ..< 120 do ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
	resume_end: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &resume_end))
	moved_after_release := f32(math.sqrt(
		f64((resume_end.position[0] - resume_start.position[0]) * (resume_end.position[0] - resume_start.position[0]) +
			(resume_end.position[2] - resume_start.position[2]) * (resume_end.position[2] - resume_start.position[2])),
	))
	testing.expectf(t, moved_after_release > 0.5, "wandering resumed moved=%f", moved_after_release)

	// Agent_Service_ABI radius command updates the entity's system config.
	testing.expect(t, Core.engine_agent_set_radius(entity, 7.5))
	config_buf: [16]Core.Component_Field_Value
	count, enabled, config_ok := Core.engine_ecs_system_get(entity, "ai_wander", config_buf[:])
	testing.expect(t, config_ok)
	testing.expect_value(t, enabled, true)
	radius_found := false
	for field_value in config_buf[:min(int(count), len(config_buf))] {
		if field_value.name == "radius" {
			radius_found = true
			testing.expect_value(t, field_value.value.f32_value, f32(7.5))
		}
	}
	testing.expect(t, radius_found)
	testing.expect(t, Core.engine_agent_set_waypoint(entity, {6, 0, 6}))
	testing.expect(t, Core.engine_agent_force_repath(entity))

	// Disabling the system attachment stops movement; enabling resumes it.
	testing.expect(t, Core.engine_agent_set_enabled(entity, false))
	for _ in 0 ..< 30 do ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
	disabled_start: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &disabled_start))
	for _ in 0 ..< 60 do ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
	disabled_end: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &disabled_end))
	moved_disabled := f32(math.sqrt(
		f64((disabled_end.position[0] - disabled_start.position[0]) * (disabled_end.position[0] - disabled_start.position[0]) +
			(disabled_end.position[2] - disabled_start.position[2]) * (disabled_end.position[2] - disabled_start.position[2])),
	))
	testing.expectf(t, moved_disabled < 0.05, "disabled AI stopped moved=%f", moved_disabled)

	testing.expect(t, Core.engine_agent_clear_waypoint(entity))
	testing.expect(t, Core.engine_agent_set_enabled(entity, true))
	enabled_start: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &enabled_start))
	for _ in 0 ..< 120 do ECS.ecs_run_entity_systems(world, &schemas, .Update, dt)
	enabled_end: Core.Map_DB_Transform
	testing.expect(t, Core.engine_ecs_get_transform(entity, &enabled_end))
	moved_enabled := f32(math.sqrt(
		f64((enabled_end.position[0] - enabled_start.position[0]) * (enabled_end.position[0] - enabled_start.position[0]) +
			(enabled_end.position[2] - enabled_start.position[2]) * (enabled_end.position[2] - enabled_start.position[2])),
	))
	testing.expectf(t, moved_enabled > 0.5, "enabled AI resumed moved=%f", moved_enabled)

	Core.engine_agent_forget(entity)
}
