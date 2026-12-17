// Engine/src/Shared/Asset_Formats/bphys.odin
//
// .bphys (Bifrost Physics Asset) on-disk format + runtime reader.
//
// A physics asset is a reusable cooked rig: per-bone bodies, shapes, convex
// points, constraints, collision profiles and query-only hitboxes. It binds to
// a skeleton by `skeleton_hash` (the `.bSK` content id), so a rig cannot attach
// to the wrong skeleton.
//
// Sections:
//   1 STRINGS      body/profile names, import source
//   2 HEADER       BPHYS_Header
//   3 BODIES       BPHYS_Body[body_count], each with its shape span
//   4 SHAPES       BPHYS_Shape[shape_count], flat array
//   5 POINTS       [3]f32[point_count], shared convex hull points
//   6 CONSTRAINTS  BPHYS_Constraint[constraint_count]
//   7 PROFILES     BPHYS_Profile[profile_count]
//   8 IMPORT_SRC   BPHYS_Import_Source (optional)
//
// Shapes carry the same fields as the MapDB physics shape record so the
// runtime does not keep a third representation. Hitboxes are shapes flagged
// Query_Only.

package asset_formats

import "base:runtime"

BPHYS_MAGIC :: [4]u8{'B', 'P', 'H', 'Y'}

BPHYS_VERSION_MAJOR :: u32(1)
BPHYS_VERSION_MINOR :: u32(0)
BPHYS_VERSION_PATCH :: u32(0)

BPHYS_VERSION :: u32(
	(BPHYS_VERSION_MAJOR << 24) |
	(BPHYS_VERSION_MINOR << 16) |
	(BPHYS_VERSION_PATCH << 0),
)

BPHYS_FLAG_LITTLE_ENDIAN :: u32(1 << 0)
BPHYS_FLAG_HAS_HITBOXES   :: u32(1 << 1)

BPHYS_SECTION_NONE        :: u32(0)
BPHYS_SECTION_STRINGS     :: u32(1)
BPHYS_SECTION_HEADER      :: u32(2)
BPHYS_SECTION_BODIES      :: u32(3)
BPHYS_SECTION_SHAPES      :: u32(4)
BPHYS_SECTION_POINTS      :: u32(5)
BPHYS_SECTION_CONSTRAINTS :: u32(6)
BPHYS_SECTION_PROFILES    :: u32(7)
BPHYS_SECTION_IMPORT_SOURCE :: u32(8)

BPHYS_BONE_NONE :: u32(0xFFFFFFFF)

BPHYS_BODY_TYPE_STATIC    :: u8(0)
BPHYS_BODY_TYPE_KINEMATIC :: u8(1)
BPHYS_BODY_TYPE_DYNAMIC   :: u8(2)

// Shape type values match Core.Physics_Shape_Type.
BPHYS_SHAPE_SPHERE      :: u8(0)
BPHYS_SHAPE_CAPSULE     :: u8(1)
BPHYS_SHAPE_BOX         :: u8(2)
BPHYS_SHAPE_CONVEX      :: u8(3)
BPHYS_SHAPE_MESH        :: u8(4)
BPHYS_SHAPE_HEIGHTFIELD :: u8(5)
BPHYS_SHAPE_COMPOUND    :: u8(6)

// Shape flag bits match Core.Physics_Shape_Flag.
BPHYS_SHAPE_FLAG_SENSOR          :: u32(1 << 0)
BPHYS_SHAPE_FLAG_CONTACT_EVENTS  :: u32(1 << 1)
BPHYS_SHAPE_FLAG_HIT_EVENTS      :: u32(1 << 2)
BPHYS_SHAPE_FLAG_PRESOLVE_EVENTS :: u32(1 << 3)
BPHYS_SHAPE_FLAG_QUERY_ONLY      :: u32(1 << 4)

// Joint type values match Core.Physics_Joint_Type.
BPHYS_JOINT_FIXED    :: u8(0)
BPHYS_JOINT_DISTANCE :: u8(1)
BPHYS_JOINT_HINGE    :: u8(2)
BPHYS_JOINT_SLIDER   :: u8(3)
BPHYS_JOINT_BALL     :: u8(4)
BPHYS_JOINT_WHEEL    :: u8(5)
BPHYS_JOINT_MOTOR    :: u8(6)
BPHYS_JOINT_PARALLEL :: u8(7)
BPHYS_JOINT_FILTER   :: u8(8)

BPHYS_MAX_BODIES      :: 8192
BPHYS_MAX_SHAPES      :: 65536
BPHYS_MAX_CONSTRAINTS :: 16384
BPHYS_MAX_POINTS      :: 1 << 20
BPHYS_MAX_PROFILES    :: 1024
BPHYS_MAX_SHAPES_PER_BODY :: 8

BPHYS_Header :: struct #packed {
	skeleton_hash:    u64,
	body_count:       u32,
	shape_count:      u32,
	constraint_count: u32,
	point_count:      u32,
	profile_count:    u32,
	flags:            u32,
}

BPHYS_Import_Source :: struct #packed {
	source_offset: u32,
}

BPHYS_Body :: struct #packed {
	// bone_index is the skeleton joint index, or BPHYS_BONE_NONE for an
	// unbound helper body.
	bone_index:     u32,
	name_offset:    u32,
	body_type:      u8,
	flags:          u8,
	reserved:       u16,
	mass:           f32,
	linear_damping: f32,
	angular_damping: f32,
	gravity_scale:  f32,
	profile:        u32,
	shape_offset:   u32,
	shape_count:    u32,
	// Rest pose of the body in asset space (the joint world transform at
	// cook time). Runtime spawn applies the rig's root transform on top.
	position:       [3]f32,
	rotation:       [4]f32, // xyzw
}

BPHYS_Shape :: struct #packed {
	type:           u8,
	local_position: [3]f32,
	local_rotation: [4]f32,
	local_scale:    [3]f32,
	// sphere  params[0] = radius
	// capsule params[0] = radius, params[1] = half_height
	// box     params[0..2] = half extents
	params:         [8]f32,
	surface:        [4]f32, // friction, restitution, rolling friction, density
	filter:         [3]u64, // category bits, mask bits, group index
	flags:          u32, // Core.Physics_Shape_Flag bits
	point_offset:   u32,
	point_count:    u32,
}

BPHYS_Constraint :: struct #packed {
	body_a:               u32,
	body_b:               u32,
	joint_type:           u8,
	collide_connected:    u8,
	enable_limit:         u8,
	enable_motor:         u8,
	enable_spring:        u8,
	reserved:             [3]u8,
	local_position_a:     [3]f32,
	local_rotation_a:     [4]f32,
	local_position_b:     [3]f32,
	local_rotation_b:     [4]f32,
	lower_limit:          f32,
	upper_limit:          f32,
	motor_speed:          f32,
	max_motor_force:      f32,
	spring_hertz:         f32,
	spring_damping_ratio: f32,
	target_angle:         f32,
	length:               f32,
	min_length:           f32,
	max_length:           f32,
	break_force:          f32,
	break_torque:         f32,
}

BPHYS_Profile :: struct #packed {
	name_offset: u32,
	reserved:    u32,
	category:    u64,
	collides:    u64,
	blocks:      u64,
}

Bphys_View :: struct {
	container:            Container,
	header:               BPHYS_Header,
	strings:              []u8,
	bodies:               []BPHYS_Body,
	shapes:               []BPHYS_Shape,
	points:               [][3]f32,
	constraints:          []BPHYS_Constraint,
	profiles:             []BPHYS_Profile,
	has_import_source:    bool,
	import_source_offset: u32,
	allocator:            runtime.Allocator,
}

// Physics_Asset_View is the architecture name for the `.bphys` reader view.
Physics_Asset_View :: Bphys_View

bphys_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bphys_View, ok: bool) {
	container, parsed := container_parse(data, BPHYS_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BPHYS_VERSION_MAJOR {
		bphys_view_destroy(&view)
		return {}, false
	}

	if !read_struct_at(container_section(&container, BPHYS_SECTION_HEADER), &view.header) {
		bphys_view_destroy(&view)
		return {}, false
	}
	header := view.header
	if header.body_count > BPHYS_MAX_BODIES ||
	   header.shape_count > BPHYS_MAX_SHAPES ||
	   header.constraint_count > BPHYS_MAX_CONSTRAINTS ||
	   header.point_count > BPHYS_MAX_POINTS ||
	   header.profile_count > BPHYS_MAX_PROFILES {
		bphys_view_destroy(&view)
		return {}, false
	}

	if !bphys_copy_section(&container, BPHYS_SECTION_BODIES, int(header.body_count), &view.bodies, allocator) ||
	   !bphys_copy_section(&container, BPHYS_SECTION_SHAPES, int(header.shape_count), &view.shapes, allocator) ||
	   !bphys_copy_section(&container, BPHYS_SECTION_POINTS, int(header.point_count), &view.points, allocator) ||
	   !bphys_copy_section(&container, BPHYS_SECTION_CONSTRAINTS, int(header.constraint_count), &view.constraints, allocator) ||
	   !bphys_copy_section(&container, BPHYS_SECTION_PROFILES, int(header.profile_count), &view.profiles, allocator) {
		bphys_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BPHYS_SECTION_STRINGS)

	if import_bytes := container_section(&container, BPHYS_SECTION_IMPORT_SOURCE);
	   len(import_bytes) >= size_of(BPHYS_Import_Source) {
		import_record: BPHYS_Import_Source
		if read_struct_at(import_bytes, &import_record) {
			view.import_source_offset = import_record.source_offset
			view.has_import_source = true
		}
	}

	if !bphys_validate(&view) {
		bphys_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
bphys_copy_section :: proc(
	container: ^Container,
	id: u32,
	count: int,
	out: ^[]$T,
	allocator: runtime.Allocator,
) -> bool {
	bytes := container_section(container, id)
	if count == 0 {
		if len(bytes) != 0 do return false
		out^ = nil
		return true
	}
	if len(bytes) != count * size_of(T) do return false
	out^ = make([]T, count, allocator)
	runtime.mem_copy(raw_data(out^), raw_data(bytes), len(bytes))
	return true
}

@(private)
bphys_validate :: proc(view: ^Bphys_View) -> bool {
	if view == nil do return false
	for body in view.bodies {
		if body.body_type > BPHYS_BODY_TYPE_DYNAMIC do return false
		if int(body.shape_offset) > len(view.shapes) do return false
		if int(body.shape_offset) + int(body.shape_count) > len(view.shapes) do return false
		if body.shape_count > BPHYS_MAX_SHAPES_PER_BODY do return false
	}
	for shape in view.shapes {
		if shape.type > BPHYS_SHAPE_COMPOUND do return false
		if shape.point_count > 0 {
			if int(shape.point_offset) > len(view.points) do return false
			if int(shape.point_offset) + int(shape.point_count) > len(view.points) do return false
		}
	}
	for constraint in view.constraints {
		if constraint.joint_type > BPHYS_JOINT_FILTER do return false
		if int(constraint.body_a) >= len(view.bodies) do return false
		if int(constraint.body_b) >= len(view.bodies) do return false
		if constraint.body_a == constraint.body_b do return false
	}
	return true
}

bphys_view_destroy :: proc(view: ^Bphys_View) {
	if view == nil do return
	if view.bodies != nil do delete(view.bodies, view.allocator)
	if view.shapes != nil do delete(view.shapes, view.allocator)
	if view.points != nil do delete(view.points, view.allocator)
	if view.constraints != nil do delete(view.constraints, view.allocator)
	if view.profiles != nil do delete(view.profiles, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bphys_body_name :: #force_inline proc(view: ^Bphys_View, body_index: int) -> string {
	if view == nil || body_index < 0 || body_index >= len(view.bodies) do return ""
	return string_at(view.strings, view.bodies[body_index].name_offset)
}

bphys_body_shapes :: proc(view: ^Bphys_View, body_index: int) -> []BPHYS_Shape {
	if view == nil || body_index < 0 || body_index >= len(view.bodies) do return nil
	body := view.bodies[body_index]
	start := int(body.shape_offset)
	count := int(body.shape_count)
	if start < 0 || count < 0 || start + count > len(view.shapes) do return nil
	return view.shapes[start:start + count]
}

bphys_shape_points :: proc(view: ^Bphys_View, shape: BPHYS_Shape) -> [][3]f32 {
	if view == nil || shape.point_count == 0 do return nil
	start := int(shape.point_offset)
	count := int(shape.point_count)
	if start < 0 || count < 0 || start + count > len(view.points) do return nil
	return view.points[start:start + count]
}

bphys_profile_name :: #force_inline proc(view: ^Bphys_View, profile_index: int) -> string {
	if view == nil || profile_index < 0 || profile_index >= len(view.profiles) do return ""
	return string_at(view.strings, view.profiles[profile_index].name_offset)
}

bphys_import_source :: proc(view: ^Bphys_View) -> string {
	if view == nil || !view.has_import_source do return ""
	return string_at(view.strings, view.import_source_offset)
}

bphys_skeleton_matches :: #force_inline proc(view: ^Bphys_View, skeleton_hash: u64) -> bool {
	if view == nil || skeleton_hash == 0 do return false
	return view.header.skeleton_hash == skeleton_hash
}

bphys_has_hitboxes :: proc(view: ^Bphys_View) -> bool {
	if view == nil do return false
	if (view.header.flags & BPHYS_FLAG_HAS_HITBOXES) != 0 do return true
	for shape in view.shapes {
		if (shape.flags & BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0 do return true
	}
	return false
}

bphys_shape_is_query_only :: #force_inline proc(shape: BPHYS_Shape) -> bool {
	return (shape.flags & BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0
}
