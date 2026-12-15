#+test
// Engine/src/Core/tests_camera.odin
//
// Camera projection, socket attachment, boom orbit/zoom/spring and controller
// possession. Renderer and ECS are mocked through the service registry.

package Core

import "core:testing"

@(private = "file")
TEST_CAMERAS: map[Entity_Handle]Camera_Desc
@(private = "file")
TEST_NEXT_ENTITY: i64
@(private = "file")
TEST_ACTIVE_CAMERA: Entity_Handle
@(private = "file")
TEST_MAIN_CAMERA: Entity_Handle
@(private = "file")
TEST_RENDERER_ABI: Renderer_Service_ABI
@(private = "file")
TEST_ECS_ABI: ECS_Service_ABI
@(private = "file")
TEST_ECS_TRANSFORMS: map[Entity_Handle]Map_DB_Transform
@(private = "file")
TEST_ECS_QUERY: []Entity_Handle

@(private = "file")
test_renderer_camera_create :: proc(desc: ^Camera_Desc) -> Entity_Handle {
	id := Entity_Handle(TEST_NEXT_ENTITY)
	TEST_NEXT_ENTITY += 1
	TEST_CAMERAS[id] = desc^
	if desc.make_active do TEST_ACTIVE_CAMERA = id
	if desc.make_main do TEST_MAIN_CAMERA = id
	return id
}

@(private = "file")
test_renderer_camera_destroy :: proc(entity: Entity_Handle) -> bool {
	delete_key(&TEST_CAMERAS, entity)
	return true
}

@(private = "file")
test_renderer_camera_update :: proc(entity: Entity_Handle, desc: ^Camera_Desc) -> bool {
	if _, ok := TEST_CAMERAS[entity]; !ok do return false
	TEST_CAMERAS[entity] = desc^
	return true
}

@(private = "file")
test_renderer_camera_set_active :: proc(entity: Entity_Handle) -> bool {
	TEST_ACTIVE_CAMERA = entity
	return true
}

@(private = "file")
test_renderer_camera_set_main :: proc(entity: Entity_Handle) -> bool {
	TEST_MAIN_CAMERA = entity
	return true
}

@(private = "file")
test_ecs_get_transform :: proc(entity: Entity_Handle, out: ^Map_DB_Transform) -> bool {
	if tr, ok := TEST_ECS_TRANSFORMS[entity]; ok {
		out^ = tr
		return true
	}
	return false
}

@(private = "file")
test_ecs_system_query :: proc(
	system_key: string,
	out: [^]Entity_Handle,
	capacity: u32,
	out_count: ^u32,
) -> u32 {
	if out_count != nil do out_count^ = u32(len(TEST_ECS_QUERY))
	if out != nil {
		n := min(int(capacity), len(TEST_ECS_QUERY))
		for i in 0 ..< n do out[i] = TEST_ECS_QUERY[i]
	}
	return u32(len(TEST_ECS_QUERY))
}

@(private = "file")
test_camera_services_setup :: proc(t: ^testing.T) -> (registry: ^Service_Registry, prev_bound: ^Service_Registry) {
	TEST_CAMERAS = make(map[Entity_Handle]Camera_Desc, context.allocator)
	TEST_ECS_TRANSFORMS = make(map[Entity_Handle]Map_DB_Transform, context.allocator)
	TEST_NEXT_ENTITY = 100
	TEST_ACTIVE_CAMERA = ENTITY_HANDLE_INVALID
	TEST_MAIN_CAMERA = ENTITY_HANDLE_INVALID
	TEST_ECS_QUERY = nil

	TEST_RENDERER_ABI = {}
	TEST_RENDERER_ABI.camera_create = test_renderer_camera_create
	TEST_RENDERER_ABI.camera_destroy = test_renderer_camera_destroy
	TEST_RENDERER_ABI.camera_update = test_renderer_camera_update
	TEST_RENDERER_ABI.camera_set_active = test_renderer_camera_set_active
	TEST_RENDERER_ABI.camera_set_main = test_renderer_camera_set_main
	TEST_RENDERER_ABI.instance = &TEST_RENDERER_ABI

	TEST_ECS_ABI = {}
	TEST_ECS_ABI.get_transform = test_ecs_get_transform
	TEST_ECS_ABI.system_attachment_query = test_ecs_system_query
	TEST_ECS_ABI.instance = &TEST_ECS_ABI

	registry = new(Service_Registry, context.allocator)
	if !service_registry_init(registry, context.allocator) {
		testing.fail(t)
		return
	}
	if _, ok := service_register(registry, INVALID_COMPONENT_HANDLE, Service_Registration{
		name     = RENDERER_SERVICE_NAME,
		instance = cast(rawptr)&TEST_RENDERER_ABI,
	}); !ok {
		testing.fail(t)
	}
	if _, ok := service_register(registry, INVALID_COMPONENT_HANDLE, Service_Registration{
		name     = ECS_SERVICE_NAME,
		instance = cast(rawptr)&TEST_ECS_ABI,
	}); !ok {
		testing.fail(t)
	}
	prev_bound = SDK_BOUND_REGISTRY
	SDK_BOUND_REGISTRY = registry
	return
}

@(private = "file")
test_camera_services_teardown :: proc(registry: ^Service_Registry, prev_bound: ^Service_Registry) {
	engine_camera_subsystem_destroy()
	controller_subsystem_destroy()
	if registry != nil {
		service_registry_destroy(registry)
		free(registry, context.allocator)
	}
	delete(TEST_CAMERAS)
	delete(TEST_ECS_TRANSFORMS)
	TEST_CAMERAS = nil
	TEST_ECS_TRANSFORMS = nil
	SDK_BOUND_REGISTRY = prev_bound
}

@(test)
camera_projection_lens_and_view_angles :: proc(t: ^testing.T) {
	registry, prev_bound := test_camera_services_setup(t)
	defer test_camera_services_teardown(registry, prev_bound)

	handle := engine_camera_open(engine_camera_default_config())
	if handle == INVALID_CAMERA_HANDLE {
		testing.fail(t)
		return
	}
	entity := engine_camera_entity(handle)
	testing.expect(t, TEST_CAMERAS[entity].aspect == 0)

	testing.expect(t, engine_camera_set_fov(handle, 1.2))
	testing.expect(t, engine_camera_set_projection(handle, true, 14))
	testing.expect(t, engine_camera_set_aspect(handle, 1.5))
	testing.expect(t, engine_camera_set_clip_planes(handle, 0.25, 900))
	testing.expect(t, engine_camera_set_view_angles(handle, 0.5, 0.25))

	desc := TEST_CAMERAS[entity]
	testing.expect(t, desc.orthographic)
	testing.expect(t, test_near(desc.fov_y, 1.2))
	testing.expect(t, test_near(desc.ortho_height, 14))
	testing.expect(t, test_near(desc.aspect, 1.5))
	testing.expect(t, test_near(desc.near_plane, 0.25))
	testing.expect(t, test_near(desc.far_plane, 900))

	yaw, pitch, ok := engine_camera_get_view_angles(handle)
	testing.expect(t, ok)
	testing.expect(t, test_near(yaw, 0.5))
	testing.expect(t, test_near(pitch, 0.25))
}

@(test)
camera_socket_attachment_uses_target_transform_and_view_angles :: proc(t: ^testing.T) {
	registry, prev_bound := test_camera_services_setup(t)
	defer test_camera_services_teardown(registry, prev_bound)

	target := Entity_Handle(7)
	TEST_ECS_TRANSFORMS[target] = Map_DB_Transform{
		position = {1, 2, 3},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
	}

	handle := engine_camera_open(engine_camera_default_config())
	if handle == INVALID_CAMERA_HANDLE {
		testing.fail(t)
		return
	}
	socket_handle := engine_camera_attach_socket(handle, Camera_Socket_Config{
		camera       = handle,
		target       = target,
		socket       = "",
		local_offset = {0, 1, 0},
		use_view_angles = true,
	})
	testing.expect(t, socket_handle != INVALID_CAMERA_SOCKET_HANDLE)
	testing.expect(t, engine_camera_set_view_angles(handle, 0, 0))
	engine_camera_attachments_step(1.0 / 60.0)

	entity := engine_camera_entity(handle)
	desc := TEST_CAMERAS[entity]
	testing.expect(t, test_near(desc.position[0], 1))
	testing.expect(t, test_near(desc.position[1], 3))
	testing.expect(t, test_near(desc.position[2], 3))
	testing.expect(t, test_near(desc.target[0], 1))
	testing.expect(t, test_near(desc.target[1], 3))
	testing.expect(t, test_near(desc.target[2], 2))

	testing.expect(t, engine_camera_set_view_angles(handle, 1.5707963, 0))
	engine_camera_attachments_step(1.0 / 60.0)
	desc = TEST_CAMERAS[entity]
	testing.expect(t, test_near(desc.target[0], 2))
	testing.expect(t, test_near(desc.target[2], 3))
	testing.expect(t, engine_camera_socket_destroy(socket_handle))
	testing.expect(t, !engine_camera_socket_is_valid(socket_handle))
}

@(test)
camera_boom_orbit_zoom_and_spring :: proc(t: ^testing.T) {
	registry, prev_bound := test_camera_services_setup(t)
	defer test_camera_services_teardown(registry, prev_bound)

	target := Entity_Handle(9)
	TEST_ECS_TRANSFORMS[target] = Map_DB_Transform{
		position = {0, 1, 0},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
	}
	handle := engine_camera_open(engine_camera_default_config())
	if handle == INVALID_CAMERA_HANDLE {
		testing.fail(t)
		return
	}
	boom := engine_camera_boom_create(handle, Camera_Boom_Config{
		camera         = handle,
		target         = target,
		yaw            = 0,
		pitch          = 0,
		arm_length     = 4,
		min_arm_length = 1,
		max_arm_length = 8,
		zoom_step      = 0.5,
	})
	testing.expect(t, boom != INVALID_CAMERA_BOOM_HANDLE)
	testing.expect(t, engine_camera_boom_snap(boom))
	entity := engine_camera_entity(handle)
	desc := TEST_CAMERAS[entity]
	testing.expect(t, test_near(desc.position[0], 0))
	testing.expect(t, test_near(desc.position[1], 1))
	testing.expect(t, test_near(desc.position[2], 4))
	testing.expect(t, test_near(desc.target[1], 1))

	testing.expect(t, engine_camera_boom_zoom(boom, -20))
	testing.expect(t, test_near(engine_camera_boom_get_arm_length(boom), 1))
	testing.expect(t, engine_camera_boom_zoom(boom, 100))
	testing.expect(t, test_near(engine_camera_boom_get_arm_length(boom), 8))
	testing.expect(t, engine_camera_boom_set_zoom_limits(boom, 2, 6))
	testing.expect(t, test_near(engine_camera_boom_get_arm_length(boom), 6))

	testing.expect(t, engine_camera_boom_set_yaw_pitch(boom, 0, 0))
	testing.expect(t, engine_camera_boom_orbit(boom, 100, 100))
	yaw, pitch, ok := engine_camera_boom_get_yaw_pitch(boom)
	testing.expect(t, ok)
	testing.expect(t, yaw > 0)
	testing.expect(t, pitch > 0)

	// Spring lags behind a moved target, then converges.
	testing.expect(t, engine_camera_boom_set_yaw_pitch(boom, 0, 0))
	TEST_ECS_TRANSFORMS[target] = Map_DB_Transform{
		position = {10, 1, 0},
		rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		scale    = {1, 1, 1},
	}
	testing.expect(t, engine_camera_boom_set_spring(boom, true, 12, 0.8))
	for _ in 0 ..< 5 do engine_camera_boom_step(boom, 1.0 / 60.0)
	desc = TEST_CAMERAS[entity]
	testing.expect(t, desc.position[0] > 0 && desc.position[0] < 10)
	for _ in 0 ..< 240 do engine_camera_boom_step(boom, 1.0 / 60.0)
	desc = TEST_CAMERAS[entity]
	testing.expectf(t, abs(desc.position[0] - 10) < 0.05, "spring converged x=%f", desc.position[0])

	testing.expect(t, engine_camera_boom_destroy(boom))
	testing.expect(t, !engine_camera_boom_is_valid(boom))

}

@(test)
controller_possession_and_cycle_views :: proc(t: ^testing.T) {
	registry, prev_bound := test_camera_services_setup(t)
	defer test_camera_services_teardown(registry, prev_bound)

	entities := [3]Entity_Handle{Entity_Handle(11), Entity_Handle(12), Entity_Handle(13)}
	TEST_ECS_QUERY = entities[:]
	defer TEST_ECS_QUERY = nil
	controller := LOCAL_CONTROLLER

	testing.expect(t, engine_controller_possess(controller, entities[0]))
	testing.expect(t, engine_controller_is_possessing(controller, entities[0]))
	testing.expect_value(t, engine_controller_possessed(controller), entities[0])
	found, ok := engine_controller_for_entity(entities[0])
	testing.expect(t, ok)
	testing.expect_value(t, found, controller)
	testing.expect(t, engine_controller_is_possessed(entities[0]))

	testing.expect_value(t, engine_controller_view_index(controller), i32(0))
	testing.expect_value(t, engine_controller_next_view(controller), i32(1))
	testing.expect_value(t, engine_controller_set_view_index(controller, 0), true)

	testing.expect_value(t, engine_controller_next(controller), entities[1])
	testing.expect_value(t, engine_controller_possessed(controller), entities[1])
	testing.expect_value(t, engine_controller_next(controller), entities[2])
	testing.expect_value(t, engine_controller_next(controller), entities[0])

	testing.expect(t, engine_controller_set_input_context(controller, Input_Context_Handle(77)))
	testing.expect_value(t, engine_controller_input_context(controller), Input_Context_Handle(77))

	testing.expect(t, engine_controller_release(controller))
	testing.expect_value(t, engine_controller_possessed(controller), ENTITY_HANDLE_INVALID)
	testing.expect(t, !engine_controller_is_possessed(entities[0]))
}
