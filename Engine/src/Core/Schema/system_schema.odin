package Schema

import "base:runtime"
import "core:strings"

import Core ".."

System_Execute_Entity_Proc :: Core.Entity_System_Execute_Proc

System_Entity_Context :: Core.Entity_System_Context

System_Schema :: struct {
	key:                 string,
	display_name:        string,
	category:            string,
	default_enabled:     bool,
	required_components: []string,
	stage:               Core.System_Stage,
	domain:              Core.System_Domain,
	map_scope_include:   []string,
	map_scope_exclude:   []string,
	runtime_system:      string,
	fields:              []Core.Component_Field_Desc,
	execute_entity:      System_Execute_Entity_Proc,
	user_data:           rawptr,
}

System_Schema_Registry :: struct {
	allocator:   runtime.Allocator,
	schemas:     [dynamic]System_Schema,
	by_key:      map[string]int,
	initialized: bool,
}

@(private = "file")
clone_string_slice :: proc(src: []string, allocator: runtime.Allocator) -> []string {
	if len(src) == 0 do return nil
	out := make([]string, len(src), allocator)
	for s, i in src do out[i] = len(s) > 0 ? strings.clone(s, allocator) : ""
	return out
}

@(private = "file")
destroy_string_slice :: proc(src: []string, allocator: runtime.Allocator) {
	for s in src {
		if len(s) > 0 do delete(s, allocator)
	}
	if len(src) > 0 do delete(src, allocator)
}

@(private = "file")
system_schema_clone :: proc(src: System_Schema, allocator: runtime.Allocator) -> System_Schema {
	out := src
	out.key = len(src.key) > 0 ? strings.clone(src.key, allocator) : ""
	out.display_name = len(src.display_name) > 0 ? strings.clone(src.display_name, allocator) : ""
	out.category = len(src.category) > 0 ? strings.clone(src.category, allocator) : ""
	out.runtime_system = len(src.runtime_system) > 0 ? strings.clone(src.runtime_system, allocator) : ""
	out.required_components = clone_string_slice(src.required_components, allocator)
	out.map_scope_include = clone_string_slice(src.map_scope_include, allocator)
	out.map_scope_exclude = clone_string_slice(src.map_scope_exclude, allocator)
	out.fields = component_field_desc_slice_clone(src.fields, allocator)
	return out
}

@(private = "file")
system_schema_destroy :: proc(schema: ^System_Schema, allocator: runtime.Allocator) {
	if schema == nil do return
	if len(schema.key) > 0 do delete(schema.key, allocator)
	if len(schema.display_name) > 0 do delete(schema.display_name, allocator)
	if len(schema.category) > 0 do delete(schema.category, allocator)
	if len(schema.runtime_system) > 0 do delete(schema.runtime_system, allocator)
	destroy_string_slice(schema.required_components, allocator)
	destroy_string_slice(schema.map_scope_include, allocator)
	destroy_string_slice(schema.map_scope_exclude, allocator)
	for &f in schema.fields do component_field_desc_destroy(&f, allocator)
	if len(schema.fields) > 0 do delete(schema.fields, allocator)
	schema^ = {}
}

system_schema_registry_init :: proc(
	registry: ^System_Schema_Registry,
	allocator := context.allocator,
) {
	if registry == nil || registry.initialized do return
	registry.allocator = allocator
	registry.schemas = make([dynamic]System_Schema, 0, 8, allocator)
	registry.by_key = make(map[string]int, allocator)
	registry.initialized = true
}

system_schema_registry_destroy :: proc(registry: ^System_Schema_Registry) {
	if registry == nil || !registry.initialized do return
	for &schema in registry.schemas do system_schema_destroy(&schema, registry.allocator)
	delete(registry.schemas)
	delete(registry.by_key)
	registry^ = {}
}

system_schema_register :: proc(
	registry: ^System_Schema_Registry,
	schema: System_Schema,
) -> bool {
	if registry == nil || !registry.initialized do return false
	if len(schema.key) == 0 do return false
	cloned := system_schema_clone(schema, registry.allocator)
	if existing, found := registry.by_key[cloned.key]; found &&
	   existing >= 0 && existing < len(registry.schemas) {
		system_schema_destroy(&registry.schemas[existing], registry.allocator)
		registry.schemas[existing] = cloned
		return true
	}
	index := len(registry.schemas)
	append(&registry.schemas, cloned)
	registry.by_key[registry.schemas[index].key] = index
	return true
}

system_schema_find :: proc(
	registry: ^System_Schema_Registry,
	key: string,
) -> ^System_Schema {
	if registry == nil || !registry.initialized do return nil
	index, found := registry.by_key[key]
	if !found || index < 0 || index >= len(registry.schemas) do return nil
	return &registry.schemas[index]
}

system_schema_count :: proc(registry: ^System_Schema_Registry) -> int {
	if registry == nil || !registry.initialized do return 0
	return len(registry.schemas)
}

system_schema_at :: proc(
	registry: ^System_Schema_Registry,
	index: int,
) -> ^System_Schema {
	if registry == nil || !registry.initialized do return nil
	if index < 0 || index >= len(registry.schemas) do return nil
	return &registry.schemas[index]
}

system_schema_field_find :: proc(
	schema: ^System_Schema,
	name: string,
) -> ^Core.Component_Field_Desc {
	if schema == nil do return nil
	for &field in schema.fields {
		if field.name == name do return &field
	}
	return nil
}

system_schema_bind_runtime :: proc(
	registry: ^System_Schema_Registry,
	key: string,
	runtime_system: string,
	execute: System_Execute_Entity_Proc,
	user_data: rawptr = nil,
) -> bool {
	schema := system_schema_find(registry, key)
	if schema == nil do return false
	if len(schema.runtime_system) > 0 do delete(schema.runtime_system, registry.allocator)
	schema.runtime_system = len(runtime_system) > 0 ? strings.clone(runtime_system, registry.allocator) : ""
	schema.execute_entity = execute
	schema.user_data = user_data
	return true
}

system_schema_register_builtins :: proc(registry: ^System_Schema_Registry) {
	if registry == nil || !registry.initialized do return

	system_schema_register(registry, System_Schema{
		key = "character_movement",
		display_name = "Character Movement",
		category = "Character",
		default_enabled = true,
		required_components = []string{"transform", "character_mover", "character_move_intent"},
		stage = .Update,
		domain = .Game,
		map_scope_include = []string{"CCdemo", "StressField"},
		runtime_system = "BF_ECS.CharacterMovement",
		fields = []Core.Component_Field_Desc {
			Core.component_field_f32("speed_scale", "Speed Scale", 1.0, 0, 10, 0.05),
		},
	})

	system_schema_register(registry, System_Schema{
		key = "camera_rig",
		display_name = "Camera Rig",
		category = "Camera",
		default_enabled = true,
		required_components = []string{"transform"},
		stage = .PostUpdate,
		domain = .Game,
		map_scope_include = []string{"CCdemo", "StressField"},
		runtime_system = "BF_ECS.CameraRig",
		fields = []Core.Component_Field_Desc {},
	})

	system_schema_register(registry, System_Schema{
		key = "ai_wander",
		display_name = "AI Wander",
		category = "AI",
		default_enabled = true,
		required_components = []string{"transform", "character_mover", "character_move_intent"},
		stage = .PreUpdate,
		domain = .Game,
		map_scope_include = []string{"CCdemo", "StressField"},
		runtime_system = "Project.AIWander",
		fields = []Core.Component_Field_Desc {
			Core.component_field_f32("radius", "Wander Radius", 10.0, 0.5, 500, 0.5),
			Core.component_field_f32("speed", "Move Speed Scale", 1.0, 0, 1.0, 0.05),
			Core.component_field_f32("idle_min", "Idle Min", 1.0, 0, 60, 0.1),
			Core.component_field_f32("idle_max", "Idle Max", 3.0, 0, 60, 0.1),
			Core.component_field_f32("arrival_radius", "Arrival Radius", 0.5, 0.05, 10, 0.05),
			Core.component_field_i32("seed", "Seed", 0, 0, 0, 1),
		},
	})

	system_schema_register(registry, System_Schema{
		key = "entity_spawner",
		display_name = "Entity Spawner",
		category = "Gameplay",
		default_enabled = true,
		required_components = []string{"transform"},
		stage = .Update,
		domain = .Game,
		map_scope_include = []string{"CCdemo", "StressField"},
		runtime_system = "BF_ECS.EntitySpawner",
		fields = []Core.Component_Field_Desc {
			Core.component_field_string("target_archetype", "Target Archetype", .String, Core.SPAWNER_DEFAULT_TARGET_ARCHETYPE),
			Core.component_field_i32("spawn_count", "Spawn Count", Core.SPAWNER_DEFAULT_SPAWN_COUNT, 0, 1000, 1),
			Core.component_field_i32("max_active", "Max Active", Core.SPAWNER_DEFAULT_MAX_ACTIVE, 0, 1000, 1),
			Core.component_field_f32("spawn_frequency", "Spawn Frequency", Core.SPAWNER_DEFAULT_SPAWN_FREQUENCY, 0.01, 600, 0.05),
			Core.component_field_f32("spawn_radius", "Spawn Radius", Core.SPAWNER_DEFAULT_SPAWN_RADIUS, 0, 500, 0.1),
			Core.component_field_bool("place_on_terrain", "Place On Terrain", Core.SPAWNER_DEFAULT_PLACE_ON_TERRAIN),
			Core.component_field_bool("allow_player_spawn", "Allow Player Spawn", Core.SPAWNER_DEFAULT_ALLOW_PLAYER_SPAWN),
			Core.component_field_bool("spawn_on_start", "Spawn On Start", Core.SPAWNER_DEFAULT_SPAWN_ON_START),
			Core.component_field_i32("seed", "Seed", Core.SPAWNER_DEFAULT_SEED, 0, 0, 1),
			Core.component_field_f32("min_spacing", "Min Spacing", Core.SPAWNER_DEFAULT_MIN_SPACING, 0, 100, 0.1),
		},
	})
}

Archetype_Component :: struct {
	type_key: string,
	name:     string,
	fields:   []Core.Component_Field_Value,
}

Archetype_System :: struct {
	type_key: string,
	enabled:  bool,
	config:   []Core.Component_Field_Value,
}

Archetype_Desc :: struct {
	key:          string,
	display_name: string,
	components:   []Archetype_Component,
	systems:      []Archetype_System,
}

Archetype_Registry :: struct {
	allocator:   runtime.Allocator,
	archetypes:  [dynamic]Archetype_Desc,
	by_key:      map[string]int,
	initialized: bool,
}

@(private = "file")
clone_archetype_components :: proc(src: []Archetype_Component, allocator: runtime.Allocator) -> []Archetype_Component {
	if len(src) == 0 do return nil
	components := make([]Archetype_Component, len(src), allocator)
	for c, i in src {
		components[i] = Archetype_Component{
			type_key = len(c.type_key) > 0 ? strings.clone(c.type_key, allocator) : "",
			name = len(c.name) > 0 ? strings.clone(c.name, allocator) : "",
			fields = Core.component_field_values_clone(c.fields, allocator),
		}
	}
	return components
}

@(private = "file")
clone_archetype_systems :: proc(src: []Archetype_System, allocator: runtime.Allocator) -> []Archetype_System {
	if len(src) == 0 do return nil
	systems := make([]Archetype_System, len(src), allocator)
	for s, i in src {
		systems[i] = Archetype_System{
			type_key = len(s.type_key) > 0 ? strings.clone(s.type_key, allocator) : "",
			enabled = s.enabled,
			config = Core.component_field_values_clone(s.config, allocator),
		}
	}
	return systems
}

@(private = "file")
archetype_desc_clone :: proc(src: Archetype_Desc, allocator: runtime.Allocator) -> Archetype_Desc {
	out := src
	out.key = len(src.key) > 0 ? strings.clone(src.key, allocator) : ""
	out.display_name = len(src.display_name) > 0 ? strings.clone(src.display_name, allocator) : ""
	out.components = clone_archetype_components(src.components, allocator)
	out.systems = clone_archetype_systems(src.systems, allocator)
	return out
}

@(private = "file")
archetype_desc_destroy :: proc(desc: ^Archetype_Desc, allocator: runtime.Allocator) {
	if desc == nil do return
	if len(desc.key) > 0 do delete(desc.key, allocator)
	if len(desc.display_name) > 0 do delete(desc.display_name, allocator)
	for &c in desc.components {
		if len(c.type_key) > 0 do delete(c.type_key, allocator)
		if len(c.name) > 0 do delete(c.name, allocator)
		Core.component_field_values_destroy(c.fields, allocator)
	}
	if len(desc.components) > 0 do delete(desc.components, allocator)
	for &s in desc.systems {
		if len(s.type_key) > 0 do delete(s.type_key, allocator)
		Core.component_field_values_destroy(s.config, allocator)
	}
	if len(desc.systems) > 0 do delete(desc.systems, allocator)
	desc^ = {}
}

archetype_registry_init :: proc(
	registry: ^Archetype_Registry,
	allocator := context.allocator,
) {
	if registry == nil || registry.initialized do return
	registry.allocator = allocator
	registry.archetypes = make([dynamic]Archetype_Desc, 0, 8, allocator)
	registry.by_key = make(map[string]int, allocator)
	registry.initialized = true
}

archetype_registry_destroy :: proc(registry: ^Archetype_Registry) {
	if registry == nil || !registry.initialized do return
	for &desc in registry.archetypes do archetype_desc_destroy(&desc, registry.allocator)
	delete(registry.archetypes)
	delete(registry.by_key)
	registry^ = {}
}

archetype_register :: proc(
	registry: ^Archetype_Registry,
	desc: Archetype_Desc,
) -> bool {
	if registry == nil || !registry.initialized do return false
	if len(desc.key) == 0 do return false
	cloned := archetype_desc_clone(desc, registry.allocator)
	if existing, found := registry.by_key[cloned.key]; found &&
	   existing >= 0 && existing < len(registry.archetypes) {
		archetype_desc_destroy(&registry.archetypes[existing], registry.allocator)
		registry.archetypes[existing] = cloned
		return true
	}
	index := len(registry.archetypes)
	append(&registry.archetypes, cloned)
	registry.by_key[registry.archetypes[index].key] = index
	return true
}

archetype_find :: proc(registry: ^Archetype_Registry, key: string) -> ^Archetype_Desc {
	if registry == nil || !registry.initialized do return nil
	index, found := registry.by_key[key]
	if !found || index < 0 || index >= len(registry.archetypes) do return nil
	return &registry.archetypes[index]
}

archetype_count :: proc(registry: ^Archetype_Registry) -> int {
	if registry == nil || !registry.initialized do return 0
	return len(registry.archetypes)
}

archetype_at :: proc(registry: ^Archetype_Registry, index: int) -> ^Archetype_Desc {
	if registry == nil || !registry.initialized do return nil
	if index < 0 || index >= len(registry.archetypes) do return nil
	return &registry.archetypes[index]
}

@(private = "file")
fv :: proc(name: string, value: Core.Component_Value) -> Core.Component_Field_Value {
	return Core.Component_Field_Value{name = name, value = value}
}

archetype_register_human_character :: proc(registry: ^Archetype_Registry) {
	if registry == nil || !registry.initialized do return

	transform_fields := []Core.Component_Field_Value {
		fv("position", Core.component_value_vec3({0, 0, 0})),
		fv("rotation", Core.component_value_quat(quaternion(w = 1, x = 0, y = 0, z = 0))),
		fv("scale", Core.component_value_vec3({1, 1, 1})),
	}
	render_fields := []Core.Component_Field_Value {
		fv("model", Core.component_value_asset("models/Mesh.bmodel", .Model)),
		fv("flags", Core.component_value_i32(23)),
	}
	mover_fields := []Core.Component_Field_Value {
		fv("capsule_radius", Core.component_value_f32(0.35)),
		fv("capsule_half_height", Core.component_value_f32(0.9)),
		fv("move_speed", Core.component_value_f32(5.0)),
		fv("turn_speed", Core.component_value_f32(18.0)),
		fv("gravity_scale", Core.component_value_f32(1.0)),
		fv("jump_speed", Core.component_value_f32(6.0)),
		fv("step_height", Core.component_value_f32(0.35)),
		fv("slope_limit", Core.component_value_f32(0.785398)),
		fv("ground_snap", Core.component_value_f32(0.2)),
		fv("orientation_mode", Core.component_value_i32(0)),
	}
	arm_fields := []Core.Component_Field_Value {
		fv("socket", Core.Component_Value{type = .Socket, string_value = "mixamorig1:Head"}),
		fv("socket_offset", Core.component_value_vec3({0, 0, 0})),
		fv("yaw", Core.component_value_f32(0)),
		fv("pitch", Core.component_value_f32(0.35)),
		fv("arm_length", Core.component_value_f32(4.0)),
		fv("min_arm_length", Core.component_value_f32(1.0)),
		fv("max_arm_length", Core.component_value_f32(8.0)),
		fv("spring_enabled", Core.component_value_bool(false)),
		fv("spring_stiffness", Core.component_value_f32(12.0)),
		fv("spring_damping", Core.component_value_f32(0.8)),
		fv("orbit_sensitivity", Core.component_value_f32(0.003)),
		fv("zoom_step", Core.component_value_f32(0.5)),
		fv("follow_socket_rotation", Core.component_value_bool(false)),
	}
	third_fields := []Core.Component_Field_Value {
		fv("enabled", Core.component_value_bool(true)),
		fv("view_order", Core.component_value_i32(0)),
		fv("projection", Core.component_value_i32(0)),
		fv("fov_y", Core.component_value_f32(1.0471976)),
		fv("near_plane", Core.component_value_f32(0.1)),
		fv("far_plane", Core.component_value_f32(2000)),
		fv("aspect", Core.component_value_f32(0)),
		fv("ortho_height", Core.component_value_f32(10)),
		fv("attach_mode", Core.component_value_i32(2)),
		fv("socket", Core.Component_Value{type = .Socket, string_value = "mixamorig1:Head"}),
		fv("socket_offset", Core.component_value_vec3({0, 0, 0})),
		fv("inherit_socket_rotation", Core.component_value_bool(false)),
		fv("use_view_angles", Core.component_value_bool(false)),
		fv("spring_arm", Core.Component_Value{type = .String, string_value = "ThirdPersonArm"}),
		fv("look_mode", Core.component_value_i32(0)),
		fv("hidden_bones", Core.component_value_string_list({})),
	}
	first_fields := []Core.Component_Field_Value {
		fv("enabled", Core.component_value_bool(true)),
		fv("view_order", Core.component_value_i32(1)),
		fv("projection", Core.component_value_i32(0)),
		fv("fov_y", Core.component_value_f32(1.2)),
		fv("near_plane", Core.component_value_f32(0.05)),
		fv("far_plane", Core.component_value_f32(2000)),
		fv("aspect", Core.component_value_f32(0)),
		fv("ortho_height", Core.component_value_f32(10)),
		fv("attach_mode", Core.component_value_i32(1)),
		fv("socket", Core.Component_Value{type = .Socket, string_value = "mixamorig1:Head"}),
		fv("socket_offset", Core.component_value_vec3({0, 0.08, 0})),
		fv("inherit_socket_rotation", Core.component_value_bool(true)),
		fv("use_view_angles", Core.component_value_bool(false)),
		fv("spring_arm", Core.component_value_string("")),
		fv("look_mode", Core.component_value_i32(0)),
		fv("hidden_bones", Core.component_value_string_list({
			"mixamorig1:Head",
			"mixamorig1:HeadTop_End",
			"mixamorig1:Neck",
		})),
	}
	intent_fields := []Core.Component_Field_Value {
		fv("move_dir", Core.component_value_vec3({0, 0, 0})),
		fv("jump", Core.component_value_bool(false)),
		fv("look_yaw", Core.component_value_f32(0)),
		fv("look_pitch", Core.component_value_f32(0)),
	}

	archetype_register(registry, Archetype_Desc{
		key = "human-character",
		display_name = "Human Character",
		components = []Archetype_Component {
			{type_key = "transform", fields = transform_fields},
			{type_key = "render_model", fields = render_fields},
			{type_key = "character_mover", fields = mover_fields},
			{type_key = "spring_arm", name = "ThirdPersonArm", fields = arm_fields},
			{type_key = "camera", name = "ThirdPerson", fields = third_fields},
			{type_key = "camera", name = "FirstPerson", fields = first_fields},
			{type_key = "character_move_intent", fields = intent_fields},
		},
		systems = []Archetype_System {
			{type_key = "character_movement", enabled = true, config = []Core.Component_Field_Value {
				fv("speed_scale", Core.component_value_f32(1.0)),
			}},
			{type_key = "camera_rig", enabled = true, config = []Core.Component_Field_Value {}},
			{type_key = "ai_wander", enabled = true, config = []Core.Component_Field_Value {
				fv("radius", Core.component_value_f32(10.0)),
				fv("speed", Core.component_value_f32(1.0)),
				fv("idle_min", Core.component_value_f32(1.0)),
				fv("idle_max", Core.component_value_f32(3.0)),
				fv("arrival_radius", Core.component_value_f32(0.5)),
				fv("seed", Core.component_value_i32(0)),
			}},
		},
	})
}

// archetype_register_ai_character registers the wanderer used by stress maps:
// the shared character body components without player cameras, driven by the
// ai_wander system.
archetype_register_ai_character :: proc(registry: ^Archetype_Registry) {
	if registry == nil || !registry.initialized do return

	transform_fields := []Core.Component_Field_Value {
		fv("position", Core.component_value_vec3({0, 0, 0})),
		fv("rotation", Core.component_value_quat(quaternion(w = 1, x = 0, y = 0, z = 0))),
		fv("scale", Core.component_value_vec3({1, 1, 1})),
	}
	render_fields := []Core.Component_Field_Value {
		fv("model", Core.component_value_asset("models/Mesh.bmodel", .Model)),
		fv("flags", Core.component_value_i32(23)),
	}
	mover_fields := []Core.Component_Field_Value {
		fv("capsule_radius", Core.component_value_f32(0.35)),
		fv("capsule_half_height", Core.component_value_f32(0.9)),
		fv("move_speed", Core.component_value_f32(5.0)),
		fv("turn_speed", Core.component_value_f32(18.0)),
		fv("gravity_scale", Core.component_value_f32(1.0)),
		fv("jump_speed", Core.component_value_f32(6.0)),
		fv("step_height", Core.component_value_f32(0.35)),
		fv("slope_limit", Core.component_value_f32(0.785398)),
		fv("ground_snap", Core.component_value_f32(0.2)),
		fv("orientation_mode", Core.component_value_i32(0)),
	}
	intent_fields := []Core.Component_Field_Value {
		fv("move_dir", Core.component_value_vec3({0, 0, 0})),
		fv("jump", Core.component_value_bool(false)),
		fv("look_yaw", Core.component_value_f32(0)),
		fv("look_pitch", Core.component_value_f32(0)),
	}

	archetype_register(registry, Archetype_Desc{
		key = "ai-character",
		display_name = "AI Character",
		components = []Archetype_Component {
			{type_key = "transform", fields = transform_fields},
			{type_key = "render_model", fields = render_fields},
			{type_key = "character_mover", fields = mover_fields},
			{type_key = "character_move_intent", fields = intent_fields},
		},
		systems = []Archetype_System {
			{type_key = "character_movement", enabled = true, config = []Core.Component_Field_Value {
				fv("speed_scale", Core.component_value_f32(1.0)),
			}},
			{type_key = "ai_wander", enabled = true, config = []Core.Component_Field_Value {
				fv("radius", Core.component_value_f32(24.0)),
				fv("speed", Core.component_value_f32(0.55)),
				fv("idle_min", Core.component_value_f32(1.5)),
				fv("idle_max", Core.component_value_f32(4.5)),
				fv("arrival_radius", Core.component_value_f32(0.5)),
				fv("seed", Core.component_value_i32(0)),
			}},
		},
	})
}

archetype_register_entity_spawn :: proc(registry: ^Archetype_Registry) {
if registry == nil || !registry.initialized do return

transform_fields := []Core.Component_Field_Value {
	fv("position", Core.component_value_vec3({0, 0, 0})),
	fv("rotation", Core.component_value_quat(quaternion(w = 1, x = 0, y = 0, z = 0))),
	fv("scale", Core.component_value_vec3({1, 1, 1})),
}
spawner_fields := []Core.Component_Field_Value {
	fv("target_archetype", Core.component_value_string(Core.SPAWNER_DEFAULT_TARGET_ARCHETYPE)),
	fv("spawn_count", Core.component_value_i32(Core.SPAWNER_DEFAULT_SPAWN_COUNT)),
	fv("max_active", Core.component_value_i32(Core.SPAWNER_DEFAULT_MAX_ACTIVE)),
	fv("spawn_frequency", Core.component_value_f32(Core.SPAWNER_DEFAULT_SPAWN_FREQUENCY)),
	fv("spawn_radius", Core.component_value_f32(Core.SPAWNER_DEFAULT_SPAWN_RADIUS)),
	fv("place_on_terrain", Core.component_value_bool(Core.SPAWNER_DEFAULT_PLACE_ON_TERRAIN)),
	fv("allow_player_spawn", Core.component_value_bool(Core.SPAWNER_DEFAULT_ALLOW_PLAYER_SPAWN)),
	fv("spawn_on_start", Core.component_value_bool(Core.SPAWNER_DEFAULT_SPAWN_ON_START)),
	fv("seed", Core.component_value_i32(Core.SPAWNER_DEFAULT_SEED)),
	fv("min_spacing", Core.component_value_f32(Core.SPAWNER_DEFAULT_MIN_SPACING)),
}

archetype_register(registry, Archetype_Desc{
	key = "entity-spawn",
	display_name = "Entity Spawn",
	components = []Archetype_Component {
		{type_key = "transform", fields = transform_fields},
	},
	systems = []Archetype_System {
		{type_key = "entity_spawner", enabled = true, config = spawner_fields},
	},
})
}

Schema_Registry :: struct {
	allocator:   runtime.Allocator,
	components:  Component_Schema_Registry,
	systems:     System_Schema_Registry,
	archetypes:  Archetype_Registry,
	initialized: bool,
}

GLOBAL_SCHEMAS: Schema_Registry

schema_registry_init :: proc(
	registry: ^Schema_Registry,
	allocator := context.allocator,
) -> bool {
	if registry == nil do return false
	if registry.initialized do return true
	registry.allocator = allocator
	component_schema_registry_init(&registry.components, allocator)
	system_schema_registry_init(&registry.systems, allocator)
	archetype_registry_init(&registry.archetypes, allocator)
	component_schema_register_builtins(&registry.components)
	system_schema_register_builtins(&registry.systems)
	archetype_register_human_character(&registry.archetypes)
	archetype_register_ai_character(&registry.archetypes)
	archetype_register_entity_spawn(&registry.archetypes)
	registry.initialized = true
	return true
}

schema_registry_destroy :: proc(registry: ^Schema_Registry) {
	if registry == nil || !registry.initialized do return
	archetype_registry_destroy(&registry.archetypes)
	system_schema_registry_destroy(&registry.systems)
	component_schema_registry_destroy(&registry.components)
	registry^ = {}
}
