// Engine/src/Core/ui_service.odin
//
// ABI for the "BF_UI.Service" that the BF_UI module registers.
//
// These types live in Core so the editor can talk to the
// service without importing the BF_UI package (and therefore without compiling
// the CalcUI adapter into their DLL). Only fixed-width fields and function
// pointers cross the boundary; `get_gui` hands the opaque CalcUI GUI back as
// a raw pointer for consumers that build widgets with CalcUI.
package Core

UI_SERVICE_NAME    :: "BF_UI.Service"
UI_SERVICE_VERSION :: u32(5)

// UI_Context_Settings are the parameters passed across the DLL boundary to
// context_create. BF_UI prefers the window's real size and pixel density when
// BF_GPU.UIInput is available; these fields are the fallbacks, and a `scale`
// above zero pins the scale instead of following the window.
UI_Context_Settings :: struct {
	width:     i32,
	height:    i32,
	scale:     f32,
	font_size: f32,
}

// UI_Stats is the per-context snapshot other modules can read.
UI_Stats :: struct {
	widgets_alive:          int,
	draw_calls_last:        int,
	vertices_last:          int,
	input_events_processed: int,

	// BF_GPU hand-off counters.
	submit_count:           int,
	submit_ok_last:         bool,
	texture_uploads:        int,
	texture_upload_fails:   int,
}

// UI_Service is the vtable registered as "BF_UI.Service".
UI_Service :: struct {
	instance:        rawptr,
	destroy:         proc(instance: rawptr),

	context_create:  proc(instance: rawptr, settings: UI_Context_Settings) -> rawptr,
	context_destroy: proc(instance: rawptr, ctx_raw: rawptr),
	context_resize:  proc(instance: rawptr, ctx_raw: rawptr, width, height: i32),

	// context_set_window ties a context to a window id (0 = any).
	context_set_window:      proc(instance: rawptr, ctx_raw: rawptr, window_id: u64),
	// context_set_input_focus makes this context the input owner. When any
	// context claims focus, only focused contexts receive input.
	context_set_input_focus: proc(instance: rawptr, ctx_raw: rawptr, focused: bool),

	push_event:      proc(instance: rawptr, ctx_raw: rawptr, event: UI_Input_Event),

	frame_begin:     proc(instance: rawptr, ctx_raw: rawptr) -> u32,
	frame_end:       proc(instance: rawptr, ctx_raw: rawptr),
	get_stats:       proc(instance: rawptr, ctx_raw: rawptr) -> UI_Stats,

	// get_gui returns the context's `^GUI.GUI` as a raw pointer. The caller
	// casts it with its own CalcUI import.
	get_gui:         proc(instance: rawptr, ctx_raw: rawptr) -> rawptr,

	// wants_keyboard is true when any live context has keyboard focus in a
	// text-entry widget. The host consults it before feeding gameplay keys, so
	// typing in a field never moves the camera or fires a game action.
	wants_keyboard:  proc(instance: rawptr) -> bool,

	api_version:     u32,
}
