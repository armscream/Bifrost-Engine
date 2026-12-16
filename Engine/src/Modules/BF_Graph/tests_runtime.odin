// Engine/src/Modules/BF_Graph/tests_runtime.odin

package BF_Graph

import "core:testing"

@(private)
test_add_node :: proc(t: ^testing.T, graph: ^Graph, type_name: string) -> Graph_Node_ID {
	id := Graph_Add_Node_From_Catalog(graph, Graph_Catalog(), type_name)
	if id.index == 0 {testing.fail_now(t, "the node could not be added")}
	return id
}

@(private)
test_port :: proc(
	t: ^testing.T,
	graph: ^Graph,
	node_id: Graph_Node_ID,
	name: string,
	direction: Graph_Port_Direction,
) -> Graph_Port_ID {
	node := Graph_Node_Of(graph, node_id)
	if node != nil {
		for port in node.ports {
			if !port.alive || port.name != name {continue}
			if port.direction == direction || port.direction == .Both {return port.id}
		}
	}
	testing.fail_now(t, "the node is missing a port")
}

@(private)
test_wire :: proc(
	t: ^testing.T,
	graph: ^Graph,
	from_node: Graph_Node_ID,
	from_name: string,
	to_node: Graph_Node_ID,
	to_name: string,
) {
	from := test_port(t, graph, from_node, from_name, .Output)
	to := test_port(t, graph, to_node, to_name, .Input)
	if Graph_Connect(graph, from_node, from, to_node, to).index == 0 {
		testing.fail_now(t, "the wire could not be connected")
	}
}

@(private)
test_result_has_print :: proc(result: ^Run_Result, text: string) -> bool {
	for entry in result.prints {
		if entry == text {return true}
	}
	return false
}

@(private)
test_result_has_error :: proc(result: ^Run_Result, kind: Runtime_Error_Kind) -> bool {
	for entry in result.errors {
		if entry.kind == kind {return true}
	}
	return false
}

@(private)
test_build_log :: proc(t: ^testing.T, graph: ^Graph, position: Graph_Node_ID, text: string) -> Graph_Node_ID {
	log_node := test_add_node(t, graph, "Log")
	input := test_add_node(t, graph, "String Input")
	Graph_Set_Config_Value(graph, input, "value", Graph_Value(text))
	test_wire(t, graph, input, "Value", log_node, "Value")
	return log_node
}

@(test)
test_script_catalog_registers_explicitly :: proc(t: ^testing.T) {
	catalog := Graph_Catalog()
	testing.expect_value(t, Catalog_Def_Count(catalog), 78)
	for name in ([]string{
		"On Begin Play", "On Tick", "On Event", "On Interact", "Run Once",
		"Branch", "Sequence", "Do Once", "Gate", "Flip Flop", "Multi Gate",
		"For Loop", "While Loop", "Return", "Set Variable", "Get Variable",
		"Square Root", "Add", "Select", "Make Vector3", "Output",
		"Log", "Get Transform", "Set Transform", "Spawn Entity", "Destroy Entity",
		"Set Material Parameter",
	}) {
		testing.expectf(t, Catalog_Find(catalog, name) != nil, "%s must be registered", name)
	}
}

@(test)
test_branch_selects_path :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	branch := test_add_node(t, &graph, "Branch")
	condition := test_add_node(t, &graph, "Boolean Input")
	true_log := test_build_log(t, &graph, branch, "true")
	false_log := test_build_log(t, &graph, branch, "false")
	Graph_Set_Config_Value(&graph, condition, "value", Graph_Value(true))

	test_wire(t, &graph, entry, "Exec", branch, "Exec")
	test_wire(t, &graph, condition, "Value", branch, "Condition")
	test_wire(t, &graph, branch, "True", true_log, "Exec")
	test_wire(t, &graph, branch, "False", false_log, "Exec")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, result.ok, "the true branch runs cleanly")
	testing.expect(t, test_result_has_print(&result, "true"), "the true path logs")
	testing.expect(t, !test_result_has_print(&result, "false"), "the false path is skipped")

	Graph_Set_Config_Value(&graph, condition, "value", Graph_Value(false))
	result2 := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result2)
	testing.expect(t, result2.ok, "the false branch runs cleanly")
	testing.expect(t, test_result_has_print(&result2, "false"), "the false path logs")
	testing.expect(t, !test_result_has_print(&result2, "true"), "the true path is skipped")
}

@(test)
test_sequence_runs_outputs_in_order :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	sequence := test_add_node(t, &graph, "Sequence")
	first := test_build_log(t, &graph, sequence, "first")
	second := test_build_log(t, &graph, sequence, "second")

	test_wire(t, &graph, entry, "Exec", sequence, "Exec")
	test_wire(t, &graph, sequence, "Exec 1", first, "Exec")
	test_wire(t, &graph, sequence, "Exec 2", second, "Exec")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, result.ok, "sequence runs")
	testing.expect_value(t, Run_Result_Print_Count(&result), 2)
	if Run_Result_Print_Count(&result) == 2 {
		testing.expect_value(t, Run_Result_Print(&result, 0), "first")
		testing.expect_value(t, Run_Result_Print(&result, 1), "second")
	}
}

@(test)
test_do_once_gate_and_flip_flop :: proc(t: ^testing.T) {
	{
		graph: Graph
		defer Graph_Free(&graph)
		runtime := Runtime_Init(&graph)
		defer Runtime_Free(&runtime)
		runtime.log_prints = false

		entry := test_add_node(t, &graph, "On Begin Play")
		once := test_add_node(t, &graph, "Do Once")
		log_node := test_build_log(t, &graph, once, "once")
		test_wire(t, &graph, entry, "Exec", once, "Exec")
		test_wire(t, &graph, once, "Exec", log_node, "Exec")

		first := Runtime_Begin_Play(&runtime)
		defer Run_Result_Free(&first)
		testing.expect(t, test_result_has_print(&first, "once"), "the first run crosses Do Once")
		second := Runtime_Begin_Play(&runtime)
		defer Run_Result_Free(&second)
		testing.expect(t, !test_result_has_print(&second, "once"), "the second run is blocked")
	}
	{
		graph: Graph
		defer Graph_Free(&graph)
		runtime := Runtime_Init(&graph)
		defer Runtime_Free(&runtime)
		runtime.log_prints = false

		entry := test_add_node(t, &graph, "On Begin Play")
		gate := test_add_node(t, &graph, "Gate")
		open := test_add_node(t, &graph, "Boolean Input")
		log_node := test_build_log(t, &graph, gate, "open")
		Graph_Set_Config_Value(&graph, open, "value", Graph_Value(false))
		test_wire(t, &graph, entry, "Exec", gate, "Exec")
		test_wire(t, &graph, open, "Value", gate, "Open")
		test_wire(t, &graph, gate, "Exec", log_node, "Exec")

		closed := Runtime_Begin_Play(&runtime)
		defer Run_Result_Free(&closed)
		testing.expect(t, !test_result_has_print(&closed, "open"), "a closed gate blocks")
		Graph_Set_Config_Value(&graph, open, "value", Graph_Value(true))
		opened := Runtime_Begin_Play(&runtime)
		defer Run_Result_Free(&opened)
		testing.expect(t, test_result_has_print(&opened, "open"), "an open gate passes")
	}
	{
		graph: Graph
		defer Graph_Free(&graph)
		runtime := Runtime_Init(&graph)
		defer Runtime_Free(&runtime)
		runtime.log_prints = false

		entry := test_add_node(t, &graph, "On Begin Play")
		flip := test_add_node(t, &graph, "Flip Flop")
		log_a := test_build_log(t, &graph, flip, "A")
		log_b := test_build_log(t, &graph, flip, "B")
		test_wire(t, &graph, entry, "Exec", flip, "Exec")
		test_wire(t, &graph, flip, "A", log_a, "Exec")
		test_wire(t, &graph, flip, "B", log_b, "Exec")

		expected := []string{"A", "B", "A"}
		for want in expected {
			result := Runtime_Begin_Play(&runtime)
			testing.expect(t, test_result_has_print(&result, want), "Flip Flop alternates")
			Run_Result_Free(&result)
		}
	}
}

@(test)
test_for_loop_accumulates_variable :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	for_loop := test_add_node(t, &graph, "For Loop")
	start := test_add_node(t, &graph, "Integer Input")
	end := test_add_node(t, &graph, "Integer Input")
	set_var := test_add_node(t, &graph, "Set Variable")
	add := test_add_node(t, &graph, "Add")
	get_var := test_add_node(t, &graph, "Get Variable")
	one := test_add_node(t, &graph, "Float Input")

	Graph_Set_Config_Value(&graph, start, "value", Graph_Value(i32(0)))
	Graph_Set_Config_Value(&graph, end, "value", Graph_Value(i32(3)))
	Graph_Set_Config_Value(&graph, set_var, "name", Graph_Value("acc"))
	Graph_Set_Config_Value(&graph, get_var, "name", Graph_Value("acc"))
	Graph_Set_Config_Value(&graph, one, "value", Graph_Value(f32(1)))

	test_wire(t, &graph, entry, "Exec", for_loop, "Exec")
	test_wire(t, &graph, start, "Value", for_loop, "Start")
	test_wire(t, &graph, end, "Value", for_loop, "End")
	test_wire(t, &graph, for_loop, "Body", set_var, "Exec")
	test_wire(t, &graph, get_var, "Value", add, "A")
	test_wire(t, &graph, one, "Value", add, "B")
	test_wire(t, &graph, add, "Result", set_var, "Value")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, result.ok, "for loop runs cleanly")
	value, found := Runtime_Variable_Get(&runtime, "acc")
	testing.expect(t, found, "the loop variable exists")
	if found {
		number, ok := Value_As_Float(value)
		testing.expect(t, ok && number == 3, "the for loop body runs three times")
	}
}

@(test)
test_while_loop_updates_variable :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	loop := test_add_node(t, &graph, "While Loop")
	less := test_add_node(t, &graph, "Less")
	limit := test_add_node(t, &graph, "Float Input")
	set_var := test_add_node(t, &graph, "Set Variable")
	add := test_add_node(t, &graph, "Add")
	get_var := test_add_node(t, &graph, "Get Variable")
	one := test_add_node(t, &graph, "Float Input")
	Graph_Set_Config_Value(&graph, limit, "value", Graph_Value(f32(5)))
	Graph_Set_Config_Value(&graph, set_var, "name", Graph_Value("acc2"))
	Graph_Set_Config_Value(&graph, get_var, "name", Graph_Value("acc2"))
	Graph_Set_Config_Value(&graph, one, "value", Graph_Value(f32(1)))
	test_wire(t, &graph, entry, "Exec", loop, "Exec")
	test_wire(t, &graph, get_var, "Value", less, "A")
	test_wire(t, &graph, limit, "Value", less, "B")
	test_wire(t, &graph, less, "Result", loop, "Condition")
	test_wire(t, &graph, loop, "Body", set_var, "Exec")
	test_wire(t, &graph, get_var, "Value", add, "A")
	test_wire(t, &graph, one, "Value", add, "B")
	test_wire(t, &graph, add, "Result", set_var, "Value")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, result.ok, "while loop runs cleanly")
	value, found := Runtime_Variable_Get(&runtime, "acc2")
	testing.expect(t, found, "the while loop variable exists")
	if found {
		number, ok := Value_As_Float(value)
		testing.expect(t, ok && number == 5, "the while loop stops at the limit")
	}
}

@(test)
test_variables_persist_and_instances_are_isolated :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	add := test_add_node(t, &graph, "Add")
	get_var := test_add_node(t, &graph, "Get Variable")
	one := test_add_node(t, &graph, "Float Input")
	set_var := test_add_node(t, &graph, "Set Variable")
	Graph_Set_Config_Value(&graph, get_var, "name", Graph_Value("count"))
	Graph_Set_Config_Value(&graph, set_var, "name", Graph_Value("count"))
	Graph_Set_Config_Value(&graph, one, "value", Graph_Value(f32(1)))
	test_wire(t, &graph, entry, "Exec", set_var, "Exec")
	test_wire(t, &graph, get_var, "Value", add, "A")
	test_wire(t, &graph, one, "Value", add, "B")
	test_wire(t, &graph, add, "Result", set_var, "Value")

	first := Runtime_Begin_Play(&runtime)
	Run_Result_Free(&first)
	second := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&second)
	value, found := Runtime_Variable_Get(&runtime, "count")
	testing.expect(t, found, "the persistent variable exists")
	if found {
		number, ok := Value_As_Float(value)
		testing.expect(t, ok && number == 2, "the variable accumulates across runs")
	}

	other := Runtime_Init(&graph)
	defer Runtime_Free(&other)
	other.log_prints = false
	other_result := Runtime_Begin_Play(&other)
	defer Run_Result_Free(&other_result)
	other_value, other_found := Runtime_Variable_Get(&other, "count")
	testing.expect(t, other_found, "the second instance has its own variable")
	if other_found {
		number, ok := Value_As_Float(other_value)
		testing.expect(t, ok && number == 1, "instances do not share variable state")
	}
}

@(test)
test_step_budget_exceeded :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false
	Runtime_Set_Step_Budget(&runtime, 50)

	entry := test_add_node(t, &graph, "On Begin Play")
	loop := test_add_node(t, &graph, "While Loop")
	condition := test_add_node(t, &graph, "Boolean Input")
	Graph_Set_Config_Value(&graph, condition, "value", Graph_Value(true))
	test_wire(t, &graph, entry, "Exec", loop, "Exec")
	test_wire(t, &graph, condition, "Value", loop, "Condition")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, !result.ok, "the budget aborts the run")
	testing.expect(t, test_result_has_error(&result, .Step_Budget_Exceeded), "the budget error is reported")
	testing.expect(t, result.steps <= 50, "the step count stays within the budget")
}

@(test)
test_data_cycle_is_reported :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	output := test_add_node(t, &graph, "Output")
	add := test_add_node(t, &graph, "Add")
	test_wire(t, &graph, entry, "Exec", output, "Exec")
	test_wire(t, &graph, add, "Result", output, "Value")
	test_wire(t, &graph, add, "Result", add, "B")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, !result.ok, "a data cycle fails the run")
	testing.expect(t, test_result_has_error(&result, .Data_Cycle), "the cycle error is reported")
}

@(test)
test_missing_value_is_reported :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	output := test_add_node(t, &graph, "Output")
	sqrt := test_add_node(t, &graph, "Square Root")
	input := test_add_node(t, &graph, "Float Input")
	Graph_Set_Config_Value(&graph, input, "value", Graph_Value(f32(-1)))
	test_wire(t, &graph, entry, "Exec", output, "Exec")
	test_wire(t, &graph, sqrt, "Result", output, "Value")
	test_wire(t, &graph, input, "Value", sqrt, "Value")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, !result.ok, "a failed evaluation fails the run")
	testing.expect(t, test_result_has_error(&result, .Missing_Value), "the missing value error is reported")
}

@(test)
test_type_mismatch_is_reported :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	output := test_add_node(t, &graph, "Output")
	subtract := test_add_node(t, &graph, "Subtract")
	input := test_add_node(t, &graph, "String Input")
	Graph_Set_Config_Value(&graph, input, "value", Graph_Value("not-a-number"))
	test_wire(t, &graph, entry, "Exec", output, "Exec")
	test_wire(t, &graph, subtract, "Result", output, "Value")
	test_wire(t, &graph, input, "Value", subtract, "A")

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, !result.ok, "an invalid conversion fails the run")
	testing.expect(t, test_result_has_error(&result, .Type_Mismatch), "the type mismatch error is reported")
}

@(test)
test_depth_exceeded_is_reported :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	open := test_add_node(t, &graph, "Boolean Input")
	Graph_Set_Config_Value(&graph, open, "value", Graph_Value(true))
	previous := entry
	for _ in 0 ..< 260 {
		gate := test_add_node(t, &graph, "Gate")
		test_wire(t, &graph, open, "Value", gate, "Open")
		test_wire(t, &graph, previous, "Exec", gate, "Exec")
		previous = gate
	}

	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, !result.ok, "the depth guard aborts the run")
	testing.expect(t, test_result_has_error(&result, .Depth_Exceeded), "the depth error is reported")
}

@(test)
test_auto_run_by_revision_skips_unchanged :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	entry := test_add_node(t, &graph, "On Begin Play")
	add := test_add_node(t, &graph, "Add")
	get_var := test_add_node(t, &graph, "Get Variable")
	one := test_add_node(t, &graph, "Float Input")
	set_var := test_add_node(t, &graph, "Set Variable")
	Graph_Set_Config_Value(&graph, get_var, "name", Graph_Value("runs"))
	Graph_Set_Config_Value(&graph, set_var, "name", Graph_Value("runs"))
	Graph_Set_Config_Value(&graph, one, "value", Graph_Value(f32(1)))
	test_wire(t, &graph, entry, "Exec", set_var, "Exec")
	test_wire(t, &graph, get_var, "Value", add, "A")
	test_wire(t, &graph, one, "Value", add, "B")
	test_wire(t, &graph, add, "Result", set_var, "Value")

	testing.expect(t, Runtime_Run_Auto(&runtime, 7), "the first revision runs")
	first := Runtime_Last_Result(&runtime)
	testing.expect(t, first != nil, "the last result is kept")
	first_steps := first != nil ? first.steps : 0
	value, found := Runtime_Variable_Get(&runtime, "runs")
	if found {
		number, ok := Value_As_Float(value)
		testing.expect(t, ok && number == 1, "the first revision executes once")
	}

	testing.expect(t, !Runtime_Run_Auto(&runtime, 7), "the same revision does not rerun")
	second := Runtime_Last_Result(&runtime)
	testing.expect(t, second != nil && second.steps == first_steps, "the kept result is untouched")
	value2, found2 := Runtime_Variable_Get(&runtime, "runs")
	if found2 {
		number, ok := Value_As_Float(value2)
		testing.expect(t, ok && number == 1, "selection or view changes do not rerun")
	}

	testing.expect(t, Runtime_Run_Auto(&runtime, 8), "a new revision reruns")
	value3, found3 := Runtime_Variable_Get(&runtime, "runs")
	if found3 {
		number, ok := Value_As_Float(value3)
		testing.expect(t, ok && number == 2, "the new revision executes again")
	}
}

@(test)
test_entries_begin_play_tick_event_interact_run_once :: proc(t: ^testing.T) {
	graph: Graph
	defer Graph_Free(&graph)
	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false

	begin := test_add_node(t, &graph, "On Begin Play")
	begin_log := test_build_log(t, &graph, begin, "begin")
	test_wire(t, &graph, begin, "Exec", begin_log, "Exec")

	tick := test_add_node(t, &graph, "On Tick")
	tick_output := test_add_node(t, &graph, "Output")
	test_wire(t, &graph, tick, "Exec", tick_output, "Exec")
	test_wire(t, &graph, tick, "Delta Seconds", tick_output, "Value")

	event_entry := test_add_node(t, &graph, "On Event")
	Graph_Set_Config_Value(&graph, event_entry, "event", Graph_Value("jump"))
	event_log := test_add_node(t, &graph, "Log")
	test_wire(t, &graph, event_entry, "Exec", event_log, "Exec")
	test_wire(t, &graph, event_entry, "Event", event_log, "Value")

	interact := test_add_node(t, &graph, "On Interact")
	interact_log := test_build_log(t, &graph, interact, "interact")
	test_wire(t, &graph, interact, "Exec", interact_log, "Exec")

	run_once := test_add_node(t, &graph, "Run Once")
	once_log := test_build_log(t, &graph, run_once, "once")
	test_wire(t, &graph, run_once, "Exec", once_log, "Exec")

	play1 := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&play1)
	testing.expect(t, test_result_has_print(&play1, "begin"), "Begin Play runs the begin entry")
	testing.expect(t, test_result_has_print(&play1, "once"), "Begin Play runs Run Once the first time")

	play2 := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&play2)
	testing.expect(t, test_result_has_print(&play2, "begin"), "Begin Play repeats")
	testing.expect(t, !test_result_has_print(&play2, "once"), "Run Once does not repeat")

	ticked := Runtime_Tick(&runtime, 0.25)
	defer Run_Result_Free(&ticked)
	testing.expect(t, ticked.ok, "Tick runs cleanly")
	testing.expect_value(t, Run_Result_Output_Count(&ticked), 1)
	if Run_Result_Output_Count(&ticked) == 1 {
		value, ok := Value_As_Float(Run_Result_Output(&ticked, 0).value)
		testing.expect(t, ok && value == 0.25, "Tick exposes Delta Seconds")
	}

	event_hit := Runtime_Event(&runtime, "jump")
	defer Run_Result_Free(&event_hit)
	testing.expect(t, test_result_has_print(&event_hit, "jump"), "the matching event runs")
	event_miss := Runtime_Event(&runtime, "other")
	defer Run_Result_Free(&event_miss)
	testing.expect(t, !test_result_has_print(&event_miss, "jump"), "other events do not run")

	interacted := Runtime_Interact(&runtime)
	defer Run_Result_Free(&interacted)
	testing.expect(t, test_result_has_print(&interacted, "interact"), "Interact runs")
}

@(test)
test_parse_bgraph_and_unknown_node_type :: proc(t: ^testing.T) {
	text := `graph version=1 kind="Script" zoom=1 pan=0,0 grid=1 grid_size=20 grid_major=4 snap=0
type name="On Begin Play" category="Entry" description="" default_size=160,60 min_size=120,40 max_size=400,200 resizable=1 collapsible=1
node id=1 type="On Begin Play" kind=normal title="On Begin Play" pos=0,0 size=160,60
node id=2 type="Log" kind=normal title="Log" pos=200,0 size=160,60
node id=3 type="String Input" kind=normal title="String Input" pos=0,120 size=160,60
port node=1 id=1 name="Exec" direction=Output port_kind=exec type="exec" capacity=-1 visible=1 tooltip=""
port node=2 id=1 name="Exec" direction=Input port_kind=exec type="exec" capacity=-1 visible=1 tooltip=""
port node=2 id=2 name="Value" direction=Input port_kind=data type="string" capacity=1 visible=1 tooltip=""
port node=2 id=3 name="Exec" direction=Output port_kind=exec type="exec" capacity=-1 visible=1 tooltip=""
port node=3 id=1 name="Value" direction=Output port_kind=data type="string" capacity=-1 visible=1 tooltip=""
config node=3 key="value" kind="String" value="hello" read_only=0
wire id=1 from_node=1 from_port=1 to_node=2 to_port=1
wire id=2 from_node=3 from_port=1 to_node=2 to_port=2
`
	graph: Graph
	defer Graph_Free(&graph)
	testing.expect(t, Graph_Parse(&graph, text), "the bgraph parses")
	testing.expect_value(t, graph.kind_name, "Script")
	testing.expect_value(t, len(graph.nodes), 3)
	testing.expect_value(t, len(graph.wires), 2)

	runtime := Runtime_Init(&graph)
	defer Runtime_Free(&runtime)
	runtime.log_prints = false
	result := Runtime_Begin_Play(&runtime)
	defer Run_Result_Free(&result)
	testing.expect(t, result.ok, "the parsed graph runs")
	testing.expect(t, test_result_has_print(&result, "hello"), "the parsed config value reaches Log")
	testing.expect(t, len(result.trace) > 0, "the run records a trace")
	if len(result.trace) > 0 {
		testing.expect_value(t, result.trace[0].node_type, "On Begin Play")
	}

	unknown_text := `graph version=1 kind="Script"
node id=1 type="On Begin Play" kind=normal title="On Begin Play" pos=0,0 size=160,60
node id=2 type="Mystery Node" kind=normal title="Mystery Node" pos=200,0 size=160,60
port node=1 id=1 name="Exec" direction=Output port_kind=exec type="exec" capacity=-1 visible=1 tooltip=""
port node=2 id=1 name="Exec" direction=Input port_kind=exec type="exec" capacity=-1 visible=1 tooltip=""
wire id=1 from_node=1 from_port=1 to_node=2 to_port=1
`
	unknown_graph: Graph
	defer Graph_Free(&unknown_graph)
	testing.expect(t, Graph_Parse(&unknown_graph, unknown_text), "unknown types still parse")
	unknown_runtime := Runtime_Init(&unknown_graph)
	defer Runtime_Free(&unknown_runtime)
	unknown_result := Runtime_Begin_Play(&unknown_runtime)
	defer Run_Result_Free(&unknown_result)
	testing.expect(t, test_result_has_error(&unknown_result, .Unknown_Node_Type), "unknown types report a diagnostic")
}
