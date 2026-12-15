// Engine/src/Core/editor_extension.odin
//
// ABI for editor extensions. BF_Editor publishes one
// Editor_Extension_Point service at register time; editor-only extension
// components resolve it through the service registry and contribute tools.
//
// The ABI is deliberately narrow: an extension hands the editor a tool
// descriptor (stable key, labels, default dock, build callback) and the editor
// owns panel creation, docking and persistence. Everything the panel needs is
// reached through Core.UI_Widget_Service, which the build callback receives.

package Core

EDITOR_EXTENSION_POINT_SERVICE_NAME :: "BF_Editor.ExtensionPoint"
EDITOR_EXTENSION_POINT_VERSION      :: u32(17)

// Editor_Dock mirrors BF_Editor's DOCK enum. `Default` asks the editor to use
// the tool's natural cell (Top for extension tools). `Center` docks the panel
// as a tab of the viewport tab host, next to the Viewport tab itself.
Editor_Dock :: enum u32 {
	Default,
	Left,
	Right,
	Top,
	Bottom,
	Float,
	Center,
}

// Editor_String crosses the DLL boundary as bytes + length. The editor clones
// any string it keeps.
Editor_String :: struct {
	data: [^]u8,
	len:  u32,
}

// Editor_Tool_Build fills a panel the editor created. `panel` is the tool
// panel widget; content starts below UI_WIDGET_HEADER_HEIGHT. `ui_ctx` is the
// editor's BF_UI context and `widgets` is its widget facade.
Editor_Tool_Build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^UI_Widget_Service,
)

// Editor_Tool_Desc describes one tool panel. The editor creates the panel,
// dock it and persists its toggle; the extension owns the content.
Editor_Tool_Desc :: struct {
	// key is the stable editor.toml key. It must be unique among tools.
	key: Editor_String,
	// title is the panel header; menu_label is the Tools menu checkbox.
	title:      Editor_String,
	menu_label: Editor_String,
	dock:       Editor_Dock,
	// default_on is the first-run visibility. A persisted entry wins.
	default_on: bool,
	// min_width is the narrowest the panel may be laid out, in logical units.
	// Zero keeps the editor's default floor.
	min_width:  f32,
	build:      Editor_Tool_Build,
	user:       rawptr,
}

// Editor_Dialog_Callback receives a completed platform file dialog. `path`
// points into the dialog result and is only valid for the call.
Editor_Dialog_Callback :: proc "c" (
	user: rawptr,
	path: [^]u8,
	path_len: u32,
)

// Editor_Level_IO_Handler lets an editor extension persist a sidecar next to the
// .bmap. The editor calls `save` after a successful .bmap save and `load` after a
// successful .bmap load. `bmap_path` is borrowed for the call.
Editor_Level_IO_Save :: proc "c" (user: rawptr, bmap_path: [^]u8, path_len: u32) -> bool
Editor_Level_IO_Load :: proc "c" (user: rawptr, bmap_path: [^]u8, path_len: u32) -> bool

Editor_Level_IO_Handler :: struct {
	user: rawptr,
	save: Editor_Level_IO_Save,
	load: Editor_Level_IO_Load,
}

// Editor_External_Command lets an extension put an authoring edit on the editor's
// single undo stack. The extension owns `user` until `drop` is called. `apply`
// redoes the edit, `revert` undoes it, and `drop` releases the command record.
Editor_External_Command_Apply :: proc "c" (user: rawptr) -> bool
Editor_External_Command_Drop :: proc "c" (user: rawptr)

Editor_External_Command :: struct {
	// owner identifies the extension that pushed the command; drop_external_commands
	// removes every command with this value. user is the command payload.
	owner:  rawptr,
	user:   rawptr,
	label:  Editor_String,
	apply:  Editor_External_Command_Apply,
	revert: Editor_External_Command_Apply,
	drop:   Editor_External_Command_Drop,
}

// Editor_Gizmo_Object_Begin is called when a drag of the shared gizmo begins.
Editor_Gizmo_Object_Begin :: proc "c" (user: rawptr)

// Editor_Gizmo_Object_Update is called while the editor's shared 3D gizmo drags
// an extension-owned object. `state` is the live world-space gizmo transform;
// the extension writes it into its object. It runs only while an object is set.
Editor_Gizmo_Object_Update :: proc "c" (user: rawptr, state: ^UI_Gizmo3D_State)

// Editor_Gizmo_Object_End is called when a drag of the shared gizmo ends.
Editor_Gizmo_Object_End :: proc "c" (user: rawptr)

// Editor_Pick_Provider lets an extension supply the viewport pick for objects
// that have no pickable render mesh. The editor calls it with the unprojected
// pointer ray after its own mesh pick misses; returning true selects the entity
// written to `out_entity_index` exactly as if the user had clicked a MapDB
// entity, so the Inspector, undo and the shared gizmo all apply. The level
// extension uses it to make the heightfield terrain a normal selection.
Editor_Pick_Provider :: proc "c" (
	user: rawptr,
	origin: [3]f32,
	direction: [3]f32,
	max_distance: f32,
	out_entity_index: ^u32,
) -> bool

// Editor_Viewport_Info describes one 3D viewport cell. Split viewports publish
// one entry per pane; until the renderer can draw more than one camera the host
// reports the single active cell at index 0. `projection` is the editor's
// Editor_Camera_Projection value (0 perspective, 1..3 fixed orthographic views).
Editor_Viewport_Info :: struct {
	rect:       [4]f32,
	visible:    bool,
	focused:    bool,
	projection: u8,
}

// Editor_Extension_Point is the service BF_Editor exposes. Procs take
// `instance` so the editor can keep its state out of Core.
Editor_Extension_Point :: struct {
	instance:    rawptr,
	api_version: u32,

	// ui_context is the editor's BF_UI context, or nil before it is created.
	ui_context: proc "c" (instance: rawptr) -> rawptr,
	// root is the editor's root widget id.
	root: proc "c" (instance: rawptr) -> u64,

	// add_tool creates and docks a panel, then calls desc.build. Returns a
	// non-zero handle on success.
	add_tool: proc "c" (instance: rawptr, desc: ^Editor_Tool_Desc) -> u64,

	// Dialog routing. The editor owns the platform file-dialog pump; an
	// extension registers a completion id here and then calls the file dialog
	// service itself. Results whose completion id has a handler are forwarded.
	add_dialog_handler: proc "c" (
		instance: rawptr,
		completion: u64,
		callback: Editor_Dialog_Callback,
		user: rawptr,
	) -> bool,
	remove_dialog_handler: proc "c" (instance: rawptr, completion: u64),

	// log appends one line to the editor terminal.
	log: proc "c" (instance: rawptr, text: Editor_String),

	// reveal_terminal shows the editor terminal and makes it the active tab, so
	// an action result is visible without the user opening the panel first.
	reveal_terminal: proc "c" (instance: rawptr),

	// viewport_rect reports the 3D viewport cell in logical units as
	// {x, y, w, h}. Viewport tools use it to ignore pointer input over panels.
	// Returns false before the layout exists.
	viewport_rect: proc "c" (instance: rawptr, out_rect: ^[4]f32) -> bool,

	// set_tool_visible shows or hides a tool panel by its stable key, exactly as
	// toggling its Tools-menu entry does. Returns false when no tool owns the key.
	set_tool_visible: proc "c" (
		instance: rawptr,
		key: Editor_String,
		visible: bool,
	) -> bool,

	// set_gizmo_object publishes an extension-owned object to the editor's
	// shared viewport gizmo, so it uses the same widget, mode buttons, snapping
	// and hotkeys as a MapDB entity. The editor shows the gizmo at `state` while
	// the object is set and calls `update` on a drag. Setting an object clears the
	// MapDB selection, so exactly one gizmo is visible. Returns false before the
	// editor builds its gizmo or when `state` is nil.
	set_gizmo_object: proc "c" (
		instance: rawptr,
		state: ^UI_Gizmo3D_State,
		user: rawptr,
		begin: Editor_Gizmo_Object_Begin,
		update: Editor_Gizmo_Object_Update,
		end: Editor_Gizmo_Object_End,
	) -> bool,

	// clear_gizmo_object removes the extension-owned target and hides the gizmo.
	clear_gizmo_object: proc "c" (instance: rawptr),

	// viewport_pointer reports whether the pointer is over the 3D viewport cell.
	// It is false before the layout exists and while a non-viewport tab covers
	// the cell, so the app's camera look ignores graph editors and dock panels.
	viewport_pointer: proc "c" (instance: rawptr) -> bool,

	// viewport_active reports whether the Viewport tab is the active tab of the
	// viewport cell. It is false while a graph editor (or any other tab) covers
	// the cell, so app-level camera movement never drives a hidden viewport.
	viewport_active: proc "c" (instance: rawptr) -> bool,

	// set_pick_provider installs (or clears, with `pick == nil`) the viewport
	// pick provider. It returns false before the editor owns a selection.
	set_pick_provider: proc "c" (
		instance: rawptr,
		user: rawptr,
		pick: Editor_Pick_Provider,
	) -> bool,

	// select_entity selects a MapDB entity exactly as a viewport pick does: the
	// Inspector, the outline and the shared gizmo follow. Returns false when the
	// entity is not in the loaded document.
	select_entity: proc "c" (instance: rawptr, entity_index: u32) -> bool,

	// clear_selection drops the MapDB entity selection (and its gizmo).
	clear_selection: proc "c" (instance: rawptr),

	// selected_entity writes the current selection and returns true when one is
	// active. Extensions use it to mirror the editor's selection into their UI.
	selected_entity: proc "c" (instance: rawptr, out_entity_index: ^u32) -> bool,

	// add_entity appends an empty Node named `name` through the undo stack and
	// writes its entity index to `out_entity_index`. Returns false when no level
	// is loaded or the name is empty.
	add_entity: proc "c" (
		instance: rawptr,
		name: Editor_String,
		out_entity_index: ^u32,
	) -> bool,

	// place_selected_model places the model selected in the Asset Browser and
	// writes its entity index. Returns false when no model is selected.
	place_selected_model: proc "c" (instance: rawptr, out_entity_index: ^u32) -> bool,

	// delete_entity removes an entity and its subtree through the undo stack.
	delete_entity: proc "c" (instance: rawptr, entity_index: u32) -> bool,

	// duplicate_entity copies an entity and its subtree as one undo step and
	// selects the copy.
	duplicate_entity: proc "c" (instance: rawptr, entity_index: u32) -> bool,

	// Level sidecar save/load. A handler is keyed by `user`; registering the same
	// user twice is rejected. Results whose save/load returns false are logged.
	add_level_io_handler: proc "c" (
		instance: rawptr,
		handler: ^Editor_Level_IO_Handler,
	) -> bool,
	remove_level_io_handler: proc "c" (instance: rawptr, user: rawptr) -> bool,

	// push_external_command appends an already-applied authoring edit to the undo
	// stack. drop_external_commands removes every command owned by `owner` and
	// calls each command's drop callback; the extension must call it before it
	// frees the command records.
	push_external_command: proc "c" (
		instance: rawptr,
		command: ^Editor_External_Command,
	) -> bool,
	drop_external_commands: proc "c" (instance: rawptr, owner: rawptr),

	// set_preview_mode makes the renderer skip every MapDB entity in the viewport
	// while a tool shows its own preview through the overlay layers. Cameras,
	// lights and the post chain keep running, so the preview composites normally.
	// Returns false before the renderer is available.
	set_preview_mode: proc "c" (instance: rawptr, active: bool) -> bool,
	preview_mode: proc "c" (instance: rawptr) -> bool,

	// add_hotkey registers a configurable shortcut that Editor Settings lists and
	// persists in editor.toml. The editor clones key/label/default_spec, so the
	// caller's strings are only needed for the call. Re-registering the same key
	// updates its label, default and callback without adding a duplicate.
	add_hotkey: proc "c" (
		instance: rawptr,
		key: Editor_String,
		label: Editor_String,
		default_spec: Editor_String,
		callback: UI_Widget_Pressed,
		user: rawptr,
	) -> bool,

	// remove_hotkey drops a binding registered through add_hotkey. Extensions
	// call it before they unload so a stale callback is never dispatched.
	remove_hotkey: proc "c" (instance: rawptr, key: Editor_String),

	// Per-viewport routing, appended so the ABI is never reordered. An
	// extension asks how many viewport cells exist and queries each cell's rect
	// and focus state. Count is 1 until the host supports split panes.
	viewport_count: proc "c" (instance: rawptr) -> u32,
	viewport_info: proc "c" (
		instance: rawptr,
		index: u32,
		out: ^Editor_Viewport_Info,
	) -> bool,

	// frame_bounds fits the viewport camera to an axis-aligned box. Extensions use
	// it after generating content that did not exist when the view was last set up
	// (for example a freshly generated terrain), so the result is on screen instead
	// of leaving the camera parked at the origin. Returns false before the camera
	// exists or when the box is degenerate.
	frame_bounds: proc "c" (instance: rawptr, min, max: [3]f32) -> bool,

	// set_camera_pose places the viewport camera at an exact pose and marks it
	// user-owned, so the editor's scene-bounds auto-frame stops reacting (a huge
	// generated field would otherwise fling the camera kilometres away). Used to
	// anchor the view at the authoritative world origin after generation.
	set_camera_pose: proc "c" (instance: rawptr, position, target: [3]f32) -> bool,

	// focus_inspector_component opens and focuses the named component section in
	// the Inspector. `instance_name` may be empty for single-instance components.
	focus_inspector_component: proc "c" (
		instance: rawptr,
		entity_index: u32,
		type_key: Editor_String,
		instance_name: Editor_String,
	) -> bool,

	// focus_inspector_system opens and focuses the attached system's section in
	// the Inspector.
	focus_inspector_system: proc "c" (
		instance: rawptr,
		entity_index: u32,
		system_key: Editor_String,
	) -> bool,
}
