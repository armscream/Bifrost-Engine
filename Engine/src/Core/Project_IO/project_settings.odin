
package Project_IO

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core ".."

import toml "../../dependencies/toml_parser"
import ts "../../dependencies/toml_serializer"

@(private)
sanitize_ecs_settings :: proc(s: ^Core.ECS_Settings) {
	if s == nil do return
	if s.entity_capacity == 0 {
		s.entity_capacity = Core.DEFAULT_ECS_SETTINGS.entity_capacity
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
sanitize_spatial_settings :: proc(s: ^Core.Spatial_Settings) {
	if s == nil do return
	if s.loads_per_frame == 0 do s.loads_per_frame = Core.DEFAULT_SPATIAL_SETTINGS.loads_per_frame
	if s.unloads_per_frame == 0 do s.unloads_per_frame = Core.DEFAULT_SPATIAL_SETTINGS.unloads_per_frame
	if s.view_distance < 0 do s.view_distance = 0
}

@(private)
sanitize_network_settings :: proc(s: ^Core.Network_Settings) {
	if s == nil do return
	if s.port == 0 do s.port = Core.DEFAULT_NETWORK_SETTINGS.port
	if s.max_players == 0 do s.max_players = Core.DEFAULT_NETWORK_SETTINGS.max_players
}

@(private)
apply_default_scalars :: proc(s: ^Core.Project_Settings) {
	s.renderer_settings = Core.DEFAULT_RENDERER_SETTINGS
	s.asset_pipeline = Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	s.spatial_settings = Core.DEFAULT_SPATIAL_SETTINGS
	s.ecs_settings = Core.DEFAULT_ECS_SETTINGS
	s.network_settings = Core.DEFAULT_NETWORK_SETTINGS
	s.asset_root = Core.DEFAULT_ASSET_ROOT
	s.startup_map = Core.DEFAULT_STARTUP_MAP
}

inject_default_project_settings :: proc() {
	s := Core.project_settings_get()
	s.project_name = "New Project"
	s.version = Core.BASEVERSION
	apply_default_scalars(s)

	default_modules := []Core.Project_Module {
		{name = "BF_GPU", version = Core.BASEVERSION, enabled = true, required = true},
		{name = "BF_DAG", version = Core.BASEVERSION, enabled = true, required = true},
		{name = "BF_ECS", version = Core.BASEVERSION, enabled = true, required = true},
		{name = "BF_Agent", version = Core.BASEVERSION, enabled = true},
		{name = "BF_MapDB", version = Core.BASEVERSION, enabled = true, required = true},
		{name = "BF_REP", version = Core.BASEVERSION, enabled = true},
		{name = "BF_Input", version = Core.BASEVERSION, enabled = true, required = true},
		{name = "BF_Miniaudio", version = Core.BASEVERSION, enabled = false},
		{name = "BF_Box3D_Physics", version = Core.BASEVERSION, enabled = false},
		{name = "ATLAS-RMGUI", version = Core.BASEVERSION, enabled = false},
		{name = "BF_Scripting", version = Core.BASEVERSION, enabled = false},
		{name = "BF_Editor", version = Core.BASEVERSION, enabled = false},
		{name = "BF_ENet", version = Core.BASEVERSION, enabled = true},
	}
	append(&s.modules, ..default_modules)

	default_extensions := []Core.Project_Extension {
		{name = "BF_GPU_Mesh", version = Core.BASEVERSION, enabled = false},
		{name = "BF_GPU_Optics", version = Core.BASEVERSION, enabled = true},
		{name = "BF_Editor_Level", version = Core.Version{0, 1, 0}, enabled = true},
	}
	append(&s.extensions, ..default_extensions)

	default_plugins := []Core.Project_Plugin {
		{name = "Example Plugin", version = Core.BASEVERSION, enabled = false},
	}
	append(&s.plugins, ..default_plugins)
}


@(private)
project_config_path :: proc(allocator := context.allocator) -> (string, bool) {
	exe_dir, err := os.get_executable_directory(allocator)
	if err != nil {
		return "", false
	}
	defer delete(exe_dir, allocator)
	path, jerr := filepath.join({exe_dir, "config", "project.toml"}, allocator)
	if jerr != nil {
		return "", false
	}

	// Dev-tree executables live in <project>/bin/<profile>. The canonical
	// <project>/config/project.toml is the file the editor's Project Settings
	// dialog and the cook tools write, so prefer it over the build-time copy
	// next to the executable.
	exe_parent := path_dir(exe_dir)
	if strings.equal_fold(filepath.base(exe_parent), "bin") {
		project_dir := path_dir(exe_parent)
		canonical, cerr := filepath.join({project_dir, "config", "project.toml"}, allocator)
		if cerr == nil {
			if os.exists(canonical) {
				delete(path, allocator)
				return canonical, true
			}
			delete(canonical, allocator)
		}
	}
	return path, true
}

@(private)
clear_component_lists :: proc(s: ^Core.Project_Settings) {
	if s == nil do return
	delete(s.modules)
	delete(s.extensions)
	delete(s.plugins)
	s.modules = nil
	s.extensions = nil
	s.plugins = nil
}

@(private)
validate_project_entries :: proc(s: ^Core.Project_Settings) -> bool {
	if s == nil do return false
	ok := true
	ok &= validate_entry_list("module", s.modules)
	ok &= validate_entry_list("extension", s.extensions)
	ok &= validate_entry_list("plugin", s.plugins)
	return ok
}

@(private)
validate_entry_list :: proc(kind: string, entries: [dynamic]Core.Component_Project_Entry) -> bool {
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


@(private)
path_dir :: proc(path: string) -> string {
	i := len(path)
	for i > 0 && (path[i-1] == '\\' || path[i-1] == '/') do i -= 1
	if i == 0 do return "/"

	idx := strings.last_index_byte(path[:i], '\\')
	if idx < 0 do idx = strings.last_index_byte(path[:i], '/')
	if idx < 0 do return "."

	if idx == 2 && path[1] == ':' && i >= 3 do return path[:3]
	if idx == 0 do return path[:1]
	return path[:idx]
}

project_root_from_config :: proc(config_path: string) -> string {
	return path_dir(path_dir(config_path))
}

@(private)
resolve_asset_root :: proc(s: ^Core.Project_Settings, project_root: string) -> bool {
	if s == nil do return false
	if len(s.asset_root) == 0 {
		s.asset_root = Core.DEFAULT_ASSET_ROOT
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

	candidate, jerr := filepath.join({project_root, s.asset_root}, context.allocator)
	if jerr != nil {
		return false
	}
	defer delete(candidate)

	// Dev-tree executables live in <project>/bin/<profile>. Prefer the
	// canonical <project>/<asset_root> tree there: editor saves land in the
	// canonical tree, and the build copy mirrored into bin/<profile>/import is
	// only for distribution. Distributed exes keep using the copy beside them.
	if strings.equal_fold(filepath.base(path_dir(project_root)), "bin") {
		project_dir := path_dir(path_dir(project_root))
		if len(project_dir) > 0 {
			canonical, cerr := filepath.join({project_dir, s.asset_root}, context.allocator)
			if cerr == nil {
				defer delete(canonical)
				if os.exists(canonical) {
					s.asset_root_absolute = strings.clone(canonical)
					return true
				}
			}
		}
	}

	if os.exists(candidate) {
		s.asset_root_absolute = strings.clone(candidate)
		return true
	}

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

	s.asset_root_absolute = strings.clone(candidate)
	return true
}


load_project_settings :: proc(path: string) -> bool {
	return load_project_settings_into(Core.project_settings_get(), path)
}

load_project_settings_into :: proc(s: ^Core.Project_Settings, path: string) -> bool {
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

	clear_component_lists(s)
	apply_default_scalars(s)

	unmarshal_err := toml.unmarshal(data, s)
	if unmarshal_err != .None {
		log.errorf("[Core] Could not parse %s: %v", path, unmarshal_err)
		return false
	}

	sanitize_ecs_settings(&s.ecs_settings)
	sanitize_spatial_settings(&s.spatial_settings)
	sanitize_network_settings(&s.network_settings)

	if !validate_project_entries(s) {
		return false
	}

	if msg := Core.validate_asset_pipeline_settings(&s.asset_pipeline); len(msg) > 0 {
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

save_project_settings :: proc(path: string) -> bool {
	return save_project_settings_into(Core.project_settings_get(), path)
}

save_project_settings_into :: proc(s: ^Core.Project_Settings, path: string) -> bool {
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

cleanup_project_settings :: proc(s: ^Core.Project_Settings) {
	if s == nil do return
	clear_component_lists(s)
	if len(s.asset_root_absolute) > 0 {
		delete(s.asset_root_absolute)
		s.asset_root_absolute = ""
	}
}

setup_default_project_settings_toml :: proc() -> bool {
	path, ok := project_config_path()
	if !ok {
		fmt.eprintln("Failed to resolve config/project.toml next to the executable")
		return false
	}
	defer delete(path)

	if !save_project_settings_into(Core.project_settings_get(), path) do return false
	fmt.printfln("Wrote default project configuration to %s", path)
	return true
}

render_project_settings_toml :: proc(s: Core.Project_Settings) -> string {
	doc: ts.Document
	ts.document_init(&doc)
	defer ts.document_destroy(&doc)

	ts.doc_add_string(&doc, "project_name", s.project_name)
	ts.doc_add_string(&doc, "asset_root", s.asset_root)
	ts.doc_add_string(&doc, "startup_map", s.startup_map)

	append(&doc.entries, ts.Key_Value{key = "version", value = version_inline(s.version)})

	renderer_settings_inline_into(&doc, s.renderer_settings)

	spatial_settings_inline_into(&doc, s.spatial_settings)

	ecs_settings_inline_into(&doc, s.ecs_settings)

	network_settings_inline_into(&doc, s.network_settings)

	asset_pipeline_section_into(&doc, s.asset_pipeline)

	component_entries_into(&doc, "modules", s.modules)
	component_entries_into(&doc, "extensions", s.extensions)
	component_entries_into(&doc, "plugins", s.plugins)

	return ts.writer_to_string(&doc)
}

@(private)
renderer_settings_inline_into :: proc(doc: ^ts.Document, r: Core.Renderer_Settings) {
	t: ts.Inline_Table
	ts.inline_table_init(&t)
	ts.it_add_int(&t, "Window_Width", int(r.Window_Width))
	ts.it_add_int(&t, "Window_Height", int(r.Window_Height))
	ts.it_add_string(&t, "quality_preset", Core.quality_preset_name(r.quality_preset))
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
	ts.it_add_bool(&t, "sun_contact_shadows", r.sun_contact_shadows)
	ts.it_add_bool(&t, "depth_prepass", r.depth_prepass)
	ts.it_add_bool(&t, "specular_antialiasing", r.specular_antialiasing)
	ts.it_add_string(&t, "vsync", vsync_mode_name(r.vsync))
	ts.it_add_int(&t, "frame_rate_limit", int(r.frame_rate_limit))
	ts.it_add_string(&t, "environment_hdr", r.environment_hdr)
	ts.it_add_float(&t, "ambient_light", f64(r.ambient_light))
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
	ts.it_add_float(&t, "terrain_view_distance_chunks", f64(r.terrain_view_distance_chunks))
	ts.it_add_float(&t, "terrain_lod_subdivide", f64(r.terrain_lod_subdivide))
	ts.it_add_float(&t, "terrain_chunk_cells", f64(r.terrain_chunk_cells))
	ts.it_add_int(&t, "terrain_tile_base_step", int(r.terrain_tile_base_step))
	ts.it_add_int(&t, "terrain_tile_format", int(r.terrain_tile_format))
	ts.it_add_int(&t, "terrain_tile_cells", int(r.terrain_tile_cells))

	append(&doc.entries, ts.Key_Value{key = "renderer_settings", value = t})
}

@(private)
vsync_mode_name :: proc(mode: Core.Vsync_Mode) -> string {
	switch mode {
	case .Off:     return "Off"
	case .Mailbox: return "Mailbox"
	case .Fifo:    return "Fifo"
	}
	return "Mailbox"
}

@(private)
exposure_mode_name :: proc(mode: Core.Exposure_Mode) -> string {
	switch mode {
	case .Environment: return "Environment"
	case .Manual:      return "Manual"
	case .Auto:        return "Auto"
	}
	return "Environment"
}

@(private)
tonemap_mode_name :: proc(mode: Core.Tonemap_Mode) -> string {
	switch mode {
	case .Aces:     return "Aces"
	case .Reinhard: return "Reinhard"
	case .Neutral:  return "Neutral"
	}
	return "Aces"
}

@(private)
anti_aliasing_mode_name :: proc(mode: Core.Anti_Aliasing_Mode) -> string {
	switch mode {
	case .Off:    return "Off"
	case .Fxaa:   return "Fxaa"
	case .Msaa2x: return "Msaa2x"
	case .Msaa4x: return "Msaa4x"
	case .Smaa:   return "Smaa"
	case .SmaaDepth: return "SmaaDepth"
	case .Cmaa2:  return "Cmaa2"
	case .Msaa2xSmaa: return "Msaa2xSmaa"
	case .Msaa4xSmaa: return "Msaa4xSmaa"
	}
	return "Off"
}

@(private)
ambient_occlusion_mode_name :: proc(mode: Core.Ambient_Occlusion_Mode) -> string {
	switch mode {
	case .Off:    return "Off"
	case .SSAO:   return "SSAO"
	case .GTAO:   return "GTAO"
	case .Cortao: return "Cortao"
	case .RTAO:   return "RTAO"
	}
	return "Off"
}

@(private)
spatial_settings_inline_into :: proc(doc: ^ts.Document, s: Core.Spatial_Settings) {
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

@(private)
ecs_settings_inline_into :: proc(doc: ^ts.Document, e: Core.ECS_Settings) {
	t: ts.Inline_Table
	ts.inline_table_init(&t)
	ts.it_add_int(&t, "entity_capacity", int(e.entity_capacity))
	ts.it_add_int(&t, "builtin_component_capacity", int(e.builtin_component_capacity))

	append(&doc.entries, ts.Key_Value{key = "ecs_settings", value = t})
}

@(private)
network_settings_inline_into :: proc(doc: ^ts.Document, n: Core.Network_Settings) {
	t: ts.Inline_Table
	ts.inline_table_init(&t)
	ts.it_add_string(&t, "default_mode", Core.session_mode_variant_name(n.default_mode))
	ts.it_add_int(&t, "port", int(n.port))
	ts.it_add_int(&t, "max_players", int(n.max_players))
	ts.it_add_string(&t, "server_name", n.server_name)

	append(&doc.entries, ts.Key_Value{key = "network_settings", value = t})
}

@(private)
asset_pipeline_section_into :: proc(doc: ^ts.Document, a: Core.Asset_Pipeline_Settings) {
	t: ts.Table
	ts.table_init(&t, "asset_pipeline")

	ts.t_add_int(&t, "schema_version", int(a.schema_version))

	ts.t_add_string(&t, "texture_compression", Core.texture_compression_to_string(a.texture_compression))
	ts.t_add_string(&t, "texture_encoder", Core.texture_encoder_to_string(a.texture_encoder))
	ts.t_add_bool(&t, "generate_mips", a.generate_mips)
	ts.t_add_int(&t, "max_texture_size", int(a.max_texture_size))
	ts.t_add_int(&t, "texture_max_size_normal", int(a.texture_max_size_normal))
	ts.t_add_int(&t, "texture_max_size_metallic_roughness", int(a.texture_max_size_metallic_roughness))
	ts.t_add_int(&t, "texture_max_size_occlusion", int(a.texture_max_size_occlusion))
	ts.t_add_int(&t, "texture_max_size_emissive", int(a.texture_max_size_emissive))
	ts.t_add_bool(&t, "virtual_textures", a.virtual_textures)
	ts.t_add_string(&t, "colour_space", Core.colour_space_to_string(a.colour_space))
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
	ts.t_add_string(&t, "lod_ratio_mode", Core.lod_ratio_mode_to_string(a.lod_ratio_mode))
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
	ts.t_add_string(&t, "vertex_quant_position", Core.quant_level_to_string(a.vertex_quant_position))
	ts.t_add_string(&t, "vertex_quant_uv", Core.quant_level_to_string(a.vertex_quant_uv))
	ts.t_add_string(&t, "vertex_quant_tangent", Core.quant_level_to_string(a.vertex_quant_tangent))
	ts.t_add_string(&t, "index_buffer_format", Core.index_format_to_string(a.index_buffer_format))

	ts.t_add_string(&t, "anim_quant_rotation", Core.quant_level_to_string(a.anim_quant_rotation))
	ts.t_add_string(&t, "anim_quant_translation", Core.quant_level_to_string(a.anim_quant_translation))
	ts.t_add_string(&t, "anim_quant_scale", Core.quant_level_to_string(a.anim_quant_scale))
	ts.t_add_string(&t, "bone_weight_format", Core.quant_level_to_string(a.bone_weight_format))

	ts.t_add_bool(&t, "meshlet_build", a.meshlet_build)
	ts.t_add_int(&t, "meshlet_max_vertices", int(a.meshlet_max_vertices))
	ts.t_add_int(&t, "meshlet_max_triangles", int(a.meshlet_max_triangles))
	ts.t_add_float(&t, "meshlet_cone_weight", f64(a.meshlet_cone_weight))

	ts.t_add_string(&t, "collision_mode", Core.collision_mode_to_string(a.collision_mode))
	ts.t_add_int(&t, "collision_max_hulls", int(a.collision_max_hulls))
	ts.t_add_int(&t, "collision_max_vertices", int(a.collision_max_vertices))
	ts.t_add_bool(&t, "collision_merge", a.collision_merge)
	ts.t_add_float(&t, "collision_min_hull_volume", f64(a.collision_min_hull_volume))
	ts.t_add_float(&t, "collision_simplify", f64(a.collision_simplify))
	ts.t_add_bool(&t, "collision_generate_hitboxes", a.collision_generate_hitboxes)

	ts.t_add_bool(&t, "emit_skinning", a.emit_skinning)
	ts.t_add_bool(&t, "cook_report", a.cook_report)
	ts.t_add_bool(&t, "cook_manifest", a.cook_manifest)

	ts.doc_add_table(doc, &t)
}

@(private)
version_inline :: proc(v: Core.Version) -> ts.Inline_Table {
	it: ts.Inline_Table
	ts.inline_table_init(&it)
	ts.it_add_int(&it, "major", int(v.major))
	ts.it_add_int(&it, "minor", int(v.minor))
	ts.it_add_int(&it, "patch", int(v.patch))
	return it
}

@(private)
component_entries_into :: proc(doc: ^ts.Document, name: string, entries: [dynamic]Core.Component_Project_Entry) {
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
