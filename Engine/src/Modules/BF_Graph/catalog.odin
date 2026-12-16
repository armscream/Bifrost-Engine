// Engine/src/Modules/BF_Graph/catalog.odin
//
// Script node catalog for the runtime VM. Registration is explicit
// (Catalog_Register_Script); there are no @(init) globals. Definitions mirror
// BF_Editor_Level/Script_Graph.odin port and config shapes so `.bgraph` files
// authored by the editor run unchanged.

package BF_Graph

import "base:runtime"
import "core:math"
import "core:sync"

Flow_Kind :: enum {
	Pure,
	Entry_Begin_Play,
	Entry_Tick,
	Entry_Event,
	Entry_Interact,
	Entry_Run_Once,
	Branch,
	Sequence,
	Do_Once,
	Gate,
	Flip_Flop,
	Multi_Gate,
	For_Loop,
	While_Loop,
	Return,
	Pass_Through,
	Set_Variable,
	Output,
	Host_Log,
	Host_Get_Transform,
	Host_Set_Transform,
	Host_Spawn_Entity,
	Host_Destroy_Entity,
	Host_Set_Material_Parameter,
}

Eval_Op :: enum {
	None,
	Input_Value,
	Variable_Input,
	Get_Variable,
	Pass_Through,
	For_Index,
	Entry_Delta,
	Entry_Event,
	Host_Default,
	Unary_Sqrt,
	Unary_Abs,
	Unary_Negate,
	Unary_Floor,
	Unary_Ceil,
	Unary_Round,
	Unary_Sign,
	Unary_Fraction,
	Unary_One_Minus,
	Unary_Saturate,
	Unary_Sin,
	Unary_Cos,
	Unary_Tan,
	Add,
	Subtract,
	Multiply,
	Divide,
	Modulo,
	Power,
	Minimum,
	Maximum,
	Atan2,
	Clamp,
	Lerp,
	And,
	Or,
	Not,
	Equal,
	Not_Equal,
	Less,
	Less_Equal,
	Greater,
	Greater_Equal,
	Select,
	Make_Vec2,
	Break_Vec2,
	Make_Vec3,
	Break_Vec3,
	Vector_Add,
	Vector_Subtract,
	Vector_Scale,
	Dot,
	Cross,
	Distance,
	Length,
	Normalize,
}

Port_Def :: struct {
	name:          string,
	type:          string,
	kind:          Graph_Port_Kind,
	direction:     Graph_Port_Direction,
	default_value: Graph_Value,
}

Config_Def :: struct {
	key:       string,
	value:     Graph_Value,
	read_only: bool,
}

Eval_Context :: struct {
	graph:         ^Graph,
	node:          Graph_Node_ID,
	def:           ^Node_Def,
	state:         rawptr,
	input_value:   proc(ctx: ^Eval_Context, port: Graph_Port_ID) -> (Graph_Value, bool),
	config_value:  proc(ctx: ^Eval_Context, key: string) -> (Graph_Value, bool),
}

Evaluate_Proc :: proc(ctx: ^Eval_Context, port: Graph_Port_ID) -> (Graph_Value, bool)

Node_Def :: struct {
	name:     string,
	flow:     Flow_Kind,
	op:       Eval_Op,
	inputs:   []Port_Def,
	outputs:  []Port_Def,
	config:   []Config_Def,
	evaluate: Evaluate_Proc,
}

Catalog :: struct {
	defs:  [dynamic]Node_Def,
	index: map[string]int,
}

Catalog_Init :: proc(catalog: ^Catalog) {
	if catalog == nil {return}
	catalog^ = {}
}

Catalog_Destroy :: proc(catalog: ^Catalog) {
	if catalog == nil {return}
	for &def in catalog.defs {
		if def.inputs != nil {delete(def.inputs)}
		if def.outputs != nil {delete(def.outputs)}
		if def.config != nil {delete(def.config)}
	}
	delete(catalog.defs)
	if catalog.index != nil {delete(catalog.index)}
	catalog^ = {}
}

Catalog_Register_Def :: proc(catalog: ^Catalog, def: Node_Def) {
	if catalog == nil || def.name == "" {return}
	if index, found := catalog.index[def.name]; found {
		catalog.defs[index] = def
		return
	}
	if catalog.index == nil {catalog.index = make(map[string]int)}
	catalog.index[def.name] = len(catalog.defs)
	append(&catalog.defs, def)
}

Catalog_Find :: proc(catalog: ^Catalog, name: string) -> ^Node_Def {
	if catalog == nil || catalog.index == nil {return nil}
	index, found := catalog.index[name]
	if !found || index < 0 || index >= len(catalog.defs) {return nil}
	return &catalog.defs[index]
}

Catalog_Def_Count :: proc(catalog: ^Catalog) -> int {
	if catalog == nil {return 0}
	return len(catalog.defs)
}

@(private)
DEFAULT_CATALOG: Catalog
@(private)
DEFAULT_CATALOG_READY: bool
@(private)
DEFAULT_CATALOG_MUTEX: sync.Mutex

// Graph_Catalog returns the shared Script catalog, registering it on first use.
// The catalog is process-lifetime data, so it lives on the heap allocator and
// does not depend on the caller's context allocator.
Graph_Catalog :: proc() -> ^Catalog {
	sync.mutex_lock(&DEFAULT_CATALOG_MUTEX)
	defer sync.mutex_unlock(&DEFAULT_CATALOG_MUTEX)
	if !DEFAULT_CATALOG_READY {
		old := context.allocator
		context.allocator = runtime.heap_allocator()
		Catalog_Init(&DEFAULT_CATALOG)
		Catalog_Register_Script(&DEFAULT_CATALOG)
		context.allocator = old
		DEFAULT_CATALOG_READY = true
	}
	return &DEFAULT_CATALOG
}

Graph_Catalog_Shutdown :: proc() {
	sync.mutex_lock(&DEFAULT_CATALOG_MUTEX)
	defer sync.mutex_unlock(&DEFAULT_CATALOG_MUTEX)
	if DEFAULT_CATALOG_READY {
		old := context.allocator
		context.allocator = runtime.heap_allocator()
		Catalog_Destroy(&DEFAULT_CATALOG)
		context.allocator = old
		DEFAULT_CATALOG_READY = false
	}
}

@(private)
din :: proc(name, type_name: string) -> Port_Def {
	return Port_Def{name = name, type = type_name, kind = .Data, direction = .Input}
}

@(private)
dout :: proc(name, type_name: string) -> Port_Def {
	return Port_Def{name = name, type = type_name, kind = .Data, direction = .Output}
}

@(private)
xin :: proc() -> Port_Def {
	return Port_Def{name = "Exec", type = TYPE_EXEC, kind = .Exec, direction = .Input}
}

@(private)
xout :: proc(name := "Exec") -> Port_Def {
	return Port_Def{name = name, type = TYPE_EXEC, kind = .Exec, direction = .Output}
}

@(private)
ports :: proc(items: ..Port_Def) -> []Port_Def {
	if len(items) == 0 {return nil}
	out := make([]Port_Def, len(items))
	copy(out, items)
	return out
}

@(private)
cfgs :: proc(items: ..Config_Def) -> []Config_Def {
	if len(items) == 0 {return nil}
	out := make([]Config_Def, len(items))
	copy(out, items)
	return out
}

@(private)
register_script_def :: proc(
	catalog: ^Catalog,
	name: string,
	flow: Flow_Kind,
	op: Eval_Op,
	inputs: []Port_Def,
	outputs: []Port_Def,
	config: []Config_Def,
	evaluate: Evaluate_Proc = nil,
) {
	Catalog_Register_Def(catalog, Node_Def{
		name     = name,
		flow     = flow,
		op       = op,
		inputs   = inputs,
		outputs  = outputs,
		config   = config,
		evaluate = evaluate,
	})
}

@(private)
UNARY_SPECS := [?]struct{ name: string, op: Eval_Op }{
	{"Square Root", .Unary_Sqrt},
	{"Absolute", .Unary_Abs},
	{"Negate", .Unary_Negate},
	{"Floor", .Unary_Floor},
	{"Ceil", .Unary_Ceil},
	{"Round", .Unary_Round},
	{"Sign", .Unary_Sign},
	{"Fraction", .Unary_Fraction},
	{"One Minus", .Unary_One_Minus},
	{"Saturate", .Unary_Saturate},
	{"Sin", .Unary_Sin},
	{"Cos", .Unary_Cos},
	{"Tan", .Unary_Tan},
}

@(private)
BINARY_SPECS := [?]struct{ name: string, op: Eval_Op }{
	{"Subtract", .Subtract},
	{"Multiply", .Multiply},
	{"Divide", .Divide},
	{"Modulo", .Modulo},
	{"Power", .Power},
	{"Minimum", .Minimum},
	{"Maximum", .Maximum},
	{"Atan2", .Atan2},
}

@(private)
TERNARY_SPECS := [?]struct{ name: string, op: Eval_Op }{
	{"Clamp", .Clamp},
	{"Lerp", .Lerp},
}

@(private)
BOOL_SPECS := [?]struct{ name: string, op: Eval_Op }{
	{"And", .And},
	{"Or", .Or},
}

@(private)
COMPARE_SPECS := [?]struct{ name: string, op: Eval_Op }{
	{"Equal", .Equal},
	{"Not Equal", .Not_Equal},
	{"Less", .Less},
	{"Less Equal", .Less_Equal},
	{"Greater", .Greater},
	{"Greater Equal", .Greater_Equal},
}

@(private)
VECTOR_BINARY_SPECS := [?]struct{ name: string, op: Eval_Op }{
	{"Vector Add", .Vector_Add},
	{"Vector Subtract", .Vector_Subtract},
}

Catalog_Register_Script :: proc(catalog: ^Catalog) {
	if catalog == nil {return}

	register_script_def(catalog, "On Begin Play", .Entry_Begin_Play, .None,
		nil, ports(xout("Exec")), nil)
	register_script_def(catalog, "On Tick", .Entry_Tick, .Entry_Delta,
		nil,
		ports(xout("Exec"), dout("Delta Seconds", TYPE_FLOAT)),
		nil, evaluate_pure)
	register_script_def(catalog, "On Event", .Entry_Event, .Entry_Event,
		nil,
		ports(xout("Exec"), dout("Event", TYPE_STRING)),
		cfgs(Config_Def{key = "event", value = Graph_Value("")}),
		evaluate_pure)
	register_script_def(catalog, "On Interact", .Entry_Interact, .None,
		nil, ports(xout("Exec")), nil)
	register_script_def(catalog, "Run Once", .Entry_Run_Once, .None,
		nil, ports(xout("Exec")), nil)

	register_script_def(catalog, "Branch", .Branch, .None,
		ports(xin(), din("Condition", TYPE_BOOL)),
		ports(xout("True"), xout("False")), nil)
	register_script_def(catalog, "Sequence", .Sequence, .None,
		ports(xin()),
		ports(xout("Exec 1"), xout("Exec 2")), nil)
	register_script_def(catalog, "Do Once", .Do_Once, .None,
		ports(xin()), ports(xout()), nil)
	register_script_def(catalog, "Gate", .Gate, .None,
		ports(xin(), din("Open", TYPE_BOOL)), ports(xout()), nil)
	register_script_def(catalog, "Flip Flop", .Flip_Flop, .None,
		ports(xin()), ports(xout("A"), xout("B")), nil)
	register_script_def(catalog, "Multi Gate", .Multi_Gate, .None,
		ports(xin(), din("Open 1", TYPE_BOOL), din("Open 2", TYPE_BOOL)),
		ports(xout("Out 1"), xout("Out 2")), nil)
	register_script_def(catalog, "For Loop", .For_Loop, .For_Index,
		ports(xin(), din("Start", TYPE_INT), din("End", TYPE_INT)),
		ports(xout("Body"), xout("Completed"), dout("Index", TYPE_INT)),
		nil, evaluate_pure)
	register_script_def(catalog, "While Loop", .While_Loop, .None,
		ports(xin(), din("Condition", TYPE_BOOL)),
		ports(xout("Body"), xout("Completed")), nil)
	register_script_def(catalog, "Return", .Return, .None,
		ports(xin()), nil, nil)
	register_script_def(catalog, "Pass Through", .Pass_Through, .Pass_Through,
		ports(din("Value", TYPE_FLOAT)),
		ports(dout("Value", TYPE_FLOAT)),
		cfgs(Config_Def{key = "type", value = Graph_Value(TYPE_FLOAT)}),
		evaluate_pure)

	register_script_def(catalog, "Set Variable", .Set_Variable, .None,
		ports(xin(), din("Value", TYPE_FLOAT)),
		ports(xout()),
		cfgs(
			Config_Def{key = "name", value = Graph_Value("value")},
			Config_Def{key = "type", value = Graph_Value(TYPE_FLOAT)},
		))
	register_script_def(catalog, "Get Variable", .Pure, .Get_Variable,
		nil, ports(dout("Value", TYPE_FLOAT)),
		cfgs(
			Config_Def{key = "name", value = Graph_Value("value")},
			Config_Def{key = "type", value = Graph_Value(TYPE_FLOAT)},
		),
		evaluate_pure)
	register_script_def(catalog, "Variable Input", .Pure, .Variable_Input,
		nil, ports(dout("Value", TYPE_FLOAT)),
		cfgs(
			Config_Def{key = "name", value = Graph_Value("value")},
			Config_Def{key = "type", value = Graph_Value(TYPE_FLOAT)},
			Config_Def{key = "value", value = Graph_Value(f32(0))},
		),
		evaluate_pure)

	register_script_def(catalog, "Float Input", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_FLOAT)),
		cfgs(Config_Def{key = "value", value = Graph_Value(f32(0))}), evaluate_pure)
	register_script_def(catalog, "Integer Input", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_INT)),
		cfgs(Config_Def{key = "value", value = Graph_Value(i32(0))}), evaluate_pure)
	register_script_def(catalog, "Boolean Input", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_BOOL)),
		cfgs(Config_Def{key = "value", value = Graph_Value(false)}), evaluate_pure)
	register_script_def(catalog, "Vector2 Input", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_VEC2)),
		cfgs(Config_Def{key = "value", value = Graph_Value(Vec2{})}), evaluate_pure)
	register_script_def(catalog, "Vector3 Input", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_VEC3)),
		cfgs(Config_Def{key = "value", value = Graph_Value(Vec3{})}), evaluate_pure)
	register_script_def(catalog, "String Input", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_STRING)),
		cfgs(Config_Def{key = "value", value = Graph_Value("")}), evaluate_pure)
	register_script_def(catalog, "Text", .Pure, .Input_Value,
		nil, ports(dout("Value", TYPE_STRING)),
		cfgs(Config_Def{key = "value", value = Graph_Value("")}), evaluate_pure)

	for spec in UNARY_SPECS {
		register_script_def(catalog, spec.name, .Pure, spec.op,
			ports(din("Value", TYPE_FLOAT)),
			ports(dout("Result", TYPE_FLOAT)),
			nil, evaluate_pure)
	}
	register_script_def(catalog, "Add", .Pure, .Add,
		ports(din("A", TYPE_FLOAT), din("B", TYPE_FLOAT)),
		ports(dout("Result", TYPE_FLOAT)),
		nil, evaluate_pure)
	for spec in BINARY_SPECS {
		register_script_def(catalog, spec.name, .Pure, spec.op,
			ports(din("A", TYPE_FLOAT), din("B", TYPE_FLOAT)),
			ports(dout("Result", TYPE_FLOAT)),
			nil, evaluate_pure)
	}
	for spec in TERNARY_SPECS {
		register_script_def(catalog, spec.name, .Pure, spec.op,
			ports(din("A", TYPE_FLOAT), din("B", TYPE_FLOAT), din("C", TYPE_FLOAT)),
			ports(dout("Result", TYPE_FLOAT)),
			nil, evaluate_pure)
	}

	for spec in BOOL_SPECS {
		register_script_def(catalog, spec.name, .Pure, spec.op,
			ports(din("A", TYPE_BOOL), din("B", TYPE_BOOL)),
			ports(dout("Result", TYPE_BOOL)),
			nil, evaluate_pure)
	}
	register_script_def(catalog, "Not", .Pure, .Not,
		ports(din("Value", TYPE_BOOL)),
		ports(dout("Result", TYPE_BOOL)),
		nil, evaluate_pure)
	for spec in COMPARE_SPECS {
		register_script_def(catalog, spec.name, .Pure, spec.op,
			ports(din("A", TYPE_FLOAT), din("B", TYPE_FLOAT)),
			ports(dout("Result", TYPE_BOOL)),
			nil, evaluate_pure)
	}
	register_script_def(catalog, "Select", .Pure, .Select,
		ports(din("Condition", TYPE_BOOL), din("True", TYPE_FLOAT), din("False", TYPE_FLOAT)),
		ports(dout("Result", TYPE_FLOAT)),
		nil, evaluate_pure)

	register_script_def(catalog, "Make Vector2", .Pure, .Make_Vec2,
		ports(din("X", TYPE_FLOAT), din("Y", TYPE_FLOAT)),
		ports(dout("Vector", TYPE_VEC2)),
		nil, evaluate_pure)
	register_script_def(catalog, "Break Vector2", .Pure, .Break_Vec2,
		ports(din("Vector", TYPE_VEC2)),
		ports(dout("X", TYPE_FLOAT), dout("Y", TYPE_FLOAT)),
		nil, evaluate_pure)
	register_script_def(catalog, "Make Vector3", .Pure, .Make_Vec3,
		ports(din("X", TYPE_FLOAT), din("Y", TYPE_FLOAT), din("Z", TYPE_FLOAT)),
		ports(dout("Vector", TYPE_VEC3)),
		nil, evaluate_pure)
	register_script_def(catalog, "Break Vector3", .Pure, .Break_Vec3,
		ports(din("Vector", TYPE_VEC3)),
		ports(dout("X", TYPE_FLOAT), dout("Y", TYPE_FLOAT), dout("Z", TYPE_FLOAT)),
		nil, evaluate_pure)
	for spec in VECTOR_BINARY_SPECS {
		register_script_def(catalog, spec.name, .Pure, spec.op,
			ports(din("A", TYPE_VEC3), din("B", TYPE_VEC3)),
			ports(dout("Result", TYPE_VEC3)),
			nil, evaluate_pure)
	}
	register_script_def(catalog, "Vector Scale", .Pure, .Vector_Scale,
		ports(din("Vector", TYPE_VEC3), din("Scale", TYPE_FLOAT)),
		ports(dout("Result", TYPE_VEC3)),
		nil, evaluate_pure)
	register_script_def(catalog, "Dot", .Pure, .Dot,
		ports(din("A", TYPE_VEC3), din("B", TYPE_VEC3)),
		ports(dout("Result", TYPE_FLOAT)),
		nil, evaluate_pure)
	register_script_def(catalog, "Cross", .Pure, .Cross,
		ports(din("A", TYPE_VEC3), din("B", TYPE_VEC3)),
		ports(dout("Result", TYPE_VEC3)),
		nil, evaluate_pure)
	register_script_def(catalog, "Distance", .Pure, .Distance,
		ports(din("A", TYPE_VEC3), din("B", TYPE_VEC3)),
		ports(dout("Result", TYPE_FLOAT)),
		nil, evaluate_pure)
	register_script_def(catalog, "Length", .Pure, .Length,
		ports(din("Vector", TYPE_VEC3)),
		ports(dout("Result", TYPE_FLOAT)),
		nil, evaluate_pure)
	register_script_def(catalog, "Normalize", .Pure, .Normalize,
		ports(din("Vector", TYPE_VEC3)),
		ports(dout("Result", TYPE_VEC3)),
		nil, evaluate_pure)

	register_script_def(catalog, "Output", .Output, .None,
		ports(xin(), din("Value", TYPE_FLOAT)),
		nil,
		cfgs(
			Config_Def{key = "type", value = Graph_Value(TYPE_FLOAT)},
			Config_Def{key = "result", value = Graph_Value(f32(0)), read_only = true},
		))

	register_script_def(catalog, "Log", .Host_Log, .None,
		ports(xin(), din("Value", TYPE_STRING)),
		ports(xout()),
		cfgs(Config_Def{key = "type", value = Graph_Value(TYPE_STRING)}))
	register_script_def(catalog, "Get Transform", .Host_Get_Transform, .Host_Default,
		ports(xin()),
		ports(xout("Exec"), dout("Position", TYPE_VEC3), dout("Rotation", TYPE_VEC3), dout("Scale", TYPE_VEC3)),
		cfgs(Config_Def{key = "Target", value = Graph_Value("self")}),
		evaluate_pure)
	register_script_def(catalog, "Set Transform", .Host_Set_Transform, .None,
		ports(
			xin(),
			din("Position", TYPE_VEC3),
			din("Rotation", TYPE_VEC3),
			din("Scale", TYPE_VEC3),
		),
		ports(xout()),
		cfgs(Config_Def{key = "Target", value = Graph_Value("self")}))
	register_script_def(catalog, "Spawn Entity", .Host_Spawn_Entity, .Host_Default,
		ports(xin(), din("Position", TYPE_VEC3), din("Rotation", TYPE_VEC3)),
		ports(xout("Exec"), dout("Entity", TYPE_INT)),
		cfgs(Config_Def{key = "Asset", value = Graph_Value("")}),
		evaluate_pure)
	register_script_def(catalog, "Destroy Entity", .Host_Destroy_Entity, .None,
		ports(xin(), din("Entity", TYPE_INT)),
		ports(xout()), nil)
	register_script_def(catalog, "Set Material Parameter", .Host_Set_Material_Parameter, .None,
		ports(xin(), din("Value", TYPE_FLOAT)),
		ports(xout()),
		cfgs(
			Config_Def{key = "Target", value = Graph_Value("self")},
			Config_Def{key = "Parameter", value = Graph_Value("Parameter")},
		))
}

// --- evaluation helpers -----------------------------------------------------

@(private)
ctx_input :: proc(ctx: ^Eval_Context, name: string) -> (Graph_Value, bool) {
	if ctx == nil || ctx.input_value == nil {return nil, false}
	port_id := Graph_Find_Port(ctx.graph, ctx.node, name, .Input)
	if port_id == INVALID_PORT_ID {return nil, false}
	return ctx.input_value(ctx, port_id)
}

@(private)
ctx_float :: proc(ctx: ^Eval_Context, name: string) -> (f32, bool) {
	value, found := ctx_input(ctx, name)
	if !found {return 0, false}
	return Value_As_Float(value)
}

@(private)
ctx_int :: proc(ctx: ^Eval_Context, name: string) -> (i32, bool) {
	value, found := ctx_input(ctx, name)
	if !found {return 0, false}
	return Value_As_Int(value)
}

@(private)
ctx_bool :: proc(ctx: ^Eval_Context, name: string) -> (bool, bool) {
	value, found := ctx_input(ctx, name)
	if !found {return false, false}
	return Value_As_Bool(value)
}

@(private)
ctx_vec2 :: proc(ctx: ^Eval_Context, name: string) -> (Vec2, bool) {
	value, found := ctx_input(ctx, name)
	if !found {return Vec2{}, false}
	return Value_As_Vec2(value)
}

@(private)
ctx_vec3 :: proc(ctx: ^Eval_Context, name: string) -> (Vec3, bool) {
	value, found := ctx_input(ctx, name)
	if !found {return Vec3{}, false}
	return Value_As_Vec3(value)
}

@(private)
ctx_config_text :: proc(ctx: ^Eval_Context, key: string) -> string {
	if ctx == nil || ctx.config_value == nil {return ""}
	value, found := ctx.config_value(ctx, key)
	if !found {return ""}
	text, _ := Value_As_String(value)
	return text
}

@(private)
output_port_type :: proc(ctx: ^Eval_Context, port: Graph_Port_ID) -> string {
	info := Graph_Port_Of(ctx.graph, ctx.node, port)
	if info == nil {return ""}
	return info.type
}

@(private)
output_port_name :: proc(ctx: ^Eval_Context, port: Graph_Port_ID) -> string {
	info := Graph_Port_Of(ctx.graph, ctx.node, port)
	if info == nil {return ""}
	return info.name
}

@(private)
evaluate_pure :: proc(ctx: ^Eval_Context, port: Graph_Port_ID) -> (Graph_Value, bool) {
	if ctx == nil {return nil, false}
	rs := cast(^run_state)ctx.state
	type_name := output_port_type(ctx, port)

	switch ctx.def.op {
	case .None:
		return nil, false
	case .Input_Value:
		if ctx.config_value != nil {
			if value, found := ctx.config_value(ctx, "value"); found {return value, true}
		}
		return Value_Of_Type(type_name), true
	case .Variable_Input:
		if ctx.config_value != nil {
			if value, found := ctx.config_value(ctx, "value"); found {
				if converted, ok := Convert_Value(value, type_name); ok {return converted, true}
			}
		}
		return Value_Of_Type(type_name), true
	case .Get_Variable:
		name := ctx_config_text(ctx, "name")
		if rs != nil && rs.runtime != nil {
			if value, found := Runtime_Variable_Get(rs.runtime, name); found {return value, true}
		}
		return Value_Of_Type(type_name), true
	case .Pass_Through:
		node := Graph_Node_Of(ctx.graph, ctx.node)
		if node != nil {
			for p in node.ports {
				if !p.alive || p.port_kind != .Data {continue}
				if p.direction != .Input && p.direction != .Both {continue}
				if ctx.input_value != nil {
					if value, found := ctx.input_value(ctx, p.id); found {return value, true}
				}
				break
			}
		}
		return Value_Of_Type(type_name), true
	case .For_Index:
		if rs != nil && rs.runtime != nil {
			if state := state_ptr(rs.runtime, ctx.node); state != nil {
				return Graph_Value(i32(state.index)), true
			}
		}
		return Graph_Value(i32(0)), true
	case .Entry_Delta:
		if output_port_name(ctx, port) == "Delta Seconds" && rs != nil {
			return Graph_Value(rs.entry_delta), true
		}
		return Value_Of_Type(type_name), true
	case .Entry_Event:
		if output_port_name(ctx, port) == "Event" && rs != nil {
			return Graph_Value(rs.entry_event), true
		}
		return Value_Of_Type(type_name), true
	case .Host_Default:
		return Value_Of_Type(type_name), true
	case .Unary_Sqrt:
		value, ok := ctx_float(ctx, "Value")
		if !ok || value < 0 {return nil, false}
		return Graph_Value(f32(math.sqrt(value))), true
	case .Unary_Abs:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.abs(value))), true
	case .Unary_Negate:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(-value), true
	case .Unary_Floor:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.floor(value))), true
	case .Unary_Ceil:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.ceil(value))), true
	case .Unary_Round:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.round(value))), true
	case .Unary_Sign:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		if value > 0 {return Graph_Value(f32(1)), true}
		if value < 0 {return Graph_Value(f32(-1)), true}
		return Graph_Value(f32(0)), true
	case .Unary_Fraction:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(value - f32(math.floor(value))), true
	case .Unary_One_Minus:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(1) - value), true
	case .Unary_Saturate:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(clamp(value, 0, 1)), true
	case .Unary_Sin:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.sin(value))), true
	case .Unary_Cos:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.cos(value))), true
	case .Unary_Tan:
		value, ok := ctx_float(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(f32(math.tan(value))), true
	case .Add:
		node := Graph_Node_Of(ctx.graph, ctx.node)
		if node == nil {return nil, false}
		sum: f32 = 0
		for p in node.ports {
			if !p.alive || p.direction != .Input || p.port_kind != .Data {continue}
			value, found := ctx.input_value(ctx, p.id)
			if !found {continue}
			number, is_number := Value_As_Float(value)
			if !is_number {continue}
			sum += number
		}
		return Graph_Value(sum), true
	case .Subtract:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a - b), true
	case .Multiply:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a * b), true
	case .Divide:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b || b == 0 {return nil, false}
		return Graph_Value(a / b), true
	case .Modulo:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b || b == 0 {return nil, false}
		return Graph_Value(f32(math.mod(a, b))), true
	case .Power:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(f32(math.pow(a, b))), true
	case .Minimum:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(min(a, b)), true
	case .Maximum:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(max(a, b)), true
	case .Atan2:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(f32(math.atan2(a, b))), true
	case .Clamp:
		value, ok_v := ctx_float(ctx, "A")
		low, ok_l := ctx_float(ctx, "B")
		high, ok_h := ctx_float(ctx, "C")
		if !ok_v || !ok_l || !ok_h {return nil, false}
		return Graph_Value(clamp(value, low, high)), true
	case .Lerp:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		t, ok_t := ctx_float(ctx, "C")
		if !ok_a || !ok_b || !ok_t {return nil, false}
		return Graph_Value(a + (b - a) * t), true
	case .And:
		a, ok_a := ctx_bool(ctx, "A")
		b, ok_b := ctx_bool(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a && b), true
	case .Or:
		a, ok_a := ctx_bool(ctx, "A")
		b, ok_b := ctx_bool(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a || b), true
	case .Not:
		value, ok := ctx_bool(ctx, "Value")
		if !ok {return nil, false}
		return Graph_Value(!value), true
	case .Equal:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a == b), true
	case .Not_Equal:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a != b), true
	case .Less:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a < b), true
	case .Less_Equal:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a <= b), true
	case .Greater:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a > b), true
	case .Greater_Equal:
		a, ok_a := ctx_float(ctx, "A")
		b, ok_b := ctx_float(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a >= b), true
	case .Select:
		condition, ok_c := ctx_bool(ctx, "Condition")
		if !ok_c {return nil, false}
		name := "False"
		if condition {name = "True"}
		value, ok := ctx_float(ctx, name)
		if !ok {return nil, false}
		return Graph_Value(value), true
	case .Make_Vec2:
		x, ok_x := ctx_float(ctx, "X")
		y, ok_y := ctx_float(ctx, "Y")
		if !ok_x || !ok_y {return nil, false}
		return Graph_Value(Vec2{x, y}), true
	case .Break_Vec2:
		value, ok := ctx_vec2(ctx, "Vector")
		if !ok {return nil, false}
		if output_port_name(ctx, port) == "Y" {return Graph_Value(value.y), true}
		return Graph_Value(value.x), true
	case .Make_Vec3:
		x, ok_x := ctx_float(ctx, "X")
		y, ok_y := ctx_float(ctx, "Y")
		z, ok_z := ctx_float(ctx, "Z")
		if !ok_x || !ok_y || !ok_z {return nil, false}
		return Graph_Value(Vec3{x, y, z}), true
	case .Break_Vec3:
		value, ok := ctx_vec3(ctx, "Vector")
		if !ok {return nil, false}
		switch output_port_name(ctx, port) {
		case "Y": return Graph_Value(value.y), true
		case "Z": return Graph_Value(value.z), true
		}
		return Graph_Value(value.x), true
	case .Vector_Add:
		a, ok_a := ctx_vec3(ctx, "A")
		b, ok_b := ctx_vec3(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(Vec3{a.x + b.x, a.y + b.y, a.z + b.z}), true
	case .Vector_Subtract:
		a, ok_a := ctx_vec3(ctx, "A")
		b, ok_b := ctx_vec3(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(Vec3{a.x - b.x, a.y - b.y, a.z - b.z}), true
	case .Vector_Scale:
		value, ok_v := ctx_vec3(ctx, "Vector")
		scale, ok_s := ctx_float(ctx, "Scale")
		if !ok_v || !ok_s {return nil, false}
		return Graph_Value(Vec3{value.x * scale, value.y * scale, value.z * scale}), true
	case .Dot:
		a, ok_a := ctx_vec3(ctx, "A")
		b, ok_b := ctx_vec3(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(a.x * b.x + a.y * b.y + a.z * b.z), true
	case .Cross:
		a, ok_a := ctx_vec3(ctx, "A")
		b, ok_b := ctx_vec3(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		return Graph_Value(Vec3{
			a.y * b.z - a.z * b.y,
			a.z * b.x - a.x * b.z,
			a.x * b.y - a.y * b.x,
		}), true
	case .Distance:
		a, ok_a := ctx_vec3(ctx, "A")
		b, ok_b := ctx_vec3(ctx, "B")
		if !ok_a || !ok_b {return nil, false}
		dx := a.x - b.x
		dy := a.y - b.y
		dz := a.z - b.z
		return Graph_Value(f32(math.sqrt(dx * dx + dy * dy + dz * dz))), true
	case .Length:
		value, ok := ctx_vec3(ctx, "Vector")
		if !ok {return nil, false}
		return Graph_Value(f32(math.sqrt(value.x * value.x + value.y * value.y + value.z * value.z))), true
	case .Normalize:
		value, ok := ctx_vec3(ctx, "Vector")
		if !ok {return nil, false}
		length := math.sqrt(value.x * value.x + value.y * value.y + value.z * value.z)
		if length == 0 {return Graph_Value(Vec3{}), true}
		return Graph_Value(Vec3{value.x / length, value.y / length, value.z / length}), true
	}
	return Value_Of_Type(type_name), true
}
