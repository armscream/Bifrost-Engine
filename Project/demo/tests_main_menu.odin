// Project/tests_main_menu.odin
//
// Pure menu save filtering/layout tests and HUD world projection checks.
package demo

import "core:testing"
import Core "../../Engine/src/Core"
import mth "../../Engine/src/Core/BF_Math"

@(test)
demo_main_menu_save_list_allows_only_demo_map :: proc(t: ^testing.T) {
	testing.expect(t, project_main_menu_save_allowed("CCdemo"))
	testing.expect(t, project_main_menu_save_allowed("StressField"))
	testing.expect(t, !project_main_menu_save_allowed("terraintest"))
	testing.expect(t, !project_main_menu_save_allowed("Ccdemo"))
	testing.expect(t, !project_main_menu_save_allowed(""))
}

@(test)
demo_main_menu_layout_places_compact_vertical_buttons :: proc(t: ^testing.T) {
	layout := project_main_menu_layout(800, 600, 2)
	buttons := [7]Demo_Menu_Rect{
		layout.play, layout.host, layout.join, layout.controls,
		layout.options, layout.graphics, layout.exit,
	}
	previous_bottom := f32(0)
	for button in buttons {
		testing.expect(t, project_main_menu_rect_contains(button, button.x + button.w * 0.5, button.y + button.h * 0.5))
		testing.expect(t, !project_main_menu_rect_contains(button, button.x - 1, button.y))
		testing.expect(t, button.y >= previous_bottom)
		previous_bottom = button.y + button.h
		testing.expect(t, button.x >= layout.panel.x && button.x + button.w <= layout.panel.x + layout.panel.w)
		testing.expect(t, button.y + button.h <= layout.panel.y + layout.panel.h)
		testing.expect(t, button.w <= 160)
	}
	_testing_controls := project_main_menu_layout(800, 600, 2, .Controls)
	testing.expect(t, _testing_controls.back.x >= _testing_controls.panel.x)
	testing.expect(t, _testing_controls.back.y + _testing_controls.back.h <= _testing_controls.panel.y + _testing_controls.panel.h)

	_testing_join := project_main_menu_layout(800, 600, 2, .Join)
	testing.expect(t, _testing_join.panel.w > 0 && _testing_join.panel.h > 0)
}

@(test)
demo_main_menu_maps_layout_places_rows_and_actions :: proc(t: ^testing.T) {
	layout := project_main_menu_layout(800, 600, 2, .Maps)
	testing.expect_value(t, layout.save_count, 2)
	row := layout.saves[1]
	testing.expect(t, project_main_menu_rect_contains(row, row.x + 2, row.y + 2))
	testing.expect(t, row.y > layout.saves[0].y)
	testing.expect(t, row.x >= layout.panel.x && row.x + row.w <= layout.panel.x + layout.panel.w)
	testing.expect(t, layout.open.x + layout.open.w <= layout.panel.x + layout.panel.w)
	testing.expect(t, layout.back.y + layout.back.h <= layout.panel.y + layout.panel.h)
}

@(test)
demo_graphics_panel_exposes_menus_and_checkboxes :: proc(t: ^testing.T) {
	testing.expect_value(t, project_graphics_row_widget(.Vsync_Mode), Demo_Graphics_Widget.Menu)
	testing.expect_value(t, project_graphics_row_widget(.Anti_Aliasing), Demo_Graphics_Widget.Menu)
	testing.expect_value(t, project_graphics_row_widget(.Shadow_Quality), Demo_Graphics_Widget.Menu)
	testing.expect_value(t, project_graphics_row_widget(.Terrain_Quality), Demo_Graphics_Widget.Menu)
	testing.expect_value(t, project_graphics_row_widget(.Particles_Enabled), Demo_Graphics_Widget.Toggle)
	testing.expect_value(t, project_graphics_row_widget(.Depth_Prepass), Demo_Graphics_Widget.Toggle)
	testing.expect_value(t, project_graphics_row_widget(.Resolution_Scale), Demo_Graphics_Widget.Number)
	testing.expect_value(t, project_graphics_row_widget(.Descriptor_Backend), Demo_Graphics_Widget.Readonly)

	settings: Core.Graphics_Settings
	testing.expect(t, project_graphics_menu_select(&settings, .Vsync_Mode, 2))
	testing.expect_value(t, settings.vsync_mode, Core.Vsync_Mode.Fifo)
	testing.expect_value(t, project_graphics_menu_selected(&settings, .Vsync_Mode), 2)
	testing.expect(t, project_graphics_menu_select(&settings, .Frame_Limit, 2))
	testing.expect_value(t, settings.frame_limit, u32(60))
	testing.expect(t, project_graphics_menu_select(&settings, .Anti_Aliasing, 6))
	testing.expect_value(t, settings.aa, Core.Anti_Aliasing_Mode.Cmaa2)
	testing.expect(t, project_graphics_menu_select(&settings, .Shadow_Quality, 3))
	testing.expect_value(t, Core.graphics_settings_shadow_quality(&settings), Core.Shadow_Quality.High)
	testing.expect_value(t, project_graphics_menu_selected(&settings, .Shadow_Quality), 3)
	testing.expect(t, project_graphics_menu_select(&settings, .Terrain_Quality, 3))
	testing.expect_value(t, settings.terrain_quality, Core.Terrain_Quality.High)
	testing.expect_value(t, project_graphics_menu_selected(&settings, .Terrain_Quality), 3)
	testing.expect_value(t, project_graphics_menu_count(.Anti_Aliasing), 9)
	testing.expect_value(t, project_graphics_menu_name(.Anti_Aliasing, 6), "CMAA2")
	testing.expect_value(t, project_graphics_menu_name(.Anti_Aliasing, 8), "MSAA 4x + SMAA")
	testing.expect(t, !project_graphics_menu_select(&settings, .Anti_Aliasing, 99))
	testing.expect(t, !project_graphics_menu_select(&settings, .Resolution_Scale, 1))
}

@(test)
demo_graphics_panel_adjusts_exposed_settings :: proc(t: ^testing.T) {
	settings: Core.Graphics_Settings
	settings.resolution_scale = 0.75
	testing.expect(t, project_graphics_adjust(&settings, .Resolution_Scale, 1))
	testing.expect(t, settings.resolution_scale > 0.75)
	settings.particles_enabled = false
	testing.expect(t, project_graphics_adjust(&settings, .Particles_Enabled, 1))
	testing.expect(t, settings.particles_enabled)
	testing.expect(t, !project_graphics_adjust(&settings, .Descriptor_Backend, 1))
	testing.expect(t, project_graphics_row_readonly(.Descriptor_Backend))
}

@(test)
demo_sky_panel_helpers_parse_seed_and_map_slider :: proc(t: ^testing.T) {
	seed, ok := project_ui_parse_day_seed("18446744073709551615")
	testing.expect(t, ok)
	testing.expect_value(t, seed, ~u64(0))
	_, overflow := project_ui_parse_day_seed("18446744073709551616")
	testing.expect(t, !overflow)
	_, empty := project_ui_parse_day_seed("")
	testing.expect(t, !empty)
	_, non_digit := project_ui_parse_day_seed("12a")
	testing.expect(t, !non_digit)

	next := project_ui_next_day_seed(0)
	testing.expect(t, next != 0)
	testing.expect(t, project_ui_next_day_seed(next) != next)

	left := project_ui_slider_value(150, 150, 450, DEMO_SKY_TIME_MIN, DEMO_SKY_TIME_MAX, DEMO_SKY_TIME_STEP)
	testing.expect(t, abs(left) < 0.001)
	mid := project_ui_slider_value(300, 150, 450, DEMO_SKY_TIME_MIN, DEMO_SKY_TIME_MAX, DEMO_SKY_TIME_STEP)
	testing.expect(t, abs(mid - 12.0) < 0.001)
	edge := project_ui_slider_value(450, 150, 450, DEMO_SKY_TIME_MIN, DEMO_SKY_TIME_MAX, DEMO_SKY_TIME_STEP)
	testing.expect(t, abs(edge - 24.0) < 0.001)
	temp := project_ui_slider_value(300, 150, 450, DEMO_ENV_TEMP_MIN, DEMO_ENV_TEMP_MAX, DEMO_ENV_TEMP_STEP)
	testing.expect(t, abs(temp - (DEMO_ENV_TEMP_MIN + (DEMO_ENV_TEMP_MAX - DEMO_ENV_TEMP_MIN) * 0.5)) < 0.5)
	testing.expect_value(t, project_ui_wrap_time_of_day(24.0), f32(0))
	testing.expect_value(t, project_ui_wrap_time_of_day(-1.0), f32(23))
}

@(test)
demo_hud_world_projection_maps_center_and_rejects_depth_misses :: proc(t: ^testing.T) {
	center, ok := project_demo_hud_world_to_screen(mth.MAT4_IDENTITY, {0, 0, 0}, 800, 600)
	testing.expect(t, ok)
	testing.expect_value(t, center[0], f32(400))
	testing.expect_value(t, center[1], f32(300))

	_, near_ok := project_demo_hud_world_to_screen(mth.MAT4_IDENTITY, {0, 0, -1}, 800, 600)
	testing.expect(t, !near_ok)
	_, far_ok := project_demo_hud_world_to_screen(mth.MAT4_IDENTITY, {0, 0, 2}, 800, 600)
	testing.expect(t, !far_ok)
}
