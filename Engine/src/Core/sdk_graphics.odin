// Engine/src/Core/sdk_graphics.odin
package Core

import "core:math"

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

// Environment light multiplier: 1 is the baked environment, 0 blacks the sky
// and environment lighting out.
AMBIENT_LIGHT_DEFAULT :: f32(1.0)

// Quality_Preset is the hardware-aware quality tier. Auto resolves from the
// device profile (integrated/low devices select Low; discrete devices keep the
// authored project settings). Low/Medium/High/Epic are explicit tiers.
Quality_Preset :: enum u8 {
	Auto,
	Low,
	Medium,
	High,
	Epic,
	Custom,
}

// quality_preset_name is the TOML/debug spelling of a quality tier.
quality_preset_name :: proc(preset: Quality_Preset) -> string {
	switch preset {
	case .Auto:   return "Auto"
	case .Low:    return "Low"
	case .Medium: return "Medium"
	case .High:   return "High"
	case .Epic:   return "Epic"
	case .Custom: return "Custom"
	}
	return "Auto"
}

// quality_preset_from_string parses the menu/env names accepted by
// BF_GPU_PRESET and project tooling. Unknown names return .Auto.
quality_preset_from_string :: proc(name: string) -> Quality_Preset {
	switch name {
	case "low", "Low":       return .Low
	case "medium", "Medium": return .Medium
	case "high", "High":     return .High
	case "epic", "Epic":     return .Epic
	case "custom", "Custom": return .Custom
	case:                     return .Auto
	}
}

// TERRAIN_VIEW_DISTANCE_CHUNKS_DEFAULT is the fallback authored view distance in
// world chunks (80 * 64 m = 5120 m) when a project authored none.
TERRAIN_VIEW_DISTANCE_CHUNKS_DEFAULT :: f32(80.0)

// terrain_view_distance_fraction maps a quality tier onto the authored terrain
// view distance. Fractions are applied in chunk units by the terrain renderer.
terrain_view_distance_fraction :: proc(preset: Quality_Preset) -> f32 {
	switch preset {
	case .Low:    return 0.35
	case .Medium: return 0.60
	case .High:   return 1.0
	case .Epic:   return 1.5
	case .Auto, .Custom:
	}
	return 1.0
}

// Graphics_Settings is the user-facing graphics configuration: the knobs a
// game's options menu exposes. The renderer mirrors it into
// GPU_Runtime_Settings and applies it through the renderer service. Fields
// that need a renderer restart say so in their comment.
Graphics_Settings :: struct {
	// Hardware-aware quality tier. Auto resolves to Low on integrated/low-end
	// devices and preserves authored settings on discrete GPUs.
	quality_preset:        Quality_Preset,
	// Effective preset after Auto resolution (informational).
	quality_preset_resolved: Quality_Preset,

	// --- PRESENTATION ---
	// Internal render resolution as a fraction of the swapchain extent
	// (0.25 .. 2.0). Below 1 the composite upscales to the swapchain; above 1
	// it supersamples and resolves down with box filtering.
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
	// Screen-space sun contact shadows: depth-marched fine shadow detail that
	// complements CSM/PCSS. Forces the geometry depth prepass; no cost when off.
	sun_contact_shadows:  bool,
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

	// --- ENVIRONMENT ---
	// Scales the visible sky, environment IBL and the environment-derived key
	// light. Useful for dark HDRs that read too bright at the calibrated exposure.
	ambient_light: f32,

	// --- TERRAIN (applied live) ---
	// Terrain draw distance in metres. The renderer's clipmap keeps level 0 (the
	// near field) always and drops coarser levels whose ring starts beyond this
	// distance; 0 disables the distance cull. The terrain view distance is the
	// single view-distance authority: fog and shadow distance derive from it too.
	terrain_quality:      Terrain_Quality,
	// Authored terrain view distance in world chunks. Quality presets scale this
	// by terrain_view_distance_fraction; terrain_view_distance is the effective
	// metres the renderer consumes.
	terrain_view_distance_chunks: f32,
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
// distance and LOD bias. View distance is authored and applied in world chunks
// (`chunk_edge` metres per chunk); each preset scales the authored chunk count by
// its quality fraction. The terrain view distance is the single view-distance
// authority: fog and shadow distance derive from it too. .Custom leaves the
// fields untouched.
graphics_settings_set_terrain_quality :: proc(
	settings: ^Graphics_Settings,
	quality: Terrain_Quality,
	chunk_edge: f32 = 0,
	base_chunks: f32 = 0,
) {
	if settings == nil do return
	settings.terrain_quality = quality
	if quality == .Custom do return

	// Lower presets deliberately bias one/two LOD levels coarser. This composes
	// with the authored mesh detail rather than replacing it, so the slider still
	// controls the base density at every preset.
	settings.terrain_lod_bias = graphics_settings_terrain_lod_bias(quality)

	edge := chunk_edge > 0 ? chunk_edge : TERRAIN_QUALITY_DEFAULT_CHUNK_EDGE
	base := base_chunks > 0 ? base_chunks : settings.terrain_view_distance_chunks
	if base <= 0 && chunk_edge > 0 && settings.terrain_view_distance > 0 {
		base = settings.terrain_view_distance / chunk_edge
	}
	if base <= 0 do base = TERRAIN_VIEW_DISTANCE_CHUNKS_DEFAULT
	settings.terrain_view_distance_chunks = base

	fraction: f32
	switch quality {
	case .Inherit, .Off:
		fraction = 0
	case .Low:
		fraction = 0.35
	case .Medium:
		fraction = 0.60
	case .High:
		fraction = 1.0
	case .Custom:
		return
	}

	settings.terrain_view_distance = base * fraction * edge

	// Single view-distance authority: when terrain is drawn to a view distance,
	// the shadow far plane must not stop short of it or the edge shows as a void.
	if settings.terrain_view_distance > 0 {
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

// Overlay_Preview_Vertex is a triangle vertex for an editor preview mesh that
// can sample a preview texture. texture_index is 1-based into the published
// preview texture list; 0 means the vertex is untextured. alpha_test discards
// fragments whose sampled texture alpha is below 0.5 (leaf cards).
Overlay_Preview_Vertex :: struct {
	position:      [3]f32,
	texture_index: u32,
	color:         [4]f32,
	uv:            [2]f32,
	alpha_test:    u32,
	pad:           u32,
}

// Overlay_Preview_Texture is one RGBA8 preview texture, tightly packed rows from
// top to bottom. The renderer resamples it to its fixed preview texture size.
Overlay_Preview_Texture :: struct {
	width:  u32,
	height: u32,
	pixels: [^]u8,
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

