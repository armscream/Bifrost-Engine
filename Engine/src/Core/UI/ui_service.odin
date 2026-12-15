package UI

UI_SERVICE_NAME    :: "BF_UI.Service"
UI_SERVICE_VERSION :: u32(6)

UI_Context_Settings :: struct {
	width:     i32,
	height:    i32,
	scale:     f32,
	font_size: f32,
}

UI_Stats :: struct {
	widgets_alive:          int,
	draw_calls_last:        int,
	vertices_last:          int,
	input_events_processed: int,

	submit_count:           int,
	submit_ok_last:         bool,
	texture_uploads:        int,
	texture_upload_fails:   int,
}

UI_Service :: struct {
	instance:        rawptr,
	destroy:         proc(instance: rawptr),

	context_create:  proc(instance: rawptr, settings: UI_Context_Settings) -> rawptr,
	context_destroy: proc(instance: rawptr, ctx_raw: rawptr),
	context_resize:  proc(instance: rawptr, ctx_raw: rawptr, width, height: i32),

	context_set_window:      proc(instance: rawptr, ctx_raw: rawptr, window_id: u64),
	context_set_input_focus: proc(instance: rawptr, ctx_raw: rawptr, focused: bool),

	push_event:      proc(instance: rawptr, ctx_raw: rawptr, event: UI_Input_Event),

	frame_begin:     proc(instance: rawptr, ctx_raw: rawptr) -> u32,
	frame_end:       proc(instance: rawptr, ctx_raw: rawptr),
	get_stats:       proc(instance: rawptr, ctx_raw: rawptr) -> UI_Stats,

	get_gui:         proc(instance: rawptr, ctx_raw: rawptr) -> rawptr,

	wants_keyboard:  proc(instance: rawptr) -> bool,
	wants_pointer:   proc(instance: rawptr) -> bool,

	api_version:     u32,
}
