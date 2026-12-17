package UI

UI_DRAW_SERVICE_NAME    :: "BF_GPU.UI"
UI_DRAW_SERVICE_VERSION :: u32(3)

UI_INPUT_SOURCE_SERVICE_NAME    :: "BF_GPU.UIInput"
UI_INPUT_SOURCE_SERVICE_VERSION :: u32(6)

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

UI_Draw_Command :: struct {
	texture:      u32,
	index_count:  u32,
	index_offset: u32,
	glass:        bool,
	bounds:       [4]f32, // x, y, width, height
	blur:         f32,
}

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

UI_Texture_Region :: struct {
	pixels: [^]u8,
	width:  i32,
	height: i32,
	x:      i32,
	y:      i32,
}

UI_Draw_Service_ABI :: struct {
	instance:       rawptr,
	destroy:        proc(instance: rawptr),

	texture_create: proc(instance: rawptr, id: u32, pixels: [^]u8, width, height: i32) -> bool,
	texture_update: proc(instance: rawptr, id: u32, regions: [^]UI_Texture_Region, count: u32) -> bool,
	texture_destroy: proc(instance: rawptr, id: u32),
	submit:         proc(instance: rawptr, frame: ^UI_Draw_Frame) -> bool,

	target_submit:  proc(instance: rawptr, window: rawptr, frame: ^UI_Draw_Frame) -> bool,
	target_release: proc(instance: rawptr, window: rawptr),

	api_version:    u32,

	// Append-only external GPU texture binding. The renderer owns the image,
	// view, sampler and descriptor set; the UI only holds an id it can put on a
	// texture rect. No per-frame CPU upload or readback is involved.
	texture_bind_external: proc(
		instance: rawptr,
		id: u32,
		width, height: i32,
	) -> bool,
	texture_unbind_external: proc(instance: rawptr, id: u32),
}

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
	Mouse_Leave,
	Focus_Lost,
	Ime_Editing,
}

UI_INPUT_TEXT_MAX :: 128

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
	window_id: u64,

	ime_start:  i32,
	ime_length: i32,
}

UI_Input_Source_ABI :: struct {
	instance:   rawptr,
	destroy:    proc(instance: rawptr),
	poll_event: proc(instance: rawptr, out: ^UI_Input_Event) -> bool,

	set_capture:    proc(instance: rawptr, wants_pointer, wants_keyboard: bool),

	display_scale:  proc(instance: rawptr) -> f32,
	window_size:    proc(instance: rawptr, width, height: ^i32) -> bool,

	set_cursor:     proc(instance: rawptr, cursor: u32),

	get_clipboard:  proc(instance: rawptr, out: [^]u8, capacity: u32) -> u32,
	set_clipboard:  proc(instance: rawptr, text: [^]u8, length: u32),

	window_handle:  proc(instance: rawptr) -> rawptr,

	window_id:      proc(instance: rawptr) -> u64,

	set_text_input_area: proc(instance: rawptr, x, y, w, h: f32, enabled: bool),

	open_url:       proc(instance: rawptr, text: [^]u8, length: u32),

	window_create:   proc(instance: rawptr, title: [^]u8, title_len: u32, x, y, w, h: f32) -> rawptr,
	window_destroy:  proc(instance: rawptr, window: rawptr),
	window_set_rect: proc(instance: rawptr, window: rawptr, x, y, w, h: f32, do_raise: bool),
	window_id_of:    proc(instance: rawptr, window: rawptr) -> u64,

	api_version:    u32,

	window_pixel_density: proc(instance: rawptr, window: rawptr) -> f32,
}
