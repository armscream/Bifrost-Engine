// Project/demo_hud.odin
//
// Game-only control tips HUD. The layer is map-scoped to Ccdemo and the text is
// queued only while the local controller possesses a character in that map.
package Project

import Core "../Engine/src/Core"

DEMO_HUD_HINT :: "WASD Move  •  TAB Camera  •  Y Character  •  MMB Orbit / Wheel Zoom (Third Person)  •  Mouse Look (First Person)"

Demo_Hud_State :: struct {
	initialized: bool,
	layer:       Core.HUD_Layer_Handle,
}

PROJECT_DEMO_HUD := Demo_Hud_State{
	layer = Core.HUD_LAYER_INVALID,
}

@(private = "file")
project_demo_hud_ensure_layer :: proc() {
	st := &PROJECT_DEMO_HUD
	if st.layer != Core.HUD_LAYER_INVALID do return
	if !Core.engine_hud_available() do return
	include := [1]string{"CCdemo"}
	st.layer = Core.engine_hud_layer_register(Core.HUD_Layer_Desc{
		name              = "CCdemo.Controls",
		map_scope_include = include[:],
	})
}

project_demo_hud_init :: proc() {
	st := &PROJECT_DEMO_HUD
	if st.initialized do return
	st.initialized = true
	st.layer = Core.HUD_LAYER_INVALID
	project_demo_hud_ensure_layer()
}

project_demo_hud_clear :: proc() {
	st := &PROJECT_DEMO_HUD
	if st.layer != Core.HUD_LAYER_INVALID {
		Core.engine_hud_clear(st.layer)
	}
}

project_demo_hud_shutdown :: proc() {
	st := &PROJECT_DEMO_HUD
	if !st.initialized do return
	if st.layer != Core.HUD_LAYER_INVALID {
		Core.engine_hud_layer_unregister(st.layer)
	}
	st^ = Demo_Hud_State{layer = Core.HUD_LAYER_INVALID}
}

project_demo_hud_system :: proc(_raw: rawptr) {
	project_demo_hud_ensure_layer()
	st := &PROJECT_DEMO_HUD
	if st.layer == Core.HUD_LAYER_INVALID do return
	Core.engine_hud_clear(st.layer)
	if !Core.engine_map_is_active("CCdemo") do return
	if !project_demo_controls_allowed() do return
	_ = Core.engine_hud_text(Core.HUD_Text_Desc{
		text     = DEMO_HUD_HINT,
		anchor   = .Bottom_Center,
		position = {0, -24},
		size     = 14,
		colour   = {0.95, 0.95, 0.95, 1.0},
	}, st.layer)
}
