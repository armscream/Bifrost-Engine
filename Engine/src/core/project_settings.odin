package Core


Renderer_Settings :: struct {
	Window_Width:  u32,
	Window_Height: u32,

	quality_preset: Quality_Preset,

	render_scale: f32,

	lod_bias: f32,

	shadow_pcf_taps: u32,
	shadow_max_distance: f32,
	shadow_light_angular_deg: f32,
	shadow_softness: f32,
	shadow_blend_band: f32,

	static_shadow_cache: bool,
	sun_contact_shadows: bool,

	depth_prepass: bool,

	specular_antialiasing: bool,

	vsync: Vsync_Mode,
	frame_rate_limit: u32,

	async_compute_cull: bool,

	asset_upload_budget_bytes: u32,
	asset_upload_budget_ms:    f32,

	environment_hdr: string,
	ambient_light:   f32,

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
	cmaa2_extra_sharpness: bool,
	cmaa2_geometry_edges: bool,
	cmaa2_geometry_threshold: f32,
	cmaa2_edge_threshold: f32,

	fog_density:      f32,
	fog_falloff:      f32,
	fog_base_height:  f32,
	fog_start:        f32,
	fog_max_distance: f32,
	fog_color:        [3]f32,
	fog_sun_scatter:  f32,
	fog_anisotropy:   f32,

	color_saturation: f32,
	color_contrast:   f32,
	color_brightness: f32,
	color_gamma:      f32,
	color_tint:       [3]f32,
	vignette_intensity: f32,
	vignette_radius:    f32,

	particles_enabled: bool,
	particle_budget:   u32,
	particle_quality:  u32,

	// Authored terrain view distance in world chunks (0 derives from the legacy
	// metre value using the project's chunk edge). Quality tiers scale this.
	terrain_view_distance_chunks: f32,
	terrain_view_distance: f32,
	terrain_lod_subdivide: f32,
	terrain_chunk_cells: f32,
	terrain_tile_base_step: u32,
	terrain_tile_format:    u32,
	terrain_tile_cells:     u32,
}

Spatial_Settings :: struct {
	cubic:      bool, // true = 3D, false = 2D (square).
	chunk_size: u32, // cells per chunk axis
	cell_size:  f32, // world meters per cell

	stream_enabled:       bool,
	stream_radius_chunks: u32,
	view_distance:        f32,
	loads_per_frame:      u32,
	unloads_per_frame:    u32,
	stream_frustum:       bool,
}

spatial_chunk_edge :: proc(chunk_size: u32, cell_size: f32) -> f32 {
	if chunk_size == 0 || !(cell_size > 0) do return 0
	return f32(chunk_size) * cell_size
}

ECS_Settings :: struct {
	entity_capacity:           u32,
	builtin_component_capacity: u32,
}

Network_Settings :: struct {
	default_mode: Session_Mode,
	port:         u16,
	max_players:  u32,
	server_name:  string,
}

Project_Settings :: struct {
	project_name:      string,
	version:           Version,
	renderer_settings: Renderer_Settings,
	asset_pipeline:    Asset_Pipeline_Settings,
	spatial_settings:  Spatial_Settings,
	ecs_settings:      ECS_Settings,
	network_settings:  Network_Settings,
	asset_root:        string,
	startup_map:       string,
	asset_root_absolute: string,
	modules:           [dynamic]Component_Project_Entry,
	extensions:        [dynamic]Component_Project_Entry,
	plugins:           [dynamic]Component_Project_Entry,
}

Project_Module :: Component_Project_Entry
Project_Extension :: Component_Project_Entry
Project_Plugin :: Component_Project_Entry


GLOBAL_PROJECT_SETTINGS := Project_Settings{}

@(private)
SDK_BOUND_PROJECT_SETTINGS: ^Project_Settings

project_settings_get :: proc() -> ^Project_Settings {
	if SDK_BOUND_PROJECT_SETTINGS != nil do return SDK_BOUND_PROJECT_SETTINGS
	return &GLOBAL_PROJECT_SETTINGS
}

renderer_settings_get :: proc() -> ^Renderer_Settings {
	return &project_settings_get().renderer_settings
}

renderer_settings_from_lib :: proc(lib_ctx: ^Lib_Context) -> ^Renderer_Settings {
	ps := project_settings_from_lib(lib_ctx)
	if ps == nil do return nil
	return &ps.renderer_settings
}

project_settings_from_lib :: proc(lib_ctx: ^Lib_Context) -> ^Project_Settings {
	if lib_ctx == nil do return nil
	raw := lib_context_query(
		lib_ctx,
		CORE_LIB_INTERFACE_PROJECT_SETTINGS,
		PROJECT_SETTINGS_API_VERSION,
	)
	if raw == nil do return nil
	ps := cast(^Project_Settings)raw
	SDK_BOUND_PROJECT_SETTINGS = ps
	return ps
}

DEFAULT_RENDERER_SETTINGS := Renderer_Settings {
	Window_Width  = 1280,
	Window_Height = 720,
	quality_preset = .Auto,
	render_scale = 1.0,
	lod_bias = 0.0,
	shadow_pcf_taps = 4,
	shadow_max_distance = 200.0,
	shadow_light_angular_deg = 0.53,
	shadow_softness = 4.0,
	shadow_blend_band = 0.10,
	asset_upload_budget_bytes = 33554432,
	asset_upload_budget_ms    = 4.0,
	async_compute_cull = true,
	static_shadow_cache = true,
	sun_contact_shadows = false,
	depth_prepass = false,
	specular_antialiasing = true,
	vsync = .Mailbox,
	frame_rate_limit = 0,
	environment_hdr = "",
	ambient_light  = AMBIENT_LIGHT_DEFAULT,
	exposure_mode  = .Manual,
	exposure_ev    = 0.75,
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
	fog_anisotropy   = FOG_ANISOTROPY_DEFAULT,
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
	terrain_view_distance_chunks = 0.0,
	terrain_lod_subdivide = 0.5,
	terrain_chunk_cells    = 0,
	terrain_tile_base_step = 2,
	terrain_tile_format    = 1,
	terrain_tile_cells     = 1024,
}

DEFAULT_ASSET_ROOT :: "import"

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

DEFAULT_NETWORK_SETTINGS := Network_Settings {
	default_mode = .Offline,
	port         = SESSION_DEFAULT_PORT,
	max_players  = SESSION_DEFAULT_MAX_PLAYERS,
	server_name  = "",
}
