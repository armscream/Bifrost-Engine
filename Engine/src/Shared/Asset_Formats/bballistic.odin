// Engine/src/Shared/Asset_Formats/bballistic.odin
//
// .bballistic (Bifrost Ballistic Profile) on-disk format and runtime reader.
//
// Sections:
//   1 STRINGS      shared string table (profile name)
//   2 HEADER       BBAL_Header
//   3 LIMITS       BBAL_Limits
//   4 CURVES       BBAL_Curve[curve_count]
//   5 CURVE_POINTS BBAL_Curve_Point[curve_point_count]
//
// Feature bits mirror Core.Ballistics_Feature bit indices so the runtime can
// transmute the stored mask without a per-bit mapping table.

package asset_formats

import "base:runtime"
import "core:mem"
import "core:os"

BBAL_MAGIC :: [4]u8{'B', 'B', 'A', 'L'}

BBAL_VERSION_MAJOR :: u32(1)
BBAL_VERSION_MINOR :: u32(0)
BBAL_VERSION_PATCH :: u32(0)
BBAL_VERSION :: u32(
	(BBAL_VERSION_MAJOR << 24) |
	(BBAL_VERSION_MINOR << 16) |
	(BBAL_VERSION_PATCH << 0),
)

BBAL_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BBAL_SECTION_NONE         :: u32(0)
BBAL_SECTION_STRINGS      :: u32(1)
BBAL_SECTION_HEADER       :: u32(2)
BBAL_SECTION_LIMITS       :: u32(3)
BBAL_SECTION_CURVES       :: u32(4)
BBAL_SECTION_CURVE_POINTS :: u32(5)

BBAL_MAX_CURVES       :: 8
BBAL_MAX_CURVE_POINTS :: 64
BBAL_CURVE_NONE       :: i32(-1)

BBAL_CURVE_PENETRATION :: u8(0)
BBAL_CURVE_RICOCHET   :: u8(1)
BBAL_CURVE_DAMAGE     :: u8(2)
BBAL_CURVE_CUSTOM     :: u8(3)

BBAL_FEATURE_GRAVITY             :: u16(1 << 0)
BBAL_FEATURE_DRAG                :: u16(1 << 1)
BBAL_FEATURE_BALLISTIC_COEFFICIENT :: u16(1 << 2)
BBAL_FEATURE_WIND                :: u16(1 << 3)
BBAL_FEATURE_PENETRATION         :: u16(1 << 4)
BBAL_FEATURE_RICOCHET            :: u16(1 << 5)
BBAL_FEATURE_SPEED_DEGRADATION   :: u16(1 << 6)
BBAL_FEATURE_MATERIAL_PENETRATION :: u16(1 << 7)
BBAL_FEATURE_SUBSTEP             :: u16(1 << 8)
BBAL_FEATURE_SWEPT_QUERY         :: u16(1 << 9)
BBAL_FEATURE_DETERMINISTIC_SPREAD :: u16(1 << 10)
BBAL_FEATURE_ALL                 :: u16(0x07FF)

BBAL_PERFORMANCE_HITSCAN  :: u8(0)
BBAL_PERFORMANCE_CHEAP    :: u8(1)
BBAL_PERFORMANCE_STANDARD :: u8(2)
BBAL_PERFORMANCE_FULL     :: u8(3)
BBAL_PERFORMANCE_CUSTOM   :: u8(4)

BBAL_DRAG_SPHERE   :: u8(0)
BBAL_DRAG_LONG_ROD :: u8(1)
BBAL_DRAG_G1       :: u8(2)
BBAL_DRAG_G7       :: u8(3)
BBAL_DRAG_CUSTOM   :: u8(4)

BBAL_PENETRATION_APPROXIMATE_RHA :: u8(0)
BBAL_PENETRATION_LONG_ROD        :: u8(1)
BBAL_PENETRATION_CHEMICAL        :: u8(2)
BBAL_PENETRATION_CUSTOM_CURVE    :: u8(3)

BBAL_Header :: struct #packed {
	name_offset:               u32,
	performance:               u8,
	feature_override:          u8,
	drag_model:                u8,
	penetration_model:         u8,
	features:                  u16,
	flags:                     u16,
	curve_count:               u32,
	curve_point_count:         u32,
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
	reserved:                  u32,
}

BBAL_Limits :: struct #packed {
	max_ricochets:    u8,
	max_penetrations: u8,
	max_substeps:     u8,
	reserved:         u8,
	max_impacts:      u16,
	reserved2:        u16,
	max_distance:     f32,
	max_time:         f32,
}

BBAL_Curve :: struct #packed {
	kind:         u8,
	reserved:     u8,
	reserved2:    u16,
	point_count:  u32,
	point_offset: u32,
}

BBAL_Curve_Point :: struct #packed {
	x: f32,
	y: f32,
}

// Runtime view; slices point into the container/owned copies and are released
// by bballistic_view_destroy.
Bballistic_View :: struct {
	container:    Container,
	header:       BBAL_Header,
	limits:       BBAL_Limits,
	strings:      []u8,
	curves:       []BBAL_Curve,
	curve_points: []BBAL_Curve_Point,
	allocator:    runtime.Allocator,
}

// Authored profile data used by writers, the editor and tests.
Bballistic_Curve_Data :: struct {
	kind:   u8,
	points: []BBAL_Curve_Point,
}

Bballistic_Data :: struct {
	name:                      string,
	performance:               u8,
	feature_override:          bool,
	features:                  u16,
	drag_model:                u8,
	penetration_model:         u8,
	limits:                    BBAL_Limits,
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
	curves:                    []Bballistic_Curve_Data,
}


bballistic_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bballistic_View, ok: bool) {
	container, parsed := container_parse(data, BBAL_MAGIC, allocator)
	if !parsed do return {}, false
	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BBAL_VERSION_MAJOR {
		bballistic_view_destroy(&view)
		return {}, false
	}
	if !read_struct_at(container_section(&container, BBAL_SECTION_HEADER), &view.header) ||
	   !read_struct_at(container_section(&container, BBAL_SECTION_LIMITS), &view.limits) {
		bballistic_view_destroy(&view)
		return {}, false
	}
	header := view.header
	if int(header.curve_count) > BBAL_MAX_CURVES ||
	   int(header.curve_point_count) > BBAL_MAX_CURVE_POINTS ||
	   header.performance > BBAL_PERFORMANCE_CUSTOM ||
	   header.drag_model > BBAL_DRAG_CUSTOM ||
	   header.penetration_model > BBAL_PENETRATION_CUSTOM_CURVE ||
	   (header.features & ~BBAL_FEATURE_ALL) != 0 ||
	   header.feature_override > 1 {
		bballistic_view_destroy(&view)
		return {}, false
	}
	if !bbal_copy_array(&container, BBAL_SECTION_CURVES, int(header.curve_count), &view.curves, allocator) {
		bballistic_view_destroy(&view)
		return {}, false
	}
	if !bbal_copy_array(
		&container,
		BBAL_SECTION_CURVE_POINTS,
		int(header.curve_point_count),
		&view.curve_points,
		allocator,
	) {
		bballistic_view_destroy(&view)
		return {}, false
	}
	view.strings = container_section(&container, BBAL_SECTION_STRINGS)
	if !bballistic_validate(&view) {
		bballistic_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
bbal_copy_array :: proc(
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
bballistic_validate :: proc(view: ^Bballistic_View) -> bool {
	if view == nil do return false
	h := view.header
	if len(view.curves) != int(h.curve_count) do return false
	if len(view.curve_points) != int(h.curve_point_count) do return false
	for curve in view.curves {
		start := int(curve.point_offset)
		count := int(curve.point_count)
		if count <= 0 do return false
		if start < 0 || start + count > len(view.curve_points) do return false
	}
	if h.penetration_curve != BBAL_CURVE_NONE {
		if h.penetration_curve < 0 || int(h.penetration_curve) >= len(view.curves) {
			return false
		}
	}
	if h.ricochet_angle_curve != BBAL_CURVE_NONE {
		if h.ricochet_angle_curve < 0 || int(h.ricochet_angle_curve) >= len(view.curves) {
			return false
		}
	}
	return true
}

bballistic_view_destroy :: proc(view: ^Bballistic_View) {
	if view == nil do return
	if view.curves != nil do delete(view.curves, view.allocator)
	if view.curve_points != nil do delete(view.curve_points, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bballistic_name :: proc(view: ^Bballistic_View) -> string {
	if view == nil do return ""
	return string_at(view.strings, view.header.name_offset)
}

bballistic_curve_points :: proc(view: ^Bballistic_View, curve_index: int) -> []BBAL_Curve_Point {
	if view == nil || curve_index < 0 || curve_index >= len(view.curves) do return nil
	curve := view.curves[curve_index]
	start := int(curve.point_offset)
	count := int(curve.point_count)
	if start < 0 || count <= 0 || start + count > len(view.curve_points) do return nil
	return view.curve_points[start:start + count]
}

bballistic_curve_sample :: proc(
	view: ^Bballistic_View,
	curve_index: int,
	x: f32,
	fallback := f32(0),
) -> f32 {
	points := bballistic_curve_points(view, curve_index)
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

bballistic_data_default :: proc(performance: u8 = BBAL_PERFORMANCE_STANDARD) -> Bballistic_Data {
	data := Bballistic_Data {
		performance               = performance,
		feature_override          = false,
		features                  = 0,
		drag_model                = BBAL_DRAG_SPHERE,
		penetration_model         = BBAL_PENETRATION_APPROXIMATE_RHA,
		limits = BBAL_Limits {
			max_ricochets    = 1,
			max_penetrations = 1,
			max_substeps     = 2,
			max_impacts      = 4,
			max_distance     = 1000,
			max_time         = 5,
		},
		mass                      = 0.01,
		caliber_mm                = 7.62,
		cross_section             = 0.000045,
		ballistic_coefficient     = 0.3,
		muzzle_velocity           = 850,
		gravity_scale             = 1,
		wind_response             = 0.5,
		collision_radius          = 0.01,
		penetration_curve         = BBAL_CURVE_NONE,
		speed_loss_per_mm_rha     = 12,
		ricochet_angle_curve      = BBAL_CURVE_NONE,
		ricochet_energy_retention = 0.6,
		ricochet_scatter_deg      = 2,
	}
	return data
}

// bballistic_encode builds the full container bytes. The caller owns the result.
bballistic_encode :: proc(
	data: ^Bballistic_Data,
	allocator := context.allocator,
) -> (out: []u8, ok: bool) {
	if data == nil do return nil, false
	if data.performance > BBAL_PERFORMANCE_CUSTOM ||
	   data.drag_model > BBAL_DRAG_CUSTOM ||
	   data.penetration_model > BBAL_PENETRATION_CUSTOM_CURVE ||
	   (data.features & ~BBAL_FEATURE_ALL) != 0 {
		return nil, false
	}
	if len(data.curves) > BBAL_MAX_CURVES do return nil, false
	if data.penetration_curve != BBAL_CURVE_NONE {
		if data.penetration_curve < 0 || int(data.penetration_curve) >= len(data.curves) {
			return nil, false
		}
	}
	if data.ricochet_angle_curve != BBAL_CURVE_NONE {
		if data.ricochet_angle_curve < 0 || int(data.ricochet_angle_curve) >= len(data.curves) {
			return nil, false
		}
	}
	total_points := 0
	for curve in data.curves {
		if len(curve.points) == 0 do return nil, false
		total_points += len(curve.points)
	}
	if total_points > BBAL_MAX_CURVE_POINTS do return nil, false

	strings_buf: [dynamic]u8
	defer delete(strings_buf)
	append(&strings_buf, 0)
	name_offset := u32(0)
	if len(data.name) > 0 {
		name_offset = u32(len(strings_buf))
		append(&strings_buf, ..transmute([]u8)data.name)
		append(&strings_buf, 0)
	}

	curves := make([]BBAL_Curve, len(data.curves), context.allocator)
	defer delete(curves)
	points := make([]BBAL_Curve_Point, total_points, context.allocator)
	defer delete(points)
	cursor := u32(0)
	point_write := 0
	for curve, i in data.curves {
		curves[i] = BBAL_Curve {
			kind         = curve.kind,
			point_count  = u32(len(curve.points)),
			point_offset = cursor,
		}
		for p in curve.points {
			points[point_write] = p
			point_write += 1
		}
		cursor += u32(len(curve.points))
	}

	header := BBAL_Header {
		name_offset               = name_offset,
		performance               = data.performance,
		feature_override          = data.feature_override ? 1 : 0,
		drag_model                = data.drag_model,
		penetration_model         = data.penetration_model,
		features                  = data.features,
		flags                     = 0,
		curve_count               = u32(len(curves)),
		curve_point_count         = u32(len(points)),
		mass                      = data.mass,
		caliber_mm                = data.caliber_mm,
		cross_section             = data.cross_section,
		ballistic_coefficient     = data.ballistic_coefficient,
		muzzle_velocity           = data.muzzle_velocity,
		gravity_scale             = data.gravity_scale,
		wind_response             = data.wind_response,
		collision_radius          = data.collision_radius,
		penetration_curve         = data.penetration_curve,
		speed_loss_per_mm_rha     = data.speed_loss_per_mm_rha,
		ricochet_angle_curve      = data.ricochet_angle_curve,
		ricochet_energy_retention = data.ricochet_energy_retention,
		ricochet_scatter_deg      = data.ricochet_scatter_deg,
		impact_effect             = data.impact_effect,
		impact_decal              = data.impact_decal,
		tracer_effect             = data.tracer_effect,
		damage_payload            = data.damage_payload,
	}

	limits := BBAL_Limits {
		max_ricochets    = data.limits.max_ricochets,
		max_penetrations = data.limits.max_penetrations,
		max_substeps     = data.limits.max_substeps,
		max_impacts      = data.limits.max_impacts,
		max_distance     = data.limits.max_distance,
		max_time         = data.limits.max_time,
	}

	sections: [dynamic]Container_Section_Data
	defer delete(sections)
	append(&sections,
		Container_Section_Data{id = BBAL_SECTION_STRINGS, data = strings_buf[:]},
		Container_Section_Data{id = BBAL_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		Container_Section_Data{id = BBAL_SECTION_LIMITS, data = mem.ptr_to_bytes(&limits)},
	)
	if len(curves) > 0 do append(&sections, Container_Section_Data {
		id = BBAL_SECTION_CURVES, data = mem.slice_to_bytes(curves),
	})
	if len(points) > 0 do append(&sections, Container_Section_Data {
		id = BBAL_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(points),
	})
	return container_encode(BBAL_MAGIC, BBAL_VERSION, BBAL_FLAG_LITTLE_ENDIAN, sections[:], allocator)
}

bballistic_write_file :: proc(
	path: string,
	data: ^Bballistic_Data,
	allocator := context.allocator,
) -> bool {
	if len(path) == 0 do return false
	out, ok := bballistic_encode(data, allocator)
	if !ok do return false
	defer delete(out, allocator)
	if err := os.write_entire_file(path, out); err != nil do return false
	return true
}

// bballistic_default_features_for_performance returns the preset feature mask.
bballistic_default_features_for_performance :: proc(performance: u8) -> u16 {
	switch performance {
	case BBAL_PERFORMANCE_HITSCAN:
		return BBAL_FEATURE_PENETRATION | BBAL_FEATURE_RICOCHET |
			BBAL_FEATURE_DETERMINISTIC_SPREAD
	case BBAL_PERFORMANCE_CHEAP:
		return BBAL_FEATURE_GRAVITY | BBAL_FEATURE_DETERMINISTIC_SPREAD
	case BBAL_PERFORMANCE_STANDARD:
		return BBAL_FEATURE_GRAVITY | BBAL_FEATURE_DRAG |
			BBAL_FEATURE_BALLISTIC_COEFFICIENT | BBAL_FEATURE_DETERMINISTIC_SPREAD
	case BBAL_PERFORMANCE_FULL:
		return BBAL_FEATURE_GRAVITY | BBAL_FEATURE_DRAG |
			BBAL_FEATURE_BALLISTIC_COEFFICIENT | BBAL_FEATURE_WIND |
			BBAL_FEATURE_PENETRATION | BBAL_FEATURE_RICOCHET |
			BBAL_FEATURE_SPEED_DEGRADATION | BBAL_FEATURE_MATERIAL_PENETRATION |
			BBAL_FEATURE_SUBSTEP | BBAL_FEATURE_SWEPT_QUERY |
			BBAL_FEATURE_DETERMINISTIC_SPREAD
	}
	return 0
}

bballistic_default_limits_for_performance :: proc(performance: u8) -> BBAL_Limits {
	switch performance {
	case BBAL_PERFORMANCE_HITSCAN:
		return BBAL_Limits {
			max_ricochets    = 1,
			max_penetrations = 3,
			max_substeps     = 1,
			max_impacts      = 8,
			max_distance     = 2000,
			max_time         = 0.1,
		}
	case BBAL_PERFORMANCE_CHEAP:
		return BBAL_Limits {
			max_ricochets    = 0,
			max_penetrations = 0,
			max_substeps     = 1,
			max_impacts      = 1,
			max_distance     = 300,
			max_time         = 2,
		}
	case BBAL_PERFORMANCE_STANDARD:
		return BBAL_Limits {
			max_ricochets    = 1,
			max_penetrations = 1,
			max_substeps     = 2,
			max_impacts      = 4,
			max_distance     = 1000,
			max_time         = 4,
		}
	case BBAL_PERFORMANCE_FULL:
		return BBAL_Limits {
			max_ricochets    = 2,
			max_penetrations = 4,
			max_substeps     = 8,
			max_impacts      = 16,
			max_distance     = 4000,
			max_time         = 10,
		}
	}
	return BBAL_Limits {
		max_ricochets    = 1,
		max_penetrations = 1,
		max_substeps     = 2,
		max_impacts      = 4,
		max_distance     = 1000,
		max_time         = 4,
	}
}


