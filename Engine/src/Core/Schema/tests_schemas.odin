#+test
// Engine/src/Core/tests_schemas.odin
//
// Component/system schema registries and the built-in human-character archetype.
package Schema

import "core:testing"

import Core ".."

@(private = "file")
dummy_system_execute :: proc(ctx: ^System_Entity_Context) {
	_ = ctx
}

@(test)
schema_registry_registers_builtins_and_archetype :: proc(t: ^testing.T) {
	registry: Schema_Registry
	testing.expect(t, schema_registry_init(&registry, context.allocator))
	defer schema_registry_destroy(&registry)

	for key in ([]string{
		"transform", "replication", "render_model", "light", "camera", "spring_arm",
		"character_mover", "character_move_intent", "script", "gui_layer",
		"audio_source", "particle_emitter", "player_start", "decal", "reflection_probe",
		"trigger_volume", "kill_volume", "audio_volume", "post_process_volume",
		"fog_volume", "nav_bounds", "light_probe_volume", "reflection_probe_volume",
		"occlusion_volume", "streaming_volume", "spawn_volume", "culling_portal",
	}) {
		testing.expectf(t, component_schema_find(&registry.components, key) != nil, "missing component schema %s", key)
	}
	render_model := component_schema_find(&registry.components, "render_model")
	if render_model != nil {
		for field in ([]string{"model", "flags", "material"}) {
			testing.expectf(t, component_schema_field_find(render_model, field) != nil, "missing render_model field %s", field)
		}
		if material := component_schema_field_find(render_model, "material"); material != nil {
			testing.expect_value(t, material.default_value.asset_type, Core.Asset_Type.Material)
		}
	}
	light := component_schema_find(&registry.components, "light")
	if light != nil {
		for field in ([]string{"kind", "color", "intensity", "range", "inner_cone", "outer_cone", "casts_shadow"}) {
			testing.expectf(t, component_schema_field_find(light, field) != nil, "missing light field %s", field)
		}
	}
	camera := component_schema_find(&registry.components, "camera")
	if camera != nil {
		testing.expect(t, component_schema_field_find(camera, "attach_mode") != nil)
		testing.expect(t, component_schema_field_find(camera, "spring_arm") != nil)
		attach := component_schema_field_find(camera, "attach_mode")
		if attach != nil do testing.expect_value(t, len(attach.enum_labels), 3)
	}
	gui_layer := component_schema_find(&registry.components, "gui_layer")
	if gui_layer != nil {
		for field in ([]string{"scene", "visible", "interactive", "sort_order"}) {
			testing.expectf(t, component_schema_field_find(gui_layer, field) != nil, "missing gui_layer field %s", field)
		}
	}
	culling_portal := component_schema_find(&registry.components, "culling_portal")
	if culling_portal != nil {
		for field in ([]string{"portal_tag", "cull_group", "cull_list", "two_sided", "enabled"}) {
			testing.expectf(t, component_schema_field_find(culling_portal, field) != nil, "missing culling_portal field %s", field)
		}
	}
	fog_volume := component_schema_find(&registry.components, "fog_volume")
	if fog_volume != nil {
		for field in ([]string{"color", "density", "height_falloff", "anisotropy", "wind_noise", "block_weather", "enabled"}) {
			testing.expectf(t, component_schema_field_find(fog_volume, field) != nil, "missing fog_volume field %s", field)
		}
	}

	for key in ([]string{"character_movement", "camera_rig", "ai_wander", "entity_spawner"}) {
		testing.expectf(t, system_schema_find(&registry.systems, key) != nil, "missing system schema %s", key)
	}
	movement := system_schema_find(&registry.systems, "character_movement")
	if movement != nil {
		testing.expect_value(t, len(movement.required_components), 3)
		testing.expect_value(t, movement.default_enabled, true)
		testing.expect_value(t, len(movement.map_scope_include), 2)
		if len(movement.map_scope_include) == 2 {
			testing.expect_value(t, movement.map_scope_include[0], "CCdemo")
			testing.expect_value(t, movement.map_scope_include[1], "StressField")
		}
	}

	archetype := archetype_find(&registry.archetypes, "human-character")
	if archetype == nil {
		testing.fail(t)
		return
	}
	camera_count := 0
	has_arm := false
	for c in archetype.components {
		if c.type_key == "camera" {
			camera_count += 1
			testing.expect(t, c.name == "FirstPerson" || c.name == "ThirdPerson")
		}
		if c.type_key == "spring_arm" && c.name == "ThirdPersonArm" do has_arm = true
	}
	testing.expect_value(t, camera_count, 2)
	testing.expect(t, has_arm)
	testing.expect_value(t, len(archetype.systems), 3)

	ai_archetype := archetype_find(&registry.archetypes, "ai-character")
	if ai_archetype == nil {
		testing.fail(t)
		return
	}
	ai_has_mover := false
	ai_has_move := false
	ai_has_wander := false
	for c in ai_archetype.components {
		if c.type_key == "character_mover" do ai_has_mover = true
	}
	for sys in ai_archetype.systems {
		if sys.type_key == "character_movement" do ai_has_move = true
		if sys.type_key == "ai_wander" && sys.enabled do ai_has_wander = true
	}
	testing.expect(t, ai_has_mover, "ai-character carries character_mover")
	testing.expect(t, ai_has_move, "ai-character carries character_movement")
	testing.expect(t, ai_has_wander, "ai-character carries ai_wander")

	spawn_archetype := archetype_find(&registry.archetypes, "entity-spawn")
	if spawn_archetype == nil {
		testing.fail(t)
		return
	}
	has_spawner := false
	for sys in spawn_archetype.systems {
		if sys.type_key == "entity_spawner" && sys.enabled do has_spawner = true
	}
	testing.expect(t, has_spawner, "entity-spawn archetype carries entity_spawner")
}

@(test)
schema_registry_custom_entries_and_runtime_binding :: proc(t: ^testing.T) {
	registry: Schema_Registry
	testing.expect(t, schema_registry_init(&registry, context.allocator))
	defer schema_registry_destroy(&registry)

	testing.expect(t, component_schema_register(&registry.components, Core.Component_Schema{
		key = "test_component",
		display_name = "Test Component",
		category = "Test",
		ecs_name = "Test_Component",
		fields = []Core.Component_Field_Desc {
			Core.component_field_f32("amount", "Amount", 3.5, 0, 10, 0.5),
			Core.component_field_string("label", "Label", .String, "hello"),
		},
	}))
	comp := component_schema_find(&registry.components, "test_component")
	testing.expect(t, comp != nil)
	if comp != nil {
		field := component_schema_field_find(comp, "amount")
		testing.expect(t, field != nil)
		if field != nil {
			testing.expect_value(t, field.default_value.type, Core.Component_Field_Type.F32)
			testing.expect_value(t, field.default_value.f32_value, f32(3.5))
		}
	}

	testing.expect(t, system_schema_register(&registry.systems, System_Schema{
		key = "test_system",
		display_name = "Test System",
		category = "Test",
		default_enabled = true,
		required_components = []string{"test_component"},
		fields = []Core.Component_Field_Desc {
			Core.component_field_bool("active", "Active", true),
		},
	}))
	testing.expect(t, system_schema_bind_runtime(
		&registry.systems,
		"test_system",
		"Test.Runtime",
		dummy_system_execute,
		nil,
	))
	system := system_schema_find(&registry.systems, "test_system")
	testing.expect(t, system != nil)
	if system != nil {
		testing.expect(t, system.execute_entity == dummy_system_execute)
		testing.expect_value(t, system.runtime_system, "Test.Runtime")
	}
}
