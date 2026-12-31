
package Editor

import UI "../UI"

import Core ".."

EDITOR_EXTENSION_POINT_SERVICE_NAME :: "BF_Editor.ExtensionPoint"
EDITOR_EXTENSION_POINT_VERSION      :: u32(41)

// Tab host keys with special meaning in Editor_Tab_Ref. Any other host key
// names a tool tab host published through register_tool_tab_host.
EDITOR_TAB_HOST_VIEWPORT  :: ""
EDITOR_TAB_HOST_INSPECTOR :: "inspector"
EDITOR_TAB_HOST_BAND      :: "@band"
EDITOR_TAB_HOST_LEFT      :: "@left"
EDITOR_PREVIEW_TOOL_KEY   :: "anim_preview"

@(private)
editor_extension_point :: proc() -> ^Editor_Extension_Point {
	return Core.service_abi(EDITOR_EXTENSION_POINT_SERVICE_NAME, Editor_Extension_Point)
}

engine_editor_viewport_pointer :: proc() -> bool {
	svc := editor_extension_point()
	if svc == nil || svc.viewport_pointer == nil do return true
	return svc.viewport_pointer(svc.instance)
}

engine_editor_viewport_active :: proc() -> bool {
	svc := editor_extension_point()
	if svc == nil || svc.viewport_active == nil do return true
	return svc.viewport_active(svc.instance)
}

Editor_Dock :: enum u32 {
	Default,
	Left,
	Right,
	Top,
	Bottom,
	Float,
	Center,
}

Editor_String :: struct {
	data: [^]u8,
	len:  u32,
}

Editor_Tool_Build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^UI.UI_Widget_Service,
)

Editor_Tool_Desc :: struct {
	key: Editor_String,
	title:      Editor_String,
	menu_label: Editor_String,
	dock:       Editor_Dock,
	default_on: bool,
	min_width:  f32,
	build:      Editor_Tool_Build,
	user:       rawptr,

	// Optional map scope (appended). Empty include allows every map; a
	// non-empty include list requires one of those maps; exclude always wins.
	map_scope_include:       [^]Editor_String,
	map_scope_include_count: u32,
	map_scope_exclude:       [^]Editor_String,
	map_scope_exclude_count: u32,

	// Optional tab host key (appended). When set, the tool panel docks as a tab
	// of that host's tab container until the user moves it elsewhere.
	tab_host: Editor_String,
}

// Editor_Tool_Tab_Desc registers a page inside an existing tool host's tab
// container. `host_key` names the host tool (`"inspector"` or a host published
// through `register_tool_tab_host`); the editor creates the page, labels it
// with `title`, and runs `build` on it.
Editor_Tool_Tab_Desc :: struct {
	host_key:  Editor_String,
	key:       Editor_String,
	title:     Editor_String,
	build:     Editor_Tool_Build,
	user:      rawptr,
}

// Editor_Tab_Ref identifies one tab or tool target for workspace switching.
// host_key selects the tab host (EDITOR_TAB_HOST_VIEWPORT, the Inspector, the
// bottom band, or a registered tool host key). A non-empty tab_key matches a
// tool/page key; otherwise tab_index selects the page or tool by index.
Editor_Tab_Ref :: struct {
	host_key:  Editor_String,
	tab_key:   Editor_String,
	tab_index: i32,
}

// Editor_Workspace_Desc links a set of trigger tabs to the viewport and side
// panels they belong to. When a trigger becomes current, the editor selects
// the first enabled viewport and activates the side tabs whose host tools are
// enabled in the Tools menu.
Editor_Workspace_Desc :: struct {
	triggers:       [^]Editor_Tab_Ref,
	trigger_count:  u32,
	viewports:      [^]Editor_String,
	viewport_count: u32,
	side_tabs:      [^]Editor_Tab_Ref,
	side_tab_count: u32,
}

Editor_Dialog_Callback :: proc "c" (
	user: rawptr,
	path: [^]u8,
	path_len: u32,
)

Editor_Level_IO_Save :: proc "c" (user: rawptr, bmap_path: [^]u8, path_len: u32) -> bool
Editor_Level_IO_Load :: proc "c" (user: rawptr, bmap_path: [^]u8, path_len: u32) -> bool

Editor_Level_IO_Handler :: struct {
	user: rawptr,
	save: Editor_Level_IO_Save,
	load: Editor_Level_IO_Load,
}

Editor_External_Command_Apply :: proc "c" (user: rawptr) -> bool
Editor_External_Command_Drop :: proc "c" (user: rawptr)

Editor_External_Command :: struct {
	owner:  rawptr,
	user:   rawptr,
	label:  Editor_String,
	apply:  Editor_External_Command_Apply,
	revert: Editor_External_Command_Apply,
	drop:   Editor_External_Command_Drop,
}

Editor_Gizmo_Object_Begin :: proc "c" (user: rawptr)

Editor_Gizmo_Object_Update :: proc "c" (user: rawptr, state: ^UI.UI_Gizmo3D_State)

Editor_Gizmo_Object_End :: proc "c" (user: rawptr)

// Pane-aware gizmo callbacks (v28). `pane` is the pane whose camera the drag
// started in; selection and undo stay shared across panes.
Editor_Gizmo_Object_Begin_Pane :: proc "c" (user: rawptr, pane: u32)

Editor_Gizmo_Object_Update_Pane :: proc "c" (user: rawptr, pane: u32, state: ^UI.UI_Gizmo3D_State)

Editor_Gizmo_Object_End_Pane :: proc "c" (user: rawptr, pane: u32)

Editor_Cancel_Action :: proc "c" (user: rawptr)

// Editor_Delete_Handler runs before the host deletes its selected entity when
// the Delete hotkey fires. Returning true consumes the deletion because the
// extension removed its own selected authoring object.
Editor_Delete_Handler :: proc "c" (user: rawptr) -> bool

EDITOR_PREVIEW_PRIMITIVE_SPHERE   :: u32(0)
EDITOR_PREVIEW_PRIMITIVE_CUBE     :: u32(1)
EDITOR_PREVIEW_PRIMITIVE_PLANE    :: u32(2)
EDITOR_PREVIEW_PRIMITIVE_CYLINDER :: u32(3)
EDITOR_PREVIEW_PRIMITIVE_COUNT    :: u32(4)

// Editor_Preview_Material is the material description a graph provider hands to
// the shared Preview panel. Texture sources are borrowed until the next poll.
Editor_Preview_Material :: struct {
	revision:           u64,
	base_color_factor:  [4]f32,
	emissive_factor:    [3]f32,
	emissive_strength:  f32,
	metallic_factor:    f32,
	roughness_factor:   f32,
	occlusion_strength: f32,
	transparent:        bool,
	texture_sources:    [8]Editor_String,
}

// Editor_Preview_Provider returns true when its panel currently owns the
// Preview panel and fills `out` with the material to show.
Editor_Preview_Provider :: proc "c" (user: rawptr, out: ^Editor_Preview_Material) -> bool

// Editor_Editor_Step is an editor-driven per-frame callback. BF_Editor calls
// every registered step at the start of its UiStep in registration order, before
// its own panels and viewport update, then passes the frame delta time.
Editor_Editor_Step :: proc "c" (user: rawptr, dt: f32)

Editor_Pick_Provider :: proc "c" (
	user: rawptr,
	origin: [3]f32,
	direction: [3]f32,
	max_distance: f32,
	out_entity_index: ^u32,
) -> bool

// Pane-aware pick provider (v28). `pane` matches viewport_count/viewport_info.
Editor_Pick_Provider_Pane :: proc "c" (
	user: rawptr,
	pane: u32,
	origin: [3]f32,
	direction: [3]f32,
	max_distance: f32,
	out_entity_index: ^u32,
) -> bool

// Editor_Viewport_Press_Handler runs before host entity picking on an
// unblocked left press inside the 3D viewport. Returning true claims the press
// so the host does not select or drag an entity underneath the pointer.
Editor_Viewport_Press_Handler :: proc "c" (
	user: rawptr,
	x, y: f32,
	mods: u32,
) -> bool

// Pane-aware viewport press handler (v28).
Editor_Viewport_Press_Handler_Pane :: proc "c" (
	user: rawptr,
	pane: u32,
	x, y: f32,
	mods: u32,
) -> bool

// Editor_Viewport_Context_Handler runs on a right-click release inside the 3D
// viewport before the host's default context menu. Returning true claims the
// click so the extension owns the menu and host selection stays untouched.
Editor_Viewport_Context_Handler :: proc "c" (
	user: rawptr,
	pane: u32,
	x, y: f32,
	mods: u32,
) -> bool

// Editor_Viewport_Pointer_Blocked reports whether an extension owns the pointer
// at a screen point (for example while its own popup menu is open). While any
// handler returns true the host suppresses viewport picking and camera look.
Editor_Viewport_Pointer_Blocked :: proc "c" (
	user: rawptr,
	x, y: f32,
) -> bool

// Editor_Asset_Drop_Handler handles an Asset Browser entry the host cannot
// place itself (for example a `.bprefab`). `source` is relative to the asset
// root. Returning true consumes the placement.
Editor_Asset_Drop_Handler :: proc "c" (
	user: rawptr,
	source: Editor_String,
	position: [3]f32,
) -> bool

// Editor_Asset_Drag_Handler reports the viewport hit while a placeable asset is
// dragged from the Asset Browser. `active` is false when the drag leaves the
// viewport or ends; `position` is the world drop position when active.
Editor_Asset_Drag_Handler :: proc "c" (
	user: rawptr,
	source: Editor_String,
	position: [3]f32,
	active: bool,
)

// Editor_Asset_Open_Handler handles a double click on an Asset Browser entry.
// `source` is relative to the asset root. Returning true consumes the
// activation; returning false lets the host ignore it.
Editor_Asset_Open_Handler :: proc "c" (
	user: rawptr,
	source: Editor_String,
) -> bool

// Editor_Asset_Reimport_Handler handles reimporting a cooked asset whose source
// belongs to the extension rather than the editor's glTF import cook (for
// example a procedural foliage species). `asset_path` is the absolute cooked
// asset being reimported; `source` is its resolved import source, or empty when
// none is recorded. Returning true hands the asset off to the extension;
// returning false lets the editor's default reimport run.
Editor_Asset_Reimport_Handler :: proc "c" (
	user: rawptr,
	asset_path: Editor_String,
	source: Editor_String,
) -> bool

// Terrain material graph bridge. The level extension owns the terrain document
// and its material graphs; the editor's Inspector resource slot asks it whether
// an entity is the terrain, reads and writes the bound graph path, and opens
// the create-new flow.
Editor_Terrain_Graph_Is :: proc "c" (user: rawptr, entity: u32) -> bool
Editor_Terrain_Graph_Get :: proc "c" (
	user: rawptr,
	entity: u32,
	out: [^]u8,
	capacity: u32,
) -> u32
Editor_Terrain_Graph_Set :: proc "c" (
	user: rawptr,
	entity: u32,
	path: [^]u8,
	path_len: u32,
) -> bool
Editor_Terrain_Graph_Create :: proc "c" (user: rawptr, entity: u32) -> bool

Editor_Terrain_Graph_Handler :: struct {
	user:       rawptr,
	is_terrain: Editor_Terrain_Graph_Is,
	get_path:   Editor_Terrain_Graph_Get,
	set_path:   Editor_Terrain_Graph_Set,
	create_new: Editor_Terrain_Graph_Create,
}

// Generic material graph bridge (v38). Extension material slots identify a
// material by its `.bmat` container plus the material entry name and ask the
// material graph tool to open the matching `.bgraph` or create one for the slot.
Editor_Material_Graph_Open :: proc "c" (
	user: rawptr,
	material_source: Editor_String,
	material_name: Editor_String,
	create: bool,
) -> bool

Editor_Material_Graph_Handler :: struct {
	user: rawptr,
	open: Editor_Material_Graph_Open,
}

Editor_Viewport_Info :: struct {
	rect:       [4]f32,
	visible:    bool,
	focused:    bool,
	projection: u8,
}

// Extension viewport icon (v28). Icons are world-anchored billboards; the host
// projects them per pane using that pane's camera. `label` is borrowed for the
// duration of the provider call and copied by the host for the tooltip.
Editor_Icon_Entry :: struct {
	position: [3]f32,
	glyph:    u8,
	kind:     u8,
	selected: bool,
	id:       Level_Object_ID,
	label:    Editor_String,
}

Editor_Icon_Provider :: proc "c" (
	user: rawptr,
	pane: u32,
	out: [^]Editor_Icon_Entry,
	capacity: u32,
) -> u32

Editor_Icon_Click :: proc "c" (
	user: rawptr,
	kind: u8,
	id: Level_Object_ID,
	additive: bool,
	toggle: bool,
) -> bool

Editor_Extension_Point :: struct {
	instance:    rawptr,
	api_version: u32,

	// Handler setters key their entry by `user`: registering a second extension
	// never replaces another extension's handler; passing a nil handler removes
	// that user's entry. Return-bool handlers (open/drop/press/click) run in
	// registration order until one returns true; void callbacks (drag/cancel)
	// run for every registered user.

	ui_context: proc "c" (instance: rawptr) -> rawptr,
	root: proc "c" (instance: rawptr) -> u64,

	add_tool: proc "c" (instance: rawptr, desc: ^Editor_Tool_Desc) -> u64,

	add_dialog_handler: proc "c" (
		instance: rawptr,
		completion: u64,
		callback: Editor_Dialog_Callback,
		user: rawptr,
	) -> bool,
	remove_dialog_handler: proc "c" (instance: rawptr, completion: u64),

	log: proc "c" (instance: rawptr, text: Editor_String),

	reveal_terminal: proc "c" (instance: rawptr),

	viewport_rect: proc "c" (instance: rawptr, out_rect: ^[4]f32) -> bool,

	set_tool_visible: proc "c" (
		instance: rawptr,
		key: Editor_String,
		visible: bool,
	) -> bool,

	set_gizmo_object: proc "c" (
		instance: rawptr,
		state: ^UI.UI_Gizmo3D_State,
		user: rawptr,
		begin: Editor_Gizmo_Object_Begin,
		update: Editor_Gizmo_Object_Update,
		end: Editor_Gizmo_Object_End,
	) -> bool,

	clear_gizmo_object: proc "c" (instance: rawptr),

	viewport_pointer: proc "c" (instance: rawptr) -> bool,

	viewport_active: proc "c" (instance: rawptr) -> bool,

	set_pick_provider: proc "c" (
		instance: rawptr,
		user: rawptr,
		pick: Editor_Pick_Provider,
	) -> bool,

	select_entity: proc "c" (instance: rawptr, entity_index: u32) -> bool,

	clear_selection: proc "c" (instance: rawptr),

	selected_entity: proc "c" (instance: rawptr, out_entity_index: ^u32) -> bool,

	add_entity: proc "c" (
		instance: rawptr,
		name: Editor_String,
		out_entity_index: ^u32,
	) -> bool,

	place_selected_model: proc "c" (instance: rawptr, out_entity_index: ^u32) -> bool,

	delete_entity: proc "c" (instance: rawptr, entity_index: u32) -> bool,

	duplicate_entity: proc "c" (instance: rawptr, entity_index: u32) -> bool,

	add_level_io_handler: proc "c" (
		instance: rawptr,
		handler: ^Editor_Level_IO_Handler,
	) -> bool,
	remove_level_io_handler: proc "c" (instance: rawptr, user: rawptr) -> bool,

	push_external_command: proc "c" (
		instance: rawptr,
		command: ^Editor_External_Command,
	) -> bool,
	drop_external_commands: proc "c" (instance: rawptr, owner: rawptr),

	set_preview_mode: proc "c" (instance: rawptr, active: bool) -> bool,
	preview_mode: proc "c" (instance: rawptr) -> bool,

	add_hotkey: proc "c" (
		instance: rawptr,
		key: Editor_String,
		label: Editor_String,
		default_spec: Editor_String,
		callback: UI.UI_Widget_Pressed,
		user: rawptr,
	) -> bool,

	remove_hotkey: proc "c" (instance: rawptr, key: Editor_String),

	viewport_count: proc "c" (instance: rawptr) -> u32,
	viewport_info: proc "c" (
		instance: rawptr,
		index: u32,
		out: ^Editor_Viewport_Info,
	) -> bool,

	frame_bounds: proc "c" (instance: rawptr, min, max: [3]f32) -> bool,

	set_camera_pose: proc "c" (instance: rawptr, position, target: [3]f32) -> bool,

	focus_inspector_component: proc "c" (
		instance: rawptr,
		entity_index: u32,
		type_key: Editor_String,
		instance_name: Editor_String,
	) -> bool,

	focus_inspector_system: proc "c" (
		instance: rawptr,
		entity_index: u32,
		system_key: Editor_String,
	) -> bool,

	// set_cancel_handler registers one extension callback for Escape. The editor
	// cancels its own drags first, then forwards so extension-owned strokes and
	// gizmo edits can roll back too.
	set_cancel_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		callback: Editor_Cancel_Action,
	) -> bool,

	// refresh_asset_browser queues a rescan of the Asset Browser and Folder Tree
	// so a tool that just cooked assets can make them visible without a manual
	// refresh.
	refresh_asset_browser: proc "c" (instance: rawptr) -> bool,

	// set_viewport_press_handler registers one handler that can claim a viewport
	// left press before host entity picking. The authoring mode that owns the
	// press handles its own selection and drag; passing nil clears it.
	set_viewport_press_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Viewport_Press_Handler,
	) -> bool,

	// set_asset_drop_handler registers one handler for Asset Browser entries
	// that the host does not place directly, called on toolbar Place and
	// drag/drop with the asset-root-relative source and world position.
	set_asset_drop_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Asset_Drop_Handler,
	) -> bool,

	// set_asset_drag_handler registers one handler for the per-frame drag hover
	// position so an extension can draw a world-space drop ghost before release.
	set_asset_drag_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Asset_Drag_Handler,
	) -> bool,

	// get_camera_pose reports the viewport camera position and target so a tool
	// that temporarily reframes a dedicated preview can restore the level view.
	get_camera_pose: proc "c" (
		instance: rawptr,
		out_position, out_target: ^[3]f32,
	) -> bool,

	// select_entity_mods selects an entity with the host's multi-selection
	// semantics: `additive` extends the selection, `toggle` removes an already
	// selected entity. The clicked entity becomes primary.
	select_entity_mods: proc "c" (
		instance: rawptr,
		entity_index: u32,
		additive: bool,
		toggle: bool,
	) -> bool,

	// selected_entities copies every selected root entity (selection order,
	// primary last). Returns the total selected count; `out` may be nil.
	selected_entities: proc "c" (
		instance: rawptr,
		out: [^]u32,
		capacity: u32,
	) -> u32,

	// add_tool_tab adds an extension page to a tabbed tool host (the Inspector or
	// a host published through register_tool_tab_host). The returned handle is
	// the page widget (0 on failure or while the host is still missing).
	add_tool_tab: proc "c" (
		instance: rawptr,
		desc: ^Editor_Tool_Tab_Desc,
	) -> u64,

	// select_tool_tab makes an extension page or tool-host page current by key
	// and shows the host if it was closed.
	select_tool_tab: proc "c" (
		instance: rawptr,
		host_key: Editor_String,
		tab_key: Editor_String,
	) -> bool,

	// set_terrain_material_graph_handler registers the level extension's terrain
	// material graph provider used by the Inspector resource slot.
	set_terrain_material_graph_handler: proc "c" (
		instance: rawptr,
		handler: ^Editor_Terrain_Graph_Handler,
	) -> bool,

	// Per-pane hooks (v28). Pane indices match viewport_count/viewport_info.
	viewport_view_proj: proc "c" (
		instance: rawptr,
		index: u32,
		out_view_proj: ^[16]f32,
		out_position: ^[3]f32,
	) -> bool,

	set_pick_provider_pane: proc "c" (
		instance: rawptr,
		user: rawptr,
		pick: Editor_Pick_Provider_Pane,
	) -> bool,

	set_viewport_press_handler_pane: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Viewport_Press_Handler_Pane,
	) -> bool,

	set_gizmo_object_pane: proc "c" (
		instance: rawptr,
		state: ^UI.UI_Gizmo3D_State,
		user: rawptr,
		begin: Editor_Gizmo_Object_Begin_Pane,
		update: Editor_Gizmo_Object_Update_Pane,
		end: Editor_Gizmo_Object_End_Pane,
	) -> bool,

	set_icon_provider: proc "c" (
		instance: rawptr,
		user: rawptr,
		provider: Editor_Icon_Provider,
		click: Editor_Icon_Click,
	) -> bool,

	// Extra pick providers (v29). Unlike set_pick_provider, which owns the
	// single primary fallback, these are consulted in registration order after
	// the mesh picker and the primary provider miss. Removing is by user key.
	add_pick_provider: proc "c" (
		instance: rawptr,
		user: rawptr,
		pick: Editor_Pick_Provider,
	) -> bool,
	remove_pick_provider: proc "c" (instance: rawptr, user: rawptr) -> bool,

	// set_asset_open_handler registers one double-click opener for Asset Browser
	// entries. `source` is relative to the asset root; returning true consumes
	// the activation.
	set_asset_open_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Asset_Open_Handler,
	) -> bool,

	// register_tool_tab_host publishes a tool's tab container under `host_key`
	// so extension tools can default-tab into it.
	register_tool_tab_host: proc "c" (
		instance: rawptr,
		host_key: Editor_String,
		tabs: u64,
	) -> bool,

	// add_step registers an editor-driven per-frame step callback (v32).
	// Multiple steps may share one `user`; remove_step drops all of them.
	add_step: proc "c" (
		instance: rawptr,
		user: rawptr,
		step: Editor_Editor_Step,
	) -> bool,
	remove_step: proc "c" (instance: rawptr, user: rawptr) -> bool,

	// edit_undo/edit_redo request one host undo or redo step (v33), so an
	// extension toolbar shares the editor history. can_undo/can_redo report
	// whether a step is available.
	edit_undo: proc "c" (instance: rawptr) -> bool,
	edit_redo: proc "c" (instance: rawptr) -> bool,
	can_undo: proc "c" (instance: rawptr) -> bool,
	can_redo: proc "c" (instance: rawptr) -> bool,

	// add_workspace registers a tab-activation workspace (v34). The editor
	// copies the descriptor and its strings. Returns a nonzero handle.
	add_workspace: proc "c" (
		instance: rawptr,
		desc: ^Editor_Workspace_Desc,
	) -> u64,

	// set_viewport_context_handler_pane registers a right-click handler for the
	// 3D viewport (v35). Passing a nil handler removes the user's entry.
	set_viewport_context_handler_pane: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Viewport_Context_Handler,
	) -> bool,

	// set_viewport_pointer_blocked_handler registers a pointer-block query
	// consulted by the host before viewport picking, camera look and right-click
	// menus (v35). Passing a nil handler removes the user's entry.
	set_viewport_pointer_blocked_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Viewport_Pointer_Blocked,
	) -> bool,

	// set_delete_handler registers a Delete-key handler run before the host
	// removes its selected entity (v36). Handlers run in registration order
	// until one returns true. Passing a nil handler removes the user's entry.
	set_delete_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Delete_Handler,
	) -> bool,

	// set_preview_provider registers a material preview provider (v37). The
	// Preview panel polls providers in registration order and shows the first
	// active material. Passing a nil provider removes the user's entry.
	set_preview_provider: proc "c" (
		instance: rawptr,
		user: rawptr,
		provider: Editor_Preview_Provider,
	) -> bool,
	// preview_material polls the registered providers for the active material.
	preview_material: proc "c" (
		instance: rawptr,
		out: ^Editor_Preview_Material,
	) -> bool,
	// material_preview_texture renders a material on a preview primitive and
	// returns a CoreUI texture id owned by the caller (destroy via the UI
	// widget service). Primitive 0 is a sphere.
	material_preview_texture: proc "c" (
		instance: rawptr,
		material: ^Editor_Preview_Material,
		primitive: u32,
		size: u32,
	) -> u32,

	// set_material_graph_handler registers the material graph provider used by
	// extension material slots (v38).
	set_material_graph_handler: proc "c" (
		instance: rawptr,
		handler: ^Editor_Material_Graph_Handler,
	) -> bool,
	// material_graph_open opens the material graph bound to a material, or
	// creates it when `create` is true (v38).
	material_graph_open: proc "c" (
		instance: rawptr,
		material_source: Editor_String,
		material_name: Editor_String,
		create: bool,
	) -> bool,

	// reimport_asset re-cooks a cooked asset from its recorded import source
	// without opening the Reimport dialog (v40). `asset_source` is relative to
	// the asset root or absolute, and may name a .bmodel, .bmesh or .bmat.
	reimport_asset: proc "c" (
		instance: rawptr,
		asset_source: Editor_String,
	) -> bool,

	// set_asset_reimport_handler registers one handler that claims cooked assets
	// whose import source an extension owns (v41). Handlers run in registration
	// order until one returns true; passing a nil handler removes the user's
	// entry.
	set_asset_reimport_handler: proc "c" (
		instance: rawptr,
		user: rawptr,
		handler: Editor_Asset_Reimport_Handler,
	) -> bool,
}
