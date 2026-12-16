// Project/main_menu.odin
//
// Game-only startup main menu. The menu starts on an empty world (the boot map
// is released), lets the player pick PLAY or one of the listed saves, and
// travels into the selected map. Only the demo map is exposed in the save list.
package Project

import "core:os"
import "core:path/filepath"
import "core:strings"
import Core "../Engine/src/Core"

DEMO_MENU_TITLE :: "BIFROST ENGINE"
DEMO_MENU_SUBTITLE :: "Character Controller Demo"
DEMO_MENU_PLAY_LABEL :: "PLAY"
DEMO_MENU_SAVES_LABEL :: "SAVES"
DEMO_MENU_HINT :: "Click PLAY or a save to load"
DEMO_MENU_LOADING_LABEL :: "Loading..."
DEMO_MENU_ERROR_LABEL :: "Failed to load save"
DEMO_MENU_MAX_ROWS :: 4

Demo_Main_Menu_Save :: struct {
	name: string,
}

Demo_Menu_Rect :: struct {
	x, y, w, h: f32,
}

Demo_Main_Menu_Layout :: struct {
	panel:      Demo_Menu_Rect,
	play:       Demo_Menu_Rect,
	saves:      [DEMO_MENU_MAX_ROWS]Demo_Menu_Rect,
	save_count: int,
}

Demo_Main_Menu_State :: struct {
	initialized:     bool,
	active:          bool,
	layer:           Core.HUD_Layer_Handle,
	saves:           [dynamic]Demo_Main_Menu_Save,
	mouse_down_prev: bool,
	loading:         bool,
	load_error:      bool,
	hover_play:      bool,
	hover_save:      int,
	was_visible:     bool,
}

PROJECT_MAIN_MENU := Demo_Main_Menu_State{
	layer = Core.HUD_LAYER_INVALID,
}

project_main_menu_save_allowed :: proc(name: string) -> bool {
	return name == DEMO_MAP_NAME
}

project_main_menu_rect_contains :: proc(rect: Demo_Menu_Rect, x, y: f32) -> bool {
	return x >= rect.x && x <= rect.x + rect.w && y >= rect.y && y <= rect.y + rect.h
}

project_main_menu_layout :: proc(vw, vh: f32, save_count: int) -> Demo_Main_Menu_Layout {
	panel_w := min(f32(460), max(vw - 80, f32(280)))
	panel_h := f32(360)
	px := (vw - panel_w) * 0.5
	py := max((vh - panel_h) * 0.5, f32(24))
	play_w := min(f32(240), panel_w - 64)
	play_h := f32(52)
	layout := Demo_Main_Menu_Layout {
		panel = Demo_Menu_Rect{px, py, panel_w, panel_h},
		play = Demo_Menu_Rect{(vw - play_w) * 0.5, py + 130, play_w, play_h},
	}
	layout.save_count = min(save_count, DEMO_MENU_MAX_ROWS)
	for i in 0 ..< layout.save_count {
		layout.saves[i] = Demo_Menu_Rect {
			px + 36,
			py + 232 + f32(i) * 54,
			panel_w - 72,
			44,
		}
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
	st.hover_save = -1
	st.saves = make([dynamic]Demo_Main_Menu_Save, 0, 2, context.allocator)
	st.active = project_main_menu_should_show()
	if !st.active do return

	project_main_menu_collect_saves(st)
	if Core.engine_mapdb_has_map() {
		Core.engine_renderer_terrain_mesh_clear()
		_ = Core.engine_release_map()
	}
	_ = Core.engine_input_set_mouse_capture(false)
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
}

project_main_menu_enter :: proc(save_name: string) {
	st := &PROJECT_MAIN_MENU
	if !st.active do return
	name := save_name
	if len(name) == 0 {
		if len(st.saves) > 0 do name = st.saves[0].name
		else do name = DEMO_MAP_NAME
	}
	if Core.engine_map_is_active(name) {
		st.active = false
		st.loading = false
		st.load_error = false
		return
	}
	if PROJECT_DEMO_MAP.travel_in_flight do return
	st.loading = true
	st.load_error = false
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
	_ = Core.engine_hud_rect(Core.HUD_Rect_Desc{
		anchor   = .Top_Left,
		position = {rect.x, rect.y},
		size     = {rect.w, rect.h},
		colour   = colour,
	}, layer)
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

project_main_menu_tick :: proc() {
	st := &PROJECT_MAIN_MENU
	if !st.initialized do return
	if !st.active {
		if st.was_visible {
			if st.layer != Core.HUD_LAYER_INVALID do Core.engine_hud_clear(st.layer)
			st.was_visible = false
		}
		return
	}
	project_main_menu_ensure_layer()
	if st.layer == Core.HUD_LAYER_INVALID do return

	stats: Core.Renderer_Stats
	vw, vh := f32(800), f32(600)
	if Core.engine_renderer_stats(&stats) && stats.viewport_w > 0 && stats.viewport_h > 0 {
		vw = stats.viewport_w
		vh = stats.viewport_h
	}
	layout := project_main_menu_layout(vw, vh, len(st.saves))
	mx, my := Core.engine_input_mouse_position()
	down := Core.engine_input_mouse_button_down(0)
	clicked := down && !st.mouse_down_prev
	st.mouse_down_prev = down
	st.hover_play = project_main_menu_rect_contains(layout.play, mx, my)
	st.hover_save = -1
	for i in 0 ..< min(len(st.saves), layout.save_count) {
		if project_main_menu_rect_contains(layout.saves[i], mx, my) {
			st.hover_save = i
			break
		}
	}
	if clicked && !st.loading {
		if st.hover_play {
			project_main_menu_enter("")
		} else if st.hover_save >= 0 && st.hover_save < len(st.saves) {
			project_main_menu_enter(st.saves[st.hover_save].name)
		}
	}

	st.was_visible = true
	Core.engine_hud_clear(st.layer)
	Core.engine_hud_rect(Core.HUD_Rect_Desc{
		anchor   = .Top_Left,
		position = {0, 0},
		size     = {vw, vh},
		colour   = {0.04, 0.06, 0.09, 0.94},
	}, st.layer)
	project_main_menu_rect(st.layer, layout.panel, {0.28, 0.48, 0.78, 0.95})
	inner := Demo_Menu_Rect {
		layout.panel.x + 2,
		layout.panel.y + 2,
		layout.panel.w - 4,
		layout.panel.h - 4,
	}
	project_main_menu_rect(st.layer, inner, {0.07, 0.10, 0.15, 0.98})

	project_main_menu_label(
		st.layer,
		DEMO_MENU_TITLE,
		.Top_Center,
		{0, layout.panel.y + 28},
		30,
		{0.94, 0.97, 1.0, 1.0},
	)
	project_main_menu_label(
		st.layer,
		DEMO_MENU_SUBTITLE,
		.Top_Center,
		{0, layout.panel.y + 72},
		14,
		{0.58, 0.74, 0.92, 1.0},
	)

	play_colour := st.hover_play ? [4]f32{0.26, 0.55, 0.9, 1.0} : [4]f32{0.16, 0.38, 0.68, 1.0}
	project_main_menu_rect(st.layer, layout.play, play_colour)
	project_main_menu_label(
		st.layer,
		DEMO_MENU_PLAY_LABEL,
		.Top_Center,
		{0, layout.play.y + 15},
		20,
		{1, 1, 1, 1},
	)

	project_main_menu_label(
		st.layer,
		DEMO_MENU_SAVES_LABEL,
		.Top_Left,
		{layout.panel.x + 38, layout.panel.y + 206},
		14,
		{0.58, 0.74, 0.92, 1.0},
	)
	for i in 0 ..< min(len(st.saves), layout.save_count) {
		rect := layout.saves[i]
		row_colour := st.hover_save == i ? [4]f32{0.20, 0.32, 0.48, 1.0} : [4]f32{0.11, 0.16, 0.24, 1.0}
		project_main_menu_rect(st.layer, rect, row_colour)
		project_main_menu_label(
			st.layer,
			st.saves[i].name,
			.Top_Left,
			{rect.x + 14, rect.y + 12},
			16,
			{0.92, 0.95, 0.98, 1.0},
		)
	}

	project_main_menu_label(
		st.layer,
		st.loading ? DEMO_MENU_LOADING_LABEL : DEMO_MENU_HINT,
		.Top_Center,
		{0, layout.panel.y + 322},
		13,
		st.loading ? [4]f32{0.95, 0.85, 0.45, 1.0} : [4]f32{0.62, 0.68, 0.76, 1.0},
	)
	if st.load_error {
		project_main_menu_label(
			st.layer,
			DEMO_MENU_ERROR_LABEL,
			.Top_Center,
			{0, layout.panel.y + 342},
			12,
			{0.95, 0.36, 0.36, 1.0},
		)
	}
}
