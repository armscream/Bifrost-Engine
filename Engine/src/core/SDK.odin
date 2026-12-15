// Engine\src\Core\SDK.odin
package Core

import "core:log"
import "core:math"
import mth "BF_Math"
import hm "core:container/handle_map"

// **SDK - Public engine API.
//
// Game code, modules, and plugins should use SDK procedures rather than
// reaching directly into engine implementation details. The SDK deliberately
// accepts `^Module_Registry`, `^Extension_Registry`, `^Service_Registry` so it
// can be tested with isolated registries; the engine passes its globals
// through these entry points.
//
// Forward-declared procedures (e.g. emit_event, asset_load) are
// intentionally only signatures here — their implementations live in the
// modules that own each subsystem. They log a warning if called before
// the corresponding module is loaded so missing-module bugs are loud.
// ============================================================================

//* ENGINE
engine_is_editor  :: proc() -> bool { return RUN_EDITOR }
engine_is_running :: proc() -> bool { return ENGINE_RUNNING }

// engine_sdk_bind_registry points this module's SDK helpers at the engine-owned
// registry. A dynamically loaded module calls it once at registration, because
// each DLL links its own Core and therefore stores its own zero-valued
// `GLOBAL_SERVICE_REGISTRY`. The host leaves it nil and the helpers use their
// own registry.
engine_sdk_bind_registry :: proc(registry: ^Service_Registry) {
	SDK_BOUND_REGISTRY = registry
}

@(private)
SDK_BOUND_REGISTRY: ^Service_Registry

@(private="package")
sdk_service_registry :: proc() -> ^Service_Registry {
	if SDK_BOUND_REGISTRY != nil do return SDK_BOUND_REGISTRY
	return &GLOBAL_SERVICE_REGISTRY
}

@(private="package")
service_abi :: proc(name: string, $T: typeid) -> ^T {
	registry := sdk_service_registry()
	handle, found := service_find(registry, name)
	if !found do return nil
	raw := service_get(registry, handle)
	if raw == nil do return nil
	return cast(^T)raw
}

// engine_editor_viewport_pointer reports whether the pointer is over the 3D
// viewport cell. It returns true when no editor is loaded, so a game build keeps
// its own camera. The editor returns false while a tab (a graph editor) covers
// the cell, so app-level camera look ignores those areas.
engine_editor_viewport_pointer :: proc() -> bool {
	svc := editor_extension_point()
	if svc == nil || svc.viewport_pointer == nil do return true
	return svc.viewport_pointer(svc.instance)
}

// engine_editor_viewport_active reports whether the Viewport tab is the active
// tab of the viewport cell. It returns true when no editor is loaded, so a game
// build keeps its own camera movement.
engine_editor_viewport_active :: proc() -> bool {
	svc := editor_extension_point()
	if svc == nil || svc.viewport_active == nil do return true
	return svc.viewport_active(svc.instance)
}

// engine_ui_wants_keyboard is true when a text-entry widget in any live UI
// context holds keyboard focus. The host uses it to leave gameplay keys alone
// while the user types.
engine_ui_wants_keyboard :: proc() -> bool {
	svc := service_abi(UI_SERVICE_NAME, UI_Service)
	if svc == nil || svc.wants_keyboard == nil do return false
	return svc.wants_keyboard(svc.instance)
}

@(private)
editor_extension_point :: proc() -> ^Editor_Extension_Point {
	return service_abi(EDITOR_EXTENSION_POINT_SERVICE_NAME, Editor_Extension_Point)
}
engine_delta_time :: proc() -> f32 {
	// No historical dt storage on the engine side; modules track their
	// own. Return 0 for v1; future code can plumb a last_dt in.
	return 0
}

//* EXTENSIONS
extension_find :: proc(registry: ^Extension_Registry, name: string) -> (ExtensionHandle, bool) {
	if registry == nil do return INVALID_EXTENSION_HANDLE, false
	return component_lookup_by_name(registry, name)
}
extension_is_loaded :: proc(registry: ^Extension_Registry, handle: ExtensionHandle) -> bool {
	if registry == nil do return false
	return component_is_loaded(registry, handle)
}
extension_is_active :: proc(registry: ^Extension_Registry, handle: ExtensionHandle) -> bool {
	if registry == nil do return false
	return component_is_active(registry, handle)
}
extension_version :: proc(registry: ^Extension_Registry, handle: ExtensionHandle) -> Version {
	ext, ok := component_registry_get(registry, handle)
	if !ok do return Version{}
	return ext.descriptor.version
}

//* SERVICES
service_find :: proc(registry: ^Service_Registry, name: string) -> (ServiceHandle, bool) {
	if registry == nil || !registry.initialized do return INVALID_SERVICE_HANDLE, false
	if len(name) == 0 do return INVALID_SERVICE_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return INVALID_SERVICE_HANDLE, false
	if _, valid := service_registry_get(registry, handle); !valid do return INVALID_SERVICE_HANDLE, false
	return handle, true
}
// service_get returns the service instance for the given handle.
service_get :: proc(registry: ^Service_Registry, handle: ServiceHandle) -> rawptr {
	service, ok := service_registry_get(registry, handle)
	if !ok do return nil
	return service.instance
}

//* RESOURCES
resource_find :: proc(registry: ^Resource_Registry, name: string) -> (ResourceHandle, bool) {
	if registry == nil || !registry.initialized do return INVALID_RESOURCE_HANDLE, false
	if len(name) == 0 do return INVALID_RESOURCE_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return INVALID_RESOURCE_HANDLE, false
	if _, valid := resource_registry_get(registry, handle); !valid do return INVALID_RESOURCE_HANDLE, false
	return handle, true
}

resource_get :: proc(registry: ^Resource_Registry, handle: ResourceHandle) -> rawptr {
	resource, ok := resource_registry_get(registry, handle)
	if !ok do return nil
	return resource.instance
}

//* EVENTS
event_find :: proc(registry: ^Event_Registry, name: string) -> (EventHandle, bool) {
	if registry == nil || !registry.initialized do return INVALID_EVENT_HANDLE, false
	if len(name) == 0 do return INVALID_EVENT_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return INVALID_EVENT_HANDLE, false
	if _, valid := event_registry_get(registry, handle); !valid do return INVALID_EVENT_HANDLE, false
	return handle, true
}

// emit_event pushes an event payload onto the engine's event bus. The
// bus itself is owned by a future module; until then this is a stub
// that warns so missing-module bugs are obvious during development.
emit_event :: proc(event: rawptr) {
	_ = event
	log.warn("[SDK] emit_event: event bus not implemented yet; event dropped.")
}

//* ASSETS
asset_load   :: proc(path: string) -> rawptr {
	_ = path
	log.warn("[SDK] asset_load: asset subsystem not implemented yet.")
	return nil
}
asset_unload :: proc(asset: rawptr) {
	_ = asset
	log.warn("[SDK] asset_unload: asset subsystem not implemented yet.")
}

//* MAPS (BF_MapDB.Service)
//
// SDK facade for the persistent-map pipeline. The real work lives in
// the BF_MapDB module; Core dereferences a service vtable registered
// under "BF_MapDB.Service" when the module is loaded. If BF_MapDB is
// not loaded, every engine_*_bmap proc logs a warning and returns
// the appropriate error code.
//
// The vtable layout mirrors Engine/src/Modules/BF_MapDB/Service.odin:
// any change there must be mirrored here. The mirror is necessary
// because Core must not import BF_MapDB (would create a cycle).

MAPDB_SERVICE_NAME :: "BF_MapDB.Service"

Map_DB_Handle :: distinct u32

MAP_DB_HANDLE_INVALID :: Map_DB_Handle(0)

Map_DB_Service_Error :: enum i32 {
	None              = 0,
	Invalid_Path      = 1,
	Bad_Format        = 2,
	World_Mismatch    = 3,
	Already_Loaded    = 4,
	Not_Loaded        = 5,
	IO_Error          = 6,
	Service_Missing   = 7, // BF_MapDB not loaded / service not registered
	Not_Found         = 8, // entity / name not in the loaded document
	Invalid_Argument  = 9, // cycle, self-parent, or malformed request
}

Map_DB_Service_Result :: struct {
	error:   Map_DB_Service_Error,
	message: string,
}

// Map_DB_Transform mirrors ECS.Transform_Local. Core cannot import
// BF_ECS, so the vtable uses this layout and BF_MapDB converts.
Map_DB_Transform :: struct {
	position: mth.Vec3,
	rotation: quaternion128,
	scale:    mth.Vec3,
}

// Map_DB_Entity_Kind mirrors BF_MapDB.Map_Entity_Kind for the read side. Core
// cannot import BF_MapDB, so the values are duplicated here.
Map_DB_Entity_Kind :: enum u8 {
	Node,
	Mesh_Instance,
	Light,
	Audio_Source,
	Particle,
	Prefab,
	Custom,
}

// Map_DB_Light mirrors ECS.Light's authored fields for persistent light
// entities. Values match ECS.Light_Type for the three punctual kinds; BF_MapDB
// converts. `direction` is not stored: a light entity's transform rotation owns
// its forward axis (-Z), exactly like the runtime light component.
Map_DB_Light_Kind :: enum u8 {
	Directional,
	Point,
	Spot,
}

Map_DB_Light :: struct {
	kind:         Map_DB_Light_Kind,
	color:        [3]f32,
	intensity:    f32,
	range:        f32,
	inner_cone:   f32,
	outer_cone:   f32,
	casts_shadow: bool,
}

// Map_DB_Entity_Desc is the editor-facing request for a new entity.
// `parent` is an entity_index, not a document slot. `add_entity` owns
// a clone of `name`; the caller keeps its slice alive only for the call.
// Map_DB_Render_Model_Desc is the placement side of a render model. `source`
// is relative to the asset root; MapDB clones it into the document arena and
// registers the asset in the document table (and the Core database when one
// is attached) so the streamed entity resolves a GPU model.
Map_DB_Render_Model_Desc :: struct {
	source:    string,
	has_model: bool,
}

Map_DB_Entity_Desc :: struct {
	name:          string,
	parent:        u32,
	has_parent:    bool,
	transform:     Map_DB_Transform,
	has_transform: bool,
	render_model:  Map_DB_Render_Model_Desc,
	// Optional local-space bounds of the render model. Importers and the asset
	// browser fill this so picking and culling have the real mesh extent rather
	// than a pivot-sized sphere.
	has_bounds:    bool,
	bounds:        mth.AABB,

	// Persistent asset linkage. `asset_source` is the durable identity (relative
	// to the asset root); `asset_id` is a session hint that is re-resolved from
	// the source on insertion and load. An empty `asset_source` falls back to
	// `render_model.source`.
	asset_id:     Asset_ID,
	asset_source: string,

	// A light entity sets `has_light`. It is independent of `render_model`: a
	// mesh entity can carry a light component too, but authored map lights are
	// normally light-only nodes.
	has_light: bool,
	light:     Map_DB_Light,
}

// Map_DB_Entity_Info is the read side of DP1. `name` points into the document
// arena and is valid until the next mutation; callers that keep it must clone.
Map_DB_Entity_Info :: struct {
	entity_index:  u32,
	parent:        u32,
	has_parent:    bool,
	name:          [^]u8,
	name_length:   u32,
	transform:     Map_DB_Transform,
	has_transform: bool,
	// World state for editor overlays. `world_rotation` is the decomposed
	// rotation of the entity's world matrix; `world_scale` its basis lengths.
	has_world:       bool,
	world_position:  [3]f32,
	world_rotation:  quaternion128,
	world_scale:     [3]f32,
	// Inspector rows. `model` points into the document like `name`.
	model:            [^]u8,
	model_length:     u32,
	has_render_model: bool,
	chunk_id:         u64,
	has_chunk:        bool,
	kind:             Map_DB_Entity_Kind,
	// Local-space render-model bounds, when known (used by duplicate to keep
	// picking accurate).
	has_bounds:       bool,
	bounds_local:     mth.AABB,

	// Persistent asset linkage (see Map_DB_Entity_Desc). `asset_source` points
	// into the document like `name`; `asset_id` is the session id resolved from
	// it.
	asset_id:            Asset_ID,
	asset_source:        [^]u8,
	asset_source_length: u32,

	// Light-only entities carry their authored parameters here; a mesh entity
	// leaves `has_light` false.
	has_light: bool,
	light:     Map_DB_Light,

	// Archetype assignment (e.g. "human-character"), if any. Borrowed from the
	// document like `name`.
	archetype:        [^]u8,
	archetype_length: u32,
}

Map_DB_String_Info :: struct {
	data:   [^]u8,
	length: u32,
}

Map_DB_Component_Info :: struct {
	type_key:        [^]u8,
	type_key_length: u32,
	name:            [^]u8,
	name_length:     u32,
	field_count:     u32,
}

Map_DB_System_Info :: struct {
	type_key:        [^]u8,
	type_key_length: u32,
	enabled:         bool,
	config_count:    u32,
}

// Map_DB_Terrain_Info is the read-back shape of the .bmap TERRAIN section (the
// authored heightfield carried in the runtime document).
Map_DB_Terrain_Info :: struct {
	cells:        u32,
	cell_size:    f32,
	height_scale: f32,
	origin:       [3]f32,
	samples:      u32, // (cells + 1)^2; 0 for a tiled section
	// tiled is true when the terrain lives in the paged TERRAIN_TILES section.
	// `samples` is 0 then: callers must use engine_mapdb_terrain_source instead
	// of materializing the whole field.
	tiled:        bool,
}

// Map_DB_Service_ABI is the engine-side mirror of
// Engine/src/Modules/BF_MapDB/Service.odin's Map_DB_Service. Field
// order, types, and sizes must stay in lockstep.
Map_DB_Service_ABI :: struct {
	instance:           rawptr,
	destroy:            proc(instance: rawptr),

	bake_gltf_to_file:  proc(gltf_path: string, bmap_path: string, map_name: string) -> Map_DB_Service_Result,
	load_bmap:          proc(bmap_path: string, map_name: string) -> Map_DB_Handle,
	release:            proc() -> Map_DB_Service_Result,
	stream_all:         proc() -> Map_DB_Service_Result,
	project_chunk_size: proc() -> f32, // chunk edge in world metres; 0 = unconfigured
	has_map:            proc() -> bool,
	save_bmap:          proc(bmap_path: string) -> Map_DB_Service_Result,
	current_bmap_path:  proc() -> string,

	// Document mutation (DP1). Entity identity is entity_index; add returns
	// the fresh index. Append-only so older vtable offsets stay valid.
	add_entity:            proc(desc: Map_DB_Entity_Desc) -> (Map_DB_Service_Result, u32),
	remove_entity:         proc(entity_index: u32) -> Map_DB_Service_Result,
	set_entity_transform:  proc(entity_index: u32, transform: Map_DB_Transform) -> Map_DB_Service_Result,
	set_entity_name:       proc(entity_index: u32, name: string) -> Map_DB_Service_Result,
	set_entity_parent:     proc(entity_index: u32, parent: u32, has_parent: bool) -> Map_DB_Service_Result,
	find_entity:           proc(name: string) -> (entity_index: u32, found: bool),

	// new_bmap replaces the current document with an empty untitled level.
	new_bmap:              proc() -> Map_DB_Service_Result,

	// Undo/redo support. `add_entity_at` recreates an entity with a stable
	// entity_index; remove_entity_captured keeps the removed subtree until the
	// caller restores or discards the token.
	get_entity:             proc(entity_index: u32, out: ^Map_DB_Entity_Info) -> Map_DB_Service_Result,
	add_entity_at:          proc(entity_index: u32, desc: Map_DB_Entity_Desc) -> Map_DB_Service_Result,
	remove_entity_captured: proc(entity_index: u32) -> (Map_DB_Service_Result, u64),
	restore_captured:       proc(token: u64) -> Map_DB_Service_Result,
	discard_captured:       proc(token: u64) -> Map_DB_Service_Result,

	// pick_ray selects the nearest mesh entity whose world position is within
	// reach of the ray. It is the CPU picking path DP-D6 describes.
	pick_ray: proc(
		origin: [3]f32,
		direction: [3]f32,
		max_distance: f32,
	) -> (entity_index: u32, found: bool),

	// Hierarchy reads (DP6). Both fill `out` with entity indices and return the
	// total count; when `capacity` is smaller, the rest is only counted.
	roots:    proc(out: [^]u32, capacity: u32) -> u32,
	children: proc(entity_index: u32, out: [^]u32, capacity: u32) -> u32,

	// revision moves on structural edits (load, new, add, remove, rename,
	// reparent). Transform-only edits do not move it, so a hierarchy view can
	// rebuild on this value without reacting to every gizmo tick.
	revision: proc() -> u64,

	// Authored terrain handoff (appended so older vtable offsets stay valid).
	// `heights` is (cells+1)^2 row-major world Y. set_terrain replaces the
	// document's heightfield (feeds the .bmap TERRAIN section on save); cells == 0
	// clears it. terrain_info/terrain_copy read it back after a load.
	set_terrain:   proc(cells: u32, cell_size, height_scale: f32, origin: [3]f32, heights: [^]f32) -> bool,
	terrain_info:  proc(out: ^Map_DB_Terrain_Info) -> bool,
	terrain_copy:  proc(heights: [^]f32, samples: u32) -> bool,
	// terrain_source fills a tiled-source descriptor backed by the loaded
	// document's paged TERRAIN_TILES section (section 11). The renderer pages
	// tiles from it instead of materializing the whole field. False when the map
	// has no tiled section. The descriptor's `user` handle stays valid until the
	// map is released; clear the renderer terrain before releasing the map.
	terrain_source: proc(out: ^Terrain_Source_Desc) -> bool,
	// terrain_materialize copies the whole terrain (flat or tiled) into
	// `heights`, which must hold (cells + 1)^2 samples. Tiled maps are sampled
	// at their finest mip; the editor uses this up to its materialize cap.
	terrain_materialize: proc(heights: [^]f32, samples: u32) -> bool,

	// Per-level post-processing/effects settings (the .bmap POST section).
	// post_settings returns false when the level has no authored override, in
	// which case callers fall back to the project's renderer settings.
	// set_post_settings stores an override; nil clears it.
	post_settings:     proc(out: ^Level_Post_Settings) -> bool,
	set_post_settings: proc(settings: ^Level_Post_Settings) -> bool,

	// build_terrain_tiles builds the document's tiled TERRAIN_TILES section (11)
	// by sampling `sample` over the grid, without ever materializing a flat field.
	// The mip layout comes from the project's tiled policy (base step, tile size,
	// format) coarsened to fit the sample budget. When `stream_path` is non-empty
	// the packed payload is written there and reads stream from it (bounded build
	// RAM); otherwise it is kept in the document. Clears any flat field and
	// replaces the previous tiled section. Returns false on a bad grid/callback.
	build_terrain_tiles: proc(
		cells: u32,
		cell_size, height_scale: f32,
		origin: [3]f32,
		sample: Terrain_Tile_Sample,
		user: rawptr,
		stream_path: string,
	) -> bool,

	// Asynchronous tiled generation. `begin` starts a worker that samples into
	// `stream_path` (built to a scratch file, bounded RAM) and reports progress;
	// it does not touch the document. `finish` (main thread) installs the finished
	// tiles into the document, or releases a failed/cancelled build. `cancel` asks
	// the worker to stop. Only one build may be in flight at a time.
	begin_terrain_tiles_build: proc(
		cells: u32,
		cell_size, height_scale: f32,
		origin: [3]f32,
		sample: Terrain_Tile_Sample,
		user: rawptr,
		stream_path: string,
	) -> bool,
	terrain_tiles_build_progress: proc(out: ^Terrain_Build_Progress) -> bool,
	finish_terrain_tiles_build:   proc() -> bool,
	cancel_terrain_tiles_build:   proc(),

	// Authored component/system authoring records (COMPONENTS / SYSTEMS sections).
	// Appended so older offsets stay valid.
	add_component: proc(
		entity_index: u32,
		type_key: string,
		instance_name: string,
		fields: [^]Component_Field_Value,
		field_count: u32,
	) -> Map_DB_Service_Result,
	set_component: proc(
		entity_index: u32,
		type_key: string,
		instance_name: string,
		fields: [^]Component_Field_Value,
		field_count: u32,
	) -> Map_DB_Service_Result,
	get_component: proc(
		entity_index: u32,
		type_key: string,
		instance_name: string,
		out_fields: [^]Component_Field_Value,
		capacity: u32,
		out_count: ^u32,
	) -> Map_DB_Service_Result,
	remove_component: proc(entity_index: u32, type_key: string, instance_name: string) -> Map_DB_Service_Result,
	component_count:  proc(entity_index: u32) -> u32,
	component_at:     proc(entity_index: u32, index: u32, out: ^Map_DB_Component_Info) -> Map_DB_Service_Result,
	set_entity_archetype: proc(entity_index: u32, archetype_key: string) -> Map_DB_Service_Result,
	get_entity_archetype: proc(entity_index: u32, out: ^Map_DB_String_Info) -> Map_DB_Service_Result,
	add_system_attachment: proc(
		entity_index: u32,
		system_key: string,
		enabled: bool,
		config: [^]Component_Field_Value,
		config_count: u32,
	) -> Map_DB_Service_Result,
	set_system_attachment: proc(
		entity_index: u32,
		system_key: string,
		enabled: bool,
		config: [^]Component_Field_Value,
		config_count: u32,
	) -> Map_DB_Service_Result,
	get_system_attachment: proc(
		entity_index: u32,
		system_key: string,
		out_enabled: ^bool,
		out_config: [^]Component_Field_Value,
		capacity: u32,
		out_count: ^u32,
	) -> Map_DB_Service_Result,
	set_system_attachment_enabled: proc(
		entity_index: u32,
		system_key: string,
		enabled: bool,
	) -> Map_DB_Service_Result,
	remove_system_attachment: proc(entity_index: u32, system_key: string) -> Map_DB_Service_Result,
	system_count:             proc(entity_index: u32) -> u32,
	system_at: proc(entity_index: u32, index: u32, out: ^Map_DB_System_Info) -> Map_DB_Service_Result,
}

// map_db_service resolves the BF_MapDB.Service handle from the
// engine's Service_Registry and returns a typed pointer into the
// vtable, or nil if the service isn't registered.
@(private)
map_db_service :: proc() -> ^Map_DB_Service_ABI {
	return service_abi(MAPDB_SERVICE_NAME, Map_DB_Service_ABI)
}

// engine_bake_bmap_from_gltf parses a GLTF / GLB on disk and writes a
// versioned .bmap next to it. `map_name` is stamped onto the
// document's metadata. The chunk_size used for Chunk_Membership is
// pulled from Project_Settings (the project's value is
// authoritative; document metadata is ignored). Returns .None on
// success; the caller should check `result.error` rather than
// relying on the message being empty.
engine_bake_bmap_from_gltf :: proc(gltf_path, bmap_path, map_name: string) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil {
		return Map_DB_Service_Result{
			error = .Service_Missing,
			message = "BF_MapDB.Service not registered (module not loaded?)",
		}
	}
	return svc.bake_gltf_to_file(gltf_path, bmap_path, map_name)
}

// engine_load_bmap parses the .bmap at `bmap_path` into the
// service's singleton document and initialises the runtime streamer
// against the active ECS world. Returns an opaque handle the
// caller can pass back to engine_release_map / engine_mapdb_stream_all.
//
// On success the handle is non-zero; on failure it's MAP_DB_HANDLE_INVALID.
// The current implementation eagerly streams every chunk (see the
// SDK contract in the comment block above MAPDB_SERVICE_NAME).
engine_load_bmap :: proc(bmap_path: string, map_name := "") -> Map_DB_Handle {
	svc := map_db_service()
	if svc == nil {
		log.warn("[SDK] engine_load_bmap: BF_MapDB.Service not registered")
		return MAP_DB_HANDLE_INVALID
	}
	handle := svc.load_bmap(bmap_path, map_name)
	if handle == MAP_DB_HANDLE_INVALID do return handle

	// When the spatial streaming controller is enabled it drives chunk
	// residency from the camera; eager streaming is only the fallback for
	// projects that turn streaming off.
	if !project_settings_get().spatial_settings.stream_enabled {
		if res := svc.stream_all(); res.error != .None {
			log.warnf("[SDK] engine_load_bmap: stream_all failed: %v (%s)",
				res.error, res.message)
		}
	}
	return handle
}

// engine_release_map frees the service's singleton document +
// streamer. Idempotent.
engine_release_map :: proc() -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.release()
}

// engine_mapdb_stream_all eagerly streams every chunk in the
// currently-loaded document. Use after engine_load_bmap if the
// eager default was disabled (future-proofing) or to re-stream
// after an unstream-all.
engine_mapdb_stream_all :: proc() -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.stream_all()
}

// engine_get_project_chunk_size returns the chunk edge in world
// metres (chunk_size cells x cell_size) that the engine
// authoritatively applies to every loaded or newly-baked map.
// Useful for diagnostics and for game code that wants to know what
// grid to align gameplay objects with; 0 means unconfigured.
engine_get_project_chunk_size :: proc() -> f32 {
	svc := map_db_service()
	if svc == nil do return 0
	return svc.project_chunk_size()
}

// engine_mapdb_has_map reports whether the service currently holds
// a loaded map.
engine_mapdb_has_map :: proc() -> bool {
	svc := map_db_service()
	if svc == nil do return false
	return svc.has_map()
}

// engine_save_bmap serializes the currently-loaded document back to disk.
// An empty `bmap_path` overwrites the file the map was loaded from; a
// non-empty path is a Save As and becomes the new recorded path. The write
// is atomic-ish (temp + rename), so a crash cannot truncate the level.
engine_save_bmap :: proc(bmap_path := "") -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.save_bmap(bmap_path)
}

// engine_current_bmap_path returns the path recorded when the map was loaded
// or last saved to. Borrowed; valid until the map is released or the service
// unloads. Empty when no map is loaded.
engine_current_bmap_path :: proc() -> string {
	svc := map_db_service()
	if svc == nil do return ""
	return svc.current_bmap_path()
}

// engine_mapdb_set_terrain replaces the loaded document's authored heightfield.
// The editor feeds this so the .bmap owns the height source. `heights` is
// (cells+1)^2 row-major world Y. cells == 0 clears the authored terrain (pass
// nil heights), so a deleted terrain also disappears from the .bmap.
engine_mapdb_set_terrain :: proc(
	cells: u32,
	cell_size, height_scale: f32,
	origin: [3]f32,
	heights: [^]f32,
) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_terrain == nil do return false
	return svc.set_terrain(cells, cell_size, height_scale, origin, heights)
}

// engine_mapdb_terrain_info reports the loaded document's authored terrain, or
// false when the map has none.
engine_mapdb_terrain_info :: proc(out: ^Map_DB_Terrain_Info) -> bool {
	svc := map_db_service()
	if svc == nil || svc.terrain_info == nil do return false
	return svc.terrain_info(out)
}

// engine_mapdb_terrain_copy copies up to `samples` terrain heights into
// `heights` (the caller sizes it from engine_mapdb_terrain_info).
engine_mapdb_terrain_copy :: proc(heights: [^]f32, samples: u32) -> bool {
	svc := map_db_service()
	if svc == nil || svc.terrain_copy == nil do return false
	return svc.terrain_copy(heights, samples)
}

// engine_mapdb_terrain_source fills a tiled terrain source descriptor for the
// loaded map, or returns false when the map's terrain is not tiled.
engine_mapdb_terrain_source :: proc(out: ^Terrain_Source_Desc) -> bool {
	svc := map_db_service()
	if svc == nil || svc.terrain_source == nil do return false
	return svc.terrain_source(out)
}

// engine_mapdb_build_terrain_tiles builds the loaded document's tiled TERRAIN_TILES
// section from a cell sampler (see Map_DB_Service_ABI.build_terrain_tiles). Use
// it to generate worlds too large to hold as a flat field: the editor samples
// the height source tile by tile and the packed result is paged by the renderer
// and written straight into the .bmap on save. Pass an empty `stream_path` to
// keep the payload in memory; a path streams it to/from that file instead.
engine_mapdb_build_terrain_tiles :: proc(
	cells: u32,
	cell_size, height_scale: f32,
	origin: [3]f32,
	sample: Terrain_Tile_Sample,
	user: rawptr,
	stream_path := "",
) -> bool {
	svc := map_db_service()
	if svc == nil || svc.build_terrain_tiles == nil {
		log.warn("[SDK] engine_mapdb_build_terrain_tiles: BF_MapDB.Service not registered")
		return false
	}
	return svc.build_terrain_tiles(cells, cell_size, height_scale, origin, sample, user, stream_path)
}

// engine_mapdb_begin_terrain_tiles_build starts a background tiled generation.
// `sample` runs on the worker thread (it must be thread-safe and is sampled with
// the caller's context re-established); keep `user` and any source it points at
// alive until engine_mapdb_finish_terrain_tiles_build returns. Returns false when
// another build is already in flight or the service is unavailable.
engine_mapdb_begin_terrain_tiles_build :: proc(
	cells: u32,
	cell_size, height_scale: f32,
	origin: [3]f32,
	sample: Terrain_Tile_Sample,
	user: rawptr,
	stream_path: string,
) -> bool {
	svc := map_db_service()
	if svc == nil || svc.begin_terrain_tiles_build == nil {
		log.warn("[SDK] engine_mapdb_begin_terrain_tiles_build: BF_MapDB.Service not registered")
		return false
	}
	return svc.begin_terrain_tiles_build(cells, cell_size, height_scale, origin, sample, user, stream_path)
}

// engine_mapdb_terrain_tiles_build_progress polls a running build.
engine_mapdb_terrain_tiles_build_progress :: proc(out: ^Terrain_Build_Progress) -> bool {
	svc := map_db_service()
	if svc == nil || svc.terrain_tiles_build_progress == nil do return false
	return svc.terrain_tiles_build_progress(out)
}

// engine_mapdb_finish_terrain_tiles_build joins a finished worker and installs its
// tiles into the loaded document (or releases a failed/cancelled build). Call from
// the main thread. Returns true when the terrain was installed.
engine_mapdb_finish_terrain_tiles_build :: proc() -> bool {
	svc := map_db_service()
	if svc == nil || svc.finish_terrain_tiles_build == nil do return false
	return svc.finish_terrain_tiles_build()
}

// engine_mapdb_cancel_terrain_tiles_build asks the running worker to stop.
engine_mapdb_cancel_terrain_tiles_build :: proc() {
	svc := map_db_service()
	if svc == nil || svc.cancel_terrain_tiles_build == nil do return
	svc.cancel_terrain_tiles_build()
}

// engine_mapdb_terrain_materialize copies the loaded terrain (flat or tiled)
// into `heights`, which must hold (cells + 1)^2 samples. Editor authoring uses
// this for tiled maps that fit the materialize cap; the runtime publishes the
// source instead.
engine_mapdb_terrain_materialize :: proc(heights: [^]f32, samples: u32) -> bool {
	svc := map_db_service()
	if svc == nil || svc.terrain_materialize == nil do return false
	return svc.terrain_materialize(heights, samples)
}

// engine_mapdb_post_settings reads the loaded document's per-level post
// settings. Returns false when the map has no authored override (use the
// project defaults instead).
engine_mapdb_post_settings :: proc(out: ^Level_Post_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.post_settings == nil do return false
	return svc.post_settings(out)
}

// engine_mapdb_set_post_settings stores the loaded document's per-level post
// settings. Passing nil clears the override so the level falls back to the
// project defaults.
engine_mapdb_set_post_settings :: proc(settings: ^Level_Post_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_post_settings == nil do return false
	return svc.set_post_settings(settings)
}

//* DOCUMENT MUTATION (DP1)
//
// Thin wrappers over the BF_MapDB mutation block. Entities are addressed by
// `entity_index` (stable per map), never by document slot. A successful add
// returns the new index; every other call returns a service result.

// engine_mapdb_add_entity appends a `.Node` entity to the loaded document.
// The name is cloned into the document; the caller's slice is only needed
// for this call. A missing map returns .Not_Loaded and index 0.
engine_mapdb_add_entity :: proc(desc: Map_DB_Entity_Desc) -> (Map_DB_Service_Result, u32) {
	svc := map_db_service()
	if svc == nil {
		return Map_DB_Service_Result{error = .Service_Missing, message = "BF_MapDB.Service not registered"}, 0
	}
	return svc.add_entity(desc)
}

// engine_mapdb_remove_entity removes an entity and its whole subtree.
engine_mapdb_remove_entity :: proc(entity_index: u32) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.remove_entity(entity_index)
}

// engine_mapdb_transform_of returns the entity's local transform with an
// identity rotation and scale when the record has none, so an edit cannot write
// a zero scale or quaternion.
engine_mapdb_transform_of :: proc(info: ^Map_DB_Entity_Info) -> Map_DB_Transform {
	if info == nil do return Map_DB_Transform{}
	if info.has_transform do return info.transform
	return Map_DB_Transform {
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
	}
}

// engine_mapdb_set_entity_transform replaces the local transform and
// recomputes the world matrix and chunk membership of the subtree.
engine_mapdb_set_entity_transform :: proc(
	entity_index: u32,
	transform: Map_DB_Transform,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_entity_transform(entity_index, transform)
}

// engine_mapdb_set_entity_name replaces the entity's display name.
engine_mapdb_set_entity_name :: proc(entity_index: u32, name: string) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_entity_name(entity_index, name)
}

// engine_mapdb_set_entity_parent reparents an entity. `has_parent == false`
// makes it a root. Cycles and self-parenting return .Invalid_Argument.
engine_mapdb_set_entity_parent :: proc(
	entity_index: u32,
	parent: u32,
	has_parent: bool,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_entity_parent(entity_index, parent, has_parent)
}

// engine_mapdb_find_entity resolves a display name to an entity_index. The
// first match wins.
engine_mapdb_find_entity :: proc(name: string) -> (u32, bool) {
	svc := map_db_service()
	if svc == nil do return 0, false
	return svc.find_entity(name)
}

// engine_mapdb_new_bmap releases the loaded map and creates an empty untitled
// document seeded from the project settings. The first save must be a Save As.
engine_mapdb_new_bmap :: proc() -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.new_bmap()
}

// engine_mapdb_get_entity reads one entity by its stable index. The name is
// borrowed from the document and valid until the next mutation.
engine_mapdb_get_entity :: proc(entity_index: u32, out: ^Map_DB_Entity_Info) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.get_entity(entity_index, out)
}

// engine_mapdb_add_entity_at recreates an entity with a caller-chosen index.
// Redo uses it so later commands keep addressing the same entity.
engine_mapdb_add_entity_at :: proc(entity_index: u32, desc: Map_DB_Entity_Desc) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.add_entity_at(entity_index, desc)
}

// engine_mapdb_remove_entity_captured removes a subtree and returns a token
// that restores it with the original entity indices.
engine_mapdb_remove_entity_captured :: proc(entity_index: u32) -> (Map_DB_Service_Result, u64) {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}, 0
	return svc.remove_entity_captured(entity_index)
}

engine_mapdb_restore_captured :: proc(token: u64) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.restore_captured(token)
}

engine_mapdb_discard_captured :: proc(token: u64) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.discard_captured(token)
}

// engine_mapdb_pick_ray selects the nearest mesh entity along a world-space
// ray. `direction` need not be normalized; `max_distance <= 0` means unbounded.
engine_mapdb_pick_ray :: proc(
	origin: [3]f32,
	direction: [3]f32,
	max_distance: f32 = 0,
) -> (entity_index: u32, found: bool) {
	svc := map_db_service()
	if svc == nil do return 0, false
	return svc.pick_ray(origin, direction, max_distance)
}

// engine_mapdb_roots writes the entity indices without a parent into `out` and
// returns how many exist. Pass `out = nil, capacity = 0` for the count.
engine_mapdb_roots :: proc(out: [^]u32, capacity: u32) -> u32 {
	svc := map_db_service()
	if svc == nil do return 0
	return svc.roots(out, capacity)
}

// engine_mapdb_children writes the child entity indices of `entity_index` in
// document order and returns how many there are.
engine_mapdb_children :: proc(entity_index: u32, out: [^]u32, capacity: u32) -> u32 {
	svc := map_db_service()
	if svc == nil do return 0
	return svc.children(entity_index, out, capacity)
}

// engine_mapdb_revision returns the document's structural revision. It moves on
// load/new/add/remove/rename/reparent, not on transform-only edits.
engine_mapdb_revision :: proc() -> u64 {
	svc := map_db_service()
	if svc == nil do return 0
	return svc.revision()
}

//* AUTHORED COMPONENTS / SYSTEM ATTACHMENTS (DP persistence)

@(private)
mapdb_field_ptr :: proc(values: []Component_Field_Value) -> [^]Component_Field_Value {
	if len(values) == 0 do return nil
	return raw_data(values)
}

engine_mapdb_add_component :: proc(
	entity_index: u32,
	type_key: string,
	instance_name := "",
	fields: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.add_component == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.add_component(entity_index, type_key, instance_name, mapdb_field_ptr(fields), u32(len(fields)))
}

engine_mapdb_set_component :: proc(
	entity_index: u32,
	type_key: string,
	instance_name := "",
	fields: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_component == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_component(entity_index, type_key, instance_name, mapdb_field_ptr(fields), u32(len(fields)))
}

engine_mapdb_get_component :: proc(
	entity_index: u32,
	type_key: string,
	instance_name: string,
	out_fields: []Component_Field_Value,
) -> (count: u32, result: Map_DB_Service_Result) {
	svc := map_db_service()
	if svc == nil || svc.get_component == nil do return 0, Map_DB_Service_Result{error = .Service_Missing}
	ptr: [^]Component_Field_Value
	if len(out_fields) > 0 do ptr = raw_data(out_fields)
	result = svc.get_component(entity_index, type_key, instance_name, ptr, u32(len(out_fields)), &count)
	return
}

engine_mapdb_remove_component :: proc(
	entity_index: u32,
	type_key: string,
	instance_name := "",
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.remove_component == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.remove_component(entity_index, type_key, instance_name)
}

engine_mapdb_component_count :: proc(entity_index: u32) -> u32 {
	svc := map_db_service()
	if svc == nil || svc.component_count == nil do return 0
	return svc.component_count(entity_index)
}

engine_mapdb_component_at :: proc(
	entity_index: u32,
	index: u32,
	out: ^Map_DB_Component_Info,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.component_at == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.component_at(entity_index, index, out)
}

engine_mapdb_set_entity_archetype :: proc(
	entity_index: u32,
	archetype_key: string,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_entity_archetype == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_entity_archetype(entity_index, archetype_key)
}

engine_mapdb_get_entity_archetype :: proc(
	entity_index: u32,
	out: ^Map_DB_String_Info,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.get_entity_archetype == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.get_entity_archetype(entity_index, out)
}

engine_mapdb_add_system_attachment :: proc(
	entity_index: u32,
	system_key: string,
	enabled := true,
	config: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.add_system_attachment == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.add_system_attachment(entity_index, system_key, enabled, mapdb_field_ptr(config), u32(len(config)))
}

engine_mapdb_set_system_attachment :: proc(
	entity_index: u32,
	system_key: string,
	enabled := true,
	config: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_system_attachment == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_system_attachment(entity_index, system_key, enabled, mapdb_field_ptr(config), u32(len(config)))
}

engine_mapdb_get_system_attachment :: proc(
	entity_index: u32,
	system_key: string,
	out_config: []Component_Field_Value,
) -> (count: u32, enabled: bool, result: Map_DB_Service_Result) {
	svc := map_db_service()
	if svc == nil || svc.get_system_attachment == nil do return 0, false, Map_DB_Service_Result{error = .Service_Missing}
	ptr: [^]Component_Field_Value
	if len(out_config) > 0 do ptr = raw_data(out_config)
	result = svc.get_system_attachment(entity_index, system_key, &enabled, ptr, u32(len(out_config)), &count)
	return
}

engine_mapdb_set_system_attachment_enabled :: proc(
	entity_index: u32,
	system_key: string,
	enabled: bool,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_system_attachment_enabled == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_system_attachment_enabled(entity_index, system_key, enabled)
}

engine_mapdb_remove_system_attachment :: proc(
	entity_index: u32,
	system_key: string,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.remove_system_attachment == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.remove_system_attachment(entity_index, system_key)
}

engine_mapdb_system_count :: proc(entity_index: u32) -> u32 {
	svc := map_db_service()
	if svc == nil || svc.system_count == nil do return 0
	return svc.system_count(entity_index)
}

engine_mapdb_system_at :: proc(
	entity_index: u32,
	index: u32,
	out: ^Map_DB_System_Info,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.system_at == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.system_at(entity_index, index, out)
}

//* GAME-SIDE SYSTEM REGISTRATION
//
// Game code (i.e. the application embedding the engine) registers systems
// here during Engine_App_Interface.on_init. Modules register theirs through
// their own `module_registration.add_system` path; the engine merges both
// sources during scheduler_build.
//
// Game code MUST go through this SDK and MUST NOT import any module
// package (BF_DAG, BF_ECS, Bifrost_Renderer, ...) directly. Module choice
// for "the scheduler", "the ECS World", etc. is the engine's decision;
// concrete services are still looked up by stable name by Core helpers
// (e.g. engine_get_ecs_world) rather than by the application importing
// BF_ECS.

@(private)
GLOBAL_GAME_SYSTEMS: [dynamic]System_Entry

// Game-side dependency edges between named systems. Resolved to
// System_Dependency (with numeric IDs) by scheduler_build.
Game_System_Dependency :: struct {
	before_name: string,
	after_name:  string,
}
@(private)
GLOBAL_GAME_DEPENDENCIES: [dynamic]Game_System_Dependency
@(private)
GLOBAL_GAME_REGISTRY_INITIALIZED: bool

@(private)
game_registry_init_if_needed :: proc() {
	if GLOBAL_GAME_REGISTRY_INITIALIZED do return
	GLOBAL_GAME_SYSTEMS = make([dynamic]System_Entry, context.allocator)
	GLOBAL_GAME_DEPENDENCIES = make(
		[dynamic]Game_System_Dependency,
		context.allocator,
	)
	GLOBAL_GAME_REGISTRY_INITIALIZED = true
}

// engine_register_system adds a system to the game-side registry. The
// engine merges this list into the Frame_DAG during scheduler_build.
//
// Returns false on duplicate name or nil callback. Game code is expected
// to register all systems during Engine_App_Interface.on_init; runtime
// registration (or recompilation of the DAG) is not supported in v1.
engine_register_system :: proc(
	name: string,
	execute: proc(rawptr),
	info: System_Info = {}, // defaults: stage=.Update, empty masks
) -> bool {
	game_registry_init_if_needed()
	if execute == nil do return false
	if len(name) == 0 do return false

	// Reject duplicate game names so we get a clean DAG.
	for s in GLOBAL_GAME_SYSTEMS {
		if s.name == name {
			log.warnf("[SDK] engine_register_system: duplicate name '%s'", name)
			return false
		}
	}

	entry := System_Entry {
		name     = name,
		callback = execute,
		info     = info,
		id       = System_ID(u32(len(GLOBAL_GAME_SYSTEMS)) + 1),
	}
	append(&GLOBAL_GAME_SYSTEMS, entry)
	return true
}

// engine_register_system_dependency adds an explicit before/after edge
// between two game-registered systems. The IDs come back from
// engine_register_system and are reassigned by the engine during the DAG
// build; the engine resolves them by name at build time so callers don't
// have to track the internal ID space.
//
// Module-side systems are not reachable from this entry point; modules
// expose their own dependency mechanism via System_Info masks.
engine_register_system_dependency :: proc(before_name, after_name: string) -> bool {
	game_registry_init_if_needed()
	dep := Game_System_Dependency{before_name = before_name, after_name = after_name}
	append(&GLOBAL_GAME_DEPENDENCIES, dep)
	return true
}

//* ECS
//
// entity_create / entity_destroy are owned by the BF_ECS module. Until
// that module is loaded these stubs warn and return nil so a missing
// dependency is obvious during development.
entity_create :: proc() -> rawptr {
	log.warn("[SDK] entity_create: BF_ECS not loaded.")
	return nil
}
entity_destroy :: proc(entity: rawptr) {
	_ = entity
	log.warn("[SDK] entity_destroy: BF_ECS not loaded.")
}

//* RENDERING
//
// Renderers register Submit / Present as DAG systems with stage
// .Render / .PostRender rather than going through these procs. These
// stubs remain so legacy code keeps linking; new code should register
// systems via engine_register_system instead.
renderer_begin_frame :: proc() {
	log.warn("[SDK] renderer_begin_frame: deprecated. Register a .PreRender system instead.")
}
renderer_end_frame :: proc() {
	log.warn("[SDK] renderer_end_frame: deprecated. Register a .PostRender system instead.")
}

//* AUDIO
audio_play :: proc(sound: rawptr) {
	_ = sound
	log.warn("[SDK] audio_play: audio module not loaded.")
}

//* PHYSICS
//
// BF_Box3D_Physics registers a service vtable under PHYSICS_SERVICE_NAME. Core
// mirrors that vtable (Physics_Service_ABI) because it cannot import the module.
// The host calls the engine_physics_* wrappers; a missing module is reported as
// Physics_Service_Error.Service_Missing instead of crashing.

PHYSICS_SERVICE_NAME :: "BF_Box3D_Physics.World"

Physics_Service_Error :: enum i32 {
	None             = 0,
	Service_Missing  = 1,
	Not_Initialized  = 2,
	Invalid_Argument = 3,
	Create_Failed    = 4,
}

Physics_Service_Result :: struct {
	error:   Physics_Service_Error,
	message: string,
}

// Physics_Heightfield_Handle identifies a static terrain height-field owned by
// the physics module. The value is stable across a rebuild.
Physics_Heightfield_Handle :: distinct u32
PHYSICS_HEIGHTFIELD_HANDLE_INVALID :: Physics_Heightfield_Handle(0)

// Physics_Body_Handle identifies a rigid body owned by the physics module. It is
// the Box3D body id encoded as a u64, so it survives crossing the module ABI.
Physics_Body_Handle :: distinct u64
PHYSICS_BODY_HANDLE_INVALID :: Physics_Body_Handle(0)

// Physics_Snapshot_Handle identifies a module-owned rewind snapshot of the
// physics world. Restore then destroy it; handles are invalid after destroy.
Physics_Snapshot_Handle :: distinct u64
PHYSICS_SNAPSHOT_HANDLE_INVALID :: Physics_Snapshot_Handle(0)

// Physics_Service_ABI mirrors BF_Box3D_Physics's Physics_Service. Field order,
// types and sizes must stay in lockstep (the module asserts the layout).
Physics_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	world_step: proc(time_step: f32, sub_steps: i32),

	// heights is (cells+1)^2 row-major absolute world Y samples; it is copied
	// before the height-field data is built, so the caller keeps ownership.
	heightfield_create: proc(
		origin: [3]f32,
		cell_size: f32,
		cells: u32,
		heights: [^]f32,
	) -> (Physics_Heightfield_Handle, Physics_Service_Result),

	// heightfield_create_base_delta sums the static bake and deformation layer so
	// physics sees `base + deltas`, matching terrain.heights.
	heightfield_create_base_delta: proc(
		origin: [3]f32,
		cell_size: f32,
		cells: u32,
		base: [^]f32,
		deltas: [^]f32,
	) -> (Physics_Heightfield_Handle, Physics_Service_Result),

	// heightfield_rebuild replaces the immutable Box3D field's heights in place and
	// keeps the same handle (used when a terrain revision moves the surface).
	heightfield_rebuild: proc(
		handle: Physics_Heightfield_Handle,
		heights: [^]f32,
	) -> Physics_Service_Result,

	heightfield_destroy: proc(handle: Physics_Heightfield_Handle) -> Physics_Service_Result,
	heightfield_raycast: proc(
		handle: Physics_Heightfield_Handle,
		origin: [3]f32,
		translation: [3]f32,
	) -> (hit_y: f32, hit: bool),

	// Bounds source and rigid-body entry points. These mirror the module's
	// physics_box_aabb / physics_sphere_aabb / physics_box_body_create /
	// physics_body_destroy / physics_body_aabb. Appended so older offsets stay
	// valid.
	box_aabb: proc(
		position: mth.Vec3,
		rotation: quaternion128,
		half_extents: mth.Vec3,
	) -> mth.AABB,
	sphere_aabb: proc(center: mth.Vec3, radius: f32) -> mth.AABB,
	box_body_create: proc(
		position: mth.Vec3,
		rotation: quaternion128,
		half_extents: mth.Vec3,
		is_dynamic: bool,
	) -> Physics_Body_Handle,
	body_destroy: proc(handle: Physics_Body_Handle) -> Physics_Service_Result,
	body_aabb: proc(handle: Physics_Body_Handle) -> (aabb: mth.AABB, ok: bool),

	// Deterministic fixed tick and rewind entry points. Appended so older
	// offsets stay valid.
	world_step_fixed: proc(time_step: f32, sub_steps: i32) -> u64,
	world_tick: proc() -> u64,
	body_get_transform: proc(
		handle: Physics_Body_Handle,
	) -> (position: mth.Vec3, rotation: quaternion128, ok: bool),
	body_set_transform: proc(
		handle: Physics_Body_Handle,
		position: mth.Vec3,
		rotation: quaternion128,
	) -> Physics_Service_Result,
	world_snapshot_capture: proc() -> (Physics_Snapshot_Handle, Physics_Service_Result),
	world_snapshot_restore: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result,
	world_snapshot_destroy: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result,
}

@(private)
physics_service :: proc() -> ^Physics_Service_ABI {
	return service_abi(PHYSICS_SERVICE_NAME, Physics_Service_ABI)
}

// engine_physics_world_step advances the Box3D world. A no-op when the module is
// not loaded, so gameplay systems can call it unconditionally.
engine_physics_world_step :: proc(time_step: f32, sub_steps: i32 = 4) {
	svc := physics_service()
	if svc == nil || svc.world_step == nil do return
	svc.world_step(time_step, sub_steps)
}

engine_physics_heightfield_create :: proc(
	origin: [3]f32,
	cell_size: f32,
	cells: u32,
	heights: [^]f32,
) -> (Physics_Heightfield_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.heightfield_create == nil {
		return PHYSICS_HEIGHTFIELD_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	return svc.heightfield_create(origin, cell_size, cells, heights)
}

engine_physics_heightfield_create_base_delta :: proc(
	origin: [3]f32,
	cell_size: f32,
	cells: u32,
	base: [^]f32,
	deltas: [^]f32,
) -> (Physics_Heightfield_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.heightfield_create_base_delta == nil {
		return PHYSICS_HEIGHTFIELD_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	return svc.heightfield_create_base_delta(origin, cell_size, cells, base, deltas)
}

engine_physics_heightfield_rebuild :: proc(
	handle: Physics_Heightfield_Handle,
	heights: [^]f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.heightfield_rebuild == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.heightfield_rebuild(handle, heights)
}

engine_physics_heightfield_destroy :: proc(handle: Physics_Heightfield_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.heightfield_destroy == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.heightfield_destroy(handle)
}

engine_physics_heightfield_raycast :: proc(
	handle: Physics_Heightfield_Handle,
	origin: [3]f32,
	translation: [3]f32,
) -> (hit_y: f32, hit: bool) {
	svc := physics_service()
	if svc == nil || svc.heightfield_raycast == nil do return 0, false
	return svc.heightfield_raycast(handle, origin, translation)
}

// engine_physics_box_aabb returns the AABB Box3D computes for a rotated box.
engine_physics_box_aabb :: proc(
	position: mth.Vec3,
	rotation: quaternion128,
	half_extents: mth.Vec3,
) -> mth.AABB {
	svc := physics_service()
	if svc == nil || svc.box_aabb == nil do return {}
	return svc.box_aabb(position, rotation, half_extents)
}

engine_physics_sphere_aabb :: proc(center: mth.Vec3, radius: f32) -> mth.AABB {
	svc := physics_service()
	if svc == nil || svc.sphere_aabb == nil do return {}
	return svc.sphere_aabb(center, radius)
}

// engine_physics_box_body_create creates a static or dynamic box body and returns
// its stable handle, or PHYSICS_BODY_HANDLE_INVALID when the module is missing.
engine_physics_box_body_create :: proc(
	position: mth.Vec3,
	rotation: quaternion128,
	half_extents: mth.Vec3,
	is_dynamic: bool,
) -> Physics_Body_Handle {
	svc := physics_service()
	if svc == nil || svc.box_body_create == nil do return PHYSICS_BODY_HANDLE_INVALID
	return svc.box_body_create(position, rotation, half_extents, is_dynamic)
}

engine_physics_body_destroy :: proc(handle: Physics_Body_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_destroy == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.body_destroy(handle)
}

engine_physics_body_aabb :: proc(handle: Physics_Body_Handle) -> (aabb: mth.AABB, ok: bool) {
	svc := physics_service()
	if svc == nil || svc.body_aabb == nil do return {}, false
	return svc.body_aabb(handle)
}

// engine_physics_world_step_fixed steps the deterministic fixed-tick physics
// world and returns its tick counter.
engine_physics_world_step_fixed :: proc(time_step: f32, sub_steps: i32 = 4) -> u64 {
	svc := physics_service()
	if svc == nil || svc.world_step_fixed == nil do return 0
	return svc.world_step_fixed(time_step, sub_steps)
}

engine_physics_world_tick :: proc() -> u64 {
	svc := physics_service()
	if svc == nil || svc.world_tick == nil do return 0
	return svc.world_tick()
}

engine_physics_body_get_transform :: proc(
	handle: Physics_Body_Handle,
) -> (position: mth.Vec3, rotation: quaternion128, ok: bool) {
	svc := physics_service()
	if svc == nil || svc.body_get_transform == nil do return {}, {}, false
	return svc.body_get_transform(handle)
}

engine_physics_body_set_transform :: proc(
	handle: Physics_Body_Handle,
	position: mth.Vec3,
	rotation: quaternion128,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_transform == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_set_transform(handle, position, rotation)
}

engine_physics_world_snapshot_capture :: proc() -> (Physics_Snapshot_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.world_snapshot_capture == nil {
		return PHYSICS_SNAPSHOT_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
		}
	}
	return svc.world_snapshot_capture()
}

engine_physics_world_snapshot_restore :: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.world_snapshot_restore == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.world_snapshot_restore(handle)
}

engine_physics_world_snapshot_destroy :: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.world_snapshot_destroy == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.world_snapshot_destroy(handle)
}

// physics_raycast is the legacy shape-less stub; use
// engine_physics_heightfield_raycast for a real query.
physics_raycast :: proc() -> bool {
	log.warn("[SDK] physics_raycast: use engine_physics_heightfield_raycast instead.")
	return false
}

//* SHARED TYPES
Asset_ID :: distinct u32 
ASSET_INVALID :: Asset_ID(0)
Scene_ID :: hm.Handle16

Asset_Ref :: struct {
	id: Asset_ID, 
	type: Asset_Type,
}

Asset_Type :: enum u8 {
	Unknown,
	Model,
	Mesh,
	Material,
	Texture,
	Shader,
	Skeleton,
	Animation,
	Particle,
	Audio,
	Physics_Shape,
	World,
}

Model_Asset :: struct {
	id: Asset_ID,
	meshes: []Asset_Ref,
	materials: []Asset_Ref,
	skeleton: Asset_Ref,
	bounds: mth.AABB,
	flags: Model_Flags,
}
Model_Flags :: bit_set[Model_Flag]
Model_Flag :: enum u8 {
	Static,
	Skinned,
	Morph,
	Instanced, //(arent they all instances ideally?)
}

//* ASSET DATABASE (SDK mirror)
//
// The authoritative database lives in engine memory (asset_db.odin) and is
// handed to components through CORE_LIB_INTERFACE_ASSET_DB. Game code talks
// to it through these helpers only; it never touches BF_GPU or BF_MapDB.

engine_asset_db :: proc() -> ^Asset_DB {
	return &GLOBAL_ASSET_DB
}

// engine_asset_request queues an asset for the renderer loader. Returns
// false when the id is not resident in the database.
engine_asset_request :: proc(id: Asset_ID) -> bool {
	return asset_request(&GLOBAL_ASSET_DB, id)
}

// engine_asset_state reports the payload lifecycle of an asset.
engine_asset_state :: proc(id: Asset_ID) -> Asset_Load_State {
	record := asset_get(&GLOBAL_ASSET_DB, id)
	if record == nil do return .Unloaded
	return record.state
}

// engine_asset_source returns the normalized source of an asset, or "".
engine_asset_source :: proc(id: Asset_ID) -> string {
	record := asset_get(&GLOBAL_ASSET_DB, id)
	if record == nil do return ""
	return record.source
}

//* RENDERER SERVICE (SDK mirror)
//
// BF_GPU registers "Renderer.Service" with camera creation/update, viewport,
// scene bounds, and stats. Applications never import BF_GPU or BF_ECS.
// Entity_Handle is the packed ECS entity id (i64); CORE does not depend on the
// ECS package.

RENDERER_SERVICE_NAME :: "Renderer.Service"

Entity_Handle :: distinct i64
ENTITY_HANDLE_INVALID :: Entity_Handle(-1)

Camera_Desc :: struct {
	position:     [3]f32,
	target:       [3]f32,
	up:           [3]f32,
	fov_y:        f32,
	aspect:       f32,
	near_plane:   f32,
	far_plane:    f32,
	ortho_height: f32,
	exposure:     f32,
	orthographic: bool,
	make_active:  bool,
	make_main:    bool,
}

// Light_Kind selects the Forward+ light class. Area lights are intentionally
// not exposed because they have no Forward+ representation yet.
Light_Kind :: enum u8 {
	Directional,
	Point,
	Spot,
}

// Light_Desc authors one light entity. `direction` is the world-space vector
// the light shines toward (ignored for point lights; zero means -Z). Cone
// angles are in radians, matching the glTF convention. A zero range means the
// renderer's default room-scale radius.
Light_Desc :: struct {
	kind:         Light_Kind,
	position:     [3]f32,
	direction:    [3]f32,
	color:        [3]f32,
	intensity:    f32,
	range:        f32,
	inner_cone:   f32,
	outer_cone:   f32,
	casts_shadow: bool,
}

Particle_Blend :: enum u8 {
	Additive,
	Alpha,
}

// Particle_Desc authors one emitter entity. `spread` is the half-angle of the
// emission cone around +Y in radians; `seed` makes the per-slot spawn sequence
// deterministic.
Particle_Desc :: struct {
	position:      [3]f32,
	seed:          u64,
	enabled:       bool,
	rate:          f32,
	lifetime:      f32,
	max_particles: u32,
	speed:         f32,
	spread:        f32,
	size:          f32,
	color:         [3]f32,
	gravity:       [3]f32,
	drag:          f32,
	atlas_index:   u32,
	blend:         Particle_Blend,
}

// Terrain_Stats is the streaming page-inspector snapshot: how many height pages
// are resident, the follow window's page extent, the resident chunk descriptor
// count and the bounded GPU height memory. The renderer fills it from its
// residency state so the editor can show what the streamer is doing without
// reaching into renderer internals.
Terrain_Stats :: struct {
	resident_pages:  u32,
	page_cap:        u32,
	window_pages_x:  u32,
	window_pages_z:  u32,
	// resident_chunks is the resident tile descriptor count in the current frame
	// slot; world_chunks is the total published tile count for the whole terrain.
	resident_chunks: u32,
	world_chunks:    u32,
	lod_count:       u32,
	page_bytes:      u64,
	resident_bytes:  u64,
}

Renderer_Stats :: struct {
	models:            u32,
	meshes:            u32,
	materials:         u32,
	textures:          u32,
	instances:         u32,
	visible_instances: u32,
	draw_calls:        u32,
	cameras:           u32,
	pending_assets:    u32,
	active_camera:     Entity_Handle,
	main_camera:       Entity_Handle,
	viewport_w:        f32,
	viewport_h:        f32,
	terrain:           Terrain_Stats,
}

// Debug_View selects the debug visualization. Debug passes only exist in
// debug builds; release builds keep the selection but compile the passes out.
Debug_View :: enum u8 {
	Off,
	Wireframe,
	Normals,
	Albedo,
	Metallic,
	Roughness,
	AmbientOcclusion,
	Depth,
	HiZ,
	Overdraw,
	LightComplexity,
	ChunkBounds,
	LOD,
	ShadowMap,
	Meshlet,
	Bloom,
	Custom,
	// Unlit shows albedo only, without lighting, for a neutral look-dev view.
	// Appended after Custom so the existing ordinals (and the shader constants
	// that mirror them) never shift.
	Unlit,
	// CullingBounds draws the culling frustum and each instance's world AABB,
	// coloured by the frustum test. Terrain chunks show the actual draw decision:
	// grey = not submitted (frustum/view culled), red = Hi-Z rejected, blue = drawn.
	// Can be frozen so the camera can move around the captured frustum / culled set;
	// freezing pins the cull camera and Hi-Z result too.
	CullingBounds,
	// Splatmap overlays the active splat layer (highlighted) and the other layers
	// as greyscale shades over the lit terrain.
	Splatmap,
}

Renderer_Debug_Settings :: struct {
	view: Debug_View,
}

// Exposure_Mode selects how the post chain derives its exposure multiplier.
// Environment is the calibrated value baked with the environment cubemaps;
// Manual uses an explicit EV100; Auto uses the histogram auto-exposure pass.
Exposure_Mode :: enum u8 {
	Environment,
	Manual,
	Auto,
}

// Tonemap_Mode selects the display transform the composite applies.
Tonemap_Mode :: enum u8 {
	Aces,
	Reinhard,
	Neutral,
}

// Anti_Aliasing_Mode selects the anti-aliasing path. Off, Fxaa, Smaa and
// SmaaDepth are post-chain stages over the single-sample HDR target;
// Msaa2x/Msaa4x multisample the geometry-pass HDR target and are resolved
// before the post chain. Smaa is a spatial pass, so it shares the
// single-sample pipeline with Fxaa and switching between them never rebuilds
// geometry state. SmaaDepth is the same SMAA 1x algorithm with scene-depth
// discontinuities folded into edge detection, so silhouettes between
// similar-coloured surfaces are anti-aliased too. TAA is not implemented.
Anti_Aliasing_Mode :: enum u8 {
	Off,
	Fxaa,
	Msaa2x,
	Msaa4x,
	Smaa,
	SmaaDepth,
	Cmaa2,
}

// Ambient_Occlusion_Mode selects the post-chain AO source. SSAO is the legacy
// half-res hemisphere kernel; GTAO is the horizon-based pass with an
// edge-aware denoise. Off leaves the AO target untouched.
Ambient_Occlusion_Mode :: enum u8 {
	Off,
	SSAO,
	GTAO,
}

// Renderer_Post_Settings is the post-processing chain configuration. The
// renderer mirrors it into GPU_Runtime_Settings.post and exposes it through
// the renderer service so applications and editor panels can toggle stages at
// runtime.
Renderer_Post_Settings :: struct {
	exposure_mode:  Exposure_Mode,
	exposure_ev:    f32,
	tonemap:        Tonemap_Mode,
	bloom:          bool,
	bloom_strength: f32,
	ao_mode:        Ambient_Occlusion_Mode,
	// World-space horizon radius in metres.
	ao_radius:      f32,
	// Occlusion strength multiplier (1 = the horizon integral untouched).
	ao_intensity:   f32,
	// Exponent applied to the visibility before intensity; >1 darkens creases.
	ao_power:       f32,
	// GTAO cost knobs. Slices are the azimuth directions per pixel; steps
	// are the samples marched toward each horizon.
	gtao_slices:    u32,
	gtao_steps:     u32,
	aa:             Anti_Aliasing_Mode,
	// CMAA2 only: the extra-sharpness preset (less blur, crisper text and
	// shape edges at the cost of less AA coverage). Runtime togglable.
	cmaa2_extra_sharpness: bool,
	// CMAA2 only: add depth-discontinuity edges so silhouettes between
	// similar-coloured surfaces get anti-aliased too. Off by default.
	cmaa2_geometry_edges: bool,
	// CMAA2 depth-edge threshold: relative depth jump that counts as a
	// silhouette (lower = more edges, more halo risk).
	cmaa2_geometry_threshold: f32,
	// CMAA2 colour-edge threshold: the algorithm's main quality lever. Lower
	// blends more edges (stronger AA); higher leaves more aliasing.
	cmaa2_edge_threshold: f32,

	// --- HEIGHT FOG / AERIAL PERSPECTIVE (Stage 21) ---
	// Analytic exponential height fog integrated along the view ray in the
	// composite. Density 0 is a byte-identical no-op.
	fog_density:      f32,
	fog_falloff:      f32,
	fog_base_height:  f32,
	fog_start:        f32,
	fog_max_distance: f32,
	fog_color:        [3]f32,
	fog_sun_scatter:  f32,
	fog_anisotropy:   f32,

	// --- COLOR GRADING / CAMERA LOOK ---
	// Display-referred grade applied after tonemapping. Neutral values leave
	// the image byte-identical: saturation 1, contrast 1, brightness 0, gamma 1,
	// tint {1, 1, 1}, vignette intensity 0.
	color_saturation: f32,
	color_contrast:   f32,
	color_brightness: f32,
	color_gamma:      f32,
	color_tint:       [3]f32,
	vignette_intensity: f32,
	vignette_radius:    f32,
}

// Level_Post_Settings is the per-level/map post look: exposure, tonemap, bloom,
// AO look, height fog, colour grading and vignette. User-facing graphics
// choices (AA/CMAA2 and GTAO quality/cost) live on Graphics_Settings and are
// never serialized into .bmap or .blevel.
Level_Post_Settings :: struct {
	exposure_mode:  Exposure_Mode,
	exposure_ev:    f32,
	tonemap:        Tonemap_Mode,
	bloom:          bool,
	bloom_strength: f32,
	ao_mode:        Ambient_Occlusion_Mode,
	ao_radius:      f32,
	ao_intensity:   f32,
	ao_power:       f32,

	fog_density:      f32,
	fog_falloff:      f32,
	fog_base_height:  f32,
	fog_start:        f32,
	fog_max_distance: f32,
	fog_color:        [3]f32,
	fog_sun_scatter:  f32,
	fog_anisotropy:   f32,

	color_saturation:   f32,
	color_contrast:     f32,
	color_brightness:   f32,
	color_gamma:        f32,
	color_tint:         [3]f32,
	vignette_intensity: f32,
	vignette_radius:    f32,
}

// level_post_settings_from_renderer extracts the level-owned fields from a full
// runtime post configuration.
level_post_settings_from_renderer :: proc(settings: Renderer_Post_Settings) -> Level_Post_Settings {
	return Level_Post_Settings {
		exposure_mode      = settings.exposure_mode,
		exposure_ev        = settings.exposure_ev,
		tonemap            = settings.tonemap,
		bloom              = settings.bloom,
		bloom_strength     = settings.bloom_strength,
		ao_mode            = settings.ao_mode,
		ao_radius          = settings.ao_radius,
		ao_intensity       = settings.ao_intensity,
		ao_power           = settings.ao_power,
		fog_density        = settings.fog_density,
		fog_falloff        = settings.fog_falloff,
		fog_base_height    = settings.fog_base_height,
		fog_start          = settings.fog_start,
		fog_max_distance   = settings.fog_max_distance,
		fog_color          = settings.fog_color,
		fog_sun_scatter    = settings.fog_sun_scatter,
		fog_anisotropy     = settings.fog_anisotropy,
		color_saturation   = settings.color_saturation,
		color_contrast     = settings.color_contrast,
		color_brightness   = settings.color_brightness,
		color_gamma        = settings.color_gamma,
		color_tint         = settings.color_tint,
		vignette_intensity = settings.vignette_intensity,
		vignette_radius    = settings.vignette_radius,
	}
}

// level_post_settings_from_settings extracts the per-level post defaults from a
// project's Renderer_Settings.
level_post_settings_from_settings :: proc(r: Renderer_Settings) -> Level_Post_Settings {
	return Level_Post_Settings {
		exposure_mode      = r.exposure_mode,
		exposure_ev        = r.exposure_ev,
		tonemap            = r.tonemap,
		bloom              = r.bloom,
		bloom_strength     = r.bloom_strength,
		ao_mode            = r.ao_mode,
		ao_radius          = r.ao_radius,
		ao_intensity       = r.ao_intensity,
		ao_power           = r.ao_power,
		fog_density        = r.fog_density,
		fog_falloff        = r.fog_falloff,
		fog_base_height    = r.fog_base_height,
		fog_start          = r.fog_start,
		fog_max_distance   = r.fog_max_distance,
		fog_color          = r.fog_color,
		fog_sun_scatter    = r.fog_sun_scatter,
		fog_anisotropy     = r.fog_anisotropy,
		color_saturation   = r.color_saturation,
		color_contrast     = r.color_contrast,
		color_brightness   = r.color_brightness,
		color_gamma        = r.color_gamma,
		color_tint         = r.color_tint,
		vignette_intensity = r.vignette_intensity,
		vignette_radius    = r.vignette_radius,
	}
}

// renderer_post_settings_apply_level overlays a level's post look onto a base
// runtime configuration, preserving user-facing graphics fields such as AA,
// CMAA2 and the GTAO quality budget.
renderer_post_settings_apply_level :: proc(
	base: Renderer_Post_Settings,
	level: Level_Post_Settings,
) -> Renderer_Post_Settings {
	out := base
	out.exposure_mode      = level.exposure_mode
	out.exposure_ev        = level.exposure_ev
	out.tonemap            = level.tonemap
	out.bloom              = level.bloom
	out.bloom_strength     = level.bloom_strength
	out.ao_mode            = level.ao_mode
	out.ao_radius          = level.ao_radius
	out.ao_intensity       = level.ao_intensity
	out.ao_power           = level.ao_power
	out.fog_density        = level.fog_density
	out.fog_falloff        = level.fog_falloff
	out.fog_base_height    = level.fog_base_height
	out.fog_start          = level.fog_start
	out.fog_max_distance   = level.fog_max_distance
	out.fog_color          = level.fog_color
	out.fog_sun_scatter    = level.fog_sun_scatter
	out.fog_anisotropy     = level.fog_anisotropy
	out.color_saturation   = level.color_saturation
	out.color_contrast     = level.color_contrast
	out.color_brightness   = level.color_brightness
	out.color_gamma        = level.color_gamma
	out.color_tint         = level.color_tint
	out.vignette_intensity = level.vignette_intensity
	out.vignette_radius    = level.vignette_radius
	return out
}

// renderer_post_settings_from_settings extracts the post chain configuration
// from a project's Renderer_Settings, which holds it as defaults for levels
// without an authored post section.
renderer_post_settings_from_settings :: proc(r: Renderer_Settings) -> Renderer_Post_Settings {
	return Renderer_Post_Settings {
		exposure_mode  = r.exposure_mode,
		exposure_ev    = r.exposure_ev,
		tonemap        = r.tonemap,
		bloom          = r.bloom,
		bloom_strength = r.bloom_strength,
		ao_mode        = r.ao_mode,
		ao_radius      = r.ao_radius,
		ao_intensity   = r.ao_intensity,
		ao_power       = r.ao_power,
		gtao_slices    = r.gtao_slices,
		gtao_steps     = r.gtao_steps,
		aa             = r.aa,
		cmaa2_extra_sharpness = r.cmaa2_extra_sharpness,
		cmaa2_geometry_edges = r.cmaa2_geometry_edges,
		cmaa2_geometry_threshold = r.cmaa2_geometry_threshold,
		cmaa2_edge_threshold = r.cmaa2_edge_threshold,
		fog_density      = r.fog_density,
		fog_falloff      = r.fog_falloff,
		fog_base_height  = r.fog_base_height,
		fog_start        = r.fog_start,
		fog_max_distance = r.fog_max_distance,
		fog_color        = r.fog_color,
		fog_sun_scatter  = r.fog_sun_scatter,
		fog_anisotropy   = r.fog_anisotropy,
		color_saturation = r.color_saturation,
		color_contrast   = r.color_contrast,
		color_brightness = r.color_brightness,
		color_gamma      = r.color_gamma,
		color_tint       = r.color_tint,
		vignette_intensity = r.vignette_intensity,
		vignette_radius    = r.vignette_radius,
	}
}

// LEVEL_POST_SETTINGS_SERIALIZED_SIZE is the fixed little-endian record used by
// the .bmap POST section and the .blevel sidecar. Encoding is explicit so the
// layout is independent of struct padding and enum widths.
LEVEL_POST_SETTINGS_SERIALIZED_SIZE :: 100
// LEVEL_POST_SETTINGS_LEGACY_SIZE is the pre-split record (119 bytes), which
// interleaved user graphics fields (AA/CMAA2/GTAO quality) with the level look.
// Decoding accepts it so maps saved by older builds still load; encoding always
// writes the split 100-byte layout.
LEVEL_POST_SETTINGS_LEGACY_SIZE :: 119

@(private)
post_codec_w_u8 :: proc(out: []u8, pos: ^int, v: u8) {
	out[pos^] = v
	pos^ += 1
}

@(private)
post_codec_w_u32 :: proc(out: []u8, pos: ^int, v: u32) {
	out[pos^ + 0] = u8( v        & 0xFF)
	out[pos^ + 1] = u8((v >>  8) & 0xFF)
	out[pos^ + 2] = u8((v >> 16) & 0xFF)
	out[pos^ + 3] = u8((v >> 24) & 0xFF)
	pos^ += 4
}

@(private)
post_codec_w_f32 :: proc(out: []u8, pos: ^int, v: f32) {
	post_codec_w_u32(out, pos, transmute(u32)v)
}

@(private)
post_codec_r_u8 :: proc(data: []u8, pos: ^int) -> u8 {
	v := data[pos^]
	pos^ += 1
	return v
}

@(private)
post_codec_r_u32 :: proc(data: []u8, pos: ^int) -> u32 {
	v := u32(data[pos^ + 0]) |
	     (u32(data[pos^ + 1]) << 8) |
	     (u32(data[pos^ + 2]) << 16) |
	     (u32(data[pos^ + 3]) << 24)
	pos^ += 4
	return v
}

@(private)
post_codec_r_f32 :: proc(data: []u8, pos: ^int) -> f32 {
	return transmute(f32)post_codec_r_u32(data, pos)
}

level_post_settings_encode :: proc(settings: Level_Post_Settings) -> [LEVEL_POST_SETTINGS_SERIALIZED_SIZE]u8 {
	out: [LEVEL_POST_SETTINGS_SERIALIZED_SIZE]u8
	pos := 0
	post_codec_w_u8(out[:], &pos, u8(settings.exposure_mode))
	post_codec_w_f32(out[:], &pos, settings.exposure_ev)
	post_codec_w_u8(out[:], &pos, u8(settings.tonemap))
	post_codec_w_u8(out[:], &pos, settings.bloom ? 1 : 0)
	post_codec_w_f32(out[:], &pos, settings.bloom_strength)
	post_codec_w_u8(out[:], &pos, u8(settings.ao_mode))
	post_codec_w_f32(out[:], &pos, settings.ao_radius)
	post_codec_w_f32(out[:], &pos, settings.ao_intensity)
	post_codec_w_f32(out[:], &pos, settings.ao_power)
	post_codec_w_f32(out[:], &pos, settings.fog_density)
	post_codec_w_f32(out[:], &pos, settings.fog_falloff)
	post_codec_w_f32(out[:], &pos, settings.fog_base_height)
	post_codec_w_f32(out[:], &pos, settings.fog_start)
	post_codec_w_f32(out[:], &pos, settings.fog_max_distance)
	for c in settings.fog_color do post_codec_w_f32(out[:], &pos, c)
	post_codec_w_f32(out[:], &pos, settings.fog_sun_scatter)
	post_codec_w_f32(out[:], &pos, settings.fog_anisotropy)
	post_codec_w_f32(out[:], &pos, settings.color_saturation)
	post_codec_w_f32(out[:], &pos, settings.color_contrast)
	post_codec_w_f32(out[:], &pos, settings.color_brightness)
	post_codec_w_f32(out[:], &pos, settings.color_gamma)
	for c in settings.color_tint do post_codec_w_f32(out[:], &pos, c)
	post_codec_w_f32(out[:], &pos, settings.vignette_intensity)
	post_codec_w_f32(out[:], &pos, settings.vignette_radius)
	return out
}

level_post_settings_decode :: proc(data: []u8) -> (settings: Level_Post_Settings, ok: bool) {
	legacy := len(data) >= LEVEL_POST_SETTINGS_LEGACY_SIZE
	if !legacy && len(data) < LEVEL_POST_SETTINGS_SERIALIZED_SIZE do return {}, false
	pos := 0
	settings.exposure_mode = Exposure_Mode(post_codec_r_u8(data, &pos))
	settings.exposure_ev = post_codec_r_f32(data, &pos)
	settings.tonemap = Tonemap_Mode(post_codec_r_u8(data, &pos))
	settings.bloom = post_codec_r_u8(data, &pos) != 0
	settings.bloom_strength = post_codec_r_f32(data, &pos)
	settings.ao_mode = Ambient_Occlusion_Mode(post_codec_r_u8(data, &pos))
	settings.ao_radius = post_codec_r_f32(data, &pos)
	settings.ao_intensity = post_codec_r_f32(data, &pos)
	settings.ao_power = post_codec_r_f32(data, &pos)
	if legacy {
		// Skip the old graphics fields: gtao_slices/steps (8) + aa (1) +
		// cmaa2 sharpness/geometry (2) + cmaa2 thresholds (8).
		pos += 19
	}
	settings.fog_density = post_codec_r_f32(data, &pos)
	settings.fog_falloff = post_codec_r_f32(data, &pos)
	settings.fog_base_height = post_codec_r_f32(data, &pos)
	settings.fog_start = post_codec_r_f32(data, &pos)
	settings.fog_max_distance = post_codec_r_f32(data, &pos)
	for i in 0 ..< len(settings.fog_color) do settings.fog_color[i] = post_codec_r_f32(data, &pos)
	settings.fog_sun_scatter = post_codec_r_f32(data, &pos)
	settings.fog_anisotropy = post_codec_r_f32(data, &pos)
	settings.color_saturation = post_codec_r_f32(data, &pos)
	settings.color_contrast = post_codec_r_f32(data, &pos)
	settings.color_brightness = post_codec_r_f32(data, &pos)
	settings.color_gamma = post_codec_r_f32(data, &pos)
	for i in 0 ..< len(settings.color_tint) do settings.color_tint[i] = post_codec_r_f32(data, &pos)
	settings.vignette_intensity = post_codec_r_f32(data, &pos)
	settings.vignette_radius = post_codec_r_f32(data, &pos)
	return settings, true
}

// Vsync_Mode selects the swapchain present mode. Changing it recreates the
// swapchain (a rare, user-driven event), so a graphics menu can apply it
// immediately.
Vsync_Mode :: enum u8 {
	Off,     // IMMEDIATE - tears, lowest latency
	Mailbox, // MAILBOX   - vsync without a queue backlog
	Fifo,    // FIFO      - hard vsync, always available
}

// Upscaling_Mode is the user-facing temporal/spatial upscaler selection. Only
// Off is implemented; Fsr1 and Dlss are reserved so a menu can show the
// intended options without silently changing rendering.
Upscaling_Mode :: enum u8 {
	Off,
	Fsr1,
	Dlss,
}

// Shadow_Quality is the menu-friendly shadow preset. It maps onto the PCF tap
// count the shader implements: Off = no shadow term, Low = 1 tap, Medium = 4,
// High = 9. Use graphics_settings_set_shadow_quality / _shadow_quality.
Shadow_Quality :: enum u8 {
	Off,
	Low,
	Medium,
	High,
}

// Terrain_Quality is the menu-friendly terrain presets. Inherit (the zero value)
// uses the authored mesh LOD distance and skips the runtime distance cull, so a
// zero-initialized settings struct never hides the terrain. Off is a debug hide
// (the mesh stays resident but draws nothing), not a preset a menu should offer.
// The presets define LOD0 in chunk units and the view distance in chunks; use
// graphics_settings_set_terrain_quality / _terrain_quality.
Terrain_Quality :: enum u8 {
	Inherit,
	Off,
	Low,
	Medium,
	High,
	Custom,
}

// TERRAIN_QUALITY_DEFAULT_CHUNK_EDGE is the fallback chunk edge (metres) used
// when a caller applies a preset without knowing the authored chunk edge. A
// real renderer applies with the mesh's `chunk_edge`, so this only matters for
// settings menus that predate a loaded terrain.
TERRAIN_QUALITY_DEFAULT_CHUNK_EDGE :: f32(64.0)

// Graphics_Settings is the user-facing graphics configuration: the knobs a
// game's options menu exposes. The renderer mirrors it into
// GPU_Runtime_Settings and applies it through the renderer service. Fields
// that need a renderer restart say so in their comment.
Graphics_Settings :: struct {
	// --- PRESENTATION ---
	// Internal render resolution as a fraction of the swapchain extent
	// (0.25 .. 1.0). The composite upscales to the full swapchain size.
	resolution_scale:     f32,
	vsync_mode:           Vsync_Mode,
	// Frame-rate cap in frames per second; 0 = uncapped. Applied after present
	// so it also caps a vsync-off frame.
	frame_limit:          u32,

	// --- ANTI-ALIASING / UPSCALING ---
	aa:                   Anti_Aliasing_Mode,
	// CMAA2 only: extra-sharpness preset (less AA, crisper shapes/text).
	cmaa2_extra_sharpness: bool,
	// CMAA2 only: depth-discontinuity edges for silhouette AA.
	cmaa2_geometry_edges: bool,
	// CMAA2 depth-edge relative threshold.
	cmaa2_geometry_threshold: f32,
	// CMAA2 colour-edge threshold (lower = stronger AA).
	cmaa2_edge_threshold: f32,
	// Only .Off is implemented today; other values are rejected with a warning.
	upscaling:            Upscaling_Mode,

	// --- GEOMETRY ---
	lod_bias:             f32,
	lod_count:            u32,
	depth_prepass:        bool,
	// Normal-variance specular anti-aliasing (recommended on).
	specular_antialiasing: bool,

	// --- SHADOWS ---
	// Directional shadow PCF taps: 0 (off), 1, 4 or 9. Use the Shadow_Quality
	// preset helpers for a menu-friendly Off/Low/Medium/High choice.
	shadow_pcf_taps:      u32,
	static_shadow_cache:  bool,
	// Far view depth covered by the cascade chain.
	shadow_max_distance:  f32,
	// Apparent sun angular diameter in degrees; PCSS derives its penumbra
	// from this and the receiver/blocker depth difference.
	shadow_light_angular_deg: f32,
	// Artistic multiplier on the sun's angular size (1 = physical).
	shadow_softness:      f32,
	// Fraction of each cascade's depth range dithered between cascades.
	shadow_blend_band:    f32,

	// --- POST QUALITY ---
	// GTAO cost knobs only. The AO look, exposure, tonemap, bloom, fog and
	// colour grading are per-level post settings (Level_Post_Settings).
	gtao_slices:          u32,
	gtao_steps:           u32,

	// --- PARTICLES ---
	particles_enabled:    bool,
	// Total live instances across both blend buckets, per frame.
	particle_budget:      u32,
	// 0 = 50% of the authored per-emitter cap, 1 = 75%, 2 = 100%.
	particle_quality:     u32,

	// --- CULLING (applied live) ---
	hiz_occlusion:        bool,
	frustum_culling:      bool,
	cone_culling:         bool,
	morton_clustering:    bool,
	light_tiles:          bool,

	// --- STARTUP-ONLY (renderer restart required) ---
	async_compute_cull:   bool,

	// --- READ-ONLY DISPLAY ---
	// 0 = descriptor sets, 1 = VK_EXT_descriptor_buffer. Informational only.
	descriptor_backend:   u32,

	// --- TERRAIN (applied live) ---
	// Terrain draw distance in metres. The renderer's clipmap keeps level 0 (the
	// near field) always and drops coarser levels whose ring starts beyond this
	// distance; 0 disables the distance cull. The terrain view distance is the
	// single view-distance authority: fog and shadow distance derive from it too.
	terrain_quality:      Terrain_Quality,
	terrain_view_distance: f32,
	// Mesh detail: the effective quadtree subdivide ratio. Below
	// TERRAIN_LOD_SUBDIVIDE_REFERENCE the renderer coarsens the near mesh by whole
	// LOD levels (uniform triangle reduction), so lowering this visibly drops the
	// triangle count close to the camera. See Core.Renderer_Settings.
	terrain_lod_subdivide: f32,
	// Terrain LOD level bias derived from the quality preset: 0 at High, -1 at
	// Medium, -2 at Low. The renderer scales the subdivide ratio by
	// 2^terrain_lod_bias before deriving the near LOD level, so a negative bias
	// coarsens the mesh uniformly at every distance.
	terrain_lod_bias:       f32,
	// Max render-chunk world size, in cells (0 = auto). CDLOD emits one 32x32-quad
	// chunk per leaf; a leaf's world side is 32<<level cells, so coarse far leaves
	// straddle the frustum and draw geometry off-screen. Capping the leaf level
	// bounds that straddle overdraw (smaller chunks) at the cost of finer far
	// tessellation. Auto keeps it near the 256 m edge while fitting the chunk budget.
	terrain_chunk_cells:    f32,
}

// graphics_settings_vsync_enabled reports whether vertical sync is on.
graphics_settings_vsync_enabled :: #force_inline proc(settings: ^Graphics_Settings) -> bool {
	return settings != nil && settings.vsync_mode != .Off
}

// graphics_settings_set_vsync is the on/off toggle a settings menu wants. On
// maps to Mailbox (vsync without a queue backlog); Off maps to immediate
// present. A menu that offers the richer choice can set `vsync_mode` directly.
graphics_settings_set_vsync :: proc(settings: ^Graphics_Settings, enabled: bool) {
	if settings == nil do return
	settings.vsync_mode = enabled ? .Mailbox : .Off
}

// graphics_settings_shadow_quality maps the tap count back to a preset.
graphics_settings_shadow_quality :: #force_inline proc(settings: ^Graphics_Settings) -> Shadow_Quality {
	if settings == nil do return .Off
	switch settings.shadow_pcf_taps {
	case 0:  return .Off
	case 1:  return .Low
	case 4:  return .Medium
	case:   return .High
	}
}

// graphics_settings_set_shadow_quality maps a preset to the shader's tap count.
graphics_settings_set_shadow_quality :: proc(settings: ^Graphics_Settings, quality: Shadow_Quality) {
	if settings == nil do return
	switch quality {
	case .Off:    settings.shadow_pcf_taps = 0
	case .Low:    settings.shadow_pcf_taps = 1
	case .Medium: settings.shadow_pcf_taps = 4
	case .High:   settings.shadow_pcf_taps = 9
	}
}

// graphics_settings_terrain_quality returns the stored terrain preset. A menu
// that lets the player edit the raw fields should switch the preset to .Custom
// when it does so.
graphics_settings_terrain_quality :: #force_inline proc(settings: ^Graphics_Settings) -> Terrain_Quality {
	if settings == nil do return .Off
	return settings.terrain_quality
}

// graphics_settings_terrain_lod_bias maps a terrain preset to the LOD level bias
// applied on top of the authored mesh detail: High 0, Medium -1, Low -2.
// Inherit and Off are neutral; Custom lets a caller keep its own bias.
graphics_settings_terrain_lod_bias :: #force_inline proc(quality: Terrain_Quality) -> f32 {
	switch quality {
	case .Low:    return -2
	case .Medium: return -1
	case .High:   return 0
	case .Inherit, .Off, .Custom:
	}
	return 0
}

// TERRAIN_LOD_SUBDIVIDE_REFERENCE is the effective subdivide ratio at which the
// near field renders at the full authored resolution. Lower effective ratios
// (the mesh detail slider below this, or a negative preset bias) coarsen the near
// mesh by whole LOD levels.
TERRAIN_LOD_SUBDIVIDE_REFERENCE :: f32(0.5)

// terrain_lod_base_level maps an effective subdivide ratio to the finest quadtree
// level the terrain renderer emits. 0 is full resolution; level n samples every
// 2^n cells, so each level doubles the sample step and quarters the near triangle
// count uniformly. Ratios at or above the reference stay at 0.
terrain_lod_base_level :: proc(subdivide: f32) -> u32 {
	if !(subdivide > 0) || subdivide >= TERRAIN_LOD_SUBDIVIDE_REFERENCE do return 0
	steps := f64(TERRAIN_LOD_SUBDIVIDE_REFERENCE / subdivide)
	level := math.round(math.log2(steps))
	return u32(clamp(level, 0, 8))
}

// graphics_settings_set_terrain_quality maps a preset to the terrain view
// distance and LOD bias. `chunk_edge` (metres) converts the preset's chunk-unit
// view distance so it stays independent of `cell_size`. The terrain view distance
// is the single view-distance authority: fog and shadow distance derive from it
// too. Camera far planes and the spatial streaming radius remain authored project
// values and should be kept at or beyond it. .Custom leaves the fields untouched.
graphics_settings_set_terrain_quality :: proc(
	settings: ^Graphics_Settings,
	quality: Terrain_Quality,
	chunk_edge: f32 = 0,
) {
	if settings == nil do return
	settings.terrain_quality = quality
	if quality == .Custom do return

	// Lower presets deliberately bias one/two LOD levels coarser. This composes
	// with the authored mesh detail rather than replacing it, so the slider still
	// controls the base density at every preset.
	settings.terrain_lod_bias = graphics_settings_terrain_lod_bias(quality)

	edge := chunk_edge > 0 ? chunk_edge : TERRAIN_QUALITY_DEFAULT_CHUNK_EDGE
	view_chunks: f32
	switch quality {
	case .Inherit:
		view_chunks = 0
	case .Off:
		view_chunks = 0
	case .Low:
		view_chunks = 4
	case .Medium:
		view_chunks = 6
	case .High:
		view_chunks = 16
	case .Custom:
		return
	}

	settings.terrain_view_distance = view_chunks * edge

	// Single view-distance authority: when terrain is drawn to a view distance,
	// the shadow far plane must not stop short of it or the edge shows as a void.
	if view_chunks > 0 {
		if settings.shadow_max_distance <= 0 || settings.shadow_max_distance > settings.terrain_view_distance {
			settings.shadow_max_distance = settings.terrain_view_distance
		}
	}
}

// Overlay_Line_Vertex is one world-space line-list vertex pushed by an editor
// tool. `color` is scene-referred so it survives exposure and tonemapping.
Overlay_Line_Vertex :: struct {
	position: [3]f32,
	color:    [4]f32,
}

// TERRAIN_MAX_INSTANCES is the number of independent terrain renderer instances
// a document can publish. Each instance owns its own clipmap and per-frame GPU
// buffers, and draws independently; index 0 is the active region and owns the
// shared micro-decal layer. BF_GPU asserts against this value.
TERRAIN_MAX_INSTANCES :: 16

// TERRAIN_SOURCE_MAX_MIPS bounds a tiled terrain source's mip count. A 40 km
// world needs ~16 (1, 2, 4, ... 32768 cells per sample).
TERRAIN_SOURCE_MAX_MIPS :: 24

// Terrain_Source_Format is the on-disk sample encoding of a tiled mip. U16 is
// per-tile min/max quantized; F32 is lossless (used by the test oracle).
Terrain_Source_Format :: enum u32 {
	F32 = 0,
	U16 = 1,
}

// Terrain_Source_Mip describes one resolution level of a tiled terrain source.
// Tiles are `tile_cells + overlap` samples square (overlap = 1 makes each tile
// self-contained for block sampling at its edge). `step` is the sample spacing
// in authored cells (a power of two); a level-L height block selects the mip
// with the largest step <= 2^L.
Terrain_Source_Mip :: struct {
	step:      u32,
	tile_cells: u32,
	tiles_x:   u32,
	tiles_z:   u32,
	overlap:   u32,
	format:    Terrain_Source_Format,
	tile_count: u32,
}

// Terrain_Source_Read_Tile decodes tile `tile` of `mip` into `out`, which holds
// `(tile_cells + overlap)^2` row-major f32 samples. It runs on the terrain build
// worker, so it must not allocate or touch renderer state.
Terrain_Source_Read_Tile :: proc(user: rawptr, mip, tile: u32, out: [^]f32) -> bool

// Terrain_Tile_Sample fills a `(axis)^2` row-major block of absolute world-Y
// samples for a tiled terrain build (axis = tile_cells + 1). Sample (lx, lz) is
// authored cell (min(x0 + lx*step, cells), min(z0 + lz*step, cells)); the far
// edge clamps. It runs on the caller's thread inside
// engine_mapdb_build_terrain_tiles, so it may use the caller's allocator and
// context (unlike Terrain_Source_Read_Tile, it is not a build-worker callback).
Terrain_Tile_Sample :: proc(
	user: rawptr,
	cells: u32,
	x0, z0, step, axis: u32,
	out: [^]f32,
) -> bool

// Terrain_Build_Status is the lifecycle of an asynchronous tiled-terrain build.
// The worker samples every tile into a scratch file; the document is only mutated
// by finish_terrain_tiles_build on the main thread, so generation never blocks the
// UI and never races the renderer or a save.
Terrain_Build_Status :: enum u32 {
	Idle,
	Running,
	Done,
	Failed,
	Cancelled,
}

// Terrain_Build_Progress reports an asynchronous build: `tiles_done`/`tiles_total`
// count sampled tiles across every mip.
Terrain_Build_Progress :: struct {
	status:      Terrain_Build_Status,
	tiles_done:  u64,
	tiles_total: u64,
}

// Terrain_Source_Desc is a random-access tiled height source. `read_tile`
// resolves a tile on demand; the renderer keeps only a bounded cache of decoded
// tiles in RAM.
Terrain_Source_Desc :: struct {
	version:      u32,
	cells:        u32,
	cell_size:    f32,
	height_scale: f32,
	origin:       [3]f32,
	mip_count:    u32,
	mips:         [TERRAIN_SOURCE_MAX_MIPS]Terrain_Source_Mip,
	read_tile:    Terrain_Source_Read_Tile,
	user:         rawptr,
}

// Terrain_Mesh_Desc publishes one authored terrain region to a renderer instance.
// It is either a whole-world height field or, for large worlds, a tiled source:
// the renderer builds a camera-centred clipmap from it and generates positions,
// normals and LOD transitions on the GPU. The world's chunk grid (project
// Spatial_Settings) is independent: terrain geometry does not carry or consume
// authored tile topology.
Terrain_Mesh_Desc :: struct {
	// heights is a `height_width x height_width` row-major sample grid
	// (`cells + 1` per axis): the single source of truth for terrain geometry.
	// Ignored when `source` is non-nil.
	heights:      [^]f32,
	height_width: u32,
	cell_size:    f32,
	// origin is the world position of sample (0,0).
	origin:       [3]f32,
	lod_distance: f32,
	auto_lod:     bool,
	// source, when non-nil, makes the renderer page tiles from a tiled height
	// source instead of copying `heights`. Used for worlds too large to hold in
	// RAM (e.g. 40 km at 2 m).
	source:       ^Terrain_Source_Desc,
}

// LOD_DISTANCE_SLOTS is the number of per-asset LOD ranges the renderer's model
// allocation carries. It matches the four baked LOD slots (ASSET_LOD_SLOTS).
LOD_DISTANCE_SLOTS :: 4
// ASSET_LOD_AUTO leaves the LOD selector to the cooked-error heuristic.
ASSET_LOD_AUTO :: u32(0xFFFFFFFF)
// ASSET_LOD_BILLBOARD and ASSET_LOD_IMPOSTER are preview pins for the billboard
// and imposter render paths (no baked LOD index).
ASSET_LOD_BILLBOARD :: u32(0xFFFFFFFE)
ASSET_LOD_IMPOSTER  :: u32(0xFFFFFFFD)

// Asset_LOD_Texture_Kind selects which imposter-side texture a profile carries.
Asset_LOD_Texture_Kind :: enum u8 {
	Billboard,
	Imposter,
}

// Asset_LOD_Settings is the per-model LOD profile the editor edits. It applies
// to every instance of the asset, not one entity.
//
//   lod_distance[i] is the maximum view distance, in metres, at which LOD i is
//   used. A leading zero disables the distance table and falls back to the
//   cooked-error selector. cull_distance <= 0 disables the distance cull.
//   billboard_distance/imposter_distance are the distances at which the
//   textured billboard and imposter proxy take over (0 disables).
//   lod_override pins one LOD, or the billboard/imposter preview, when it is
//   not ASSET_LOD_AUTO.
Asset_LOD_Settings :: struct {
	lod_bias:           f32,
	cull_distance:      f32,
	billboard_distance: f32,
	imposter_distance:  f32,
	lod_override:       u32,
	lod_distance:       [LOD_DISTANCE_SLOTS]f32,
}

Renderer_Service_ABI :: struct {
	instance:        rawptr,
	destroy:         proc(instance: rawptr),
	camera_create:   proc(desc: ^Camera_Desc) -> Entity_Handle,
	camera_destroy:  proc(entity: Entity_Handle) -> bool,
	camera_update:   proc(entity: Entity_Handle, desc: ^Camera_Desc) -> bool,
	camera_set_active: proc(entity: Entity_Handle) -> bool,
	camera_set_main: proc(entity: Entity_Handle) -> bool,
	set_viewport:    proc(w, h: f32),
	scene_bounds:    proc(min, max: ^[3]f32) -> bool,
	stats:           proc(out: ^Renderer_Stats),
	// Debug visualization selection, appended so the ABI is never reordered.
	debug_settings:  proc(out: ^Renderer_Debug_Settings),
	set_debug_view:  proc(view: Debug_View),
	get_debug_view:  proc() -> Debug_View,
	// Light authoring mirror, appended after the debug entries so the
	// established ABI order is preserved.
	light_create:    proc(desc: ^Light_Desc) -> Entity_Handle,
	light_destroy:   proc(entity: Entity_Handle) -> bool,
	light_update:    proc(entity: Entity_Handle, desc: ^Light_Desc) -> bool,
	// Post-processing chain configuration, appended after the light mirror so
	// the established ABI order is preserved.
	post_settings:     proc(out: ^Renderer_Post_Settings),
	set_post_settings: proc(settings: ^Renderer_Post_Settings),
	// Debug settings writer, appended after the post mirror so the established
	// ABI order is preserved. DEBUG builds honour it; RELEASE ignores it.
	set_debug_settings: proc(settings: ^Renderer_Debug_Settings),
	// User-facing graphics settings, appended after the debug writer so the
	// established ABI order is preserved.
	graphics_settings:     proc(out: ^Graphics_Settings),
	set_graphics_settings: proc(settings: ^Graphics_Settings),
	// Active-camera matrices for editor overlays. The matrix is in BF_Math
	// layout (column major); the position is the camera's world translation.
	active_camera_view_proj: proc(
		out_view_proj: ^[16]f32,
		out_position: ^[3]f32,
	) -> bool,
	// Selection outline target, appended so the ABI is never reordered. The
	// editor pushes the picked entity index (or MAX(u32) to clear).
	set_selection_outline: proc(entity: u32),
	// Environment HDR source, appended after the selection outline so the
	// established ABI order is preserved. The setter copies the path and queues
	// a rebake on the renderer thread; it returns false when the path is too
	// long for the renderer's buffer. The getter copies the current source and
	// returns its length (0 means the automatic/procedural source).
	environment_set_source: proc(path: [^]u8, len: u32) -> bool,
	environment_source:     proc(out: [^]u8, capacity: u32) -> u32,
	// Selection outline list, appended so the ABI is never reordered. The
	// editor pushes every entity index of the selected object's subtree so the
	// renderer outlines children of a non-renderable root. A zero count clears
	// the outline.
	set_selection_outline_list: proc(entities: [^]u32, count: u32),
	// Editor overlay lines, appended so the ABI is never reordered. `set`
	// replaces the current world-space line set (an editor tool's wireframe
	// preview); `clear` empties it. The renderer draws them over the HDR scene
	// in every build. A zero count clears.
	overlay_lines_set:   proc(vertices: [^]Overlay_Line_Vertex, count: u32) -> bool,
	overlay_lines_clear: proc(),
	// Particle emitter authoring, appended so the ABI is never reordered.
	particle_create:   proc(desc: ^Particle_Desc) -> Entity_Handle,
	particle_destroy:  proc(entity: Entity_Handle) -> bool,
	particle_update:   proc(entity: Entity_Handle, desc: ^Particle_Desc) -> bool,
	// Solid editor overlay mesh: a world-space triangle list with the same
	// vertex layout as the overlay lines, drawn depth-tested over the scene.
	// Used for the authored terrain surface. A zero count clears.
	overlay_mesh_set:   proc(vertices: [^]Overlay_Line_Vertex, count: u32) -> bool,
	overlay_mesh_clear: proc(),
	// Scene clip rect in normalized window space (0..1, top-left origin): the
	// editor sets it to the viewport cell so world-space overlays cannot draw
	// over the docked panels. A zero size means the whole window.
	set_scene_clip:     proc(rect: [4]f32),
	// Terrain surface material, appended so the ABI is never reordered. The
	// terrain pipeline shades the authored heightfield with it: linear base
	// colour, prototype world-aligned grid spacing in metres, and grid strength
	// (0..1). This replaces the baked vertex-colour debug surface.
	set_terrain_material: proc(base_color: [3]f32, grid_spacing: f32, grid_strength: f32),
	// set_terrain_shader_source replaces the terrain surface fragment with a
	// graph-emitted GLSL source. The renderer writes it to its shader cache,
	// compiles it and rebuilds the Terrain bucket pipeline; a compile failure
	// keeps the previous shader. The source must match the Terrain.vert
	// interface (v_uv/v_world/v_normal -> out_colour) and the push-constant block.
	set_terrain_shader_source: proc(source: [^]u8, len: u32) -> bool,
	// texture_bindless_index resolves an asset-root-relative texture source to
	// the renderer's bindless index. The texture is queued for loading when it
	// is not resident; the call returns false until the loader has uploaded it.
	texture_bindless_index: proc(path: [^]u8, len: u32, out_index: ^u32) -> bool,
	// terrain_use_prototype restores the built-in prototype surface shader after
	// a graph material was applied, so clearing the assigned material shows the
	// prototype look again. The switch happens on the render thread.
	terrain_use_prototype: proc(),
	// set_viewport_visible tells the renderer whether the editor's 3D viewport is
	// on screen. While a tab or tool covers the viewport cell, the renderer skips
	// the scene passes and only clears the swapchain before drawing the UI.
	set_viewport_visible: proc(visible: bool),
	// Layered overlay lines, appended so the ABI is never reordered. Editor
	// tools that share the viewport publish into their own layer instead of
	// overwriting the level tool's layer 0. A zero count clears the layer.
	overlay_layer_lines_set:   proc(layer: u32, vertices: [^]Overlay_Line_Vertex, count: u32) -> bool,
	overlay_layer_lines_clear: proc(layer: u32),
	// set_asset_lod applies a per-model LOD/cull profile to every instance of the
	// asset (matched by its Asset_DB source path). The renderer stores it in a
	// thread-safe table and folds it into the model-allocation data the GPU LOD
	// selector reads, so all live and future instances of that asset follow it.
	set_asset_lod: proc(path: [^]u8, len: u32, settings: ^Asset_LOD_Settings) -> bool,
	// set_asset_lod_texture binds a billboard or imposter texture to the same
	// per-asset profile. The renderer interns and pins the texture so the
	// imposter pass can resolve its bindless slot.
	set_asset_lod_texture: proc(
		model_path: [^]u8,
		model_len: u32,
		kind: Asset_LOD_Texture_Kind,
		texture_path: [^]u8,
		texture_len: u32,
	) -> bool,
	// reload_asset evicts a cooked model's GPU payload and requeues it so a
	// re-cook (for example Regenerate LODs) is picked up without restarting.
	// The eviction happens on the render thread. Appended so the ABI is never
	// reordered.
	reload_asset: proc(path: [^]u8, len: u32) -> bool,
	// model_lod_levels returns how many LOD levels the model actually baked (1..4),
	// or 0 when the model is not resident yet. The editor uses it to size the
	// Inspector's View LOD menu to the levels the asset really has. Appended so
	// the ABI is never reordered.
	model_lod_levels: proc(path: [^]u8, len: u32) -> u32,
	// Layered overlay meshes, appended so the ABI is never reordered. Layer 0 is
	// the terrain surface; layers 1..7 are generic previews drawn with the solid
	// vertex-colour pipeline. A zero count clears the layer.
	overlay_layer_mesh_set:   proc(layer: u32, vertices: [^]Overlay_Line_Vertex, count: u32) -> bool,
	overlay_layer_mesh_clear: proc(layer: u32),
	// set_preview_mode makes scene extraction skip every MapDB entity so an
	// editor tool can publish a map-free preview through the overlay layers.
	// Cameras, lights, the post chain and the overlays keep running.
	set_preview_mode: proc(active: bool),
	// Terrain publish, appended so the ABI is never reordered. terrain_mesh_set
	// publishes instance 0 (the active region); terrain_mesh_clear clears every
	// instance. The renderer derives its camera-centred clipmap from the height
	// field and draws it GPU-side.
	terrain_mesh_set:   proc(desc: ^Terrain_Mesh_Desc) -> bool,
	terrain_mesh_clear: proc(),
	// Culling debug freeze, appended so the ABI is never reordered. While the
	// CullingBounds view is active, freezing keeps the captured frustum and
	// per-instance AABBs in place so the editor camera can fly around them.
	set_culling_debug_frozen: proc(frozen: bool),
	get_culling_debug_frozen: proc() -> bool,
	// Terrain micro-decal normal-depth layer, appended so the ABI is never
	// reordered. Configure sizes the world-space layer; stamp blends one
	// footprint (position, radius, tangent normal XZ, visual depth, strength) into
	// it. The layer perturbs shading only and never touches terrain heights.
	terrain_decals_configure: proc(
		origin_x: f32,
		origin_z: f32,
		span: f32,
		resolution: u32,
	) -> bool,
	terrain_decal_stamp: proc(
		world_x: f32,
		world_z: f32,
		radius: f32,
		normal_x: f32,
		normal_z: f32,
		depth: f32,
		strength: f32,
	) -> bool,
	terrain_decals_clear: proc(),
	// Per-instance terrain publish, appended so the ABI is never reordered. Index
	// 0 is the active region (and owns the micro-decal layer); higher indexes
	// publish additional authored regions as independent renderer instances. A
	// clear of an unused index is a no-op.
	terrain_mesh_set_at:   proc(index: u32, desc: ^Terrain_Mesh_Desc) -> bool,
	terrain_mesh_clear_at: proc(index: u32),
	// set_terrain_depth_shader_source supplies the depth-only sibling of the
	// graph surface shader for the Hi-Z prepass, so alpha-tested terrain does not
	// occlude texels the shading pass discards. Appended so the ABI is never
	// reordered; call it before set_terrain_shader_source so one apply carries
	// both sources.
	set_terrain_depth_shader_source: proc(source: [^]u8, len: u32) -> bool,
	// Socket attachment, appended so the ABI is never reordered. A socket is a
	// named transform on a mesh (a joint for a skinned model, a named node for a
	// static model). socket_world_transform resolves it to a world matrix;
	// set_entity_world_transform overrides a rendered entity's transform for the
	// frame so an attached entity follows the socket. Both are optional; callers
	// must nil-check them.
	socket_world_transform:     proc(entity: Entity_Handle, socket: string, out: ^[16]f32) -> bool,
	set_entity_world_transform: proc(
		entity: Entity_Handle,
		world: ^[16]f32,
		preserve_scale: bool,
	) -> bool,
	// Terrain splat layer (editor-only authoring data). The terrain shaders map
	// world XZ into this grid for the Splat Map material node and the Splatmap
	// view. Appended so the ABI is never reordered.
	terrain_splat_set: proc(
		origin_x: f32,
		origin_z: f32,
		span: f32,
		width: u32,
		height: u32,
		texels: [^]u8,
		texel_count: u32,
		active_layer: u32,
		layer_count: u32,
	) -> bool,
	terrain_splat_clear: proc(),
}

@(private)
renderer_service :: proc() -> ^Renderer_Service_ABI {
	return service_abi(RENDERER_SERVICE_NAME, Renderer_Service_ABI)
}

engine_get_asset_root :: proc() -> string {
	return GLOBAL_PROJECT_SETTINGS.asset_root_absolute
}

// engine_get_startup_map returns the project's startup map name (the cooked
// <asset_root>/maps/<name>.bmap loaded at boot). The application may still
// override it with BF_MAP for one-off test runs.
engine_get_startup_map :: proc() -> string {
	return GLOBAL_PROJECT_SETTINGS.startup_map
}

engine_camera_create :: proc(desc: ^Camera_Desc) -> Entity_Handle {
	svc := renderer_service()
	if svc == nil do return ENTITY_HANDLE_INVALID
	return svc.camera_create(desc)
}

engine_camera_destroy :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.camera_destroy(entity)
}

engine_camera_update :: proc(entity: Entity_Handle, desc: ^Camera_Desc) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.camera_update(entity, desc)
}

engine_camera_set_active :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.camera_set_active(entity)
}

engine_camera_set_main :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.camera_set_main(entity)
}

// engine_renderer_view_projection returns the active camera's view-projection
// matrix and world position. Editor overlays use it to project world space into
// the viewport; false means no camera is active yet.
engine_renderer_view_projection :: proc(
	out_view_proj: ^[16]f32,
	out_position: ^[3]f32 = nil,
) -> bool {
	svc := renderer_service()
	if svc == nil || svc.active_camera_view_proj == nil do return false
	return svc.active_camera_view_proj(out_view_proj, out_position)
}

// engine_renderer_set_selection_outline tells the renderer which entity to
// outline. `entity == max(u32)` clears the outline.
engine_renderer_set_selection_outline :: proc(entity: u32) {
	svc := renderer_service()
	if svc == nil || svc.set_selection_outline == nil do return
	svc.set_selection_outline(entity)
}

// engine_renderer_set_selection_outline_list outlines every entity in the
// subtree of a selected object. A zero count clears the outline.
engine_renderer_set_selection_outline_list :: proc(entities: [^]u32, count: u32) {
	svc := renderer_service()
	if svc == nil || svc.set_selection_outline_list == nil do return
	svc.set_selection_outline_list(entities, count)
}

engine_light_create :: proc(desc: ^Light_Desc) -> Entity_Handle {
	svc := renderer_service()
	if svc == nil do return ENTITY_HANDLE_INVALID
	return svc.light_create(desc)
}

engine_light_destroy :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.light_destroy(entity)
}

engine_light_update :: proc(entity: Entity_Handle, desc: ^Light_Desc) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.light_update(entity, desc)
}

engine_particle_create :: proc(desc: ^Particle_Desc) -> Entity_Handle {
	svc := renderer_service()
	if svc == nil || svc.particle_create == nil do return ENTITY_HANDLE_INVALID
	return svc.particle_create(desc)
}

engine_particle_destroy :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil || svc.particle_destroy == nil do return false
	return svc.particle_destroy(entity)
}

engine_particle_update :: proc(entity: Entity_Handle, desc: ^Particle_Desc) -> bool {
	svc := renderer_service()
	if svc == nil || svc.particle_update == nil do return false
	return svc.particle_update(entity, desc)
}

engine_renderer_set_viewport :: proc(w, h: f32) {
	svc := renderer_service()
	if svc != nil do svc.set_viewport(w, h)
}

engine_scene_bounds :: proc(min, max: ^[3]f32) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	return svc.scene_bounds(min, max)
}

engine_renderer_stats :: proc(out: ^Renderer_Stats) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	svc.stats(out)
	return true
}

// engine_terrain_decals_configure sizes the world-space micro-decal normal-depth
// layer. It is a no-op when unchanged; a bounds change clears the layer.
engine_terrain_decals_configure :: proc(
	origin_x, origin_z, span: f32,
	resolution: u32,
) -> bool {
	svc := renderer_service()
	if svc == nil || svc.terrain_decals_configure == nil do return false
	return svc.terrain_decals_configure(origin_x, origin_z, span, resolution)
}

// engine_terrain_decal_stamp blends one footprint/track mark into the decal
// layer. `normal_x`/`normal_z` is the shading-normal perturbation in world XZ;
// `depth` is a 0..1 visual occlusion term; `strength` is the coverage weight.
// The terrain height field is not modified.
engine_terrain_decal_stamp :: proc(
	world_x, world_z, radius: f32,
	normal_x, normal_z, depth, strength: f32,
) -> bool {
	svc := renderer_service()
	if svc == nil || svc.terrain_decal_stamp == nil do return false
	return svc.terrain_decal_stamp(world_x, world_z, radius, normal_x, normal_z, depth, strength)
}

engine_terrain_decals_clear :: proc() {
	svc := renderer_service()
	if svc != nil && svc.terrain_decals_clear != nil do svc.terrain_decals_clear()
}

engine_renderer_debug_settings :: proc(out: ^Renderer_Debug_Settings) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	svc.debug_settings(out)
	return true
}

engine_renderer_set_debug_view :: proc(view: Debug_View) {
	svc := renderer_service()
	if svc != nil do svc.set_debug_view(view)
}

// engine_renderer_set_culling_debug_frozen pins or releases the CullingBounds
// debug snapshot so the camera can be moved independently of the capture.
engine_renderer_set_culling_debug_frozen :: proc(frozen: bool) {
	svc := renderer_service()
	if svc != nil && svc.set_culling_debug_frozen != nil do svc.set_culling_debug_frozen(frozen)
}

engine_renderer_get_culling_debug_frozen :: proc() -> bool {
	svc := renderer_service()
	if svc == nil || svc.get_culling_debug_frozen == nil do return false
	return svc.get_culling_debug_frozen()
}

// engine_renderer_terrain_mesh_set_at publishes a terrain region (a height
// field or a tiled source) to a renderer instance. The runtime game path uses
// this to mount a large .bmap terrain without materializing it.
engine_renderer_terrain_mesh_set_at :: proc(index: u32, desc: ^Terrain_Mesh_Desc) -> bool {
	svc := renderer_service()
	if svc == nil || svc.terrain_mesh_set_at == nil do return false
	return svc.terrain_mesh_set_at(index, desc)
}

engine_renderer_terrain_mesh_clear :: proc() {
	svc := renderer_service()
	if svc == nil || svc.terrain_mesh_clear == nil do return
	svc.terrain_mesh_clear()
}

engine_renderer_get_debug_view :: proc() -> Debug_View {
	svc := renderer_service()
	if svc == nil do return .Off
	return svc.get_debug_view()
}

engine_renderer_set_debug_settings :: proc(settings: ^Renderer_Debug_Settings) {
	svc := renderer_service()
	if svc == nil || settings == nil do return
	if svc.set_debug_settings != nil do svc.set_debug_settings(settings)
}

engine_renderer_post_settings :: proc(out: ^Renderer_Post_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.post_settings == nil do return false
	svc.post_settings(out)
	return true
}

engine_renderer_set_post_settings :: proc(settings: ^Renderer_Post_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_post_settings == nil do return false
	svc.set_post_settings(settings)
	return true
}

engine_renderer_graphics_settings :: proc(out: ^Graphics_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.graphics_settings == nil do return false
	svc.graphics_settings(out)
	return true
}

engine_renderer_set_graphics_settings :: proc(settings: ^Graphics_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_graphics_settings == nil do return false
	svc.set_graphics_settings(settings)
	return true
}

//* INPUT SERVICE (SDK mirror)
//
// BF_Input registers "Input.Game" with a minimal action-mapping surface.
// Applications bind SDL scancodes to named boolean actions and read them
// once per frame; no BF_Input types cross the SDK boundary.

INPUT_SERVICE_NAME :: "Input.Game"

Input_Key :: enum u32 {
	A          = 4,
	D          = 7,
	E          = 8,
	Q          = 20,
	S          = 22,
	W          = 26,
	Escape     = 41,
	Space      = 44,
	Right      = 79,
	Left       = 80,
	Down       = 81,
	Up         = 82,
	F1         = 58,
	F2         = 59,
	F3         = 60,
	F4         = 61,
	F5         = 62,
	F6         = 63,
	F7         = 64,
	F8         = 65,
	F9         = 66,
	F10        = 67,
	F11        = 68,
	F12        = 69,
	LeftShift  = 225,
	// Letter keys the sample editor camera uses. Values are SDL scancodes.
	L          = 15,
	R          = 21,
}

Input_Service_ABI :: struct {
	instance:    rawptr,
	bind_key:    proc(name: cstring, scancode: u32) -> bool,
	action_bool: proc(name: cstring) -> bool,
	// Mouse state for editor/camera controls. Buttons are 0-based
	// (0 = left, 1 = middle, 2 = right). The delta is accumulated per frame.
	mouse_button_down: proc(button: u32) -> bool,
	mouse_delta:       proc() -> (x, y: f32),
	set_mouse_capture: proc(enabled: bool) -> bool,
	mouse_captured:    proc() -> bool,
	// rebind_key creates an action if needed and repoints its key binding. It
	// lets an editor change a held-action binding (camera movement) at runtime,
	// which bind_key cannot do once the action exists.
	rebind_key: proc(name: cstring, scancode: u32) -> bool,

	// Stage-1 typed action / mapping-context SDK (append-only).
	action_register:       proc(desc: ^Input_Action_Desc) -> bool,
	action_exists:         proc(name: string) -> bool,
	context_register:      proc(desc: ^Input_Context_Desc) -> Input_Context_Handle,
	context_destroy:       proc(handle: Input_Context_Handle),
	context_set_priority:  proc(handle: Input_Context_Handle, priority: i32) -> bool,
	context_push:          proc(player_index: u32, handle: Input_Context_Handle) -> bool,
	context_pop:           proc(player_index: u32, handle: Input_Context_Handle) -> bool,
	context_active:        proc(player_index: u32, handle: Input_Context_Handle) -> bool,
	context_bind:          proc(ctx: Input_Context_Handle, mapping: ^Input_Mapping_Desc) -> bool,
	context_unbind:        proc(ctx: Input_Context_Handle, action: string, binding: Input_Binding) -> bool,
	context_rebind:        proc(ctx: Input_Context_Handle, action: string, old_binding: Input_Binding, new_binding: Input_Binding) -> bool,
	action_rebind:         proc(ctx: Input_Context_Handle, action: string, scancode: u32) -> bool,
	action_value:          proc(player_index: u32, action: string) -> Input_Action_Value,
	action_triggered:      proc(player_index: u32, action: string) -> bool,
	action_held_for:       proc(player_index: u32, action: string) -> f32,
	mouse_wheel:           proc() -> (x, y: f32),
}

@(private)
input_service :: proc() -> ^Input_Service_ABI {
	return service_abi(INPUT_SERVICE_NAME, Input_Service_ABI)
}

engine_input_bind_key :: proc(name: cstring, scancode: u32) -> bool {
	svc := input_service()
	if svc == nil do return false
	return svc.bind_key(name, scancode)
}

// engine_input_rebind_key creates the action if needed and repoints its key.
engine_input_rebind_key :: proc(name: cstring, scancode: u32) -> bool {
	svc := input_service()
	if svc == nil || svc.rebind_key == nil do return false
	return svc.rebind_key(name, scancode)
}

engine_input_bool :: proc(name: cstring) -> bool {
	svc := input_service()
	if svc == nil do return false
	return svc.action_bool(name)
}

engine_input_mouse_button_down :: proc(button: u32) -> bool {
	svc := input_service()
	if svc == nil || svc.mouse_button_down == nil do return false
	return svc.mouse_button_down(button)
}

engine_input_mouse_delta :: proc() -> (x, y: f32) {
	svc := input_service()
	if svc == nil || svc.mouse_delta == nil do return 0, 0
	return svc.mouse_delta()
}

engine_input_set_mouse_capture :: proc(enabled: bool) -> bool {
	svc := input_service()
	if svc == nil || svc.set_mouse_capture == nil do return false
	return svc.set_mouse_capture(enabled)
}

engine_input_mouse_captured :: proc() -> bool {
	svc := input_service()
	if svc == nil || svc.mouse_captured == nil do return false
	return svc.mouse_captured()
}
