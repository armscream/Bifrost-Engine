// Engine/src/Core/project_settings.odin
//
// The single source of truth for project configuration.
//
// Project/config/project.toml is read by three consumers that MUST agree:
//   - the engine at startup (runtime renderer behaviour),
//   - the asset converter, texture baker and bmap baker (cook-time
//     content decisions),
//   - the build tool (rbs), which regenerates a default file when one is
//     missing.
//
// The file has four sections with distinct ownership:
//   renderer_settings  runtime renderer behaviour only
//   asset_pipeline     cook-time content decisions
//   spatial_settings   chunk / cell configuration
//   ecs_settings       runtime world / component-table capacities
//
// Core owns the parser, the serializer and the in-memory view. No tool
// keeps its own TOML parser and no module defines a parallel settings
// struct.

package Core

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

import toml "../dependencies/toml_parser"
import ts "../dependencies/toml_serializer"

// ============================================================================
// RENDERER (RUNTIME) SETTINGS
// ============================================================================
//
// Runtime knobs only. Anything that changes the bytes of a cooked asset
// belongs in Asset_Pipeline_Settings (see asset_pipeline.odin) instead -
// mixing the two makes the cook manifest hash meaningless.
//
// In-process, read-only data; not behind any ABI.

Renderer_Settings :: struct {
	// --- WINDOW ---
	Window_Width:  u32,
	Window_Height: u32,

	// --- RENDER RESOLUTION ---
	// Internal render resolution as a fraction of the swapchain extent
	// (0.25 .. 1.0). Geometry, lighting and bloom render at this scale and the
	// composite upscales to the swapchain; the swapchain itself always stays
	// full-size. Lower values cut the per-shaded-pixel cost of forward+
	// shading and post-processing roughly quadratically.
	render_scale: f32,

	// --- LOD SELECTION ---
	// Screen-size LOD bias. 0 keeps the neutral projection heuristic.
	lod_bias: f32,

	// --- SHADOWS ---
	// Directional shadow-map PCF taps per shaded pixel: 0 (no shadow term),
	// 1, 4 or 9. 9 is the full 3x3 kernel and also enables the wide
	// enclosure-AO tap set; 4 is a 2x2 cross; 1 is a single tap.
	shadow_pcf_taps: u32,
	// Far view depth covered by the cascade chain. The last cascade ends here
	// and the renderer fades to unshadowed beyond it.
	shadow_max_distance: f32,
	// Apparent angular diameter of the sun in degrees. PCSS derives the
	// penumbra from this and the receiver/blocker depth difference.
	shadow_light_angular_deg: f32,
	// Artistic multiplier on the sun's angular size. 1 is physical; larger
	// values widen the penumbra without changing the light direction.
	shadow_softness: f32,
	// Fraction of each cascade's depth range used to dither between adjacent
	// cascades. 0 disables the band.
	shadow_blend_band: f32,

	// Keep the directional shadow map across frames while the sun, the scene
	// and the view are unchanged. The map is fitted to the scene bounds and
	// filled from the camera-culled command set, so a static view reuses it
	// instead of re-rendering every caster.
	static_shadow_cache: bool,

	// --- GEOMETRY PASSES ---
	// Depth-only prepass before the opaque shading pass. Depth is filled first
	// and the shading pass then tests LESS_OR_EQUAL without writing depth, so
	// each covered pixel is shaded once instead of once per covered fragment.
	// Costs a second vertex pass, so it can lose on vertex-bound scenes.
	depth_prepass: bool,

	// --- SHADING ---
	// Widen roughness by the screen-space normal variance so normal-mapped
	// specular highlights do not sparkle at distance. Cheap (two derivatives +
	// a sqrt) and recommended on; off keeps the raw BRDF for A/B runs.
	specular_antialiasing: bool,

	// --- PRESENTATION ---
	// Present mode preference. Changing it recreates the swapchain.
	vsync: Vsync_Mode,
	// Optional frame-rate cap in frames per second; 0 = uncapped. Enforced
	// after present, so it still applies when vsync is off.
	frame_rate_limit: u32,

	// --- FRAME PIPELINING ---
	// Run the upload + culling chain on the dedicated compute queue, ahead of
	// the graphics submission. Enabled by default. The compute submission is
	// serialised behind the previous graphics submission (single-buffered
	// per-slot data), so it is safe on texture-streaming maps; BF_GPU_ASYNC_COMPUTE=0
	// disables it. Requires a compute queue family separate from graphics;
	// otherwise culling records on the graphics queue. Startup-only (needs a
	// renderer restart).
	async_compute_cull: bool,

	// --- ASSET STREAMING ---
	// Per-step budget for cooked asset reads (bytes) and CPU time (ms).
	asset_upload_budget_bytes: u32,
	asset_upload_budget_ms:    f32,

	// --- ENVIRONMENT ---
	// Filesystem path to the equirectangular HDR/EXR the renderer bakes its
	// environment cubemaps from. Empty falls back to BF_ENV_HDR, then the
	// conventional asset env directories, then the procedural sky. An absolute
	// path is recommended because the renderer's working directory is not the
	// project root.
	environment_hdr: string,

	// --- POST PROCESSING ---
	// Exposure/tonemap/bloom/AO/AA selection for the post chain. These are
	// runtime knobs, not cook-time content decisions.
	exposure_mode:  Exposure_Mode,
	exposure_ev:    f32,
	tonemap:        Tonemap_Mode,
	bloom:          bool,
	bloom_strength: f32,
	ao_mode:        Ambient_Occlusion_Mode,
	ao_radius:      f32,
	ao_intensity:   f32,
	ao_power:       f32,
	gtao_slices:    u32,
	gtao_steps:     u32,
	aa:             Anti_Aliasing_Mode,
	// CMAA2 only: extra-sharpness preset toggled at runtime from the Post panel.
	cmaa2_extra_sharpness: bool,
	// CMAA2 only: add depth-discontinuity edges for silhouette AA.
	cmaa2_geometry_edges: bool,
	// CMAA2 depth-edge relative threshold (see Post_Chain defaults).
	cmaa2_geometry_threshold: f32,
	// CMAA2 colour-edge threshold (lower = stronger AA).
	cmaa2_edge_threshold: f32,

	// --- HEIGHT FOG / AERIAL PERSPECTIVE ---
	// Analytic exponential height fog. Density 0 disables the term, so the
	// default project renders byte-identically to the pre-fog baseline.
	fog_density:      f32,
	fog_falloff:      f32,
	fog_base_height:  f32,
	fog_start:        f32,
	fog_max_distance: f32,
	fog_color:        [3]f32,
	fog_sun_scatter:  f32,
	fog_anisotropy:   f32,

	// --- COLOR GRADING / CAMERA LOOK ---
	// Display-referred grade applied after tonemapping. Neutral values keep the
	// image unchanged; these are the project defaults for levels without an
	// authored post section.
	color_saturation: f32,
	color_contrast:   f32,
	color_brightness: f32,
	color_gamma:      f32,
	color_tint:       [3]f32,
	vignette_intensity: f32,
	vignette_radius:    f32,

	// --- PARTICLES ---
	particles_enabled: bool,
	// Total live instances across both blend buckets, per frame.
	particle_budget:   u32,
	// 0 = 50% of the authored per-emitter cap, 1 = 75%, 2 = 100%.
	particle_quality:  u32,

	// --- TERRAIN ---
	// Terrain draw distance in metres (the single view-distance authority: fog and
	// shadow far planes derive from it too). 0 disables the distance cull. Default
	// 5120 (~5 km). The clipmap keeps the near field and drops coarser levels whose
	// ring starts beyond this distance.
	terrain_view_distance: f32,
	// Mesh detail: the effective quadtree LOD subdivide ratio. It sets the
	// screen-space quad size at every LOD switch (a quad spans ~1/(32*ratio)
	// radians) and, below Core.TERRAIN_LOD_SUBDIVIDE_REFERENCE (0.5), also the
	// finest level emitted: each level below the reference doubles the near sample
	// spacing and quarters the near triangle count uniformly, so lowering the mesh
	// detail slider visibly reduces triangles close to the camera. 2.0 tessellates
	// distant terrain as finely as the near field at ~16x the triangle count of
	// 0.5; 0.35 is the old baseline. Default 0.5.
	terrain_lod_subdivide: f32,
	// Max render-chunk world size in cells (0 = auto, ~256 m edge, clamped to the
	// 2048-chunk budget). Smaller values split coarse far leaves into more chunks so
	// fewer straddle the frustum and draw off-screen geometry, at the cost of finer
	// far tessellation (each leaf is a fixed 32x32-quad grid).
	terrain_chunk_cells: f32,
	// Tiled .bmap terrain policy (TERRAIN_TILES, section 11). `base_step` is the
	// authored-cell spacing of the base mip (2 = 2 m samples on a 1 m grid);
	// `format` is 0 = F32 (lossless) or 1 = U16 (per-tile min/max, ~1.07 GB for
	// 40 km at 2 m); `tile_cells` is the samples per tile edge for every mip.
	// Worlds <= TERRAIN_FLAT_MAX_CELLS still save the flat section.
	terrain_tile_base_step: u32,
	terrain_tile_format:    u32,
	terrain_tile_cells:     u32,
}

Spatial_Settings :: struct {
	cubic:      bool, // true = 3D, false = 2D (square).
	chunk_size: u32, // cells per chunk axis
	cell_size:  f32, // world meters per cell

	// --- STREAMING CONTROLLER ---
	// Keep every chunk within `stream_radius_chunks` of the viewer loaded, plus
	// any chunk whose bounds intersect the view frustum within `view_distance`
	// metres. Loads and unloads are queued FIFO and bounded per frame. A zero
	// radius keeps only frustum chunks; a zero `view_distance` disables frustum
	// streaming.
	stream_enabled:       bool,
	stream_radius_chunks: u32,
	view_distance:        f32,
	loads_per_frame:      u32,
	unloads_per_frame:    u32,
	stream_frustum:       bool,
}

// spatial_chunk_edge converts the project's chunk grid to world metres: one
// chunk spans `chunk_size` cells of `cell_size` metres. This is the only
// definition of the conversion; the streamer, the map baker and the editor's
// chunk panels all call it. Zero or invalid input returns 0, which callers
// treat as "not configured".
spatial_chunk_edge :: proc(chunk_size: u32, cell_size: f32) -> f32 {
	if chunk_size == 0 || !(cell_size > 0) do return 0
	return f32(chunk_size) * cell_size
}

// ECS_Settings governs the runtime BF_ECS world allocation. Streaming a map
// spawns one entity per imported instance, so the component-table capacity has
// to cover the streamed entity count plus the entities the game and renderer
// create afterwards (camera, lights, ...).
//
// `builtin_component_capacity = 0` follows `entity_capacity`. A nonzero value
// is clamped up to `entity_capacity`, so a project cannot configure tables
// smaller than the world it streams into.
ECS_Settings :: struct {
	entity_capacity:           u32,
	builtin_component_capacity: u32,
}

//* PROJECT SETTINGS (TOML)
Project_Settings :: struct {
	project_name:      string,
	version:           Version,
	renderer_settings: Renderer_Settings,
	asset_pipeline:    Asset_Pipeline_Settings,
	spatial_settings:  Spatial_Settings,
	ecs_settings:      ECS_Settings,
	// asset_root is the configured (possibly relative) directory that
	// cooked runtime assets resolve against. Serialized to project.toml.
	asset_root:        string,
	// startup_map is the cooked map name the runtime loads at boot, resolved
	// as <asset_root>/maps/<startup_map>.bmap. BF_MAP overrides it for a
	// single run. Serialized to project.toml.
	startup_map:       string,
	// asset_root_absolute is the resolved absolute path, produced once by
	// load_project_settings. DLLs read it through
	// project_settings_from_lib; the runtime loader never re-resolves.
	asset_root_absolute: string,
	modules:           [dynamic]Component_Project_Entry,
	extensions:        [dynamic]Component_Project_Entry,
	plugins:           [dynamic]Component_Project_Entry,
}

// Project_Module / Project_Extension / Project_Plugin are now
// Component_Project_Entry under the hood. Kept as type aliases so
// any existing call sites that named the old types still compile.
Project_Module :: Component_Project_Entry
Project_Extension :: Component_Project_Entry
Project_Plugin :: Component_Project_Entry

// ===============================
//* GLOBAL STATE
//
// Engine-owned singleton. All manager init/destroy is driven from
// engine.init / engine.destroy in engine.odin.
//
// The pointer returned by project_settings_get points at the live
// global; callers MUST NOT mutate the dynamic-array fields directly.
// Mutation goes through engine.init's setup path or through the
// settings API (load_project_settings / save_project_settings).
// ===============================

GLOBAL_PROJECT_SETTINGS := Project_Settings{}

// project_settings_get returns a pointer to the engine's live
// Project_Settings. Read-only by convention; the underlying slices may
// be replaced by engine.init's setup phase.
project_settings_get :: proc() -> ^Project_Settings {
	return &GLOBAL_PROJECT_SETTINGS
}

// renderer_settings_get returns a pointer to the live Renderer_Settings.
// Read-only by convention. Modules (most commonly the renderer) read this
// at activate() to drive device / swapchain / pipeline choices.
//
// IMPORTANT: this proc reads Core package globals. A DLL that imports
// Core has its OWN copy of those globals - it would see zeros. DLLs must
// call `renderer_settings_from_lib(ctx)` with the Lib_Context the engine
// passed them; that path goes through lib_context_query into engine
// memory.
renderer_settings_get :: proc() -> ^Renderer_Settings {
	return &project_settings_get().renderer_settings
}

// renderer_settings_from_lib looks up the project's Renderer_Settings via
// the supplied Lib_Context (the ABI struct every DLL receives). This is
// the path DLLs must use - `renderer_settings_get()` reads Core's
// per-DLL globals, which are zero; `renderer_settings_from_lib()` reads
// the engine-owned settings via the user_data pointer the engine passes
// to each DLL.
//
// Returns nil if the interface is not exposed (which would indicate the
// engine wasn't built with project_settings support, or the user_data
// pointer was malformed).
renderer_settings_from_lib :: proc(lib_ctx: ^Lib_Context) -> ^Renderer_Settings {
	ps := project_settings_from_lib(lib_ctx)
	if ps == nil do return nil
	return &ps.renderer_settings
}

// project_settings_from_lib returns the engine-owned Project_Settings via
// the supplied Lib_Context. This is the only correct path for DLLs; the
// per-DLL Core package globals are zero copies.
project_settings_from_lib :: proc(lib_ctx: ^Lib_Context) -> ^Project_Settings {
	if lib_ctx == nil do return nil
	raw := lib_context_query(
		lib_ctx,
		CORE_LIB_INTERFACE_PROJECT_SETTINGS,
		PROJECT_SETTINGS_API_VERSION,
	)
	if raw == nil do return nil
	return cast(^Project_Settings)raw
}

// TODO(settings-mutation): provide a proper mutation API
// (project_settings_set_module, project_settings_remove_extension, etc.)
// so the editor and rbs-driven workflows can edit the live settings
// without reaching into the global. The current API is intentionally
// read-only outside of engine.init.

// ========================
//* DEFAULT PROJECT SETTINGS
//
// `inject_default_project_settings` is exposed publicly so the build tool
// (Project/rbs/rbs.odin) can seed Core's in-memory defaults when
// project.toml is missing on disk. The build tool then writes those
// defaults back to Project/config/project.toml via
// `render_project_settings_toml` so the engine can find them at next
// startup.
// ========================

DEFAULT_RENDERER_SETTINGS := Renderer_Settings {
	Window_Width  = 1280,
	Window_Height = 720,
	render_scale = 1.0,
	lod_bias = 0.0,
	// Medium preset (shadow_pcf_taps 4 -> 3 cascades, 12 PCSS taps). See
	// shadow_cascade_count_for_taps; higher presets cost a full caster re-render
	// per cascade and are opt-in.
	shadow_pcf_taps = 4,
	shadow_max_distance = 200.0,
	shadow_light_angular_deg = 0.53,
	shadow_softness = 4.0,
	shadow_blend_band = 0.10,
	asset_upload_budget_bytes = 33554432,
	asset_upload_budget_ms    = 4.0,
	async_compute_cull = true,
	static_shadow_cache = true,
	// Temporal N-1 occlusion: cull against the previous frame's Hi-Z pyramid
	// and rebuild it from this frame's depth at end of frame. The alternative
	// (depth_prepass) renders the entire opaque frustum set a full extra time
	// to seed a current-frame pyramid; measured ~3.4x slower on Bistro, so it is
	// opt-in.
	depth_prepass = false,
	specular_antialiasing = true,
	vsync = .Mailbox,
	frame_rate_limit = 0,
	environment_hdr = "",
	exposure_mode  = .Environment,
	exposure_ev    = 2.0,
	tonemap        = .Aces,
	bloom          = true,
	bloom_strength = 0.30,
	ao_mode        = .GTAO,
	ao_radius      = 1.0,
	ao_intensity   = 1.25,
	ao_power       = 1.0,
	gtao_slices    = 4,
	gtao_steps     = 7,
	aa             = .Off,
	cmaa2_extra_sharpness = false,
	cmaa2_geometry_edges = false,
	cmaa2_geometry_threshold = 0.02,
	cmaa2_edge_threshold = 0.05,
	fog_density      = 0.0,
	fog_falloff      = 0.02,
	fog_base_height  = 0.0,
	fog_start        = 0.0,
	fog_max_distance = 500.0,
	fog_color        = {0.55, 0.65, 0.82},
	fog_sun_scatter  = 1.0,
	fog_anisotropy   = 0.6,
	color_saturation = 1.0,
	color_contrast   = 1.0,
	color_brightness = 0.0,
	color_gamma      = 1.0,
	color_tint       = {1.0, 1.0, 1.0},
	vignette_intensity = 0.0,
	vignette_radius    = 0.75,
	particles_enabled = true,
	particle_budget   = 4096,
	particle_quality  = 1,
	terrain_view_distance = 5120.0,
	terrain_lod_subdivide = 0.5,
	terrain_chunk_cells    = 0,
	terrain_tile_base_step = 2,
	terrain_tile_format    = 1,
	terrain_tile_cells     = 1024,
}

// DEFAULT_ASSET_ROOT is relative to the project root (the directory that
// holds `config/`). "import" therefore resolves to <project>/import.
DEFAULT_ASSET_ROOT :: "import"

// DEFAULT_STARTUP_MAP is the lightweight verification scene the bmap_baker
// cooks from Project/import/scenes/FlightHelmet. Projects override it in
// project.toml; an empty value disables the boot-time map load.
DEFAULT_STARTUP_MAP :: "FlightHelmet"

DEFAULT_SPATIAL_SETTINGS := Spatial_Settings {
	cubic                = false,
	chunk_size           = 16,
	cell_size            = 4,
	stream_enabled       = true,
	stream_radius_chunks = 2,
	view_distance        = 256,
	loads_per_frame      = 4,
	unloads_per_frame    = 4,
	stream_frustum       = true,
}

DEFAULT_ECS_SETTINGS := ECS_Settings {
	entity_capacity            = 65_536,
	builtin_component_capacity = 0, // follow entity_capacity
}

// sanitize_ecs_settings keeps the world capacities coherent. A zero entity
// capacity falls back to the default; a component capacity below the entity
// capacity would fail the first streamed map, so it falls back to "follow
// entity capacity" with a warning instead.
@(private)
sanitize_ecs_settings :: proc(s: ^ECS_Settings) {
	if s == nil do return
	if s.entity_capacity == 0 {
		s.entity_capacity = DEFAULT_ECS_SETTINGS.entity_capacity
	}
	if s.builtin_component_capacity != 0 && s.builtin_component_capacity < s.entity_capacity {
		log.warnf(
			"[Core] ecs_settings.builtin_component_capacity (%d) is below entity_capacity (%d); using entity_capacity",
			s.builtin_component_capacity, s.entity_capacity,
		)
		s.builtin_component_capacity = 0
	}
}

@(private)
sanitize_spatial_settings :: proc(s: ^Spatial_Settings) {
	if s == nil do return
	// A zero per-frame budget would stall the FIFO queues forever; treat it as
	// "use the default" rather than "never stream".
	if s.loads_per_frame == 0 do s.loads_per_frame = DEFAULT_SPATIAL_SETTINGS.loads_per_frame
	if s.unloads_per_frame == 0 do s.unloads_per_frame = DEFAULT_SPATIAL_SETTINGS.unloads_per_frame
	if s.view_distance < 0 do s.view_distance = 0
}

@(private)
apply_default_scalars :: proc(s: ^Project_Settings) {
	s.renderer_settings = DEFAULT_RENDERER_SETTINGS
	s.asset_pipeline = DEFAULT_ASSET_PIPELINE_SETTINGS
	s.spatial_settings = DEFAULT_SPATIAL_SETTINGS
	s.ecs_settings = DEFAULT_ECS_SETTINGS
	s.asset_root = DEFAULT_ASSET_ROOT
	s.startup_map = DEFAULT_STARTUP_MAP
}

// inject_default_project_settings populates GLOBAL_PROJECT_SETTINGS with
// the engine's compile-time defaults. Exposed publicly so the build tool
// can persist a default project.toml when none exists on disk.
inject_default_project_settings :: proc() {
	s := &GLOBAL_PROJECT_SETTINGS
	s.project_name = "New Project"
	s.version = BASEVERSION
	apply_default_scalars(s)

	default_modules := []Project_Module {
		{name = "BF_GPU", version = BASEVERSION, enabled = true, required = true},
		{name = "BF_DAG", version = BASEVERSION, enabled = true, required = true},
		{name = "BF_ECS", version = BASEVERSION, enabled = true, required = true},
		{name = "BF_MapDB", version = BASEVERSION, enabled = true, required = true},
		{name = "BF_REP", version = BASEVERSION, enabled = false},
		{name = "BF_Input", version = BASEVERSION, enabled = true, required = true},
		{name = "BF_Miniaudio", version = BASEVERSION, enabled = false},
		{name = "BF_Box3D_Physics", version = BASEVERSION, enabled = false},
		{name = "ATLAS-RMGUI", version = BASEVERSION, enabled = false},
		{name = "BF_Scripting", version = BASEVERSION, enabled = false},
		{name = "BF_Editor", version = BASEVERSION, enabled = false},
		{name = "BF_ENet", version = BASEVERSION, enabled = false},
	}
	append(&s.modules, ..default_modules)

	default_extensions := []Project_Extension {
		{name = "BF_GPU_Mesh", version = BASEVERSION, enabled = false},
		{name = "BF_Editor_Level", version = Version{0, 1, 0}, enabled = true},
	}
	append(&s.extensions, ..default_extensions)

	default_plugins := []Project_Plugin {
		{name = "Example Plugin", version = BASEVERSION, enabled = false},
	}
	append(&s.plugins, ..default_plugins)
}

//* TOML LOAD

@(private)
project_config_path :: proc(allocator := context.allocator) -> (string, bool) {
	exe_dir, err := os.get_executable_directory(allocator)
	if err != nil {
		return "", false
	}
	defer delete(exe_dir)
	path, jerr := filepath.join({exe_dir, "config", "project.toml"}, allocator)
	if jerr != nil {
		return "", false
	}
	return path, true
}

@(private)
clear_component_lists :: proc(s: ^Project_Settings) {
	if s == nil do return
	delete(s.modules)
	delete(s.extensions)
	delete(s.plugins)
	s.modules = nil
	s.extensions = nil
	s.plugins = nil
}

// validate_project_entries rejects duplicate (kind, name) pairs before any
// component manager runs, and catches contradictory required/disabled
// entries. A duplicate would otherwise make Engine.init abort later with an
// opaque "already loaded" error.
@(private)
validate_project_entries :: proc(s: ^Project_Settings) -> bool {
	if s == nil do return false
	ok := true
	ok &= validate_entry_list("module", s.modules)
	ok &= validate_entry_list("extension", s.extensions)
	ok &= validate_entry_list("plugin", s.plugins)
	return ok
}

@(private)
validate_entry_list :: proc(kind: string, entries: [dynamic]Component_Project_Entry) -> bool {
	ok := true
	for entry, i in entries {
		if len(entry.name) == 0 {
			log.errorf("[Core] project.toml has a %s entry with an empty name (index %d).", kind, i)
			ok = false
			continue
		}
		if entry.required && !entry.enabled {
			log.errorf("[Core] project.toml %s '%s' is required but disabled.", kind, entry.name)
			ok = false
		}
		for prev, j in entries {
			if j >= i do break
			if prev.name == entry.name {
				log.errorf("[Core] project.toml lists %s '%s' more than once (indexes %d and %d).", kind, entry.name, j, i)
				ok = false
				break
			}
		}
	}
	return ok
}

// ============================================================================
// ASSET ROOT RESOLUTION
// ============================================================================

// path_dir returns the parent directory of `path` without allocating.
//
// Odin's filepath.dir allocates a split-path slice; the settings code
// calls this on every load, so a local allocation-free version keeps the
// loader tidy. Both separators are handled so the same code works on
// Windows and POSIX.
@(private)
path_dir :: proc(path: string) -> string {
	i := len(path)
	for i > 0 && (path[i-1] == '\\' || path[i-1] == '/') do i -= 1
	if i == 0 do return "/"

	idx := strings.last_index_byte(path[:i], '\\')
	if idx < 0 do idx = strings.last_index_byte(path[:i], '/')
	if idx < 0 do return "."

	// "C:\foo" -> "C:\" (keep the separator after a drive letter).
	if idx == 2 && path[1] == ':' && i >= 3 do return path[:3]
	if idx == 0 do return path[:1]
	return path[:idx]
}

// project_root_from_config derives the project root from a project.toml
// path: the root is the parent of the directory that holds the file.
//
//   <root>/config/project.toml  ->  <root>
project_root_from_config :: proc(config_path: string) -> string {
	return path_dir(path_dir(config_path))
}

// resolve_asset_root turns the configured asset_root into an absolute
// path.
//
// The anchor is the project root (the parent of `config/`), NOT the
// process executable directory: tools and the engine must resolve the
// same tree. When the anchored path does not exist (the deployed layout
// keeps project.toml in <root>/bin/<profile>/config/) the resolver walks
// up a few ancestors and takes the first one that actually contains the
// asset root. This keeps a source-tree run and a deployed run pointing
// at the same cooked assets without copying or junctioning them next to
// the executable.
//
// The runtime loader resolves cooked asset sources against
// asset_root_absolute and never re-resolves per file.
@(private)
resolve_asset_root :: proc(s: ^Project_Settings, project_root: string) -> bool {
	if s == nil do return false
	if len(s.asset_root) == 0 {
		s.asset_root = DEFAULT_ASSET_ROOT
	}
	if len(s.asset_root_absolute) > 0 {
		delete(s.asset_root_absolute)
		s.asset_root_absolute = ""
	}

	if filepath.is_abs(s.asset_root) {
		s.asset_root_absolute = strings.clone(s.asset_root)
		return len(s.asset_root_absolute) > 0
	}

	if len(project_root) == 0 {
		return false
	}

	// Preferred: the asset root directly under the project root.
	candidate, jerr := filepath.join({project_root, s.asset_root}, context.allocator)
	if jerr != nil {
		return false
	}
	defer delete(candidate)

	if os.exists(candidate) {
		s.asset_root_absolute = strings.clone(candidate)
		return true
	}

	// Fallback: walk up from the project root. The deployed layout puts
	// the config in <root>/bin/<profile>/config, so the project root
	// computed from the config path is <root>/bin/<profile> and the real
	// asset root lives further up.
	ancestor := project_root
	for _ in 0 ..< 4 {
		parent := path_dir(ancestor)
		if len(parent) == 0 || parent == ancestor do break
		ancestor = parent

		probe, pjerr := filepath.join({ancestor, s.asset_root}, context.allocator)
		if pjerr != nil do break
		if os.exists(probe) {
			s.asset_root_absolute = strings.clone(probe)
			delete(probe)
			return true
		}
		delete(probe)
	}

	// Nothing exists yet: keep the project-root anchored path so the
	// error message points at the expected location.
	s.asset_root_absolute = strings.clone(candidate)
	return true
}

// ============================================================================
// PUBLIC LOAD / SAVE
// ============================================================================

// load_project_settings loads a project.toml into the engine's live
// settings. This is the public entry point every tool uses; the engine's
// own startup load is a thin wrapper around it.
//
// The load applies, in order:
//   1. compile-time defaults for every missing key,
//   2. the file's values (per key - a missing key keeps its default),
//   3. the legacy cook-key migration (renderer_settings -> asset_pipeline),
//   4. validation.
//
// Returns false when the file is missing or cannot be parsed. The live
// settings are left in a usable state either way.
load_project_settings :: proc(path: string) -> bool {
	return load_project_settings_into(&GLOBAL_PROJECT_SETTINGS, path)
}

// load_project_settings_into loads a project.toml into the supplied
// settings struct instead of the engine's global.
//
// The global variant is a thin wrapper; this one exists so callers that
// need an isolated view (tools that must not disturb the engine's
// settings, and the unit tests) can load without touching shared state.
load_project_settings_into :: proc(s: ^Project_Settings, path: string) -> bool {
	if s == nil {
		log.error("[Core] load_project_settings: nil settings target")
		return false
	}
	if len(path) == 0 {
		log.error("[Core] load_project_settings: empty path")
		return false
	}

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		log.errorf("[Core] Could not read %s: %v", path, read_err)
		return false
	}
	defer delete(data)

	// Reset the component lists before unmarshal. toml.unmarshal replaces
	// dynamic-array storage wholesale (and leaks the previous backing
	// array), so the engine-owned lists must be empty here. Inject defaults
	// for the scalar sections so a missing key keeps its default value;
	// unmarshal only writes the keys the file actually contains.
	clear_component_lists(s)
	apply_default_scalars(s)

	unmarshal_err := toml.unmarshal(data, s)
	if unmarshal_err != .None {
		log.errorf("[Core] Could not parse %s: %v", path, unmarshal_err)
		return false
	}

	sanitize_ecs_settings(&s.ecs_settings)
	sanitize_spatial_settings(&s.spatial_settings)

	if !validate_project_entries(s) {
		return false
	}

	if msg := validate_asset_pipeline_settings(&s.asset_pipeline); len(msg) > 0 {
		log.errorf("[Core] %s: %s", path, msg)
		return false
	}

	project_root := project_root_from_config(path)
	if !resolve_asset_root(s, project_root) {
		log.warn("[Core] could not resolve asset_root; using the configured value verbatim")
	}

	fmt.printfln("  Project: %s", s.project_name)
	fmt.printfln(
		"  Version: v%d.%d.%d",
		s.version.major,
		s.version.minor,
		s.version.patch,
	)
	return true
}

// save_project_settings writes the live settings to `path` using the
// canonical serializer. It is the ONLY way a tool may persist settings.
//
// The parent directory is created when missing.
save_project_settings :: proc(path: string) -> bool {
	return save_project_settings_into(&GLOBAL_PROJECT_SETTINGS, path)
}

// save_project_settings_into writes the supplied settings to `path`.
save_project_settings_into :: proc(s: ^Project_Settings, path: string) -> bool {
	if s == nil {
		log.error("[Core] save_project_settings: nil settings source")
		return false
	}
	if len(path) == 0 {
		log.error("[Core] save_project_settings: empty path")
		return false
	}

	dir := path_dir(path)
	if len(dir) > 0 && !os.exists(dir) {
		if mk_err := os.make_directory_all(dir); mk_err != nil {
			log.errorf("[Core] Could not create %s: %v", dir, mk_err)
			return false
		}
	}

	text := render_project_settings_toml(s^)
	defer delete(text)

	if write_err := os.write_entire_file(path, transmute([]byte)text); write_err != nil {
		log.errorf("[Core] Could not write %s: %v", path, write_err)
		return false
	}
	return true
}

// load_project_settings_toml loads the settings the engine finds next to
// its executable. Thin wrapper around the public loader.
@(private)
load_project_settings_toml :: proc() -> bool {
	config_path, ok := project_config_path()
	if !ok {
		log.warn("Could not resolve project configuration path")
		return false
	}
	defer delete(config_path)

	if !os.exists(config_path) {
		log.warnf("Project configuration not found: %s", config_path)
		return false
	}

	return load_project_settings(config_path)
}

@(private)
cleanup_project_settings :: proc(s: ^Project_Settings) {
	if s == nil do return
	clear_component_lists(s)
	if len(s.asset_root_absolute) > 0 {
		delete(s.asset_root_absolute)
		s.asset_root_absolute = ""
	}
}

//* TOML WRITE (default project.toml generation)
@(private)
setup_default_project_settings_toml :: proc() -> bool {
	path, ok := project_config_path()
	if !ok {
		fmt.eprintln("Failed to resolve config/project.toml next to the executable")
		return false
	}
	defer delete(path)

	if !save_project_settings_into(&GLOBAL_PROJECT_SETTINGS, path) do return false
	fmt.printfln("Wrote default project configuration to %s", path)
	return true
}

// render_project_settings_toml builds the on-disk project.toml from the
// current settings. Driven entirely by Engine/src/dependencies/toml_serializer's
// Document API, so escaping / formatting / blank-line rules match the rest
// of the manifest pipeline.
//
// Exposed publicly so the build tool (Project/rbs/rbs.odin) can re-emit
// a default project.toml when one is missing on disk.
render_project_settings_toml :: proc(s: Project_Settings) -> string {
	doc: ts.Document
	ts.document_init(&doc)
	defer ts.document_destroy(&doc)

	// Top-level scalars.
	ts.doc_add_string(&doc, "project_name", s.project_name)
	ts.doc_add_string(&doc, "asset_root", s.asset_root)
	ts.doc_add_string(&doc, "startup_map", s.startup_map)

	append(&doc.entries, ts.Key_Value{key = "version", value = version_inline(s.version)})

	// [renderer_settings] inline table (runtime knobs only).
	renderer_settings_inline_into(&doc, s.renderer_settings)

	// [spatial_settings] inline table.
	spatial_settings_inline_into(&doc, s.spatial_settings)

	// [ecs_settings] inline table.
	ecs_settings_inline_into(&doc, s.ecs_settings)

	// [asset_pipeline] multi-line table (cook-time content decisions).
	asset_pipeline_section_into(&doc, s.asset_pipeline)

	component_entries_into(&doc, "modules", s.modules)
	component_entries_into(&doc, "extensions", s.extensions)
	component_entries_into(&doc, "plugins", s.plugins)

	return ts.writer_to_string(&doc)
}

// renderer_settings_inline_into writes the runtime-knob [renderer_settings] block.
@(private)
renderer_settings_inline_into :: proc(doc: ^ts.Document, r: Renderer_Settings) {
	t: ts.Inline_Table
	ts.inline_table_init(&t)
	ts.it_add_int(&t, "Window_Width", int(r.Window_Width))
	ts.it_add_int(&t, "Window_Height", int(r.Window_Height))
	ts.it_add_float(&t, "render_scale", f64(r.render_scale))
	ts.it_add_float(&t, "lod_bias", f64(r.lod_bias))
	ts.it_add_int(&t, "shadow_pcf_taps", int(r.shadow_pcf_taps))
	ts.it_add_float(&t, "shadow_max_distance", f64(r.shadow_max_distance))
	ts.it_add_float(&t, "shadow_light_angular_deg", f64(r.shadow_light_angular_deg))
	ts.it_add_float(&t, "shadow_softness", f64(r.shadow_softness))
	ts.it_add_float(&t, "shadow_blend_band", f64(r.shadow_blend_band))
	ts.it_add_int(&t, "asset_upload_budget_bytes", int(r.asset_upload_budget_bytes))
	ts.it_add_float(&t, "asset_upload_budget_ms", f64(r.asset_upload_budget_ms))
	ts.it_add_bool(&t, "async_compute_cull", r.async_compute_cull)
	ts.it_add_bool(&t, "static_shadow_cache", r.static_shadow_cache)
	ts.it_add_bool(&t, "depth_prepass", r.depth_prepass)
	ts.it_add_bool(&t, "specular_antialiasing", r.specular_antialiasing)
	ts.it_add_string(&t, "vsync", vsync_mode_name(r.vsync))
	ts.it_add_int(&t, "frame_rate_limit", int(r.frame_rate_limit))
	ts.it_add_string(&t, "environment_hdr", r.environment_hdr)
	ts.it_add_string(&t, "exposure_mode", exposure_mode_name(r.exposure_mode))
	ts.it_add_float(&t, "exposure_ev", f64(r.exposure_ev))
	ts.it_add_string(&t, "tonemap", tonemap_mode_name(r.tonemap))
	ts.it_add_bool(&t, "bloom", r.bloom)
	ts.it_add_float(&t, "bloom_strength", f64(r.bloom_strength))
	ts.it_add_string(&t, "ao_mode", ambient_occlusion_mode_name(r.ao_mode))
	ts.it_add_float(&t, "ao_radius", f64(r.ao_radius))
	ts.it_add_float(&t, "ao_intensity", f64(r.ao_intensity))
	ts.it_add_float(&t, "ao_power", f64(r.ao_power))
	ts.it_add_int(&t, "gtao_slices", int(r.gtao_slices))
	ts.it_add_int(&t, "gtao_steps", int(r.gtao_steps))
	ts.it_add_string(&t, "aa", anti_aliasing_mode_name(r.aa))
	ts.it_add_bool(&t, "cmaa2_extra_sharpness", r.cmaa2_extra_sharpness)
	ts.it_add_bool(&t, "cmaa2_geometry_edges", r.cmaa2_geometry_edges)
	ts.it_add_float(&t, "cmaa2_geometry_threshold", f64(r.cmaa2_geometry_threshold))
	ts.it_add_float(&t, "cmaa2_edge_threshold", f64(r.cmaa2_edge_threshold))
	ts.it_add_float(&t, "fog_density", f64(r.fog_density))
	ts.it_add_float(&t, "fog_falloff", f64(r.fog_falloff))
	ts.it_add_float(&t, "fog_base_height", f64(r.fog_base_height))
	ts.it_add_float(&t, "fog_start", f64(r.fog_start))
	ts.it_add_float(&t, "fog_max_distance", f64(r.fog_max_distance))
	{
		color: ts.Array
		ts.array_init(&color)
		for channel in r.fog_color do append(&color, ts.Value(f64(channel)))
		append(&t, ts.Key_Value{key = "fog_color", value = color})
	}
	ts.it_add_float(&t, "fog_sun_scatter", f64(r.fog_sun_scatter))
	ts.it_add_float(&t, "fog_anisotropy", f64(r.fog_anisotropy))
	ts.it_add_float(&t, "color_saturation", f64(r.color_saturation))
	ts.it_add_float(&t, "color_contrast", f64(r.color_contrast))
	ts.it_add_float(&t, "color_brightness", f64(r.color_brightness))
	ts.it_add_float(&t, "color_gamma", f64(r.color_gamma))
	{
		tint: ts.Array
		ts.array_init(&tint)
		for channel in r.color_tint do append(&tint, ts.Value(f64(channel)))
		append(&t, ts.Key_Value{key = "color_tint", value = tint})
	}
	ts.it_add_float(&t, "vignette_intensity", f64(r.vignette_intensity))
	ts.it_add_float(&t, "vignette_radius", f64(r.vignette_radius))
	ts.it_add_bool(&t, "particles_enabled", r.particles_enabled)
	ts.it_add_int(&t, "particle_budget", int(r.particle_budget))
	ts.it_add_int(&t, "particle_quality", int(r.particle_quality))
	ts.it_add_float(&t, "terrain_view_distance", f64(r.terrain_view_distance))
	ts.it_add_float(&t, "terrain_lod_subdivide", f64(r.terrain_lod_subdivide))
	ts.it_add_float(&t, "terrain_chunk_cells", f64(r.terrain_chunk_cells))
	ts.it_add_int(&t, "terrain_tile_base_step", int(r.terrain_tile_base_step))
	ts.it_add_int(&t, "terrain_tile_format", int(r.terrain_tile_format))
	ts.it_add_int(&t, "terrain_tile_cells", int(r.terrain_tile_cells))

	append(&doc.entries, ts.Key_Value{key = "renderer_settings", value = t})
}

// The TOML reader resolves enum values by their Odin names, so the serializer
// emits the same names.
@(private)
vsync_mode_name :: proc(mode: Vsync_Mode) -> string {
	switch mode {
	case .Off:     return "Off"
	case .Mailbox: return "Mailbox"
	case .Fifo:    return "Fifo"
	}
	return "Mailbox"
}

@(private)
exposure_mode_name :: proc(mode: Exposure_Mode) -> string {
	switch mode {
	case .Environment: return "Environment"
	case .Manual:      return "Manual"
	case .Auto:        return "Auto"
	}
	return "Environment"
}

@(private)
tonemap_mode_name :: proc(mode: Tonemap_Mode) -> string {
	switch mode {
	case .Aces:     return "Aces"
	case .Reinhard: return "Reinhard"
	case .Neutral:  return "Neutral"
	}
	return "Aces"
}

@(private)
anti_aliasing_mode_name :: proc(mode: Anti_Aliasing_Mode) -> string {
	switch mode {
	case .Off:    return "Off"
	case .Fxaa:   return "Fxaa"
	case .Msaa2x: return "Msaa2x"
	case .Msaa4x: return "Msaa4x"
	case .Smaa:   return "Smaa"
	case .SmaaDepth: return "SmaaDepth"
	case .Cmaa2:  return "Cmaa2"
	}
	return "Off"
}

@(private)
ambient_occlusion_mode_name :: proc(mode: Ambient_Occlusion_Mode) -> string {
	switch mode {
	case .Off:  return "Off"
	case .SSAO: return "SSAO"
	case .GTAO: return "GTAO"
	}
	return "Off"
}

// spatial_settings_inline_into writes the [spatial_settings] block.
@(private)
spatial_settings_inline_into :: proc(doc: ^ts.Document, s: Spatial_Settings) {
	t: ts.Inline_Table
	ts.inline_table_init(&t)
	ts.it_add_bool(&t, "cubic", s.cubic)
	ts.it_add_int(&t, "chunk_size", int(s.chunk_size))
	ts.it_add_float(&t, "cell_size", f64(s.cell_size))
	ts.it_add_bool(&t, "stream_enabled", s.stream_enabled)
	ts.it_add_int(&t, "stream_radius_chunks", int(s.stream_radius_chunks))
	ts.it_add_float(&t, "view_distance", f64(s.view_distance))
	ts.it_add_int(&t, "loads_per_frame", int(s.loads_per_frame))
	ts.it_add_int(&t, "unloads_per_frame", int(s.unloads_per_frame))
	ts.it_add_bool(&t, "stream_frustum", s.stream_frustum)

	append(&doc.entries, ts.Key_Value{key = "spatial_settings", value = t})
}

// ecs_settings_inline_into writes the `[ecs_settings]` block.
@(private)
ecs_settings_inline_into :: proc(doc: ^ts.Document, e: ECS_Settings) {
	t: ts.Inline_Table
	ts.inline_table_init(&t)
	ts.it_add_int(&t, "entity_capacity", int(e.entity_capacity))
	ts.it_add_int(&t, "builtin_component_capacity", int(e.builtin_component_capacity))

	append(&doc.entries, ts.Key_Value{key = "ecs_settings", value = t})
}

// asset_pipeline_section_into writes the cook-time [asset_pipeline] table in a
// stable key order, so the file diffs cleanly and the round-trip is lossless.
@(private)
asset_pipeline_section_into :: proc(doc: ^ts.Document, a: Asset_Pipeline_Settings) {
	t: ts.Table
	ts.table_init(&t, "asset_pipeline")

	ts.t_add_int(&t, "schema_version", int(a.schema_version))

	ts.t_add_string(&t, "texture_compression", texture_compression_to_string(a.texture_compression))
	ts.t_add_string(&t, "texture_encoder", texture_encoder_to_string(a.texture_encoder))
	ts.t_add_bool(&t, "generate_mips", a.generate_mips)
	ts.t_add_int(&t, "max_texture_size", int(a.max_texture_size))
	ts.t_add_int(&t, "texture_max_size_normal", int(a.texture_max_size_normal))
	ts.t_add_int(&t, "texture_max_size_metallic_roughness", int(a.texture_max_size_metallic_roughness))
	ts.t_add_int(&t, "texture_max_size_occlusion", int(a.texture_max_size_occlusion))
	ts.t_add_int(&t, "texture_max_size_emissive", int(a.texture_max_size_emissive))
	ts.t_add_bool(&t, "virtual_textures", a.virtual_textures)
	ts.t_add_string(&t, "colour_space", colour_space_to_string(a.colour_space))
	ts.t_add_bool(&t, "normal_map_green_flip", a.normal_map_green_flip)

	ts.t_add_bool(&t, "mesh_vertex_cache_reordering", a.mesh_vertex_cache_reordering)
	ts.t_add_bool(&t, "mesh_vertex_fetch_optimization", a.mesh_vertex_fetch_optimization)
	ts.t_add_bool(&t, "mesh_overdraw_reordering", a.mesh_overdraw_reordering)
	ts.t_add_float(&t, "mesh_overdraw_threshold", f64(a.mesh_overdraw_threshold))
	ts.t_add_bool(&t, "mesh_simplify_attributes", a.mesh_simplify_attributes)
	ts.t_add_float(&t, "mesh_weight_normal", f64(a.mesh_weight_normal))
	ts.t_add_float(&t, "mesh_weight_uv", f64(a.mesh_weight_uv))
	ts.t_add_float(&t, "mesh_weight_tangent", f64(a.mesh_weight_tangent))
	ts.t_add_bool(&t, "mesh_lock_border", a.mesh_lock_border)
	ts.t_add_bool(&t, "mesh_generate_tangents", a.mesh_generate_tangents)
	ts.t_add_bool(&t, "mesh_triangle_stripification", a.mesh_triangle_stripification)

	ts.t_add_int(&t, "lod_count", int(a.lod_count))
	ts.t_add_string(&t, "lod_ratio_mode", lod_ratio_mode_to_string(a.lod_ratio_mode))
	ts.t_add_float(&t, "lod_simplification", f64(a.lod_simplification))
	ts.t_add_float(&t, "lod_target_error_0", f64(a.lod_target_error_0))
	ts.t_add_float(&t, "lod_target_error_1", f64(a.lod_target_error_1))
	ts.t_add_float(&t, "lod_target_error_2", f64(a.lod_target_error_2))
	ts.t_add_float(&t, "lod_target_error_3", f64(a.lod_target_error_3))
	ts.t_add_float(&t, "lod_target_error_4", f64(a.lod_target_error_4))
	ts.t_add_float(&t, "lod_target_error_5", f64(a.lod_target_error_5))
	ts.t_add_float(&t, "lod_target_error_6", f64(a.lod_target_error_6))
	ts.t_add_float(&t, "lod_target_error_7", f64(a.lod_target_error_7))

	ts.t_add_bool(&t, "oct_encoded_normals", a.oct_encoded_normals)
	ts.t_add_string(&t, "vertex_quant_position", quant_level_to_string(a.vertex_quant_position))
	ts.t_add_string(&t, "vertex_quant_uv", quant_level_to_string(a.vertex_quant_uv))
	ts.t_add_string(&t, "vertex_quant_tangent", quant_level_to_string(a.vertex_quant_tangent))
	ts.t_add_string(&t, "index_buffer_format", index_format_to_string(a.index_buffer_format))

	ts.t_add_string(&t, "anim_quant_rotation", quant_level_to_string(a.anim_quant_rotation))
	ts.t_add_string(&t, "anim_quant_translation", quant_level_to_string(a.anim_quant_translation))
	ts.t_add_string(&t, "anim_quant_scale", quant_level_to_string(a.anim_quant_scale))
	ts.t_add_string(&t, "bone_weight_format", quant_level_to_string(a.bone_weight_format))

	ts.t_add_bool(&t, "meshlet_build", a.meshlet_build)
	ts.t_add_int(&t, "meshlet_max_vertices", int(a.meshlet_max_vertices))
	ts.t_add_int(&t, "meshlet_max_triangles", int(a.meshlet_max_triangles))
	ts.t_add_float(&t, "meshlet_cone_weight", f64(a.meshlet_cone_weight))

	ts.t_add_bool(&t, "emit_skinning", a.emit_skinning)
	ts.t_add_bool(&t, "cook_report", a.cook_report)
	ts.t_add_bool(&t, "cook_manifest", a.cook_manifest)

	ts.doc_add_table(doc, &t)
}

// version_inline builds a version inline table.
@(private)
version_inline :: proc(v: Version) -> ts.Inline_Table {
	it: ts.Inline_Table
	ts.inline_table_init(&it)
	ts.it_add_int(&it, "major", int(v.major))
	ts.it_add_int(&it, "minor", int(v.minor))
	ts.it_add_int(&it, "patch", int(v.patch))
	return it
}

@(private)
component_entries_into :: proc(doc: ^ts.Document, name: string, entries: [dynamic]Component_Project_Entry) {
	if len(entries) == 0 do return
	aot: ts.Array_Of_Tables
	ts.array_of_tables_init(&aot, name)
	for &e in entries {
		t: ts.Inline_Table
		ts.inline_table_init(&t)
		ts.it_add_string(&t, "name", e.name)
		ts.it_add_bool(&t, "enabled", e.enabled)
		if e.required do ts.it_add_bool(&t, "required", e.required)
		append(&t, ts.Key_Value{key = "version", value = version_inline(e.version)})
		append(&aot.tables, t)
	}
	append(&doc.arrays_of_tables, aot)
}
