// Engine/src/Shared/Asset_Formats/bvehicle.odin
//
// .bvehicle (Bifrost Vehicle Asset) on-disk format and runtime reader.
//
// Sections:
//   1 STRINGS
//   2 HEADER       BVEH_Header
//   3 CHASSIS      BPHYS_Shape[chassis_shape_count]
//   4 WHEELS       BVEH_Wheel[wheel_count]
//   5 ENGINE       BVEH_Engine
//   6 TIRES        BVEH_Tire
//   7 SURFACES     BVEH_Surface[surface_count]
//   8 AERO         BVEH_Aero
//   9 CURVES       BVEH_Curve[curve_count]
//  10 CURVE_POINTS BVEH_Curve_Point[curve_point_count]
//  11 IMPORT_SRC   BPHYS_Import_Source (optional)
package asset_formats

import "base:runtime"

BVEH_MAGIC :: [4]u8{'B', 'V', 'E', 'H'}

BVEH_VERSION_MAJOR :: u32(1)
BVEH_VERSION_MINOR :: u32(0)
BVEH_VERSION_PATCH :: u32(0)
BVEH_VERSION :: u32(
	(BVEH_VERSION_MAJOR << 24) |
	(BVEH_VERSION_MINOR << 16) |
	(BVEH_VERSION_PATCH << 0),
)

BVEH_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BVEH_SECTION_NONE         :: u32(0)
BVEH_SECTION_STRINGS      :: u32(1)
BVEH_SECTION_HEADER       :: u32(2)
BVEH_SECTION_CHASSIS      :: u32(3)
BVEH_SECTION_WHEELS       :: u32(4)
BVEH_SECTION_ENGINE       :: u32(5)
BVEH_SECTION_TIRES        :: u32(6)
BVEH_SECTION_SURFACES     :: u32(7)
BVEH_SECTION_AERO         :: u32(8)
BVEH_SECTION_CURVES       :: u32(9)
BVEH_SECTION_CURVE_POINTS :: u32(10)
BVEH_SECTION_IMPORT_SOURCE :: u32(11)

BVEH_MAX_WHEELS         :: 8
BVEH_MAX_CHASSIS_SHAPES :: 8
BVEH_MAX_SURFACES       :: 16
BVEH_MAX_CURVES         :: 16
BVEH_MAX_CURVE_POINTS   :: 256
BVEH_MAX_GEARS          :: 8
BVEH_CURVE_NONE         :: u32(0xFFFFFFFF)

BVEH_WHEEL_FLAG_DRIVE     :: u32(1 << 0)
BVEH_WHEEL_FLAG_STEER     :: u32(1 << 1)
BVEH_WHEEL_FLAG_BRAKE     :: u32(1 << 2)
BVEH_WHEEL_FLAG_HANDBRAKE :: u32(1 << 3)

BVEH_CURVE_TORQUE       :: u8(0)
BVEH_CURVE_TIRE_FRICTION :: u8(1)
BVEH_CURVE_TIRE_LOAD    :: u8(2)

BVEH_Header :: struct #packed {
	flags:               u32,
	wheel_count:         u32,
	chassis_shape_count: u32,
	surface_count:       u32,
	curve_count:         u32,
	curve_point_count:   u32,
	mass:                f32,
	center_of_mass:      [3]f32,
	inertia:             [9]f32,
	weight_front:        f32,
	weight_rear:         f32,
	linear_damping:      f32,
	angular_damping:     f32,
	reserved:            u32,
}

BVEH_Wheel :: struct #packed {
	name_offset:          u32,
	flags:                u32,
	local_mount:          [3]f32,
	suspension_axis:      [3]f32,
	radius:               f32,
	width:                f32,
	unsprung_mass:        f32,
	wheel_inertia:        f32,
	spring_hertz:         f32,
	damping_ratio:        f32,
	lower_limit:          f32,
	upper_limit:          f32,
	steer_limit:          f32,
	steer_hertz:          f32,
	steer_damping_ratio:  f32,
	max_steer_torque:     f32,
}

BVEH_Engine :: struct #packed {
	max_torque:       f32,
	idle_rpm:         f32,
	max_rpm:          f32,
	final_drive:      f32,
	clutch:           f32,
	differential:     f32,
	brake_torque:     f32,
	handbrake_torque: f32,
	turbo_gain:       f32,
	supercharge_gain: f32,
	gear_count:       u32,
	gears:            [BVEH_MAX_GEARS]f32,
	torque_curve:     u32,
	reserved:         u32,
}

BVEH_Tire :: struct #packed {
	friction:               f32,
	longitudinal_stiffness: f32,
	lateral_stiffness:      f32,
	peak_slip:              f32,
	load_sensitivity:       f32,
	rolling_resistance:     f32,
	peak_slip_angle:        f32,
	friction_curve:         u32,
	load_curve:             u32,
	reserved:               u32,
}

BVEH_Surface :: struct #packed {
	name_offset:        u32,
	material_id:        u32,
	friction_scale:     f32,
	rolling_resistance: f32,
	sinkage:            f32,
	deformation:        f32,
	drag:               f32,
	reserved:           u32,
}

BVEH_Aero :: struct #packed {
	drag:             f32,
	downforce:        f32,
	frontal_area:     f32,
	side_force:       f32,
	downforce_front:  f32,
	downforce_rear:   f32,
	anti_roll_front:  f32,
	anti_roll_rear:   f32,
}

BVEH_Curve :: struct #packed {
	kind:         u8,
	dimension:    u8,
	reserved:     [2]u8,
	point_count:  u32,
	point_offset: u32,
}

BVEH_Curve_Point :: struct #packed {
	x: f32,
	y: f32,
}

Bvehicle_View :: struct {
	container:            Container,
	header:               BVEH_Header,
	strings:              []u8,
	chassis:              []BPHYS_Shape,
	wheels:               []BVEH_Wheel,
	engine:               BVEH_Engine,
	tire:                 BVEH_Tire,
	surfaces:             []BVEH_Surface,
	aero:                 BVEH_Aero,
	curves:               []BVEH_Curve,
	curve_points:         []BVEH_Curve_Point,
	has_import_source:    bool,
	import_source_offset: u32,
	allocator:            runtime.Allocator,
}

Vehicle_Asset_View :: Bvehicle_View

bvehicle_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bvehicle_View, ok: bool) {
	container, parsed := container_parse(data, BVEH_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BVEH_VERSION_MAJOR {
		bvehicle_view_destroy(&view)
		return {}, false
	}
	if !read_struct_at(container_section(&container, BVEH_SECTION_HEADER), &view.header) {
		bvehicle_view_destroy(&view)
		return {}, false
	}
	header := view.header
	if header.wheel_count > BVEH_MAX_WHEELS ||
	   header.chassis_shape_count > BVEH_MAX_CHASSIS_SHAPES ||
	   header.surface_count > BVEH_MAX_SURFACES ||
	   header.curve_count > BVEH_MAX_CURVES ||
	   header.curve_point_count > BVEH_MAX_CURVE_POINTS ||
	   header.reserved != 0 {
		bvehicle_view_destroy(&view)
		return {}, false
	}
	if !bvehicle_copy_section(&container, BVEH_SECTION_CHASSIS, int(header.chassis_shape_count), &view.chassis, allocator) ||
	   !bvehicle_copy_section(&container, BVEH_SECTION_WHEELS, int(header.wheel_count), &view.wheels, allocator) ||
	   !bvehicle_copy_section(&container, BVEH_SECTION_SURFACES, int(header.surface_count), &view.surfaces, allocator) ||
	   !bvehicle_copy_section(&container, BVEH_SECTION_CURVES, int(header.curve_count), &view.curves, allocator) ||
	   !bvehicle_copy_section(&container, BVEH_SECTION_CURVE_POINTS, int(header.curve_point_count), &view.curve_points, allocator) {
		bvehicle_view_destroy(&view)
		return {}, false
	}
	if !bvehicle_read_struct(&container, BVEH_SECTION_ENGINE, &view.engine) ||
	   !bvehicle_read_struct(&container, BVEH_SECTION_TIRES, &view.tire) ||
	   !bvehicle_read_struct(&container, BVEH_SECTION_AERO, &view.aero) {
		bvehicle_view_destroy(&view)
		return {}, false
	}
	view.strings = container_section(&container, BVEH_SECTION_STRINGS)
	if import_bytes := container_section(&container, BVEH_SECTION_IMPORT_SOURCE);
	   len(import_bytes) >= size_of(BPHYS_Import_Source) {
		import_record: BPHYS_Import_Source
		if read_struct_at(import_bytes, &import_record) {
			view.import_source_offset = import_record.source_offset
			view.has_import_source = true
		}
	}
	if !bvehicle_validate(&view) {
		bvehicle_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
bvehicle_copy_section :: proc(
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
bvehicle_read_struct :: proc(container: ^Container, id: u32, out: ^$T) -> bool {
	bytes := container_section(container, id)
	if len(bytes) < size_of(T) do return false
	return read_struct_at(bytes, out)
}

@(private)
bvehicle_validate :: proc(view: ^Bvehicle_View) -> bool {
	if view == nil do return false
	if view.header.reserved != 0 do return false
	if view.header.wheel_count != u32(len(view.wheels)) do return false
	if view.header.chassis_shape_count != u32(len(view.chassis)) do return false
	if view.header.surface_count != u32(len(view.surfaces)) do return false
	if view.engine.gear_count > BVEH_MAX_GEARS do return false
	for shape in view.chassis {
		if shape.type > BPHYS_SHAPE_COMPOUND do return false
		if shape.point_count > 0 do return false
	}
	for curve in view.curves {
		if int(curve.point_offset) > len(view.curve_points) do return false
		if int(curve.point_offset) + int(curve.point_count) > len(view.curve_points) do return false
	}
	return true
}

bvehicle_view_destroy :: proc(view: ^Bvehicle_View) {
	if view == nil do return
	if view.chassis != nil do delete(view.chassis, view.allocator)
	if view.wheels != nil do delete(view.wheels, view.allocator)
	if view.surfaces != nil do delete(view.surfaces, view.allocator)
	if view.curves != nil do delete(view.curves, view.allocator)
	if view.curve_points != nil do delete(view.curve_points, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bvehicle_wheel_name :: proc(view: ^Bvehicle_View, wheel_index: int) -> string {
	if view == nil || wheel_index < 0 || wheel_index >= len(view.wheels) do return ""
	return string_at(view.strings, view.wheels[wheel_index].name_offset)
}

bvehicle_surface_name :: proc(view: ^Bvehicle_View, surface_index: int) -> string {
	if view == nil || surface_index < 0 || surface_index >= len(view.surfaces) do return ""
	return string_at(view.strings, view.surfaces[surface_index].name_offset)
}

bvehicle_import_source :: proc(view: ^Bvehicle_View) -> string {
	if view == nil || !view.has_import_source do return ""
	return string_at(view.strings, view.import_source_offset)
}

bvehicle_wheel_drives :: #force_inline proc(wheel: BVEH_Wheel) -> bool {
	return (wheel.flags & BVEH_WHEEL_FLAG_DRIVE) != 0
}

bvehicle_wheel_steers :: #force_inline proc(wheel: BVEH_Wheel) -> bool {
	return (wheel.flags & BVEH_WHEEL_FLAG_STEER) != 0
}

bvehicle_wheel_brakes :: #force_inline proc(wheel: BVEH_Wheel) -> bool {
	return (wheel.flags & (BVEH_WHEEL_FLAG_BRAKE | BVEH_WHEEL_FLAG_HANDBRAKE)) != 0
}

bvehicle_curve_points :: proc(view: ^Bvehicle_View, curve_index: int) -> []BVEH_Curve_Point {
	if view == nil || curve_index < 0 || curve_index >= len(view.curves) do return nil
	curve := view.curves[curve_index]
	start := int(curve.point_offset)
	count := int(curve.point_count)
	if start < 0 || count < 0 || start + count > len(view.curve_points) do return nil
	return view.curve_points[start:start + count]
}

bvehicle_curve_sample :: proc(view: ^Bvehicle_View, curve_index: int, x: f32, fallback := f32(0)) -> f32 {
	points := bvehicle_curve_points(view, curve_index)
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

bvehicle_surface_by_material :: proc(view: ^Bvehicle_View, material_id: u32) -> (BVEH_Surface, bool) {
	if view == nil do return {}, false
	for surface in view.surfaces {
		if surface.material_id == material_id do return surface, true
	}
	return {}, false
}
