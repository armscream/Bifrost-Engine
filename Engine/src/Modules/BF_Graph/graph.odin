// Engine/src/Modules/BF_Graph/graph.odin
//
// GUI-free runtime graph document. BF_Graph never imports BF_UI or CalcUI; the
// editor's CalcUI serializer writes `.bgraph` text and parse.odin reads the same
// format into this model.

package BF_Graph

import "core:mem"
import "core:strconv"
import "core:strings"

TYPE_EXEC :: "exec"
TYPE_BOOL :: "bool"
TYPE_INT :: "int"
TYPE_FLOAT :: "float"
TYPE_VEC2 :: "vec2"
TYPE_VEC3 :: "vec3"
TYPE_STRING :: "string"

Vec2 :: struct {
	x, y: f32,
}

Vec3 :: struct {
	x, y, z: f32,
}

Graph_Value_Kind :: enum {
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
	String,
}

Graph_Value :: union {
	bool,
	i32,
	f32,
	Vec2,
	Vec3,
	string,
}

Graph_Node_ID :: struct {
	index:      u32,
	generation: u32,
}

Graph_Port_ID :: struct {
	index:      u32,
	generation: u32,
}

Graph_Wire_ID :: struct {
	index:      u32,
	generation: u32,
}

INVALID_NODE_ID :: Graph_Node_ID{0, 0}
INVALID_PORT_ID :: Graph_Port_ID{0, 0}
INVALID_WIRE_ID :: Graph_Wire_ID{0, 0}

Graph_Port_Kind :: enum {
	Data,
	Exec,
}

Graph_Port_Direction :: enum {
	Input,
	Output,
	Both,
}

Graph_Node_Kind :: enum {
	Normal,
	Reroute_Dot,
	Reroute_Convert,
}

Graph_Port :: struct {
	id:            Graph_Port_ID,
	alive:         bool,
	name:          string,
	direction:     Graph_Port_Direction,
	port_kind:     Graph_Port_Kind,
	type:          string,
	default_value: Graph_Value,
}

Graph_Port_Desc :: struct {
	name:          string,
	direction:     Graph_Port_Direction,
	port_kind:     Graph_Port_Kind,
	type:          string,
	default_value: Graph_Value,
}

Graph_Config_Entry :: struct {
	key:       string,
	value:     Graph_Value,
	read_only: bool,
}

Graph_Node :: struct {
	id:                  Graph_Node_ID,
	alive:               bool,
	kind:                Graph_Node_Kind,
	type_name:           string,
	title:               string,
	ports:               [dynamic]Graph_Port,
	config:              [dynamic]Graph_Config_Entry,
	reroute_input_type:  string,
	reroute_output_type: string,
}

Graph_Wire :: struct {
	id:        Graph_Wire_ID,
	alive:     bool,
	from_node: Graph_Node_ID,
	from_port: Graph_Port_ID,
	to_node:   Graph_Node_ID,
	to_port:   Graph_Port_ID,
}

Graph :: struct {
	nodes:     [dynamic]Graph_Node,
	wires:     [dynamic]Graph_Wire,
	kind_name: string,
	// metadata carries graph-level editor rows (`meta key=... value=...`),
	// such as the skeleton binding and rig settings.
	metadata:  map[string]string,
}

Graph_Value_Clone :: proc(value: Graph_Value) -> Graph_Value {
	return value_clone_alloc(value, context.allocator)
}

value_clone_alloc :: proc(value: Graph_Value, allocator: mem.Allocator) -> Graph_Value {
	#partial switch v in value {
	case string:
		return Graph_Value(strings.clone(v, allocator))
	}
	return value
}

Graph_Value_Free :: proc(value: Graph_Value) {
	#partial switch v in value {
	case string:
		if len(v) > 0 {delete(v)}
	}
}

Graph_Value_Kind_Of :: proc(value: Graph_Value) -> Graph_Value_Kind {
	switch v in value {
	case bool: return .Bool
	case i32:  return .Int
	case f32:  return .Float
	case Vec2: return .Vec2
	case Vec3: return .Vec3
	case string: return .String
	}
	return .Bool
}

Type_Matches :: proc(type_name, expected: string) -> bool {
	if len(type_name) != len(expected) {return false}
	for i in 0 ..< len(type_name) {
		left := type_name[i]
		right := expected[i]
		if left >= 'A' && left <= 'Z' {left += 'a' - 'A'}
		if right >= 'A' && right <= 'Z' {right += 'a' - 'A'}
		if left != right {return false}
	}
	return true
}

Value_Kind_Of_Type :: proc(type_name: string) -> Graph_Value_Kind {
	if Type_Matches(type_name, "bool") || Type_Matches(type_name, "boolean") {return .Bool}
	if Type_Matches(type_name, "int") || Type_Matches(type_name, "integer") {return .Int}
	if Type_Matches(type_name, "float") || Type_Matches(type_name, "double") {return .Float}
	if Type_Matches(type_name, "vec2") || Type_Matches(type_name, "vector2") {return .Vec2}
	if Type_Matches(type_name, "vec3") || Type_Matches(type_name, "vector3") {return .Vec3}
	if Type_Matches(type_name, "string") || Type_Matches(type_name, "text") {return .String}
	return .Float
}

Value_Of_Type :: proc(type_name: string) -> Graph_Value {
	#partial switch Value_Kind_Of_Type(type_name) {
	case .Bool:   return Graph_Value(false)
	case .Int:    return Graph_Value(i32(0))
	case .Float:  return Graph_Value(f32(0))
	case .Vec2:   return Graph_Value(Vec2{})
	case .Vec3:   return Graph_Value(Vec3{})
	case .String: return Graph_Value("")
	}
	return Graph_Value(f32(0))
}

Value_As_Bool :: proc(value: Graph_Value) -> (bool, bool) {
	#partial switch v in value {
	case bool: return v, true
	case i32:  return v != 0, true
	case f32:  return v != 0, true
	}
	return false, false
}

Value_As_Int :: proc(value: Graph_Value) -> (i32, bool) {
	#partial switch v in value {
	case i32:  return v, true
	case f32:  return i32(v), true
	case bool: return v ? 1 : 0, true
	}
	return 0, false
}

Value_As_Float :: proc(value: Graph_Value) -> (f32, bool) {
	#partial switch v in value {
	case f32:  return v, true
	case i32:  return f32(v), true
	case bool: return v ? 1 : 0, true
	}
	return 0, false
}

Value_As_String :: proc(value: Graph_Value) -> (string, bool) {
	#partial switch v in value {
	case string: return v, true
	}
	return "", false
}

Value_As_Vec2 :: proc(value: Graph_Value) -> (Vec2, bool) {
	#partial switch v in value {
	case Vec2: return v, true
	case Vec3: return Vec2{v.x, v.y}, true
	case f32:  return Vec2{v, v}, true
	}
	return Vec2{}, false
}

Value_As_Vec3 :: proc(value: Graph_Value) -> (Vec3, bool) {
	#partial switch v in value {
	case Vec3: return v, true
	case Vec2: return Vec3{v.x, v.y, 0}, true
	case f32:  return Vec3{v, v, v}, true
	}
	return Vec3{}, false
}

// Value conversions mirror the blueprint catalog: string parsed into a number,
// numbers widened/narrowed, vectors flattened and broadcast.
Can_Convert :: proc(from_type, to_type: string) -> bool {
	if from_type == "" || to_type == "" {return true}
	if Type_Matches(from_type, to_type) {return true}
	from_kind := Value_Kind_Of_Type(from_type)
	to_kind := Value_Kind_Of_Type(to_type)
	if from_kind == to_kind {return true}
	#partial switch from_kind {
	case .Bool:
		#partial switch to_kind {
		case .Int, .Float: return true
		}
	case .Int:
		#partial switch to_kind {
		case .Bool, .Float: return true
		}
	case .Float:
		#partial switch to_kind {
		case .Bool, .Int, .Vec2, .Vec3: return true
		}
	case .Vec2:
		#partial switch to_kind {
		case .Vec3, .Float: return true
		}
	case .Vec3:
		#partial switch to_kind {
		case .Vec2, .Float: return true
		}
	case .String:
		#partial switch to_kind {
		case .Bool, .Int, .Float: return true
		}
	}
	return false
}

Convert_Value :: proc(value: Graph_Value, target_type: string) -> (Graph_Value, bool) {
	if target_type == "" {return value, true}
	target := Value_Kind_Of_Type(target_type)
	current := Graph_Value_Kind_Of(value)
	if current == target {return value, true}
	#partial switch v in value {
	case bool:
		#partial switch target {
		case .Int:   return Graph_Value(v ? i32(1) : i32(0)), true
		case .Float: return Graph_Value(v ? f32(1) : f32(0)), true
		}
	case i32:
		#partial switch target {
		case .Bool:  return Graph_Value(v != 0), true
		case .Float: return Graph_Value(f32(v)), true
		}
	case f32:
		#partial switch target {
		case .Bool:  return Graph_Value(v != 0), true
		case .Int:   return Graph_Value(i32(v)), true
		case .Vec2:  return Graph_Value(Vec2{v, v}), true
		case .Vec3:  return Graph_Value(Vec3{v, v, v}), true
		}
	case Vec2:
		#partial switch target {
		case .Vec3:  return Graph_Value(Vec3{v.x, v.y, 0}), true
		case .Float: return Graph_Value(v.x), true
		}
	case Vec3:
		#partial switch target {
		case .Vec2:  return Graph_Value(Vec2{v.x, v.y}), true
		case .Float: return Graph_Value(v.x), true
		}
	case string:
		#partial switch target {
		case .Bool:  return Graph_Value(len(v) > 0), true
		case .Int:
			number, ok := strconv.parse_int(v)
			if !ok {return nil, false}
			return Graph_Value(i32(number)), true
		case .Float:
			number, ok := strconv.parse_f32(v)
			if !ok {return nil, false}
			return Graph_Value(number), true
		}
	}
	return nil, false
}

Graph_Free :: proc(graph: ^Graph) {
	if graph == nil {return}
	for &node in graph.nodes {
		for &port in node.ports {
			if len(port.name) > 0 {delete(port.name)}
			if len(port.type) > 0 {delete(port.type)}
			Graph_Value_Free(port.default_value)
		}
		delete(node.ports)
		for &entry in node.config {
			if len(entry.key) > 0 {delete(entry.key)}
			Graph_Value_Free(entry.value)
		}
		delete(node.config)
		if len(node.type_name) > 0 {delete(node.type_name)}
		if len(node.title) > 0 {delete(node.title)}
		if len(node.reroute_input_type) > 0 {delete(node.reroute_input_type)}
		if len(node.reroute_output_type) > 0 {delete(node.reroute_output_type)}
	}
	delete(graph.nodes)
	delete(graph.wires)
	if len(graph.kind_name) > 0 {delete(graph.kind_name)}
	if graph.metadata != nil {
		for key, value in graph.metadata {
			if len(key) > 0 {delete(key)}
			if len(value) > 0 {delete(value)}
		}
		delete(graph.metadata)
	}
	graph^ = {}
}

Graph_Node_Of :: proc(graph: ^Graph, id: Graph_Node_ID) -> ^Graph_Node {
	if graph == nil || id.index == 0 {return nil}
	index := int(id.index) - 1
	if index < 0 || index >= len(graph.nodes) {return nil}
	node := &graph.nodes[index]
	if !node.alive || node.id != id {return nil}
	return node
}

Graph_Port_Of :: proc(graph: ^Graph, node_id: Graph_Node_ID, port_id: Graph_Port_ID) -> ^Graph_Port {
	node := Graph_Node_Of(graph, node_id)
	if node == nil || port_id.index == 0 {return nil}
	index := int(port_id.index) - 1
	if index < 0 || index >= len(node.ports) {return nil}
	port := &node.ports[index]
	if !port.alive || port.id != port_id {return nil}
	return port
}

Graph_Add_Node :: proc(graph: ^Graph, type_name: string, title := "") -> Graph_Node_ID {
	if graph == nil {return INVALID_NODE_ID}
	index := len(graph.nodes)
	append(&graph.nodes, Graph_Node{})
	node := &graph.nodes[index]
	node.id = Graph_Node_ID{u32(index + 1), 1}
	node.alive = true
	node.kind = .Normal
	node.type_name = strings.clone(type_name)
	node.title = strings.clone(len(title) > 0 ? title : type_name)
	return node.id
}

Graph_Add_Port :: proc(node: ^Graph_Node, desc: Graph_Port_Desc) -> Graph_Port_ID {
	if node == nil {return INVALID_PORT_ID}
	index := len(node.ports)
	append(&node.ports, Graph_Port{})
	port := &node.ports[index]
	port.id = Graph_Port_ID{u32(index + 1), 1}
	port.alive = true
	port.name = strings.clone(desc.name)
	port.direction = desc.direction
	port.port_kind = desc.port_kind
	port.type = strings.clone(desc.type)
	port.default_value = Graph_Value_Clone(desc.default_value)
	return port.id
}

Graph_Connect :: proc(
	graph: ^Graph,
	from_node: Graph_Node_ID,
	from_port: Graph_Port_ID,
	to_node: Graph_Node_ID,
	to_port: Graph_Port_ID,
) -> Graph_Wire_ID {
	if graph == nil {return INVALID_WIRE_ID}
	if Graph_Port_Of(graph, from_node, from_port) == nil {return INVALID_WIRE_ID}
	if Graph_Port_Of(graph, to_node, to_port) == nil {return INVALID_WIRE_ID}
	index := len(graph.wires)
	append(&graph.wires, Graph_Wire{
		id        = Graph_Wire_ID{u32(index + 1), 1},
		alive     = true,
		from_node = from_node,
		from_port = from_port,
		to_node   = to_node,
		to_port   = to_port,
	})
	return graph.wires[index].id
}

Graph_Find_Port :: proc(
	graph: ^Graph,
	node_id: Graph_Node_ID,
	name: string,
	direction: Graph_Port_Direction,
	kind := Graph_Port_Kind.Data,
) -> Graph_Port_ID {
	node := Graph_Node_Of(graph, node_id)
	if node == nil {return INVALID_PORT_ID}
	for port in node.ports {
		if !port.alive || port.name != name || port.port_kind != kind {continue}
		if port.direction == direction || port.direction == .Both {return port.id}
	}
	return INVALID_PORT_ID
}

Graph_Find_Exec_Output :: proc(node: ^Graph_Node, name: string) -> Graph_Port_ID {
	if node == nil {return INVALID_PORT_ID}
	for port in node.ports {
		if !port.alive || port.direction != .Output || port.port_kind != .Exec || port.name != name {
			continue
		}
		return port.id
	}
	return INVALID_PORT_ID
}

Graph_Get_Config_Value :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string) -> (Graph_Value, bool) {
	node := Graph_Node_Of(graph, node_id)
	if node == nil {return nil, false}
	for entry in node.config {
		if entry.key == key {return entry.value, true}
	}
	return nil, false
}

Graph_Get_Metadata :: proc(graph: ^Graph, key: string) -> (string, bool) {
	if graph == nil || graph.metadata == nil {return "", false}
	value, found := graph.metadata[key]
	return value, found
}

Graph_Set_Metadata :: proc(graph: ^Graph, key, value: string) {
	if graph == nil || key == "" {return}
	if graph.metadata == nil {graph.metadata = make(map[string]string)}
	if existing, found := graph.metadata[key]; found {
		if len(existing) > 0 {delete(existing)}
	}
	graph.metadata[strings.clone(key)] = strings.clone(value)
}

Graph_Get_Config_Text :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string) -> string {
	value, found := Graph_Get_Config_Value(graph, node_id, key)
	if !found {return ""}
	text, _ := Value_As_String(value)
	return text
}

Graph_Set_Config_Value :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string, value: Graph_Value) {
	node := Graph_Node_Of(graph, node_id)
	if node == nil {return}
	for &entry in node.config {
		if entry.key == key {
			Graph_Value_Free(entry.value)
			entry.value = Graph_Value_Clone(value)
			return
		}
	}
	append(&node.config, Graph_Config_Entry{
		key   = strings.clone(key),
		value = Graph_Value_Clone(value),
	})
}

Graph_Add_Node_From_Catalog :: proc(
	graph: ^Graph,
	catalog: ^Catalog,
	type_name: string,
) -> Graph_Node_ID {
	id := Graph_Add_Node(graph, type_name)
	def := Catalog_Find(catalog, type_name)
	if def == nil {return id}
	node := Graph_Node_Of(graph, id)
	if node == nil {return id}
	for input in def.inputs {
		Graph_Add_Port(node, Graph_Port_Desc{
			name          = input.name,
			direction     = input.direction,
			port_kind     = input.kind,
			type          = input.type,
			default_value = input.default_value,
		})
	}
	for output in def.outputs {
		Graph_Add_Port(node, Graph_Port_Desc{
			name          = output.name,
			direction     = output.direction,
			port_kind     = output.kind,
			type          = output.type,
			default_value = output.default_value,
		})
	}
	for entry in def.config {
		append(&node.config, Graph_Config_Entry{
			key       = strings.clone(entry.key),
			value     = Graph_Value_Clone(entry.value),
			read_only = entry.read_only,
		})
	}
	return id
}
