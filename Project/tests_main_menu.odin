// Project/tests_main_menu.odin
//
// Pure menu save filtering/layout tests and HUD world projection checks.
package Project

import "core:testing"
import mth "../Engine/src/Core/BF_Math"

@(test)
demo_main_menu_save_list_allows_only_demo_map :: proc(t: ^testing.T) {
	testing.expect(t, project_main_menu_save_allowed("CCdemo"))
	testing.expect(t, !project_main_menu_save_allowed("terraintest"))
	testing.expect(t, !project_main_menu_save_allowed("Ccdemo"))
	testing.expect(t, !project_main_menu_save_allowed(""))
}

@(test)
demo_main_menu_layout_places_play_button_and_save_rows :: proc(t: ^testing.T) {
	layout := project_main_menu_layout(800, 600, 1)
	testing.expect_value(t, layout.save_count, 1)
	play := layout.play
	testing.expect(t, project_main_menu_rect_contains(
		play,
		play.x + play.w * 0.5,
		play.y + play.h * 0.5,
	))
	testing.expect(t, !project_main_menu_rect_contains(play, play.x - 1, play.y))
	row := layout.saves[0]
	testing.expect(t, project_main_menu_rect_contains(row, row.x + 2, row.y + 2))
	testing.expect(t, row.y > play.y + play.h)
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
