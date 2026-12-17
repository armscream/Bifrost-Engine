// Engine/src/Tools/asset_cook/bflight_write.odin
//
// Cook-side `.bflight` writer and flight archetype preset builder.
package asset_cook

import "core:fmt"
import "core:mem"
import "core:strings"

import formats "../../Shared/Asset_Formats"

Cook_Flight_Source :: struct {
	name:            string,
	type:            u8,
	flags:           u8,
	local_position:  [3]f32,
	local_rotation:  [4]f32,
	local_axis:      [3]f32,
	radius:          f32,
	area:            f32,
	span:            f32,
	chord:           f32,
	max_thrust:      f32,
	airspeed_ref:    f32,
	control_scale:   f32,
	control_channel: u8,
	lift_curve:      u32,
	drag_curve:      u32,
	thrust_curve:    u32,
	torque_curve:    u32,
	params:          [4]f32,
}

Cook_Flight_Gear :: struct {
	name:          string,
	flags:         u32,
	local_position: [3]f32,
	spring_hertz:  f32,
	damping_ratio: f32,
	max_travel:    f32,
	brake_torque:  f32,
}

Cook_Flight_Asset :: struct {
	flight_class:    u8,
	flags:           u8,
	import_source:   string,
	mass:            f32,
	center_of_mass:  [3]f32,
	inertia:         [9]f32,
	half_extents:    [3]f32,
	linear_damping:  f32,
	angular_damping: f32,
	sources:         []Cook_Flight_Source,
	curves:          []formats.BFLT_Curve,
	curve_points:    []formats.BFLT_Curve_Point,
	controls:        []formats.BFLT_Control,
	stability:       formats.BFLT_Stability,
	environment:     formats.BFLT_Environment,
	has_environment: bool,
	gear:            []Cook_Flight_Gear,
}

cook_flight_asset_destroy :: proc(asset: ^Cook_Flight_Asset, allocator := context.allocator) {
	if asset == nil do return
	for source in asset.sources {
		if len(source.name) > 0 do delete(source.name, allocator)
	}
	for gear in asset.gear {
		if len(gear.name) > 0 do delete(gear.name, allocator)
	}
	if len(asset.import_source) > 0 do delete(asset.import_source, allocator)
	if asset.sources != nil do delete(asset.sources, allocator)
	if asset.curves != nil do delete(asset.curves, allocator)
	if asset.curve_points != nil do delete(asset.curve_points, allocator)
	if asset.controls != nil do delete(asset.controls, allocator)
	if asset.gear != nil do delete(asset.gear, allocator)
	asset^ = {}
}

@(private)
bflight_add_string :: proc(buf: ^[dynamic]u8, text: string) -> u32 {
	if len(text) == 0 do return 0
	offset := u32(len(buf))
	append(buf, ..transmute([]u8)text)
	append(buf, 0)
	return offset
}

cook_write_bflight :: proc(output_path: string, asset: ^Cook_Flight_Asset) -> Write_Result {
	if asset == nil do return {false, "nil flight asset"}
	if asset.flight_class > u8(formats.Flight_Class.Hybrid) do return {false, "flight class invalid"}
	if len(asset.sources) > formats.BFLT_MAX_SOURCES do return {false, "flight exceeds source cap"}
	if len(asset.curves) > formats.BFLT_MAX_CURVES do return {false, "flight exceeds curve cap"}
	if len(asset.curve_points) > formats.BFLT_MAX_CURVE_POINTS do return {false, "flight exceeds curve point cap"}
	if len(asset.controls) > formats.BFLT_MAX_CONTROLS do return {false, "flight exceeds control cap"}
	if len(asset.gear) > formats.BFLT_MAX_GEAR do return {false, "flight exceeds gear cap"}
	for curve in asset.curves {
		if int(curve.point_offset) + int(curve.point_count) > len(asset.curve_points) {
			return {false, "flight curve range out of bounds"}
		}
	}
	for source in asset.sources {
		if source.type > u8(formats.Flight_Source_Type.Ground_Effect) do return {false, "flight source type invalid"}
		if source.lift_curve != formats.BFLT_CURVE_NONE && int(source.lift_curve) >= len(asset.curves) {
			return {false, "flight source lift curve out of bounds"}
		}
		if source.drag_curve != formats.BFLT_CURVE_NONE && int(source.drag_curve) >= len(asset.curves) {
			return {false, "flight source drag curve out of bounds"}
		}
		if source.thrust_curve != formats.BFLT_CURVE_NONE && int(source.thrust_curve) >= len(asset.curves) {
			return {false, "flight source thrust curve out of bounds"}
		}
		if source.torque_curve != formats.BFLT_CURVE_NONE && int(source.torque_curve) >= len(asset.curves) {
			return {false, "flight source torque curve out of bounds"}
		}
	}

	strings_buf: [dynamic]u8
	defer delete(strings_buf)
	append(&strings_buf, 0)

	sources := make([]formats.BFLT_Source, len(asset.sources), context.allocator)
	defer delete(sources)
	for source, i in asset.sources {
		sources[i] = formats.BFLT_Source {
			type            = source.type,
			flags           = source.flags,
			name_offset     = bflight_add_string(&strings_buf, source.name),
			local_position  = source.local_position,
			local_rotation  = source.local_rotation,
			local_axis      = source.local_axis,
			radius          = source.radius,
			area            = source.area,
			span            = source.span,
			chord           = source.chord,
			max_thrust      = source.max_thrust,
			airspeed_ref    = source.airspeed_ref,
			control_scale   = source.control_scale,
			control_channel = source.control_channel,
			lift_curve      = source.lift_curve,
			drag_curve      = source.drag_curve,
			thrust_curve    = source.thrust_curve,
			torque_curve    = source.torque_curve,
			params          = source.params,
		}
	}

	gear := make([]formats.BFLT_Gear, len(asset.gear), context.allocator)
	defer delete(gear)
	for g, i in asset.gear {
		gear[i] = formats.BFLT_Gear {
			name_offset    = bflight_add_string(&strings_buf, g.name),
			flags          = g.flags,
			local_position = g.local_position,
			spring_hertz   = g.spring_hertz,
			damping_ratio  = g.damping_ratio,
			max_travel     = g.max_travel,
			brake_torque   = g.brake_torque,
		}
	}

	import_record: formats.BPHYS_Import_Source
	has_import_source := len(asset.import_source) > 0
	if has_import_source do import_record.source_offset = bflight_add_string(&strings_buf, asset.import_source)

	header := formats.BFLT_Header {
		flight_class    = asset.flight_class,
		flags           = asset.flags,
		source_count    = u16(len(asset.sources)),
		curve_count     = u32(len(asset.curves)),
		control_count   = u32(len(asset.controls)),
		gear_count      = u32(len(asset.gear)),
		mass            = asset.mass,
		center_of_mass  = asset.center_of_mass,
		inertia         = asset.inertia,
		half_extents    = asset.half_extents,
		linear_damping  = asset.linear_damping,
		angular_damping = asset.angular_damping,
	}

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BFLT_SECTION_STRINGS, data = strings_buf[:]},
		formats.Container_Section_Data{id = formats.BFLT_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		formats.Container_Section_Data{id = formats.BFLT_SECTION_STABILITY, data = mem.ptr_to_bytes(&asset.stability)},
	)
	if len(sources) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_SOURCES, data = mem.slice_to_bytes(sources),
	})
	if len(asset.curves) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_CURVES, data = mem.slice_to_bytes(asset.curves),
	})
	if len(asset.curve_points) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(asset.curve_points),
	})
	if len(asset.controls) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_CONTROLS, data = mem.slice_to_bytes(asset.controls),
	})
	if asset.has_environment do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_ENVIRONMENT, data = mem.ptr_to_bytes(&asset.environment),
	})
	if len(gear) > 0 do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_GEAR, data = mem.slice_to_bytes(gear),
	})
	if has_import_source do append(&sections, formats.Container_Section_Data {
		id = formats.BFLT_SECTION_IMPORT_SOURCE, data = mem.ptr_to_bytes(&import_record),
	})

	if !formats.container_write_file(
		output_path,
		formats.BFLT_MAGIC,
		formats.BFLT_VERSION,
		formats.BFLT_FLAG_LITTLE_ENDIAN,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}
	return {true, "ok"}
}

// --- Preset builder ---------------------------------------------------------

@(private)
Preset_Curve_Builder :: struct {
	curves:      [16]formats.BFLT_Curve,
	points:      [256]formats.BFLT_Curve_Point,
	curve_count: int,
	point_count: int,
}

@(private)
preset_add_curve :: proc(
	b: ^Preset_Curve_Builder,
	kind: u8,
	points: []formats.BFLT_Curve_Point,
) -> u32 {
	if b == nil || b.curve_count >= len(b.curves) do return formats.BFLT_CURVE_NONE
	if b.point_count + len(points) > len(b.points) do return formats.BFLT_CURVE_NONE
	index := b.curve_count
	point_offset := u32(b.point_count)
	for p in points {
		b.points[b.point_count] = p
		b.point_count += 1
	}
	b.curves[index] = formats.BFLT_Curve {
		kind         = kind,
		dimension    = 2,
		point_count  = u32(len(points)),
		point_offset = point_offset,
	}
	b.curve_count += 1
	return u32(index)
}

@(private)
preset_add_shared_curves :: proc(b: ^Preset_Curve_Builder) -> (lift, drag, thrust, rotor: u32) {
	lift_pts := [?]formats.BFLT_Curve_Point {
		{-20, -0.7}, {-15, -1.05}, {-10, -0.75}, {-5, -0.35},
		{0, 0.0}, {5, 0.35}, {10, 0.75}, {15, 1.25}, {18, 0.95}, {20, 0.6},
	}
	drag_pts := [?]formats.BFLT_Curve_Point {
		{-20, 0.28}, {-15, 0.15}, {-10, 0.07}, {-5, 0.035},
		{0, 0.025}, {5, 0.035}, {10, 0.07}, {15, 0.15}, {20, 0.28},
	}
	thrust_pts := [?]formats.BFLT_Curve_Point {
		{0, 0}, {0.25, 0.2}, {0.5, 0.5}, {0.75, 0.78}, {1.0, 1.0},
	}
	rotor_pts := [?]formats.BFLT_Curve_Point {
		{0, 0}, {0.25, 0.25}, {0.5, 0.55}, {0.75, 0.82}, {1.0, 1.0},
	}
	lift = preset_add_curve(b, formats.BFLT_CURVE_LIFT, lift_pts[:])
	drag = preset_add_curve(b, formats.BFLT_CURVE_DRAG, drag_pts[:])
	thrust = preset_add_curve(b, formats.BFLT_CURVE_THRUST, thrust_pts[:])
	rotor = preset_add_curve(b, formats.BFLT_CURVE_ROTOR, rotor_pts[:])
	return
}

@(private)
preset_sources_slice :: proc(
	sources: []Cook_Flight_Source,
	allocator: mem.Allocator,
) -> []Cook_Flight_Source {
	out := make([]Cook_Flight_Source, len(sources), allocator)
	for s, i in sources {
		c := s
		c.name = strings.clone(s.name, allocator)
		out[i] = c
	}
	return out
}

@(private)
preset_gear_slice :: proc(
	gear: []Cook_Flight_Gear,
	allocator: mem.Allocator,
) -> []Cook_Flight_Gear {
	out := make([]Cook_Flight_Gear, len(gear), allocator)
	for g, i in gear {
		c := g
		c.name = strings.clone(g.name, allocator)
		out[i] = c
	}
	return out
}

@(private)
preset_controls :: proc(allocator: mem.Allocator) -> []formats.BFLT_Control {
	out := make([]formats.BFLT_Control, 4, allocator)
	out[0] = formats.BFLT_Control{axis = formats.BFLT_CONTROL_THROTTLE, limit = 1.0, rate = 4.0, scale = 1.0}
	out[1] = formats.BFLT_Control{axis = formats.BFLT_CONTROL_PITCH, limit = 1.0, rate = 3.0, scale = 1.0}
	out[2] = formats.BFLT_Control{axis = formats.BFLT_CONTROL_ROLL, limit = 1.0, rate = 4.0, scale = 1.0}
	out[3] = formats.BFLT_Control{axis = formats.BFLT_CONTROL_YAW, limit = 1.0, rate = 2.0, scale = 1.0}
	return out
}

@(private)
preset_alloc_curves :: proc(
	b: ^Preset_Curve_Builder,
	allocator: mem.Allocator,
) -> (curves: []formats.BFLT_Curve, points: []formats.BFLT_Curve_Point) {
	if b.curve_count > 0 {
		curves = make([]formats.BFLT_Curve, b.curve_count, allocator)
		copy(curves, b.curves[:b.curve_count])
	}
	if b.point_count > 0 {
		points = make([]formats.BFLT_Curve_Point, b.point_count, allocator)
		copy(points, b.points[:b.point_count])
	}
	return
}

cook_generate_bflight_preset :: proc(
	class: formats.Flight_Class,
	allocator := context.allocator,
) -> (asset: Cook_Flight_Asset, ok: bool) {
	b: Preset_Curve_Builder
	lift, drag, thrust, rotor := preset_add_shared_curves(&b)

	sources: []Cook_Flight_Source
	gear_defs: [4]Cook_Flight_Gear
	gear_count := 0
	env := formats.BFLT_Environment{air_density = 1.225, altitude_density_scale = 0.00012, altitude_ref = 1000}
	has_env := true
	stability := formats.BFLT_Stability {
		angular_damping = {0.2, 0.2, 0.2},
		rate_limit      = {2.5, 3.5, 1.5},
		assist_gain     = {1.5, 2.0, 1.5},
		flags           = formats.BFLT_STABILITY_FLAG_FLY_BY_WIRE | formats.BFLT_STABILITY_FLAG_ASSIST,
		max_g           = 9.0,
	}
	import_source := "flight_preset"
	half_extents := [3]f32{0.8, 0.4, 2.2}
	mass := f32(1000)

	switch class {
	case .Fixed_Wing:
		import_source = "flight_fixed_wing"
		mass = 1100
		sources = preset_sources_slice([]Cook_Flight_Source {
			{
				name = "main_wing", type = u8(formats.Flight_Source_Type.Aero_Surface),
				local_position = {0, 0.2, 0.4}, local_rotation = {0, 0, 0, 1},
				area = 16, span = 11, chord = 1.5,
				control_scale = 0.25, control_channel = formats.BFLT_CONTROL_PITCH,
				lift_curve = lift, drag_curve = drag, thrust_curve = formats.BFLT_CURVE_NONE,
				torque_curve = formats.BFLT_CURVE_NONE, params = {15, 5.0, 0.06, 1.0},
			},
			{
				name = "tail", type = u8(formats.Flight_Source_Type.Aero_Surface),
				local_position = {0, 0.35, -2.6}, local_rotation = {0, 0, 0, 1},
				area = 4.5, span = 4.5, chord = 0.9,
				control_scale = 0.4, control_channel = formats.BFLT_CONTROL_PITCH,
				lift_curve = lift, drag_curve = drag, thrust_curve = formats.BFLT_CURVE_NONE,
				torque_curve = formats.BFLT_CURVE_NONE, params = {15, 4.5, 0.07, 1.0},
			},
			{
				name = "engine", type = u8(formats.Flight_Source_Type.Thruster),
				local_position = {0, 0.0, -2.2}, local_axis = {0, 0, 1},
				max_thrust = 4200, control_channel = formats.BFLT_CONTROL_THROTTLE,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = thrust, torque_curve = formats.BFLT_CURVE_NONE,
				params = {1.0, 0, 0, 0},
			},
		}, allocator)
		gear_defs[0] = {name = "nose", flags = formats.BFLT_GEAR_FLAG_BRAKE | formats.BFLT_GEAR_FLAG_STEER, local_position = {0, -0.55, 1.8}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25}
		gear_defs[1] = {name = "left", flags = formats.BFLT_GEAR_FLAG_BRAKE, local_position = {-0.9, -0.55, -1.2}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25}
		gear_defs[2] = {name = "right", flags = formats.BFLT_GEAR_FLAG_BRAKE, local_position = {0.9, -0.55, -1.2}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25}
		gear_count = 3

	case .Helicopter:
		import_source = "flight_helicopter"
		mass = 1300
		half_extents = {1.0, 0.7, 2.6}
		stability.rate_limit = {2.0, 2.0, 2.5}
		sources = preset_sources_slice([]Cook_Flight_Source {
			{
				name = "main_rotor", type = u8(formats.Flight_Source_Type.Rotor),
				local_position = {0, 1.2, 0}, local_axis = {0, 1, 0}, radius = 5.0,
				max_thrust = 13000, control_channel = formats.BFLT_CONTROL_COLLECTIVE,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = rotor, torque_curve = formats.BFLT_CURVE_NONE,
				params = {500, 0.08, 0.5, 0},
			},
			{
				name = "tail_rotor", type = u8(formats.Flight_Source_Type.Rotor),
				local_position = {0, 1.1, -4.2}, local_axis = {1, 0, 0}, radius = 0.9,
				max_thrust = 1800, control_channel = formats.BFLT_CONTROL_YAW,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = rotor, torque_curve = formats.BFLT_CURVE_NONE,
				params = {2500, 0.02, 0.5, 0},
			},
			{
				name = "stabilizer", type = u8(formats.Flight_Source_Type.Aero_Surface),
				local_position = {0, 0.4, -2.8}, local_rotation = {0, 0, 0, 1},
				area = 2.0, span = 2.5, chord = 0.6,
				control_scale = 0.1, control_channel = formats.BFLT_CONTROL_PITCH,
				lift_curve = lift, drag_curve = drag, thrust_curve = formats.BFLT_CURVE_NONE,
				torque_curve = formats.BFLT_CURVE_NONE, params = {14, 4.5, 0.08, 1.0},
			},
		}, allocator)
		gear_defs[0] = {name = "skid_left", flags = formats.BFLT_GEAR_FLAG_SKID, local_position = {-0.9, -0.8, 0}, spring_hertz = 4, damping_ratio = 0.7, max_travel = 0.2}
		gear_defs[1] = {name = "skid_right", flags = formats.BFLT_GEAR_FLAG_SKID, local_position = {0.9, -0.8, 0}, spring_hertz = 4, damping_ratio = 0.7, max_travel = 0.2}
		gear_defs[2] = {name = "tail_skid", flags = formats.BFLT_GEAR_FLAG_SKID, local_position = {0, -0.6, -2.4}, spring_hertz = 4, damping_ratio = 0.7, max_travel = 0.2}
		gear_count = 3

	case .VTOL:
		import_source = "flight_vtol"
		mass = 1200
		half_extents = {1.4, 0.5, 2.2}
		sources = preset_sources_slice([]Cook_Flight_Source {
			{
				name = "fan_front_left", type = u8(formats.Flight_Source_Type.Lift_Fan),
				local_position = {-1.1, 0.2, 1.4}, local_axis = {0, 1, 0}, radius = 0.8,
				max_thrust = 3800, control_channel = formats.BFLT_CONTROL_THROTTLE,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = rotor, torque_curve = formats.BFLT_CURVE_NONE, params = {1.0, 0, 0, 0},
			},
			{
				name = "fan_front_right", type = u8(formats.Flight_Source_Type.Lift_Fan),
				local_position = {1.1, 0.2, 1.4}, local_axis = {0, 1, 0}, radius = 0.8,
				max_thrust = 3800, control_channel = formats.BFLT_CONTROL_COLLECTIVE,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = rotor, torque_curve = formats.BFLT_CURVE_NONE, params = {1.0, 0, 0, 0},
			},
			{
				name = "fan_rear_left", type = u8(formats.Flight_Source_Type.Lift_Fan),
				local_position = {-1.1, 0.2, -1.4}, local_axis = {0, 1, 0}, radius = 0.8,
				max_thrust = 3800, control_channel = formats.BFLT_CONTROL_ROLL,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = rotor, torque_curve = formats.BFLT_CURVE_NONE, params = {1.0, 0, 0, 0},
			},
			{
				name = "fan_rear_right", type = u8(formats.Flight_Source_Type.Lift_Fan),
				local_position = {1.1, 0.2, -1.4}, local_axis = {0, 1, 0}, radius = 0.8,
				max_thrust = 3800, control_channel = formats.BFLT_CONTROL_PITCH,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = rotor, torque_curve = formats.BFLT_CURVE_NONE, params = {1.0, 0, 0, 0},
			},
			{
				name = "wing", type = u8(formats.Flight_Source_Type.Aero_Surface),
				local_position = {0, 0.2, 0}, local_rotation = {0, 0, 0, 1},
				area = 9, span = 7, chord = 1.2,
				control_scale = 0.15, control_channel = formats.BFLT_CONTROL_ROLL,
				lift_curve = lift, drag_curve = drag, thrust_curve = formats.BFLT_CURVE_NONE,
				torque_curve = formats.BFLT_CURVE_NONE, params = {15, 5.0, 0.06, 1.0},
			},
			{
				name = "tail", type = u8(formats.Flight_Source_Type.Aero_Surface),
				local_position = {0, 0.35, -2.0}, local_rotation = {0, 0, 0, 1},
				area = 3.5, span = 3.0, chord = 0.8,
				control_scale = 0.3, control_channel = formats.BFLT_CONTROL_PITCH,
				lift_curve = lift, drag_curve = drag, thrust_curve = formats.BFLT_CURVE_NONE,
				torque_curve = formats.BFLT_CURVE_NONE, params = {15, 4.5, 0.07, 1.0},
			},
			{
				name = "cruise_thruster", type = u8(formats.Flight_Source_Type.Thruster),
				local_position = {0, 0.1, -1.8}, local_axis = {0, 0, 1},
				max_thrust = 3200, control_channel = formats.BFLT_CONTROL_THROTTLE,
				lift_curve = formats.BFLT_CURVE_NONE, drag_curve = formats.BFLT_CURVE_NONE,
				thrust_curve = thrust, torque_curve = formats.BFLT_CURVE_NONE, params = {1.0, 0, 0, 0},
			},
		}, allocator)
		for i in 0 ..< 4 {
			x := (i & 1) == 0 ? f32(-0.9) : f32(0.9)
			z := (i & 2) == 0 ? f32(1.4) : f32(-1.4)
			gear_defs[i] = {name = "pad", flags = formats.BFLT_GEAR_FLAG_BRAKE, local_position = {x, -0.45, z}, spring_hertz = 5, damping_ratio = 0.7, max_travel = 0.2}
		}
		gear_count = 4

	case .Spacecraft:
		import_source = "flight_spacecraft"
		mass = 2000
		half_extents = {1.1, 0.7, 2.8}
		has_env = true
		env = formats.BFLT_Environment{air_density = 0, wind = {0, 0, 0}, spaceflight = 1}
		stability.rate_limit = {1.5, 1.5, 1.5}
		stability.flags = formats.BFLT_STABILITY_FLAG_FLY_BY_WIRE
		sources = preset_sources_slice([]Cook_Flight_Source {
			{name = "rcs_up", type = u8(formats.Flight_Source_Type.RCS_Nozzle), local_position = {0, 0.5, 0}, local_axis = {0, 1, 0}, max_thrust = 900, control_channel = formats.BFLT_CONTROL_CYCLIC_Y},
			{name = "rcs_down", type = u8(formats.Flight_Source_Type.RCS_Nozzle), local_position = {0, -0.5, 0}, local_axis = {0, -1, 0}, max_thrust = 900, control_channel = formats.BFLT_CONTROL_CYCLIC_Y},
			{name = "rcs_left", type = u8(formats.Flight_Source_Type.RCS_Nozzle), local_position = {-0.8, 0, 0}, local_axis = {-1, 0, 0}, max_thrust = 900, control_channel = formats.BFLT_CONTROL_CYCLIC_X},
			{name = "rcs_right", type = u8(formats.Flight_Source_Type.RCS_Nozzle), local_position = {0.8, 0, 0}, local_axis = {1, 0, 0}, max_thrust = 900, control_channel = formats.BFLT_CONTROL_CYCLIC_X},
			{name = "rcs_pitch", type = u8(formats.Flight_Source_Type.RCS_Nozzle), flags = formats.BFLT_SOURCE_FLAG_TORQUE, local_position = {0, 0.3, 1.8}, local_axis = {1, 0, 0}, max_thrust = 600, control_channel = formats.BFLT_CONTROL_PITCH},
			{name = "rcs_yaw", type = u8(formats.Flight_Source_Type.RCS_Nozzle), flags = formats.BFLT_SOURCE_FLAG_TORQUE, local_position = {0, 0.3, -1.8}, local_axis = {0, 1, 0}, max_thrust = 600, control_channel = formats.BFLT_CONTROL_YAW},
			{name = "reaction_wheel", type = u8(formats.Flight_Source_Type.Reaction_Wheel), local_position = {0, 0, 0}, local_axis = {0, 1, 0}, max_thrust = 350, control_channel = formats.BFLT_CONTROL_ROLL},
			{name = "main_drive", type = u8(formats.Flight_Source_Type.Thruster), local_position = {0, 0, -2.4}, local_axis = {0, 0, 1}, max_thrust = 18000, control_channel = formats.BFLT_CONTROL_THROTTLE, thrust_curve = thrust},
		}, allocator)
		gear_count = 0

	case .Hybrid:
		import_source = "flight_hybrid"
		mass = 1500
		half_extents = {1.2, 0.6, 2.4}
		sources = preset_sources_slice([]Cook_Flight_Source {
			{name = "main_thruster", type = u8(formats.Flight_Source_Type.Thruster), local_position = {0, 0, -2.2}, local_axis = {0, 0, 1}, max_thrust = 9000, control_channel = formats.BFLT_CONTROL_THROTTLE, thrust_curve = thrust},
			{name = "wing", type = u8(formats.Flight_Source_Type.Aero_Surface), local_position = {0, 0.2, 0}, local_rotation = {0, 0, 0, 1}, area = 8, span = 6, chord = 1.2, control_scale = 0.2, control_channel = formats.BFLT_CONTROL_PITCH, lift_curve = lift, drag_curve = drag, params = {15, 5.0, 0.06, 1.0}},
			{name = "lift_fan_left", type = u8(formats.Flight_Source_Type.Lift_Fan), local_position = {-0.9, 0.2, 0.8}, local_axis = {0, 1, 0}, max_thrust = 2500, control_channel = formats.BFLT_CONTROL_COLLECTIVE, thrust_curve = rotor},
			{name = "lift_fan_right", type = u8(formats.Flight_Source_Type.Lift_Fan), local_position = {0.9, 0.2, 0.8}, local_axis = {0, 1, 0}, max_thrust = 2500, control_channel = formats.BFLT_CONTROL_COLLECTIVE, thrust_curve = rotor},
			{name = "rcs_pitch", type = u8(formats.Flight_Source_Type.RCS_Nozzle), flags = formats.BFLT_SOURCE_FLAG_TORQUE, local_position = {0, 0.4, 1.6}, local_axis = {1, 0, 0}, max_thrust = 500, control_channel = formats.BFLT_CONTROL_PITCH},
		}, allocator)
		gear_defs[0] = {name = "nose", flags = formats.BFLT_GEAR_FLAG_BRAKE | formats.BFLT_GEAR_FLAG_STEER, local_position = {0, -0.55, 1.7}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25}
		gear_defs[1] = {name = "left", flags = formats.BFLT_GEAR_FLAG_BRAKE, local_position = {-0.8, -0.55, -1.2}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25}
		gear_defs[2] = {name = "right", flags = formats.BFLT_GEAR_FLAG_BRAKE, local_position = {0.8, -0.55, -1.2}, spring_hertz = 4, damping_ratio = 0.6, max_travel = 0.25}
		gear_count = 3
	}

	for &s in sources {
		switch formats.Flight_Source_Type(s.type) {
		case .Aero_Surface:
			s.thrust_curve = formats.BFLT_CURVE_NONE
			s.torque_curve = formats.BFLT_CURVE_NONE
		case .Rotor, .Lift_Fan, .Thruster:
			s.lift_curve = formats.BFLT_CURVE_NONE
			s.drag_curve = formats.BFLT_CURVE_NONE
			s.torque_curve = formats.BFLT_CURVE_NONE
		case .RCS_Nozzle, .Reaction_Wheel, .Parachute, .Ground_Effect:
			s.lift_curve = formats.BFLT_CURVE_NONE
			s.drag_curve = formats.BFLT_CURVE_NONE
			s.thrust_curve = formats.BFLT_CURVE_NONE
			s.torque_curve = formats.BFLT_CURVE_NONE
		}
	}
	curves, points := preset_alloc_curves(&b, allocator)
	asset = Cook_Flight_Asset {
		flight_class    = u8(class),
		import_source   = strings.clone(import_source, allocator),
		mass            = mass,
		center_of_mass  = {0, 0, 0},
		inertia         = {mass * 1.2, 0, 0, 0, mass * 2.0, 0, 0, 0, mass * 1.2},
		half_extents    = half_extents,
		linear_damping  = 0.02,
		angular_damping = 0.08,
		sources         = sources,
		curves          = curves,
		curve_points    = points,
		controls        = preset_controls(allocator),
		stability       = stability,
		environment     = env,
		has_environment = has_env,
		gear            = gear_count > 0 ? preset_gear_slice(gear_defs[:gear_count], allocator) : nil,
	}
	return asset, true
}
