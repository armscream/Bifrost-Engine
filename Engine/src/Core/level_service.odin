// Engine/src/Core/level_service.odin
//
// Editor-only Level Authoring Service ABI. BF_Editor_Level registers the
// implementation through Component_Registration; editor extensions resolve it
// through the service registry. Core cannot import the extension, so the vtable
// and its value types live here.
//
// This service is never resolved by runtime game code. All calls are main-thread
// only, and every query borrows no Level extension storage: callers receive
// values in their own output pointers.
package Core

LEVEL_AUTHORING_SERVICE_NAME :: "BF_Editor_Level.Authoring"
LEVEL_AUTHORING_SERVICE_VERSION :: u32(1)

Level_Object_ID :: distinct u128

LEVEL_OBJECT_ID_INVALID :: Level_Object_ID(0)

Level_Spline_Sample :: struct {
	position: [3]f32,
	tangent:  [3]f32,
	normal:   [3]f32,
	binormal: [3]f32,
	width:    f32,
	roll:     f32,
	distance: f32,
	t:        f32,
}

// Level_Service_ABI is the editor-only authoring service. Field order is
// append-only: add new queries at the end and bump the version. A consumer must
// check `api_version` before reading a field added after the version it was
// compiled against.
Level_Service_ABI :: struct {
	instance:    rawptr,
	api_version: u32,

	// revision moves when the authoring document identity or a terrain, splat
	// or brush edit changes. Consumers use it to invalidate cached samples.
	revision: proc(instance: rawptr) -> u64,

	// Terrain queries. Return false when the level is closed, no terrain exists,
	// or the input is out of range.
	terrain_height_at: proc(instance: rawptr, x, z: f32, out_height: ^f32) -> bool,
	terrain_normal_at: proc(instance: rawptr, x, z: f32, out_normal: ^[3]f32) -> bool,
	terrain_splat_at: proc(instance: rawptr, u, v: f32, out_weights: ^[4]f32) -> bool,
}
