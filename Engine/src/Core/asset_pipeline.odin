
package Core

import "core:fmt"
import "core:strings"


Vertex_Quantization :: struct {
	position: Quantization_Level,
	uv:       Quantization_Level,
	tangent:  Quantization_Level,
}

Animation_Quantization :: struct {
	rotation:    Quantization_Level,
	translation: Quantization_Level,
	scale:       Quantization_Level,
}

Asset_Pipeline_Settings :: struct {
	schema_version: u32,

	texture_compression:    Texture_Compression_Format,
	texture_encoder:        Texture_Encoder_Kind,
	generate_mips:          bool,
	max_texture_size:       u32,
	texture_max_size_normal:             u32,
	texture_max_size_metallic_roughness: u32,
	texture_max_size_occlusion:          u32,
	texture_max_size_emissive:           u32,
	virtual_textures:       bool,
	colour_space:           Colour_Space,
	normal_map_green_flip:  bool,

	mesh_vertex_cache_reordering:  bool,
	mesh_vertex_fetch_optimization: bool,
	mesh_overdraw_reordering:      bool,
	mesh_overdraw_threshold:       f32,
	mesh_simplify_attributes:      bool,
	mesh_weight_normal:            f32,
	mesh_weight_uv:                f32,
	mesh_weight_tangent:           f32,
	mesh_lock_border:              bool,
	mesh_generate_tangents:        bool,
	mesh_triangle_stripification:  bool,

	lod_count:        u32,
	lod_ratio_mode:   Lod_Ratio_Mode,
	lod_simplification: f32,
	lod_target_error_0: f32,
	lod_target_error_1: f32,
	lod_target_error_2: f32,
	lod_target_error_3: f32,
	lod_target_error_4: f32,
	lod_target_error_5: f32,
	lod_target_error_6: f32,
	lod_target_error_7: f32,

	oct_encoded_normals:     bool,
	vertex_quant_position:   Quantization_Level,
	vertex_quant_uv:         Quantization_Level,
	vertex_quant_tangent:    Quantization_Level,
	index_buffer_format:     Index_Buffer_Format,

	anim_quant_rotation:    Quantization_Level,
	anim_quant_translation: Quantization_Level,
	anim_quant_scale:       Quantization_Level,
	bone_weight_format:     Quantization_Level,

	meshlet_build:         bool,
	meshlet_max_vertices:  u32,
	meshlet_max_triangles: u32,
	meshlet_cone_weight:   f32,

	collision_mode:              Collision_Mode,
	collision_max_hulls:         u32,
	collision_max_vertices:      u32,
	collision_merge:             bool,
	collision_min_hull_volume:   f32,
	collision_simplify:          f32,
	collision_generate_hitboxes: bool,

	emit_skinning:  bool,
	cook_report:    bool,
	cook_manifest:  bool,
}

LOD_TARGET_ERROR_COUNT :: 8
ASSET_COLLISION_MAX_HULLS_LIMIT :: 64


DEFAULT_ASSET_PIPELINE_SETTINGS := Asset_Pipeline_Settings {
	schema_version = 1,

	texture_compression   = .BC,
	texture_encoder       = .Auto,
	generate_mips         = true,
	max_texture_size      = 2048,
	texture_max_size_normal             = 0,
	texture_max_size_metallic_roughness = 0,
	texture_max_size_occlusion          = 0,
	texture_max_size_emissive           = 0,
	virtual_textures      = true,
	colour_space          = .sRGB,
	normal_map_green_flip = false,

	mesh_vertex_cache_reordering  = true,
	mesh_vertex_fetch_optimization = true,
	mesh_overdraw_reordering      = true,
	mesh_overdraw_threshold       = 1.05,
	mesh_simplify_attributes      = true,
	mesh_weight_normal            = 1.0,
	mesh_weight_uv                = 2.0,
	mesh_weight_tangent           = 0.5,
	mesh_lock_border              = false,
	mesh_generate_tangents        = true,
	mesh_triangle_stripification  = false,

	lod_count           = 4,
	lod_ratio_mode      = .BaseRelative,
	lod_simplification  = 0.6,
	lod_target_error_0  = 0.0,
	lod_target_error_1  = 0.01,
	lod_target_error_2  = 0.03,
	lod_target_error_3  = 0.06,
	lod_target_error_4  = 0.10,
	lod_target_error_5  = 0.15,
	lod_target_error_6  = 0.20,
	lod_target_error_7  = 0.25,

	oct_encoded_normals  = true,
	vertex_quant_position = .U16,
	vertex_quant_uv       = .U16,
	vertex_quant_tangent  = .U8,
	index_buffer_format   = .Auto,

	anim_quant_rotation    = .U16,
	anim_quant_translation = .U16,
	anim_quant_scale       = .U8,
	bone_weight_format     = .U8,

	meshlet_build         = false,
	meshlet_max_vertices  = 64,
	meshlet_max_triangles = 124,
	meshlet_cone_weight   = 0.25,

	collision_mode              = .Bounds_Box,
	collision_max_hulls         = 8,
	collision_max_vertices      = PHYSICS_MAX_CONVEX_HULL_VERTICES,
	collision_merge             = true,
	collision_min_hull_volume   = 0.001,
	collision_simplify          = 0.0,
	collision_generate_hitboxes = false,

	emit_skinning = false,
	cook_report   = true,
	cook_manifest = true,
}


asset_pipeline_settings_get :: proc() -> ^Asset_Pipeline_Settings {
	return &project_settings_get().asset_pipeline
}

asset_pipeline_settings_from_lib :: proc(lib_ctx: ^Lib_Context) -> ^Asset_Pipeline_Settings {
	ps := project_settings_from_lib(lib_ctx)
	if ps == nil do return nil
	return &ps.asset_pipeline
}

texture_max_size_for_slot :: proc(s: ^Asset_Pipeline_Settings, slot: int) -> u32 {
	if s == nil do return 2048
	base := max(s.max_texture_size, 1)
	cap: u32
	switch slot {
	case 1: cap = s.texture_max_size_normal
	case 2: cap = s.texture_max_size_metallic_roughness
	case 3: cap = s.texture_max_size_emissive
	case 4: cap = s.texture_max_size_occlusion
	}
	if cap == 0 || cap > base do return base
	return cap
}

vertex_quantization_view :: proc(s: ^Asset_Pipeline_Settings) -> Vertex_Quantization {
	if s == nil do return {}
	return Vertex_Quantization {
		position = s.vertex_quant_position,
		uv       = s.vertex_quant_uv,
		tangent  = s.vertex_quant_tangent,
	}
}

animation_quantization_view :: proc(s: ^Asset_Pipeline_Settings) -> Animation_Quantization {
	if s == nil do return {}
	return Animation_Quantization {
		rotation    = s.anim_quant_rotation,
		translation = s.anim_quant_translation,
		scale       = s.anim_quant_scale,
	}
}

lod_target_error :: proc(s: ^Asset_Pipeline_Settings, level: int) -> f32 {
	if s == nil do return 0.0
	switch level {
	case 0: return s.lod_target_error_0
	case 1: return s.lod_target_error_1
	case 2: return s.lod_target_error_2
	case 3: return s.lod_target_error_3
	case 4: return s.lod_target_error_4
	case 5: return s.lod_target_error_5
	case 6: return s.lod_target_error_6
	case 7: return s.lod_target_error_7
	}
	return s.lod_target_error_7
}



validate_asset_pipeline_settings :: proc(s: ^Asset_Pipeline_Settings) -> string {
	if s == nil do return "asset pipeline settings are missing"
	if s.schema_version == 0 {
		return "asset_pipeline.schema_version must be >= 1"
	}
	if s.schema_version > ASSET_PIPELINE_SCHEMA_VERSION {
		return fmt.tprintf(
			"asset_pipeline.schema_version %d is newer than the supported version %d; re-cook with a newer toolchain",
			s.schema_version, ASSET_PIPELINE_SCHEMA_VERSION,
		)
	}
	if s.lod_count > LOD_TARGET_ERROR_COUNT {
		return fmt.tprintf(
			"asset_pipeline.lod_count %d exceeds the %d available lod_target_error entries",
			s.lod_count, LOD_TARGET_ERROR_COUNT,
		)
	}
	if s.lod_count == 0 {
		return "asset_pipeline.lod_count must be >= 1"
	}
	if s.lod_simplification <= 0.0 || s.lod_simplification >= 1.0 {
		return fmt.tprintf(
			"asset_pipeline.lod_simplification must be in (0, 1); got %.3f",
			s.lod_simplification,
		)
	}
	if s.max_texture_size < 1 {
		return "asset_pipeline.max_texture_size must be >= 1"
	}
	if s.meshlet_build {
		if s.meshlet_max_vertices < 3 || s.meshlet_max_vertices > 256 {
			return "asset_pipeline.meshlet_max_vertices must be in [3, 256]"
		}
		if s.meshlet_max_triangles < 1 || s.meshlet_max_triangles > 512 {
			return "asset_pipeline.meshlet_max_triangles must be in [1, 512]"
		}
	}
	if s.collision_max_hulls < 1 || s.collision_max_hulls > ASSET_COLLISION_MAX_HULLS_LIMIT {
		return fmt.tprintf(
			"asset_pipeline.collision_max_hulls must be in [1, %d]; got %d",
			ASSET_COLLISION_MAX_HULLS_LIMIT, s.collision_max_hulls,
		)
	}
	if s.collision_max_vertices < 4 || s.collision_max_vertices > PHYSICS_MAX_CONVEX_HULL_VERTICES {
		return fmt.tprintf(
			"asset_pipeline.collision_max_vertices must be in [4, %d]; got %d",
			PHYSICS_MAX_CONVEX_HULL_VERTICES, s.collision_max_vertices,
		)
	}
	if s.collision_min_hull_volume < 0 {
		return "asset_pipeline.collision_min_hull_volume must be >= 0"
	}
	if s.collision_simplify < 0 || s.collision_simplify > 1 {
		return fmt.tprintf(
			"asset_pipeline.collision_simplify must be in [0, 1]; got %.3f",
			s.collision_simplify,
		)
	}
	return ""
}

ASSET_PIPELINE_SCHEMA_VERSION :: u32(1)


asset_pipeline_settings_hash :: proc(s: ^Asset_Pipeline_Settings) -> string {
	text := asset_pipeline_settings_canonical_text(s)
	defer delete(text)
	h: u64 = 0xcbf29ce484222325
	for b in text {
		h ~= u64(b)
		h *= 0x100000001b3
	}
	return fmt.tprintf("%016x", h)
}

asset_pipeline_settings_canonical_text :: proc(s: ^Asset_Pipeline_Settings) -> string {
	if s == nil do return ""

	lines: [dynamic]string
	defer delete(lines)

	append(&lines, fmt.tprintf("schema_version=%d", s.schema_version))
	append(&lines, fmt.tprintf("texture_compression=%s", texture_compression_to_string(s.texture_compression)))
	append(&lines, fmt.tprintf("texture_encoder=%s", texture_encoder_to_string(s.texture_encoder)))
	append(&lines, fmt.tprintf("generate_mips=%v", s.generate_mips))
	append(&lines, fmt.tprintf("max_texture_size=%d", s.max_texture_size))
	if s.virtual_textures {
		append(&lines, "virtual_textures=true")
	}
	if s.texture_max_size_normal != 0 {
		append(&lines, fmt.tprintf("texture_max_size_normal=%d", s.texture_max_size_normal))
	}
	if s.texture_max_size_metallic_roughness != 0 {
		append(&lines, fmt.tprintf("texture_max_size_metallic_roughness=%d", s.texture_max_size_metallic_roughness))
	}
	if s.texture_max_size_occlusion != 0 {
		append(&lines, fmt.tprintf("texture_max_size_occlusion=%d", s.texture_max_size_occlusion))
	}
	if s.texture_max_size_emissive != 0 {
		append(&lines, fmt.tprintf("texture_max_size_emissive=%d", s.texture_max_size_emissive))
	}
	append(&lines, fmt.tprintf("colour_space=%s", colour_space_to_string(s.colour_space)))
	append(&lines, fmt.tprintf("normal_map_green_flip=%v", s.normal_map_green_flip))
	append(&lines, fmt.tprintf("mesh_vertex_cache_reordering=%v", s.mesh_vertex_cache_reordering))
	append(&lines, fmt.tprintf("mesh_vertex_fetch_optimization=%v", s.mesh_vertex_fetch_optimization))
	append(&lines, fmt.tprintf("mesh_overdraw_reordering=%v", s.mesh_overdraw_reordering))
	append(&lines, fmt.tprintf("mesh_overdraw_threshold=%g", s.mesh_overdraw_threshold))
	append(&lines, fmt.tprintf("mesh_simplify_attributes=%v", s.mesh_simplify_attributes))
	append(&lines, fmt.tprintf("mesh_weight_normal=%g", s.mesh_weight_normal))
	append(&lines, fmt.tprintf("mesh_weight_uv=%g", s.mesh_weight_uv))
	append(&lines, fmt.tprintf("mesh_weight_tangent=%g", s.mesh_weight_tangent))
	append(&lines, fmt.tprintf("mesh_lock_border=%v", s.mesh_lock_border))
	append(&lines, fmt.tprintf("mesh_generate_tangents=%v", s.mesh_generate_tangents))
	append(&lines, fmt.tprintf("mesh_triangle_stripification=%v", s.mesh_triangle_stripification))
	append(&lines, fmt.tprintf("lod_count=%d", s.lod_count))
	append(&lines, fmt.tprintf("lod_ratio_mode=%s", lod_ratio_mode_to_string(s.lod_ratio_mode)))
	append(&lines, fmt.tprintf("lod_simplification=%g", s.lod_simplification))
	append(&lines, fmt.tprintf("lod_target_error_0=%g", s.lod_target_error_0))
	append(&lines, fmt.tprintf("lod_target_error_1=%g", s.lod_target_error_1))
	append(&lines, fmt.tprintf("lod_target_error_2=%g", s.lod_target_error_2))
	append(&lines, fmt.tprintf("lod_target_error_3=%g", s.lod_target_error_3))
	append(&lines, fmt.tprintf("lod_target_error_4=%g", s.lod_target_error_4))
	append(&lines, fmt.tprintf("lod_target_error_5=%g", s.lod_target_error_5))
	append(&lines, fmt.tprintf("lod_target_error_6=%g", s.lod_target_error_6))
	append(&lines, fmt.tprintf("lod_target_error_7=%g", s.lod_target_error_7))
	append(&lines, fmt.tprintf("oct_encoded_normals=%v", s.oct_encoded_normals))
	append(&lines, fmt.tprintf("vertex_quant_position=%s", quant_level_to_string(s.vertex_quant_position)))
	append(&lines, fmt.tprintf("vertex_quant_uv=%s", quant_level_to_string(s.vertex_quant_uv)))
	append(&lines, fmt.tprintf("vertex_quant_tangent=%s", quant_level_to_string(s.vertex_quant_tangent)))
	append(&lines, fmt.tprintf("index_buffer_format=%s", index_format_to_string(s.index_buffer_format)))
	append(&lines, fmt.tprintf("anim_quant_rotation=%s", quant_level_to_string(s.anim_quant_rotation)))
	append(&lines, fmt.tprintf("anim_quant_translation=%s", quant_level_to_string(s.anim_quant_translation)))
	append(&lines, fmt.tprintf("anim_quant_scale=%s", quant_level_to_string(s.anim_quant_scale)))
	append(&lines, fmt.tprintf("bone_weight_format=%s", quant_level_to_string(s.bone_weight_format)))
	append(&lines, fmt.tprintf("meshlet_build=%v", s.meshlet_build))
	append(&lines, fmt.tprintf("meshlet_max_vertices=%d", s.meshlet_max_vertices))
	append(&lines, fmt.tprintf("meshlet_max_triangles=%d", s.meshlet_max_triangles))
	append(&lines, fmt.tprintf("meshlet_cone_weight=%g", s.meshlet_cone_weight))
	append(&lines, fmt.tprintf("collision_mode=%s", collision_mode_to_string(s.collision_mode)))
	append(&lines, fmt.tprintf("collision_max_hulls=%d", s.collision_max_hulls))
	append(&lines, fmt.tprintf("collision_max_vertices=%d", s.collision_max_vertices))
	append(&lines, fmt.tprintf("collision_merge=%v", s.collision_merge))
	append(&lines, fmt.tprintf("collision_min_hull_volume=%g", s.collision_min_hull_volume))
	append(&lines, fmt.tprintf("collision_simplify=%g", s.collision_simplify))
	append(&lines, fmt.tprintf("collision_generate_hitboxes=%v", s.collision_generate_hitboxes))
	append(&lines, fmt.tprintf("emit_skinning=%v", s.emit_skinning))
	append(&lines, fmt.tprintf("cook_report=%v", s.cook_report))
	append(&lines, fmt.tprintf("cook_manifest=%v", s.cook_manifest))

	return strings.join(lines[:], "\n")
}
