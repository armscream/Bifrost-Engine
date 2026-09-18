// Engine/src/Tools/texture_baker/bmat_format.odin
//
// .bmat on-disk binary format (Bifrost Material).
//
// Stable, versioned, section-based binary layout designed for the
// runtime renderer. Stores one or more materials, each with a slot
// table referencing .btex textures by their stable .btex source path.
//
// Mirrors .bmap's section-table design so the existing
// Map_DB_Asset_Entry.source path-lookup contract works: a Material
// slot's `texture_source` is the same relative path that
// map_db_register_assets pre-populated during the bake. The runtime
// streamer (Map_DB_Streamer) resolves the relative source through
// map_db_find_asset(type=.Texture) and uploads the .btex via
// gpu_asset_sync_texture.
//
// Layout:
//
//   BMAT_Header {
//     magic:         [4]u8  == 'B','M','A','T'
//     version:       u32     BMAT_VERSION
//     flags:         u32     BMAT_FLAG_*
//     section_count: u16
//     reserved:      u16
//   }
//
//   BMAT_Section_Header { id, length, flags }
//
// Section IDs:
//   1 STRINGS       - shared string table (material names, texture sources)
//   2 HEADER_INFO   - material_count + async_load default
//   3 MATERIALS     - array of BMAT_Material records (one per material)
//
// Per-material slot layout (BMAT_Material):
//   base_color_source           string (offset into STRINGS; 0 = none)
//   normal_source               string (offset; 0 = none)
//   metallic_roughness_source   string (offset; 0 = none)
//   emissive_source             string (offset; 0 = none)
//   occlusion_source            string (offset; 0 = none)
//
// Material parameters match glTF PBR scalars (base_color_factor /
// metallic_factor / roughness_factor / emissive_factor) plus the
// standard PBR pipeline flags. `async_load` is per-material so the
// streamer can decide blocking (small / critical) vs queued (large /
// peripheral) texture uploads on a case-by-case basis.

package main

// ============================================================================
// Magic + version
// ============================================================================

BMAT_MAGIC :: [4]u8{'B', 'M', 'A', 'T'}

BMAT_VERSION_MAJOR :: u32(1)
BMAT_VERSION_MINOR :: u32(0)
BMAT_VERSION_PATCH :: u32(0)

BMAT_VERSION :: u32(
	(BMAT_VERSION_MAJOR << 24) |
	(BMAT_VERSION_MINOR << 16) |
	(BMAT_VERSION_PATCH <<  0),
)

// ============================================================================
// File-level flags
// ============================================================================

BMAT_FLAG_NONE          :: u32(0)
BMAT_FLAG_LITTLE_ENDIAN :: u32(1 << 0) // informational; readers assume LE

// ============================================================================
// Slot ids (stable; the slot table in BMAT_Material is positional).
// ============================================================================
//
// Positional slot indices match the order of `texture_sources` in
// BMAT_Material. New slots append at the end (the existing 5 slots
// keep their indices for forward compatibility).

BMAT_SLOT_BASE_COLOR         :: 0
BMAT_SLOT_NORMAL             :: 1
BMAT_SLOT_METALLIC_ROUGHNESS :: 2
BMAT_SLOT_EMISSIVE           :: 3
BMAT_SLOT_OCCLUSION          :: 4

BMAT_SLOT_COUNT :: 5

// ============================================================================
// Section IDs
// ============================================================================

BMAT_SECTION_NONE     :: u32(0)
BMAT_SECTION_STRINGS  :: u32(1)
BMAT_SECTION_HEADER   :: u32(2)
BMAT_SECTION_MATERIALS :: u32(3)

// ============================================================================
// On-disk structures
// ============================================================================

BMAT_File_Header :: struct #packed {
	magic:        [4]u8,
	version:      u32,
	flags:        u32,
	section_count: u16,
	reserved:     u16,
}

BMAT_Section_Header :: struct #packed {
	id:     u32,
	length: u32, // payload bytes; does not include this 12-byte header
	flags:  u32,
}

BMAT_Header_Info :: struct #packed {
	material_count: u32,
	async_load:     u32, // 0 = default per-material; 1 = all materials async
	reserved:       u64,
}

// BMAT_Material is a #packed record of slot offsets + scalar params.
// `texture_sources[i]` is a u32 offset into the STRINGS section; 0
// means "no texture in this slot". `name_offset` is the material's
// display name. `async_load` overrides the file-level default so the
// streamer can mix blocking + queued textures within a single file.
//
// All texture sources are the same relative path scheme that
// map_db_register_assets uses for Core.Asset_Type.Texture entries:
// the bake tool stores <output>/textures/<name>.btex, and the .bmap
// records the matching `textures/<name>.btex` path under its
// assets[] table so Map_DB_Streamer can find it.
BMAT_Material :: struct #packed {
	name_offset:           u32,
	texture_sources:       [BMAT_SLOT_COUNT]u32, // STRINGS offsets (0 = none)
	base_color_factor:     [4]f32,                 // RGBA, default = {1,1,1,1}
	emissive_factor:       [3]f32,                 // RGB tint
	emissive_strength:     f32,                    // PBR intensity multiplier
	metallic_factor:       f32,                    // 0..1
	roughness_factor:      f32,                    // 0..1
	occlusion_strength:    f32,                    // 0..1
	double_sided:          u32,                    // 0 = false, 1 = true
	transparent:           u32,                    // 0 = false, 1 = true
	alpha_tested:          u32,                    // 0 = false, 1 = true
	async_load:            u32,                    // per-material override; 0 = false, 1 = true
	reserved:              u32,
}

BMAT_MATERIAL_DEFAULT :: BMAT_Material {
	name_offset           = 0,
	texture_sources       = [BMAT_SLOT_COUNT]u32{0, 0, 0, 0, 0},
	base_color_factor     = [4]f32{1, 1, 1, 1},
	emissive_factor       = [3]f32{0, 0, 0},
	emissive_strength     = 1.0,
	metallic_factor       = 1.0,
	roughness_factor      = 1.0,
	occlusion_strength    = 1.0,
	double_sided          = 0,
	transparent           = 0,
	alpha_tested          = 0,
	async_load            = 0,
	reserved              = 0,
}

// ============================================================================
// Errors
// ============================================================================

BMAT_Error :: enum {
	None,
	IO_Error,
	Bad_Magic,
	Unsupported_Version,
	Bad_Section,
	Truncated,
	Allocation_Failed,
	Bad_Slot,
}

BMAT_Result :: struct {
	error:   BMAT_Error,
	message: string,
}