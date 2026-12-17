// Project/tests_demo_movement.odin
//
// Camera-relative movement tests: the movement basis comes from the rendered
// camera view-projection matrix so WASD always matches the active view.
package demo

import "core:math"
import "core:testing"
import mth "../../Engine/src/Core/BF_Math"

@(private = "file")
demo_test_view_proj :: proc(forward: mth.Vec3) -> mth.Mat4 {
	up := mth.Vec3{0, 1, 0}
	right := mth.vec3_norm(mth.vec3_cross(forward, up))
	true_up := mth.vec3_cross(right, forward)
	back := mth.Vec3{-forward[0], -forward[1], -forward[2]}
	view := mth.Mat4 {
		right[0], true_up[0], back[0], 0,
		right[1], true_up[1], back[1], 0,
		right[2], true_up[2], back[2], 0,
		0, 0, 0, 1,
	}
	near := f32(0.1)
	far := f32(100)
	projection := mth.Mat4 {
		1, 0, 0, 0,
		0, 1, 0, 0,
		0, 0, far / (near - far), -1,
		0, 0, (far * near) / (near - far), 0,
	}
	return mth.mat4_mul(projection, view)
}

@(test)
demo_movement_basis_follows_rendered_camera_yaw :: proc(t: ^testing.T) {
	forward, right := project_camera_yaw_basis(0)
	testing.expect(t, math.abs(forward[2] + 1) < 1e-4, "yaw 0 looks -Z")
	testing.expect(t, math.abs(right[0] - 1) < 1e-4, "yaw 0 right is +X")

	looking_x := mth.Vec3{1, 0, 0}
	yaw, ok := project_camera_yaw_from_view_proj(demo_test_view_proj(looking_x))
	testing.expect(t, ok)
	testing.expect(t, math.abs(yaw - f32(math.PI * 0.5)) < 1e-3, "yaw from +X view")

	forward, right = project_camera_yaw_basis(yaw)
	testing.expect(t, math.abs(forward[0] - 1) < 1e-3, "forward matches rendered +X")
	testing.expect(t, math.abs(forward[2]) < 1e-3)
	testing.expect(t, math.abs(right[2] - 1) < 1e-3, "right matches rendered +Z")

	looking_diag := mth.vec3_norm(mth.Vec3{1, 0, 1})
	yaw, ok = project_camera_yaw_from_view_proj(demo_test_view_proj(looking_diag))
	testing.expect(t, ok)
	forward, _ = project_camera_yaw_basis(yaw)
	testing.expect(t, math.abs(forward[0] - looking_diag[0]) < 1e-3)
	testing.expect(t, math.abs(forward[2] - looking_diag[2]) < 1e-3)

	_, ok = project_camera_yaw_from_view_proj(mth.Mat4{})
	testing.expect(t, !ok, "singular view-projection rejected")
}

@(test)
demo_mouse_ray_traces_cursor_view_direction :: proc(t: ^testing.T) {
	view_proj := demo_test_view_proj({1, 0, 0})
	_, center, center_ok := project_camera_mouse_ray(view_proj, 400, 300, 800, 600)
	testing.expect(t, center_ok)
	testing.expect(t, center[0] > 0.999, "center cursor looks +X")

	_, right, right_ok := project_camera_mouse_ray(view_proj, 700, 300, 800, 600)
	testing.expect(t, right_ok)
	testing.expect(t, right[0] > 0.5, "right cursor still looks toward +X")
	testing.expect(t, right[2] > 0.1, "right cursor bends toward +Z")

	_, up, up_ok := project_camera_mouse_ray(view_proj, 400, 50, 800, 600)
	testing.expect(t, up_ok)
	testing.expect(t, up[1] > 0.1, "top cursor bends upward")
}
