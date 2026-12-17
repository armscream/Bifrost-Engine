package BF_Editor_Physics

import "base:runtime"
import "core:testing"
import "core:sync"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"
import Physics "../../Modules/BF_Box3D_Physics"

@(private = "file")
PHYSICS_EDITOR_TEST_LOCK: sync.Mutex

@(private = "file")
TEST_ENTITY_MAX :: 8

@(private = "file")
Fake_Entity :: struct {
	active:       bool,
	index:        u32,
	is_root:      bool,
	name:         string,
	model_source: string,
	transform_pos: mth.Vec3,
	transform_rot: quaternion128,
	has_world:    bool,
	world_pos:    mth.Vec3,
	world_rot:    quaternion128,
	has_physics:  bool,
	physics:      Core.Map_DB_Physics,
	shapes:       [dynamic]Core.Map_DB_Physics_Shape,
	points:       [dynamic][3]f32,
}

@(private = "file")
TEST_STATE :: struct {
	entities: [TEST_ENTITY_MAX]Fake_Entity,
	commands: [dynamic]CoreEditor.Editor_External_Command,
	revision: u64,

	selected_entity: u32,
	has_selected:    bool,
	viewport_active: bool,

	overlay_set_calls:   int,
	overlay_clear_calls: int,
	overlay_last_count:  int,

	set_calls:    int,
	remove_calls: int,

	renderer: Core.Renderer_Service_ABI,
	mapdb:    Core.Map_DB_Service_ABI,
	sidecar:  Core.Map_DB_Physics_Service_ABI,
	ep:       CoreEditor.Editor_Extension_Point,
}

@(private = "file")
TEST_STATE_VALUE: TEST_STATE

@(private = "file")
TEST_REGISTRY: Core.Service_Registry

@(private = "file")
TEST_PHYSICS_SERVICE: ^Physics.Physics_Service

// --- Fake MapDB ------------------------------------------------------------

@(private = "file")
fake_entity_find :: proc(index: u32) -> ^Fake_Entity {
	state := &TEST_STATE_VALUE
	for i in 0 ..< TEST_ENTITY_MAX {
		ent := &state.entities[i]
		if ent.active && ent.index == index do return ent
	}
	return nil
}

@(private = "file")
fake_entity_add :: proc(index: u32, position: mth.Vec3) -> ^Fake_Entity {
	state := &TEST_STATE_VALUE
	for i in 0 ..< TEST_ENTITY_MAX {
		ent := &state.entities[i]
		if ent.active do continue
		ent^ = {}
		ent.active = true
		ent.index = index
		ent.is_root = true
		ent.name = "entity"
		ent.model_source = "models/box.bmodel"
		ent.transform_pos = position
		ent.transform_rot = quaternion(w = 1, x = 0, y = 0, z = 0)
		ent.has_world = true
		ent.world_pos = position
		ent.world_rot = quaternion(w = 1, x = 0, y = 0, z = 0)
		ent.shapes = make([dynamic]Core.Map_DB_Physics_Shape, 0, 4, context.allocator)
		ent.points = make([dynamic][3]f32, 0, 8, context.allocator)
		return ent
	}
	return nil
}

@(private = "file")
fake_entity_set_physics :: proc(
	ent: ^Fake_Entity,
	body_type: u8,
	shapes: []Core.Map_DB_Physics_Shape,
	points: [][3]f32 = nil,
) {
	if ent == nil do return
	ent.has_physics = true
	ent.physics = Core.Map_DB_Physics {
		body_type     = body_type,
		shape_count   = u16(len(shapes)),
		shape_offset  = 0,
		gravity_scale = 1.0,
		mass          = body_type == 0 ? 0 : 1.0,
	}
	clear(&ent.shapes)
	clear(&ent.points)
	for shape in shapes do append(&ent.shapes, shape)
	for p in points do append(&ent.points, p)
}

@(private = "file")
fake_mapdb_has_map :: proc() -> bool {
	return true
}

@(private = "file")
fake_mapdb_revision :: proc() -> u64 {
	return TEST_STATE_VALUE.revision
}

@(private = "file")
fake_mapdb_get_entity :: proc(
	entity_index: u32,
	out: ^Core.Map_DB_Entity_Info,
) -> Core.Map_DB_Service_Result {
	ent := fake_entity_find(entity_index)
	if ent == nil do return {error = .Not_Found}
	out^ = {}
	out.entity_index = entity_index
	out.name = raw_data(ent.name)
	out.name_length = u32(len(ent.name))
	out.model = raw_data(ent.model_source)
	out.model_length = u32(len(ent.model_source))
	out.asset_source = raw_data(ent.model_source)
	out.asset_source_length = u32(len(ent.model_source))
	out.has_transform = true
	out.transform = Core.Map_DB_Transform {
		position = ent.transform_pos,
		rotation = ent.transform_rot,
		scale    = {1, 1, 1},
	}
	out.has_world = ent.has_world
	out.world_position = ent.world_pos
	out.world_rotation = ent.world_rot
	out.world_scale = {1, 1, 1}
	out.has_physics = ent.has_physics
	out.physics = ent.physics
	if len(ent.shapes) > 0 do out.physics_shapes = raw_data(ent.shapes)
	out.physics_shape_count = u32(len(ent.shapes))
	if len(ent.points) > 0 do out.physics_points = raw_data(ent.points)
	out.physics_point_count = u32(len(ent.points))
	return {}
}

@(private = "file")
fake_mapdb_roots :: proc(out: [^]u32, capacity: u32) -> u32 {
	state := &TEST_STATE_VALUE
	total := u32(0)
	written := u32(0)
	for i in 0 ..< TEST_ENTITY_MAX {
		ent := &state.entities[i]
		if !ent.active || !ent.is_root do continue
		if out != nil && written < capacity {
			out[written] = ent.index
			written += 1
		}
		total += 1
	}
	return total
}

@(private = "file")
fake_mapdb_children :: proc(entity_index: u32, out: [^]u32, capacity: u32) -> u32 {
	_ = entity_index
	_ = out
	_ = capacity
	return 0
}

@(private = "file")
fake_mapdb_set_entity_physics :: proc(
	entity_index: u32,
	physics: Core.Map_DB_Physics,
	shapes: [^]Core.Map_DB_Physics_Shape,
	shape_count: u32,
	points: [^][3]f32,
	point_count: u32,
) -> Core.Map_DB_Service_Result {
	ent := fake_entity_find(entity_index)
	if ent == nil do return {error = .Not_Found}
	TEST_STATE_VALUE.set_calls += 1
	TEST_STATE_VALUE.revision += 1
	ent.has_physics = true
	ent.physics = physics
	ent.physics.shape_count = u16(shape_count)
	ent.physics.shape_offset = 0
	clear(&ent.shapes)
	clear(&ent.points)
	for i in 0 ..< int(shape_count) do append(&ent.shapes, shapes[i])
	for i in 0 ..< int(point_count) do append(&ent.points, points[i])
	return {}
}

@(private = "file")
fake_mapdb_get_physics_shape :: proc(
	entity_index: u32,
	index: u32,
	out: ^Core.Map_DB_Physics_Shape,
) -> Core.Map_DB_Service_Result {
	ent := fake_entity_find(entity_index)
	if ent == nil || !ent.has_physics || int(index) >= len(ent.shapes) {
		return {error = .Not_Found}
	}
	out^ = ent.shapes[index]
	return {}
}

@(private = "file")
fake_mapdb_physics_shape_descs :: proc(
	authoring_index: u32,
	out: [^]Core.Physics_Shape_Desc,
	capacity: u32,
) -> u32 {
	ent := fake_entity_find(authoring_index)
	if ent == nil || !ent.has_physics || out == nil || capacity == 0 do return 0
	count := min(int(ent.physics.shape_count), len(ent.shapes))
	if count > int(capacity) do count = int(capacity)
	for i in 0 ..< count {
		s := ent.shapes[i]
		desc := Core.Physics_Shape_Desc {
			type           = Core.Physics_Shape_Type(s.type),
			local_position = {s.local_position[0], s.local_position[1], s.local_position[2]},
			local_rotation = quaternion(
				w = s.local_rotation[3], x = s.local_rotation[0],
				y = s.local_rotation[1], z = s.local_rotation[2],
			),
			local_scale = {s.local_scale[0], s.local_scale[1], s.local_scale[2]},
			friction    = s.surface[0],
			restitution = s.surface[1],
			density     = s.surface[3],
			surface = Core.Physics_Surface {
				friction         = s.surface[0],
				restitution      = s.surface[1],
				rolling_friction = s.surface[2],
				density          = s.surface[3],
			},
			filter = Core.Physics_Collision_Filter {
				category_bits = s.filter[0],
				mask_bits     = s.filter[1],
				group_index   = i32(s.filter[2]),
			},
			use_filter = s.filter[0] != 0 || s.filter[1] != 0 || s.filter[2] != 0,
			is_sensor  = (s.flags & (u32(1) << u32(Core.Physics_Shape_Flag.Sensor))) != 0,
			flags      = transmute(Core.Physics_Shape_Flags)u8(s.flags & 0xFF),
		}
		switch desc.type {
		case .Sphere:
			desc.radius = s.params[0]
		case .Capsule:
			desc.radius = s.params[0]
			desc.half_height = s.params[1]
		case .Box:
			desc.half_extents = {s.params[0], s.params[1], s.params[2]}
		case .Convex:
			offset := int(s.point_offset)
			p_count := int(s.point_count)
			if p_count > 0 && offset >= 0 && offset + p_count <= len(ent.points) {
				desc.convex_points = raw_data(ent.points[:][offset:])
				desc.convex_point_count = u32(p_count)
			}
		case .Mesh, .Heightfield, .Compound:
		}
		out[i] = desc
	}
	return u32(count)
}

@(private = "file")
fake_sidecar_remove_physics :: proc(entity_index: u32) -> Core.Map_DB_Service_Result {
	ent := fake_entity_find(entity_index)
	if ent == nil do return {error = .Not_Found}
	TEST_STATE_VALUE.remove_calls += 1
	TEST_STATE_VALUE.revision += 1
	ent.has_physics = false
	ent.physics = {}
	clear(&ent.shapes)
	clear(&ent.points)
	return {}
}

@(private = "file")
fake_sidecar_constraint_count :: proc() -> u32 {
	return 0
}

@(private = "file")
fake_sidecar_constraint_at :: proc(
	index: u32,
	out: ^Core.Map_DB_Physics_Constraint,
) -> Core.Map_DB_Service_Result {
	_ = index
	_ = out
	return {error = .Not_Found}
}

// --- Fake renderer and editor extension point -----------------------------

@(private = "file")
fake_overlay_lines_set :: proc(
	layer: u32,
	vertices: [^]Core.Overlay_Line_Vertex,
	count: u32,
) -> bool {
	_ = layer
	_ = vertices
	TEST_STATE_VALUE.overlay_set_calls += 1
	TEST_STATE_VALUE.overlay_last_count = int(count)
	return true
}

@(private = "file")
fake_overlay_lines_clear :: proc(layer: u32) {
	_ = layer
	TEST_STATE_VALUE.overlay_clear_calls += 1
}

@(private = "file")
fake_push_external_command :: proc "c" (
	instance: rawptr,
	command: ^CoreEditor.Editor_External_Command,
) -> bool {
	context = runtime.default_context()
	_ = instance
	if command == nil do return false
	append(&TEST_STATE_VALUE.commands, command^)
	return true
}

@(private = "file")
fake_drop_external_commands :: proc "c" (instance: rawptr, owner: rawptr) {
	context = runtime.default_context()
	_ = instance
	state := &TEST_STATE_VALUE
	for i in 0 ..< len(state.commands) {
		cmd := state.commands[i]
		if cmd.owner == owner && cmd.drop != nil do cmd.drop(cmd.user)
	}
	clear(&state.commands)
}

@(private = "file")
fake_selected_entity :: proc "c" (instance: rawptr, out_entity_index: ^u32) -> bool {
	context = runtime.default_context()
	_ = instance
	if !TEST_STATE_VALUE.has_selected do return false
	if out_entity_index != nil do out_entity_index^ = TEST_STATE_VALUE.selected_entity
	return true
}

@(private = "file")
fake_viewport_active :: proc "c" (instance: rawptr) -> bool {
	context = runtime.default_context()
	_ = instance
	return TEST_STATE_VALUE.viewport_active
}

@(private = "file")
fake_log :: proc "c" (instance: rawptr, text: CoreEditor.Editor_String) {
	context = runtime.default_context()
	_ = instance
	_ = text
}

// --- Test lifecycle --------------------------------------------------------

@(private = "file")
test_setup :: proc(t: ^testing.T) -> bool {
	state := &TEST_STATE_VALUE
	// Release leftovers from any failed prior test.
	for i in 0 ..< TEST_ENTITY_MAX {
		ent := &state.entities[i]
		if ent.shapes != nil do delete(ent.shapes)
		if ent.points != nil do delete(ent.points)
		ent^ = {}
	}
	if state.commands != nil do delete(state.commands)
	state^ = {}
	state.commands = make([dynamic]CoreEditor.Editor_External_Command, 0, 8, context.allocator)
	state.viewport_active = true
	state.overlay_last_count = 0

	state.mapdb = Core.Map_DB_Service_ABI {
		has_map               = fake_mapdb_has_map,
		get_entity            = fake_mapdb_get_entity,
		roots                 = fake_mapdb_roots,
		children              = fake_mapdb_children,
		set_entity_physics    = fake_mapdb_set_entity_physics,
		get_physics_shape     = fake_mapdb_get_physics_shape,
		physics_shape_descs   = fake_mapdb_physics_shape_descs,
		revision              = fake_mapdb_revision,
	}
	state.sidecar = Core.Map_DB_Physics_Service_ABI {
		remove_entity_physics   = fake_sidecar_remove_physics,
		physics_constraint_count = fake_sidecar_constraint_count,
		physics_constraint_at    = fake_sidecar_constraint_at,
	}
	state.renderer = Core.Renderer_Service_ABI {
		overlay_layer_lines_set   = fake_overlay_lines_set,
		overlay_layer_lines_clear = fake_overlay_lines_clear,
	}
	state.ep = CoreEditor.Editor_Extension_Point {
		instance                 = rawptr(state),
		api_version              = CoreEditor.EDITOR_EXTENSION_POINT_VERSION,
		selected_entity          = fake_selected_entity,
		push_external_command    = fake_push_external_command,
		drop_external_commands   = fake_drop_external_commands,
		viewport_active          = fake_viewport_active,
		log                      = fake_log,
	}

	EXT = {}
	EXT.allocator = context.allocator
	EXT.renderer = &state.renderer
	EXT.mapdb = &state.mapdb
	EXT.ep = &state.ep
	EXT.built = false
	EXT.selected_shape = -1
	physics_editor_reset_defaults()

	if !Physics.physics_world_init() {
		testing.fail_now(t, "physics world init")
	}
	if !Core.service_registry_init(&TEST_REGISTRY, context.allocator) {
		testing.fail_now(t, "registry init")
	}
	TEST_PHYSICS_SERVICE = new(Physics.Physics_Service, context.allocator)
	TEST_PHYSICS_SERVICE^ = Physics.physics_service_build()
	if _, ok := Core.service_register(
		&TEST_REGISTRY, Core.INVALID_COMPONENT_HANDLE, Core.Service_Registration{
			name     = Core.MAPDB_SERVICE_NAME,
			instance = rawptr(&state.mapdb),
		},
	); !ok {
		testing.fail_now(t, "register mapdb service")
	}
	if _, ok := Core.service_register(
		&TEST_REGISTRY, Core.INVALID_COMPONENT_HANDLE, Core.Service_Registration{
			name     = Core.MAPDB_PHYSICS_SERVICE_NAME,
			instance = rawptr(&state.sidecar),
		},
	); !ok {
		testing.fail_now(t, "register mapdb physics sidecar")
	}
	if _, ok := Core.service_register(
		&TEST_REGISTRY, Core.INVALID_COMPONENT_HANDLE, Core.Service_Registration{
			name     = Core.PHYSICS_SERVICE_NAME,
			instance = cast(rawptr)TEST_PHYSICS_SERVICE,
		},
	); !ok {
		testing.fail_now(t, "register physics service")
	}
	Core.engine_sdk_bind_registry(&TEST_REGISTRY)
	return true
}

@(private = "file")
test_teardown :: proc() {
	state := &TEST_STATE_VALUE
	if EXT.ep != nil && EXT.ep.drop_external_commands != nil {
		EXT.ep.drop_external_commands(EXT.ep.instance, rawptr(&EXT))
	}
	// Drop any commands the fake stack still holds.
	for i in 0 ..< len(state.commands) {
		cmd := state.commands[i]
		if cmd.drop != nil do cmd.drop(cmd.user)
	}
	clear(&state.commands)
	physics_editor_preview_exit()
	physics_overlay_clear()
	if EXT.body_map != nil do delete(EXT.body_map)
	if EXT.entity_body != nil do delete(EXT.entity_body)
	EXT.body_map = nil
	EXT.entity_body = nil
	EXT.ui = {}
	EXT.built = false

	Core.engine_sdk_bind_registry(nil)
	Core.service_registry_destroy(&TEST_REGISTRY)
	if TEST_PHYSICS_SERVICE != nil {
		free(TEST_PHYSICS_SERVICE, context.allocator)
		TEST_PHYSICS_SERVICE = nil
	}
	Physics.physics_world_shutdown()

	for i in 0 ..< TEST_ENTITY_MAX {
		ent := &state.entities[i]
		if ent.shapes != nil do delete(ent.shapes)
		if ent.points != nil do delete(ent.points)
		ent^ = {}
	}
	if state.commands != nil do delete(state.commands)
	state^ = {}
	EXT = {}
}

@(private = "file")
test_box_shape :: proc(half_x, half_y, half_z: f32) -> Core.Map_DB_Physics_Shape {
	shape := physics_authoring_default_shape(.Box)
	shape.params[0] = half_x
	shape.params[1] = half_y
	shape.params[2] = half_z
	return shape
}

// --- Tests -----------------------------------------------------------------

@(test)
test_physics_editor_overlay_budget_culling_and_hidden :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	ent := fake_entity_add(10, {0, 0, 0})
	shape := test_box_shape(1, 1, 1)
	fake_entity_set_physics(ent, 2, []Core.Map_DB_Physics_Shape{shape})

	// Authored build emits a box wireframe.
	buffer: [512]Core.Overlay_Line_Vertex
	builder := physics_overlay_builder_init(&buffer[0], len(buffer))
	EXT.overlay_flags = {.Shapes}
	EXT.overlay_enabled = true
	physics_overlay_build_authored(&builder, 10, true, 0)
	testing.expect(t, builder.count > 0, "authored box emits overlay vertices")
	testing.expect_value(t, builder.count % 2, 0)
	testing.expect(t, !builder.overflow)

	// Vertex budget caps the stream.
	small: [4]Core.Overlay_Line_Vertex
	small_builder := physics_overlay_builder_init(&small[0], len(small))
	physics_overlay_build_authored(&small_builder, 10, true, 0)
	testing.expect(t, small_builder.overflow, "budget overflow is reported")
	testing.expect(t, small_builder.count <= len(small), "count stays within the budget")

	// Distance culling skips entities beyond the camera range.
	far_builder := physics_overlay_builder_init(&buffer[0], len(buffer))
	far_builder.has_cam = true
	far_builder.cam_pos = {1000, 0, 0}
	far_builder.max_distance_sq = 1
	physics_overlay_build_authored(&far_builder, 10, true, 0)
	testing.expect_value(t, far_builder.count, 0)

	// Hidden panel / viewport clears the layer and never publishes vertices.
	EXT.renderer = &TEST_STATE_VALUE.renderer
	EXT.widgets = nil
	EXT.panel = 0
	EXT.built = false
	EXT.preview_active = false
	physics_overlay_sync()
	testing.expect_value(t, TEST_STATE_VALUE.overlay_set_calls, 0)

	TEST_STATE_VALUE.viewport_active = false
	EXT.built = true
	physics_overlay_sync()
	testing.expect_value(t, TEST_STATE_VALUE.overlay_set_calls, 0)
	TEST_STATE_VALUE.viewport_active = true

	physics_overlay_sync()
	testing.expect_value(t, TEST_STATE_VALUE.overlay_set_calls, 1)
	testing.expect(t, TEST_STATE_VALUE.overlay_last_count > 0)
	testing.expect(t, EXT.overlay_active)

	EXT.built = false
	physics_overlay_sync()
	testing.expect_value(t, TEST_STATE_VALUE.overlay_set_calls, 1)
	testing.expect_value(t, TEST_STATE_VALUE.overlay_clear_calls, 1)
	testing.expect(t, !EXT.overlay_active)
}

@(test)
test_physics_editor_authoring_and_undo :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	ent := fake_entity_add(20, {2, 0, 0})
	testing.expect(t, physics_authoring_add_default_shape(20, .Box, "Add box collider"))
	testing.expect(t, ent.has_physics)
	testing.expect_value(t, ent.physics.body_type, u8(2))
	testing.expect_value(t, len(ent.shapes), 1)
	testing.expect_value(t, ent.shapes[0].type, u8(Core.Physics_Shape_Type.Box))
	testing.expect_value(t, len(TEST_STATE_VALUE.commands), 1)

	// Undo/redo the first box.
	cmd := TEST_STATE_VALUE.commands[0]
	testing.expect(t, cmd.revert(cmd.user))
	testing.expect(t, !ent.has_physics)
	testing.expect_value(t, len(ent.shapes), 0)
	testing.expect(t, cmd.apply(cmd.user))
	testing.expect(t, ent.has_physics)
	testing.expect_value(t, len(ent.shapes), 1)
	testing.expect_value(t, ent.shapes[0].type, u8(Core.Physics_Shape_Type.Box))

	// Add capsule and convex hull.
	testing.expect(t, physics_authoring_add_default_shape(20, .Capsule, "Add capsule"))
	testing.expect(t, physics_authoring_add_default_shape(20, .Convex, "Add convex"))
	testing.expect_value(t, len(ent.shapes), 3)
	testing.expect_value(t, len(ent.points), 4)
	testing.expect_value(t, ent.shapes[2].point_count, u32(4))

	// Undo/redo convex points.
	capsule_cmd := TEST_STATE_VALUE.commands[1]
	convex_cmd := TEST_STATE_VALUE.commands[2]
	testing.expect(t, convex_cmd.revert(convex_cmd.user))
	testing.expect_value(t, len(ent.shapes), 2)
	testing.expect_value(t, len(ent.points), 0)
	testing.expect(t, convex_cmd.apply(convex_cmd.user))
	testing.expect_value(t, len(ent.shapes), 3)
	testing.expect_value(t, len(ent.points), 4)

	// Edit a collider parameter and undo/redo it.
	edited := ent.shapes[0]
	edited.params[0] = 2.5
	testing.expect(t, physics_authoring_edit_shape(20, 0, edited, "Edit collider"))
	testing.expect_value(t, ent.shapes[0].params[0], f32(2.5))
	edit_cmd := TEST_STATE_VALUE.commands[len(TEST_STATE_VALUE.commands) - 1]
	testing.expect(t, edit_cmd.revert(edit_cmd.user))
	testing.expect_value(t, ent.shapes[0].params[0], f32(0.5))
	testing.expect(t, edit_cmd.apply(edit_cmd.user))
	testing.expect_value(t, ent.shapes[0].params[0], f32(2.5))

	// Remove a collider and undo/redo.
	testing.expect(t, physics_authoring_remove_shape(20, 1, "Remove collider"))
	testing.expect_value(t, len(ent.shapes), 2)
	remove_cmd := TEST_STATE_VALUE.commands[len(TEST_STATE_VALUE.commands) - 1]
	testing.expect(t, remove_cmd.revert(remove_cmd.user))
	testing.expect_value(t, len(ent.shapes), 3)
	testing.expect(t, remove_cmd.apply(remove_cmd.user))
	testing.expect_value(t, len(ent.shapes), 2)

	// Remove the whole physics record via the sidecar and undo/redo.
	testing.expect(t, physics_authoring_remove_physics(20, "Remove physics"))
	testing.expect(t, !ent.has_physics)
	testing.expect(t, TEST_STATE_VALUE.remove_calls >= 1)
	remove_physics_cmd := TEST_STATE_VALUE.commands[len(TEST_STATE_VALUE.commands) - 1]
	testing.expect(t, remove_physics_cmd.revert(remove_physics_cmd.user))
	testing.expect(t, ent.has_physics)
	testing.expect_value(t, len(ent.shapes), 2)
	testing.expect(t, remove_physics_cmd.apply(remove_physics_cmd.user))
	testing.expect(t, !ent.has_physics)

	// Add body (no collider) and undo/redo.
	testing.expect(t, physics_authoring_add_body(20, .Kinematic, "Add body"))
	testing.expect(t, ent.has_physics)
	testing.expect_value(t, ent.physics.body_type, u8(1))
	add_body_cmd := TEST_STATE_VALUE.commands[len(TEST_STATE_VALUE.commands) - 1]
	testing.expect(t, add_body_cmd.revert(add_body_cmd.user))
	testing.expect(t, !ent.has_physics)
	testing.expect(t, add_body_cmd.apply(add_body_cmd.user))
	testing.expect(t, ent.has_physics)

	_ = capsule_cmd
}

@(test)
test_physics_editor_preview_pick_reset_and_exit :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	dynamic_ent := fake_entity_add(10, {0, 5, 0})
	dynamic_shape := test_box_shape(0.5, 0.5, 0.5)
	fake_entity_set_physics(dynamic_ent, 2, []Core.Map_DB_Physics_Shape{dynamic_shape})

	ground_ent := fake_entity_add(11, {0, -0.5, 0})
	ground_shape := test_box_shape(5, 0.5, 5)
	fake_entity_set_physics(ground_ent, 0, []Core.Map_DB_Physics_Shape{ground_shape})

	testing.expect(t, physics_editor_preview_enter())
	stats: Core.Physics_World_Stats
	Core.engine_physics_world_stats(&stats)
	testing.expect_value(t, stats.body_count, u32(2))
	testing.expect_value(t, stats.shape_count, u32(2))

	handle, found := EXT.entity_body[10]
	testing.expect(t, found)
	initial, _, initial_ok := Core.engine_physics_body_get_transform(handle)
	testing.expect(t, initial_ok)
	testing.expect(t, abs(initial.y - 5.0) < 0.01)

	for _ in 0 ..< 8 do physics_editor_preview_step_once()
	moved, _, moved_ok := Core.engine_physics_body_get_transform(handle)
	testing.expect(t, moved_ok)
	testing.expect(t, moved.y < initial.y - 0.01, "dynamic preview body falls under gravity")

	hit_entity: u32
	testing.expect(
		t,
		physics_editor_pick_entity(nil, {0, 10, 0}, {0, -1, 0}, 0, &hit_entity),
		"pick ray hits preview body",
	)
	testing.expect_value(t, hit_entity, u32(10))

	// Reset rebuilds bodies from authored data; old handles are stale.
	testing.expect(t, physics_editor_preview_reset())
	_, _, stale_ok := Core.engine_physics_body_get_transform(handle)
	testing.expect(t, !stale_ok, "preview reset leaves no live old handles")
	new_handle, new_found := EXT.entity_body[10]
	testing.expect(t, new_found)
	testing.expect(t, new_handle != Core.PHYSICS_BODY_HANDLE_INVALID)
	restored, _, restored_ok := Core.engine_physics_body_get_transform(new_handle)
	testing.expect(t, restored_ok)
	testing.expect(t, abs(restored.y - 5.0) < 0.01)

	// Live edit refreshes the preview world and updates shape counts.
	testing.expect(t, physics_authoring_add_default_shape(10, .Sphere, "Add sphere"))
	physics_editor_preview_refresh_after_edit()
	_, _, stale_edit_ok := Core.engine_physics_body_get_transform(new_handle)
	testing.expect(t, !stale_edit_ok)
	Core.engine_physics_world_stats(&stats)
	testing.expect_value(t, stats.body_count, u32(2))
	testing.expect_value(t, stats.shape_count, u32(3))

	final_handle, final_found := EXT.entity_body[10]
	testing.expect(t, final_found)
	physics_editor_preview_exit()
	Core.engine_physics_world_stats(&stats)
	testing.expect_value(t, stats.body_count, u32(0))
	testing.expect_value(t, len(EXT.entity_body), 0)
	testing.expect(t, !EXT.preview_active)
	_, _, exited_ok := Core.engine_physics_body_get_transform(final_handle)
	testing.expect(t, !exited_ok, "preview exit leaves no stale handles")
}

@(test)
test_physics_editor_bake_collision_conversion :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)

	source_points := [4][3]f32 {
		{-1, -1, -1},
		{1, -1, -1},
		{1, 1, 1},
		{-1, 1, 1},
	}
	scale, bias := formats.collision_quantize_bounds(source_points[:])
	quantized: [4][3]i16
	for point, i in source_points {
		quantized[i] = formats.collision_quantize_point(scale, bias, point)
	}
	header := formats.BMESH_Simple_Collision_Header {
		shape_count = 4,
		point_count = 4,
		flags       = formats.BMESH_COLLISION_FLAG_QUANTIZED_I16,
		point_scale = scale,
		point_bias  = bias,
	}
	bshapes: [4]formats.BMESH_Collision_Shape
	bshapes[0] = formats.BMESH_Collision_Shape {
		type           = formats.COLLISION_SHAPE_SPHERE,
		local_position = {1, 2, 3},
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {0.5, 0, 0, 0, 0, 0, 0, 0},
	}
	bshapes[1] = formats.BMESH_Collision_Shape {
		type           = formats.COLLISION_SHAPE_BOX,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {1, 2, 3, 0, 0, 0, 0, 0},
	}
	bshapes[2] = formats.BMESH_Collision_Shape {
		type           = formats.COLLISION_SHAPE_CAPSULE,
		local_position = {0, 1, 0},
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {0.25, 0.5, 0, 0, 0, 0, 0, 0},
	}
	bshapes[3] = formats.BMESH_Collision_Shape {
		type           = formats.COLLISION_SHAPE_CONVEX,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		point_offset   = 0,
		point_count    = 4,
	}

	view: formats.Bmesh_View
	view.has_collision = true
	view.collision_header = header
	view.collision_shapes = bshapes[:]
	view.collision_points = quantized[:]

	shapes := make([dynamic]Core.Map_DB_Physics_Shape, 0, 4, context.allocator)
	defer delete(shapes)
	points := make([dynamic][3]f32, 0, 4, context.allocator)
	defer delete(points)

	count := physics_bake_append_bmesh_collision(&view, &shapes, &points, context.allocator)
	testing.expect_value(t, count, 4)
	testing.expect_value(t, len(shapes), 4)
	testing.expect_value(t, len(points), 4)

	testing.expect_value(t, shapes[0].type, formats.COLLISION_SHAPE_SPHERE)
	testing.expect_value(t, shapes[0].local_position, [3]f32{1, 2, 3})
	testing.expect_value(t, shapes[0].params[0], f32(0.5))
	testing.expect_value(t, shapes[1].type, formats.COLLISION_SHAPE_BOX)
	testing.expect_value(t, shapes[1].params[0], f32(1))
	testing.expect_value(t, shapes[1].params[1], f32(2))
	testing.expect_value(t, shapes[1].params[2], f32(3))
	testing.expect_value(t, shapes[2].type, formats.COLLISION_SHAPE_CAPSULE)
	testing.expect_value(t, shapes[2].params[0], f32(0.25))
	testing.expect_value(t, shapes[2].params[1], f32(0.75))
	testing.expect_value(t, shapes[3].type, formats.COLLISION_SHAPE_CONVEX)
	testing.expect_value(t, shapes[3].point_count, u32(4))

	for i in 0 ..< 4 {
		for axis in 0 ..< 3 {
			err := points[i][axis] - source_points[i][axis]
			if err < 0 do err = -err
			testing.expect(t, err < 1e-3, "baked convex point matches source")
		}
	}

	// Empty/invalid collision emits nothing.
	empty: formats.Bmesh_View
	empty_count := physics_bake_append_bmesh_collision(&empty, &shapes, &points, context.allocator)
	testing.expect_value(t, empty_count, 0)
}
