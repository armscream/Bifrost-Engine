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
	String_List,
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
		string_list:  []string,
	}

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

component_value_string_list :: proc(values: []string) -> Component_Value {
	return Component_Value{type = .String_List, string_list = values}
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

component_field_string_list :: proc(name, display: string, default: []string) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .String_List,
		default_value = component_value_string_list(default),
	}
}

component_field_asset :: proc(
	name, display: string,
	default := "",
	asset_type := Asset_Type.Model,
) -> Component_Field_Desc {
	return Component_Field_Desc{
		name = name,
		display_name = display,
		type = .Asset,
		default_value = component_value_asset(default, asset_type),
	}
}

@(private = "file")
component_string_list_clone :: proc(src: []string, allocator: runtime.Allocator) -> []string {
	if len(src) == 0 do return nil
	out := make([]string, len(src), allocator)
	for s, i in src do out[i] = strings.clone(s, allocator)
	return out
}

component_value_clone :: proc(v: Component_Value, allocator := context.allocator) -> Component_Value {
	out := v
	out.string_value = len(v.string_value) > 0 ? strings.clone(v.string_value, allocator) : ""
	out.string_list = component_string_list_clone(v.string_list, allocator)
	return out
}

component_value_destroy :: proc(v: ^Component_Value, allocator: runtime.Allocator) {
	if v == nil do return
	if len(v.string_value) > 0 {
		delete(v.string_value, allocator)
		v.string_value = ""
	}
	if len(v.string_list) > 0 {
		for s in v.string_list do delete(s, allocator)
		delete(v.string_list, allocator)
		v.string_list = nil
	}
}

component_field_value_clone :: proc(v: Component_Field_Value, allocator := context.allocator) -> Component_Field_Value {
	out := v
	out.name = len(v.name) > 0 ? strings.clone(v.name, allocator) : ""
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

component_field_values_find :: proc(
	values: []Component_Field_Value,
	name: string,
) -> (Component_Field_Value, bool) {
	for v in values {
		if v.name == name do return v, true
	}
	return {}, false
}
