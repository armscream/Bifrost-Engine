// Project/menu_ui.odin
//
// Shared HUD buttons and the Controls / Options / Graphics panels used by the
// startup main menu and the in-game Escape toolbar.

package demo

import "core:fmt"
import "core:math/rand"
import "core:time"
import Core "../../Engine/src/Core"

Demo_UI_Panel :: enum u8 {
	None,
	Controls,
	Options,
	Graphics,
}

DEMO_SKY_TIME_MIN :: f32(0.0)
DEMO_SKY_TIME_MAX :: f32(24.0)
DEMO_SKY_TIME_STEP :: f32(0.05)
DEMO_SKY_SEED_MAX_DIGITS :: 20
DEMO_ENV_TEMP_MIN :: Core.WEATHER_THERMAL_MIN_C
DEMO_ENV_TEMP_MAX :: Core.WEATHER_THERMAL_MAX_C
DEMO_ENV_TEMP_STEP :: f32(0.5)
DEMO_ENV_WIND_MIN :: f32(0.0)
DEMO_ENV_WIND_MAX :: f32(60.0)
DEMO_ENV_WIND_STEP :: f32(0.5)
DEMO_ENV_PRECIP_MIN :: f32(0.0)
DEMO_ENV_PRECIP_MAX :: f32(1.0)
DEMO_ENV_PRECIP_STEP :: f32(0.01)
DEMO_ENV_SEASON_NAMES := [Core.CLIMATE_SEASON_COUNT]string{
	"Spring",
	"Summer",
	"Autumn",
	"Winter",
}
// SDL scancodes; Core.Input_Key only lists the keys the editor binds.
DEMO_KEY_RETURN :: u32(40)
DEMO_KEY_BACKSPACE :: u32(42)

Demo_Menu_UI_State :: struct {
	rebind_action:          string,
	graphics_page:          int,
	graphics_dropdown_open: bool,
	graphics_dropdown:      int,
	slider_drag:            bool,
	seed_editing:           bool,
	seed_edit_replace:      bool,
	seed_edit_len:          int,
	seed_edit_text:         [DEMO_SKY_SEED_MAX_DIGITS]u8,
}

PROJECT_MENU_UI := Demo_Menu_UI_State{
	graphics_dropdown = -1,
}

Demo_Lens_Side :: enum u8 {
	Left,
	Middle,
	Right,
}

Demo_Demo_Options :: struct {
	show_controls_hint: bool,
	show_health_bars:   bool,
	scope_zoom:         f32,
	field_of_view:      f32,
	scope_side:         Demo_Lens_Side,
	lens_radius:        f32,
}

PROJECT_DEMO_OPTIONS := Demo_Demo_Options{
	show_controls_hint = true,
	show_health_bars   = false,
	scope_zoom         = SCOPE_MAGNIFICATION,
	field_of_view      = 60.0,
	scope_side         = .Left,
	lens_radius        = 0.40,
}

// Sky edits made in the Options panel outlive a map swap; the map's authored
// atmosphere would otherwise reset the slider and seed on load.
Demo_Sky_State :: struct {
	override:    bool,
	time_of_day: f32,
	day_seed:    u64,
}

PROJECT_DEMO_SKY: Demo_Sky_State

// Options-panel environment overrides. Each field is an independent driver
// override on top of the map/seed values; the reset button clears all of them.
Demo_Env_Overrides :: struct {
	season_override:      bool,
	season:               Core.Climate_Season,
	temperature_override: bool,
	temperature_c:        f32,
	wind_override:        bool,
	wind_speed:           f32,
	precip_override:      bool,
	precip_intensity:     f32,
}

PROJECT_DEMO_ENV: Demo_Env_Overrides

DEMO_OPTIONS_ZOOM_STEP :: f32(0.5)
DEMO_OPTIONS_FOV_MIN :: f32(30.0)
DEMO_OPTIONS_FOV_MAX :: f32(120.0)
DEMO_OPTIONS_FOV_STEP :: f32(5.0)
DEMO_OPTIONS_LENS_RADIUS_MIN :: f32(0.10)
DEMO_OPTIONS_LENS_RADIUS_MAX :: f32(0.40)
DEMO_OPTIONS_LENS_RADIUS_STEP :: f32(0.01)

project_ui_text_width :: proc(text: string, size: f32) -> f32 {
	return f32(len(text)) * size * 0.6
}

project_ui_button_rect :: proc(
	center_x, y: f32,
	label: string,
	size := f32(14),
	pad_x := f32(12),
	height := f32(28),
) -> Demo_Menu_Rect {
	width := project_ui_text_width(label, size) + pad_x * 2
	return Demo_Menu_Rect{center_x - width * 0.5, y, width, height}
}

project_ui_overlay_panel_rect :: proc(vw, vh: f32) -> Demo_Menu_Rect {
	width := min(f32(560), max(vw - 40, f32(300)))
	height := min(f32(600), max(vh - 96, f32(300)))
	return Demo_Menu_Rect{(vw - width) * 0.5, 56, width, height}
}

project_ui_panel_back_rect :: proc(panel: Demo_Menu_Rect) -> Demo_Menu_Rect {
	return project_ui_button_rect(panel.x + panel.w * 0.5, panel.y + panel.h - 40, "BACK")
}

project_ui_rect :: proc(layer: Core.HUD_Layer_Handle, rect: Demo_Menu_Rect, colour: [4]f32) {
	_ = Core.engine_hud_rect(Core.HUD_Rect_Desc{
		anchor   = .Top_Left,
		position = {rect.x, rect.y},
		size     = {rect.w, rect.h},
		colour   = colour,
	}, layer)
}

@(private = "file")
project_ui_outline :: proc(
	layer: Core.HUD_Layer_Handle,
	rect: Demo_Menu_Rect,
	thickness: f32,
	colour: [4]f32,
) {
	project_ui_rect(layer, Demo_Menu_Rect{rect.x, rect.y, rect.w, thickness}, colour)
	project_ui_rect(layer, Demo_Menu_Rect{rect.x, rect.y + rect.h - thickness, rect.w, thickness}, colour)
	project_ui_rect(layer, Demo_Menu_Rect{rect.x, rect.y, thickness, rect.h}, colour)
	project_ui_rect(layer, Demo_Menu_Rect{rect.x + rect.w - thickness, rect.y, thickness, rect.h}, colour)
}

@(private = "file")
project_ui_text :: proc(
	layer: Core.HUD_Layer_Handle,
	text: string,
	x, y: f32,
	size: f32,
	colour: [4]f32,
	anchor := Core.HUD_Anchor.Top_Left,
) {
	_ = Core.engine_hud_text(Core.HUD_Text_Desc{
		text     = text,
		anchor   = anchor,
		position = {x, y},
		size     = size,
		colour   = colour,
	}, layer)
}

project_ui_draw_button :: proc(
	layer: Core.HUD_Layer_Handle,
	rect: Demo_Menu_Rect,
	label: string,
	hovered, enabled: bool,
	selected := false,
	size := f32(14),
) {
	colour: [4]f32 = {0.12, 0.18, 0.27, 1.0}
	if selected {
		colour = hovered ? [4]f32{0.28, 0.58, 0.92, 1.0} : [4]f32{0.18, 0.42, 0.74, 1.0}
	} else if !enabled {
		colour = {0.08, 0.11, 0.16, 0.9}
	} else if hovered {
		colour = {0.20, 0.34, 0.52, 1.0}
	}
	project_ui_rect(layer, rect, colour)
	if enabled || selected do project_ui_outline(layer, rect, 1, {0.32, 0.48, 0.70, 0.75})
	text_colour := enabled || selected ? [4]f32{0.94, 0.97, 1.0, 1.0} : [4]f32{0.42, 0.48, 0.56, 1.0}
	text_h := size * 1.2
	center_y := rect.y + (rect.h - text_h) * 0.5
	text_w := project_ui_text_width(label, size)
	project_ui_text(layer, label, rect.x + (rect.w - text_w) * 0.5, center_y, size, text_colour)
}

project_menu_ui_cancel_seed_edit :: proc() {
	PROJECT_MENU_UI.seed_editing = false
	PROJECT_MENU_UI.seed_edit_replace = false
	PROJECT_MENU_UI.seed_edit_len = 0
}

project_menu_ui_cancel_rebind :: proc "contextless" () {
	PROJECT_MENU_UI.rebind_action = ""
	PROJECT_MENU_UI.graphics_dropdown_open = false
	PROJECT_MENU_UI.graphics_dropdown = -1
	PROJECT_MENU_UI.slider_drag = false
	PROJECT_MENU_UI.seed_editing = false
	PROJECT_MENU_UI.seed_edit_replace = false
	PROJECT_MENU_UI.seed_edit_len = 0
}

project_menu_ui_capturing_input :: proc() -> bool {
	return len(PROJECT_MENU_UI.rebind_action) > 0 || PROJECT_MENU_UI.seed_editing
}

project_ui_parse_day_seed :: proc(text: string) -> (seed: u64, ok: bool) {
	if len(text) == 0 do return 0, false
	value: u64
	limit := ~u64(0)
	for c in text {
		if c < '0' || c > '9' do return 0, false
		digit := u64(c - '0')
		if value > (limit - digit) / 10 do return 0, false
		value = value * 10 + digit
	}
	return value, true
}

project_ui_next_day_seed :: proc(seed: u64) -> u64 {
	return Core.weather_next_day_seed(seed)
}

// project_ui_random_day_seed picks an unrelated non-zero day seed for the RAND
// button; weather_next_day_seed is the deterministic midnight rollover and
// would only step the value by one on each click.
project_ui_random_day_seed :: proc(seed: u64) -> u64 {
	value := rand.uint64() ~ (u64(time.tick_now()._nsec) * 0x9E3779B97F4A7C15)
	if value == 0 || value == seed do value ~= 0x9E3779B97F4A7C15
	if value == 0 do value = 1
	return value
}

project_ui_slider_value :: proc(x, x0, x1, min_v, max_v, step: f32) -> f32 {
	t := clamp((x - x0) / max(x1 - x0, 1e-4), 0, 1)
	v := min_v + t * (max_v - min_v)
	if step > 0 do v = f32(int(v / step + 0.5)) * step
	return clamp(v, min_v, max_v)
}

project_ui_wrap_time_of_day :: proc(hours: f32) -> f32 {
	h := hours
	for h < 0 do h += 24.0
	for h >= 24 do h -= 24.0
	return h
}

project_menu_ui_begin_seed_edit :: proc(seed: u64) {
	ui := &PROJECT_MENU_UI
	ui.seed_editing = true
	ui.seed_edit_replace = true
	text := fmt.tprintf("%d", seed)
	n := min(len(text), DEMO_SKY_SEED_MAX_DIGITS)
	for i in 0 ..< n do ui.seed_edit_text[i] = text[i]
	ui.seed_edit_len = n
}

project_ui_seed_edit_append :: proc(digit: u8) {
	ui := &PROJECT_MENU_UI
	if ui.seed_edit_replace {
		ui.seed_edit_len = 0
		ui.seed_edit_replace = false
	}
	if ui.seed_edit_len >= DEMO_SKY_SEED_MAX_DIGITS do return
	ui.seed_edit_text[ui.seed_edit_len] = digit
	if _, ok := project_ui_parse_day_seed(string(ui.seed_edit_text[:ui.seed_edit_len + 1])); !ok do return
	ui.seed_edit_len += 1
}

project_ui_commit_seed_edit :: proc() {
	ui := &PROJECT_MENU_UI
	if !ui.seed_editing do return
	seed: u64
	if ui.seed_edit_len > 0 {
		if parsed, ok := project_ui_parse_day_seed(string(ui.seed_edit_text[:ui.seed_edit_len])); ok {
			seed = parsed
		}
	}
	project_menu_ui_cancel_seed_edit()
	project_ui_set_day_seed(seed)
}

project_ui_apply_sky :: proc(hours: f32, seed: u64) {
	h := project_ui_wrap_time_of_day(hours)
	PROJECT_DEMO_SKY = Demo_Sky_State{override = true, time_of_day = h, day_seed = seed}
	atmo: Core.Atmosphere_Settings
	if !Core.engine_renderer_atmosphere_settings(&atmo) do return
	if atmo.time_of_day == h && atmo.day_seed == seed do return
	atmo.time_of_day = h
	atmo.day_seed = seed
	_ = Core.engine_renderer_set_atmosphere_settings(&atmo)
}

project_ui_set_time_of_day :: proc(hours: f32) {
	atmo := Core.atmosphere_settings_default()
	_ = Core.engine_renderer_atmosphere_settings(&atmo)
	project_ui_apply_sky(hours, atmo.day_seed)
}

project_ui_set_day_seed :: proc(seed: u64) {
	atmo := Core.atmosphere_settings_default()
	_ = Core.engine_renderer_atmosphere_settings(&atmo)
	project_ui_apply_sky(atmo.time_of_day, seed)
}

project_ui_apply_sky_override :: proc() {
	project_ui_apply_env_overrides()
	sky := &PROJECT_DEMO_SKY
	if !sky.override do return
	atmo: Core.Atmosphere_Settings
	if !Core.engine_renderer_atmosphere_settings(&atmo) do return
	if atmo.time_of_day == sky.time_of_day && atmo.day_seed == sky.day_seed do return
	atmo.time_of_day = sky.time_of_day
	atmo.day_seed = sky.day_seed
	_ = Core.engine_renderer_set_atmosphere_settings(&atmo)
}

project_ui_env_has_overrides :: proc() -> bool {
	env := &PROJECT_DEMO_ENV
	return env.season_override || env.temperature_override ||
		env.wind_override || env.precip_override
}

project_ui_apply_env_overrides :: proc() {
	env := &PROJECT_DEMO_ENV
	if env.season_override {
		climate: Core.Climate_Settings
		if Core.engine_renderer_climate_settings(&climate) && climate.season != env.season {
			climate.season = env.season
			_ = Core.engine_renderer_set_climate_settings(&climate)
		}
	}
	preview: Core.Weather_Preview_Settings
	if !Core.engine_renderer_weather_preview_settings(&preview) {
		preview = Core.weather_preview_default()
	}
	preview.has_temperature_override = env.temperature_override
	preview.temperature_c = env.temperature_c
	preview.has_wind_override = env.wind_override
	preview.wind_speed = env.wind_speed
	preview.has_precip_override = env.precip_override
	preview.precip_intensity = env.precip_intensity
	_ = Core.engine_renderer_set_weather_preview_settings(&preview)
}

project_ui_reset_env_overrides :: proc() {
	PROJECT_DEMO_ENV = {}
	climate := Core.climate_settings_default()
	_ = Core.engine_mapdb_climate_settings(&climate)
	_ = Core.engine_renderer_set_climate_settings(&climate)
	preview: Core.Weather_Preview_Settings
	if !Core.engine_renderer_weather_preview_settings(&preview) {
		preview = Core.weather_preview_default()
	}
	preview.has_temperature_override = false
	preview.has_wind_override = false
	preview.has_precip_override = false
	_ = Core.engine_renderer_set_weather_preview_settings(&preview)
}

project_ui_set_season :: proc(season: Core.Climate_Season) {
	PROJECT_DEMO_ENV.season_override = true
	PROJECT_DEMO_ENV.season = season
	project_ui_apply_env_overrides()
}

project_ui_set_temperature_override :: proc(value: f32) {
	PROJECT_DEMO_ENV.temperature_override = true
	PROJECT_DEMO_ENV.temperature_c = clamp(value, DEMO_ENV_TEMP_MIN, DEMO_ENV_TEMP_MAX)
	project_ui_apply_env_overrides()
}

project_ui_set_wind_override :: proc(value: f32) {
	PROJECT_DEMO_ENV.wind_override = true
	PROJECT_DEMO_ENV.wind_speed = clamp(value, DEMO_ENV_WIND_MIN, DEMO_ENV_WIND_MAX)
	project_ui_apply_env_overrides()
}

project_ui_set_precip_override :: proc(value: f32) {
	PROJECT_DEMO_ENV.precip_override = true
	PROJECT_DEMO_ENV.precip_intensity = clamp(value, DEMO_ENV_PRECIP_MIN, DEMO_ENV_PRECIP_MAX)
	project_ui_apply_env_overrides()
}

project_menu_ui_handle_key :: proc(key: u32) -> bool {
	ui := &PROJECT_MENU_UI
	if len(ui.rebind_action) > 0 {
		if key == 0 do return true
		if key == u32(Core.Input_Key.Escape) {
			project_menu_ui_cancel_rebind()
			return true
		}
		_ = project_demo_input_rebind(ui.rebind_action, key)
		project_menu_ui_cancel_rebind()
		return true
	}
	if ui.seed_editing {
		if key == 0 do return true
		if key == u32(Core.Input_Key.Escape) {
			project_menu_ui_cancel_seed_edit()
			return true
		}
		if key == DEMO_KEY_RETURN {
			project_ui_commit_seed_edit()
			return true
		}
		if key == DEMO_KEY_BACKSPACE {
			if ui.seed_edit_len > 0 do ui.seed_edit_len -= 1
			ui.seed_edit_replace = false
			return true
		}
		if key >= 30 && key <= 39 {
			digit: u8 = '0'
			if key != 39 do digit = u8(int('1') + int(key) - 30)
			project_ui_seed_edit_append(digit)
		}
		return true
	}
	return false
}

@(private = "file")
project_ui_draw_panel_frame :: proc(
	layer: Core.HUD_Layer_Handle,
	panel: Demo_Menu_Rect,
	title: string,
) {
	project_ui_rect(layer, panel, {0.22, 0.42, 0.72, 0.95})
	inner := Demo_Menu_Rect{panel.x + 2, panel.y + 2, panel.w - 4, panel.h - 4}
	project_ui_rect(layer, inner, {0.06, 0.09, 0.14, 0.98})
	project_ui_text(layer, title, 0, panel.y + 16, 22, {0.94, 0.97, 1.0, 1.0}, .Top_Center)
}

@(private = "file")
project_ui_draw_controls_panel :: proc(
	layer: Core.HUD_Layer_Handle,
	panel: Demo_Menu_Rect,
	mx, my: f32,
	clicked: bool,
) {
	opt_row_h := f32(28)
	opt_gap := f32(6)
	row_h := f32(26)
	gap := f32(3)
	y := panel.y + 56
	row_w := panel.w - 40
	click_options := clicked && len(PROJECT_MENU_UI.rebind_action) == 0
	side_row := Demo_Menu_Rect{panel.x + 20, y, row_w, opt_row_h}
	if side, changed := project_ui_side_row(layer, side_row, "Lens Side", PROJECT_DEMO_OPTIONS.scope_side, mx, my, click_options); changed {
		PROJECT_DEMO_OPTIONS.scope_side = side
	}
	y += opt_row_h + opt_gap
	radius_row := Demo_Menu_Rect{panel.x + 20, y, row_w, opt_row_h}
	radius_text := fmt.tprintf("%.2f", PROJECT_DEMO_OPTIONS.lens_radius)
	if dir := project_ui_number_row(layer, radius_row, "Lens Radius", radius_text, mx, my, click_options); dir != 0 {
		PROJECT_DEMO_OPTIONS.lens_radius = clamp(
			PROJECT_DEMO_OPTIONS.lens_radius + f32(dir) * DEMO_OPTIONS_LENS_RADIUS_STEP,
			DEMO_OPTIONS_LENS_RADIUS_MIN,
			DEMO_OPTIONS_LENS_RADIUS_MAX,
		)
	}
	y += opt_row_h + 10
	for action in DEMO_INPUT_BINDABLE_ACTIONS {
		if y + row_h > panel.y + panel.h - 84 do break
		row := Demo_Menu_Rect{panel.x + 20, y, row_w, row_h}
		hovered := project_main_menu_rect_contains(row, mx, my)
		project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
		project_ui_text(layer, project_demo_input_action_label(action), row.x + 12, row.y + 5, 13, {0.90, 0.94, 0.98, 1.0})

		key_rect := Demo_Menu_Rect{row.x + row.w - 156, row.y + 2, 144, row.h - 4}
		capturing := PROJECT_MENU_UI.rebind_action == action
		key_hover := project_main_menu_rect_contains(key_rect, mx, my)
		key_colour: [4]f32 = {0.12, 0.20, 0.32, 1.0}
		if capturing {
			key_colour = {0.36, 0.30, 0.12, 1.0}
		} else if key_hover {
			key_colour = {0.22, 0.36, 0.54, 1.0}
		}
		project_ui_rect(layer, key_rect, key_colour)
		project_ui_outline(layer, key_rect, 1, {0.34, 0.50, 0.72, 0.7})
		key_text := "Press a key..."
		if !capturing {
			if scancode, ok := project_demo_input_binding(action); ok {
				key_text = project_input_key_name(scancode)
			}
		}
		key_w := project_ui_text_width(key_text, 12)
		project_ui_text(layer, key_text, key_rect.x + (key_rect.w - key_w) * 0.5, key_rect.y + 5, 12, {0.94, 0.97, 1.0, 1.0})

		if clicked && len(PROJECT_MENU_UI.rebind_action) == 0 && hovered {
			PROJECT_MENU_UI.rebind_action = action
		}
		y += row_h + gap
	}
	project_ui_text(
		layer,
		"Click a binding, then press a key. Escape cancels.",
		0,
		panel.y + panel.h - 72,
		12,
		{0.62, 0.68, 0.76, 1.0},
		.Top_Center,
	)
}

@(private = "file")
project_ui_side_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	label: string,
	value: Demo_Lens_Side,
	mx, my: f32,
	clicked: bool,
) -> (Demo_Lens_Side, bool) {
	hovered := project_main_menu_rect_contains(row, mx, my)
	project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
	project_ui_text(layer, label, row.x + 12, row.y + 5, 15, {0.90, 0.94, 0.98, 1.0})
	labels := [3]string{"LEFT", "MIDDLE", "RIGHT"}
	sides := [3]Demo_Lens_Side{.Left, .Middle, .Right}
	button_w := f32(68)
	button_gap := f32(4)
	total_w := button_w * 3 + button_gap * 2
	start_x := row.x + row.w - 12 - total_w
	for text, i in labels {
		rect := Demo_Menu_Rect{start_x + f32(i) * (button_w + button_gap), row.y + 3, button_w, row.h - 6}
		hover := project_main_menu_rect_contains(rect, mx, my)
		project_ui_draw_button(layer, rect, text, hover, true, sides[i] == value, 12)
		if clicked && hover {
			return sides[i], true
		}
	}
	return value, false
}

@(private = "file")
project_ui_toggle_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	label: string,
	value: bool,
	mx, my: f32,
	clicked: bool,
) -> bool {
	hovered := project_main_menu_rect_contains(row, mx, my)
	project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
	project_ui_text(layer, label, row.x + 12, row.y + 7, 15, {0.90, 0.94, 0.98, 1.0})
	label_text := value ? "ON" : "OFF"
	label_w := project_ui_text_width(label_text, 15)
	project_ui_text(layer, label_text, row.x + row.w - 16 - label_w, row.y + 7, 15, value ? [4]f32{0.42, 0.86, 0.48, 1.0} : [4]f32{0.62, 0.68, 0.76, 1.0})
	return clicked && hovered
}

@(private = "file")
project_ui_number_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	label: string,
	value_text: string,
	mx, my: f32,
	clicked: bool,
) -> int {
	hovered := project_main_menu_rect_contains(row, mx, my)
	project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
	project_ui_text(layer, label, row.x + 12, row.y + 7, 15, {0.90, 0.94, 0.98, 1.0})
	value_w := project_ui_text_width(value_text, 14)
	project_ui_text(layer, value_text, row.x + row.w - 82 - value_w, row.y + 8, 14, {0.56, 0.82, 1.0, 1.0})
	minus_rect := Demo_Menu_Rect{row.x + row.w - 74, row.y + 4, 22, row.h - 8}
	plus_rect := Demo_Menu_Rect{row.x + row.w - 46, row.y + 4, 22, row.h - 8}
	minus_hover := project_main_menu_rect_contains(minus_rect, mx, my)
	plus_hover := project_main_menu_rect_contains(plus_rect, mx, my)
	project_ui_draw_button(layer, minus_rect, "-", minus_hover, true)
	project_ui_draw_button(layer, plus_rect, "+", plus_hover, true)
	if clicked {
		if minus_hover do return -1
		if plus_hover do return 1
	}
	return 0
}

@(private = "file")
project_ui_slider_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	label: string,
	value: f32,
	min_v, max_v, step: f32,
	value_text: string,
	mx, my: f32,
	clicked: bool,
	dragging: ^bool,
) -> (next: f32, changed: bool) {
	next = value
	down := Core.engine_input_mouse_button_down(0)
	hovered := project_main_menu_rect_contains(row, mx, my)
	project_ui_rect(layer, row, hovered || dragging^ ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
	project_ui_text(layer, label, row.x + 12, row.y + 7, 15, {0.90, 0.94, 0.98, 1.0})

	track_x0 := row.x + 150
	track_x1 := row.x + row.w - 96
	hit := Demo_Menu_Rect{track_x0 - 8, row.y + 2, track_x1 - track_x0 + 16, row.h - 4}
	interactive := project_main_menu_rect_contains(hit, mx, my)
	if dragging^ && !down do dragging^ = false
	if clicked && interactive && down do dragging^ = true
	if dragging^ && down {
		next = project_ui_slider_value(mx, track_x0, track_x1, min_v, max_v, step)
		changed = next != value
	}

	track_y := row.y + (row.h - 6) * 0.5
	project_ui_rect(layer, Demo_Menu_Rect{track_x0, track_y, track_x1 - track_x0, 6}, {0.14, 0.20, 0.30, 1.0})
	t := clamp((next - min_v) / max(max_v - min_v, 1e-4), 0, 1)
	knob_x := track_x0 + (track_x1 - track_x0) * t
	// Always queue the fill rect: HUD widgets are reconciled by index, so a
	// conditional item would shift the rest of the panel's z-order.
	project_ui_rect(layer, Demo_Menu_Rect{track_x0, track_y, max(knob_x - track_x0, 0), 6}, {0.28, 0.58, 0.92, 1.0})
	project_ui_rect(layer, Demo_Menu_Rect{knob_x - 5, row.y + (row.h - 18) * 0.5, 10, 18}, {0.80, 0.90, 1.0, 1.0})
	value_w := project_ui_text_width(value_text, 14)
	project_ui_text(layer, value_text, row.x + row.w - 12 - value_w, row.y + 8, 14, {0.56, 0.82, 1.0, 1.0})
	return next, changed
}

@(private = "file")
project_ui_time_slider_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	label: string,
	value: f32,
	mx, my: f32,
	clicked: bool,
	dragging: ^bool,
) -> (next: f32, changed: bool) {
	value_text := fmt.tprintf("%.2f h", value)
	next, changed = project_ui_slider_row(
		layer, row, label, value, DEMO_SKY_TIME_MIN, DEMO_SKY_TIME_MAX, DEMO_SKY_TIME_STEP,
		value_text, mx, my, clicked, dragging,
	)
	if changed && next >= DEMO_SKY_TIME_MAX do next = DEMO_SKY_TIME_MAX - DEMO_SKY_TIME_STEP
	return next, changed
}

@(private = "file")
project_ui_season_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	value: Core.Climate_Season,
	mx, my: f32,
	clicked: bool,
) -> (next: Core.Climate_Season, changed: bool) {
	next = value
	hovered := project_main_menu_rect_contains(row, mx, my)
	project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
	project_ui_text(layer, "Season", row.x + 12, row.y + 7, 15, {0.90, 0.94, 0.98, 1.0})

	arrow_w := f32(28)
	value_w := f32(92)
	total_w := arrow_w * 2 + value_w + 8
	start_x := row.x + row.w - 12 - total_w
	prev_rect := Demo_Menu_Rect{start_x, row.y + 3, arrow_w, row.h - 6}
	next_rect := Demo_Menu_Rect{start_x + arrow_w + value_w + 8, row.y + 3, arrow_w, row.h - 6}
	prev_hover := project_main_menu_rect_contains(prev_rect, mx, my)
	next_hover := project_main_menu_rect_contains(next_rect, mx, my)
	project_ui_draw_button(layer, prev_rect, "<", prev_hover, true, false, 12)
	project_ui_draw_button(layer, next_rect, ">", next_hover, true, false, 12)

	count := Core.CLIMATE_SEASON_COUNT
	idx := clamp(int(value), 0, count - 1)
	name := DEMO_ENV_SEASON_NAMES[idx]
	name_w := project_ui_text_width(name, 15)
	text_x := start_x + arrow_w + 4 + (value_w - name_w) * 0.5
	project_ui_text(layer, name, text_x, row.y + 6, 15, {0.56, 0.82, 1.0, 1.0})
	if clicked {
		if prev_hover do return Core.Climate_Season((idx + count - 1) % count), true
		if next_hover do return Core.Climate_Season((idx + 1) % count), true
	}
	return value, false
}

@(private = "file")
project_ui_seed_field_row :: proc(
	layer: Core.HUD_Layer_Handle,
	row: Demo_Menu_Rect,
	seed: u64,
	mx, my: f32,
	clicked: bool,
) {
	ui := &PROJECT_MENU_UI
	hovered := project_main_menu_rect_contains(row, mx, my)
	project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
	project_ui_text(layer, "Day Seed", row.x + 12, row.y + 7, 15, {0.90, 0.94, 0.98, 1.0})

	reset_rect := Demo_Menu_Rect{row.x + row.w - 12 - 54, row.y + 4, 54, row.h - 8}
	rand_rect := Demo_Menu_Rect{reset_rect.x - 4 - 50, row.y + 4, 50, row.h - 8}
	field_rect := Demo_Menu_Rect{row.x + 150, row.y + 4, rand_rect.x - 8 - (row.x + 150), row.h - 8}
	reset_hover := project_main_menu_rect_contains(reset_rect, mx, my)
	rand_hover := project_main_menu_rect_contains(rand_rect, mx, my)
	field_hover := project_main_menu_rect_contains(field_rect, mx, my)
	project_ui_draw_button(layer, rand_rect, "RAND", rand_hover, true, false, 11)
	project_ui_draw_button(layer, reset_rect, "RESET", reset_hover, true, false, 11)

	field_colour: [4]f32 = ui.seed_editing ? [4]f32{0.06, 0.10, 0.17, 1.0} : [4]f32{0.03, 0.05, 0.09, 1.0}
	project_ui_rect(layer, field_rect, field_colour)
	outline: [4]f32 = {0.20, 0.30, 0.46, 0.75}
	if ui.seed_editing {
		outline = {0.42, 0.86, 0.48, 0.9}
	} else if field_hover {
		outline = {0.34, 0.50, 0.72, 0.85}
	}
	project_ui_outline(layer, field_rect, 1, outline)
	field_text: string
	if ui.seed_editing {
		field_text = fmt.tprintf("%s_", string(ui.seed_edit_text[:ui.seed_edit_len]))
	} else {
		field_text = fmt.tprintf("%d", seed)
	}
	project_ui_text(layer, field_text, field_rect.x + 8, field_rect.y + 4, 14, ui.seed_editing ? [4]f32{0.98, 0.99, 1.0, 1.0} : [4]f32{0.56, 0.82, 1.0, 1.0})

	if !clicked do return
	if reset_hover {
		project_menu_ui_cancel_seed_edit()
		project_ui_set_day_seed(0)
		return
	}
	if rand_hover {
		project_menu_ui_cancel_seed_edit()
		project_ui_set_day_seed(project_ui_random_day_seed(seed))
		return
	}
	if field_hover {
		if !ui.seed_editing do project_menu_ui_begin_seed_edit(seed)
		return
	}
	if ui.seed_editing {
		project_ui_commit_seed_edit()
	}
}

@(private = "file")
project_ui_draw_options_panel :: proc(
	layer: Core.HUD_Layer_Handle,
	panel: Demo_Menu_Rect,
	mx, my: f32,
	clicked: bool,
) {
	row_h := f32(28)
	row_gap := f32(6)
	y := panel.y + 60
	row_w := panel.w - 48
	row := Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if project_ui_toggle_row(layer, row, "Controls Hint", PROJECT_DEMO_OPTIONS.show_controls_hint, mx, my, clicked) {
		PROJECT_DEMO_OPTIONS.show_controls_hint = !PROJECT_DEMO_OPTIONS.show_controls_hint
	}
	y += row_h + row_gap
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if project_ui_toggle_row(layer, row, "Health Bars", PROJECT_DEMO_OPTIONS.show_health_bars, mx, my, clicked) {
		PROJECT_DEMO_OPTIONS.show_health_bars = !PROJECT_DEMO_OPTIONS.show_health_bars
	}
	y += row_h + row_gap
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	zoom_text := fmt.tprintf("%.1fx", PROJECT_DEMO_OPTIONS.scope_zoom)
	if dir := project_ui_number_row(layer, row, "Scope Zoom", zoom_text, mx, my, clicked); dir != 0 {
		PROJECT_DEMO_OPTIONS.scope_zoom = clamp(
			PROJECT_DEMO_OPTIONS.scope_zoom + f32(dir) * DEMO_OPTIONS_ZOOM_STEP,
			SCOPE_ZOOM_MIN,
			SCOPE_ZOOM_MAX,
		)
	}
	y += row_h + row_gap
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	fov_text := fmt.tprintf("%.0f deg", PROJECT_DEMO_OPTIONS.field_of_view)
	if dir := project_ui_number_row(layer, row, "Field of View", fov_text, mx, my, clicked); dir != 0 {
		PROJECT_DEMO_OPTIONS.field_of_view = clamp(
			PROJECT_DEMO_OPTIONS.field_of_view + f32(dir) * DEMO_OPTIONS_FOV_STEP,
			DEMO_OPTIONS_FOV_MIN,
			DEMO_OPTIONS_FOV_MAX,
		)
	}
	y += row_h + row_gap
	atmo := Core.atmosphere_settings_default()
	_ = Core.engine_renderer_atmosphere_settings(&atmo)
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if next, changed := project_ui_time_slider_row(
		layer, row, "Time of Day", atmo.time_of_day, mx, my, clicked,
		&PROJECT_MENU_UI.slider_drag,
	); changed {
		project_ui_set_time_of_day(next)
	}
	y += row_h + row_gap
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	project_ui_seed_field_row(layer, row, atmo.day_seed, mx, my, clicked)
	y += row_h + row_gap

	// Live seeded values fill the sliders until an override takes over, so the
	// panel opens showing the current temperatures and conditions.
	live_temp := Core.climate_normals(Core.climate_settings_default()).temp_mean_c
	live_wind := f32(0)
	live_precip := f32(0)
	state: Core.Weather_Runtime_State
	if Core.engine_renderer_weather_state(&state) {
		live_temp = state.weather.ambient_temp_c
		live_wind = state.weather.wind_speed
		// Dust is a wind-lifted driver, not precipitation for the slider.
		live_precip = state.weather.precip_type == .Dust ? 0.0 : state.weather.precip_intensity
	}
	season := Core.Climate_Season.Summer
	climate: Core.Climate_Settings
	if Core.engine_renderer_climate_settings(&climate) do season = climate.season
	if PROJECT_DEMO_ENV.season_override do season = PROJECT_DEMO_ENV.season
	env := &PROJECT_DEMO_ENV

	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if next, changed := project_ui_season_row(layer, row, season, mx, my, clicked); changed {
		project_ui_set_season(next)
	}
	y += row_h + row_gap

	temp_value := live_temp
	if env.temperature_override do temp_value = env.temperature_c
	temp_text := fmt.tprintf("%.1f C", temp_value)
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if next, changed := project_ui_slider_row(
		layer, row, "Temperature", temp_value, DEMO_ENV_TEMP_MIN, DEMO_ENV_TEMP_MAX,
		DEMO_ENV_TEMP_STEP, temp_text, mx, my, clicked, &PROJECT_MENU_UI.slider_drag,
	); changed {
		project_ui_set_temperature_override(next)
	}
	y += row_h + row_gap

	wind_value := live_wind
	if env.wind_override do wind_value = env.wind_speed
	wind_text := fmt.tprintf("%.1f m/s", wind_value)
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if next, changed := project_ui_slider_row(
		layer, row, "Wind", wind_value, DEMO_ENV_WIND_MIN, DEMO_ENV_WIND_MAX,
		DEMO_ENV_WIND_STEP, wind_text, mx, my, clicked, &PROJECT_MENU_UI.slider_drag,
	); changed {
		project_ui_set_wind_override(next)
	}
	y += row_h + row_gap

	precip_value := live_precip
	if env.precip_override do precip_value = env.precip_intensity
	precip_text := fmt.tprintf("%.2f", precip_value)
	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	if next, changed := project_ui_slider_row(
		layer, row, "Precipitation", precip_value, DEMO_ENV_PRECIP_MIN, DEMO_ENV_PRECIP_MAX,
		DEMO_ENV_PRECIP_STEP, precip_text, mx, my, clicked, &PROJECT_MENU_UI.slider_drag,
	); changed {
		project_ui_set_precip_override(next)
	}
	y += row_h + row_gap

	row = Demo_Menu_Rect{panel.x + 24, y, row_w, row_h}
	has_overrides := project_ui_env_has_overrides()
	reset_hover := project_main_menu_rect_contains(row, mx, my)
	project_ui_draw_button(layer, row, "RESET WEATHER OVERRIDES", reset_hover, has_overrides, false, 13)
	if clicked && reset_hover && has_overrides {
		project_ui_reset_env_overrides()
	}
	y += row_h + 8

	hint_a := "Seed 0 keeps the authored look; time cycles automatically."
	hint_b := "Click the seed to edit it; RESET restores seeded season and weather."
	project_ui_text(
		layer,
		hint_a,
		panel.x + (panel.w - project_ui_text_width(hint_a, 12)) * 0.5,
		y,
		12,
		{0.62, 0.68, 0.76, 1.0},
	)
	project_ui_text(
		layer,
		hint_b,
		panel.x + (panel.w - project_ui_text_width(hint_b, 12)) * 0.5,
		y + 17,
		12,
		{0.62, 0.68, 0.76, 1.0},
	)
}

// -- Graphics settings panel -------------------------------------------------

Demo_Graphics_Field :: enum u32 {
	Resolution_Scale,
	Vsync_Mode,
	Frame_Limit,
	Anti_Aliasing,
	Cmaa2_Extra_Sharpness,
	Cmaa2_Geometry_Edges,
	Cmaa2_Geometry_Threshold,
	Cmaa2_Edge_Threshold,
	Upscaling,
	Lod_Bias,
	Lod_Count,
	Depth_Prepass,
	Specular_Antialiasing,
	Shadow_Quality,
	Static_Shadow_Cache,
	Shadow_Max_Distance,
	Shadow_Light_Angular_Deg,
	Shadow_Softness,
	Shadow_Blend_Band,
	Gtao_Slices,
	Gtao_Steps,
	Particles_Enabled,
	Particle_Budget,
	Particle_Quality,
	Hiz_Occlusion,
	Frustum_Culling,
	Cone_Culling,
	Morton_Clustering,
	Light_Tiles,
	Async_Compute_Cull,
	Descriptor_Backend,
	Terrain_Quality,
	Terrain_View_Distance,
	Terrain_Lod_Subdivide,
	Terrain_Lod_Bias,
	Terrain_Chunk_Cells,
	Count,
}

DEMO_GRAPHICS_PAGE_ROWS :: 10

project_graphics_row_label :: proc(field: Demo_Graphics_Field) -> string {
	switch field {
	case .Resolution_Scale: return "Resolution Scale"
	case .Vsync_Mode: return "V-Sync"
	case .Frame_Limit: return "Frame Limit"
	case .Anti_Aliasing: return "Anti-Aliasing"
	case .Cmaa2_Extra_Sharpness: return "CMAA2 Extra Sharpness"
	case .Cmaa2_Geometry_Edges: return "CMAA2 Geometry Edges"
	case .Cmaa2_Geometry_Threshold: return "CMAA2 Geometry Threshold"
	case .Cmaa2_Edge_Threshold: return "CMAA2 Edge Threshold"
	case .Upscaling: return "Upscaling"
	case .Lod_Bias: return "LOD Bias"
	case .Lod_Count: return "LOD Count"
	case .Depth_Prepass: return "Depth Prepass"
	case .Specular_Antialiasing: return "Specular Antialiasing"
	case .Shadow_Quality: return "Shadow Quality"
	case .Static_Shadow_Cache: return "Static Shadow Cache"
	case .Shadow_Max_Distance: return "Shadow Max Distance"
	case .Shadow_Light_Angular_Deg: return "Shadow Light Angular (deg)"
	case .Shadow_Softness: return "Shadow Softness"
	case .Shadow_Blend_Band: return "Shadow Blend Band"
	case .Gtao_Slices: return "GTAO Slices"
	case .Gtao_Steps: return "GTAO Steps"
	case .Particles_Enabled: return "Particles Enabled"
	case .Particle_Budget: return "Particle Budget"
	case .Particle_Quality: return "Particle Quality"
	case .Hiz_Occlusion: return "Hi-Z Occlusion"
	case .Frustum_Culling: return "Frustum Culling"
	case .Cone_Culling: return "Cone Culling"
	case .Morton_Clustering: return "Morton Clustering"
	case .Light_Tiles: return "Light Tiles"
	case .Async_Compute_Cull: return "Async Compute Cull (restart)"
	case .Descriptor_Backend: return "Descriptor Backend"
	case .Terrain_Quality: return "Terrain Quality"
	case .Terrain_View_Distance: return "Terrain View Distance"
	case .Terrain_Lod_Subdivide: return "Terrain LOD Subdivide"
	case .Terrain_Lod_Bias: return "Terrain LOD Bias"
	case .Terrain_Chunk_Cells: return "Terrain Chunk Cells"
	case .Count:
	}
	return ""
}

project_graphics_row_readonly :: proc(field: Demo_Graphics_Field) -> bool {
	return field == .Descriptor_Backend || field == .Upscaling
}

Demo_Graphics_Widget :: enum u8 {
	Number,
	Toggle,
	Menu,
	Readonly,
}

project_graphics_row_widget :: proc(field: Demo_Graphics_Field) -> Demo_Graphics_Widget {
	switch field {
	case .Resolution_Scale, .Cmaa2_Geometry_Threshold, .Cmaa2_Edge_Threshold,
	     .Lod_Bias, .Lod_Count, .Shadow_Max_Distance, .Shadow_Light_Angular_Deg,
	     .Shadow_Softness, .Shadow_Blend_Band, .Gtao_Slices, .Gtao_Steps,
	     .Particle_Budget, .Terrain_View_Distance, .Terrain_Lod_Subdivide,
	     .Terrain_Lod_Bias, .Terrain_Chunk_Cells:
		return .Number
	case .Cmaa2_Extra_Sharpness, .Cmaa2_Geometry_Edges, .Depth_Prepass,
	     .Specular_Antialiasing, .Static_Shadow_Cache, .Particles_Enabled,
	     .Hiz_Occlusion, .Frustum_Culling, .Cone_Culling, .Morton_Clustering,
	     .Light_Tiles, .Async_Compute_Cull:
		return .Toggle
	case .Vsync_Mode, .Frame_Limit, .Anti_Aliasing, .Shadow_Quality,
	     .Particle_Quality, .Terrain_Quality:
		return .Menu
	case .Upscaling, .Descriptor_Backend, .Count:
		return .Readonly
	}
	return .Readonly
}

DEMO_GRAPHICS_FRAME_LIMITS := [6]u32{0, 30, 60, 120, 144, 240}
DEMO_GRAPHICS_FRAME_LIMIT_NAMES := [6]string{"Uncapped", "30 FPS", "60 FPS", "120 FPS", "144 FPS", "240 FPS"}
DEMO_GRAPHICS_AA_NAMES := [9]string{"Off", "FXAA", "MSAA 2x", "MSAA 4x", "SMAA", "SMAA Depth", "CMAA2", "MSAA 2x + SMAA", "MSAA 4x + SMAA"}
DEMO_GRAPHICS_SHADOW_NAMES := [4]string{"Off", "Low", "Medium", "High"}
DEMO_GRAPHICS_PARTICLE_QUALITY_NAMES := [3]string{"Low", "Medium", "High"}
DEMO_GRAPHICS_TERRAIN_QUALITY_PRESETS := [5]Core.Terrain_Quality{.Inherit, .Low, .Medium, .High, .Custom}
DEMO_GRAPHICS_TERRAIN_QUALITY_NAMES := [5]string{"Inherit", "Low", "Medium", "High", "Custom"}

project_graphics_menu_count :: proc(field: Demo_Graphics_Field) -> int {
	#partial switch field {
	case .Vsync_Mode: return 3
	case .Frame_Limit: return len(DEMO_GRAPHICS_FRAME_LIMITS)
	case .Anti_Aliasing: return len(DEMO_GRAPHICS_AA_NAMES)
	case .Shadow_Quality: return len(DEMO_GRAPHICS_SHADOW_NAMES)
	case .Particle_Quality: return len(DEMO_GRAPHICS_PARTICLE_QUALITY_NAMES)
	case .Terrain_Quality: return len(DEMO_GRAPHICS_TERRAIN_QUALITY_NAMES)
	}
	return 0
}

project_graphics_menu_name :: proc(field: Demo_Graphics_Field, index: int) -> string {
	if index < 0 do return ""
	#partial switch field {
	case .Vsync_Mode:
		switch Core.Vsync_Mode(index) {
		case .Off: return "Off"
		case .Mailbox: return "Mailbox"
		case .Fifo: return "FIFO"
		}
	case .Frame_Limit:
		if index < len(DEMO_GRAPHICS_FRAME_LIMIT_NAMES) do return DEMO_GRAPHICS_FRAME_LIMIT_NAMES[index]
	case .Anti_Aliasing:
		if index < len(DEMO_GRAPHICS_AA_NAMES) do return DEMO_GRAPHICS_AA_NAMES[index]
	case .Shadow_Quality:
		if index < len(DEMO_GRAPHICS_SHADOW_NAMES) do return DEMO_GRAPHICS_SHADOW_NAMES[index]
	case .Particle_Quality:
		if index < len(DEMO_GRAPHICS_PARTICLE_QUALITY_NAMES) do return DEMO_GRAPHICS_PARTICLE_QUALITY_NAMES[index]
	case .Terrain_Quality:
		if index < len(DEMO_GRAPHICS_TERRAIN_QUALITY_NAMES) do return DEMO_GRAPHICS_TERRAIN_QUALITY_NAMES[index]
	}
	return ""
}

project_graphics_menu_selected :: proc(
	settings: ^Core.Graphics_Settings,
	field: Demo_Graphics_Field,
) -> int {
	if settings == nil do return 0
	#partial switch field {
	case .Vsync_Mode:
		return int(settings.vsync_mode)
	case .Frame_Limit:
		for limit, i in DEMO_GRAPHICS_FRAME_LIMITS {
			if limit == settings.frame_limit do return i
		}
		return 0
	case .Anti_Aliasing:
		return int(settings.aa)
	case .Shadow_Quality:
		return int(Core.graphics_settings_shadow_quality(settings))
	case .Particle_Quality:
		return clamp(int(settings.particle_quality), 0, len(DEMO_GRAPHICS_PARTICLE_QUALITY_NAMES) - 1)
	case .Terrain_Quality:
		for preset, i in DEMO_GRAPHICS_TERRAIN_QUALITY_PRESETS {
			if preset == settings.terrain_quality do return i
		}
		return 0
	}
	return 0
}

project_graphics_menu_select :: proc(
	settings: ^Core.Graphics_Settings,
	field: Demo_Graphics_Field,
	index: int,
) -> bool {
	if settings == nil do return false
	if index < 0 || index >= project_graphics_menu_count(field) do return false
	#partial switch field {
	case .Vsync_Mode:
		settings.vsync_mode = Core.Vsync_Mode(index)
	case .Frame_Limit:
		settings.frame_limit = DEMO_GRAPHICS_FRAME_LIMITS[index]
	case .Anti_Aliasing:
		settings.aa = Core.Anti_Aliasing_Mode(index)
	case .Shadow_Quality:
		Core.graphics_settings_set_shadow_quality(settings, Core.Shadow_Quality(index))
	case .Particle_Quality:
		settings.particle_quality = u32(index)
	case .Terrain_Quality:
		Core.graphics_settings_set_terrain_quality(settings, DEMO_GRAPHICS_TERRAIN_QUALITY_PRESETS[index])
	case .Resolution_Scale, .Cmaa2_Extra_Sharpness, .Cmaa2_Geometry_Edges,
	     .Cmaa2_Geometry_Threshold, .Cmaa2_Edge_Threshold, .Upscaling, .Lod_Bias,
	     .Lod_Count, .Depth_Prepass, .Specular_Antialiasing, .Static_Shadow_Cache,
	     .Shadow_Max_Distance, .Shadow_Light_Angular_Deg, .Shadow_Softness,
	     .Shadow_Blend_Band, .Gtao_Slices, .Gtao_Steps, .Particles_Enabled,
	     .Particle_Budget, .Hiz_Occlusion, .Frustum_Culling, .Cone_Culling,
	     .Morton_Clustering, .Light_Tiles, .Async_Compute_Cull,
	     .Descriptor_Backend, .Terrain_View_Distance, .Terrain_Lod_Subdivide,
	     .Terrain_Lod_Bias, .Terrain_Chunk_Cells, .Count:
		return false
	}
	return true
}

@(private = "file")
project_graphics_row_bool :: proc(settings: ^Core.Graphics_Settings, field: Demo_Graphics_Field) -> bool {
	if settings == nil do return false
	#partial switch field {
	case .Cmaa2_Extra_Sharpness: return settings.cmaa2_extra_sharpness
	case .Cmaa2_Geometry_Edges: return settings.cmaa2_geometry_edges
	case .Depth_Prepass: return settings.depth_prepass
	case .Specular_Antialiasing: return settings.specular_antialiasing
	case .Static_Shadow_Cache: return settings.static_shadow_cache
	case .Particles_Enabled: return settings.particles_enabled
	case .Hiz_Occlusion: return settings.hiz_occlusion
	case .Frustum_Culling: return settings.frustum_culling
	case .Cone_Culling: return settings.cone_culling
	case .Morton_Clustering: return settings.morton_clustering
	case .Light_Tiles: return settings.light_tiles
	case .Async_Compute_Cull: return settings.async_compute_cull
	}
	return false
}

@(private = "file")
project_graphics_aa_name :: proc(aa: Core.Anti_Aliasing_Mode) -> string {
	switch aa {
	case .Off: return "Off"
	case .Fxaa: return "FXAA"
	case .Msaa2x: return "MSAA 2x"
	case .Msaa4x: return "MSAA 4x"
	case .Smaa: return "SMAA"
	case .SmaaDepth: return "SMAA Depth"
	case .Cmaa2: return "CMAA2"
	case .Msaa2xSmaa: return "MSAA 2x + SMAA"
	case .Msaa4xSmaa: return "MSAA 4x + SMAA"
	}
	return "?"
}

project_graphics_row_value :: proc(settings: ^Core.Graphics_Settings, field: Demo_Graphics_Field) -> string {
	switch field {
	case .Resolution_Scale: return fmt.tprintf("%.2f", settings.resolution_scale)
	case .Vsync_Mode:
		switch settings.vsync_mode {
		case .Off: return "Off"
		case .Mailbox: return "Mailbox"
		case .Fifo: return "FIFO"
		}
	case .Frame_Limit: return settings.frame_limit == 0 ? "Uncapped" : fmt.tprintf("%d", settings.frame_limit)
	case .Anti_Aliasing: return project_graphics_aa_name(settings.aa)
	case .Cmaa2_Extra_Sharpness: return settings.cmaa2_extra_sharpness ? "On" : "Off"
	case .Cmaa2_Geometry_Edges: return settings.cmaa2_geometry_edges ? "On" : "Off"
	case .Cmaa2_Geometry_Threshold: return fmt.tprintf("%.2f", settings.cmaa2_geometry_threshold)
	case .Cmaa2_Edge_Threshold: return fmt.tprintf("%.2f", settings.cmaa2_edge_threshold)
	case .Upscaling:
		switch settings.upscaling {
		case .Off: return "Off"
		case .Fsr1: return "FSR1"
		case .Dlss: return "DLSS"
		}
	case .Lod_Bias: return fmt.tprintf("%.2f", settings.lod_bias)
	case .Lod_Count: return fmt.tprintf("%d", settings.lod_count)
	case .Depth_Prepass: return settings.depth_prepass ? "On" : "Off"
	case .Specular_Antialiasing: return settings.specular_antialiasing ? "On" : "Off"
	case .Shadow_Quality:
		switch Core.graphics_settings_shadow_quality(settings) {
		case .Off: return "Off"
		case .Low: return "Low"
		case .Medium: return "Medium"
		case .High: return "High"
		}
	case .Static_Shadow_Cache: return settings.static_shadow_cache ? "On" : "Off"
	case .Shadow_Max_Distance: return fmt.tprintf("%.0f m", settings.shadow_max_distance)
	case .Shadow_Light_Angular_Deg: return fmt.tprintf("%.2f", settings.shadow_light_angular_deg)
	case .Shadow_Softness: return fmt.tprintf("%.2f", settings.shadow_softness)
	case .Shadow_Blend_Band: return fmt.tprintf("%.2f", settings.shadow_blend_band)
	case .Gtao_Slices: return fmt.tprintf("%d", settings.gtao_slices)
	case .Gtao_Steps: return fmt.tprintf("%d", settings.gtao_steps)
	case .Particles_Enabled: return settings.particles_enabled ? "On" : "Off"
	case .Particle_Budget: return fmt.tprintf("%d", settings.particle_budget)
	case .Particle_Quality:
		switch settings.particle_quality {
		case 0: return "Low"
		case 1: return "Medium"
		case: return "High"
		}
	case .Hiz_Occlusion: return settings.hiz_occlusion ? "On" : "Off"
	case .Frustum_Culling: return settings.frustum_culling ? "On" : "Off"
	case .Cone_Culling: return settings.cone_culling ? "On" : "Off"
	case .Morton_Clustering: return settings.morton_clustering ? "On" : "Off"
	case .Light_Tiles: return settings.light_tiles ? "On" : "Off"
	case .Async_Compute_Cull: return settings.async_compute_cull ? "On" : "Off"
	case .Descriptor_Backend: return settings.descriptor_backend == 1 ? "Descriptor Buffer" : "Descriptor Sets"
	case .Terrain_Quality:
		switch settings.terrain_quality {
		case .Inherit: return "Inherit"
		case .Off: return "Off"
		case .Low: return "Low"
		case .Medium: return "Medium"
		case .High: return "High"
		case .Custom: return "Custom"
		}
	case .Terrain_View_Distance: return fmt.tprintf("%.0f m", settings.terrain_view_distance)
	case .Terrain_Lod_Subdivide: return fmt.tprintf("%.2f", settings.terrain_lod_subdivide)
	case .Terrain_Lod_Bias: return fmt.tprintf("%.2f", settings.terrain_lod_bias)
	case .Terrain_Chunk_Cells: return fmt.tprintf("%.0f", settings.terrain_chunk_cells)
	case .Count:
	}
	return ""
}

@(private = "file")
project_graphics_step_f32 :: proc(value: ^f32, direction: int, step: f32, lo, hi: f32) {
	value^ = clamp(value^ + f32(direction) * step, lo, hi)
}

@(private = "file")
project_graphics_cycle_i32 :: proc(value: ^i32, direction: int, lo, hi: i32) {
	span := hi - lo + 1
	if span <= 0 do return
	v := (value^ - lo + i32(direction)) % span
	if v < 0 do v += span
	value^ = lo + v
}

@(private = "file")
project_graphics_cycle_u32 :: proc(value: ^u32, direction: int, lo, hi: u32) {
	span := i32(hi - lo + 1)
	if span <= 0 do return
	v := (i32(value^) - i32(lo) + i32(direction)) % span
	if v < 0 do v += span
	value^ = lo + u32(v)
}

@(private = "file")
project_graphics_cycle_u8 :: proc(value: ^u8, direction: int, lo, hi: u8) {
	span := i32(hi - lo + 1)
	if span <= 0 do return
	v := (i32(value^) - i32(lo) + i32(direction)) % span
	if v < 0 do v += span
	value^ = lo + u8(v)
}

project_graphics_adjust :: proc(
	settings: ^Core.Graphics_Settings,
	field: Demo_Graphics_Field,
	direction: int,
) -> bool {
	if settings == nil || project_graphics_row_readonly(field) do return false
	switch field {
	case .Resolution_Scale:
		project_graphics_step_f32(&settings.resolution_scale, direction, 0.05, 0.25, 2.0)
	case .Vsync_Mode: project_graphics_cycle_u8(cast(^u8)&settings.vsync_mode, direction, 0, 2)
	case .Frame_Limit:
		limits := [6]u32{0, 30, 60, 120, 144, 240}
		idx := 0
		for limit, i in limits do if limit == settings.frame_limit do idx = i
		idx = (idx + direction + len(limits)) % len(limits)
		settings.frame_limit = limits[idx]
	case .Anti_Aliasing: project_graphics_cycle_u8(cast(^u8)&settings.aa, direction, 0, u8(Core.Anti_Aliasing_Mode.Msaa4xSmaa))
	case .Cmaa2_Extra_Sharpness: settings.cmaa2_extra_sharpness = !settings.cmaa2_extra_sharpness
	case .Cmaa2_Geometry_Edges: settings.cmaa2_geometry_edges = !settings.cmaa2_geometry_edges
	case .Cmaa2_Geometry_Threshold: project_graphics_step_f32(&settings.cmaa2_geometry_threshold, direction, 0.05, 0.0, 2.0)
	case .Cmaa2_Edge_Threshold: project_graphics_step_f32(&settings.cmaa2_edge_threshold, direction, 0.05, 0.0, 2.0)
	case .Upscaling: return false
	case .Lod_Bias: project_graphics_step_f32(&settings.lod_bias, direction, 0.25, -8.0, 8.0)
	case .Lod_Count:
		if direction > 0 {
			if settings.lod_count < 8 do settings.lod_count += 1
		} else if settings.lod_count > 1 {
			settings.lod_count -= 1
		}
	case .Depth_Prepass: settings.depth_prepass = !settings.depth_prepass
	case .Specular_Antialiasing: settings.specular_antialiasing = !settings.specular_antialiasing
	case .Shadow_Quality:
		q := i32(Core.graphics_settings_shadow_quality(settings))
		project_graphics_cycle_i32(&q, direction, 0, 3)
		Core.graphics_settings_set_shadow_quality(settings, Core.Shadow_Quality(q))
	case .Static_Shadow_Cache: settings.static_shadow_cache = !settings.static_shadow_cache
	case .Shadow_Max_Distance: project_graphics_step_f32(&settings.shadow_max_distance, direction, 5.0, 0.0, 2000.0)
	case .Shadow_Light_Angular_Deg: project_graphics_step_f32(&settings.shadow_light_angular_deg, direction, 0.05, 0.01, 10.0)
	case .Shadow_Softness: project_graphics_step_f32(&settings.shadow_softness, direction, 0.05, 0.0, 4.0)
	case .Shadow_Blend_Band: project_graphics_step_f32(&settings.shadow_blend_band, direction, 0.05, 0.0, 1.0)
	case .Gtao_Slices:
		project_graphics_cycle_u32(&settings.gtao_slices, direction, 1, 8)
	case .Gtao_Steps:
		project_graphics_cycle_u32(&settings.gtao_steps, direction, 1, 16)
	case .Particles_Enabled: settings.particles_enabled = !settings.particles_enabled
	case .Particle_Budget:
		if direction > 0 {
			settings.particle_budget = min(settings.particle_budget + 1000, u32(1000000))
		} else {
			settings.particle_budget = settings.particle_budget > 1000 ? settings.particle_budget - 1000 : 0
		}
	case .Particle_Quality: project_graphics_cycle_u32(&settings.particle_quality, direction, 0, 2)
	case .Hiz_Occlusion: settings.hiz_occlusion = !settings.hiz_occlusion
	case .Frustum_Culling: settings.frustum_culling = !settings.frustum_culling
	case .Cone_Culling: settings.cone_culling = !settings.cone_culling
	case .Morton_Clustering: settings.morton_clustering = !settings.morton_clustering
	case .Light_Tiles: settings.light_tiles = !settings.light_tiles
	case .Async_Compute_Cull: settings.async_compute_cull = !settings.async_compute_cull
	case .Descriptor_Backend: return false
	case .Terrain_Quality:
		q := i32(Core.graphics_settings_terrain_quality(settings))
		// Cycle through the user-facing presets only (skip the debug Off).
		presets := [5]i32{0, 2, 3, 4, 5}
		idx := 0
		for preset, i in presets do if preset == q do idx = i
		idx = (idx + direction + len(presets)) % len(presets)
		Core.graphics_settings_set_terrain_quality(settings, Core.Terrain_Quality(presets[idx]))
	case .Terrain_View_Distance: project_graphics_step_f32(&settings.terrain_view_distance, direction, 10.0, 0.0, 10000.0)
	case .Terrain_Lod_Subdivide: project_graphics_step_f32(&settings.terrain_lod_subdivide, direction, 0.1, 0.1, 4.0)
	case .Terrain_Lod_Bias: project_graphics_step_f32(&settings.terrain_lod_bias, direction, 0.25, -8.0, 0.0)
	case .Terrain_Chunk_Cells: project_graphics_step_f32(&settings.terrain_chunk_cells, direction, 4.0, 0.0, 512.0)
	case .Count: return false
	}
	return true
}

GRAPHICS_ROW_H :: f32(30)
GRAPHICS_ROW_GAP :: f32(2)
GRAPHICS_ROW_TOP :: f32(58)
GRAPHICS_OPTION_H :: f32(26)
GRAPHICS_MENU_W :: f32(190)

@(private = "file")
project_graphics_row_rect :: proc(panel: Demo_Menu_Rect, row_i: int) -> Demo_Menu_Rect {
	return Demo_Menu_Rect{
		panel.x + 20,
		panel.y + GRAPHICS_ROW_TOP + f32(row_i) * (GRAPHICS_ROW_H + GRAPHICS_ROW_GAP),
		panel.w - 40,
		GRAPHICS_ROW_H,
	}
}

@(private = "file")
project_graphics_menu_rect :: proc(row: Demo_Menu_Rect) -> Demo_Menu_Rect {
	w := min(GRAPHICS_MENU_W, row.w * 0.45)
	return Demo_Menu_Rect{row.x + row.w - 10 - w, row.y + 3, w, row.h - 6}
}

@(private = "file")
project_graphics_dropdown_rect :: proc(
	panel: Demo_Menu_Rect,
	row: Demo_Menu_Rect,
	option_count: int,
) -> Demo_Menu_Rect {
	menu := project_graphics_menu_rect(row)
	h := f32(option_count) * GRAPHICS_OPTION_H + 4
	y := row.y + row.h + 2
	if y + h > panel.y + panel.h - 78 do y = max(row.y - h - 2, panel.y + 50)
	return Demo_Menu_Rect{menu.x, y, menu.w, h}
}

@(private = "file")
project_graphics_option_rect :: proc(popup: Demo_Menu_Rect, index: int) -> Demo_Menu_Rect {
	return Demo_Menu_Rect{
		popup.x + 2,
		popup.y + 2 + f32(index) * GRAPHICS_OPTION_H,
		popup.w - 4,
		GRAPHICS_OPTION_H,
	}
}

@(private = "file")
project_graphics_commit :: proc(settings: ^Core.Graphics_Settings) {
	if settings == nil do return
	_ = Core.engine_renderer_set_graphics_settings(settings)
	_ = Core.engine_renderer_graphics_settings(settings)
}

@(private = "file")
project_ui_draw_graphics_panel :: proc(
	layer: Core.HUD_Layer_Handle,
	panel: Demo_Menu_Rect,
	mx, my: f32,
	clicked: bool,
) {
	settings: Core.Graphics_Settings
	available := Core.engine_renderer_graphics_settings(&settings)
	row_count := int(Demo_Graphics_Field.Count)
	page_count := max((row_count + DEMO_GRAPHICS_PAGE_ROWS - 1) / DEMO_GRAPHICS_PAGE_ROWS, 1)
	page := clamp(PROJECT_MENU_UI.graphics_page, 0, page_count - 1)
	PROJECT_MENU_UI.graphics_page = page

	if !available {
		PROJECT_MENU_UI.graphics_dropdown_open = false
		project_ui_text(layer, "Graphics settings unavailable.", 0, panel.y + 72, 14, {0.76, 0.60, 0.60, 1.0}, .Top_Center)
		return
	}

	first_row := page * DEMO_GRAPHICS_PAGE_ROWS
	use_click := clicked

	// Resolve an open dropdown before drawing rows so option clicks are not
	// also interpreted as clicks on the rows underneath the popup.
	if PROJECT_MENU_UI.graphics_dropdown_open {
		field_idx := PROJECT_MENU_UI.graphics_dropdown
		field := Demo_Graphics_Field(field_idx)
		row_i := field_idx - first_row
		count := project_graphics_menu_count(field)
		if row_i < 0 || row_i >= DEMO_GRAPHICS_PAGE_ROWS || field_idx >= row_count || count <= 0 {
			PROJECT_MENU_UI.graphics_dropdown_open = false
			PROJECT_MENU_UI.graphics_dropdown = -1
		} else if clicked {
			row := project_graphics_row_rect(panel, row_i)
			popup := project_graphics_dropdown_rect(panel, row, count)
			picked := -1
			for i in 0 ..< count {
				if project_main_menu_rect_contains(project_graphics_option_rect(popup, i), mx, my) {
					picked = i
					break
				}
			}
			if picked >= 0 {
				if project_graphics_menu_select(&settings, field, picked) do project_graphics_commit(&settings)
				PROJECT_MENU_UI.graphics_dropdown_open = false
				PROJECT_MENU_UI.graphics_dropdown = -1
				use_click = false
			} else if !project_main_menu_rect_contains(project_graphics_menu_rect(row), mx, my) {
				// Clicking outside closes the menu and is consumed for this frame.
				PROJECT_MENU_UI.graphics_dropdown_open = false
				PROJECT_MENU_UI.graphics_dropdown = -1
				use_click = false
			}
		}
	}

	for row_i in 0 ..< DEMO_GRAPHICS_PAGE_ROWS {
		idx := first_row + row_i
		if idx >= row_count do break
		field := Demo_Graphics_Field(idx)
		row := project_graphics_row_rect(panel, row_i)
		hovered := project_main_menu_rect_contains(row, mx, my)
		project_ui_rect(layer, row, hovered ? [4]f32{0.11, 0.17, 0.27, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
		project_ui_text(layer, project_graphics_row_label(field), row.x + 10, row.y + 6, 13, {0.90, 0.94, 0.98, 1.0})

		switch project_graphics_row_widget(field) {
		case .Readonly:
			value_text := project_graphics_row_value(&settings, field)
			value_w := project_ui_text_width(value_text, 13)
			project_ui_text(layer, value_text, row.x + row.w - 16 - value_w, row.y + 6, 13, {0.62, 0.68, 0.76, 1.0})
		case .Number:
			value_text := project_graphics_row_value(&settings, field)
			value_w := project_ui_text_width(value_text, 13)
			project_ui_text(layer, value_text, row.x + row.w - 82 - value_w, row.y + 6, 13, {0.56, 0.82, 1.0, 1.0})
			minus_rect := Demo_Menu_Rect{row.x + row.w - 74, row.y + 4, 22, row.h - 8}
			plus_rect := Demo_Menu_Rect{row.x + row.w - 46, row.y + 4, 22, row.h - 8}
			minus_hover := project_main_menu_rect_contains(minus_rect, mx, my)
			plus_hover := project_main_menu_rect_contains(plus_rect, mx, my)
			project_ui_draw_button(layer, minus_rect, "-", minus_hover, true)
			project_ui_draw_button(layer, plus_rect, "+", plus_hover, true)
			if use_click {
				adjusted := false
				if minus_hover {
					adjusted = project_graphics_adjust(&settings, field, -1)
				} else if plus_hover {
					adjusted = project_graphics_adjust(&settings, field, 1)
				}
				if adjusted do project_graphics_commit(&settings)
			}
		case .Toggle:
			enabled := project_graphics_row_bool(&settings, field)
			box_size := f32(16)
			box_x := row.x + row.w - 12 - box_size
			box_y := row.y + (row.h - box_size) * 0.5
			state_text := enabled ? "On" : "Off"
			state_w := project_ui_text_width(state_text, 13)
			state_colour := enabled ? [4]f32{0.42, 0.86, 0.48, 1.0} : [4]f32{0.62, 0.68, 0.76, 1.0}
			project_ui_text(layer, state_text, box_x - 8 - state_w, row.y + 6, 13, state_colour)
			box_rect := Demo_Menu_Rect{box_x, box_y, box_size, box_size}
			project_ui_rect(layer, box_rect, enabled ? [4]f32{0.16, 0.52, 0.82, 1.0} : [4]f32{0.08, 0.12, 0.19, 1.0})
			project_ui_outline(layer, box_rect, 1, {0.34, 0.50, 0.72, 0.8})
			if enabled {
				project_ui_rect(layer, Demo_Menu_Rect{box_x + 4, box_y + 4, box_size - 8, box_size - 8}, {0.92, 0.97, 1.0, 1.0})
			}
			if use_click && hovered {
				if project_graphics_adjust(&settings, field, 1) do project_graphics_commit(&settings)
			}
		case .Menu:
			menu_rect := project_graphics_menu_rect(row)
			menu_hover := project_main_menu_rect_contains(menu_rect, mx, my)
			open := PROJECT_MENU_UI.graphics_dropdown_open && PROJECT_MENU_UI.graphics_dropdown == idx
			menu_colour: [4]f32 = {0.12, 0.20, 0.32, 1.0}
			if open {
				menu_colour = {0.16, 0.30, 0.50, 1.0}
			} else if menu_hover {
				menu_colour = {0.20, 0.34, 0.52, 1.0}
			}
			project_ui_rect(layer, menu_rect, menu_colour)
			project_ui_outline(layer, menu_rect, 1, {0.34, 0.50, 0.72, 0.75})
			value_text := project_graphics_row_value(&settings, field)
			project_ui_text(layer, value_text, menu_rect.x + 10, menu_rect.y + 5, 13, {0.94, 0.97, 1.0, 1.0})
			arrow_w := project_ui_text_width("v", 12)
			project_ui_text(layer, "v", menu_rect.x + menu_rect.w - 8 - arrow_w, menu_rect.y + 6, 12, {0.70, 0.80, 0.94, 1.0})
			if use_click && menu_hover {
				if open {
					PROJECT_MENU_UI.graphics_dropdown_open = false
					PROJECT_MENU_UI.graphics_dropdown = -1
				} else {
					PROJECT_MENU_UI.graphics_dropdown_open = true
					PROJECT_MENU_UI.graphics_dropdown = idx
				}
			}
		}
	}

	if PROJECT_MENU_UI.graphics_dropdown_open {
		field_idx := PROJECT_MENU_UI.graphics_dropdown
		row_i := field_idx - first_row
		field := Demo_Graphics_Field(field_idx)
		count := project_graphics_menu_count(field)
		if row_i >= 0 && row_i < DEMO_GRAPHICS_PAGE_ROWS && field_idx < row_count && count > 0 {
			row := project_graphics_row_rect(panel, row_i)
			popup := project_graphics_dropdown_rect(panel, row, count)
			project_ui_rect(layer, popup, {0.03, 0.05, 0.09, 0.99})
			project_ui_outline(layer, popup, 1, {0.34, 0.50, 0.72, 0.85})
			selected := project_graphics_menu_selected(&settings, field)
			for i in 0 ..< count {
				opt := project_graphics_option_rect(popup, i)
				if i == selected {
					project_ui_rect(layer, opt, {0.16, 0.34, 0.56, 1.0})
				} else if project_main_menu_rect_contains(opt, mx, my) {
					project_ui_rect(layer, opt, {0.12, 0.20, 0.32, 1.0})
				}
				option_colour := i == selected ? [4]f32{0.98, 0.99, 1.0, 1.0} : [4]f32{0.88, 0.92, 0.97, 1.0}
				project_ui_text(layer, project_graphics_menu_name(field, i), opt.x + 8, opt.y + 5, 13, option_colour)
			}
		} else {
			PROJECT_MENU_UI.graphics_dropdown_open = false
			PROJECT_MENU_UI.graphics_dropdown = -1
		}
	}

	prev_rect := project_ui_button_rect(panel.x + 60, panel.y + panel.h - 72, "<")
	next_rect := project_ui_button_rect(panel.x + panel.w - 60, panel.y + panel.h - 72, ">")
	project_ui_draw_button(layer, prev_rect, "<", project_main_menu_rect_contains(prev_rect, mx, my), page > 0)
	project_ui_draw_button(layer, next_rect, ">", project_main_menu_rect_contains(next_rect, mx, my), page + 1 < page_count)
	page_text := fmt.tprintf("Page %d / %d", page + 1, page_count)
	project_ui_text(layer, page_text, 0, panel.y + panel.h - 65, 13, {0.80, 0.86, 0.94, 1.0}, .Top_Center)
	if use_click {
		if project_main_menu_rect_contains(prev_rect, mx, my) && page > 0 {
			PROJECT_MENU_UI.graphics_page = page - 1
			PROJECT_MENU_UI.graphics_dropdown_open = false
			PROJECT_MENU_UI.graphics_dropdown = -1
		} else if project_main_menu_rect_contains(next_rect, mx, my) && page + 1 < page_count {
			PROJECT_MENU_UI.graphics_page = page + 1
			PROJECT_MENU_UI.graphics_dropdown_open = false
			PROJECT_MENU_UI.graphics_dropdown = -1
		}
	}
}

// Draws one shared menu panel and returns true when its BACK button was clicked.
project_menu_ui_draw_panel :: proc(
	layer: Core.HUD_Layer_Handle,
	panel: Demo_Menu_Rect,
	kind: Demo_UI_Panel,
	vw, vh: f32,
	mx, my: f32,
	clicked: bool,
) -> (back_clicked: bool) {
	_ = vw
	_ = vh
	switch kind {
	case .Controls:
		project_ui_draw_panel_frame(layer, panel, "CONTROLS")
		project_ui_draw_controls_panel(layer, panel, mx, my, clicked)
	case .Options:
		project_ui_draw_panel_frame(layer, panel, "OPTIONS")
		project_ui_draw_options_panel(layer, panel, mx, my, clicked)
	case .Graphics:
		project_ui_draw_panel_frame(layer, panel, "GRAPHICS")
		project_ui_draw_graphics_panel(layer, panel, mx, my, clicked)
	case .None:
		return false
	}
	back_rect := project_ui_panel_back_rect(panel)
	back_hover := project_main_menu_rect_contains(back_rect, mx, my)
	project_ui_draw_button(layer, back_rect, "BACK", back_hover, true)
	if clicked && back_hover {
		project_menu_ui_cancel_rebind()
		return true
	}
	return false
}
