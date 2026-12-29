// Project/demo_input.odin
//
// Gameplay action/context registration through the Core input SDK. The
// "Gameplay" context is pushed only while the local controller possesses a
// character, so controls do nothing when unpossessed. Bindings are tracked so
// the controls panel can display and rebind them.

package demo

import "core:fmt"
import Core "../../Engine/src/Core"

DEMO_INPUT_PLAYER :: u32(0)
DEMO_INPUT_CONTEXT_NAME :: "Gameplay"
DEMO_INPUT_CONTEXT_PRIORITY :: i32(100)
DEMO_INPUT_TRAVEL_CONTEXT_NAME :: "MapTravel"
DEMO_INPUT_TRAVEL_CONTEXT_PRIORITY :: i32(0)

Demo_Input_Binding :: struct {
	action:   string,
	scancode: u32,
	travel:   bool,
}

@(private = "file")
DEMO_INPUT_DEFAULT_BINDINGS := [?]Demo_Input_Binding {
	{"Move.Forward", u32(Core.Input_Key.W), false},
	{"Move.Back", u32(Core.Input_Key.S), false},
	{"Move.Left", u32(Core.Input_Key.A), false},
	{"Move.Right", u32(Core.Input_Key.D), false},
	{"Jump", u32(Core.Input_Key.Space), false},
	{"Player.NextCharacter", u32(Core.Input_Key.Y), false},
	{"Player.ToggleOrientation", u32(Core.Input_Key.LeftControl), false},
	{"Player.ToggleFreeLook", u32(Core.Input_Key.LeftAlt), false},
	{"Camera.NextView", u32(Core.Input_Key.Tab), false},
	{"Player.ToggleNVG", u32(Core.Input_Key.N), false},
	{"Player.ToggleGammaGuard", u32(Core.Input_Key.G), false},
	{"Player.CycleNVGTube", u32(Core.Input_Key.V), false},
	{"Player.CycleNVGPreset", u32(Core.Input_Key.T), false},
	{"Player.ToggleThermalPolarity", u32(Core.Input_Key.P), false},
	{"Player.ToggleScope", u32(Core.Input_Key.Z), false},
	{"Player.NVGGainDown", u32(Core.Input_Key.LeftBracket), false},
	{"Player.NVGGainUp", u32(Core.Input_Key.RightBracket), false},
	{"Player.NVGFocusDown", u32(Core.Input_Key.Comma), false},
	{"Player.NVGFocusUp", u32(Core.Input_Key.Period), false},
	{"Map.TravelCCdemo", u32(Core.Input_Key.F5), true},
	{"Map.TravelTerrainTest", u32(Core.Input_Key.F6), true},
	{"Map.TravelStress", u32(Core.Input_Key.F7), true},
}

DEMO_INPUT_BINDABLE_ACTIONS :: []string {
	"Move.Forward",
	"Move.Back",
	"Move.Left",
	"Move.Right",
	"Jump",
	"Player.NextCharacter",
	"Player.ToggleOrientation",
	"Player.ToggleFreeLook",
	"Camera.NextView",
	"Player.ToggleNVG",
	"Player.ToggleGammaGuard",
	"Player.CycleNVGTube",
	"Player.CycleNVGPreset",
	"Player.ToggleThermalPolarity",
	"Player.ToggleScope",
	"Player.NVGGainDown",
	"Player.NVGGainUp",
	"Player.NVGFocusDown",
	"Player.NVGFocusUp",
	"Map.TravelCCdemo",
	"Map.TravelTerrainTest",
	"Map.TravelStress",
}

Demo_Input_State :: struct {
	initialized:    bool,
	context_handle: Core.Input_Context_Handle,
	active:         bool,
	travel_context: Core.Input_Context_Handle,
	travel_active:  bool,
	bindings:       [dynamic]Demo_Input_Binding,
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

@(private = "file")
demo_input_record_binding :: proc(action: string, scancode: u32, travel: bool) {
	st := &PROJECT_DEMO_INPUT
	for &b in st.bindings {
		if b.action == action {
			b.scancode = scancode
			b.travel = travel
			return
		}
	}
	append(&st.bindings, Demo_Input_Binding{action = action, scancode = scancode, travel = travel})
}

project_demo_input_init :: proc() {
	st := &PROJECT_DEMO_INPUT
	if st.initialized do return
	st.initialized = true
	st.active = false
	st.context_handle = Core.INPUT_CONTEXT_HANDLE_INVALID
	st.bindings = make([dynamic]Demo_Input_Binding, 0, len(DEMO_INPUT_DEFAULT_BINDINGS), context.allocator)

	demo_input_register_action("Move.Forward", .Bool)
	demo_input_register_action("Move.Back", .Bool)
	demo_input_register_action("Move.Left", .Bool)
	demo_input_register_action("Move.Right", .Bool)
	demo_input_register_action("Jump", .Bool)
	demo_input_register_action("Player.NextCharacter", .Bool)
	demo_input_register_action("Player.ToggleOrientation", .Bool)
	demo_input_register_action("Player.ToggleFreeLook", .Bool)
	demo_input_register_action("Camera.NextView", .Bool)
	demo_input_register_action("Player.ToggleNVG", .Bool)
	demo_input_register_action("Player.ToggleGammaGuard", .Bool)
	demo_input_register_action("Player.CycleNVGTube", .Bool)
	demo_input_register_action("Player.CycleNVGPreset", .Bool)
	demo_input_register_action("Player.ToggleThermalPolarity", .Bool)
	demo_input_register_action("Player.ToggleScope", .Bool)
	demo_input_register_action("Player.NVGGainDown", .Bool)
	demo_input_register_action("Player.NVGGainUp", .Bool)
	demo_input_register_action("Player.NVGFocusDown", .Bool)
	demo_input_register_action("Player.NVGFocusUp", .Bool)
	demo_input_register_action("Camera.Orbit", .Bool)
	demo_input_register_action("Camera.Zoom", .Float)
	demo_input_register_action("Camera.Look", .Vec2)
	demo_input_register_action("Map.TravelCCdemo", .Bool)
	demo_input_register_action("Map.TravelTerrainTest", .Bool)
	demo_input_register_action("Map.TravelStress", .Bool)

	ctx := Core.engine_input_context_register(Core.Input_Context_Desc{
		name     = DEMO_INPUT_CONTEXT_NAME,
		priority = DEMO_INPUT_CONTEXT_PRIORITY,
	})
	if ctx == Core.INPUT_CONTEXT_HANDLE_INVALID do return

	travel := Core.engine_input_context_register(Core.Input_Context_Desc{
		name     = DEMO_INPUT_TRAVEL_CONTEXT_NAME,
		priority = DEMO_INPUT_TRAVEL_CONTEXT_PRIORITY,
	})

	for b in DEMO_INPUT_DEFAULT_BINDINGS {
		target := b.travel ? travel : ctx
		if target != Core.INPUT_CONTEXT_HANDLE_INVALID {
			_ = Core.engine_input_context_bind_key(target, b.action, b.scancode)
		}
		demo_input_record_binding(b.action, b.scancode, b.travel)
	}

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
	if travel != Core.INPUT_CONTEXT_HANDLE_INVALID {
		st.travel_context = travel
		if Core.engine_input_context_push(DEMO_INPUT_PLAYER, travel) {
			st.travel_active = true
		}
	}
}

project_demo_input_binding :: proc(action: string) -> (scancode: u32, ok: bool) {
	st := &PROJECT_DEMO_INPUT
	for b in st.bindings {
		if b.action == action do return b.scancode, true
	}
	return 0, false
}

project_demo_input_rebind :: proc(action: string, scancode: u32) -> bool {
	st := &PROJECT_DEMO_INPUT
	if !st.initialized || len(action) == 0 do return false
	travel := false
	for b in st.bindings {
		if b.action == action {
			travel = b.travel
			break
		}
	}
	ctx := travel ? st.travel_context : st.context_handle
	if ctx == Core.INPUT_CONTEXT_HANDLE_INVALID do return false
	if !Core.engine_input_action_rebind(ctx, action, scancode) do return false
	demo_input_record_binding(action, scancode, travel)
	return true
}

@(private = "file")
DEMO_INPUT_KEY_LETTERS := [26]string{
	"A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
	"N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
}
@(private = "file")
DEMO_INPUT_KEY_DIGITS := [10]string{"1", "2", "3", "4", "5", "6", "7", "8", "9", "0"}

project_input_key_name :: proc(scancode: u32) -> string {
	switch scancode {
	case u32(Core.Input_Key.A): return "A"
	case u32(Core.Input_Key.D): return "D"
	case u32(Core.Input_Key.E): return "E"
	case u32(Core.Input_Key.Q): return "Q"
	case u32(Core.Input_Key.S): return "S"
	case u32(Core.Input_Key.W): return "W"
	case u32(Core.Input_Key.Y): return "Y"
	case u32(Core.Input_Key.L): return "L"
	case u32(Core.Input_Key.R): return "R"
	case u32(Core.Input_Key.Escape): return "Escape"
	case u32(Core.Input_Key.Tab): return "Tab"
	case u32(Core.Input_Key.Space): return "Space"
	case u32(Core.Input_Key.Right): return "Right"
	case u32(Core.Input_Key.Left): return "Left"
	case u32(Core.Input_Key.Down): return "Down"
	case u32(Core.Input_Key.Up): return "Up"
	case u32(Core.Input_Key.F1): return "F1"
	case u32(Core.Input_Key.F2): return "F2"
	case u32(Core.Input_Key.F3): return "F3"
	case u32(Core.Input_Key.F4): return "F4"
	case u32(Core.Input_Key.F5): return "F5"
	case u32(Core.Input_Key.F6): return "F6"
	case u32(Core.Input_Key.F7): return "F7"
	case u32(Core.Input_Key.F8): return "F8"
	case u32(Core.Input_Key.F9): return "F9"
	case u32(Core.Input_Key.F10): return "F10"
	case u32(Core.Input_Key.F11): return "F11"
	case u32(Core.Input_Key.F12): return "F12"
	case u32(Core.Input_Key.LeftControl): return "Left Control"
	case u32(Core.Input_Key.LeftShift): return "Left Shift"
	case u32(Core.Input_Key.LeftAlt): return "Left Alt"
	case u32(Core.Input_Key.LeftBracket): return "["
	case u32(Core.Input_Key.RightBracket): return "]"
	case u32(Core.Input_Key.Comma): return "<"
	case u32(Core.Input_Key.Period): return ">"
	case 0: return "-"
	}
	if scancode >= 4 && scancode <= 29 do return DEMO_INPUT_KEY_LETTERS[scancode - 4]
	if scancode >= 30 && scancode <= 39 do return DEMO_INPUT_KEY_DIGITS[scancode - 30]
	return fmt.tprintf("Key %d", scancode)
}

project_demo_input_action_label :: proc(action: string) -> string {
	switch action {
	case "Move.Forward": return "Move Forward"
	case "Move.Back": return "Move Back"
	case "Move.Left": return "Move Left"
	case "Move.Right": return "Move Right"
	case "Jump": return "Jump"
	case "Player.NextCharacter": return "Next Character"
	case "Player.ToggleOrientation": return "Toggle Strafe Mode"
	case "Player.ToggleFreeLook": return "Hold Free-look (First Person)"
	case "Camera.NextView": return "Next Camera"
	case "Player.ToggleNVG": return "Toggle NVG Overlay"
	case "Player.ToggleGammaGuard": return "Toggle Gamma Guard"
	case "Player.CycleNVGTube": return "Cycle NVG Tube"
	case "Player.CycleNVGPreset": return "Cycle NVG Preset"
	case "Player.ToggleThermalPolarity": return "Toggle Thermal Polarity"
	case "Player.ToggleScope": return "Toggle Scope"
	case "Player.NVGGainDown": return "NVG Gain Down"
	case "Player.NVGGainUp": return "NVG Gain Up"
	case "Player.NVGFocusDown": return "Focus Down"
	case "Player.NVGFocusUp": return "Focus Up"
	case "Map.TravelCCdemo": return "Travel: CCdemo"
	case "Map.TravelTerrainTest": return "Travel: Terrain Test"
	case "Map.TravelStress": return "Travel: Stress Field"
	}
	return action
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
	delete(st.bindings)
	st^ = Demo_Input_State{
		context_handle = Core.INPUT_CONTEXT_HANDLE_INVALID,
		travel_context = Core.INPUT_CONTEXT_HANDLE_INVALID,
	}
}
