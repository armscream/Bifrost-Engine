// Engine/src/Core/sdk_input.odin
package Core

//* INPUT SERVICE (SDK mirror)
//
// BF_Input registers "Input.Game" with a minimal action-mapping surface.
// Applications bind SDL scancodes to named boolean actions and read them
// once per frame; no BF_Input types cross the SDK boundary.

INPUT_SERVICE_NAME :: "Input.Game"

Input_Key :: enum u32 {
	A          = 4,
	D          = 7,
	E          = 8,
	Q          = 20,
	S          = 22,
	W          = 26,
	Y          = 28,
	Escape     = 41,
	Tab        = 43,
	Space      = 44,
	Right      = 79,
	Left       = 80,
	Down       = 81,
	Up         = 82,
	F1         = 58,
	F2         = 59,
	F3         = 60,
	F4         = 61,
	F5         = 62,
	F6         = 63,
	F7         = 64,
	F8         = 65,
	F9         = 66,
	F10        = 67,
	F11        = 68,
	F12        = 69,
	LeftControl = 224,
	LeftShift   = 225,
	LeftAlt     = 226,
	LeftBracket = 47,
	RightBracket = 48,
	Comma       = 54,
	Period      = 55,
	// Letter keys the sample editor camera uses. Values are SDL scancodes.
	L          = 15,
	R          = 21,
	G          = 10,
	M          = 16,
	N          = 17,
	P          = 19,
	T          = 23,
	V          = 25,
	Z          = 29,
}

Input_Service_ABI :: struct {
	instance:    rawptr,
	bind_key:    proc(name: cstring, scancode: u32) -> bool,
	action_bool: proc(name: cstring) -> bool,
	// Mouse state for editor/camera controls. Buttons are 0-based
	// (0 = left, 1 = middle, 2 = right). The delta is accumulated per frame.
	mouse_button_down: proc(button: u32) -> bool,
	mouse_delta:       proc() -> (x, y: f32),
	set_mouse_capture: proc(enabled: bool) -> bool,
	mouse_captured:    proc() -> bool,
	// rebind_key creates an action if needed and repoints its key binding. It
	// lets an editor change a held-action binding (camera movement) at runtime,
	// which bind_key cannot do once the action exists.
	rebind_key: proc(name: cstring, scancode: u32) -> bool,

	// Stage-1 typed action / mapping-context SDK (append-only).
	action_register:       proc(desc: ^Input_Action_Desc) -> bool,
	action_exists:         proc(name: string) -> bool,
	context_register:      proc(desc: ^Input_Context_Desc) -> Input_Context_Handle,
	context_destroy:       proc(handle: Input_Context_Handle),
	context_set_priority:  proc(handle: Input_Context_Handle, priority: i32) -> bool,
	context_push:          proc(player_index: u32, handle: Input_Context_Handle) -> bool,
	context_pop:           proc(player_index: u32, handle: Input_Context_Handle) -> bool,
	context_active:        proc(player_index: u32, handle: Input_Context_Handle) -> bool,
	context_bind:          proc(ctx: Input_Context_Handle, mapping: ^Input_Mapping_Desc) -> bool,
	context_unbind:        proc(ctx: Input_Context_Handle, action: string, binding: Input_Binding) -> bool,
	context_rebind:        proc(ctx: Input_Context_Handle, action: string, old_binding: Input_Binding, new_binding: Input_Binding) -> bool,
	action_rebind:         proc(ctx: Input_Context_Handle, action: string, scancode: u32) -> bool,
	action_value:          proc(player_index: u32, action: string) -> Input_Action_Value,
	action_triggered:      proc(player_index: u32, action: string) -> bool,
	action_held_for:       proc(player_index: u32, action: string) -> f32,
	mouse_wheel:           proc() -> (x, y: f32),
	mouse_position:        proc() -> (x, y: f32),
	// Latest raw keyboard scancode pressed this frame (0 when none).
	latest_key_scancode:   proc() -> u32,
}

@(private)
input_service :: proc() -> ^Input_Service_ABI {
	return service_abi(INPUT_SERVICE_NAME, Input_Service_ABI)
}

engine_input_bind_key :: proc(name: cstring, scancode: u32) -> bool {
	svc := input_service()
	if svc == nil || svc.bind_key == nil do return false
	return svc.bind_key(name, scancode)
}

// engine_input_rebind_key creates the action if needed and repoints its key.
engine_input_rebind_key :: proc(name: cstring, scancode: u32) -> bool {
	svc := input_service()
	if svc == nil || svc.rebind_key == nil do return false
	return svc.rebind_key(name, scancode)
}

engine_input_bool :: proc(name: cstring) -> bool {
	svc := input_service()
	if svc == nil || svc.action_bool == nil do return false
	return svc.action_bool(name)
}

engine_input_mouse_button_down :: proc(button: u32) -> bool {
	svc := input_service()
	if svc == nil || svc.mouse_button_down == nil do return false
	return svc.mouse_button_down(button)
}

engine_input_mouse_delta :: proc() -> (x, y: f32) {
	svc := input_service()
	if svc == nil || svc.mouse_delta == nil do return 0, 0
	return svc.mouse_delta()
}

engine_input_set_mouse_capture :: proc(enabled: bool) -> bool {
	svc := input_service()
	if svc == nil || svc.set_mouse_capture == nil do return false
	return svc.set_mouse_capture(enabled)
}

engine_input_mouse_captured :: proc() -> bool {
	svc := input_service()
	if svc == nil || svc.mouse_captured == nil do return false
	return svc.mouse_captured()
}

engine_input_mouse_position :: proc() -> (x, y: f32) {
	svc := input_service()
	if svc == nil || svc.mouse_position == nil do return 0, 0
	return svc.mouse_position()
}

engine_input_latest_key_scancode :: proc() -> u32 {
	svc := input_service()
	if svc == nil || svc.latest_key_scancode == nil do return 0
	return svc.latest_key_scancode()
}
