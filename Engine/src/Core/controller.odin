package Core

Controller_Handle :: struct {
	index: u32,
}

LOCAL_CONTROLLER :: Controller_Handle{index = 0}

@(private)
Controller_State :: struct {
	possessed:     Entity_Handle,
	input_context: Input_Context_Handle,
	view_index:    i32,
}

@(private)
GLOBAL_CONTROLLERS: [dynamic]Controller_State

@(private)
controller_state :: proc(controller: Controller_Handle, create := false) -> ^Controller_State {
	index := int(controller.index)
	if index < 0 do return nil
	if !create && index >= len(GLOBAL_CONTROLLERS) do return nil
	for len(GLOBAL_CONTROLLERS) <= index {
		append(&GLOBAL_CONTROLLERS, Controller_State{
			possessed     = ENTITY_HANDLE_INVALID,
			input_context = INPUT_CONTEXT_HANDLE_INVALID,
		})
	}
	return &GLOBAL_CONTROLLERS[index]
}

engine_controller_local :: proc() -> Controller_Handle {
	return LOCAL_CONTROLLER
}

engine_controller_possess :: proc(controller: Controller_Handle, entity: Entity_Handle) -> bool {
	if entity == ENTITY_HANDLE_INVALID do return false
	state := controller_state(controller, true)
	if state == nil do return false
	if state.possessed != entity {
		state.possessed = entity
		state.view_index = 0
	}
	return true
}

engine_controller_release :: proc(controller: Controller_Handle) -> bool {
	state := controller_state(controller)
	if state == nil do return false
	state.possessed = ENTITY_HANDLE_INVALID
	state.view_index = 0
	return true
}

engine_controller_possessed :: proc(controller: Controller_Handle) -> Entity_Handle {
	state := controller_state(controller)
	if state == nil do return ENTITY_HANDLE_INVALID
	return state.possessed
}

engine_controller_is_possessing :: proc(controller: Controller_Handle, entity: Entity_Handle) -> bool {
	if entity == ENTITY_HANDLE_INVALID do return false
	state := controller_state(controller)
	if state == nil do return false
	return state.possessed == entity
}

engine_controller_for_entity :: proc(entity: Entity_Handle) -> (controller: Controller_Handle, ok: bool) {
	if entity == ENTITY_HANDLE_INVALID do return {}, false
	for &state, index in GLOBAL_CONTROLLERS {
		if state.possessed == entity {
			return Controller_Handle{index = u32(index)}, true
		}
	}
	return {}, false
}

engine_controller_is_possessed :: proc(entity: Entity_Handle) -> bool {
	_, ok := engine_controller_for_entity(entity)
	return ok
}

engine_controller_next :: proc(controller: Controller_Handle) -> Entity_Handle {
	total := engine_ecs_system_query("camera_rig", nil)
	if total == 0 {
		state := controller_state(controller, true)
		if state != nil do state.possessed = ENTITY_HANDLE_INVALID
		return ENTITY_HANDLE_INVALID
	}
	list := make([]Entity_Handle, int(total), context.temp_allocator)
	defer delete(list, context.temp_allocator)
	engine_ecs_system_query("camera_rig", list)

	state := controller_state(controller, true)
	if state == nil do return ENTITY_HANDLE_INVALID
	next := list[0]
	for i in 0 ..< len(list) {
		if list[i] != state.possessed do continue
		next = list[(i + 1) % len(list)]
		break
	}
	_ = engine_controller_possess(controller, next)
	return next
}

engine_controller_set_input_context :: proc(
	controller: Controller_Handle,
	context_handle: Input_Context_Handle,
) -> bool {
	state := controller_state(controller, true)
	if state == nil do return false
	state.input_context = context_handle
	return true
}

engine_controller_input_context :: proc(controller: Controller_Handle) -> Input_Context_Handle {
	state := controller_state(controller)
	if state == nil do return INPUT_CONTEXT_HANDLE_INVALID
	return state.input_context
}

engine_controller_view_index :: proc(controller: Controller_Handle) -> i32 {
	state := controller_state(controller)
	if state == nil do return 0
	return state.view_index
}

engine_controller_set_view_index :: proc(controller: Controller_Handle, index: i32) -> bool {
	state := controller_state(controller, true)
	if state == nil do return false
	state.view_index = max(index, i32(0))
	return true
}

engine_controller_next_view :: proc(controller: Controller_Handle) -> i32 {
	state := controller_state(controller, true)
	if state == nil do return 0
	state.view_index = max(state.view_index, i32(0)) + 1
	return state.view_index
}

controller_subsystem_destroy :: proc() {
	delete(GLOBAL_CONTROLLERS)
	GLOBAL_CONTROLLERS = nil
}
