package Editor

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

Level_Service_ABI :: struct {
	instance:    rawptr,
	api_version: u32,

	revision: proc(instance: rawptr) -> u64,

	terrain_height_at: proc(instance: rawptr, x, z: f32, out_height: ^f32) -> bool,
	terrain_normal_at: proc(instance: rawptr, x, z: f32, out_normal: ^[3]f32) -> bool,
	terrain_splat_at: proc(instance: rawptr, u, v: f32, out_weights: ^[4]f32) -> bool,
}
