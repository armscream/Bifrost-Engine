// Engine/src/Core/sdk_renderer_service.odin
package Core

// One 3D view pane: a window-normalised rect (0..1, top-left origin), the
// camera used for the pane, and the debug view that pane composites. Panes are
// authored by the editor and rendered by the renderer; a zero count keeps the
// legacy single clipped view.
Renderer_View_Pane :: struct {
	rect:       [4]f32,
	camera:     Camera_Desc,
	debug_view: u8,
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
	// Extraction world selection, appended so the ABI is never reordered.
	// In-editor PIE swaps the renderer onto the local client view world and
	// restores the editor world when the session stops.
	set_world:    proc(world: rawptr) -> bool,
	active_world: proc() -> rawptr,
	// Shaped micro-decal stamp, appended so the ABI is never reordered. Same as
	// terrain_decal_stamp with a 0..1 shoulder that flattens the falloff core.
	terrain_decal_stamp_shaped: proc(
		world_x: f32,
		world_z: f32,
		radius: f32,
		normal_x: f32,
		normal_z: f32,
		depth: f32,
		strength: f32,
		shoulder: f32,
	) -> bool,
	// Split-view panes, appended so the ABI is never reordered. A zero count
	// restores the legacy single clipped scene pass.
	set_view_panes: proc(panes: [^]Renderer_View_Pane, count: u32),
	// Per-region terrain decals and textured decals, appended so the ABI is never
	// reordered. The `_at` entries address a terrain renderer instance (0 is the
	// active region); textured marks store a bindless texture index and blend the
	// sampled albedo over the normal-depth mark.
	terrain_decals_configure_at: proc(
		index: u32,
		origin_x: f32,
		origin_z: f32,
		span: f32,
		resolution: u32,
	) -> bool,
	terrain_decal_stamp_shaped_at: proc(
		index: u32,
		world_x: f32,
		world_z: f32,
		radius: f32,
		normal_x: f32,
		normal_z: f32,
		depth: f32,
		strength: f32,
		shoulder: f32,
	) -> bool,
	terrain_decal_stamp_textured_at: proc(
		index: u32,
		world_x: f32,
		world_z: f32,
		radius: f32,
		rotation: f32,
		normal_x: f32,
		normal_z: f32,
		depth: f32,
		strength: f32,
		shoulder: f32,
		texture_index: u32,
	) -> bool,
	terrain_decals_clear_at: proc(index: u32),
	// reload_material re-reads a cooked material container (`materials/materials.bmat`)
	// and updates its GPU material slots in place, so a material graph rebake is
	// visible on existing mesh instances without reloading the model. Appended so
	// the ABI is never reordered.
	reload_material: proc(path: [^]u8, len: u32) -> bool,
	// Per-map atmosphere and volumetric fog look. Appended so older ABI offsets
	// stay valid; the map service mirrors the authored .bmap sections through
	// these setters on load.
	atmosphere_settings:        proc(out: ^Atmosphere_Settings),
	set_atmosphere_settings:    proc(settings: ^Atmosphere_Settings),
	volumetric_fog_settings:    proc(out: ^Volumetric_Fog_Settings),
	set_volumetric_fog_settings: proc(settings: ^Volumetric_Fog_Settings),
	// Per-map climate drivers the renderer conditions the day weather and
	// solar arc on. Appended so older ABI offsets stay valid.
	climate_settings:           proc(out: ^Climate_Settings),
	set_climate_settings:       proc(settings: ^Climate_Settings),
	// Transient editor/harness weather preview (clock scrub and forced drivers).
	// Never serialized; appended so older ABI offsets stay valid.
	weather_preview_settings:     proc(out: ^Weather_Preview_Settings),
	set_weather_preview_settings: proc(settings: ^Weather_Preview_Settings),
	// Current frame's resolved weather snapshot for audio, gameplay and scripts.
	// Appended so older ABI offsets stay valid.
	weather_state:                proc(out: ^Weather_Runtime_State),
	// Textured editor preview meshes. overlay_preview_textures_set replaces the
	// shared preview texture list (sampled by Overlay_Preview_Vertex), and
	// overlay_layer_preview_mesh_set writes one preview layer with the full
	// textured vertex layout. Appended so older ABI offsets stay valid.
	overlay_preview_textures_set:    proc(textures: [^]Overlay_Preview_Texture, count: u32) -> bool,
	overlay_layer_preview_mesh_set:  proc(layer: u32, vertices: [^]Overlay_Preview_Vertex, count: u32) -> bool,
	overlay_layer_preview_mesh_clear: proc(layer: u32),
}

@(private)
renderer_service :: proc() -> ^Renderer_Service_ABI {
	return service_abi(RENDERER_SERVICE_NAME, Renderer_Service_ABI)
}

engine_get_asset_root :: proc() -> string {
	return project_settings_get().asset_root_absolute
}

// engine_get_startup_map returns the project's startup map name (the cooked
// <asset_root>/maps/<name>.bmap loaded at boot). The application may still
// override it with BF_MAP for one-off test runs.
engine_get_startup_map :: proc() -> string {
	return project_settings_get().startup_map
}

engine_camera_create :: proc(desc: ^Camera_Desc) -> Entity_Handle {
	svc := renderer_service()
	if svc == nil || svc.camera_create == nil do return ENTITY_HANDLE_INVALID
	return svc.camera_create(desc)
}

engine_camera_destroy :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil || svc.camera_destroy == nil do return false
	return svc.camera_destroy(entity)
}

engine_camera_update :: proc(entity: Entity_Handle, desc: ^Camera_Desc) -> bool {
	svc := renderer_service()
	if svc == nil || svc.camera_update == nil do return false
	return svc.camera_update(entity, desc)
}

engine_camera_set_active :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil || svc.camera_set_active == nil do return false
	return svc.camera_set_active(entity)
}

engine_camera_set_main :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil || svc.camera_set_main == nil do return false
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
	if svc == nil || svc.light_create == nil do return ENTITY_HANDLE_INVALID
	return svc.light_create(desc)
}

engine_light_destroy :: proc(entity: Entity_Handle) -> bool {
	svc := renderer_service()
	if svc == nil || svc.light_destroy == nil do return false
	return svc.light_destroy(entity)
}

engine_light_update :: proc(entity: Entity_Handle, desc: ^Light_Desc) -> bool {
	svc := renderer_service()
	if svc == nil || svc.light_update == nil do return false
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
	if svc != nil && svc.set_viewport != nil do svc.set_viewport(w, h)
}

engine_scene_bounds :: proc(min, max: ^[3]f32) -> bool {
	svc := renderer_service()
	if svc == nil || svc.scene_bounds == nil do return false
	return svc.scene_bounds(min, max)
}

engine_renderer_stats :: proc(out: ^Renderer_Stats) -> bool {
	svc := renderer_service()
	if svc == nil || svc.stats == nil do return false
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

// engine_terrain_decal_stamp_shaped is the shoulder-aware sibling of
// engine_terrain_decal_stamp. Older renderers without the shaped entry fall
// back to the fixed smooth falloff.
engine_terrain_decal_stamp_shaped :: proc(
	world_x, world_z, radius: f32,
	normal_x, normal_z, depth, strength, shoulder: f32,
) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	if svc.terrain_decal_stamp_shaped != nil {
		return svc.terrain_decal_stamp_shaped(
			world_x, world_z, radius, normal_x, normal_z, depth, strength, shoulder,
		)
	}
	if svc.terrain_decal_stamp == nil do return false
	return svc.terrain_decal_stamp(world_x, world_z, radius, normal_x, normal_z, depth, strength)
}

engine_terrain_decals_clear :: proc() {
	svc := renderer_service()
	if svc != nil && svc.terrain_decals_clear != nil do svc.terrain_decals_clear()
}

engine_terrain_decals_configure_at :: proc(
	index: u32,
	origin_x, origin_z, span: f32,
	resolution: u32,
) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	if svc.terrain_decals_configure_at != nil {
		return svc.terrain_decals_configure_at(index, origin_x, origin_z, span, resolution)
	}
	if index == 0 && svc.terrain_decals_configure != nil {
		return svc.terrain_decals_configure(origin_x, origin_z, span, resolution)
	}
	return false
}

engine_terrain_decal_stamp_shaped_at :: proc(
	index: u32,
	world_x, world_z, radius, normal_x, normal_z, depth, strength, shoulder: f32,
) -> bool {
	svc := renderer_service()
	if svc == nil do return false
	if svc.terrain_decal_stamp_shaped_at != nil {
		return svc.terrain_decal_stamp_shaped_at(
			index, world_x, world_z, radius, normal_x, normal_z, depth, strength, shoulder,
		)
	}
	if index == 0 && svc.terrain_decal_stamp_shaped != nil {
		return svc.terrain_decal_stamp_shaped(
			world_x, world_z, radius, normal_x, normal_z, depth, strength, shoulder,
		)
	}
	return false
}

engine_terrain_decal_stamp_textured_at :: proc(
	index: u32,
	world_x, world_z, radius, rotation, normal_x, normal_z, depth, strength, shoulder: f32,
	texture_index: u32,
) -> bool {
	svc := renderer_service()
	if svc == nil || svc.terrain_decal_stamp_textured_at == nil do return false
	return svc.terrain_decal_stamp_textured_at(
		index, world_x, world_z, radius, rotation, normal_x, normal_z, depth, strength,
		shoulder, texture_index,
	)
}

engine_terrain_decals_clear_at :: proc(index: u32) {
	svc := renderer_service()
	if svc == nil do return
	if svc.terrain_decals_clear_at != nil {
		svc.terrain_decals_clear_at(index)
	} else if index == 0 && svc.terrain_decals_clear != nil {
		svc.terrain_decals_clear()
	}
}

engine_renderer_debug_settings :: proc(out: ^Renderer_Debug_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.debug_settings == nil do return false
	svc.debug_settings(out)
	return true
}

engine_renderer_set_debug_view :: proc(view: Debug_View) {
	svc := renderer_service()
	if svc != nil && svc.set_debug_view != nil do svc.set_debug_view(view)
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
	if svc == nil || svc.get_debug_view == nil do return .Off
	return svc.get_debug_view()
}

engine_renderer_set_debug_settings :: proc(settings: ^Renderer_Debug_Settings) {
	svc := renderer_service()
	if svc == nil || settings == nil || svc.set_debug_settings == nil do return
	svc.set_debug_settings(settings)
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

engine_renderer_atmosphere_settings :: proc(out: ^Atmosphere_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.atmosphere_settings == nil do return false
	svc.atmosphere_settings(out)
	return true
}

engine_renderer_set_atmosphere_settings :: proc(settings: ^Atmosphere_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_atmosphere_settings == nil do return false
	svc.set_atmosphere_settings(settings)
	return true
}

engine_renderer_volumetric_fog_settings :: proc(out: ^Volumetric_Fog_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.volumetric_fog_settings == nil do return false
	svc.volumetric_fog_settings(out)
	return true
}

engine_renderer_set_volumetric_fog_settings :: proc(settings: ^Volumetric_Fog_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_volumetric_fog_settings == nil do return false
	svc.set_volumetric_fog_settings(settings)
	return true
}

engine_renderer_climate_settings :: proc(out: ^Climate_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.climate_settings == nil do return false
	svc.climate_settings(out)
	return true
}

engine_renderer_set_climate_settings :: proc(settings: ^Climate_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_climate_settings == nil do return false
	svc.set_climate_settings(settings)
	return true
}

engine_renderer_weather_preview_settings :: proc(out: ^Weather_Preview_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.weather_preview_settings == nil do return false
	svc.weather_preview_settings(out)
	return true
}

engine_renderer_set_weather_preview_settings :: proc(settings: ^Weather_Preview_Settings) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_weather_preview_settings == nil do return false
	svc.set_weather_preview_settings(settings)
	return true
}

engine_renderer_weather_state :: proc(out: ^Weather_Runtime_State) -> bool {
	svc := renderer_service()
	if svc == nil || svc.weather_state == nil || out == nil do return false
	svc.weather_state(out)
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

engine_renderer_set_world :: proc(world: rawptr) -> bool {
	svc := renderer_service()
	if svc == nil || svc.set_world == nil do return false
	return svc.set_world(world)
}

engine_renderer_active_world :: proc() -> rawptr {
	svc := renderer_service()
	if svc == nil || svc.active_world == nil do return nil
	return svc.active_world()
}

