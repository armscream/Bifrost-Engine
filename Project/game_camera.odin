// Project/game_camera.odin
//
// The sample game's camera. The engine owns the object, the input binding and
// the per-frame motion; the game only sets it up and maps keys to it. The
// editor build has its own viewport camera, so this is compiled out there.
package Project

import Engine "../Engine/src/Core"

CAMERA: Engine.Camera_Handle

create_camera :: proc() {
	config := Engine.engine_camera_default_config()
	// Frame the scene once bounds are resident so a blank project still shows
	// geometry without game-authored placement.
	config.auto_frame = true
	CAMERA = Engine.engine_camera_open(config)
	if CAMERA == Engine.INVALID_CAMERA_HANDLE do return
	_ = Engine.engine_camera_bind_input(CAMERA)
}
