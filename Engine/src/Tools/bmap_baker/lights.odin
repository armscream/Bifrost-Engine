// Engine/src/Tools/bmap_baker/lights.odin
//
// Optional light authoring for a baked .bmap. The baker runs once after the
// glTF import and appends light entities from a small text spec, so the
// authored lighting lives next to the scene source and survives a re-bake.
//
// Spec format (one light per line, `#` starts a comment). A light entity's
// transform rotation owns its forward axis (-Z), so spot and directional
// lights take a direction that is turned into that rotation:
//
//   point       <name> <x> <y> <z> <r> <g> <b> <intensity> <range> [1]
//   spot        <name> <x> <y> <z> <dx> <dy> <dz> <r> <g> <b> <intensity> <range> <inner> <outer> [1]
//   directional <name> <dx> <dy> <dz> <r> <g> <b> <intensity> [1]
//
// Colours are linear RGB. Intensity follows the engine's inverse-square
// convention (roughly proportional to range^2). Cone angles are authored in
// radians, matching the ECS light component, and must satisfy
// 0 <= inner < outer. The optional trailing `1` enables shadow casting.

package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"

import Core "../../Core"
import MapDB "../../Modules/BF_MapDB"

// apply_light_spec loads `bmap_path`, replaces every light-only entity with the
// spec's lights, and writes the map back. Re-running is idempotent.
apply_light_spec :: proc(bmap_path, spec_path: string) -> bool {
	data, read_err := os.read_entire_file(spec_path, context.allocator)
	if read_err != nil {
		fmt.eprintfln("error: could not read light spec %s: %v", spec_path, read_err)
		return false
	}
	defer delete(data, context.allocator)

	doc := MapDB.Map_DB_Document{allocator = context.allocator}
	MapDB.map_db_init(&doc)
	defer MapDB.map_db_destroy(&doc)

	if load := MapDB.bmap_load_from_file(&doc, bmap_path); load.error != .None {
		fmt.eprintfln("error: could not reload %s for lights: %v (%s)", bmap_path, load.error, load.message)
		return false
	}

	// Replace previously authored light-only entities so re-applying the spec is
	// idempotent. Meshes that happen to carry a light are left alone.
	existing := make([dynamic]u32, 0, context.allocator)
	defer delete(existing)
	for e in doc.entities {
		if e.has_light && !e.has_render_model do append(&existing, e.entity_index)
	}
	for index in existing {
		if res := MapDB.map_db_mutation_remove(&doc, index); res.error != .None {
			fmt.eprintfln("error: removing light %d failed: %v", index, res.error)
			return false
		}
	}

	lines := strings.split_lines(string(data), context.allocator)
	defer delete(lines)

	added := 0
	for raw, line_no in lines {
		line := strings.trim_space(raw)
		if len(line) == 0 || line[0] == '#' do continue

		fields := strings.fields(line, context.allocator)
		defer delete(fields)
		if len(fields) < 2 {
			fmt.eprintfln("error: %s:%d: expected a light kind and a name", spec_path, line_no + 1)
			return false
		}

		desc: Core.Map_DB_Entity_Desc
		ok: bool
		switch fields[0] {
		case "point":
			desc, ok = parse_point_light(fields, spec_path, line_no + 1)
		case "spot":
			desc, ok = parse_spot_light(fields, spec_path, line_no + 1)
		case "directional":
			desc, ok = parse_directional_light(fields, spec_path, line_no + 1)
		case:
			fmt.eprintfln(
				"error: %s:%d: unsupported light kind %q (expected point, spot or directional)",
				spec_path, line_no + 1, fields[0],
			)
			return false
		}
		if !ok do return false

		res, index := MapDB.map_db_mutation_add(&doc, desc)
		if res.error != .None {
			fmt.eprintfln("error: %s:%d: could not add light: %v (%s)", spec_path, line_no + 1, res.error, res.message)
			return false
		}
		fmt.printfln(
			"  %-11s %-16s index=%d pos=(%.2f %.2f %.2f)",
			fields[0], desc.name, index,
			desc.transform.position[0], desc.transform.position[1], desc.transform.position[2],
		)
		added += 1
	}

	if save := MapDB.bmap_save_to_file(&doc, bmap_path); save.error != .None {
		fmt.eprintfln("error: saving %s with lights: %v (%s)", bmap_path, save.error, save.message)
		return false
	}
	fmt.printfln("[ok] %d light(s) written into %s", added, bmap_path)
	return true
}

// parse_point_light reads `point <name> x y z r g b intensity range [1]`.
@(private)
parse_point_light :: proc(
	fields: []string,
	spec_path: string,
	line_no: int,
) -> (desc: Core.Map_DB_Entity_Desc, ok: bool) {
	if len(fields) < 10 {
		fmt.eprintfln(
			"error: %s:%d: expected `point <name> x y z r g b intensity range [1]`",
			spec_path, line_no,
		)
		return desc, false
	}
	values, values_ok := parse_values(fields, 2, 8)
	if !values_ok {
		fmt.eprintfln("error: %s:%d: bad number", spec_path, line_no)
		return desc, false
	}
	if values[6] < 0 {
		fmt.eprintfln("error: %s:%d: intensity must be >= 0", spec_path, line_no)
		return desc, false
	}

	desc = Core.Map_DB_Entity_Desc {
		name          = fields[1],
		has_transform = true,
		transform     = {
			position = {values[0], values[1], values[2]},
			rotation = quaternion(w = 1, x = 0, y = 0, z = 0),
			scale    = {1, 1, 1},
		},
		has_light = true,
		light     = {
			kind         = .Point,
			color        = {values[3], values[4], values[5]},
			intensity    = values[6],
			range        = values[7],
			casts_shadow = shadow_flag(fields, 10),
		},
	}
	return desc, true
}

// parse_spot_light reads
// `spot <name> x y z dx dy dz r g b intensity range inner outer [1]`.
@(private)
parse_spot_light :: proc(
	fields: []string,
	spec_path: string,
	line_no: int,
) -> (desc: Core.Map_DB_Entity_Desc, ok: bool) {
	if len(fields) < 15 {
		fmt.eprintfln(
			"error: %s:%d: expected `spot <name> x y z dx dy dz r g b intensity range inner outer [1]`",
			spec_path, line_no,
		)
		return desc, false
	}
	values, values_ok := parse_values(fields, 2, 13)
	if !values_ok {
		fmt.eprintfln("error: %s:%d: bad number", spec_path, line_no)
		return desc, false
	}

	rotation, dir_ok := direction_rotation(values[3], values[4], values[5])
	if !dir_ok {
		fmt.eprintfln("error: %s:%d: spot direction must be non-zero", spec_path, line_no)
		return desc, false
	}
	if values[11] < 0 || values[12] <= values[11] {
		fmt.eprintfln("error: %s:%d: cone angles need 0 <= inner < outer", spec_path, line_no)
		return desc, false
	}
	if values[9] < 0 {
		fmt.eprintfln("error: %s:%d: intensity must be >= 0", spec_path, line_no)
		return desc, false
	}

	desc = Core.Map_DB_Entity_Desc {
		name          = fields[1],
		has_transform = true,
		transform     = {
			position = {values[0], values[1], values[2]},
			rotation = rotation,
			scale    = {1, 1, 1},
		},
		has_light = true,
		light     = {
			kind         = .Spot,
			color        = {values[6], values[7], values[8]},
			intensity    = values[9],
			range        = values[10],
			inner_cone   = values[11],
			outer_cone   = values[12],
			casts_shadow = shadow_flag(fields, 15),
		},
	}
	return desc, true
}

// parse_directional_light reads
// `directional <name> dx dy dz r g b intensity [1]`.
@(private)
parse_directional_light :: proc(
	fields: []string,
	spec_path: string,
	line_no: int,
) -> (desc: Core.Map_DB_Entity_Desc, ok: bool) {
	if len(fields) < 9 {
		fmt.eprintfln(
			"error: %s:%d: expected `directional <name> dx dy dz r g b intensity [1]`",
			spec_path, line_no,
		)
		return desc, false
	}
	values, values_ok := parse_values(fields, 2, 7)
	if !values_ok {
		fmt.eprintfln("error: %s:%d: bad number", spec_path, line_no)
		return desc, false
	}

	rotation, dir_ok := direction_rotation(values[0], values[1], values[2])
	if !dir_ok {
		fmt.eprintfln("error: %s:%d: directional direction must be non-zero", spec_path, line_no)
		return desc, false
	}
	if values[6] < 0 {
		fmt.eprintfln("error: %s:%d: intensity must be >= 0", spec_path, line_no)
		return desc, false
	}

	desc = Core.Map_DB_Entity_Desc {
		name          = fields[1],
		has_transform = true,
		transform     = {
			position = {0, 0, 0},
			rotation = rotation,
			scale    = {1, 1, 1},
		},
		has_light = true,
		light     = {
			kind         = .Directional,
			color        = {values[3], values[4], values[5]},
			intensity    = values[6],
			casts_shadow = shadow_flag(fields, 9),
		},
	}
	return desc, true
}

@(private)
parse_values :: proc(fields: []string, first, count: int) -> (values: [13]f32, ok: bool) {
	if first + count > len(fields) do return values, false
	for i in 0 ..< count {
		value, parsed := strconv.parse_f32(fields[first + i])
		if !parsed do return values, false
		values[i] = value
	}
	return values, true
}

@(private)
shadow_flag :: proc(fields: []string, index: int) -> bool {
	if index >= len(fields) do return false
	return fields[index] != "0" && fields[index] != "false"
}

// direction_rotation turns a world-space direction into the entity rotation
// whose forward axis (-Z) points along it. The shortest-arc quaternion from
// (0,0,-1) is enough; the light has no meaningful roll.
@(private)
direction_rotation :: proc(x, y, z: f32) -> (q: quaternion128, ok: bool) {
	length := math.sqrt(x * x + y * y + z * z)
	if length <= 1.0e-6 do return quaternion(w = 1, x = 0, y = 0, z = 0), false
	fx, fy, fz := x / length, y / length, z / length

	dot := -fz
	if dot > 0.999999 do return quaternion(w = 1, x = 0, y = 0, z = 0), true
	if dot < -0.999999 {
		// 180 degrees about X maps -Z onto +Z.
		return quaternion(w = 0, x = 1, y = 0, z = 0), true
	}

	// cross((0,0,-1), f) = (fy, -fx, 0); w = 1 + dot.
	w, qx, qy := 1 + dot, fy, -fx
	norm := math.sqrt(w * w + qx * qx + qy * qy)
	if norm <= 1.0e-9 do return quaternion(w = 1, x = 0, y = 0, z = 0), true
	return quaternion(w = w / norm, x = qx / norm, y = qy / norm, z = 0), true
}
