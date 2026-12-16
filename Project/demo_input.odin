// Project/demo_input.odin
//
// Gameplay action/context registration through the Core input SDK. The
// "Gameplay" context is pushed only while the local controller possesses a
// character, so controls do nothing when unpossessed.
package Project

import Core "../Engine/src/Core"

DEMO_INPUT_PLAYER :: u32(0)
DEMO_INPUT_CONTEXT_NAME :: "Gameplay"
DEMO_INPUT_CONTEXT_PRIORITY :: i32(100)
DEMO_INPUT_TRAVEL_CONTEXT_NAME :: "MapTravel"
DEMO_INPUT_TRAVEL_CONTEXT_PRIORITY :: i32(0)

Demo_Input_State :: struct {
	initialized:         bool,
	context_handle:      Core.Input_Context_Handle,
	active:              bool,
	travel_context:      Core.Input_Context_Handle,
	travel_active:       bool,
}

PROJECT_DEMO_INPUT := Demo_Input_State{
	context_handle = Core.INPUT_CONTEXT_HANDLE_INVALID,
	travel_context = Core.INPUT_CONTEXT_HANDLE_INVALID,
}

@(private = "file")
demo_input_register_action :: proc(name: string, value_type: Core.Input_Value_Type) {
	if Core.engine_input_action_exists(name) do return
	_ = Core.engine_input_action_register(Core.Input_Action_Desc{
		name       = name,
		value_type = value_type,
	})
}

project_demo_input_init :: proc() {
	st := &PROJECT_DEMO_INPUT
	if st.initialized do return
	st.initialized = true
	st.active = false
	st.context_handle = Core.INPUT_CONTEXT_HANDLE_INVALID

	demo_input_register_action("Move.Forward", .Bool)
	demo_input_register_action("Move.Back", .Bool)
	demo_input_register_action("Move.Left", .Bool)
	demo_input_register_action("Move.Right", .Bool)
	demo_input_register_action("Player.NextCharacter", .Bool)
	demo_input_register_action("Camera.NextView", .Bool)
	demo_input_register_action("Camera.Orbit", .Bool)
	demo_input_register_action("Camera.Zoom", .Float)
	demo_input_register_action("Camera.Look", .Vec2)
	demo_input_register_action("Map.TravelCCdemo", .Bool)
	demo_input_register_action("Map.TravelTerrainTest", .Bool)

	ctx := Core.engine_input_context_register(Core.Input_Context_Desc{
		name     = DEMO_INPUT_CONTEXT_NAME,
		priority = DEMO_INPUT_CONTEXT_PRIORITY,
	})
	if ctx == Core.INPUT_CONTEXT_HANDLE_INVALID do return

	_ = Core.engine_input_context_bind_key(ctx, "Move.Forward", u32(Core.Input_Key.W))
	_ = Core.engine_input_context_bind_key(ctx, "Move.Back", u32(Core.Input_Key.S))
	_ = Core.engine_input_context_bind_key(ctx, "Move.Left", u32(Core.Input_Key.A))
	_ = Core.engine_input_context_bind_key(ctx, "Move.Right", u32(Core.Input_Key.D))
	_ = Core.engine_input_context_bind_key(ctx, "Player.NextCharacter", u32(Core.Input_Key.Y))
	_ = Core.engine_input_context_bind_key(ctx, "Camera.NextView", u32(Core.Input_Key.Tab))
	_ = Core.engine_input_context_bind_mouse_button(ctx, "Camera.Orbit", 1)
	_ = Core.engine_input_context_bind_mouse_wheel(ctx, "Camera.Zoom", 0)
	_ = Core.engine_input_context_bind(
		ctx,
		"Camera.Look",
		Core.Input_Binding{source = .Mouse_Delta, id = 0},
	)
	st.context_handle = ctx

	// QA travel keys stay active without possession so a map swap away from
	// Ccdemo can be reversed.
	travel := Core.engine_input_context_register(Core.Input_Context_Desc{
		name     = DEMO_INPUT_TRAVEL_CONTEXT_NAME,
		priority = DEMO_INPUT_TRAVEL_CONTEXT_PRIORITY,
	})
	if travel != Core.INPUT_CONTEXT_HANDLE_INVALID {
		_ = Core.engine_input_context_bind_key(travel, "Map.TravelCCdemo", u32(Core.Input_Key.F5))
		_ = Core.engine_input_context_bind_key(travel, "Map.TravelTerrainTest", u32(Core.Input_Key.F6))
		st.travel_context = travel
		if Core.engine_input_context_push(DEMO_INPUT_PLAYER, travel) {
			st.travel_active = true
		}
	}
}

project_demo_input_activate :: proc() {
	st := &PROJECT_DEMO_INPUT
	if !st.initialized || st.active do return
	if st.context_handle == Core.INPUT_CONTEXT_HANDLE_INVALID do return
	if Core.engine_input_context_push(DEMO_INPUT_PLAYER, st.context_handle) {
		st.active = true
	}
}

project_demo_input_deactivate :: proc() {
	st := &PROJECT_DEMO_INPUT
	if !st.initialized || !st.active do return
	_ = Core.engine_input_context_pop(DEMO_INPUT_PLAYER, st.context_handle)
	st.active = false
}

project_demo_input_shutdown :: proc() {
	st := &PROJECT_DEMO_INPUT
	if !st.initialized do return
	project_demo_input_deactivate()
	if st.travel_context != Core.INPUT_CONTEXT_HANDLE_INVALID {
		if st.travel_active {
			_ = Core.engine_input_context_pop(DEMO_INPUT_PLAYER, st.travel_context)
		}
		Core.engine_input_context_destroy(st.travel_context)
	}
	if st.context_handle != Core.INPUT_CONTEXT_HANDLE_INVALID {
		Core.engine_input_context_destroy(st.context_handle)
	}
	st^ = Demo_Input_State{
		context_handle = Core.INPUT_CONTEXT_HANDLE_INVALID,
		travel_context = Core.INPUT_CONTEXT_HANDLE_INVALID,
	}
}
