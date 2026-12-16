#+test
// Project/tests_demo_animation.odin
//
// Pure locomotion-clip selection tests for the CCdemo Ch36 animation switcher.
package Project

import "core:testing"

@(test)
demo_animation_speed_uses_horizontal_motion_and_dt :: proc(t: ^testing.T) {
	last := [3]f32{1, 2, 3}
	still := [3]f32{1, 2.5, 3}
	testing.expect_value(t, project_demo_animation_speed(last, still, 1.0 / 60.0), f32(0))

	jitter := [3]f32{1.001, 2, 3}
	speed := project_demo_animation_speed(last, jitter, 1.0 / 60.0)
	testing.expect(t, speed < DEMO_ANIM_MOVE_SPEED)
	testing.expect_value(t, project_demo_animation_clip_for_speed(speed), Demo_Anim_Clip.Idle)

	moving := [3]f32{1.5, 2, 3}
	run_speed := project_demo_animation_speed(last, moving, 1.0 / 60.0)
	testing.expect(t, run_speed > DEMO_ANIM_MOVE_SPEED)
	testing.expect_value(t, project_demo_animation_clip_for_speed(run_speed), Demo_Anim_Clip.Run)
}

@(test)
demo_animation_run_weight_blends_from_idle_to_run :: proc(t: ^testing.T) {
	testing.expect_value(t, project_demo_animation_run_weight(0), f32(0))
	testing.expect_value(t, project_demo_animation_run_weight(DEMO_ANIM_MOVE_SPEED), f32(0))
	testing.expect(t, project_demo_animation_run_weight(1.0) > 0)
	testing.expect(t, project_demo_animation_run_weight(1.0) < 1)
	testing.expect_value(t, project_demo_animation_run_weight(DEMO_ANIM_BLEND_SPEED), f32(1))
	testing.expect_value(t, project_demo_animation_run_weight(10), f32(1))
}

@(test)
demo_animation_run_rate_tracks_speed_within_limits :: proc(t: ^testing.T) {
	testing.expect_value(t, project_demo_animation_rate_for_clip(.Idle, 10), f32(1))
	testing.expect_value(
		t,
		project_demo_animation_rate_for_clip(.Run, 0),
		DEMO_ANIM_MIN_RUN_RATE,
	)
	testing.expect_value(t, project_demo_animation_rate_for_clip(.Run, 5), f32(1))
	testing.expect_value(
		t,
		project_demo_animation_rate_for_clip(.Run, 100),
		DEMO_ANIM_MAX_RUN_RATE,
	)
}
