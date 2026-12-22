// Engine/src/Extensions/BF_GUI_Editor/Viewport_Chrome.odin
//
// Godot-style 2D editor viewport dressing: rulers along the top and left edges
// of the viewport cell, red/green origin axes, a top-left zoom widget with
// fit/minus/percentage/plus controls, and proportional scrollbars. Everything
// is painted into the overlay canvas in global window coordinates and the
// helpers here are shared with the canvas step's pointer hit tests.
package BF_GUI_Editor

import "core:fmt"
import "core:math"

import CoreUI "../../Core/UI"

@(private)
GUI_VIEWPORT_RULER_TOP :: f32(20)
@(private)
GUI_VIEWPORT_RULER_LEFT :: f32(26)
@(private)
GUI_VIEWPORT_SCROLLBAR_W :: f32(6)
@(private)
GUI_VIEWPORT_SCROLLBAR_INSET :: f32(5)

@(private)
GUI_VIEWPORT_RULER_BG := [4]f32{0.247, 0.247, 0.247, 1}
@(private)
GUI_VIEWPORT_RULER_CORNER := [4]f32{0.212, 0.212, 0.212, 1}
@(private)
GUI_VIEWPORT_RULER_BORDER := [4]f32{0.155, 0.155, 0.155, 1}
@(private)
GUI_VIEWPORT_RULER_TICK := [4]f32{0.66, 0.66, 0.66, 0.95}
@(private)
GUI_VIEWPORT_RULER_TEXT := [4]f32{0.82, 0.82, 0.82, 1}
@(private)
GUI_VIEWPORT_AXIS_X := [4]f32{0.74, 0.31, 0.37, 0.95}
@(private)
GUI_VIEWPORT_AXIS_Y := [4]f32{0.43, 0.64, 0.36, 0.95}
@(private)
GUI_VIEWPORT_WIDGET_INK := [4]f32{0.86, 0.87, 0.90, 1}
@(private)
GUI_VIEWPORT_SCROLLBAR_COLOUR := [4]f32{0.72, 0.72, 0.72, 0.55}

// gui_viewport_content_rect is the viewport cell minus the ruler strips. The
// stage is fitted and centred inside it.
@(private)
gui_viewport_content_rect :: proc(vrect: [4]f32) -> [4]f32 {
	if PANEL.mode != .Design do return vrect
	x := vrect[0] + GUI_VIEWPORT_RULER_LEFT
	y := vrect[1] + GUI_VIEWPORT_RULER_TOP
	w := max(vrect[2] - GUI_VIEWPORT_RULER_LEFT, 1)
	h := max(vrect[3] - GUI_VIEWPORT_RULER_TOP, 1)
	return {x, y, w, h}
}

@(private)
gui_viewport_pointer_in_content :: proc(vrect: [4]f32, x, y: f32) -> bool {
	c := gui_viewport_content_rect(vrect)
	return x >= c[0] && x <= c[0] + c[2] && y >= c[1] && y <= c[1] + c[3]
}

// gui_viewport_nice_step returns the smallest 1/2/5 * 10^n step whose pixel
// spacing is at least `min_px`, so ruler labels stay readable at any zoom.
@(private)
gui_viewport_nice_step :: proc(px_per_unit: f32, min_px: f32) -> f32 {
	if px_per_unit <= 0 do return 100
	target := max(min_px / px_per_unit, 0.001)
	exp := math.floor(math.log10(f64(target)))
	base := f32(math.pow(f64(10.0), exp))
	m := target / base
	if m <= 1 do return base
	if m <= 2 do return 2 * base
	if m <= 5 do return 5 * base
	return 10 * base
}

@(private)
gui_viewport_ruler_text :: proc(value, step: f32) -> string {
	if step >= 0.999 do return fmt.tprintf("%d", i32(math.round(value)))
	if step >= 0.0999 do return fmt.tprintf("%.1f", value)
	return fmt.tprintf("%.2f", value)
}

@(private)
gui_viewport_measure_text :: proc(text: string) -> f32 {
	w := gw()
	if w != nil && w.measure_text != nil && EXT.ui_ctx != nil {
		return w.measure_text(w.instance, EXT.ui_ctx, raw_data(text), u32(len(text)), 10)
	}
	return f32(len(text)) * 6.0
}

@(private)
gui_viewport_zoom_text :: proc() -> string {
	pct := gui_editor_zoom() * 100.0
	nearest := math.round(pct)
	if abs(pct - nearest) < 0.05 do return fmt.tprintf("%d%%", i32(nearest))
	return fmt.tprintf("%.1f %%", pct)
}

// --- canvas helpers ----------------------------------------------------------

@(private)
gui_viewport_canvas_circle :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32,
	rect: [4]f32, colour: [4]f32,
) {
	if w.canvas_add_circle == nil do return
	w.canvas_add_circle(
		w.instance, EXT.ui_ctx, canvas,
		{rect[0] - origin[0], rect[1] - origin[1]},
		{rect[2], rect[3]}, colour,
	)
}

@(private)
gui_viewport_canvas_text :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32,
	pos: [2]f32, text: string, colour: [4]f32,
) {
	if w.canvas_add_text == nil do return
	w.canvas_add_text(
		w.instance, EXT.ui_ctx, canvas,
		{pos[0] - origin[0], pos[1] - origin[1]},
		raw_data(text), u32(len(text)), colour,
	)
}

// gui_viewport_pill paints a horizontal rounded bar from the given rectangle.
@(private)
gui_viewport_pill :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32,
	rect: [4]f32, colour: [4]f32,
) {
	if rect[2] <= 0 || rect[3] <= 0 do return
	h := min(rect[3], rect[2])
	if rect[2] <= h + 0.5 {
		gui_editor_canvas_rect(w, canvas, origin, rect, colour)
		return
	}
	gui_editor_canvas_rect(
		w, canvas, origin, {rect[0] + h * 0.5, rect[1], rect[2] - h, h}, colour,
	)
	gui_viewport_canvas_circle(w, canvas, origin, {rect[0], rect[1], h, h}, colour)
	gui_viewport_canvas_circle(
		w, canvas, origin, {rect[0] + rect[2] - h, rect[1], h, h}, colour,
	)
}

// --- zoom widget layout ------------------------------------------------------

@(private)
GUI_Viewport_Zoom_Layout :: struct {
	icon_rect:  [4]f32,
	minus_rect: [4]f32,
	plus_rect:  [4]f32,
	label_rect: [4]f32,
	label_pos:  [2]f32,
	label_text: string,
	ok:         bool,
}

@(private)
gui_viewport_zoom_layout :: proc(vrect: [4]f32) -> GUI_Viewport_Zoom_Layout {
	out: GUI_Viewport_Zoom_Layout
	if vrect[2] <= 0 || vrect[3] <= 0 do return out
	content := gui_viewport_content_rect(vrect)
	if content[2] <= 4 || content[3] <= 4 do return out
	out.ok = true
	size := f32(18)
	x := content[0] + 8
	y := content[1] + 8
	out.icon_rect = {x, y, size, size}
	x += size + 6
	out.minus_rect = {x, y, size, size}
	x += size + 4
	out.label_text = gui_viewport_zoom_text()
	label_w := max(gui_viewport_measure_text(out.label_text), f32(38))
	out.label_pos = {x, y + 3}
	out.label_rect = {x, y, label_w, size}
	x += label_w + 6
	out.plus_rect = {x, y, size, size}
	return out
}

// gui_viewport_chrome_click consumes a left press on the zoom widget controls.
@(private)
gui_viewport_chrome_click :: proc(vrect: [4]f32, x, y: f32) -> bool {
	if !gui_viewport_pointer_in_content(vrect, x, y) do return false
	layout := gui_viewport_zoom_layout(vrect)
	if !layout.ok do return false
	hit :: proc(rect: [4]f32, px, py: f32) -> bool {
		return px >= rect[0] && px <= rect[0] + rect[2] &&
		       py >= rect[1] && py <= rect[1] + rect[3]
	}
	if hit(layout.icon_rect, x, y) {
		PANEL.pan = {0, 0}
		PANEL.zoom_auto = true
		gui_editor_stage_placement_invalidate()
		gui_editor_stage_place()
		gui_editor_set_status("Fitted the stage to the viewport.")
		return true
	}
	if hit(layout.minus_rect, x, y) {
		gui_editor_zoom_apply(gui_editor_zoom() / 1.25, false)
		return true
	}
	if hit(layout.plus_rect, x, y) {
		gui_editor_zoom_apply(gui_editor_zoom() * 1.25, false)
		return true
	}
	if hit(layout.label_rect, x, y) {
		gui_editor_zoom_apply(1, false)
		return true
	}
	return false
}

// --- painting ----------------------------------------------------------------

// gui_viewport_chrome_paint draws the rulers, origin axes, zoom widget and
// scrollbars. Called from the overlay canvas paint after the stage has been
// laid out.
@(private)
gui_viewport_chrome_paint :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32, vrect: [4]f32,
) {
	if w == nil || w.canvas_add_rect == nil || vrect[2] <= 1 || vrect[3] <= 1 do return

	left := vrect[0]
	top := vrect[1]
	right := vrect[0] + vrect[2]
	bottom := vrect[1] + vrect[3]
	content := gui_viewport_content_rect(vrect)

	// Ruler backing strips and corner.
	gui_editor_canvas_rect(w, canvas, origin, {left, top, vrect[2], GUI_VIEWPORT_RULER_TOP}, GUI_VIEWPORT_RULER_BG)
	gui_editor_canvas_rect(w, canvas, origin, {left, top, GUI_VIEWPORT_RULER_LEFT, vrect[3]}, GUI_VIEWPORT_RULER_BG)
	gui_editor_canvas_rect(
		w, canvas, origin, {left, top, GUI_VIEWPORT_RULER_LEFT, GUI_VIEWPORT_RULER_TOP},
		GUI_VIEWPORT_RULER_CORNER,
	)
	gui_editor_canvas_rect(
		w, canvas, origin,
		{left + GUI_VIEWPORT_RULER_LEFT, top + GUI_VIEWPORT_RULER_TOP - 1, vrect[2] - GUI_VIEWPORT_RULER_LEFT, 1},
		GUI_VIEWPORT_RULER_BORDER,
	)
	gui_editor_canvas_rect(
		w, canvas, origin,
		{left + GUI_VIEWPORT_RULER_LEFT - 1, top + GUI_VIEWPORT_RULER_TOP, 1, vrect[3] - GUI_VIEWPORT_RULER_TOP},
		GUI_VIEWPORT_RULER_BORDER,
	)

	stage_valid := gui_editor_stage_rect_valid()
	stage := gui_editor_stage_rect()
	stage_origin := PANEL.stage_origin
	zoom := max(gui_editor_zoom(), 0.0001)

	// World origin axes, drawn over the workspace and under the ticks.
	if stage_valid {
		if stage_origin[1] >= content[1] - 0.5 && stage_origin[1] <= content[1] + content[3] + 0.5 {
			gui_editor_canvas_rect(
				w, canvas, origin,
				{content[0], math.floor(stage_origin[1]), content[2], 1},
				GUI_VIEWPORT_AXIS_X,
			)
		}
		if stage_origin[0] >= content[0] - 0.5 && stage_origin[0] <= content[0] + content[2] + 0.5 {
			gui_editor_canvas_rect(
				w, canvas, origin,
				{math.floor(stage_origin[0]), content[1], 1, content[3]},
				GUI_VIEWPORT_AXIS_Y,
			)
		}
		_ = stage
	}

	// --- top ruler ticks and labels ---
	major_step := gui_viewport_nice_step(zoom, 100)
	minor_step := major_step / 5
	if stage_valid && minor_step > 0 {
		world_min := (content[0] - stage_origin[0]) / zoom
		world_max := (content[0] + content[2] - stage_origin[0]) / zoom
		i0 := i32(math.floor(f64(world_min / minor_step)))
		i1 := i32(math.ceil(f64(world_max / minor_step)))
		if i1 - i0 > 2048 do i1 = i0 + 2048
		for i in i0 ..= i1 {
			world := f32(i) * minor_step
			x := stage_origin[0] + world * zoom
			if x < content[0] - 0.5 || x > content[0] + content[2] + 0.5 do continue
			major := ((i % 5) + 5) % 5 == 0
			tick_h := major ? f32(7) : f32(4)
			gui_editor_canvas_rect(
				w, canvas, origin,
				{math.floor(x), top + GUI_VIEWPORT_RULER_TOP - tick_h, 1, tick_h},
				GUI_VIEWPORT_RULER_TICK,
			)
			if major {
				label := gui_viewport_ruler_text(world, major_step)
				label_w := gui_viewport_measure_text(label)
				if x + 4 + label_w <= right - 2 {
					gui_viewport_canvas_text(w, canvas, origin, {x + 4, top + 1}, label, GUI_VIEWPORT_RULER_TEXT)
				}
			}
		}

		// --- left ruler ticks and labels ---
		world_min_y := (content[1] - stage_origin[1]) / zoom
		world_max_y := (content[1] + content[3] - stage_origin[1]) / zoom
		j0 := i32(math.floor(f64(world_min_y / minor_step)))
		j1 := i32(math.ceil(f64(world_max_y / minor_step)))
		if j1 - j0 > 2048 do j1 = j0 + 2048
		for j in j0 ..= j1 {
			world := f32(j) * minor_step
			y := stage_origin[1] + world * zoom
			if y < content[1] - 0.5 || y > content[1] + content[3] + 0.5 do continue
			major := ((j % 5) + 5) % 5 == 0
			tick_w := major ? f32(7) : f32(4)
			gui_editor_canvas_rect(
				w, canvas, origin,
				{left + GUI_VIEWPORT_RULER_LEFT - tick_w, math.floor(y), tick_w, 1},
				GUI_VIEWPORT_RULER_TICK,
			)
			if major && y - 6 >= top + GUI_VIEWPORT_RULER_TOP && y + 8 <= bottom {
				label := gui_viewport_ruler_text(world, major_step)
				gui_viewport_canvas_text(
					w, canvas, origin, {left + 2, y - 6}, label, GUI_VIEWPORT_RULER_TEXT,
				)
			}
		}
	}

	// --- scrollbars ---
	gui_viewport_draw_scrollbars(w, canvas, origin, vrect)

	// --- zoom widget ---
	gui_viewport_draw_zoom_widget(w, canvas, origin, vrect)
}

// gui_viewport_scrollbar_metrics maps the visible world range to a thumb on
// the track. Bounds are anchored to the stage rather than the current view so
// a thumb drag moves the stage one-to-one instead of chasing the view.
@(private)
gui_viewport_scrollbar_metrics :: proc(
	content_start, content_len, stage_origin, stage_len, zoom: f32,
	bar_start, bar_len: f32,
) -> (thumb_start, thumb_len, bounds_min, bounds_len, view0: f32, ok: bool) {
	if zoom <= 0 || bar_len <= 12 do return
	visible := content_len / zoom
	view0 = (content_start - stage_origin) / zoom
	pad := visible * 0.5
	center := max(stage_len, 0) * 0.5
	half_span := max(max(stage_len, 0), visible) * 0.5
	bounds_min = center - half_span - pad
	bounds_len = max(2 * (half_span + pad), visible)
	if bounds_len <= 0.0001 do return
	f0 := clamp((view0 - bounds_min) / bounds_len, 0, 1)
	f1 := clamp((view0 + visible - bounds_min) / bounds_len, 0, 1)
	thumb_start = bar_start + f0 * bar_len
	thumb_end := bar_start + f1 * bar_len
	min_len := min(f32(18), bar_len)
	if thumb_end - thumb_start < min_len {
		thumb_end = min(thumb_start + min_len, bar_start + bar_len)
		thumb_start = max(thumb_end - min_len, bar_start)
	}
	thumb_len = thumb_end - thumb_start
	ok = true
	return
}

@(private)
GUI_Viewport_Scrollbar :: struct {
	bar:        [4]f32,
	thumb:      [4]f32,
	bar_start:  f32,
	bar_len:    f32,
	thumb_len:  f32,
	bounds_min: f32,
	bounds_len: f32,
	view0:      f32,
	zoom:       f32,
	ok:         bool,
}

@(private)
GUI_Viewport_Scroll_Layout :: struct {
	h: GUI_Viewport_Scrollbar,
	v: GUI_Viewport_Scrollbar,
}

@(private)
gui_viewport_scroll_layout :: proc(vrect: [4]f32) -> GUI_Viewport_Scroll_Layout {
	out: GUI_Viewport_Scroll_Layout
	if PANEL.mode != .Design do return out
	if vrect[2] <= 1 || vrect[3] <= 1 do return out
	if !gui_editor_stage_rect_valid() do return out
	content := gui_viewport_content_rect(vrect)
	zoom := max(gui_editor_zoom(), 0.0001)
	sw := GUI_VIEWPORT_SCROLLBAR_W
	inset := GUI_VIEWPORT_SCROLLBAR_INSET
	origin := PANEL.stage_origin

	h_bar_x0 := content[0] + inset
	h_bar_len := content[0] + content[2] - inset - sw - inset - h_bar_x0
	h_bar_y := content[1] + content[3] - inset - sw
	if ts, tl, bmin, blen, v0, ok := gui_viewport_scrollbar_metrics(
		content[0], content[2], origin[0], PANEL.stage_w, zoom, h_bar_x0, h_bar_len,
	); ok {
		out.h = GUI_Viewport_Scrollbar {
			bar        = {h_bar_x0, h_bar_y, h_bar_len, sw},
			thumb      = {ts, h_bar_y, tl, sw},
			bar_start  = h_bar_x0,
			bar_len    = h_bar_len,
			thumb_len  = tl,
			bounds_min = bmin,
			bounds_len = blen,
			view0      = v0,
			zoom       = zoom,
			ok         = true,
		}
	}

	v_bar_y0 := content[1] + inset
	v_bar_len := content[1] + content[3] - inset - sw - inset - v_bar_y0
	v_bar_x := content[0] + content[2] - inset - sw
	if ts, tl, bmin, blen, v0, ok := gui_viewport_scrollbar_metrics(
		content[1], content[3], origin[1], PANEL.stage_h, zoom, v_bar_y0, v_bar_len,
	); ok {
		out.v = GUI_Viewport_Scrollbar {
			bar        = {v_bar_x, v_bar_y0, sw, v_bar_len},
			thumb      = {v_bar_x, ts, sw, tl},
			bar_start  = v_bar_y0,
			bar_len    = v_bar_len,
			thumb_len  = tl,
			bounds_min = bmin,
			bounds_len = blen,
			view0      = v0,
			zoom       = zoom,
			ok         = true,
		}
	}
	return out
}

@(private)
gui_viewport_scrollbar_thumb_hit :: proc(m: GUI_Viewport_Scrollbar, x, y: f32) -> bool {
	if !m.ok do return false
	return x >= m.thumb[0] - 2 && x <= m.thumb[0] + m.thumb[2] + 2 &&
	       y >= m.thumb[1] - 2 && y <= m.thumb[1] + m.thumb[3] + 2
}

// gui_viewport_scroll_drag_begin starts a scrollbar drag. Pressing a thumb keeps
// the grab offset; pressing the track jumps the thumb under the pointer.
@(private)
gui_viewport_scroll_drag_begin :: proc(vrect: [4]f32, x, y: f32) -> bool {
	if !gui_viewport_pointer_in_content(vrect, x, y) do return false
	layout := gui_viewport_scroll_layout(vrect)
	axis := -1
	grab := f32(0)
	for a in 0 ..< 2 {
		m := a == 0 ? layout.h : layout.v
		if !gui_viewport_scrollbar_thumb_hit(m, x, y) do continue
		axis = a
		grab = a == 0 ? x - m.thumb[0] : y - m.thumb[1]
		break
	}
	if axis < 0 {
		for a in 0 ..< 2 {
			m := a == 0 ? layout.h : layout.v
			if !m.ok do continue
			if a == 0 {
				if x < m.bar[0] || x > m.bar[0] + m.bar[2] ||
				   y < m.bar[1] - 2 || y > m.bar[1] + m.bar[3] + 2 {
					continue
				}
			} else {
				if y < m.bar[1] || y > m.bar[1] + m.bar[3] ||
				   x < m.bar[0] - 2 || x > m.bar[0] + m.bar[2] + 2 {
					continue
				}
			}
			axis = a
			grab = m.thumb_len * 0.5
			break
		}
	}
	if axis < 0 do return false
	PANEL.scroll_drag_active = true
	PANEL.scroll_drag_axis = axis
	PANEL.scroll_drag_grab = grab
	return true
}

// gui_viewport_scroll_drag_apply pans the stage so the dragged thumb follows
// the pointer. Returns true when the pan changed.
@(private)
gui_viewport_scroll_drag_apply :: proc(x, y: f32) -> bool {
	if !PANEL.scroll_drag_active || !PANEL.viewport_rect_valid do return false
	axis := PANEL.scroll_drag_axis
	if axis < 0 || axis > 1 do return false
	layout := gui_viewport_scroll_layout(PANEL.viewport_rect)
	m := axis == 0 ? layout.h : layout.v
	if !m.ok || m.bar_len <= 1 || m.bounds_len <= 0.0001 do return false
	pos := axis == 0 ? x : y
	max_start := m.bar_start + max(m.bar_len - m.thumb_len, 0)
	target_start := clamp(pos - PANEL.scroll_drag_grab, m.bar_start, max_start)
	f0 := (target_start - m.bar_start) / m.bar_len
	desired_view0 := m.bounds_min + f0 * m.bounds_len
	pan_delta := (m.view0 - desired_view0) * m.zoom
	if abs(pan_delta) < 0.0001 do return false
	PANEL.pan[axis] += pan_delta
	return true
}

@(private)
gui_viewport_draw_scrollbars :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32, vrect: [4]f32,
) {
	layout := gui_viewport_scroll_layout(vrect)
	colour := GUI_VIEWPORT_SCROLLBAR_COLOUR
	if PANEL.scroll_drag_active do colour = {0.84, 0.86, 0.90, 0.82}
	if layout.h.ok {
		gui_viewport_pill(w, canvas, origin, layout.h.thumb, colour)
	}
	if layout.v.ok {
		gui_viewport_pill(w, canvas, origin, layout.v.thumb, colour)
	}
}

@(private)
gui_viewport_draw_zoom_widget :: proc(
	w: ^CoreUI.UI_Widget_Service, canvas: u64, origin: [2]f32, vrect: [4]f32,
) {
	layout := gui_viewport_zoom_layout(vrect)
	if !layout.ok do return

	// Fit icon: four corner brackets around a small frame.
	ir := layout.icon_rect
	cx := ir[0] + ir[2] * 0.5
	cy := ir[1] + ir[3] * 0.5
	arm := f32(5)
	off := f32(5)
	ink := GUI_VIEWPORT_WIDGET_INK
	for sx in ([2]f32{-1, 1}) {
		for sy in ([2]f32{-1, 1}) {
			px := cx + sx * off
			py := cy + sy * off
			hx0 := min(px, px - sx * arm)
			vy0 := min(py, py - sy * arm)
			gui_editor_canvas_rect(w, canvas, origin, {hx0, py - 0.5, arm, 1}, ink)
			gui_editor_canvas_rect(w, canvas, origin, {px - 0.5, vy0, 1, arm}, ink)
		}
	}
	gui_editor_canvas_rect(w, canvas, origin, {cx - 1.5, cy - 1.5, 3, 3}, ink)

	// Circular minus/plus buttons: dark disc behind a light glyph.
	for button, i in ([2][4]f32{layout.minus_rect, layout.plus_rect}) {
		bcx := button[0] + button[2] * 0.5
		bcy := button[1] + button[3] * 0.5
		gui_viewport_canvas_circle(
			w, canvas, origin, {button[0] + 1, button[1] + 1, button[2] - 2, button[3] - 2},
			{0.14, 0.15, 0.17, 0.95},
		)
		gui_viewport_canvas_circle(
			w, canvas, origin, {button[0] + 2.5, button[1] + 2.5, button[2] - 5, button[3] - 5},
			{0.27, 0.29, 0.33, 0.98},
		)
		gui_editor_canvas_rect(w, canvas, origin, {bcx - 4, bcy - 1, 8, 2}, ink)
		if i == 1 {
			gui_editor_canvas_rect(w, canvas, origin, {bcx - 1, bcy - 4, 2, 8}, ink)
		}
	}

	gui_viewport_canvas_text(
		w, canvas, origin, layout.label_pos, layout.label_text, GUI_VIEWPORT_WIDGET_INK,
	)
}
