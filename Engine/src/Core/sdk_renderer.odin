// Engine/src/Core/sdk_renderer.odin
package Core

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

// Light_Kind selects the Forward+ light class. Area lights share the point
// representation until the Forward+ pools gain a dedicated area kind.
Light_Kind :: enum u8 {
	Directional,
	Point,
	Spot,
	Area,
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
	// Instances that survived culling this frame.
	visible_instances: u32,
	// Geometry draw calls submitted this frame (indirect commands, not instances).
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
// similar-coloured surfaces are anti-aliased too. Msaa2xSmaa/Msaa4xSmaa run
// SMAA over the resolved MSAA output: MSAA keeps geometric coverage per sample
// and SMAA cleans residual single-sample edges. Supersampling is controlled by
// the render scale setting (> 1 composites with box filtering). TAA is not
// implemented.
Anti_Aliasing_Mode :: enum u8 {
	Off,
	Fxaa,
	Msaa2x,
	Msaa4x,
	Smaa,
	SmaaDepth,
	Cmaa2,
	Msaa2xSmaa,
	Msaa4xSmaa,
}

// Ambient_Occlusion_Mode selects the post-chain AO source. SSAO is the legacy
// half-res hemisphere kernel; GTAO is the horizon-based pass with an
// edge-aware denoise; Cortao is the high-quality circular-occluder AO path
// (full-res, spatial filter, no temporal reprojection); RTAO traces cosine
// hemisphere rays against a hardware acceleration structure and falls back to
// GTAO when the device has no ray query support. Off leaves the AO target
// untouched.
Ambient_Occlusion_Mode :: enum u8 {
	Off,
	SSAO,
	GTAO,
	Cortao,
	RTAO,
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

// Atmosphere_Mode selects the sky background source. HDRI keeps the baked
// environment cube; Hybrid keeps it and layers the procedural clouds/aerial
// perspective; Procedural renders the full Hillaire LUT atmosphere.
Atmosphere_Mode :: enum u8 {
	HDRI,
	Hybrid,
	Procedural,
}

// Cloud_Type selects the procedural shape/lighting family for one cloud deck
// layer. All types are evaluated in the same sky shader (no shader variants).
Cloud_Type :: enum u8 {
	Cumulus,      // billowing, high-contrast puffs
	Stratus,      // flat, stretched, soft overcast sheet
	Cirrus,       // high, wispy, heavily sheared streaks
	Altocumulus,  // small packed cells / mackerel sky
}

// Cloud_Layer_Settings is one configurable level (low / medium / high) of the
// FBM cloud deck. `speed` multiplies the map's macro wind speed; `scale` is the
// noise frequency relative to the layer altitude.
Cloud_Layer_Settings :: struct {
	coverage: f32,
	density:  f32,
	altitude: f32,
	speed:    f32,
	scale:    f32,
	kind:     Cloud_Type,
}

// Atmosphere_Settings is the per-map sky/atmosphere look. Kept out of
// project.toml so every map can own its artistic direction.
Atmosphere_Settings :: struct {
	mode:              Atmosphere_Mode,
	rayleigh:          f32,
	mie:               f32,
	ozone:             f32,
	haze:              f32,
	sun_intensity:     f32,
	// Solar time in hours [0,24). Only drives the sun when mode == .Procedural;
	// HDRI/Hybrid keep the environment map's baked sun.
	time_of_day:       f32,
	// Rotation of the solar arc around +Y, radians.
	sun_azimuth:       f32,
	ground_albedo:     f32,
	cloud_time_offset: f32,
	// Low, medium and high cloud levels (each independently configurable).
	cloud_layers:      [3]Cloud_Layer_Settings,
	// Macro wind vector shared by every chunk. Direction in radians around +Y
	// (0 = +X), speed in metres per second. Drives cloud drift and the material
	// / animation wind field.
	wind_direction:    f32,
	wind_speed:        f32,
	// Deterministic daily weather seed and day index. 0 keeps the authored
	// sliders exact; non-zero derives overcast, visibility, fog, clouds, moon
	// phase and wind. Consecutive day seeds advance the moon phase.
	day_seed:          u64,
}

atmosphere_settings_default :: proc() -> Atmosphere_Settings {
	return Atmosphere_Settings {
		// New maps and legacy maps without an atmosphere section get the
		// procedural Hillaire sky at a calibrated mid-morning sun.
		mode              = .Procedural,
		rayleigh          = 1.0,
		mie               = 0.5,
		ozone             = 1.0,
		haze              = 0.0,
		sun_intensity     = 1.0,
		time_of_day       = 10.0,
		sun_azimuth       = 0.55,
		ground_albedo     = 0.12,
		cloud_time_offset = 0.0,
		cloud_layers      = {
			{coverage = 0.36, density = 0.55, altitude = 2600.0, speed = 1.0,  scale = 1.0,  kind = .Cumulus},
			{coverage = 0.18, density = 0.30, altitude = 5200.0, speed = 1.25, scale = 0.85, kind = .Altocumulus},
			{coverage = 0.14, density = 0.22, altitude = 8600.0, speed = 1.6,  scale = 0.72, kind = .Cirrus},
		},
		wind_direction    = 0.6,
		wind_speed        = 12.0,
		day_seed          = 0,
	}
}

// FOG_ANISOTROPY_DEFAULT is the neutral scattering anisotropy for height fog and
// placed fog volumes. Shared by project defaults, the fog_volume schema and the
// GPU volume packing so authored volumes match the global default.
FOG_ANISOTROPY_DEFAULT :: f32(0.6)

// Volumetric_Fog_Settings is the per-map froxel fog configuration layered on
// top of the post-chain height fog values (density/falloff/colour/anisotropy).
Volumetric_Fog_Settings :: struct {
	enabled:          bool,
	density_scale:    f32,
	sun_scatter_scale: f32,
	filter_strength:  f32,
	height_fog_blend: f32,
}

volumetric_fog_settings_default :: proc() -> Volumetric_Fog_Settings {
	return Volumetric_Fog_Settings {
		enabled           = true,
		density_scale     = 1.0,
		sun_scatter_scale = 1.0,
		filter_strength   = 1.0,
		height_fog_blend  = 0.0,
	}
}

// Climate_Biome selects the base climate profile a map inherits (see
// Core.climate_normals). Latitude, season and elevation adjust the profile.
Climate_Biome :: enum u8 {
	Temperate,
	Boreal,
	Tundra,
	Hot_Desert,
	Cold_Desert,
	Steppe,
	Mediterranean,
	Tropical,
	Savanna,
	Coastal,
	Alpine,
	Wetland,
}
CLIMATE_BIOME_COUNT :: 12

Climate_Season :: enum u8 {
	Spring,
	Summer,
	Autumn,
	Winter,
}
CLIMATE_SEASON_COUNT :: 4

// Climate_Settings is the per-map geography and season that conditions the
// procedural weather seed. The seed only picks a day inside this envelope: a
// hot desert summer never rolls snow, an arid windy day can roll dust.
Climate_Settings :: struct {
	biome:           Climate_Biome,
	season:          Climate_Season,
	// Progress through the season, 0..1; shifts temperature toward the next one.
	season_phase:    f32,
	// -90..90, positive north.
	latitude_deg:    f32,
	// Base map elevation in metres; temperature lapses 6.5 C per km.
	elevation_m:     f32,
	// Stable climate stream mixed with Atmosphere_Settings.day_seed.
	world_seed:      u64,
	// Artistic overrides (0 = untouched).
	temp_offset_c:   f32,
	precip_bias:     f32,
	humidity_bias:   f32,
	wind_bias:       f32,
	dust_bias:       f32,
	snow_line_m:     f32,
	weather_enabled: bool,
}

// climate_settings_default keeps the legacy uniform weather distribution: the
// Temperate profile at 45 degrees is the neutral roll every driver was tuned
// against.
climate_settings_default :: proc() -> Climate_Settings {
	return Climate_Settings {
		biome           = .Temperate,
		season          = .Summer,
		season_phase    = 0.0,
		latitude_deg    = 45.0,
		elevation_m     = 0.0,
		world_seed      = 0,
		weather_enabled = true,
	}
}

// Fixed little-endian records for the additive per-map sections.
// Atmosphere grew from 48 bytes (legacy cloud_coverage/density/altitude/speed)
// to 112 bytes with time-of-day/macro wind/three cloud layers, then 120 bytes
// with the day seed. Decoding accepts both older sizes.
ATMOSPHERE_SETTINGS_SERIALIZED_SIZE :: 120
ATMOSPHERE_SETTINGS_V2_SIZE :: 112
ATMOSPHERE_SETTINGS_LEGACY_SIZE :: 48
VOLUMETRIC_FOG_SETTINGS_SERIALIZED_SIZE :: 20
CLIMATE_SETTINGS_SERIALIZED_SIZE :: 48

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

@(private)
post_codec_w_u64 :: proc(out: []u8, pos: ^int, v: u64) {
	post_codec_w_u32(out, pos, u32(v & 0xFFFF_FFFF))
	post_codec_w_u32(out, pos, u32(v >> 32))
}

@(private)
post_codec_r_u64 :: proc(data: []u8, pos: ^int) -> u64 {
	lo := u64(post_codec_r_u32(data, pos))
	hi := u64(post_codec_r_u32(data, pos))
	return lo | (hi << 32)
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

atmosphere_settings_encode :: proc(settings: Atmosphere_Settings) -> [ATMOSPHERE_SETTINGS_SERIALIZED_SIZE]u8 {
	out: [ATMOSPHERE_SETTINGS_SERIALIZED_SIZE]u8
	pos := 0
	post_codec_w_u8(out[:], &pos, u8(settings.mode))
	post_codec_w_f32(out[:], &pos, settings.rayleigh)
	post_codec_w_f32(out[:], &pos, settings.mie)
	post_codec_w_f32(out[:], &pos, settings.ozone)
	post_codec_w_f32(out[:], &pos, settings.haze)
	post_codec_w_f32(out[:], &pos, settings.sun_intensity)
	post_codec_w_f32(out[:], &pos, settings.time_of_day)
	post_codec_w_f32(out[:], &pos, settings.sun_azimuth)
	post_codec_w_f32(out[:], &pos, settings.ground_albedo)
	post_codec_w_f32(out[:], &pos, settings.cloud_time_offset)
	post_codec_w_f32(out[:], &pos, settings.wind_direction)
	post_codec_w_f32(out[:], &pos, settings.wind_speed)
	for layer in settings.cloud_layers {
		post_codec_w_u8(out[:], &pos, u8(layer.kind))
		post_codec_w_f32(out[:], &pos, layer.coverage)
		post_codec_w_f32(out[:], &pos, layer.density)
		post_codec_w_f32(out[:], &pos, layer.altitude)
		post_codec_w_f32(out[:], &pos, layer.speed)
		post_codec_w_f32(out[:], &pos, layer.scale)
	}
	post_codec_w_u64(out[:], &pos, settings.day_seed)
	return out
}

@(private)
atmosphere_settings_read_v2 :: proc(data: []u8) -> (settings: Atmosphere_Settings, pos: int) {
	pos = 0
	settings.mode = Atmosphere_Mode(post_codec_r_u8(data, &pos))
	settings.rayleigh = post_codec_r_f32(data, &pos)
	settings.mie = post_codec_r_f32(data, &pos)
	settings.ozone = post_codec_r_f32(data, &pos)
	settings.haze = post_codec_r_f32(data, &pos)
	settings.sun_intensity = post_codec_r_f32(data, &pos)
	settings.time_of_day = post_codec_r_f32(data, &pos)
	settings.sun_azimuth = post_codec_r_f32(data, &pos)
	settings.ground_albedo = post_codec_r_f32(data, &pos)
	settings.cloud_time_offset = post_codec_r_f32(data, &pos)
	settings.wind_direction = post_codec_r_f32(data, &pos)
	settings.wind_speed = post_codec_r_f32(data, &pos)
	for i in 0 ..< 3 {
		layer := &settings.cloud_layers[i]
		layer.kind = Cloud_Type(post_codec_r_u8(data, &pos))
		layer.coverage = post_codec_r_f32(data, &pos)
		layer.density = post_codec_r_f32(data, &pos)
		layer.altitude = post_codec_r_f32(data, &pos)
		layer.speed = post_codec_r_f32(data, &pos)
		layer.scale = post_codec_r_f32(data, &pos)
	}
	return
}

atmosphere_settings_decode :: proc(data: []u8) -> (settings: Atmosphere_Settings, ok: bool) {
	if len(data) >= ATMOSPHERE_SETTINGS_SERIALIZED_SIZE {
		decoded, pos := atmosphere_settings_read_v2(data)
		decoded.day_seed = post_codec_r_u64(data, &pos)
		return decoded, true
	}
	if len(data) == ATMOSPHERE_SETTINGS_V2_SIZE {
		decoded, _ := atmosphere_settings_read_v2(data)
		return decoded, true
	}
	if len(data) != ATMOSPHERE_SETTINGS_LEGACY_SIZE do return {}, false
	// Legacy 48-byte record: single cloud deck maps onto the low layer.
	settings = atmosphere_settings_default()
	pos := 0
	settings.mode = Atmosphere_Mode(post_codec_r_u8(data, &pos))
	settings.rayleigh = post_codec_r_f32(data, &pos)
	settings.mie = post_codec_r_f32(data, &pos)
	settings.ozone = post_codec_r_f32(data, &pos)
	settings.haze = post_codec_r_f32(data, &pos)
	settings.sun_intensity = post_codec_r_f32(data, &pos)
	settings.cloud_layers[0].coverage = post_codec_r_f32(data, &pos)
	settings.cloud_layers[0].density = post_codec_r_f32(data, &pos)
	settings.cloud_layers[0].altitude = post_codec_r_f32(data, &pos)
	settings.ground_albedo = post_codec_r_f32(data, &pos)
	settings.cloud_layers[0].speed = post_codec_r_f32(data, &pos)
	settings.cloud_time_offset = post_codec_r_f32(data, &pos)
	return settings, true
}

volumetric_fog_settings_encode :: proc(settings: Volumetric_Fog_Settings) -> [VOLUMETRIC_FOG_SETTINGS_SERIALIZED_SIZE]u8 {
	out: [VOLUMETRIC_FOG_SETTINGS_SERIALIZED_SIZE]u8
	pos := 0
	post_codec_w_u8(out[:], &pos, settings.enabled ? 1 : 0)
	post_codec_w_f32(out[:], &pos, settings.density_scale)
	post_codec_w_f32(out[:], &pos, settings.sun_scatter_scale)
	post_codec_w_f32(out[:], &pos, settings.filter_strength)
	post_codec_w_f32(out[:], &pos, settings.height_fog_blend)
	return out
}

volumetric_fog_settings_decode :: proc(data: []u8) -> (settings: Volumetric_Fog_Settings, ok: bool) {
	if len(data) < VOLUMETRIC_FOG_SETTINGS_SERIALIZED_SIZE do return {}, false
	pos := 0
	settings.enabled = post_codec_r_u8(data, &pos) != 0
	settings.density_scale = post_codec_r_f32(data, &pos)
	settings.sun_scatter_scale = post_codec_r_f32(data, &pos)
	settings.filter_strength = post_codec_r_f32(data, &pos)
	settings.height_fog_blend = post_codec_r_f32(data, &pos)
	return settings, true
}

climate_settings_encode :: proc(settings: Climate_Settings) -> [CLIMATE_SETTINGS_SERIALIZED_SIZE]u8 {
	out: [CLIMATE_SETTINGS_SERIALIZED_SIZE]u8
	pos := 0
	post_codec_w_u8(out[:], &pos, u8(settings.biome))
	post_codec_w_u8(out[:], &pos, u8(settings.season))
	post_codec_w_u8(out[:], &pos, settings.weather_enabled ? 1 : 0)
	post_codec_w_u8(out[:], &pos, 0)
	post_codec_w_f32(out[:], &pos, settings.latitude_deg)
	post_codec_w_f32(out[:], &pos, settings.elevation_m)
	post_codec_w_f32(out[:], &pos, settings.season_phase)
	post_codec_w_f32(out[:], &pos, settings.temp_offset_c)
	post_codec_w_f32(out[:], &pos, settings.precip_bias)
	post_codec_w_f32(out[:], &pos, settings.humidity_bias)
	post_codec_w_f32(out[:], &pos, settings.wind_bias)
	post_codec_w_f32(out[:], &pos, settings.dust_bias)
	post_codec_w_f32(out[:], &pos, settings.snow_line_m)
	post_codec_w_u64(out[:], &pos, settings.world_seed)
	return out
}

climate_settings_decode :: proc(data: []u8) -> (settings: Climate_Settings, ok: bool) {
	if len(data) < CLIMATE_SETTINGS_SERIALIZED_SIZE do return {}, false
	pos := 0
	settings.biome = Climate_Biome(post_codec_r_u8(data, &pos))
	settings.season = Climate_Season(post_codec_r_u8(data, &pos))
	settings.weather_enabled = post_codec_r_u8(data, &pos) != 0
	pos += 1 // reserved
	settings.latitude_deg = post_codec_r_f32(data, &pos)
	settings.elevation_m = post_codec_r_f32(data, &pos)
	settings.season_phase = post_codec_r_f32(data, &pos)
	settings.temp_offset_c = post_codec_r_f32(data, &pos)
	settings.precip_bias = post_codec_r_f32(data, &pos)
	settings.humidity_bias = post_codec_r_f32(data, &pos)
	settings.wind_bias = post_codec_r_f32(data, &pos)
	settings.dust_bias = post_codec_r_f32(data, &pos)
	settings.snow_line_m = post_codec_r_f32(data, &pos)
	settings.world_seed = post_codec_r_u64(data, &pos)
	if int(settings.biome) >= CLIMATE_BIOME_COUNT do settings.biome = .Temperate
	if int(settings.season) >= CLIMATE_SEASON_COUNT do settings.season = .Summer
	return settings, true
}

// Vsync_Mode selects the swapchain present mode. Changing it recreates the
// swapchain (a rare, user-driven event), so a graphics menu can apply it
// immediately.
