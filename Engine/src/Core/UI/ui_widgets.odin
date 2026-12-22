package UI

UI_WIDGET_SERVICE_NAME    :: "BF_UI.Widgets"
UI_WIDGET_SERVICE_VERSION :: u32(48)

UI_ICON_NONE :: u32(0)

UI_Toast_Kind :: enum u32 {
	Info,
	Success,
	Warning,
	Error,
}

UI_File_Dialog_Mode :: enum u32 {
	Open_File,
	Save_File,
	Open_Folder,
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
	Level,
	Map,
	Skeleton,
	Animation,
	Prefab,
	Graph,
	Collision,
	Species,
	Splat_Layer,
	PCG_Graph,
}

UI_WIDGET_HEADER_HEIGHT :: f32(20)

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
	shrink_weight:  f32,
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
	size:            f32,
}

UI_Widget_Gizmo3D :: proc "c" (user: rawptr, widget: u64)

UI_Gizmo_Mode :: enum u32 {
	All,
	Move,
	Rotate,
	Scale,
}

UI_Gizmo_Handle :: enum u32 {
	None,
	Move_X,
	Move_Y,
	Move_Free,
	Rotate,
	Scale_Top_Left,
	Scale_Top_Right,
	Scale_Bottom_Right,
	Scale_Bottom_Left,
}

UI_Gizmo_State :: struct {
	position:      [2]f32,
	rotation:      f32,
	scale:         [2]f32,
	mode:          UI_Gizmo_Mode,
	snap_position: f32,
	snap_angle:    f32,
}

UI_Widget_Gizmo :: proc "c" (user: rawptr, widget: u64)

UI_Chart_Kind :: enum u32 {
	Bar,
	Line,
	Pie,
}

UI_Visible_Rows :: struct {
	first: i32,
	last:  i32,
}

UI_Widget_Canvas_Paint :: proc "c" (user: rawptr, widget: u64)
UI_Widget_File_Viewer_Load :: proc "c" (user: rawptr, widget: u64)

UI_Audio_Binding :: struct {
	play:     proc "c" (user: rawptr, path: [^]u8, path_len: u32) -> f32,
	stop:     proc "c" (user: rawptr),
	position: proc "c" (user: rawptr) -> f32,
	volume:   proc "c" (user: rawptr, volume: f32),
	user:     rawptr,
}

UI_Widget_String :: struct {
	ptr: [^]u8,
	len: u32,
}

UI_Widget_String_Row :: struct {
	values: [^]UI_Widget_String,
	count:  u32,
}

// A table row source: rows stay in the host and are read on demand. Returned
// text is borrowed until the frame ends.
UI_Table_Source :: struct {
	user:   rawptr,
	count:  proc "c" (user: rawptr) -> i32,
	values: proc "c" (user: rawptr, row: i32) -> UI_Widget_String_Row,
	key:    proc "c" (user: rawptr, row: i32) -> u64,
}

// A virtual-list row source. `key` and `height` are optional (nil keeps the
// index key and the row height). Returned text is borrowed until the frame ends.
UI_List_Source :: struct {
	user:   rawptr,
	count:  proc "c" (user: rawptr) -> i32,
	text:   proc "c" (user: rawptr, row: i32) -> UI_Widget_String,
	key:    proc "c" (user: rawptr, row: i32) -> u64,
	height: proc "c" (user: rawptr, row: i32) -> f32,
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

// Node-graph handles and values. The facade keeps CalcUI's handles opaque to
// consumers, so the two u32 fields are copied through unchanged.
UI_Graph_Node_ID :: struct {
	index:      u32,
	generation: u32,
}

UI_Graph_Port_ID :: struct {
	index:      u32,
	generation: u32,
}

UI_Graph_Wire_ID :: struct {
	index:      u32,
	generation: u32,
}

UI_Graph_Region_ID :: struct {
	index:      u32,
	generation: u32,
}

UI_Graph_Port_Direction :: enum u32 {
	Input,
	Output,
	Both,
}

UI_Graph_Port_Kind :: enum u32 {
	Data,
	Exec,
}

UI_Graph_Value_Kind :: enum u32 {
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
	Colour,
	String,
}

UI_Graph_Value :: struct {
	kind:        UI_Graph_Value_Kind,
	bool_value:  bool,
	int_value:   i32,
	float_value: f32,
	vec2:        [2]f32,
	vec3:        [3]f32,
	colour:      [4]f32,
	text:        [^]u8,
	text_len:    u32,
}

UI_Graph_Port_Desc :: struct {
	name:                [^]u8,
	name_len:            u32,
	direction:           UI_Graph_Port_Direction,
	port_kind:           UI_Graph_Port_Kind,
	type:                [^]u8,
	type_len:            u32,
	colour:              [4]f32,
	capacity:            i32,
	default_value:       UI_Graph_Value,
	tooltip:             [^]u8,
	tooltip_len:         u32,
	visible:             bool,
	components_expanded: bool,
}

UI_Graph_Config_Entry :: struct {
	key:            [^]u8,
	key_len:        u32,
	value:          UI_Graph_Value,
	read_only:      bool,
	hidden_in_body: bool,
	options:        [^]UI_Widget_String,
	option_count:   u32,
}

UI_Graph_Port_Policy :: struct {
	add_inputs:    bool,
	add_outputs:   bool,
	max_inputs:    i32,
	max_outputs:   i32,
	input_type:    [^]u8,
	input_type_len: u32,
	output_type:   [^]u8,
	output_type_len: u32,
	input_prefix:  [^]u8,
	input_prefix_len: u32,
	output_prefix: [^]u8,
	output_prefix_len: u32,
}

UI_Widget_Graph_Configure :: proc "c" (user: rawptr, graph: u64, node: UI_Graph_Node_ID)

UI_Widget_Graph_Node_Preview :: proc "c" (
	user: rawptr,
	graph: u64,
	node: UI_Graph_Node_ID,
	x, y, w, h: f32,
	zoom: f32,
)

UI_Graph_Node_Type_Desc :: struct {
	name:          [^]u8,
	name_len:      u32,
	short_title:   [^]u8,
	short_title_len: u32,
	category:      [^]u8,
	category_len:  u32,
	description:   [^]u8,
	description_len: u32,
	colour:        [4]f32,
	default_size:  [2]f32,
	min_size:      [2]f32,
	max_size:      [2]f32,
	resizable:     bool,
	collapsible:   bool,
	inputs:        [^]UI_Graph_Port_Desc,
	input_count:   u32,
	outputs:       [^]UI_Graph_Port_Desc,
	output_count:  u32,
	config:        [^]UI_Graph_Config_Entry,
	config_count:  u32,
	policy:        UI_Graph_Port_Policy,
	configure:     UI_Widget_Graph_Configure,
	configure_user: rawptr,
	preview_size:  [2]f32,
	preview:       UI_Widget_Graph_Node_Preview,
	preview_user:  rawptr,
}

UI_Graph_Kind_Desc :: struct {
	name:          [^]u8,
	name_len:      u32,
	description:   [^]u8,
	description_len: u32,
	execution:     bool,
	allowed_nodes: [^]UI_Widget_String,
	allowed_count: u32,
}

UI_Widget_Graph_Node_Event :: proc "c" (
	user: rawptr,
	graph: u64,
	node: UI_Graph_Node_ID,
)

UI_Widget_Graph_Wire_Event :: proc "c" (
	user: rawptr,
	graph: u64,
	wire: UI_Graph_Wire_ID,
	x, y: f32,
)

UI_Widget_Graph_Connect_Failed :: proc "c" (
	user: rawptr,
	graph: u64,
	from_node: UI_Graph_Node_ID,
	from_port: UI_Graph_Port_ID,
	to_node: UI_Graph_Node_ID,
	to_port: UI_Graph_Port_ID,
)

UI_Widget_Graph_Type_Compatible :: proc "c" (
	user: rawptr,
	from_type: [^]u8,
	from_len: u32,
	to_type: [^]u8,
	to_len: u32,
) -> bool

UI_Widget_Graph_Validate :: proc "c" (
	user: rawptr,
	graph: u64,
	from_node: UI_Graph_Node_ID,
	from_port: UI_Graph_Port_ID,
	to_node: UI_Graph_Node_ID,
	to_port: UI_Graph_Port_ID,
) -> bool

UI_Graph_Connection_Policy :: struct {
	allow_cycles:    bool,
	type_compatible: UI_Widget_Graph_Type_Compatible,
	validate:        UI_Widget_Graph_Validate,
	user:            rawptr,
}

UI_Graph_Opts :: struct {
	zoom:         f32,
	min_zoom:     f32,
	max_zoom:     f32,
	grid_visible: bool,
	grid_size:    f32,
	grid_major:   f32,
	snap:         bool,
}

UI_Graph_Style :: struct {
	title_height:           f32,
	port_spacing:           f32,
	port_size:              f32,
	pin_ring_width:         f32,
	corner_radius:          f32,
	title_font_size:        f32,
	pin_font_size:          f32,
	config_font_size:       f32,
	wire_width:             f32,
	wire_glow_width:        f32,
	arrow_size:             f32,
	badge_height:           f32,
	badge_padding:          f32,
	node_shadow:            f32,
	shadow_opacity:         f32,
	lod_full_zoom:          f32,
	lod_compact_zoom:       f32,
	region_header_height:   f32,
	region_padding:         f32,
	region_title_font_size: f32,
}

UI_Graph_Inspector_Opts :: struct {
	graph:         u64,
	show_header:   bool,
	show_tabs:     bool,
	label_width:   f32,
	content_width: f32,
}

UI_Graph_Selection_Kind :: enum u32 {
	None,
	Node,
	Nodes,
	Wire,
	Wires,
	Region,
	Regions,
	Mixed,
}

UI_Graph_Selection :: struct {
	kind:         UI_Graph_Selection_Kind,
	node_count:   i32,
	wire_count:   i32,
	region_count: i32,
}

UI_Widget_Graph_Inspector_Applies :: proc "c" (
	user: rawptr,
	summary: ^UI_Graph_Selection,
) -> bool

UI_Widget_Graph_Inspector_Invoke :: proc "c" (
	user: rawptr,
	graph: u64,
	summary: ^UI_Graph_Selection,
)

UI_Graph_Inspector_Action_Desc :: struct {
	name:            [^]u8,
	name_len:        u32,
	label:           [^]u8,
	label_len:       u32,
	description:     [^]u8,
	description_len: u32,
	applies:         UI_Widget_Graph_Inspector_Applies,
	invoke:          UI_Widget_Graph_Inspector_Invoke,
	user:            rawptr,
}

// Wave 21: read-only views of the inspector description CalcUI builds.
// Strings are borrowed until the description handle is freed.
UI_Graph_Inspector_Field_Kind :: enum u32 {
	Text,
	Number,
	Bool,
	Choice,
	Colour_Swatch,
	Read_Only,
	Button,
}

UI_Graph_Inspector_Source :: enum u32 {
	None,
	Node_Title,
	Config,
	Port_Name,
	Port_Type,
	Region_Title,
	Region_Colour,
	Region_Move_Nodes,
	Region_Count,
	Wire_Type,
	Wire_Endpoints,
	Action,
	Reroute_Inputs,
	Reroute_Output,
	Reroute_Split,
	Reroute_Clear,
}

UI_Graph_Inspector_Tab_Info :: struct {
	key:           [^]u8,
	key_len:       u32,
	label:         [^]u8,
	label_len:     u32,
	section_count: u32,
}

UI_Graph_Inspector_Section_Info :: struct {
	key:         [^]u8,
	key_len:     u32,
	title:       [^]u8,
	title_len:   u32,
	field_count: u32,
}

UI_Graph_Inspector_Field_Info :: struct {
	key:          [^]u8,
	key_len:      u32,
	label:        [^]u8,
	label_len:    u32,
	kind:         UI_Graph_Inspector_Field_Kind,
	source:       UI_Graph_Inspector_Source,
	value:        UI_Graph_Value,
	enabled:      bool,
	tooltip:      [^]u8,
	tooltip_len:  u32,
	option_count: u32,
	swatch_count: u32,
	node:         UI_Graph_Node_ID,
	port:         UI_Graph_Port_ID,
	region:       UI_Graph_Region_ID,
	wire:         UI_Graph_Wire_ID,
}

UI_Graph_Inspector_Action_Info :: struct {
	name:            [^]u8,
	name_len:        u32,
	label:           [^]u8,
	label_len:       u32,
	description:     [^]u8,
	description_len: u32,
}

// Wave 22: node graph model, identity and enumeration facade.
UI_Graph_Node_Kind :: enum u32 {
	Normal,
	Reroute_Dot,
	Reroute_Convert,
}

UI_Graph_Model_Info :: struct {
	revision:     u64,
	node_count:   i32,
	wire_count:   i32,
	region_count: i32,
	type_count:   i32,
	zoom:         f32,
	min_zoom:     f32,
	max_zoom:     f32,
	zoom_step:    f32,
	pan:          [2]f32,
	grid_visible: bool,
	grid_size:    f32,
	grid_major:   f32,
	snap:         bool,
}

// Custom widget classes. Hooks receive the same opaque packed widget handle the
// facade uses everywhere else; a hook that draws or measures does so through the
// custom_draw_* / custom_measure_text entries on the service.
UI_Key :: enum u32 {
	None,
	A, B, C, D, E, F, G, H, I, J, K, L, M,
	N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
	Digit0, Digit1, Digit2, Digit3, Digit4,
	Digit5, Digit6, Digit7, Digit8, Digit9,
	Space, Enter, Escape, Tab, Backspace, Delete, Insert,
	Left, Right, Up, Down, Home, End,
	Page_Up, Page_Down,
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
}

UI_FOCUS_NONE  :: u32(0)
UI_FOCUS_CLICK :: u32(1)
UI_FOCUS_ALL   :: u32(2)

UI_DIRTY_MEASURE :: u32(1 << 0)
UI_DIRTY_ARRANGE :: u32(1 << 1)
UI_DIRTY_VISUAL  :: u32(1 << 2)
UI_DIRTY_HIT     :: u32(1 << 3)

UI_Custom_Pointer_Event_Kind :: enum u32 {
	Down,
	Up,
	Move,
	Wheel,
}

UI_Custom_Pointer_Event :: struct {
	kind:   UI_Custom_Pointer_Event_Kind,
	pos:    [2]f32,
	local:  [2]f32,
	global: [2]f32,
	button: u32, // 0 = left, 1 = middle, 2 = right
	clicks: i32,
	amount: f32,
}

UI_Custom_Key_Event :: struct {
	key:    UI_Key,
	mods:   u32,
	repeat: bool,
}

UI_Widget_Type :: enum u32 {
	Panel,
	Button,
	Label,
	Image,
	TextBox,
	ScrollArea,
	Split,
	Tabs,
	VBox,
	HBox,
	GridContainer,
	MarginContainer,
	CenterContainer,
	PanelContainer,
	ScrollContainer,
	ScrollBar,
	FlowContainer,
	AspectRatioContainer,
	TabContainer,
	ColorRect,
	TextureRect,
	NinePatchRect,
	ReferenceRect,
	RichTextLabel,
	ItemList,
	Tree,
	TabBar,
	HSeparator,
	VSeparator,
	MenuBar,
	CheckBox,
	OptionButton,
	MenuButton,
	LinkButton,
	HSlider,
	VSlider,
	SpinBox,
	ProgressBar,
	PopupMenu,
	PopupPanel,
	AcceptDialog,
	ConfirmationDialog,
	FileDialog,
	Toast,
	CommandPalette,
	Rating,
	Segmented,
	ToggleSwitch,
	ComboBox,
	VirtualList,
	DataTable,
	DatePicker,
	TimePicker,
	ColorPicker,
	EmojiPicker,
	Accordion,
	ContextMenu,
	ChatInput,
	SearchField,
	NumberInput,
	Tooltip,
	Chart,
	NodeGraph,
	NodeGraphInspector,
	Canvas,
	FileViewer,
	RichTextEditor,
	VectorDrawing,
	AudioPlayer,
	Gizmo,
	Gizmo3D,
	AssetGrid,
	SplitButton,
}

UI_Mouse_Filter :: enum u32 {
	Stop,
	Pass,
	Ignore,
}

UI_Focus_Mode :: enum u32 {
	None,
	Click,
	All,
}

UI_Clip_Contents :: enum u32 {
	Default,
	On,
	Off,
}

UI_Layout_Direction :: enum u32 {
	Inherit,
	Locale,
	LTR,
	RTL,
}

UI_Dirty_Kind :: enum u32 {
	Measure,
	Arrange,
	Visual,
	Hit,
	Theme,
}

UI_Access_Role :: enum u32 {
	None,
	Group,
	Panel,
	Label,
	Heading,
	Button,
	Toggle_Button,
	Check_Box,
	Radio_Button,
	Text_Input,
	Password_Input,
	Search_Input,
	Number_Input,
	Slider,
	Spin_Box,
	Progress_Bar,
	Combo_Box,
	List,
	List_Item,
	Tree,
	Tree_Item,
	Table,
	Menu,
	Menu_Bar,
	Menu_Item,
	Tab,
	Tab_List,
	Dialog,
	Window,
	Tooltip,
	Status,
	Image,
	Link,
	Separator,
	Scroll_Bar,
	Canvas,
	Chart,
	Custom,
}

UI_ACCESS_STATE_DISABLED :: u32(1 << 0)
UI_ACCESS_STATE_HIDDEN :: u32(1 << 1)
UI_ACCESS_STATE_FOCUSED :: u32(1 << 2)
UI_ACCESS_STATE_SELECTED :: u32(1 << 3)
UI_ACCESS_STATE_EXPANDED :: u32(1 << 4)
UI_ACCESS_STATE_CHECKED :: u32(1 << 5)
UI_ACCESS_STATE_PRESSED :: u32(1 << 6)
UI_ACCESS_STATE_REQUIRED :: u32(1 << 7)
UI_ACCESS_STATE_READ_ONLY :: u32(1 << 8)
UI_ACCESS_STATE_MULTILINE :: u32(1 << 9)
UI_ACCESS_STATE_HAS_POPUP :: u32(1 << 10)
UI_ACCESS_STATE_EDITABLE :: u32(1 << 11)
UI_ACCESS_STATE_BUSY :: u32(1 << 12)
UI_ACCESS_STATE_INVALID :: u32(1 << 13)

UI_Access_Relation :: enum u32 {
	Labelled_By,
	Described_By,
	Controls,
	Controlled_By,
	Flow_To,
	Flow_From,
	Required_By,
	Required_For,
	Details,
	Details_For,
}

UI_Access_Value :: struct {
	text:     [^]u8,
	text_len: u32,
	number:   f64,
	min:      f64,
	max:      f64,
	step:     f64,
	percent:  f32,
}

UI_Access_Info :: struct {
	role:            UI_Access_Role,
	name:            [^]u8,
	name_len:        u32,
	description:     [^]u8,
	description_len: u32,
	value:           UI_Access_Value,
	states:          u32,
	role_set:        bool,
	name_set:        bool,
	value_set:       bool,
}

UI_Custom_Signal_Value_Kind :: enum u32 {
	None,
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
	Colour,
	String,
}

UI_Custom_Signal_Value :: struct {
	kind:        UI_Custom_Signal_Value_Kind,
	bool_value:  bool,
	int_value:   i32,
	float_value: f32,
	vec2:        [2]f32,
	vec3:        [3]f32,
	colour:      [4]f32,
	text:        [^]u8,
	text_len:    u32,
}

UI_Widget_Custom_Signal :: proc "c" (
	user: rawptr,
	widget: u64,
	value: ^UI_Custom_Signal_Value,
)

UI_Widget_Custom_Access :: proc "c" (
	user: rawptr,
	widget: u64,
	info: ^UI_Access_Info,
)

UI_Widget_Custom_Scene_Constructor :: proc "c" (
	user: rawptr,
	parent: u64,
	name: [^]u8,
	name_len: u32,
	text: [^]u8,
	text_len: u32,
) -> u64

UI_Widget_Custom_Construct :: proc "c" (user: rawptr, widget: u64)
UI_Widget_Custom_Destroy :: proc "c" (user: rawptr, widget: u64)
UI_Widget_Custom_Draw :: proc "c" (user: rawptr, widget: u64, x, y, w, h: f32)
UI_Widget_Custom_Layout :: proc "c" (user: rawptr, widget: u64, x, y, w, h: f32)
UI_Widget_Custom_Measure :: proc "c" (user: rawptr, widget: u64, out: ^[2]f32)
UI_Widget_Custom_Measure_Width :: proc "c" (
	user: rawptr,
	widget: u64,
	width: f32,
	out: ^[2]f32,
)
UI_Widget_Custom_Update :: proc "c" (user: rawptr, widget: u64, dt: f32)
UI_Widget_Custom_Click :: proc "c" (user: rawptr, widget: u64)
UI_Widget_Custom_Pointer :: proc "c" (
	user: rawptr,
	widget: u64,
	event: ^UI_Custom_Pointer_Event,
)
UI_Widget_Custom_Key :: proc "c" (
	user: rawptr,
	widget: u64,
	event: ^UI_Custom_Key_Event,
)
UI_Widget_Custom_Text_Input :: proc "c" (
	user: rawptr,
	widget: u64,
	text: [^]u8,
	text_len: u32,
)
UI_Widget_Custom_Hit_Test :: proc "c" (
	user: rawptr,
	widget: u64,
	x, y: f32,
) -> bool

UI_Custom_Widget_Hooks :: struct {
	construct:     UI_Widget_Custom_Construct,
	destroy:       UI_Widget_Custom_Destroy,
	draw:          UI_Widget_Custom_Draw,
	layout:        UI_Widget_Custom_Layout,
	measure:       UI_Widget_Custom_Measure,
	measure_width: UI_Widget_Custom_Measure_Width,
	content_size:  UI_Widget_Custom_Measure,
	update:        UI_Widget_Custom_Update,
	post_update:   UI_Widget_Custom_Update,
	click:         UI_Widget_Custom_Click,
	pointer:       UI_Widget_Custom_Pointer,
	key:           UI_Widget_Custom_Key,
	text_input:    UI_Widget_Custom_Text_Input,
	hit_test:      UI_Widget_Custom_Hit_Test,
	access:        UI_Widget_Custom_Access,
}

UI_Custom_Widget_Class_Desc :: struct {
	name:             [^]u8,
	name_len:         u32,
	style:            ^UI_Widget_Style,
	hooks:            UI_Custom_Widget_Hooks,
	uses_arrow_keys:  bool,
	interactive:      bool,
	focus_ring:       bool,
	owns_children:    bool,
	base_type:        UI_Widget_Type,
	signals:          [^]UI_Widget_String,
	signal_count:     u32,
	access_role:      UI_Access_Role,
	constructor:      UI_Widget_Custom_Scene_Constructor,
	constructor_user: rawptr,
}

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

UI_Text_Rules :: struct {
	max_length:  i32,
	min_length:  i32,
	allowed:     [^]u8,
	allowed_len: u32,
	pattern:     [^]u8,
	pattern_len: u32,
}

UI_STYLE_FIELD_BG                 :: u32(1 << 0)
UI_STYLE_FIELD_BORDER             :: u32(1 << 1)
UI_STYLE_FIELD_BORDER_WIDTH       :: u32(1 << 2)
UI_STYLE_FIELD_PADDING            :: u32(1 << 3)
UI_STYLE_FIELD_CORNER_RADIUS      :: u32(1 << 4)
UI_STYLE_FIELD_SHADOW             :: u32(1 << 5)
UI_STYLE_FIELD_SHADOW_SPREAD      :: u32(1 << 6)
UI_STYLE_FIELD_SHADOW_INSET       :: u32(1 << 7)
UI_STYLE_FIELD_EXPAND_MARGIN      :: u32(1 << 8)
UI_STYLE_FIELD_BACKDROP_BLUR      :: u32(1 << 9)
UI_STYLE_FIELD_TEXT               :: u32(1 << 10)
UI_STYLE_FIELD_TRANSITION         :: u32(1 << 11)
UI_STYLE_FIELD_OPTICS_REFRACTION  :: u32(1 << 12)
UI_STYLE_FIELD_OPTICS_DISPERSION  :: u32(1 << 13)
UI_STYLE_FIELD_OPTICS_FRESNEL     :: u32(1 << 14)
UI_STYLE_FIELD_OPTICS_SATURATION  :: u32(1 << 15)

UI_TEXT_FIELD_FAMILY          :: u32(1 << 0)
UI_TEXT_FIELD_SIZE            :: u32(1 << 1)
UI_TEXT_FIELD_COLOUR          :: u32(1 << 2)
UI_TEXT_FIELD_HOVER_COLOUR    :: u32(1 << 3)
UI_TEXT_FIELD_PRESSED_COLOUR  :: u32(1 << 4)
UI_TEXT_FIELD_DISABLED_COLOUR :: u32(1 << 5)
UI_TEXT_FIELD_FOCUS_COLOUR    :: u32(1 << 6)
UI_TEXT_FIELD_ALIGN           :: u32(1 << 7)
UI_TEXT_FIELD_VALIGN          :: u32(1 << 8)
UI_TEXT_FIELD_WRAP            :: u32(1 << 9)
UI_TEXT_FIELD_SPACING         :: u32(1 << 10)
UI_TEXT_FIELD_TRANSFORM       :: u32(1 << 11)
UI_TEXT_FIELD_OVERRUN         :: u32(1 << 12)
UI_TEXT_FIELD_CLIP            :: u32(1 << 13)
UI_TEXT_FIELD_OUTLINE_COLOUR  :: u32(1 << 14)
UI_TEXT_FIELD_OUTLINE_SIZE    :: u32(1 << 15)
UI_TEXT_FIELD_SHADOW_COLOUR   :: u32(1 << 16)
UI_TEXT_FIELD_SHADOW_OFFSET   :: u32(1 << 17)

UI_Theme_State :: enum u32 {
	Normal,
	Hovered,
	Pressed,
	Disabled,
	Focused,
}

UI_Style_Box :: struct {
	bg:                [4]f32,
	border:            [4][4]f32,
	border_width:      [4]f32,
	corner_radius:     [4]f32,
	content_margin:    [4]f32,
	expand_margin:     [4]f32,
	shadow_colour:     [4]f32,
	shadow_size:       f32,
	shadow_spread:     f32,
	shadow_offset:     [2]f32,
	shadow_inset:      bool,
	backdrop_blur:     f32,
	optics_refraction: f32,
	optics_dispersion: f32,
	optics_fresnel:    f32,
	optics_saturation: f32,
	anti_aliasing:     bool,
}

UI_Theme_Text_Style :: struct {
	fields:          u32,
	family:          [^]u8,
	family_len:      u32,
	size:            f32,
	colour:          [4]f32,
	hover_colour:    [4]f32,
	pressed_colour:  [4]f32,
	disabled_colour: [4]f32,
	focus_colour:    [4]f32,
	align:           u32,
	valign:          u32,
	wrap:            u32,
	spacing:         f32,
	transform:       u32,
	overrun:         u32,
	clip:            bool,
	outline_colour:  [4]f32,
	outline_size:    f32,
	shadow_colour:   [4]f32,
	shadow_offset:   [2]f32,
}

UI_Theme_Style :: struct {
	fields:              u32,
	box:                 UI_Style_Box,
	text:                UI_Theme_Text_Style,
	transition_duration: f32,
	transition_easing:   UI_Animation_Easing,
}

UI_Animation_Property :: enum u32 {
	None,
	Background,
	Border,
	Shadow,
	Shadow_Spread,
	Shadow_Inset,
	Opacity,
	Width,
	Height,
	Position,
}

UI_Animation_Easing :: enum u32 {
	Linear,
	In_Quad,
	Out_Quad,
	In_Out_Quad,
	In_Cubic,
	Out_Cubic,
	In_Out_Cubic,
	In_Sine,
	Out_Sine,
	In_Out_Sine,
	Smooth,
}

UI_Animation_State :: enum u32 {
	Delayed,
	Running,
	Paused,
	Completed,
	Cancelled,
}

UI_Animation_Value_Kind :: enum u32 {
	None,
	Scalar,
	Vector,
	Colour,
}

UI_Animation_Value :: struct {
	kind:   UI_Animation_Value_Kind,
	scalar: f32,
	vector: [2]f32,
	colour: [4]f32,
}

UI_Animation_Complete :: proc "c" (
	user: rawptr,
	animation: u64,
	widget: u64,
	value: ^UI_Animation_Value,
)

UI_Animation_Desc :: struct {
	target:      u64,
	property:    UI_Animation_Property,
	from:        UI_Animation_Value,
	to:          UI_Animation_Value,
	duration:    f32,
	delay:       f32,
	easing:      UI_Animation_Easing,
	repeat:      i32,
	ping_pong:   bool,
	on_complete: UI_Animation_Complete,
	user:        rawptr,
}

UI_Animation_Info :: struct {
	target:     u64,
	property:   UI_Animation_Property,
	from:       UI_Animation_Value,
	to:         UI_Animation_Value,
	value:      UI_Animation_Value,
	elapsed:    f32,
	duration:   f32,
	delay_left: f32,
	easing:     UI_Animation_Easing,
	state:      UI_Animation_State,
	repeat:     i32,
	ping_pong:  bool,
}

UI_Scene_Severity :: enum u32 {
	Note,
	Warning,
	Error,
}

UI_Scene_Diagnostic :: struct {
	severity: UI_Scene_Severity,
	line:     i32,
	node:     UI_Widget_String,
	property: UI_Widget_String,
	message:  UI_Widget_String,
}

UI_Scene_Property :: struct {
	key:   UI_Widget_String,
	value: UI_Widget_String,
	line:  i32,
}

UI_Scene_Node_Info :: struct {
	name:           UI_Widget_String,
	type:           UI_Widget_String,
	parent:         UI_Widget_String,
	path:           UI_Widget_String,
	text:           UI_Widget_String,
	line:           i32,
	skipped:        bool,
	owns_name:      bool,
	property_count: u32,
	uid:            u64,
	variation:      UI_Widget_String,
}

UI_Scene_Connection :: struct {
	signal: UI_Widget_String,
	from:   UI_Widget_String,
	to:     UI_Widget_String,
	method: UI_Widget_String,
	line:   i32,
}

UI_Scene_Property_Kind :: enum u32 {
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
	Vec4,
	Colour,
	String,
	Multiline,
	Enum,
}

UI_Scene_Property_Desc :: struct {
	key:           UI_Widget_String,
	label:         UI_Widget_String,
	group:         UI_Widget_String,
	kind:          UI_Scene_Property_Kind,
	default_value: UI_Widget_String,
	options:       UI_Widget_String,
	has_range:     bool,
	min_value:     f32,
	max_value:     f32,
	step:          f32,
}

UI_Scene_Signal_Handler :: proc "c" (
	user: rawptr,
	source: u64,
	target: u64,
	signal: [^]u8,
	signal_len: u32,
	method: [^]u8,
	method_len: u32,
	value: ^UI_Custom_Signal_Value,
)

UI_Scene_Dock :: struct {
	version:         i32,
	has_version:     bool,
	viewport:        [4]f32,
	has_viewport:    bool,
	window_rect:     [4]f32,
	has_window_rect: bool,
	line:            i32,
}

UI_Scene_Constructor :: proc "c" (
	user: rawptr,
	parent: u64,
	name: [^]u8,
	name_len: u32,
	text: [^]u8,
	text_len: u32,
) -> u64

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

UI_WIDGET_SIGNAL_COUNT :: 12

UI_Widget_Signal :: enum u32 {
	Pressed,
	Toggled,
	Value_Changed,
	Colour_Changed,
	Text_Changed,
	Item_Selected,
	Submitted,
	Focus_Entered,
	Focus_Exited,
	Dragged,
	Resized,
	Link_Activated,
}

UI_Widget_Signal_Data :: struct {
	on:       bool,
	value:    f32,
	colour:   [4]f32,
	text:     [^]u8,
	text_len: u32,
	index:    i32,
	delta:    [2]f32,
	size:     [2]f32,
}

UI_Widget_Signal_Callback :: proc "c" (
	user: rawptr,
	widget: u64,
	signal: UI_Widget_Signal,
	data: ^UI_Widget_Signal_Data,
)

UI_Grow :: enum u32 {
	Begin,
	End,
	Both,
}

UI_Split_Direction :: enum u32 {
	Horizontal,
	Vertical,
}

UI_Scroll_Bar_Side :: enum u32 {
	Right,
	Left,
	Top,
	Bottom,
	None,
}

UI_Grid_Track_Kind :: enum u32 {
	Auto,
	Fixed,
	Flexible,
}

UI_Grid_Track :: struct {
	kind:     UI_Grid_Track_Kind,
	size:     f32,
	weight:   f32,
	min_size: f32,
	max_size: f32,
}

UI_Grid_Placement :: struct {
	row:         i32,
	column:      i32,
	row_span:    i32,
	column_span: i32,
}

UI_Undo_Kind :: enum u32 {
	Programmatic,
	Typing,
	Backspace,
	Delete,
	Replace,
	Paste,
}

UI_Table_Column :: struct {
	title:     UI_Widget_String,
	width:     f32,
	min_width: f32,
	stretch:   bool,
	sort:      u32,
}

UI_Table_Column_Desc :: struct {
	title:     [^]u8,
	title_len: u32,
	width:     f32,
	min_width: f32,
	stretch:   bool,
	sort:      u32,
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

	make_color_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		colour: [4]f32,
	) -> u64,
	get_color_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	set_color_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		colour: [4]f32,
	),
	set_color_picker_hsv: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		hue, saturation, value: f32,
	),
	color_picker_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	color_picker_set_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, open: bool),

	make_date_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		year, month, day: i32,
	) -> u64,
	get_date_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out_year: ^i32,
		out_month: ^i32,
		out_day: ^i32,
	) -> bool,
	set_date_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		year, month, day: i32,
	),
	date_picker_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	date_picker_set_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, open: bool),

	make_time_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		hour, minute: i32,
	) -> u64,
	get_time_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out_hour: ^i32,
		out_minute: ^i32,
	) -> bool,
	set_time_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		hour, minute: i32,
	),
	time_picker_add_minutes: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		minutes: i32,
	),
	time_picker_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	time_picker_set_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, open: bool),

	make_emoji_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		emoji: [^]u8,
		emoji_len: u32,
		group: i32,
	) -> u64,
	get_emoji_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	set_emoji_picker: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		emoji: [^]u8,
		emoji_len: u32,
	),
	get_emoji_picker_group: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	set_emoji_picker_group: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, group: i32),
	emoji_picker_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	emoji_picker_set_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, open: bool),

	make_command_palette: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	command_palette_add_command: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		label: [^]u8,
		label_len: u32,
		keywords: [^]u8,
		keywords_len: u32,
	) -> i32,
	command_palette_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	command_palette_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	command_palette_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	command_palette_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	command_palette_match_index: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		row: i32,
	) -> i32,

	make_chat_input: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		on_submitted: UI_Widget_Pressed,
		user: rawptr,
	) -> u64,
	chat_input_add_line: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		who: [^]u8,
		who_len: u32,
		text: [^]u8,
		text_len: u32,
		system: bool,
	),
	chat_input_line_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	chat_input_line_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	chat_input_clear_lines: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	chat_input_scroll: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, lines: f32),
	chat_input_submit: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),

	make_accept_dialog: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		text: [^]u8,
		text_len: u32,
	) -> u64,
	make_confirmation_dialog: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		text: [^]u8,
		text_len: u32,
	) -> u64,
	dialog_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	dialog_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	dialog_accept: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	dialog_was_accepted: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	dialog_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	make_file_dialog: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		mode: UI_File_Dialog_Mode,
	) -> u64,
	file_dialog_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	file_dialog_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	file_dialog_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	file_dialog_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	file_dialog_set_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		path: [^]u8,
		path_len: u32,
	),

	make_rich_text_label: proc(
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
	make_rich_text_editor: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		style: ^UI_Widget_Style,
		wrap: bool,
		max_length: i32,
		min_length: i32,
		allowed: [^]u8,
		allowed_len: u32,
		pattern: [^]u8,
		pattern_len: u32,
	) -> u64,
	rich_text_editor_is_wrapped: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	rich_text_editor_set_wrap: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, wrap: bool),
	rich_text_editor_cursor_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	rich_text_editor_add_cursor: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		offset: i32,
	) -> i32,
	rich_text_editor_remove_cursor: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> i32,
	rich_text_editor_cursor: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out_caret: ^i32,
		out_sel_start: ^i32,
		out_sel_end: ^i32,
	) -> bool,
	rich_text_editor_set_caret: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		offset: i32,
		extend: bool,
	),
	rich_text_editor_move_caret: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		forward: bool,
		extend: bool,
	),
	rich_text_editor_select_all: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	rich_text_editor_insert_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),
	rich_text_editor_backspace: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	rich_text_editor_delete: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	rich_text_editor_scroll: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		dx, dy: f32,
	),

	make_chart: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		kind: UI_Chart_Kind,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	chart_set_kind: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, kind: UI_Chart_Kind),
	chart_add_series: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
		values: [^]f32,
		value_count: u32,
		colour: [4]f32,
	) -> i32,
	chart_series_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	chart_set_labels: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		labels: [^]UI_Widget_String,
		label_count: u32,
	),
	chart_value_at: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32) -> f32,
	chart_point_at: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> i32,
	chart_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	make_canvas: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		repaint_rate: f32,
		on_paint: UI_Widget_Canvas_Paint,
		user: rawptr,
	) -> u64,
	canvas_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	canvas_item_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	canvas_set_repaint_rate: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, rate: f32),
	canvas_set_paint: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		on_paint: UI_Widget_Canvas_Paint,
		user: rawptr,
	),
	canvas_add_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		pos: [2]f32,
		size: [2]f32,
		colour: [4]f32,
	),
	canvas_add_circle: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		pos: [2]f32,
		size: [2]f32,
		colour: [4]f32,
	),
	canvas_add_line: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		from: [2]f32,
		to: [2]f32,
		colour: [4]f32,
	),
	canvas_add_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		pos: [2]f32,
		text: [^]u8,
		text_len: u32,
		colour: [4]f32,
	),
	canvas_add_texture: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		pos: [2]f32,
		size: [2]f32,
		texture: u32,
		colour: [4]f32,
	),

	make_vector_drawing: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	vector_drawing_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	vector_drawing_shape_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	vector_drawing_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	vector_drawing_shape_at: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> i32,
	vector_drawing_move_shape: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		dx, dy: f32,
	),
	vector_drawing_zoom: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	vector_drawing_set_zoom: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		zoom: f32,
	),
	vector_drawing_add_line: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		ax, ay, bx, by: f32,
		colour: [4]f32,
		width: f32,
	) -> i32,
	vector_drawing_add_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		top_left: [2]f32,
		bottom_right: [2]f32,
		colour: [4]f32,
		width: f32,
	) -> i32,
	vector_drawing_add_ellipse: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		centre: [2]f32,
		radii: [2]f32,
		colour: [4]f32,
		width: f32,
	) -> i32,
	vector_drawing_add_polygon: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		points: [^]f32,
		point_count: u32,
		colour: [4]f32,
		width: f32,
	) -> i32,

	make_virtual_list: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		row_height: f32,
		on_selected: UI_Widget_Selected,
		user: rawptr,
	) -> u64,
	virtual_list_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	virtual_list_add: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		key: u64,
	) -> i32,
	virtual_list_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	virtual_list_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	virtual_list_refresh: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	virtual_list_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	virtual_list_is_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> bool,
	virtual_list_select: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),
	virtual_list_toggle: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),
	virtual_list_clear_selection: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	virtual_list_scroll: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	virtual_list_set_scroll: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		scroll: f32,
	),
	virtual_list_row_height: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	virtual_list_set_row_height: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		height: f32,
	),
	virtual_list_first_row: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	virtual_list_set_first_row: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		row: i32,
	),
	virtual_list_visible_rows: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> UI_Visible_Rows,
	virtual_list_key: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> u64,

	make_gizmo: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		state: ^UI_Gizmo_State,
		base_size, min_scale, max_scale: f32,
		on_changed: UI_Widget_Gizmo,
		on_begin: UI_Widget_Gizmo,
		on_end: UI_Widget_Gizmo,
		user: rawptr,
	) -> u64,
	set_gizmo_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		state: ^UI_Gizmo_State,
	),
	get_gizmo_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^UI_Gizmo_State,
	) -> bool,
	gizmo_set_mode: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, mode: UI_Gizmo_Mode),
	gizmo_mode: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> UI_Gizmo_Mode,
	gizmo_handle_at: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> UI_Gizmo_Handle,

	make_file_viewer: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		on_selected: UI_Widget_Selected,
		on_load: UI_Widget_File_Viewer_Load,
		user: rawptr,
	) -> u64,
	file_viewer_set_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		path: [^]u8,
		path_len: u32,
	),
	file_viewer_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	file_viewer_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	file_viewer_add_entry: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
		size: i64,
		directory: bool,
	),
	file_viewer_entry_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	file_viewer_entry_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	file_viewer_entry_size: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> i64,
	file_viewer_entry_is_directory: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> bool,
	file_viewer_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	file_viewer_select: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),

	make_audio_player: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		path: [^]u8,
		path_len: u32,
		volume: f32,
		loops: bool,
	) -> u64,
	audio_player_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	audio_player_set_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		path: [^]u8,
		path_len: u32,
	),
	audio_player_is_playing: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	audio_player_position: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	audio_player_length: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	audio_player_play: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	audio_player_stop: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	audio_player_set_loops: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, loops: bool),
	set_audio_binding: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		binding: ^UI_Audio_Binding,
	),
	audio_volume: proc(instance: rawptr, ctx_raw: rawptr) -> f32,
	set_audio_volume: proc(instance: rawptr, ctx_raw: rawptr, volume: f32),

	make_node_graph: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		opts: ^UI_Graph_Opts,
	) -> u64,
	node_graph_set_callbacks: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		on_node_double_click: UI_Widget_Graph_Node_Event,
		on_wire_double_click: UI_Widget_Graph_Wire_Event,
		on_connect_failed: UI_Widget_Graph_Connect_Failed,
		user: rawptr,
	),
	node_graph_register_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		desc: ^UI_Graph_Node_Type_Desc,
	) -> i32,
	node_graph_register_kind: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		desc: ^UI_Graph_Kind_Desc,
	) -> i32,
	node_graph_set_kind: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
	) -> bool,
	node_graph_kind_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_kind_allows: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_name: [^]u8,
		type_len: u32,
	) -> bool,
	node_graph_add_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		title: [^]u8,
		title_len: u32,
		x, y: f32,
	) -> UI_Graph_Node_ID,
	node_graph_add_typed_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_name: [^]u8,
		type_len: u32,
		x, y: f32,
	) -> UI_Graph_Node_ID,
	node_graph_remove_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	),
	node_graph_set_node_title: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		title: [^]u8,
		title_len: u32,
	) -> bool,
	node_graph_node_title: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_node_type_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_node_position: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: ^[2]f32,
	) -> bool,
	node_graph_node_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	node_graph_wire_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	node_graph_region_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	node_graph_port_count: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> i32,
	node_graph_port_at: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		index: i32,
	) -> UI_Graph_Port_ID,
	node_graph_port_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_port_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_revision: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> u64,
	node_graph_add_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		name: [^]u8,
		name_len: u32,
		direction: UI_Graph_Port_Direction,
	) -> UI_Graph_Port_ID,
	node_graph_add_typed_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		desc: ^UI_Graph_Port_Desc,
	) -> UI_Graph_Port_ID,
	node_graph_remove_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_set_ports: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		descs: [^]UI_Graph_Port_Desc,
		desc_count: u32,
	),
	node_graph_set_port_properties: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		name: [^]u8,
		name_len: u32,
		type_name: [^]u8,
		type_len: u32,
	) -> bool,
	node_graph_set_config_value: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		key: [^]u8,
		key_len: u32,
		value: ^UI_Graph_Value,
	),
	node_graph_get_config_value: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		key: [^]u8,
		key_len: u32,
		out: ^UI_Graph_Value,
		out_text: [^]u8,
		out_text_capacity: u32,
	) -> bool,
	node_graph_connect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		from_node: UI_Graph_Node_ID,
		from_port: UI_Graph_Port_ID,
		to_node: UI_Graph_Node_ID,
		to_port: UI_Graph_Port_ID,
	) -> UI_Graph_Wire_ID,
	node_graph_disconnect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
	),
	node_graph_reconnect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
		to_node: UI_Graph_Node_ID,
		to_port: UI_Graph_Port_ID,
	) -> UI_Graph_Wire_ID,
	node_graph_set_connection_policy: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		policy: ^UI_Graph_Connection_Policy,
	),
	node_graph_select_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		add: bool,
	),
	node_graph_select_wire: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
		add: bool,
	),
	node_graph_select_all: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_clear_selection: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_delete_selection: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_copy: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_cut: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_paste: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_duplicate: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_undo_begin: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_undo_commit: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		label: [^]u8,
		label_len: u32,
	),
	node_graph_undo_cancel: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_can_undo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	node_graph_can_redo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	node_graph_undo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	node_graph_redo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	node_graph_add_region: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		title: [^]u8,
		title_len: u32,
		x, y, w, h: f32,
	) -> UI_Graph_Region_ID,
	node_graph_add_region_around_selection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		title: [^]u8,
		title_len: u32,
	) -> UI_Graph_Region_ID,
	node_graph_remove_region: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
	),
	node_graph_set_region_title: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
		title: [^]u8,
		title_len: u32,
	) -> bool,
	node_graph_set_region_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
		colour: [4]f32,
	) -> bool,
	node_graph_set_region_move_contained: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
		move_contained: bool,
	) -> bool,
	node_graph_align_selection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		mode: u32,
	) -> bool,
	node_graph_distribute_selection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		horizontal: bool,
	) -> bool,
	node_graph_zoom: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	node_graph_set_zoom: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		zoom: f32,
	),
	node_graph_pan: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^[2]f32,
	) -> bool,
	node_graph_set_pan: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	),
	node_graph_reset_view: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	node_graph_fit_view: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		padding: f32,
	),
	node_graph_fit_selection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		padding: f32,
	),
	node_graph_set_grid: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		visible: bool,
		size: f32,
		major: f32,
	),
	node_graph_set_snap: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		snap: bool,
	),
	node_graph_save: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_load: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	) -> bool,
	node_graph_save_file: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		path: [^]u8,
		path_len: u32,
	) -> bool,
	node_graph_load_file: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		path: [^]u8,
		path_len: u32,
	) -> bool,
	node_graph_set_metadata: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		key: [^]u8,
		key_len: u32,
		value: [^]u8,
		value_len: u32,
	),
	node_graph_get_metadata: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		key: [^]u8,
		key_len: u32,
		out: [^]u8,
		capacity: u32,
	) -> u32,

	make_node_graph_inspector: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		opts: ^UI_Graph_Inspector_Opts,
	) -> u64,
	node_graph_inspector_refresh: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> bool,
	node_graph_selection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> UI_Graph_Selection,
	node_graph_selection_title: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_inspector_action_invoke: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
	) -> bool,
	node_graph_set_style: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		style: ^UI_Graph_Style,
	),
	node_graph_get_style: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^UI_Graph_Style,
	) -> bool,
	node_graph_register_inspector_action: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		desc: ^UI_Graph_Inspector_Action_Desc,
	) -> bool,
	node_graph_add_reroute: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> UI_Graph_Node_ID,
	node_graph_insert_reroute_on_wire: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
		x, y: f32,
	) -> UI_Graph_Node_ID,
	node_graph_set_reroute_conversion: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		input_type: [^]u8,
		input_type_len: u32,
		output_type: [^]u8,
		output_type_len: u32,
	) -> bool,
	node_graph_set_reroute_conversion_types: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		inputs: [^]UI_Widget_String,
		input_count: u32,
		output_type: [^]u8,
		output_type_len: u32,
	) -> bool,
	node_graph_clear_reroute_conversion: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> bool,
	node_graph_toggle_port_components: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_rebuild_ports: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	),
	node_graph_can_add_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		direction: UI_Graph_Port_Direction,
	) -> bool,
	node_graph_add_node_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		direction: UI_Graph_Port_Direction,
	) -> UI_Graph_Port_ID,
	node_graph_remove_last_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		direction: UI_Graph_Port_Direction,
	) -> bool,
	node_graph_can_remove_port: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_set_derived_value: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		key: [^]u8,
		key_len: u32,
		value: ^UI_Graph_Value,
	) -> bool,
	node_graph_screen_pos: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
		out: ^[2]f32,
	) -> bool,
	node_graph_graph_pos: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
		out: ^[2]f32,
	) -> bool,
	node_graph_node_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: [^]f32,
	) -> bool,
	node_graph_port_pos: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^[2]f32,
	) -> bool,
	node_graph_node_at: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> UI_Graph_Node_ID,
	node_graph_wire_at: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> UI_Graph_Wire_ID,
	node_graph_port_at_position: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
		out_node: ^UI_Graph_Node_ID,
		out_port: ^UI_Graph_Port_ID,
	) -> bool,
	node_graph_region_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
		out: [^]f32,
	) -> bool,
	node_graph_set_type_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_name: [^]u8,
		type_name_len: u32,
		colour: [4]f32,
	) -> bool,
	node_graph_type_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_name: [^]u8,
		type_name_len: u32,
		out: ^[4]f32,
	) -> bool,
	node_graph_port_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^[4]f32,
	) -> bool,
	node_graph_wire_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
		out: ^[4]f32,
	) -> bool,
	node_graph_region_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
		out: ^[4]f32,
	) -> bool,
	node_graph_region_title: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_region_move_contained: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
	) -> bool,
	node_graph_effective_port_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,

	// Wave 21: inspector description/action enumeration and creation-menu helpers.
	node_graph_inspector_desc: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out_desc: ^u64,
	) -> bool,
	node_graph_inspector_desc_free: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
	) -> bool,
	node_graph_inspector_desc_tab_count: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
	) -> u32,
	node_graph_inspector_tab_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
		tab: u32,
		out: ^UI_Graph_Inspector_Tab_Info,
	) -> bool,
	node_graph_inspector_section_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
		tab: u32,
		section: u32,
		out: ^UI_Graph_Inspector_Section_Info,
	) -> bool,
	node_graph_inspector_field_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
		tab: u32,
		section: u32,
		field: u32,
		out: ^UI_Graph_Inspector_Field_Info,
	) -> bool,
	node_graph_inspector_field_option: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
		tab: u32,
		section: u32,
		field: u32,
		option: u32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_inspector_field_swatch: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: u64,
		tab: u32,
		section: u32,
		field: u32,
		swatch: u32,
		out: ^[4]f32,
	) -> bool,
	node_graph_inspector_action_count: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		applicable_only: bool,
	) -> u32,
	node_graph_inspector_action_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: u32,
		applicable_only: bool,
		out: ^UI_Graph_Inspector_Action_Info,
	) -> bool,
	node_graph_begin_pending_connection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_open_create_menu: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> bool,
	node_graph_drop_on_empty: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> bool,

	// Wave 22: node graph model, identity and enumeration.
	// The live CalcUI *Node_Graph, valid until the widget or context is destroyed.
	node_graph_model_ptr: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> rawptr,
	node_graph_model_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^UI_Graph_Model_Info,
	) -> bool,
	node_graph_node_at_index: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> UI_Graph_Node_ID,
	node_graph_wire_at_index: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> UI_Graph_Wire_ID,
	node_graph_region_at_index: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> UI_Graph_Region_ID,
	node_graph_node_exists: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> bool,
	node_graph_port_exists: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_wire_exists: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
	) -> bool,
	node_graph_region_exists: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
	) -> bool,
	node_graph_inspector_graph: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> u64,
	node_graph_type_count: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> i32,
	node_graph_type_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_create_node_by_type_index: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_index: i32,
		x, y: f32,
	) -> UI_Graph_Node_ID,
	node_graph_register_type_components: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_name: [^]u8,
		type_len: u32,
		component_type: [^]u8,
		component_type_len: u32,
		components: [^]UI_Widget_String,
		component_count: u32,
	) -> bool,
	node_graph_set_component_colours: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		type_name: [^]u8,
		type_len: u32,
		colours: [^][4]f32,
		colour_count: u32,
	) -> bool,
	node_graph_node_kind: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: ^UI_Graph_Node_Kind,
	) -> bool,
	node_graph_node_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> bool,
	node_graph_node_collapsed: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> bool,
	node_graph_node_collapsible: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> bool,
	node_graph_node_resizable: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
	) -> bool,
	node_graph_node_size: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: ^[2]f32,
	) -> bool,
	node_graph_node_size_limits: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out_min: ^[2]f32,
		out_max: ^[2]f32,
	) -> bool,
	node_graph_node_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: ^[4]f32,
	) -> bool,
	node_graph_node_short_title: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_port_direction: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^UI_Graph_Port_Direction,
	) -> bool,
	node_graph_port_kind: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^UI_Graph_Port_Kind,
	) -> bool,
	node_graph_port_capacity: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^i32,
	) -> bool,
	node_graph_port_default_value: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^UI_Graph_Value,
		out_text: [^]u8,
		out_text_capacity: u32,
	) -> bool,
	node_graph_port_tooltip: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	node_graph_port_visible: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_port_connections: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> i32,
	node_graph_port_component_of: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^UI_Graph_Port_ID,
	) -> bool,
	node_graph_port_component: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		out: ^i32,
	) -> bool,
	node_graph_port_components_expanded: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_port_has_components: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
	) -> bool,
	node_graph_set_port_components_expanded: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		node: UI_Graph_Node_ID,
		port: UI_Graph_Port_ID,
		expanded: bool,
	) -> bool,
	node_graph_wire_from: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
		out_node: ^UI_Graph_Node_ID,
		out_port: ^UI_Graph_Port_ID,
	) -> bool,
	node_graph_wire_to: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
		out_node: ^UI_Graph_Node_ID,
		out_port: ^UI_Graph_Port_ID,
	) -> bool,
	node_graph_wire_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		wire: UI_Graph_Wire_ID,
	) -> bool,
	node_graph_region_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		region: UI_Graph_Region_ID,
	) -> bool,

	register_custom_class: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: ^UI_Custom_Widget_Class_Desc,
	) -> u32,
	make_custom_widget: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
		class: u32,
		focus_mode: u32,
		user: rawptr,
	) -> u64,
	custom_draw_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		rect: [4]f32,
		colour: [4]f32,
		radius: f32,
	),
	custom_draw_line: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		ax, ay, bx, by: f32,
		width: f32,
		colour: [4]f32,
	),
	custom_draw_polygon: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		points: [^]f32,
		point_count: u32,
		colour: [4]f32,
	),
	custom_draw_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		rect: [4]f32,
		size: f32,
		align: u32,
		valign: u32,
		colour: [4]f32,
	),
	custom_measure_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		size: f32,
		out: ^[2]f32,
	) -> bool,
	custom_invalidate: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		flags: u32,
	),
	custom_content_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	custom_event_handled: proc(instance: rawptr, ctx_raw: rawptr),
	custom_capture_pointer: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> bool,
	custom_release_pointer: proc(instance: rawptr, ctx_raw: rawptr),
	custom_connect_signal: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
		callback: UI_Widget_Custom_Signal,
		user: rawptr,
	) -> bool,
	custom_disconnect_signal: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
	),
	custom_emit_signal: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
		value: ^UI_Custom_Signal_Value,
	),

	make_tabs: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
	) -> u64,

	make_scroll_area: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,

	make_popup_panel: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	popup_panel_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	popup_panel_close: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	popup_panel_is_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	make_tooltip: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		text: [^]u8,
		text_len: u32,
		target: u64,
		style: ^UI_Widget_Style,
	) -> u64,
	tooltip_show: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		target: u64,
		text: [^]u8,
		text_len: u32,
	),
	tooltip_hide: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	tooltip_is_visible: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	set_tooltip_enabled: proc(instance: rawptr, ctx_raw: rawptr, enabled: bool),
	tooltip_enabled: proc(instance: rawptr, ctx_raw: rawptr) -> bool,

	item_list_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),

	data_table_set_source: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		source: ^UI_Table_Source,
	),
	data_table_clear_source: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	data_table_source_row_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	virtual_list_set_source: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		source: ^UI_List_Source,
	),

	// Wave 16: widget state, focus/pointer, accessibility and animations.
	set_max_size: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, w, h: f32),
	set_anchors: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, anchors: [4]f32),
	set_absolute: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, absolute: bool),
	set_opacity: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, opacity: f32),
	set_z_index: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, z_index: i32),
	set_mouse_filter: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		filter: UI_Mouse_Filter,
	),
	set_focus_mode: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		mode: UI_Focus_Mode,
	),
	set_tab_index: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),
	set_clip_contents: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		clip: UI_Clip_Contents,
	),
	set_draggable: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, draggable: bool),
	set_interactive: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, interactive: bool),
	set_variation: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),
	set_use_theme: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, use_theme: bool),
	set_layout_direction: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		direction: UI_Layout_Direction,
	),
	set_separation: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, separation: f32),
	set_stretch_ratio: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, ratio: f32),
	set_shrink_weight: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, weight: f32),
	set_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
	),
	set_parent: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, parent: u64),
	set_style: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		style: ^UI_Widget_Style,
	),
	set_text_rules: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		rules: ^UI_Text_Rules,
	),

	widget_free: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	widget_alive: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	widget_enabled: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	widget_child_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	widget_child: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32) -> u64,
	widget_rect: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, out: [^]f32) -> bool,
	widget_content_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	widget_measure_at_width: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		width: f32,
		out: ^[2]f32,
	) -> bool,
	widget_is_dirty: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		kind: UI_Dirty_Kind,
	) -> bool,
	widget_hit_test: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, x, y: f32) -> u64,

	set_focus: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	clear_focus: proc(instance: rawptr, ctx_raw: rawptr),
	widget_has_focus: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	capture_pointer: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	release_pointer: proc(instance: rawptr, ctx_raw: rawptr),
	captured_pointer: proc(instance: rawptr, ctx_raw: rawptr) -> u64,
	event_handled: proc(instance: rawptr, ctx_raw: rawptr),

	set_access_role: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		role: UI_Access_Role,
	),
	set_access_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		name: [^]u8,
		name_len: u32,
	),
	set_access_description: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		description: [^]u8,
		description_len: u32,
	),
	set_access_value: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		value: ^UI_Access_Value,
	),
	set_access_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		state: u32,
		on: bool,
	),
	set_access_relation: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		relation: UI_Access_Relation,
		target: u64,
	),
	clear_access_relation: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		relation: UI_Access_Relation,
		target: u64,
	),

	animation_start: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		desc: ^UI_Animation_Desc,
	) -> u64,
	animation_stop: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> bool,
	animation_cancel: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> bool,
	animation_stop_target: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	animation_pause: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> bool,
	animation_resume: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> bool,
	animation_reverse: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> bool,
	animation_clear: proc(instance: rawptr, ctx_raw: rawptr),
	animation_count: proc(instance: rawptr, ctx_raw: rawptr) -> i32,
	animation_any_active: proc(instance: rawptr, ctx_raw: rawptr) -> bool,
	animation_is_active: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> bool,
	animation_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		animation: u64,
		out: ^UI_Animation_Info,
	) -> bool,
	animation_value: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		animation: u64,
		out: ^UI_Animation_Value,
	) -> bool,
	animation_state: proc(instance: rawptr, ctx_raw: rawptr, animation: u64) -> i32,
	animation_ease: proc(instance: rawptr, easing: UI_Animation_Easing, t: f32) -> f32,

	// Wave 17: theme authoring, scene files and form helpers.
	theme_make: proc(instance: rawptr, ctx_raw: rawptr) -> bool,
	theme_set_size: proc(instance: rawptr, ctx_raw: rawptr, size: f32) -> bool,
	theme_set_family: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
	) -> bool,
	theme_set_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		style: ^UI_Theme_Style,
	) -> bool,
	theme_set_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		state: UI_Theme_State,
		style: ^UI_Theme_Style,
	) -> bool,
	theme_set_class: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Theme_Style,
	) -> bool,
	theme_set_class_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
		state: UI_Theme_State,
		style: ^UI_Theme_Style,
	) -> bool,
	theme_set_color: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		name: [^]u8,
		name_len: u32,
		colour: [4]f32,
	) -> bool,
	theme_set_class_color: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		class_name: [^]u8,
		class_name_len: u32,
		item_name: [^]u8,
		item_name_len: u32,
		colour: [4]f32,
	) -> bool,
	theme_set_constant: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		name: [^]u8,
		name_len: u32,
		value: f32,
	) -> bool,
	theme_set_class_constant: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		class_name: [^]u8,
		class_name_len: u32,
		item_name: [^]u8,
		item_name_len: u32,
		value: f32,
	) -> bool,
	theme_set_font_size: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		name: [^]u8,
		name_len: u32,
		size: f32,
	) -> bool,
	theme_set_stylebox: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		name: [^]u8,
		name_len: u32,
		box: ^UI_Style_Box,
	) -> bool,
	theme_set_class_stylebox: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		class_name: [^]u8,
		class_name_len: u32,
		item_name: [^]u8,
		item_name_len: u32,
		box: ^UI_Style_Box,
	) -> bool,
	theme_get_stylebox: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		name: [^]u8,
		name_len: u32,
		out: ^UI_Style_Box,
	) -> bool,
	theme_get_constant: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		name: [^]u8,
		name_len: u32,
		out: ^f32,
	) -> bool,
	theme_add_variation: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
		widget_type: UI_Widget_Type,
		style: ^UI_Theme_Style,
	) -> bool,
	theme_set_variation_state: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
		widget_type: UI_Widget_Type,
		state: UI_Theme_State,
		style: ^UI_Theme_Style,
	) -> bool,
	theme_set_variation_color: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
		widget_type: UI_Widget_Type,
		item: [^]u8,
		item_len: u32,
		colour: [4]f32,
	) -> bool,
	theme_set_variation_constant: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		name: [^]u8,
		name_len: u32,
		widget_type: UI_Widget_Type,
		item: [^]u8,
		item_len: u32,
		value: f32,
	) -> bool,

	scene_load: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		text: [^]u8,
		text_len: u32,
	) -> u64,
	scene_load_file: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		path: [^]u8,
		path_len: u32,
	) -> u64,
	scene_save: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		root: u64,
		dock_layout: bool,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	scene_save_file: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		root: u64,
		path: [^]u8,
		path_len: u32,
		dock_layout: bool,
	) -> bool,
	scene_find: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		root: u64,
		path: [^]u8,
		path_len: u32,
	) -> u64,
	scene_report: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	scene_report_has_errors: proc(instance: rawptr, ctx_raw: rawptr) -> bool,

	// Wave 18: reusable scene documents, constructor overrides and diagnostics.
	scene_parse: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		text: [^]u8,
		text_len: u32,
		out_doc: ^u64,
	) -> bool,
	scene_doc_destroy: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
	) -> bool,
	scene_instantiate: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
	) -> u64,
	scene_doc_node_count: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
	) -> u32,
	scene_doc_node_info: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		index: u32,
		out: ^UI_Scene_Node_Info,
	) -> bool,
	scene_doc_node_property: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		index: u32,
		property_index: u32,
		out: ^UI_Scene_Property,
	) -> bool,
	scene_doc_dock: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		out: ^UI_Scene_Dock,
	) -> bool,
	scene_register_constructor: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget_type: UI_Widget_Type,
		constructor: UI_Scene_Constructor,
		user: rawptr,
	) -> bool,
	scene_report_count: proc(instance: rawptr, ctx_raw: rawptr) -> u32,
	scene_report_entry: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		index: u32,
		out: ^UI_Scene_Diagnostic,
	) -> bool,

	make_form: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		style: ^UI_Widget_Style,
		separation: f32,
	) -> u64,
	form_row: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		form: u64,
		name: [^]u8,
		name_len: u32,
		label_text: [^]u8,
		label_text_len: u32,
		label_width: f32,
		style: ^UI_Widget_Style,
		label_style: ^UI_Widget_Style,
	) -> u64,

	// Wave 19: built-in signals, remaining widget operations and layout controls.
	connect_signal: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		signal: UI_Widget_Signal,
		callback: UI_Widget_Signal_Callback,
		user: rawptr,
	) -> bool,
	disconnect_signal: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		signal: UI_Widget_Signal,
	) -> bool,
	signal_connected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		signal: UI_Widget_Signal,
	) -> bool,

	asset_grid_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	color_rect_set_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		colour: [4]f32,
	),
	tree_item_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	tree_item_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	combo_box_add_item: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	) -> i32,
	combo_box_set_open: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		open: bool,
	),
	combo_box_popup: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> u64,
	split_button_set_open: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		open: bool,
	),
	data_table_clear_selection: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	data_table_column_count: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	data_table_column: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		out: ^UI_Table_Column,
	) -> bool,
	data_table_set_column: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		column: ^UI_Table_Column_Desc,
	) -> bool,
	data_table_sort_by: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		column: i32,
	),
	data_table_set_filter: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),
	data_table_filter_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	data_table_select_cell: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		view: i32,
		column: i32,
	),
	data_table_selected_source: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	data_table_selected_key: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> u64,
	data_table_selected_column: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	data_table_h_scroll: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	data_table_set_h_scroll: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x: f32,
	),
	scroll_content_size: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^[2]f32,
	) -> bool,
	scroll_viewport_size: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^[2]f32,
	) -> bool,
	scroll_visible_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	scroll_set_bar: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		side: UI_Scroll_Bar_Side,
	),
	number_input_step_by: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		delta: i32,
	),
	color_picker_is_editing: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	color_picker_edit_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,

	set_custom_min_size: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		w, h: f32,
	),
	set_grow: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		horizontal: UI_Grow,
		vertical: UI_Grow,
	),
	set_margin: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, margin: f32),
	set_split_direction: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		direction: UI_Split_Direction,
	),
	set_grid_column_tracks: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		tracks: [^]UI_Grid_Track,
		count: u32,
	),
	set_grid_row_tracks: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		tracks: [^]UI_Grid_Track,
		count: u32,
	),
	set_grid_placement: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		placement: ^UI_Grid_Placement,
	),
	set_grid_position: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		row, column: i32,
	),
	set_grid_span: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		row_span, column_span: i32,
	),
	set_focus_neighbour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		direction: u32,
		neighbour: u64,
	),
	set_focus_next: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		next: u64,
	),
	set_focus_previous: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		previous: u64,
	),
	widget_activate: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	widget_name: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	widget_type: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> UI_Widget_Type,
	widget_index: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,
	widget_subtree_is_dirty: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		kind: UI_Dirty_Kind,
	) -> bool,
	widget_background: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^[4]f32,
	) -> bool,
	widget_text_colour: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: ^[4]f32,
	) -> bool,

	text_edit_can_undo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	text_edit_can_redo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	text_edit_undo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	text_edit_redo: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	audio_is_playing: proc(instance: rawptr, ctx_raw: rawptr) -> bool,
	audio_play: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		path: [^]u8,
		path_len: u32,
	),
	audio_stop: proc(instance: rawptr, ctx_raw: rawptr),
	audio_set_loops: proc(instance: rawptr, ctx_raw: rawptr, loops: bool),
	audio_position: proc(instance: rawptr, ctx_raw: rawptr) -> f32,
	audio_length: proc(instance: rawptr, ctx_raw: rawptr) -> f32,
	audio_path: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		out: [^]u8,
		capacity: u32,
	) -> u32,

	// Wave 23: remaining public widget operations, queries and panel lifecycle.
	command_palette_set_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),
	command_palette_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	search_field_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	search_field_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		kind: UI_Undo_Kind,
	),
	chat_input_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	chat_input_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		kind: UI_Undo_Kind,
	),
	rich_text_editor_insert: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		kind: UI_Undo_Kind,
	),
	rich_text_editor_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	rich_text_label_set_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),
	rich_text_label_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	color_picker_begin_edit: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		caret: i32,
	),
	color_picker_type: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		kind: UI_Undo_Kind,
	),
	combo_box_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	popup_menu_add_item: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
		flags: u32,
		icon: u32,
	),
	data_table_column_width: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> f32,
	number_input_is_editing: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	float_raise: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,
	widget_close_panel: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	// Sets the preview texture of one asset-grid tile; UI_ICON_NONE clears it.
	asset_grid_set_thumbnail: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		texture: u32,
	),

	// Append-only external GPU texture registration. Renderers own the image
	// (preview viewports); CalcUI texture rects draw the id without a CPU
	// upload. Width/height size the rectangle's aspect fit.
	texture_register_external: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		id: u32,
		width, height: i32,
	) -> bool,
	texture_unregister_external: proc(instance: rawptr, ctx_raw: rawptr, id: u32),

	// get_shown reports whether the widget is actually displayed: its own
	// Visible flag, every ancestor's visibility, and the active tab of any
	// tab container above it. get_visible only reads the widget's own flag.
	get_shown: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	// tree_set_selected_top selects a tree item and scrolls so the item's
	// parent row sits at the top of the tree viewport, keeping the path above
	// the leaf visible instead of scrolling it out of view.
	tree_set_selected_top: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32),

	// split_button_set_item_tooltip attaches a tooltip to one split-button menu
	// row, shown while the popup is open and the row is hovered.
	split_button_set_item_tooltip: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		text: [^]u8,
		text_len: u32,
	),

	// combo_box_set_item_disabled disables or re-enables one combo box option.
	// Disabled options are shown greyed and cannot be picked from the list.
	combo_box_set_item_disabled: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
		disabled: bool,
	),

	// Scene editor support: document creation, editing and serialization,
	// property metadata, scene signal dispatch, input isolation and widget
	// coordinates.
	scene_doc_create: proc(instance: rawptr, ctx_raw: rawptr, out_doc: ^u64) -> bool,
	scene_doc_save: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	scene_doc_find_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
	) -> i32,
	scene_doc_add_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		parent_uid: u64,
		name: [^]u8,
		name_len: u32,
		type: [^]u8,
		type_len: u32,
	) -> u64,
	scene_doc_remove_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
	) -> bool,
	scene_doc_rename_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
		name: [^]u8,
		name_len: u32,
	) -> bool,
	scene_doc_reparent_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
		parent_uid: u64,
	) -> bool,
	scene_doc_move_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
		delta: i32,
	) -> bool,
	scene_doc_duplicate_node: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
	) -> u64,
	scene_doc_set_property: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
		key: [^]u8,
		key_len: u32,
		value: [^]u8,
		value_len: u32,
	) -> bool,
	scene_doc_remove_property: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		uid: u64,
		key: [^]u8,
		key_len: u32,
	) -> bool,
	scene_doc_set_viewport: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		w, h: f32,
	) -> bool,
	scene_doc_connection_count: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
	) -> u32,
	scene_doc_connection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		index: u32,
		out: ^UI_Scene_Connection,
	) -> bool,
	scene_doc_add_connection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		signal: [^]u8,
		signal_len: u32,
		from: [^]u8,
		from_len: u32,
		to: [^]u8,
		to_len: u32,
		method: [^]u8,
		method_len: u32,
	) -> bool,
	scene_doc_remove_connection: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		index: u32,
	) -> bool,
	scene_instantiate_into: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		doc: u64,
		parent: u64,
	) -> u64,
	scene_set_signal_handler: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		handler: UI_Scene_Signal_Handler,
		user: rawptr,
	),
	scene_property_descriptor_count: proc(instance: rawptr, ctx_raw: rawptr) -> u32,
	scene_property_descriptor: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		index: u32,
		out: ^UI_Scene_Property_Desc,
	) -> bool,
	scene_property_descriptor_by_key: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		key: [^]u8,
		key_len: u32,
		out: ^UI_Scene_Property_Desc,
	) -> bool,
	scene_property_applies: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		type_name: [^]u8,
		type_len: u32,
		key: [^]u8,
		key_len: u32,
	) -> bool,
	scene_string_decode: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		value: [^]u8,
		value_len: u32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	scene_string_encode: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		value: [^]u8,
		value_len: u32,
		out: [^]u8,
		capacity: u32,
	) -> u32,
	widget_global_rect: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	get_anchors: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	get_offsets: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		out: [^]f32,
	) -> bool,
	set_input_enabled: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		enabled: bool,
	),
	input_enabled: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
	) -> bool,
	tree_item_at_point: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		x, y: f32,
	) -> i32,
	scene_doc_validate: proc(instance: rawptr, ctx_raw: rawptr, doc: u64) -> bool,
	// asset_grid_set_scale changes the asset grid tile size (1.0 is default).
	asset_grid_set_scale: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		scale: f32,
	),
}
