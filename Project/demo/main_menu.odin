// Project/main_menu.odin
//
// Game-only startup main menu. The menu starts on an empty world (the boot map
// is released) and presents a compact vertical button column: PLAY, CONTROLS,
// OPTIONS, GRAPHICS and EXIT. PLAY opens the map list (only Ccdemo is exposed);
// selecting a row outlines it and OPEN loads the selected map.

package demo

import "core:os"
import "core:path/filepath"
import "core:strings"
import Core "../../Engine/src/Core"

DEMO_MENU_TITLE :: "BIFROST ENGINE"
DEMO_MENU_SUBTITLE :: "Character Controller Demo"
DEMO_MENU_PLAY_LABEL :: "PLAY"
DEMO_MENU_HOST_LABEL :: "HOST"
DEMO_MENU_JOIN_LABEL :: "JOIN SESSION"
DEMO_MENU_CONTROLS_LABEL :: "CONTROLS"
DEMO_MENU_OPTIONS_LABEL :: "OPTIONS"
DEMO_MENU_GRAPHICS_LABEL :: "GRAPHICS"
DEMO_MENU_EXIT_LABEL :: "EXIT"
DEMO_MENU_MAPS_LABEL :: "MAPS"
DEMO_MENU_OPEN_LABEL :: "OPEN"
DEMO_MENU_BACK_LABEL :: "BACK"
DEMO_MENU_NO_MAPS_LABEL :: "No maps available"
DEMO_MENU_HINT :: "Select PLAY"
DEMO_MENU_MAPS_HINT :: "Select a map, then OPEN"
DEMO_MENU_LOADING_LABEL :: "Loading..."
DEMO_MENU_ERROR_LABEL :: "Failed to load save"
DEMO_MENU_CONNECT_ERROR_LABEL :: "Connection failed or host closed"
DEMO_MENU_JOIN_HINT :: "Select a server or enter an address, then CONNECT  •  ESC: back"
DEMO_MENU_JOIN_ERROR_LABEL :: "Server browser unavailable"
DEMO_MENU_MAX_ROWS :: 4

Demo_Main_Menu_Page :: enum u8 {
	Main,
	Maps,
	Join,
	Controls,
	Options,
	Graphics,
}

Demo_Main_Menu_Save :: struct {
	name: string,
}

Demo_Menu_Rect :: struct {
	x, y, w, h: f32,
}

Demo_Main_Menu_Layout :: struct {
	panel:      Demo_Menu_Rect,
	play:       Demo_Menu_Rect,
	host:       Demo_Menu_Rect,
	join:       Demo_Menu_Rect,
	controls:   Demo_Menu_Rect,
	options:    Demo_Menu_Rect,
	graphics:   Demo_Menu_Rect,
	exit:       Demo_Menu_Rect,
	back:       Demo_Menu_Rect,
	open:       Demo_Menu_Rect,
	saves:      [DEMO_MENU_MAX_ROWS]Demo_Menu_Rect,
	save_count: int,
}

Demo_Main_Menu_State :: struct {
	initialized:     bool,
	active:          bool,
	page:            Demo_Main_Menu_Page,
	layer:           Core.HUD_Layer_Handle,
	saves:           [dynamic]Demo_Main_Menu_Save,
	selected_save:   int,
	mouse_down_prev: bool,
	loading:             bool,
	load_error:          bool,
	connect_error:       bool,
	was_visible:         bool,
}

PROJECT_MAIN_MENU := Demo_Main_Menu_State{
	layer = Core.HUD_LAYER_INVALID,
}

project_main_menu_save_allowed :: proc(name: string) -> bool {
	return name == DEMO_MAP_NAME || name == DEMO_STRESS_MAP_NAME
}

project_main_menu_rect_contains :: proc(rect: Demo_Menu_Rect, x, y: f32) -> bool {
	return x >= rect.x && x <= rect.x + rect.w && y >= rect.y && y <= rect.y + rect.h
}

project_main_menu_page_panel :: proc(page: Demo_Main_Menu_Page) -> Demo_UI_Panel {
	switch page {
	case .Controls: return .Controls
	case .Options: return .Options
	case .Graphics: return .Graphics
	case .Main, .Maps, .Join:
	}
	return .None
}

project_main_menu_layout :: proc(
	vw, vh: f32,
	save_count: int,
	page := Demo_Main_Menu_Page.Main,
) -> Demo_Main_Menu_Layout {
	panel_w, panel_h: f32
	switch page {
	case .Main:
		panel_w = min(f32(300), max(vw - 40, f32(220)))
		panel_h = min(f32(410), max(vh - 40, f32(360)))
	case .Maps:
		panel_w = min(f32(460), max(vw - 80, f32(280)))
		panel_h = min(f32(420), max(vh - 48, f32(340)))
	case .Join, .Controls, .Options, .Graphics:
		panel_w = min(f32(560), max(vw - 40, f32(300)))
		panel_h = min(f32(520), max(vh - 48, f32(300)))
	}
	px := (vw - panel_w) * 0.5
	py := max((vh - panel_h) * 0.5, f32(24))
	layout := Demo_Main_Menu_Layout {
		panel = Demo_Menu_Rect{px, py, panel_w, panel_h},
	}

	switch page {
	case .Main:
		labels := [7]string {
			DEMO_MENU_PLAY_LABEL,
			DEMO_MENU_HOST_LABEL,
			DEMO_MENU_JOIN_LABEL,
			DEMO_MENU_CONTROLS_LABEL,
			DEMO_MENU_OPTIONS_LABEL,
			DEMO_MENU_GRAPHICS_LABEL,
			DEMO_MENU_EXIT_LABEL,
		}
		font_size := f32(15)
		button_h := f32(30)
		button_w := f32(0)
		for label in labels {
			button_w = max(button_w, project_ui_text_width(label, font_size) + 28)
		}
		button_w = min(button_w, panel_w - 48)
		button_x := (vw - button_w) * 0.5
		y := py + 86
		step := button_h + 7
		layout.play = Demo_Menu_Rect{button_x, y, button_w, button_h}
		y += step
		layout.host = Demo_Menu_Rect{button_x, y, button_w, button_h}
		y += step
		layout.join = Demo_Menu_Rect{button_x, y, button_w, button_h}
		y += step
		layout.controls = Demo_Menu_Rect{button_x, y, button_w, button_h}
		y += step
		layout.options = Demo_Menu_Rect{button_x, y, button_w, button_h}
		y += step
		layout.graphics = Demo_Menu_Rect{button_x, y, button_w, button_h}
		y += step
		layout.exit = Demo_Menu_Rect{button_x, y, button_w, button_h}
	case .Maps:
		layout.back = Demo_Menu_Rect{px + 36, py + panel_h - 72, 110, 42}
		layout.open = Demo_Menu_Rect{px + panel_w - 166, py + panel_h - 72, 130, 42}
		layout.save_count = min(save_count, DEMO_MENU_MAX_ROWS)
		for i in 0 ..< layout.save_count {
			layout.saves[i] = Demo_Menu_Rect {
				px + 36,
				py + 84 + f32(i) * 54,
				panel_w - 72,
				44,
			}
		}
	case .Join:
	case .Controls, .Options, .Graphics:
		layout.back = project_ui_panel_back_rect(layout.panel)
	}
	return layout
}

@(private = "file")
project_main_menu_env_truthy :: proc(name: string) -> bool {
	value := os.get_env(name, context.allocator)
	defer delete(value)
	if len(value) == 0 do return false
	return value != "0" && !strings.equal_fold(value, "false")
}

@(private = "file")
project_main_menu_env_set :: proc(name: string) -> bool {
	value := os.get_env(name, context.allocator)
	defer delete(value)
	return len(value) > 0
}

@(private = "file")
project_main_menu_should_show :: proc() -> bool {
	if project_main_menu_env_truthy("BF_SKIP_MENU") do return false
	if project_main_menu_env_set("BF_MAP") || project_main_menu_env_set("BF_MAP_PATH") do return false
	return true
}

@(private = "file")
project_main_menu_clear_saves :: proc(st: ^Demo_Main_Menu_State) {
	for &save in st.saves {
		if len(save.name) > 0 do delete(save.name, context.allocator)
	}
	clear(&st.saves)
}

@(private = "file")
project_main_menu_collect_saves :: proc(st: ^Demo_Main_Menu_State) {
	project_main_menu_clear_saves(st)
	root := Core.engine_get_asset_root()
	if len(root) == 0 do root = "import"
	dir, join_err := filepath.join({root, "maps"}, context.allocator)
	if join_err != nil do return
	defer delete(dir, context.allocator)
	entries, read_err := os.read_directory_by_path(dir, -1, context.allocator)
	if read_err != nil do return
	defer {
		for entry in entries do os.file_info_delete(entry, context.allocator)
		delete(entries, context.allocator)
	}
	for entry in entries {
		if entry.type != .Regular do continue
		if !strings.equal_fold(os.ext(entry.name), ".bmap") do continue
		name := filepath.stem(entry.name)
		if !project_main_menu_save_allowed(name) do continue
		append(&st.saves, Demo_Main_Menu_Save{name = strings.clone(name, context.allocator)})
	}
}

@(private = "file")
project_main_menu_ensure_layer :: proc() {
	st := &PROJECT_MAIN_MENU
	if st.layer != Core.HUD_LAYER_INVALID do return
	if !Core.engine_hud_available() do return
	st.layer = Core.engine_hud_layer_register(Core.HUD_Layer_Desc{name = "Game.MainMenu"})
}

project_main_menu_init :: proc() {
	st := &PROJECT_MAIN_MENU
	if st.initialized do return
	st.initialized = true
	st.layer = Core.HUD_LAYER_INVALID
	st.selected_save = -1
	st.page = .Main
	st.saves = make([dynamic]Demo_Main_Menu_Save, 0, 2, context.allocator)
	st.active = project_main_menu_should_show()
	if !st.active {
		Core.engine_ui_set_game_capture(false)
		return
	}

	project_main_menu_collect_saves(st)
	if Core.engine_mapdb_has_map() {
		Core.engine_renderer_terrain_mesh_clear()
		_ = Core.engine_release_map()
	}
	_ = Core.engine_input_set_mouse_capture(false)
	Core.engine_ui_set_game_capture(true)
	project_main_menu_ensure_layer()
}

project_main_menu_shutdown :: proc() {
	st := &PROJECT_MAIN_MENU
	if !st.initialized do return
	if st.layer != Core.HUD_LAYER_INVALID {
		Core.engine_hud_layer_unregister(st.layer)
	}
	project_main_menu_clear_saves(st)
	delete(st.saves)
	st^ = Demo_Main_Menu_State{layer = Core.HUD_LAYER_INVALID}
	Core.engine_ui_set_game_capture(false)
}

// project_main_menu_open returns the game to the startup main menu from the
// in-game Escape toolbar. The current map is released so the menu sits on an
// empty world again.
project_main_menu_open :: proc() {
	st := &PROJECT_MAIN_MENU
	if !st.initialized do return
	if !st.active {
		project_demo_session_stop()
		project_demo_session_close_join_ui()
		st.active = true
		st.page = .Main
		st.loading = false
		st.load_error = false
		st.connect_error = false
		st.selected_save = -1
		st.mouse_down_prev = Core.engine_input_mouse_button_down(0)
		project_menu_ui_cancel_rebind()
		project_main_menu_collect_saves(st)
		if Core.engine_mapdb_has_map() && !PROJECT_DEMO_MAP.travel_in_flight {
			Core.engine_renderer_terrain_mesh_clear()
			_ = Core.engine_release_map()
		}
		_ = Core.engine_input_set_mouse_capture(false)
		project_demo_hud_clear()
	}
	Core.engine_ui_set_game_capture(true)
	project_main_menu_ensure_layer()
}

project_main_menu_enter :: proc(save_name: string) {
	st := &PROJECT_MAIN_MENU
	if !st.active do return
	name := save_name
	if len(name) == 0 {
		if st.selected_save >= 0 && st.selected_save < len(st.saves) {
			name = st.saves[st.selected_save].name
		} else if len(st.saves) > 0 {
			name = st.saves[0].name
		} else {
			name = DEMO_MAP_NAME
		}
	}
	if Core.engine_map_is_active(name) {
		st.active = false
		st.loading = false
		st.load_error = false
		st.connect_error = false
		Core.engine_ui_set_game_capture(PROJECT_GAME_MENU.active)
		return
	}
	if PROJECT_DEMO_MAP.travel_in_flight do return
	st.loading = true
	st.load_error = false
	st.connect_error = false
	if !project_demo_map_travel(name) {
		st.loading = false
		st.load_error = true
	}
}

project_main_menu_on_map_swapped :: proc "contextless" () {
	st := &PROJECT_MAIN_MENU
	st.active = false
	st.loading = false
	st.load_error = false
	st.connect_error = false
	st.page = .Main
	st.selected_save = -1
	project_menu_ui_cancel_rebind()
}

project_main_menu_on_travel_failed :: proc "contextless" () {
	st := &PROJECT_MAIN_MENU
	if !st.active do return
	st.loading = false
	st.load_error = true
}

@(private = "file")
project_main_menu_rect :: proc(
	layer: Core.HUD_Layer_Handle,
	rect: Demo_Menu_Rect,
	colour: [4]f32,
) {
	project_ui_rect(layer, rect, colour)
}

@(private = "file")
project_main_menu_outline :: proc(
	layer: Core.HUD_Layer_Handle,
	rect: Demo_Menu_Rect,
	thickness: f32,
	colour: [4]f32,
) {
	project_main_menu_rect(layer, Demo_Menu_Rect{rect.x, rect.y, rect.w, thickness}, colour)
	project_main_menu_rect(layer, Demo_Menu_Rect{rect.x, rect.y + rect.h - thickness, rect.w, thickness}, colour)
	project_main_menu_rect(layer, Demo_Menu_Rect{rect.x, rect.y, thickness, rect.h}, colour)
	project_main_menu_rect(layer, Demo_Menu_Rect{rect.x + rect.w - thickness, rect.y, thickness, rect.h}, colour)
}

@(private = "file")
project_main_menu_label :: proc(
	layer: Core.HUD_Layer_Handle,
	text: string,
	anchor: Core.HUD_Anchor,
	position: [2]f32,
	size: f32,
	colour: [4]f32,
) {
	_ = Core.engine_hud_text(Core.HUD_Text_Desc{
		text     = text,
		anchor   = anchor,
		position = position,
		size     = size,
		colour   = colour,
	}, layer)
}

@(private = "file")
project_main_menu_panel_frame :: proc(layer: Core.HUD_Layer_Handle, panel: Demo_Menu_Rect) {
	project_main_menu_rect(layer, panel, {0.22, 0.42, 0.72, 0.95})
	inner := Demo_Menu_Rect{panel.x + 2, panel.y + 2, panel.w - 4, panel.h - 4}
	project_main_menu_rect(layer, inner, {0.06, 0.09, 0.14, 0.98})
}

project_main_menu_tick :: proc() {
	project_demo_session_tick()
	st := &PROJECT_MAIN_MENU
	if !st.initialized do return
	if !st.active {
		if st.was_visible {
			if st.layer != Core.HUD_LAYER_INVALID do Core.engine_hud_clear(st.layer)
			st.was_visible = false
		}
		Core.engine_ui_set_game_capture(PROJECT_GAME_MENU.active)
		return
	}
	project_main_menu_ensure_layer()
	if st.layer == Core.HUD_LAYER_INVALID do return
	Core.engine_ui_set_game_capture(true)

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
	layout := project_main_menu_layout(vw, vh, len(st.saves), st.page)
	mx, my := Core.engine_input_mouse_position()
	down := Core.engine_input_mouse_button_down(0)
	clicked := down && !st.mouse_down_prev
	st.mouse_down_prev = down

	key_consumed := project_menu_ui_handle_key(PROJECT_FRAME_KEY)
	if !key_consumed && PROJECT_FRAME_KEY == u32(Core.Input_Key.Escape) && st.page != .Main {
		project_menu_ui_cancel_rebind()
		if st.page == .Join {
			project_demo_session_close_join_ui()
		}
		st.page = .Main
	}

	consumed_click := false
	switch st.page {
	case .Main:
		if clicked && !st.loading {
			if project_main_menu_rect_contains(layout.play, mx, my) {
				st.page = .Maps
				st.load_error = false
				consumed_click = true
			} else if project_main_menu_rect_contains(layout.host, mx, my) {
				project_demo_session_request_host()
				consumed_click = true
			} else if project_main_menu_rect_contains(layout.join, mx, my) {
				_ = project_demo_session_open_join_ui()
				st.page = .Join
				consumed_click = true
			} else if project_main_menu_rect_contains(layout.controls, mx, my) {
				st.page = .Controls
				project_menu_ui_cancel_rebind()
				consumed_click = true
			} else if project_main_menu_rect_contains(layout.options, mx, my) {
				st.page = .Options
				project_menu_ui_cancel_rebind()
				consumed_click = true
			} else if project_main_menu_rect_contains(layout.graphics, mx, my) {
				st.page = .Graphics
				project_menu_ui_cancel_rebind()
				consumed_click = true
			} else if project_main_menu_rect_contains(layout.exit, mx, my) {
				Core.engine_quit_request()
				consumed_click = true
			}
		}
	case .Maps:
		hover_back := project_main_menu_rect_contains(layout.back, mx, my)
		hover_open := project_main_menu_rect_contains(layout.open, mx, my)
		hover_save := -1
		for i in 0 ..< min(len(st.saves), layout.save_count) {
			if project_main_menu_rect_contains(layout.saves[i], mx, my) {
				hover_save = i
				break
			}
		}
		if clicked && !st.loading {
			if hover_back {
				st.page = .Main
				st.load_error = false
			} else if hover_save >= 0 && hover_save < len(st.saves) {
				st.selected_save = hover_save
			} else if hover_open &&
			          st.selected_save >= 0 && st.selected_save < len(st.saves) {
				project_main_menu_enter(st.saves[st.selected_save].name)
			}
		}
	case .Join:
	case .Controls, .Options, .Graphics:
		// Panel clicks and BACK are handled while rendering the shared panel.
	}

	st.was_visible = true
	Core.engine_hud_clear(st.layer)
	project_main_menu_rect(st.layer, Demo_Menu_Rect{0, 0, vw, vh}, {0.04, 0.06, 0.09, 0.94})

	switch st.page {
	case .Main:
		project_main_menu_panel_frame(st.layer, layout.panel)
		project_main_menu_label(
			st.layer,
			DEMO_MENU_TITLE,
			.Top_Center,
			{0, layout.panel.y + 20},
			22,
			{0.94, 0.97, 1.0, 1.0},
		)
		project_main_menu_label(
			st.layer,
			DEMO_MENU_SUBTITLE,
			.Top_Center,
			{0, layout.panel.y + 50},
			12,
			{0.58, 0.74, 0.92, 1.0},
		)
		buttons := [7]struct{rect: Demo_Menu_Rect, label: string} {
			{layout.play, DEMO_MENU_PLAY_LABEL},
			{layout.host, DEMO_MENU_HOST_LABEL},
			{layout.join, DEMO_MENU_JOIN_LABEL},
			{layout.controls, DEMO_MENU_CONTROLS_LABEL},
			{layout.options, DEMO_MENU_OPTIONS_LABEL},
			{layout.graphics, DEMO_MENU_GRAPHICS_LABEL},
			{layout.exit, DEMO_MENU_EXIT_LABEL},
		}
		for button in buttons {
			hovered := project_main_menu_rect_contains(button.rect, mx, my)
			project_ui_draw_button(st.layer, button.rect, button.label, hovered, true, false, 15)
		}
		if st.loading {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_LOADING_LABEL,
				.Top_Center,
				{0, layout.panel.y + layout.panel.h - 24},
				13,
				{0.95, 0.85, 0.45, 1.0},
			)
		} else if st.load_error {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_ERROR_LABEL,
				.Top_Center,
				{0, layout.panel.y + layout.panel.h - 24},
				13,
				{0.95, 0.36, 0.36, 1.0},
			)
		} else if st.connect_error {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_CONNECT_ERROR_LABEL,
				.Top_Center,
				{0, layout.panel.y + layout.panel.h - 24},
				13,
				{0.95, 0.36, 0.36, 1.0},
			)
		}
	case .Maps:
		project_main_menu_panel_frame(st.layer, layout.panel)
		project_main_menu_label(
			st.layer,
			DEMO_MENU_MAPS_LABEL,
			.Top_Center,
			{0, layout.panel.y + 22},
			22,
			{0.94, 0.97, 1.0, 1.0},
		)
		if len(st.saves) == 0 {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_NO_MAPS_LABEL,
				.Top_Center,
				{0, layout.panel.y + 110},
				14,
				{0.62, 0.68, 0.76, 1.0},
			)
		}
		for i in 0 ..< min(len(st.saves), layout.save_count) {
			rect := layout.saves[i]
			selected := st.selected_save == i
			hovered := project_main_menu_rect_contains(rect, mx, my)
			row_colour: [4]f32 = {0.11, 0.16, 0.24, 1.0}
			if selected {
				row_colour = {0.16, 0.28, 0.44, 1.0}
			} else if hovered {
				row_colour = {0.14, 0.22, 0.34, 1.0}
			}
			project_main_menu_rect(st.layer, rect, row_colour)
			if selected {
				project_main_menu_outline(st.layer, rect, 2, {0.55, 0.82, 1.0, 1.0})
			}
			project_main_menu_label(
				st.layer,
				st.saves[i].name,
				.Top_Left,
				{rect.x + 14, rect.y + 12},
				16,
				{0.92, 0.95, 0.98, 1.0},
			)
		}
		back_hover := project_main_menu_rect_contains(layout.back, mx, my)
		project_ui_draw_button(st.layer, layout.back, DEMO_MENU_BACK_LABEL, back_hover, true)
		open_enabled := st.selected_save >= 0 && st.selected_save < len(st.saves)
		open_hover := project_main_menu_rect_contains(layout.open, mx, my)
		project_ui_draw_button(st.layer, layout.open, DEMO_MENU_OPEN_LABEL, open_hover, open_enabled)

		if st.load_error {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_ERROR_LABEL,
				.Top_Center,
				{0, layout.panel.y + 314},
				12,
				{0.95, 0.36, 0.36, 1.0},
			)
		}
		project_main_menu_label(
			st.layer,
			st.loading ? DEMO_MENU_LOADING_LABEL : DEMO_MENU_MAPS_HINT,
			.Top_Center,
			{0, layout.panel.y + layout.panel.h - 28},
			13,
			st.loading ? [4]f32{0.95, 0.85, 0.45, 1.0} : [4]f32{0.62, 0.68, 0.76, 1.0},
		)
	case .Join:
		if PROJECT_DEMO_SESSION.error == .Connect_Failed || !PROJECT_DEMO_SESSION.join_open {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_JOIN_ERROR_LABEL,
				.Top_Center,
				{0, layout.panel.y + 24},
				16,
				{0.95, 0.42, 0.38, 1.0},
			)
		} else {
			project_main_menu_label(
				st.layer,
				DEMO_MENU_JOIN_LABEL,
				.Top_Center,
				{0, 16},
				20,
				{0.94, 0.97, 1.0, 1.0},
			)
		}
		project_main_menu_label(
			st.layer,
			DEMO_MENU_JOIN_HINT,
			.Bottom_Center,
			{0, -18},
			13,
			{0.62, 0.68, 0.76, 1.0},
		)
	case .Controls, .Options, .Graphics:
		panel_kind := project_main_menu_page_panel(st.page)
		if project_menu_ui_draw_panel(
			st.layer,
			layout.panel,
			panel_kind,
			vw,
			vh,
			mx,
			my,
			clicked && !consumed_click,
		) {
			st.page = .Main
		}
	}
}
