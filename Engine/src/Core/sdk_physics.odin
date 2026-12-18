// Engine/src/Core/sdk_physics.odin
package Core

import "core:strings"
import mth "BF_Math"

//* PHYSICS
//
// BF_Box3D_Physics registers a service vtable under PHYSICS_SERVICE_NAME. Core
// mirrors that vtable (Physics_Service_ABI) because it cannot import the module.
// The host calls the engine_physics_* wrappers; a missing module is reported as
// Physics_Service_Error.Service_Missing instead of crashing.

PHYSICS_SERVICE_NAME    :: "BF_Box3D_Physics.World"
// Bumped whenever fields are appended to Physics_Service_ABI. The existing
// field order is frozen; new entries always go at the end.
PHYSICS_SERVICE_VERSION :: u32(9)

// P0 data-layout and collision caps. These are shared with the cook and editor.
PHYSICS_MAX_SHAPES_PER_BODY      :: 8
PHYSICS_MAX_CONVEX_HULL_VERTICES :: 64
PHYSICS_MAX_CONVEX_HULL_POINTS   :: 1024
PHYSICS_MAX_BODIES               :: 65536
PHYSICS_STATIC_GROUP_CELL_SIZE   :: f32(32)
PHYSICS_COMMAND_RING_CAPACITY    :: 1024
PHYSICS_EVENT_RING_CAPACITY      :: 1024

// Stage 6 controller caps and telemetry cadence.
PHYSICS_MAX_VEHICLE_WHEELS     :: 8
PHYSICS_MAX_FLIGHT_SOURCES     :: 32
PHYSICS_MAX_FLIGHT_CURVE_POINTS :: 256
PHYSICS_VEHICLE_TELEMETRY_HZ   :: f32(10)
PHYSICS_FLIGHT_TELEMETRY_HZ    :: f32(10)
PHYSICS_VEHICLE_LOD_NEAR       :: f32(60)
PHYSICS_VEHICLE_LOD_FAR        :: f32(140)
PHYSICS_FLIGHT_LOD_NEAR        :: f32(120)
PHYSICS_FLIGHT_LOD_FAR         :: f32(300)

// Stage 10 runtime budgets. Memory defaults to the architecture target for
// Box3D runtime state; the step budget is a warning threshold, not a hard limit.
PHYSICS_DEFAULT_MEMORY_BUDGET_BYTES :: u64(64 * 1024 * 1024)
PHYSICS_STEP_BUDGET_MS              :: f32(8.0)

// Stage 7 ragdolls and physical animation caps/LOD. Active ragdoll
// simulation is capped so a crowd never spends the whole frame in Box3D.
PHYSICS_MAX_RAGDOLL_BODIES       :: 32
PHYSICS_MAX_ACTIVE_RAGDOLLS      :: 64
PHYSICS_RAGDOLL_LOD_NEAR         :: f32(40)
PHYSICS_RAGDOLL_LOD_FAR          :: f32(160)
PHYSICS_RAGDOLL_BLEND_RATE       :: f32(4)

Physics_Static_Collision_Policy :: enum u8 {
	Per_Entity = 0,
	Grouped_Chunks = 1,
	Grouped_Chunks_Foliage = 2,
}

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

// Handles encode {index: u32, generation: u32}. The module owns the
// slot-to-Box3D-id tables; stale handles are rejected with Invalid_Argument.
Physics_Body_Handle :: distinct u64
Physics_Shape_Handle :: distinct u64
Physics_Joint_Handle :: distinct u64
Physics_Vehicle_Handle :: distinct u64
Physics_Flight_Handle :: distinct u64
Physics_Recording_Handle :: distinct u64
Physics_Replay_Handle :: distinct u64
Physics_Rig_Handle :: distinct u64
Physics_Ragdoll_Handle :: distinct u64

PHYSICS_BODY_HANDLE_INVALID :: Physics_Body_Handle(0)
PHYSICS_SHAPE_HANDLE_INVALID :: Physics_Shape_Handle(0)
PHYSICS_JOINT_HANDLE_INVALID :: Physics_Joint_Handle(0)
PHYSICS_VEHICLE_HANDLE_INVALID :: Physics_Vehicle_Handle(0)
PHYSICS_FLIGHT_HANDLE_INVALID :: Physics_Flight_Handle(0)
PHYSICS_RECORDING_HANDLE_INVALID :: Physics_Recording_Handle(0)
PHYSICS_REPLAY_HANDLE_INVALID :: Physics_Replay_Handle(0)
PHYSICS_RIG_HANDLE_INVALID :: Physics_Rig_Handle(0)
PHYSICS_RAGDOLL_HANDLE_INVALID :: Physics_Ragdoll_Handle(0)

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
	Sphere      = 0,
	Capsule     = 1,
	Box         = 2,
	Convex      = 3,
	Mesh        = 4,
	Heightfield = 5,
	Compound    = 6,
}

Physics_Shape_Flag :: enum u8 {
	Sensor          = 0,
	Contact_Events  = 1,
	Hit_Events      = 2,
	PreSolve_Events = 3,
	Query_Only      = 4,
}
Physics_Shape_Flags :: bit_set[Physics_Shape_Flag; u8]

Physics_Surface :: struct {
	friction:         f32,
	restitution:      f32,
	rolling_friction: f32,
	density:          f32,
}

Physics_Joint_Type :: enum u8 {
	Fixed    = 0,
	Distance = 1,
	Hinge    = 2,
	Slider   = 3,
	Ball     = 4,
	Wheel    = 5,
	Motor    = 6,
	Parallel = 7,
	Filter   = 8,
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
	// Stage 1 additions (append-only).
	local_scale:         mth.Vec3,
	convex_points:       [^][3]f32,
	convex_point_count:  u32,
	flags:               Physics_Shape_Flags,
	user:                rawptr,
	surface:             Physics_Surface,
	mesh_asset:          Asset_ID,
	heightfield_handle:  Physics_Heightfield_Handle,
	// Stage 12 additions (append-only). A shape with no explicit filter uses
	// `profile_id`; a non-invalid `material_asset` supplies the base surface.
	profile_id:          Physics_Collision_Profile_Id,
	material_asset:      Asset_ID,
}

Physics_Body_Flag :: enum u8 {
	Start_Asleep,
	Group_Static,
	Foliage,
	Kinematic_Target,
}
Physics_Body_Flags :: bit_set[Physics_Body_Flag; u8]

Physics_State_Flag :: enum u8 {
	Sleeping,
	Awake,
	Kinematic_Target,
	Physics_Driven,
}
Physics_State_Flags :: bit_set[Physics_State_Flag; u8]

Physics_Vehicle_Input :: struct {
	throttle:  f32,
	brake:     f32,
	steering:  f32,
	handbrake: f32,
}

Physics_Flight_Input :: struct {
	pitch:    f32,
	roll:     f32,
	yaw:      f32,
	throttle: f32,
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
	// Stage 1 additions (append-only).
	mass:             f32,
	bullet:           bool,
	allow_sleep:      bool,
}

Physics_Joint_Desc :: struct {
	type:                 Physics_Joint_Type,
	body_a:               Physics_Body_Handle,
	body_b:               Physics_Body_Handle,
	local_frame_a:        Physics_Transform,
	local_frame_b:        Physics_Transform,
	collide_connected:    bool,
	enable_limit:         bool,
	lower_limit:          f32,
	upper_limit:          f32,
	enable_motor:         bool,
	motor_speed:          f32,
	max_motor_force:      f32,
	enable_spring:        bool,
	spring_hertz:         f32,
	spring_damping_ratio: f32,
	target_angle:         f32,
	length:               f32,
	min_length:           f32,
	max_length:           f32,
	break_force:          f32,
	break_torque:         f32,
	user:                 rawptr,
}

Physics_Contact :: struct {
	body:    Physics_Body_Handle,
	shape:   Physics_Shape_Handle,
	point:   mth.Vec3,
	normal:  mth.Vec3,
	impulse: f32,
}

Physics_Query_Filter :: struct {
	filter:      Physics_Collision_Filter,
	ignore_body: Physics_Body_Handle,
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
	// Stage 1 additions (append-only).
	position:    mth.Vec3,
	body:        Physics_Body_Handle,
	shape:       Physics_Shape_Handle,
	start_solid: bool,
	user:        rawptr,
}

Physics_Ray_Query :: struct {
	origin:      mth.Vec3,
	translation: mth.Vec3,
	filter:      Physics_Collision_Filter,
}

Physics_Transform :: struct {
	position: mth.Vec3,
	rotation: quaternion128,
}

Physics_World_Desc :: struct {
	gravity:           mth.Vec3,
	fixed_dt:          f32,
	max_substeps:      u32,
	worker_count:      u32,
	enable_sleep:      bool,
	enable_continuous: bool,
	// Stage 10 append-only: 0 selects PHYSICS_DEFAULT_MEMORY_BUDGET_BYTES.
	memory_budget_bytes: u64,
}

// Physics_World_Stats combines module counters with Box3D's profile/counters
// and global byte count. Times are milliseconds from the last step.
Physics_World_Stats :: struct {
	body_count:    u32,
	shape_count:   u32,
	joint_count:   u32,
	awake_count:   u32,
	contact_count: u32,
	island_count:  u32,
	step_ms:       f32,
	collide_ms:    f32,
	solve_ms:      f32,
	box3d_bytes:   u64,
	// Stage 10 append-only: high-water marks and budget flags.
	box3d_peak_bytes:    u64,
	memory_budget_bytes: u64,
	over_memory_budget:  bool,
	step_budget_ms:      f32,
	over_step_budget:    bool,
}

Physics_Replay_Info :: struct {
	frame_count:   i32,
	body_count:    i32,
	bounds:        mth.AABB,
	fixed_dt:      f32,
	gravity:       mth.Vec3,
	worker_count:  u32,
	diverged:      bool,
	diverge_frame: i32,
}

Physics_Replay_Body_Info :: struct {
	index:    u32,
	position: mth.Vec3,
	rotation: quaternion128,
	alive:    bool,
}

Physics_Event_Kind :: enum u8 {
	Contact_Begin = 0,
	Contact_End   = 1,
	Sensor_Begin  = 2,
	Sensor_End    = 3,
	Hit           = 4,
}

Physics_Event :: struct {
	kind:    Physics_Event_Kind,
	body_a:  Physics_Body_Handle,
	body_b:  Physics_Body_Handle,
	shape_a: Physics_Shape_Handle,
	shape_b: Physics_Shape_Handle,
	point:   mth.Vec3,
	normal:  mth.Vec3,
	impulse: f32,
}

Physics_Debug_Draw_Flag :: enum u8 {
	Shapes       = 0,
	Joints       = 1,
	Contacts     = 2,
	Bounds       = 3,
	Normals      = 4,
	Center_Of_Mass = 5,
	Sensors      = 6,
	Inactive     = 7,
}
Physics_Debug_Draw_Flags :: bit_set[Physics_Debug_Draw_Flag; u8]

Physics_Debug_Primitive_Kind :: enum u8 {
	Line      = 0,
	Triangle  = 1,
	Point     = 2,
	Sphere    = 3,
	Capsule   = 4,
	Box       = 5,
	Transform = 6,
	Text      = 7,
}

Physics_Debug_Primitive :: struct {
	kind:         Physics_Debug_Primitive_Kind,
	color:        [4]f32,
	a:            mth.Vec3,
	b:            mth.Vec3,
	c:            mth.Vec3,
	radius:       f32,
	half_extents: mth.Vec3,
	rotation:     quaternion128,
	alpha:        f32,
	text:         cstring,
}

Physics_Debug_Emit_Proc :: proc(user: rawptr, primitive: ^Physics_Debug_Primitive)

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

	// Stage 0: single-world lifecycle, stats, batch hot paths, events and
	// recording/replay handles. Appended so older offsets stay valid.
	service_version: proc() -> u32,
	world_reset: proc(desc: ^Physics_World_Desc) -> Physics_Service_Result,
	world_clear: proc(),
	world_set_gravity: proc(gravity: mth.Vec3),
	world_set_paused: proc(paused: bool),
	world_stats: proc(out: ^Physics_World_Stats),
	body_transforms_read: proc(
		bodies: [^]Physics_Body_Handle,
		out: [^]Physics_Transform,
		count: u32,
	) -> u32,
	body_transforms_write: proc(
		bodies: [^]Physics_Body_Handle,
		transforms: [^]Physics_Transform,
		count: u32,
	) -> u32,
	body_velocities_write: proc(
		bodies: [^]Physics_Body_Handle,
		linear: [^]mth.Vec3,
		angular: [^]mth.Vec3,
		count: u32,
	) -> u32,
	world_raycast_batch: proc(
		queries: [^]Physics_Ray_Query,
		out: [^]Physics_Ray_Hit,
		count: u32,
	) -> u32,
	poll_events: proc(out: [^]Physics_Event, capacity: u32) -> u32,

	recording_start: proc(capacity_bytes: u32) -> (Physics_Recording_Handle, Physics_Service_Result),
	recording_stop: proc(handle: Physics_Recording_Handle) -> bool,
	recording_bytes: proc(handle: Physics_Recording_Handle) -> (data: [^]u8, size: u32),
	recording_save: proc(handle: Physics_Recording_Handle, path: cstring) -> bool,
	recording_destroy: proc(handle: Physics_Recording_Handle),

	replay_open: proc(data: rawptr, size: i32, worker_count: u32) -> (Physics_Replay_Handle, Physics_Service_Result),
	replay_open_file: proc(path: cstring, worker_count: u32) -> (Physics_Replay_Handle, Physics_Service_Result),
	replay_step: proc(handle: Physics_Replay_Handle) -> bool,
	replay_substep: proc(handle: Physics_Replay_Handle),
	replay_seek: proc(handle: Physics_Replay_Handle, frame: i32),
	replay_restart: proc(handle: Physics_Replay_Handle),
	replay_frame: proc(handle: Physics_Replay_Handle) -> i32,
	replay_frame_count: proc(handle: Physics_Replay_Handle) -> i32,
	replay_at_end: proc(handle: Physics_Replay_Handle) -> bool,
	replay_at_pre_step: proc(handle: Physics_Replay_Handle) -> bool,
	replay_diverged: proc(handle: Physics_Replay_Handle) -> bool,
	replay_diverge_frame: proc(handle: Physics_Replay_Handle) -> i32,
	replay_info: proc(handle: Physics_Replay_Handle, out: ^Physics_Replay_Info) -> bool,
	replay_set_keyframe_policy: proc(handle: Physics_Replay_Handle, budget_bytes: u64, min_interval_frames: i32),
	replay_set_worker_count: proc(handle: Physics_Replay_Handle, count: u32),
	replay_body_count: proc(handle: Physics_Replay_Handle) -> i32,
	replay_body_info: proc(handle: Physics_Replay_Handle, index: i32, out: ^Physics_Replay_Body_Info) -> bool,
	replay_draw: proc(
		handle: Physics_Replay_Handle,
		flags: Physics_Debug_Draw_Flags,
		emit: Physics_Debug_Emit_Proc,
		user: rawptr,
	) -> u32,
	replay_close: proc(handle: Physics_Replay_Handle),

	// Stage 1: bodies, shapes, joints, queries, events and debug draw.
	body_set_target_transform: proc(
		handle: Physics_Body_Handle,
		position: mth.Vec3,
		rotation: quaternion128,
		dt: f32,
		wake: bool,
	) -> Physics_Service_Result,
	body_get_angular_velocity: proc(handle: Physics_Body_Handle) -> mth.Vec3,
	body_set_angular_velocity: proc(
		handle: Physics_Body_Handle,
		angular: mth.Vec3,
	) -> Physics_Service_Result,
	body_apply_force: proc(
		handle: Physics_Body_Handle,
		force: mth.Vec3,
		point: mth.Vec3,
		wake: bool,
	) -> Physics_Service_Result,
	body_apply_impulse: proc(
		handle: Physics_Body_Handle,
		impulse: mth.Vec3,
		point: mth.Vec3,
		wake: bool,
	) -> Physics_Service_Result,
	body_set_type: proc(handle: Physics_Body_Handle, body_type: Physics_Body_Type) -> Physics_Service_Result,
	body_mass: proc(handle: Physics_Body_Handle) -> f32,
	body_shapes: proc(handle: Physics_Body_Handle, out: [^]Physics_Shape_Handle, capacity: u32) -> u32,
	body_contacts: proc(handle: Physics_Body_Handle, out: [^]Physics_Contact, capacity: u32) -> u32,

	shape_create: proc(body: Physics_Body_Handle, desc: Physics_Shape_Desc) -> (Physics_Shape_Handle, Physics_Service_Result),
	shape_destroy: proc(shape: Physics_Shape_Handle) -> Physics_Service_Result,
	shape_set_surface: proc(shape: Physics_Shape_Handle, surface: Physics_Surface) -> Physics_Service_Result,
	shape_set_filter: proc(
		shape: Physics_Shape_Handle,
		filter: Physics_Collision_Filter,
		invoke_contacts: bool,
	) -> Physics_Service_Result,
	shape_set_flags: proc(shape: Physics_Shape_Handle, flags: Physics_Shape_Flags) -> Physics_Service_Result,
	shape_aabb: proc(shape: Physics_Shape_Handle) -> (aabb: mth.AABB, ok: bool),
	shape_closest_point: proc(shape: Physics_Shape_Handle, target: mth.Vec3) -> mth.Vec3,

	joint_create: proc(desc: Physics_Joint_Desc) -> (Physics_Joint_Handle, Physics_Service_Result),
	joint_destroy: proc(joint: Physics_Joint_Handle, wake_bodies: bool) -> Physics_Service_Result,
	joint_frames: proc(joint: Physics_Joint_Handle, out_a: ^Physics_Transform, out_b: ^Physics_Transform) -> bool,
	joint_set_frames: proc(joint: Physics_Joint_Handle, a: Physics_Transform, b: Physics_Transform) -> Physics_Service_Result,
	joint_set_limits: proc(joint: Physics_Joint_Handle, lower: f32, upper: f32) -> Physics_Service_Result,
	joint_enable_motor: proc(
		joint: Physics_Joint_Handle,
		enabled: bool,
		speed: f32,
		max_force: f32,
	) -> Physics_Service_Result,
	joint_set_spring: proc(joint: Physics_Joint_Handle, hertz: f32, damping_ratio: f32) -> Physics_Service_Result,
	joint_reaction: proc(
		joint: Physics_Joint_Handle,
		out_force: ^mth.Vec3,
		out_torque: ^mth.Vec3,
	) -> bool,
	joint_set_break_threshold: proc(joint: Physics_Joint_Handle, force: f32, torque: f32) -> Physics_Service_Result,

	raycast_all: proc(
		origin: mth.Vec3,
		translation: mth.Vec3,
		filter: Physics_Query_Filter,
		out: [^]Physics_Ray_Hit,
		capacity: u32,
	) -> u32,
	spherecast: proc(
		origin: mth.Vec3,
		translation: mth.Vec3,
		radius: f32,
		filter: Physics_Query_Filter,
	) -> Physics_Ray_Hit,
	shapecast: proc(
		origin: mth.Vec3,
		translation: mth.Vec3,
		proxy: Physics_Shape_Desc,
		filter: Physics_Query_Filter,
	) -> Physics_Ray_Hit,
	sweep: proc(
		origin: mth.Vec3,
		translation: mth.Vec3,
		proxy: Physics_Shape_Desc,
		filter: Physics_Query_Filter,
		out: [^]Physics_Ray_Hit,
		capacity: u32,
	) -> u32,
	overlap_aabb: proc(
		aabb: mth.AABB,
		filter: Physics_Query_Filter,
		out: [^]Physics_Body_Handle,
		capacity: u32,
	) -> u32,
	overlap_shape: proc(
		origin: mth.Vec3,
		proxy: Physics_Shape_Desc,
		filter: Physics_Query_Filter,
		out: [^]Physics_Body_Handle,
		capacity: u32,
	) -> u32,
	world_draw: proc(
		flags: Physics_Debug_Draw_Flags,
		emit: Physics_Debug_Emit_Proc,
		user: rawptr,
	) -> u32,

	// Stage 3 ECS sync support (append-only).
	body_set_awake: proc(handle: Physics_Body_Handle, awake: bool) -> Physics_Service_Result,

	// Stage 5 physics asset rigs (append-only). `skeleton_hash` is the expected
	// .bSK content hash; 0 skips the binding check.
	rig_create: proc(
		asset_source: string,
		skeleton_hash: u64,
		position: mth.Vec3,
		rotation: quaternion128,
	) -> (Physics_Rig_Handle, Physics_Service_Result),
	rig_destroy: proc(rig: Physics_Rig_Handle) -> Physics_Service_Result,
	rig_skeleton_hash: proc(rig: Physics_Rig_Handle) -> u64,
	rig_body_count: proc(rig: Physics_Rig_Handle) -> u32,
	rig_joint_count: proc(rig: Physics_Rig_Handle) -> u32,
	rig_body_at: proc(
		rig: Physics_Rig_Handle,
		index: u32,
		out_bone_index: ^i32,
	) -> Physics_Body_Handle,
	rig_joint_at: proc(rig: Physics_Rig_Handle, index: u32) -> Physics_Joint_Handle,
	rig_body_for_bone: proc(rig: Physics_Rig_Handle, bone_index: i32) -> Physics_Body_Handle,

	// Stage 6 vehicles and flight (append-only).
	vehicle_create: proc(desc: ^Physics_Vehicle_Desc) -> (Physics_Vehicle_Handle, Physics_Service_Result),
	vehicle_destroy: proc(vehicle: Physics_Vehicle_Handle),
	vehicle_set_input: proc(vehicle: Physics_Vehicle_Handle, input: Physics_Vehicle_Input),
	vehicle_telemetry: proc(vehicle: Physics_Vehicle_Handle, out: ^Physics_Vehicle_Telemetry) -> bool,
	flight_create: proc(desc: ^Physics_Flight_Desc) -> (Physics_Flight_Handle, Physics_Service_Result),
	flight_destroy: proc(flight: Physics_Flight_Handle),
	flight_set_input: proc(flight: Physics_Flight_Handle, input: Physics_Flight_Input),
	flight_telemetry: proc(flight: Physics_Flight_Handle, out: ^Physics_Flight_Telemetry) -> bool,

	// Stage 7 ragdolls and physical animation (append-only).
	ragdoll_create: proc(desc: ^Physics_Ragdoll_Desc) -> (Physics_Ragdoll_Handle, Physics_Service_Result),
	ragdoll_destroy: proc(ragdoll: Physics_Ragdoll_Handle) -> Physics_Service_Result,
	ragdoll_set_blend: proc(ragdoll: Physics_Ragdoll_Handle, weight: f32) -> Physics_Service_Result,
	ragdoll_get_up: proc(ragdoll: Physics_Ragdoll_Handle, duration: f32) -> Physics_Service_Result,
	ragdoll_info: proc(ragdoll: Physics_Ragdoll_Handle, out: ^Physics_Ragdoll_Info) -> bool,
	ragdoll_hit: proc(
		ragdoll: Physics_Ragdoll_Handle,
		origin: mth.Vec3,
		translation: mth.Vec3,
		out_bone: ^i32,
		out_hit: ^Physics_Ray_Hit,
	) -> bool,
	ragdoll_set_target: proc(
		ragdoll: Physics_Ragdoll_Handle,
		bone_index: i32,
		position: mth.Vec3,
		rotation: quaternion128,
	) -> Physics_Service_Result,
	ragdoll_set_targets: proc(
		ragdoll: Physics_Ragdoll_Handle,
		targets: [^]Physics_Body_Target,
		count: u32,
	) -> u32,
	ragdoll_sample_clip: proc(
		ragdoll: Physics_Ragdoll_Handle,
		clip_source: string,
		time: f32,
	) -> Physics_Service_Result,
	physical_animation_create: proc(desc: ^Physics_Ragdoll_Desc) -> (Physics_Ragdoll_Handle, Physics_Service_Result),
	physical_animation_configure: proc(
		ragdoll: Physics_Ragdoll_Handle,
		strength: f32,
		damping: f32,
		kinematic: bool,
	) -> Physics_Service_Result,

	// Stage 8 physics replication (append-only).
	body_velocities_read: proc(
		bodies: [^]Physics_Body_Handle,
		out_linear: [^]mth.Vec3,
		out_angular: [^]mth.Vec3,
		count: u32,
	) -> u32,

	// Stage 9 gravity readback (append-only) for ballistics/other modules that
	// need the live world gravity without reaching into the module state.
	world_gravity: proc() -> mth.Vec3,

	// Stage 10 hardening (append-only): deterministic replay validation and
	// runtime memory budget updates.
	replay_validate: proc(data: rawptr, size: i32, worker_count: u32) -> bool,
	recording_validate: proc(handle: Physics_Recording_Handle, worker_count: u32) -> bool,
	world_set_memory_budget: proc(bytes: u64),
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

// --- Stage 0 world lifecycle, stats and hot-path batches -------------------

engine_physics_service_version :: proc() -> u32 {
	svc := physics_service()
	if svc == nil || svc.service_version == nil do return 0
	return svc.service_version()
}

engine_physics_world_reset :: proc(desc: ^Physics_World_Desc = nil) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.world_reset == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.world_reset(desc)
}

engine_physics_world_clear :: proc() {
	svc := physics_service()
	if svc == nil || svc.world_clear == nil do return
	svc.world_clear()
}

engine_physics_world_set_gravity :: proc(gravity: mth.Vec3) {
	svc := physics_service()
	if svc == nil || svc.world_set_gravity == nil do return
	svc.world_set_gravity(gravity)
}

engine_physics_world_gravity :: proc() -> mth.Vec3 {
	svc := physics_service()
	if svc == nil || svc.world_gravity == nil do return {0, -9.81, 0}
	return svc.world_gravity()
}

// engine_physics_service_abi exposes the cached physics vtable for modules and
// plugins that query the service on hot paths. Returns nil when unavailable.
engine_physics_service_abi :: proc() -> ^Physics_Service_ABI {
	return physics_service()
}

engine_physics_world_set_paused :: proc(paused: bool) {
	svc := physics_service()
	if svc == nil || svc.world_set_paused == nil do return
	svc.world_set_paused(paused)
}

engine_physics_world_stats :: proc(out: ^Physics_World_Stats) {
	if out == nil do return
	out^ = {}
	svc := physics_service()
	if svc == nil || svc.world_stats == nil do return
	svc.world_stats(out)
}

engine_physics_world_set_memory_budget :: proc(bytes: u64) {
	svc := physics_service()
	if svc == nil || svc.world_set_memory_budget == nil do return
	svc.world_set_memory_budget(bytes)
}

engine_physics_body_transforms_read :: proc(
	bodies: [^]Physics_Body_Handle,
	out: [^]Physics_Transform,
	count: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.body_transforms_read == nil do return 0
	return svc.body_transforms_read(bodies, out, count)
}

engine_physics_body_transforms_write :: proc(
	bodies: [^]Physics_Body_Handle,
	transforms: [^]Physics_Transform,
	count: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.body_transforms_write == nil do return 0
	return svc.body_transforms_write(bodies, transforms, count)
}

engine_physics_body_velocities_write :: proc(
	bodies: [^]Physics_Body_Handle,
	linear: [^]mth.Vec3,
	angular: [^]mth.Vec3,
	count: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.body_velocities_write == nil do return 0
	return svc.body_velocities_write(bodies, linear, angular, count)
}

engine_physics_body_velocities_read :: proc(
	bodies: [^]Physics_Body_Handle,
	out_linear: [^]mth.Vec3,
	out_angular: [^]mth.Vec3,
	count: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.body_velocities_read == nil do return 0
	return svc.body_velocities_read(bodies, out_linear, out_angular, count)
}

engine_physics_raycast_batch :: proc(
	queries: [^]Physics_Ray_Query,
	out: [^]Physics_Ray_Hit,
	count: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.world_raycast_batch == nil do return 0
	return svc.world_raycast_batch(queries, out, count)
}

engine_physics_poll_events :: proc(out: [^]Physics_Event, capacity: u32) -> u32 {
	svc := physics_service()
	if svc == nil || svc.poll_events == nil do return 0
	return svc.poll_events(out, capacity)
}

// --- Recording and replay --------------------------------------------------

engine_physics_recording_start :: proc(
	capacity_bytes: u32 = 0,
) -> (Physics_Recording_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.recording_start == nil {
		return PHYSICS_RECORDING_HANDLE_INVALID, Physics_Service_Result{error = .Service_Missing}
	}
	return svc.recording_start(capacity_bytes)
}

engine_physics_recording_stop :: proc(recording: Physics_Recording_Handle) -> bool {
	svc := physics_service()
	if svc == nil || svc.recording_stop == nil do return false
	return svc.recording_stop(recording)
}

engine_physics_recording_bytes :: proc(recording: Physics_Recording_Handle) -> []u8 {
	svc := physics_service()
	if svc == nil || svc.recording_bytes == nil do return nil
	data, size := svc.recording_bytes(recording)
	if data == nil || size == 0 do return nil
	return data[:size]
}

engine_physics_recording_save :: proc(recording: Physics_Recording_Handle, path: string) -> bool {
	svc := physics_service()
	if svc == nil || svc.recording_save == nil || len(path) == 0 do return false
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	defer delete(cpath, context.temp_allocator)
	return svc.recording_save(recording, cpath)
}

engine_physics_recording_destroy :: proc(recording: Physics_Recording_Handle) {
	svc := physics_service()
	if svc == nil || svc.recording_destroy == nil do return
	svc.recording_destroy(recording)
}

// engine_physics_recording_validate replays a finished recording headlessly and
// checks every embedded state hash with Box3D's ValidateReplay.
engine_physics_recording_validate :: proc(
	recording: Physics_Recording_Handle,
	worker_count: u32 = 1,
) -> bool {
	svc := physics_service()
	if svc == nil || svc.recording_validate == nil do return false
	return svc.recording_validate(recording, worker_count)
}

engine_physics_replay_open :: proc(
	data: []u8,
	worker_count: u32 = 1,
) -> (Physics_Replay_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.replay_open == nil {
		return PHYSICS_REPLAY_HANDLE_INVALID, Physics_Service_Result{error = .Service_Missing}
	}
	if len(data) == 0 {
		return PHYSICS_REPLAY_HANDLE_INVALID, Physics_Service_Result{error = .Invalid_Argument}
	}
	return svc.replay_open(raw_data(data), i32(len(data)), worker_count)
}

engine_physics_replay_open_file :: proc(
	path: string,
	worker_count: u32 = 1,
) -> (Physics_Replay_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.replay_open_file == nil {
		return PHYSICS_REPLAY_HANDLE_INVALID, Physics_Service_Result{error = .Service_Missing}
	}
	if len(path) == 0 {
		return PHYSICS_REPLAY_HANDLE_INVALID, Physics_Service_Result{error = .Invalid_Argument}
	}
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	defer delete(cpath, context.temp_allocator)
	return svc.replay_open_file(cpath, worker_count)
}

engine_physics_replay_step :: proc(replay: Physics_Replay_Handle) -> bool {
	svc := physics_service()
	if svc == nil || svc.replay_step == nil do return false
	return svc.replay_step(replay)
}

engine_physics_replay_substep :: proc(replay: Physics_Replay_Handle) {
	svc := physics_service()
	if svc == nil || svc.replay_substep == nil do return
	svc.replay_substep(replay)
}

engine_physics_replay_seek :: proc(replay: Physics_Replay_Handle, frame: i32) {
	svc := physics_service()
	if svc == nil || svc.replay_seek == nil do return
	svc.replay_seek(replay, frame)
}

engine_physics_replay_restart :: proc(replay: Physics_Replay_Handle) {
	svc := physics_service()
	if svc == nil || svc.replay_restart == nil do return
	svc.replay_restart(replay)
}

engine_physics_replay_frame :: proc(replay: Physics_Replay_Handle) -> i32 {
	svc := physics_service()
	if svc == nil || svc.replay_frame == nil do return 0
	return svc.replay_frame(replay)
}

engine_physics_replay_frame_count :: proc(replay: Physics_Replay_Handle) -> i32 {
	svc := physics_service()
	if svc == nil || svc.replay_frame_count == nil do return 0
	return svc.replay_frame_count(replay)
}

engine_physics_replay_at_end :: proc(replay: Physics_Replay_Handle) -> bool {
	svc := physics_service()
	if svc == nil || svc.replay_at_end == nil do return false
	return svc.replay_at_end(replay)
}

engine_physics_replay_at_pre_step :: proc(replay: Physics_Replay_Handle) -> bool {
	svc := physics_service()
	if svc == nil || svc.replay_at_pre_step == nil do return false
	return svc.replay_at_pre_step(replay)
}

engine_physics_replay_diverged :: proc(replay: Physics_Replay_Handle) -> bool {
	svc := physics_service()
	if svc == nil || svc.replay_diverged == nil do return false
	return svc.replay_diverged(replay)
}

engine_physics_replay_diverge_frame :: proc(replay: Physics_Replay_Handle) -> i32 {
	svc := physics_service()
	if svc == nil || svc.replay_diverge_frame == nil do return 0
	return svc.replay_diverge_frame(replay)
}

engine_physics_replay_info :: proc(replay: Physics_Replay_Handle, out: ^Physics_Replay_Info) -> bool {
	if out == nil do return false
	out^ = {}
	svc := physics_service()
	if svc == nil || svc.replay_info == nil do return false
	return svc.replay_info(replay, out)
}

engine_physics_replay_set_keyframe_policy :: proc(
	replay: Physics_Replay_Handle,
	budget_bytes: u64,
	min_interval_frames: i32,
) {
	svc := physics_service()
	if svc == nil || svc.replay_set_keyframe_policy == nil do return
	svc.replay_set_keyframe_policy(replay, budget_bytes, min_interval_frames)
}

engine_physics_replay_set_worker_count :: proc(replay: Physics_Replay_Handle, count: u32) {
	svc := physics_service()
	if svc == nil || svc.replay_set_worker_count == nil do return
	svc.replay_set_worker_count(replay, count)
}

engine_physics_replay_body_count :: proc(replay: Physics_Replay_Handle) -> i32 {
	svc := physics_service()
	if svc == nil || svc.replay_body_count == nil do return 0
	return svc.replay_body_count(replay)
}

engine_physics_replay_body_info :: proc(
	replay: Physics_Replay_Handle,
	index: i32,
	out: ^Physics_Replay_Body_Info,
) -> bool {
	if out == nil do return false
	out^ = {}
	svc := physics_service()
	if svc == nil || svc.replay_body_info == nil do return false
	return svc.replay_body_info(replay, index, out)
}

engine_physics_replay_draw :: proc(
	replay: Physics_Replay_Handle,
	flags: Physics_Debug_Draw_Flags,
	emit: Physics_Debug_Emit_Proc,
	user: rawptr,
) -> u32 {
	if emit == nil do return 0
	svc := physics_service()
	if svc == nil || svc.replay_draw == nil do return 0
	return svc.replay_draw(replay, flags, emit, user)
}

engine_physics_replay_close :: proc(replay: Physics_Replay_Handle) {
	svc := physics_service()
	if svc == nil || svc.replay_close == nil do return
	svc.replay_close(replay)
}

// engine_physics_replay_validate runs Box3D's ValidateReplay over recording
// bytes without creating a persistent replay player.
engine_physics_replay_validate :: proc(data: []u8, worker_count: u32 = 1) -> bool {
	if len(data) == 0 do return false
	svc := physics_service()
	if svc == nil || svc.replay_validate == nil do return false
	return svc.replay_validate(raw_data(data), i32(len(data)), worker_count)
}

// --- Stage 1 body, shape and joint surface ---------------------------------

engine_physics_body_set_target_transform :: proc(
	handle: Physics_Body_Handle,
	position: mth.Vec3,
	rotation: quaternion128,
	dt: f32,
	wake: bool = true,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_target_transform == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_set_target_transform(handle, position, rotation, dt, wake)
}

engine_physics_body_get_angular_velocity :: proc(handle: Physics_Body_Handle) -> mth.Vec3 {
	svc := physics_service()
	if svc == nil || svc.body_get_angular_velocity == nil do return {}
	return svc.body_get_angular_velocity(handle)
}

engine_physics_body_set_angular_velocity :: proc(
	handle: Physics_Body_Handle,
	angular: mth.Vec3,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_angular_velocity == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_set_angular_velocity(handle, angular)
}

engine_physics_body_velocity :: proc(
	handle: Physics_Body_Handle,
	out_linear: ^mth.Vec3,
	out_angular: ^mth.Vec3,
) {
	if out_linear != nil do out_linear^ = engine_physics_body_get_velocity(handle)
	if out_angular != nil do out_angular^ = engine_physics_body_get_angular_velocity(handle)
}

engine_physics_body_apply_force :: proc(
	handle: Physics_Body_Handle,
	force: mth.Vec3,
	point: mth.Vec3,
	wake: bool = true,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_apply_force == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_apply_force(handle, force, point, wake)
}

engine_physics_body_apply_impulse :: proc(
	handle: Physics_Body_Handle,
	impulse: mth.Vec3,
	point: mth.Vec3,
	wake: bool = true,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_apply_impulse == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_apply_impulse(handle, impulse, point, wake)
}

engine_physics_body_set_type :: proc(
	handle: Physics_Body_Handle,
	body_type: Physics_Body_Type,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_type == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.body_set_type(handle, body_type)
}

engine_physics_body_mass :: proc(handle: Physics_Body_Handle) -> f32 {
	svc := physics_service()
	if svc == nil || svc.body_mass == nil do return 0
	return svc.body_mass(handle)
}

engine_physics_body_shapes :: proc(
	handle: Physics_Body_Handle,
	out: [^]Physics_Shape_Handle,
	capacity: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.body_shapes == nil do return 0
	return svc.body_shapes(handle, out, capacity)
}

engine_physics_body_contacts :: proc(
	handle: Physics_Body_Handle,
	out: [^]Physics_Contact,
	capacity: u32,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.body_contacts == nil do return 0
	return svc.body_contacts(handle, out, capacity)
}

engine_physics_shape_create :: proc(
	body: Physics_Body_Handle,
	desc: Physics_Shape_Desc,
) -> (Physics_Shape_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.shape_create == nil {
		return PHYSICS_SHAPE_HANDLE_INVALID, Physics_Service_Result{error = .Service_Missing}
	}
	return svc.shape_create(body, desc)
}

engine_physics_shape_destroy :: proc(shape: Physics_Shape_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.shape_destroy == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.shape_destroy(shape)
}

engine_physics_shape_set_surface :: proc(
	shape: Physics_Shape_Handle,
	surface: Physics_Surface,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.shape_set_surface == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.shape_set_surface(shape, surface)
}

engine_physics_shape_set_filter :: proc(
	shape: Physics_Shape_Handle,
	filter: Physics_Collision_Filter,
	invoke_contacts: bool = true,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.shape_set_filter == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.shape_set_filter(shape, filter, invoke_contacts)
}

engine_physics_shape_set_flags :: proc(
	shape: Physics_Shape_Handle,
	flags: Physics_Shape_Flags,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.shape_set_flags == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.shape_set_flags(shape, flags)
}

engine_physics_shape_aabb :: proc(shape: Physics_Shape_Handle) -> (aabb: mth.AABB, ok: bool) {
	svc := physics_service()
	if svc == nil || svc.shape_aabb == nil do return {}, false
	return svc.shape_aabb(shape)
}

engine_physics_shape_closest_point :: proc(shape: Physics_Shape_Handle, target: mth.Vec3) -> mth.Vec3 {
	svc := physics_service()
	if svc == nil || svc.shape_closest_point == nil do return {}
	return svc.shape_closest_point(shape, target)
}

engine_physics_joint_create :: proc(
	desc: Physics_Joint_Desc,
) -> (Physics_Joint_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.joint_create == nil {
		return PHYSICS_JOINT_HANDLE_INVALID, Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_create(desc)
}

engine_physics_joint_destroy :: proc(
	joint: Physics_Joint_Handle,
	wake_bodies: bool = true,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.joint_destroy == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_destroy(joint, wake_bodies)
}

engine_physics_joint_frames :: proc(
	joint: Physics_Joint_Handle,
	out_a: ^Physics_Transform,
	out_b: ^Physics_Transform,
) -> bool {
	svc := physics_service()
	if svc == nil || svc.joint_frames == nil do return false
	return svc.joint_frames(joint, out_a, out_b)
}

engine_physics_joint_set_frames :: proc(
	joint: Physics_Joint_Handle,
	a: Physics_Transform,
	b: Physics_Transform,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.joint_set_frames == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_set_frames(joint, a, b)
}

engine_physics_joint_set_limits :: proc(
	joint: Physics_Joint_Handle,
	lower: f32,
	upper: f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.joint_set_limits == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_set_limits(joint, lower, upper)
}

engine_physics_joint_enable_motor :: proc(
	joint: Physics_Joint_Handle,
	enabled: bool,
	speed: f32,
	max_force: f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.joint_enable_motor == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_enable_motor(joint, enabled, speed, max_force)
}

engine_physics_joint_set_spring :: proc(
	joint: Physics_Joint_Handle,
	hertz: f32,
	damping_ratio: f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.joint_set_spring == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_set_spring(joint, hertz, damping_ratio)
}

engine_physics_joint_reaction :: proc(
	joint: Physics_Joint_Handle,
	out_force: ^mth.Vec3,
	out_torque: ^mth.Vec3,
) -> bool {
	svc := physics_service()
	if svc == nil || svc.joint_reaction == nil do return false
	return svc.joint_reaction(joint, out_force, out_torque)
}

engine_physics_joint_set_break_threshold :: proc(
	joint: Physics_Joint_Handle,
	force: f32,
	torque: f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.joint_set_break_threshold == nil {
		return Physics_Service_Result{error = .Service_Missing}
	}
	return svc.joint_set_break_threshold(joint, force, torque)
}

// --- Stage 1 queries -------------------------------------------------------

engine_physics_raycast_all :: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	filter: Physics_Query_Filter = {},
	out: [^]Physics_Ray_Hit = nil,
	capacity: u32 = 0,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.raycast_all == nil do return 0
	return svc.raycast_all(origin, translation, filter, out, capacity)
}

engine_physics_spherecast :: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	radius: f32,
	filter: Physics_Query_Filter = {},
) -> Physics_Ray_Hit {
	svc := physics_service()
	if svc == nil || svc.spherecast == nil do return {}
	return svc.spherecast(origin, translation, radius, filter)
}

engine_physics_shapecast :: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	proxy: Physics_Shape_Desc,
	filter: Physics_Query_Filter = {},
) -> Physics_Ray_Hit {
	svc := physics_service()
	if svc == nil || svc.shapecast == nil do return {}
	return svc.shapecast(origin, translation, proxy, filter)
}

engine_physics_sweep :: proc(
	origin: mth.Vec3,
	translation: mth.Vec3,
	proxy: Physics_Shape_Desc,
	filter: Physics_Query_Filter = {},
	out: [^]Physics_Ray_Hit = nil,
	capacity: u32 = 0,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.sweep == nil do return 0
	return svc.sweep(origin, translation, proxy, filter, out, capacity)
}

engine_physics_overlap_aabb :: proc(
	aabb: mth.AABB,
	filter: Physics_Query_Filter = {},
	out: [^]Physics_Body_Handle = nil,
	capacity: u32 = 0,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.overlap_aabb == nil do return 0
	return svc.overlap_aabb(aabb, filter, out, capacity)
}

engine_physics_overlap_shape :: proc(
	origin: mth.Vec3,
	proxy: Physics_Shape_Desc,
	filter: Physics_Query_Filter = {},
	out: [^]Physics_Body_Handle = nil,
	capacity: u32 = 0,
) -> u32 {
	svc := physics_service()
	if svc == nil || svc.overlap_shape == nil do return 0
	return svc.overlap_shape(origin, proxy, filter, out, capacity)
}

// --- Stage 1 debug draw ----------------------------------------------------

engine_physics_world_draw :: proc(
	flags: Physics_Debug_Draw_Flags,
	emit: Physics_Debug_Emit_Proc,
	user: rawptr = nil,
) -> u32 {
	if emit == nil do return 0
	svc := physics_service()
	if svc == nil || svc.world_draw == nil do return 0
	return svc.world_draw(flags, emit, user)
}

engine_physics_body_set_awake :: proc(
	handle: Physics_Body_Handle,
	awake: bool,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.body_set_awake == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.body_set_awake(handle, awake)
}



// --- Stage 5 physics asset rigs --------------------------------------------

engine_physics_rig_create :: proc(
	asset_source: string,
	position: mth.Vec3 = {},
	rotation: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0),
	skeleton_hash: u64 = 0,
) -> (Physics_Rig_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.rig_create == nil {
		return PHYSICS_RIG_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	return svc.rig_create(asset_source, skeleton_hash, position, rotation)
}

engine_physics_rig_destroy :: proc(rig: Physics_Rig_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.rig_destroy == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.rig_destroy(rig)
}

engine_physics_rig_skeleton_hash :: proc(rig: Physics_Rig_Handle) -> u64 {
	svc := physics_service()
	if svc == nil || svc.rig_skeleton_hash == nil do return 0
	return svc.rig_skeleton_hash(rig)
}

engine_physics_rig_body_count :: proc(rig: Physics_Rig_Handle) -> u32 {
	svc := physics_service()
	if svc == nil || svc.rig_body_count == nil do return 0
	return svc.rig_body_count(rig)
}

engine_physics_rig_joint_count :: proc(rig: Physics_Rig_Handle) -> u32 {
	svc := physics_service()
	if svc == nil || svc.rig_joint_count == nil do return 0
	return svc.rig_joint_count(rig)
}

engine_physics_rig_body_at :: proc(
	rig: Physics_Rig_Handle,
	index: u32,
	out_bone_index: ^i32 = nil,
) -> Physics_Body_Handle {
	svc := physics_service()
	if svc == nil || svc.rig_body_at == nil do return PHYSICS_BODY_HANDLE_INVALID
	return svc.rig_body_at(rig, index, out_bone_index)
}

engine_physics_rig_joint_at :: proc(rig: Physics_Rig_Handle, index: u32) -> Physics_Joint_Handle {
	svc := physics_service()
	if svc == nil || svc.rig_joint_at == nil do return PHYSICS_JOINT_HANDLE_INVALID
	return svc.rig_joint_at(rig, index)
}

engine_physics_rig_body_for_bone :: proc(
	rig: Physics_Rig_Handle,
	bone_index: i32,
) -> Physics_Body_Handle {
	svc := physics_service()
	if svc == nil || svc.rig_body_for_bone == nil do return PHYSICS_BODY_HANDLE_INVALID
	return svc.rig_body_for_bone(rig, bone_index)
}

// --- Stage 6 vehicles and flight -------------------------------------------

// Physics_Vehicle_Desc spawns a vehicle from a `.bvehicle` asset. `mass_override`
// and `gravity_scale` are optional per-instance overrides (0 = asset value).
Physics_Vehicle_Desc :: struct {
	asset_source:  string,
	entity:        Entity_Handle,
	position:      mth.Vec3,
	rotation:      quaternion128,
	user:          rawptr,
	mass_override: f32,
	gravity_scale: f32,
	lod:           u32,
}

Physics_Vehicle_Wheel_Telemetry :: struct {
	contact:           bool,
	position:          mth.Vec3,
	normal:            mth.Vec3,
	load:              f32,
	suspension_travel: f32,
	slip_ratio:        f32,
	slip_angle:        f32,
	angular_speed:     f32,
	friction_scale:    f32,
	softness:          f32,
	sinkage:           f32,
	surface_material:  u32,
}

Physics_Vehicle_Telemetry :: struct {
	body:            Physics_Body_Handle,
	position:        mth.Vec3,
	rotation:        quaternion128,
	linear_velocity: mth.Vec3,
	angular_velocity: mth.Vec3,
	speed:           f32,
	rpm:             f32,
	gear:            i32,
	gear_count:      u32,
	throttle:        f32,
	brake:           f32,
	steering:        f32,
	wheel_count:     u32,
	wheels:          [PHYSICS_MAX_VEHICLE_WHEELS]Physics_Vehicle_Wheel_Telemetry,
	mass:            f32,
	center_of_mass:  mth.Vec3,
	inertia:         [9]f32,
	weight_front:    f32,
	weight_rear:     f32,
	lod:             u32,
	sampled_tick:    u64,
}

// Physics_Flight_Desc spawns a flight model from a `.bflight` asset.
Physics_Flight_Desc :: struct {
	asset_source:  string,
	entity:        Entity_Handle,
	position:      mth.Vec3,
	rotation:      quaternion128,
	user:          rawptr,
	mass_override: f32,
	gravity_scale: f32,
	lod:           u32,
}

Physics_Flight_Telemetry :: struct {
	body:             Physics_Body_Handle,
	position:         mth.Vec3,
	rotation:         quaternion128,
	linear_velocity:  mth.Vec3,
	angular_velocity: mth.Vec3,
	airspeed:         f32,
	aoa:              f32,
	sideslip:         f32,
	stall_fraction:   f32,
	lift:             mth.Vec3,
	drag:             mth.Vec3,
	thrust:           mth.Vec3,
	rotor_rpm:        f32,
	rotor_torque:     f32,
	rcs_authority:    f32,
	control_pitch:    f32,
	control_roll:     f32,
	control_yaw:      f32,
	control_throttle: f32,
	source_count:     u32,
	source_forces:    [PHYSICS_MAX_FLIGHT_SOURCES]mth.Vec3,
	flight_class:     u8,
	mass:             f32,
	inertia:          [9]f32,
	lod:              u32,
	sampled_tick:     u64,
}

engine_physics_vehicle_create :: proc(
	desc: ^Physics_Vehicle_Desc,
) -> (Physics_Vehicle_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.vehicle_create == nil {
		return PHYSICS_VEHICLE_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	if desc == nil || len(desc.asset_source) == 0 {
		return PHYSICS_VEHICLE_HANDLE_INVALID, Physics_Service_Result{error = .Invalid_Argument}
	}
	return svc.vehicle_create(desc)
}

engine_physics_vehicle_destroy :: proc(vehicle: Physics_Vehicle_Handle) {
	svc := physics_service()
	if svc == nil || svc.vehicle_destroy == nil do return
	svc.vehicle_destroy(vehicle)
}

engine_physics_vehicle_set_input :: proc(vehicle: Physics_Vehicle_Handle, input: Physics_Vehicle_Input) {
	svc := physics_service()
	if svc == nil || svc.vehicle_set_input == nil do return
	svc.vehicle_set_input(vehicle, input)
}

engine_physics_vehicle_telemetry :: proc(
	vehicle: Physics_Vehicle_Handle,
	out: ^Physics_Vehicle_Telemetry,
) -> bool {
	if out == nil do return false
	out^ = {}
	svc := physics_service()
	if svc == nil || svc.vehicle_telemetry == nil do return false
	return svc.vehicle_telemetry(vehicle, out)
}

engine_physics_flight_create :: proc(
	desc: ^Physics_Flight_Desc,
) -> (Physics_Flight_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.flight_create == nil {
		return PHYSICS_FLIGHT_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	if desc == nil || len(desc.asset_source) == 0 {
		return PHYSICS_FLIGHT_HANDLE_INVALID, Physics_Service_Result{error = .Invalid_Argument}
	}
	return svc.flight_create(desc)
}

engine_physics_flight_destroy :: proc(flight: Physics_Flight_Handle) {
	svc := physics_service()
	if svc == nil || svc.flight_destroy == nil do return
	svc.flight_destroy(flight)
}

engine_physics_flight_set_input :: proc(flight: Physics_Flight_Handle, input: Physics_Flight_Input) {
	svc := physics_service()
	if svc == nil || svc.flight_set_input == nil do return
	svc.flight_set_input(flight, input)
}

engine_physics_flight_telemetry :: proc(
	flight: Physics_Flight_Handle,
	out: ^Physics_Flight_Telemetry,
) -> bool {
	if out == nil do return false
	out^ = {}
	svc := physics_service()
	if svc == nil || svc.flight_telemetry == nil do return false
	return svc.flight_telemetry(flight, out)
}

// --- Stage 7 ragdolls and physical animation --------------------------------

// Physics_Ragdoll_Mode selects free ragdoll simulation or target-following
// physical animation on the same rig instance.
Physics_Ragdoll_Mode :: enum u8 {
	Ragdoll            = 0,
	Physical_Animation = 1,
}

// Physics_Ragdoll_Desc spawns a physics rig from a `.bphys` asset and binds it
// to an entity. `blend` is the physics weight (0 = animation/kinematic follow,
// 1 = full physics). `strength`/`damping` drive physical-animation PD targets.
Physics_Ragdoll_Desc :: struct {
	asset_source:  string,
	skeleton_hash: u64,
	entity:        Entity_Handle,
	position:      mth.Vec3,
	rotation:      quaternion128,
	mode:          Physics_Ragdoll_Mode,
	blend:         f32,
	strength:      f32,
	damping:       f32,
	kinematic:     bool,
	allow_sleep:   bool,
	lod:           u32,
	user:          rawptr,
}

// Physics_Body_Target is one per-bone world target used by physical animation.
Physics_Body_Target :: struct {
	bone_index: i32,
	position:   mth.Vec3,
	rotation:   quaternion128,
}

Physics_Ragdoll_Info :: struct {
	rig:           Physics_Rig_Handle,
	entity:        Entity_Handle,
	mode:          Physics_Ragdoll_Mode,
	blend:         f32,
	target_blend:  f32,
	strength:      f32,
	damping:       f32,
	kinematic:     bool,
	get_up:        bool,
	body_count:    u32,
	hitbox_count:  u32,
	lod:           u32,
	active_bodies: u32,
	sampled_tick:  u64,
	target_count:  u32,
}

engine_physics_ragdoll_create :: proc(
	desc: ^Physics_Ragdoll_Desc,
) -> (Physics_Ragdoll_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.ragdoll_create == nil {
		return PHYSICS_RAGDOLL_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	if desc == nil || len(desc.asset_source) == 0 {
		return PHYSICS_RAGDOLL_HANDLE_INVALID, Physics_Service_Result{error = .Invalid_Argument}
	}
	return svc.ragdoll_create(desc)
}

engine_physics_ragdoll_destroy :: proc(ragdoll: Physics_Ragdoll_Handle) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.ragdoll_destroy == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.ragdoll_destroy(ragdoll)
}

engine_physics_ragdoll_set_blend :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	weight: f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.ragdoll_set_blend == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.ragdoll_set_blend(ragdoll, weight)
}

engine_physics_ragdoll_get_up :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	duration: f32 = 0.4,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.ragdoll_get_up == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.ragdoll_get_up(ragdoll, duration)
}

engine_physics_ragdoll_info :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	out: ^Physics_Ragdoll_Info,
) -> bool {
	if out == nil do return false
	out^ = {}
	svc := physics_service()
	if svc == nil || svc.ragdoll_info == nil do return false
	return svc.ragdoll_info(ragdoll, out)
}

engine_physics_ragdoll_hit :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	origin: mth.Vec3,
	translation: mth.Vec3,
	out_bone: ^i32 = nil,
	out_hit: ^Physics_Ray_Hit = nil,
) -> bool {
	svc := physics_service()
	if svc == nil || svc.ragdoll_hit == nil do return false
	return svc.ragdoll_hit(ragdoll, origin, translation, out_bone, out_hit)
}

engine_physics_ragdoll_set_target :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	bone_index: i32,
	position: mth.Vec3,
	rotation: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0),
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.ragdoll_set_target == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.ragdoll_set_target(ragdoll, bone_index, position, rotation)
}

engine_physics_ragdoll_set_targets :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	targets: []Physics_Body_Target,
) -> u32 {
	if len(targets) == 0 do return 0
	svc := physics_service()
	if svc == nil || svc.ragdoll_set_targets == nil do return 0
	return svc.ragdoll_set_targets(ragdoll, raw_data(targets), u32(len(targets)))
}

engine_physics_ragdoll_sample_clip :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	clip_source: string,
	time: f32,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.ragdoll_sample_clip == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.ragdoll_sample_clip(ragdoll, clip_source, time)
}

engine_physics_physical_animation_create :: proc(
	desc: ^Physics_Ragdoll_Desc,
) -> (Physics_Ragdoll_Handle, Physics_Service_Result) {
	svc := physics_service()
	if svc == nil || svc.physical_animation_create == nil {
		return PHYSICS_RAGDOLL_HANDLE_INVALID, Physics_Service_Result {
			error = .Service_Missing,
			message = "BF_Box3D_Physics.World not registered",
		}
	}
	if desc == nil || len(desc.asset_source) == 0 {
		return PHYSICS_RAGDOLL_HANDLE_INVALID, Physics_Service_Result{error = .Invalid_Argument}
	}
	return svc.physical_animation_create(desc)
}

engine_physics_physical_animation_set :: proc(
	ragdoll: Physics_Ragdoll_Handle,
	strength: f32,
	damping: f32,
	kinematic: bool = false,
) -> Physics_Service_Result {
	svc := physics_service()
	if svc == nil || svc.physical_animation_configure == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.physical_animation_configure(ragdoll, strength, damping, kinematic)
}
