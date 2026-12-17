// Engine/src/Shared/Asset_Formats/barmor.odin
//
// .barmor (Bifrost Ballistic Armor Material) on-disk format and runtime reader.
//
// Sections:
//   1 STRINGS      shared string table (material name)
//   2 HEADER       BARMOR_Header
//   3 RICOCHET     BARMOR_Ricochet
//   4 PENETRATION  BARMOR_Penetration
//   5 CURVES       BARMOR_Curve[curve_count]
//   6 CURVE_POINTS BARMOR_Curve_Point[curve_point_count]
//
// The model is deliberately approximate: `rha_per_mm` is the RHA-equivalent
// multiplier per millimetre of this material, `softness` eases penetration,
// and the PENETRATION/RICOCHET records supply overmatch, normalization, spall,
// exit modifiers and the ricochet response.

package asset_formats

import "base:runtime"
import "core:mem"
import "core:os"

BARMOR_MAGIC :: [4]u8{'B', 'A', 'M', 'R'}

BARMOR_VERSION_MAJOR :: u32(1)
BARMOR_VERSION_MINOR :: u32(0)
BARMOR_VERSION_PATCH :: u32(0)
BARMOR_VERSION :: u32(
	(BARMOR_VERSION_MAJOR << 24) |
	(BARMOR_VERSION_MINOR << 16) |
	(BARMOR_VERSION_PATCH << 0),
)

BARMOR_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BARMOR_SECTION_NONE         :: u32(0)
BARMOR_SECTION_STRINGS      :: u32(1)
BARMOR_SECTION_HEADER       :: u32(2)
BARMOR_SECTION_RICOCHET     :: u32(3)
BARMOR_SECTION_PENETRATION  :: u32(4)
BARMOR_SECTION_CURVES       :: u32(5)
BARMOR_SECTION_CURVE_POINTS :: u32(6)

BARMOR_MAX_CURVES       :: 4
BARMOR_MAX_CURVE_POINTS :: 32
BARMOR_CURVE_NONE       :: i32(-1)

BARMOR_CURVE_RICOCHET     :: u8(0)
BARMOR_CURVE_PENETRATION  :: u8(1)
BARMOR_CURVE_DAMAGE       :: u8(2)
BARMOR_CURVE_CUSTOM       :: u8(3)

BARMOR_Header :: struct #packed {
	name_offset:       u32,
	material_id:       u32,
	flags:             u32,
	rha_per_mm:        f32,
	hardness:          f32,
	density:           f32,
	softness:          f32,
	curve_count:       u32,
	curve_point_count: u32,
	reserved:          u32,
}

BARMOR_Ricochet :: struct #packed {
	critical_angle_deg:    f32,
	energy_retention:      f32,
	scatter_deg:           f32,
	critical_angle_curve:  i32,
	reserved:              u32,
}

BARMOR_Penetration :: struct #packed {
	overmatch:             f32,
	normalization:         f32,
	spall:                 f32,
	exit_modifier:         f32,
	nominal_thickness_mm:  f32,
	penetration_curve:     i32,
	reserved:              u32,
}

BARMOR_Curve :: struct #packed {
	kind:         u8,
	reserved:     u8,
	reserved2:    u16,
	point_count:  u32,
	point_offset: u32,
}

BARMOR_Curve_Point :: struct #packed {
	x: f32,
	y: f32,
}

Barmor_View :: struct {
	container:    Container,
	header:       BARMOR_Header,
	ricochet:     BARMOR_Ricochet,
	penetration:  BARMOR_Penetration,
	strings:      []u8,
	curves:       []BARMOR_Curve,
	curve_points: []BARMOR_Curve_Point,
	allocator:    runtime.Allocator,
}

Barmor_Curve_Data :: struct {
	kind:   u8,
	points: []BARMOR_Curve_Point,
}

Barmor_Data :: struct {
	name:            string,
	material_id:     u32,
	flags:           u32,
	rha_per_mm:      f32,
	hardness:        f32,
	density:         f32,
	softness:        f32,
	ricochet:        BARMOR_Ricochet,
	penetration:     BARMOR_Penetration,
	curves:          []Barmor_Curve_Data,
}

barmor_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Barmor_View, ok: bool) {
	container, parsed := container_parse(data, BARMOR_MAGIC, allocator)
	if !parsed do return {}, false
	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BARMOR_VERSION_MAJOR {
		barmor_view_destroy(&view)
		return {}, false
	}
	if !read_struct_at(container_section(&container, BARMOR_SECTION_HEADER), &view.header) ||
	   !read_struct_at(container_section(&container, BARMOR_SECTION_RICOCHET), &view.ricochet) ||
	   !read_struct_at(container_section(&container, BARMOR_SECTION_PENETRATION), &view.penetration) {
		barmor_view_destroy(&view)
		return {}, false
	}
	header := view.header
	if int(header.curve_count) > BARMOR_MAX_CURVES ||
	   int(header.curve_point_count) > BARMOR_MAX_CURVE_POINTS {
		barmor_view_destroy(&view)
		return {}, false
	}
	if !barmor_copy_array(&container, BARMOR_SECTION_CURVES, int(header.curve_count), &view.curves, allocator) {
		barmor_view_destroy(&view)
		return {}, false
	}
	if !barmor_copy_array(
		&container,
		BARMOR_SECTION_CURVE_POINTS,
		int(header.curve_point_count),
		&view.curve_points,
		allocator,
	) {
		barmor_view_destroy(&view)
		return {}, false
	}
	view.strings = container_section(&container, BARMOR_SECTION_STRINGS)
	if !barmor_validate(&view) {
		barmor_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
barmor_copy_array :: proc(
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
barmor_validate :: proc(view: ^Barmor_View) -> bool {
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
	if view.ricochet.critical_angle_curve != BARMOR_CURVE_NONE {
		if view.ricochet.critical_angle_curve < 0 ||
		   int(view.ricochet.critical_angle_curve) >= len(view.curves) {
			return false
		}
	}
	if view.penetration.penetration_curve != BARMOR_CURVE_NONE {
		if view.penetration.penetration_curve < 0 ||
		   int(view.penetration.penetration_curve) >= len(view.curves) {
			return false
		}
	}
	return true
}

barmor_view_destroy :: proc(view: ^Barmor_View) {
	if view == nil do return
	if view.curves != nil do delete(view.curves, view.allocator)
	if view.curve_points != nil do delete(view.curve_points, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

barmor_name :: proc(view: ^Barmor_View) -> string {
	if view == nil do return ""
	return string_at(view.strings, view.header.name_offset)
}

barmor_curve_points :: proc(view: ^Barmor_View, curve_index: int) -> []BARMOR_Curve_Point {
	if view == nil || curve_index < 0 || curve_index >= len(view.curves) do return nil
	curve := view.curves[curve_index]
	start := int(curve.point_offset)
	count := int(curve.point_count)
	if start < 0 || count <= 0 || start + count > len(view.curve_points) do return nil
	return view.curve_points[start:start + count]
}

barmor_curve_sample :: proc(
	view: ^Barmor_View,
	curve_index: int,
	x: f32,
	fallback := f32(0),
) -> f32 {
	points := barmor_curve_points(view, curve_index)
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

barmor_data_default :: proc(material_id: u32 = 1) -> Barmor_Data {
	return Barmor_Data {
		material_id = material_id,
		rha_per_mm  = 1.0,
		hardness    = 1.0,
		density     = 7.85,
		softness    = 0.0,
		ricochet = BARMOR_Ricochet {
			critical_angle_deg   = 70,
			energy_retention     = 0.6,
			scatter_deg          = 3,
			critical_angle_curve = BARMOR_CURVE_NONE,
		},
		penetration = BARMOR_Penetration {
			overmatch           = 1.5,
			normalization       = 0.75,
			spall               = 0.5,
			exit_modifier       = 1.0,
			nominal_thickness_mm = 10,
			penetration_curve   = BARMOR_CURVE_NONE,
		},
	}
}

barmor_encode :: proc(
	data: ^Barmor_Data,
	allocator := context.allocator,
) -> (out: []u8, ok: bool) {
	if data == nil do return nil, false
	if len(data.curves) > BARMOR_MAX_CURVES do return nil, false
	if data.ricochet.critical_angle_curve != BARMOR_CURVE_NONE {
		if data.ricochet.critical_angle_curve < 0 ||
		   int(data.ricochet.critical_angle_curve) >= len(data.curves) {
			return nil, false
		}
	}
	if data.penetration.penetration_curve != BARMOR_CURVE_NONE {
		if data.penetration.penetration_curve < 0 ||
		   int(data.penetration.penetration_curve) >= len(data.curves) {
			return nil, false
		}
	}
	total_points := 0
	for curve in data.curves {
		if len(curve.points) == 0 do return nil, false
		total_points += len(curve.points)
	}
	if total_points > BARMOR_MAX_CURVE_POINTS do return nil, false

	strings_buf: [dynamic]u8
	defer delete(strings_buf)
	append(&strings_buf, 0)
	name_offset := u32(0)
	if len(data.name) > 0 {
		name_offset = u32(len(strings_buf))
		append(&strings_buf, ..transmute([]u8)data.name)
		append(&strings_buf, 0)
	}

	curves := make([]BARMOR_Curve, len(data.curves), context.allocator)
	defer delete(curves)
	points := make([]BARMOR_Curve_Point, total_points, context.allocator)
	defer delete(points)
	cursor := u32(0)
	point_write := 0
	for curve, i in data.curves {
		curves[i] = BARMOR_Curve {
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

	header := BARMOR_Header {
		name_offset       = name_offset,
		material_id       = data.material_id,
		flags             = data.flags,
		rha_per_mm        = data.rha_per_mm,
		hardness          = data.hardness,
		density           = data.density,
		softness          = data.softness,
		curve_count       = u32(len(curves)),
		curve_point_count = u32(len(points)),
	}

	ricochet := BARMOR_Ricochet {
		critical_angle_deg   = data.ricochet.critical_angle_deg,
		energy_retention     = data.ricochet.energy_retention,
		scatter_deg          = data.ricochet.scatter_deg,
		critical_angle_curve = data.ricochet.critical_angle_curve,
	}
	penetration := BARMOR_Penetration {
		overmatch            = data.penetration.overmatch,
		normalization        = data.penetration.normalization,
		spall                = data.penetration.spall,
		exit_modifier        = data.penetration.exit_modifier,
		nominal_thickness_mm = data.penetration.nominal_thickness_mm,
		penetration_curve    = data.penetration.penetration_curve,
	}

	sections: [dynamic]Container_Section_Data
	defer delete(sections)
	append(&sections,
		Container_Section_Data{id = BARMOR_SECTION_STRINGS, data = strings_buf[:]},
		Container_Section_Data{id = BARMOR_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		Container_Section_Data{id = BARMOR_SECTION_RICOCHET, data = mem.ptr_to_bytes(&ricochet)},
		Container_Section_Data{id = BARMOR_SECTION_PENETRATION, data = mem.ptr_to_bytes(&penetration)},
	)
	if len(curves) > 0 do append(&sections, Container_Section_Data {
		id = BARMOR_SECTION_CURVES, data = mem.slice_to_bytes(curves),
	})
	if len(points) > 0 do append(&sections, Container_Section_Data {
		id = BARMOR_SECTION_CURVE_POINTS, data = mem.slice_to_bytes(points),
	})
	return container_encode(BARMOR_MAGIC, BARMOR_VERSION, BARMOR_FLAG_LITTLE_ENDIAN, sections[:], allocator)
}

barmor_write_file :: proc(
	path: string,
	data: ^Barmor_Data,
	allocator := context.allocator,
) -> bool {
	if len(path) == 0 do return false
	out, ok := barmor_encode(data, allocator)
	if !ok do return false
	defer delete(out, allocator)
	if err := os.write_entire_file(path, out); err != nil do return false
	return true
}
