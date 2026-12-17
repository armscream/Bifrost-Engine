// BF_Editor_Ballistics/Authoring.odin
//
// Editable `.bballistic` profile and `.barmor` material documents with load/save
// and snapshot-based undo commands on the editor undo stack.

package BF_Editor_Ballistics

import "base:runtime"
import "core:mem"
import "core:os"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"

BALLISTICS_EDITOR_PATH_MAX :: 512
BALLISTICS_EDITOR_NAME_MAX :: 64
BALLISTICS_EDITOR_CURVE_POINTS :: 64

Editor_Curve_Doc :: struct {
	kind:        u8,
	point_count: int,
	points:      [BALLISTICS_EDITOR_CURVE_POINTS]formats.BBAL_Curve_Point,
}

Profile_Doc :: struct {
	path:                      [BALLISTICS_EDITOR_PATH_MAX]u8,
	path_len:                  int,
	name:                      [BALLISTICS_EDITOR_NAME_MAX]u8,
	name_len:                  int,
	performance:               u8,
	feature_override:          bool,
	features:                  u16,
	drag_model:                u8,
	penetration_model:         u8,
	limits:                    formats.BBAL_Limits,
	mass:                      f32,
	caliber_mm:                f32,
	cross_section:             f32,
	ballistic_coefficient:     f32,
	muzzle_velocity:           f32,
	gravity_scale:             f32,
	wind_response:             f32,
	collision_radius:          f32,
	penetration_curve:         i32,
	speed_loss_per_mm_rha:     f32,
	ricochet_angle_curve:      i32,
	ricochet_energy_retention: f32,
	ricochet_scatter_deg:      f32,
	impact_effect:             u32,
	impact_decal:              u32,
	tracer_effect:             u32,
	damage_payload:            u32,
	curve_count:               int,
	curves:                    [formats.BBAL_MAX_CURVES]Editor_Curve_Doc,
}

Material_Curve_Doc :: struct {
	kind:        u8,
	point_count: int,
	points:      [BALLISTICS_EDITOR_CURVE_POINTS]formats.BARMOR_Curve_Point,
}

Material_Doc :: struct {
	path:                 [BALLISTICS_EDITOR_PATH_MAX]u8,
	path_len:             int,
	name:                 [BALLISTICS_EDITOR_NAME_MAX]u8,
	name_len:             int,
	material_id:          u32,
	flags:                u32,
	rha_per_mm:           f32,
	hardness:             f32,
	density:              f32,
	softness:             f32,
	critical_angle_deg:   f32,
	energy_retention:     f32,
	scatter_deg:          f32,
	overmatch:            f32,
	normalization:        f32,
	spall:                f32,
	exit_modifier:        f32,
	nominal_thickness_mm: f32,
	ricochet_curve:       i32,
	penetration_curve:    i32,
	curve_count:          int,
	curves:               [formats.BARMOR_MAX_CURVES]Material_Curve_Doc,
}

doc_set_text :: proc(buf: []u8, len_out: ^int, text: string) {
	for i in 0 ..< len(buf) do buf[i] = 0
	n := min(len(text), len(buf) - 1)
	if n > 0 do mem.copy(raw_data(buf), raw_data(text), n)
	len_out^ = n
}

doc_text :: proc(buf: []u8, length: int) -> string {
	n := clamp(length, 0, len(buf))
	return string(buf[:n])
}

profile_doc_set_path :: proc(doc: ^Profile_Doc, path: string) {
	doc_set_text(doc.path[:], &doc.path_len, path)
}

profile_doc_path :: proc(doc: ^Profile_Doc) -> string {
	return doc_text(doc.path[:], doc.path_len)
}

profile_doc_name :: proc(doc: ^Profile_Doc) -> string {
	return doc_text(doc.name[:], doc.name_len)
}

material_doc_set_path :: proc(doc: ^Material_Doc, path: string) {
	doc_set_text(doc.path[:], &doc.path_len, path)
}

material_doc_path :: proc(doc: ^Material_Doc) -> string {
	return doc_text(doc.path[:], doc.path_len)
}

material_doc_name :: proc(doc: ^Material_Doc) -> string {
	return doc_text(doc.name[:], doc.name_len)
}

profile_doc_default :: proc() -> Profile_Doc {
	data := formats.bballistic_data_default(formats.BBAL_PERFORMANCE_STANDARD)
	doc: Profile_Doc
	doc_set_text(doc.name[:], &doc.name_len, "new_profile")
	doc.performance = data.performance
	doc.feature_override = data.feature_override
	doc.features = data.features
	doc.drag_model = data.drag_model
	doc.penetration_model = data.penetration_model
	doc.limits = data.limits
	doc.mass = data.mass
	doc.caliber_mm = data.caliber_mm
	doc.cross_section = data.cross_section
	doc.ballistic_coefficient = data.ballistic_coefficient
	doc.muzzle_velocity = data.muzzle_velocity
	doc.gravity_scale = data.gravity_scale
	doc.wind_response = data.wind_response
	doc.collision_radius = data.collision_radius
	doc.penetration_curve = formats.BBAL_CURVE_NONE
	doc.speed_loss_per_mm_rha = data.speed_loss_per_mm_rha
	doc.ricochet_angle_curve = formats.BBAL_CURVE_NONE
	doc.ricochet_energy_retention = data.ricochet_energy_retention
	doc.ricochet_scatter_deg = data.ricochet_scatter_deg
	doc.impact_effect = 0
	doc.impact_decal = 0
	doc.tracer_effect = 0
	doc.damage_payload = 0
	return doc
}

material_doc_default :: proc() -> Material_Doc {
	data := formats.barmor_data_default(1)
	doc: Material_Doc
	doc_set_text(doc.name[:], &doc.name_len, "new_material")
	doc.material_id = data.material_id
	doc.flags = data.flags
	doc.rha_per_mm = data.rha_per_mm
	doc.hardness = data.hardness
	doc.density = data.density
	doc.softness = data.softness
	doc.critical_angle_deg = data.ricochet.critical_angle_deg
	doc.energy_retention = data.ricochet.energy_retention
	doc.scatter_deg = data.ricochet.scatter_deg
	doc.overmatch = data.penetration.overmatch
	doc.normalization = data.penetration.normalization
	doc.spall = data.penetration.spall
	doc.exit_modifier = data.penetration.exit_modifier
	doc.nominal_thickness_mm = data.penetration.nominal_thickness_mm
	doc.ricochet_curve = formats.BARMOR_CURVE_NONE
	doc.penetration_curve = formats.BARMOR_CURVE_NONE
	return doc
}

profile_doc_feature :: proc(doc: ^Profile_Doc, index: int) -> bool {
	if doc == nil || index < 0 || index >= 11 do return false
	return (doc.features & (u16(1) << u16(index))) != 0
}

profile_doc_set_feature :: proc(doc: ^Profile_Doc, index: int, on: bool) {
	if doc == nil || index < 0 || index >= 11 do return
	mask := u16(1) << u16(index)
	if on {
		doc.features |= mask
	} else {
		doc.features &= ~mask
	}
}

profile_doc_ensure_curves :: proc(doc: ^Profile_Doc) {
	if doc.penetration_curve == formats.BBAL_CURVE_NONE && doc.curve_count < len(doc.curves) {
		idx := doc.curve_count
		doc.curve_count += 1
		curve := &doc.curves[idx]
		curve.kind = formats.BBAL_CURVE_PENETRATION
		curve.point_count = 3
		curve.points[0] = {0, 0}
		curve.points[1] = {500, 10}
		curve.points[2] = {1000, 15}
		doc.penetration_curve = i32(idx)
	}
	if doc.ricochet_angle_curve == formats.BBAL_CURVE_NONE && doc.curve_count < len(doc.curves) {
		idx := doc.curve_count
		doc.curve_count += 1
		curve := &doc.curves[idx]
		curve.kind = formats.BBAL_CURVE_RICOCHET
		curve.point_count = 2
		curve.points[0] = {0, 75}
		curve.points[1] = {1000, 60}
		doc.ricochet_angle_curve = i32(idx)
	}
}

profile_doc_refresh_curve_defaults :: proc(doc: ^Profile_Doc) {
	if doc.penetration_curve != formats.BBAL_CURVE_NONE {
		idx := int(doc.penetration_curve)
		if idx >= 0 && idx < doc.curve_count {
			c := &doc.curves[idx]
			if c.point_count <= 0 {
				c.point_count = 3
				c.points[0] = {0, 0}
				c.points[1] = {500, 10}
				c.points[2] = {1000, 15}
				doc.features |= formats.BBAL_FEATURE_PENETRATION
			}
		}
	}
	if doc.ricochet_angle_curve != formats.BBAL_CURVE_NONE {
		idx := int(doc.ricochet_angle_curve)
		if idx >= 0 && idx < doc.curve_count {
			c := &doc.curves[idx]
			if c.point_count <= 0 {
				c.point_count = 2
				c.points[0] = {0, 75}
				c.points[1] = {1000, 60}
				doc.features |= formats.BBAL_FEATURE_RICOCHET
			}
		}
	}
}

profile_doc_load :: proc(doc: ^Profile_Doc, path: string, allocator := context.allocator) -> bool {
	if doc == nil || len(path) == 0 do return false
	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil do return false
	defer delete(data, allocator)
	view, parsed := formats.bballistic_view_parse(data, allocator)
	if !parsed do return false
	defer formats.bballistic_view_destroy(&view)

	doc^ = Profile_Doc{}
	profile_doc_set_path(doc, path)
	doc_set_text(doc.name[:], &doc.name_len, formats.bballistic_name(&view))
	h := view.header
	doc.performance = h.performance
	doc.feature_override = h.feature_override != 0
	doc.features = h.features
	doc.drag_model = h.drag_model
	doc.penetration_model = h.penetration_model
	doc.limits = formats.BBAL_Limits {
		max_ricochets    = view.limits.max_ricochets,
		max_penetrations = view.limits.max_penetrations,
		max_substeps     = view.limits.max_substeps,
		max_impacts      = view.limits.max_impacts,
		max_distance     = view.limits.max_distance,
		max_time         = view.limits.max_time,
	}
	doc.mass = h.mass
	doc.caliber_mm = h.caliber_mm
	doc.cross_section = h.cross_section
	doc.ballistic_coefficient = h.ballistic_coefficient
	doc.muzzle_velocity = h.muzzle_velocity
	doc.gravity_scale = h.gravity_scale
	doc.wind_response = h.wind_response
	doc.collision_radius = h.collision_radius
	doc.penetration_curve = h.penetration_curve
	doc.speed_loss_per_mm_rha = h.speed_loss_per_mm_rha
	doc.ricochet_angle_curve = h.ricochet_angle_curve
	doc.ricochet_energy_retention = h.ricochet_energy_retention
	doc.ricochet_scatter_deg = h.ricochet_scatter_deg
	doc.impact_effect = h.impact_effect
	doc.impact_decal = h.impact_decal
	doc.tracer_effect = h.tracer_effect
	doc.damage_payload = h.damage_payload
	doc.curve_count = min(len(view.curves), formats.BBAL_MAX_CURVES)
	for i in 0 ..< doc.curve_count {
		src := formats.bballistic_curve_points(&view, i)
		n := min(len(src), BALLISTICS_EDITOR_CURVE_POINTS)
		doc.curves[i].kind = view.curves[i].kind
		doc.curves[i].point_count = n
		for j in 0 ..< n do doc.curves[i].points[j] = src[j]
	}
	return true
}

profile_doc_save :: proc(doc: ^Profile_Doc, allocator := context.allocator) -> bool {
	if doc == nil do return false
	path := profile_doc_path(doc)
	if len(path) == 0 do return false
	data: formats.Bballistic_Data
	data.name = profile_doc_name(doc)
	data.performance = doc.performance
	data.feature_override = doc.feature_override
	data.features = doc.features
	data.drag_model = doc.drag_model
	data.penetration_model = doc.penetration_model
	data.limits = formats.BBAL_Limits {
		max_ricochets    = doc.limits.max_ricochets,
		max_penetrations = doc.limits.max_penetrations,
		max_substeps     = doc.limits.max_substeps,
		max_impacts      = doc.limits.max_impacts,
		max_distance     = doc.limits.max_distance,
		max_time         = doc.limits.max_time,
	}
	data.mass = doc.mass
	data.caliber_mm = doc.caliber_mm
	data.cross_section = doc.cross_section
	data.ballistic_coefficient = doc.ballistic_coefficient
	data.muzzle_velocity = doc.muzzle_velocity
	data.gravity_scale = doc.gravity_scale
	data.wind_response = doc.wind_response
	data.collision_radius = doc.collision_radius
	data.penetration_curve = doc.penetration_curve
	data.speed_loss_per_mm_rha = doc.speed_loss_per_mm_rha
	data.ricochet_angle_curve = doc.ricochet_angle_curve
	data.ricochet_energy_retention = doc.ricochet_energy_retention
	data.ricochet_scatter_deg = doc.ricochet_scatter_deg
	data.impact_effect = doc.impact_effect
	data.impact_decal = doc.impact_decal
	data.tracer_effect = doc.tracer_effect
	data.damage_payload = doc.damage_payload

	curve_data: [formats.BBAL_MAX_CURVES]formats.Bballistic_Curve_Data
	count := clamp(doc.curve_count, 0, formats.BBAL_MAX_CURVES)
	for i in 0 ..< count {
		n := clamp(doc.curves[i].point_count, 0, BALLISTICS_EDITOR_CURVE_POINTS)
		curve_data[i] = formats.Bballistic_Curve_Data {
			kind   = doc.curves[i].kind,
			points = doc.curves[i].points[:n],
		}
	}
	data.curves = curve_data[:count]
	return formats.bballistic_write_file(path, &data, allocator)
}

material_doc_load :: proc(doc: ^Material_Doc, path: string, allocator := context.allocator) -> bool {
	if doc == nil || len(path) == 0 do return false
	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil do return false
	defer delete(data, allocator)
	view, parsed := formats.barmor_view_parse(data, allocator)
	if !parsed do return false
	defer formats.barmor_view_destroy(&view)
	doc^ = Material_Doc{}
	material_doc_set_path(doc, path)
	doc_set_text(doc.name[:], &doc.name_len, formats.barmor_name(&view))
	h := view.header
	doc.material_id = h.material_id
	doc.flags = h.flags
	doc.rha_per_mm = h.rha_per_mm
	doc.hardness = h.hardness
	doc.density = h.density
	doc.softness = h.softness
	doc.critical_angle_deg = view.ricochet.critical_angle_deg
	doc.energy_retention = view.ricochet.energy_retention
	doc.scatter_deg = view.ricochet.scatter_deg
	doc.overmatch = view.penetration.overmatch
	doc.normalization = view.penetration.normalization
	doc.spall = view.penetration.spall
	doc.exit_modifier = view.penetration.exit_modifier
	doc.nominal_thickness_mm = view.penetration.nominal_thickness_mm
	doc.ricochet_curve = view.ricochet.critical_angle_curve
	doc.penetration_curve = view.penetration.penetration_curve
	doc.curve_count = min(len(view.curves), formats.BARMOR_MAX_CURVES)
	for i in 0 ..< doc.curve_count {
		src := formats.barmor_curve_points(&view, i)
		n := min(len(src), BALLISTICS_EDITOR_CURVE_POINTS)
		doc.curves[i].kind = view.curves[i].kind
		doc.curves[i].point_count = n
		for j in 0 ..< n do doc.curves[i].points[j] = src[j]
	}
	return true
}

material_doc_save :: proc(doc: ^Material_Doc, allocator := context.allocator) -> bool {
	if doc == nil do return false
	path := material_doc_path(doc)
	if len(path) == 0 do return false
	data: formats.Barmor_Data
	data.name = material_doc_name(doc)
	data.material_id = doc.material_id
	data.flags = doc.flags
	data.rha_per_mm = doc.rha_per_mm
	data.hardness = doc.hardness
	data.density = doc.density
	data.softness = doc.softness
	data.ricochet = formats.BARMOR_Ricochet {
		critical_angle_deg   = doc.critical_angle_deg,
		energy_retention     = doc.energy_retention,
		scatter_deg          = doc.scatter_deg,
		critical_angle_curve = doc.ricochet_curve,
	}
	data.penetration = formats.BARMOR_Penetration {
		overmatch            = doc.overmatch,
		normalization        = doc.normalization,
		spall                = doc.spall,
		exit_modifier        = doc.exit_modifier,
		nominal_thickness_mm = doc.nominal_thickness_mm,
		penetration_curve    = doc.penetration_curve,
	}
	curve_data: [formats.BARMOR_MAX_CURVES]formats.Barmor_Curve_Data
	count := clamp(doc.curve_count, 0, formats.BARMOR_MAX_CURVES)
	for i in 0 ..< count {
		n := clamp(doc.curves[i].point_count, 0, BALLISTICS_EDITOR_CURVE_POINTS)
		curve_data[i] = formats.Barmor_Curve_Data {
			kind   = doc.curves[i].kind,
			points = doc.curves[i].points[:n],
		}
	}
	data.curves = curve_data[:count]
	return formats.barmor_write_file(path, &data, allocator)
}

// --- Undo commands ---------------------------------------------------------

Undo_Kind :: enum u8 {
	Profile,
	Material,
}

Ballistics_Undo_Command :: struct {
	kind:            Undo_Kind,
	profile_before:  Profile_Doc,
	profile_after:   Profile_Doc,
	material_before: Material_Doc,
	material_after:  Material_Doc,
}

@(private)
ballistics_undo_apply :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Ballistics_Undo_Command)user
	if cmd == nil do return false
	switch cmd.kind {
	case .Profile:
		EXT.profile_doc = cmd.profile_after
	case .Material:
		EXT.material_doc = cmd.material_after
	}
	ballistics_editor_on_docs_changed()
	return true
}

@(private)
ballistics_undo_revert :: proc "c" (user: rawptr) -> bool {
	context = runtime.default_context()
	cmd := cast(^Ballistics_Undo_Command)user
	if cmd == nil do return false
	switch cmd.kind {
	case .Profile:
		EXT.profile_doc = cmd.profile_before
	case .Material:
		EXT.material_doc = cmd.material_before
	}
	ballistics_editor_on_docs_changed()
	return true
}

@(private)
ballistics_undo_drop :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	cmd := cast(^Ballistics_Undo_Command)user
	if cmd == nil do return
	free(cmd, ballistics_editor_allocator())
}

editor_ballistics_push_undo :: proc(cmd: Ballistics_Undo_Command) -> bool {
	ep := EXT.ep
	if ep == nil || ep.push_external_command == nil do return false
	stored := new(Ballistics_Undo_Command, ballistics_editor_allocator())
	if stored == nil do return false
	stored^ = cmd
	desc := CoreEditor.Editor_External_Command {
		owner  = rawptr(&EXT),
		user   = rawptr(stored),
		label  = editor_string("Ballistics edit"),
		apply  = ballistics_undo_apply,
		revert = ballistics_undo_revert,
		drop   = ballistics_undo_drop,
	}
	if !ep.push_external_command(ep.instance, &desc) {
		free(stored, ballistics_editor_allocator())
		return false
	}
	return true
}

// editor_ballistics_apply_profile_doc pushes a profile undo snapshot and stores
// `after` as the current document. Used by the panel Apply button and tests.
editor_ballistics_apply_profile_doc :: proc(after: Profile_Doc) -> bool {
	cmd := Ballistics_Undo_Command {
		kind           = .Profile,
		profile_before = EXT.profile_doc,
		profile_after  = after,
	}
	pushed := editor_ballistics_push_undo(cmd)
	EXT.profile_doc = after
	return pushed
}

editor_ballistics_apply_material_doc :: proc(after: Material_Doc) -> bool {
	cmd := Ballistics_Undo_Command {
		kind            = .Material,
		material_before = EXT.material_doc,
		material_after  = after,
	}
	pushed := editor_ballistics_push_undo(cmd)
	EXT.material_doc = after
	return pushed
}
