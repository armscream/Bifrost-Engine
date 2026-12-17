// Engine/src/Tools/asset_cook/bvehicle_write.odin
//
// Cook-side `.bvehicle` writer and default vehicle document builder.
package asset_cook

import "core:fmt"
import "core:mem"
import "core:strings"

import formats "../../Shared/Asset_Formats"

Cook_Vehicle_Wheel :: struct {
	name:                string,
	flags:               u32,
	local_mount:         [3]f32,
	suspension_axis:     [3]f32,
	radius:              f32,
	width:               f32,
	unsprung_mass:       f32,
	wheel_inertia:       f32,
	spring_hertz:        f32,
	damping_ratio:       f32,
	lower_limit:         f32,
	upper_limit:         f32,
	steer_limit:         f32,
	steer_hertz:         f32,
	steer_damping_ratio: f32,
	max_steer_torque:    f32,
}

Cook_Vehicle_Surface :: struct {
	name:               string,
	material_id:        u32,
	friction_scale:     f32,
	rolling_resistance: f32,
	sinkage:            f32,
	deformation:        f32,
	drag:               f32,
}

Cook_Vehicle_Header :: struct {
	mass:            f32,
	center_of_mass:  [3]f32,
	inertia:         [9]f32,
	weight_front:    f32,
	weight_rear:     f32,
	linear_damping:  f32,
	angular_damping: f32,
}

Cook_Vehicle_Asset :: struct {
	header:        Cook_Vehicle_Header,
	flags:         u32,
	import_source: string,
	chassis:       []formats.BPHYS_Shape,
	wheels:        []Cook_Vehicle_Wheel,
	engine:        formats.BVEH_Engine,
	tire:          formats.BVEH_Tire,
	surfaces:      []Cook_Vehicle_Surface,
	aero:          formats.BVEH_Aero,
	curves:        []formats.BVEH_Curve,
	curve_points:  []formats.BVEH_Curve_Point,
}

cook_vehicle_asset_destroy :: proc(asset: ^Cook_Vehicle_Asset, allocator := context.allocator) {
	if asset == nil do return
	for wheel in asset.wheels {
		if len(wheel.name) > 0 do delete(wheel.name, allocator)
	}
	for surface in asset.surfaces {
		if len(surface.name) > 0 do delete(surface.name, allocator)
	}
	if len(asset.import_source) > 0 do delete(asset.import_source, allocator)
	if asset.chassis != nil do delete(asset.chassis, allocator)
	if asset.wheels != nil do delete(asset.wheels, allocator)
	if asset.surfaces != nil do delete(asset.surfaces, allocator)
	if asset.curves != nil do delete(asset.curves, allocator)
	if asset.curve_points != nil do delete(asset.curve_points, allocator)
	asset^ = {}
}

@(private)
bvehicle_add_string :: proc(buf: ^[dynamic]u8, text: string) -> u32 {
	if len(text) == 0 do return 0
	offset := u32(len(buf))
	append(buf, ..transmute([]u8)text)
	append(buf, 0)
	return offset
}

cook_write_bvehicle :: proc(output_path: string, asset: ^Cook_Vehicle_Asset) -> Write_Result {
	if asset == nil do return {false, "nil vehicle asset"}
	if len(asset.wheels) > formats.BVEH_MAX_WHEELS do return {false, "vehicle exceeds wheel cap"}
	if len(asset.chassis) > formats.BVEH_MAX_CHASSIS_SHAPES do return {false, "vehicle exceeds chassis shape cap"}
	if len(asset.surfaces) > formats.BVEH_MAX_SURFACES do return {false, "vehicle exceeds surface cap"}
	if len(asset.curves) > formats.BVEH_MAX_CURVES do return {false, "vehicle exceeds curve cap"}
	if len(asset.curve_points) > formats.BVEH_MAX_CURVE_POINTS do return {false, "vehicle exceeds curve point cap"}
	if asset.engine.gear_count > formats.BVEH_MAX_GEARS do return {false, "vehicle exceeds gear cap"}
	for curve in asset.curves {
		if int(curve.point_offset) + int(curve.point_count) > len(asset.curve_points) {
			return {false, "vehicle curve range out of bounds"}
		}
	}
	for shape in asset.chassis {
		if shape.type > formats.BPHYS_SHAPE_COMPOUND do return {false, "vehicle chassis shape type invalid"}
	}

	strings_buf: [dynamic]u8
	defer delete(strings_buf)
	append(&strings_buf, 0)

	wheels := make([]formats.BVEH_Wheel, len(asset.wheels), context.allocator)
	defer delete(wheels)
	for wheel, i in asset.wheels {
		wheels[i] = formats.BVEH_Wheel {
			name_offset         = bvehicle_add_string(&strings_buf, wheel.name),
			flags               = wheel.flags,
			local_mount         = wheel.local_mount,
			suspension_axis     = wheel.suspension_axis,
			radius              = wheel.radius,
			width               = wheel.width,
			unsprung_mass       = wheel.unsprung_mass,
			wheel_inertia       = wheel.wheel_inertia,
			spring_hertz        = wheel.spring_hertz,
			damping_ratio       = wheel.damping_ratio,
			lower_limit         = wheel.lower_limit,
			upper_limit         = wheel.upper_limit,
			steer_limit         = wheel.steer_limit,
			steer_hertz         = wheel.steer_hertz,
			steer_damping_ratio = wheel.steer_damping_ratio,
			max_steer_torque    = wheel.max_steer_torque,
		}
	}

	surfaces := make([]formats.BVEH_Surface, len(asset.surfaces), context.allocator)
	defer delete(surfaces)
	for surface, i in asset.surfaces {
		surfaces[i] = formats.BVEH_Surface {
			name_offset        = bvehicle_add_string(&strings_buf, surface.name),
			material_id        = surface.material_id,
			friction_scale     = surface.friction_scale,
			rolling_resistance = surface.rolling_resistance,
			sinkage            = surface.sinkage,
			deformation        = surface.deformation,
			drag               = surface.drag,
		}
	}

	import_record: formats.BPHYS_Import_Source
	has_import_source := len(asset.import_source) > 0
	if has_import_source do import_record.source_offset = bvehicle_add_string(&strings_buf, asset.import_source)

	header := formats.BVEH_Header {
		flags               = formats.BVEH_FLAG_LITTLE_ENDIAN | asset.flags,
		wheel_count         = u32(len(asset.wheels)),
		chassis_shape_count = u32(len(asset.chassis)),
		surface_count       = u32(len(asset.surfaces)),
		curve_count         = u32(len(asset.curves)),
		curve_point_count   = u32(len(asset.curve_points)),
		mass                = asset.header.mass,
		center_of_mass      = asset.header.center_of_mass,
		inertia             = asset.header.inertia,
		weight_front        = asset.header.weight_front,
		weight_rear         = asset.header.weight_rear,
		linear_damping      = asset.header.linear_damping,
		angular_damping     = asset.header.angular_damping,
	}

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BVEH_SECTION_STRINGS, data = strings_buf[:]},
		formats.Container_Section_Data{id = formats.BVEH_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		formats.Container_Section_Data{id = formats.BVEH_SECTION_ENGINE, data = mem.ptr_to_bytes(&asset.engine)},
		formats.Container_Section_Data{id = formats.BVEH_SECTION_TIRES, data = mem.ptr_to_bytes(&asset.tire)},
		formats.Container_Section_Data{id = formats.BVEH_SECTION_AERO, data = mem.ptr_to_bytes(&asset.aero)},
	)
	if len(asset.chassis) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BVEH_SECTION_CHASSIS, data = mem.slice_to_bytes(asset.chassis),
	})
	if len(wheels) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BVEH_SECTION_WHEELS, data = mem.slice_to_bytes(wheels),
	})
	if len(surfaces) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BVEH_SECTION_SURFACES, data = mem.slice_to_bytes(surfaces),
	})
	if len(asset.curves) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BVEH_SECTION_CURVES, data = mem.slice_to_bytes(asset.curves),
	})
	if len(asset.curve_points) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BVEH_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(asset.curve_points),
	})
	if has_import_source do append(&sections, formats.Container_Section_Data {
		id = formats.BVEH_SECTION_IMPORT_SOURCE, data = mem.ptr_to_bytes(&import_record),
	})

	if !formats.container_write_file(
		output_path,
		formats.BVEH_MAGIC,
		formats.BVEH_VERSION,
		formats.BVEH_FLAG_LITTLE_ENDIAN,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}
	return {true, "ok"}
}

cook_generate_default_vehicle :: proc(allocator := context.allocator) -> Cook_Vehicle_Asset {
	chassis := make([]formats.BPHYS_Shape, 1, allocator)
	chassis[0] = formats.BPHYS_Shape {
		type           = formats.BPHYS_SHAPE_BOX,
		local_rotation = {0, 0, 0, 1},
		local_scale    = {1, 1, 1},
		params         = {0.9, 0.35, 2.0, 0, 0, 0, 0, 0},
		surface        = {0.8, 0.05, 0, 1},
		filter         = {1, ~u64(0), 0},
	}

	wheels := make([]Cook_Vehicle_Wheel, 4, allocator)
	wheel_defs := [4]struct {
		name:  string,
		mount: [3]f32,
		flags: u32,
		steer: f32,
	} {
		{"front_left",  {-0.85, -0.15, 1.35},  formats.BVEH_WHEEL_FLAG_STEER | formats.BVEH_WHEEL_FLAG_BRAKE, 0.55},
		{"front_right", {0.85, -0.15, 1.35},   formats.BVEH_WHEEL_FLAG_STEER | formats.BVEH_WHEEL_FLAG_BRAKE, 0.55},
		{"rear_left",   {-0.85, -0.15, -1.35}, formats.BVEH_WHEEL_FLAG_DRIVE | formats.BVEH_WHEEL_FLAG_BRAKE | formats.BVEH_WHEEL_FLAG_HANDBRAKE, 0},
		{"rear_right",  {0.85, -0.15, -1.35},  formats.BVEH_WHEEL_FLAG_DRIVE | formats.BVEH_WHEEL_FLAG_BRAKE | formats.BVEH_WHEEL_FLAG_HANDBRAKE, 0},
	}
	for def, i in wheel_defs {
		wheels[i] = Cook_Vehicle_Wheel {
			name                = strings.clone(def.name, allocator),
			flags               = def.flags,
			local_mount         = def.mount,
			suspension_axis     = {0, 1, 0},
			radius              = 0.38,
			width               = 0.25,
			unsprung_mass       = 30,
			wheel_inertia       = 3.0,
			spring_hertz        = 7.0,
			damping_ratio       = 0.55,
			lower_limit         = -0.08,
			upper_limit         = 0.25,
			steer_limit         = def.steer,
			steer_hertz         = 8.0,
			steer_damping_ratio = 0.65,
			max_steer_torque    = 400,
		}
	}

	engine := formats.BVEH_Engine {
		max_torque       = 350,
		idle_rpm         = 800,
		max_rpm          = 6500,
		final_drive      = 3.7,
		clutch           = 1.0,
		differential     = 0.5,
		brake_torque     = 1800,
		handbrake_torque = 2600,
		turbo_gain       = 0.0,
		supercharge_gain = 0.0,
		gear_count       = 5,
		gears            = {3.2, 2.0, 1.4, 1.0, 0.8, 0, 0, 0},
		torque_curve     = 0,
	}
	tire := formats.BVEH_Tire {
		friction               = 1.15,
		longitudinal_stiffness = 12.0,
		lateral_stiffness      = 10.0,
		peak_slip              = 0.12,
		load_sensitivity       = 0.10,
		rolling_resistance     = 0.015,
		peak_slip_angle        = 0.12,
		friction_curve         = formats.BVEH_CURVE_NONE,
		load_curve             = formats.BVEH_CURVE_NONE,
	}
	surfaces := make([]Cook_Vehicle_Surface, 4, allocator)
	surface_defs := [4]Cook_Vehicle_Surface {
		{name = "Asphalt", material_id = 1, friction_scale = 1.0, rolling_resistance = 0.01, sinkage = 0, deformation = 0, drag = 0},
		{name = "Dirt", material_id = 2, friction_scale = 0.8, rolling_resistance = 0.04, sinkage = 0.3, deformation = 0.1, drag = 0.005},
		{name = "Mud", material_id = 3, friction_scale = 0.55, rolling_resistance = 0.08, sinkage = 0.8, deformation = 0.35, drag = 0.01},
		{name = "Ice", material_id = 4, friction_scale = 0.35, rolling_resistance = 0.005, sinkage = 0, deformation = 0, drag = 0},
	}
	for def, i in surface_defs {
		s := def
		s.name = strings.clone(def.name, allocator)
		surfaces[i] = s
	}
	aero := formats.BVEH_Aero {
		drag            = 0.35,
		downforce       = 0.5,
		frontal_area    = 2.2,
		side_force      = 0.4,
		downforce_front = 0.45,
		downforce_rear  = 0.55,
		anti_roll_front = 0.3,
		anti_roll_rear  = 0.25,
	}
	curves := make([]formats.BVEH_Curve, 1, allocator)
	curve_points := make([]formats.BVEH_Curve_Point, 4, allocator)
	curve_points[0] = {1000, 180}
	curve_points[1] = {3000, 300}
	curve_points[2] = {5000, 320}
	curve_points[3] = {6500, 260}
	curves[0] = formats.BVEH_Curve{kind = formats.BVEH_CURVE_TORQUE, point_count = 4, point_offset = 0}

	return Cook_Vehicle_Asset {
		header = Cook_Vehicle_Header {
			mass            = 1200,
			center_of_mass  = {0, -0.15, 0},
			inertia         = {900, 0, 0, 0, 1500, 0, 0, 0, 900},
			weight_front    = 0.52,
			weight_rear     = 0.48,
			linear_damping  = 0.02,
			angular_damping = 0.05,
		},
		import_source = strings.clone("vehicle_default", allocator),
		chassis       = chassis,
		wheels        = wheels,
		engine        = engine,
		tire          = tire,
		surfaces      = surfaces,
		aero          = aero,
		curves        = curves,
		curve_points  = curve_points,
	}
}
