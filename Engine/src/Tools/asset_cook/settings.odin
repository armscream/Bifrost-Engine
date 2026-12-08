// Engine/src/Tools/asset_cook/settings.odin
//
// Maps the project's [asset_pipeline] settings onto the optimizer and LOD
// configuration. Every flag comes from exactly one key, and the LOD target
// errors come from Core so callers cannot disagree with it.

package asset_cook

import Core "../../Core"

options_from_settings :: proc(s: ^Core.Asset_Pipeline_Settings) -> Mesh_Opt_Options {
	return Mesh_Opt_Options {
		vertex_cache_reordering   = s.mesh_vertex_cache_reordering,
		vertex_fetch_optimization = s.mesh_vertex_fetch_optimization,
		overdraw_reordering       = s.mesh_overdraw_reordering,
		overdraw_threshold        = s.mesh_overdraw_threshold,
		simplify_attributes       = s.mesh_simplify_attributes,
		weight_normal             = s.mesh_weight_normal,
		weight_uv                 = s.mesh_weight_uv,
		weight_tangent            = s.mesh_weight_tangent,
		lock_border               = s.mesh_lock_border,
		generate_tangents         = s.mesh_generate_tangents,
		triangle_stripification   = s.mesh_triangle_stripification,
	}
}

lod_config_from_settings :: proc(s: ^Core.Asset_Pipeline_Settings) -> LOD_Config {
	cfg: LOD_Config
	cfg.count = s.lod_count
	cfg.ratio_mode = s.lod_ratio_mode
	cfg.simplification = s.lod_simplification
	for level in 0 ..< Core.LOD_TARGET_ERROR_COUNT {
		cfg.target_errors[level] = Core.lod_target_error(s, level)
	}
	return cfg
}
