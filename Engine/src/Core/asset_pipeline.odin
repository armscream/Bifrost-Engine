// Engine/src/Core/asset_pipeline.odin
//
// Cook-time content settings. These describe HOW assets are cooked, not
// how the renderer behaves at runtime.
//
// Ownership rules (enforced by the architecture notes in the asset
// pipeline plan):
//   - Core owns the struct, the defaults, the parser and the serializer.
//     Tools (asset_converter, texture_baker, bmap_baker) and modules read
//     it through Core; nobody defines a parallel settings struct.
//   - Hardware capability flags do NOT live here. Meshlet support,
//     bindless support and descriptor features are runtime checks.
//   - Every key here affects the cooked bytes, so the whole struct is
//     hashed into the cook manifest (see asset_pipeline_settings_hash).
//
// The struct is intentionally flat: one Odin field per TOML key. The
// TOML parser maps keys to struct fields by name, so a flat layout keeps
// the mapping unambiguous and lets the loader apply per-key defaults
// (a missing key keeps its default) instead of replacing the struct.

package Core

import "core:fmt"
import "core:strings"

// ============================================================================
// SETTINGS STRUCT
// ============================================================================

// Vertex_Quantization groups the three vertex channel quant levels.
Vertex_Quantization :: struct {
	position: Quantization_Level,
	uv:       Quantization_Level,
	tangent:  Quantization_Level,
}

// Animation_Quantization groups the three animation channel quant levels.
Animation_Quantization :: struct {
	rotation:    Quantization_Level,
	translation: Quantization_Level,
	scale:       Quantization_Level,
}

Asset_Pipeline_Settings :: struct {
	// --- Schema ---
	schema_version: u32,

	// --- Texture encoding ---
	texture_compression:    Texture_Compression_Format,
	texture_encoder:        Texture_Encoder_Kind,
	generate_mips:          bool,
	max_texture_size:       u32,
	// Per-slot resolution caps. 0 means "use max_texture_size". Base colour
	// always uses max_texture_size; these bound the secondary maps that rarely
	// need full resolution and dominate open-world VRAM.
	texture_max_size_normal:             u32,
	texture_max_size_metallic_roughness: u32,
	texture_max_size_occlusion:          u32,
	texture_max_size_emissive:           u32,
	// Cook textures over max_texture_size at full resolution and flag them
	// virtual-texture candidates instead of clamping them down.
	virtual_textures:       bool,
	colour_space:           Colour_Space,
	normal_map_green_flip:  bool,

	// --- Mesh optimization ---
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

	// --- LOD chain ---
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

	// --- Vertex quantization ---
	oct_encoded_normals:     bool,
	vertex_quant_position:   Quantization_Level,
	vertex_quant_uv:         Quantization_Level,
	vertex_quant_tangent:    Quantization_Level,
	index_buffer_format:     Index_Buffer_Format,

	// --- Animation quantization ---
	anim_quant_rotation:    Quantization_Level,
	anim_quant_translation: Quantization_Level,
	anim_quant_scale:       Quantization_Level,
	bone_weight_format:     Quantization_Level,

	// --- Meshlets ---
	meshlet_build:         bool,
	meshlet_max_vertices:  u32,
	meshlet_max_triangles: u32,
	meshlet_cone_weight:   f32,

	// --- Cook outputs ---
	emit_skinning:  bool,
	cook_report:    bool,
	cook_manifest:  bool,
}

// LOD_TARGET_ERROR_COUNT is the number of `lod_target_error_N` scalars
// the settings table carries. The converter's LOD range is 1..8.
LOD_TARGET_ERROR_COUNT :: 8

// ============================================================================
// DEFAULTS
// ============================================================================

// DEFAULT_ASSET_PIPELINE_SETTINGS holds the recommended cook defaults.
//
// The quantized defaults (U16 positions / U16 UVs / U8 tangents) are only
// safe once the compact GPU vertex layout (Shared/Asset_Formats) and the
// shader decode path exist. Until then the converter writes the F32
// fallback layout regardless of these values, so a project built with
// the shipped defaults still renders correctly.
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
	// LockBorder keeps the mesh silhouette intact, but on OPEN shells
	// (the common case for building / architecture assets) the border
	// is most of the mesh and the simplifier cannot remove anything.
	// The LOD chain then degenerates to copies of LOD 0, so the border
	// lock is OFF by default.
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

	emit_skinning = false,
	cook_report   = true,
	cook_manifest = true,
}

// ============================================================================
// ACCESSORS
// ============================================================================

// asset_pipeline_settings_get returns a pointer to the live
// Asset_Pipeline_Settings. Read-only by convention.
//
// IMPORTANT: this proc reads Core package globals. A DLL that imports
// Core has its OWN copy of those globals - it would see zeros. DLLs
// must use `asset_pipeline_settings_from_lib(ctx)`.
asset_pipeline_settings_get :: proc() -> ^Asset_Pipeline_Settings {
	return &project_settings_get().asset_pipeline
}

// asset_pipeline_settings_from_lib looks up the project's
// Asset_Pipeline_Settings via the supplied Lib_Context. This is the
// path DLLs must use.
asset_pipeline_settings_from_lib :: proc(lib_ctx: ^Lib_Context) -> ^Asset_Pipeline_Settings {
	ps := project_settings_from_lib(lib_ctx)
	if ps == nil do return nil
	return &ps.asset_pipeline
}

// texture_max_size_for_slot returns the pixel cap for a texture slot. Slot
// order matches Texture_Slot in the texture baker and BMAT_SLOT_* in the
// format package: 0 base colour, 1 normal, 2 metallic-roughness, 3 emissive,
// 4 occlusion. A zero cap falls back to max_texture_size, and a cap above it
// is clamped down so the global ceiling always wins.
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

// vertex_quantization_view returns the three vertex quant levels as a
// group. The asset pipeline stores them as flat keys so the TOML
// mapping stays one-to-one; the converter works on the group.
vertex_quantization_view :: proc(s: ^Asset_Pipeline_Settings) -> Vertex_Quantization {
	if s == nil do return {}
	return Vertex_Quantization {
		position = s.vertex_quant_position,
		uv       = s.vertex_quant_uv,
		tangent  = s.vertex_quant_tangent,
	}
}

// animation_quantization_view returns the three animation quant levels
// as a group.
animation_quantization_view :: proc(s: ^Asset_Pipeline_Settings) -> Animation_Quantization {
	if s == nil do return {}
	return Animation_Quantization {
		rotation    = s.anim_quant_rotation,
		translation = s.anim_quant_translation,
		scale       = s.anim_quant_scale,
	}
}

// lod_target_error returns the configured simplification error target
// for the given LOD level (0-based). Out-of-range levels fall back to
// the last configured entry.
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

// lod_target_ratio returns the triangle-retention ratio for the given
// LOD level relative to the base mesh.
//
//   BaseRelative: pow(lod_simplification, level) - level 0 keeps 100%.
//   Sequential:   lod_simplification applied to the previous level.
//
// LOD 0 always returns 1.0.
lod_target_ratio :: proc(s: ^Asset_Pipeline_Settings, level: int) -> f32 {
	if s == nil do return 1.0
	if level <= 0 do return 1.0
	ratio := s.lod_simplification
	if ratio <= 0.0 do return 1.0
	switch s.lod_ratio_mode {
	case .BaseRelative:
		out: f32 = 1.0
		for _ in 0..<level do out *= ratio
		return out
	case .Sequential:
		out: f32 = 1.0
		for _ in 0..<level do out *= ratio
		return out
	}
	return 1.0
}

// ============================================================================
// VALIDATION
// ============================================================================

// validate_asset_pipeline_settings rejects combinations the cook cannot
// honour. Returns an empty string when the settings are usable.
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
	return ""
}

// ASSET_PIPELINE_SCHEMA_VERSION is the highest cook schema this
// toolchain understands. A file declaring a higher version is rejected
// instead of being guessed at.
ASSET_PIPELINE_SCHEMA_VERSION :: u32(1)

// ============================================================================
// SETTINGS HASH
// ============================================================================

// asset_pipeline_settings_hash returns a stable hex digest over every
// key in the asset pipeline settings. Two settings sets with the same
// hash must produce byte-identical cooked output; a change in the hash
// invalidates previously cooked assets.
//
// The hash is FNV-1a over the canonical key=value text produced by
// asset_pipeline_settings_canonical_text. It is deliberately not a
// cryptographic hash: it only has to detect accidental drift.
asset_pipeline_settings_hash :: proc(s: ^Asset_Pipeline_Settings) -> string {
	text := asset_pipeline_settings_canonical_text(s)
	h: u64 = 0xcbf29ce484222325
	for b in text {
		h ~= u64(b)
		h *= 0x100000001b3
	}
	return fmt.tprintf("%016x", h)
}

// asset_pipeline_settings_canonical_text renders the settings as a
// stable, newline-separated `key=value` list. The order is fixed (not
// map-driven), so the text is reproducible across runs and platforms.
asset_pipeline_settings_canonical_text :: proc(s: ^Asset_Pipeline_Settings) -> string {
	if s == nil do return ""

	lines: [dynamic]string
	defer delete(lines)

	append(&lines, fmt.tprintf("schema_version=%d", s.schema_version))
	append(&lines, fmt.tprintf("texture_compression=%s", texture_compression_to_string(s.texture_compression)))
	append(&lines, fmt.tprintf("texture_encoder=%s", texture_encoder_to_string(s.texture_encoder)))
	append(&lines, fmt.tprintf("generate_mips=%v", s.generate_mips))
	append(&lines, fmt.tprintf("max_texture_size=%d", s.max_texture_size))
	// Include only when enabled so projects that never opt in keep their cook
	// hash (and do not recook) after this setting was added.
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
	append(&lines, fmt.tprintf("emit_skinning=%v", s.emit_skinning))
	append(&lines, fmt.tprintf("cook_report=%v", s.cook_report))
	append(&lines, fmt.tprintf("cook_manifest=%v", s.cook_manifest))

	return strings.join(lines[:], "\n")
}
