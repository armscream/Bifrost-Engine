// Engine/src/Shared/Asset_Formats/bflight.odin
//
// .bflight (Bifrost Flight Asset) on-disk format and runtime reader. One format
// covers fixed-wing, helicopter, VTOL, spacecraft and hybrid craft via a flat
// list of force-source records, shared curve tables and optional sections.
//
// Sections:
//   1 STRINGS
//   2 HEADER        BFLT_Header
//   3 SOURCES       BFLT_Source[source_count]
//   4 CURVES        BFLT_Curve[curve_count]
//   5 CURVE_POINTS  BFLT_Curve_Point[curve_point_count]
//   6 CONTROLS      BFLT_Control[control_count] (optional)
//   7 STABILITY     BFLT_Stability (optional)
//   8 ENVIRONMENT   BFLT_Environment (optional)
//   9 GEAR          BFLT_Gear[gear_count] (optional)
//  10 IMPORT_SOURCE BPHYS_Import_Source (optional)
package asset_formats

import "base:runtime"

BFLT_MAGIC :: [4]u8{'B', 'F', 'L', 'T'}

BFLT_VERSION_MAJOR :: u32(1)
BFLT_VERSION_MINOR :: u32(0)
BFLT_VERSION_PATCH :: u32(0)
BFLT_VERSION :: u32(
	(BFLT_VERSION_MAJOR << 24) |
	(BFLT_VERSION_MINOR << 16) |
	(BFLT_VERSION_PATCH << 0),
)

BFLT_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BFLT_SECTION_NONE          :: u32(0)
BFLT_SECTION_STRINGS       :: u32(1)
BFLT_SECTION_HEADER        :: u32(2)
BFLT_SECTION_SOURCES       :: u32(3)
BFLT_SECTION_CURVES        :: u32(4)
BFLT_SECTION_CURVE_POINTS  :: u32(5)
BFLT_SECTION_CONTROLS      :: u32(6)
BFLT_SECTION_STABILITY     :: u32(7)
BFLT_SECTION_ENVIRONMENT   :: u32(8)
BFLT_SECTION_GEAR          :: u32(9)
BFLT_SECTION_IMPORT_SOURCE :: u32(10)

BFLT_MAX_SOURCES      :: 32
BFLT_MAX_CURVES       :: 32
BFLT_MAX_CURVE_POINTS :: 256
BFLT_MAX_CONTROLS     :: 32
BFLT_MAX_GEAR         :: 8
BFLT_CURVE_NONE       :: u32(0xFFFFFFFF)

// Flight_Class is advisory; runtime evaluation always uses the source list.
Flight_Class :: enum u8 {
	Fixed_Wing = 0,
	Helicopter = 1,
	VTOL       = 2,
	Spacecraft = 3,
	Hybrid     = 4,
}

Flight_Source_Type :: enum u8 {
	Aero_Surface   = 0,
	Rotor          = 1,
	Lift_Fan       = 2,
	Thruster       = 3,
	RCS_Nozzle     = 4,
	Reaction_Wheel = 5,
	Parachute      = 6,
	Ground_Effect  = 7,
}

BFLT_SOURCE_FLAG_TORQUE :: u8(1 << 0)
BFLT_SOURCE_FLAG_DISABLED :: u8(1 << 1)

BFLT_CONTROL_NONE       :: u8(0)
BFLT_CONTROL_THROTTLE   :: u8(1)
BFLT_CONTROL_PITCH      :: u8(2)
BFLT_CONTROL_ROLL       :: u8(3)
BFLT_CONTROL_YAW        :: u8(4)
BFLT_CONTROL_COLLECTIVE :: u8(5)
BFLT_CONTROL_CYCLIC_X   :: u8(6)
BFLT_CONTROL_CYCLIC_Y   :: u8(7)

BFLT_STABILITY_FLAG_FLY_BY_WIRE :: u32(1 << 0)
BFLT_STABILITY_FLAG_AUTO_LEVEL  :: u32(1 << 1)
BFLT_STABILITY_FLAG_ASSIST      :: u32(1 << 2)

BFLT_CURVE_LIFT       :: u8(0)
BFLT_CURVE_DRAG       :: u8(1)
BFLT_CURVE_THRUST     :: u8(2)
BFLT_CURVE_ROTOR      :: u8(3)
BFLT_CURVE_TORQUE     :: u8(4)
BFLT_CURVE_PITCH      :: u8(5)
BFLT_CURVE_DEPLOYMENT :: u8(6)

BFLT_GEAR_FLAG_BRAKE :: u32(1 << 0)
BFLT_GEAR_FLAG_STEER :: u32(1 << 1)
BFLT_GEAR_FLAG_SKID  :: u32(1 << 2)

BFLT_Header :: struct #packed {
	flight_class:    u8,
	flags:           u8,
	source_count:    u16,
	curve_count:     u32,
	control_count:   u32,
	gear_count:      u32,
	mass:            f32,
	center_of_mass:  [3]f32,
	inertia:         [9]f32,
	half_extents:    [3]f32,
	linear_damping:  f32,
	angular_damping: f32,
	reserved:        u32,
}

BFLT_Source :: struct #packed {
	type:            u8,
	flags:           u8,
	reserved:        u16,
	name_offset:     u32,
	local_position:  [3]f32,
	local_rotation:  [4]f32, // xyzw
	local_axis:      [3]f32,
	radius:          f32,
	area:            f32,
	span:            f32,
	chord:           f32,
	max_thrust:      f32,
	airspeed_ref:    f32,
	control_scale:   f32,
	control_channel: u8,
	reserved_channel: [3]u8,
	lift_curve:      u32,
	drag_curve:      u32,
	thrust_curve:    u32,
	torque_curve:    u32,
	params:          [4]f32,
}

BFLT_Curve :: struct #packed {
	kind:         u8,
	dimension:    u8,
	reserved:     [2]u8,
	point_count:  u32,
	point_offset: u32,
}

BFLT_Curve_Point :: struct #packed {
	x: f32,
	y: f32,
}

BFLT_Control :: struct #packed {
	axis:          u8,
	inverted:      u8,
	source_axis:   u8,
	reserved:      u8,
	source_index:  u32,
	rate:          f32,
	limit:         f32,
	scale:         f32,
	trim:          f32,
	source_offset: [3]f32,
}

BFLT_Stability :: struct #packed {
	angular_damping: [3]f32,
	rate_limit:      [3]f32,
	assist_gain:     [3]f32,
	flags:           u32,
	max_g:           f32,
	reserved:        [2]f32,
}

BFLT_Environment :: struct #packed {
	air_density:            f32,
	wind:                   [3]f32,
	altitude_density_scale: f32,
	altitude_ref:           f32,
	turbulence:             f32,
	spaceflight:            u8,
	reserved:               [3]u8,
}

BFLT_Gear :: struct #packed {
	name_offset:   u32,
	flags:         u32,
	local_position: [3]f32,
	spring_hertz:  f32,
	damping_ratio: f32,
	max_travel:    f32,
	brake_torque:  f32,
}

Bflight_View :: struct {
	container:            Container,
	header:               BFLT_Header,
	strings:              []u8,
	sources:              []BFLT_Source,
	curves:               []BFLT_Curve,
	curve_points:         []BFLT_Curve_Point,
	controls:             []BFLT_Control,
	stability:            BFLT_Stability,
	environment:          BFLT_Environment,
	has_environment:      bool,
	gear:                 []BFLT_Gear,
	has_import_source:    bool,
	import_source_offset: u32,
	allocator:            runtime.Allocator,
}

Flight_Asset_View :: Bflight_View

bflight_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bflight_View, ok: bool) {
	container, parsed := container_parse(data, BFLT_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BFLT_VERSION_MAJOR {
		bflight_view_destroy(&view)
		return {}, false
	}
	if !read_struct_at(container_section(&container, BFLT_SECTION_HEADER), &view.header) {
		bflight_view_destroy(&view)
		return {}, false
	}
	header := view.header
	if header.flight_class > u8(Flight_Class.Hybrid) ||
	   header.source_count > BFLT_MAX_SOURCES ||
	   header.curve_count > BFLT_MAX_CURVES ||
	   header.control_count > BFLT_MAX_CONTROLS ||
	   header.gear_count > BFLT_MAX_GEAR ||
	   header.reserved != 0 {
		bflight_view_destroy(&view)
		return {}, false
	}
	point_count := 0
	for i in 0 ..< len(container.sections) {
		section := container.sections[i]
		if section.id == BFLT_SECTION_CURVE_POINTS {
			if len(section.data) % size_of(BFLT_Curve_Point) != 0 {
				bflight_view_destroy(&view)
				return {}, false
			}
			point_count = len(section.data) / size_of(BFLT_Curve_Point)
		}
	}
	if point_count > BFLT_MAX_CURVE_POINTS {
		bflight_view_destroy(&view)
		return {}, false
	}
	if !bflight_copy_section(&container, BFLT_SECTION_SOURCES, int(header.source_count), &view.sources, allocator) ||
	   !bflight_copy_section(&container, BFLT_SECTION_CURVES, int(header.curve_count), &view.curves, allocator) ||
	   !bflight_copy_section(&container, BFLT_SECTION_CURVE_POINTS, point_count, &view.curve_points, allocator) ||
	   !bflight_copy_section(&container, BFLT_SECTION_CONTROLS, int(header.control_count), &view.controls, allocator) ||
	   !bflight_copy_section(&container, BFLT_SECTION_GEAR, int(header.gear_count), &view.gear, allocator) {
		bflight_view_destroy(&view)
		return {}, false
	}
	if stability_bytes := container_section(&container, BFLT_SECTION_STABILITY);
	   len(stability_bytes) >= size_of(BFLT_Stability) {
		_ = read_struct_at(stability_bytes, &view.stability)
	}
	if env_bytes := container_section(&container, BFLT_SECTION_ENVIRONMENT);
	   len(env_bytes) >= size_of(BFLT_Environment) {
		if read_struct_at(env_bytes, &view.environment) {
			view.has_environment = true
		}
	}
	view.strings = container_section(&container, BFLT_SECTION_STRINGS)
	if import_bytes := container_section(&container, BFLT_SECTION_IMPORT_SOURCE);
	   len(import_bytes) >= size_of(BPHYS_Import_Source) {
		import_record: BPHYS_Import_Source
		if read_struct_at(import_bytes, &import_record) {
			view.import_source_offset = import_record.source_offset
			view.has_import_source = true
		}
	}
	if !bflight_validate(&view) {
		bflight_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
bflight_copy_section :: proc(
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
bflight_validate :: proc(view: ^Bflight_View) -> bool {
	if view == nil do return false
	if view.header.source_count != u16(len(view.sources)) do return false
	if view.header.curve_count != u32(len(view.curves)) do return false
	if view.header.control_count != u32(len(view.controls)) do return false
	if view.header.gear_count != u32(len(view.gear)) do return false
	for source in view.sources {
		if source.type > u8(Flight_Source_Type.Ground_Effect) do return false
		if source.lift_curve != 0xFFFFFFFF && int(source.lift_curve) >= len(view.curves) do return false
		if source.drag_curve != 0xFFFFFFFF && int(source.drag_curve) >= len(view.curves) do return false
		if source.thrust_curve != 0xFFFFFFFF && int(source.thrust_curve) >= len(view.curves) do return false
		if source.torque_curve != 0xFFFFFFFF && int(source.torque_curve) >= len(view.curves) do return false
	}
	for curve in view.curves {
		if int(curve.point_offset) > len(view.curve_points) do return false
		if int(curve.point_offset) + int(curve.point_count) > len(view.curve_points) do return false
	}
	return true
}

bflight_view_destroy :: proc(view: ^Bflight_View) {
	if view == nil do return
	if view.sources != nil do delete(view.sources, view.allocator)
	if view.curves != nil do delete(view.curves, view.allocator)
	if view.curve_points != nil do delete(view.curve_points, view.allocator)
	if view.controls != nil do delete(view.controls, view.allocator)
	if view.gear != nil do delete(view.gear, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bflight_source_name :: proc(view: ^Bflight_View, source_index: int) -> string {
	if view == nil || source_index < 0 || source_index >= len(view.sources) do return ""
	return string_at(view.strings, view.sources[source_index].name_offset)
}

bflight_gear_name :: proc(view: ^Bflight_View, gear_index: int) -> string {
	if view == nil || gear_index < 0 || gear_index >= len(view.gear) do return ""
	return string_at(view.strings, view.gear[gear_index].name_offset)
}

bflight_import_source :: proc(view: ^Bflight_View) -> string {
	if view == nil || !view.has_import_source do return ""
	return string_at(view.strings, view.import_source_offset)
}

bflight_curve_points :: proc(view: ^Bflight_View, curve_index: int) -> []BFLT_Curve_Point {
	if view == nil || curve_index < 0 || curve_index >= len(view.curves) do return nil
	curve := view.curves[curve_index]
	start := int(curve.point_offset)
	count := int(curve.point_count)
	if start < 0 || count < 0 || start + count > len(view.curve_points) do return nil
	return view.curve_points[start:start + count]
}

bflight_curve_sample :: proc(view: ^Bflight_View, curve_index: int, x: f32, fallback := f32(0)) -> f32 {
	if view == nil || int(curve_index) >= len(view.curves) do return fallback
	points := bflight_curve_points(view, int(curve_index))
	if len(points) == 0 do return fallback
	if x <= points[0].x do return points[0].y
	if x >= points[len(points) - 1].x do return points[len(points) - 1].y
	for i in 1 ..< len(points) {
		a := points[i - 1]
		b := points[i]
		if x <= b.x {
			span := b.x - a.x
			if abs(span) <= 1e-6 do return b.y
			t := (x - a.x) / span
			return a.y + (b.y - a.y) * t
		}
	}
	return points[len(points) - 1].y
}

bflight_find_control :: proc(view: ^Bflight_View, axis: u8) -> (BFLT_Control, bool) {
	if view == nil do return {}, false
	for control in view.controls {
		if control.axis == axis do return control, true
	}
	return {}, false
}
