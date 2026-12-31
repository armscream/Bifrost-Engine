// Project/demo_characters.odin
//
// Local-client possession and character input. All character controls are
// gated on possession; movement is written camera-relative into the possessed
// character's Character_Move_Intent and consumed by Character_Movement.
package demo

import "core:fmt"
import "core:math"
import "core:os"
import Core "../../Engine/src/Core"
import mth "../../Engine/src/Core/BF_Math"

DEMO_MAP_NAME :: "CCdemo"
DEMO_STRESS_MAP_NAME :: "StressField"

@(private = "file")
DEMO_AUTO_WALK_CHECKED: bool
@(private = "file")
DEMO_AUTO_WALK: bool
@(private = "file")
DEBUG_AUTO_WALK_FRAMES: int

project_demo_stress_map_active :: proc() -> bool {
	return Core.engine_map_is_active(DEMO_STRESS_MAP_NAME)
}

project_demo_map_is_active :: proc() -> bool {
	return Core.engine_map_is_active(DEMO_MAP_NAME) || project_demo_stress_map_active()
}

project_demo_active_map_name :: proc() -> string {
	if project_demo_stress_map_active() do return DEMO_STRESS_MAP_NAME
	return DEMO_MAP_NAME
}

// Latest raw keyboard scancode seen by the PreUpdate player system this frame.
// The HUD menus read it in PreRender for Escape handling and key rebinding.
PROJECT_FRAME_KEY: u32

Demo_Control_State :: struct {
	possessed: Core.Entity_Handle,
}

PROJECT_DEMO_CONTROL := Demo_Control_State{
	possessed = Core.ENTITY_HANDLE_INVALID,
}

project_demo_controls_allowed :: proc() -> bool {
	if PROJECT_MAIN_MENU.active do return false
	if PROJECT_GAME_MENU.active do return false
	if PROJECT_DEMO_MAP.travel_in_flight do return false
	if !project_demo_map_is_active() do return false
	return PROJECT_DEMO_CONTROL.possessed != Core.ENTITY_HANDLE_INVALID
}

project_demo_clear_movement_intent :: proc(entity: Core.Entity_Handle) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	if PROJECT_DEMO_SESSION.role == .Client && entity == PROJECT_DEMO_SESSION.client_player {
		project_demo_session_send_client_input({}, false)
	}
	fields := [2]Core.Component_Field_Value {
		{name = "move_dir", value = Core.component_value_vec3({0, 0, 0})},
		{name = "jump", value = Core.component_value_bool(false)},
	}
	_ = Core.engine_ecs_component_set(entity, "character_move_intent", "", fields[:])
}

project_demo_release_possession :: proc() {
	st := &PROJECT_DEMO_CONTROL
	controller := Core.engine_controller_local()
	if st.possessed != Core.ENTITY_HANDLE_INVALID {
		project_demo_clear_movement_intent(st.possessed)
		_ = Core.engine_controller_release(controller)
		st.possessed = Core.ENTITY_HANDLE_INVALID
	}
	project_demo_input_deactivate()
	project_camera_fov_reset()
	_ = Core.engine_input_set_mouse_capture(false)
	project_demo_hud_clear()
}

project_demo_disable_ai :: proc(entity: Core.Entity_Handle) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	_ = Core.engine_ecs_system_set_enabled(entity, "ai_wander", false)
}

@(private = "file")
project_demo_select_entity :: proc(
	spawn_position: [3]f32 = {},
	has_spawn_position := false,
) -> Core.Entity_Handle {
	node := Core.engine_spawn_node_find_player_spawn()
	if node == Core.ENTITY_HANDLE_INVALID do return Core.ENTITY_HANDLE_INVALID
	entity := Core.engine_spawn_player_at_node(node)
	if entity == Core.ENTITY_HANDLE_INVALID || !Core.engine_ecs_entity_is_alive(entity) {
		return Core.ENTITY_HANDLE_INVALID
	}
	if has_spawn_position {
		transform: Core.Map_DB_Transform
		if Core.engine_ecs_get_transform(entity, &transform) {
			transform.position = spawn_position
			if Core.engine_ecs_set_transform(entity, transform) {
				_ = Core.engine_ecs_assign_spawn_chunk(entity, spawn_position)
			}
		}
	}
	project_demo_disable_ai(entity)
	return entity
}

@(private = "file")
project_demo_prefer_first_person :: proc(entity: Core.Entity_Handle) {
	controller := Core.engine_controller_local()
	// FirstPerson is view order 1; ThirdPerson is the possession default.
	_ = Core.engine_controller_set_view_index(controller, 1)
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	// Orient to Camera (1) keeps the first-person camera attached to the body
	// instead of the free-look mode (0).
	update := [1]Core.Component_Field_Value {
		{name = "look_mode", value = Core.component_value_i32(1)},
	}
	_ = Core.engine_ecs_component_set(entity, "camera", "FirstPerson", update[:])
}

@(private = "file")
project_demo_try_acquire :: proc() -> bool {
	if PROJECT_MAIN_MENU.active do return false
	if PROJECT_GAME_MENU.active do return false
	if PROJECT_DEMO_MAP.travel_in_flight do return false
	if !project_demo_map_is_active() do return false
	st := &PROJECT_DEMO_CONTROL
	controller := Core.engine_controller_local()
	entity: Core.Entity_Handle
	if PROJECT_DEMO_SESSION.role == .Client {
		// The client owns its local simulation; the server copies input to the
		// authoritative entity that is replicated to the other clients.
		if !PROJECT_DEMO_SESSION.remote_spawned do return false
		entity = PROJECT_DEMO_SESSION.client_player
		if entity == Core.ENTITY_HANDLE_INVALID || !Core.engine_ecs_entity_is_alive(entity) {
			entity = project_demo_select_entity(
				PROJECT_DEMO_SESSION.remote_spawn_position,
				PROJECT_DEMO_SESSION.has_remote_spawn_position,
			)
			if entity == Core.ENTITY_HANDLE_INVALID do return false
			PROJECT_DEMO_SESSION.client_player = entity
		}
	} else {
		entity = project_demo_select_entity()
		if entity == Core.ENTITY_HANDLE_INVALID do return false
	}
	if !Core.engine_controller_possess(controller, entity) do return false
	project_demo_prefer_first_person(entity)
	_ = Core.engine_controller_set_input_context(controller, PROJECT_DEMO_INPUT.context_handle)
	st.possessed = entity
	project_demo_input_activate()
	fmt.printfln("[Demo] possessed entity=%v", entity)
	return true
}

@(private = "file")
project_demo_write_movement :: proc(entity: Core.Entity_Handle) {
	forward_action := Core.engine_input_action_bool(DEMO_INPUT_PLAYER, "Move.Forward")
	back_action := Core.engine_input_action_bool(DEMO_INPUT_PLAYER, "Move.Back")
	left_action := Core.engine_input_action_bool(DEMO_INPUT_PLAYER, "Move.Left")
	right_action := Core.engine_input_action_bool(DEMO_INPUT_PLAYER, "Move.Right")

	if !DEMO_AUTO_WALK_CHECKED {
		DEMO_AUTO_WALK_CHECKED = true
		val := os.get_env("BF_DEBUG_AUTOWALK", context.allocator)
		defer delete(val, context.allocator)
		DEMO_AUTO_WALK = len(val) > 0 && val != "0"
		if DEMO_AUTO_WALK do fmt.printfln("[Demo] auto-walk active")
	}

	// BF_Input key levels are already +1 for the bindings below.
	fwd_input := f32(0)
	if forward_action do fwd_input += 1
	if DEMO_AUTO_WALK do fwd_input = 1
	if DEMO_AUTO_WALK {
		DEBUG_AUTO_WALK_FRAMES += 1
		if DEBUG_AUTO_WALK_FRAMES % 120 == 0 {
			t: Core.Map_DB_Transform
			if Core.engine_ecs_get_transform(entity, &t) {
				fmt.printfln("[Demo] auto-walk pos=%.2f,%.2f,%.2f", t.position.x, t.position.y, t.position.z)
			}
		}
	}
	if back_action do fwd_input -= 1
	strafe_input := f32(0)
	if right_action do strafe_input += 1
	if left_action do strafe_input -= 1

	move := mth.Vec3{}
	if fwd_input != 0 || strafe_input != 0 {
		forward, right := project_camera_view_basis(project_camera_look_yaw(entity))
		move = {
			forward[0] * fwd_input + right[0] * strafe_input,
			0,
			forward[2] * fwd_input + right[2] * strafe_input,
		}
		length := f32(math.sqrt(f64(move[0] * move[0] + move[2] * move[2])))
		if length > 1e-5 {
			move[0] /= length
			move[2] /= length
		}
	}
	jump := Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Jump")
	fields := [2]Core.Component_Field_Value {
		{name = "move_dir", value = Core.component_value_vec3(move)},
		{name = "jump", value = Core.component_value_bool(jump)},
	}
	_ = Core.engine_ecs_component_set(entity, "character_move_intent", "", fields[:])
	if PROJECT_DEMO_SESSION.role == .Client && entity == PROJECT_DEMO_SESSION.client_player {
		project_demo_session_send_client_input(move, jump)
	}
}

@(private = "file")
project_demo_toggle_orientation :: proc(entity: Core.Entity_Handle) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	if PROJECT_DEMO_SESSION.role == .Client && entity == PROJECT_DEMO_SESSION.client_player {
		_ = project_demo_session_send_toggle_orientation()
	}
	fields_buf: [16]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "character_mover", "", fields_buf[:])
	current := i32(0)
	if ok && count > 0 {
		fields := fields_buf[:min(int(count), len(fields_buf))]
		if field, found := Core.component_field_values_find(fields, "orientation_mode"); found {
			#partial switch field.value.type {
			case .I32, .Enum: current = field.value.i32_value
			case .F32: current = i32(field.value.f32_value)
			}
		}
	}
	next := current == 0 ? i32(1) : i32(0)
	update := [1]Core.Component_Field_Value {
		{name = "orientation_mode", value = Core.component_value_i32(next)},
	}
	_ = Core.engine_ecs_component_set(entity, "character_mover", "", update[:])
}

@(private = "file")
project_demo_apply_free_look :: proc(entity: Core.Entity_Handle, free_look: bool) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	fields_buf: [32]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "camera", "FirstPerson", fields_buf[:])
	current := i32(-1)
	if ok && count > 0 {
		fields := fields_buf[:min(int(count), len(fields_buf))]
		if field, found := Core.component_field_values_find(fields, "look_mode"); found {
			#partial switch field.value.type {
			case .I32, .Enum: current = field.value.i32_value
			case .F32: current = i32(field.value.f32_value)
			}
		}
	}
	// 0 = Free-look (camera yaw independent of body, clamped relative to body),
	// 1 = Orient to Camera (body yaw follows the first-person camera).
	want := free_look ? i32(0) : i32(1)
	if current == want do return
	update := [1]Core.Component_Field_Value {
		{name = "look_mode", value = Core.component_value_i32(want)},
	}
	_ = Core.engine_ecs_component_set(entity, "camera", "FirstPerson", update[:])
}

project_demo_control_tick :: proc() {
	st := &PROJECT_DEMO_CONTROL
	controller := Core.engine_controller_local()
	PROJECT_FRAME_KEY = Core.engine_input_latest_key_scancode()
	project_game_menu_tick_input()
	if PROJECT_DEMO_SESSION.role == .Hosting {
		project_demo_session_server_apply_inputs()
	}

	if PROJECT_MAIN_MENU.active {
		if st.possessed != Core.ENTITY_HANDLE_INVALID do project_demo_release_possession()
		project_demo_input_deactivate()
		Core.engine_ui_set_game_capture(true)
		return
	}

	if PROJECT_DEMO_MAP.map_swapped {
		PROJECT_DEMO_MAP.map_swapped = false
		project_demo_release_possession()
		project_ui_apply_sky_override()
	}

	if PROJECT_GAME_MENU.active {
		if st.possessed != Core.ENTITY_HANDLE_INVALID do project_demo_clear_movement_intent(st.possessed)
		project_demo_input_deactivate()
		return
	}

	if st.possessed != Core.ENTITY_HANDLE_INVALID {
		if !Core.engine_ecs_entity_is_alive(st.possessed) ||
		   !Core.engine_controller_is_possessing(controller, st.possessed) ||
		   !project_demo_map_is_active() {
			project_demo_release_possession()
		}
	}

	if !PROJECT_DEMO_MAP.travel_in_flight {
		if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Map.TravelCCdemo") {
			_ = project_demo_map_travel(DEMO_MAP_NAME)
		}
		if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Map.TravelTerrainTest") {
			_ = project_demo_map_travel("terraintest")
		}
		if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Map.TravelStress") {
			_ = project_demo_map_travel(DEMO_STRESS_MAP_NAME)
		}
	}

	if st.possessed == Core.ENTITY_HANDLE_INVALID {
		_ = project_demo_try_acquire()
	}

	if !project_demo_controls_allowed() {
		project_demo_input_deactivate()
		if st.possessed != Core.ENTITY_HANDLE_INVALID do project_demo_clear_movement_intent(st.possessed)
		return
	}
	project_demo_input_activate()

	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.NextCharacter") {
		next := Core.engine_controller_next(controller)
		if next == Core.ENTITY_HANDLE_INVALID {
			project_demo_release_possession()
			return
		}
		project_demo_prefer_first_person(next)
		st.possessed = next
		_ = Core.engine_controller_set_input_context(controller, PROJECT_DEMO_INPUT.context_handle)
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Camera.NextView") {
		_ = project_camera_next_view()
	}
	if Core.engine_input_action_triggered(DEMO_INPUT_PLAYER, "Player.ToggleOrientation") {
		project_demo_toggle_orientation(st.possessed)
	}
	// Hold Left Alt for temporary first-person free-look; releasing it returns
	// to Orient to Camera so the body turns with the camera again.
	project_demo_apply_free_look(
		st.possessed,
		Core.engine_input_action_bool(DEMO_INPUT_PLAYER, "Player.ToggleFreeLook"),
	)

	project_camera_apply_fov(st.possessed)
	project_demo_write_movement(st.possessed)
}

project_demo_shutdown :: proc() {
	project_demo_release_possession()
	project_demo_input_shutdown()
}
