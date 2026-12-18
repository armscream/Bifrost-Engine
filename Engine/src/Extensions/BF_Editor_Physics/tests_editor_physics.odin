package BF_Editor_Physics

import "base:runtime"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "core:sync"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"
import Physics "../../Modules/BF_Box3D_Physics"

@(private)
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
	physics_asset_source: string,
	physics_asset_hash:   u64,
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

	constraints: [dynamic]Core.Map_DB_Physics_Constraint,
	sidecar_set_asset_calls: int,
	sidecar_last_asset_entity: u32,
	sidecar_last_asset_source: string,
	sidecar_last_asset_hash: u64,
	sidecar_last_constraint_calls: int,

	renderer: Core.Renderer_Service_ABI,
	mapdb:    Core.Map_DB_Service_ABI,
	sidecar:  Core.Map_DB_Physics_Service_ABI,
	ep:       CoreEditor.Editor_Extension_Point,
}

@(private)
TEST_STATE_VALUE: TEST_STATE

@(private)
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

@(private)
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

@(private)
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
	if len(ent.physics_asset_source) > 0 {
		out.has_physics_asset = true
		out.physics_asset_source = cast([^]u8)raw_data(ent.physics_asset_source)
		out.physics_asset_source_length = u32(len(ent.physics_asset_source))
		out.physics_asset_skeleton_hash = ent.physics_asset_hash
	}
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
	return u32(len(TEST_STATE_VALUE.constraints))
}

@(private = "file")
fake_sidecar_constraint_at :: proc(
	index: u32,
	out: ^Core.Map_DB_Physics_Constraint,
) -> Core.Map_DB_Service_Result {
	if int(index) >= len(TEST_STATE_VALUE.constraints) do return {error = .Not_Found}
	out^ = TEST_STATE_VALUE.constraints[index]
	return {}
}

@(private = "file")
fake_sidecar_constraint_add :: proc(
	constraint: Core.Map_DB_Physics_Constraint,
) -> (Core.Map_DB_Service_Result, u32) {
	TEST_STATE_VALUE.sidecar_last_constraint_calls += 1
	append(&TEST_STATE_VALUE.constraints, constraint)
	return {}, u32(len(TEST_STATE_VALUE.constraints) - 1)
}

@(private = "file")
fake_sidecar_constraint_set :: proc(
	index: u32,
	constraint: Core.Map_DB_Physics_Constraint,
) -> Core.Map_DB_Service_Result {
	TEST_STATE_VALUE.sidecar_last_constraint_calls += 1
	if int(index) >= len(TEST_STATE_VALUE.constraints) do return {error = .Not_Found}
	TEST_STATE_VALUE.constraints[index] = constraint
	return {}
}

@(private = "file")
fake_sidecar_constraint_remove :: proc(index: u32) -> Core.Map_DB_Service_Result {
	TEST_STATE_VALUE.sidecar_last_constraint_calls += 1
	if int(index) >= len(TEST_STATE_VALUE.constraints) do return {error = .Not_Found}
	ordered_remove(&TEST_STATE_VALUE.constraints, int(index))
	return {}
}

@(private = "file")
fake_sidecar_set_entity_physics_asset :: proc(
	entity_index: u32,
	source: string,
	skeleton_hash: u64,
) -> Core.Map_DB_Service_Result {
	ent := fake_entity_find(entity_index)
	if ent == nil do return {error = .Not_Found}
	TEST_STATE_VALUE.sidecar_set_asset_calls += 1
	TEST_STATE_VALUE.sidecar_last_asset_entity = entity_index
	TEST_STATE_VALUE.sidecar_last_asset_source = source
	TEST_STATE_VALUE.sidecar_last_asset_hash = skeleton_hash
	ent.physics_asset_source = source
	ent.physics_asset_hash = skeleton_hash
	return {}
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

@(private)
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
	if state.constraints != nil do delete(state.constraints)
	state^ = {}
	state.commands = make([dynamic]CoreEditor.Editor_External_Command, 0, 8, context.allocator)
	state.constraints = make([dynamic]Core.Map_DB_Physics_Constraint, 0, 8, context.allocator)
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
		remove_entity_physics     = fake_sidecar_remove_physics,
		physics_constraint_count  = fake_sidecar_constraint_count,
		physics_constraint_at     = fake_sidecar_constraint_at,
		physics_constraint_add    = fake_sidecar_constraint_add,
		physics_constraint_set    = fake_sidecar_constraint_set,
		physics_constraint_remove = fake_sidecar_constraint_remove,
		set_entity_physics_asset   = fake_sidecar_set_entity_physics_asset,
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

@(private)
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
	physics_replay_deactivate()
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
	if state.constraints != nil do delete(state.constraints)
	state^ = {}
	EXT = {}
}

@(private)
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


// --- Stage 5 physics asset and constraint tests ----------------------------

@(private = "file")
test_add_string :: proc(buf: ^[dynamic]u8, text: string) -> u32 {
	offset := u32(len(buf))
	append(buf, ..transmute([]u8)text)
	append(buf, 0)
	return offset
}

@(private = "file")
test_write_skel :: proc(path: string, skeleton_id: u64) -> bool {
	strings: [dynamic]u8
	defer delete(strings)
	append(&strings, 0)
	name_off := test_add_string(&strings, "Hero")
	root_off := test_add_string(&strings, "root")
	spine_off := test_add_string(&strings, "spine")
	hand_l_off := test_add_string(&strings, "hand_l")
	hand_r_off := test_add_string(&strings, "hand_r")
	head_off := test_add_string(&strings, "head")

	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	mats := [5]mth.Mat4 {
		mth.mat4_from_trs({0, 0, 0}, identity, {1, 1, 1}),
		mth.mat4_from_trs({0, 1, 0}, identity, {1, 1, 1}),
		mth.mat4_from_trs({-0.5, 0.5, 0}, identity, {1, 1, 1}),
		mth.mat4_from_trs({0.5, 0.5, 0}, identity, {1, 1, 1}),
		mth.mat4_from_trs({0, 0.5, 0}, identity, {1, 1, 1}),
	}
	locals: [5]formats.BSK_Transform
	inverse: [5]formats.BSK_Mat4
	for mat, i in mats {
		p, r, s := mth.mat4_decompose_trs(mat)
		locals[i] = formats.BSK_Transform {
			position = {p.x, p.y, p.z},
			rotation = {r.x, r.y, r.z, r.w},
			scale    = {s.x, s.y, s.z},
		}
		inverse[i] = formats.BSK_Mat4{m = {
			1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1,
		}}
	}
	joints := [5]formats.BSK_Joint {
		{parent = formats.BSK_JOINT_ROOT},
		{parent = 0},
		{parent = 1},
		{parent = 1},
		{parent = 1},
	}
	names := [5]u32{root_off, spine_off, hand_l_off, hand_r_off, head_off}
	header := formats.BSK_Header {
		skeleton_id = skeleton_id,
		name_offset = name_off,
		joint_count = 5,
		flags       = formats.BSK_FLAG_LITTLE_ENDIAN,
	}
	sections := []formats.Container_Section_Data {
		{id = formats.BSK_SECTION_STRINGS, data = strings[:]},
		{id = formats.BSK_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = formats.BSK_SECTION_JOINTS, data = mem.slice_to_bytes(joints[:])},
		{id = formats.BSK_SECTION_LOCAL, data = mem.slice_to_bytes(locals[:])},
		{id = formats.BSK_SECTION_INVERSE_BIND, data = mem.slice_to_bytes(inverse[:])},
		{id = formats.BSK_SECTION_JOINT_NAMES, data = mem.slice_to_bytes(names[:])},
	}
	return formats.container_write_file(
		path, formats.BSK_MAGIC, formats.BSK_VERSION, formats.BSK_FLAG_LITTLE_ENDIAN, sections,
	)
}

@(private = "file")
test_write_model :: proc(path: string, skeleton_source: string) -> bool {
	strings: [dynamic]u8
	defer delete(strings)
	append(&strings, 0)
	model_off := test_add_string(&strings, "hero")
	skel_off := test_add_string(&strings, skeleton_source)
	header := formats.BMODEL_Header{model_count = 1, mesh_count = 0}
	models := [1]formats.BMODEL_Model {{name_offset = model_off, mesh_offset = 0, mesh_count = 0}}
	skeletons := [1]formats.BMODEL_Skeleton{{source_offset = skel_off}}
	sections := []formats.Container_Section_Data {
		{id = formats.BMODEL_SECTION_STRINGS, data = strings[:]},
		{id = formats.BMODEL_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = formats.BMODEL_SECTION_MODELS, data = mem.slice_to_bytes(models[:])},
		{id = formats.BMODEL_SECTION_SKELETONS, data = mem.slice_to_bytes(skeletons[:])},
	}
	return formats.container_write_file(
		path, formats.BMODEL_MAGIC, formats.BMODEL_VERSION, formats.BMODEL_FLAG_LITTLE_ENDIAN, sections,
	)
}

@(private = "file")
test_temp_asset_root :: proc(t: ^testing.T) -> (string, bool) {
	base, err := os.temp_directory(context.allocator)
	if err != nil {
		testing.fail(t)
		return "", false
	}
	root, join_err := filepath.join({base, "bf_editor_physics_asset"}, context.allocator)
	delete(base, context.allocator)
	if join_err != nil {
		testing.fail(t)
		return "", false
	}
	_ = os.make_directory_all(root)
	for sub in ([]string{"skeletons", "models", "physics"}) {
		if dir, dir_err := filepath.join({root, sub}, context.allocator); dir_err == nil {
			_ = os.make_directory_all(dir)
			delete(dir, context.allocator)
		}
	}
	return root, true
}

@(private = "file")
test_asset_path :: proc(root: string, rel: string) -> string {
	path, err := filepath.join({root, rel}, context.allocator)
	if err != nil do return ""
	return path
}

@(test)
test_physics_asset_generate_save_load_copy_opposite_hitbox :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	root, root_ok := test_temp_asset_root(t)
	if !root_ok do return
	EXT.asset_root = root
	defer {
		delete(EXT.asset_root, physics_editor_allocator())
		EXT.asset_root = ""
	}

	skel_path := test_asset_path(root, "skeletons/hero.bSK")
	defer delete(skel_path)
	testing.expect(t, test_write_skel(skel_path, 0xAAAB), "write skeleton")
	allocator := physics_editor_allocator()

	physics_asset_doc_init(&EXT.asset_doc, allocator)
	testing.expect(
		t,
		physics_asset_doc_generate_from_skeleton(&EXT.asset_doc, "skeletons/hero.bSK", allocator),
		"generate from skeleton",
	)
	testing.expect_value(t, len(EXT.asset_doc.bodies), 5)
	testing.expect_value(t, len(EXT.asset_doc.constraints), 4)
	testing.expect_value(t, EXT.asset_doc.skeleton_hash, u64(0xAAAB))
	testing.expect(t, len(EXT.asset_doc.shapes) > 5, "leaf bones get hitbox shapes")

	hitbox_count := 0
	for shape in EXT.asset_doc.shapes {
		if (shape.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0 do hitbox_count += 1
	}
	testing.expect(t, hitbox_count >= 3, "leaf bones are query-only hitboxes")

	c := &EXT.asset_doc.constraints[0]
	c.enable_limit = 1
	c.lower_limit = -0.25
	c.upper_limit = 1.1
	c.enable_motor = 1
	c.motor_speed = 3
	c.max_motor_force = 12
	c.enable_spring = 1
	c.spring_hertz = 5
	c.spring_damping_ratio = 0.7
	c.break_force = 250
	c.break_torque = 120
	testing.expect(
		t,
		physics_asset_doc_save_file(&EXT.asset_doc, "physics/hero.bphys", allocator),
		"save physics asset",
	)
	testing.expect(
		t,
		physics_asset_doc_load_file(&EXT.asset_doc, "physics/hero.bphys", allocator),
		"load physics asset",
	)
	testing.expect_value(t, EXT.asset_doc.skeleton_hash, u64(0xAAAB))
	testing.expect_value(t, len(EXT.asset_doc.bodies), 5)
	testing.expect_value(t, len(EXT.asset_doc.constraints), 4)
	testing.expect_value(t, EXT.asset_doc.constraints[0].lower_limit, f32(-0.25))
	testing.expect_value(t, EXT.asset_doc.constraints[0].upper_limit, f32(1.1))
	testing.expect_value(t, EXT.asset_doc.constraints[0].motor_speed, f32(3))
	testing.expect_value(t, EXT.asset_doc.constraints[0].max_motor_force, f32(12))
	testing.expect_value(t, EXT.asset_doc.constraints[0].spring_hertz, f32(5))
	testing.expect_value(t, EXT.asset_doc.constraints[0].spring_damping_ratio, f32(0.7))
	testing.expect_value(t, EXT.asset_doc.constraints[0].break_force, f32(250))
	testing.expect_value(t, EXT.asset_doc.constraints[0].break_torque, f32(120))

	shape_index := 0
	testing.expect(t, physics_asset_doc_set_shape_hitbox(&EXT.asset_doc, shape_index, true))
	testing.expect(t, (EXT.asset_doc.shapes[shape_index].flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0)
	testing.expect(t, physics_asset_doc_set_shape_hitbox(&EXT.asset_doc, shape_index, false))
	testing.expect(t, (EXT.asset_doc.shapes[shape_index].flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) == 0)

	hand_l, hand_r := -1, -1
	for body, i in EXT.asset_doc.bodies {
		if body.name == "hand_l" do hand_l = i
		if body.name == "hand_r" do hand_r = i
	}
	testing.expect(t, hand_l >= 0 && hand_r >= 0)
	if hand_l >= 0 && hand_r >= 0 {
		source_shapes := physics_asset_doc_body_shapes(&EXT.asset_doc, hand_l)
		testing.expect(t, len(source_shapes) > 0)
		if len(source_shapes) > 0 {
			source_shapes[0].local_position[0] = 0.25
		}
		testing.expect(t, physics_asset_doc_set_body_shapes(&EXT.asset_doc, hand_r, nil, allocator))
		testing.expect_value(t, len(physics_asset_doc_body_shapes(&EXT.asset_doc, hand_r)), 0)
		testing.expect(t, physics_asset_doc_copy_opposite(&EXT.asset_doc, hand_l, allocator))
		mirrored := physics_asset_doc_body_shapes(&EXT.asset_doc, hand_r)
		testing.expect_value(t, len(mirrored), len(source_shapes))
		if len(mirrored) > 0 do testing.expect(t, abs(mirrored[0].local_position[0] + 0.25) < 1e-5)
	}

	testing.expect(
		t,
		physics_asset_test_start(&EXT.asset_doc, "physics/hero.bphys", allocator),
		"test simulation starts",
	)
	testing.expect(t, EXT.asset_test_active)
	testing.expect(t, EXT.asset_rig != Core.PHYSICS_RIG_HANDLE_INVALID)
	physics_asset_test_stop()
	testing.expect(t, !EXT.asset_test_active)
	testing.expect_value(t, EXT.asset_rig, Core.PHYSICS_RIG_HANDLE_INVALID)

	physics_asset_doc_clear(&EXT.asset_doc, allocator)
	_ = os.remove(skel_path)
	physics_path := test_asset_path(root, "physics/hero.bphys")
	_ = os.remove(physics_path)
	delete(physics_path)
}

@(test)
test_physics_asset_assign_rejects_wrong_skeleton :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	root, root_ok := test_temp_asset_root(t)
	if !root_ok do return
	EXT.asset_root = root
	defer {
		delete(EXT.asset_root, physics_editor_allocator())
		EXT.asset_root = ""
	}
	allocator := physics_editor_allocator()
	skel_path := test_asset_path(root, "skeletons/hero.bSK")
	model_path := test_asset_path(root, "models/hero.bmodel")
	testing.expect(t, test_write_skel(skel_path, 0xAAAB))
	testing.expect(t, test_write_model(model_path, "skeletons/hero.bSK"))

	ent := fake_entity_add(30, {0, 0, 0})
	ent.model_source = "models/hero.bmodel"

	physics_asset_doc_init(&EXT.asset_doc, allocator)
	testing.expect(t, physics_asset_doc_generate_from_skeleton(&EXT.asset_doc, "skeletons/hero.bSK", allocator))
	testing.expect(t, physics_asset_doc_save_file(&EXT.asset_doc, "physics/hero.bphys", allocator))
	testing.expect(
		t,
		physics_asset_doc_assign_to_entity(&EXT.asset_doc, 30, "physics/hero.bphys", allocator),
		"matching skeleton binds",
	)
	testing.expect_value(t, TEST_STATE_VALUE.sidecar_set_asset_calls, 1)
	testing.expect_value(t, TEST_STATE_VALUE.sidecar_last_asset_entity, u32(30))
	testing.expect_value(t, TEST_STATE_VALUE.sidecar_last_asset_hash, u64(0xAAAB))
	testing.expect(t, ent.physics_asset_source == "physics/hero.bphys")
	testing.expect_value(t, ent.physics_asset_hash, u64(0xAAAB))

	EXT.asset_doc.skeleton_hash = 0xDEAD
	testing.expect(t, !physics_asset_doc_assign_to_entity(&EXT.asset_doc, 30, "physics/hero.bphys", allocator))
	testing.expect_value(t, TEST_STATE_VALUE.sidecar_set_asset_calls, 1)

	EXT.asset_doc.skeleton_hash = 0xAAAB
	testing.expect(t, physics_asset_doc_unassign_entity(30))
	testing.expect_value(t, TEST_STATE_VALUE.sidecar_set_asset_calls, 2)
	info: Core.Map_DB_Entity_Info
	testing.expect_value(t, Core.engine_mapdb_get_entity(30, &info).error, Core.Map_DB_Service_Error.None)
	testing.expect(t, !info.has_physics_asset)

	physics_asset_doc_clear(&EXT.asset_doc, allocator)
	_ = os.remove(skel_path)
	_ = os.remove(model_path)
	delete(skel_path)
	delete(model_path)
	physics_path := test_asset_path(root, "physics/hero.bphys")
	_ = os.remove(physics_path)
	delete(physics_path)
}

@(test)
test_physics_authoring_constraint_undo :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	_ = fake_entity_add(1, {0, 0, 0})
	_ = fake_entity_add(2, {0, 1, 0})
	c := physics_authoring_default_constraint(1, 2)
	c.lower_limit = -0.4
	c.upper_limit = 0.9
	testing.expect(t, physics_authoring_add_constraint(c, "Add constraint"))
	testing.expect_value(t, len(TEST_STATE_VALUE.constraints), 1)
	testing.expect_value(t, len(TEST_STATE_VALUE.commands), 1)

	edited := TEST_STATE_VALUE.constraints[0]
	edited.enable_motor = true
	edited.motor_speed = 2.5
	edited.max_motor_force = 20
	edited.enable_spring = true
	edited.spring_hertz = 4
	edited.spring_damping_ratio = 0.5
	edited.break_force = 200
	edited.break_torque = 80
	testing.expect(t, physics_authoring_edit_constraint(0, edited, "Edit constraint"))
	testing.expect_value(t, TEST_STATE_VALUE.constraints[0].motor_speed, f32(2.5))
	edit_cmd := TEST_STATE_VALUE.commands[len(TEST_STATE_VALUE.commands) - 1]
	testing.expect(t, edit_cmd.revert(edit_cmd.user))
	testing.expect_value(t, TEST_STATE_VALUE.constraints[0].motor_speed, f32(0))
	testing.expect(t, edit_cmd.apply(edit_cmd.user))
	testing.expect_value(t, TEST_STATE_VALUE.constraints[0].motor_speed, f32(2.5))
	testing.expect_value(t, TEST_STATE_VALUE.constraints[0].break_force, f32(200))

	testing.expect(t, physics_authoring_remove_constraint(0, "Remove constraint"))
	testing.expect_value(t, len(TEST_STATE_VALUE.constraints), 0)
	remove_cmd := TEST_STATE_VALUE.commands[len(TEST_STATE_VALUE.commands) - 1]
	testing.expect(t, remove_cmd.revert(remove_cmd.user))
	testing.expect_value(t, len(TEST_STATE_VALUE.constraints), 1)
	testing.expect_value(t, TEST_STATE_VALUE.constraints[0].upper_limit, f32(0.9))
	testing.expect(t, remove_cmd.apply(remove_cmd.user))
	testing.expect_value(t, len(TEST_STATE_VALUE.constraints), 0)
}

@(test)
test_physics_asset_edit_body_and_shape :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	allocator := physics_editor_allocator()
	physics_asset_doc_init(&EXT.asset_doc, allocator)
	defer physics_asset_doc_clear(&EXT.asset_doc, allocator)
	body_index := physics_asset_doc_add_body(&EXT.asset_doc, allocator)
	testing.expect_value(t, body_index, 0)
	testing.expect_value(t, len(EXT.asset_doc.shapes), 1)

	testing.expect(t, physics_asset_doc_edit_body(
		&EXT.asset_doc, body_index, formats.BPHYS_BODY_TYPE_KINEMATIC,
		12.5, 0.25, 0.2, 0.3,
	))
	body := EXT.asset_doc.bodies[body_index]
	testing.expect_value(t, body.body_type, formats.BPHYS_BODY_TYPE_KINEMATIC)
	testing.expect_value(t, body.mass, f32(12.5))
	testing.expect_value(t, body.gravity_scale, f32(0.25))
	testing.expect_value(t, body.linear_damping, f32(0.2))
	testing.expect_value(t, body.angular_damping, f32(0.3))
	testing.expect(t, !physics_asset_doc_edit_body(&EXT.asset_doc, body_index, 9, 1, 1, 0, 0))
	testing.expect(t, !physics_asset_doc_edit_body(&EXT.asset_doc, -1, 2, 1, 1, 0, 0))

	shape := EXT.asset_doc.shapes[0]
	shape.type = formats.BPHYS_SHAPE_BOX
	shape.local_position = {1, 2, 3}
	shape.local_rotation = {0, 0, 0, 1}
	shape.local_scale = {1, 1, 1}
	shape.params[0] = 0.5
	shape.params[1] = 0.75
	shape.params[2] = 1.25
	shape.surface = {0.8, 0.1, 0.02, 2}
	shape.flags |= formats.BPHYS_SHAPE_FLAG_QUERY_ONLY
	testing.expect(t, physics_asset_doc_edit_shape(&EXT.asset_doc, 0, shape))
	edited := EXT.asset_doc.shapes[0]
	testing.expect_value(t, edited.type, formats.BPHYS_SHAPE_BOX)
	testing.expect_value(t, edited.local_position, [3]f32{1, 2, 3})
	testing.expect_value(t, edited.params[2], f32(1.25))
	testing.expect_value(t, edited.surface[3], f32(2))
	testing.expect(t, (edited.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0)
	testing.expect(t, !physics_asset_doc_edit_shape(&EXT.asset_doc, 0, shapes_invalid_type()))
	testing.expect(t, !physics_asset_doc_edit_shape(&EXT.asset_doc, 99, shape))
}

@(private = "file")
shapes_invalid_type :: proc() -> formats.BPHYS_Shape {
	shape: formats.BPHYS_Shape
	shape.type = 42
	return shape
}

@(test)
test_physics_asset_ragdoll_preview_blend_animation_hitbox :: proc(t: ^testing.T) {
	sync.mutex_lock(&PHYSICS_EDITOR_TEST_LOCK)
	defer sync.mutex_unlock(&PHYSICS_EDITOR_TEST_LOCK)
	if !test_setup(t) do return
	defer test_teardown()

	root, root_ok := test_temp_asset_root(t)
	if !root_ok do return
	EXT.asset_root = root
	defer {
		delete(EXT.asset_root, physics_editor_allocator())
		EXT.asset_root = ""
	}
	allocator := physics_editor_allocator()
	skel_path := test_asset_path(root, "skeletons/hero.bSK")
	defer delete(skel_path)
	testing.expect(t, test_write_skel(skel_path, 0xAAAB), "write skeleton")

	physics_asset_doc_init(&EXT.asset_doc, allocator)
	testing.expect(
		t,
		physics_asset_doc_generate_from_skeleton(&EXT.asset_doc, "skeletons/hero.bSK", allocator),
	)
	testing.expect(
		t,
		physics_asset_doc_save_file(&EXT.asset_doc, "physics/hero.bphys", allocator),
		"save physics asset",
	)
	physics_path := test_asset_path(root, "physics/hero.bphys")
	defer {
		_ = os.remove(physics_path)
		delete(physics_path)
	}

	// Ragdoll preview: spawn, blend control, get-up and hitbox query.
	physics_asset_ragdoll_set_mode(.Ragdoll)
	EXT.asset_ragdoll_blend = 0.5
	EXT.asset_ragdoll_strength = 1.5
	EXT.asset_ragdoll_damping = 0.5
	EXT.asset_ragdoll_kinematic = false
	testing.expect(
		t,
		physics_asset_ragdoll_start(&EXT.asset_doc, "physics/hero.bphys", allocator),
		"ragdoll preview starts",
	)
	testing.expect(t, EXT.asset_ragdoll_active)
	ragdoll_handle := EXT.asset_ragdoll_handle
	testing.expect(t, ragdoll_handle != Core.PHYSICS_RAGDOLL_HANDLE_INVALID)
	info: Core.Physics_Ragdoll_Info
	testing.expect(t, Core.engine_physics_ragdoll_info(ragdoll_handle, &info))
	testing.expect_value(t, info.mode, Core.Physics_Ragdoll_Mode.Ragdoll)
	testing.expect_value(t, info.body_count, u32(5))
	testing.expect(t, info.hitbox_count >= 3, "leaf hitboxes spawned with the ragdoll")
	testing.expectf(t, abs(info.blend - 0.5) < 1e-4, "initial blend %v", info.blend)

	testing.expect(t, physics_asset_ragdoll_set_blend(0.75))
	_ = physics_asset_ragdoll_refresh_info()
	testing.expectf(t, abs(EXT.asset_ragdoll_info.target_blend - 0.75) < 1e-4,
		"blend control reaches runtime, got %v", EXT.asset_ragdoll_info.target_blend)
	testing.expect(t, physics_asset_ragdoll_get_up(0.2))

	bone: i32 = -1
	hit: Core.Physics_Ray_Hit
	testing.expect(t, physics_asset_ragdoll_hit_test({0, 4, 0}, {0, -4, 0}, &bone, &hit))
	testing.expect(t, bone >= 0, "hitbox hit resolves a bone index")
	testing.expect(t, EXT.asset_ragdoll_last_bone >= 0)
	testing.expect(t, !physics_asset_ragdoll_hit_test({100, 100, 100}, {1, 0, 0}, &bone, &hit))

	physics_asset_ragdoll_stop()
	testing.expect(t, !EXT.asset_ragdoll_active)
	testing.expect_value(t, EXT.asset_ragdoll_handle, Core.PHYSICS_RAGDOLL_HANDLE_INVALID)
	stats: Core.Physics_World_Stats
	Core.engine_physics_world_stats(&stats)
	testing.expect_value(t, stats.body_count, u32(0))

	// Physical animation preview: PD strength/damping and kinematic variant.
	physics_asset_ragdoll_set_mode(.Physical_Animation)
	EXT.asset_ragdoll_blend = 0.6
	EXT.asset_ragdoll_strength = 2.5
	EXT.asset_ragdoll_damping = 0.8
	EXT.asset_ragdoll_kinematic = true
	testing.expect(
		t,
		physics_asset_ragdoll_start(&EXT.asset_doc, "physics/hero.bphys", allocator),
		"physical animation preview starts",
	)
	ragdoll_handle = EXT.asset_ragdoll_handle
	testing.expect(t, Core.engine_physics_ragdoll_info(ragdoll_handle, &info))
	testing.expect_value(t, info.mode, Core.Physics_Ragdoll_Mode.Physical_Animation)
	testing.expect(t, info.kinematic, "kinematic target variant enabled")
	testing.expectf(t, abs(info.strength - 2.5) < 1e-4, "strength %v", info.strength)
	testing.expectf(t, abs(info.damping - 0.8) < 1e-4, "damping %v", info.damping)
	testing.expect(t, !physics_asset_ragdoll_sample_clip("clips/missing.banim", 0.1),
		"missing clip is rejected")
	for _ in 0 ..< 6 do Core.engine_physics_world_step(1.0 / 60.0, 1)
	testing.expect(t, physics_asset_ragdoll_refresh_info())

	physics_asset_ragdoll_stop()
	testing.expect_value(t, EXT.asset_ragdoll_handle, Core.PHYSICS_RAGDOLL_HANDLE_INVALID)
	physics_asset_doc_clear(&EXT.asset_doc, allocator)
	_ = os.remove(skel_path)
}
