// BF_Editor_Ballistics/Preview.odin
//
// Test range: authored `.bballistic` / `.barmor` documents are saved, interned
// into the asset DB and fired through the BF_Ballistics service against a small
// static target lane in the single physics world. The same events drive the
// viewport overlay (spread rays, flight path, ricochet/penetration exits,
// explosion radius and fragment directions).

package BF_Editor_Ballistics

import "core:math"
import "core:os"
import "core:path/filepath"

import Core "../../Core"
import mth "../../Core/BF_Math"

BALLISTICS_EDITOR_OVERLAY_LAYER :: u32(4)
BALLISTICS_EDITOR_OVERLAY_CAP   :: 8192

@(private)
BALLISTICS_OVERLAY_VERTS: [BALLISTICS_EDITOR_OVERLAY_CAP]Core.Overlay_Line_Vertex

@(private)
Bell_Overlay_Builder :: struct {
	verts:    [^]Core.Overlay_Line_Vertex,
	capacity: int,
	count:    int,
	overflow: bool,
}

@(private)
bell_overlay_add_line :: proc(builder: ^Bell_Overlay_Builder, a, b: mth.Vec3, color: [4]f32) {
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
bell_overlay_add_circle :: proc(
	builder: ^Bell_Overlay_Builder,
	center: mth.Vec3,
	radius: f32,
	plane: int,
	color: [4]f32,
) {
	segments := 32
	prev := mth.Vec3{}
	for i in 0 ..< segments + 1 {
		angle := f32(i) / f32(segments) * 2 * math.PI
		c := math.cos(angle) * radius
		s := math.sin(angle) * radius
		p: mth.Vec3
		switch plane {
		case 0: p = {center.x + c, center.y + s, center.z}
		case 1: p = {center.x + c, center.y, center.z + s}
		case: p = {center.x, center.y + c, center.z + s}
		}
		if i > 0 do bell_overlay_add_line(builder, prev, p, color)
		prev = p
	}
}

@(private)
bell_vec_scale :: #force_inline proc(v: mth.Vec3, s: f32) -> mth.Vec3 {
	return {v.x * s, v.y * s, v.z * s}
}

@(private)
bell_vec_add :: #force_inline proc(a, b: mth.Vec3) -> mth.Vec3 {
	return {a.x + b.x, a.y + b.y, a.z + b.z}
}

@(private)
bell_overlay_add_cross :: proc(builder: ^Bell_Overlay_Builder, pos, normal: mth.Vec3, size: f32, color: [4]f32) {
	n := normal
	if mth.vec3_len(n) <= 1e-5 do n = {0, 1, 0}
	n = mth.vec3_norm(n)
	ref := mth.Vec3{1, 0, 0}
	if abs(n.x) > 0.9 do ref = {0, 1, 0}
	u := mth.vec3_norm(mth.vec3_cross(n, ref))
	v := mth.vec3_norm(mth.vec3_cross(n, u))
	bell_overlay_add_line(builder, bell_vec_add(pos, bell_vec_scale(u, -size)), bell_vec_add(pos, bell_vec_scale(u, size)), color)
	bell_overlay_add_line(builder, bell_vec_add(pos, bell_vec_scale(v, -size)), bell_vec_add(pos, bell_vec_scale(v, size)), color)
	bell_overlay_add_line(builder, pos, bell_vec_add(pos, bell_vec_scale(n, size * 2)), color)
}

@(private)
editor_asset_db_ptr :: proc() -> ^Core.Asset_DB {
	if EXT.asset_db != nil do return EXT.asset_db
	return Core.engine_asset_db()
}

@(private)
editor_intern_source :: proc(
	kind: Core.Asset_Type,
	key: string,
	path: string,
) -> Core.Asset_ID {
	db := editor_asset_db_ptr()
	if db == nil do return Core.ASSET_INVALID
	id := Core.asset_intern(db, kind, key)
	if id == Core.ASSET_INVALID do return Core.ASSET_INVALID
	if record := Core.asset_get(db, id); record != nil {
		if len(record.source) > 0 do delete(record.source, db.allocator)
		record.source = string_clone_allocator(path, db.allocator)
	}
	return id
}

@(private)
string_clone_allocator :: proc(text: string, allocator := context.allocator) -> string {
	if len(text) == 0 do return ""
	buf := make([]u8, len(text), allocator)
	copy(buf, transmute([]u8)text)
	return string(buf)
}

editor_ballistics_preview_init :: proc() {
	if EXT.temp_dir_len == 0 {
		dir, err := os.temp_directory(context.allocator)
		if err == nil {
			doc_set_text(EXT.temp_dir[:], &EXT.temp_dir_len, dir)
			delete(dir, context.allocator)
		}
		if EXT.temp_dir_len == 0 {
			doc_set_text(EXT.temp_dir[:], &EXT.temp_dir_len, ".")
		}
	}
	if EXT.profile_doc.path_len == 0 {
		path, ok := editor_temp_path(EXT.range_profile_path[:], &EXT.range_profile_path_len, "bf_editor_profile.bballistic")
		if ok do profile_doc_set_path(&EXT.profile_doc, path)
	}
	if EXT.material_doc.path_len == 0 {
		path, ok := editor_temp_path(EXT.range_material_path[:], &EXT.range_material_path_len, "bf_editor_material.barmor")
		if ok do material_doc_set_path(&EXT.material_doc, path)
	}
}

editor_temp_path :: proc(buf: []u8, len_out: ^int, name: string) -> (string, bool) {
	if EXT.temp_dir_len == 0 do return "", false
	dir := doc_text(EXT.temp_dir[:], EXT.temp_dir_len)
	path, err := filepath.join({dir, name}, context.temp_allocator)
	if err != nil do return "", false
	doc_set_text(buf, len_out, path)
	return doc_text(buf, len_out^), true
}

editor_ballistics_apply_range_settings :: proc() {
	Core.engine_ballistics_set_budget(EXT.range_max_traces, EXT.range_max_active)
	Core.engine_ballistics_set_wind(EXT.range_wind_enabled, EXT.range_wind)
}

@(private)
editor_target_box :: proc(center, half_extents: mth.Vec3, material_id: u32, is_dynamic: bool, mass: f32) -> Core.Physics_Body_Handle {
	shape := Core.Physics_Shape_Desc {
		type           = .Box,
		local_rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
		half_extents   = half_extents,
		surface        = Core.Physics_Surface{friction = 0.8, restitution = 0.05, density = 1},
		user           = rawptr(uintptr(material_id)),
	}
	desc := Core.Physics_Body_Desc {
		body_type    = is_dynamic ? Core.Physics_Body_Type.Dynamic : Core.Physics_Body_Type.Static,
		position     = center,
		rotation     = quaternion(w = 1, x = 0, y = 0, z = 0),
		shapes       = &shape,
		shape_count  = 1,
		mass         = is_dynamic ? mass : 0,
		user_data    = rawptr(uintptr(material_id)),
	}
	return Core.engine_physics_body_create(desc)
}

editor_ballistics_range_setup :: proc() {
	// Cancel any live test projectiles and rebuild the target lane in the single
	// default physics world.
	for i in 0 ..< EXT.range_group_count {
		Core.engine_ballistics_cancel_group(EXT.range_groups[i])
	}
	EXT.range_group_count = 0
	Core.engine_ballistics_reset()
	editor_ballistics_preview_init()
	editor_ballistics_apply_range_settings()
	_ = Core.engine_physics_world_reset(nil)

	material_id := EXT.material_doc.material_id
	if material_id == 0 do material_id = 1
	// Optional material registration for .barmor lookups.
	editor_ballistics_sync_material()

	EXT.range_target_count = 0
	// Thin plate, thick plate, backstop and a dynamic box for explosion tests.
	targets := [?]struct {
		center: mth.Vec3,
		half:   mth.Vec3,
		dyn:    bool,
		mass:   f32,
	}{
		{{8, 1.5, 0}, {0.05, 1.2, 1.2}, false, 0},
		{{16, 1.5, 0}, {0.4, 1.2, 1.2}, false, 0},
		{{30, 1.5, 0}, {0.2, 5, 5}, false, 0},
		{{3, 1.5, -2}, {0.3, 0.3, 0.3}, true, 5},
	}
	for target in targets {
		handle := editor_target_box(target.center, target.half, material_id, target.dyn, target.mass)
		if handle != Core.PHYSICS_BODY_HANDLE_INVALID && EXT.range_target_count < len(EXT.range_targets) {
			EXT.range_targets[EXT.range_target_count] = handle
			EXT.range_target_count += 1
		}
	}
	EXT.range_active = true
	EXT.range_paused = false
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Range: ready.")
	editor_ballistics_refresh_telemetry()
}

editor_ballistics_range_deactivate :: proc() {
	for i in 0 ..< EXT.range_group_count {
		Core.engine_ballistics_cancel_group(EXT.range_groups[i])
	}
	EXT.range_group_count = 0
	Core.engine_ballistics_reset()
	EXT.range_active = false
	EXT.range_paused = false
	editor_ballistics_refresh_telemetry()
	editor_ballistics_overlay_clear()
}

editor_ballistics_sync_profile :: proc() -> bool {
	editor_ballistics_preview_init()
	path := profile_doc_path(&EXT.profile_doc)
	if len(path) == 0 do return false
	if !profile_doc_save(&EXT.profile_doc) do return false
	asset := editor_intern_source(.Ballistic_Profile, "editor_profile.bballistic", path)
	if asset == Core.ASSET_INVALID do return false
	EXT.range_profile_asset = asset
	res := Core.engine_ballistics_profile_load(asset)
	return res.error == .None
}

editor_ballistics_sync_material :: proc() -> bool {
	editor_ballistics_preview_init()
	path := material_doc_path(&EXT.material_doc)
	if len(path) == 0 do return false
	if !material_doc_save(&EXT.material_doc) do return false
	asset := editor_intern_source(.Armor_Material, "editor_material.barmor", path)
	if asset == Core.ASSET_INVALID do return false
	EXT.range_material_asset = asset
	id, res := Core.engine_ballistics_material_load(asset)
	if res.error == .None {
		EXT.range_material_id = id
		return true
	}
	return false
}

editor_spread_desc :: proc() -> Core.Ballistics_Spread_Desc {
	return Core.Ballistics_Spread_Desc {
		pattern         = EXT.spread_pattern,
		distribution    = EXT.spread_distribution,
		count           = EXT.spread_count,
		inner_angle_deg = EXT.spread_inner_deg,
		outer_angle_deg = EXT.spread_outer_deg,
		radius          = EXT.spread_radius,
		roll_deg        = EXT.spread_roll_deg,
		jitter_deg      = EXT.spread_jitter_deg,
		seed            = EXT.spread_seed,
	}
}

editor_ballistics_refresh_spread_preview :: proc() {
	dirs: [Core.BALLISTICS_MAX_SPREAD_COUNT]mth.Vec3
	desc := editor_spread_desc()
	if desc.count == 0 do desc.count = 1
	n := Core.engine_ballistics_spread_preview(desc, EXT.range_direction, &dirs[0], Core.BALLISTICS_MAX_SPREAD_COUNT)
	EXT.spread_preview_count = int(n)
	for i in 0 ..< EXT.spread_preview_count do EXT.spread_preview_dirs[i] = dirs[i]
}

editor_ballistics_reset_visuals :: proc() {
	EXT.preview_event_count = 0
	EXT.path_point_count = 0
	EXT.path_has_origin = true
	EXT.path_origin = EXT.range_origin
	EXT.path_points[0] = EXT.range_origin
	EXT.path_point_count = 1
	EXT.range_last_event = {}
	EXT.range_has_last_event = false
}

editor_ballistics_next_seed :: proc() -> u64 {
	EXT.next_seed += 1
	return 0xB4111571_00000001 ~ EXT.next_seed
}

editor_ballistics_fire_trace :: proc() -> u32 {
	editor_ballistics_apply_range_settings()
	_ = editor_ballistics_sync_material()
	if !editor_ballistics_sync_profile() {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Trace: profile load failed.")
		return 0
	}
	editor_ballistics_reset_visuals()
	desc := Core.Ballistics_Spawn_Desc {
		profile   = EXT.range_profile_asset,
		origin    = EXT.range_origin,
		direction = EXT.range_direction,
		seed      = editor_ballistics_next_seed(),
		spread    = Core.Ballistics_Spread_Desc{pattern = .Single, seed = EXT.spread_seed},
	}
	n := Core.engine_ballistics_trace(desc, &EXT.preview_events[0], len(EXT.preview_events))
	EXT.preview_event_count = int(n)
	for i in 0 ..< int(n) {
		ev := EXT.preview_events[i]
		if ev.kind == .Hit || ev.kind == .Penetrated || ev.kind == .Ricochet || ev.kind == .Stopped || ev.kind == .Explosion {
			if EXT.path_point_count < len(EXT.path_points) {
				EXT.path_points[EXT.path_point_count] = ev.position
				EXT.path_point_count += 1
			}
		}
	}
	EXT.range_has_last_event = n > 0
	if n > 0 do EXT.range_last_event = EXT.preview_events[0]
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Trace fired.")
	editor_ballistics_refresh_telemetry()
	return n
}

editor_ballistics_fire_spread :: proc() -> (Core.Ballistics_Group_Handle, u32) {
	editor_ballistics_apply_range_settings()
	_ = editor_ballistics_sync_material()
	if !editor_ballistics_sync_profile() {
		doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Spawn: profile load failed.")
		return Core.BALLISTICS_GROUP_HANDLE_INVALID, 0
	}
	editor_ballistics_reset_visuals()
	desc := Core.Ballistics_Spawn_Desc {
		profile   = EXT.range_profile_asset,
		origin    = EXT.range_origin,
		direction = EXT.range_direction,
		seed      = editor_ballistics_next_seed(),
		spread    = editor_spread_desc(),
	}
	if desc.spread.count == 0 do desc.spread.count = 1
	desc.spread.seed = EXT.spread_seed
	group, spawned, res := Core.engine_ballistics_spawn(desc)
	if res.error == .None && spawned > 0 && EXT.range_group_count < len(EXT.range_groups) {
		EXT.range_groups[EXT.range_group_count] = group
		EXT.range_group_count += 1
	}
	editor_ballistics_refresh_spread_preview()
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, "Spread group spawned.")
	editor_ballistics_refresh_telemetry()
	return group, spawned
}

editor_ballistics_fire_explosion :: proc() -> Core.Physics_Service_Result {
	editor_ballistics_apply_range_settings()
	_ = editor_ballistics_sync_material()
	if !editor_ballistics_sync_profile() {
		return Core.Physics_Service_Result{error = .Invalid_Argument}
	}
	editor_ballistics_reset_visuals()
	spread := editor_spread_desc()
	spread.count = EXT.range_fragment_count
	if spread.count > 1 && spread.pattern == .Single do spread.pattern = .Sphere
	spread.seed = EXT.spread_seed
	desc := Core.Ballistics_Explosion_Desc {
		origin           = EXT.range_explosion_origin,
		radius           = EXT.range_explosion_radius,
		damage_curve     = Core.BALLISTICS_CURVE_NONE,
		impulse          = EXT.range_explosion_impulse,
		line_of_sight    = EXT.range_line_of_sight,
		fragment_profile = EXT.range_fragment_count > 0 ? EXT.range_profile_asset : Core.ASSET_INVALID,
		fragment_count   = EXT.range_fragment_count,
		fragment_spread  = spread,
		owner_entity     = 0,
		seed             = editor_ballistics_next_seed(),
	}
	res := Core.engine_ballistics_explode(desc)
	if res.error == .None {
		// Explosion and fragment spawn events are queued immediately.
		editor_ballistics_poll_events()
		editor_ballistics_refresh_spread_preview()
	}
	doc_set_text(EXT.range_status_buf[:], &EXT.range_status_len, res.error == .None ? "Explosion fired." : "Explosion failed.")
	editor_ballistics_refresh_telemetry()
	return res
}

editor_ballistics_poll_events :: proc() -> int {
	ev_buf: [32]Core.Ballistics_Event
	total := 0
	for {
		n := Core.engine_ballistics_poll_events(&ev_buf[0], 32)
		if n == 0 do break
		for i in 0 ..< int(n) {
			total += 1
			ev := ev_buf[i]
			EXT.range_last_event = ev
			EXT.range_has_last_event = true
			if EXT.range_event_count < len(EXT.range_events) {
				EXT.range_events[EXT.range_event_count] = ev
				EXT.range_event_count += 1
			}
			if EXT.preview_event_count < len(EXT.preview_events) {
				EXT.preview_events[EXT.preview_event_count] = ev
				EXT.preview_event_count += 1
			}
			if ev.kind == .Hit || ev.kind == .Penetrated || ev.kind == .Ricochet ||
			   ev.kind == .Stopped || ev.kind == .Explosion || ev.kind == .Fragment_Spawned {
				if EXT.path_point_count < len(EXT.path_points) {
					EXT.path_points[EXT.path_point_count] = ev.position
					EXT.path_point_count += 1
				}
			}
		}
		if n < 32 do break
	}
	return total
}

editor_ballistics_step :: proc(dt: f32) {
	if dt <= 0 do return
	if EXT.range_active && !EXT.range_paused {
		Core.engine_physics_world_step(dt, 1)
	}
	Core.engine_ballistics_step(dt)
	_ = editor_ballistics_poll_events()
	editor_ballistics_refresh_telemetry()
}

@(private)
editor_ballistics_refresh_telemetry :: proc() {
	EXT.budget = {}
	_ = Core.engine_ballistics_budget_stats(&EXT.budget)
}

@(private)
editor_ballistics_overlay_sync :: proc() {
	visible := EXT.overlay_enabled && EXT.built
	if visible && EXT.ep != nil && EXT.ep.viewport_active != nil {
		visible = EXT.ep.viewport_active(EXT.ep.instance)
	}
	if !visible {
		editor_ballistics_overlay_clear()
		return
	}
	builder := Bell_Overlay_Builder {
		verts    = &BALLISTICS_OVERLAY_VERTS[0],
		capacity = BALLISTICS_EDITOR_OVERLAY_CAP,
	}
	yellow := [4]f32{1.0, 0.85, 0.25, 1}
	cyan := [4]f32{0.25, 0.85, 1.0, 1}
	green := [4]f32{0.35, 0.95, 0.45, 1}
	orange := [4]f32{0.95, 0.55, 0.2, 1}
	red := [4]f32{0.95, 0.3, 0.25, 1}
	magenta := [4]f32{0.85, 0.4, 0.95, 1}

	// Spread preview rays.
	for i in 0 ..< EXT.spread_preview_count {
		dir := EXT.spread_preview_dirs[i]
		bell_overlay_add_line(
			&builder,
			EXT.range_origin,
			bell_vec_add(EXT.range_origin, bell_vec_scale(dir, 12)),
			yellow,
		)
	}

	// Impact path polyline (flight/ricochet/penetration points).
	if EXT.path_has_origin && EXT.path_point_count > 0 {
		for i in 1 ..< EXT.path_point_count {
			bell_overlay_add_line(&builder, EXT.path_points[i - 1], EXT.path_points[i], cyan)
		}
	}

	// Event markers and directional vectors.
	for i in 0 ..< EXT.preview_event_count {
		ev := EXT.preview_events[i]
		switch ev.kind {
		case .Hit:
			bell_overlay_add_cross(&builder, ev.position, ev.normal, 0.25, cyan)
		case .Penetrated:
			bell_overlay_add_line(
				&builder, ev.position,
				bell_vec_add(ev.position, bell_vec_scale(ev.direction, 2.0)), green,
			)
		case .Ricochet:
			bell_overlay_add_line(
				&builder, ev.position,
				bell_vec_add(ev.position, bell_vec_scale(ev.direction, 3.0)), orange,
			)
			bell_overlay_add_cross(&builder, ev.position, ev.normal, 0.2, orange)
		case .Stopped:
			bell_overlay_add_cross(&builder, ev.position, ev.normal, 0.2, red)
		case .Explosion:
			radius := max(ev.radius, f32(0.1))
			for plane in 0 ..< 3 do bell_overlay_add_circle(&builder, ev.position, radius, plane, red)
		case .Fragment_Spawned:
			bell_overlay_add_line(
				&builder, ev.position,
				bell_vec_add(ev.position, bell_vec_scale(ev.direction, 2.5)), magenta,
			)
		}
	}

	EXT.overlay_vertex_count = builder.count
	if builder.count > 0 {
		if r := EXT.renderer; r != nil && r.overlay_layer_lines_set != nil {
			_ = r.overlay_layer_lines_set(BALLISTICS_EDITOR_OVERLAY_LAYER, &BALLISTICS_OVERLAY_VERTS[0], u32(builder.count))
			EXT.overlay_active = true
			EXT.overlay_set_calls += 1
		}
	} else {
		editor_ballistics_overlay_clear()
	}
}

@(private)
editor_ballistics_overlay_clear :: proc() {
	if EXT.overlay_active {
		if r := EXT.renderer; r != nil && r.overlay_layer_lines_clear != nil {
			r.overlay_layer_lines_clear(BALLISTICS_EDITOR_OVERLAY_LAYER)
		}
		EXT.overlay_active = false
	}
	EXT.overlay_vertex_count = 0
}
