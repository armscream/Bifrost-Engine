// BF_Editor_Physics/Vehicle_Editor.odin
//
// Vehicle editor document model (`.bvehicle`), curve editing, terrain-surface
// hookup, test-drive lifecycle and telemetry sampling.
package BF_Editor_Physics

import "base:runtime"
import "core:mem"
import "core:os"
import "core:strings"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"
import cook "../../Tools/asset_cook"

PHYSICS_VEHICLE_EDITOR_TOOL_KEY :: "physics_vehicle_editor"

Physics_Vehicle_Doc :: struct {
	asset:     cook.Cook_Vehicle_Asset,
	allocator: mem.Allocator,
}

@(private = "file")
Vehicle_Surface_Provider_Ctx :: struct {
	service: ^CoreEditor.Level_Service_ABI,
}

@(private = "file")
VEHICLE_SURFACE_PROVIDER_CTX: Vehicle_Surface_Provider_Ctx

@(private = "file")
vehicle_editor_surface_query :: proc "c" (
	user: rawptr,
	x, z: f32,
	out: ^Core.Physics_Surface_Sample,
) -> bool {
	context = runtime.default_context()
	ctx := cast(^Vehicle_Surface_Provider_Ctx)user
	if ctx == nil || ctx.service == nil || ctx.service.terrain_surface_at == nil || out == nil {
		return false
	}
	return ctx.service.terrain_surface_at(ctx.service.instance, x, z, out)
}

physics_vehicle_doc_init :: proc(doc: ^Physics_Vehicle_Doc, allocator: mem.Allocator) -> bool {
	if doc == nil do return false
	if doc.asset.wheels != nil || doc.asset.curves != nil || doc.asset.chassis != nil {
		physics_vehicle_doc_clear(doc)
	}
	doc.allocator = allocator
	doc.asset = cook.cook_generate_default_vehicle(allocator)
	return true
}

physics_vehicle_doc_clear :: proc(doc: ^Physics_Vehicle_Doc) {
	if doc == nil do return
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	cook.cook_vehicle_asset_destroy(&doc.asset, doc.allocator)
	doc^ = {}
}

@(private)
physics_vehicle_doc_copy_from_view :: proc(
	doc: ^Physics_Vehicle_Doc,
	view: ^formats.Bvehicle_View,
	allocator: mem.Allocator,
) {
	physics_vehicle_doc_clear(doc)
	doc.allocator = allocator
	asset := &doc.asset
	h := view.header
	asset.header = cook.Cook_Vehicle_Header {
		mass            = h.mass,
		center_of_mass  = h.center_of_mass,
		inertia         = h.inertia,
		weight_front    = h.weight_front,
		weight_rear     = h.weight_rear,
		linear_damping  = h.linear_damping,
		angular_damping = h.angular_damping,
	}
	asset.flags = h.flags & ~formats.BVEH_FLAG_LITTLE_ENDIAN
	if src := formats.bvehicle_import_source(view); len(src) > 0 {
		asset.import_source = strings.clone(src, allocator)
	}
	if len(view.chassis) > 0 {
		asset.chassis = make([]formats.BPHYS_Shape, len(view.chassis), allocator)
		copy(asset.chassis, view.chassis)
	}
	if len(view.wheels) > 0 {
		asset.wheels = make([]cook.Cook_Vehicle_Wheel, len(view.wheels), allocator)
		for wheel, i in view.wheels {
			name := formats.bvehicle_wheel_name(view, i)
			asset.wheels[i] = cook.Cook_Vehicle_Wheel {
				name                = len(name) > 0 ? strings.clone(name, allocator) : "",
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
	}
	if len(view.surfaces) > 0 {
		asset.surfaces = make([]cook.Cook_Vehicle_Surface, len(view.surfaces), allocator)
		for surface, i in view.surfaces {
			name := formats.bvehicle_surface_name(view, i)
			asset.surfaces[i] = cook.Cook_Vehicle_Surface {
				name               = len(name) > 0 ? strings.clone(name, allocator) : "",
				material_id        = surface.material_id,
				friction_scale     = surface.friction_scale,
				rolling_resistance = surface.rolling_resistance,
				sinkage            = surface.sinkage,
				deformation        = surface.deformation,
				drag               = surface.drag,
			}
		}
	}
	if len(view.curves) > 0 {
		asset.curves = make([]formats.BVEH_Curve, len(view.curves), allocator)
		copy(asset.curves, view.curves)
	}
	if len(view.curve_points) > 0 {
		asset.curve_points = make([]formats.BVEH_Curve_Point, len(view.curve_points), allocator)
		copy(asset.curve_points, view.curve_points)
	}
	asset.engine = view.engine
	asset.tire = view.tire
	asset.aero = view.aero
}

physics_vehicle_doc_load_file :: proc(
	doc: ^Physics_Vehicle_Doc,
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
	view, parsed := formats.bvehicle_view_parse(data, allocator)
	if !parsed do return false
	defer formats.bvehicle_view_destroy(&view)
	physics_vehicle_doc_copy_from_view(doc, &view, allocator)
	return true
}

physics_vehicle_doc_save_file :: proc(
	doc: ^Physics_Vehicle_Doc,
	source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(source) == 0 do return false
	abs, ok := physics_asset_abs_path(source, allocator)
	if !ok do return false
	defer delete(abs, allocator)
	write := cook.cook_write_bvehicle(abs, &doc.asset)
	return write.ok
}

physics_vehicle_doc_curve_points :: proc(
	doc: ^Physics_Vehicle_Doc,
	curve_index: int,
) -> []formats.BVEH_Curve_Point {
	if doc == nil || curve_index < 0 || curve_index >= len(doc.asset.curves) do return nil
	curve := doc.asset.curves[curve_index]
	start := int(curve.point_offset)
	count := int(curve.point_count)
	if start < 0 || count < 0 || start + count > len(doc.asset.curve_points) do return nil
	return doc.asset.curve_points[start:start + count]
}

physics_vehicle_doc_curve_sample :: proc(
	doc: ^Physics_Vehicle_Doc,
	curve_index: int,
	x: f32,
	fallback := f32(0),
) -> f32 {
	points := physics_vehicle_doc_curve_points(doc, curve_index)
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

physics_vehicle_doc_set_curve_point :: proc(
	doc: ^Physics_Vehicle_Doc,
	curve_index: int,
	point_index: int,
	x, y: f32,
) -> bool {
	points := physics_vehicle_doc_curve_points(doc, curve_index)
	if point_index < 0 || point_index >= len(points) do return false
	points[point_index] = formats.BVEH_Curve_Point{x = x, y = y}
	return true
}

physics_vehicle_doc_add_curve_point :: proc(
	doc: ^Physics_Vehicle_Doc,
	curve_index: int,
	x, y: f32,
) -> bool {
	if doc == nil || curve_index < 0 || curve_index >= len(doc.asset.curves) do return false
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	old_count := len(doc.asset.curve_points)
	if old_count >= formats.BVEH_MAX_CURVE_POINTS do return false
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
	new_points := make([]formats.BVEH_Curve_Point, old_count + 1, allocator)
	if old_count > 0 {
		copy(new_points[:insert_at], doc.asset.curve_points[:insert_at])
		copy(new_points[insert_at + 1:], doc.asset.curve_points[insert_at:])
	}
	new_points[insert_at] = formats.BVEH_Curve_Point{x = x, y = y}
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

physics_vehicle_doc_add_curve :: proc(doc: ^Physics_Vehicle_Doc, kind: u8) -> int {
	if doc == nil || len(doc.asset.curves) >= formats.BVEH_MAX_CURVES do return -1
	if doc.allocator.procedure == nil do doc.allocator = context.allocator
	allocator := doc.allocator
	old_count := len(doc.asset.curves)
	new_curves := make([]formats.BVEH_Curve, old_count + 1, allocator)
	if old_count > 0 do copy(new_curves[:old_count], doc.asset.curves)
	new_curves[old_count] = formats.BVEH_Curve {
		kind         = kind,
		point_offset = u32(len(doc.asset.curve_points)),
		point_count  = 0,
	}
	if doc.asset.curves != nil do delete(doc.asset.curves, allocator)
	doc.asset.curves = new_curves
	return old_count
}

// --- Test drive ------------------------------------------------------------

@(private = "file")
physics_vehicle_test_ground_create :: proc() -> Core.Physics_Body_Handle {
	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	shape := Core.Physics_Shape_Desc {
		type           = .Box,
		half_extents   = {140, 0.5, 140},
		local_rotation = identity,
		friction       = 1.1,
		density        = 1,
	}
	return Core.engine_physics_body_create(Core.Physics_Body_Desc {
		body_type   = .Static,
		position    = {0, -0.5, 0},
		rotation    = identity,
		shapes      = &shape,
		shape_count = 1,
	})
}

@(private = "file")
physics_vehicle_test_install_surface_provider :: proc() {
	svc: ^CoreEditor.Level_Service_ABI
	if EXT.services != nil {
		if handle, found := Core.service_find(EXT.services, CoreEditor.LEVEL_AUTHORING_SERVICE_NAME); found {
			svc = cast(^CoreEditor.Level_Service_ABI)Core.service_get(EXT.services, handle)
		}
	}
	VEHICLE_SURFACE_PROVIDER_CTX = Vehicle_Surface_Provider_Ctx{service = svc}
	Core.engine_physics_surface_set_provider(&VEHICLE_SURFACE_PROVIDER_CTX, vehicle_editor_surface_query)
}

physics_vehicle_test_stop :: proc() {
	if EXT.vehicle_handle != Core.PHYSICS_VEHICLE_HANDLE_INVALID {
		Core.engine_physics_vehicle_destroy(EXT.vehicle_handle)
		EXT.vehicle_handle = Core.PHYSICS_VEHICLE_HANDLE_INVALID
	}
	if EXT.vehicle_test_active {
		Core.engine_physics_world_clear()
		_ = Core.engine_physics_world_reset()
	}
	EXT.vehicle_test_active = false
	EXT.vehicle_test_paused = false
	EXT.vehicle_telemetry = {}
	EXT.preview_accum = 0
	Core.engine_physics_surface_clear_provider()
}

physics_vehicle_test_start :: proc(
	doc: ^Physics_Vehicle_Doc,
	asset_source: string,
	allocator: mem.Allocator,
) -> bool {
	if doc == nil || len(asset_source) == 0 do return false
	physics_vehicle_test_stop()
	physics_flight_test_stop()
	physics_asset_test_stop()
	physics_asset_ragdoll_stop()
	if EXT.preview_active do physics_editor_preview_exit()
	abs, abs_ok := physics_asset_abs_path(asset_source, allocator)
	if !abs_ok do return false
	defer delete(abs, allocator)

	desc := physics_editor_preview_desc()
	if Core.engine_physics_world_reset(&desc).error != .None do return false
	_ = physics_vehicle_test_ground_create()

	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	handle, res := Core.engine_physics_vehicle_create(&Core.Physics_Vehicle_Desc {
		asset_source = abs,
		position     = {0, 0.65, 0},
		rotation     = identity,
	})
	if res.error != .None || handle == Core.PHYSICS_VEHICLE_HANDLE_INVALID {
		_ = Core.engine_physics_world_reset()
		return false
	}
	EXT.vehicle_handle = handle
	EXT.vehicle_test_active = true
	EXT.vehicle_test_paused = false
	EXT.vehicle_test_input = {}
	EXT.preview_accum = 0
	physics_vehicle_test_install_surface_provider()
	_ = physics_vehicle_test_poll()
	return true
}

physics_vehicle_test_poll :: proc() -> bool {
	if EXT.vehicle_handle == Core.PHYSICS_VEHICLE_HANDLE_INVALID do return false
	if !Core.engine_physics_vehicle_telemetry(EXT.vehicle_handle, &EXT.vehicle_telemetry) {
		return false
	}
	return true
}

physics_vehicle_test_apply_input :: proc(input: Core.Physics_Vehicle_Input) {
	EXT.vehicle_test_input = input
	if EXT.vehicle_handle != Core.PHYSICS_VEHICLE_HANDLE_INVALID {
		Core.engine_physics_vehicle_set_input(EXT.vehicle_handle, input)
	}
}

// --- Overlay ---------------------------------------------------------------

physics_vehicle_overlay_draw :: proc(builder: ^Physics_Overlay_Builder) {
	if builder == nil || !EXT.vehicle_test_active do return
	if !physics_vehicle_test_poll() do return
	tel := &EXT.vehicle_telemetry
	if tel.body == Core.PHYSICS_BODY_HANDLE_INVALID do return
	body_pos, body_rot, ok := Core.engine_physics_body_get_transform(tel.body)
	if !ok do return

	com_local := tel.center_of_mass
	com_mat := mth.mat4_from_trs(body_pos, body_rot, {1, 1, 1})
	com_world := mth.mat4_transform_point(com_mat, com_local)
	physics_overlay_add_point(builder, com_world, 0.14, PHYSICS_OVERLAY_SELECTED_COLOR)

	doc_asset := &EXT.vehicle_doc.asset
	wheel_tel_count := min(int(tel.wheel_count), Core.PHYSICS_MAX_VEHICLE_WHEELS)
	for i in 0 ..< wheel_tel_count {
		w := tel.wheels[i]
		mount_local: mth.Vec3
		if i < len(doc_asset.wheels) {
			m := doc_asset.wheels[i].local_mount
			mount_local = mth.Vec3{m[0], m[1], m[2]}
		} else {
			mount_local = w.position
		}
		mount_world := mth.mat4_transform_point(com_mat, mount_local)
		if w.contact {
			physics_overlay_add_line(builder, mount_world, w.position, PHYSICS_OVERLAY_DYNAMIC_COLOR)
			physics_overlay_add_point(builder, w.position, 0.07, PHYSICS_OVERLAY_KINEMATIC_COLOR)
			// Wheel load arrow, scaled to a readable length.
			load_len := clamp(w.load / 4000.0, f32(0), f32(1.5))
			if load_len > 0.02 {
				tip := mth.Vec3{w.position[0], w.position[1] + load_len, w.position[2]}
				physics_overlay_add_line(builder, w.position, tip, PHYSICS_OVERLAY_SENSOR_COLOR)
			}
		} else {
			physics_overlay_add_line(builder, mount_world, w.position, PHYSICS_OVERLAY_STATIC_COLOR)
		}
	}
}
