// Project/main.odin
//
// Blank Bifrost project: bootstrap the engine and hand a camera to the game.
// Boot-map loading, terrain mount, debug-view keys and the crash handler are
// engine-owned (Engine/src/Core).

package Project

import "core:log"
import Core "../Engine/src/Core"
import Engine "../Engine/src/Core/Engine"

RUN_EDITOR :: #config(RUN_EDITOR, false)

APP: Core.Engine_App_Interface = Core.Engine_App_Interface {
	on_init     = on_init,
	on_pre_tick = on_pre_tick,
	on_present  = on_present,
	on_shutdown = on_shutdown,
}

main :: proc() {
	if !Engine.init(&APP, RUN_EDITOR) do return
	Engine.run()
	_ = Engine.destroy()
}

on_init :: proc() {
	project_ai_wander_init()
	if !Engine.bind_entity_system_runtime("ai_wander", "Project.AIWander", ai_wander_execute) {
		log.warn("[Project] failed to bind ai_wander entity system runtime")
	}
	when !RUN_EDITOR {
		create_camera()
	}
}

on_pre_tick :: proc(dt: f32, frame_index: u64) {
	_ = dt
	if frame_index % 60 == 0 do project_ai_prune_dead()
}

on_present :: proc(dt: f32, frame_index: u64) {}
on_shutdown :: proc() {
	project_ai_wander_destroy()
}
