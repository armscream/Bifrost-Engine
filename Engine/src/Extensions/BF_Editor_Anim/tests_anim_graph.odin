package BF_Editor_Anim

import "core:testing"

import BG "../../Modules/BF_Graph"
import NG "../../Modules/BF_UI/CalcUI/src/GUI/NodeGraph"

@(private)
test_editor_model :: proc(kind: string) -> NG.Node_Graph {
	graph: NG.Node_Graph
	NG.Graph_Defaults(&graph)
	anim_register_catalog(&graph, kind)
	_ = NG.Graph_Set_Kind(&graph, kind)
	graph.policy.type_compatible = anim_type_compatible
	graph.policy.allow_cycles = false
	return graph
}

@(private)
test_editor_node :: proc(t: ^testing.T, graph: ^NG.Node_Graph, type_name: string) -> NG.Graph_Node_ID {
	id := NG.Graph_Add_Typed_Node(graph, type_name, {0, 0})
	if id.index == 0 do testing.fail_now(t, "the animation graph node could not be added")
	return id
}

@(private)
test_editor_port :: proc(
	graph: ^NG.Node_Graph,
	node_id: NG.Graph_Node_ID,
	name: string,
	direction: NG.Graph_Port_Direction,
) -> NG.Graph_Port_ID {
	node := NG.Node_Graph_Node_Of(graph, node_id)
	if node == nil do return NG.INVALID_GRAPH_PORT_ID
	for &port in node.ports {
		if !port.alive || port.name != name do continue
		if direction == .Input && port.direction != .Input && port.direction != .Both do continue
		if direction == .Output && port.direction != .Output && port.direction != .Both do continue
		return port.id
	}
	return NG.INVALID_GRAPH_PORT_ID
}

@(private)
test_editor_wire :: proc(
	t: ^testing.T,
	graph: ^NG.Node_Graph,
	from, to: NG.Graph_Node_ID,
	from_name, to_name: string,
) {
	from_port := test_editor_port(graph, from, from_name, .Output)
	to_port := test_editor_port(graph, to, to_name, .Input)
	if from_port.index == 0 || to_port.index == 0 {
		testing.fail_now(t, "the animation graph node is missing a port")
	}
	if NG.Graph_Connect(graph, from, from_port, to, to_port, {}).index == 0 {
		testing.fail_now(t, "the animation graph wire could not be connected")
	}
}

@(private)
Test_Editor_Rig :: struct {
	rig: ^BG.Graph,
}

@(private)
test_editor_resolve_rig :: proc(user: rawptr, name: string) -> ^BG.Graph {
	res := cast(^Test_Editor_Rig)user
	if res == nil || name != "look_at" do return nil
	return res.rig
}

@(private)
test_editor_rig_text :: proc(t: ^testing.T) -> string {
	graph := test_editor_model(BG.ANIM_KIND_RIG)
	defer NG.Graph_Free_Storage(&graph)
	input := test_editor_node(t, &graph, "Pose Input")
	look := test_editor_node(t, &graph, "Look At")
	target := test_editor_node(t, &graph, "Vector3 Input")
	output := test_editor_node(t, &graph, "Pose Output")
	NG.Graph_Set_Config_Value(&graph, look, "bone", NG.Graph_Value("head"))
	test_editor_wire(t, &graph, input, look, "Pose", "Pose")
	test_editor_wire(t, &graph, target, look, "Value", "Target Position")
	test_editor_wire(t, &graph, look, output, "Pose", "Pose")
	return NG.Graph_Save(&graph, true)
}

@(test)
test_editor_anim_catalog_filters_by_kind :: proc(t: ^testing.T) {
	animation := test_editor_model(BG.ANIM_KIND_ANIMATION)
	defer NG.Graph_Free_Storage(&animation)
	rig := test_editor_model(BG.ANIM_KIND_RIG)
	defer NG.Graph_Free_Storage(&rig)

	testing.expect(t, NG.Graph_Find_Kind(&animation, BG.ANIM_KIND_ANIMATION) >= 0,
		"the Animation kind is registered")
	testing.expect(t, NG.Graph_Find_Kind(&rig, BG.ANIM_KIND_RIG) >= 0,
		"the Rig kind is registered")

	for name in ([]string{
		"Anim Output", "State Machine", "State", "Transition", "Pose Graph",
		"Clip Player", "Blend 1D", "Blend 2D", "Blend Bool", "Layered Blend",
		"Save Cached Pose", "Use Cached Pose", "Sync Group", "Anim Event",
		"Extract Root Motion", "Scale Root Motion", "Get Curve", "Set Attribute",
		"Get Morph Weight", "Set Morph Weight", "Get Param", "Add", "Lerp",
		"Make Vector3", "Quat Slerp",
	}) {
		testing.expectf(t, NG.Graph_Find_Type(&animation, name) >= 0,
			"Animation registers %s", name)
		testing.expectf(t, NG.Graph_Kind_Allows_Type(&animation, name),
			"Animation allows %s", name)
	}
	testing.expect(t, !NG.Graph_Kind_Allows_Type(&animation, "Look At"),
		"Animation filters Rig-only Look At")
	testing.expect(t, !NG.Graph_Kind_Allows_Type(&animation, "Pose Input"),
		"Animation filters Rig-only Pose Input")
	testing.expect(t, !NG.Graph_Kind_Allows_Type(&animation, "Log"),
		"Animation filters Script nodes")

	for name in ([]string{
		"Pose Input", "Pose Output", "Look At", "Multi Bone Look At", "Two Bone IK",
		"Foot IK", "Hand IK", "Bone Mask", "Transform Bone", "Joint Limit",
		"Ground Query", "Physics Pose", "Debug Draw", "Make Vector3", "Add",
	}) {
		testing.expectf(t, NG.Graph_Find_Type(&rig, name) >= 0, "Rig registers %s", name)
		testing.expectf(t, NG.Graph_Kind_Allows_Type(&rig, name), "Rig allows %s", name)
	}
	testing.expect(t, !NG.Graph_Kind_Allows_Type(&rig, "Clip Player"),
		"Rig filters Animation-only Clip Player")
	testing.expect(t, !NG.Graph_Kind_Allows_Type(&rig, "Pose Graph"),
		"Rig filters Animation-only Pose Graph")

	animation_node := NG.Graph_Add_Typed_Node(&animation, "Clip Player", {0, 0})
	testing.expect(t, animation_node.index != 0, "Animation can create Clip Player")
	testing.expect(t, NG.Graph_Add_Typed_Node(&animation, "Look At", {0, 0}).index == 0,
		"Animation rejects Rig-only Look At")
	testing.expect(t, anim_type_compatible(nil, "pose", "float") == false,
		"pose pins do not connect to floats")
	testing.expect(t, anim_type_compatible(nil, "", "float"),
		"variant pins connect to typed pins")
}

@(test)
test_editor_rig_graph_round_trip_and_compile :: proc(t: ^testing.T) {
	text := test_editor_rig_text(t)
	defer delete(text)

	parsed: BG.Graph
	defer BG.Graph_Free(&parsed)
	testing.expect(t, BG.Graph_Parse_Text(&parsed, text), "the saved rig graph parses")
	testing.expect_value(t, parsed.kind_name, BG.ANIM_KIND_RIG)
	result := BG.Compile_Graph(&parsed)
	defer BG.Compile_Result_Free(&result)
	testing.expect(t, result.ok, "the saved rig graph compiles")
	testing.expect_value(t, result.program.kind, BG.Anim_Graph_Kind.Rig)
	found_look_at := false
	for node in result.program.nodes {
		if node.kind == .Look_At do found_look_at = true
	}
	testing.expect(t, found_look_at, "Look At survives save/load/compile")
}

@(test)
test_editor_animation_graph_round_trip_validate_with_pose_graph :: proc(t: ^testing.T) {
	// Parse the Rig fixture once so the Pose Graph node can resolve it.
	rig_text := test_editor_rig_text(t)
	defer delete(rig_text)
	rig_graph: BG.Graph
	defer BG.Graph_Free(&rig_graph)
	testing.expect(t, BG.Graph_Parse_Text(&rig_graph, rig_text), "the rig fixture parses")

	graph := test_editor_model(BG.ANIM_KIND_ANIMATION)
	defer NG.Graph_Free_Storage(&graph)

	idle := test_editor_node(t, &graph, "Clip Player")
	NG.Graph_Set_Config_Value(&graph, idle, "clip", NG.Graph_Value("Idle"))
	run := test_editor_node(t, &graph, "Clip Player")
	NG.Graph_Set_Config_Value(&graph, run, "clip", NG.Graph_Value("Run"))

	sample_idle := test_editor_node(t, &graph, "Blend Sample")
	NG.Graph_Set_Config_Value(&graph, sample_idle, "threshold", NG.Graph_Value(f32(0)))
	test_editor_wire(t, &graph, idle, sample_idle, "Pose", "Pose")
	sample_run := test_editor_node(t, &graph, "Blend Sample")
	NG.Graph_Set_Config_Value(&graph, sample_run, "threshold", NG.Graph_Value(f32(100)))
	test_editor_wire(t, &graph, run, sample_run, "Pose", "Pose")

	speed := test_editor_node(t, &graph, "Get Param")
	NG.Graph_Set_Config_Value(&graph, speed, "name", NG.Graph_Value("speed"))
	NG.Graph_Set_Config_Value(&graph, speed, "type", NG.Graph_Value("float"))
	blend := test_editor_node(t, &graph, "Blend 1D")
	test_editor_wire(t, &graph, speed, blend, "Value", "Value")
	test_editor_wire(t, &graph, sample_idle, blend, "Sample", "Samples")
	test_editor_wire(t, &graph, sample_run, blend, "Sample", "Samples")

	state_idle := test_editor_node(t, &graph, "State")
	NG.Graph_Set_Config_Value(&graph, state_idle, "name", NG.Graph_Value("Idle"))
	test_editor_wire(t, &graph, blend, state_idle, "Pose", "Pose")
	state_run := test_editor_node(t, &graph, "State")
	NG.Graph_Set_Config_Value(&graph, state_run, "name", NG.Graph_Value("Run"))
	test_editor_wire(t, &graph, run, state_run, "Pose", "Pose")

	machine := test_editor_node(t, &graph, "State Machine")
	NG.Graph_Set_Config_Value(&graph, machine, "default_state", NG.Graph_Value("Idle"))
	test_editor_wire(t, &graph, state_idle, machine, "State", "States")
	test_editor_wire(t, &graph, state_run, machine, "State", "States")
	transition := test_editor_node(t, &graph, "Transition")
	NG.Graph_Set_Config_Value(&graph, transition, "from", NG.Graph_Value("Idle"))
	NG.Graph_Set_Config_Value(&graph, transition, "to", NG.Graph_Value("Run"))
	NG.Graph_Set_Config_Value(&graph, transition, "op", NG.Graph_Value("bool"))
	NG.Graph_Set_Config_Value(&graph, transition, "param", NG.Graph_Value("grounded"))
	NG.Graph_Set_Config_Value(&graph, transition, "threshold", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, transition, "duration", NG.Graph_Value(f32(0.2)))
	test_editor_wire(t, &graph, transition, machine, "Transition", "Transitions")

	pose_graph := test_editor_node(t, &graph, "Pose Graph")
	NG.Graph_Set_Config_Value(&graph, pose_graph, "rig", NG.Graph_Value("look_at"))
	test_editor_wire(t, &graph, machine, pose_graph, "Pose", "Pose")
	output := test_editor_node(t, &graph, "Anim Output")
	test_editor_wire(t, &graph, pose_graph, output, "Pose", "Pose")

	text := NG.Graph_Save(&graph, true)
	defer delete(text)

	parsed: BG.Graph
	defer BG.Graph_Free(&parsed)
	testing.expect(t, BG.Graph_Parse_Text(&parsed, text), "the saved animation graph parses")
	testing.expect_value(t, parsed.kind_name, BG.ANIM_KIND_ANIMATION)

	res := Test_Editor_Rig{rig = &rig_graph}
	options := BG.Compile_Options {
		resolver = BG.Compile_Resolver{
			user        = &res,
			resolve_rig = test_editor_resolve_rig,
		},
	}
	result := BG.Compile_Graph(&parsed, options)
	defer BG.Compile_Result_Free(&result)
	testing.expect(t, result.ok, "the saved locomotion graph validates and compiles")
	testing.expect_value(t, len(result.program.states), 2)
	testing.expect_value(t, len(result.program.transitions), 1)
	testing.expect_value(t, len(result.program.rig_programs), 1)
	if len(result.program.rig_programs) == 1 {
		rig_program := &result.program.rig_programs[0]
		found_look_at := false
		for node in rig_program.nodes {
			if node.kind == .Look_At do found_look_at = true
		}
		testing.expect(t, found_look_at, "the Pose Graph embeds the compiled Look At rig")
	}
	if len(result.program.transitions) == 1 {
		tr := result.program.transitions[0]
		testing.expect_value(t, tr.from, "Idle")
		testing.expect_value(t, tr.to, "Run")
		testing.expect_value(t, tr.op, "bool")
		testing.expect(t, tr.duration > 0.19 && tr.duration < 0.21,
			"config values round-trip through CalcUI save/load")
	}

	// Reloading into a fresh editor model keeps the nodes, wires and config.
	reloaded := test_editor_model(BG.ANIM_KIND_ANIMATION)
	defer NG.Graph_Free_Storage(&reloaded)
	testing.expect(t, NG.Graph_Load_Into(&reloaded, text, true), "the text loads into CalcUI")
	testing.expect_value(t, NG.Graph_Kind_Name(&reloaded), BG.ANIM_KIND_ANIMATION)
	live_nodes := 0
	live_wires := 0
	for &node in reloaded.nodes do if node.alive do live_nodes += 1
	for &wire in reloaded.wires do if wire.alive do live_wires += 1
	testing.expect(t, live_nodes >= 10, "the reloaded graph keeps its nodes")
	testing.expect(t, live_wires >= 8, "the reloaded graph keeps its wires")
}
