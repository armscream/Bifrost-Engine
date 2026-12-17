// Engine/src/Shared/Asset_Formats/ballistics_assets_test.odin
package asset_formats

import "core:testing"

@(test)
bballistic_round_trip_curves_and_limits :: proc(t: ^testing.T) {
	pen_pts := []BBAL_Curve_Point{{0, 0}, {500, 8}, {1000, 14}}
	ric_pts := []BBAL_Curve_Point{{0, 75}, {1000, 60}}
	curves := []Bballistic_Curve_Data{
		{kind = BBAL_CURVE_PENETRATION, points = pen_pts},
		{kind = BBAL_CURVE_RICOCHET, points = ric_pts},
	}
	data := bballistic_data_default(BBAL_PERFORMANCE_FULL)
	data.name = "ap_sniper"
	data.feature_override = true
	data.features = BBAL_FEATURE_GRAVITY | BBAL_FEATURE_PENETRATION | BBAL_FEATURE_RICOCHET
	data.drag_model = BBAL_DRAG_G7
	data.penetration_model = BBAL_PENETRATION_CUSTOM_CURVE
	data.limits = BBAL_Limits {
		max_ricochets    = 2,
		max_penetrations = 3,
		max_substeps     = 4,
		max_impacts      = 6,
		max_distance     = 2500,
		max_time         = 8,
	}
	data.caliber_mm = 12.7
	data.muzzle_velocity = 930
	data.penetration_curve = 0
	data.ricochet_angle_curve = 1
	data.damage_payload = 77
	data.curves = curves

	bytes, ok := bballistic_encode(&data)
	if !ok do testing.fail_now(t, "encode")
	defer delete(bytes)

	view, parsed := bballistic_view_parse(bytes)
	testing.expect(t, parsed, "parse")
	defer bballistic_view_destroy(&view)
	testing.expect_value(t, bballistic_name(&view), "ap_sniper")
	testing.expect_value(t, view.header.performance, BBAL_PERFORMANCE_FULL)
	testing.expect_value(t, view.header.features, data.features)
	testing.expect_value(t, view.header.feature_override, u8(1))
	testing.expect_value(t, view.header.caliber_mm, f32(12.7))
	testing.expect_value(t, view.limits.max_penetrations, u8(3))
	testing.expect_value(t, view.limits.max_impacts, u16(6))
	testing.expect_value(t, view.limits.max_distance, f32(2500))
	testing.expect_value(t, len(view.curves), 2)
	testing.expect(t, abs(bballistic_curve_sample(&view, 0, 750) - 11) < 1e-4)
	testing.expect(t, abs(bballistic_curve_sample(&view, 1, 500) - 67.5) < 1e-4)
	testing.expect_value(t, view.header.damage_payload, u32(77))

	// Bad magic and truncated data are rejected.
	bad := make([]u8, len(bytes))
	defer delete(bad)
	copy(bad, bytes)
	bad[0] = 'X'
	_, bad_ok := bballistic_view_parse(bad)
	testing.expect(t, !bad_ok, "bad magic rejected")
	_, trunc_ok := bballistic_view_parse(bytes[:len(bytes) - 4])
	testing.expect(t, !trunc_ok, "truncated rejected")
}

@(test)
bballistic_encode_rejects_bad_curve_ref :: proc(t: ^testing.T) {
	data := bballistic_data_default(BBAL_PERFORMANCE_STANDARD)
	data.penetration_curve = 0
	_, ok := bballistic_encode(&data)
	testing.expect(t, !ok, "curve ref without curve is rejected")
}

@(test)
barmor_round_trip_and_sample :: proc(t: ^testing.T) {
	angle_pts := []BARMOR_Curve_Point{{0, 72}, {1000, 65}}
	data := barmor_data_default(42)
	data.name = "rha_steel"
	data.rha_per_mm = 1.15
	data.hardness = 1.3
	data.softness = 0.2
	data.ricochet.critical_angle_curve = 0
	data.penetration.overmatch = 1.8
	data.penetration.normalization = 0.7
	data.penetration.nominal_thickness_mm = 25
	data.curves = []Barmor_Curve_Data{
		{kind = BARMOR_CURVE_RICOCHET, points = angle_pts},
	}

	bytes, ok := barmor_encode(&data)
	if !ok do testing.fail_now(t, "encode armor")
	defer delete(bytes)

	view, parsed := barmor_view_parse(bytes)
	testing.expect(t, parsed, "parse armor")
	defer barmor_view_destroy(&view)
	testing.expect_value(t, barmor_name(&view), "rha_steel")
	testing.expect_value(t, view.header.material_id, u32(42))
	testing.expect_value(t, view.header.rha_per_mm, f32(1.15))
	testing.expect_value(t, view.ricochet.critical_angle_curve, i32(0))
	testing.expect_value(t, view.penetration.nominal_thickness_mm, f32(25))
	testing.expect(t, abs(barmor_curve_sample(&view, 0, 500) - 68.5) < 1e-4)

	_, bad := barmor_view_parse(bytes[:len(bytes) - 2])
	testing.expect(t, !bad, "truncated armor rejected")
}
