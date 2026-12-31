// Engine/src/Tools/texture_baker/bmat_format.odin
//
// The .bmat on-disk definitions live in the shared format package so the
// runtime loader and the offline baker cannot drift. Only the baker-local
// error/result enums stay here.

package main

import formats "../../Shared/Asset_Formats"

BMAT_MAGIC                   :: formats.BMAT_MAGIC
BMAT_VERSION_MAJOR           :: formats.BMAT_VERSION_MAJOR
BMAT_VERSION_MINOR           :: formats.BMAT_VERSION_MINOR
BMAT_VERSION_PATCH           :: formats.BMAT_VERSION_PATCH
BMAT_VERSION                 :: formats.BMAT_VERSION

BMAT_FLAG_NONE               :: formats.BMAT_FLAG_NONE
BMAT_FLAG_LITTLE_ENDIAN      :: formats.BMAT_FLAG_LITTLE_ENDIAN

BMAT_SLOT_BASE_COLOR         :: formats.BMAT_SLOT_BASE_COLOR
BMAT_SLOT_NORMAL             :: formats.BMAT_SLOT_NORMAL
BMAT_SLOT_METALLIC_ROUGHNESS :: formats.BMAT_SLOT_METALLIC_ROUGHNESS
BMAT_SLOT_EMISSIVE           :: formats.BMAT_SLOT_EMISSIVE
BMAT_SLOT_OCCLUSION          :: formats.BMAT_SLOT_OCCLUSION
BMAT_SLOT_CUSTOM_0       :: formats.BMAT_SLOT_CUSTOM_0
BMAT_SLOT_METALLIC           :: formats.BMAT_SLOT_METALLIC
BMAT_SLOT_ROUGHNESS          :: formats.BMAT_SLOT_ROUGHNESS
BMAT_SLOT_COUNT              :: formats.BMAT_SLOT_COUNT

BMAT_SECTION_NONE            :: formats.BMAT_SECTION_NONE
BMAT_SECTION_STRINGS         :: formats.BMAT_SECTION_STRINGS
BMAT_SECTION_HEADER          :: formats.BMAT_SECTION_HEADER
BMAT_SECTION_MATERIALS       :: formats.BMAT_SECTION_MATERIALS
BMAT_SECTION_MATERIAL_SOURCES :: formats.BMAT_SECTION_MATERIAL_SOURCES

BMAT_File_Header             :: formats.BMAT_File_Header
BMAT_Section_Header          :: formats.BMAT_Section_Header
BMAT_Header_Info             :: formats.BMAT_Header_Info
BMAT_Material                :: formats.BMAT_Material

BMAT_MATERIAL_DEFAULT :: BMAT_Material {
	name_offset          = 0,
	texture_sources      = [BMAT_SLOT_COUNT]u32{0, 0, 0, 0, 0, 0, 0, 0},
	base_color_factor    = [4]f32{1, 1, 1, 1},
	emissive_factor      = [3]f32{0, 0, 0},
	emissive_strength    = 1.0,
	metallic_factor      = 1.0,
	roughness_factor     = 1.0,
	occlusion_strength   = 1.0,
	subsurface_colour    = [3]f32{0, 0, 0},
	double_sided         = 0,
	transparent          = 0,
	alpha_tested         = 0,
	async_load           = 0,
	alpha_to_coverage    = 0,
}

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
