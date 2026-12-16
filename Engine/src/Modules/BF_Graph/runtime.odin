// Engine/src/Modules/BF_Graph/runtime.odin
//
// Script VM: instance storage, entry dispatch (Begin Play/Tick/Event/Interact/
// Run Once), persistent variables and node state, step budget, data-cycle and
// execution-depth guards, and a result + trace shape for the editor overlay.

package BF_Graph

import "core:fmt"
import "core:log"
import "core:mem"
import "core:mem/virtual"
import "core:strings"

DEFAULT_STEP_BUDGET :: 10000
MAX_EXEC_DEPTH :: 256
DEFAULT_TRACE_LIMIT :: 1024

Host_Interface :: struct {
	user:                   rawptr,
	log:                    proc(user: rawptr, text: string),
	get_transform:          proc(user: rawptr, target: string, position, rotation, scale: ^Vec3) -> bool,
	set_transform:          proc(user: rawptr, target: string, position, rotation, scale: Vec3) -> bool,
	spawn_entity:           proc(user: rawptr, asset: string, position, rotation: Vec3) -> i32,
	destroy_entity:         proc(user: rawptr, entity: i32) -> bool,
	set_material_parameter: proc(user: rawptr, target, parameter: string, value: f32) -> bool,
}

Runtime_Error_Kind :: enum {
	None,
	Invalid_Graph,
	Unknown_Node_Type,
	Data_Cycle,
	Step_Budget_Exceeded,
	Missing_Value,
	Type_Mismatch,
	Depth_Exceeded,
}

Runtime_Error :: struct {
	kind:      Runtime_Error_Kind,
	node:      Graph_Node_ID,
	port:      Graph_Port_ID,
	message:   string,
	node_type: string,
}

Node_State :: struct {
	fired:   bool,
	counter: int,
	index:   i32,
	gates:   u32,
}

Variable :: struct {
	name:  string,
	value: Graph_Value,
}

Node_Output :: struct {
	node:  Graph_Node_ID,
	value: Graph_Value,
}

Trace_Entry :: struct {
	node:      Graph_Node_ID,
	node_type: string,
	step:      int,
}

Run_Result :: struct {
	ok:      bool,
	steps:   int,
	errors:  [dynamic]Runtime_Error,
	prints:  [dynamic]string,
	outputs: [dynamic]Node_Output,
	trace:   [dynamic]Trace_Entry,
}

Runtime :: struct {
	graph:        ^Graph,
	catalog:      ^Catalog,
	step_budget:  int,
	trace_limit:  int,
	log_prints:   bool,
	host:         Host_Interface,
	states:       [dynamic]Node_State,
	variables:    [dynamic]Variable,
	last_result:  Run_Result,
	last_revision: u64,
	has_result:   bool,
}

Run_Mode :: enum {
	All,
	Begin_Play,
	Tick,
	Event,
	Interact,
}

@(private)
cache_key :: struct {
	node: Graph_Node_ID,
	port: Graph_Port_ID,
}

@(private)
cache_entry :: struct {
	key:   cache_key,
	value: Graph_Value,
}

@(private)
run_state :: struct {
	runtime:     ^Runtime,
	graph:       ^Graph,
	catalog:     ^Catalog,
	result:      ^Run_Result,
	alloc:       mem.Allocator,
	budget:      int,
	steps:       int,
	depth:       int,
	cache:       [dynamic]cache_entry,
	stack:       [dynamic]cache_key,
	aborted:     bool,
	returned:    bool,
	entry_node:  Graph_Node_ID,
	entry_delta: f32,
	entry_event: string,
}

Run_Result_Free :: proc(result: ^Run_Result) {
	if result == nil {return}
	for &err in result.errors {
		if len(err.node_type) > 0 {delete(err.node_type)}
	}
	delete(result.errors)
	for text in result.prints {
		if len(text) > 0 {delete(text)}
	}
	delete(result.prints)
	for &output in result.outputs {
		Graph_Value_Free(output.value)
	}
	delete(result.outputs)
	for &entry in result.trace {
		if len(entry.node_type) > 0 {delete(entry.node_type)}
	}
	delete(result.trace)
	result^ = {}
}

Run_Result_Error_Count :: proc(result: ^Run_Result) -> int {
	if result == nil {return 0}
	return len(result.errors)
}

Run_Result_Print_Count :: proc(result: ^Run_Result) -> int {
	if result == nil {return 0}
	return len(result.prints)
}

Run_Result_Print :: proc(result: ^Run_Result, index: int) -> string {
	if result == nil || index < 0 || index >= len(result.prints) {return ""}
	return result.prints[index]
}

Run_Result_Output_Count :: proc(result: ^Run_Result) -> int {
	if result == nil {return 0}
	return len(result.outputs)
}

Run_Result_Output :: proc(result: ^Run_Result, index: int) -> Node_Output {
	if result == nil || index < 0 || index >= len(result.outputs) {return {}}
	return result.outputs[index]
}

Runtime_Init :: proc(graph: ^Graph) -> Runtime {
	return Runtime_Init_With_Catalog(graph, Graph_Catalog())
}

Runtime_Init_With_Catalog :: proc(graph: ^Graph, catalog: ^Catalog) -> Runtime {
	cat := catalog
	if cat == nil {cat = Graph_Catalog()}
	return Runtime{
		graph       = graph,
		catalog     = cat,
		step_budget = DEFAULT_STEP_BUDGET,
		trace_limit = DEFAULT_TRACE_LIMIT,
		log_prints  = true,
	}
}

Runtime_Free :: proc(runtime: ^Runtime) {
	if runtime == nil {return}
	Runtime_Reset(runtime)
	delete(runtime.states)
	delete(runtime.variables)
	Run_Result_Free(&runtime.last_result)
	runtime^ = {}
}

Runtime_Reset :: proc(runtime: ^Runtime) {
	if runtime == nil {return}
	clear(&runtime.states)
	for &variable in runtime.variables {
		if len(variable.name) > 0 {delete(variable.name)}
		Graph_Value_Free(variable.value)
	}
	clear(&runtime.variables)
	Run_Result_Free(&runtime.last_result)
	runtime.has_result = false
	runtime.last_revision = 0
}

Runtime_Set_Step_Budget :: proc(runtime: ^Runtime, budget: int) {
	if runtime == nil {return}
	runtime.step_budget = budget > 0 ? budget : DEFAULT_STEP_BUDGET
}

Runtime_Step_Budget :: proc(runtime: ^Runtime) -> int {
	if runtime == nil {return 0}
	return runtime.step_budget
}

Runtime_Variable_Set :: proc(runtime: ^Runtime, name: string, value: Graph_Value) {
	if runtime == nil || name == "" {return}
	for &variable in runtime.variables {
		if variable.name == name {
			Graph_Value_Free(variable.value)
			variable.value = Graph_Value_Clone(value)
			return
		}
	}
	append(&runtime.variables, Variable{name = strings.clone(name), value = Graph_Value_Clone(value)})
}

Runtime_Variable_Get :: proc(runtime: ^Runtime, name: string) -> (Graph_Value, bool) {
	if runtime == nil {return nil, false}
	for variable in runtime.variables {
		if variable.name == name {return variable.value, true}
	}
	return nil, false
}

Runtime_Variable_Count :: proc(runtime: ^Runtime) -> int {
	if runtime == nil {return 0}
	return len(runtime.variables)
}

@(private)
state_ptr :: proc(runtime: ^Runtime, node_id: Graph_Node_ID) -> ^Node_State {
	if runtime == nil {return nil}
	index := int(node_id.index) - 1
	if index < 0 {return nil}
	for len(runtime.states) <= index {append(&runtime.states, Node_State{})}
	return &runtime.states[index]
}

Runtime_Node_State :: proc(runtime: ^Runtime, node_id: Graph_Node_ID) -> (Node_State, bool) {
	state := state_ptr(runtime, node_id)
	if state == nil {return Node_State{}, false}
	return state^, true
}

@(private)
rs_add_error :: proc(
	rs: ^run_state,
	kind: Runtime_Error_Kind,
	message: string,
	node: Graph_Node_ID,
	port: Graph_Port_ID,
	node_type: string,
) {
	err := Runtime_Error{kind = kind, node = node, port = port, message = message}
	if len(node_type) > 0 {err.node_type = strings.clone(node_type)}
	append(&rs.result.errors, err)
}

@(private)
rs_step :: proc(rs: ^run_state) -> bool {
	if rs.steps >= rs.budget {
		if !rs.aborted {
			rs.aborted = true
			rs_add_error(
				rs,
				.Step_Budget_Exceeded,
				"the step budget is exceeded",
				INVALID_NODE_ID,
				INVALID_PORT_ID,
				"",
			)
		}
		return false
	}
	rs.steps += 1
	return true
}

@(private)
rs_add_trace :: proc(rs: ^run_state, node: Graph_Node_ID, node_type: string) {
	if rs.runtime == nil || rs.runtime.trace_limit <= 0 {return}
	if len(rs.result.trace) >= rs.runtime.trace_limit {return}
	append(&rs.result.trace, Trace_Entry{
		node      = node,
		node_type = strings.clone(node_type),
		step      = rs.steps,
	})
}

@(private)
cache_find :: proc(rs: ^run_state, key: cache_key) -> (Graph_Value, bool) {
	for &entry in rs.cache {
		if entry.key.node == key.node && entry.key.port == key.port {return entry.value, true}
	}
	return nil, false
}

@(private)
cache_store :: proc(rs: ^run_state, key: cache_key, value: Graph_Value) {
	for &entry in rs.cache {
		if entry.key.node == key.node && entry.key.port == key.port {
			entry.value = value_clone_alloc(value, rs.alloc)
			return
		}
	}
	append(&rs.cache, cache_entry{key = key, value = value_clone_alloc(value, rs.alloc)})
}

@(private)
cache_clear :: proc(rs: ^run_state) {
	resize(&rs.cache, 0)
}

@(private)
default_port_value :: proc(graph: ^Graph, node_id: Graph_Node_ID, port_id: Graph_Port_ID) -> Graph_Value {
	port := Graph_Port_Of(graph, node_id, port_id)
	if port == nil {return Graph_Value(f32(0))}
	if port.default_value != nil {return port.default_value}
	return Value_Of_Type(port.type)
}

@(private)
nth_data_input :: proc(graph: ^Graph, node_id: Graph_Node_ID, index: int) -> Graph_Port_ID {
	node := Graph_Node_Of(graph, node_id)
	if node == nil {return INVALID_PORT_ID}
	count := 0
	for port in node.ports {
		if !port.alive || port.direction != .Input || port.port_kind != .Data {continue}
		count += 1
		if count == index {return port.id}
	}
	return INVALID_PORT_ID
}

@(private)
first_data_input :: proc(graph: ^Graph, node_id: Graph_Node_ID) -> Graph_Port_ID {
	node := Graph_Node_Of(graph, node_id)
	if node == nil {return INVALID_PORT_ID}
	for port in node.ports {
		if !port.alive || port.port_kind != .Data {continue}
		if port.direction == .Input || port.direction == .Both {return port.id}
	}
	return INVALID_PORT_ID
}

@(private)
rs_input_value :: proc(
	rs: ^run_state,
	node_id: Graph_Node_ID,
	port_id: Graph_Port_ID,
) -> (Graph_Value, bool) {
	port := Graph_Port_Of(rs.graph, node_id, port_id)
	if port == nil {return nil, false}
	key := cache_key{node = node_id, port = port_id}
	if value, found := cache_find(rs, key); found {return value, true}
	for wire in rs.graph.wires {
		if !wire.alive {continue}
		if wire.to_node != node_id || wire.to_port != port_id {continue}
		source, found := resolve_value(rs, wire.from_node, wire.from_port)
		if !found {return nil, false}
		if port.type == "" {
			cache_store(rs, key, source)
			return source, true
		}
		converted, ok := Convert_Value(source, port.type)
		if !ok {
			rs_add_error(
				rs,
				.Type_Mismatch,
				"the value cannot be converted to the port type",
				node_id,
				port_id,
				Graph_Node_Of(rs.graph, node_id) != nil ? Graph_Node_Of(rs.graph, node_id).type_name : "",
			)
			return nil, false
		}
		cache_store(rs, key, converted)
		return converted, true
	}
	value := default_port_value(rs.graph, node_id, port_id)
	cache_store(rs, key, value)
	return value, true
}

@(private)
rs_input_by_name :: proc(rs: ^run_state, node_id: Graph_Node_ID, name: string) -> (Graph_Value, bool) {
	node := Graph_Node_Of(rs.graph, node_id)
	if node == nil {return nil, false}
	for port in node.ports {
		if !port.alive || port.direction != .Input || port.port_kind != .Data {continue}
		if port.name != name {continue}
		return rs_input_value(rs, node_id, port.id)
	}
	return nil, false
}

@(private)
eval_input_value :: proc(ctx: ^Eval_Context, port: Graph_Port_ID) -> (Graph_Value, bool) {
	rs := cast(^run_state)ctx.state
	if rs == nil {return nil, false}
	return rs_input_value(rs, ctx.node, port)
}

@(private)
eval_config_value :: proc(ctx: ^Eval_Context, key: string) -> (Graph_Value, bool) {
	if ctx == nil {return nil, false}
	return Graph_Get_Config_Value(ctx.graph, ctx.node, key)
}

@(private)
resolve_value :: proc(
	rs: ^run_state,
	node_id: Graph_Node_ID,
	port_id: Graph_Port_ID,
) -> (Graph_Value, bool) {
	if rs.aborted {return nil, false}
	key := cache_key{node = node_id, port = port_id}
	if value, found := cache_find(rs, key); found {return value, true}
	for entry in rs.stack {
		if entry.node == key.node && entry.port == key.port {
			rs_add_error(
				rs,
				.Data_Cycle,
				"the data flow contains a cycle",
				node_id,
				port_id,
				Graph_Node_Of(rs.graph, node_id) != nil ? Graph_Node_Of(rs.graph, node_id).type_name : "",
			)
			return nil, false
		}
	}
	if !rs_step(rs) {return nil, false}
	append(&rs.stack, key)
	value, found := resolve_value_inner(rs, node_id, port_id)
	resize(&rs.stack, len(rs.stack) - 1)
	if !found {return nil, false}
	cache_store(rs, key, value)
	return value, true
}

@(private)
resolve_value_inner :: proc(
	rs: ^run_state,
	node_id: Graph_Node_ID,
	port_id: Graph_Port_ID,
) -> (Graph_Value, bool) {
	node := Graph_Node_Of(rs.graph, node_id)
	port := Graph_Port_Of(rs.graph, node_id, port_id)
	if node == nil || port == nil {
		rs_add_error(rs, .Invalid_Graph, "the node or the port does not exist", node_id, port_id, "")
		return nil, false
	}
	if node.kind != .Normal {
		input_id := first_data_input(rs.graph, node_id)
		if input_id == INVALID_PORT_ID {return default_port_value(rs.graph, node_id, port_id), true}
		value, found := rs_input_value(rs, node_id, input_id)
		if !found {return nil, false}
		if node.kind == .Reroute_Convert {
			target := node.reroute_output_type
			if target == "" {target = port.type}
			converted, ok := Convert_Value(value, target)
			if !ok {
				rs_add_error(
					rs,
					.Type_Mismatch,
					"the value cannot be converted to the output type",
					node_id,
					port_id,
					node.type_name,
				)
				return default_port_value(rs.graph, node_id, port_id), true
			}
			return converted, true
		}
		return value, true
	}
	def := Catalog_Find(rs.catalog, node.type_name)
	if def == nil {
		rs_add_error(
			rs,
			.Unknown_Node_Type,
			"the node type is not registered",
			node_id,
			port_id,
			node.type_name,
		)
		return default_port_value(rs.graph, node_id, port_id), true
	}
	if def.flow == .Pass_Through {
		input_id := first_data_input(rs.graph, node_id)
		if input_id != INVALID_PORT_ID {
			if value, found := rs_input_value(rs, node_id, input_id); found {return value, true}
		}
		return default_port_value(rs.graph, node_id, port_id), true
	}
	if def.evaluate != nil {
		ctx: Eval_Context
		ctx.graph = rs.graph
		ctx.node = node_id
		ctx.def = def
		ctx.state = rawptr(rs)
		ctx.input_value = eval_input_value
		ctx.config_value = eval_config_value
		value, ok := def.evaluate(&ctx, port_id)
		if !ok {
			rs_add_error(
				rs,
				.Missing_Value,
				"the node did not produce a value",
				node_id,
				port_id,
				node.type_name,
			)
			return default_port_value(rs.graph, node_id, port_id), true
		}
		return value, true
	}
	return default_port_value(rs.graph, node_id, port_id), true
}

@(private)
exec_follow :: proc(rs: ^run_state, node_id: Graph_Node_ID, port_id: Graph_Port_ID) {
	for wire in rs.graph.wires {
		if !wire.alive {continue}
		if wire.from_node != node_id || wire.from_port != port_id {continue}
		exec_node(rs, wire.to_node, wire.to_port)
		if rs.aborted || rs.returned {return}
	}
}

@(private)
exec_follow_all :: proc(rs: ^run_state, node: ^Graph_Node) {
	if node == nil {return}
	for port in node.ports {
		if !port.alive || port.direction != .Output || port.port_kind != .Exec {continue}
		exec_follow(rs, node.id, port.id)
		if rs.aborted || rs.returned {return}
	}
}

@(private)
format_value :: proc(value: Graph_Value) -> (text: string, owned: bool) {
	#partial switch v in value {
	case string: return v, false
	case bool:   return v ? "true" : "false", false
	case i32:    return fmt.aprintf("%d", v), true
	case f32:    return fmt.aprintf("%g", v), true
	case Vec2:   return fmt.aprintf("(%g, %g)", v.x, v.y), true
	case Vec3:   return fmt.aprintf("(%g, %g, %g)", v.x, v.y, v.z), true
	}
	return "", false
}

@(private)
rs_add_print :: proc(rs: ^run_state, text: string) {
	append(&rs.result.prints, strings.clone(text))
	if rs.runtime != nil && rs.runtime.log_prints {
		log.info("%s", text)
	}
}

@(private)
store_output_value :: proc(rs: ^run_state, node_id: Graph_Node_ID, name: string, value: Graph_Value) {
	port_id := Graph_Find_Port(rs.graph, node_id, name, .Output)
	if port_id == INVALID_PORT_ID {return}
	cache_store(rs, cache_key{node = node_id, port = port_id}, value)
}

@(private)
graph_input_vec3 :: proc(rs: ^run_state, node_id: Graph_Node_ID, name: string) -> Vec3 {
	value, found := rs_input_by_name(rs, node_id, name)
	if !found {return Vec3{}}
	vec, _ := Value_As_Vec3(value)
	return vec
}

@(private)
graph_input_float :: proc(rs: ^run_state, node_id: Graph_Node_ID, name: string) -> f32 {
	value, found := rs_input_by_name(rs, node_id, name)
	if !found {return 0}
	number, _ := Value_As_Float(value)
	return number
}

@(private)
graph_input_int :: proc(rs: ^run_state, node_id: Graph_Node_ID, name: string) -> i32 {
	value, found := rs_input_by_name(rs, node_id, name)
	if !found {return 0}
	number, _ := Value_As_Int(value)
	return number
}

@(private)
graph_input_bool :: proc(rs: ^run_state, node_id: Graph_Node_ID, name: string) -> bool {
	value, found := rs_input_by_name(rs, node_id, name)
	if !found {return false}
	flag, _ := Value_As_Bool(value)
	return flag
}

@(private)
exec_node :: proc(rs: ^run_state, node_id: Graph_Node_ID, in_port_id: Graph_Port_ID) -> bool {
	if rs.aborted || rs.returned {return false}
	if !rs_step(rs) {return false}
	node := Graph_Node_Of(rs.graph, node_id)
	if node == nil {return false}
	def := Catalog_Find(rs.catalog, node.type_name)
	if def == nil {
		rs_add_error(
			rs,
			.Unknown_Node_Type,
			"the node type is not registered",
			node_id,
			in_port_id,
			node.type_name,
		)
		return false
	}
	rs_add_trace(rs, node_id, node.type_name)
	if rs.depth >= MAX_EXEC_DEPTH {
		rs_add_error(
			rs,
			.Depth_Exceeded,
			"the execution depth limit is reached",
			node_id,
			in_port_id,
			node.type_name,
		)
		return false
	}
	rs.depth += 1
	defer rs.depth -= 1

	switch def.flow {
	case .Pure, .Pass_Through:
		return true
	case .Entry_Begin_Play, .Entry_Tick, .Entry_Event, .Entry_Interact, .Sequence:
		exec_follow_all(rs, node)
	case .Entry_Run_Once:
		state := state_ptr(rs.runtime, node_id)
		if state == nil {break}
		if state.fired {break}
		state.fired = true
		exec_follow_all(rs, node)
	case .Branch:
		condition := graph_input_bool(rs, node_id, "Condition")
		name := condition ? "True" : "False"
		port_id := Graph_Find_Exec_Output(node, name)
		if port_id != INVALID_PORT_ID {exec_follow(rs, node_id, port_id)}
	case .Do_Once:
		state := state_ptr(rs.runtime, node_id)
		if state == nil {break}
		if state.fired {break}
		state.fired = true
		exec_follow_all(rs, node)
	case .Gate:
		if !graph_input_bool(rs, node_id, "Open") {break}
		exec_follow_all(rs, node)
	case .Flip_Flop:
		state := state_ptr(rs.runtime, node_id)
		if state == nil {break}
		state.counter += 1
		name := state.counter % 2 == 0 ? "B" : "A"
		port_id := Graph_Find_Exec_Output(node, name)
		if port_id != INVALID_PORT_ID {exec_follow(rs, node_id, port_id)}
	case .Multi_Gate:
		state := state_ptr(rs.runtime, node_id)
		gate := 0
		for port in node.ports {
			if !port.alive || port.direction != .Output || port.port_kind != .Exec {continue}
			gate += 1
			open := false
			input_id := nth_data_input(rs.graph, node_id, gate)
			if input_id != INVALID_PORT_ID {
				if value, found := rs_input_value(rs, node_id, input_id); found {
					open, _ = Value_As_Bool(value)
				}
			}
			bit := u32(1) << u32(gate - 1)
			if open && state != nil {state.gates |= bit}
			if state != nil && state.gates & bit != 0 {exec_follow(rs, node_id, port.id)}
			if rs.aborted || rs.returned {break}
		}
	case .For_Loop:
		start := graph_input_int(rs, node_id, "Start")
		end := graph_input_int(rs, node_id, "End")
		state := state_ptr(rs.runtime, node_id)
		body := Graph_Find_Exec_Output(node, "Body")
		completed := Graph_Find_Exec_Output(node, "Completed")
		index := start
		for index < end {
			if rs.aborted || rs.returned {break}
			if !rs_step(rs) {break}
			if state != nil {state.index = index}
			cache_clear(rs)
			if body != INVALID_PORT_ID {exec_follow(rs, node_id, body)}
			if rs.aborted || rs.returned {break}
			index += 1
		}
		if !rs.aborted && !rs.returned && completed != INVALID_PORT_ID {
			exec_follow(rs, node_id, completed)
		}
	case .While_Loop:
		body := Graph_Find_Exec_Output(node, "Body")
		completed := Graph_Find_Exec_Output(node, "Completed")
		for {
			if rs.aborted || rs.returned {break}
			if !rs_step(rs) {break}
			if !graph_input_bool(rs, node_id, "Condition") {break}
			cache_clear(rs)
			if body != INVALID_PORT_ID {exec_follow(rs, node_id, body)}
		}
		if !rs.aborted && !rs.returned && completed != INVALID_PORT_ID {
			exec_follow(rs, node_id, completed)
		}
	case .Return:
		rs.returned = true
	case .Set_Variable:
		name := Graph_Get_Config_Text(rs.graph, node_id, "name")
		if value, found := rs_input_by_name(rs, node_id, "Value"); found {
			Runtime_Variable_Set(rs.runtime, name, value)
			cache_clear(rs)
		}
		exec_follow_all(rs, node)
	case .Output:
		if value, found := rs_input_by_name(rs, node_id, "Value"); found {
			Graph_Set_Config_Value(rs.graph, node_id, "result", value)
			append(&rs.result.outputs, Node_Output{node = node_id, value = Graph_Value_Clone(value)})
		}
		exec_follow_all(rs, node)
	case .Host_Log:
		text := ""
		owned := false
		if value, found := rs_input_by_name(rs, node_id, "Value"); found {
			text, owned = format_value(value)
		}
		rs_add_print(rs, text)
		if rs.runtime != nil && rs.runtime.host.log != nil {
			rs.runtime.host.log(rs.runtime.host.user, text)
		}
		if owned {delete(text)}
		exec_follow_all(rs, node)
	case .Host_Get_Transform:
		target := Graph_Get_Config_Text(rs.graph, node_id, "Target")
		position: Vec3
		rotation: Vec3
		scale := Vec3{1, 1, 1}
		if rs.runtime != nil && rs.runtime.host.get_transform != nil {
			if !rs.runtime.host.get_transform(rs.runtime.host.user, target, &position, &rotation, &scale) {
				position = {}
				rotation = {}
				scale = {1, 1, 1}
			}
		}
		store_output_value(rs, node_id, "Position", Graph_Value(position))
		store_output_value(rs, node_id, "Rotation", Graph_Value(rotation))
		store_output_value(rs, node_id, "Scale", Graph_Value(scale))
		exec_follow_all(rs, node)
	case .Host_Set_Transform:
		target := Graph_Get_Config_Text(rs.graph, node_id, "Target")
		position := graph_input_vec3(rs, node_id, "Position")
		rotation := graph_input_vec3(rs, node_id, "Rotation")
		scale := graph_input_vec3(rs, node_id, "Scale")
		if rs.runtime != nil && rs.runtime.host.set_transform != nil {
			_ = rs.runtime.host.set_transform(rs.runtime.host.user, target, position, rotation, scale)
		}
		exec_follow_all(rs, node)
	case .Host_Spawn_Entity:
		asset := Graph_Get_Config_Text(rs.graph, node_id, "Asset")
		position := graph_input_vec3(rs, node_id, "Position")
		rotation := graph_input_vec3(rs, node_id, "Rotation")
		entity: i32 = 0
		if rs.runtime != nil && rs.runtime.host.spawn_entity != nil {
			entity = rs.runtime.host.spawn_entity(rs.runtime.host.user, asset, position, rotation)
		}
		store_output_value(rs, node_id, "Entity", Graph_Value(entity))
		exec_follow_all(rs, node)
	case .Host_Destroy_Entity:
		entity := graph_input_int(rs, node_id, "Entity")
		if rs.runtime != nil && rs.runtime.host.destroy_entity != nil {
			_ = rs.runtime.host.destroy_entity(rs.runtime.host.user, entity)
		}
		exec_follow_all(rs, node)
	case .Host_Set_Material_Parameter:
		target := Graph_Get_Config_Text(rs.graph, node_id, "Target")
		parameter := Graph_Get_Config_Text(rs.graph, node_id, "Parameter")
		value := graph_input_float(rs, node_id, "Value")
		if rs.runtime != nil && rs.runtime.host.set_material_parameter != nil {
			_ = rs.runtime.host.set_material_parameter(rs.runtime.host.user, target, parameter, value)
		}
		exec_follow_all(rs, node)
	}
	return !rs.aborted && !rs.returned
}

@(private)
is_entry_flow :: proc(flow: Flow_Kind) -> bool {
	#partial switch flow {
	case .Entry_Begin_Play, .Entry_Tick, .Entry_Event, .Entry_Interact, .Entry_Run_Once:
		return true
	}
	return false
}

@(private)
entry_matches :: proc(
	graph: ^Graph,
	node: ^Graph_Node,
	def: ^Node_Def,
	mode: Run_Mode,
	event_name: string,
) -> bool {
	switch mode {
	case .All:
		return is_entry_flow(def.flow)
	case .Begin_Play:
		return def.flow == .Entry_Begin_Play || def.flow == .Entry_Run_Once
	case .Tick:
		return def.flow == .Entry_Tick
	case .Interact:
		return def.flow == .Entry_Interact
	case .Event:
		if def.flow != .Entry_Event {return false}
		configured := Graph_Get_Config_Text(graph, node.id, "event")
		return configured == "" || configured == event_name
	}
	return false
}

@(private)
runtime_run_internal :: proc(
	runtime: ^Runtime,
	mode: Run_Mode,
	delta_seconds: f32,
	event_name: string,
) -> Run_Result {
	result: Run_Result
	result.ok = true
	if runtime == nil || runtime.graph == nil {
		result.ok = false
		append(&result.errors, Runtime_Error{kind = .Invalid_Graph, message = "the runtime has no graph"})
		return result
	}
	if runtime.catalog == nil {runtime.catalog = Graph_Catalog()}

	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil {
		result.ok = false
		append(&result.errors, Runtime_Error{kind = .Invalid_Graph, message = "the run scratch arena failed"})
		return result
	}
	defer virtual.arena_destroy(&arena)
	scratch := virtual.arena_allocator(&arena)

	rs: run_state
	rs.runtime = runtime
	rs.graph = runtime.graph
	rs.catalog = runtime.catalog
	rs.result = &result
	rs.alloc = scratch
	rs.budget = runtime.step_budget
	if rs.budget <= 0 {rs.budget = DEFAULT_STEP_BUDGET}
	rs.cache = make([dynamic]cache_entry, 0, 16, scratch)
	rs.stack = make([dynamic]cache_key, 0, 16, scratch)

	for &node in runtime.graph.nodes {
		if !node.alive {continue}
		def := Catalog_Find(rs.catalog, node.type_name)
		if def == nil {continue}
		if !entry_matches(rs.graph, &node, def, mode, event_name) {continue}
		rs.entry_node = node.id
		rs.entry_delta = delta_seconds
		rs.entry_event = event_name
		rs.returned = false
		cache_clear(&rs)
		exec_node(&rs, node.id, INVALID_PORT_ID)
		if rs.aborted {break}
	}

	result.steps = rs.steps
	result.ok = len(result.errors) == 0
	return result
}

Runtime_Run :: proc(runtime: ^Runtime) -> Run_Result {
	return runtime_run_internal(runtime, .All, 0, "")
}

Runtime_Begin_Play :: proc(runtime: ^Runtime) -> Run_Result {
	return runtime_run_internal(runtime, .Begin_Play, 0, "")
}

Runtime_Tick :: proc(runtime: ^Runtime, delta_seconds: f32) -> Run_Result {
	return runtime_run_internal(runtime, .Tick, delta_seconds, "")
}

Runtime_Event :: proc(runtime: ^Runtime, event_name: string) -> Run_Result {
	return runtime_run_internal(runtime, .Event, 0, event_name)
}

Runtime_Interact :: proc(runtime: ^Runtime) -> Run_Result {
	return runtime_run_internal(runtime, .Interact, 0, "")
}

Runtime_Run_Auto :: proc(runtime: ^Runtime, revision: u64) -> bool {
	if runtime == nil {return false}
	if runtime.has_result && runtime.last_revision == revision {return false}
	result := Runtime_Run(runtime)
	Run_Result_Free(&runtime.last_result)
	runtime.last_result = result
	runtime.has_result = true
	runtime.last_revision = revision
	return true
}

Runtime_Last_Result :: proc(runtime: ^Runtime) -> ^Run_Result {
	if runtime == nil || !runtime.has_result {return nil}
	return &runtime.last_result
}
