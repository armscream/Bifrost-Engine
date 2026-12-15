// Project/game_camera.odin
//
// Possessed-character camera support. The engine Camera_Rig entity system owns
// the runtime camera objects built from the possessed character's Camera and
// Spring_Arm components (head socket attachment, first-person captured look,
// third-person MMB orbit and wheel zoom). The project only cycles the active
// view and reads the look yaw the rig publishes on Character_Move_Intent.
package Project

import Core "../Engine/src/Core"

project_camera_next_view :: proc() -> i32 {
	return Core.engine_controller_next_view(Core.engine_controller_local())
}

project_camera_look_yaw :: proc(entity: Core.Entity_Handle) -> f32 {
	if entity == Core.ENTITY_HANDLE_INVALID do return 0
	fields: [8]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "character_move_intent", "", fields[:])
	if !ok || count == 0 do return 0
	slice := fields[:min(int(count), len(fields))]
	if field, found := Core.component_field_values_find(slice, "look_yaw"); found {
		#partial switch field.value.type {
		case .F32:
			return field.value.f32_value
		case .I32:
			return f32(field.value.i32_value)
		}
	}
	return 0
}
