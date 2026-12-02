// Engine/src/Core/ui_draw.odin
//
// ABI shared by the UI module and the GPU module.
//
// BF_UI owns a CalcUI widget tree and produces one retained draw list per
// frame. The draw list is copied into the fixed-layout structs below and
// handed to BF_GPU through the "BF_GPU.UI" service. BF_GPU records the frame
// at its normal Render_Upload / Render_Submit stages, so the UI submission
// travels the same DAG path as the 3D scene.
//
// The structs deliberately avoid Odin containers and strings: only raw
// pointers, fixed-size arrays and fixed-width integers cross the DLL
// boundary (see Library_Interface.odin).
package Core

UI_DRAW_SERVICE_NAME    :: "BF_GPU.UI"
UI_DRAW_SERVICE_VERSION :: u32(2)

// UI_INPUT_SOURCE_SERVICE_NAME is the raw window-event source BF_GPU
// registers for BF_UI. BF_Input keeps its own raw-event queue; this one is
// UI-specific and carries pointer, wheel, text and resize events as well.
UI_INPUT_SOURCE_SERVICE_NAME    :: "BF_GPU.UIInput"
UI_INPUT_SOURCE_SERVICE_VERSION :: u32(6)

// UI_Draw_Vertex mirrors CalcUI's packed vertex layout byte-for-byte.
// Keep the two in sync: BF_UI asserts the sizes match at compile time.
UI_Draw_Vertex :: struct {
	pos:     [2]f32,
	uv:      [2]u16,
	colour:  [4]u8,
	shape:   [4]f32,
	local:   [2]f32,
	corners: [4]u16,
	border:  [4]i16,
	opacity: f32,
}

// UI_Draw_Command is one indexed draw. `texture` is a backend texture slot
// (0 is unused by CalcUI; the UI atlas starts at 1).
UI_Draw_Command :: struct {
	texture:      u32,
	index_count:  u32,
	index_offset: u32,
	glass:        bool,
	bounds:       [4]f32, // x, y, width, height
	blur:         f32,
}

// UI_Draw_Frame is the complete per-frame UI submission. The pointers are
// only valid until the next submit call; BF_GPU owns its own copy.
UI_Draw_Frame :: struct {
	viewport_width:  i32,
	viewport_height: i32,
	scale:           f32,
	revision:        u64,

	vertices:        [^]UI_Draw_Vertex,
	vertex_count:    u32,
	indices:         [^]u32,
	index_count:     u32,
	commands:        [^]UI_Draw_Command,
	command_count:   u32,

	partial:         bool,
	dirty_rect:      [4]f32,
}

// UI_Texture_Region is a partial RGBA8 upload into an existing texture.
UI_Texture_Region :: struct {
	pixels: [^]u8,
	width:  i32,
	height: i32,
	x:      i32,
	y:      i32,
}

// UI_Draw_Service_ABI is registered by BF_GPU as "BF_GPU.UI".
UI_Draw_Service_ABI :: struct {
	instance:       rawptr,
	destroy:        proc(instance: rawptr),

	texture_create: proc(instance: rawptr, id: u32, pixels: [^]u8, width, height: i32) -> bool,
	texture_update: proc(instance: rawptr, id: u32, regions: [^]UI_Texture_Region, count: u32) -> bool,
	texture_destroy: proc(instance: rawptr, id: u32),
	submit:         proc(instance: rawptr, frame: ^UI_Draw_Frame) -> bool,

	// Per-window submission for torn-out panels. `window` is an opaque handle
	// created through UI_Input_Source_ABI.window_create. The frame is copied
	// during the call, so its pointers are only valid until it returns.
	target_submit:  proc(instance: rawptr, window: rawptr, frame: ^UI_Draw_Frame) -> bool,
	target_release: proc(instance: rawptr, window: rawptr),

	api_version:    u32,
}

// UI_Input_Event_Kind is the ABI-stable subset of CalcUI's event stream the
// host can push into a BF_UI context.
UI_Input_Event_Kind :: enum u32 {
	Mouse_Move,
	Mouse_Down,
	Mouse_Up,
	Wheel,
	Key_Down,
	Key_Up,
	Text_Input,
	Resized,
	Exposed,
	Quit,
	// The pointer left the window, or the window lost keyboard focus. BF_UI
	// turns these into the CalcUI events that clear hover/drag/modifier state.
	Mouse_Leave,
	Focus_Lost,
	// An IME composition in progress; `text`, `ime_start` and `ime_length`
	// carry the pre-edit string and its selection.
	Ime_Editing,
}

UI_INPUT_TEXT_MAX :: 128

// UI_Input_Event carries one host event. `key` is an SDL scancode (the same
// value Core.Input_Key uses). `mods` bit 0 = shift, 1 = ctrl, 2 = alt.
UI_Input_Event :: struct {
	kind:     UI_Input_Event_Kind,
	x:        f32,
	y:        f32,
	global_x: f32,
	global_y: f32,
	button:   u32,
	clicks:   i32,
	wheel:    f32,
	key:      u32,
	mods:     u32,
	repeat:   bool,
	text:     [UI_INPUT_TEXT_MAX]u8,
	text_len: u32,
	width:    f32,
	height:   f32,
	// The window the event came from. 0 means "the main window".
	window_id: u64,

	// The selection inside an IME pre-edit string.
	ime_start:  i32,
	ime_length: i32,
}

// UI_Input_Source_ABI is registered by the windowing module (BF_GPU) and
// polled by BF_UI at the .PreUpdate stage.
//
// The extra entries let BF_UI publish the input the UI is using (so the game
// can ignore it) and reach the few platform services CalcUI expects: the
// cursor, the clipboard, the window size and the pixel density.
UI_Input_Source_ABI :: struct {
	instance:   rawptr,
	destroy:    proc(instance: rawptr),
	poll_event: proc(instance: rawptr, out: ^UI_Input_Event) -> bool,

	// set_capture says the UI is using the pointer / keyboard this frame.
	set_capture:    proc(instance: rawptr, wants_pointer, wants_keyboard: bool),

	// display_scale is the drawable pixels per logical point (DPI), and
	// window_size is the logical client size.
	display_scale:  proc(instance: rawptr) -> f32,
	window_size:    proc(instance: rawptr, width, height: ^i32) -> bool,

	// set_cursor takes a CalcUI Cursor value.
	set_cursor:     proc(instance: rawptr, cursor: u32),

	// get_clipboard copies up to `capacity` bytes into `out` and returns the
	// number of bytes copied. set_clipboard takes a UTF-8 range.
	get_clipboard:  proc(instance: rawptr, out: [^]u8, capacity: u32) -> u32,
	set_clipboard:  proc(instance: rawptr, text: [^]u8, length: u32),

	// window_handle is the SDL window, for CalcUI's accessibility bridge.
	window_handle:  proc(instance: rawptr) -> rawptr,

	// window_id is the main window id, used to route events to the contexts
	// that belong to it.
	window_id:      proc(instance: rawptr) -> u64,

	// set_text_input_area positions the IME candidate window. `enabled` is
	// false when no text field has focus.
	set_text_input_area: proc(instance: rawptr, x, y, w, h: f32, enabled: bool),

	// open_url hands a link to the OS browser.
	open_url:       proc(instance: rawptr, text: [^]u8, length: u32),

	// Floating-panel windows. The host returns an opaque handle and owns the
	// borderless, Vulkan-capable SDL window behind it. Positions and sizes are
	// in the main window's client coordinates (logical points), the same space
	// CalcUI uses for a float rect. window_id_of is used to route that window's
	// events back to the owning UI context.
	//
	// BF_UI calls these from a .PreRender DAG worker, so a host must not touch
	// SDL inside them; it records the desired state and applies it from its
	// main-thread pump. Until then window_id_of may return 0 and
	// window_pixel_density its last known value.
	window_create:   proc(instance: rawptr, title: [^]u8, title_len: u32, x, y, w, h: f32) -> rawptr,
	window_destroy:  proc(instance: rawptr, window: rawptr),
	window_set_rect: proc(instance: rawptr, window: rawptr, x, y, w, h: f32, do_raise: bool),
	window_id_of:    proc(instance: rawptr, window: rawptr) -> u64,

	api_version:    u32,

	// window_pixel_density is the drawable pixels per logical point of one
	// popup window. A float moved to a monitor with a different Windows scale
	// factor needs its own density, not the main window's. Appended after
	// api_version so a stale v5 host still reports the version it has.
	window_pixel_density: proc(instance: rawptr, window: rawptr) -> f32,
}
