// Engine/src/Shared/Editor_Graph/Graph_Panel.odin
//
// Shared node-graph panel plumbing for editor extensions. Extensions compile
// this source against the host-owned UI service and BF_UI facade so graph
// tools share identical shell geometry, node-graph configuration, status
// readouts and atomic save/load behaviour.
package Editor_Graph

import "core:os"
import "core:path/filepath"

import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"
import CGUI "../../Modules/BF_UI/facade"

pack_widget :: proc(id: CGUI.Widget_ID) -> u64 {
	return u64(id.index) | (u64(id.generation) << 32)
}

unpack_widget :: proc(handle: u64) -> CGUI.Widget_ID {
	return CGUI.Widget_ID{index = u32(handle & 0xFFFF_FFFF), generation = u32(handle >> 32)}
}

Graph_Shell_Opts :: struct {
	pad: f32,
}

make_shell :: proc(
	gui: ^CGUI.GUI,
	panel: u64,
	root_name, toolbar_name: string,
	opts := Graph_Shell_Opts{pad = 8},
) -> (root, toolbar: CGUI.Widget_ID) {
	root = CGUI.Make_VBox(gui, unpack_widget(panel), CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = root_name,
			anchors       = {0, 0, 1, 1},
			offsets       = {opts.pad, opts.pad, -opts.pad, -opts.pad},
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			separation    = 4,
			clip_contents = .On,
		},
	})
	toolbar = CGUI.Make_HBox(gui, root, CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = toolbar_name,
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill},
			min_size      = {0, 22},
			shrink_weight = 1,
			separation    = 4,
			clip_contents = .On,
		},
	})
	return
}

// make_canvas builds the graph canvas that fills the tool panel. The node
// inspector is docked separately in the Inspector host through make_inspector.
make_canvas :: proc(
	gui: ^CGUI.GUI,
	root: CGUI.Widget_ID,
	area_name, canvas_name: string,
	canvas_min_w: f32,
) -> CGUI.Widget_ID {
	area := CGUI.Make_HBox(gui, root, CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = area_name,
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			separation    = 4,
			clip_contents = .On,
		},
	})
	return CGUI.Make_Node_Graph(gui, area, CGUI.Node_Graph_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = canvas_name,
			min_size      = {canvas_min_w, 0},
			size_flags_h  = {.Fill, .Expand},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			use_theme     = true,
			clip_contents = .On,
		},
		grid_size  = 20,
		grid_major = 4,
	})
}

// make_inspector builds a node graph inspector inside a docked tab page.
make_inspector :: proc(
	gui: ^CGUI.GUI,
	page: u64,
	name: string,
	graph: CGUI.Widget_ID,
) -> CGUI.Widget_ID {
	return CGUI.Make_Node_Graph_Inspector(gui, unpack_widget(page), CGUI.Node_Graph_Inspector_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = name,
			anchors       = {0, 0, 1, 1},
			offsets       = {0, 0, 0, 0},
			size_flags_h  = {.Fill, .Expand},
			size_flags_v  = {.Fill, .Expand},
			shrink_weight = 1,
			use_theme     = true,
			clip_contents = .On,
		},
		graph       = graph,
		show_header = true,
		show_tabs   = true,
	})
}

status_label :: proc(
	gui: ^CGUI.GUI,
	parent: CGUI.Widget_ID,
	name, text: string,
	size: f32,
	min_width: f32 = 0,
) -> CGUI.Widget_ID {
	return CGUI.Make_Label(gui, parent, CGUI.Label_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = name,
			size_flags_h  = {.Fill, .Expand},
			size_flags_v  = {.Fill},
			shrink_weight = 1,
			min_size      = {min_width, 0},
			style         = CGUI.Style{text = CGUI.Text_Style {
				colour  = CGUI.RGBA(0.55, 0.62, 0.72, 1),
				size    = size,
				align   = .Right,
				valign  = .Center,
				clip    = true,
				overrun = .Ellipsis,
			}},
		},
		text = text,
	})
}

toolbar_button :: proc(
	gui: ^CGUI.GUI,
	parent: CGUI.Widget_ID,
	text: string,
	action: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID),
	min_width: f32 = 0,
) -> CGUI.Widget_ID {
	return CGUI.Make_Button(gui, parent, CGUI.Button_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = text,
			min_size      = {min_width, 18},
			size_flags_h  = {.Fill},
			shrink_weight = 1,
			use_theme     = true,
		},
		text       = text,
		on_pressed = action,
	})
}

apply_config :: proc(
	gui: ^CGUI.GUI,
	graph: CGUI.Widget_ID,
	kind: string,
	type_compatible: proc(user_data: rawptr, from_type, to_type: string) -> bool,
	allow_cycles: bool,
	callbacks: CGUI.Graph_Callbacks,
) {
	CGUI.node_graph_set_connection_policy(gui, graph, CGUI.Graph_Connection_Policy {
		allow_cycles    = allow_cycles,
		type_compatible = type_compatible,
	})
	CGUI.node_graph_set_kind(gui, graph, kind)
	CGUI.node_graph_set_style(gui, graph, CGUI.Graph_Style {
		port_spacing     = 18,
		pin_font_size    = 10,
		lod_compact_zoom = 0.45,
	})
	CGUI.node_graph_set_grid(gui, graph, true, 20, 4)
	CGUI.node_graph_set_callbacks(gui, graph, callbacks)
}

clear_baked_colours :: proc(gui: ^CGUI.GUI, graph: CGUI.Widget_ID) {
	model := CGUI.node_graph_model(gui, graph)
	if model == nil do return
	for &node_type in model.types do node_type.colour = {}
	for &node in model.nodes do node.colour = {}
}

live_nodes :: proc(gui: ^CGUI.GUI, graph: CGUI.Widget_ID) -> int {
	model := CGUI.node_graph_model(gui, graph)
	if model == nil do return 0
	count := 0
	for &node in model.nodes do if node.alive do count += 1
	return count
}

port_id :: proc(
	model: ^CGUI.Node_Graph,
	node_id: CGUI.Graph_Node_ID,
	name: string,
	direction: CGUI.Graph_Port_Direction,
) -> CGUI.Graph_Port_ID {
	node := CGUI.Node_Graph_Node_Of(model, node_id)
	if node == nil do return CGUI.INVALID_GRAPH_PORT_ID
	for &port in node.ports {
		if !port.alive || port.name != name do continue
		if direction == .Input && port.direction != .Input && port.direction != .Both do continue
		if direction == .Output && port.direction != .Output && port.direction != .Both do continue
		return port.id
	}
	return CGUI.INVALID_GRAPH_PORT_ID
}

load_path :: proc(
	gui: ^CGUI.GUI,
	graph: CGUI.Widget_ID,
	path: string,
	allocator := context.allocator,
) -> (loaded: bool, read_ok: bool) {
	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil do return false, false
	defer delete(data, allocator)
	loaded = CGUI.node_graph_load(gui, graph, string(data))
	if loaded do clear_baked_colours(gui, graph)
	return
}

write_graph :: proc(
	gui: ^CGUI.GUI,
	graph: CGUI.Widget_ID,
	path, what: string,
) -> (ok: bool, status: string) {
	if graph.index == 0 || len(path) == 0 do return false, "Could not write the graph."
	text := CGUI.node_graph_save(gui, graph)
	if len(text) == 0 do return false, "Could not write the graph."
	defer delete(text)
	return CoreEditor.editor_write_text_atomic(path, text, what)
}

// panel_step refreshes a graph panel's inspector and fits the view once the
// graph widget has a real width.
panel_step :: proc(
	gui: ^CGUI.GUI,
	widgets: ^CoreUI.UI_Widget_Service,
	ui_ctx: rawptr,
	panel: u64,
	inspector, graph: CGUI.Widget_ID,
	fitted: ^bool,
) -> bool {
	if gui == nil do return false
	if widgets != nil && widgets.get_visible != nil && panel != 0 {
		if !widgets.get_visible(widgets.instance, ui_ctx, panel) do return false
	}
	if inspector.index != 0 do _ = CGUI.node_graph_inspector_refresh(gui, inspector)
	if !fitted^ {
		if w := CGUI.Widget_Get(gui, graph); w != nil && w.rect.w > 1 {
			CGUI.node_graph_fit_view(gui, graph)
			fitted^ = true
		}
	}
	return true
}

// asset_path resolves a graph file under assets/graphs/<subdir>.
asset_path :: proc(subdir, file: string, allocator := context.allocator) -> string {
	return CoreEditor.editor_graph_asset_path(subdir, file, allocator)
}

// asset_relative_source converts an absolute asset path under the project's
// assets folder to a portable source string.
asset_relative_source :: proc(path: string, allocator := context.allocator) -> (string, bool) {
	root, ok := CoreEditor.editor_project_root(context.temp_allocator)
	if !ok do return "", false
	assets, join_err := filepath.join({root, "assets"}, context.temp_allocator)
	if join_err != nil do return "", false
	return CoreEditor.editor_asset_relative(assets, path, allocator)
}

strip_extension :: proc(name: string) -> string {
	ext := filepath.ext(name)
	if len(ext) == 0 do return name
	return name[:len(name) - len(ext)]
}

status_set_text :: proc(widgets: ^CoreUI.UI_Widget_Service, ui_ctx: rawptr, widget: u64, text: string) {
	CoreUI.ui_editor_set_text(widgets, ui_ctx, widget, text)
}
