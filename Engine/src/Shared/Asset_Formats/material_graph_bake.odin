// Engine/src/Shared/Asset_Formats/material_graph_bake.odin
//
// Evaluates an authored Material `.bgraph` back into the flat PBR fields the
// runtime consumes (`materials.bmat`). The generated imported graphs and the
// editor's common constant/math edits are supported; a graph that uses shading
// the flat PBR record cannot represent fails with a diagnostic instead of
// silently baking a wrong material.
package asset_formats

import "core:fmt"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"

Material_Graph_Bake :: struct {
	ok:      bool,
	source:  Material_Graph_Source,
	message: string,
}

material_graph_bake_destroy :: proc(bake: ^Material_Graph_Bake, allocator := context.allocator) {
	if bake == nil do return
	if len(bake.source.name) > 0 do delete(bake.source.name, allocator)
	for source in bake.source.texture_sources {
		if len(source) > 0 do delete(source, allocator)
	}
	if len(bake.message) > 0 do delete(bake.message, allocator)
	bake^ = {}
}

@(private)
mg_bake_value_kind :: enum u8 {
	None,
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
	Colour,
	String,
}

@(private)
mg_bake_value :: struct {
	kind: mg_bake_value_kind,
	f:    [4]f32,
	b:    bool,
	s:    string,
}

@(private)
mg_bake_port :: struct {
	id:           u32,
	name:         string,
	direction:    string,
	type_name:    string,
	component_of: u32,
	component:    i32,
	has_component: bool,
	default:      mg_bake_value,
	has_default:  bool,
}

@(private)
mg_bake_config :: struct {
	key:   string,
	kind:  mg_bake_value_kind,
	value: mg_bake_value,
}

@(private)
mg_bake_node :: struct {
	id:          u32,
	type_name:   string,
	kind:        string,
	input_type:  string,
	output_type: string,
	ports:       [dynamic]mg_bake_port,
	configs:     [dynamic]mg_bake_config,
}

@(private)
mg_bake_wire :: struct {
	from_node: u32,
	from_port: u32,
	to_node:   u32,
	to_port:   u32,
}

@(private)
mg_bake_port_key :: struct {
	node: u32,
	port: u32,
}

@(private)
mg_bake_endpoint :: struct {
	node: u32,
	port: u32,
}

@(private)
mg_bake_graph :: struct {
	scratch:    mem.Allocator,
	nodes:      [dynamic]mg_bake_node,
	wires:      [dynamic]mg_bake_wire,
	node_by_id: map[u32]int,
	incoming:   map[mg_bake_port_key]mg_bake_endpoint,
	metadata:   map[string]string,
}

@(private)
mg_bake_expr_kind :: enum u8 {
	Const,
	Texture,
}

@(private)
mg_bake_expr :: struct {
	kind:          mg_bake_expr_kind,
	width:         int,
	comps:         [4]f32,
	alpha:         f32,
	texture:       string,
	start_channel: int,
	is_normal:     bool,
}

@(private)
mg_bake_ctx :: struct {
	graph:   ^mg_bake_graph,
	scratch: mem.Allocator,
	depth:   int,
	err:     string,
	// Preview mode also accepts terrain material graphs and approximates
	// scene-varying inputs as constants so the editor can show a representative
	// material instead of failing the bake.
	preview: bool,
}

MG_BAKE_DEPTH_MAX :: 64
MG_BAKE_EPS :: f32(1e-5)

@(private)
mg_bake_fail :: proc(ctx: ^mg_bake_ctx, message: string) -> bool {
	if len(ctx.err) == 0 {
		fallback := len(message) > 0 ? message : "The material graph cannot be baked into a flat PBR material."
		ctx.err = strings.clone(fallback, ctx.scratch)
	}
	return false
}

@(private)
mg_bake_value_kind_from_name :: proc(name: string) -> mg_bake_value_kind {
	switch {
	case strings.equal_fold(name, "Bool"):   return .Bool
	case strings.equal_fold(name, "Int"):    return .Int
	case strings.equal_fold(name, "Float"):  return .Float
	case strings.equal_fold(name, "Vec2"):   return .Vec2
	case strings.equal_fold(name, "Vec3"):   return .Vec3
	case strings.equal_fold(name, "Colour"): return .Colour
	case strings.equal_fold(name, "Color"):  return .Colour
	case strings.equal_fold(name, "String"): return .String
	}
	return .None
}

@(private)
mg_bake_floats :: proc(raw: string, out: ^[4]f32, count, minimum: int) -> bool {
	out^ = {0, 0, 0, 1}
	i := 0
	index := 0
	for i <= len(raw) && index < count {
		j := i
		for j < len(raw) && raw[j] != ',' do j += 1
		token := strings.trim_space(raw[i:j])
		if len(token) > 0 {
			value, ok := strconv.parse_f32(token)
			if !ok do return false
			out[index] = value
			index += 1
		}
		if j >= len(raw) do break
		i = j + 1
	}
	return index >= minimum
}

@(private)
mg_bake_parse_value :: proc(
	kind_name, raw: string,
	scratch: mem.Allocator,
) -> (value: mg_bake_value, ok: bool) {
	value.kind = mg_bake_value_kind_from_name(kind_name)
	switch value.kind {
	case .Bool:
		text := strings.trim_space(raw)
		value.b = text == "1" || strings.equal_fold(text, "true")
		value.f[0] = value.b ? 1 : 0
	case .Int:
		number, parsed := strconv.parse_int(strings.trim_space(raw))
		if !parsed do return {}, false
		value.f[0] = f32(number)
	case .Float:
		number, parsed := strconv.parse_f32(strings.trim_space(raw))
		if !parsed do return {}, false
		value.f[0] = number
	case .Vec2:
		if !mg_bake_floats(raw, &value.f, 2, 2) do return {}, false
	case .Vec3:
		if !mg_bake_floats(raw, &value.f, 3, 3) do return {}, false
	case .Colour:
		if !mg_bake_floats(raw, &value.f, 4, 3) do return {}, false
	case .String:
		value.s = pcg_graph_clone_unescaped(raw, scratch)
	case .None:
		value.kind = .None
	}
	return value, true
}

@(private)
mg_bake_attr :: proc(line: string, key: string) -> (string, bool) {
	return pcg_graph_line_attr(line, key)
}

@(private)
mg_bake_attr_u32 :: proc(line: string, key: string) -> (u32, bool) {
	raw, ok := mg_bake_attr(line, key)
	if !ok do return 0, false
	number, parsed := strconv.parse_int(strings.trim_space(raw))
	if !parsed || number < 0 do return 0, false
	return u32(number), true
}

@(private)
mg_bake_keyword :: proc(line: string) -> string {
	i := 0
	for i < len(line) && line[i] != ' ' && line[i] != '\t' do i += 1
	return line[:i]
}

@(private)
mg_bake_node_by_id :: proc(graph: ^mg_bake_graph, id: u32) -> ^mg_bake_node {
	if index, ok := graph.node_by_id[id]; ok && index >= 0 && index < len(graph.nodes) {
		return &graph.nodes[index]
	}
	return nil
}

@(private)
mg_bake_port_by_id :: proc(node: ^mg_bake_node, id: u32) -> ^mg_bake_port {
	if node == nil do return nil
	for &port in node.ports {
		if port.id == id do return &port
	}
	return nil
}

@(private)
mg_bake_direction_matches :: proc(direction, wanted: string) -> bool {
	if strings.equal_fold(direction, wanted) do return true
	return strings.equal_fold(direction, "Both")
}

@(private)
mg_bake_find_port :: proc(
	node: ^mg_bake_node,
	name: string,
	direction: string,
) -> ^mg_bake_port {
	if node == nil do return nil
	for &port in node.ports {
		if port.name != name do continue
		if !mg_bake_direction_matches(port.direction, direction) do continue
		return &port
	}
	return nil
}

@(private)
mg_bake_wire_into :: proc(
	graph: ^mg_bake_graph,
	node_id, port_id: u32,
) -> (endpoint: mg_bake_endpoint, ok: bool) {
	endpoint, ok = graph.incoming[mg_bake_port_key{node = node_id, port = port_id}]
	return
}

@(private)
mg_bake_parse :: proc(
	text: string,
	scratch: mem.Allocator,
	out: ^mg_bake_graph,
	preview := false,
) -> string {
	out.scratch = scratch
	out.nodes = make([dynamic]mg_bake_node, 0, 32, scratch)
	out.wires = make([dynamic]mg_bake_wire, 0, 32, scratch)
	out.node_by_id = make(map[u32]int, scratch)
	out.incoming = make(map[mg_bake_port_key]mg_bake_endpoint, scratch)
	out.metadata = make(map[string]string, 8, scratch)

	is_material := false
	i := 0
	for i < len(text) {
		j := i
		for j < len(text) && text[j] != '\n' do j += 1
		line := strings.trim_space(text[i:j])
		i = j + 1
		if len(line) == 0 || line[0] == '#' do continue
		switch mg_bake_keyword(line) {
		case "graph":
			if kind, ok := mg_bake_attr(line, "kind"); ok {
				if strings.equal_fold(kind, MATERIAL_GRAPH_KIND) ||
				   (preview && strings.equal_fold(kind, TERRAIN_MATERIAL_GRAPH_KIND)) {
					is_material = true
				}
			}
		case "meta":
			key, key_ok := mg_bake_attr(line, "key")
			value, value_ok := mg_bake_attr(line, "value")
			if key_ok && value_ok {
				clean_key := pcg_graph_clone_unescaped(key, scratch)
				clean_value := pcg_graph_clone_unescaped(value, scratch)
				out.metadata[clean_key] = clean_value
			}
		case "node":
			node: mg_bake_node
			node.ports = make([dynamic]mg_bake_port, 0, 8, scratch)
			node.configs = make([dynamic]mg_bake_config, 0, 4, scratch)
			id, id_ok := mg_bake_attr_u32(line, "id")
			type_raw, type_ok := mg_bake_attr(line, "type")
			if !id_ok || id == 0 || !type_ok do return "A node line has no valid id or type."
			node.id = id
			node.type_name = pcg_graph_clone_unescaped(type_raw, scratch)
			if kind, ok := mg_bake_attr(line, "kind"); ok {
				node.kind = pcg_graph_clone_unescaped(kind, scratch)
			} else {
				node.kind = strings.clone("normal", scratch)
			}
			if input_type, ok := mg_bake_attr(line, "input_type"); ok {
				node.input_type = pcg_graph_clone_unescaped(input_type, scratch)
			}
			if output_type, ok := mg_bake_attr(line, "output_type"); ok {
				node.output_type = pcg_graph_clone_unescaped(output_type, scratch)
			}
			append(&out.nodes, node)
			out.node_by_id[node.id] = len(out.nodes) - 1
		}
	}
	if !is_material do return "The graph is not a Material graph."

	i = 0
	for i < len(text) {
		j := i
		for j < len(text) && text[j] != '\n' do j += 1
		line := strings.trim_space(text[i:j])
		i = j + 1
		if len(line) == 0 || line[0] == '#' do continue
		switch mg_bake_keyword(line) {
		case "port":
			node_id, node_ok := mg_bake_attr_u32(line, "node")
			port_id, port_ok := mg_bake_attr_u32(line, "id")
			name_raw, name_ok := mg_bake_attr(line, "name")
			dir_raw, dir_ok := mg_bake_attr(line, "direction")
			type_raw, type_ok := mg_bake_attr(line, "type")
			if !node_ok || !port_ok || !name_ok do return "A port line has no valid node or id."
			node := mg_bake_node_by_id(out, node_id)
			if node == nil do return "A port refers to a missing node."
			port: mg_bake_port
			port.id = port_id
			port.name = pcg_graph_clone_unescaped(name_raw, scratch)
			if dir_ok do port.direction = pcg_graph_clone_unescaped(dir_raw, scratch)
			if type_ok do port.type_name = pcg_graph_clone_unescaped(type_raw, scratch)
			if component_of, ok := mg_bake_attr_u32(line, "component_of"); ok {
				port.component_of = component_of
			}
			if component_raw, ok := mg_bake_attr(line, "component"); ok {
				component, parsed := strconv.parse_int(strings.trim_space(component_raw))
				if parsed {
					port.component = i32(component)
					port.has_component = true
				}
			}
			default_kind, default_kind_ok := mg_bake_attr(line, "default_kind")
			default_raw, default_ok := mg_bake_attr(line, "default")
			if default_kind_ok && default_ok {
				value, value_ok := mg_bake_parse_value(default_kind, default_raw, scratch)
				if value_ok {
					port.default = value
					port.has_default = true
				}
			}
			append(&node.ports, port)
		case "config":
			node_id, node_ok := mg_bake_attr_u32(line, "node")
			key_raw, key_ok := mg_bake_attr(line, "key")
			kind_raw, kind_ok := mg_bake_attr(line, "kind")
			value_raw, value_ok := mg_bake_attr(line, "value")
			if !node_ok || !key_ok do return "A config line has no valid node or key."
			node := mg_bake_node_by_id(out, node_id)
			if node == nil do return "A config refers to a missing node."
			config: mg_bake_config
			config.key = pcg_graph_clone_unescaped(key_raw, scratch)
			config.kind = kind_ok ? mg_bake_value_kind_from_name(kind_raw) : .None
			if kind_ok && value_ok {
				value, parsed := mg_bake_parse_value(kind_raw, value_raw, scratch)
				if parsed do config.value = value
			}
			append(&node.configs, config)
		case "wire":
			from_node, from_node_ok := mg_bake_attr_u32(line, "from_node")
			from_port, from_port_ok := mg_bake_attr_u32(line, "from_port")
			to_node, to_node_ok := mg_bake_attr_u32(line, "to_node")
			to_port, to_port_ok := mg_bake_attr_u32(line, "to_port")
			if !from_node_ok || !from_port_ok || !to_node_ok || !to_port_ok do continue
			append(&out.wires, mg_bake_wire{from_node, from_port, to_node, to_port})
			out.incoming[mg_bake_port_key{node = to_node, port = to_port}] = mg_bake_endpoint{
				node = from_node,
				port = from_port,
			}
		}
	}
	return ""
}

@(private)
mg_bake_config_value :: proc(node: ^mg_bake_node, key: string) -> (value: mg_bake_value, ok: bool) {
	if node == nil do return {}, false
	for &config in node.configs {
		if strings.equal_fold(config.key, key) do return config.value, true
	}
	return {}, false
}

@(private)
mg_bake_config_f32 :: proc(node: ^mg_bake_node, key: string, fallback: f32) -> (f32, bool) {
	value, ok := mg_bake_config_value(node, key)
	if !ok do return fallback, false
	#partial switch value.kind {
	case .Float, .Int:
		return value.f[0], true
	case .Bool:
		return value.b ? 1 : 0, true
	case .Vec2, .Vec3, .Colour:
		return value.f[0], true
	}
	return fallback, false
}

@(private)
mg_bake_config_bool :: proc(node: ^mg_bake_node, key: string, fallback: bool) -> (bool, bool) {
	value, ok := mg_bake_config_value(node, key)
	if !ok do return fallback, false
	#partial switch value.kind {
	case .Bool:
		return value.b, true
	case .Float, .Int:
		return value.f[0] != 0, true
	case .String:
		return strings.equal_fold(strings.trim_space(value.s), "true") ||
			strings.trim_space(value.s) == "1", true
	}
	return fallback, false
}

@(private)
mg_bake_config_string :: proc(node: ^mg_bake_node, key: string) -> (string, bool) {
	value, ok := mg_bake_config_value(node, key)
	if !ok do return "", false
	if value.kind == .String do return value.s, true
	return "", false
}

@(private)
mg_bake_type_width :: proc(type_name: string) -> int {
	switch {
	case strings.equal_fold(type_name, "float"): return 1
	case strings.equal_fold(type_name, "vec2"):  return 2
	case strings.equal_fold(type_name, "vec3"):  return 3
	case strings.equal_fold(type_name, "vec4"):  return 4
	}
	return 0
}

@(private)
mg_bake_make_const :: proc(value: f32, width: int) -> mg_bake_expr {
	result := mg_bake_expr{kind = .Const, width = clamp(width, 1, 4), alpha = 1}
	for i in 0 ..< result.width do result.comps[i] = value
	return result
}

@(private)
mg_bake_expr_from_value :: proc(value: mg_bake_value) -> mg_bake_expr {
	result := mg_bake_expr{kind = .Const, alpha = 1}
	#partial switch value.kind {
	case .Bool:
		result.width = 1
		result.comps[0] = value.b ? 1 : 0
	case .Int, .Float:
		result.width = 1
		result.comps[0] = value.f[0]
	case .Vec2:
		result.width = 2
		result.comps[0] = value.f[0]
		result.comps[1] = value.f[1]
	case .Vec3:
		result.width = 3
		result.comps[0] = value.f[0]
		result.comps[1] = value.f[1]
		result.comps[2] = value.f[2]
	case .Colour:
		result.width = 4
		result.comps = value.f
		result.alpha = value.f[3]
	case .String, .None:
		result.width = 1
	}
	return result
}

@(private)
mg_bake_expr_component_of :: proc(ctx: ^mg_bake_ctx, source: mg_bake_expr, component: int) -> (mg_bake_expr, bool) {
	if component < 0 || component >= 4 {
		mg_bake_fail(ctx, "A vector component index is out of range.")
		return {}, false
	}
	if source.kind == .Const {
		value: f32
		if source.width == 1 {
			value = source.comps[0]
		} else if component < source.width {
			value = source.comps[component]
		}
		result := mg_bake_expr{kind = .Const, width = 1, alpha = source.alpha}
		result.comps[0] = value
		return result, true
	}
	start := source.start_channel + component
	if start > 3 {
		if len(ctx.err) == 0 {
			ctx.err = fmt.aprintf(
				"A texture channel selection (%d) is outside the sampled RGBA channels.",
				start, allocator = ctx.scratch,
			)
		}
		return {}, false
	}
	factor: f32 = 1
	if source.width == 1 {
		factor = source.comps[0]
	} else if component < source.width {
		factor = source.comps[component]
	}
	result := source
	result.width = 1
	result.start_channel = start
	result.comps = {factor, 0, 0, 0}
	return result, true
}

@(private)
mg_bake_expr_get :: proc(expr: mg_bake_expr, component: int) -> f32 {
	if expr.width <= 1 do return expr.comps[0]
	if component < 0 || component >= expr.width do return 0
	return expr.comps[component]
}

@(private)
mg_bake_expr_coerce :: proc(
	ctx: ^mg_bake_ctx,
	expr: mg_bake_expr,
	target_width: int,
) -> (mg_bake_expr, bool) {
	if target_width <= 0 || target_width > 4 || expr.width == target_width do return expr, true
	result := expr
	if expr.kind == .Const {
		if expr.width == 1 {
			value := expr.comps[0]
			result.width = target_width
			result.comps = {0, 0, 0, 0}
			for i in 0 ..< target_width do result.comps[i] = value
			return result, true
		}
		if expr.width > target_width {
			result.width = target_width
			for i in target_width ..< 4 do result.comps[i] = 0
			return result, true
		}
		for i in expr.width ..< target_width {
			if i < 4 {
				result.comps[i] = (expr.width == 3 && target_width == 4 && i == 3) ? 1 : 0
			}
		}
		result.width = target_width
		return result, true
	}
	// Texture expression.
	if expr.width > target_width {
		result.width = target_width
		return result, true
	}
	if expr.width == 1 && target_width > 1 {
		if len(ctx.err) == 0 {
			ctx.err = fmt.aprintf(
				"A single texture channel cannot feed a %d-component input; use a Texture Sampler RGB/RGBA output.",
				target_width, allocator = ctx.scratch,
			)
		}
		return {}, false
	}
	if expr.start_channel == 0 && target_width <= 4 {
		for i in expr.width ..< target_width {
			if i < 4 do result.comps[i] = 1
		}
		result.width = target_width
		return result, true
	}
	if len(ctx.err) == 0 {
		ctx.err = fmt.aprintf(
			"A texture output cannot be widened to %d components in a flat material.",
			target_width, allocator = ctx.scratch,
		)
	}
	return {}, false
}

@(private)
mg_bake_default_expr :: proc(
	ctx: ^mg_bake_ctx,
	port: ^mg_bake_port,
	target_width: int,
) -> (mg_bake_expr, bool) {
	result: mg_bake_expr
	if port != nil && port.has_default {
		result = mg_bake_expr_from_value(port.default)
	} else {
		width := target_width
		if width <= 0 && port != nil do width = mg_bake_type_width(port.type_name)
		result = mg_bake_make_const(0, width > 0 ? width : 1)
	}
	if target_width > 0 {
		return mg_bake_expr_coerce(ctx, result, target_width)
	}
	return result, true
}

@(private)
mg_bake_compose_input :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	parent_port: ^mg_bake_port,
	target_width: int,
) -> (expr: mg_bake_expr, connected: bool, ok: bool) {
	width := mg_bake_type_width(parent_port.type_name)
	if width <= 0 do width = target_width
	if width <= 0 do width = 1
	if width > 4 do width = 4

	components: [4]^mg_bake_port
	any_wired := false
	for &candidate in node.ports {
		if candidate.component_of != parent_port.id do continue
		if !candidate.has_component do continue
		if candidate.component < 0 || candidate.component >= 4 do continue
		components[candidate.component] = &candidate
		if _, has_wire := mg_bake_wire_into(ctx.graph, node.id, candidate.id); has_wire {
			any_wired = true
		}
	}
	if !any_wired do return {}, false, true

exprs: [4]mg_bake_expr
	any_texture := false
	all_texture := true
	texture_source := ""
	texture_ok := true
	for i in 0 ..< width {
		wired := false
		if port := components[i]; port != nil {
			if endpoint, has_wire := mg_bake_wire_into(ctx.graph, node.id, port.id); has_wire {
				source, eval_ok := mg_bake_eval_output(ctx, endpoint.node, endpoint.port)
				if !eval_ok do return {}, true, false
				coerced, coerce_ok := mg_bake_expr_coerce(ctx, source, 1)
				if !coerce_ok do return {}, true, false
				exprs[i] = coerced
				wired = true
			}
		}
		if !wired {
			value: f32
			if parent_port.has_default {
				default_expr := mg_bake_expr_from_value(parent_port.default)
				value = mg_bake_expr_get(default_expr, i)
			}
			exprs[i] = mg_bake_make_const(value, 1)
		}
		if exprs[i].kind == .Texture {
			any_texture = true
			if len(texture_source) == 0 {
				texture_source = exprs[i].texture
			} else if !strings.equal_fold(texture_source, exprs[i].texture) {
				texture_ok = false
			}
			// A component pin fed from a different texture channel can only be
			// represented when it matches the channel the flat sampler reads.
			if exprs[i].start_channel != i do texture_ok = false
		} else {
			all_texture = false
		}
	}
	if any_texture && !all_texture do texture_ok = false

	if any_texture {
		if !all_texture || !texture_ok {
			mg_bake_fail(
				ctx,
				"A mixed or remapped set of texture channels cannot be baked into a flat PBR material.",
			)
			return {}, true, false
		}
		result := mg_bake_expr{
			kind          = .Texture,
			width         = width,
			alpha         = 1,
			texture       = texture_source,
			start_channel = 0,
		}
		for i in 0 ..< width do result.comps[i] = exprs[i].comps[0]
		if target_width > 0 {
			coerced, coerce_ok := mg_bake_expr_coerce(ctx, result, target_width)
			if !coerce_ok do return {}, true, false
			result = coerced
		}
		return result, true, true
	}

	result := mg_bake_expr{kind = .Const, width = width, alpha = 1}
	for i in 0 ..< width do result.comps[i] = exprs[i].comps[0]
	if target_width > 0 {
		coerced, coerce_ok := mg_bake_expr_coerce(ctx, result, target_width)
		if !coerce_ok do return {}, true, false
		result = coerced
	}
	return result, true, true
}

@(private)
mg_bake_eval_input :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	port_name: string,
	target_width: int,
) -> (expr: mg_bake_expr, connected: bool, ok: bool) {
	port := mg_bake_find_port(node, port_name, "Input")
	if port == nil {
		fallback, default_ok := mg_bake_default_expr(ctx, nil, target_width)
		return fallback, false, default_ok
	}

	if endpoint, has_wire := mg_bake_wire_into(ctx.graph, node.id, port.id); has_wire {
		source, eval_ok := mg_bake_eval_output(ctx, endpoint.node, endpoint.port)
		if !eval_ok do return {}, true, false
		if target_width > 0 {
			coerced, coerce_ok := mg_bake_expr_coerce(ctx, source, target_width)
			if !coerce_ok do return {}, true, false
			source = coerced
		}
		return source, true, true
	}

	composed, composed_connected, compose_ok := mg_bake_compose_input(ctx, node, port, target_width)
	if !compose_ok do return {}, true, false
	if composed_connected do return composed, true, true

	fallback, default_ok := mg_bake_default_expr(ctx, port, target_width)
	return fallback, false, default_ok
}

@(private)
mg_bake_named_component :: proc(name: string) -> (int, bool) {
	switch {
	case strings.equal_fold(name, "R"), strings.equal_fold(name, "X"): return 0, true
	case strings.equal_fold(name, "G"), strings.equal_fold(name, "Y"): return 1, true
	case strings.equal_fold(name, "B"), strings.equal_fold(name, "Z"): return 2, true
	case strings.equal_fold(name, "A"), strings.equal_fold(name, "W"): return 3, true
	}
	return 0, false
}

@(private)
mg_bake_vector_port :: proc(ctx: ^mg_bake_ctx, base: mg_bake_expr, port_name: string) -> (mg_bake_expr, bool) {
	if index, is_component := mg_bake_named_component(port_name); is_component {
		return mg_bake_expr_component_of(ctx, base, index)
	}
	return base, true
}

@(private)
mg_bake_normalize_texture :: proc(raw: string, scratch: mem.Allocator) -> string {
	trimmed := strings.trim_space(raw)
	if len(trimmed) == 0 || strings.equal_fold(trimmed, "(none)") ||
	   strings.equal_fold(trimmed, "none") {
		return ""
	}
	if strings.contains_rune(trimmed, '\\') {
		cleaned, _ := strings.replace_all(trimmed, "\\", "/", scratch)
		return cleaned
	}
	return trimmed
}

@(private)
mg_bake_sampler_path :: proc(ctx: ^mg_bake_ctx, node: ^mg_bake_node) -> string {
	if raw, ok := mg_bake_config_string(node, "Texture"); ok {
		path := mg_bake_normalize_texture(raw, ctx.scratch)
		if len(path) > 0 do return path
	}
	if tex_port := mg_bake_find_port(node, "Tex", "Input"); tex_port != nil {
		if endpoint, has_wire := mg_bake_wire_into(ctx.graph, node.id, tex_port.id); has_wire {
			if source_node := mg_bake_node_by_id(ctx.graph, endpoint.node); source_node != nil {
				if strings.equal_fold(source_node.type_name, "Texture Object") ||
				   strings.equal_fold(source_node.type_name, "Texture Object Parameter") {
					if raw, ok := mg_bake_config_string(source_node, "Texture"); ok {
						return mg_bake_normalize_texture(raw, ctx.scratch)
					}
				}
			}
		}
	}
	return ""
}

@(private)
mg_bake_texture_sampler_output :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	port_name: string,
) -> (mg_bake_expr, bool) {
	path := mg_bake_sampler_path(ctx, node)
	base: mg_bake_expr
	if len(path) > 0 {
		base = mg_bake_expr{
			kind          = .Texture,
			width         = 4,
			comps         = {1, 1, 1, 1},
			alpha         = 1,
			texture       = path,
			start_channel = 0,
		}
	} else {
		base = mg_bake_expr{
			kind  = .Const,
			width = 4,
			comps = {0.8, 0.8, 0.8, 1},
			alpha = 1,
		}
	}

	switch {
	case strings.equal_fold(port_name, "RGBA"):
		return base, true
	case strings.equal_fold(port_name, "RGB"):
		coerced, ok := mg_bake_expr_coerce(ctx, base, 3)
		return coerced, ok
	case strings.equal_fold(port_name, "A"):
		return mg_bake_expr_component_of(ctx, base, 3)
	case strings.equal_fold(port_name, "Normal"):
		if strings.equal_fold(node.type_name, "Texture Variation") ||
		   strings.equal_fold(node.type_name, "Triplanar Texture") {
			coerced, ok := mg_bake_expr_coerce(ctx, base, 3)
			if !ok do return {}, false
			coerced.is_normal = true
			return coerced, true
		}
	}
	if index, is_component := mg_bake_named_component(port_name); is_component {
		return mg_bake_expr_component_of(ctx, base, index)
	}
	return base, true
}

@(private)
mg_bake_lerp :: proc(a, b, t: f32) -> f32 {
	return a + (b - a) * t
}

@(private)
mg_bake_eval_unary :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	input_name: string,
	op: string,
) -> (mg_bake_expr, bool) {
	source, _, ok := mg_bake_eval_input(ctx, node, input_name, 0)
	if !ok do return {}, false
	if source.kind != .Const {
		if len(ctx.err) == 0 {
			ctx.err = fmt.aprintf(
				"%s cannot be baked when its input is a texture, because a flat PBR material has no per-channel math.",
				node.type_name, allocator = ctx.scratch,
			)
		}
		return {}, false
	}
	result := mg_bake_expr{kind = .Const, width = source.width, alpha = source.alpha}
	for i in 0 ..< source.width {
		x := source.comps[i]
		value: f32
		switch op {
		case "abs":     value = abs(x)
		case "fract":   value = x - f32(math.floor(f64(x)))
		case "sine":    value = f32(math.sin(f64(x)))
		case "cosine":  value = f32(math.cos(f64(x)))
		case "sqrt":    value = math.sqrt(max(x, 0))
		case "ceil":    value = f32(math.ceil(f64(x)))
		case "floor":   value = f32(math.floor(f64(x)))
		case "one_minus": value = 1 - x
		case:           value = x
		}
		result.comps[i] = value
	}
	return result, true
}

@(private)
mg_bake_eval_binary :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	a_name, b_name: string,
	op: string,
) -> (mg_bake_expr, bool) {
	a, _, ok_a := mg_bake_eval_input(ctx, node, a_name, 0)
	if !ok_a do return {}, false
	b, _, ok_b := mg_bake_eval_input(ctx, node, b_name, 0)
	if !ok_b do return {}, false
	if a.kind != .Const || b.kind != .Const {
		if len(ctx.err) == 0 {
			ctx.err = fmt.aprintf(
				"%s cannot be baked when its inputs are textures, because a flat PBR material has no per-channel math.",
				node.type_name, allocator = ctx.scratch,
			)
		}
		return {}, false
	}
	width := max(a.width, b.width)
	ca, ca_ok := mg_bake_expr_coerce(ctx, a, width)
	cb, cb_ok := mg_bake_expr_coerce(ctx, b, width)
	if !ca_ok || !cb_ok do return {}, false
	result := mg_bake_expr{kind = .Const, width = width, alpha = ca.alpha * cb.alpha}
	for i in 0 ..< width {
		x := ca.comps[i]
		y := cb.comps[i]
		value: f32
		switch op {
		case "add":      value = x + y
		case "subtract": value = x - y
		case "multiply": value = x * y
		case "divide":   value = y == 0 ? 0 : x / y
		case "power":    value = f32(math.pow(f64(x), f64(y)))
		case "min":      value = min(x, y)
		case "max":      value = max(x, y)
		case "fmod":     value = y == 0 ? 0 : x - y * f32(math.floor(f64(x / y)))
		case:            value = x
		}
		result.comps[i] = value
	}
	return result, true
}

@(private)
mg_bake_eval_ternary :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	a_name, b_name, t_name: string,
	op: string,
) -> (mg_bake_expr, bool) {
	a, _, ok_a := mg_bake_eval_input(ctx, node, a_name, 0)
	if !ok_a do return {}, false
	b, _, ok_b := mg_bake_eval_input(ctx, node, b_name, 0)
	if !ok_b do return {}, false
	t, _, ok_t := mg_bake_eval_input(ctx, node, t_name, 0)
	if !ok_t do return {}, false
	if a.kind != .Const || b.kind != .Const || t.kind != .Const {
		if len(ctx.err) == 0 {
			ctx.err = fmt.aprintf(
				"%s cannot be baked when its inputs are textures, because a flat PBR material has no per-channel math.",
				node.type_name, allocator = ctx.scratch,
			)
		}
		return {}, false
	}
	width := max(a.width, b.width)
	if op == "clamp" || op == "smoothstep" do width = max(width, t.width)
	ca, ca_ok := mg_bake_expr_coerce(ctx, a, width)
	cb, cb_ok := mg_bake_expr_coerce(ctx, b, width)
	ct, ct_ok := mg_bake_expr_coerce(ctx, t, width)
	if !ca_ok || !cb_ok || !ct_ok do return {}, false
	result := mg_bake_expr{kind = .Const, width = width, alpha = 1}
	for i in 0 ..< width {
		x := ca.comps[i]
		y := cb.comps[i]
		t_value := mg_bake_expr_get(ct, i)
		value: f32
		switch op {
		case "lerp":
			value = mg_bake_lerp(x, y, t_value)
			if i == 0 do result.alpha = mg_bake_lerp(ca.alpha, cb.alpha, t_value)
		case "clamp":
			value = clamp(x, y, mg_bake_expr_get(ct, i))
		case "smoothstep":
			e0 := mg_bake_expr_get(ca, i)
			e1 := mg_bake_expr_get(cb, i)
			span := e1 - e0
			u := span == 0 ? (t_value >= e0 ? 1 : 0) : clamp((t_value - e0) / span, 0, 1)
			value = u * u * (3 - 2 * u)
		case:
			value = x
		}
		result.comps[i] = value
	}
	return result, true
}

@(private)
mg_bake_eval_mul :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	force_width: int,
) -> (mg_bake_expr, bool) {
	a, _, ok_a := mg_bake_eval_input(ctx, node, "A", 0)
	if !ok_a do return {}, false
	b, _, ok_b := mg_bake_eval_input(ctx, node, "B", 0)
	if !ok_b do return {}, false
	if a.kind == .Texture && b.kind == .Texture {
		mg_bake_fail(ctx, "Multiplying two textures cannot be baked into a flat PBR material.")
		return {}, false
	}
	if a.kind == .Const && b.kind == .Const {
		width := force_width > 0 ? force_width : max(a.width, b.width)
		ca, ca_ok := mg_bake_expr_coerce(ctx, a, width)
		cb, cb_ok := mg_bake_expr_coerce(ctx, b, width)
		if !ca_ok || !cb_ok do return {}, false
		result := mg_bake_expr{
			kind  = .Const,
			width = width,
			alpha = ca.alpha * cb.alpha,
		}
		for i in 0 ..< width do result.comps[i] = ca.comps[i] * cb.comps[i]
		return result, true
	}
	texture_expr := a.kind == .Texture ? a : b
	const_expr := a.kind == .Texture ? b : a
	width := force_width
	if width <= 0 {
		width = texture_expr.width
		if const_expr.width > width do width = const_expr.width
	}
	coerced_tex, tex_ok := mg_bake_expr_coerce(ctx, texture_expr, width)
	coerced_const, const_ok := mg_bake_expr_coerce(ctx, const_expr, width)
	if !tex_ok || !const_ok do return {}, false
	result := coerced_tex
	result.width = width
	result.alpha = texture_expr.alpha * const_expr.alpha
	for i in 0 ..< width {
		result.comps[i] = mg_bake_expr_get(coerced_tex, i) * coerced_const.comps[i]
	}
	return result, true
}

@(private)
mg_bake_eval_material_attribute_channel :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	channel: string,
	target_width: int,
) -> (expr: mg_bake_expr, connected: bool, ok: bool) {
	if node == nil do return {}, false, true
	if strings.equal_fold(node.type_name, "Make Material Attributes") {
		return mg_bake_eval_input(ctx, node, channel, target_width)
	}
	if strings.equal_fold(node.type_name, "Break Material Attributes") {
		attr_port := mg_bake_find_port(node, "Material Attributes", "Input")
		if attr_port == nil do return {}, false, true
		endpoint, has_wire := mg_bake_wire_into(ctx.graph, node.id, attr_port.id)
		if !has_wire do return {}, false, true
		source_node := mg_bake_node_by_id(ctx.graph, endpoint.node)
		return mg_bake_eval_material_attribute_channel(ctx, source_node, channel, target_width)
	}
	return {}, false, true
}

@(private)
mg_bake_attribute_source :: proc(
	graph: ^mg_bake_graph,
	output: ^mg_bake_node,
) -> ^mg_bake_node {
	port := mg_bake_find_port(output, "Material Attributes", "Input")
	if port == nil do return nil
	endpoint, has_wire := mg_bake_wire_into(graph, output.id, port.id)
	if !has_wire do return nil
	source := mg_bake_node_by_id(graph, endpoint.node)
	if source != nil && strings.equal_fold(source.type_name, "Make Material Attributes") {
		return source
	}
	return nil
}

@(private)
mg_bake_eval_break :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	port: ^mg_bake_port,
) -> (mg_bake_expr, bool) {
	attr_port := mg_bake_find_port(node, "Material Attributes", "Input")
	if attr_port == nil {
		fallback, default_ok := mg_bake_default_expr(ctx, port, 0)
		return fallback, default_ok
	}
	endpoint, has_wire := mg_bake_wire_into(ctx.graph, node.id, attr_port.id)
	if !has_wire {
		fallback, default_ok := mg_bake_default_expr(ctx, port, 0)
		return fallback, default_ok
	}
	source_node := mg_bake_node_by_id(ctx.graph, endpoint.node)
	expr, _, ok := mg_bake_eval_material_attribute_channel(
		ctx, source_node, port != nil ? port.name : "", 0,
	)
	if !ok do return {}, false
	if expr.width > 0 do return expr, true
	fallback, default_ok := mg_bake_default_expr(ctx, port, 0)
	return fallback, default_ok
}

@(private)
mg_bake_eval_constant_vector :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	port: ^mg_bake_port,
	width: int,
	config_keys: []string,
) -> (mg_bake_expr, bool) {
	value := mg_bake_value{kind = .Colour, f = {0.8, 0.8, 0.8, 1}}
	for key in config_keys {
		if found, ok := mg_bake_config_value(node, key); ok {
			value = found
			break
		}
	}
	base: mg_bake_expr
	if value.kind == .Colour || value.kind == .Vec3 || value.kind == .Vec2 {
		base = mg_bake_expr{kind = .Const, width = width, comps = {0, 0, 0, 0}, alpha = 1}
		#partial switch value.kind {
		case .Colour:
			base.comps[0] = value.f[0]
			base.comps[1] = value.f[1]
			base.comps[2] = value.f[2]
			base.comps[3] = value.f[3]
			base.alpha = value.f[3]
		case .Vec3:
			for i in 0 ..< min(3, width) do base.comps[i] = value.f[i]
		case .Vec2:
			for i in 0 ..< min(2, width) do base.comps[i] = value.f[i]
		case: 
		}
	} else {
		base = mg_bake_make_const(1, width)
	}
	if width == 2 && value.kind == .Colour do base.width = 2
	if width == 3 && value.kind == .Colour {
		base.width = 3
		base.alpha = value.f[3]
	}
	if width == 4 && value.kind == .Colour {
		base.width = 4
	}
	return mg_bake_vector_port(ctx, base, port != nil ? port.name : "")
}

@(private)
mg_bake_eval_reroute :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	port: ^mg_bake_port,
) -> (mg_bake_expr, bool) {
	inputs: [8]mg_bake_expr
	count := 0
	for &candidate in node.ports {
		endpoint, has_wire := mg_bake_wire_into(ctx.graph, node.id, candidate.id)
		if !has_wire do continue
		source, ok := mg_bake_eval_output(ctx, endpoint.node, endpoint.port)
		if !ok do return {}, false
		if count < len(inputs) do inputs[count] = source
		count += 1
	}
	if count == 0 {
		fallback, default_ok := mg_bake_default_expr(ctx, port, 0)
		return fallback, default_ok
	}
	if strings.equal_fold(node.kind, "reroute") && !strings.equal_fold(node.kind, "conversion") {
		result := inputs[0]
		if port != nil {
			if target_width := mg_bake_type_width(port.type_name); target_width > 0 {
				coerced, coerce_ok := mg_bake_expr_coerce(ctx, result, target_width)
				if !coerce_ok do return {}, false
				result = coerced
			}
		}
		return result, true
	}
	target_type := port != nil ? port.type_name : ""
	if len(target_type) == 0 do target_type = node.output_type
	target_width := mg_bake_type_width(target_type)
	if target_width <= 0 do target_width = 0
	if count == 1 {
		result := inputs[0]
		if target_width > 0 {
			coerced, coerce_ok := mg_bake_expr_coerce(ctx, result, target_width)
			if !coerce_ok do return {}, false
			result = coerced
		}
		return result, true
	}
	if count > len(inputs) do count = len(inputs)
	all_const := true
	for i in 0 ..< count do if inputs[i].kind != .Const do all_const = false
	if all_const && (target_width == 2 || target_width == 3) && count >= target_width {
		result := mg_bake_expr{kind = .Const, width = target_width, alpha = 1}
		for i in 0 ..< target_width do result.comps[i] = inputs[i].comps[0]
		return result, true
	}
	mg_bake_fail(ctx, "A conversion reroute could not be baked into a flat PBR material.")
	return {}, false
}

@(private)
mg_bake_eval_output_node :: proc(
	ctx: ^mg_bake_ctx,
	node: ^mg_bake_node,
	port: ^mg_bake_port,
) -> (mg_bake_expr, bool) {
	ctx.depth += 1
	defer ctx.depth -= 1
	if ctx.depth > MG_BAKE_DEPTH_MAX {
		mg_bake_fail(ctx, "The material graph is too deep or contains a cycle.")
		return {}, false
	}
	if node == nil || port == nil {
		mg_bake_fail(ctx, "The graph references a missing node or port.")
		return {}, false
	}

	if port.has_component && port.component_of != 0 {
		parent := mg_bake_port_by_id(node, port.component_of)
		if parent == nil {
			mg_bake_fail(ctx, "A component port has no parent port.")
			return {}, false
		}
		parent_expr, parent_ok := mg_bake_eval_output_node(ctx, node, parent)
		if !parent_ok do return {}, false
		return mg_bake_expr_component_of(ctx, parent_expr, int(port.component))
	}

	if !strings.equal_fold(node.kind, "normal") {
		return mg_bake_eval_reroute(ctx, node, port)
	}

	switch node.type_name {
	case "Constant":
		value, _ := mg_bake_config_f32(node, "value", 0.5)
		if !mg_bake_has_config(node, "value") {
			value, _ = mg_bake_config_f32(node, "Value", 0.5)
		}
		return mg_bake_make_const(value, 1), true

	case "Colour":
		return mg_bake_eval_constant_vector(ctx, node, port, 3, []string{"value", "Value"})

	case "Constant2Vector":
		return mg_bake_eval_constant_vector(ctx, node, port, 2, []string{"value", "Value"})

	case "Constant3Vector":
		return mg_bake_eval_constant_vector(ctx, node, port, 3, []string{"value", "Value"})

	case "Constant4Vector":
		return mg_bake_eval_constant_vector(ctx, node, port, 4, []string{"value", "Value"})

	case "Scalar Parameter":
		value, _ := mg_bake_config_f32(node, "Value", 0.5)
		if !mg_bake_has_config(node, "Value") {
			value, _ = mg_bake_config_f32(node, "value", 0.5)
		}
		return mg_bake_make_const(value, 1), true

	case "Vector Parameter":
		return mg_bake_eval_constant_vector(ctx, node, port, 4, []string{"Value", "value"})

	case "Static Bool", "Static Bool Parameter":
		value, _ := mg_bake_config_bool(node, "Value", true)
		if !mg_bake_has_config(node, "Value") {
			value, _ = mg_bake_config_bool(node, "value", true)
		}
		return mg_bake_make_const(value ? 1 : 0, 1), true

	case "Static Switch", "Static Switch Parameter", "Feature Level Switch", "Quality Switch",
	     "Previous Frame Switch", "Lightmass Replace":
		choose_a, _ := mg_bake_config_bool(node, "Value", true)
		source, _, ok := mg_bake_eval_input(ctx, node, choose_a ? "A" : "B", 0)
		return source, ok

	case "If":
		condition, _, condition_ok := mg_bake_eval_input(ctx, node, "Condition", 0)
		if !condition_ok do return {}, false
		if condition.kind != .Const {
			mg_bake_fail(ctx, "If requires a constant condition to bake into a flat PBR material.")
			return {}, false
		}
		source, _, ok := mg_bake_eval_input(ctx, node, condition.comps[0] >= 0.5 ? "A" : "B", 0)
		return source, ok

	case "Append Vector":
		a, _, ok_a := mg_bake_eval_input(ctx, node, "A", 0)
		if !ok_a do return {}, false
		b, _, ok_b := mg_bake_eval_input(ctx, node, "B", 0)
		if !ok_b do return {}, false
		if a.kind != .Const || b.kind != .Const {
			mg_bake_fail(ctx, "Append Vector with texture inputs cannot be baked into a flat PBR material.")
			return {}, false
		}
		width := clamp(a.width + b.width, 1, 4)
		result := mg_bake_expr{kind = .Const, width = width, alpha = 1}
		index := 0
		for i in 0 ..< a.width {
			if index >= width do break
			result.comps[index] = mg_bake_expr_get(a, i)
			index += 1
		}
		for i in 0 ..< b.width {
			if index >= width do break
			result.comps[index] = mg_bake_expr_get(b, i)
			index += 1
		}
		return result, true

	case "Texture Sampler", "Texture Sample Parameter 2D", "Texture Variation", "Triplanar Texture":
		return mg_bake_texture_sampler_output(ctx, node, port.name)

	case "Texture Coordinates", "World Position", "Terrain Height", "Terrain Slope",
	     "Splat Map", "Panner", "Time", "Two Sided Sign", "Fresnel", "Curvature",
	     "Distance Fade", "Noise", "Texture Object", "Texture Object Parameter":
		if ctx.preview {
			width := mg_bake_type_width(port.type_name)
			if width <= 0 do width = 1
			value: f32 = 0.5
			switch {
			case strings.equal_fold(node.type_name, "Texture Coordinates"): value = 0
			case strings.equal_fold(node.type_name, "Panner"):              value = 0
			case strings.equal_fold(node.type_name, "Time"):                value = 0
			case strings.equal_fold(node.type_name, "Two Sided Sign"):      value = 1
			case strings.equal_fold(node.type_name, "Distance Fade"):       value = 1
			case strings.equal_fold(node.type_name, "Texture Object"),
			     strings.equal_fold(node.type_name, "Texture Object Parameter"):
				value = 0
			}
			return mg_bake_make_const(value, width), true
		}
		if len(ctx.err) == 0 {
			ctx.err = fmt.aprintf(
				"The node %q depends on scene-varying or object data and cannot be baked into a flat PBR material.",
				node.type_name, allocator = ctx.scratch,
			)
		}
		return {}, false

	case "Split RGBA":
		source, _, ok := mg_bake_eval_input(ctx, node, "RGBA", 0)
		if !ok do return {}, false
		channel := 0
		switch {
		case strings.equal_fold(port.name, "G"): channel = 1
		case strings.equal_fold(port.name, "B"): channel = 2
		case strings.equal_fold(port.name, "A"): channel = 3
		}
		if source.kind == .Const {
			value := mg_bake_expr_get(source, channel)
			return mg_bake_make_const(value, 1), true
		}
		start := source.start_channel + channel
		if start > 3 {
			mg_bake_fail(ctx, "Split RGBA selects a channel outside the sampled texture.")
			return {}, false
		}
		factor := source.width > 1 ? source.comps[channel] : source.comps[0]
		return mg_bake_expr{
			kind          = .Texture,
			width         = 1,
			comps         = {factor, 0, 0, 0},
			alpha         = source.alpha,
			texture       = source.texture,
			start_channel = start,
		}, true

	case "Normal Map":
		source, _, ok := mg_bake_eval_input(ctx, node, "RGBA", 0)
		if !ok do return {}, false
		if source.kind == .Texture {
			if source.start_channel != 0 {
				mg_bake_fail(ctx, "Normal Map must sample the texture's RGB channels.")
				return {}, false
			}
			for i in 0 ..< source.width {
				if abs(source.comps[i] - 1) > MG_BAKE_EPS {
					mg_bake_fail(ctx, "Normal Map cannot apply colour factors when baked into a flat PBR material.")
					return {}, false
				}
			}
			return mg_bake_expr{
				kind          = .Texture,
				width         = 3,
				comps         = {1, 1, 1, 1},
				alpha         = 1,
				texture       = source.texture,
				start_channel = 0,
				is_normal     = true,
			}, true
		}
		x := source.comps[0] * 2 - 1
		y := source.comps[1] * 2 - 1
		z := source.comps[2] * 2 - 1
		length := math.sqrt(x * x + y * y + z * z)
		if length <= MG_BAKE_EPS {
			return mg_bake_expr{kind = .Const, width = 3, comps = {0, 0, 1, 0}, alpha = 1}, true
		}
		return mg_bake_expr{
			kind  = .Const,
			width = 3,
			comps = {x / length, y / length, z / length, 0},
			alpha = 1,
		}, true

	case "Derive Normal Z":
		r, _, r_ok := mg_bake_eval_input(ctx, node, "R", 0)
		if !r_ok do return {}, false
		g, _, g_ok := mg_bake_eval_input(ctx, node, "G", 0)
		if !g_ok do return {}, false
		if r.kind != .Const || g.kind != .Const {
			mg_bake_fail(ctx, "Derive Normal Z needs constant R and G to bake into a flat PBR material.")
			return {}, false
		}
		x := r.comps[0] * 2 - 1
		y := g.comps[0] * 2 - 1
		z := math.sqrt(max(1 - x * x - y * y, 0))
		length := math.sqrt(x * x + y * y + z * z)
		if length <= MG_BAKE_EPS {
			return mg_bake_expr{kind = .Const, width = 3, comps = {0, 0, 1, 0}, alpha = 1}, true
		}
		return mg_bake_expr{
			kind  = .Const,
			width = 3,
			comps = {x / length, y / length, z / length, 0},
			alpha = 1,
		}, true

	case "Separate AO & Specular":
		value, _, value_ok := mg_bake_eval_input(ctx, node, "Value", 0)
		if !value_ok do return {}, false
		if value.kind != .Const {
			mg_bake_fail(ctx, "Separate AO & Specular needs a constant input to bake into a flat PBR material.")
			return {}, false
		}
		contrast, _ := mg_bake_config_f32(node, "Contrast", 1)
		specular := clamp((value.comps[0] - 0.5) * contrast + 0.5, 0, 1)
		result := specular
		if port != nil && strings.equal_fold(port.name, "AO") do result = 1 - specular
		return mg_bake_make_const(result, 1), true

	case "Derive Porosity":
		metallic, _, metallic_ok := mg_bake_eval_input(ctx, node, "Metallic", 0)
		if !metallic_ok do return {}, false
		if metallic.kind != .Const {
			mg_bake_fail(ctx, "Derive Porosity needs a constant metallic input to bake into a flat PBR material.")
			return {}, false
		}
		return mg_bake_make_const(clamp(1 - metallic.comps[0], 0, 1), 1), true

	case "Multiply":
		return mg_bake_eval_mul(ctx, node, 0)

	case "Multiply Colour":
		return mg_bake_eval_mul(ctx, node, 3)

	case "Add":
		return mg_bake_eval_binary(ctx, node, "A", "B", "add")
	case "Subtract":
		return mg_bake_eval_binary(ctx, node, "A", "B", "subtract")
	case "Divide":
		return mg_bake_eval_binary(ctx, node, "A", "B", "divide")
	case "Power":
		return mg_bake_eval_binary(ctx, node, "A", "B", "power")
	case "Min":
		return mg_bake_eval_binary(ctx, node, "A", "B", "min")
	case "Max":
		return mg_bake_eval_binary(ctx, node, "A", "B", "max")
	case "Fmod":
		return mg_bake_eval_binary(ctx, node, "A", "B", "fmod")

	case "Lerp":
		return mg_bake_eval_ternary(ctx, node, "A", "B", "T", "lerp")
	case "Blend":
		return mg_bake_eval_ternary(ctx, node, "A", "B", "T", "lerp")
	case "Clamp":
		return mg_bake_eval_ternary(ctx, node, "Value", "Min", "Max", "clamp")
	case "Smoothstep":
		return mg_bake_eval_ternary(ctx, node, "Edge0", "Edge1", "X", "smoothstep")

	case "One Minus":
		return mg_bake_eval_unary(ctx, node, "Value", "one_minus")
	case "Abs":
		return mg_bake_eval_unary(ctx, node, "Value", "abs")
	case "Fract":
		return mg_bake_eval_unary(ctx, node, "Value", "fract")
	case "Sine":
		return mg_bake_eval_unary(ctx, node, "A", "sine")
	case "Cosine":
		return mg_bake_eval_unary(ctx, node, "A", "cosine")
	case "Square Root":
		return mg_bake_eval_unary(ctx, node, "A", "sqrt")
	case "Ceil":
		return mg_bake_eval_unary(ctx, node, "A", "ceil")
	case "Floor":
		return mg_bake_eval_unary(ctx, node, "A", "floor")

	case "Break Material Attributes":
		return mg_bake_eval_break(ctx, node, port)

	case "Make Material Attributes":
		mg_bake_fail(ctx, "Material Attributes must feed the output's Material Attributes pin.")
		return {}, false
	}

	if len(ctx.err) == 0 {
		ctx.err = fmt.aprintf(
			"The node %q is not supported when baking a material graph into a flat PBR material.",
			node.type_name, allocator = ctx.scratch,
		)
	}
	return {}, false
}

@(private)
mg_bake_has_config :: proc(node: ^mg_bake_node, key: string) -> bool {
	_, ok := mg_bake_config_value(node, key)
	return ok
}

@(private)
mg_bake_eval_output :: proc(
	ctx: ^mg_bake_ctx,
	node_id, port_id: u32,
) -> (mg_bake_expr, bool) {
	node := mg_bake_node_by_id(ctx.graph, node_id)
	if node == nil {
		mg_bake_fail(ctx, "A wire refers to a missing node.")
		return {}, false
	}
	port := mg_bake_port_by_id(node, port_id)
	if port == nil {
		mg_bake_fail(ctx, "A wire refers to a missing port.")
		return {}, false
	}
	return mg_bake_eval_output_node(ctx, node, port)
}

@(private)
mg_bake_channel_expr :: proc(
	ctx: ^mg_bake_ctx,
	output: ^mg_bake_node,
	attributes: ^mg_bake_node,
	channel: string,
	width: int,
) -> (expr: mg_bake_expr, connected: bool, ok: bool) {
	value, value_connected, value_ok := mg_bake_eval_input(ctx, output, channel, width)
	if !value_ok do return {}, false, false
	if value_connected do return value, true, true
	if attributes != nil {
		attr_value, attr_connected, attr_ok := mg_bake_eval_input(ctx, attributes, channel, width)
		if !attr_ok do return {}, false, false
		if attr_connected do return attr_value, true, true
		// A wired Material Attributes bundle owns every channel: an unconnected
		// Make input contributes its default (they match the output catalog).
		return attr_value, false, true
	}
	return value, false, true
}

@(private)
mg_bake_clone_texture :: proc(
	source: string,
	allocator: mem.Allocator,
) -> string {
	if len(source) == 0 do return ""
	return strings.clone(source, allocator)
}

@(private)
mg_bake_extract_alpha :: proc(
	source: mg_bake_expr,
	base_texture: ^string,
	base_alpha: ^f32,
	ctx: ^mg_bake_ctx,
) -> bool {
	if source.kind == .Const {
		base_alpha^ = source.comps[0]
		return true
	}
	if source.start_channel != 3 {
		mg_bake_fail(
			ctx,
			"Opacity and Opacity Mask must sample the base texture's alpha channel to bake into a flat PBR material.",
		)
		return false
	}
	if len(base_texture^) == 0 {
		mg_bake_fail(
			ctx,
			"An opacity texture requires the base colour to use the same texture in a flat PBR material.",
		)
		return false
	}
	if !strings.equal_fold(base_texture^, source.texture) {
		mg_bake_fail(
			ctx,
			"Opacity and base colour must use the same texture to bake into a flat PBR material.",
		)
		return false
	}
	base_alpha^ = source.comps[0]
	return true
}

@(private)
mg_bake_release_source :: proc(source: ^Material_Graph_Source, allocator: mem.Allocator) {
	if len(source.name) > 0 do delete(source.name, allocator)
	for &texture in source.texture_sources {
		if len(texture) > 0 {
			delete(texture, allocator)
			texture = ""
		}
	}
	source^ = {}
}

@(private)
mg_bake_build_source :: proc(
	ctx: ^mg_bake_ctx,
	output: ^mg_bake_node,
	attributes: ^mg_bake_node,
	allocator: mem.Allocator,
) -> (source: Material_Graph_Source, err: string) {
	fail :: proc(source: ^Material_Graph_Source, err: string, allocator: mem.Allocator) -> (Material_Graph_Source, string) {
		mg_bake_release_source(source, allocator)
		return {}, err
	}

	base_expr, _, base_ok := mg_bake_channel_expr(ctx, output, attributes, "Base Colour", 3)
	if !base_ok do return fail(&source, ctx.err, allocator)
	source.base_color_factor = {
		base_expr.comps[0], base_expr.comps[1], base_expr.comps[2], base_expr.alpha,
	}
	if base_expr.kind == .Texture {
		source.texture_sources[BMAT_SLOT_BASE_COLOR] = mg_bake_clone_texture(base_expr.texture, allocator)
	}

	opacity_expr, opacity_connected, opacity_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Opacity", 1,
	)
	if !opacity_ok do return fail(&source, ctx.err, allocator)
	mask_expr, mask_connected, mask_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Opacity Mask", 1,
	)
	if !mask_ok do return fail(&source, ctx.err, allocator)

	transparent_config, _ := mg_bake_config_bool(output, "Transparent", false)
	double_sided_config, _ := mg_bake_config_bool(output, "Double Sided", false)
	transparent := transparent_config || opacity_connected
	alpha_tested := mask_connected

	if opacity_connected || mask_connected {
		alpha_expr := opacity_connected ? opacity_expr : mask_expr
		base_texture := source.texture_sources[BMAT_SLOT_BASE_COLOR]
		alpha := source.base_color_factor[3]
		if !mg_bake_extract_alpha(alpha_expr, &base_texture, &alpha, ctx) {
			return fail(&source, ctx.err, allocator)
		}
		source.base_color_factor[3] = alpha
	}

	normal_expr, normal_connected, normal_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Normal Tangent", 3,
	)
	if !normal_ok do return fail(&source, ctx.err, allocator)
	if normal_connected {
		if normal_expr.kind != .Texture {
			mg_bake_fail(ctx, "Normal Tangent must come from a normal map texture to bake into a flat PBR material.")
			return fail(&source, ctx.err, allocator)
		}
		if normal_expr.start_channel != 0 {
			mg_bake_fail(ctx, "Normal Tangent must sample the texture's RGB channels.")
			return fail(&source, ctx.err, allocator)
		}
		source.texture_sources[BMAT_SLOT_NORMAL] = mg_bake_clone_texture(normal_expr.texture, allocator)
	}

	metallic_expr, _, metallic_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Metallic", 1,
	)
	if !metallic_ok do return fail(&source, ctx.err, allocator)
	roughness_expr, _, roughness_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Roughness", 1,
	)
	if !roughness_ok do return fail(&source, ctx.err, allocator)
	if metallic_expr.kind == .Texture && metallic_expr.start_channel != 2 {
		mg_bake_fail(ctx, "Metallic must sample the texture's blue channel to bake into a flat PBR material.")
		return fail(&source, ctx.err, allocator)
	}
	if roughness_expr.kind == .Texture && roughness_expr.start_channel != 1 {
		mg_bake_fail(ctx, "Roughness must sample the texture's green channel to bake into a flat PBR material.")
		return fail(&source, ctx.err, allocator)
	}
	source.metallic_factor = metallic_expr.comps[0]
	source.roughness_factor = roughness_expr.comps[0]
	if metallic_expr.kind == .Texture && roughness_expr.kind == .Texture &&
	   strings.equal_fold(metallic_expr.texture, roughness_expr.texture) {
		source.texture_sources[BMAT_SLOT_METALLIC_ROUGHNESS] = mg_bake_clone_texture(metallic_expr.texture, allocator)
	} else {
		if metallic_expr.kind == .Texture {
			source.texture_sources[BMAT_SLOT_METALLIC] = mg_bake_clone_texture(metallic_expr.texture, allocator)
		}
		if roughness_expr.kind == .Texture {
			source.texture_sources[BMAT_SLOT_ROUGHNESS] = mg_bake_clone_texture(roughness_expr.texture, allocator)
		}
	}

	ao_expr, _, ao_ok := mg_bake_channel_expr(ctx, output, attributes, "AO", 1)
	if !ao_ok do return fail(&source, ctx.err, allocator)
	if ao_expr.kind == .Texture {
		if ao_expr.start_channel != 0 {
			mg_bake_fail(ctx, "AO must sample the occlusion texture's red channel.")
			return fail(&source, ctx.err, allocator)
		}
		source.texture_sources[BMAT_SLOT_OCCLUSION] = mg_bake_clone_texture(ao_expr.texture, allocator)
		source.occlusion_strength = ao_expr.comps[0]
	} else {
		source.occlusion_strength = ao_expr.comps[0]
	}

	emissive_expr, _, emissive_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Emissive Colour", 3,
	)
	if !emissive_ok do return fail(&source, ctx.err, allocator)
	if emissive_expr.kind == .Texture {
		if emissive_expr.start_channel != 0 {
			mg_bake_fail(ctx, "Emissive Colour must sample the texture's RGB channels.")
			return fail(&source, ctx.err, allocator)
		}
		source.texture_sources[BMAT_SLOT_EMISSIVE] = mg_bake_clone_texture(emissive_expr.texture, allocator)
	}
	source.emissive_factor = {emissive_expr.comps[0], emissive_expr.comps[1], emissive_expr.comps[2]}
	source.emissive_strength = 1
	subsurface_expr, _, subsurface_ok := mg_bake_channel_expr(
		ctx, output, attributes, "Subsurface Colour", 3,
	)
	if !subsurface_ok do return fail(&source, ctx.err, allocator)
	if subsurface_expr.kind == .Texture {
		mg_bake_fail(
			ctx,
			"Subsurface Colour must be a constant colour to bake into a flat PBR material.",
		)
		return fail(&source, ctx.err, allocator)
	}
	source.subsurface_colour = {
		subsurface_expr.comps[0], subsurface_expr.comps[1], subsurface_expr.comps[2],
	}
	source.double_sided = double_sided_config
	source.transparent = transparent
	source.alpha_tested = alpha_tested
	return source, ""
}

// material_graph_bake_text evaluates a Material `.bgraph` into the flat values a
// `.bmat` entry stores. `fallback_name` is used when the graph has no `material`
// metadata (for example a newly saved graph).
material_graph_bake_text :: proc(
	text: string,
	fallback_name := "",
	allocator := context.allocator,
	preview := false,
) -> (bake: Material_Graph_Bake) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil {
		bake.message = strings.clone("Could not allocate the material graph evaluator.", allocator)
		return
	}
	defer virtual.arena_destroy(&arena)
	scratch := virtual.arena_allocator(&arena)

	graph: mg_bake_graph
	if parse_err := mg_bake_parse(text, scratch, &graph, preview); len(parse_err) > 0 {
		bake.message = strings.clone(parse_err, allocator)
		return
	}
	ctx := mg_bake_ctx{graph = &graph, scratch = scratch, preview = preview}

	output: ^mg_bake_node
	for &node in graph.nodes {
		if strings.equal_fold(node.type_name, MATERIAL_GRAPH_OUTPUT_TYPE) ||
		   (preview && strings.equal_fold(node.type_name, TERRAIN_MATERIAL_GRAPH_OUTPUT_TYPE)) {
			output = &node
			break
		}
	}
	if output == nil {
		message := "The graph has no PBR Material Output node."
		if preview do message = "The graph has no Material Output node."
		bake.message = strings.clone(message, allocator)
		return
	}
	attributes := mg_bake_attribute_source(&graph, output)

	source, build_err := mg_bake_build_source(&ctx, output, attributes, allocator)
	if len(build_err) > 0 {
		bake.message = strings.clone(build_err, allocator)
		return
	}

	material_name := ""
	if value, ok := graph.metadata["material"]; ok do material_name = strings.trim_space(value)
	if len(material_name) == 0 do material_name = strings.trim_space(fallback_name)
	if len(material_name) == 0 {
		mg_bake_release_source(&source, allocator)
		bake.message = strings.clone(
			"The graph has no material name. Save it from the Material Graph tool so it gets a material metadata name.",
			allocator,
		)
		return
	}
	source.name = strings.clone(material_name, allocator)

	coverage_text, has_coverage := graph.metadata["alpha_to_coverage"]
	if has_coverage {
		coverage_text = strings.trim_space(coverage_text)
		source.alpha_to_coverage = coverage_text == "1" ||
			strings.equal_fold(coverage_text, "true")
	}

	bake.ok = true
	bake.source = source
	return
}
