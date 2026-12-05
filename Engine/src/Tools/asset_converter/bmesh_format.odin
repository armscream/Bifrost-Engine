// Engine/src/Tools/asset_converter/bmesh_format.odin
//
// The .bmesh on-disk definitions live in the shared format package so the
// runtime loader and the offline converter cannot drift. This file only
// re-exports them under the names the converter already uses.

package asset_converter

import formats "../../Shared/Asset_Formats"

BMESH_MAGIC                  :: formats.BMESH_MAGIC
BMESH_VERSION_MAJOR          :: formats.BMESH_VERSION_MAJOR
BMESH_VERSION_MINOR          :: formats.BMESH_VERSION_MINOR
BMESH_VERSION_PATCH          :: formats.BMESH_VERSION_PATCH
BMESH_VERSION                :: formats.BMESH_VERSION

BMESH_FLAG_NONE              :: formats.BMESH_FLAG_NONE
BMESH_FLAG_LITTLE_ENDIAN     :: formats.BMESH_FLAG_LITTLE_ENDIAN
BMESH_FLAG_OCT_NORMALS       :: formats.BMESH_FLAG_OCT_NORMALS
BMESH_FLAG_HAS_SKIN          :: formats.BMESH_FLAG_HAS_SKIN

BMESH_SECTION_NONE           :: formats.BMESH_SECTION_NONE
BMESH_SECTION_STRINGS        :: formats.BMESH_SECTION_STRINGS
BMESH_SECTION_HEADER_INFO    :: formats.BMESH_SECTION_HEADER_INFO
BMESH_SECTION_SUBMESHES      :: formats.BMESH_SECTION_SUBMESHES
BMESH_SECTION_LOD_CHAIN      :: formats.BMESH_SECTION_LOD_CHAIN
BMESH_SECTION_VERTICES       :: formats.BMESH_SECTION_VERTICES
BMESH_SECTION_INDICES        :: formats.BMESH_SECTION_INDICES
BMESH_SECTION_JOINT_INDICES  :: formats.BMESH_SECTION_JOINT_INDICES
BMESH_SECTION_WEIGHTS        :: formats.BMESH_SECTION_WEIGHTS

BMESH_SECTION_GPU_POSITIONS  :: formats.BMESH_SECTION_GPU_POSITIONS
BMESH_SECTION_GPU_ATTRIBUTES :: formats.BMESH_SECTION_GPU_ATTRIBUTES
BMESH_SECTION_MESH_COLLIDER  :: formats.BMESH_SECTION_MESH_COLLIDER
BMESH_SECTION_LOD_DESCRIPTORS :: formats.BMESH_SECTION_LOD_DESCRIPTORS
BMESH_SECTION_DEQUANT         :: formats.BMESH_SECTION_DEQUANT

BMESH_File_Header            :: formats.BMESH_File_Header
BMESH_Section_Header         :: formats.BMESH_Section_Header
BMESH_Header_Info            :: formats.BMESH_Header_Info
BMESH_LOD_Entry              :: formats.BMESH_LOD_Entry
BMESH_Submesh_Header         :: formats.BMESH_Submesh_Header

Gpu_Vertex_Position          :: formats.Gpu_Vertex_Position
Gpu_Vertex_Attributes        :: formats.Gpu_Vertex_Attributes
Gpu_Mesh_Dequant             :: formats.Gpu_Mesh_Dequant
Gpu_Mesh_Collider            :: formats.Gpu_Mesh_Collider
Gpu_LOD_Descriptor           :: formats.Gpu_LOD_Descriptor
Skin_Joint_Indices           :: formats.Skin_Joint_Indices
Skin_Weights                 :: formats.Skin_Weights
