// Project/demo/app.odin
//
// Character-controller demo lifecycle. The engine owns map loading, terrain
// mount, debug-view keys and the crash handler; the demo package registers
// the Ccdemo input/possession/HUD/map systems and binds the AI wander policy.
package demo

import "core:log"
import Core "../../Engine/src/Core"
import Engine "../../Engine/src/Core/Engine"

RUN_EDITOR :: #config(RUN_EDITOR, false)

on_init :: proc() {
	project_ai_wander_init()
	if !Engine.bind_entity_system_runtime("ai_wander", "Project.AIWander", ai_wander_execute) {
		log.warn("[Project] failed to bind ai_wander entity system runtime")
	}
	project_demo_animation_init()
	if !Core.engine_register_system(
		"Project.DemoAnimation",
		project_demo_animation_system,
		Core.System_Info{stage = .PreRender, domain = .Any},
	) {
		log.warn("[Project] failed to register Project.DemoAnimation")
	}
	when !RUN_EDITOR {
		project_demo_input_init()
		project_demo_hud_init()
		project_demo_map_init()
		project_demo_session_init()
		project_nvg_overlay_init()
		project_main_menu_init()
		project_game_menu_init()

		if !Core.engine_register_system(
			"Project.PlayerInput",
			project_demo_control_system,
			Core.System_Info{stage = .PreUpdate, domain = .Game},
		) {
			log.warn("[Project] failed to register Project.PlayerInput")
		}
		if !Core.engine_register_system(
			"Project.MouseLookAt",
			project_camera_mouse_look_at_system,
			Core.System_Info{stage = .PreRender, domain = .Game},
		) {
			log.warn("[Project] failed to register Project.MouseLookAt")
		}
		if !Core.engine_register_system(
			"Project.DemoHUD",
			project_demo_hud_system,
			Core.System_Info{stage = .PreRender, domain = .Game},
		) {
			log.warn("[Project] failed to register Project.DemoHUD")
		}
		if !Core.engine_register_system(
			"Project.MainMenu",
			project_main_menu_system,
			Core.System_Info{stage = .PreRender, domain = .Game},
		) {
			log.warn("[Project] failed to register Project.MainMenu")
		}
		if !Core.engine_register_system(
			"Project.GameMenu",
			project_game_menu_system,
			Core.System_Info{stage = .PreRender, domain = .Game},
		) {
			log.warn("[Project] failed to register Project.GameMenu")
		}
		if !Core.engine_register_system(
			"Project.NVGOverlay",
			project_nvg_overlay_system,
			Core.System_Info{stage = .PreRender, domain = .Game},
		) {
			log.warn("[Project] failed to register Project.NVGOverlay")
		}
		_ = Core.engine_register_system_dependency("BF_Input.Update", "Project.PlayerInput")
		_ = Core.engine_register_system_dependency("BF_Input.Update", "Project.NVGOverlay")
		// Player input and AI write movement intent before the Update-stage
		// Character_Movement system consumes and clears it.
		_ = Core.engine_register_system_dependency("Project.PlayerInput", "ECS.EntitySystemsPre")
		_ = Core.engine_register_system_dependency("BF_Agent.NavUpdate", "ECS.EntitySystemsPre")
		when !Core.RUN_HEADLESS {
			// These systems all queue HUD layers and share menu state; BF_DAG runs
			// same-stage systems with disjoint masks concurrently, so keep them in
			// one ordered chain ahead of the UI frame.
			_ = Core.engine_register_system_dependency("Project.DemoHUD", "Project.MainMenu")
			_ = Core.engine_register_system_dependency("Project.MainMenu", "Project.GameMenu")
			_ = Core.engine_register_system_dependency("Project.DemoAnimation", "BF_UI.Frame")
			_ = Core.engine_register_system_dependency("Project.DemoHUD", "BF_UI.Frame")
			_ = Core.engine_register_system_dependency("Project.MainMenu", "BF_UI.Frame")
			_ = Core.engine_register_system_dependency("Project.GameMenu", "BF_UI.Frame")
		}
	}
}

project_demo_control_system :: proc(_raw: rawptr) {
	project_demo_control_tick()
}

project_demo_animation_system :: proc(_raw: rawptr) {
	project_demo_animation_tick()
}

project_camera_mouse_look_at_system :: proc(_raw: rawptr) {
	project_camera_mouse_look_at_tick()
}

project_main_menu_system :: proc(_raw: rawptr) {
	project_main_menu_tick()
}

project_game_menu_system :: proc(_raw: rawptr) {
	project_game_menu_tick()
}

on_pre_tick :: proc(dt: f32, frame_index: u64) {
	PROJECT_DEMO_FRAME_DT = dt
	if frame_index % 60 == 0 do project_ai_prune_dead()
}

on_present :: proc(dt: f32, frame_index: u64) {}
on_shutdown :: proc() {
	when !RUN_EDITOR {
		project_demo_session_shutdown()
		project_demo_map_shutdown()
		project_game_menu_shutdown()
		project_main_menu_shutdown()
		project_nvg_overlay_shutdown()
		project_demo_shutdown()
		project_demo_hud_shutdown()
	}
	project_demo_animation_shutdown()
	project_ai_wander_destroy()
}
