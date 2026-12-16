package Schema

import "base:runtime"
import "core:strings"

import Core ".."

Component_Schema_Registry :: struct {
	allocator:   runtime.Allocator,
	schemas:     [dynamic]Core.Component_Schema,
	by_key:      map[string]int,
	initialized: bool,
}

@(private)
component_field_desc_clone :: proc(src: Core.Component_Field_Desc, allocator: runtime.Allocator) -> Core.Component_Field_Desc {
	out := src
	out.name = len(src.name) > 0 ? strings.clone(src.name, allocator) : ""
	out.display_name = len(src.display_name) > 0 ? strings.clone(src.display_name, allocator) : ""
	out.default_value = Core.component_value_clone(src.default_value, allocator)
	if len(src.enum_labels) > 0 {
		labels := make([]string, len(src.enum_labels), allocator)
		for label, i in src.enum_labels {
			labels[i] = len(label) > 0 ? strings.clone(label, allocator) : ""
		}
		out.enum_labels = labels
	}
	return out
}

@(private)
component_field_desc_destroy :: proc(desc: ^Core.Component_Field_Desc, allocator: runtime.Allocator) {
	if desc == nil do return
	if len(desc.name) > 0 do delete(desc.name, allocator)
	if len(desc.display_name) > 0 do delete(desc.display_name, allocator)
	Core.component_value_destroy(&desc.default_value, allocator)
	for label in desc.enum_labels {
		if len(label) > 0 do delete(label, allocator)
	}
	if len(desc.enum_labels) > 0 do delete(desc.enum_labels, allocator)
	desc^ = {}
}

@(private = "file")
component_schema_clone :: proc(src: Core.Component_Schema, allocator: runtime.Allocator) -> Core.Component_Schema {
	out := src
	out.key = len(src.key) > 0 ? strings.clone(src.key, allocator) : ""
	out.display_name = len(src.display_name) > 0 ? strings.clone(src.display_name, allocator) : ""
	out.category = len(src.category) > 0 ? strings.clone(src.category, allocator) : ""
	out.ecs_name = len(src.ecs_name) > 0 ? strings.clone(src.ecs_name, allocator) : ""
	if len(src.fields) > 0 {
		fields := make([]Core.Component_Field_Desc, len(src.fields), allocator)
		for f, i in src.fields do fields[i] = component_field_desc_clone(f, allocator)
		out.fields = fields
	}
	return out
}

@(private = "file")
component_schema_destroy :: proc(schema: ^Core.Component_Schema, allocator: runtime.Allocator) {
	if schema == nil do return
	if len(schema.key) > 0 do delete(schema.key, allocator)
	if len(schema.display_name) > 0 do delete(schema.display_name, allocator)
	if len(schema.category) > 0 do delete(schema.category, allocator)
	if len(schema.ecs_name) > 0 do delete(schema.ecs_name, allocator)
	for &f in schema.fields do component_field_desc_destroy(&f, allocator)
	if len(schema.fields) > 0 do delete(schema.fields, allocator)
	schema^ = {}
}

component_schema_registry_init :: proc(
	registry: ^Component_Schema_Registry,
	allocator := context.allocator,
) {
	if registry == nil || registry.initialized do return
	registry.allocator = allocator
	registry.schemas = make([dynamic]Core.Component_Schema, 0, 16, allocator)
	registry.by_key = make(map[string]int, allocator)
	registry.initialized = true
}

component_schema_registry_destroy :: proc(registry: ^Component_Schema_Registry) {
	if registry == nil || !registry.initialized do return
	for &schema in registry.schemas do component_schema_destroy(&schema, registry.allocator)
	delete(registry.schemas)
	delete(registry.by_key)
	registry^ = {}
}

component_schema_register :: proc(
	registry: ^Component_Schema_Registry,
	schema: Core.Component_Schema,
) -> bool {
	if registry == nil || !registry.initialized do return false
	if len(schema.key) == 0 do return false
	cloned := component_schema_clone(schema, registry.allocator)
	if existing, found := registry.by_key[cloned.key]; found && existing >= 0 && existing < len(registry.schemas) {
		component_schema_destroy(&registry.schemas[existing], registry.allocator)
		registry.schemas[existing] = cloned
		return true
	}
	index := len(registry.schemas)
	append(&registry.schemas, cloned)
	registry.by_key[registry.schemas[index].key] = index
	return true
}

component_schema_find :: proc(
	registry: ^Component_Schema_Registry,
	key: string,
) -> ^Core.Component_Schema {
	if registry == nil || !registry.initialized do return nil
	index, found := registry.by_key[key]
	if !found || index < 0 || index >= len(registry.schemas) do return nil
	return &registry.schemas[index]
}

component_schema_count :: proc(registry: ^Component_Schema_Registry) -> int {
	if registry == nil || !registry.initialized do return 0
	return len(registry.schemas)
}

component_schema_at :: proc(
	registry: ^Component_Schema_Registry,
	index: int,
) -> ^Core.Component_Schema {
	if registry == nil || !registry.initialized do return nil
	if index < 0 || index >= len(registry.schemas) do return nil
	return &registry.schemas[index]
}

component_schema_field_find :: proc(
	schema: ^Core.Component_Schema,
	name: string,
) -> ^Core.Component_Field_Desc {
	if schema == nil do return nil
	for &field in schema.fields {
		if field.name == name do return &field
	}
	return nil
}

component_schema_register_builtins :: proc(registry: ^Component_Schema_Registry) {
	if registry == nil || !registry.initialized do return

	component_schema_register(registry, Core.Component_Schema{
		key = "transform",
		display_name = "Transform",
		category = "Core",
		ecs_name = "Transform",
		fields = []Core.Component_Field_Desc {
			Core.component_field_vec3("position", "Position", {0, 0, 0}),
			Core.component_field_quat("rotation", "Rotation", quaternion(w = 1, x = 0, y = 0, z = 0)),
			Core.component_field_vec3("scale", "Scale", {1, 1, 1}),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "replication",
		display_name = "Replication",
		category = "Networking",
		ecs_name = "Replication",
		fields = []Core.Component_Field_Desc {
			Core.component_field_i32("entry_count", "Entry Count", 0, 0, Core.REPLICATION_MAX_COMPONENTS, 1),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "render_model",
		display_name = "Render Model",
		category = "Rendering",
		ecs_name = "Render_Model",
		fields = []Core.Component_Field_Desc {
			Core.component_field_asset("model", "Model"),
			Core.component_field_i32("flags", "Instance Flags", 1, 0, 64, 1),
			Core.component_field_asset("material", "Material Override", "", .Material),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "light",
		display_name = "Light",
		category = "Rendering",
		ecs_name = "Light",
		fields = []Core.Component_Field_Desc {
			Core.component_field_enum("kind", "Kind", 1, []string{"Directional", "Point", "Spot", "Area"}),
			Core.component_field_vec3("color", "Colour", {1, 1, 1}),
			Core.component_field_f32("intensity", "Intensity", 1.0, 0, 1000000, 0.1),
			Core.component_field_f32("range", "Range", 10.0, 0, 1000000, 0.1),
			Core.component_field_f32("inner_cone", "Inner Cone", 0.5235988, 0, 3.1415927, 0.01),
			Core.component_field_f32("outer_cone", "Outer Cone", 0.7853982, 0, 3.1415927, 0.01),
			Core.component_field_bool("casts_shadow", "Casts Shadow", false),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "camera",
		display_name = "Camera",
		category = "Camera",
		ecs_name = "Camera",
		fields = []Core.Component_Field_Desc {
			Core.component_field_bool("enabled", "Enabled", true),
			Core.component_field_i32("view_order", "View Order", 0, -100, 100, 1),
			Core.component_field_enum("projection", "Projection", 0, []string{"Perspective", "Orthographic"}),
			Core.component_field_f32("fov_y", "Field of View", 1.0471976, 0.1, 2.8, 0.01),
			Core.component_field_f32("near_plane", "Near Plane", 0.1, 0.001, 10, 0.01),
			Core.component_field_f32("far_plane", "Far Plane", 2000, 1, 100000, 10),
			Core.component_field_f32("aspect", "Aspect", 0, 0, 16, 0.01),
			Core.component_field_f32("ortho_height", "Ortho Height", 10, 0.1, 1000, 0.1),
			Core.component_field_enum("attach_mode", "Attach Mode", 0, []string{"None", "Socket", "Spring Arm"}),
			Core.component_field_string("socket", "Socket", .Socket, ""),
			Core.component_field_vec3("socket_offset", "Socket Offset", {0, 0, 0}),
			Core.component_field_bool("inherit_socket_rotation", "Inherit Socket Rotation", false),
			Core.component_field_bool("use_view_angles", "Use View Angles", false),
			Core.component_field_string("spring_arm", "Spring Arm", .String, ""),
			Core.component_field_enum("look_mode", "Look Mode", 0, []string{"Free-look", "Orient to Camera"}),
			Core.component_field_string_list("hidden_bones", "Hidden Bones", nil),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "spring_arm",
		display_name = "Spring Arm",
		category = "Camera",
		ecs_name = "Spring_Arm",
		fields = []Core.Component_Field_Desc {
			Core.component_field_string("socket", "Socket", .Socket, ""),
			Core.component_field_vec3("socket_offset", "Socket Offset", {0, 0, 0}),
			Core.component_field_f32("yaw", "Yaw", 0, -6.2831853, 6.2831853, 0.01),
			Core.component_field_f32("pitch", "Pitch", 0.35, -1.5, 1.5, 0.01),
			Core.component_field_f32("arm_length", "Arm Length", 4.0, 0, 100, 0.1),
			Core.component_field_f32("min_arm_length", "Min Arm Length", 1.0, 0, 100, 0.1),
			Core.component_field_f32("max_arm_length", "Max Arm Length", 8.0, 0, 100, 0.1),
			Core.component_field_bool("spring_enabled", "Spring Enabled", false),
			Core.component_field_f32("spring_stiffness", "Spring Stiffness", 12.0, 0, 200, 0.1),
			Core.component_field_f32("spring_damping", "Spring Damping", 0.8, 0, 20, 0.01),
			Core.component_field_f32("orbit_sensitivity", "Orbit Sensitivity", 0.003, 0, 1, 0.0001),
			Core.component_field_f32("zoom_step", "Zoom Step", 0.5, 0, 20, 0.05),
			Core.component_field_bool("follow_socket_rotation", "Follow Socket Rotation", false),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "character_mover",
		display_name = "Character Mover",
		category = "Character",
		ecs_name = "Character_Mover",
		fields = []Core.Component_Field_Desc {
			Core.component_field_f32("capsule_radius", "Capsule Radius", 0.35, 0.05, 5, 0.01),
			Core.component_field_f32("capsule_half_height", "Capsule Half Height", 0.9, 0.1, 10, 0.01),
			Core.component_field_f32("move_speed", "Move Speed", 5.0, 0, 100, 0.1),
			Core.component_field_f32("turn_speed", "Turn Speed", 18.0, 0, 100, 0.1),
			Core.component_field_f32("gravity_scale", "Gravity Scale", 1.0, 0, 10, 0.05),
			Core.component_field_f32("jump_speed", "Jump Speed", 6.0, 0, 100, 0.1),
			Core.component_field_f32("step_height", "Step Height", 0.35, 0, 5, 0.01),
			Core.component_field_f32("slope_limit", "Slope Limit", 0.785398, 0, 1.5707963, 0.01),
			Core.component_field_f32("ground_snap", "Ground Snap", 0.2, 0, 5, 0.01),
			Core.component_field_enum("orientation_mode", "Orientation Mode", 0, []string{"Orient to Movement", "Strafe"}),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "character_move_intent",
		display_name = "Character Move Intent",
		category = "Character",
		ecs_name = "Character_Move_Intent",
		fields = []Core.Component_Field_Desc {
			Core.component_field_vec3("move_dir", "Move Direction", {0, 0, 0}),
			Core.component_field_bool("jump", "Jump", false),
			Core.component_field_f32("look_yaw", "Look Yaw", 0, -6.2831853, 6.2831853, 0.01),
			Core.component_field_f32("look_pitch", "Look Pitch", 0, -1.5, 1.5, 0.01),
		},
	})

	component_schema_register(registry, Core.Component_Schema{
		key = "script",
		display_name = "Script",
		category = "Scripting",
		ecs_name = "Script",
		fields = []Core.Component_Field_Desc {
			Core.component_field_string("graph_path", "Graph Path", .String, ""),
		},
	})
}
