// Engine/src/Core/sdk_physics.odin
package Core

import mth "BF_Math"

//* PHYSICS
//
// BF_Box3D_Physics registers a service vtable under PHYSICS_SERVICE_NAME. Core
// mirrors that vtable (Physics_Service_ABI) because it cannot import the module.
// The host calls the engine_physics_* wrappers; a missing module is reported as
// Physics_Service_Error.Service_Missing instead of crashing.

PHYSICS_SERVICE_NAME :: "BF_Box3D_Physics.World"

Physics_Service_Error :: enum i32 {
	None             = 0,
	Service_Missing  = 1,
	Not_Initialized  = 2,
	Invalid_Argument = 3,
	Create_Failed    = 4,
}

Physics_Service_Result :: struct {
	error:   Physics_Service_Error,
	message: string,
}

// Physics_Heightfield_Handle identifies a static terrain height-field owned by
// the physics module. The value is stable across a rebuild.
Physics_Heightfield_Handle :: distinct u32
PHYSICS_HEIGHTFIELD_HANDLE_INVALID :: Physics_Heightfield_Handle(0)

// Physics_Body_Handle identifies a rigid body owned by the physics module. It is
// the Box3D body id encoded as a u64, so it survives crossing the module ABI.
Physics_Body_Handle :: distinct u64
PHYSICS_BODY_HANDLE_INVALID :: Physics_Body_Handle(0)

// Physics_Snapshot_Handle identifies a module-owned rewind snapshot of the
// physics world. Restore then destroy it; handles are invalid after destroy.
Physics_Snapshot_Handle :: distinct u64
PHYSICS_SNAPSHOT_HANDLE_INVALID :: Physics_Snapshot_Handle(0)

PHYSICS_DEFAULT_CATEGORY_BITS :: u64(1)
PHYSICS_DEFAULT_MASK_BITS :: u64(0xFFFFFFFFFFFFFFFF)

Physics_Body_Type :: enum u32 {
	Static    = 0,
	Kinematic = 1,
	Dynamic   = 2,
}

Physics_Shape_Type :: enum u32 {
	Sphere  = 0,
	Capsule = 1,
	Box     = 2,
}

Physics_Collision_Filter :: struct {
	category_bits: u64,
	mask_bits:     u64,
	group_index:   i32,
}

// Physics_Shape_Desc describes one shape attached to a body. `local_position`
// and `local_rotation` are body-local. Capsule `half_height` is the total half
// height (hemisphere radius included).
Physics_Shape_Desc :: struct {
	type:           Physics_Shape_Type,
	local_position: mth.Vec3,
	local_rotation: quaternion128,
	radius:         f32,
	half_height:    f32,
	half_extents:   mth.Vec3,
	friction:       f32,
	restitution:    f32,
	density:        f32,
	filter:         Physics_Collision_Filter,
	use_filter:     bool,
	is_sensor:      bool,
}

Physics_Motion_Lock :: enum u8 {
	Linear_X,
	Linear_Y,
	Linear_Z,
	Angular_X,
	Angular_Y,
	Angular_Z,
}
Physics_Motion_Locks :: bit_set[Physics_Motion_Lock; u8]

// Physics_Body_Desc is the generic body creation request. `entity` optionally
// associates the body with an ECS entity. A zero `gravity_scale` uses 1.0.
Physics_Body_Desc :: struct {
	entity:           Entity_Handle,
	body_type:        Physics_Body_Type,
	position:         mth.Vec3,
	rotation:         quaternion128,
	shapes:           [^]Physics_Shape_Desc,
	shape_count:      u32,
	linear_velocity:  mth.Vec3,
	angular_velocity: mth.Vec3,
	linear_damping:   f32,
	angular_damping:  f32,
	gravity_scale:    f32,
	motion_locks:     Physics_Motion_Locks,
	user_data:        rawptr,
}

// Physics_Move_Result is the resolved state after a swept capsule slide.
Physics_Move_Result :: struct {
	position:      mth.Vec3,
	velocity:      mth.Vec3,
	grounded:      bool,
	ground_normal: mth.Vec3,
	wall_normal:   mth.Vec3,
	hit_count:     u32,
	error:         Physics_Service_Error,
}

Physics_Ray_Hit :: struct {
	hit:      bool,
	point:    mth.Vec3,
	normal:   mth.Vec3,
	fraction: f32,
	entity:   Entity_Handle,
}

// Physics_Service_ABI mirrors BF_Box3D_Physics's Physics_Service. Field order,
// types and sizes must stay in lockstep (the module asserts the layout).
Physics_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	world_step: proc(time_step: f32, sub_steps: i32),

	// heights is (cells+1)^2 row-major absolute world Y samples; it is copied
	// before the height-field data is built, so the caller keeps ownership.
	heightfield_create: proc(
		origin: [3]f32,
		cell_size: f32,
		cells: u32,
		heights: [^]f32,
	) -> (Physics_Heightfield_Handle, Physics_Service_Result),

	// heightfield_create_base_delta sums the static bake and deformation layer so
	// physics sees `base + deltas`, matching terrain.heights.
	heightfield_create_base_delta: proc(
		origin: [3]f32,
		cell_size: f32,
		cells: u32,
		base: [^]f32,
		deltas: [^]f32,
	) -> (Physics_Heightfield_Handle, Physics_Service_Result),

	// heightfield_rebuild replaces the immutable Box3D field's heights in place and
	// keeps the same handle (used when a terrain revision moves the surface).
	heightfield_rebuild: proc(
		handle: Physics_Heightfield_Handle,
		heights: [^]f32,
	) -> Physics_Service_Result,

	heightfield_destroy: proc(handle: Physics_Heightfield_Handle) -> Physics_Service_Result,
	heightfield_raycast: proc(
		handle: Physics_Heightfield_Handle,
		origin: [3]f32,
		translation: [3]f32,
	) -> (hit_y: f32, hit: bool),

	// Bounds source and rigid-body entry points. These mirror the module's
	// physics_box_aabb / physics_sphere_aabb / physics_box_body_create /
	// physics_body_destroy / physics_body_aabb. Appended so older offsets stay
	// valid.
	box_aabb: proc(
		position: mth.Vec3,
		rotation: quaternion128,
		half_extents: mth.Vec3,
	) -> mth.AABB,
	sphere_aabb: proc(center: mth.Vec3, radius: f32) -> mth.AABB,
	box_body_create: proc(
		position: mth.Vec3,
		rotation: quaternion128,
		half_extents: mth.Vec3,
		is_dynamic: bool,
	) -> Physics_Body_Handle,
	body_destroy: proc(handle: Physics_Body_Handle) -> Physics_Service_Result,
	body_aabb: proc(handle: Physics_Body_Handle) -> (aabb: mth.AABB, ok: bool),

	// Deterministic fixed tick and rewind entry points. Appended so older
	// offsets stay valid.
	world_step_fixed: proc(time_step: f32, sub_steps: i32) -> u64,
	world_tick: proc() -> u64,
	body_get_transform: proc(
		handle: Physics_Body_Handle,
	) -> (position: mth.Vec3, rotation: quaternion128, ok: bool),
	body_set_transform: proc(
		handle: Physics_Body_Handle,
		position: mth.Vec3,
		rotation: quaternion128,
	) -> Physics_Service_Result,
world_snapshot_capture: proc() -> (Physics_Snapshot_Handle, Physics_Service_Result),
world_snapshot_restore: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result,
world_snapshot_destroy: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result,

// Generic body/shape creation, entity association, move_and_slide and world
// raycast. Appended so older offsets stay valid.
body_create: proc(desc: Physics_Body_Desc) -> Physics_Body_Handle,
body_get_velocity: proc(handle: Physics_Body_Handle) -> mth.Vec3,
body_set_velocity: proc(handle: Physics_Body_Handle, velocity: mth.Vec3) -> Physics_Service_Result,
body_get_entity: proc(handle: Physics_Body_Handle) -> Entity_Handle,
body_set_entity: proc(handle: Physics_Body_Handle, entity: Entity_Handle) -> Physics_Service_Result,
move_and_slide: proc(
	handle: Physics_Body_Handle,
	motion: mth.Vec3,
	dt: f32,
	filter: Physics_Collision_Filter,
) -> Physics_Move_Result,
world_raycast: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	filter: Physics_Collision_Filter,
) -> Physics_Ray_Hit,
}

@(private)
physics_service :: proc() -> ^Physics_Service_ABI {
	return service_abi(PHYSICS_SERVICE_NAME, Physics_Service_ABI)
}

// engine_physics_world_step advances the Box3D world. A no-op when the module is
// not loaded, so gameplay systems can call it unconditionally.
engine_physics_world_step :: proc(time_step: f32, sub_steps: i32 = 4) {
	svc := physics_service()
	if svc == nil || svc.world_step == nil do return
	svc.world_step(time_step, sub_steps)
}

engine_physics_heightfield_create :: proc(
	origin: [3]f32,
	cell_size: f32,
	cells: u32,
	heights: [^]f32,
) -> (Physics_Heightfield_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.heightfield_create == nil {
		return PHYSICS_HEIGHTFIELD_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	return svc.heightfield_create(origin, cell_size, cells, heights)
}

engine_physics_heightfield_create_base_delta :: proc(
	origin: [3]f32,
	cell_size: f32,
	cells: u32,
	base: [^]f32,
	deltas: [^]f32,
) -> (Physics_Heightfield_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.heightfield_create_base_delta == nil {
		return PHYSICS_HEIGHTFIELD_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	return svc.heightfield_create_base_delta(origin, cell_size, cells, base, deltas)
}

engine_physics_heightfield_rebuild :: proc(
	handle: Physics_Heightfield_Handle,
	heights: [^]f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.heightfield_rebuild == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.heightfield_rebuild(handle, heights)
}

engine_physics_heightfield_destroy :: proc(handle: Physics_Heightfield_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.heightfield_destroy == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.heightfield_destroy(handle)
}

engine_physics_heightfield_raycast :: proc(
	handle: Physics_Heightfield_Handle,
	origin: [3]f32,
	translation: [3]f32,
) -> (hit_y: f32, hit: bool) {
	svc := physics_service()
	if svc == nil || svc.heightfield_raycast == nil do return 0, false
	return svc.heightfield_raycast(handle, origin, translation)
}

// engine_physics_box_aabb returns the AABB Box3D computes for a rotated box.
engine_physics_box_aabb :: proc(
	position: mth.Vec3,
	rotation: quaternion128,
	half_extents: mth.Vec3,
) -> mth.AABB {
	svc := physics_service()
	if svc == nil || svc.box_aabb == nil do return {}
	return svc.box_aabb(position, rotation, half_extents)
}

engine_physics_sphere_aabb :: proc(center: mth.Vec3, radius: f32) -> mth.AABB {
	svc := physics_service()
	if svc == nil || svc.sphere_aabb == nil do return {}
	return svc.sphere_aabb(center, radius)
}

// engine_physics_box_body_create creates a static or dynamic box body and returns
// its stable handle, or PHYSICS_BODY_HANDLE_INVALID when the module is missing.
engine_physics_box_body_create :: proc(
	position: mth.Vec3,
	rotation: quaternion128,
	half_extents: mth.Vec3,
	is_dynamic: bool,
) -> Physics_Body_Handle {
	svc := physics_service()
	if svc == nil || svc.box_body_create == nil do return PHYSICS_BODY_HANDLE_INVALID
	return svc.box_body_create(position, rotation, half_extents, is_dynamic)
}

engine_physics_body_destroy :: proc(handle: Physics_Body_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_destroy == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.body_destroy(handle)
}

engine_physics_body_aabb :: proc(handle: Physics_Body_Handle) -> (aabb: mth.AABB, ok: bool) {
	svc := physics_service()
	if svc == nil || svc.body_aabb == nil do return {}, false
	return svc.body_aabb(handle)
}

// engine_physics_world_step_fixed steps the deterministic fixed-tick physics
// world and returns its tick counter.
engine_physics_world_step_fixed :: proc(time_step: f32, sub_steps: i32 = 4) -> u64 {
	svc := physics_service()
	if svc == nil || svc.world_step_fixed == nil do return 0
	return svc.world_step_fixed(time_step, sub_steps)
}

engine_physics_world_tick :: proc() -> u64 {
	svc := physics_service()
	if svc == nil || svc.world_tick == nil do return 0
	return svc.world_tick()
}

engine_physics_body_get_transform :: proc(
	handle: Physics_Body_Handle,
) -> (position: mth.Vec3, rotation: quaternion128, ok: bool) {
	svc := physics_service()
	if svc == nil || svc.body_get_transform == nil do return {}, {}, false
	return svc.body_get_transform(handle)
}

engine_physics_body_set_transform :: proc(
	handle: Physics_Body_Handle,
	position: mth.Vec3,
	rotation: quaternion128,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_transform == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_set_transform(handle, position, rotation)
}

engine_physics_world_snapshot_capture :: proc() -> (Physics_Snapshot_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.world_snapshot_capture == nil {
		return PHYSICS_SNAPSHOT_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
		}
	}
	return svc.world_snapshot_capture()
}

engine_physics_world_snapshot_restore :: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.world_snapshot_restore == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.world_snapshot_restore(handle)
}

engine_physics_world_snapshot_destroy :: proc(handle: Physics_Snapshot_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.world_snapshot_destroy == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.world_snapshot_destroy(handle)
}

engine_physics_body_create :: proc(desc: Physics_Body_Desc) -> Physics_Body_Handle {
	svc := physics_service()
	if svc == nil || svc.body_create == nil do return PHYSICS_BODY_HANDLE_INVALID
	return svc.body_create(desc)
}

engine_physics_body_get_velocity :: proc(handle: Physics_Body_Handle) -> mth.Vec3 {
	svc := physics_service()
	if svc == nil || svc.body_get_velocity == nil do return {}
	return svc.body_get_velocity(handle)
}

engine_physics_body_set_velocity :: proc(
	handle: Physics_Body_Handle,
	velocity: mth.Vec3,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_velocity == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.body_set_velocity(handle, velocity)
}

engine_physics_body_get_entity :: proc(handle: Physics_Body_Handle) -> Entity_Handle {
	svc := physics_service()
	if svc == nil || svc.body_get_entity == nil do return ENTITY_HANDLE_INVALID
	return svc.body_get_entity(handle)
}

engine_physics_body_set_entity :: proc(
	handle: Physics_Body_Handle,
	entity: Entity_Handle,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_entity == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.body_set_entity(handle, entity)
}

// engine_physics_move_and_slide sweeps a capsule body through the world and
// slides along collisions. `motion` is the desired displacement for this step.
engine_physics_move_and_slide :: proc(
	handle: Physics_Body_Handle,
	motion: mth.Vec3,
	dt: f32,
	filter: Physics_Collision_Filter = {},
) -> Physics_Move_Result {
	svc := physics_service()
	if svc == nil || svc.move_and_slide == nil {
		result := Physics_Move_Result{error = .Service_Missing}
		if pos, _, ok := engine_physics_body_get_transform(handle); ok do result.position = pos
		return result
	}
	return svc.move_and_slide(handle, motion, dt, filter)
}

// engine_physics_raycast casts a world ray through generic physics shapes.
engine_physics_raycast :: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	filter: Physics_Collision_Filter = {},
) -> Physics_Ray_Hit {
	svc := physics_service()
	if svc == nil || svc.world_raycast == nil do return {}
	return svc.world_raycast(origin, translation, filter)
}


