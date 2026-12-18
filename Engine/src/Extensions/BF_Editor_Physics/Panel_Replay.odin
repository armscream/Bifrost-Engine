// BF_Editor_Physics/Panel_Replay.odin
//
// Replay tab: open `.brec` recordings, scrub/step/substep, inspect divergence
// and bodies, and record the physics preview world to a `.brec` artifact.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"

import Core "../../Core"
import CoreUI "../../Core/UI"

@(private)
Physics_Replay_UI :: struct {
	scroll:                 u64,
	column:                 u64,
	path_box:               u64,
	seek_box:               u64,
	body_index_box:         u64,
	worker_box:             u64,
	budget_box:             u64,
	interval_box:           u64,
	recording_path_box:     u64,
	playback_label:         u64,
	info_label:             u64,
	divergence_label:       u64,
	body_label:             u64,
	status_label:           u64,
	recording_status_label: u64,
	shapes_chk:             u64,
	joints_chk:             u64,
	contacts_chk:           u64,
	bounds_chk:             u64,
	normals_chk:            u64,
	com_chk:                u64,
	sensors_chk:            u64,
	inactive_chk:           u64,
}

@(private)
physics_replay_read_u32 :: proc(widget: u64, fallback: u32) -> u32 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := strings.trim_space(physics_ui_get_text(widget, buf[:]))
	if len(text) == 0 do return fallback
	if value, ok := strconv.parse_int(text); ok && value >= 0 do return u32(value)
	return fallback
}

@(private)
physics_replay_read_i32 :: proc(widget: u64, fallback: i32) -> i32 {
	if widget == 0 do return fallback
	buf: [64]u8
	text := strings.trim_space(physics_ui_get_text(widget, buf[:]))
	if len(text) == 0 do return fallback
	if value, ok := strconv.parse_int(text); ok do return i32(value)
	return fallback
}

@(private)
physics_replay_on_open :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_replay_set_path_from_widget()
	_ = physics_replay_open(EXT.replay_path)
}

@(private)
physics_replay_on_close :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_replay_close()
	physics_replay_set_status("Replay: closed.")
}

@(private)
physics_replay_on_play :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID {
		physics_replay_set_path_from_widget()
		if !physics_replay_open(EXT.replay_path) do return
	}
	EXT.replay_accum = 0
	EXT.replay_playing = true
}

@(private)
physics_replay_on_pause :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	EXT.replay_playing = false
	EXT.replay_accum = 0
}

@(private)
physics_replay_on_step :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	EXT.replay_playing = false
	EXT.replay_accum = 0
	_ = physics_replay_step_once()
}

@(private)
physics_replay_on_substep :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	EXT.replay_playing = false
	physics_replay_substep_once()
}

@(private)
physics_replay_on_restart :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	EXT.replay_playing = false
	physics_replay_restart()
	physics_replay_set_status("Replay: restarted.")
}

@(private)
physics_replay_on_seek :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	EXT.replay_playing = false
	frame := physics_replay_read_i32(EXT.replay_ui.seek_box, 0)
	physics_replay_seek_frame(frame)
	physics_replay_set_status(fmt.tprintf("Replay: seek frame %d.", frame))
}

@(private)
physics_replay_on_body_select :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	index := physics_replay_read_i32(EXT.replay_ui.body_index_box, 0)
	physics_replay_select_body(index)
}

@(private)
physics_replay_on_body_prev :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_replay_select_body(EXT.replay_selected_body - 1)
}

@(private)
physics_replay_on_body_next :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_replay_select_body(EXT.replay_selected_body + 1)
}

@(private)
physics_replay_on_apply_settings :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	ui := &EXT.replay_ui
	workers := physics_replay_read_u32(ui.worker_box, EXT.replay_worker_count)
	budget := physics_replay_read_u32(ui.budget_box, 0)
	interval := physics_replay_read_i32(ui.interval_box, 1)
	physics_replay_apply_settings(workers, u64(budget) * 1024, interval)
	physics_replay_set_status("Replay: keyframe/worker settings applied.")
}

@(private)
physics_replay_on_recording_start :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	_ = physics_replay_start_recording(0)
}

@(private)
physics_replay_on_recording_stop :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	_ = physics_replay_stop_recording()
}

@(private)
physics_replay_on_recording_save :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_replay_set_recording_path_from_widget()
	_ = physics_replay_save_recording(EXT.replay_recording_path)
}

@(private)
physics_replay_on_recording_discard :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = user
	_ = widget
	physics_replay_discard_recording()
	physics_replay_set_recording_status("Recording: discarded.")
}

@(private)
physics_replay_ui_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	EXT.replay_panel = panel
	EXT.replay_ui = {}
	EXT.replay_built = false
	if widgets == nil do return
	w := widgets

	scroll_name := "physics.replay.scroll"
	scroll_style := PHYSICS_SCROLL_STYLE
	scroll := w.make_scroll(
		w.instance, ui_ctx, panel, raw_data(scroll_name), u32(len(scroll_name)),
		{8, 8, -8, -8}, &scroll_style,
	)
	if scroll == 0 do scroll = panel
	column_name := "physics.replay.column"
	column_style := PHYSICS_COLUMN_STYLE
	column := w.make_vbox(
		w.instance, ui_ctx, scroll, raw_data(column_name), u32(len(column_name)),
		&column_style,
	)
	if column == 0 do column = scroll
	ui := &EXT.replay_ui
	ui.scroll = scroll
	ui.column = column
	EXT.replay_built = true

	physics_ui_header(column, "physics.replay.hdr", "Replay (.brec)")
	row := physics_ui_row(column, "physics.replay.path.row")
	physics_ui_field_label(row, "physics.replay.path.label", "File")
	ui.path_box = physics_ui_text_box(row, "physics.replay.path.box", EXT.replay_path)
	row = physics_ui_row(column, "physics.replay.file.actions")
	physics_ui_button(row, "physics.replay.open", "Open", physics_replay_on_open, true)
	physics_ui_button(row, "physics.replay.close", "Close", physics_replay_on_close, true)

	physics_ui_header(column, "physics.replay.hdr.playback", "Playback")
	row = physics_ui_row(column, "physics.replay.controls1")
	physics_ui_button(row, "physics.replay.play", "Play", physics_replay_on_play, true)
	physics_ui_button(row, "physics.replay.pause", "Pause", physics_replay_on_pause, true)
	physics_ui_button(row, "physics.replay.step", "Step", physics_replay_on_step, true)
	physics_ui_button(row, "physics.replay.substep", "Substep", physics_replay_on_substep, true)
	row = physics_ui_row(column, "physics.replay.controls2")
	physics_ui_button(row, "physics.replay.restart", "Restart", physics_replay_on_restart, true)
	physics_ui_field_label(row, "physics.replay.seek.label", "Frame")
	ui.seek_box = physics_ui_text_box(row, "physics.replay.seek.box", "0")
	physics_ui_button(row, "physics.replay.seek", "Seek", physics_replay_on_seek, true)
	ui.playback_label = physics_ui_label(column, "physics.replay.playback", "No replay open.")

	physics_ui_header(column, "physics.replay.hdr.info", "Info")
	ui.info_label = physics_ui_label(column, "physics.replay.info", "Replay info unavailable.")
	ui.divergence_label = physics_ui_label(column, "physics.replay.divergence", "Deterministic.")

	physics_ui_header(column, "physics.replay.hdr.body", "Bodies")
	row = physics_ui_row(column, "physics.replay.body.controls")
	physics_ui_button(row, "physics.replay.body.prev", "Prev", physics_replay_on_body_prev, true)
	physics_ui_field_label(row, "physics.replay.body.idx.label", "Index")
	ui.body_index_box = physics_ui_text_box(row, "physics.replay.body.idx.box", "0")
	physics_ui_button(row, "physics.replay.body.select", "Select", physics_replay_on_body_select, true)
	physics_ui_button(row, "physics.replay.body.next", "Next", physics_replay_on_body_next, true)
	ui.body_label = physics_ui_label(column, "physics.replay.body.info", "No body selected.")

	physics_ui_header(column, "physics.replay.hdr.drawing", "Replay Drawing")
	row = physics_ui_row(column, "physics.replay.draw.row1")
	ui.shapes_chk = physics_ui_check(row, "physics.replay.draw.shapes", "Shapes", .Shapes in EXT.replay_flags)
	ui.joints_chk = physics_ui_check(row, "physics.replay.draw.joints", "Joints", .Joints in EXT.replay_flags)
	ui.contacts_chk = physics_ui_check(row, "physics.replay.draw.contacts", "Contacts", .Contacts in EXT.replay_flags)
	row = physics_ui_row(column, "physics.replay.draw.row2")
	ui.bounds_chk = physics_ui_check(row, "physics.replay.draw.bounds", "Bounds", .Bounds in EXT.replay_flags)
	ui.normals_chk = physics_ui_check(row, "physics.replay.draw.normals", "Normals", .Normals in EXT.replay_flags)
	ui.com_chk = physics_ui_check(row, "physics.replay.draw.com", "COM", .Center_Of_Mass in EXT.replay_flags)
	row = physics_ui_row(column, "physics.replay.draw.row3")
	ui.sensors_chk = physics_ui_check(row, "physics.replay.draw.sensors", "Sensors", .Sensors in EXT.replay_flags)
	ui.inactive_chk = physics_ui_check(row, "physics.replay.draw.inactive", "Inactive", .Inactive in EXT.replay_flags)

	physics_ui_header(column, "physics.replay.hdr.keyframes", "Seek / Workers")
	row = physics_ui_row(column, "physics.replay.settings.row1")
	physics_ui_field_label(row, "physics.replay.workers.label", "Workers")
	ui.worker_box = physics_ui_text_box(row, "physics.replay.workers.box", fmt.tprintf("%d", EXT.replay_worker_count))
	physics_ui_field_label(row, "physics.replay.budget.label", "Key KiB")
	ui.budget_box = physics_ui_text_box(row, "physics.replay.budget.box", "0")
	physics_ui_field_label(row, "physics.replay.interval.label", "Interval")
	ui.interval_box = physics_ui_text_box(row, "physics.replay.interval.box", "1")
	physics_ui_button(row, "physics.replay.settings.apply", "Apply", physics_replay_on_apply_settings, true)

	physics_ui_header(column, "physics.replay.hdr.record", "Preview Recording")
	row = physics_ui_row(column, "physics.replay.record.controls")
	physics_ui_button(row, "physics.replay.record.start", "Record Preview", physics_replay_on_recording_start, true)
	physics_ui_button(row, "physics.replay.record.stop", "Stop", physics_replay_on_recording_stop, true)
	physics_ui_button(row, "physics.replay.record.discard", "Discard", physics_replay_on_recording_discard, true)
	row = physics_ui_row(column, "physics.replay.record.path.row")
	physics_ui_field_label(row, "physics.replay.record.path.label", "Save Path")
	ui.recording_path_box = physics_ui_text_box(row, "physics.replay.record.path.box", EXT.replay_recording_path)
	physics_ui_button(row, "physics.replay.record.save", "Save .brec", physics_replay_on_recording_save, true)
	ui.recording_status_label = physics_ui_label(column, "physics.replay.record.status", "Recording: idle.")
	ui.status_label = physics_ui_label(column, "physics.replay.status", "No replay loaded.")
}

@(private)
physics_replay_ui_step :: proc() {
	if !EXT.replay_built || EXT.widgets == nil do return
	ui := &EXT.replay_ui
	physics_ui_fit_column(ui.scroll, ui.column)
	flags: Core.Physics_Debug_Draw_Flags
	if physics_ui_get_checked(ui.shapes_chk, .Shapes in EXT.replay_flags) do flags |= {.Shapes}
	if physics_ui_get_checked(ui.joints_chk, .Joints in EXT.replay_flags) do flags |= {.Joints}
	if physics_ui_get_checked(ui.contacts_chk, .Contacts in EXT.replay_flags) do flags |= {.Contacts}
	if physics_ui_get_checked(ui.bounds_chk, .Bounds in EXT.replay_flags) do flags |= {.Bounds}
	if physics_ui_get_checked(ui.normals_chk, .Normals in EXT.replay_flags) do flags |= {.Normals}
	if physics_ui_get_checked(ui.com_chk, .Center_Of_Mass in EXT.replay_flags) do flags |= {.Center_Of_Mass}
	if physics_ui_get_checked(ui.sensors_chk, .Sensors in EXT.replay_flags) do flags |= {.Sensors}
	if physics_ui_get_checked(ui.inactive_chk, .Inactive in EXT.replay_flags) do flags |= {.Inactive}
	EXT.replay_flags = flags

	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID {
		physics_ui_set_text(ui.playback_label, "No replay open.")
		physics_ui_set_text(ui.info_label, "Replay info unavailable.")
		physics_ui_set_text(ui.divergence_label, "Deterministic.")
		physics_ui_set_text(ui.body_label, "No body selected.")
	} else {
		frame := Core.engine_physics_replay_frame(EXT.replay_handle)
		frames := Core.engine_physics_replay_frame_count(EXT.replay_handle)
		state := EXT.replay_playing ? "playing" : "paused"
		physics_ui_set_text(ui.playback_label, fmt.tprintf("Frame %d / %d (%s)", frame, frames, state))
		physics_ui_set_text(ui.info_label, fmt.tprintf(
			"dt %.4f  bodies %d  workers %d",
			EXT.replay_info.fixed_dt, EXT.replay_info.body_count,
			EXT.replay_info.worker_count,
		))
		if EXT.replay_info.diverged {
			physics_ui_set_text(ui.divergence_label, fmt.tprintf(
				"DIVERGED at frame %d", EXT.replay_info.diverge_frame,
			))
		} else {
			physics_ui_set_text(ui.divergence_label, "Deterministic (no divergence).")
		}
		if EXT.replay_selected_body >= 0 && EXT.replay_body_info.alive {
			info := EXT.replay_body_info
			physics_ui_set_text(ui.body_label, fmt.tprintf(
				"Body %d: pos (%.2f, %.2f, %.2f) rot (%.2f, %.2f, %.2f, %.2f)",
				info.index, info.position.x, info.position.y, info.position.z,
				info.rotation.x, info.rotation.y, info.rotation.z, info.rotation.w,
			))
		} else {
			physics_ui_set_text(ui.body_label, "No body selected.")
		}
	}
	status := len(EXT.replay_status) > 0 ? EXT.replay_status : "No replay loaded."
	physics_ui_set_text(ui.status_label, status)
	rec_status := len(EXT.replay_recording_status) > 0 ? EXT.replay_recording_status : "Recording: idle."
	physics_ui_set_text(ui.recording_status_label, rec_status)
}
