// BF_Editor_Physics/Replay_Editor.odin
//
// Stage 8 replay editor: open, step, seek, inspect and draw `.brec` recordings
// through the Core physics replay ABI, and record the physics preview world to
// a valid `.brec` artifact. A replay owns an isolated world and is never merged
// into the preview world.
package BF_Editor_Physics

import "core:fmt"
import "core:strings"

import Core "../../Core"

PHYSICS_REPLAY_EDITOR_TOOL_KEY :: "physics_replay_editor"

@(private)
physics_replay_set_status :: proc(text: string) {
	allocator := physics_editor_allocator()
	if len(EXT.replay_status) > 0 do delete(EXT.replay_status, allocator)
	EXT.replay_status = strings.clone(text, allocator)
}

@(private)
physics_replay_set_recording_status :: proc(text: string) {
	allocator := physics_editor_allocator()
	if len(EXT.replay_recording_status) > 0 do delete(EXT.replay_recording_status, allocator)
	EXT.replay_recording_status = strings.clone(text, allocator)
}

@(private)
physics_replay_set_path_from_widget :: proc() {
	allocator := physics_editor_allocator()
	buf: [512]u8
	text := strings.trim_space(physics_ui_get_text(EXT.replay_ui.path_box, buf[:]))
	if len(EXT.replay_path) > 0 do delete(EXT.replay_path, allocator)
	EXT.replay_path = len(text) > 0 ? strings.clone(text, allocator) : ""
}

@(private)
physics_replay_set_recording_path_from_widget :: proc() {
	allocator := physics_editor_allocator()
	buf: [512]u8
	text := strings.trim_space(physics_ui_get_text(EXT.replay_ui.recording_path_box, buf[:]))
	if len(EXT.replay_recording_path) > 0 do delete(EXT.replay_recording_path, allocator)
	EXT.replay_recording_path = len(text) > 0 ? strings.clone(text, allocator) : ""
}

physics_replay_ui_shown :: proc() -> bool {
	if !EXT.replay_built do return false
	w := EXT.widgets
	if w == nil do return true
	if EXT.replay_panel == 0 do return true
	if w.get_shown != nil do return w.get_shown(w.instance, EXT.ui_ctx, EXT.replay_panel)
	if w.get_visible != nil do return w.get_visible(w.instance, EXT.ui_ctx, EXT.replay_panel)
	return true
}

@(private)
physics_replay_refresh_info :: proc() {
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID {
		EXT.replay_info = {}
		EXT.replay_body_info = {}
		EXT.replay_selected_body = -1
		return
	}
	_ = Core.engine_physics_replay_info(EXT.replay_handle, &EXT.replay_info)
	EXT.replay_info.diverged = Core.engine_physics_replay_diverged(EXT.replay_handle)
	EXT.replay_info.diverge_frame = Core.engine_physics_replay_diverge_frame(EXT.replay_handle)
	ext_count := Core.engine_physics_replay_body_count(EXT.replay_handle)
	body_count := int(ext_count)
	if body_count <= 0 {
		EXT.replay_selected_body = -1
		EXT.replay_body_info = {}
		return
	}
	if EXT.replay_selected_body < 0 || int(EXT.replay_selected_body) >= body_count {
		EXT.replay_selected_body = 0
	}
	_ = Core.engine_physics_replay_body_info(
		EXT.replay_handle, EXT.replay_selected_body, &EXT.replay_body_info,
	)
}

physics_replay_close :: proc() {
	if EXT.replay_handle != Core.PHYSICS_REPLAY_HANDLE_INVALID {
		Core.engine_physics_replay_close(EXT.replay_handle)
	}
	EXT.replay_handle = Core.PHYSICS_REPLAY_HANDLE_INVALID
	EXT.replay_playing = false
	EXT.replay_accum = 0
	EXT.replay_info = {}
	EXT.replay_body_info = {}
	EXT.replay_selected_body = -1
}

physics_replay_open :: proc(path: string) -> bool {
	physics_replay_close()
	if len(path) == 0 {
		physics_replay_set_status("Replay: path is empty.")
		return false
	}
	workers := EXT.replay_worker_count > 0 ? EXT.replay_worker_count : 1
	handle, res := Core.engine_physics_replay_open_file(path, workers)
	if res.error != .None || handle == Core.PHYSICS_REPLAY_HANDLE_INVALID {
		physics_replay_set_status(fmt.tprintf("Replay: failed to open %s", path))
		return false
	}
	EXT.replay_handle = handle
	physics_replay_refresh_info()
	physics_replay_set_status(fmt.tprintf(
		"Replay: opened %s (%d frames, %d bodies)",
		path, EXT.replay_info.frame_count, EXT.replay_info.body_count,
	))
	return true
}

physics_replay_step_once :: proc() -> bool {
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return false
	if !Core.engine_physics_replay_step(EXT.replay_handle) {
		EXT.replay_playing = false
		physics_replay_refresh_info()
		physics_replay_set_status("Replay: at end.")
		return false
	}
	physics_replay_refresh_info()
	return true
}

physics_replay_substep_once :: proc() {
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return
	EXT.replay_accum = 0
	Core.engine_physics_replay_substep(EXT.replay_handle)
	physics_replay_refresh_info()
}

physics_replay_seek_frame :: proc(frame: i32) {
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return
	EXT.replay_accum = 0
	Core.engine_physics_replay_seek(EXT.replay_handle, frame)
	physics_replay_refresh_info()
}

physics_replay_restart :: proc() {
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return
	EXT.replay_accum = 0
	Core.engine_physics_replay_restart(EXT.replay_handle)
	physics_replay_refresh_info()
}

physics_replay_apply_settings :: proc(
	worker_count: u32,
	keyframe_budget: u64,
	keyframe_interval: i32,
) {
	EXT.replay_worker_count = worker_count > 0 ? worker_count : 1
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return
	Core.engine_physics_replay_set_worker_count(EXT.replay_handle, EXT.replay_worker_count)
	Core.engine_physics_replay_set_keyframe_policy(
		EXT.replay_handle, keyframe_budget, keyframe_interval,
	)
	physics_replay_refresh_info()
}

physics_replay_select_body :: proc(index: i32) {
	if EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return
	count := int(Core.engine_physics_replay_body_count(EXT.replay_handle))
	if count <= 0 {
		EXT.replay_selected_body = -1
		return
	}
	EXT.replay_selected_body = clamp(index, 0, i32(count - 1))
	_ = Core.engine_physics_replay_body_info(
		EXT.replay_handle, EXT.replay_selected_body, &EXT.replay_body_info,
	)
}

// --- Preview recording -----------------------------------------------------

physics_replay_recording_bytes_len :: proc() -> int {
	if EXT.replay_recording == Core.PHYSICS_RECORDING_HANDLE_INVALID do return 0
	return len(Core.engine_physics_recording_bytes(EXT.replay_recording))
}

physics_replay_start_recording :: proc(capacity_bytes: u32 = 0) -> bool {
	physics_replay_discard_recording()
	physics_replay_close()
	physics_asset_ragdoll_stop()
	physics_asset_test_stop()
	physics_vehicle_test_stop()
	physics_flight_test_stop()
	physics_editor_preview_exit()
	desc := physics_editor_preview_desc()
	if Core.engine_physics_world_reset(&desc).error != .None {
		physics_replay_set_recording_status("Recording: world reset failed.")
		return false
	}
	physics_editor_clear_preview_maps()
	EXT.preview_accum = 0
	EXT.preview_paused = false

	recording, res := Core.engine_physics_recording_start(capacity_bytes)
	if res.error != .None || recording == Core.PHYSICS_RECORDING_HANDLE_INVALID {
		physics_replay_set_recording_status("Recording: failed to start.")
		return false
	}
	EXT.replay_recording = recording
	EXT.replay_recording_active = true
	EXT.preview_active = true
	EXT.preview_paused = false
	EXT.preview_accum = 0
	EXT.preview_tick = Core.engine_physics_world_tick()
	physics_editor_preview_build_bodies()
	physics_replay_set_recording_status("Recording: preview active.")
	return true
}

physics_replay_stop_recording :: proc() -> bool {
	if EXT.replay_recording == Core.PHYSICS_RECORDING_HANDLE_INVALID do return false
	if EXT.replay_recording_active {
		if !Core.engine_physics_recording_stop(EXT.replay_recording) {
			physics_replay_set_recording_status("Recording: stop failed.")
			return false
		}
		EXT.replay_recording_active = false
	}
	size := physics_replay_recording_bytes_len()
	physics_replay_set_recording_status(fmt.tprintf("Recording: stopped (%d bytes).", size))
	return size > 0
}

physics_replay_save_recording :: proc(path: string) -> bool {
	if EXT.replay_recording == Core.PHYSICS_RECORDING_HANDLE_INVALID || len(path) == 0 {
		physics_replay_set_recording_status("Recording: no recording or path.")
		return false
	}
	if EXT.replay_recording_active do _ = physics_replay_stop_recording()
	if !Core.engine_physics_recording_save(EXT.replay_recording, path) {
		physics_replay_set_recording_status(fmt.tprintf("Recording: save failed for %s", path))
		return false
	}
	physics_replay_set_recording_status(fmt.tprintf("Recording: saved %s", path))
	return true
}

physics_replay_discard_recording :: proc() {
	if EXT.replay_recording_active && EXT.replay_recording != Core.PHYSICS_RECORDING_HANDLE_INVALID {
		_ = Core.engine_physics_recording_stop(EXT.replay_recording)
		EXT.replay_recording_active = false
	}
	if EXT.replay_recording != Core.PHYSICS_RECORDING_HANDLE_INVALID {
		Core.engine_physics_recording_destroy(EXT.replay_recording)
		EXT.replay_recording = Core.PHYSICS_RECORDING_HANDLE_INVALID
	}
}

physics_replay_deactivate :: proc() {
	physics_replay_close()
	physics_replay_discard_recording()
	allocator := physics_editor_allocator()
	if len(EXT.replay_path) > 0 do delete(EXT.replay_path, allocator)
	if len(EXT.replay_status) > 0 do delete(EXT.replay_status, allocator)
	if len(EXT.replay_recording_path) > 0 do delete(EXT.replay_recording_path, allocator)
	if len(EXT.replay_recording_status) > 0 do delete(EXT.replay_recording_status, allocator)
	EXT.replay_path = ""
	EXT.replay_status = ""
	EXT.replay_recording_path = ""
	EXT.replay_recording_status = ""
	EXT.replay_ui = {}
	EXT.replay_built = false
	EXT.replay_panel = 0
	EXT.replay_playing = false
}
