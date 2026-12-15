package UI

UI_WIDGET_SERVICE_NAME    :: "BF_UI.Widgets"
UI_WIDGET_SERVICE_VERSION :: u32(26)

UI_ICON_NONE :: u32(0)

UI_Toast_Kind :: enum u32 {
	Info,
	Success,
	Warning,
	Error,
}

UI_Asset_Kind :: enum u32 {
	File,
	Model,
	Mesh,
	Texture,
	Material,
	Scene,
	Script,
	Folder,
}

UI_WIDGET_HEADER_HEIGHT :: f32(24)

UI_SIZE_FILL          :: u32(1)
UI_SIZE_EXPAND        :: u32(2)
UI_SIZE_SHRINK_CENTER :: u32(4)

UI_DOCK_NONE   :: u32(0)
UI_DOCK_LEFT   :: u32(1)
UI_DOCK_RIGHT  :: u32(2)
UI_DOCK_TOP    :: u32(3)
UI_DOCK_BOTTOM :: u32(4)
UI_DOCK_CENTER :: u32(5)

UI_THEME_COUNT :: 7
UI_THEME_NAMES := [UI_THEME_COUNT]string {
	"Dark",
	"Light",
	"Ocean",
	"Liquid Glass",
	"Neumorphism",
	"Material 3",
	"Fluent",
}

UI_Widget_Text_Style :: struct {
	colour: [4]f32,
	size:   f32,
	align:  u32, // 0 = left, 1 = centre, 2 = right
	valign: u32, // 0 = top, 1 = middle, 2 = bottom
	clip:    bool,
	overrun: u32,
}

UI_Widget_Style :: struct {
	has_box:        bool,
	bg:             [4]f32,
	border:         [4]f32,
	border_width:   f32,
	corner_radius:  f32,
	content_margin: f32,
	shadow_colour:  [4]f32,
	shadow_size:    f32,
	shadow_spread:  f32,
	shadow_offset:  [2]f32,
	backdrop_blur:  f32,
	max_size:       [2]f32,
	text:           UI_Widget_Text_Style,
	has_anchors:    bool,
	anchors:        [4]f32,
	no_margin:      bool,
	margin:         [4]f32,
	has_margin:     bool,
	square:         bool,
	draggable:      bool,
	blank:          bool,
	clip:           bool,
	variation:      string,
	min_size:       [2]f32,
	separation:      f32,
	has_separation:  bool,
	weight:         f32,
	size_flags_h:   u32,
	size_flags_v:   u32,
	z_index:        i32,
}

UI_Widget_Pressed :: proc "c" (user: rawptr, widget: u64)

UI_Gizmo3D_Mode :: enum u32 {
	Translate,
	Rotate,
	Scale,
	Off,
}

UI_Gizmo3D_Space :: enum u32 {
	World,
	Local,
}

UI_Gizmo3D_State :: struct {
	position:        [3]f32,
	rotation:        quaternion128,
	scale:           [3]f32,
	mode:            UI_Gizmo3D_Mode,
	space:           UI_Gizmo3D_Space,
	view_projection: [16]f32,
	camera_position: [3]f32,
	snap_translate:  f32,
	snap_rotate_deg: f32,
	snap_scale:      f32,
}

UI_Widget_Gizmo3D :: proc "c" (user: rawptr, widget: u64)

UI_Widget_String :: struct {
	ptr: [^]u8,
	len: u32,
}

UI_MENU_ITEM_SEPARATOR :: u32(1 << 0)
UI_MENU_ITEM_DISABLED  :: u32(1 << 1)
UI_MENU_ITEM_CHECKED   :: u32(1 << 2)

UI_Menu_Item :: struct {
	text:     [^]u8,
	text_len: u32,
	flags:    u32,
	icon:     u32, // UI_ICON_NONE, or a texture from create_texture
}

UI_Widget_Selected :: proc "c" (user: rawptr, widget: u64, index: i32)

UI_TABLE_SORT_NONE       :: u32(0)
UI_TABLE_SORT_ASCENDING  :: u32(1)
UI_TABLE_SORT_DESCENDING :: u32(2)

UI_NINE_PATCH_EDGE_STRETCH :: u32(0)
UI_NINE_PATCH_EDGE_TILE    :: u32(1)

UI_NINE_PATCH_CENTRE_STRETCH  :: u32(0)
UI_NINE_PATCH_CENTRE_TILE     :: u32(1)
UI_NINE_PATCH_CENTRE_DISABLED :: u32(2)

UI_Slider_Opts :: struct {
	min, max, value, step: f32
}

UI_MOD_SHIFT :: u32(1 << 0)
UI_MOD_CTRL  :: u32(1 << 1)
UI_MOD_ALT   :: u32(1 << 2)

UI_Pointer_State :: struct {
	x, y:          f32,
	width, height: f32,
	known:         bool,
	down:          bool,
	pressed:       bool,
	released:      bool,
	right_down:    bool,
	right_pressed: bool,
	right_released: bool,
	mods:          u32,
	wheel:         f32,
}

UI_Widget_Service :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	root: proc(instance: rawptr, ctx_raw: rawptr) -> u64,

	make_panel: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,

	make_label: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,

	make_button: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		on_pressed: UI_Widget_Pressed,
		user: rawptr,
	) -> u64,

	make_check_box: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		on: bool,
	) -> u64,

	make_text_box: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		max_length: i32,
	) -> u64,

	make_search_field: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		placeholder: [^]u8,
		placeholder_len: u32,
		style: ^UI_Widget_Style,
		max_width: f32,
		on_submitted: UI_Widget_Pressed,
		user: rawptr,
	) -> u64,

	set_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),
	get_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	set_offsets: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, offsets: [4]f32),
	set_enabled: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, enabled: bool),
	set_visible: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, visible: bool),
	get_visible: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	get_checked: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	set_checked: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, on: bool),

	make_combo_box: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		items: [^]UI_Widget_String,
		item_count: u32,
		selected: i32,
	) -> u64,
	get_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	set_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),
	set_combo_items: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		items: [^]UI_Widget_String,
		item_count: u32,
	) -> bool,

	make_slider: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		opts: ^UI_Slider_Opts,
	) -> u64,
	get_slider: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	set_slider: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, value: f32),

	pointer_state: proc(instance: rawptr, ctx_raw: rawptr) -> UI_Pointer_State,

	measure_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		text: [^]u8,
		text_len: u32,
		size: f32,
	) -> f32,

	set_theme: proc(instance: rawptr, ctx_raw: rawptr, name: [^]u8, name_len: u32) -> bool,

	make_vbox: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_hbox: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_split: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		vertical: bool,
		style: ^UI_Widget_Style,
	) -> u64,
	make_tab_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,

	insert:    proc(instance: rawptr, ctx_raw: rawptr, parent: u64, child: u64, index: i32),
	detach:    proc(instance: rawptr, ctx_raw: rawptr, child: u64),
	dock:      proc(instance: rawptr, ctx_raw: rawptr, panel: u64, container: u64, zone: u32),
	set_weight: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, weight: f32),

	set_min_size:    proc(instance: rawptr, ctx_raw: rawptr, widget: u64, w, h: f32),
	set_manual_size: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, w, h: f32),
	set_size_flags:  proc(instance: rawptr, ctx_raw: rawptr, widget: u64, horizontal, vertical: u32),
	get_parent:      proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> u64,
	get_rect:        proc(instance: rawptr, ctx_raw: rawptr, widget: u64, out: [^]f32) -> bool,

	set_tab_active: proc(instance: rawptr, ctx_raw: rawptr, container: u64, index: i32),
	get_tab_active: proc(instance: rawptr, ctx_raw: rawptr, container: u64) -> i32,

	float_panel: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y, w, h: f32,
	) -> bool,
	unfloat:    proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	is_floating: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	float_rect: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, out: [^]f32) -> bool,

	api_version: u32,

	add_shortcut: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		key: u32,
		mods: u32,
		on_pressed: UI_Widget_Pressed,
		user: rawptr,
	) -> bool,

	clear_shortcuts: proc(instance: rawptr, ctx_raw: rawptr),

	focused_widget: proc(instance: rawptr, ctx_raw: rawptr) -> u64,

	make_gizmo_3d: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		state: ^UI_Gizmo3D_State,
		on_changed: UI_Widget_Gizmo3D,
		on_begin: UI_Widget_Gizmo3D,
		on_end: UI_Widget_Gizmo3D,
		user: rawptr,
	) -> u64,
	set_gizmo_3d_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		state: ^UI_Gizmo3D_State,
	),
	get_gizmo_3d_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^UI_Gizmo3D_State,
	) -> bool,

	make_asset_grid: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	asset_grid_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	asset_grid_add: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		kind: UI_Asset_Kind,
	),
	asset_grid_set_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),
	asset_grid_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	asset_grid_hit: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, x, y: f32) -> i32,
	asset_grid_scroll_to: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),

	make_tree: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	tree_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	tree_add: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		parent: i32,
	) -> i32,
	tree_set_expanded: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		expanded: bool,
	),
	tree_set_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),
	tree_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	make_scroll: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	scroll_offset: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	scroll_set_offset: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, y: f32),
	scroll_max: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,

	set_tab_closable: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, closable: bool),
	tab_take_close: proc(instance: rawptr, ctx_raw: rawptr, container: u64) -> i32,

	rect_contains: proc(instance: rawptr, rect: [^]f32, x, y: f32) -> bool,

	combo_box_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	make_color_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		colour: [4]f32,
	) -> u64,

	make_split_button: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		items: [^]UI_Widget_String,
		item_count: u32,
		disabled_mask: u32,
		selected: i32,
		on_pressed: UI_Widget_Pressed,
		user: rawptr,
	) -> u64,
	split_button_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	split_button_select: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),
	split_button_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	set_tooltip: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),

	tree_expanded: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> bool,

	make_data_table: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		row_height: f32,
		header_height: f32,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	data_table_add_column: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		title: [^]u8,
		title_len: u32,
		width: f32,
		stretch: bool,
	) -> i32,
	data_table_add_row: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		values: [^]UI_Widget_String,
		value_count: u32,
	) -> i32,
	data_table_set_row: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		values: [^]UI_Widget_String,
		value_count: u32,
	) -> bool,
	data_table_clear_rows: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	data_table_refresh: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	data_table_row_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	data_table_cell: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		row: i32,
		column: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	data_table_select_row: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		view: i32,
	),
	data_table_selected_row: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	data_table_sort: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		column: i32,
		direction: u32,
	),
	data_table_scroll: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	data_table_set_scroll: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, y: f32),

	make_context_menu: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	context_menu_set_items: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		items: [^]UI_Menu_Item,
		item_count: u32,
	),
	context_menu_add_item: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		flags: u32,
		icon: u32,
	),
	context_menu_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	context_menu_open: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	),
	context_menu_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	context_menu_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	context_menu_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	make_popup_menu: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
		checkable: bool,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	popup_menu_set_items: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		items: [^]UI_Menu_Item,
		item_count: u32,
	),
	popup_menu_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	popup_menu_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	popup_menu_select: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),
	popup_menu_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	popup_menu_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	make_menu_bar: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_menu_button: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	menu_button_set_items: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		items: [^]UI_Menu_Item,
		item_count: u32,
	),
	menu_button_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	menu_button_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	menu_button_select: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),
	menu_button_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	menu_button_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	create_texture: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		pixels: [^]u8,
		width, height: i32,
	) -> u32,
	destroy_texture: proc(instance: rawptr, ctx_raw: rawptr, texture: u32),

	make_toggle_switch: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		on: bool,
	) -> u64,

	make_progress_bar: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		value, max: f32,
	) -> u64,
	get_progress_bar: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	set_progress_bar: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, value: f32),

	make_spin_box: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		value, min, max, step: f32,
	) -> u64,
	get_spin_box: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	set_spin_box: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, value: f32),

	make_number_input: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		value, min, max, step: f32,
	) -> u64,
	get_number_input: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	set_number_input: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, value: f32),

	make_rating: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		value, max: f32,
		mark: [^]u8,
		mark_len: u32,
	) -> u64,
	get_rating: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	set_rating: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, value: f32),

	make_option_button: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		items: [^]UI_Widget_String,
		item_count: u32,
	) -> u64,
	make_item_list: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		items: [^]UI_Widget_String,
		item_count: u32,
	) -> u64,
	item_list_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	item_list_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	item_list_add: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	) -> i32,
	item_list_remove: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),

	make_segmented: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		items: [^]UI_Widget_String,
		item_count: u32,
	) -> u64,
	segmented_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	make_accordion: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,
	accordion_set_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),
	accordion_open_section: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	make_toast: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
		text: [^]u8,
		text_len: u32,
		kind: UI_Toast_Kind,
		duration: f32,
	) -> u64,
	toast_show: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		kind: UI_Toast_Kind,
		duration: f32,
	),
	toast_is_visible: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	make_link_button: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		link: [^]u8,
		link_len: u32,
		style: ^UI_Widget_Style,
		on_activated: UI_Widget_Pressed,
		user: rawptr,
	) -> u64,

	make_grid_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		columns: i32,
		h_separation: f32,
		v_separation: f32,
		margin: [4]f32,
		show_lines: bool,
		line_colour: [4]f32,
	) -> u64,
	grid_set_columns: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, columns: i32),
	make_margin_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		margin: [4]f32,
	) -> u64,
	make_center_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_panel_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_flow_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_aspect_container: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		ratio: f32,
	) -> u64,
	aspect_set_ratio: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, ratio: f32),
	make_reference_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	make_separator: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		vertical: bool,
	) -> u64,
	make_tab_bar: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,

	make_texture_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		texture: u32,
	) -> u64,
	texture_rect_set_texture: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, texture: u32),
	make_nine_patch_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		texture: u32,
		patch: [4]f32,
		source: [4]f32,
		tint: [4]f32,
		horizontal_edge: u32,
		vertical_edge: u32,
		centre_mode: u32,
	) -> u64,
	nine_patch_set_texture: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, texture: u32),
	nine_patch_set_patch: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, patch: [4]f32),
	nine_patch_set_source: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, source: [4]f32),
	nine_patch_set_tint: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, tint: [4]f32),
	nine_patch_set_modes: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		horizontal_edge: u32,
		vertical_edge: u32,
		centre_mode: u32,
	),
}
