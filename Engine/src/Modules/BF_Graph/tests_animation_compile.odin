package BF_Graph

import "core:strings"
import "core:testing"

@(private)
test_anim_graph :: proc(kind: string) -> Graph {
	graph: Graph
	graph.kind_name = strings.clone(kind)
	return graph
}

@(private)
test_anim_node :: proc(t: ^testing.T, graph: ^Graph, type_name: string) -> Graph_Node_ID {
	id := Graph_Add_Anim_Node(graph, Animation_Catalog(), type_name)
	if id.index == 0 do testing.fail_now(t, "the animation node could not be added")
	return id
}

@(private)
test_anim_wire :: proc(
	t: ^testing.T,
	graph: ^Graph,
	from_node: Graph_Node_ID,
	from_name: string,
	to_node: Graph_Node_ID,
	to_name: string,
) {
	from := Graph_Find_Port(graph, from_node, from_name, .Output)
	to := Graph_Find_Port(graph, to_node, to_name, .Input)
	if from.index == 0 || to.index == 0 {
		testing.fail_now(t, "the animation node is missing a port")
	}
	if Graph_Connect(graph, from_node, from, to_node, to).index == 0 {
		testing.fail_now(t, "the animation wire could not be connected")
	}
}

@(private)
test_anim_cfg :: proc(
	graph: ^Graph,
	node: Graph_Node_ID,
	key: string,
	value: Graph_Value,
) {
	Graph_Set_Config_Value(graph, node, key, value)
}

@(private)
Test_Rig_Resolver :: struct {
	rig:      ^Graph,
	clip_ok:  bool,
	clip_id:  u64,
	bone_ok:  bool,
	bone:     string,
}

@(private)
test_resolve_clip :: proc(user: rawptr, name: string) -> (id: u64, found: bool) {
	res := cast(^Test_Rig_Resolver)user
	if name == "Idle" {return 11, true}
	if name == "Run" {return 12, true}
	if res != nil && res.clip_ok && name == "Custom" {return res.clip_id, true}
	return 0, false
}

@(private)
test_resolve_bone :: proc(user: rawptr, name: string) -> bool {
	res := cast(^Test_Rig_Resolver)user
	if res == nil {return true}
	if len(res.bone) > 0 && name == res.bone {return true}
	return name == "head" || name == "neck" || name == "spine" || name == "foot" ||
		name == "pelvis" || name == "hip" || name == "hand"
}

@(private)
test_resolve_rig :: proc(user: rawptr, name: string) -> ^Graph {
	res := cast(^Test_Rig_Resolver)user
	if res == nil || name != "look_at" {return nil}
	return res.rig
}

@(private)
test_make_look_at_rig :: proc() -> Graph {
	rig := test_anim_graph(ANIM_KIND_RIG)
	input := test_anim_node_test(&rig, "Pose Input")
	look := test_anim_node_test(&rig, "Look At")
	target := test_anim_node_test(&rig, "Vector3 Input")
	output := test_anim_node_test(&rig, "Pose Output")
	test_anim_cfg(&rig, look, "bone", Graph_Value("head"))
	test_wire_test(&rig, input, "Pose", look, "Pose")
	test_wire_test(&rig, target, "Value", look, "Target Position")
	test_wire_test(&rig, look, "Pose", output, "Pose")
	return rig
}

// test_anim_node_test / test_wire_test are non-failing helpers for fixtures
// built outside the main test procedure.
@(private)
test_anim_node_test :: proc(graph: ^Graph, type_name: string) -> Graph_Node_ID {
	return Graph_Add_Anim_Node(graph, Animation_Catalog(), type_name)
}

@(private)
test_wire_test :: proc(
	graph: ^Graph,
	from_node: Graph_Node_ID,
	from_name: string,
	to_node: Graph_Node_ID,
	to_name: string,
) {
	from := Graph_Find_Port(graph, from_node, from_name, .Output)
	to := Graph_Find_Port(graph, to_node, to_name, .Input)
	_ = Graph_Connect(graph, from_node, from, to_node, to)
}

@(private)
test_make_locomotion_graph :: proc() -> Graph {
	graph := test_anim_graph(ANIM_KIND_ANIMATION)

	idle := test_anim_node_test(&graph, "Clip Player")
	test_anim_cfg(&graph, idle, "clip", Graph_Value("Idle"))
	run := test_anim_node_test(&graph, "Clip Player")
	test_anim_cfg(&graph, run, "clip", Graph_Value("Run"))

	sample_idle := test_anim_node_test(&graph, "Blend Sample")
	test_anim_cfg(&graph, sample_idle, "threshold", Graph_Value(f32(0)))
	test_wire_test(&graph, idle, "Pose", sample_idle, "Pose")
	sample_run := test_anim_node_test(&graph, "Blend Sample")
	test_anim_cfg(&graph, sample_run, "threshold", Graph_Value(f32(100)))
	test_wire_test(&graph, run, "Pose", sample_run, "Pose")

	speed := test_anim_node_test(&graph, "Get Param")
	test_anim_cfg(&graph, speed, "name", Graph_Value("speed"))
	test_anim_cfg(&graph, speed, "type", Graph_Value("float"))
	grounded := test_anim_node_test(&graph, "Get Param")
	test_anim_cfg(&graph, grounded, "name", Graph_Value("grounded"))
	test_anim_cfg(&graph, grounded, "type", Graph_Value("bool"))

	blend := test_anim_node_test(&graph, "Blend 1D")
	test_wire_test(&graph, speed, "Value", blend, "Value")
	test_wire_test(&graph, sample_idle, "Sample", blend, "Samples")
	test_wire_test(&graph, sample_run, "Sample", blend, "Samples")

	state_idle := test_anim_node_test(&graph, "State")
	test_anim_cfg(&graph, state_idle, "name", Graph_Value("Idle"))
	test_wire_test(&graph, blend, "Pose", state_idle, "Pose")
	state_run := test_anim_node_test(&graph, "State")
	test_anim_cfg(&graph, state_run, "name", Graph_Value("Run"))
	test_wire_test(&graph, run, "Pose", state_run, "Pose")

	machine := test_anim_node_test(&graph, "State Machine")
	test_anim_cfg(&graph, machine, "default_state", Graph_Value("Idle"))
	test_wire_test(&graph, state_idle, "State", machine, "States")
	test_wire_test(&graph, state_run, "State", machine, "States")

	transition := test_anim_node_test(&graph, "Transition")
	test_anim_cfg(&graph, transition, "from", Graph_Value("Idle"))
	test_anim_cfg(&graph, transition, "to", Graph_Value("Run"))
	test_anim_cfg(&graph, transition, "op", Graph_Value("bool"))
	test_anim_cfg(&graph, transition, "param", Graph_Value("grounded"))
	test_anim_cfg(&graph, transition, "threshold", Graph_Value(f32(1)))
	test_anim_cfg(&graph, transition, "duration", Graph_Value(f32(0.15)))
	test_wire_test(&graph, transition, "Transition", machine, "Transitions")

	pose_graph := test_anim_node_test(&graph, "Pose Graph")
	test_anim_cfg(&graph, pose_graph, "rig", Graph_Value("look_at"))
	test_wire_test(&graph, machine, "Pose", pose_graph, "Pose")

	event := test_anim_node_test(&graph, "Anim Event")
	test_anim_cfg(&graph, event, "name", Graph_Value("footstep"))
	test_anim_cfg(&graph, event, "time", Graph_Value(f32(0.1)))
	test_anim_cfg(&graph, event, "kind", Graph_Value("instant"))

	output := test_anim_node_test(&graph, "Anim Output")
	test_wire_test(&graph, pose_graph, "Pose", output, "Pose")
	test_wire_test(&graph, event, "Event", output, "Events")
	return graph
}

@(test)
test_animation_catalog_and_locmotion_compile :: proc(t: ^testing.T) {
	catalog := Animation_Catalog()
	testing.expect(t, Anim_Catalog_Count(catalog) >= 80, "the animation catalog is populated")
	for name in ([]string{
		"Anim Output", "State Machine", "State", "Transition", "Pose Graph",
		"Clip Player", "Blend 1D", "Blend 2D", "Blend Bool", "Layered Blend",
		"Save Cached Pose", "Use Cached Pose", "Sync Group", "Anim Event",
		"Get Curve", "Set Attribute", "Get Morph Weight", "Set Morph Weight",
		"Pose Input", "Pose Output", "Two Bone IK", "Look At", "Multi Bone Look At",
		"Foot IK", "Transform Bone", "Bone Mask", "Extract Root Motion",
		"Scale Root Motion", "Ground Query", "Make Vector3", "Quat Slerp",
	}) {
		testing.expectf(t, Anim_Catalog_Find(catalog, name) != nil, "%s must be registered", name)
	}
	anim_def := Anim_Catalog_Find(catalog, "Anim Output")
	rig_def := Anim_Catalog_Find(catalog, "Pose Output")
	testing.expect(t, anim_def != nil && anim_def.in_animation && !anim_def.in_rig,
		"Anim Output is Animation-only")
	testing.expect(t, rig_def != nil && rig_def.in_rig && !rig_def.in_animation,
		"Pose Output is Rig-only")
	debug_def := Anim_Catalog_Find(catalog, "Debug Draw")
	testing.expect(t, debug_def != nil && debug_def.cpu_preview_only,
		"Debug Draw is cpu_preview_only")
	fbik_def := Anim_Catalog_Find(catalog, "Full Body IK (Collision)")
	testing.expect(t, fbik_def != nil && fbik_def.cpu_required,
		"collision-aware FBIK is marked cpu_required")

	graph := test_make_locomotion_graph()
	defer Graph_Free(&graph)
	rig := test_make_look_at_rig()
	defer Graph_Free(&rig)
	resolver := Test_Rig_Resolver{rig = &rig, clip_ok = true, clip_id = 99, bone = "head"}
	options := Compile_Options{
		skeleton = "Ch36",
		resolver = Compile_Resolver{
			user         = &resolver,
			resolve_clip = test_resolve_clip,
			resolve_bone = test_resolve_bone,
			resolve_rig  = test_resolve_rig,
		},
	}
	result := Compile_Graph(&graph, options)
	defer Compile_Result_Free(&result)
	testing.expect(t, result.ok, "the locomotion graph compiles")
	testing.expect_value(t, Compile_Error_Count(&result), 0)
	program := &result.program
	testing.expect_value(t, program.version, ANIM_PROGRAM_VERSION)
	testing.expect_value(t, program.kind, Anim_Graph_Kind.Animation)
	testing.expect_value(t, program.skeleton, "Ch36")
	testing.expect_value(t, len(program.states), 2)
	testing.expect_value(t, len(program.transitions), 1)
	if len(program.transitions) == 1 {
		tr := program.transitions[0]
		testing.expect_value(t, tr.from, "Idle")
		testing.expect_value(t, tr.to, "Run")
		testing.expect_value(t, tr.op, "bool")
		testing.expect_value(t, tr.param, "grounded")
		testing.expect(t, tr.duration > 0.14 && tr.duration < 0.16, "transition keeps its duration")
	}
	testing.expect_value(t, len(program.clips), 2)
	if len(program.clips) == 2 {
		testing.expect_value(t, program.clips[0].name, "Idle")
		testing.expect_value(t, program.clips[0].id, u64(11))
		testing.expect(t, program.clips[0].has_id, "clip ids resolve by name")
		testing.expect_value(t, program.clips[1].name, "Run")
		testing.expect_value(t, program.clips[1].id, u64(12))
	}
	testing.expect(t, program_find_parameter(program, "speed") >= 0, "speed parameter registered")
	testing.expect(t, program_find_parameter(program, "grounded") >= 0,
		"transition parameter registered")
	if grounded := program_find_parameter(program, "grounded"); grounded >= 0 {
		testing.expect_value(t, program.parameters[grounded].kind, "bool")
	}
	testing.expect_value(t, len(program.events), 1)
	if len(program.events) == 1 {
		testing.expect_value(t, program.events[0].name, "footstep")
		testing.expect_value(t, program.events[0].kind, "instant")
	}
	testing.expect_value(t, len(program.rig_programs), 1)
	testing.expect_value(t, len(program.rig_refs), 1)
	if len(program.rig_programs) == 1 {
		rig_program := &program.rig_programs[0]
		testing.expect_value(t, rig_program.kind, Anim_Graph_Kind.Rig)
		look_index := -1
		for node, i in rig_program.nodes {
			if node.kind == .Look_At do look_index = i
		}
		testing.expect(t, look_index >= 0, "the Look At rig node is compiled")
	}
	// Every compiled node in the runtime program has a GPU lowering.
	for node in program.nodes {
		testing.expect(t, node.gpu_lowered, "runtime nodes are GPU-lowered")
	}
}

@(test)
test_animation_compile_unknown_node_and_cpu_only :: proc(t: ^testing.T) {
	graph := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&graph)
	_ = Graph_Add_Node(&graph, "Mystery Node")
	result := Compile_Graph(&graph)
	defer Compile_Result_Free(&result)
	testing.expect(t, !result.ok, "unknown nodes fail compile")
	testing.expect(t, Compile_Has_Error(&result, .Unknown_Node_Type), "unknown type diagnostic")

	rig := test_anim_graph(ANIM_KIND_RIG)
	defer Graph_Free(&rig)
	input := test_anim_node_test(&rig, "Pose Input")
	debug := test_anim_node_test(&rig, "Debug Draw")
	test_anim_cfg(&rig, debug, "bone", Graph_Value("head"))
	output := test_anim_node_test(&rig, "Pose Output")
	test_wire_test(&rig, input, "Pose", debug, "Pose")
	test_wire_test(&rig, debug, "Pose", output, "Pose")
	rig_result := Compile_Graph(&rig)
	defer Compile_Result_Free(&rig_result)
	testing.expect(t, !rig_result.ok, "cpu_preview_only nodes fail runtime compile")
	testing.expect(t, Compile_Has_Error(&rig_result, .Cpu_Preview_Only_Node),
		"cpu_preview_only node is flagged")
}

@(test)
test_animation_compile_cycle_and_type_and_input_errors :: proc(t: ^testing.T) {
	// Data cycle.
	cycle := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&cycle)
	a := test_anim_node_test(&cycle, "Pose Blend")
	b := test_anim_node_test(&cycle, "Pose Blend")
	ref := test_anim_node_test(&cycle, "Reference Pose")
	out := test_anim_node_test(&cycle, "Anim Output")
	test_wire_test(&cycle, b, "Pose", a, "A")
	test_wire_test(&cycle, ref, "Pose", a, "B")
	test_wire_test(&cycle, a, "Pose", b, "A")
	test_wire_test(&cycle, ref, "Pose", b, "B")
	test_wire_test(&cycle, a, "Pose", out, "Pose")
	cycle_result := Compile_Graph(&cycle)
	defer Compile_Result_Free(&cycle_result)
	testing.expect(t, !cycle_result.ok, "cycles are rejected")
	testing.expect(t, Compile_Has_Error(&cycle_result, .Data_Cycle), "cycle diagnostic")

	// Type mismatch.
	mismatch := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&mismatch)
	value := test_anim_node_test(&mismatch, "Float Input")
	blend := test_anim_node_test(&mismatch, "Pose Blend")
	ref2 := test_anim_node_test(&mismatch, "Reference Pose")
	out2 := test_anim_node_test(&mismatch, "Anim Output")
	test_wire_test(&mismatch, value, "Value", blend, "A")
	test_wire_test(&mismatch, ref2, "Pose", blend, "B")
	test_wire_test(&mismatch, blend, "Pose", out2, "Pose")
	mismatch_result := Compile_Graph(&mismatch)
	defer Compile_Result_Free(&mismatch_result)
	testing.expect(t, !mismatch_result.ok, "type mismatches fail compile")
	testing.expect(t, Compile_Has_Error(&mismatch_result, .Type_Mismatch), "type diagnostic")

	// Missing required input.
	missing := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&missing)
	one_d := test_anim_node_test(&missing, "Blend 1D")
	x := test_anim_node_test(&missing, "Float Input")
	out3 := test_anim_node_test(&missing, "Anim Output")
	test_wire_test(&missing, x, "Value", one_d, "Value")
	test_wire_test(&missing, one_d, "Pose", out3, "Pose")
	missing_result := Compile_Graph(&missing)
	defer Compile_Result_Free(&missing_result)
	testing.expect(t, !missing_result.ok, "missing required input fails compile")
	testing.expect(t, Compile_Has_Error(&missing_result, .Missing_Input), "missing input diagnostic")
}

@(test)
test_animation_compile_clip_identity_and_unresolved_clip :: proc(t: ^testing.T) {
	graph := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&graph)
	clip := test_anim_node_test(&graph, "Clip Player")
	test_anim_cfg(&graph, clip, "clip", Graph_Value("Custom"))
	out := test_anim_node_test(&graph, "Anim Output")
	test_wire_test(&graph, clip, "Pose", out, "Pose")
	resolver := Test_Rig_Resolver{clip_ok = true, clip_id = 777, bone = "head"}
	ok_options := Compile_Options{resolver = Compile_Resolver{
		user = &resolver, resolve_clip = test_resolve_clip, resolve_bone = test_resolve_bone,
	}}
	ok_result := Compile_Graph(&graph, ok_options)
	defer Compile_Result_Free(&ok_result)
	testing.expect(t, ok_result.ok, "resolved custom clip compiles")
	if len(ok_result.program.clips) == 1 {
		testing.expect_value(t, ok_result.program.clips[0].name, "Custom")
		testing.expect_value(t, ok_result.program.clips[0].id, u64(777))
	}

	missing := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&missing)
	clip2 := test_anim_node_test(&missing, "Clip Player")
	test_anim_cfg(&missing, clip2, "clip", Graph_Value("Missing"))
	out2 := test_anim_node_test(&missing, "Anim Output")
	test_wire_test(&missing, clip2, "Pose", out2, "Pose")
	bad_options := Compile_Options{resolver = Compile_Resolver{
		user = &resolver, resolve_clip = test_resolve_clip, resolve_bone = test_resolve_bone,
	}}
	bad_result := Compile_Graph(&missing, bad_options)
	defer Compile_Result_Free(&bad_result)
	testing.expect(t, !bad_result.ok, "missing clip fails compile")
	testing.expect(t, Compile_Has_Error(&bad_result, .Unresolved_Clip), "unresolved clip diagnostic")
}

@(test)
test_animation_compile_state_machine_validation :: proc(t: ^testing.T) {
	// Unknown default state.
	unknown := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&unknown)
	ref := test_anim_node_test(&unknown, "Reference Pose")
	state := test_anim_node_test(&unknown, "State")
	test_anim_cfg(&unknown, state, "name", Graph_Value("Idle"))
	test_wire_test(&unknown, ref, "Pose", state, "Pose")
	machine := test_anim_node_test(&unknown, "State Machine")
	test_anim_cfg(&unknown, machine, "default_state", Graph_Value("Missing"))
	test_wire_test(&unknown, state, "State", machine, "States")
	out := test_anim_node_test(&unknown, "Anim Output")
	test_wire_test(&unknown, machine, "Pose", out, "Pose")
	unknown_result := Compile_Graph(&unknown)
	defer Compile_Result_Free(&unknown_result)
	testing.expect(t, !unknown_result.ok, "unknown default state fails compile")
	testing.expect(t, Compile_Has_Error(&unknown_result, .Unknown_Default_State),
		"default state diagnostic")

	// Duplicate state names.
	duplicate := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&duplicate)
	ref2 := test_anim_node_test(&duplicate, "Reference Pose")
	s1 := test_anim_node_test(&duplicate, "State")
	s2 := test_anim_node_test(&duplicate, "State")
	test_anim_cfg(&duplicate, s1, "name", Graph_Value("Idle"))
	test_anim_cfg(&duplicate, s2, "name", Graph_Value("Idle"))
	test_wire_test(&duplicate, ref2, "Pose", s1, "Pose")
	test_wire_test(&duplicate, ref2, "Pose", s2, "Pose")
	machine2 := test_anim_node_test(&duplicate, "State Machine")
	test_anim_cfg(&duplicate, machine2, "default_state", Graph_Value("Idle"))
	test_wire_test(&duplicate, s1, "State", machine2, "States")
	test_wire_test(&duplicate, s2, "State", machine2, "States")
	out2 := test_anim_node_test(&duplicate, "Anim Output")
	test_wire_test(&duplicate, machine2, "Pose", out2, "Pose")
	duplicate_result := Compile_Graph(&duplicate)
	defer Compile_Result_Free(&duplicate_result)
	testing.expect(t, Compile_Has_Error(&duplicate_result, .Duplicate_State),
		"duplicate state diagnostic")

	// Unreachable state is a warning and the graph still compiles.
	unreachable := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&unreachable)
	ref3 := test_anim_node_test(&unreachable, "Reference Pose")
	idle := test_anim_node_test(&unreachable, "State")
	run := test_anim_node_test(&unreachable, "State")
	dead := test_anim_node_test(&unreachable, "State")
	test_anim_cfg(&unreachable, idle, "name", Graph_Value("Idle"))
	test_anim_cfg(&unreachable, run, "name", Graph_Value("Run"))
	test_anim_cfg(&unreachable, dead, "name", Graph_Value("Dead"))
	test_wire_test(&unreachable, ref3, "Pose", idle, "Pose")
	test_wire_test(&unreachable, ref3, "Pose", run, "Pose")
	test_wire_test(&unreachable, ref3, "Pose", dead, "Pose")
	machine3 := test_anim_node_test(&unreachable, "State Machine")
	test_anim_cfg(&unreachable, machine3, "default_state", Graph_Value("Idle"))
	test_wire_test(&unreachable, idle, "State", machine3, "States")
	test_wire_test(&unreachable, run, "State", machine3, "States")
	test_wire_test(&unreachable, dead, "State", machine3, "States")
	tr := test_anim_node_test(&unreachable, "Transition")
	test_anim_cfg(&unreachable, tr, "from", Graph_Value("Idle"))
	test_anim_cfg(&unreachable, tr, "to", Graph_Value("Run"))
	test_anim_cfg(&unreachable, tr, "op", Graph_Value("greater"))
	test_anim_cfg(&unreachable, tr, "param", Graph_Value("speed"))
	test_anim_cfg(&unreachable, tr, "threshold", Graph_Value(f32(10)))
	test_wire_test(&unreachable, tr, "Transition", machine3, "Transitions")
	out3 := test_anim_node_test(&unreachable, "Anim Output")
	test_wire_test(&unreachable, machine3, "Pose", out3, "Pose")
	unreachable_result := Compile_Graph(&unreachable)
	defer Compile_Result_Free(&unreachable_result)
	testing.expect(t, unreachable_result.ok, "unreachable state does not fail compile")
	testing.expect(t, Compile_Has_Warning(&unreachable_result, .Unreachable_State),
		"unreachable state warning")
}

@(test)
test_animation_compile_sync_groups :: proc(t: ^testing.T) {
	// Leader not clip-backed.
	not_clip := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&not_clip)
	ref := test_anim_node_test(&not_clip, "Reference Pose")
	group := test_anim_node_test(&not_clip, "Sync Group")
	test_anim_cfg(&not_clip, group, "group", Graph_Value("loco"))
	test_anim_cfg(&not_clip, group, "leader", Graph_Value(true))
	test_wire_test(&not_clip, ref, "Pose", group, "Pose")
	out := test_anim_node_test(&not_clip, "Anim Output")
	test_wire_test(&not_clip, group, "Pose", out, "Pose")
	bad_leader := Compile_Graph(&not_clip)
	defer Compile_Result_Free(&bad_leader)
	testing.expect(t, Compile_Has_Error(&bad_leader, .Invalid_Sync_Leader),
		"sync leader must be clip-backed")

	// Missing leader.
	missing := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&missing)
	clip := test_anim_node_test(&missing, "Clip Player")
	test_anim_cfg(&missing, clip, "clip", Graph_Value("Idle"))
	follower := test_anim_node_test(&missing, "Sync Group")
	test_anim_cfg(&missing, follower, "group", Graph_Value("loco"))
	test_anim_cfg(&missing, follower, "leader", Graph_Value(false))
	test_wire_test(&missing, clip, "Pose", follower, "Pose")
	out2 := test_anim_node_test(&missing, "Anim Output")
	test_wire_test(&missing, follower, "Pose", out2, "Pose")
	resolver := Test_Rig_Resolver{clip_ok = true, clip_id = 5, bone = "head"}
	options := Compile_Options{resolver = Compile_Resolver{
		user = &resolver, resolve_clip = test_resolve_clip, resolve_bone = test_resolve_bone,
	}}
	no_leader := Compile_Graph(&missing, options)
	defer Compile_Result_Free(&no_leader)
	testing.expect(t, Compile_Has_Error(&no_leader, .Missing_Sync_Leader),
		"sync group needs a leader")

	// Multiple leaders.
	multiple := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&multiple)
	clip2 := test_anim_node_test(&multiple, "Clip Player")
	test_anim_cfg(&multiple, clip2, "clip", Graph_Value("Idle"))
	lead_a := test_anim_node_test(&multiple, "Sync Group")
	lead_b := test_anim_node_test(&multiple, "Sync Group")
	test_anim_cfg(&multiple, lead_a, "group", Graph_Value("loco"))
	test_anim_cfg(&multiple, lead_a, "leader", Graph_Value(true))
	test_anim_cfg(&multiple, lead_b, "group", Graph_Value("loco"))
	test_anim_cfg(&multiple, lead_b, "leader", Graph_Value(true))
	test_wire_test(&multiple, clip2, "Pose", lead_a, "Pose")
	test_wire_test(&multiple, lead_a, "Pose", lead_b, "Pose")
	out3 := test_anim_node_test(&multiple, "Anim Output")
	test_wire_test(&multiple, lead_b, "Pose", out3, "Pose")
	multi_result := Compile_Graph(&multiple, options)
	defer Compile_Result_Free(&multi_result)
	testing.expect(t, Compile_Has_Error(&multi_result, .Multiple_Sync_Leaders),
		"sync group rejects multiple leaders")
}

@(test)
test_animation_compile_bones_and_rig_resolution :: proc(t: ^testing.T) {
	// Missing bone config and unresolved bone in a rig.
	missing_bone := test_make_look_at_rig()
	defer Graph_Free(&missing_bone)
	for &node in missing_bone.nodes {
		if node.type_name == "Look At" {
			Graph_Set_Config_Value(&missing_bone, node.id, "bone", Graph_Value(""))
		}
	}
	missing_result := Compile_Graph(&missing_bone)
	defer Compile_Result_Free(&missing_result)
	testing.expect(t, Compile_Has_Error(&missing_result, .Missing_Bone_Config),
		"empty bone config is a diagnostic")

	unresolved_rig := test_make_look_at_rig()
	defer Graph_Free(&unresolved_rig)
	for &node in unresolved_rig.nodes {
		if node.type_name == "Look At" {
			Graph_Set_Config_Value(&unresolved_rig, node.id, "bone", Graph_Value("missing"))
		}
	}
	resolver := Test_Rig_Resolver{rig = &unresolved_rig, clip_ok = true, clip_id = 1, bone = "head"}
	options := Compile_Options{resolver = Compile_Resolver{
		user = &resolver, resolve_clip = test_resolve_clip,
		resolve_bone = test_resolve_bone, resolve_rig = test_resolve_rig,
	}}
	unresolved_result := Compile_Graph(&unresolved_rig, options)
	defer Compile_Result_Free(&unresolved_result)
	testing.expect(t, Compile_Has_Error(&unresolved_result, .Unresolved_Bone),
		"unknown bone is a diagnostic")

	// Unresolved Rig and wrong kind.
	pose_graph := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&pose_graph)
	clip := test_anim_node_test(&pose_graph, "Clip Player")
	test_anim_cfg(&pose_graph, clip, "clip", Graph_Value("Idle"))
	pg := test_anim_node_test(&pose_graph, "Pose Graph")
	test_anim_cfg(&pose_graph, pg, "rig", Graph_Value("look_at"))
	out := test_anim_node_test(&pose_graph, "Anim Output")
	test_wire_test(&pose_graph, clip, "Pose", pg, "Pose")
	test_wire_test(&pose_graph, pg, "Pose", out, "Pose")

	resolver.rig = nil
	unresolved := Compile_Graph(&pose_graph, options)
	defer Compile_Result_Free(&unresolved)
	testing.expect(t, !unresolved.ok, "missing rig fails compile")
	testing.expect(t, Compile_Has_Error(&unresolved, .Unresolved_Rig), "unresolved rig diagnostic")

	wrong_kind := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&wrong_kind)
	clip2 := test_anim_node_test(&wrong_kind, "Clip Player")
	test_anim_cfg(&wrong_kind, clip2, "clip", Graph_Value("Idle"))
	out2 := test_anim_node_test(&wrong_kind, "Anim Output")
	test_wire_test(&wrong_kind, clip2, "Pose", out2, "Pose")
	resolver.rig = &wrong_kind
	invalid_kind := Compile_Graph(&pose_graph, options)
	defer Compile_Result_Free(&invalid_kind)
	testing.expect(t, Compile_Has_Error(&invalid_kind, .Invalid_Rig_Kind),
		"referencing a non-Rig graph is a diagnostic")
}

@(test)
test_animation_compile_cached_poses_and_metadata :: proc(t: ^testing.T) {
	graph := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&graph)
	ref := test_anim_node_test(&graph, "Reference Pose")
	save := test_anim_node_test(&graph, "Save Cached Pose")
	test_anim_cfg(&graph, save, "name", Graph_Value("base"))
	test_wire_test(&graph, ref, "Pose", save, "Pose")
	use := test_anim_node_test(&graph, "Use Cached Pose")
	test_anim_cfg(&graph, use, "name", Graph_Value("base"))
	out := test_anim_node_test(&graph, "Anim Output")
	test_wire_test(&graph, use, "Pose", out, "Pose")
	result := Compile_Graph(&graph)
	defer Compile_Result_Free(&result)
	testing.expect(t, result.ok, "cached pose graph compiles")
	testing.expect_value(t, len(result.program.cached_poses), 1)
	if len(result.program.cached_poses) == 1 {
		testing.expect_value(t, result.program.cached_poses[0].name, "base")
		testing.expect_value(t, result.program.cached_poses[0].use_count, 1)
	}
	// The save must be ordered before the use.
	save_index := program_node_index(&result.program, save)
	use_index := program_node_index(&result.program, use)
	testing.expect(t, save_index >= 0 && use_index > save_index,
		"the cached pose save precedes its use")

	unknown := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&unknown)
	use2 := test_anim_node_test(&unknown, "Use Cached Pose")
	test_anim_cfg(&unknown, use2, "name", Graph_Value("missing"))
	out2 := test_anim_node_test(&unknown, "Anim Output")
	test_wire_test(&unknown, use2, "Pose", out2, "Pose")
	unknown_result := Compile_Graph(&unknown)
	defer Compile_Result_Free(&unknown_result)
	testing.expect(t, Compile_Has_Error(&unknown_result, .Unknown_Cached_Pose),
		"unknown cached pose is a diagnostic")

	// Metadata rows survive parsing and bind the skeleton.
	text := `graph version=1 kind="Animation"
meta key="skeleton" value="Ch36"
node id=1 type="Clip Player" kind=normal title="Clip Player" pos=0,0 size=160,60
node id=2 type="Pose Graph" kind=normal title="Pose Graph" pos=200,0 size=160,60
`
	parsed: Graph
	defer Graph_Free(&parsed)
	testing.expect(t, Graph_Parse_Text(&parsed, text), "the bgraph with metadata parses")
	skeleton, has_skeleton := Graph_Get_Metadata(&parsed, "skeleton")
	testing.expect(t, has_skeleton && skeleton == "Ch36", "graph metadata is parsed")
}

@(test)
test_animation_compile_missing_sinks :: proc(t: ^testing.T) {
	animation := test_anim_graph(ANIM_KIND_ANIMATION)
	defer Graph_Free(&animation)
	_ = test_anim_node_test(&animation, "Reference Pose")
	result := Compile_Graph(&animation)
	defer Compile_Result_Free(&result)
	testing.expect(t, Compile_Has_Error(&result, .Missing_Output),
		"an Animation graph needs an Anim Output")

	rig := test_anim_graph(ANIM_KIND_RIG)
	defer Graph_Free(&rig)
	_ = test_anim_node_test(&rig, "Look At")
	rig_result := Compile_Graph(&rig)
	defer Compile_Result_Free(&rig_result)
	testing.expect(t, Compile_Has_Error(&rig_result, .Missing_Pose_Input),
		"a Rig graph needs a Pose Input")
	testing.expect(t, Compile_Has_Error(&rig_result, .Missing_Output),
		"a Rig graph needs a Pose Output")
}

@(test)
test_animation_compile_cpu_required_rig_selects_cpu_vm :: proc(t: ^testing.T) {
	rig := test_anim_graph(ANIM_KIND_RIG)
	defer Graph_Free(&rig)
	input := test_anim_node_test(&rig, "Pose Input")
	fbik := test_anim_node_test(&rig, "Full Body IK (Collision)")
	test_anim_cfg(&rig, fbik, "pins", Graph_Value("pelvis"))
	test_wire_test(&rig, input, "Pose", fbik, "Pose")
	out := test_anim_node_test(&rig, "Pose Output")
	test_wire_test(&rig, fbik, "Pose", out, "Pose")

	resolver := Test_Rig_Resolver{}
	result := Compile_Graph(&rig, Compile_Options{
		resolver = Compile_Resolver{
			user         = &resolver,
			resolve_bone = test_resolve_bone,
		},
	})
	defer Compile_Result_Free(&result)
	testing.expect(t, result.ok, "collision-aware FBIK compiles for the CPU pose VM")
	testing.expect(t, result.program.cpu_required, "the compiled program is marked cpu_required")
	found := false
	for node in result.program.nodes {
		if node.kind == .Full_Body_IK_Collision {
			found = true
			testing.expect(t, node.cpu_required && !node.gpu_lowered,
				"the FBIK node stays off the fixed GPU command list")
		}
	}
	testing.expect(t, found, "the compiled program contains the FBIK node")
}
