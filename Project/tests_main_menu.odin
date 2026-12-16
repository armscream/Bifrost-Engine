// Project/tests_main_menu.odin
//
// Pure menu save filtering/layout tests and HUD world projection checks.
package Project

import "core:testing"
import Core "../Engine/src/Core"
import mth "../Engine/src/Core/BF_Math"

@(test)
demo_main_menu_save_list_allows_only_demo_map :: proc(t: ^testing.T) {
	testing.expect(t, project_main_menu_save_allowed("CCdemo"))
	testing.expect(t, !project_main_menu_save_allowed("terraintest"))
	testing.expect(t, !project_main_menu_save_allowed("Ccdemo"))
	testing.expect(t, !project_main_menu_save_allowed(""))
}

@(test)
demo_main_menu_layout_places_compact_vertical_buttons :: proc(t: ^testing.T) {
	layout := project_main_menu_layout(800, 600, 2)
	buttons := [5]Demo_Menu_Rect{layout.play, layout.controls, layout.options, layout.graphics, layout.exit}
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
