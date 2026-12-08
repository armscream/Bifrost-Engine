// Engine/src/Tools/asset_converter/cook_aliases.odin
//
// The glTF cook in this tool produces the cooked inputs owned by
// `Tools/asset_cook`. These aliases keep the glTF-specific code readable while
// the storage formats and writers live in the shared package.

package asset_converter

import cook "../asset_cook"

Vertex_Record          :: cook.Vertex_Record
Mesh_Stats             :: cook.Mesh_Stats
Mesh_Bounds            :: cook.Mesh_Bounds
Mesh_Opt_Options       :: cook.Mesh_Opt_Options
LOD_Config             :: cook.LOD_Config
Write_Result           :: cook.Write_Result
Submesh_Input          :: cook.Cook_Submesh
Model_Mesh_Input       :: cook.Cook_Model_Mesh
Skeleton_Input         :: cook.Cook_Skeleton
Skeleton_Joint         :: cook.Cook_Skeleton_Joint
Animation_Input        :: cook.Cook_Animation
MATERIAL_INDEX_INVALID :: cook.MATERIAL_INDEX_INVALID

// sanitize_asset_name makes a filesystem-safe stem from a glTF name.
sanitize_asset_name :: proc(name: string) -> string {
	out := make([dynamic]u8, 0, len(name), context.allocator)
	for c in name {
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '-':
			append(&out, u8(c))
		case ' ', '.', '/', '\\', ':':
			append(&out, '_')
		case:
		}
	}
	if len(out) == 0 do append(&out, 'u')
	return string(out[:])
}
