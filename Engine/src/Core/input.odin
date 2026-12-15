// Engine/src/Core/input.odin
//
// Core SDK input surface: typed actions, mapping contexts, bindings, modifiers
// and triggers. Game code uses these types/procedures only; BF_Input owns the
// runtime implementation behind Input_Service_ABI.

package Core

import mth "BF_Math"

Input_Value_Type :: enum u8 {
	Bool,
	Float,
	Vec2,
	Vec3,
}

Input_Action_Value :: struct {
	using _: struct {
		bool_value: bool,
		float_value: f32,
		vec2_value:  mth.Vec2,
		vec3_value:  mth.Vec3,
	},
}

Input_Raw_Source :: enum u8 {
	Keyboard_Key,
	Mouse_Button,
	Mouse_Axis,
	Mouse_Delta,
	Mouse_Wheel,
	Gamepad_Button,
	Gamepad_Axis,
	Gamepad_Trigger,
	Touch_Finger,
	Custom,
}

Input_Binding :: struct {
	source: Input_Raw_Source,
	// Keyboard_Key: SDL scancode. Mouse_Button: 0-based button (0 left,
	// 1 middle, 2 right). Mouse_Axis: 0..1. Mouse_Wheel: 0 vertical,
	// 1 horizontal.
	id:     u32,
	invert: bool,
}

Input_Modifier_Kind :: enum u8 {
	Negate,
	DeadZone,
	Scalar,
	Swizzle_Vec2,
	Clamp,
	Custom,
}

Input_Modifier :: struct {
	kind:   Input_Modifier_Kind,
	float0: f32,
	float1: f32,
	float2: f32,
	uint0:  u32,
	custom: proc(raw: Input_Action_Value, ctx: rawptr) -> Input_Action_Value,
}

Input_Trigger_Kind :: enum u8 {
	Down,
	Up,
	Hold,
	Tap,
	Pulse,
	Pressed,
	Released,
	Custom,
}

Input_Trigger_State :: struct {
	held_for:         f32,
	time_since_pulse: f32,
	was_held_last:    bool,
}

Input_Trigger_Result :: enum u8 {
	None,
	Triggered,
	Ongoing,
	Completed,
}

Input_Trigger :: struct {
	kind:      Input_Trigger_Kind,
	threshold: f32,
	interval:  f32,
	custom:    proc(state: ^Input_Trigger_State, dt: f32) -> Input_Trigger_Result,
}

Input_Action_Desc :: struct {
	name:          string,
	value_type:    Input_Value_Type,
	default_value: Input_Action_Value,
}

Input_Mapping_Desc :: struct {
	action:    string,
	binding:   Input_Binding,
	modifiers: []Input_Modifier,
	triggers:  []Input_Trigger,
}

Input_Context_Desc :: struct {
	name:     string,
	priority: i32,
}

Input_Context_Handle :: distinct u64
INPUT_CONTEXT_HANDLE_INVALID :: Input_Context_Handle(0)

engine_input_binding_key :: proc(scancode: u32) -> Input_Binding {
	return Input_Binding{source = .Keyboard_Key, id = scancode}
}

engine_input_binding_mouse_button :: proc(button: u32) -> Input_Binding {
	return Input_Binding{source = .Mouse_Button, id = button}
}

engine_input_binding_mouse_axis :: proc(axis: u32, invert: bool = false) -> Input_Binding {
	return Input_Binding{source = .Mouse_Axis, id = axis, invert = invert}
}

engine_input_binding_mouse_wheel :: proc(axis: u32 = 0, invert: bool = false) -> Input_Binding {
	return Input_Binding{source = .Mouse_Wheel, id = axis, invert = invert}
}

//* ACTION REGISTRATION / QUERIES

engine_input_action_register :: proc(desc: Input_Action_Desc) -> bool {
	svc := input_service()
	if svc == nil || svc.action_register == nil do return false
	d := desc
	return svc.action_register(&d)
}

engine_input_action_exists :: proc(name: string) -> bool {
	svc := input_service()
	if svc == nil || svc.action_exists == nil do return false
	return svc.action_exists(name)
}

engine_input_action_value :: proc(player_index: u32, action: string) -> Input_Action_Value {
	svc := input_service()
	if svc == nil || svc.action_value == nil do return {}
	return svc.action_value(player_index, action)
}

engine_input_action_bool :: proc(player_index: u32, action: string) -> bool {
	return engine_input_action_value(player_index, action).bool_value
}

engine_input_action_float :: proc(player_index: u32, action: string) -> f32 {
	return engine_input_action_value(player_index, action).float_value
}

engine_input_action_vec2 :: proc(player_index: u32, action: string) -> mth.Vec2 {
	return engine_input_action_value(player_index, action).vec2_value
}

engine_input_action_vec3 :: proc(player_index: u32, action: string) -> mth.Vec3 {
	return engine_input_action_value(player_index, action).vec3_value
}

engine_input_action_triggered :: proc(player_index: u32, action: string) -> bool {
	svc := input_service()
	if svc == nil || svc.action_triggered == nil do return false
	return svc.action_triggered(player_index, action)
}

engine_input_action_held_for :: proc(player_index: u32, action: string) -> f32 {
	svc := input_service()
	if svc == nil || svc.action_held_for == nil do return 0
	return svc.action_held_for(player_index, action)
}

//* CONTEXT LIFECYCLE

engine_input_context_register :: proc(desc: Input_Context_Desc) -> Input_Context_Handle {
	svc := input_service()
	if svc == nil || svc.context_register == nil do return INPUT_CONTEXT_HANDLE_INVALID
	d := desc
	return svc.context_register(&d)
}

engine_input_context_destroy :: proc(handle: Input_Context_Handle) {
	svc := input_service()
	if svc == nil || svc.context_destroy == nil do return
	svc.context_destroy(handle)
}

engine_input_context_set_priority :: proc(handle: Input_Context_Handle, priority: i32) -> bool {
	svc := input_service()
	if svc == nil || svc.context_set_priority == nil do return false
	return svc.context_set_priority(handle, priority)
}

engine_input_context_push :: proc(player_index: u32, handle: Input_Context_Handle) -> bool {
	svc := input_service()
	if svc == nil || svc.context_push == nil do return false
	return svc.context_push(player_index, handle)
}

engine_input_context_pop :: proc(player_index: u32, handle: Input_Context_Handle) -> bool {
	svc := input_service()
	if svc == nil || svc.context_pop == nil do return false
	return svc.context_pop(player_index, handle)
}

engine_input_context_active :: proc(player_index: u32, handle: Input_Context_Handle) -> bool {
	svc := input_service()
	if svc == nil || svc.context_active == nil do return false
	return svc.context_active(player_index, handle)
}

// engine_input_context_ensure registers a context by name if needed and makes
// it active for the player. Used by engine-owned contexts (Engine.Camera,
// Engine.DebugView) and convenient for code that just needs a named context.
engine_input_context_ensure :: proc(
	name: string,
	priority: i32 = 0,
	player_index: u32 = 0,
) -> Input_Context_Handle {
	handle := engine_input_context_register(Input_Context_Desc{name = name, priority = priority})
	if handle == INPUT_CONTEXT_HANDLE_INVALID do return handle
	if !engine_input_context_push(player_index, handle) {
		return INPUT_CONTEXT_HANDLE_INVALID
	}
	return handle
}

//* BINDING / REBINDING

engine_input_context_bind :: proc(
	ctx: Input_Context_Handle,
	action: string,
	binding: Input_Binding,
	modifiers: []Input_Modifier = nil,
	triggers: []Input_Trigger = nil,
) -> bool {
	svc := input_service()
	if svc == nil || svc.context_bind == nil do return false
	mapping := Input_Mapping_Desc {
		action    = action,
		binding   = binding,
		modifiers = modifiers,
		triggers  = triggers,
	}
	return svc.context_bind(ctx, &mapping)
}

engine_input_context_unbind :: proc(
	ctx: Input_Context_Handle,
	action: string,
	binding: Input_Binding,
) -> bool {
	svc := input_service()
	if svc == nil || svc.context_unbind == nil do return false
	return svc.context_unbind(ctx, action, binding)
}

engine_input_context_rebind :: proc(
	ctx: Input_Context_Handle,
	action: string,
	old_binding: Input_Binding,
	new_binding: Input_Binding,
) -> bool {
	svc := input_service()
	if svc == nil || svc.context_rebind == nil do return false
	return svc.context_rebind(ctx, action, old_binding, new_binding)
}

// engine_input_action_rebind creates the action if needed and repoints its
// single key binding (the common single-key rebinding case).
engine_input_action_rebind :: proc(
	ctx: Input_Context_Handle,
	action: string,
	scancode: u32,
) -> bool {
	svc := input_service()
	if svc == nil || svc.action_rebind == nil do return false
	return svc.action_rebind(ctx, action, scancode)
}

engine_input_context_bind_key :: proc(
	ctx: Input_Context_Handle,
	action: string,
	scancode: u32,
	triggers: []Input_Trigger = nil,
) -> bool {
	fallback := [1]Input_Trigger{Input_Trigger{kind = .Pressed}}
	use_triggers := triggers
	if len(use_triggers) == 0 do use_triggers = fallback[:]
	return engine_input_context_bind(
		ctx,
		action,
		engine_input_binding_key(scancode),
		nil,
		use_triggers,
	)
}

engine_input_context_bind_mouse_button :: proc(
	ctx: Input_Context_Handle,
	action: string,
	button: u32,
	triggers: []Input_Trigger = nil,
) -> bool {
	fallback := [1]Input_Trigger{Input_Trigger{kind = .Pressed}}
	use_triggers := triggers
	if len(use_triggers) == 0 do use_triggers = fallback[:]
	return engine_input_context_bind(
		ctx,
		action,
		engine_input_binding_mouse_button(button),
		nil,
		use_triggers,
	)
}

engine_input_context_bind_mouse_axis :: proc(
	ctx: Input_Context_Handle,
	action: string,
	axis: u32,
	invert: bool = false,
	triggers: []Input_Trigger = nil,
) -> bool {
	fallback := [1]Input_Trigger{Input_Trigger{kind = .Pressed}}
	use_triggers := triggers
	if len(use_triggers) == 0 do use_triggers = fallback[:]
	return engine_input_context_bind(
		ctx,
		action,
		engine_input_binding_mouse_axis(axis, invert),
		nil,
		use_triggers,
	)
}

engine_input_context_bind_mouse_wheel :: proc(
	ctx: Input_Context_Handle,
	action: string,
	axis: u32 = 0,
	invert: bool = false,
	triggers: []Input_Trigger = nil,
) -> bool {
	fallback := [1]Input_Trigger{Input_Trigger{kind = .Pressed}}
	use_triggers := triggers
	if len(use_triggers) == 0 do use_triggers = fallback[:]
	return engine_input_context_bind(
		ctx,
		action,
		engine_input_binding_mouse_wheel(axis, invert),
		nil,
		use_triggers,
	)
}

//* RAW MOUSE

engine_input_mouse_wheel :: proc() -> (x, y: f32) {
	svc := input_service()
	if svc == nil || svc.mouse_wheel == nil do return 0, 0
	return svc.mouse_wheel()
}
