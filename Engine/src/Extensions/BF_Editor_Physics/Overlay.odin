// Viewport physics overlay. Authored mode draws collider wireframes straight
// from the MapDB document (so newly added colliders show without a preview),
// while preview mode forwards the module's debug primitive stream (shapes,
// joints, contacts, bounds, COM, sensors). Lines publish to overlay layer 3,
// capped by a fixed vertex budget and gated on panel/viewport visibility.
package BF_Editor_Physics

import "core:math"

import Core "../../Core"
import mth "../../Core/BF_Math"

PHYSICS_EDITOR_OVERLAY_LAYER :: u32(3)
PHYSICS_EDITOR_OVERLAY_CAP   :: 16384
PHYSICS_EDITOR_OVERLAY_MAX_DISTANCE :: f32(2500)
PHYSICS_EDITOR_SPHERE_SEGMENTS :: 16

@(private)
PHYSICS_EDITOR_OVERLAY_VERTS: [PHYSICS_EDITOR_OVERLAY_CAP]Core.Overlay_Line_Vertex

@(private)
Physics_Overlay_Builder :: struct {
	verts:          [^]Core.Overlay_Line_Vertex,
	capacity:       int,
	count:          int,
	overflow:       bool,
	has_cam:        bool,
	cam_pos:        mth.Vec3,
	max_distance_sq: f32,
}


@(private)
PHYSICS_OVERLAY_STATIC_COLOR :: [4]f32{0.55, 0.65, 0.78, 1}
@(private)
PHYSICS_OVERLAY_KINEMATIC_COLOR :: [4]f32{0.45, 0.85, 0.60, 1}
@(private)
PHYSICS_OVERLAY_DYNAMIC_COLOR :: [4]f32{0.95, 0.60, 0.30, 1}
@(private)
PHYSICS_OVERLAY_SENSOR_COLOR :: [4]f32{0.95, 0.80, 0.25, 1}
@(private)
PHYSICS_OVERLAY_SELECTED_COLOR :: [4]f32{0.25, 0.85, 1.00, 1}

@(private)
physics_overlay_builder_init :: proc(
	verts: [^]Core.Overlay_Line_Vertex,
	capacity: int,
) -> Physics_Overlay_Builder {
	return Physics_Overlay_Builder {
		verts    = verts,
		capacity = max(capacity, 0),
	}
}

@(private)
physics_overlay_culled :: proc(builder: ^Physics_Overlay_Builder, p: mth.Vec3) -> bool {
	if builder == nil || !builder.has_cam || !(builder.max_distance_sq > 0) do return false
	dx := p[0] - builder.cam_pos[0]
	dy := p[1] - builder.cam_pos[1]
	dz := p[2] - builder.cam_pos[2]
	return dx * dx + dy * dy + dz * dz > builder.max_distance_sq
}

@(private)
physics_overlay_add_line :: proc(
	builder: ^Physics_Overlay_Builder,
	a, b: mth.Vec3,
	color: [4]f32,
) {
	if builder == nil || builder.verts == nil do return
	if builder.count + 2 > builder.capacity {
		builder.overflow = true
		return
	}
	builder.verts[builder.count] = Core.Overlay_Line_Vertex{position = a, color = color}
	builder.verts[builder.count + 1] = Core.Overlay_Line_Vertex{position = b, color = color}
	builder.count += 2
}

@(private)
physics_overlay_add_box :: proc(
	builder: ^Physics_Overlay_Builder,
	center, half_extents: mth.Vec3,
	rotation: quaternion128,
	color: [4]f32,
) {
	hx := max(abs(half_extents[0]), f32(0.005))
	hy := max(abs(half_extents[1]), f32(0.005))
	hz := max(abs(half_extents[2]), f32(0.005))
	mat := mth.mat4_from_trs(center, rotation, {1, 1, 1})
	corners: [8]mth.Vec3
	for i in 0 ..< 8 {
		sx := (i & 1) != 0 ? f32(1) : f32(-1)
		sy := (i & 2) != 0 ? f32(1) : f32(-1)
		sz := (i & 4) != 0 ? f32(1) : f32(-1)
		corners[i] = mth.mat4_transform_point(mat, {sx * hx, sy * hy, sz * hz})
	}
	edges := [12][2]int {
		{0, 1}, {1, 3}, {3, 2}, {2, 0},
		{4, 5}, {5, 7}, {7, 6}, {6, 4},
		{0, 4}, {1, 5}, {2, 6}, {3, 7},
	}
	for edge in edges {
		physics_overlay_add_line(builder, corners[edge[0]], corners[edge[1]], color)
	}
}

@(private)
physics_overlay_add_sphere :: proc(
	builder: ^Physics_Overlay_Builder,
	center: mth.Vec3,
	radius: f32,
	color: [4]f32,
) {
	r := max(radius, f32(0.005))
	tau := f32(6.283185307179586)
	for plane in 0 ..< 3 {
		prev: mth.Vec3
		for i in 0 ..< PHYSICS_EDITOR_SPHERE_SEGMENTS {
			angle := tau * f32(i) / f32(PHYSICS_EDITOR_SPHERE_SEGMENTS)
			c := math.cos(angle) * r
			s := math.sin(angle) * r
			p: mth.Vec3
			switch plane {
			case 0: p = {center[0] + c, center[1] + s, center[2]}
			case 1: p = {center[0] + c, center[1], center[2] + s}
			case 2: p = {center[0], center[1] + c, center[2] + s}
			}
			if i > 0 do physics_overlay_add_line(builder, prev, p, color)
			prev = p
		}
		// Close the loop.
		angle0 := f32(0)
		c0 := math.cos(angle0) * r
		s0 := math.sin(angle0) * r
		first: mth.Vec3
		switch plane {
		case 0: first = {center[0] + c0, center[1] + s0, center[2]}
		case 1: first = {center[0] + c0, center[1], center[2] + s0}
		case 2: first = {center[0], center[1] + c0, center[2] + s0}
		}
		physics_overlay_add_line(builder, prev, first, color)
	}
}

@(private)
physics_overlay_add_capsule :: proc(
	builder: ^Physics_Overlay_Builder,
	a, b: mth.Vec3,
	radius: f32,
	color: [4]f32,
) {
	physics_overlay_add_sphere(builder, a, radius, color)
	physics_overlay_add_sphere(builder, b, radius, color)
	axis := mth.vec3_sub(b, a)
	length := mth.vec3_len(axis)
	if length <= 1e-5 do return
	dir := mth.vec3_norm(axis)
	reference := [3]f32{0, 1, 0}
	if abs(dir[1]) > 0.9 do reference = {1, 0, 0}
	u := mth.vec3_norm(mth.vec3_cross(dir, reference))
	v := mth.vec3_cross(dir, u)
	for i in 0 ..< 4 {
		angle := math.PI * 0.5 * f32(i)
		offset := mth.Vec3 {
			(u[0] * math.cos(angle) + v[0] * math.sin(angle)) * radius,
			(u[1] * math.cos(angle) + v[1] * math.sin(angle)) * radius,
			(u[2] * math.cos(angle) + v[2] * math.sin(angle)) * radius,
		}
		pa := mth.Vec3{a[0] + offset[0], a[1] + offset[1], a[2] + offset[2]}
		pb := mth.Vec3{b[0] + offset[0], b[1] + offset[1], b[2] + offset[2]}
		physics_overlay_add_line(builder, pa, pb, color)
	}
}

@(private)
physics_overlay_add_point :: proc(
	builder: ^Physics_Overlay_Builder,
	position: mth.Vec3,
	size: f32,
	color: [4]f32,
) {
	s := max(size, f32(0.05))
	physics_overlay_add_line(builder, {position[0] - s, position[1], position[2]}, {position[0] + s, position[1], position[2]}, color)
	physics_overlay_add_line(builder, {position[0], position[1] - s, position[2]}, {position[0], position[1] + s, position[2]}, color)
	physics_overlay_add_line(builder, {position[0], position[1], position[2] - s}, {position[0], position[1], position[2] + s}, color)
}

@(private)
physics_overlay_add_transform :: proc(
	builder: ^Physics_Overlay_Builder,
	position: mth.Vec3,
	rotation: quaternion128,
	color: [4]f32,
) {
	mat := mth.mat4_from_trs(position, rotation, {1, 1, 1})
	length := f32(0.4)
	for axis in 0 ..< 3 {
		dir: mth.Vec3
		switch axis {
		case 0: dir = {length, 0, 0}
		case 1: dir = {0, length, 0}
		case 2: dir = {0, 0, length}
		}
		physics_overlay_add_line(builder, position, mth.mat4_transform_point(mat, dir), color)
	}
}

@(private)
physics_overlay_emit :: proc(user: rawptr, primitive: ^Core.Physics_Debug_Primitive) {
	builder := cast(^Physics_Overlay_Builder)user
	if builder == nil || primitive == nil do return
	color := primitive.color
	alpha := primitive.alpha > 0 ? primitive.alpha : 1.0
	line_color := [4]f32{color[0], color[1], color[2], color[3] * alpha}
	switch primitive.kind {
	case .Line:
		mid := mth.Vec3 {
			(primitive.a[0] + primitive.b[0]) * 0.5,
			(primitive.a[1] + primitive.b[1]) * 0.5,
			(primitive.a[2] + primitive.b[2]) * 0.5,
		}
		if physics_overlay_culled(builder, mid) do return
		physics_overlay_add_line(builder, primitive.a, primitive.b, line_color)
	case .Triangle:
		mid := mth.Vec3 {
			(primitive.a[0] + primitive.b[0] + primitive.c[0]) / 3.0,
			(primitive.a[1] + primitive.b[1] + primitive.c[1]) / 3.0,
			(primitive.a[2] + primitive.b[2] + primitive.c[2]) / 3.0,
		}
		if physics_overlay_culled(builder, mid) do return
		physics_overlay_add_line(builder, primitive.a, primitive.b, line_color)
		physics_overlay_add_line(builder, primitive.b, primitive.c, line_color)
		physics_overlay_add_line(builder, primitive.c, primitive.a, line_color)
	case .Point:
		if physics_overlay_culled(builder, primitive.a) do return
		physics_overlay_add_point(builder, primitive.a, primitive.radius, line_color)
	case .Sphere:
		if physics_overlay_culled(builder, primitive.a) do return
		physics_overlay_add_sphere(builder, primitive.a, primitive.radius, line_color)
	case .Capsule:
		mid := mth.Vec3 {
			(primitive.a[0] + primitive.b[0]) * 0.5,
			(primitive.a[1] + primitive.b[1]) * 0.5,
			(primitive.a[2] + primitive.b[2]) * 0.5,
		}
		if physics_overlay_culled(builder, mid) do return
		physics_overlay_add_capsule(builder, primitive.a, primitive.b, primitive.radius, line_color)
	case .Box:
		if physics_overlay_culled(builder, primitive.a) do return
		physics_overlay_add_box(builder, primitive.a, primitive.half_extents, primitive.rotation, line_color)
	case .Transform:
		if physics_overlay_culled(builder, primitive.a) do return
		physics_overlay_add_transform(builder, primitive.a, primitive.rotation, line_color)
	case .Text:
		// Overlay layer has no text primitives.
	}
}

@(private)
physics_overlay_entity_transform :: proc(
	info: ^Core.Map_DB_Entity_Info,
) -> (position: mth.Vec3, rotation: quaternion128) {
	if info.has_world {
		return info.world_position, info.world_rotation
	}
	if info.has_transform {
		return info.transform.position, info.transform.rotation
	}
	return {0, 0, 0}, quaternion(w = 1, x = 0, y = 0, z = 0)
}

@(private)
physics_overlay_entity_color :: proc(info: ^Core.Map_DB_Entity_Info) -> [4]f32 {
	switch info.physics.body_type {
	case 0: return PHYSICS_OVERLAY_STATIC_COLOR
	case 1: return PHYSICS_OVERLAY_KINEMATIC_COLOR
	case 2: return PHYSICS_OVERLAY_DYNAMIC_COLOR
	}
	return PHYSICS_OVERLAY_STATIC_COLOR
}

@(private)
physics_overlay_quat_from_array :: proc(r: [4]f32) -> quaternion128 {
	return quaternion(w = r[3], x = r[0], y = r[1], z = r[2])
}

@(private)
physics_overlay_draw_entity_shapes :: proc(
	builder: ^Physics_Overlay_Builder,
	info: ^Core.Map_DB_Entity_Info,
	selected_shape: i32,
	draw_shapes: bool,
	draw_sensors: bool,
) {
	if info == nil || !info.has_physics do return
	entity_pos, entity_rot := physics_overlay_entity_transform(info)
	entity_mat := mth.mat4_from_trs(entity_pos, entity_rot, {1, 1, 1})
	base_color := physics_overlay_entity_color(info)
	shape_count := min(int(info.physics_shape_count), Core.PHYSICS_MAX_SHAPES_PER_BODY)
	for i in 0 ..< shape_count {
		shape := info.physics_shapes[i]
		is_sensor := (shape.flags & (u32(1) << u32(Core.Physics_Shape_Flag.Sensor))) != 0
		if is_sensor {
			if !draw_sensors do continue
		} else {
			if !draw_shapes do continue
		}
		color := is_sensor ? PHYSICS_OVERLAY_SENSOR_COLOR : base_color
		if selected_shape >= 0 && int(selected_shape) == i {
			color = PHYSICS_OVERLAY_SELECTED_COLOR
		}
		shape_rot := physics_overlay_quat_from_array(shape.local_rotation)
		shape_pos_local := mth.Vec3 {
			shape.local_position[0],
			shape.local_position[1],
			shape.local_position[2],
		}
		shape_pos := mth.mat4_transform_point(entity_mat, shape_pos_local)
		world_rot := mth.quat_mul(entity_rot, shape_rot)
		shape_scale := shape.local_scale
		if shape_scale[0] == 0 && shape_scale[1] == 0 && shape_scale[2] == 0 {
			shape_scale = {1, 1, 1}
		}
		switch Core.Physics_Shape_Type(shape.type) {
		case .Sphere:
			physics_overlay_add_sphere(builder, shape_pos, shape.params[0], color)
		case .Capsule:
			radius := max(shape.params[0], f32(0.005))
			half_segment := max(shape.params[1] - radius, f32(0))
			axis_world := mth.mat4_transform_point(
				mth.mat4_from_trs({0, 0, 0}, world_rot, {1, 1, 1}), {0, 1, 0},
			)
			a := mth.Vec3{
				shape_pos[0] - axis_world[0] * half_segment,
				shape_pos[1] - axis_world[1] * half_segment,
				shape_pos[2] - axis_world[2] * half_segment,
			}
			b := mth.Vec3{
				shape_pos[0] + axis_world[0] * half_segment,
				shape_pos[1] + axis_world[1] * half_segment,
				shape_pos[2] + axis_world[2] * half_segment,
			}
			physics_overlay_add_capsule(builder, a, b, radius, color)
		case .Box:
			half := mth.Vec3{shape.params[0], shape.params[1], shape.params[2]}
			physics_overlay_add_box(builder, shape_pos, half, world_rot, color)
		case .Convex:
			point_count := int(shape.point_count)
			point_offset := int(shape.point_offset)
			if point_count < 4 || info.physics_points == nil ||
			   point_offset < 0 ||
			   point_offset + point_count > int(info.physics_point_count) {
				continue
			}
			lo := mth.Vec3{info.physics_points[point_offset][0], info.physics_points[point_offset][1], info.physics_points[point_offset][2]}
			hi := lo
			for p in 1 ..< point_count {
				pt := info.physics_points[point_offset + p]
				for axis in 0 ..< 3 {
					if pt[axis] < lo[axis] do lo[axis] = pt[axis]
					if pt[axis] > hi[axis] do hi[axis] = pt[axis]
				}
			}
			local_center := mth.Vec3{(lo[0] + hi[0]) * 0.5, (lo[1] + hi[1]) * 0.5, (lo[2] + hi[2]) * 0.5}
			half := mth.Vec3{(hi[0] - lo[0]) * 0.5, (hi[1] - lo[1]) * 0.5, (hi[2] - lo[2]) * 0.5}
			shape_mat := mth.mat4_mul(
				entity_mat,
				mth.mat4_from_trs(shape_pos_local, shape_rot, shape_scale),
			)
			center_world := mth.mat4_transform_point(shape_mat, local_center)
			for axis in 0 ..< 3 do half[axis] *= abs(shape_scale[axis])
			physics_overlay_add_box(builder, center_world, half, world_rot, color)
		case .Mesh, .Heightfield, .Compound:
		}
	}
}

@(private)
physics_overlay_build_authored :: proc(
	builder: ^Physics_Overlay_Builder,
	selected_entity: u32,
	has_selected: bool,
	selected_shape: i32,
) {
	if builder == nil do return
	flags := EXT.overlay_flags
	draw_shapes := .Shapes in flags
	draw_sensors := .Sensors in flags
	draw_bounds := .Bounds in flags
	draw_com := .Center_Of_Mass in flags
	if !draw_shapes && !draw_sensors && !draw_bounds && !draw_com do return

	allocator := physics_editor_allocator()
	entities := physics_editor_collect_entities(allocator)
	defer delete(entities)
	for entity in entities {
		info: Core.Map_DB_Entity_Info
		if Core.engine_mapdb_get_entity(entity, &info).error != .None do continue
		if !info.has_physics do continue
		entity_pos, _ := physics_overlay_entity_transform(&info)
		if physics_overlay_culled(builder, entity_pos) do continue
		shape_selection: i32 = -1
		if has_selected && entity == selected_entity {
			shape_selection = selected_shape
		}
		if draw_shapes || draw_sensors {
			physics_overlay_draw_entity_shapes(
				builder, &info, shape_selection, draw_shapes, draw_sensors,
			)
		}
		if draw_com {
			physics_overlay_add_point(builder, entity_pos, 0.12, PHYSICS_OVERLAY_SELECTED_COLOR)
		}
		if draw_bounds && info.has_bounds {
			bmin := info.bounds_local.min
			bmax := info.bounds_local.max
			if bmax[0] > bmin[0] && bmax[1] > bmin[1] && bmax[2] > bmin[2] {
				_, entity_rot := physics_overlay_entity_transform(&info)
				center_local := mth.Vec3 {
					(bmin[0] + bmax[0]) * 0.5,
					(bmin[1] + bmax[1]) * 0.5,
					(bmin[2] + bmax[2]) * 0.5,
				}
				half := mth.Vec3 {
					(bmax[0] - bmin[0]) * 0.5,
					(bmax[1] - bmin[1]) * 0.5,
					(bmax[2] - bmin[2]) * 0.5,
				}
				entity_mat := mth.mat4_from_trs(entity_pos, entity_rot, {1, 1, 1})
				center_world := mth.mat4_transform_point(entity_mat, center_local)
				physics_overlay_add_box(builder, center_world, half, entity_rot, PHYSICS_OVERLAY_STATIC_COLOR)
			}
		}
	}
}

@(private)
physics_overlay_build_preview :: proc(builder: ^Physics_Overlay_Builder) {
	if builder == nil || EXT.overlay_flags == {} do return
	_ = Core.engine_physics_world_draw(EXT.overlay_flags, physics_overlay_emit, rawptr(builder))
}

@(private)
physics_replay_overlay_draw :: proc(builder: ^Physics_Overlay_Builder) {
	if builder == nil || EXT.replay_handle == Core.PHYSICS_REPLAY_HANDLE_INVALID do return
	if EXT.replay_flags == {} do return
	_ = Core.engine_physics_replay_draw(
		EXT.replay_handle, EXT.replay_flags, physics_overlay_emit, rawptr(builder),
	)
}

@(private)
physics_overlay_sync :: proc() {
	visible := (EXT.built && physics_ui_panel_shown()) || physics_asset_panel_shown() ||
		physics_vehicle_ui_shown() || physics_flight_ui_shown() || physics_replay_ui_shown()
	if visible && EXT.ep != nil && EXT.ep.viewport_active != nil {
		visible = EXT.ep.viewport_active(EXT.ep.instance)
	}
	if !visible || !EXT.overlay_enabled {
		physics_overlay_clear()
		return
	}
	builder := physics_overlay_builder_init(
		&PHYSICS_EDITOR_OVERLAY_VERTS[0], PHYSICS_EDITOR_OVERLAY_CAP,
	)
	if ep := EXT.ep; ep != nil && ep.viewport_view_proj != nil {
		vp: [16]f32
		cam: [3]f32
		if ep.viewport_view_proj(ep.instance, 0, &vp, &cam) {
			builder.has_cam = true
			builder.cam_pos = cam
			builder.max_distance_sq = PHYSICS_EDITOR_OVERLAY_MAX_DISTANCE * PHYSICS_EDITOR_OVERLAY_MAX_DISTANCE
		}
	}
	if EXT.replay_handle != Core.PHYSICS_REPLAY_HANDLE_INVALID {
		physics_replay_overlay_draw(&builder)
	} else if EXT.preview_active || EXT.asset_test_active {
		physics_overlay_build_preview(&builder)
	} else if !EXT.vehicle_test_active && !EXT.flight_test_active {
		physics_overlay_build_authored(
			&builder, EXT.selected_entity, EXT.has_selected, EXT.selected_shape,
		)
	}
	if EXT.vehicle_test_active do physics_vehicle_overlay_draw(&builder)
	if EXT.flight_test_active do physics_flight_overlay_draw(&builder)
	EXT.overlay_count = builder.count
	if builder.count > 0 {
		if r := EXT.renderer; r != nil && r.overlay_layer_lines_set != nil {
			_ = r.overlay_layer_lines_set(
				PHYSICS_EDITOR_OVERLAY_LAYER,
				&PHYSICS_EDITOR_OVERLAY_VERTS[0],
				u32(builder.count),
			)
			EXT.overlay_active = true
		}
	} else {
		physics_overlay_clear()
	}
}

@(private)
physics_overlay_clear :: proc() {
	if EXT.overlay_active {
		if r := EXT.renderer; r != nil && r.overlay_layer_lines_clear != nil {
			r.overlay_layer_lines_clear(PHYSICS_EDITOR_OVERLAY_LAYER)
		}
		EXT.overlay_active = false
	}
	EXT.overlay_count = 0
}

