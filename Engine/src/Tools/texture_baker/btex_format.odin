// Engine/src/Tools/texture_baker/btex_format.odin
//
// .btex on-disk binary format (Bifrost Texture).
//
// Stable, versioned, section-based binary layout designed for the
// runtime renderer. Stores a single 2D image with a tightly-packed
// mip chain in one of the supported encodings (RGBA8 / BC7 / BC5).
//
// Mirrors .bmesh's design: BMESH-style header + section table. The
// section table is the forward-compat boundary; readers MUST skip
// unknown section ids without aborting.
//
// Layout:
//
//   BTEX_Header {
//     magic:         [4]u8  == 'B','T','E','X'
//     version:       u32     BTEX_VERSION
//     flags:         u32     BTEX_FLAG_*
//     section_count: u16
//     reserved:      u16
//   }
//
//   BTEX_Section_Header {
//     id:     u32      BTEX_SECTION_*
//     length: u32      payload bytes (does not include this header)
//     flags:  u32      reserved
//   }
//
// Section IDs:
//   1 STRINGS       - shared string table (texture name, debug tag)
//   2 HEADER_INFO   - dimensions + format + sampler flags
//   3 SAMPLER       - Sampler_Description mirror
//   4 MIP_CHAIN     - tightly packed mip chain (mip 0 first, then 1, ...)
//
// The runtime lays out each mip as <16-byte aligned> block of
// <bytes_per_pixel * width * height> for RGBA8, or <16-byte aligned
// block_count * 16 bytes> for BCn. The MIP_CHAIN payload is the raw
// concatenation in mip-order; offsets are computed from the per-mip
// dimensions in HEADER_INFO.

package main

// ============================================================================
// Magic + version
// ============================================================================

BTEX_MAGIC :: [4]u8{'B', 'T', 'E', 'X'}

BTEX_VERSION_MAJOR :: u32(1)
BTEX_VERSION_MINOR :: u32(0)
BTEX_VERSION_PATCH :: u32(0)

BTEX_VERSION :: u32(
	(BTEX_VERSION_MAJOR << 24) |
	(BTEX_VERSION_MINOR << 16) |
	(BTEX_VERSION_PATCH <<  0),
)

// ============================================================================
// File-level flags
// ============================================================================

BTEX_FLAG_NONE          :: u32(0)
BTEX_FLAG_LITTLE_ENDIAN :: u32(1 << 0) // informational; readers assume LE
BTEX_FLAG_SRGB          :: u32(1 << 1) // pixel data is sRGB (BC7 baseColor / emissive)
BTEX_FLAG_HAS_MIPS      :: u32(1 << 2) // MIP_CHAIN payload contains > 1 mip

// ============================================================================
// Encoding
// ============================================================================
//
// Mirror of the host-side Image_Format subset the renderer supports
// for cooked .btex uploads. Keep in sync with BF_GPU.Frame_Context.
// Extending the set is additive; readers without the matching id
// report BTEX_ERROR_Unsupported_Format and continue.

BTEX_FORMAT_UNDEFINED  :: u32(0)
BTEX_FORMAT_RGBA8       :: u32(1) // 4 bytes/pixel, tightly packed
BTEX_FORMAT_BC7         :: u32(2) // 16 bytes/4x4 block, sRGB-aware
BTEX_FORMAT_BC5         :: u32(3) // 16 bytes/4x4 block-pair, two channels (UR)

// ============================================================================
// Section IDs
// ============================================================================

BTEX_SECTION_NONE      :: u32(0)
BTEX_SECTION_STRINGS   :: u32(1)
BTEX_SECTION_HEADER    :: u32(2)
BTEX_SECTION_SAMPLER   :: u32(3)
BTEX_SECTION_MIP_CHAIN :: u32(4)

// ============================================================================
// On-disk structures
// ============================================================================

BTEX_File_Header :: struct #packed {
	magic:        [4]u8,
	version:      u32,
	flags:        u32,
	section_count: u16,
	reserved:     u16,
}

BTEX_Section_Header :: struct #packed {
	id:     u32,
	length: u32, // payload bytes; does not include this 12-byte header
	flags:  u32,
}

// BTEX_Header_Info describes the image + encoding. mip_count > 0; the
// mip chain is full (mip_count = floor(log2(max(w,h)))+1 when
// BTEX_FLAG_HAS_MIPS is set). bytes_per_block encodes the encoding
// granularity (4 for RGBA8, 16 for BC7 / BC5).
BTEX_Header_Info :: struct #packed {
	width:           u32,
	height:          u32,
	mip_count:       u32,
	format:          u32, // BTEX_FORMAT_*
	bytes_per_block: u32,
	reserved:        u32,
}

// BTEX_Mip_Entry records each mip's byte offset + size inside the
// MIP_CHAIN section. mip 0 MUST be the full-resolution level; mip i
// has dimensions floor(w/2^i) x floor(h/2^i), minimum 1x1.
BTEX_Mip_Entry :: struct #packed {
	width:           u32,
	height:          u32,
	offset:          u32, // bytes from start of MIP_CHAIN payload
	size:            u32, // payload bytes for this mip
	block_row_pitch: u32, // bytes per row of 4x4 blocks (0 for RGBA8 mips; per-mip stride used by GPU uploaders)
	reserved:        u32,
}

// BTEX_Sampler mirrors BF_GPU.Sampler_Description (loose copy so the
// texture_baker stays self-contained; see Sampler_Mirror for the
// field mapping). Values are the runtime-equivalent enum members.
BTEX_Sampler :: struct #packed {
	min_filter:     u32, // 0=Nearest, 1=Linear
	mag_filter:     u32,
	mipmap_mode:    u32, // 0=Nearest, 1=Linear
	address_u:      u32, // 0=Repeat, 1=Mirrored, 2=Clamp_To_Edge, 3=Clamp_To_Border
	address_v:      u32,
	address_w:      u32,
	max_anisotropy: f32,
	min_lod:        f32,
	max_lod:        f32,
}

BTEX_SAMPLER_DEFAULT :: BTEX_Sampler {
	min_filter     = 1, // Linear
	mag_filter     = 1,
	mipmap_mode    = 1,
	address_u      = 0, // Repeat
	address_v      = 0,
	address_w      = 0,
	max_anisotropy = 1.0,
	min_lod        = 0.0,
	max_lod        = 0.0,
}

// ============================================================================
// Errors
// ============================================================================

BTEX_Error :: enum {
	None,
	IO_Error,
	Bad_Magic,
	Unsupported_Version,
	Bad_Section,
	Truncated,
	Allocation_Failed,
	Unsupported_Format,
}

BTEX_Result :: struct {
	error:   BTEX_Error,
	message: string,
}

// ============================================================================
// CPU-side helpers (used by the bake tool)
// ============================================================================

// btex_bytes_per_block returns the storage granularity for a format.
// 4 for RGBA8, 16 for BCn.
btex_bytes_per_block :: proc(format: u32) -> u32 {
	switch format {
	case BTEX_FORMAT_RGBA8: return 4
	case BTEX_FORMAT_BC7, BTEX_FORMAT_BC5: return 16
	}
	return 4
}

// btex_mip_storage_size returns the size in bytes required to store
// `width` x `height` of `format` content. RGBA8 = w*h*4. BC7 / BC5 =
// ceil(w/4) * ceil(h/4) * 16 (always 16-byte aligned).
btex_mip_storage_size :: proc(width, height: u32, format: u32) -> u32 {
	bpb := btex_bytes_per_block(format)
	if bpb == 4 {
		return width * height * bpb
	}
	wb := (width  + 3) / 4
	hb := (height + 3) / 4
	return wb * hb * bpb
}