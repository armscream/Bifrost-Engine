// Engine/src/Extensions/BF_Editor_Physics/tests_replay_editor.odin
//
// Stage 8 replay editor tests: preview recording produces a valid `.brec`,
// replay opens, steps/substeps/seeks/restarts, exposes body info, applies
// keyframe/worker settings and draws through the replay debug-shape bridge.
package BF_Editor_Physics

import "core:os"
import "core:path/filepath"
import "core:sync"
import "core:testing"

import Core "../../Core"

@(test)
test_physics_replay_editor_preview_record_open_step_seek_draw :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	// Small world: one dynamic body over a static ground.
	dynamic_ent := fake_entity_add(40, {0, 4, 0})
	fake_entity_set_physics(dynamic_ent, 2, []Core.Map_DB_Physics_Shape{test_box_shape(0.5, 0.5, 0.5)})
	ground_ent := fake_entity_add(41, {0, -0.5, 0})
	fake_entity_set_physics(ground_ent, 0, []Core.Map_DB_Physics_Shape{test_box_shape(4, 0.5, 4)})

	testing.expect(t, physics_replay_start_recording(0), "preview recording starts")
	testing.expect(t, EXT.preview_active)
	testing.expect(t, EXT.replay_recording_active)
	testing.expect(t, EXT.replay_recording != Core.PHYSICS_RECORDING_HANDLE_INVALID)

	for _ in 0 ..< 6 do physics_editor_preview_step_once()
	testing.expect(t, physics_replay_stop_recording(), "recording stops with bytes")
	testing.expect(t, !EXT.replay_recording_active)
	recording_bytes := physics_replay_recording_bytes_len()
	testing.expect(t, recording_bytes > 0, "recording has bytes")

	base, base_err := os.temp_directory(context.allocator)
	if base_err != nil do testing.fail_now(t, "temp dir")
	defer delete(base, context.allocator)
	replay_path, join_err := filepath.join({base, "bf_editor_physics_replay.brec"}, context.allocator)
	if join_err != nil do testing.fail_now(t, "replay path")
	defer delete(replay_path, context.allocator)
	defer delete(EXT.replay_recording_path, physics_editor_allocator())
	EXT.replay_recording_path = ""
	testing.expect(t, physics_replay_save_recording(replay_path), "recording saves to .brec")
	testing.expect(t, os.exists(replay_path), ".brec file exists")

	testing.expect(t, physics_replay_open(replay_path), "replay opens")
	testing.expect(t, EXT.replay_handle != Core.PHYSICS_REPLAY_HANDLE_INVALID)
	testing.expect(t, EXT.replay_info.frame_count > 0, "replay has frames")
	testing.expect(t, !EXT.replay_info.diverged)

	testing.expect(t, physics_replay_step_once(), "replay steps a frame")
	frame_after_step := Core.engine_physics_replay_frame(EXT.replay_handle)
	testing.expect(t, frame_after_step >= 1)
	testing.expect(t, EXT.replay_info.body_count >= 2, "replay lists recorded bodies")

	physics_replay_substep_once()
	physics_replay_seek_frame(0)
	testing.expect_value(t, Core.engine_physics_replay_frame(EXT.replay_handle), i32(0))
	physics_replay_restart()
	testing.expect(t, !Core.engine_physics_replay_at_end(EXT.replay_handle))
	testing.expect(t, physics_replay_step_once(), "replay steps after restart")

	physics_replay_select_body(0)
	testing.expect_value(t, EXT.replay_body_info.index, u32(0))
	testing.expect(t, EXT.replay_body_info.alive, "recorded body is alive at current frame")
	physics_replay_select_body(99)
	testing.expect(t, EXT.replay_selected_body == i32(EXT.replay_info.body_count - 1))

	physics_replay_apply_settings(1, 1024 * 1024, 1)
	testing.expect_value(t, EXT.replay_worker_count, u32(1))

	// The replay world draws through the module-owned bridge into the overlay.
	EXT.overlay_enabled = true
	EXT.replay_flags = {.Shapes, .Bounds}
	EXT.replay_built = true
	physics_overlay_sync()
	testing.expect(t, EXT.overlay_count > 0, "replay overlay emits debug lines")
	testing.expect(t, TEST_STATE_VALUE.overlay_set_calls > 0)

	physics_replay_close()
	testing.expect_value(t, EXT.replay_handle, Core.PHYSICS_REPLAY_HANDLE_INVALID)
	physics_editor_preview_exit()
	EXT.overlay_enabled = false
	physics_overlay_sync()
	testing.expect_value(t, EXT.overlay_count, 0)
}
