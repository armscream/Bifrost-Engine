// BF_Editor_Physics/Flight_Editor.odin
//
// Unified flight editor document model (`.bflight`): class presets, flat force
// source list, shared curves, test-flight lifecycle, telemetry and force lines.
package BF_Editor_Physics

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"
import cook "../../Tools/asset_cook"

PHYSICS_FLIGHT_EDITOR_TOOL_KEY :: "physics_flight_editor"

Physics_Flight_Doc :: struct {
	asset:     cook.Cook_Flight_Asset,
	allocator: mem.Allocator,
}

physics_flight_asset_destroy :: proc(doc: ^Physics_Flight_Doc) {
	if doc == nil do return
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	cook.cook_flight_asset_destroy(&doc.asset, doc.allocator)
	doc.allocator = {}
}

physics_flight_doc_clear :: proc(doc: ^Physics_Flight_Doc) {
	if doc == nil do return
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	cook.cook_flight_asset_destroy(&doc.asset, doc.allocator)
	doc^ = {}
}

physics_flight_doc_generate_preset :: proc(
	doc: ^Physics_Flight_Doc,
	class: formats.Flight_Class,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil do return false
	if doc.asset.sources != nil || doc.asset.curves != nil || doc.asset.controls != nil ||
	   doc.asset.gear != nil {
		physics_flight_doc_clear(doc)
	}
	asset, ok := cook.cook_generate_bflight_preset(class, allocator)
	if !ok do return false
	doc.asset = asset
	doc.allocator = allocator
	return true
}

physics_flight_doc_init :: proc(doc: ^Physics_Flight_Doc, allocator: mem.Allocator) -> bool {
	return physics_flight_doc_generate_preset(doc, .Fixed_Wing, allocator)
}

@(private)
physics_flight_doc_copy_from_view :: proc(
	doc: ^Physics_Flight_Doc,
	view: ^formats.Bflight_View,
	allocator: mem.Allocator,
) {
	physics_flight_doc_clear(doc)
	doc.allocator = allocator
	asset := &doc.asset
	h := view.header
	asset.flight_class = h.flight_class
	asset.flags = h.flags
	asset.mass = h.mass
	asset.center_of_mass = h.center_of_mass
	asset.inertia = h.inertia
	asset.half_extents = h.half_extents
	asset.linear_damping = h.linear_damping
	asset.angular_damping = h.angular_damping
	asset.stability = view.stability
	asset.environment = view.environment
	asset.has_environment = view.has_environment
	if src := formats.bflight_import_source(view); len(src) > 0 {
		asset.import_source = strings.clone(src, allocator)
	}
	if len(view.sources) > 0 {
		asset.sources = make([]cook.Cook_Flight_Source, len(view.sources), allocator)
		for source, i in view.sources {
			name := formats.bflight_source_name(view, i)
			asset.sources[i] = cook.Cook_Flight_Source {
				name            = len(name) > 0 ? strings.clone(name, allocator) : "",
				type            = source.type,
				flags           = source.flags,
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
	}
	if len(view.curves) > 0 {
		asset.curves = make([]formats.BFLT_Curve, len(view.curves), allocator)
		copy(asset.curves, view.curves)
	}
	if len(view.curve_points) > 0 {
		asset.curve_points = make([]formats.BFLT_Curve_Point, len(view.curve_points), allocator)
		copy(asset.curve_points, view.curve_points)
	}
	if len(view.controls) > 0 {
		asset.controls = make([]formats.BFLT_Control, len(view.controls), allocator)
		copy(asset.controls, view.controls)
	}
	if len(view.gear) > 0 {
		asset.gear = make([]cook.Cook_Flight_Gear, len(view.gear), allocator)
		for g, i in view.gear {
			name := formats.bflight_gear_name(view, i)
			asset.gear[i] = cook.Cook_Flight_Gear {
				name          = len(name) > 0 ? strings.clone(name, allocator) : "",
				flags         = g.flags,
				local_position = g.local_position,
				spring_hertz  = g.spring_hertz,
				damping_ratio = g.damping_ratio,
				max_travel    = g.max_travel,
				brake_torque  = g.brake_torque,
			}
		}
	}
}

physics_flight_doc_load_file :: proc(
	doc: ^Physics_Flight_Doc,
	source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(source) == 0 do return false
	abs, ok := physics_asset_abs_path(source, allocator)
	if !ok do return false
	defer delete(abs, allocator)
	data, read_err := os.read_entire_file(abs, allocator)
	if read_err != nil do return false
	defer delete(data, allocator)
	view, parsed := formats.bflight_view_parse(data, allocator)
	if !parsed do return false
	defer formats.bflight_view_destroy(&view)
	physics_flight_doc_copy_from_view(doc, &view, allocator)
	return true
}

physics_flight_doc_save_file :: proc(
	doc: ^Physics_Flight_Doc,
	source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(source) == 0 do return false
	abs, ok := physics_asset_abs_path(source, allocator)
	if !ok do return false
	defer delete(abs, allocator)
	write := cook.cook_write_bflight(abs, &doc.asset)
	return write.ok
}

physics_flight_doc_curve_points :: proc(
	doc: ^Physics_Flight_Doc,
	curve_index: int,
) -> []formats.BFLT_Curve_Point {
	if doc == nil || curve_index < 0 || curve_index >= len(doc.asset.curves) do return nil
	curve := doc.asset.curves[curve_index]
	start := int(curve.point_offset)
	count := int(curve.point_count)
	if start < 0 || count < 0 || start + count > len(doc.asset.curve_points) do return nil
	return doc.asset.curve_points[start:start + count]
}

physics_flight_doc_curve_sample :: proc(
	doc: ^Physics_Flight_Doc,
	curve_index: int,
	x: f32,
	fallback := f32(0),
) -> f32 {
	points := physics_flight_doc_curve_points(doc, curve_index)
	if len(points) == 0 do return fallback
	if x <= points[0].x do return points[0].y
	if x >= points[len(points) - 1].x do return points[len(points) - 1].y
	for i in 1 ..< len(points) {
		a := points[i - 1]
		b := points[i]
		if x <= b.x {
			span := b.x - a.x
			if abs(span) <= 1e-6 do return b.y
			return a.y + (b.y - a.y) * (x - a.x) / span
		}
	}
	return points[len(points) - 1].y
}

physics_flight_doc_set_curve_point :: proc(
	doc: ^Physics_Flight_Doc,
	curve_index: int,
	point_index: int,
	x, y: f32,
) -> bool {
	points := physics_flight_doc_curve_points(doc, curve_index)
	if point_index < 0 || point_index >= len(points) do return false
	points[point_index] = formats.BFLT_Curve_Point{x = x, y = y}
	return true
}

physics_flight_doc_add_curve_point :: proc(
	doc: ^Physics_Flight_Doc,
	curve_index: int,
	x, y: f32,
) -> bool {
	if doc == nil || curve_index < 0 || curve_index >= len(doc.asset.curves) do return false
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	old_count := len(doc.asset.curve_points)
	if old_count >= formats.BFLT_MAX_CURVE_POINTS do return false
	start := int(doc.asset.curves[curve_index].point_offset)
	count := int(doc.asset.curves[curve_index].point_count)
	if start < 0 || count < 0 || start + count > old_count do return false
	insert_at := start + count
	for i in start ..< start + count {
		if x < doc.asset.curve_points[i].x {
			insert_at = i
			break
		}
	}
	allocator := doc.allocator
	new_points := make([]formats.BFLT_Curve_Point, old_count + 1, allocator)
	if old_count > 0 {
		copy(new_points[:insert_at], doc.asset.curve_points[:insert_at])
		copy(new_points[insert_at + 1:], doc.asset.curve_points[insert_at:])
	}
	new_points[insert_at] = formats.BFLT_Curve_Point{x = x, y = y}
	if doc.asset.curve_points != nil do delete(doc.asset.curve_points, allocator)
	doc.asset.curve_points = new_points
	doc.asset.curves[curve_index].point_count += 1
	for i in 0 ..< len(doc.asset.curves) {
		if i != curve_index && int(doc.asset.curves[i].point_offset) >= insert_at {
			doc.asset.curves[i].point_offset += 1
		}
	}
	return true
}

physics_flight_doc_add_source :: proc(
	doc: ^Physics_Flight_Doc,
	source_type: formats.Flight_Source_Type,
	allocator: mem.Allocator,
) -> int {
	if doc == nil || len(doc.asset.sources) >= formats.BFLT_MAX_SOURCES do return -1
	if doc.allocator.procedure == nil do doc.allocator = allocator
	name := fmt.aprintf("source_%d", len(doc.asset.sources), allocator = allocator)
	source := cook.Cook_Flight_Source {
		name            = name,
		type            = u8(source_type),
		local_position  = {0, 0, 0},
		local_rotation  = {0, 0, 0, 1},
		local_axis      = {0, 1, 0},
		radius          = 0.5,
		area            = 4,
		span            = 4,
		chord           = 1,
		max_thrust      = 2000,
		control_scale   = 0.2,
		control_channel = formats.BFLT_CONTROL_THROTTLE,
		lift_curve      = formats.BFLT_CURVE_NONE,
		drag_curve      = formats.BFLT_CURVE_NONE,
		thrust_curve    = formats.BFLT_CURVE_NONE,
		torque_curve    = formats.BFLT_CURVE_NONE,
		params          = {15, 5, 0.06, 1},
	}
	old_count := len(doc.asset.sources)
	doc_allocator := doc.allocator.procedure != nil ? doc.allocator : allocator
	new_sources := make([]cook.Cook_Flight_Source, old_count + 1, doc_allocator)
	if old_count > 0 do copy(new_sources[:old_count], doc.asset.sources)
	new_sources[old_count] = source
	if doc.asset.sources != nil do delete(doc.asset.sources, doc_allocator)
	doc.asset.sources = new_sources
	return old_count
}

physics_flight_doc_remove_source :: proc(doc: ^Physics_Flight_Doc, index: int) -> bool {
	if doc == nil || index < 0 || index >= len(doc.asset.sources) do return false
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	allocator := doc.allocator
	if len(doc.asset.sources[index].name) > 0 {
		delete(doc.asset.sources[index].name, allocator)
	}
	old_count := len(doc.asset.sources)
	if old_count == 1 {
		delete(doc.asset.sources, allocator)
		doc.asset.sources = nil
		return true
	}
	new_sources := make([]cook.Cook_Flight_Source, old_count - 1, allocator)
	for i in 0 ..< old_count {
		if i == index do continue
		dst := i < index ? i : i - 1
		new_sources[dst] = doc.asset.sources[i]
	}
	delete(doc.asset.sources, allocator)
	doc.asset.sources = new_sources
	return true
}

physics_flight_doc_add_curve :: proc(doc: ^Physics_Flight_Doc, kind: u8) -> int {
	if doc == nil || len(doc.asset.curves) >= formats.BFLT_MAX_CURVES do return -1
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	allocator := doc.allocator
	old_count := len(doc.asset.curves)
	new_curves := make([]formats.BFLT_Curve, old_count + 1, allocator)
	if old_count > 0 do copy(new_curves[:old_count], doc.asset.curves)
	new_curves[old_count] = formats.BFLT_Curve {
		kind         = kind,
		point_offset = u32(len(doc.asset.curve_points)),
		point_count  = 0,
	}
	if doc.asset.curves != nil do delete(doc.asset.curves, allocator)
	doc.asset.curves = new_curves
	return old_count
}

// --- Test flight -----------------------------------------------------------

physics_flight_test_stop :: proc() {
	if EXT.flight_handle != Core.PHYSICS_FLIGHT_HANDLE_INVALID {
		Core.engine_physics_flight_destroy(EXT.flight_handle)
		EXT.flight_handle = Core.PHYSICS_FLIGHT_HANDLE_INVALID
	}
	if EXT.flight_test_active {
		Core.engine_physics_world_clear()
		_ = Core.engine_physics_world_reset()
	}
	EXT.flight_test_active = false
	EXT.flight_test_paused = false
	EXT.flight_telemetry = {}
	EXT.preview_accum = 0
}

physics_flight_test_start :: proc(
	doc: ^Physics_Flight_Doc,
	asset_source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(asset_source) == 0 do return false
	physics_flight_test_stop()
	physics_vehicle_test_stop()
	physics_asset_test_stop()
	physics_asset_ragdoll_stop()
	if EXT.preview_active do physics_editor_preview_exit()
	abs, abs_ok := physics_asset_abs_path(asset_source, allocator)
	if !abs_ok do return false
	defer delete(abs, allocator)

	desc := physics_editor_preview_desc()
	class := formats.Flight_Class(doc.asset.flight_class)
	if class == .Spacecraft || (doc.asset.has_environment && doc.asset.environment.spaceflight != 0) {
		desc.gravity = {0, 0, 0}
	}
	if Core.engine_physics_world_reset(&desc).error != .None do return false

	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	handle, res := Core.engine_physics_flight_create(&Core.Physics_Flight_Desc {
		asset_source = abs,
		position     = {0, 80, 0},
		rotation     = identity,
	})
	if res.error != .None || handle == Core.PHYSICS_FLIGHT_HANDLE_INVALID {
		_ = Core.engine_physics_world_reset()
		return false
	}
	EXT.flight_handle = handle
	EXT.flight_test_active = true
	EXT.flight_test_paused = false
	EXT.flight_test_input = {}
	EXT.preview_accum = 0
	_ = physics_flight_test_poll()
	if EXT.flight_telemetry.body != Core.PHYSICS_BODY_HANDLE_INVALID {
		if class != .Helicopter && class != .Spacecraft {
			_ = Core.engine_physics_body_set_velocity(
				EXT.flight_telemetry.body, {0, 0, 30},
			)
		}
	}
	return true
}

physics_flight_test_poll :: proc() -> bool {
	if EXT.flight_handle == Core.PHYSICS_FLIGHT_HANDLE_INVALID do return false
	return Core.engine_physics_flight_telemetry(EXT.flight_handle, &EXT.flight_telemetry)
}

physics_flight_test_apply_input :: proc(input: Core.Physics_Flight_Input) {
	EXT.flight_test_input = input
	if EXT.flight_handle != Core.PHYSICS_FLIGHT_HANDLE_INVALID {
		Core.engine_physics_flight_set_input(EXT.flight_handle, input)
	}
}

physics_flight_set_environment_preset :: proc(doc: ^Physics_Flight_Doc, preset: int) {
	if doc == nil do return
	env := formats.BFLT_Environment {
		air_density            = 1.225,
		wind                   = {0, 0, 0},
		altitude_density_scale = 0.00012,
		altitude_ref           = 1000,
		spaceflight            = 0,
	}
	switch preset {
	case 1: // high altitude
		env.air_density = 0.5
		env.altitude_density_scale = 0.00009
	case 2: // vacuum
		env.air_density = 0
		env.spaceflight = 1
		env.altitude_density_scale = 0
	}
	doc.asset.environment = env
	doc.asset.has_environment = true
}

// --- Overlay ---------------------------------------------------------------

physics_flight_overlay_draw :: proc(builder: ^Physics_Overlay_Builder) {
	if builder == nil || !EXT.flight_test_active do return
	if !physics_flight_test_poll() do return
	tel := &EXT.flight_telemetry
	if tel.body == Core.PHYSICS_BODY_HANDLE_INVALID do return
	origin := tel.position
	scale := f32(0.0015)

	count := min(int(tel.source_count), Core.PHYSICS_MAX_FLIGHT_SOURCES)
	for i in 0 ..< count {
		force := tel.source_forces[i]
		mag := mth.vec3_len(force)
		if mag <= 1e-4 do continue
		length := clamp(mag * scale, f32(0.1), f32(12))
		tip := mth.Vec3 {
			origin[0] + force[0] / mag * length,
			origin[1] + force[1] / mag * length,
			origin[2] + force[2] / mag * length,
		}
		physics_overlay_add_line(builder, origin, tip, PHYSICS_OVERLAY_SELECTED_COLOR)
	}
	// Aggregate lift / drag / thrust vectors.
	vectors := [3]struct {
		v:     mth.Vec3,
		color: [4]f32,
	} {
		{tel.lift, PHYSICS_OVERLAY_KINEMATIC_COLOR},
		{tel.drag, PHYSICS_OVERLAY_STATIC_COLOR},
		{tel.thrust, PHYSICS_OVERLAY_SENSOR_COLOR},
	}
	for entry in vectors {
		mag := mth.vec3_len(entry.v)
		if mag <= 1e-4 do continue
		length := clamp(mag * scale, f32(0.1), f32(12))
		tip := mth.Vec3 {
			origin[0] + entry.v[0] / mag * length,
			origin[1] + entry.v[1] / mag * length,
			origin[2] + entry.v[2] / mag * length,
		}
		physics_overlay_add_line(builder, origin, tip, entry.color)
	}
	physics_overlay_add_point(builder, origin, 0.15, PHYSICS_OVERLAY_SELECTED_COLOR)
}
