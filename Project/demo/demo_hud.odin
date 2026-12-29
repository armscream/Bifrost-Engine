// Project/demo_hud.odin
//
// Game-only control tips HUD. The layer is map-scoped to Ccdemo and the text is
// queued only while the local controller possesses a character in that map.
package demo

import Core "../../Engine/src/Core"
import mth "../../Engine/src/Core/BF_Math"

DEMO_HUD_HINT :: "WASD Move  •  SPACE Jump  •  CTRL Strafe Mode  •  ALT Hold Free-look  •  TAB Camera  •  Y Character  •  N NVG / Z Scope / G Guard / T Preset / V Tube / P Polarity / [ ] Gain / < > Focus  •  ESC Menu  •  MMB Orbit / Wheel Zoom (Third Person)  •  Mouse Look (First Person)"
DEMO_HEALTH_BAR_WIDTH :: f32(60)
DEMO_HEALTH_BAR_HEIGHT :: f32(8)
DEMO_HEALTH_BAR_HEAD_OFFSET :: f32(2.05)
DEMO_HEALTH_RATIO :: f32(1.0)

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
	include := [2]string{"CCdemo", "StressField"}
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

project_demo_hud_world_to_screen :: proc(
	view_proj: mth.Mat4,
	world: [3]f32,
	vw, vh: f32,
) -> (screen: [2]f32, ok: bool) {
	ndc, w := mth.mat4_project_point(view_proj, world)
	if w <= 0 || ndc[2] < 0 || ndc[2] > 1 do return {}, false
	return {
		(ndc[0] * 0.5 + 0.5) * vw,
		(0.5 - ndc[1] * 0.5) * vh,
	}, true
}

@(private = "file")
project_demo_hud_draw_health_bars :: proc(layer: Core.HUD_Layer_Handle, vw, vh: f32) {
	if !PROJECT_DEMO_OPTIONS.show_health_bars do return
	view_proj_arr: [16]f32
	if !Core.engine_renderer_view_projection(&view_proj_arr) do return
	view_proj := mth.Mat4(view_proj_arr)

	entities: [128]Core.Entity_Handle
	total := Core.engine_ecs_archetype_query("human-character", entities[:])
	count := min(int(total), len(entities))
	for i in 0 ..< count {
		entity := entities[i]
		if !Core.engine_ecs_entity_is_alive(entity) do continue
		if Core.engine_controller_is_possessed(entity) do continue
		transform: Core.Map_DB_Transform
		if !Core.engine_ecs_get_transform(entity, &transform) do continue
		world := [3]f32 {
			transform.position[0],
			transform.position[1] + DEMO_HEALTH_BAR_HEAD_OFFSET,
			transform.position[2],
		}
		screen, ok := project_demo_hud_world_to_screen(view_proj, world, vw, vh)
		if !ok do continue
		if screen[0] < -DEMO_HEALTH_BAR_WIDTH || screen[0] > vw + DEMO_HEALTH_BAR_WIDTH ||
		   screen[1] < -DEMO_HEALTH_BAR_HEIGHT || screen[1] > vh + DEMO_HEALTH_BAR_HEIGHT {
			continue
		}
		x := screen[0] - DEMO_HEALTH_BAR_WIDTH * 0.5
		y := screen[1] - DEMO_HEALTH_BAR_HEIGHT * 0.5
		_ = Core.engine_hud_rect(Core.HUD_Rect_Desc{
			anchor   = .Top_Left,
			position = {x - 1, y - 1},
			size     = {DEMO_HEALTH_BAR_WIDTH + 2, DEMO_HEALTH_BAR_HEIGHT + 2},
			colour   = {0.02, 0.02, 0.02, 0.85},
		}, layer)
		fill_w := (DEMO_HEALTH_BAR_WIDTH - 2) * clamp(DEMO_HEALTH_RATIO, 0, 1)
		_ = Core.engine_hud_rect(Core.HUD_Rect_Desc{
			anchor   = .Top_Left,
			position = {x + 1, y + 1},
			size     = {fill_w, DEMO_HEALTH_BAR_HEIGHT - 2},
			colour   = {0.22, 0.82, 0.28, 0.95},
		}, layer)
	}
}

project_demo_hud_system :: proc(_raw: rawptr) {
	project_demo_hud_ensure_layer()
	st := &PROJECT_DEMO_HUD
	if st.layer == Core.HUD_LAYER_INVALID do return
	Core.engine_hud_clear(st.layer)
	if !project_demo_map_is_active() do return
	if PROJECT_MAIN_MENU.active do return
	if PROJECT_GAME_MENU.active do return

	vw, vh := f32(800), f32(600)
	if w, h, ok := Core.engine_hud_window_size(); ok {
		vw = w
		vh = h
	} else {
		stats: Core.Renderer_Stats
		if Core.engine_renderer_stats(&stats) && stats.viewport_w > 0 && stats.viewport_h > 0 {
			vw = stats.viewport_w
			vh = stats.viewport_h
		}
	}
	project_demo_hud_draw_health_bars(st.layer, vw, vh)

	if !project_demo_controls_allowed() do return
	if !PROJECT_DEMO_OPTIONS.show_controls_hint do return
	_ = Core.engine_hud_text(Core.HUD_Text_Desc{
		text     = DEMO_HUD_HINT,
		anchor   = .Bottom_Center,
		position = {0, -24},
		size     = 14,
		colour   = {0.95, 0.95, 0.95, 1.0},
	}, st.layer)
}
