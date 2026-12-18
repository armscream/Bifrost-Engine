// Animation and Rig graph panels. Both are CalcUI NodeGraph `.Center` tabs.
// The node catalog is derived from the runtime BF_Graph descriptors so the
// editor palette and the runtime compiler never drift; validation serializes
// the live graph and compiles it through BF_Graph.Compile_Graph, reporting
// node-anchored diagnostics to the terminal.
package BF_Editor_Anim

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"
import BG "../../Modules/BF_Graph"
import CGUI "../../Modules/BF_UI/facade"
import NG "../../Modules/BF_UI/CalcUI/src/GUI/NodeGraph"
import formats "../../Shared/Asset_Formats"

ANIM_ANIMATION_GRAPH_TOOL_KEY :: "anim_animation_graph"
ANIM_RIG_GRAPH_TOOL_KEY       :: "anim_rig_graph"
ANIM_DIALOG_ANIMATION_GRAPH   :: u64(0x414E_494D_0001)
ANIM_DIALOG_RIG_GRAPH         :: u64(0x414E_494D_0002)
ANIM_DIALOG_ANIMATION_GRAPH_SAVE :: u64(0x414E_494D_0003)
ANIM_DIALOG_RIG_GRAPH_SAVE       :: u64(0x414E_494D_0004)
ANIM_DIALOG_ANIMATION_SKELETON   :: u64(0x414E_494D_0005)
ANIM_DIALOG_RIG_SKELETON         :: u64(0x414E_494D_0006)

@(private)
ANIM_PANEL :: struct {
	tool_key:     string,
	title:        string,
	kind:         string,
	default_file: string,
	asset_dir:    string,

	gui:       ^CGUI.GUI,
	panel:     u64,
	graph:     CGUI.Widget_ID,
	inspector: CGUI.Widget_ID,
	status:    CGUI.Widget_ID,
	built:         bool,
	fitted:        bool,
	path:          string, // owned absolute path of the edited graph
	skeleton_box:  u64,
	skeleton_meta: string, // owned applied skeleton metadata value
	preview:       ANIM_PREVIEW,
}

@(private)
ANIM_ANIMATION_PANEL := ANIM_PANEL{
	tool_key     = ANIM_ANIMATION_GRAPH_TOOL_KEY,
	title        = "Animation Graph",
	kind         = BG.ANIM_KIND_ANIMATION,
	default_file = "animation.bgraph",
	asset_dir    = "animation",
}

@(private)
ANIM_RIG_PANEL := ANIM_PANEL{
	tool_key     = ANIM_RIG_GRAPH_TOOL_KEY,
	title        = "Rig Graph",
	kind         = BG.ANIM_KIND_RIG,
	default_file = "rig.bgraph",
	asset_dir    = "rig",
}

@(private)
ANIM_FILTERS := [?]CoreEditor.File_Dialog_Filter {
	{name = cstring("Animation graphs"), pattern = cstring("bgraph")},
	{name = cstring("All files"), pattern = cstring("*")},
}

@(private)
ANIM_SKELETON_FILTERS := [?]CoreEditor.File_Dialog_Filter {
	{name = cstring("Bifrost skeletons"), pattern = cstring("bSK")},
	{name = cstring("All files"), pattern = cstring("*")},
}

// --- small UI/service helpers ----------------------------------------------

@(private)
anim_unpack :: proc(handle: u64) -> CGUI.Widget_ID {
	return CGUI.Widget_ID{index = u32(handle & 0xFFFF_FFFF), generation = u32(handle >> 32)}
}

@(private)
anim_pack :: proc(id: CGUI.Widget_ID) -> u64 {
	return u64(id.index) | (u64(id.generation) << 32)
}

@(private)
anim_gui :: proc() -> ^CGUI.GUI {
	ui := EXT.ui
	if ui == nil || ui.get_gui == nil || EXT.ui_ctx == nil do return nil
	return cast(^CGUI.GUI)ui.get_gui(ui.instance, EXT.ui_ctx)
}

@(private)
anim_set_text :: proc(widget: u64, text: string) {
	w := EXT.widgets
	if w == nil || w.set_text == nil || widget == 0 do return
	w.set_text(w.instance, EXT.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
anim_log :: proc(text: string, reveal := false) {
	ep := EXT.ep
	if ep == nil do return
	if reveal && ep.reveal_terminal != nil do ep.reveal_terminal(ep.instance)
	if ep.log == nil do return
	ep.log(ep.instance, CoreEditor.Editor_String{data = raw_data(text), len = u32(len(text))})
}

@(private)
anim_string_own :: proc(target: ^string, value: string, allocator := context.allocator) {
	if len(target^) > 0 do delete(target^, allocator)
	target^ = ""
	if len(value) > 0 do target^ = strings.clone(value, allocator)
}

@(private)
anim_project_root :: proc(allocator := context.allocator) -> (string, bool) {
	exe_dir, dir_err := os.get_executable_directory(allocator)
	if dir_err != nil do return "", false
	defer delete(exe_dir, allocator)
	root, root_err := filepath.join({exe_dir, "..", ".."}, allocator)
	if root_err != nil do return "", false
	cleaned, clean_err := filepath.clean(root, allocator)
	if clean_err != nil do return root, true
	delete(root, allocator)
	return cleaned, true
}

@(private)
anim_asset_path :: proc(panel: ^ANIM_PANEL, file: string, allocator := context.allocator) -> string {
	root, ok := anim_project_root(allocator)
	if !ok do return ""
	defer delete(root, allocator)
	dir, dir_err := filepath.join({root, "assets", "graphs", panel.asset_dir}, allocator)
	if dir_err != nil do return ""
	defer delete(dir, allocator)
	path, path_err := filepath.join({dir, file}, allocator)
	if path_err != nil do return ""
	return path
}

@(private)
anim_dialog_location :: proc(subdir: string) -> cstring {
	root, ok := anim_project_root(context.temp_allocator)
	if !ok do return nil
	if len(subdir) > 0 {
		if dir, join_err := filepath.join({root, subdir}, context.temp_allocator);
		   join_err == nil && os.is_directory(dir) {
			return strings.clone_to_cstring(dir, context.temp_allocator)
		}
	}
	return strings.clone_to_cstring(root, context.temp_allocator)
}

@(private)
anim_dialog_request :: proc(
	completion: u64,
	filters: []CoreEditor.File_Dialog_Filter,
	location: cstring,
	prefix: string = "animation graph: ",
	kind := CoreEditor.File_Dialog_Kind.Open,
) {
	svc := EXT.dialogs
	if svc == nil {
		anim_log(fmt.tprintf("%sthe file dialog service is unavailable\n", prefix), reveal = true)
		return
	}
	req := CoreEditor.File_Dialog_Request {
		kind             = kind,
		completion       = completion,
		filters          = &filters[0],
		filter_count     = u32(len(filters)),
		default_location = location,
	}
	if !svc.request(svc.instance, &req) {
		anim_log(fmt.tprintf("%sthe file dialog is busy; try again\n", prefix), reveal = true)
	}
}

@(private)
anim_panel_set_status :: proc(panel: ^ANIM_PANEL, text: string) {
	if panel == nil || panel.status.index == 0 do return
	anim_set_text(anim_pack(panel.status), text)
}

@(private)
anim_panel_free :: proc(panel: ^ANIM_PANEL) {
	if panel == nil do return
	anim_preview_destroy(&panel.preview)
	anim_string_own(&panel.path, "", EXT.allocator)
	anim_string_own(&panel.skeleton_meta, "", EXT.allocator)
	panel.gui = nil
	panel.panel = 0
	panel.graph = {}
	panel.inspector = {}
	panel.status = {}
	panel.skeleton_box = 0
	panel.built = false
	panel.fitted = false
}

@(private)
anim_panel_for_graph :: proc(graph: CGUI.Widget_ID) -> ^ANIM_PANEL {
	if graph.index == 0 do return nil
	if ANIM_ANIMATION_PANEL.graph == graph do return &ANIM_ANIMATION_PANEL
	if ANIM_RIG_PANEL.graph == graph do return &ANIM_RIG_PANEL
	return nil
}

// --- catalog registration --------------------------------------------------

@(private)
anim_ng_value :: proc(def: BG.Anim_Config_Def) -> NG.Graph_Value {
	switch def.kind {
	case .Bool:   return NG.Graph_Value(def.bool_value)
	case .Int:    return NG.Graph_Value(def.int_value)
	case .Float:  return NG.Graph_Value(def.float_value)
	case .Vec2:   return NG.Graph_Value(CGUI.Vec2{def.vec2_value.x, def.vec2_value.y})
	case .Vec3:   return NG.Graph_Value(CGUI.Vec3{
		def.vec3_value.x, def.vec3_value.y, def.vec3_value.z,
	})
	case .String: return NG.Graph_Value(def.string_value)
	}
	return NG.Graph_Value(f32(0))
}

@(private)
anim_ng_port :: proc(def: BG.Anim_Port_Def) -> NG.Graph_Port_Desc {
	return NG.Graph_Port_Desc {
		name      = def.name,
		direction = def.direction == .Input ? NG.Graph_Port_Direction.Input : NG.Graph_Port_Direction.Output,
		port_kind = .Data,
		type      = def.type,
		capacity  = def.capacity,
		visible   = true,
	}
}

// anim_register_catalog installs the Animation or Rig node types and kind on a
// CalcUI model. It is GUI-free so the tests can exercise it on a stack graph.
@(private)
anim_register_catalog :: proc(model: ^NG.Node_Graph, kind_name: string) {
	if model == nil do return
	catalog := BG.Animation_Catalog()
	allowed: [dynamic]string
	defer delete(allowed)

	for i in 0 ..< BG.Anim_Catalog_Count(catalog) {
		def := BG.Anim_Catalog_Node(catalog, i)
		if def == nil do continue
		include := (kind_name == BG.ANIM_KIND_ANIMATION && def.in_animation) ||
			(kind_name == BG.ANIM_KIND_RIG && def.in_rig)
		if !include do continue

		inputs: [dynamic]NG.Graph_Port_Desc
		outputs: [dynamic]NG.Graph_Port_Desc
		config: [dynamic]NG.Graph_Config_Entry
		for input in def.inputs do append(&inputs, anim_ng_port(input))
		for output in def.outputs do append(&outputs, anim_ng_port(output))
		for entry in def.config {
			append(&config, NG.Graph_Config_Entry{
				key       = entry.key,
				value     = anim_ng_value(entry),
				read_only = entry.read_only,
				options   = entry.options,
			})
		}
		desc := NG.Graph_Node_Type_Desc {
			name        = def.name,
			short_title = def.name,
			category    = def.category,
			description = def.description,
			inputs      = inputs[:],
			outputs     = outputs[:],
			config      = config[:],
		}
		if NG.Graph_Register_Type(model, desc) >= 0 {
			append(&allowed, def.name)
		}
		delete(inputs)
		delete(outputs)
		delete(config)
	}

	description := "Pose (Rig) graph"
	if kind_name == BG.ANIM_KIND_ANIMATION do description = "Animation graph"
	NG.Graph_Register_Kind(model, NG.Graph_Kind_Desc {
		name          = kind_name,
		description   = description,
		execution     = false,
		allowed_nodes = allowed[:],
	})
}

@(private)
anim_type_compatible :: proc(user_data: rawptr, from_type, to_type: string) -> bool {
	_ = user_data
	return BG.Animation_Type_Compatible(from_type, to_type)
}

// --- panel actions ---------------------------------------------------------

@(private)
anim_graph_configure :: proc(panel: ^ANIM_PANEL) {
	graph := panel.graph
	if graph.index == 0 do return
	model := NG.node_graph_model(panel.gui, graph)
	if model == nil do return
	anim_register_catalog(model, panel.kind)
	NG.node_graph_set_connection_policy(panel.gui, graph, NG.Graph_Connection_Policy {
		allow_cycles    = false,
		type_compatible = anim_type_compatible,
	})
	NG.node_graph_set_kind(panel.gui, graph, panel.kind)
	NG.node_graph_set_style(panel.gui, graph, NG.Graph_Style {
		port_spacing     = 18,
		pin_font_size    = 10,
		lod_compact_zoom = 0.45,
	})
	NG.node_graph_set_grid(panel.gui, graph, true, 20, 4)
	NG.node_graph_set_callbacks(panel.gui, graph, NG.Graph_Callbacks {
		node_double_click   = anim_node_double_click,
		wire_connect_failed = anim_wire_connect_failed,
	})
}

@(private)
anim_node_double_click :: proc(g: ^CGUI.GUI, graph: CGUI.Widget_ID, node: NG.Graph_Node_ID) {
	context = runtime.default_context()
	_ = node
	panel := anim_panel_for_graph(graph)
	if panel != nil && panel.inspector.index != 0 {
		_ = NG.node_graph_inspector_refresh(g, panel.inspector)
	}
}

@(private)
anim_wire_connect_failed :: proc(
	g: ^CGUI.GUI,
	graph: CGUI.Widget_ID,
	from_node: NG.Graph_Node_ID,
	from_port: NG.Graph_Port_ID,
	to_node: NG.Graph_Node_ID,
	to_port: NG.Graph_Port_ID,
) {
	context = runtime.default_context()
	_ = g
	_ = from_node
	_ = from_port
	_ = to_node
	_ = to_port
	if panel := anim_panel_for_graph(graph); panel != nil {
		anim_panel_set_status(panel, "That connection is not allowed.")
	}
}

@(private)
anim_port_id :: proc(
	model: ^NG.Node_Graph,
	node_id: NG.Graph_Node_ID,
	name: string,
	direction: NG.Graph_Port_Direction,
) -> NG.Graph_Port_ID {
	node := NG.Node_Graph_Node_Of(model, node_id)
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
anim_connect_named :: proc(
	gui: ^CGUI.GUI,
	graph: CGUI.Widget_ID,
	from, to: NG.Graph_Node_ID,
	from_name, to_name: string,
) {
	model := NG.node_graph_model(gui, graph)
	if model == nil do return
	from_port := anim_port_id(model, from, from_name, .Output)
	to_port := anim_port_id(model, to, to_name, .Input)
	if from_port.index != 0 && to_port.index != 0 {
		_ = NG.node_graph_connect(gui, graph, from, from_port, to, to_port)
	}
}

@(private)
anim_node_count :: proc(gui: ^CGUI.GUI, graph: CGUI.Widget_ID) -> int {
	model := NG.node_graph_model(gui, graph)
	if model == nil do return 0
	count := 0
	for &node in model.nodes do if node.alive do count += 1
	return count
}

@(private)
anim_populate_default :: proc(panel: ^ANIM_PANEL) {
	graph := panel.graph
	if graph.index == 0 do return
	model := NG.node_graph_model(panel.gui, graph)
	if panel.kind == BG.ANIM_KIND_ANIMATION {
		clip := NG.node_graph_add_typed_node(panel.gui, graph, "Clip Player", CGUI.Vec2{40, 120})
		out := NG.node_graph_add_typed_node(panel.gui, graph, "Anim Output", CGUI.Vec2{360, 120})
		if model != nil && clip.index != 0 {
			NG.Graph_Set_Config_Value(model, clip, "clip", NG.Graph_Value("Idle"))
		}
		anim_connect_named(panel.gui, graph, clip, out, "Pose", "Pose")
	} else {
		input := NG.node_graph_add_typed_node(panel.gui, graph, "Pose Input", CGUI.Vec2{40, 120})
		out := NG.node_graph_add_typed_node(panel.gui, graph, "Pose Output", CGUI.Vec2{360, 120})
		anim_connect_named(panel.gui, graph, input, out, "Pose", "Pose")
	}
	panel.fitted = false
}

@(private)
anim_load_saved :: proc(panel: ^ANIM_PANEL) {
	gui := panel.gui
	if anim_node_count(gui, panel.graph) == 0 do anim_populate_default(panel)
	if len(panel.path) == 0 || !os.exists(panel.path) do return
	data, read_err := os.read_entire_file(panel.path, EXT.allocator)
	if read_err != nil do return
	defer delete(data, EXT.allocator)
	if NG.node_graph_load(gui, panel.graph, string(data)) {
		anim_panel_sync_skeleton_from_graph(panel)
		anim_panel_set_status(panel, fmt.tprintf("Loaded the saved %s.",
			panel.title))
	} else {
		anim_panel_set_status(panel, "The saved graph could not be loaded.")
	}
}

@(private)
anim_panel_reset_default_path :: proc(panel: ^ANIM_PANEL) {
	if panel == nil do return
	path := anim_asset_path(panel, panel.default_file, EXT.allocator)
	if len(path) > 0 {
		anim_string_own(&panel.path, path, EXT.allocator)
		delete(path, EXT.allocator)
	} else {
		anim_string_own(&panel.path, "", EXT.allocator)
	}
}

@(private)
anim_panel_new :: proc(panel: ^ANIM_PANEL) {
	if panel == nil || panel.graph.index == 0 do return
	header := fmt.tprintf("graph version=1 kind=\"%s\"\n", panel.kind)
	if !NG.node_graph_load(panel.gui, panel.graph, header) do return
	NG.node_graph_set_kind(panel.gui, panel.graph, panel.kind)
	anim_panel_reset_default_path(panel)
	anim_populate_default(panel)
	anim_panel_sync_skeleton_from_graph(panel)
	panel.fitted = false
	anim_panel_set_status(panel, fmt.tprintf("New %s.", panel.title))
}

@(private)
anim_panel_save_completion :: proc(panel: ^ANIM_PANEL) -> u64 {
	if panel == &ANIM_RIG_PANEL do return ANIM_DIALOG_RIG_GRAPH_SAVE
	return ANIM_DIALOG_ANIMATION_GRAPH_SAVE
}

@(private)
anim_panel_skeleton_completion :: proc(panel: ^ANIM_PANEL) -> u64 {
	if panel == &ANIM_RIG_PANEL do return ANIM_DIALOG_RIG_SKELETON
	return ANIM_DIALOG_ANIMATION_SKELETON
}

@(private)
anim_panel_open :: proc(panel: ^ANIM_PANEL, completion: u64) {
	if panel == nil do return
	anim_dialog_request(
		completion, ANIM_FILTERS[:],
		anim_dialog_location(fmt.tprintf("assets/graphs/%s", panel.asset_dir)),
		fmt.tprintf("%s: ", panel.title),
	)
}

@(private)
anim_panel_request_save_as :: proc(panel: ^ANIM_PANEL) {
	if panel == nil || panel.graph.index == 0 do return
	anim_dialog_request(
		anim_panel_save_completion(panel), ANIM_FILTERS[:],
		anim_dialog_location(fmt.tprintf("assets/graphs/%s", panel.asset_dir)),
		fmt.tprintf("%s: ", panel.title), kind = .Save,
	)
}

@(private)
anim_panel_request_skeleton :: proc(panel: ^ANIM_PANEL) {
	if panel == nil do return
	anim_dialog_request(
		anim_panel_skeleton_completion(panel), ANIM_SKELETON_FILTERS[:],
		anim_dialog_location("import/skeletons"),
		fmt.tprintf("%s: ", panel.title),
	)
}

@(private)
anim_panel_save :: proc(panel: ^ANIM_PANEL) -> bool {
	if panel == nil || panel.graph.index == 0 do return false
	if len(panel.path) == 0 {
		anim_panel_request_save_as(panel)
		return false
	}
	anim_panel_apply_skeleton_text(panel)
	text := NG.node_graph_save(panel.gui, panel.graph)
	if len(text) == 0 do return false
	defer delete(text)
	if dir := filepath.dir(panel.path); len(dir) > 0 {
		if mk_err := os.make_directory_all(dir); mk_err != nil {
			anim_panel_set_status(panel, fmt.tprintf("Could not create %s.", dir))
			return false
		}
	}
	if write_err := os.write_entire_file(panel.path, transmute([]byte)text); write_err != nil {
		anim_panel_set_status(panel, "Could not write the graph file.")
		return false
	}
	anim_panel_set_status(panel, fmt.tprintf("Saved %s.", filepath.base(panel.path)))
	return true
}

// --- validation ------------------------------------------------------------

@(private)
ANIM_CLIP_REF :: struct {
	name: string,
	id:   u64,
}

@(private)
ANIM_EDITOR_RIG_RESOLVER :: struct {
	graphs: [dynamic]^BG.Graph,
	bones:  [dynamic]string,
	clips:  [dynamic]ANIM_CLIP_REF,
}

@(private)
anim_clip_stable_id :: proc(skeleton_id: u64, name: string) -> u64 {
	h := skeleton_id ~ u64(0xcbf29ce484222325)
	for i in 0 ..< len(name) {
		h ~= u64(name[i])
		h *= 0x100000001b3
	}
	return h if h != 0 else 1
}

@(private)
anim_editor_resolve_clip :: proc(user: rawptr, name: string) -> (id: u64, found: bool) {
	res := cast(^ANIM_EDITOR_RIG_RESOLVER)user
	if res == nil || len(name) == 0 do return 0, false
	for ref in res.clips {
		if strings.equal_fold(ref.name, name) do return ref.id, true
	}
	return 0, false
}

@(private)
anim_editor_resolve_bone :: proc(user: rawptr, name: string) -> bool {
	res := cast(^ANIM_EDITOR_RIG_RESOLVER)user
	if res == nil || len(name) == 0 do return false
	for bone in res.bones {
		if strings.equal_fold(bone, name) do return true
	}
	return false
}

@(private)
anim_resolver_destroy :: proc(res: ^ANIM_EDITOR_RIG_RESOLVER) {
	if res == nil do return
	for graph in res.graphs {
		BG.Graph_Free(graph)
		free(graph, EXT.allocator)
	}
	delete(res.graphs)
	for bone in res.bones {
		if len(bone) > 0 do delete(bone, EXT.allocator)
	}
	delete(res.bones)
	for clip in res.clips {
		if len(clip.name) > 0 do delete(clip.name, EXT.allocator)
	}
	delete(res.clips)
	res^ = {}
}

// anim_resolver_prepare_assets resolves the graph's skeleton metadata and the
// available clips so BF_Graph validation reports unknown clips and bones.
@(private)
anim_resolver_prepare_assets :: proc(res: ^ANIM_EDITOR_RIG_RESOLVER, graph: ^BG.Graph) {
	if res == nil || graph == nil do return
	root := anim_asset_root()
	if len(root) == 0 do return

	has_skeleton := false
	skeleton_id: u64 = 0
	joint_count := 0
	if meta, has_meta := BG.Graph_Get_Metadata(graph, "skeleton"); has_meta {
		meta_text := strings.trim_space(meta)
		skeleton_path := anim_find_skeleton_path(meta_text, context.temp_allocator)
		if len(skeleton_path) > 0 {
			if data, read_err := os.read_entire_file(skeleton_path, EXT.allocator); read_err == nil {
				defer delete(data, EXT.allocator)
				if view, parsed := formats.bsk_view_parse(data, EXT.allocator); parsed {
					defer formats.bsk_view_destroy(&view)
					skeleton_id = view.header.skeleton_id
					joint_count = int(view.header.joint_count)
					has_skeleton = joint_count > 0
					for i in 0 ..< joint_count {
						if name := formats.bsk_joint_name(&view, i); len(name) > 0 {
							anim_add_unique_string(&res.bones, name)
						}
						if alias := formats.bsk_joint_alias(&view, i); len(alias) > 0 {
							anim_add_unique_string(&res.bones, alias)
						}
					}
				}
			}
		}
	}

	dir, dir_err := filepath.join({root, "animations"}, context.temp_allocator)
	if dir_err != nil do return
	entries, read_err := os.read_directory_by_path(dir, -1, EXT.allocator)
	if read_err != nil do return
	defer {
		for entry in entries do os.file_info_delete(entry, EXT.allocator)
		delete(entries, EXT.allocator)
	}

	for entry in entries {
		if entry.type != .Regular do continue
		if !strings.equal_fold(filepath.ext(entry.name), ".bANIM") do continue
		path, join_err := filepath.join({dir, entry.name}, context.temp_allocator)
		if join_err != nil do continue
		data, file_err := os.read_entire_file(path, EXT.allocator)
		if file_err != nil do continue
		view, parsed := formats.banim_view_parse(data, EXT.allocator)
		if !parsed {
			delete(data, EXT.allocator)
			continue
		}
		header := view.header
		matches := true
		if has_skeleton {
			matches = header.skeleton_id == skeleton_id && int(header.joint_count) == joint_count
		}
		if matches {
			name := formats.banim_name(&view)
			if len(name) == 0 do name = anim_strip_extension(entry.name)
			duplicate := false
			for ref in res.clips {
				if strings.equal_fold(ref.name, name) {
					duplicate = true
					break
				}
			}
			if !duplicate {
				id: u64 = 0
				if db := EXT.asset_db; Core.asset_db_is_valid(db) {
					source := fmt.tprintf("animations/%s", entry.name)
					asset := Core.asset_find(db, .Animation, source)
					if asset != Core.ASSET_INVALID do id = u64(asset)
				}
				if id == 0 do id = anim_clip_stable_id(header.skeleton_id, name)
				append(&res.clips, ANIM_CLIP_REF{
					name = strings.clone(name, EXT.allocator),
					id   = id,
				})
			}
		}
		formats.banim_view_destroy(&view)
		delete(data, EXT.allocator)
	}
}

@(private)
anim_panel_sync_skeleton_from_graph :: proc(panel: ^ANIM_PANEL) {
	if panel == nil || panel.gui == nil || panel.graph.index == 0 do return
	value, _ := NG.node_graph_get_metadata(panel.gui, panel.graph, "skeleton")
	anim_string_own(&panel.skeleton_meta, strings.trim_space(value), EXT.allocator)
	if panel.skeleton_box != 0 do anim_set_text(panel.skeleton_box, panel.skeleton_meta)
}

@(private)
anim_panel_apply_skeleton_text :: proc(panel: ^ANIM_PANEL) {
	if panel == nil || panel.gui == nil || panel.graph.index == 0 || panel.skeleton_box == 0 do return
	w := EXT.widgets
	if w == nil || w.get_text == nil do return
	buf: [260]u8
	n := w.get_text(w.instance, EXT.ui_ctx, panel.skeleton_box, &buf[0], u32(len(buf)))
	text := strings.trim_space(string(buf[:n]))
	if text == panel.skeleton_meta do return
	anim_string_own(&panel.skeleton_meta, text, EXT.allocator)
	NG.node_graph_set_metadata(panel.gui, panel.graph, "skeleton", panel.skeleton_meta)
}

@(private)
anim_editor_resolve_rig :: proc(user: rawptr, name: string) -> ^BG.Graph {
	res := cast(^ANIM_EDITOR_RIG_RESOLVER)user
	if res == nil || len(name) == 0 do return nil

	candidate := name
	if !os.exists(candidate) {
		root, ok := anim_project_root(context.temp_allocator)
		if !ok do return nil
		candidates := [?]string{name, fmt.tprintf("%s.bgraph", name)}
		for item in candidates {
			path, join_err := filepath.join({root, "assets", "graphs", "rig", item}, context.temp_allocator)
			if join_err == nil && os.exists(path) {
				candidate = path
				break
			}
		}
		if candidate == name do return nil
	}

	graph := new(BG.Graph, EXT.allocator)
	if graph == nil do return nil
	if !BG.Graph_Load_File(graph, candidate) {
		free(graph, EXT.allocator)
		return nil
	}
	append(&res.graphs, graph)
	return graph
}

@(private)
anim_panel_validate :: proc(panel: ^ANIM_PANEL) {
	if panel == nil || panel.graph.index == 0 do return
	anim_panel_apply_skeleton_text(panel)
	text := NG.node_graph_save(panel.gui, panel.graph)
	if len(text) == 0 do return
	defer delete(text)

	graph: BG.Graph
	defer BG.Graph_Free(&graph)
	if !BG.Graph_Parse_Text(&graph, text) {
		anim_panel_set_status(panel, "Could not read the graph for validation.")
		anim_log(fmt.tprintf("%s: could not parse the graph for validation\n",
			panel.title), reveal = true)
		return
	}

	resolver: ANIM_EDITOR_RIG_RESOLVER
	defer anim_resolver_destroy(&resolver)
	anim_resolver_prepare_assets(&resolver, &graph)
	resolver_options := BG.Compile_Resolver {
		user        = &resolver,
		resolve_rig = anim_editor_resolve_rig,
	}
	if len(resolver.clips) > 0 do resolver_options.resolve_clip = anim_editor_resolve_clip
	if len(resolver.bones) > 0 do resolver_options.resolve_bone = anim_editor_resolve_bone
	options := BG.Compile_Options {
		resolver = resolver_options,
	}
	result := BG.Compile_Graph(&graph, options)
	defer BG.Compile_Result_Free(&result)

	if result.ok {
		anim_panel_set_status(panel, fmt.tprintf("Valid: %d nodes, %d states.",
			len(result.program.nodes), len(result.program.states)))
		anim_log(fmt.tprintf("%s: valid (%d nodes, %d states)\n",
			panel.title, len(result.program.nodes),
			len(result.program.states)))
		return
	}

	errors := BG.Compile_Error_Count(&result)
	anim_panel_set_status(panel, fmt.tprintf("Invalid: %d error(s).", errors))
	anim_log(fmt.tprintf("%s: %d error(s), %d diagnostic(s)\n",
		panel.title, errors, BG.Compile_Diagnostic_Count(&result)),
		reveal = true)
	for diag in result.diagnostics {
		severity := diag.severity == .Warning ? "warning" : "error"
		location := ""
		if diag.node.index != 0 {
			location = fmt.tprintf(" node #%d %s", diag.node.index, diag.node_type)
		} else if len(diag.node_type) > 0 {
			location = fmt.tprintf(" %s", diag.node_type)
		}
		if len(diag.port) > 0 {
			location = fmt.tprintf("%s.%s", location, diag.port)
		}
		anim_log(fmt.tprintf("  %s%s: %s\n", severity, location, diag.message))
	}
}

// --- button/dialog callbacks -----------------------------------------------

@(private)
anim_animation_new_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_new(&ANIM_ANIMATION_PANEL)
}

@(private)
anim_rig_new_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_new(&ANIM_RIG_PANEL)
}

@(private)
anim_animation_open_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_open(&ANIM_ANIMATION_PANEL, ANIM_DIALOG_ANIMATION_GRAPH)
}

@(private)
anim_rig_open_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_open(&ANIM_RIG_PANEL, ANIM_DIALOG_RIG_GRAPH)
}

@(private)
anim_animation_save_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	if anim_panel_save(&ANIM_ANIMATION_PANEL) do anim_log("animation graph: saved\n")
}

@(private)
anim_rig_save_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	if anim_panel_save(&ANIM_RIG_PANEL) do anim_log("rig graph: saved\n")
}

@(private)
anim_animation_validate_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_validate(&ANIM_ANIMATION_PANEL)
}

@(private)
anim_rig_validate_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_validate(&ANIM_RIG_PANEL)
}

@(private)
anim_animation_save_as_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_request_save_as(&ANIM_ANIMATION_PANEL)
}

@(private)
anim_rig_save_as_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_request_save_as(&ANIM_RIG_PANEL)
}

@(private)
anim_animation_skeleton_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_request_skeleton(&ANIM_ANIMATION_PANEL)
}

@(private)
anim_rig_skeleton_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	anim_panel_request_skeleton(&ANIM_RIG_PANEL)
}

@(private)
anim_graph_save_dialog :: proc "c" (user: rawptr, path: [^]u8, path_len: u32) {
	context = runtime.default_context()
	panel := cast(^ANIM_PANEL)user
	if panel == nil || panel.graph.index == 0 || path_len == 0 do return
	file := string(path[:path_len])
	save_path := file
	allocated := false
	if !strings.equal_fold(filepath.ext(file), ".bgraph") {
		save_path = fmt.aprintf("%s.bgraph", file, allocator = EXT.allocator)
		allocated = true
	}
	defer if allocated do delete(save_path, EXT.allocator)
	anim_string_own(&panel.path, save_path, EXT.allocator)
	if anim_panel_save(panel) {
		anim_log(fmt.tprintf("%s: saved %s\n", panel.title, save_path), reveal = true)
	}
}

@(private)
anim_skeleton_dialog :: proc "c" (user: rawptr, path: [^]u8, path_len: u32) {
	context = runtime.default_context()
	panel := cast(^ANIM_PANEL)user
	if panel == nil || path_len == 0 do return
	file := strings.trim_space(string(path[:path_len]))
	if len(file) == 0 do return
	value := file
	if relative, ok := anim_asset_relative_source(file, context.temp_allocator); ok {
		value = relative
	}
	anim_string_own(&panel.skeleton_meta, value, EXT.allocator)
	if panel.gui != nil && panel.graph.index != 0 {
		NG.node_graph_set_metadata(panel.gui, panel.graph, "skeleton", panel.skeleton_meta)
	}
	if panel.skeleton_box != 0 do anim_set_text(panel.skeleton_box, panel.skeleton_meta)
	anim_preview_set_skeleton(&panel.preview, panel.skeleton_meta)
	anim_panel_set_status(
		panel, fmt.tprintf("Skeleton binding set to %s.", filepath.base(panel.skeleton_meta)),
	)
}

@(private)
anim_graph_dialog :: proc "c" (user: rawptr, path: [^]u8, path_len: u32) {
	context = runtime.default_context()
	panel := cast(^ANIM_PANEL)user
	if panel == nil || panel.graph.index == 0 || path_len == 0 do return
	file := string(path[:path_len])
	data, read_err := os.read_entire_file(file, EXT.allocator)
	if read_err != nil {
		anim_log(fmt.tprintf("%s: could not read %s\n",
			panel.title, file), reveal = true)
		return
	}
	defer delete(data, EXT.allocator)
	parsed: BG.Graph
	parse_ok := BG.Graph_Parse_Text(&parsed, string(data))
	if parse_ok {
		defer BG.Graph_Free(&parsed)
		if !BG.Type_Matches(parsed.kind_name, panel.kind) {
			anim_log(fmt.tprintf("%s: %s has kind %q, not %q\n",
				panel.title, file, parsed.kind_name, panel.kind), reveal = true)
			anim_panel_set_status(panel, "Wrong graph kind for this panel.")
			return
		}
	}
	if !NG.node_graph_load(panel.gui, panel.graph, string(data)) {
		anim_log(fmt.tprintf("%s: %s is not a %s graph\n",
			panel.title, file, panel.kind), reveal = true)
		return
	}
	anim_string_own(&panel.path, file, EXT.allocator)
	anim_panel_sync_skeleton_from_graph(panel)
	anim_preview_set_skeleton(&panel.preview, panel.skeleton_meta)
	panel.fitted = false
	anim_panel_set_status(panel, fmt.tprintf("Loaded %s.", filepath.base(file)))
	anim_log(fmt.tprintf("%s: loaded %s\n", panel.title, file),
		reveal = true)
}

// --- panel construction ----------------------------------------------------

@(private)
anim_make_shell :: proc(
	gui: ^CGUI.GUI,
	panel: u64,
	prefix: string,
) -> (root, toolbar: CGUI.Widget_ID) {
	root = CGUI.Make_VBox(gui, anim_unpack(panel), CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.root", prefix),
			anchors       = {0, 0, 1, 1},
			offsets       = {6, 6, -6, -6},
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			separation    = 6,
			clip_contents = .On,
		},
	})
	toolbar = CGUI.Make_HBox(gui, root, CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.toolbar", prefix),
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill},
			min_size      = {0, 26},
			shrink_weight = 1,
			separation    = 6,
			clip_contents = .On,
		},
	})
	return
}

@(private)
anim_toolbar_button :: proc(
	gui: ^CGUI.GUI,
	parent: CGUI.Widget_ID,
	text: string,
	action: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID),
) -> CGUI.Widget_ID {
	return CGUI.Make_Button(gui, parent, CGUI.Button_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = text,
			min_size      = {40, 22},
			size_flags_h  = {.Fill},
			shrink_weight = 1,
			use_theme     = true,
		},
		text       = text,
		on_pressed = action,
	})
}

@(private)
anim_status_label :: proc(
	gui: ^CGUI.GUI,
	parent: CGUI.Widget_ID,
	name, text: string,
) -> CGUI.Widget_ID {
	return CGUI.Make_Label(gui, parent, CGUI.Label_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = name,
			size_flags_h  = {.Fill, .Expand},
			size_flags_v  = {.Fill},
			shrink_weight = 1,
			min_size      = {40, 0},
			style         = CGUI.Style{text = CGUI.Text_Style {
				colour = CGUI.RGBA(0.55, 0.62, 0.72, 1),
				size   = 11,
				align  = .Right,
				valign = .Center,
				clip   = true,
				overrun = .Ellipsis,
			}},
		},
		text = text,
	})
}

@(private)
anim_make_preview_widget :: proc(parent_packed: u64, prefix: string, fill: bool) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_texture_rect == nil do return 0
	style := CoreUI.UI_Widget_Style {
		has_box        = true,
		bg             = {0.06, 0.07, 0.09, 1},
		border         = {0.25, 0.30, 0.38, 1},
		border_width   = 1,
		corner_radius  = 4,
		min_size       = fill ? [2]f32{200, 140} : [2]f32{260, 200},
		size_flags_h   = fill ? (CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND) : CoreUI.UI_SIZE_FILL,
		size_flags_v   = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
		shrink_weight  = 1,
		clip           = true,
	}
	name := fmt.tprintf("anim.%s.preview", prefix)
	return w.make_texture_rect(
		w.instance, EXT.ui_ctx, parent_packed,
		raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, &style, 0,
	)
}

@(private)
anim_make_meta_bar :: proc(
	gui: ^CGUI.GUI,
	root: CGUI.Widget_ID,
	prefix: string,
	browse: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID),
) -> u64 {
	bar := CGUI.Make_HBox(gui, root, CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.meta", prefix),
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill},
			min_size      = {0, 22},
			shrink_weight = 1,
			separation    = 6,
			clip_contents = .On,
		},
	})
	_ = CGUI.Make_Label(gui, bar, CGUI.Label_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.skeleton_label", prefix),
			size_flags_v  = {.Fill},
			min_size      = {120, 0},
			shrink_weight = 1,
			style         = CGUI.Style{text = CGUI.Text_Style {
				colour  = CGUI.RGBA(0.55, 0.62, 0.72, 1),
				size    = 11,
				valign  = .Center,
				clip    = true,
				overrun = .Ellipsis,
			}},
		},
		text = "Skeleton binding:",
	})
	w := EXT.widgets
	if w == nil || w.make_text_box == nil do return 0
	style := CoreUI.UI_Widget_Style {
		size_flags_h = CoreUI.UI_SIZE_FILL | CoreUI.UI_SIZE_EXPAND,
		size_flags_v = CoreUI.UI_SIZE_FILL,
		min_size     = {120, 20},
		shrink_weight = 1,
		text         = {size = 11, clip = true, overrun = 1},
	}
	name := fmt.tprintf("anim.%s.skeleton", prefix)
	text := ""
	box := w.make_text_box(
		w.instance, EXT.ui_ctx, anim_pack(bar),
		raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)),
		&style, 260,
	)
	_ = CGUI.Make_Button(gui, bar, CGUI.Button_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.skeleton_browse", prefix),
			min_size      = {64, 20},
			size_flags_v  = {.Fill},
			shrink_weight = 1,
			use_theme     = true,
		},
		text       = "Browse...",
		on_pressed = browse,
	})
	return box
}

@(private)
anim_make_canvas :: proc(
	gui: ^CGUI.GUI,
	root: CGUI.Widget_ID,
	prefix: string,
) -> (graph, inspector: CGUI.Widget_ID, preview_widget: u64) {
	area := CGUI.Make_HBox(gui, root, CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.area", prefix),
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			separation    = 6,
			clip_contents = .On,
		},
	})
	graph = NG.Make_Node_Graph(gui, area, NG.Node_Graph_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.canvas", prefix),
			min_size      = {160, 0},
			size_flags_h  = {.Fill, .Expand},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			use_theme     = true,
			clip_contents = .On,
		},
		grid_size  = 20,
		grid_major = 4,
	})
	preview_widget = anim_make_preview_widget(anim_pack(area), prefix, false)
	inspector = NG.Make_Node_Graph_Inspector(gui, area, NG.Node_Graph_Inspector_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = fmt.tprintf("anim.%s.inspector", prefix),
			min_size      = {220, 0},
			max_size      = {260, 0},
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			use_theme     = true,
			clip_contents = .On,
		},
		graph       = graph,
		show_header = true,
		show_tabs   = true,
	})
	return
}

@(private)
anim_graph_build :: proc(
	panel: ^ANIM_PANEL,
	panel_handle: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	anim_panel_free(panel)
	gui := anim_gui()
	if gui == nil {
		anim_log("animation graph: the editor UI is unavailable\n", reveal = true)
		return
	}
	panel.gui = gui
	panel.panel = panel_handle
	prefix := panel.kind == BG.ANIM_KIND_ANIMATION ? "animation" : "rig"

	root, toolbar := anim_make_shell(gui, panel_handle, prefix)
	if panel.kind == BG.ANIM_KIND_ANIMATION {
		anim_toolbar_button(gui, toolbar, "New", anim_animation_new_pressed)
		anim_toolbar_button(gui, toolbar, "Open...", anim_animation_open_pressed)
		anim_toolbar_button(gui, toolbar, "Save", anim_animation_save_pressed)
		anim_toolbar_button(gui, toolbar, "Save As...", anim_animation_save_as_pressed)
		anim_toolbar_button(gui, toolbar, "Validate", anim_animation_validate_pressed)
	} else {
		anim_toolbar_button(gui, toolbar, "New", anim_rig_new_pressed)
		anim_toolbar_button(gui, toolbar, "Open...", anim_rig_open_pressed)
		anim_toolbar_button(gui, toolbar, "Save", anim_rig_save_pressed)
		anim_toolbar_button(gui, toolbar, "Save As...", anim_rig_save_as_pressed)
		anim_toolbar_button(gui, toolbar, "Validate", anim_rig_validate_pressed)
	}
	panel.status = anim_status_label(
		gui, toolbar, fmt.tprintf("anim.%s.status", prefix),
		"Authoring graph: Validate compiles it through BF_Graph.",
	)
	browse := panel.kind == BG.ANIM_KIND_ANIMATION ? anim_animation_skeleton_pressed : anim_rig_skeleton_pressed
	panel.skeleton_box = anim_make_meta_bar(gui, root, prefix, browse)
	preview_widget: u64
	panel.graph, panel.inspector, preview_widget = anim_make_canvas(gui, root, prefix)
	anim_preview_init(&panel.preview, preview_widget)
	anim_graph_configure(panel)
	path := anim_asset_path(panel, panel.default_file, EXT.allocator)
	anim_string_own(&panel.path, path, EXT.allocator)
	if len(path) > 0 do delete(path, EXT.allocator)
	anim_load_saved(panel)
	anim_panel_sync_skeleton_from_graph(panel)
	panel.built = panel.graph.index != 0

}

// --- per-frame panel step --------------------------------------------------

@(private)
anim_panel_step :: proc(panel: ^ANIM_PANEL) {
	if panel == nil || !panel.built || panel.gui == nil do return
	visible := true
	if w := EXT.widgets; w != nil && panel.panel != 0 {
		if w.get_shown != nil {
			visible = w.get_shown(w.instance, EXT.ui_ctx, panel.panel)
		} else if w.get_visible != nil {
			visible = w.get_visible(w.instance, EXT.ui_ctx, panel.panel)
		}
	}
	if !visible {
		anim_preview_sync(&panel.preview, false)
		return
	}
	anim_panel_apply_skeleton_text(panel)
	anim_preview_set_skeleton(&panel.preview, panel.skeleton_meta)
	anim_preview_sync(&panel.preview, true)
	if panel.inspector.index != 0 do _ = NG.node_graph_inspector_refresh(panel.gui, panel.inspector)
	if !panel.fitted {
		if w := CGUI.Widget_Get(panel.gui, panel.graph);
		   w != nil && w.rect.w > 1 {
			NG.node_graph_fit_view(panel.gui, panel.graph)
			panel.fitted = true
		}
	}
}

// Build adapter names used by Mod.odin's tool registration.
@(private)
anim_animation_graph_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	anim_graph_build(&ANIM_ANIMATION_PANEL, panel, ui_ctx, widgets)
}

@(private)
anim_rig_graph_build :: proc "c" (
	user: rawptr,
	panel: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	anim_graph_build(&ANIM_RIG_PANEL, panel, ui_ctx, widgets)
}
