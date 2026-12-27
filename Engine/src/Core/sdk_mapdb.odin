// Engine/src/Core/sdk_mapdb.odin
package Core

import "base:runtime"
import "core:log"
import mth "BF_Math"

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
MAPDB_PHYSICS_SERVICE_NAME :: "BF_MapDB.Physics"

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
	Area,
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

// Editable entity state exposed to the editor. Visibility/active map onto
// Spatial_State flags (and Render_Model.Visible/Hidden); Static maps onto
// Render_Model.Static/Dynamic for entities with a render model.
Map_DB_Entity_Flag :: enum u8 {
	Visible,
	Enabled,
	Static,
}
Map_DB_Entity_Flags :: bit_set[Map_DB_Entity_Flag; u8]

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

// Runtime physics header for an entity. Mirrors the .bmap BMAP_Physics_Entity
// record without the entity index; shapes live in the document's flat side
// array and are referenced by {shape_offset, shape_count}.
Map_DB_Physics :: struct {
	body_type:      u8,
	flags:          u8,
	shape_count:    u16,
	shape_offset:   u32,
	gravity_scale:  f32,
	linear_damping: f32,
	angular_damping: f32,
	mass:           f32,
	profile:        u32,
}

// Map_DB_Physics_Shape mirrors the packed .bmap shape record in unpacked form.
Map_DB_Physics_Shape :: struct {
	type:           u8,
	local_position: [3]f32,
	local_rotation: [4]f32,
	local_scale:    [3]f32,
	params:         [8]f32,
	surface:        [4]f32,
	filter:         [3]u64,
	flags:          u32,
	point_offset:   u32,
	point_count:    u32,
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

	// Additive physics authoring/runtime record. When physics_shapes is set the
	// shapes and points are appended to the document side arrays and the header
	// offsets are computed; otherwise the header references existing ranges.
	has_physics:        bool,
	physics:            Map_DB_Physics,
	physics_shapes:     [^]Map_DB_Physics_Shape,
	physics_shape_count: u32,
	physics_points:     [^][3]f32,
	physics_point_count: u32,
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

	// Visibility, active/enabled and static state, derived from Spatial_State
	// and Render_Model flags.
	flags:            Map_DB_Entity_Flags,

	// Additive physics header. Shapes are read through the physics shape API.
	has_physics: bool,
	physics:     Map_DB_Physics,
	// Borrowed view of this entity's shapes and the document point array. Shape
	// `point_offset`s index into `physics_points`. Valid until the next mutation.
	physics_shapes:      [^]Map_DB_Physics_Shape,
	physics_shape_count: u32,
	physics_points:      [^][3]f32,
	physics_point_count: u32,

	// Stage 5 physics asset binding (append-only). `physics_asset_source` points
	// into the document like `name`.
	has_physics_asset:           bool,
	physics_asset_source:        [^]u8,
	physics_asset_source_length: u32,
	physics_asset_skeleton_hash: u64,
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

Map_Travel_Status :: enum u32 {
	Idle,
	Loading,
	Ready,
	Swapping,
	Failed,
}

Map_Travel_Load_Flag :: enum u8 {
	Eager_Stream,
}
Map_Travel_Load_Flags :: bit_set[Map_Travel_Load_Flag; u8]

Map_Travel_Options :: struct {
	flags: Map_Travel_Load_Flags,
}

Map_Travel_Status_Info :: struct {
	status:    Map_Travel_Status,
	progress:  f32,
	error:     Map_DB_Service_Error,
	message:   string,
	old_name:  string,
	new_name:  string,
	old_id:    u64,
	new_id:    u64,
	travel_id: u64,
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

// Map_DB_Terrain_Material is the applied terrain surface material carried in the
// .bmap TERRAIN_MATERIAL section. The graph is an authoring asset; this is the
// resolved result the renderer needs: base material values plus the generated
// surface/depth/thermal shader sources with placeholder bindless tokens and the
// cooked texture paths that resolve them at runtime.
Map_DB_Terrain_Material :: struct {
	present:        bool,
	applied:        bool,
	base_color:     [4]f32,
	grid_spacing:   f32,
	grid_strength:  f32,
	asset:          string,
	samplers:       []string,
	surface_source: string,
	depth_source:   string,
	thermal_source: string,
}

// Map_DB_Physics_Constraint mirrors Map_Physics_Constraint from BF_MapDB.
Map_DB_Physics_Constraint :: struct {
	type:                 Physics_Joint_Type,
	body_a_entity_index:  u32,
	body_b_entity_index:  u32,
	local_frame_a:        Physics_Transform,
	local_frame_b:        Physics_Transform,
	collide_connected:    bool,
	enable_limit:         bool,
	lower_limit:          f32,
	upper_limit:          f32,
	enable_motor:         bool,
	motor_speed:          f32,
	max_motor_force:      f32,
	enable_spring:        bool,
	spring_hertz:         f32,
	spring_damping_ratio: f32,
	target_angle:         f32,
	length:               f32,
	min_length:           f32,
	max_length:           f32,
	break_force:          f32,
	break_torque:         f32,
}

// Map_DB_Physics_Service_ABI is the append-only physics authoring sidecar of
// BF_MapDB. Keeping it separate lets the core map document vtable stay stable
// while physics authoring adds operations.
Map_DB_Physics_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	remove_entity_physics: proc(entity_index: u32) -> Map_DB_Service_Result,
	physics_constraint_count: proc() -> u32,
	physics_constraint_at: proc(
		index: u32,
		out: ^Map_DB_Physics_Constraint,
	) -> Map_DB_Service_Result,

	// Stage 5 constraint authoring and physics asset bindings (append-only).
	physics_constraint_add: proc(
		constraint: Map_DB_Physics_Constraint,
	) -> (Map_DB_Service_Result, u32),
	physics_constraint_set: proc(
		index: u32,
		constraint: Map_DB_Physics_Constraint,
	) -> Map_DB_Service_Result,
	physics_constraint_remove: proc(index: u32) -> Map_DB_Service_Result,
	set_entity_physics_asset: proc(
		entity_index: u32,
		source: string,
		skeleton_hash: u64,
	) -> Map_DB_Service_Result,
}

// Map_DB_Service_ABI is the engine-side mirror of
// Engine/src/Modules/BF_MapDB/Service.odin's Map_DB_Service. Field order,
// types, and sizes must stay in lockstep.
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

	// Async map travel + active map identity (appended to keep offsets valid).
	active_map_name: proc() -> string,
	active_map_id:   proc() -> u64,
	travel_start:    proc(target: string, options: Map_Travel_Options) -> Map_DB_Service_Result,
	travel_status:   proc(out: ^Map_Travel_Status_Info) -> bool,
	travel_cancel:   proc() -> Map_DB_Service_Result,
	travel_swap:     proc() -> Map_DB_Service_Result,

	// Editor visibility/active/static flags. Appended to keep offsets valid.
	set_entity_flags: proc(entity_index: u32, flags: Map_DB_Entity_Flags) -> Map_DB_Service_Result,

	// pick_ray_all fills up to `capacity` entity indices nearest-first along the
	// ray and returns the total candidate count (may exceed capacity).
	pick_ray_all: proc(
		origin: [3]f32,
		direction: [3]f32,
		max_distance: f32,
		out: [^]u32,
		capacity: u32,
	) -> u32,

	// Stage 3 physics authoring/runtime records (append-only).
	set_entity_physics: proc(
		entity_index: u32,
		physics: Map_DB_Physics,
		shapes: [^]Map_DB_Physics_Shape,
		shape_count: u32,
		points: [^][3]f32,
		point_count: u32,
	) -> Map_DB_Service_Result,
	get_physics_shape: proc(
		entity_index: u32,
		index: u32,
		out: ^Map_DB_Physics_Shape,
	) -> Map_DB_Service_Result,
	physics_shape_descs: proc(
		authoring_index: u32,
		out: [^]Physics_Shape_Desc,
		capacity: u32,
	) -> u32,

	// Per-level environment HDR source (the .bmap ENVIRONMENT section).
	// environment_hdr returns the level's override; empty falls back to the
	// project environment_hdr. set_environment_hdr stores an override (empty
	// clears it) and applies it to the renderer.
	environment_hdr:     proc() -> string,
	set_environment_hdr: proc(path: string) -> bool,

	// Per-level Environment intensity authored into the .bmap ENVIRONMENT
	// section. environment_intensity reports false for legacy maps without one
	// (fall back to the project renderer_settings.ambient_light).
	environment_intensity:     proc() -> (value: f32, ok: bool),
	set_environment_intensity: proc(value: f32) -> bool,

	// Applied terrain material (the .bmap TERRAIN_MATERIAL section).
	// terrain_material returns false when the map has no saved material.
	// set_terrain_material stores the material and applies it to the renderer;
	// passing nil clears it back to the prototype surface.
	terrain_material:     proc(out: ^Map_DB_Terrain_Material) -> bool,
	set_terrain_material: proc(material: ^Map_DB_Terrain_Material) -> bool,

	// Per-map atmosphere (section 20), volumetric fog (section 21) and climate
	// (section 22). Getters return false when the map has no authored override;
	// setters store one (nil clears). Atmosphere and volumetric fog also apply
	// to the renderer.
	atmosphere_settings:        proc(out: ^Atmosphere_Settings) -> bool,
	set_atmosphere_settings:    proc(settings: ^Atmosphere_Settings) -> bool,
	volumetric_fog_settings:    proc(out: ^Volumetric_Fog_Settings) -> bool,
	set_volumetric_fog_settings: proc(settings: ^Volumetric_Fog_Settings) -> bool,
	climate_settings:           proc(out: ^Climate_Settings) -> bool,
	set_climate_settings:       proc(settings: ^Climate_Settings) -> bool,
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
	if !engine_is_editor() {
		_ = engine_runtime_terrain_mount()
	}
	return handle
}

// engine_release_map frees the service's singleton document +
// streamer. Idempotent.
engine_release_map :: proc() -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil do return Map_DB_Service_Result{error = .Service_Missing}
	engine_runtime_terrain_release()
	return svc.release()
}

// engine_mapdb_stream_all eagerly streams every chunk in the
// currently-loaded document and reconciles already-loaded chunks with document
// edits. Use after engine_load_bmap if the eager default was disabled
// (future-proofing) or to re-stream after an unstream-all.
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

// engine_mapdb_environment_hdr returns the loaded document's per-level
// environment HDR override (the .bmap ENVIRONMENT section). Empty means the
// level uses the project's environment_hdr.
engine_mapdb_environment_hdr :: proc() -> string {
	svc := map_db_service()
	if svc == nil || svc.environment_hdr == nil do return ""
	return svc.environment_hdr()
}

// engine_mapdb_set_environment_hdr stores the loaded document's per-level
// environment HDR override and queues a live rebake. An empty path clears the
// override so the level falls back to the project default.
engine_mapdb_set_environment_hdr :: proc(path: string) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_environment_hdr == nil do return false
	return svc.set_environment_hdr(path)
}

// engine_mapdb_environment_intensity returns the loaded document's per-level
// Environment intensity. ok is false for legacy maps that stored no value.
engine_mapdb_environment_intensity :: proc() -> (value: f32, ok: bool) {
	svc := map_db_service()
	if svc == nil || svc.environment_intensity == nil do return 0, false
	return svc.environment_intensity()
}

// engine_mapdb_set_environment_intensity stores the per-level Environment
// intensity on the loaded document and applies it to the renderer.
engine_mapdb_set_environment_intensity :: proc(value: f32) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_environment_intensity == nil do return false
	return svc.set_environment_intensity(value)
}

// engine_mapdb_terrain_material reads the loaded document's applied terrain
// material. Returned strings and slices are borrowed from the document.
engine_mapdb_terrain_material :: proc(out: ^Map_DB_Terrain_Material) -> bool {
	svc := map_db_service()
	if svc == nil || svc.terrain_material == nil || out == nil do return false
	return svc.terrain_material(out)
}

// engine_mapdb_set_terrain_material stores and applies the loaded document's
// terrain material. Passing nil clears it back to the prototype surface.
engine_mapdb_set_terrain_material :: proc(material: ^Map_DB_Terrain_Material) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_terrain_material == nil do return false
	return svc.set_terrain_material(material)
}

// engine_mapdb_atmosphere_settings reads the loaded document's per-map
// atmosphere override. False means the map uses the engine defaults.
engine_mapdb_atmosphere_settings :: proc(out: ^Atmosphere_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.atmosphere_settings == nil do return false
	return svc.atmosphere_settings(out)
}

// engine_mapdb_set_atmosphere_settings stores and applies the map atmosphere.
// Passing nil clears the override so the map falls back to the defaults.
engine_mapdb_set_atmosphere_settings :: proc(settings: ^Atmosphere_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_atmosphere_settings == nil do return false
	return svc.set_atmosphere_settings(settings)
}

engine_mapdb_volumetric_fog_settings :: proc(out: ^Volumetric_Fog_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.volumetric_fog_settings == nil do return false
	return svc.volumetric_fog_settings(out)
}

engine_mapdb_set_volumetric_fog_settings :: proc(settings: ^Volumetric_Fog_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_volumetric_fog_settings == nil do return false
	return svc.set_volumetric_fog_settings(settings)
}

// engine_mapdb_climate_settings reads the loaded document's per-map climate
// override. False means the map uses the default Temperate climate.
engine_mapdb_climate_settings :: proc(out: ^Climate_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.climate_settings == nil do return false
	return svc.climate_settings(out)
}

// engine_mapdb_set_climate_settings stores the map climate. Passing nil clears
// the override so the map falls back to the default climate.
engine_mapdb_set_climate_settings :: proc(settings: ^Climate_Settings) -> bool {
	svc := map_db_service()
	if svc == nil || svc.set_climate_settings == nil do return false
	return svc.set_climate_settings(settings)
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

// engine_mapdb_pick_ray_all fills `out` with visible entity candidates along the
// ray, nearest first, and returns the total count.
engine_mapdb_pick_ray_all :: proc(
	origin: [3]f32,
	direction: [3]f32,
	max_distance: f32,
	out: [^]u32,
	capacity: u32,
) -> u32 {
	svc := map_db_service()
	if svc == nil || svc.pick_ray_all == nil do return 0
	return svc.pick_ray_all(origin, direction, max_distance, out, capacity)
}

// engine_mapdb_set_entity_flags replaces the entity's editable visible/
// enabled/static state and marks its chunk for reconciliation.
engine_mapdb_set_entity_flags :: proc(
	entity_index: u32,
	flags: Map_DB_Entity_Flags,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_entity_flags == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_entity_flags(entity_index, flags)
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


engine_mapdb_add_component :: proc(
	entity_index: u32,
	type_key: string,
	instance_name := "",
	fields: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.add_component == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.add_component(entity_index, type_key, instance_name, field_slice_ptr(fields), u32(len(fields)))
}

engine_mapdb_set_component :: proc(
	entity_index: u32,
	type_key: string,
	instance_name := "",
	fields: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_component == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_component(entity_index, type_key, instance_name, field_slice_ptr(fields), u32(len(fields)))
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
	return svc.add_system_attachment(entity_index, system_key, enabled, field_slice_ptr(config), u32(len(config)))
}

engine_mapdb_set_system_attachment :: proc(
	entity_index: u32,
	system_key: string,
	enabled := true,
	config: []Component_Field_Value = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_system_attachment == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.set_system_attachment(entity_index, system_key, enabled, field_slice_ptr(config), u32(len(config)))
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

@(private)
map_db_physics_clone_arrays :: proc(
	shape_src: [^]Map_DB_Physics_Shape,
	shape_count: u32,
	point_src: [^][3]f32,
	point_count: u32,
	allocator: runtime.Allocator,
) -> (shapes: []Map_DB_Physics_Shape, points: [][3]f32) {
	if shape_src == nil || shape_count == 0 do return nil, nil
	count := min(int(shape_count), PHYSICS_MAX_SHAPES_PER_BODY)
	total_points := 0
	for i in 0 ..< count {
		s := shape_src[i]
		if s.point_count == 0 do continue
		p_start := int(s.point_offset)
		p_count := int(s.point_count)
		if point_src != nil && p_start >= 0 && p_start + p_count <= int(point_count) {
			total_points += p_count
		}
	}
	shapes = make([]Map_DB_Physics_Shape, count, allocator)
	if total_points > 0 do points = make([][3]f32, total_points, allocator)
	written := 0
	for i in 0 ..< count {
		s := shape_src[i]
		p_start := int(s.point_offset)
		p_count := int(s.point_count)
		if p_count > 0 && point_src != nil && p_start >= 0 &&
		   p_start + p_count <= int(point_count) {
			s.point_offset = u32(written)
			for j in 0 ..< p_count {
				points[written + j] = point_src[p_start + j]
			}
			written += p_count
		} else {
			s.point_offset = 0
			s.point_count = 0
		}
		shapes[i] = s
	}
	return shapes, points
}

// map_db_physics_shapes_clone copies an entity's borrowed physics shapes and the
// convex points they reference into compact caller-owned arrays. Shape
// `point_offset`s index into the returned `points` slice.
map_db_physics_shapes_clone :: proc(
	info: ^Map_DB_Entity_Info,
	allocator: runtime.Allocator,
) -> (shapes: []Map_DB_Physics_Shape, points: [][3]f32) {
	if info == nil || !info.has_physics do return nil, nil
	return map_db_physics_clone_arrays(
		info.physics_shapes, info.physics_shape_count,
		info.physics_points, info.physics_point_count,
		allocator,
	)
}

map_db_physics_desc_shapes_clone :: proc(
	desc: ^Map_DB_Entity_Desc,
	allocator: runtime.Allocator,
) -> (shapes: []Map_DB_Physics_Shape, points: [][3]f32) {
	if desc == nil || !desc.has_physics do return nil, nil
	return map_db_physics_clone_arrays(
		desc.physics_shapes, desc.physics_shape_count,
		desc.physics_points, desc.physics_point_count,
		allocator,
	)
}

map_db_physics_shapes_destroy :: proc(
	shapes: []Map_DB_Physics_Shape,
	points: [][3]f32,
	allocator: runtime.Allocator,
) {
	if shapes != nil do delete(shapes, allocator)
	if points != nil do delete(points, allocator)
}

// Stage 3 physics authoring/runtime record access.
engine_mapdb_set_entity_physics :: proc(
	entity_index: u32,
	physics: Map_DB_Physics,
	shapes: []Map_DB_Physics_Shape = nil,
	points: [][3]f32 = nil,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.set_entity_physics == nil do return Map_DB_Service_Result{error = .Service_Missing}
	shape_ptr: [^]Map_DB_Physics_Shape
	if len(shapes) > 0 do shape_ptr = raw_data(shapes)
	point_ptr: [^][3]f32
	if len(points) > 0 do point_ptr = raw_data(points)
	return svc.set_entity_physics(
		entity_index, physics, shape_ptr, u32(len(shapes)), point_ptr, u32(len(points)),
	)
}

engine_mapdb_get_physics_shape :: proc(
	entity_index: u32,
	index: u32,
	out: ^Map_DB_Physics_Shape,
) -> Map_DB_Service_Result {
	svc := map_db_service()
	if svc == nil || svc.get_physics_shape == nil do return Map_DB_Service_Result{error = .Service_Missing}
	return svc.get_physics_shape(entity_index, index, out)
}

// engine_mapdb_physics_shape_descs expands an entity's authoring shapes into
// Core.Physics_Shape_Desc array, returning how many were written.
engine_mapdb_physics_shape_descs :: proc(
	authoring_index: u32,
	out: [^]Physics_Shape_Desc,
	capacity: u32,
) -> u32 {
	svc := map_db_service()
	if svc == nil || svc.physics_shape_descs == nil do return 0
	return svc.physics_shape_descs(authoring_index, out, capacity)
}

@(private)
map_db_physics_service :: proc() -> ^Map_DB_Physics_Service_ABI {
	return service_abi(MAPDB_PHYSICS_SERVICE_NAME, Map_DB_Physics_Service_ABI)
}

// engine_mapdb_remove_entity_physics clears an entity's physics authoring
// header. The immutable document shape/point arrays stay allocated.
engine_mapdb_remove_entity_physics :: proc(entity_index: u32) -> Map_DB_Service_Result {
	svc := map_db_physics_service()
	if svc == nil || svc.remove_entity_physics == nil {
		return Map_DB_Service_Result{error = .Service_Missing}
	}
	return svc.remove_entity_physics(entity_index)
}

engine_mapdb_physics_constraint_count :: proc() -> u32 {
	svc := map_db_physics_service()
	if svc == nil || svc.physics_constraint_count == nil do return 0
	return svc.physics_constraint_count()
}

engine_mapdb_physics_constraint_at :: proc(
	index: u32,
	out: ^Map_DB_Physics_Constraint,
) -> Map_DB_Service_Result {
	svc := map_db_physics_service()
	if svc == nil || svc.physics_constraint_at == nil {
		return Map_DB_Service_Result{error = .Service_Missing}
	}
	return svc.physics_constraint_at(index, out)
}


engine_mapdb_physics_constraint_add :: proc(
	constraint: Map_DB_Physics_Constraint,
) -> (Map_DB_Service_Result, u32) {
	svc := map_db_physics_service()
	if svc == nil || svc.physics_constraint_add == nil {
		return Map_DB_Service_Result{error = .Service_Missing}, 0
	}
	return svc.physics_constraint_add(constraint)
}

engine_mapdb_physics_constraint_set :: proc(
	index: u32,
	constraint: Map_DB_Physics_Constraint,
) -> Map_DB_Service_Result {
	svc := map_db_physics_service()
	if svc == nil || svc.physics_constraint_set == nil {
		return Map_DB_Service_Result{error = .Service_Missing}
	}
	return svc.physics_constraint_set(index, constraint)
}

engine_mapdb_physics_constraint_remove :: proc(index: u32) -> Map_DB_Service_Result {
	svc := map_db_physics_service()
	if svc == nil || svc.physics_constraint_remove == nil {
		return Map_DB_Service_Result{error = .Service_Missing}
	}
	return svc.physics_constraint_remove(index)
}

engine_mapdb_set_entity_physics_asset :: proc(
	entity_index: u32,
	source: string,
	skeleton_hash: u64,
) -> Map_DB_Service_Result {
	svc := map_db_physics_service()
	if svc == nil || svc.set_entity_physics_asset == nil {
		return Map_DB_Service_Result{error = .Service_Missing}
	}
	return svc.set_entity_physics_asset(entity_index, source, skeleton_hash)
}
