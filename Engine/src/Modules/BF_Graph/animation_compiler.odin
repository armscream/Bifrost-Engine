// Engine/src/Modules/BF_Graph/animation_compiler.odin
//
// Compiler and validator for Animation and Rig `.bgraph` documents. The output
// is the versioned runtime program consumed by the GPU animation pipeline
// (section 3.5 of Plans/nodegraphplan.md): node/link tables, state/transition
// tables, typed parameter name table, clip names with resolved stable ids,
// event/notify, sync-group, cached-pose, curve/attribute/morph, IK chain, bone
// mask, query and embedded Rig subprogram tables. Compilation is pure and
// deterministic; invalid graphs produce node-anchored diagnostics and no program.

package BF_Graph

import "core:fmt"
import "core:strings"

ANIM_PROGRAM_VERSION :: u32(1)

ANIM_COMPILE_MAX_NODES       :: 512
ANIM_COMPILE_MAX_STATES      :: 64
ANIM_COMPILE_MAX_TRANSITIONS :: 256
ANIM_COMPILE_MAX_PARAMETERS  :: 64
ANIM_COMPILE_MAX_CLIPS       :: 128
ANIM_COMPILE_MAX_EVENTS      :: 128
ANIM_COMPILE_MAX_SYNC_GROUPS :: 32
ANIM_COMPILE_MAX_CACHED      :: 32
ANIM_COMPILE_MAX_CHANNELS    :: 128
ANIM_COMPILE_MAX_CHAINS      :: 128
ANIM_COMPILE_MAX_BONE_MASKS  :: 64
ANIM_COMPILE_MAX_QUERIES     :: 64
ANIM_COMPILE_MAX_RIG_PROGRAMS :: 16
ANIM_COMPILE_MAX_RIG_DEPTH   :: 8

Compile_Severity :: enum u8 {
	Error,
	Warning,
}

Compile_Diagnostic_Kind :: enum u8 {
	Invalid_Graph_Kind,
	Unknown_Node_Type,
	Unsupported_Node,
	Cpu_Preview_Only_Node,
	Invalid_Wire,
	Missing_Input,
	Type_Mismatch,
	Data_Cycle,
	Missing_Output,
	Multiple_Output_Sinks,
	Missing_Pose_Input,
	Multiple_Pose_Inputs,
	Invalid_State_Reference,
	Duplicate_State,
	Unknown_Default_State,
	Missing_State_Machine_States,
	Invalid_Transition,
	Invalid_Config,
	Duplicate_Cached_Pose,
	Unknown_Cached_Pose,
	Missing_Sync_Leader,
	Multiple_Sync_Leaders,
	Invalid_Sync_Leader,
	Invalid_Sync_Group,
	Unresolved_Clip,
	Unresolved_Bone,
	Missing_Bone_Config,
	Unresolved_Rig,
	Invalid_Rig_Kind,
	Recursive_Rig,
	Unreachable_State,
	Parameter_Type_Mismatch,
	Budget_Exceeded,
}

Compile_Diagnostic :: struct {
	severity:  Compile_Severity,
	kind:      Compile_Diagnostic_Kind,
	node:      Graph_Node_ID,
	node_type: string,
	port:      string,
	message:   string,
}

Program_Node :: struct {
	source_id:    Graph_Node_ID,
	type_name:    string,
	kind:         Anim_Node_Kind,
	gpu_lowered:  bool,
	cpu_required: bool,
}

Program_Link :: struct {
	node:      int,
	input:     string,
	from_node: int,
	output:    string,
}

Program_State :: struct {
	machine: int,
	node:    int,
	name:    string,
	speed:   f32,
}

Program_Transition :: struct {
	machine:    int,
	node:       int,
	from:       string,
	to:         string,
	any_state:  bool,
	op:         string,
	param:      string,
	threshold:  f32,
	range_min:  f32,
	range_max:  f32,
	duration:   f32,
}

Program_Parameter :: struct {
	name: string,
	kind: string,
}

Program_Clip :: struct {
	node:        int,
	name:        string,
	id:          u64,
	has_id:      bool,
	loop:        bool,
	speed:       f32,
	start_phase: f32,
	mirror:      bool,
	root_lock:   bool,
}

Program_Event :: struct {
	node: int,
	name: string,
	time: f32,
	kind: string,
}

Program_Sync_Group :: struct {
	group:        string,
	first_node:   int,
	leader_node:  int,
	leader_count: int,
	member_count: int,
}

Program_Cached_Pose :: struct {
	name:      string,
	save_node: int,
	use_count: int,
}

Program_Channel :: struct {
	name: string,
	type: string,
	node: int,
}

Program_Chain :: struct {
	node:  int,
	bones: [dynamic]string,
}

Program_Bone_Mask :: struct {
	node:  int,
	bones: [dynamic]string,
}

Program_Query :: struct {
	node:    int,
	kind:    string,
	channel: string,
}

Program_Rig_Ref :: struct {
	node:          int,
	name:          string,
	program_index: int,
}

Compiled_Program :: struct {
	version:      u32,
	kind:         Anim_Graph_Kind,
	skeleton:     string,
	// cpu_required marks a graph that contains a node the fixed GPU command
	// list cannot lower (collision-aware FBIK). The runtime chooses the CPU
	// pose VM instead of the GPU path for this program.
	cpu_required: bool,
	nodes:        [dynamic]Program_Node,
	links:       [dynamic]Program_Link,
	states:      [dynamic]Program_State,
	transitions: [dynamic]Program_Transition,
	parameters:  [dynamic]Program_Parameter,
	clips:       [dynamic]Program_Clip,
	events:      [dynamic]Program_Event,
	sync_groups: [dynamic]Program_Sync_Group,
	cached_poses: [dynamic]Program_Cached_Pose,
	curves:      [dynamic]Program_Channel,
	attributes:  [dynamic]Program_Channel,
	morphs:      [dynamic]Program_Channel,
	chains:      [dynamic]Program_Chain,
	bone_masks:  [dynamic]Program_Bone_Mask,
	queries:     [dynamic]Program_Query,
	rig_refs:    [dynamic]Program_Rig_Ref,
	rig_programs: [dynamic]Compiled_Program,
}

Compile_Resolver :: struct {
	user:          rawptr,
	resolve_clip:  proc(user: rawptr, name: string) -> (id: u64, found: bool),
	resolve_bone:  proc(user: rawptr, name: string) -> bool,
	resolve_rig:   proc(user: rawptr, name: string) -> ^Graph,
}

Compile_Options :: struct {
	skeleton: string,
	resolver: Compile_Resolver,
}

Compile_Result :: struct {
	program:     Compiled_Program,
	diagnostics: [dynamic]Compile_Diagnostic,
	ok:          bool,
}

Compile_Diagnostic_Count :: proc(result: ^Compile_Result) -> int {
	if result == nil {return 0}
	return len(result.diagnostics)
}

Compile_Error_Count :: proc(result: ^Compile_Result) -> int {
	if result == nil {return 0}
	count := 0
	for diag in result.diagnostics {
		if diag.severity == .Error do count += 1
	}
	return count
}

Compile_Has_Error :: proc(result: ^Compile_Result, kind: Compile_Diagnostic_Kind) -> bool {
	if result == nil {return false}
	for diag in result.diagnostics {
		if diag.kind == kind && diag.severity == .Error do return true
	}
	return false
}

Compile_Has_Warning :: proc(result: ^Compile_Result, kind: Compile_Diagnostic_Kind) -> bool {
	if result == nil {return false}
	for diag in result.diagnostics {
		if diag.kind == kind && diag.severity == .Warning do return true
	}
	return false
}

Program_Free :: proc(program: ^Compiled_Program) {
	program_free_internal(program)
}

@(private)
program_free_internal :: proc(program: ^Compiled_Program) {
	if program == nil {return}
	if len(program.skeleton) > 0 {delete(program.skeleton)}
	for &node in program.nodes {
		if len(node.type_name) > 0 {delete(node.type_name)}
	}
	delete(program.nodes)
	for &link in program.links {
		if len(link.input) > 0 {delete(link.input)}
		if len(link.output) > 0 {delete(link.output)}
	}
	delete(program.links)
	for &state in program.states {
		if len(state.name) > 0 {delete(state.name)}
	}
	delete(program.states)
	for &tr in program.transitions {
		if len(tr.from) > 0 {delete(tr.from)}
		if len(tr.to) > 0 {delete(tr.to)}
		if len(tr.op) > 0 {delete(tr.op)}
		if len(tr.param) > 0 {delete(tr.param)}
	}
	delete(program.transitions)
	for &param in program.parameters {
		if len(param.name) > 0 {delete(param.name)}
		if len(param.kind) > 0 {delete(param.kind)}
	}
	delete(program.parameters)
	for &clip in program.clips {
		if len(clip.name) > 0 {delete(clip.name)}
	}
	delete(program.clips)
	for &event in program.events {
		if len(event.name) > 0 {delete(event.name)}
		if len(event.kind) > 0 {delete(event.kind)}
	}
	delete(program.events)
	for &group in program.sync_groups {
		if len(group.group) > 0 {delete(group.group)}
	}
	delete(program.sync_groups)
	for &cached in program.cached_poses {
		if len(cached.name) > 0 {delete(cached.name)}
	}
	delete(program.cached_poses)
	program_free_channels(&program.curves)
	program_free_channels(&program.attributes)
	program_free_channels(&program.morphs)
	for &chain in program.chains {
		for bone in chain.bones {
			if len(bone) > 0 {delete(bone)}
		}
		delete(chain.bones)
	}
	delete(program.chains)
	for &mask in program.bone_masks {
		for bone in mask.bones {
			if len(bone) > 0 {delete(bone)}
		}
		delete(mask.bones)
	}
	delete(program.bone_masks)
	for &query in program.queries {
		if len(query.kind) > 0 {delete(query.kind)}
		if len(query.channel) > 0 {delete(query.channel)}
	}
	delete(program.queries)
	for &ref in program.rig_refs {
		if len(ref.name) > 0 {delete(ref.name)}
	}
	delete(program.rig_refs)
	for &rig in program.rig_programs {
		program_free_internal(&rig)
	}
	delete(program.rig_programs)
	program^ = {}
}

@(private)
program_free_channels :: proc(channels: ^[dynamic]Program_Channel) {
	for &channel in channels^ {
		if len(channel.name) > 0 {delete(channel.name)}
		if len(channel.type) > 0 {delete(channel.type)}
	}
	delete(channels^)
	channels^ = nil
}

Compile_Result_Free :: proc(result: ^Compile_Result) {
	if result == nil {return}
	program_free_internal(&result.program)
	for &diag in result.diagnostics {
		if len(diag.node_type) > 0 {delete(diag.node_type)}
		if len(diag.port) > 0 {delete(diag.port)}
		if len(diag.message) > 0 {delete(diag.message)}
	}
	delete(result.diagnostics)
	result^ = {}
}

@(private)
compile_ctx :: struct {
	result:         ^Compile_Result,
	options:        Compile_Options,
	catalog:        ^Anim_Catalog,
	rig_stack:      [dynamic]string,
	budget_reported: bool,
}

@(private)
compile_add_diag :: proc(
	ctx: ^compile_ctx,
	severity: Compile_Severity,
	kind: Compile_Diagnostic_Kind,
	node: Graph_Node_ID,
	node_type, port, message: string,
) {
	if ctx == nil || ctx.result == nil {return}
	diag := Compile_Diagnostic{
		severity = severity,
		kind     = kind,
		node     = node,
		message  = strings.clone(message),
	}
	if len(node_type) > 0 do diag.node_type = strings.clone(node_type)
	if len(port) > 0 do diag.port = strings.clone(port)
	append(&ctx.result.diagnostics, diag)
}

@(private)
compile_budget :: proc(
	ctx: ^compile_ctx,
	used, limit: int,
	node: Graph_Node_ID,
	node_type: string,
	what: string,
) -> bool {
	if used < limit {return true}
	if !ctx.budget_reported {
		ctx.budget_reported = true
		compile_add_diag(ctx, .Error, .Budget_Exceeded, node, node_type, "",
			fmt.tprintf("%s budget exceeded (limit %d)", what, limit))
	}
	return false
}

@(private)
node_config_value :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string) -> (Graph_Value, bool) {
	return Graph_Get_Config_Value(graph, node_id, key)
}

@(private)
node_config_string :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string, fallback := "") -> string {
	value, found := Graph_Get_Config_Value(graph, node_id, key)
	if !found {return fallback}
	text, ok := Value_As_String(value)
	if !ok {return fallback}
	return text
}

@(private)
node_config_float :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string, fallback := f32(0)) -> f32 {
	value, found := Graph_Get_Config_Value(graph, node_id, key)
	if !found {return fallback}
	number, ok := Value_As_Float(value)
	if !ok {return fallback}
	return number
}

@(private)
node_config_int :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string, fallback := i32(0)) -> i32 {
	value, found := Graph_Get_Config_Value(graph, node_id, key)
	if !found {return fallback}
	number, ok := Value_As_Int(value)
	if !ok {return fallback}
	return number
}

@(private)
node_config_bool :: proc(graph: ^Graph, node_id: Graph_Node_ID, key: string, fallback := false) -> bool {
	value, found := Graph_Get_Config_Value(graph, node_id, key)
	if !found {return fallback}
	flag, ok := Value_As_Bool(value)
	if !ok {return fallback}
	return flag
}

@(private)
compile_node_type :: proc(graph: ^Graph, node_id: Graph_Node_ID) -> string {
	node := Graph_Node_Of(graph, node_id)
	if node == nil {return ""}
	return node.type_name
}

@(private)
input_port_for :: proc(graph: ^Graph, node_id: Graph_Node_ID, name: string) -> Graph_Port_ID {
	if graph == nil || node_id.index == 0 {return INVALID_PORT_ID}
	return Graph_Find_Port(graph, node_id, name, .Input)
}

@(private)
wire_into_port :: proc(graph: ^Graph, node_id: Graph_Node_ID, port_id: Graph_Port_ID) -> bool {
	if graph == nil || node_id.index == 0 || port_id.index == 0 {return false}
	for wire in graph.wires {
		if !wire.alive || wire.to_node != node_id || wire.to_port != port_id do continue
		return true
	}
	return false
}

@(private)
first_input_source :: proc(
	graph: ^Graph,
	node_id: Graph_Node_ID,
	input_name: string,
) -> (source_node: Graph_Node_ID, source_port: Graph_Port_ID, found: bool) {
	port_id := input_port_for(graph, node_id, input_name)
	if port_id.index == 0 {return}
	for wire in graph.wires {
		if !wire.alive || wire.to_node != node_id || wire.to_port != port_id do continue
		return wire.from_node, wire.from_port, true
	}
	return
}

@(private)
program_node_index :: proc(program: ^Compiled_Program, source_id: Graph_Node_ID) -> int {
	if program == nil {return -1}
	for node, i in program.nodes {
		if node.source_id == source_id do return i
	}
	return -1
}

@(private)
program_find_parameter :: proc(program: ^Compiled_Program, name: string) -> int {
	for param, i in program.parameters {
		if param.name == name do return i
	}
	return -1
}

@(private)
program_register_parameter :: proc(
	ctx: ^compile_ctx,
	program: ^Compiled_Program,
	name, kind: string,
	node_id: Graph_Node_ID,
	node_type: string,
) {
	if len(name) == 0 {
		compile_add_diag(ctx, .Error, .Invalid_Config, node_id, node_type, "",
			"Parameter name must not be empty")
		return
	}
	if existing := program_find_parameter(program, name); existing >= 0 {
		if program.parameters[existing].kind != kind {
			compile_add_diag(ctx, .Error, .Parameter_Type_Mismatch, node_id, node_type, "",
				fmt.tprintf("Parameter %q is typed %s, not %s", name,
					program.parameters[existing].kind, kind))
		}
		return
	}
	if !compile_budget(ctx, len(program.parameters), ANIM_COMPILE_MAX_PARAMETERS,
		node_id, node_type, "parameter") {
		return
	}
	append(&program.parameters, Program_Parameter{
		name = strings.clone(name),
		kind = strings.clone(kind),
	})
}

@(private)
program_find_clip :: proc(program: ^Compiled_Program, name: string) -> int {
	for clip, i in program.clips {
		if clip.name == name do return i
	}
	return -1
}

@(private)
program_add_channel :: proc(
	ctx: ^compile_ctx,
	program: ^Compiled_Program,
	list: ^[dynamic]Program_Channel,
	name, type_name: string,
	node_id: Graph_Node_ID,
	node_type, what: string,
	limit: int,
) {
	if len(name) == 0 {
		compile_add_diag(ctx, .Error, .Invalid_Config, node_id, node_type, "",
			fmt.tprintf("%s name must not be empty", what))
		return
	}
	for channel in list^ {
		if channel.name != name do continue
		if channel.type != type_name {
			compile_add_diag(ctx, .Error, .Parameter_Type_Mismatch, node_id, node_type, "",
				fmt.tprintf("%s %q is typed %s, not %s", what, name, channel.type, type_name))
		}
		return
	}
	if !compile_budget(ctx, len(list^), limit, node_id, node_type, what) do return
	append(list, Program_Channel{
		name = strings.clone(name),
		type = strings.clone(type_name),
		node = program_node_index(program, node_id),
	})
}

@(private)
split_bone_list :: proc(text: string) -> [dynamic]string {
	bones: [dynamic]string
	start := 0
	for i := 0; i <= len(text); i += 1 {
		at_sep := i == len(text)
		if !at_sep {
			c := text[i]
			at_sep = c == ',' || c == ' ' || c == '\t' || c == '\n' || c == '\r'
		}
		if !at_sep do continue
		part := strings.trim_space(text[start:i])
		if len(part) > 0 {
			append(&bones, strings.clone(part))
		}
		start = i + 1
	}
	return bones
}

@(private)
free_bone_list :: proc(bones: ^[dynamic]string) {
	for &bone in bones^ {
		if len(bone) > 0 {delete(bone)}
	}
	delete(bones^)
	bones^ = nil
}

@(private)
compile_check_bone :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
	node_id: Graph_Node_ID,
	node_type, key, bone: string,
	required: bool,
) -> bool {
	if len(bone) == 0 {
		if required {
			compile_add_diag(ctx, .Error, .Missing_Bone_Config, node_id, node_type, key,
				fmt.tprintf("%s requires a bone name in %s", node_type, key))
		}
		return false
	}
	if ctx.options.resolver.resolve_bone != nil {
		if !ctx.options.resolver.resolve_bone(ctx.options.resolver.user, bone) {
			compile_add_diag(ctx, .Error, .Unresolved_Bone, node_id, node_type, key,
				fmt.tprintf("Bone %q is not in the bound skeleton", bone))
			return false
		}
	}
	_ = graph
	return true
}

@(private)
BONE_CONFIG_KEYS := [?]string{
	"bone", "root_bone", "mid_bone", "end_bone", "source_bone", "target_bone",
	"parent_bone", "hip_bone", "pelvis_bone", "foot_bone", "upper_bone",
	"lower_bone", "hand_bone",
}

@(private)
is_bone_config_key :: proc(key: string) -> bool {
	for item in BONE_CONFIG_KEYS {
		if item == key do return true
	}
	return false
}

@(private)
node_is_clip_backed_recursive :: proc(
	graph: ^Graph,
	node_id: Graph_Node_ID,
	visited: ^map[Graph_Node_ID]bool,
	depth: int,
) -> bool {
	if graph == nil || node_id.index == 0 || depth > 64 do return false
	if node_id in visited^ do return false
	visited^[node_id] = true
	node := Graph_Node_Of(graph, node_id)
	if node == nil do return false
	if node.type_name == "Clip Player" do return true
	// Follow incoming data wires from any input on this node.
	for wire in graph.wires {
		if !wire.alive || wire.to_node != node_id do continue
		if node_is_clip_backed_recursive(graph, wire.from_node, visited, depth + 1) do return true
	}
	return false
}

@(private)
node_is_clip_backed :: proc(graph: ^Graph, node_id: Graph_Node_ID, input_name: string) -> bool {
	port_id := input_port_for(graph, node_id, input_name)
	if port_id.index == 0 do return false
	visited := make(map[Graph_Node_ID]bool)
	defer delete(visited)
	for wire in graph.wires {
		if !wire.alive || wire.to_node != node_id || wire.to_port != port_id do continue
		if node_is_clip_backed_recursive(graph, wire.from_node, &visited, 0) do return true
	}
	return false
}

// --- topological ordering --------------------------------------------------

@(private)
compile_topo_order :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
) -> (order: [dynamic]Graph_Node_ID, ok: bool) {
	count := len(graph.nodes)
	live := make([]bool, count)
	defer delete(live)
	emitted := make([]bool, count)
	defer delete(emitted)
	indeg := make([]int, count)
	defer delete(indeg)
	adj := make([][dynamic]int, count)
	defer {
		for &edges in adj do delete(edges)
		delete(adj)
	}

	live_count := 0
	for i in 0 ..< count {
		if graph.nodes[i].alive {
			live[i] = true
			live_count += 1
		}
	}
	if live_count == 0 {return order, true}

	add_edge :: proc(adj: ^[][dynamic]int, indeg: []int, from, to: int) {
		if from < 0 || to < 0 || from >= len(adj^) || to >= len(adj^) do return
		append(&adj^[from], to)
		indeg[to] += 1
	}

	for wire in graph.wires {
		if !wire.alive do continue
		from_index := int(wire.from_node.index) - 1
		to_index := int(wire.to_node.index) - 1
		if from_index < 0 || from_index >= count || to_index < 0 || to_index >= count {
			continue
		}
		if !live[from_index] || !live[to_index] do continue
		add_edge(&adj, indeg, from_index, to_index)
	}

	// Use Cached Pose reads an implicit dependency on its matching Save Cached
	// Pose node even though the cache link is named rather than wired.
	save_slots := make(map[string]int)
	defer delete(save_slots)
	for i in 0 ..< count {
		if !live[i] || graph.nodes[i].type_name != "Save Cached Pose" do continue
		name := node_config_string(graph, graph.nodes[i].id, "name")
		if len(name) > 0 {
			if _, exists := save_slots[name]; !exists {
				save_slots[name] = i
			}
		}
	}
	for i in 0 ..< count {
		if !live[i] || graph.nodes[i].type_name != "Use Cached Pose" do continue
		name := node_config_string(graph, graph.nodes[i].id, "name")
		if len(name) == 0 do continue
		if save_slot, found := save_slots[name]; found {
			add_edge(&adj, indeg, save_slot, i)
		}
	}

	for emitted_count := 0; emitted_count < live_count; emitted_count += 1 {
		chosen := -1
		for i in 0 ..< count {
			if live[i] && !emitted[i] && indeg[i] == 0 {
				chosen = i
				break
			}
		}
		if chosen < 0 do break
		emitted[chosen] = true
		append(&order, graph.nodes[chosen].id)
		for target in adj[chosen] {
			indeg[target] -= 1
		}
	}

	if len(order) != live_count {
		for i in 0 ..< count {
			if live[i] && !emitted[i] {
				node := &graph.nodes[i]
				compile_add_diag(ctx, .Error, .Data_Cycle, node.id, node.type_name, "",
					"The graph contains a data cycle")
				break
			}
		}
		delete(order)
		return nil, false
	}
	return order, true
}

// --- main compile ----------------------------------------------------------

// Compile_Graph compiles an Animation or Rig `.bgraph` document. The returned
// result owns the compiled program and diagnostics; call Compile_Result_Free.
Compile_Graph :: proc(graph: ^Graph, options: Compile_Options = {}) -> Compile_Result {
	result: Compile_Result
	if graph == nil {
		result.diagnostics = make([dynamic]Compile_Diagnostic)
		return result
	}
	ctx := compile_ctx{
		result  = &result,
		options = options,
		catalog = Animation_Catalog(),
	}
	defer delete(ctx.rig_stack)
	result.diagnostics = make([dynamic]Compile_Diagnostic)

	kind: Anim_Graph_Kind
	if Type_Matches(graph.kind_name, ANIM_KIND_ANIMATION) {
		kind = .Animation
	} else if Type_Matches(graph.kind_name, ANIM_KIND_RIG) {
		kind = .Rig
	} else {
		compile_add_diag(&ctx, .Error, .Invalid_Graph_Kind, INVALID_NODE_ID, "",
			"", fmt.tprintf("Expected graph kind Animation or Rig, got %q", graph.kind_name))
		return result
	}

	program, program_ok := compile_graph_into(&ctx, graph, kind, 0)
	if !program_ok || Compile_Error_Count(&result) > 0 {
		program_free_internal(&program)
		result.ok = false
		return result
	}
	result.program = program
	result.ok = true
	return result
}

@(private)
compile_graph_into :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
	kind: Anim_Graph_Kind,
	depth: int,
) -> (program: Compiled_Program, ok: bool) {
	errors_before := Compile_Error_Count(ctx.result)
	program.version = ANIM_PROGRAM_VERSION
	program.kind = kind
	if len(ctx.options.skeleton) > 0 {
		program.skeleton = strings.clone(ctx.options.skeleton)
	} else if meta, has_meta := Graph_Get_Metadata(graph, "skeleton"); has_meta {
		program.skeleton = strings.clone(meta)
	} else if meta, has_meta := Graph_Get_Metadata(graph, "skeleton_id"); has_meta {
		program.skeleton = strings.clone(meta)
	}

	live_count := 0
	for &node in graph.nodes do if node.alive do live_count += 1
	if !compile_budget(ctx, live_count, ANIM_COMPILE_MAX_NODES + 1, INVALID_NODE_ID, "",
		"node") {
		return program, false
	}

	// Validate node types, kind membership and the runtime GPU contract.
	for &node in graph.nodes {
		if !node.alive do continue
		def := Anim_Catalog_Find(ctx.catalog, node.type_name)
		if def == nil {
			compile_add_diag(ctx, .Error, .Unknown_Node_Type, node.id, node.type_name, "",
				fmt.tprintf("Unknown node type %q", node.type_name))
			continue
		}
		allowed := (kind == .Animation && def.in_animation) || (kind == .Rig && def.in_rig)
		if !allowed {
			compile_add_diag(ctx, .Error, .Unsupported_Node, node.id, node.type_name, "",
				fmt.tprintf("%s is not available in a %s graph", node.type_name,
					kind == .Animation ? "Animation" : "Rig"))
			continue
		}
		if def.cpu_preview_only {
			compile_add_diag(ctx, .Error, .Cpu_Preview_Only_Node, node.id, node.type_name, "",
				fmt.tprintf("%s is cpu_preview_only and cannot run on the runtime GPU path",
					node.type_name))
		}
	}

	// Validate wires and required inputs.
	for wire in graph.wires {
		if !wire.alive do continue
		from_node := Graph_Node_Of(graph, wire.from_node)
		to_node := Graph_Node_Of(graph, wire.to_node)
		from_port := Graph_Port_Of(graph, wire.from_node, wire.from_port)
		to_port := Graph_Port_Of(graph, wire.to_node, wire.to_port)
		if from_node == nil || to_node == nil || from_port == nil || to_port == nil {
			to_type := ""
			if to_node != nil do to_type = to_node.type_name
			compile_add_diag(ctx, .Error, .Invalid_Wire, wire.to_node, to_type, "",
				"A wire references a missing node or port")
			continue
		}
		if !Animation_Type_Compatible(from_port.type, to_port.type) {
			compile_add_diag(ctx, .Error, .Type_Mismatch, wire.to_node, to_node.type_name,
				to_port.name,
				fmt.tprintf("Cannot connect %s output %s to %s input %s (%s -> %s)",
					from_node.type_name, from_port.name, to_node.type_name, to_port.name,
					from_port.type, to_port.type))
		}
	}
	for &node in graph.nodes {
		if !node.alive do continue
		def := Anim_Catalog_Find(ctx.catalog, node.type_name)
		if def == nil do continue
		allowed := (kind == .Animation && def.in_animation) || (kind == .Rig && def.in_rig)
		if !allowed do continue
		for input in def.inputs {
			if !input.required do continue
			port_id := input_port_for(graph, node.id, input.name)
			if port_id.index == 0 || !wire_into_port(graph, node.id, port_id) {
				compile_add_diag(ctx, .Error, .Missing_Input, node.id, node.type_name,
					input.name,
					fmt.tprintf("%s input %q is required", node.type_name, input.name))
			}
		}
	}

	order, topo_ok := compile_topo_order(ctx, graph)
	if !topo_ok {
		return program, false
	}
	defer delete(order)

	// Build the node and link tables in deterministic topological order.
	for source_id in order {
		node := Graph_Node_Of(graph, source_id)
		if node == nil do continue
		def := Anim_Catalog_Find(ctx.catalog, node.type_name)
		if def == nil do continue
		allowed := (kind == .Animation && def.in_animation) || (kind == .Rig && def.in_rig)
		if !allowed do continue
		append(&program.nodes, Program_Node{
			source_id    = node.id,
			type_name    = strings.clone(node.type_name),
			kind         = def.kind,
			gpu_lowered  = !def.cpu_preview_only && !def.cpu_required,
			cpu_required = def.cpu_required,
		})
		if def.cpu_required do program.cpu_required = true
	}
	for wire in graph.wires {
		if !wire.alive do continue
		target_index := program_node_index(&program, wire.to_node)
		source_index := program_node_index(&program, wire.from_node)
		if target_index < 0 || source_index < 0 do continue
		from_port := Graph_Port_Of(graph, wire.from_node, wire.from_port)
		to_port := Graph_Port_Of(graph, wire.to_node, wire.to_port)
		if from_port == nil || to_port == nil do continue
		append(&program.links, Program_Link{
			node      = target_index,
			input     = strings.clone(to_port.name),
			from_node = source_index,
			output    = strings.clone(from_port.name),
		})
	}

	// Per-node tables and diagnostics in topological order.
	for source_id in order {
		node := Graph_Node_Of(graph, source_id)
		if node == nil do continue
		def := Anim_Catalog_Find(ctx.catalog, node.type_name)
		if def == nil do continue
		allowed := (kind == .Animation && def.in_animation) || (kind == .Rig && def.in_rig)
		if !allowed do continue
		node_index := program_node_index(&program, node.id)
		if node_index < 0 do continue
		compile_node_tables(ctx, graph, &program, node, def, node_index)
	}

	compile_finalize_sync(ctx, graph, &program)

	// Graph-level structural checks.
	if kind == .Animation {
		sink_count := 0
		second_sink: ^Graph_Node
		for &node in graph.nodes {
			if !node.alive || node.type_name != "Anim Output" do continue
			sink_count += 1
			if sink_count == 2 do second_sink = &node
		}
		if sink_count == 0 {
			compile_add_diag(ctx, .Error, .Missing_Output, INVALID_NODE_ID, "Anim Output", "",
				"An Animation graph needs one Anim Output node")
		} else if sink_count > 1 && second_sink != nil {
			compile_add_diag(ctx, .Error, .Multiple_Output_Sinks, second_sink.id, "Anim Output",
				"", "An Animation graph has only one Anim Output node")
		}
	} else {
		input_count := 0
		output_count := 0
		second_input: ^Graph_Node
		second_output: ^Graph_Node
		for &node in graph.nodes {
			if !node.alive do continue
			if node.type_name == "Pose Input" {
				input_count += 1
				if input_count == 2 do second_input = &node
			} else if node.type_name == "Pose Output" {
				output_count += 1
				if output_count == 2 do second_output = &node
			}
		}
		if input_count == 0 {
			compile_add_diag(ctx, .Error, .Missing_Pose_Input, INVALID_NODE_ID, "Pose Input",
				"", "A Rig graph needs one Pose Input node")
		} else if input_count > 1 && second_input != nil {
			compile_add_diag(ctx, .Error, .Multiple_Pose_Inputs, second_input.id, "Pose Input",
				"", "A Rig graph has only one Pose Input node")
		}
		if output_count == 0 {
			compile_add_diag(ctx, .Error, .Missing_Output, INVALID_NODE_ID, "Pose Output", "",
				"A Rig graph needs one Pose Output node")
		} else if output_count > 1 && second_output != nil {
			compile_add_diag(ctx, .Error, .Multiple_Output_Sinks, second_output.id, "Pose Output",
				"", "A Rig graph has only one Pose Output node")
		}
	}

	ok = Compile_Error_Count(ctx.result) == errors_before
	_ = depth
	return program, ok
}

@(private)
compile_node_tables :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
	program: ^Compiled_Program,
	node: ^Graph_Node,
	def: ^Anim_Node_Def,
	node_index: int,
) {
	// Generic bone config validation for every bone-valued key.
	for entry in node.config {
		if !is_bone_config_key(entry.key) do continue
		value, ok := Value_As_String(entry.value)
		if !ok do continue
		required := entry.key != "parent_bone" && node.type_name != "Ground Query"
		compile_check_bone(ctx, graph, node.id, node.type_name, entry.key, value, required)
	}

	switch def.kind {
	case .Clip_Player:
		name := node_config_string(graph, node.id, "clip")
		if len(name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "clip",
				"Clip Player needs a clip name")
		} else {
			id: u64
			has_id := false
			if ctx.options.resolver.resolve_clip != nil {
				found_id, found := ctx.options.resolver.resolve_clip(
					ctx.options.resolver.user, name)
				if !found {
					compile_add_diag(ctx, .Error, .Unresolved_Clip, node.id, node.type_name,
						"clip", fmt.tprintf("Clip %q is not available for the bound skeleton",
							name))
				} else {
					id = found_id
					has_id = true
				}
			}
			if program_find_clip(program, name) < 0 {
				if compile_budget(ctx, len(program.clips), ANIM_COMPILE_MAX_CLIPS,
					node.id, node.type_name, "clip") {
					append(&program.clips, Program_Clip{
						node        = node_index,
						name        = strings.clone(name),
						id          = id,
						has_id      = has_id,
						loop        = node_config_bool(graph, node.id, "loop", true),
						speed       = node_config_float(graph, node.id, "speed", 1),
						start_phase = node_config_float(graph, node.id, "start_phase", 0),
						mirror      = node_config_bool(graph, node.id, "mirror", false),
						root_lock   = node_config_bool(graph, node.id, "root_lock", false),
					})
				}
			}
		}

	case .Pose_Evaluator:
		name := node_config_string(graph, node.id, "pose")
		if len(name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "pose",
				"Pose Evaluator needs a pose asset name")
		}

	case .State_Machine:
		compile_state_machine(ctx, graph, program, node, node_index)

	case .State:
		name := node_config_string(graph, node.id, "name")
		if len(name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "name",
				"State needs a non-empty name")
		}

	case .Transition:
		// Config is validated when the transition is attached to a machine.
		_ = graph

	case .Pose_Graph:
		compile_pose_graph(ctx, graph, program, node, node_index)

	case .Save_Cached_Pose:
		name := node_config_string(graph, node.id, "name")
		if len(name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "name",
				"Save Cached Pose needs a name")
		} else {
			exists := false
			for cached in program.cached_poses {
				if cached.name == name {
					exists = true
					compile_add_diag(ctx, .Error, .Duplicate_Cached_Pose, node.id,
						node.type_name, "name",
						fmt.tprintf("Cached pose %q is saved more than once", name))
					break
				}
			}
			if !exists {
				if compile_budget(ctx, len(program.cached_poses), ANIM_COMPILE_MAX_CACHED,
					node.id, node.type_name, "cached pose") {
					append(&program.cached_poses, Program_Cached_Pose{
						name      = strings.clone(name),
						save_node = node_index,
					})
				}
			}
		}

	case .Use_Cached_Pose:
		name := node_config_string(graph, node.id, "name")
		if len(name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "name",
				"Use Cached Pose needs a name")
		} else {
			found := false
			for &cached in program.cached_poses {
				if cached.name != name do continue
				cached.use_count += 1
				found = true
				break
			}
			if !found {
				// Saves later in topological order still count as defined.
				for &other in graph.nodes {
					if !other.alive || other.type_name != "Save Cached Pose" do continue
					if node_config_string(graph, other.id, "name") == name {
						found = true
						break
					}
				}
			}
			if !found {
				compile_add_diag(ctx, .Error, .Unknown_Cached_Pose, node.id, node.type_name,
					"name", fmt.tprintf("Cached pose %q is never saved", name))
			}
		}

	case .Blend_1D, .Blend_2D:
		sample_count := 0
		port_id := input_port_for(graph, node.id, "Samples")
		if port_id.index != 0 {
			for wire in graph.wires {
				if !wire.alive || wire.to_node != node.id || wire.to_port != port_id do continue
				sample_count += 1
				source := Graph_Node_Of(graph, wire.from_node)
				if source == nil || source.type_name != "Blend Sample" {
					compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name,
						"Samples", "Blend samples must come from Blend Sample nodes")
				}
			}
		}
		if sample_count == 0 && port_id.index == 0 {
			compile_add_diag(ctx, .Error, .Missing_Input, node.id, node.type_name,
				"Samples", fmt.tprintf("%s needs at least one Blend Sample", node.type_name))
		}

	case .Anim_Event:
		name := node_config_string(graph, node.id, "name")
		time := node_config_float(graph, node.id, "time", 0)
		kind := node_config_string(graph, node.id, "kind", "instant")
		if len(name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "name",
				"Anim Event needs a name")
		}
		if time < 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "time",
				"Anim Event time must not be negative")
		}
		if kind != "instant" && kind != "begin" && kind != "end" {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "kind",
				fmt.tprintf("Unknown event kind %q", kind))
		}
		valid_kind := kind == "instant" || kind == "begin" || kind == "end"
		if len(name) > 0 && valid_kind {
			if compile_budget(ctx, len(program.events),
				ANIM_COMPILE_MAX_EVENTS, node.id, node.type_name, "event") {
				append(&program.events, Program_Event{
					node = node_index,
					name = strings.clone(name),
					time = time,
					kind = strings.clone(kind),
				})
			}
		}

	case .Sync_Group:
		group_name := node_config_string(graph, node.id, "group")
		if len(group_name) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "group",
				"Sync Group needs a group name")
		} else {
			leader := node_config_bool(graph, node.id, "leader", true)
			index := -1
			for &group, i in program.sync_groups {
				if group.group == group_name {
					index = i
					break
				}
			}
			if index < 0 {
				if compile_budget(ctx, len(program.sync_groups),
					ANIM_COMPILE_MAX_SYNC_GROUPS, node.id, node.type_name, "sync group") {
					append(&program.sync_groups, Program_Sync_Group{
						group        = strings.clone(group_name),
						first_node   = node_index,
						leader_node  = -1,
					})
					index = len(program.sync_groups) - 1
				}
			}
			if index >= 0 {
				group := &program.sync_groups[index]
				group.member_count += 1
				if leader {
					group.leader_count += 1
					group.leader_node = node_index
					if !node_is_clip_backed(graph, node.id, "Pose") {
						compile_add_diag(ctx, .Error, .Invalid_Sync_Leader, node.id,
							node.type_name, "", "A sync group leader must be clip-backed")
					}
				}
			}
		}

	case .Sync_Phase:
		// Checked after every group node has been seen.

	case .Get_Curve, .Set_Curve:
		name := node_config_string(graph, node.id, "name")
		program_add_channel(ctx, program, &program.curves, name, "float",
			node.id, node.type_name, "curve", ANIM_COMPILE_MAX_CHANNELS)

	case .Curve_Sample:
		name := node_config_string(graph, node.id, "curve")
		program_add_channel(ctx, program, &program.curves, name, "float",
			node.id, node.type_name, "curve", ANIM_COMPILE_MAX_CHANNELS)
		compile_add_query(ctx, graph, program, node, node_index)

	case .Get_Attribute, .Set_Attribute:
		name := node_config_string(graph, node.id, "name")
		type_name := node_config_string(graph, node.id, "type", "float")
		if type_name != "bool" && type_name != "int" && type_name != "float" &&
		   type_name != "vec3" && type_name != "string" {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "type",
				fmt.tprintf("Unknown attribute type %q", type_name))
		} else {
			program_add_channel(ctx, program, &program.attributes, name, type_name,
				node.id, node.type_name, "attribute", ANIM_COMPILE_MAX_CHANNELS)
		}

	case .Get_Morph_Weight, .Set_Morph_Weight:
		name := node_config_string(graph, node.id, "name")
		program_add_channel(ctx, program, &program.morphs, name, "float",
			node.id, node.type_name, "morph", ANIM_COMPILE_MAX_CHANNELS)

	case .Get_Param, .Anim_Param:
		name := node_config_string(graph, node.id, "name")
		type_name := node_config_string(graph, node.id, "type", "float")
		if type_name != "bool" && type_name != "int" && type_name != "float" &&
		   type_name != "vec2" && type_name != "vec3" {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "type",
				fmt.tprintf("Unknown parameter type %q", type_name))
		} else {
			program_register_parameter(ctx, program, name, type_name, node.id, node.type_name)
		}
		if def.kind == .Anim_Param {
			compile_add_query(ctx, graph, program, node, node_index)
		}

	case .Bone_Mask:
		bones_text := node_config_string(graph, node.id, "bones")
		bones := split_bone_list(bones_text)
		if len(bones) == 0 {
			compile_add_diag(ctx, .Error, .Missing_Bone_Config, node.id, node.type_name, "bones",
				"Bone Mask requires at least one bone")
			free_bone_list(&bones)
		} else {
			for bone in bones {
				compile_check_bone(ctx, graph, node.id, node.type_name, "bones", bone, true)
			}
			if compile_budget(ctx, len(program.bone_masks), ANIM_COMPILE_MAX_BONE_MASKS,
				node.id, node.type_name, "bone mask") {
				append(&program.bone_masks, Program_Bone_Mask{node = node_index, bones = bones})
			} else {
				free_bone_list(&bones)
			}
		}

	case .Socket_Transform:
		socket := node_config_string(graph, node.id, "socket")
		if len(socket) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "socket",
				"Socket Transform needs a socket name")
		}
		compile_add_query(ctx, graph, program, node, node_index)

	case .Bone_Transform:
		// Bone config is checked by the generic pass.
		compile_add_query(ctx, graph, program, node, node_index)

	case .Add, .Subtract, .Multiply, .Divide, .Negate, .Abs, .Clamp, .Lerp, .Select,
	     .And, .Or, .Not, .Equal, .Less, .Greater, .Make_Vec2, .Break_Vec2,
	     .Make_Vec3, .Break_Vec3, .Vector_Add, .Vector_Subtract, .Vector_Scale,
	     .Dot, .Cross, .Length, .Distance, .Normalize, .Quat_Multiply, .Quat_Slerp,
	     .Euler_Angles, .Clamp_Angle, .Constant_Float, .Constant_Bool, .Constant_Int,
	     .Constant_Vec2, .Constant_Vec3, .Constant_String,
	     .Anim_Output, .Pose_Input, .Pose_Output, .Reference_Pose, .Blend_Sample,
	     .Blend_Bool, .Layered_Blend, .Additive_Blend, .Mirror_Pose, .Pose_Blend,
	     .Extract_Root_Motion, .Scale_Root_Motion, .Apply_Root_Motion, .Morph_Pose,
	     .Bone_Pose_Get, .Bone_Pose_Set, .Transform_Bone, .Rotate_Bone, .Translate_Bone,
	     .Scale_Bone, .Copy_Bone, .Parent_Constraint, .Pose_Space_Convert,
	     .Make_Transform, .Break_Transform, .Two_Bone_IK, .FABRIK, .CCD,
	     .Full_Body_IK, .Full_Body_IK_Collision, .Foot_IK, .Hand_IK, .Spline_IK,
	     .Twist_Distribution, .Look_At, .Multi_Bone_Look_At, .Aim_Offset,
	     .Spring_Bone, .Inertia, .Wind, .Physics_Pose, .Spline_Follow,
	     .Line_Trace, .Sphere_Trace, .Ground_Query, .Spline_Sample, .Joint_Limit,
	     .Bone_Length, .Debug_Draw:
		// Chain-bearing nodes add their chain table; queries add a query binding.
		if key := chain_config_of(def.kind); len(key) > 0 {
			text := node_config_string(graph, node.id, key, "")
			if len(text) > 0 {
				bones := split_bone_list(text)
				if len(bones) > 0 {
					for bone in bones {
						compile_check_bone(ctx, graph, node.id, node.type_name, key, bone, true)
					}
					if compile_budget(ctx, len(program.chains), ANIM_COMPILE_MAX_CHAINS,
						node.id, node.type_name, "chain") {
						append(&program.chains, Program_Chain{node = node_index, bones = bones})
					} else {
						free_bone_list(&bones)
					}
				} else {
					free_bone_list(&bones)
					compile_add_diag(ctx, .Error, .Missing_Bone_Config, node.id,
						node.type_name, key,
						fmt.tprintf("%s needs a bone chain in %s", node.type_name, key))
				}
			} else if chain_required_for(def.kind) {
				compile_add_diag(ctx, .Error, .Missing_Bone_Config, node.id, node.type_name,
					key, fmt.tprintf("%s needs a bone chain in %s", node.type_name, key))
			}
		}
		if query_kind_of(def.kind) {
			compile_add_query(ctx, graph, program, node, node_index)
		}
	}
}

@(private)
compile_add_query :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
	program: ^Compiled_Program,
	node: ^Graph_Node,
	node_index: int,
) {
	def := Anim_Catalog_Find(ctx.catalog, node.type_name)
	if def == nil do return
	channel := node_config_string(graph, node.id, query_channel_key(def.kind), "")
	if !compile_budget(ctx, len(program.queries), ANIM_COMPILE_MAX_QUERIES,
		node.id, node.type_name, "query") {
		return
	}
	append(&program.queries, Program_Query{
		node    = node_index,
		kind    = strings.clone(node.type_name),
		channel = strings.clone(channel),
	})
}

@(private)
chain_config_of :: proc(kind: Anim_Node_Kind) -> string {
	#partial switch kind {
	case .FABRIK, .CCD, .Spline_IK, .Twist_Distribution, .Multi_Bone_Look_At,
	     .Spring_Bone, .Inertia, .Wind, .Spline_Follow:
		return "chain"
	}
	return ""
}

@(private)
chain_required_for :: proc(kind: Anim_Node_Kind) -> bool {
	#partial switch kind {
	case .FABRIK, .CCD, .Spline_IK, .Twist_Distribution, .Multi_Bone_Look_At,
	     .Spring_Bone, .Inertia, .Wind, .Spline_Follow:
		return true
	}
	return false
}

@(private)
query_kind_of :: proc(kind: Anim_Node_Kind) -> bool {
	#partial switch kind {
	case .Line_Trace, .Sphere_Trace, .Ground_Query, .Spline_Sample,
	     .Socket_Transform, .Bone_Transform, .Anim_Param, .Curve_Sample:
		return true
	}
	return false
}

@(private)
query_channel_key :: proc(kind: Anim_Node_Kind) -> string {
	#partial switch kind {
	case .Line_Trace, .Sphere_Trace: return "channel"
	case .Ground_Query:             return "bone"
	case .Spline_Sample:            return "spline"
	case .Socket_Transform:         return "socket"
	case .Bone_Transform:           return "bone"
	case .Anim_Param:               return "name"
	case .Curve_Sample:             return "curve"
	}
	return ""
}

@(private)
compile_state_machine :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
	program: ^Compiled_Program,
	node: ^Graph_Node,
	node_index: int,
) {
	state_names := make(map[string]Graph_Node_ID)
	defer delete(state_names)

	states_port := input_port_for(graph, node.id, "States")
	if states_port.index != 0 {
		for wire in graph.wires {
			if !wire.alive || wire.to_node != node.id || wire.to_port != states_port do continue
			source := Graph_Node_Of(graph, wire.from_node)
			if source == nil || source.type_name != "State" {
				source_type := source != nil ? source.type_name : ""
				compile_add_diag(ctx, .Error, .Invalid_State_Reference, wire.from_node,
					source_type, "States", "State Machine states must come from State nodes")
				continue
			}
			name := node_config_string(graph, source.id, "name")
			if len(name) == 0 do continue
			if previous, duplicate := state_names[name]; duplicate {
				_ = previous
				compile_add_diag(ctx, .Error, .Duplicate_State, source.id, source.type_name,
					"name", fmt.tprintf("State %q is defined more than once", name))
				continue
			}
			state_names[name] = source.id
			if compile_budget(ctx, len(program.states), ANIM_COMPILE_MAX_STATES,
				source.id, source.type_name, "state") {
				append(&program.states, Program_State{
					machine = node_index,
					node    = program_node_index(program, source.id),
					name    = strings.clone(name),
					speed   = node_config_float(graph, source.id, "speed", 1),
				})
			}
		}
	}
	if len(state_names) == 0 {
		compile_add_diag(ctx, .Error, .Missing_State_Machine_States, node.id, node.type_name,
			"States", "State Machine has no states")
	}

	default_state := node_config_string(graph, node.id, "default_state")
	if len(state_names) > 0 {
		if _, found := state_names[default_state]; len(default_state) == 0 || !found {
			compile_add_diag(ctx, .Error, .Unknown_Default_State, node.id, node.type_name,
				"default_state", fmt.tprintf("Default state %q is not a state of this machine",
					default_state))
		}
	}

	trans_port := input_port_for(graph, node.id, "Transitions")
	if trans_port.index != 0 {
		for wire in graph.wires {
			if !wire.alive || wire.to_node != node.id || wire.to_port != trans_port do continue
			tr_node := Graph_Node_Of(graph, wire.from_node)
			if tr_node == nil || tr_node.type_name != "Transition" {
				tr_type := tr_node != nil ? tr_node.type_name : ""
				compile_add_diag(ctx, .Error, .Invalid_Transition, wire.from_node, tr_type,
					"Transitions", "State Machine transitions must come from Transition nodes")
				continue
			}
			tr_index := program_node_index(program, tr_node.id)
			if tr_index < 0 do continue
			from := node_config_string(graph, tr_node.id, "from", "")
			to := node_config_string(graph, tr_node.id, "to", "")
			any_state := node_config_bool(graph, tr_node.id, "any_state", false)
			op := node_config_string(graph, tr_node.id, "op", "bool")
			param := node_config_string(graph, tr_node.id, "param", "")
			threshold := node_config_float(graph, tr_node.id, "threshold", 0)
			range_min := node_config_float(graph, tr_node.id, "range_min", 0)
			range_max := node_config_float(graph, tr_node.id, "range_max", 1)
			duration := node_config_float(graph, tr_node.id, "duration", 0.15)

			if op != "bool" && op != "greater" && op != "less" && op != "equal" &&
			   op != "not_equal" && op != "range" && op != "trigger" {
				compile_add_diag(ctx, .Error, .Invalid_Transition, tr_node.id, tr_node.type_name,
					"op", fmt.tprintf("Unknown transition comparison %q", op))
			}
			if len(param) == 0 {
				compile_add_diag(ctx, .Error, .Invalid_Transition, tr_node.id, tr_node.type_name,
					"param", "Transition needs a parameter name")
			}
			if duration < 0 {
				compile_add_diag(ctx, .Error, .Invalid_Config, tr_node.id, tr_node.type_name,
					"duration", "Transition duration must not be negative")
			}
			if op == "range" && range_min > range_max {
				compile_add_diag(ctx, .Error, .Invalid_Config, tr_node.id, tr_node.type_name,
					"range_min", "Transition range minimum exceeds maximum")
			}
			if len(state_names) > 0 {
				if !any_state {
					if _, found := state_names[from]; !found {
						compile_add_diag(ctx, .Error, .Invalid_Transition, tr_node.id,
							tr_node.type_name, "from",
							fmt.tprintf("Transition source state %q is not in the machine", from))
					}
				}
				if _, found := state_names[to]; !found {
					compile_add_diag(ctx, .Error, .Invalid_Transition, tr_node.id,
						tr_node.type_name, "to",
						fmt.tprintf("Transition target state %q is not in the machine", to))
				}
			}
			if len(param) > 0 {
				param_kind := (op == "bool" || op == "trigger") ? "bool" : "float"
				program_register_parameter(ctx, program, param, param_kind, tr_node.id,
					tr_node.type_name)
			}
			if compile_budget(ctx, len(program.transitions), ANIM_COMPILE_MAX_TRANSITIONS,
				tr_node.id, tr_node.type_name, "transition") {
				append(&program.transitions, Program_Transition{
					machine   = node_index,
					node      = tr_index,
					from      = strings.clone(from),
					to        = strings.clone(to),
					any_state = any_state,
					op        = strings.clone(op),
					param     = strings.clone(param),
					threshold = threshold,
					range_min = range_min,
					range_max = range_max,
					duration  = duration,
				})
			}
		}
	}

	// Unreachable states are a warning: they still compile but never run.
	if len(default_state) > 0 {
		if _, found := state_names[default_state]; found {
			reachable := make(map[string]bool)
			defer delete(reachable)
			reachable[default_state] = true
			changed := true
			for changed {
				changed = false
				for tr in program.transitions {
					if tr.machine != node_index do continue
					if tr.any_state {
						if !reachable[tr.to] {reachable[tr.to] = true; changed = true}
					} else if reachable[tr.from] && !reachable[tr.to] {
						reachable[tr.to] = true
						changed = true
					}
				}
			}
			for state in program.states {
				if state.machine != node_index do continue
				if reachable[state.name] do continue
				source_id: Graph_Node_ID
				state_type := "State"
				if state.node >= 0 && state.node < len(program.nodes) {
					source_id = program.nodes[state.node].source_id
					state_type = program.nodes[state.node].type_name
				}
				if id, exists := state_names[state.name]; exists do source_id = id
				compile_add_diag(ctx, .Warning, .Unreachable_State, source_id, state_type,
					"", fmt.tprintf("State %q is not reachable from the default state",
						state.name))
			}
		}
	}
}

@(private)
compile_pose_graph :: proc(
	ctx: ^compile_ctx,
	graph: ^Graph,
	program: ^Compiled_Program,
	node: ^Graph_Node,
	node_index: int,
) {
	name := node_config_string(graph, node.id, "rig")
	if len(name) == 0 {
		compile_add_diag(ctx, .Error, .Unresolved_Rig, node.id, node.type_name, "rig",
			"Pose Graph needs a Rig graph name")
		return
	}
	for stacked in ctx.rig_stack {
		if stacked == name {
			compile_add_diag(ctx, .Error, .Recursive_Rig, node.id, node.type_name, "rig",
				fmt.tprintf("Rig graph %q recursively invokes itself", name))
			return
		}
	}
	program_index := -1
	for ref in program.rig_refs {
		if ref.name == name {
			program_index = ref.program_index
			break
		}
	}
	if program_index < 0 {
		if ctx.options.resolver.resolve_rig == nil {
			compile_add_diag(ctx, .Error, .Unresolved_Rig, node.id, node.type_name, "rig",
				fmt.tprintf("No Rig resolver is available for %q", name))
			return
		}
		child := ctx.options.resolver.resolve_rig(ctx.options.resolver.user, name)
		if child == nil {
			compile_add_diag(ctx, .Error, .Unresolved_Rig, node.id, node.type_name, "rig",
				fmt.tprintf("Rig graph %q could not be resolved", name))
			return
		}
		if !Type_Matches(child.kind_name, ANIM_KIND_RIG) {
			compile_add_diag(ctx, .Error, .Invalid_Rig_Kind, node.id, node.type_name, "rig",
				fmt.tprintf("%q is not a Rig graph (kind %q)", name, child.kind_name))
			return
		}
		if len(ctx.rig_stack) >= ANIM_COMPILE_MAX_RIG_DEPTH {
			compile_add_diag(ctx, .Error, .Budget_Exceeded, node.id, node.type_name, "rig",
				"Rig graph nesting exceeds the compiled depth limit")
			return
		}
		append(&ctx.rig_stack, name)
		child_program, child_ok := compile_graph_into(ctx, child, .Rig, len(ctx.rig_stack))
		resize(&ctx.rig_stack, len(ctx.rig_stack) - 1)
		if !child_ok {
			program_free_internal(&child_program)
			return
		}
		if !compile_budget(ctx, len(program.rig_programs), ANIM_COMPILE_MAX_RIG_PROGRAMS,
			node.id, node.type_name, "rig program") {
			program_free_internal(&child_program)
			return
		}
		if child_program.cpu_required do program.cpu_required = true
		append(&program.rig_programs, child_program)
		program_index = len(program.rig_programs) - 1
	}
	append(&program.rig_refs, Program_Rig_Ref{
		node          = node_index,
		name          = strings.clone(name),
		program_index = program_index,
	})
}

@(private)
compile_finalize_sync :: proc(ctx: ^compile_ctx, graph: ^Graph, program: ^Compiled_Program) {
	for group in program.sync_groups {
		first_id: Graph_Node_ID
		first_type := "Sync Group"
		if group.first_node >= 0 && group.first_node < len(program.nodes) {
			first_id = program.nodes[group.first_node].source_id
			first_type = program.nodes[group.first_node].type_name
		}
		if group.leader_count == 0 {
			compile_add_diag(ctx, .Error, .Missing_Sync_Leader, first_id, first_type, "leader",
				fmt.tprintf("Sync group %q has no leader", group.group))
		} else if group.leader_count > 1 {
			leader_id := first_id
			leader_type := first_type
			if group.leader_node >= 0 && group.leader_node < len(program.nodes) {
				leader_id = program.nodes[group.leader_node].source_id
				leader_type = program.nodes[group.leader_node].type_name
			}
			compile_add_diag(ctx, .Error, .Multiple_Sync_Leaders, leader_id, leader_type,
				"leader", fmt.tprintf("Sync group %q has more than one leader",
					group.group))
		}
	}
	for &node in graph.nodes {
		if !node.alive || node.type_name != "Sync Phase" do continue
		group := node_config_string(graph, node.id, "group")
		if len(group) == 0 {
			compile_add_diag(ctx, .Error, .Invalid_Config, node.id, node.type_name, "group",
				"Sync Phase needs a group name")
			continue
		}
		found := false
		for existing in program.sync_groups {
			if existing.group == group {found = true; break}
		}
		if !found {
			compile_add_diag(ctx, .Error, .Invalid_Sync_Group, node.id, node.type_name, "group",
				fmt.tprintf("Sync Phase references unknown group %q", group))
		}
	}
}
