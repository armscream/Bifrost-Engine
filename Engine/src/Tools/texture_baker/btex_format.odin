// Engine/src/Tools/texture_baker/btex_format.odin
//
// The .btex on-disk definitions live in the shared format package so the
// runtime loader and the offline baker cannot drift. Only the
// baker-local error/result enums stay here.

package main

import formats "../../Shared/Asset_Formats"

BTEX_MAGIC                   :: formats.BTEX_MAGIC
BTEX_VERSION_MAJOR           :: formats.BTEX_VERSION_MAJOR
BTEX_VERSION_MINOR           :: formats.BTEX_VERSION_MINOR
BTEX_VERSION_PATCH           :: formats.BTEX_VERSION_PATCH
BTEX_VERSION                 :: formats.BTEX_VERSION

BTEX_FLAG_NONE               :: formats.BTEX_FLAG_NONE
BTEX_FLAG_LITTLE_ENDIAN      :: formats.BTEX_FLAG_LITTLE_ENDIAN
BTEX_FLAG_SRGB               :: formats.BTEX_FLAG_SRGB
BTEX_FLAG_HAS_MIPS           :: formats.BTEX_FLAG_HAS_MIPS
BTEX_FLAG_VIRTUAL_TEXTURE    :: formats.BTEX_FLAG_VIRTUAL_TEXTURE

BTEX_FORMAT_UNDEFINED        :: formats.BTEX_FORMAT_UNDEFINED
BTEX_FORMAT_RGBA8            :: formats.BTEX_FORMAT_RGBA8
BTEX_FORMAT_BC1              :: formats.BTEX_FORMAT_BC1
BTEX_FORMAT_BC7              :: formats.BTEX_FORMAT_BC7
BTEX_FORMAT_BC5              :: formats.BTEX_FORMAT_BC5

BTEX_SECTION_NONE            :: formats.BTEX_SECTION_NONE
BTEX_SECTION_STRINGS         :: formats.BTEX_SECTION_STRINGS
BTEX_SECTION_HEADER          :: formats.BTEX_SECTION_HEADER
BTEX_SECTION_SAMPLER         :: formats.BTEX_SECTION_SAMPLER
BTEX_SECTION_MIP_CHAIN       :: formats.BTEX_SECTION_MIP_CHAIN

BTEX_File_Header             :: formats.BTEX_File_Header
BTEX_Section_Header          :: formats.BTEX_Section_Header
BTEX_Header_Info             :: formats.BTEX_Header_Info
BTEX_Mip_Entry               :: formats.BTEX_Mip_Entry
BTEX_Sampler                 :: formats.BTEX_Sampler
BTEX_SAMPLER_DEFAULT         :: formats.BTEX_SAMPLER_DEFAULT

btex_bytes_per_block         :: formats.btex_bytes_per_block
btex_mip_storage_size        :: formats.btex_mip_storage_size
btex_is_virtual              :: formats.btex_is_virtual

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
