// Engine/src/Core/ui_widgets.odin
//
// A small widget-building facade for "BF_UI.Widgets".
//
// The editor uses this service instead of importing CalcUI directly. It
// covers the primitives the in-tree consumers need; more widgets can be
// added here without exposing CalcUI's full widget API.
//
// Strings cross the boundary as `[^]u8` + length; BF_UI clones anything the
// retained tree has to keep. Widget handles are packed `Widget_ID` values.
package Core

UI_WIDGET_SERVICE_NAME    :: "BF_UI.Widgets"
UI_WIDGET_SERVICE_VERSION :: u32(24)

// UI_Asset_Kind selects the icon an asset-grid tile draws. It mirrors
// CalcUI's Asset_Kind; the editor maps its browser kinds onto it.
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

// UI_WIDGET_HEADER_HEIGHT is the title band a draggable panel draws at its
// top. Content placed with absolute offsets starts below it.
UI_WIDGET_HEADER_HEIGHT :: f32(24)

// UI_SIZE_* are the CalcUI size-flag bits, so the facade does not expose
// CalcUI types.
UI_SIZE_FILL          :: u32(1)
UI_SIZE_EXPAND        :: u32(2)
UI_SIZE_SHRINK_CENTER :: u32(4)

// UI_DOCK_* are the CalcUI Dock_Zone values.
UI_DOCK_NONE   :: u32(0)
UI_DOCK_LEFT   :: u32(1)
UI_DOCK_RIGHT  :: u32(2)
UI_DOCK_TOP    :: u32(3)
UI_DOCK_BOTTOM :: u32(4)
UI_DOCK_CENTER :: u32(5)

// UI_THEME_NAMES is the theme preset list BF_UI.set_theme accepts. The order
// is the editor's menu order.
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
	// clip cuts the text at the widget's rect; overrun 1 draws an ellipsis on
	// the last visible line. A label in a narrow panel uses both so its text
	// cannot spill into a neighbour.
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
	// backdrop_blur > 0 frosts whatever is behind the box with the glass
	// shader; BF_UI advertises supports_backdrop_blur when the renderer can
	// capture the scene.
	backdrop_blur:  f32,
	max_size:       [2]f32,
	text:           UI_Widget_Text_Style,
	// has_anchors switches the widget off the default fill rect (offsets are
	// signed insets from the parent edges) onto explicit anchors. With anchors,
	// offsets are measured from the anchored edges: anchors {0,0,0,0} plus
	// offsets {8,6,88,34} is an absolute rect, and anchors {0.5,0,0.5,0} plus
	// offsets {-40,6,40,34} centres an 80x28 widget.
	has_anchors:    bool,
	anchors:        [4]f32,
	// no_margin zeroes the box's content margin even when the box itself comes
	// from the theme. Panels that place children with absolute offsets need it
	// so a themed padding does not shift every child.
	no_margin:      bool,
	// has_margin forces per-side content margins (left, top, right, bottom)
	// while the rest of the box still comes from the theme. Compact toolbar
	// and tab items use it to keep left/right padding without vertical padding.
	margin:         [4]f32,
	has_margin:     bool,
	// square zeroes the box's corner radius while the rest of the box still
	// comes from the theme. Docked panels read as edge-hugging rectangles.
	square:         bool,
	// draggable gives a panel a title bar: a header drag tears it into a
	// float, and its edges resize it against its neighbour.
	draggable:      bool,
	// blank forces an explicit empty box and turns the theme off. The
	// viewport cell uses it so the 3D scene shows through.
	blank:          bool,
	// clip cuts the widget's own drawing (and its children) at its rect, so
	// content that is wider than a tool panel cannot spill into a neighbour.
	clip:           bool,
	// variation names a theme style variant ("danger", "terminal") applied
	// over the widget's normal type style. Empty uses the type style alone.
	variation:      string,
	// min_size is the floor for a split cell.
	min_size:       [2]f32,
	// separation is the gap a VBox/Flow lays between its children.
	// has_separation passes the value through, including zero; otherwise the
	// container keeps CalcUI's default gap.
	separation:      f32,
	has_separation:  bool,
	// weight is the share of the spare room in a Split. It only matters on
	// an axis whose size flags include UI_SIZE_EXPAND.
	weight:         f32,
	// size_flags_h/v are UI_SIZE_* bits; zero keeps CalcUI's default.
	size_flags_h:   u32,
	size_flags_v:   u32,
	// z_index lifts a widget over its siblings that share a parent. A menu
	// dropdown uses it so a button in the dock underneath cannot win the
	// hit test, whatever the order the tree was built in.
	z_index:        i32,
}

UI_Widget_Pressed :: proc "c" (user: rawptr, widget: u64)

// UI_Gizmo3D_Mode and UI_Gizmo3D_Space mirror CalcUI's gizmo enums. The mode
// picks the handles; the space picks whether they follow the world axes or the
// selected object's rotation. `Off` is editor-only (CalcUI has no such mode):
// the editor hides the widget instead of showing handles, so clicking an object
// does not spawn a gizmo. Its ordinal stays after the handles so the direct
// CalcUI cast below remains valid for Translate/Rotate/Scale.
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

// UI_Gizmo3D_State is both the input and the output of the 3D gizmo.
// `view_projection` is the active camera's matrix in BF_Math layout (column
// major). `position` is the world pivot; `rotation` and `scale` are the
// object's rotation and scale. Snapping is active while Ctrl is held and only
// when the step is above zero; `snap_rotate_deg` crosses the boundary in
// degrees.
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

// UI_Widget_Gizmo3D fires when a gizmo drag starts, changes or ends. The
// callback reads the new state with `get_gizmo_3d_state`.
UI_Widget_Gizmo3D :: proc "c" (user: rawptr, widget: u64)

// UI_Widget_String is one item of a combo box, crossing the DLL boundary as
// bytes + length (BF_UI clones it).
UI_Widget_String :: struct {
	ptr: [^]u8,
	len: u32,
}

// UI_MENU_ITEM_* are flags for one row of a context or popup menu.
UI_MENU_ITEM_SEPARATOR :: u32(1 << 0)
UI_MENU_ITEM_DISABLED  :: u32(1 << 1)
UI_MENU_ITEM_CHECKED   :: u32(1 << 2)

// UI_Menu_Item is one row of a menu. `text` is ignored on a separator.
UI_Menu_Item :: struct {
	text:     [^]u8,
	text_len: u32,
	flags:    u32,
}

// UI_Widget_Selected fires when a table row or menu item is picked.
UI_Widget_Selected :: proc "c" (user: rawptr, widget: u64, index: i32)

// UI_TABLE_SORT_* mirror CalcUI's Data_Table_Sort enum order.
UI_TABLE_SORT_NONE       :: u32(0)
UI_TABLE_SORT_ASCENDING  :: u32(1)
UI_TABLE_SORT_DESCENDING :: u32(2)

// UI_Slider_Opts is the range of a horizontal slider.
UI_Slider_Opts :: struct {
	min, max, value, step: f32
}

// UI pointer modifier bits, matching the UI_Input_Event.mods convention.
UI_MOD_SHIFT :: u32(1 << 0)
UI_MOD_CTRL  :: u32(1 << 1)
UI_MOD_ALT   :: u32(1 << 2)

// UI_Pointer_State is the pointer and the UI's size in logical units. It is
// read-only: consumers that place widgets themselves (the editor's dock) use
// it to hit-test their own rects.
UI_Pointer_State :: struct {
	x, y:          f32,
	width, height: f32,
	known:         bool,
	down:          bool,
	pressed:       bool,
	released:      bool,
	// Right-button state, for context menus. `right_pressed` is an edge that
	// holds for the frame the button went down.
	right_down:    bool,
	right_pressed: bool,
	right_released: bool,
	// Keyboard modifiers held on the last UI input event. Bits follow the
	// UI_MOD_* constants. Click selection uses these.
	mods:          u32,
	// Wheel delta accumulated over the input frame. Positive is scroll up.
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

	// make_search_field is CalcUI's search field: a magnifier icon, a
	// placeholder shown while empty, an in-widget clear cross, and Enter firing
	// on_submitted. The placeholder is borrowed and must outlive the widget.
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
	// get_visible is the current visibility of a widget. A consumer whose panel
	// can be hidden reads it to idle instead of writing through stale widgets.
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
	// set_combo_items replaces a combo box's item list. The inspector uses it to
	// show only the LOD levels a model actually baked. The strings are borrowed
	// for the duration of the call.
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

	// measure_text returns the width of `text` at the context font when
	// `size <= 0`, or at `size` otherwise. Toolbars and tab strips size their
	// items from this instead of hardcoded widths.
	measure_text: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		text: [^]u8,
		text_len: u32,
		size: f32,
	) -> f32,

	// set_theme applies one of BF_UI's theme presets to the context's GUI.
	set_theme: proc(instance: rawptr, ctx_raw: rawptr, name: [^]u8, name_len: u32) -> bool,

	// Containers. A Split lays its children out along one axis; a VBox stacks
	// them; a TabContainer turns them into tabs.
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

	// Native docking. insert re-parents at an index; dock asks CalcUI for a
	// split or tab slot; detach removes a panel from the tree.
	insert:    proc(instance: rawptr, ctx_raw: rawptr, parent: u64, child: u64, index: i32),
	detach:    proc(instance: rawptr, ctx_raw: rawptr, child: u64),
	dock:      proc(instance: rawptr, ctx_raw: rawptr, panel: u64, container: u64, zone: u32),
	set_weight: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, weight: f32),

	// Layout state the editor needs for persistence.
	set_min_size:    proc(instance: rawptr, ctx_raw: rawptr, widget: u64, w, h: f32),
	set_manual_size: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, w, h: f32),
	set_size_flags:  proc(instance: rawptr, ctx_raw: rawptr, widget: u64, horizontal, vertical: u32),
	get_parent:      proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> u64,
	get_rect:        proc(instance: rawptr, ctx_raw: rawptr, widget: u64, out: [^]f32) -> bool,

	// Tabs.
	set_tab_active: proc(instance: rawptr, ctx_raw: rawptr, container: u64, index: i32),
	get_tab_active: proc(instance: rawptr, ctx_raw: rawptr, container: u64) -> i32,

	// Floats. A float has its own rect and is drawn above the dock.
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

	// add_shortcut registers a focus-aware keyboard shortcut for the context.
	// It fires on a key-down edge when no text widget has focus and the
	// modifier bits (1 shift, 2 ctrl, 4 alt) match exactly.
	add_shortcut: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		key: u32,
		mods: u32,
		on_pressed: UI_Widget_Pressed,
		user: rawptr,
	) -> bool,

	// clear_shortcuts drops every shortcut registered through add_shortcut. The
	// editor uses it to re-register after the hotkey settings change.
	clear_shortcuts: proc(instance: rawptr, ctx_raw: rawptr),

	// focused_widget is the widget that owns keyboard focus, or 0. The editor
	// uses it to commit an inspector field when focus leaves the box.
	focused_widget: proc(instance: rawptr, ctx_raw: rawptr) -> u64,

	// make_gizmo_3d places a 3D transform gizmo. It draws axis arrows, plane
	// pads, rotation rings and scale boxes in the space of its parent, driven by
	// `state.view_projection`; a drag writes the edited transform back into the
	// widget state and fires the matching callback.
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

	// make_asset_grid places the Asset Browser's icon grid. It draws a wrapping
	// grid of file tiles (a document glyph with a type badge and the name
	// below), owns its wheel scroll and its selection, and reports a click
	// through `asset_grid_selected`.
	make_asset_grid: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	// asset_grid_clear drops every tile and the selection. The names passed to
	// asset_grid_add are borrowed, so the caller must keep them alive until the
	// next clear.
	asset_grid_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	// asset_grid_add appends a tile. `kind` selects the tile's icon.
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
	// asset_grid_hit returns the tile index under `x, y` (widget coordinates),
	// or -1, so a drag can start from the tile that was pressed.
	asset_grid_hit: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, x, y: f32) -> i32,
	// asset_grid_scroll_to scrolls the smallest amount that shows `index`.
	asset_grid_scroll_to: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),

	// make_tree places CalcUI's hierarchy tree. Items are a pre-order list with
	// a parent index; a node with children folds and unfolds from its chevron
	// and is selected by a press on its label.
	make_tree: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	// tree_clear empties the tree and clears its selection and scroll. Item texts
	// are borrowed, so the caller keeps them alive until the next clear.
	tree_clear: proc(instance: rawptr, ctx_raw: rawptr, widget: u64),
	// tree_add appends an item under `parent` (-1 for a root) and returns its
	// index, which is the parent for that node's children.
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
	// tree_set_selected selects an item (-1 clears the selection) and scrolls
	// it into view. The editor uses it to follow the Asset Browser's directory.
	tree_set_selected: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	),
	tree_selected: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32,

	// make_scroll creates a vertical scroll container with a right-hand bar.
	// Its children are laid out at their natural size, clipped to the viewport.
	make_scroll: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		parent: u64,
		name: [^]u8,
		name_len: u32,
		offsets: [4]f32,
		style: ^UI_Widget_Style,
	) -> u64,
	// scroll_offset and scroll_max are logical units; setting an offset past
	// the end clamps to the maximum.
	scroll_offset: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,
	scroll_set_offset: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, y: f32),
	scroll_max: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> f32,

	// set_tab_closable draws a close cross in a tab child's button. The press is
	// reported by tab_take_close on the host; the container never removes a tab
	// itself.
	set_tab_closable: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, closable: bool),
	tab_take_close: proc(instance: rawptr, ctx_raw: rawptr, container: u64) -> i32,

	// rect_contains hit-tests a logical-space (x, y, w, h) rect, half-open on the
	// right and bottom edges.
	rect_contains: proc(instance: rawptr, rect: [^]f32, x, y: f32) -> bool,

	// combo_box_open reports whether a combo box's drop-down list is showing.
	// The editor uses it to keep viewport picks from firing through the list.
	combo_box_open: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool,

	// make_color_rect is a plain solid rectangle. The viewport debug legend uses
	// it for the gradient stops, which must not inherit panel borders or padding.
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

	// make_split_button is a button split into a primary region and a menu
	// region. The primary region reports a press (or opens the menu when there
	// is no callback); the menu region opens a popup of items. disabled_mask
	// bit i greys out item i; selected is the row the menu starts on.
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

	// set_tooltip sets the text shown after the pointer rests on a widget. The
	// facade owns a copy, so callers may pass a temporary string. An empty text
	// clears the tooltip.
	set_tooltip: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		text: [^]u8,
		text_len: u32,
	),

	// tree_expanded reports a tree item's fold state so a caller that rebuilds
	// the tree can restore the user's expansion choices.
	tree_expanded: proc(
		instance: rawptr,
		ctx_raw: rawptr,
		widget: u64,
		index: i32,
	) -> bool,

	// Data tables. Rows and columns stay in CalcUI; the facade owns column
	// titles. `on_selected` fires with the displayed row index on a pick.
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

	// Menus. A context menu opens at a logical position; a popup menu opens at
	// the pointer. Both report the picked item through `on_selected`.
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
}
