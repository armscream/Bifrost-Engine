// Engine/src/Modules/BF_Graph/parse.odin
//
// Reader for the CalcUI `.bgraph` text format (`graph version=1 ...`). Only the
// runtime-relevant rows are kept: nodes, ports, config entries and wires. Type,
// kind, typecolour, meta and region rows belong to the editor and are ignored.

package BF_Graph

import "core:os"
import "core:strconv"
import "core:strings"

GRAPH_FORMAT_VERSION :: 1

@(private)
line_attr :: struct {
	key, value: string,
}

@(private)
parsed_line :: struct {
	kind:  string,
	attrs: [dynamic]line_attr,
}

@(private)
port_ref :: struct {
	node: u32,
	port: u32,
}

@(private)
line_destroy :: proc(line: ^parsed_line) {
	for &attr in line.attrs {
		if len(attr.key) > 0 {delete(attr.key)}
		if len(attr.value) > 0 {delete(attr.value)}
	}
	delete(line.attrs)
	line^ = {}
}

@(private)
line_get :: proc(line: ^parsed_line, key: string) -> (string, bool) {
	for attr in line.attrs {
		if attr.key == key {return attr.value, true}
	}
	return "", false
}

@(private)
line_int :: proc(line: ^parsed_line, key: string) -> (int, bool) {
	text, found := line_get(line, key)
	if !found {return 0, false}
	return strconv.parse_int(text)
}

@(private)
line_float :: proc(line: ^parsed_line, key: string) -> (f32, bool) {
	text, found := line_get(line, key)
	if !found {return 0, false}
	return strconv.parse_f32(text)
}

@(private)
line_bool :: proc(line: ^parsed_line, key: string) -> (bool, bool) {
	text, found := line_get(line, key)
	if !found {return false, false}
	return parse_bool(text)
}

@(private)
parse_bool :: proc(text: string) -> (bool, bool) {
	switch text {
	case "1", "true", "True":   return true, true
	case "0", "false", "False": return false, true
	}
	return false, false
}

@(private)
parse_floats :: proc(text: string, out: []f32) -> int {
	count := 0
	start := 0
	for i := 0; i <= len(text); i += 1 {
		if i < len(text) && text[i] != ',' {continue}
		part := strings.trim_space(text[start:i])
		if part != "" {
			value, ok := strconv.parse_f32(part)
			if !ok {return -1}
			if count < len(out) {out[count] = value}
			count += 1
		}
		start = i + 1
	}
	return count
}

@(private)
parse_value :: proc(kind_name, raw: string) -> (Graph_Value, bool) {
	switch kind_name {
	case "Bool":
		if value, ok := parse_bool(raw); ok {return Graph_Value(value), true}
	case "Int":
		if value, ok := strconv.parse_int(raw); ok {return Graph_Value(i32(value)), true}
	case "Float":
		if value, ok := strconv.parse_f32(raw); ok {return Graph_Value(value), true}
	case "Vec2":
		values: [2]f32
		if parse_floats(raw, values[:]) == 2 {return Graph_Value(Vec2{values[0], values[1]}), true}
	case "Vec3":
		values: [3]f32
		if parse_floats(raw, values[:]) == 3 {
			return Graph_Value(Vec3{values[0], values[1], values[2]}), true
		}
	case "String":
		return Graph_Value(strings.clone(raw)), true
	}
	return nil, false
}

@(private)
parse_quoted :: proc(text: string, start: int) -> (value: string, next: int, ok: bool) {
	builder: strings.Builder
	if _, err := strings.builder_init_len_cap(&builder, 0, 32, context.allocator); err != nil {
		return "", start, false
	}
	i := start
	for i < len(text) {
		c := text[i]
		if c == '"' {
			value = strings.clone(strings.to_string(builder))
			strings.builder_destroy(&builder)
			return value, i + 1, true
		}
		if c == '\\' && i + 1 < len(text) {
			i += 1
			switch text[i] {
			case 'n':  strings.write_byte(&builder, '\n')
			case 't':  strings.write_byte(&builder, '\t')
			case 'r':  strings.write_byte(&builder, '\r')
			case '"':  strings.write_byte(&builder, '"')
			case '\\': strings.write_byte(&builder, '\\')
			case:      strings.write_byte(&builder, text[i])
			}
			i += 1
			continue
		}
		strings.write_byte(&builder, c)
		i += 1
	}
	strings.builder_destroy(&builder)
	return "", start, false
}

@(private)
line_parse :: proc(line: string) -> (parsed_line, bool) {
	parsed: parsed_line
	i := 0
	for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {i += 1}
	start := i
	for i < len(line) && !(line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {i += 1}
	parsed.kind = line[start:i]
	if parsed.kind == "" {return parsed, false}
	for i < len(line) {
		for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {i += 1}
		if i >= len(line) {break}
		key_start := i
		for i < len(line) && line[i] != '=' && !(line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {
			i += 1
		}
		key := line[key_start:i]
		for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {i += 1}
		if i >= len(line) || line[i] != '=' {
			line_destroy(&parsed)
			return parsed, false
		}
		i += 1
		for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {i += 1}
		if i < len(line) && line[i] == '"' {
			value, next, ok := parse_quoted(line, i + 1)
			if !ok {
				line_destroy(&parsed)
				return parsed, false
			}
			append(&parsed.attrs, line_attr{key = strings.clone(key), value = value})
			i = next
		} else {
			value_start := i
			for i < len(line) && !(line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {i += 1}
			append(&parsed.attrs, line_attr{
				key   = strings.clone(key),
				value = strings.clone(line[value_start:i]),
			})
		}
	}
	return parsed, true
}

@(private)
parse_direction :: proc(text: string) -> Graph_Port_Direction {
	switch text {
	case "Output": return .Output
	case "Both":   return .Both
	}
	return .Input
}

@(private)
Graph_Parse :: proc(graph: ^Graph, text: string) -> bool {
	if graph == nil {return false}
	lines := strings.split_lines(text)
	defer delete(lines)

	have_graph := false
	version := 0
	node_ids := make(map[u32]Graph_Node_ID)
	defer delete(node_ids)
	port_ids := make(map[port_ref]Graph_Port_ID)
	defer delete(port_ids)

	for line, number in lines {
		trimmed := strings.trim_space(line)
		if trimmed == "" || trimmed[0] == '#' {continue}
		parsed, ok := line_parse(trimmed)
		if !ok {
			return false
		}
		switch parsed.kind {
		case "graph":
			value, has_version := line_int(&parsed, "version")
			if !has_version {
				line_destroy(&parsed)
				return false
			}
			version = value
			have_graph = true
			if kind_name, has_kind := line_get(&parsed, "kind"); has_kind {
				if len(graph.kind_name) > 0 {delete(graph.kind_name)}
				graph.kind_name = strings.clone(kind_name)
			}
		case "meta":
			key, has_key := line_get(&parsed, "key")
			value, has_value := line_get(&parsed, "value")
			if has_key && has_value {
				Graph_Set_Metadata(graph, key, value)
			}
		case "node":
			local, has_id := line_int(&parsed, "id")
			if !has_id || local <= 0 {
				line_destroy(&parsed)
				return false
			}
			type_name, _ := line_get(&parsed, "type")
			title, _ := line_get(&parsed, "title")
			node_id := Graph_Add_Node(graph, type_name, title)
			node := Graph_Node_Of(graph, node_id)
			if node == nil {
				line_destroy(&parsed)
				return false
			}
			if kind_text, has_kind := line_get(&parsed, "kind"); has_kind {
				switch kind_text {
				case "reroute":    node.kind = .Reroute_Dot
				case "conversion": node.kind = .Reroute_Convert
				}
			}
			if input_type, has := line_get(&parsed, "input_type"); has {
				node.reroute_input_type = strings.clone(input_type)
			}
			if output_type, has := line_get(&parsed, "output_type"); has {
				node.reroute_output_type = strings.clone(output_type)
			}
			node_ids[u32(local)] = node_id
		}
		line_destroy(&parsed)
		_ = number
	}
	if !have_graph || version != GRAPH_FORMAT_VERSION {return false}

	for line in lines {
		trimmed := strings.trim_space(line)
		if trimmed == "" || trimmed[0] == '#' {continue}
		parsed, ok := line_parse(trimmed)
		if !ok {continue}
		if parsed.kind == "port" {
			node_local, has_node := line_int(&parsed, "node")
			port_local, has_port := line_int(&parsed, "id")
			if has_node && has_port && node_local > 0 && port_local > 0 {
				if node_id, found := node_ids[u32(node_local)]; found {
					if node := Graph_Node_Of(graph, node_id); node != nil {
						name, _ := line_get(&parsed, "name")
						type_name, _ := line_get(&parsed, "type")
						desc := Graph_Port_Desc{
							name      = name,
							direction = parse_direction(line_get_or(&parsed, "direction", "Input")),
							port_kind = line_get_or(&parsed, "port_kind", "data") == "exec" ? Graph_Port_Kind.Exec : Graph_Port_Kind.Data,
							type      = type_name,
						}
						if default_kind, has_kind := line_get(&parsed, "default_kind"); has_kind {
							if raw, has_value := line_get(&parsed, "default"); has_value {
								if value, value_ok := parse_value(default_kind, raw); value_ok {
									desc.default_value = value
								}
							}
						}
						port_id := Graph_Add_Port(node, desc)
						Graph_Value_Free(desc.default_value)
						port_ids[port_ref{u32(node_local), u32(port_local)}] = port_id
					}
				}
			}
		}
		line_destroy(&parsed)
	}

	for line in lines {
		trimmed := strings.trim_space(line)
		if trimmed == "" || trimmed[0] == '#' {continue}
		parsed, ok := line_parse(trimmed)
		if !ok {continue}
		if parsed.kind == "config" {
			node_local, has_node := line_int(&parsed, "node")
			key, has_key := line_get(&parsed, "key")
			kind_name, has_kind := line_get(&parsed, "kind")
			raw, has_value := line_get(&parsed, "value")
			if has_node && has_key && has_kind && has_value {
				if node_id, found := node_ids[u32(node_local)]; found {
					if value, value_ok := parse_value(kind_name, raw); value_ok {
						Graph_Set_Config_Value(graph, node_id, key, value)
						if node := Graph_Node_Of(graph, node_id); node != nil {
							read_only, _ := line_bool(&parsed, "read_only")
							for &entry in node.config {
								if entry.key == key {entry.read_only = read_only}
							}
						}
						Graph_Value_Free(value)
					}
				}
			}
		}
		line_destroy(&parsed)
	}

	for line in lines {
		trimmed := strings.trim_space(line)
		if trimmed == "" || trimmed[0] == '#' {continue}
		parsed, ok := line_parse(trimmed)
		if !ok {continue}
		if parsed.kind == "wire" {
			from_node_local, has_from_node := line_int(&parsed, "from_node")
			from_port_local, has_from_port := line_int(&parsed, "from_port")
			to_node_local, has_to_node := line_int(&parsed, "to_node")
			to_port_local, has_to_port := line_int(&parsed, "to_port")
			if has_from_node && has_from_port && has_to_node && has_to_port {
				from_node, found_from_node := node_ids[u32(from_node_local)]
				to_node, found_to_node := node_ids[u32(to_node_local)]
				from_port, found_from_port := port_ids[port_ref{u32(from_node_local), u32(from_port_local)}]
				to_port, found_to_port := port_ids[port_ref{u32(to_node_local), u32(to_port_local)}]
				if found_from_node && found_to_node && found_from_port && found_to_port {
					_ = Graph_Connect(graph, from_node, from_port, to_node, to_port)
				}
			}
		}
		line_destroy(&parsed)
	}

	return true
}

@(private)
line_get_or :: proc(line: ^parsed_line, key, fallback: string) -> string {
	value, found := line_get(line, key)
	if !found {return fallback}
	return value
}

Graph_Parse_Text :: proc(graph: ^Graph, text: string) -> bool {
	return Graph_Parse(graph, text)
}

Graph_Load_File :: proc(graph: ^Graph, path: string) -> bool {
	if graph == nil || path == "" {return false}
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {return false}
	defer delete(data)
	return Graph_Parse(graph, string(data))
}
