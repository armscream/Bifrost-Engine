// Engine/src/Extensions/BF_GUI_Editor/tests_model.odin
package BF_GUI_Editor

import "core:testing"

@(private)
test_preset_rect :: proc(anchors, offsets: [4]f32, parent_w, parent_h: f32) -> [4]f32 {
	left := anchors[0] * parent_w + offsets[0]
	top := anchors[1] * parent_h + offsets[1]
	right := anchors[2] * parent_w + offsets[2]
	bottom := anchors[3] * parent_h + offsets[3]
	return [4]f32{left, top, right - left, bottom - top}
}

@(test)
test_preset_annotations_roundtrip :: proc(t: ^testing.T) {
	for preset in GUI_Editor_Layout_Preset {
		if preset == .Custom do continue
		anchors := gui_editor_preset_anchors(preset)
		got := gui_editor_preset_from_anchors(anchors)
		testing.expect_value(t, got, preset)
	}
}

@(test)
test_apply_preset_preserves_rect :: proc(t: ^testing.T) {
	parent_w := f32(800)
	parent_h := f32(600)
	start_anchors := [4]f32{0, 0, 0, 0}
	start_offsets := [4]f32{40, 60, 200, 120}
	want := test_preset_rect(start_anchors, start_offsets, parent_w, parent_h)

	for preset in GUI_Editor_Layout_Preset {
		if preset == .Custom do continue
		new_anchors, new_offsets, ok := gui_editor_apply_preset(
			start_anchors, start_offsets, preset, parent_w, parent_h,
		)
		testing.expect(t, ok)
		if !ok do continue
		got := test_preset_rect(new_anchors, new_offsets, parent_w, parent_h)
		if preset == .Full_Rect {
			testing.expect_value(t, new_anchors, [4]f32{0, 0, 1, 1})
			testing.expect_value(t, new_offsets, [4]f32{0, 0, 0, 0})
			continue
		}
		for i in 0 ..< 4 {
			testing.expectf(
				t, abs(got[i] - want[i]) < 0.01,
				"preset %v component %d: got %v want %v", preset, i, got[i], want[i],
			)
		}
	}
}

@(test)
test_parse_and_format_numbers :: proc(t: ^testing.T) {
	values := [4]f32{40, 60, 200, 120.5}
	text := gui_editor_format_numbers(values[:])
	defer delete(text)
	out: [4]f32
	count := gui_editor_parse_numbers(text, out[:])
	testing.expect_value(t, count, 4)
	for i in 0 ..< 4 {
		testing.expect_value(t, out[i], values[i])
	}
	spaced: [2]f32
	testing.expect_value(t, gui_editor_parse_numbers("  10 , 20 ", spaced[:]), 2)
	testing.expect_value(t, spaced[0], f32(10))
	testing.expect_value(t, spaced[1], f32(20))
	bad: [2]f32
	testing.expect_value(t, gui_editor_parse_numbers("10, nope", bad[:]), -1)
}

@(test)
test_snapping :: proc(t: ^testing.T) {
	adjust, guide, ok := gui_editor_snap_value(98, []f32{0, 100, 200}, 6)
	testing.expect(t, ok)
	testing.expect_value(t, guide, f32(100))
	testing.expect_value(t, adjust, f32(2))

	_, _, miss := gui_editor_snap_value(50, []f32{0, 100}, 6)
	testing.expect(t, !miss)

	dx, dy, guide_x, guide_y, has_x, has_y := gui_editor_snap_rect(
		[4]f32{97, 48, 20, 20},
		[]f32{100, 300},
		[]f32{50, 400},
		6,
	)
	testing.expect(t, has_x)
	testing.expect(t, has_y)
	testing.expect_value(t, dx, f32(3))
	testing.expect_value(t, dy, f32(2))
	testing.expect_value(t, guide_x, f32(100))
	testing.expect_value(t, guide_y, f32(50))
}

@(test)
test_fit_zoom_and_property_scaling :: proc(t: ^testing.T) {
	zoom := gui_editor_fit_zoom(512, 332, 960, 540)
	want := (512.0 - GUI_EDITOR_VIEWPORT_MARGIN * 2) / 960.0
	testing.expectf(t, abs(zoom - want) < 0.001, "fit zoom %.4f want %.4f", zoom, want)
	testing.expect_value(t, gui_editor_fit_zoom(2000, 1200, 960, 540), f32(1))
	testing.expect_value(t, gui_editor_fit_zoom(0, 0, 960, 540), f32(1))
	tall := gui_editor_fit_zoom(2000, 300, 960, 540)
	tall_want := (300.0 - GUI_EDITOR_VIEWPORT_MARGIN * 2) / 540.0
	testing.expectf(t, abs(tall - tall_want) < 0.001, "fit height %.4f want %.4f", tall, tall_want)

	testing.expect(t, gui_editor_property_scales_with_zoom("offsets"))
	testing.expect(t, gui_editor_property_scales_with_zoom("font_size"))
	testing.expect(t, gui_editor_property_scales_with_zoom("shadow_offset"))
	testing.expect(t, !gui_editor_property_scales_with_zoom("text"))
	testing.expect(t, !gui_editor_property_scales_with_zoom("microphone"))

	testing.expect_value(
		t, gui_editor_scale_property_value("{10, 20, 30, 40}", 0.5), "{5, 10, 15, 20}",
	)
	testing.expect_value(t, gui_editor_scale_property_value("16", 0.5), "8")
	testing.expect_value(t, gui_editor_scale_property_value("8", 2), "16")
	testing.expect_value(t, gui_editor_scale_property_value("stretch", 0.5), "stretch")
	testing.expect_value(t, gui_editor_scale_property_value("{1, 2}", 1), "{1, 2}")
}

@(test)
test_rect_union_and_types :: proc(t: ^testing.T) {
	a := [4]f32{10, 20, 30, 40}
	b := [4]f32{50, 5, 10, 10}
	bounds, ok := gui_editor_rect_union(a, b, true, true)
	testing.expect(t, ok)
	testing.expect_value(t, bounds[0], f32(10))
	testing.expect_value(t, bounds[1], f32(5))
	testing.expect_value(t, bounds[2], f32(50))
	testing.expect_value(t, bounds[3], f32(55))

	testing.expect(t, gui_editor_type_has_text("Button"))
	testing.expect(t, !gui_editor_type_has_text("Panel"))
	testing.expect(t, gui_editor_type_is_layout_container("VBox"))
	testing.expect(t, !gui_editor_type_is_layout_container("Panel"))
	testing.expect_value(t, len(GUI_EDITOR_DEVICE_NAMES), len(GUI_EDITOR_DEVICE_PRESETS))
}
