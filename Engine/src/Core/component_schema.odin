// Engine/src/Core/component_schema.odin
//
// Component schema registry. Schemas describe the authored component types the
// editor can add and inspect and the runtime ECS can bind to. Field descriptors
// carry a generic tagged value for the authoring path plus an optional byte
// offset for direct typed ECS component access.
package Core

import "base:runtime"
import "core:strings"
import mth "BF_Math"

Component_Field_Type :: enum u8 {
	Bool,
	F32,
	I32,
	Vec3,
	Quat,
	Colour,
	String,
	Asset,
	Socket,
	Enum,
}

Component_Value :: struct {
	type:         Component_Field_Type,
	bool_value:   bool,
	i32_value:    i32,
	f32_value:    f32,
	vec3:         mth.Vec3,
	quat:         quaternion128,
	string_value: string,
	asset_id:     Asset_ID,
	asset_type:   Asset_Type,
}

// Component_Field_Value is one named value in an authored component record,
// system config or ECS SDK operation. String values are borrowed; the owner
// rules follow the API that produced them.
Component_Field_Value :: struct {
	name:  string,
	value: Component_Value,
}

Component_Field_Desc :: struct {
	name:          string,
	display_name:  string,
	type:          Component_Field_Type,
	offset:        u32,
	size:          u32,
	has_offset:    bool,
	min, max, step: f32,
	default_value: Component_Value,
	enum_labels:   []string,
}

Component_Schema :: struct {
	key:          string,
	display_name: string,
	category:     string,
	ecs_name:     string,
	fields:       []Component_Field_Desc,
}

Component_Schema_Registry :: struct {
	allocator:   runtime.Allocator,
	schemas:     [dynamic]Component_Schema,
	by_key:      map[string]int,
	initialized: bool,
}

component_value_bool :: proc(v: bool) -> Component_Value {
	return Component_Value{type = .Bool, bool_value = v}
}

component_value_i32 :: proc(v: i32) -> Component_Value {
	return Component_Value{type = .I32, i32_value = v}
}

component_value_f32 :: proc(v: f32) -> Component_Value {
	return Component_Value{type = .F32, f32_value = v}
}

component_value_vec3 :: proc(v: mth.Vec3) -> Component_Value {
	return Component_Value{type = .Vec3, vec3 = v}
}

component_value_quat :: proc(v: quaternion128) -> Component_Value {
	return Component_Value{type = .Quat, quat = v}
}

component_value_string :: proc(v: string) -> Component_Value {
	return Component_Value{type = .String, string_value = v}
}

component_value_asset :: proc(source: string, type := Asset_Type.Model) -> Component_Value {
	return Component_Value{type = .Asset, string_value = source, asset_type = type}
}

component_field_bool :: proc(name, display: string, default: bool) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .Bool,
		default_value = component_value_bool(default),
	}
}

component_field_i32 :: proc(name, display: string, default: i32, min := f32(0), max := f32(0), step := f32(1)) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .I32,
		min = min,
		max = max,
		step = step,
		default_value = component_value_i32(default),
	}
}

component_field_f32 :: proc(name, display: string, default: f32, min := f32(0), max := f32(0), step := f32(0.1)) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .F32,
		min = min,
		max = max,
		step = step,
		default_value = component_value_f32(default),
	}
}

component_field_vec3 :: proc(name, display: string, default: mth.Vec3) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .Vec3,
		default_value = component_value_vec3(default),
	}
}

component_field_quat :: proc(name, display: string, default: quaternion128) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .Quat,
		default_value = component_value_quat(default),
	}
}

component_field_string :: proc(name, display: string, type: Component_Field_Type, default: string) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = type,
		default_value = Component_Value{type = type, string_value = default},
	}
}

component_field_enum :: proc(name, display: string, default: i32, labels: []string) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .Enum,
		default_value = component_value_i32(default),
		enum_labels = labels,
	}
}

component_field_asset :: proc(name, display: string, default := "") -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .Asset,
		default_value = component_value_asset(default),
	}
}

component_value_clone :: proc(v: Component_Value, allocator := context.allocator) -> Component_Value {
	out := v
	if len(v.string_value) > 0 do out.string_value = strings.clone(v.string_value, allocator)
	return out
}

component_value_destroy :: proc(v: ^Component_Value, allocator: runtime.Allocator) {
	if v == nil do return
	if len(v.string_value) > 0 {
		delete(v.string_value, allocator)
		v.string_value = ""
	}
}

component_field_value_clone :: proc(v: Component_Field_Value, allocator := context.allocator) -> Component_Field_Value {
	out := v
	if len(v.name) > 0 do out.name = strings.clone(v.name, allocator)
	out.value = component_value_clone(v.value, allocator)
	return out
}

component_field_value_destroy :: proc(v: ^Component_Field_Value, allocator: runtime.Allocator) {
	if v == nil do return
	if len(v.name) > 0 {
		delete(v.name, allocator)
		v.name = ""
	}
	component_value_destroy(&v.value, allocator)
}

// component_field_values_clone clones a slice of named values into `allocator`.
component_field_values_clone :: proc(
	src: []Component_Field_Value,
	allocator := context.allocator,
) -> []Component_Field_Value {
	if len(src) == 0 do return nil
	out := make([]Component_Field_Value, len(src), allocator)
	for v, i in src do out[i] = component_field_value_clone(v, allocator)
	return out
}

component_field_values_destroy :: proc(values: []Component_Field_Value, allocator: runtime.Allocator) {
	for &v in values do component_field_value_destroy(&v, allocator)
	delete(values, allocator)
}

// component_field_values_find returns the value with `name`, if present.
component_field_values_find :: proc(
	values: []Component_Field_Value,
	name: string,
) -> (Component_Field_Value, bool) {
	for v in values {
		if v.name == name do return v, true
	}
	return {}, false
}

@(private)
component_field_desc_clone :: proc(src: Component_Field_Desc, allocator: runtime.Allocator) -> Component_Field_Desc {
	out := src
	out.name = len(src.name) > 0 ? strings.clone(src.name, allocator) : ""
	out.display_name = len(src.display_name) > 0 ? strings.clone(src.display_name, allocator) : ""
	out.default_value = component_value_clone(src.default_value, allocator)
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
component_field_desc_destroy :: proc(desc: ^Component_Field_Desc, allocator: runtime.Allocator) {
	if desc == nil do return
	if len(desc.name) > 0 do delete(desc.name, allocator)
	if len(desc.display_name) > 0 do delete(desc.display_name, allocator)
	component_value_destroy(&desc.default_value, allocator)
	for label in desc.enum_labels {
		if len(label) > 0 do delete(label, allocator)
	}
	if len(desc.enum_labels) > 0 do delete(desc.enum_labels, allocator)
	desc^ = {}
}

@(private = "file")
component_schema_clone :: proc(src: Component_Schema, allocator: runtime.Allocator) -> Component_Schema {
	out := src
	out.key = len(src.key) > 0 ? strings.clone(src.key, allocator) : ""
	out.display_name = len(src.display_name) > 0 ? strings.clone(src.display_name, allocator) : ""
	out.category = len(src.category) > 0 ? strings.clone(src.category, allocator) : ""
	out.ecs_name = len(src.ecs_name) > 0 ? strings.clone(src.ecs_name, allocator) : ""
	if len(src.fields) > 0 {
		fields := make([]Component_Field_Desc, len(src.fields), allocator)
		for f, i in src.fields do fields[i] = component_field_desc_clone(f, allocator)
		out.fields = fields
	}
	return out
}

@(private = "file")
component_schema_destroy :: proc(schema: ^Component_Schema, allocator: runtime.Allocator) {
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
	registry.schemas = make([dynamic]Component_Schema, 0, 16, allocator)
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

// component_schema_register adds `schema`, replacing an existing entry with the
// same key. The registry owns a deep copy of every descriptor string/slice.
component_schema_register :: proc(
	registry: ^Component_Schema_Registry,
	schema: Component_Schema,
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
) -> ^Component_Schema {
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
) -> ^Component_Schema {
	if registry == nil || !registry.initialized do return nil
	if index < 0 || index >= len(registry.schemas) do return nil
	return &registry.schemas[index]
}

component_schema_field_find :: proc(
	schema: ^Component_Schema,
	name: string,
) -> ^Component_Field_Desc {
	if schema == nil do return nil
	for &field in schema.fields {
		if field.name == name do return &field
	}
	return nil
}

component_schema_register_builtins :: proc(registry: ^Component_Schema_Registry) {
	if registry == nil || !registry.initialized do return

	component_schema_register(registry, Component_Schema{
		key = "transform",
		display_name = "Transform",
		category = "Core",
		ecs_name = "Transform",
		fields = []Component_Field_Desc {
			component_field_vec3("position", "Position", {0, 0, 0}),
			component_field_quat("rotation", "Rotation", quaternion(w = 1, x = 0, y = 0, z = 0)),
			component_field_vec3("scale", "Scale", {1, 1, 1}),
		},
	})

	component_schema_register(registry, Component_Schema{
		key = "render_model",
		display_name = "Render Model",
		category = "Rendering",
		ecs_name = "Render_Model",
		fields = []Component_Field_Desc {
			component_field_asset("model", "Model"),
			component_field_i32("flags", "Instance Flags", 1, 0, 64, 1),
		},
	})

	component_schema_register(registry, Component_Schema{
		key = "camera",
		display_name = "Camera",
		category = "Camera",
		ecs_name = "Camera",
		fields = []Component_Field_Desc {
			component_field_bool("enabled", "Enabled", true),
			component_field_i32("view_order", "View Order", 0, -100, 100, 1),
			component_field_enum("projection", "Projection", 0, []string{"Perspective", "Orthographic"}),
			component_field_f32("fov_y", "Field of View", 1.0471976, 0.1, 2.8, 0.01),
			component_field_f32("near_plane", "Near Plane", 0.1, 0.001, 10, 0.01),
			component_field_f32("far_plane", "Far Plane", 2000, 1, 100000, 10),
			component_field_f32("aspect", "Aspect", 0, 0, 16, 0.01),
			component_field_f32("ortho_height", "Ortho Height", 10, 0.1, 1000, 0.1),
			component_field_enum("attach_mode", "Attach Mode", 0, []string{"None", "Socket", "Spring Arm"}),
			component_field_string("socket", "Socket", .Socket, ""),
			component_field_vec3("socket_offset", "Socket Offset", {0, 0, 0}),
			component_field_bool("inherit_socket_rotation", "Inherit Socket Rotation", false),
			component_field_bool("use_view_angles", "Use View Angles", false),
			component_field_string("spring_arm", "Spring Arm", .String, ""),
		},
	})

	component_schema_register(registry, Component_Schema{
		key = "spring_arm",
		display_name = "Spring Arm",
		category = "Camera",
		ecs_name = "Spring_Arm",
		fields = []Component_Field_Desc {
			component_field_string("socket", "Socket", .Socket, ""),
			component_field_vec3("socket_offset", "Socket Offset", {0, 0, 0}),
			component_field_f32("yaw", "Yaw", 0, -6.2831853, 6.2831853, 0.01),
			component_field_f32("pitch", "Pitch", 0.35, -1.5, 1.5, 0.01),
			component_field_f32("arm_length", "Arm Length", 4.0, 0, 100, 0.1),
			component_field_f32("min_arm_length", "Min Arm Length", 1.0, 0, 100, 0.1),
			component_field_f32("max_arm_length", "Max Arm Length", 8.0, 0, 100, 0.1),
			component_field_bool("spring_enabled", "Spring Enabled", false),
			component_field_f32("spring_stiffness", "Spring Stiffness", 12.0, 0, 200, 0.1),
			component_field_f32("spring_damping", "Spring Damping", 0.8, 0, 20, 0.01),
			component_field_f32("orbit_sensitivity", "Orbit Sensitivity", 0.003, 0, 1, 0.0001),
			component_field_f32("zoom_step", "Zoom Step", 0.5, 0, 20, 0.05),
			component_field_bool("follow_socket_rotation", "Follow Socket Rotation", false),
		},
	})

	component_schema_register(registry, Component_Schema{
		key = "character_mover",
		display_name = "Character Mover",
		category = "Character",
		ecs_name = "Character_Mover",
		fields = []Component_Field_Desc {
			component_field_f32("capsule_radius", "Capsule Radius", 0.35, 0.05, 5, 0.01),
			component_field_f32("capsule_half_height", "Capsule Half Height", 0.9, 0.1, 10, 0.01),
			component_field_f32("move_speed", "Move Speed", 5.0, 0, 100, 0.1),
			component_field_f32("turn_speed", "Turn Speed", 12.0, 0, 100, 0.1),
			component_field_f32("gravity_scale", "Gravity Scale", 1.0, 0, 10, 0.05),
			component_field_f32("jump_speed", "Jump Speed", 6.0, 0, 100, 0.1),
			component_field_f32("step_height", "Step Height", 0.35, 0, 5, 0.01),
			component_field_f32("slope_limit", "Slope Limit", 0.785398, 0, 1.5707963, 0.01),
			component_field_f32("ground_snap", "Ground Snap", 0.2, 0, 5, 0.01),
		},
	})

	component_schema_register(registry, Component_Schema{
		key = "character_move_intent",
		display_name = "Character Move Intent",
		category = "Character",
		ecs_name = "Character_Move_Intent",
		fields = []Component_Field_Desc {
			component_field_vec3("move_dir", "Move Direction", {0, 0, 0}),
			component_field_bool("jump", "Jump", false),
			component_field_f32("look_yaw", "Look Yaw", 0, -6.2831853, 6.2831853, 0.01),
			component_field_f32("look_pitch", "Look Pitch", 0, -1.5, 1.5, 0.01),
		},
	})
}
