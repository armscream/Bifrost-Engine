// Project/game_menu.odin
//
// In-game Escape toolbar: MAIN MENU (top left), CONTROLS | OPTIONS | GRAPHICS
// (center) and QUIT (top right), plus the shared settings panels below it.

package demo

import Core "../../Engine/src/Core"

Demo_Game_Menu_State :: struct {
	initialized:     bool,
	active:          bool,
	panel:           Demo_UI_Panel,
	layer:           Core.HUD_Layer_Handle,
	mouse_down_prev: bool,
	was_visible:     bool,
}

PROJECT_GAME_MENU := Demo_Game_Menu_State{
	layer = Core.HUD_LAYER_INVALID,
}

@(private = "file")
project_game_menu_ensure_layer :: proc() {
	st := &PROJECT_GAME_MENU
	if st.layer != Core.HUD_LAYER_INVALID do return
	if !Core.engine_hud_available() do return
	st.layer = Core.engine_hud_layer_register(Core.HUD_Layer_Desc{name = "Game.Menu"})
}

project_game_menu_init :: proc() {
	st := &PROJECT_GAME_MENU
	if st.initialized do return
	st.initialized = true
	st.layer = Core.HUD_LAYER_INVALID
	project_game_menu_ensure_layer()
}

project_game_menu_shutdown :: proc() {
	st := &PROJECT_GAME_MENU
	if !st.initialized do return
	if st.layer != Core.HUD_LAYER_INVALID {
		Core.engine_hud_layer_unregister(st.layer)
	}
	st^ = Demo_Game_Menu_State{layer = Core.HUD_LAYER_INVALID}
}

project_game_menu_open :: proc() {
	st := &PROJECT_GAME_MENU
	if st.active || PROJECT_MAIN_MENU.active do return
	st.active = true
	st.panel = .None
	st.mouse_down_prev = true
	project_menu_ui_cancel_rebind()
	_ = Core.engine_input_set_mouse_capture(false)
	project_demo_clear_movement_intent(PROJECT_DEMO_CONTROL.possessed)
	Core.engine_ui_set_game_capture(true)
}

project_game_menu_close :: proc() {
	st := &PROJECT_GAME_MENU
	if !st.active {
		project_menu_ui_cancel_rebind()
		return
	}
	st.active = false
	st.panel = .None
	project_menu_ui_cancel_rebind()
	Core.engine_ui_set_game_capture(PROJECT_MAIN_MENU.active)
}

// project_game_menu_tick_input runs in PreUpdate after BF_Input.Update so the
// Escape toggle gates gameplay movement on the same frame.
project_game_menu_tick_input :: proc() {
	st := &PROJECT_GAME_MENU
	if PROJECT_MAIN_MENU.active {
		if st.active do project_game_menu_close()
		Core.engine_ui_set_game_capture(true)
		return
	}
	if len(PROJECT_MENU_UI.rebind_action) > 0 do return
	if PROJECT_FRAME_KEY != u32(Core.Input_Key.Escape) do return
	if !st.active {
		project_game_menu_open()
	} else if st.panel != .None {
		project_menu_ui_cancel_rebind()
		st.panel = .None
	} else {
		project_game_menu_close()
	}
}

project_game_menu_tick :: proc() {
	st := &PROJECT_GAME_MENU
	if !st.initialized do return
	if !st.active || PROJECT_MAIN_MENU.active {
		if st.was_visible && st.layer != Core.HUD_LAYER_INVALID {
			Core.engine_hud_clear(st.layer)
		}
		st.was_visible = false
		return
	}
	project_game_menu_ensure_layer()
	if st.layer == Core.HUD_LAYER_INVALID do return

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
	mx, my := Core.engine_input_mouse_position()
	down := Core.engine_input_mouse_button_down(0)
	clicked := down && !st.mouse_down_prev
	st.mouse_down_prev = down

	if len(PROJECT_MENU_UI.rebind_action) > 0 {
		_ = project_menu_ui_handle_key(PROJECT_FRAME_KEY)
	}

	toolbar_h := f32(42)
	button_h := f32(28)
	button_y := (toolbar_h - button_h) * 0.5
	font_size := f32(13)
	pad_x := f32(10)

	main_label := "MAIN MENU"
	quit_label := "QUIT"
	main_rect := Demo_Menu_Rect{8, button_y, project_ui_text_width(main_label, font_size) + pad_x * 2, button_h}
	quit_w := project_ui_text_width(quit_label, font_size) + pad_x * 2
	quit_rect := Demo_Menu_Rect{vw - quit_w - 8, button_y, quit_w, button_h}

	panel_labels := [3]string{"CONTROLS", "OPTIONS", "GRAPHICS"}
	panel_kinds := [3]Demo_UI_Panel{.Controls, .Options, .Graphics}
	panel_rects: [3]Demo_Menu_Rect
	total_w := f32(0)
	for label, i in panel_labels {
		w := project_ui_text_width(label, font_size) + pad_x * 2
		panel_rects[i] = Demo_Menu_Rect{0, button_y, w, button_h}
		total_w += w
	}
	total_w += f32(5) * f32(len(panel_labels) - 1)
	cursor_x := (vw - total_w) * 0.5
	for i in 0 ..< len(panel_rects) {
		panel_rects[i].x = cursor_x
		cursor_x += panel_rects[i].w + 5
	}

	if clicked {
		if project_main_menu_rect_contains(main_rect, mx, my) {
			project_game_menu_close()
			if st.layer != Core.HUD_LAYER_INVALID do Core.engine_hud_clear(st.layer)
			project_main_menu_open()
			return
		} else if project_main_menu_rect_contains(quit_rect, mx, my) {
			Core.engine_quit_request()
		} else {
			for i in 0 ..< len(panel_rects) {
				if project_main_menu_rect_contains(panel_rects[i], mx, my) {
					project_menu_ui_cancel_rebind()
					st.panel = st.panel == panel_kinds[i] ? .None : panel_kinds[i]
					break
				}
			}
		}
	}

	Core.engine_hud_clear(st.layer)
	st.was_visible = true

	// Toolbar background.
	project_ui_rect(st.layer, Demo_Menu_Rect{0, 0, vw, toolbar_h}, {0.03, 0.05, 0.08, 0.94})
	project_ui_rect(st.layer, Demo_Menu_Rect{0, toolbar_h - 2, vw, 2}, {0.26, 0.42, 0.66, 0.9})

	project_ui_draw_button(st.layer, main_rect, main_label, project_main_menu_rect_contains(main_rect, mx, my), true, false, font_size)
	project_ui_draw_button(st.layer, quit_rect, quit_label, project_main_menu_rect_contains(quit_rect, mx, my), true, false, font_size)
	for i in 0 ..< len(panel_rects) {
		active := st.panel == panel_kinds[i]
		hover := project_main_menu_rect_contains(panel_rects[i], mx, my)
		project_ui_draw_button(st.layer, panel_rects[i], panel_labels[i], hover, true, active, font_size)
	}

	if st.panel != .None {
		project_ui_rect(st.layer, Demo_Menu_Rect{0, toolbar_h, vw, vh - toolbar_h}, {0.0, 0.0, 0.0, 0.30})
		panel := project_ui_overlay_panel_rect(vw, vh)
		if project_menu_ui_draw_panel(st.layer, panel, st.panel, vw, vh, mx, my, clicked) {
			st.panel = .None
		}
	}
}
