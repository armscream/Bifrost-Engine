// BF_Ballistics/Profile.odin
//
// `.bballistic` profile and `.barmor` material loading plus the fixed
// curve/profile/material caches. Profiles and materials resolve through the
// engine asset database (Asset_ID -> source -> file) and are copied into
// preallocated slots so steady-state spawning never allocates.

package BF_Ballistics

import "core:mem"
import "core:os"

import Core "../../Core"
import formats "../../Shared/Asset_Formats"

@(private)
ballistics_copy_name :: proc(dst: []u8, src: string) -> u32 {
	if len(dst) == 0 do return 0
	for i in 0 ..< len(dst) do dst[i] = 0
	n := min(len(src), len(dst) - 1)
	if n > 0 do mem.copy(raw_data(dst), raw_data(src), n)
	return u32(n)
}

@(private)
ballistics_curve_slot_locked :: proc(curve: Core.Ballistics_Curve_ID) -> (^Ballistics_Curve_Slot, bool) {
	if curve == Core.BALLISTICS_CURVE_NONE do return nil, false
	idx := int(curve) - 1
	if idx < 0 || idx >= BALLISTICS_MAX_CURVES do return nil, false
	slot := &BALLISTICS.curves[idx]
	if !slot.active do return nil, false
	return slot, true
}

ballistics_curve_register_locked :: proc(
	points: [^]Core.Ballistics_Curve_Point,
	count: u32,
) -> Core.Ballistics_Curve_ID {
	if points == nil || count == 0 || int(count) > BALLISTICS_CURVE_MAX_POINTS {
		return Core.BALLISTICS_CURVE_NONE
	}
	for i in 0 ..< BALLISTICS_MAX_CURVES {
		slot := &BALLISTICS.curves[i]
		if slot.active {
			if slot.count != count do continue
			same := true
			for j in 0 ..< int(count) {
				if slot.points[j] != points[j] {
					same = false
					break
				}
			}
			if same do return Core.Ballistics_Curve_ID(i + 1)
			continue
		}
		slot.active = true
		slot.count = count
		for j in 0 ..< int(count) do slot.points[j] = points[j]
		return Core.Ballistics_Curve_ID(i + 1)
	}
	return Core.BALLISTICS_CURVE_NONE
}

ballistics_curve_sample_locked :: proc(curve: Core.Ballistics_Curve_ID, x: f32) -> (f32, bool) {
	slot, ok := ballistics_curve_slot_locked(curve)
	if !ok do return 0, false
	n := int(slot.count)
	if n <= 0 do return 0, false
	if n == 1 do return slot.points[0].y, true
	if x <= slot.points[0].x do return slot.points[0].y, true
	if x >= slot.points[n - 1].x do return slot.points[n - 1].y, true
	for i in 1 ..< n {
		a := slot.points[i - 1]
		b := slot.points[i]
		if x <= b.x {
			span := b.x - a.x
			if abs(span) <= 1e-6 do return b.y, true
			t := (x - a.x) / span
			return a.y + (b.y - a.y) * t, true
		}
	}
	return slot.points[n - 1].y, true
}

@(private)
ballistics_resolve_curve_index_locked :: proc(
	view_curves: []formats.BBAL_Curve,
	curve_ids: []Core.Ballistics_Curve_ID,
	index: i32,
) -> Core.Ballistics_Curve_ID {
	if index == formats.BBAL_CURVE_NONE do return Core.BALLISTICS_CURVE_NONE
	i := int(index)
	if i < 0 || i >= len(curve_ids) do return Core.BALLISTICS_CURVE_NONE
	return curve_ids[i]
}

@(private)
ballistics_profile_find_slot_locked :: proc(asset: Core.Asset_ID) -> ^Profile_Slot {
	for i in 0 ..< BALLISTICS_MAX_PROFILES {
		slot := &BALLISTICS.profiles[i]
		if slot.active && slot.asset == asset do return slot
	}
	return nil
}

@(private)
ballistics_profile_free_slot_locked :: proc() -> ^Profile_Slot {
	for i in 0 ..< BALLISTICS_MAX_PROFILES {
		slot := &BALLISTICS.profiles[i]
		if !slot.active do return slot
	}
	return nil
}

// ballistics_profile_ensure_locked returns the resolved profile slot for an
// Asset_ID, loading and caching the `.bballistic` file on first use. With
// `force_reload` an existing slot is reparsed in place (editor edits/tests).
ballistics_profile_ensure_locked :: proc(
	asset: Core.Asset_ID,
	force_reload := false,
) -> (^Profile_Slot, bool) {
	if asset == Core.ASSET_INVALID do return nil, false
	existing := ballistics_profile_find_slot_locked(asset)
	if existing != nil && !force_reload do return existing, true
	if BALLISTICS.asset_db == nil do BALLISTICS.asset_db = Core.engine_asset_db()
	record := Core.asset_get(BALLISTICS.asset_db, asset)
	if record == nil || len(record.source) == 0 do return nil, false
	slot := existing
	if slot == nil do slot = ballistics_profile_free_slot_locked()
	if slot == nil do return nil, false

	path, path_ok := ballistics_resolve_asset_path(record.source)
	if !path_ok do return nil, false
	defer delete(path)

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return nil, false
	defer delete(data)

	view, parsed := formats.bballistic_view_parse(data, context.allocator)
	if !parsed do return nil, false
	defer formats.bballistic_view_destroy(&view)

	curve_ids: [formats.BBAL_MAX_CURVES]Core.Ballistics_Curve_ID
	for curve, ci in view.curves {
		if ci >= formats.BBAL_MAX_CURVES do break
		src := formats.bballistic_curve_points(&view, ci)
		count := min(len(src), BALLISTICS_CURVE_MAX_POINTS)
		tmp: [BALLISTICS_CURVE_MAX_POINTS]Core.Ballistics_Curve_Point
		for i in 0 ..< count do tmp[i] = {x = src[i].x, y = src[i].y}
		curve_ids[ci] = ballistics_curve_register_locked(&tmp[0], u32(count))
	}

	h := view.header
	performance := Core.Ballistics_Performance(h.performance)
	profile := Core.Ballistics_Projectile_Profile {
		performance       = performance,
		feature_override  = h.feature_override != 0,
		drag_model        = Core.Ballistics_Drag_Model(h.drag_model),
		penetration_model = Core.Ballistics_Penetration_Model(h.penetration_model),
		mass              = h.mass,
		caliber_mm        = h.caliber_mm,
		cross_section     = h.cross_section,
		ballistic_coefficient = h.ballistic_coefficient,
		muzzle_velocity   = h.muzzle_velocity,
		gravity_scale     = h.gravity_scale,
		wind_response     = h.wind_response,
		collision_radius  = h.collision_radius,
		speed_loss_per_mm_rha     = h.speed_loss_per_mm_rha,
		ricochet_energy_retention = h.ricochet_energy_retention,
		ricochet_scatter_deg      = h.ricochet_scatter_deg,
		impact_effect     = Core.Asset_ID(h.impact_effect),
		impact_decal      = Core.Asset_ID(h.impact_decal),
		tracer_effect     = Core.Asset_ID(h.tracer_effect),
		damage_payload    = h.damage_payload,
		penetration_curve = ballistics_resolve_curve_index_locked(
			view.curves, curve_ids[:len(view.curves)], h.penetration_curve,
		),
		ricochet_angle_curve = ballistics_resolve_curve_index_locked(
			view.curves, curve_ids[:len(view.curves)], h.ricochet_angle_curve,
		),
	}
	profile.name_len = ballistics_copy_name(profile.name[:], formats.bballistic_name(&view))

	// Resolve features from the performance preset unless the profile overrides.
	if h.feature_override != 0 {
		profile.features = transmute(Core.Ballistics_Features)h.features
	} else {
		mask := formats.bballistic_default_features_for_performance(h.performance)
		profile.features = transmute(Core.Ballistics_Features)mask
	}

	// Limits: fill unauthored/zero fields from the performance preset.
	def_limits := formats.bballistic_default_limits_for_performance(h.performance)
	limits := Core.Ballistics_Limits {
		max_ricochets    = view.limits.max_ricochets,
		max_penetrations = view.limits.max_penetrations,
		max_distance     = view.limits.max_distance,
		max_time         = view.limits.max_time,
		max_substeps     = view.limits.max_substeps,
		max_impacts      = view.limits.max_impacts,
	}
	fully_unauthored := limits.max_ricochets == 0 && limits.max_penetrations == 0 &&
		limits.max_distance <= 0 && limits.max_time <= 0 &&
		limits.max_substeps == 0 && limits.max_impacts == 0
	if fully_unauthored {
		limits = Core.Ballistics_Limits {
			max_ricochets    = def_limits.max_ricochets,
			max_penetrations = def_limits.max_penetrations,
			max_distance     = def_limits.max_distance,
			max_time         = def_limits.max_time,
			max_substeps     = def_limits.max_substeps,
			max_impacts      = def_limits.max_impacts,
		}
	} else {
		if limits.max_distance <= 0 do limits.max_distance = def_limits.max_distance
		if limits.max_time <= 0 do limits.max_time = def_limits.max_time
		if limits.max_substeps == 0 do limits.max_substeps = def_limits.max_substeps
		if limits.max_impacts == 0 do limits.max_impacts = def_limits.max_impacts
	}
	if limits.max_distance <= 0 do limits.max_distance = 4000
	if limits.max_time <= 0 do limits.max_time = 10
	profile.limits = limits

	slot.active = true
	slot.asset = asset
	slot.profile = profile
	slot.resolved = true
	return slot, true
}

ballistics_material_default :: proc() -> Core.Ballistics_Material {
	return Core.Ballistics_Material {
		material_id          = 0,
		rha_per_mm           = 1.0,
		hardness             = 1.0,
		density              = 7.85,
		softness             = 0.0,
		critical_angle_deg   = 70.0,
		energy_retention     = 0.6,
		scatter_deg          = 3.0,
		overmatch            = 1.5,
		normalization        = 0.75,
		spall                = 0.5,
		exit_modifier        = 1.0,
		nominal_thickness_mm = 10.0,
		ricochet_angle_curve = Core.BALLISTICS_CURVE_NONE,
		penetration_curve    = Core.BALLISTICS_CURVE_NONE,
	}
}

@(private)
ballistics_material_find_locked :: proc(material_id: u32) -> (Core.Ballistics_Material, bool) {
	for i in 0 ..< BALLISTICS_MAX_MATERIALS {
		slot := &BALLISTICS.materials[i]
		if slot.active && slot.material.material_id == material_id {
			return slot.material, true
		}
	}
	return {}, false
}

ballistics_material_for_hit_locked :: proc(
	user: rawptr,
	body: Core.Physics_Body_Handle,
) -> Core.Ballistics_Material {
	_ = body
	material_id := Core.engine_ballistics_material_id_from_user(user)
	if material_id != 0 {
		if material, ok := ballistics_material_find_locked(material_id); ok do return material
	}
	return ballistics_material_default()
}

@(private)
ballistics_material_ensure_locked :: proc(asset: Core.Asset_ID) -> (u32, bool) {
	if asset == Core.ASSET_INVALID do return 0, false
	if BALLISTICS.asset_db == nil do BALLISTICS.asset_db = Core.engine_asset_db()
	record := Core.asset_get(BALLISTICS.asset_db, asset)
	if record == nil || len(record.source) == 0 do return 0, false
	path, path_ok := ballistics_resolve_asset_path(record.source)
	if !path_ok do return 0, false
	defer delete(path)
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return 0, false
	defer delete(data)
	view, parsed := formats.barmor_view_parse(data, context.allocator)
	if !parsed do return 0, false
	defer formats.barmor_view_destroy(&view)
	material_id := view.header.material_id
	if material_id == 0 do return 0, false
	if existing, ok := ballistics_material_find_locked(material_id); ok {
		_ = existing
		// Reload in place: find the slot owning this id (or a free one).
	}
	slot_idx := -1
	for i in 0 ..< BALLISTICS_MAX_MATERIALS {
		if BALLISTICS.materials[i].active && BALLISTICS.materials[i].material.material_id == material_id {
			slot_idx = i
			break
		}
	}
	if slot_idx < 0 {
		for i in 0 ..< BALLISTICS_MAX_MATERIALS {
			if !BALLISTICS.materials[i].active {
				slot_idx = i
				break
			}
		}
	}
	if slot_idx < 0 do return 0, false

	curve_ids: [formats.BARMOR_MAX_CURVES]Core.Ballistics_Curve_ID
	for curve, ci in view.curves {
		if ci >= formats.BARMOR_MAX_CURVES do break
		src := formats.barmor_curve_points(&view, ci)
		count := min(len(src), BALLISTICS_CURVE_MAX_POINTS)
		tmp: [BALLISTICS_CURVE_MAX_POINTS]Core.Ballistics_Curve_Point
		for i in 0 ..< count do tmp[i] = {x = src[i].x, y = src[i].y}
		curve_ids[ci] = ballistics_curve_register_locked(&tmp[0], u32(count))
	}
	resolve_curve := proc(
		ids: []Core.Ballistics_Curve_ID,
		index: i32,
	) -> Core.Ballistics_Curve_ID {
		if index == formats.BARMOR_CURVE_NONE do return Core.BALLISTICS_CURVE_NONE
		i := int(index)
		if i < 0 || i >= len(ids) do return Core.BALLISTICS_CURVE_NONE
		return ids[i]
	}
	material := Core.Ballistics_Material {
		material_id         = material_id,
		flags               = view.header.flags,
		rha_per_mm          = view.header.rha_per_mm,
		hardness            = view.header.hardness,
		density             = view.header.density,
		softness            = view.header.softness,
		critical_angle_deg  = view.ricochet.critical_angle_deg,
		energy_retention    = view.ricochet.energy_retention,
		scatter_deg         = view.ricochet.scatter_deg,
		overmatch           = view.penetration.overmatch,
		normalization       = view.penetration.normalization,
		spall               = view.penetration.spall,
		exit_modifier       = view.penetration.exit_modifier,
		nominal_thickness_mm = view.penetration.nominal_thickness_mm,
		ricochet_angle_curve = resolve_curve(curve_ids[:len(view.curves)], view.ricochet.critical_angle_curve),
		penetration_curve    = resolve_curve(curve_ids[:len(view.curves)], view.penetration.penetration_curve),
	}
	material.name_len = ballistics_copy_name(material.name[:], formats.barmor_name(&view))
	BALLISTICS.materials[slot_idx] = Material_Slot{active = true, material = material}
	return material_id, true
}
