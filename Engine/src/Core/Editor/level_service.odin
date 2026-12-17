package Editor

import Core ".."

LEVEL_AUTHORING_SERVICE_NAME :: "BF_Editor_Level.Authoring"
LEVEL_AUTHORING_SERVICE_VERSION :: u32(3)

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

Shared_Session_State :: enum u32 {
	Offline,
	Hosting,
	Connecting,
	Connected,
	Failed,
}

SHARED_SESSION_SUMMARY_MAX :: 256
SHARED_SESSION_ERROR_MAX   :: 160

Shared_Session_Status :: struct {
	state:          Shared_Session_State,
	local_host:     bool,
	peer_count:     u32,
	revision:       u64,
	bytes_sent:     u64,
	bytes_received: u64,
	summary:        [SHARED_SESSION_SUMMARY_MAX]u8,
	summary_len:    u32,
	error:          [SHARED_SESSION_ERROR_MAX]u8,
	error_len:      u32,
}

Level_Service_ABI :: struct {
	instance:    rawptr,
	api_version: u32,

	revision: proc(instance: rawptr) -> u64,

	terrain_height_at: proc(instance: rawptr, x, z: f32, out_height: ^f32) -> bool,
	terrain_normal_at: proc(instance: rawptr, x, z: f32, out_normal: ^[3]f32) -> bool,
	terrain_splat_at: proc(instance: rawptr, u, v: f32, out_weights: ^[4]f32) -> bool,

	// Shared Session synchronises the active `.blevel` authoring document over a
	// BF_REP session. host/join/stop are queued between frames by the extension.
	shared_session_host:     proc(instance: rawptr, host: string, port: u16) -> bool,
	shared_session_join:     proc(instance: rawptr, host: string, port: u16) -> bool,
	shared_session_stop:     proc(instance: rawptr) -> bool,
	shared_session_sync_now: proc(instance: rawptr) -> bool,
	shared_session_status:   proc(instance: rawptr, out: ^Shared_Session_Status) -> bool,

	// terrain_surface_at returns the physics surface response at world XZ from
	// the authored splat layer and its terrain surface rule (v3, append-only).
	terrain_surface_at: proc(instance: rawptr, x, z: f32, out: ^Core.Physics_Surface_Sample) -> bool,
}
