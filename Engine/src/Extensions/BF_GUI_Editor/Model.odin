// Engine/src/Extensions/BF_GUI_Editor/Model.odin
//
// Pure editor helpers: widget type catalogue, layout presets, number and
// rectangle formatting, and snapping. The canonical document itself is the
// BF_UI/CalcUI Scene_Doc; nothing here stores scene state.
package BF_GUI_Editor

import "core:fmt"
import "core:strconv"
import "core:strings"

GUI_EDITOR_DEFAULT_STAGE_W :: f32(960)
GUI_EDITOR_DEFAULT_STAGE_H :: f32(540)
GUI_EDITOR_MIN_NODE        :: f32(4)
GUI_EDITOR_SNAP_DISTANCE   :: f32(6)
GUI_EDITOR_HANDLE_HIT      :: f32(7)
GUI_EDITOR_HANDLE_SIZE     :: f32(7)
GUI_EDITOR_DRAG_THRESHOLD  :: f32(3)
GUI_EDITOR_VIEWPORT_MARGIN :: f32(24)
GUI_EDITOR_MIN_ZOOM        :: f32(0.1)
GUI_EDITOR_MAX_ZOOM        :: f32(4)

GUI_EDITOR_PROP_ANCHORS     :: "anchors"
GUI_EDITOR_PROP_OFFSETS     :: "offsets"
GUI_EDITOR_PROP_VISIBLE     :: "visible"
GUI_EDITOR_PROP_INTERACTIVE :: "interactive"
GUI_EDITOR_PROP_TEXT        :: "text"
GUI_EDITOR_PROP_VARIATION   :: "variation"

GUI_Editor_Layout_Preset :: enum {
	Top_Left,
	Top_Right,
	Bottom_Left,
	Bottom_Right,
	Center_Left,
	Center_Top,
	Center_Right,
	Center_Bottom,
	Center,
	Left_Wide,
	Top_Wide,
	Right_Wide,
	Bottom_Wide,
	VCenter_Wide,
	HCenter_Wide,
	Full_Rect,
	Custom,
}

GUI_EDITOR_PRESET_NAMES := [len(GUI_Editor_Layout_Preset)]string {
	"Top Left",
	"Top Right",
	"Bottom Left",
	"Bottom Right",
	"Center Left",
	"Center Top",
	"Center Right",
	"Center Bottom",
	"Center",
	"Left Wide",
	"Top Wide",
	"Right Wide",
	"Bottom Wide",
	"VCenter Wide",
	"HCenter Wide",
	"Full Rect",
	"Custom",
}

// Widget types with CalcUI scene constructors.
GUI_EDITOR_WIDGET_TYPES := [?]string {
	"Panel",
	"Button",
	"Label",
	"TextBox",
	"VBox",
	"HBox",
	"Split",
	"Tabs",
	"GridContainer",
	"MarginContainer",
	"CenterContainer",
	"PanelContainer",
	"ScrollContainer",
	"FlowContainer",
	"AspectRatioContainer",
	"TabContainer",
	"CheckBox",
	"OptionButton",
	"MenuButton",
	"LinkButton",
	"HSlider",
	"VSlider",
	"SpinBox",
	"ProgressBar",
	"ColorRect",
	"TextureRect",
	"NinePatchRect",
	"ReferenceRect",
	"RichTextLabel",
	"ItemList",
	"Tree",
	"TabBar",
	"HSeparator",
	"VSeparator",
	"MenuBar",
	"PopupMenu",
	"PopupPanel",
	"AcceptDialog",
	"ConfirmationDialog",
	"FileDialog",
	"Toast",
	"CommandPalette",
	"Rating",
	"Segmented",
	"ToggleSwitch",
	"ComboBox",
	"VirtualList",
	"DataTable",
	"DatePicker",
	"TimePicker",
	"ColorPicker",
	"EmojiPicker",
	"Accordion",
	"ContextMenu",
	"ChatInput",
	"SearchField",
	"NumberInput",
	"Tooltip",
	"Chart",
	"Canvas",
	"FileViewer",
	"RichTextEditor",
	"VectorDrawing",
	"AudioPlayer",
	"Gizmo",
}

GUI_Editor_Widget_Category :: struct {
	name:  string,
	types: []string,
}

// Widget-type tree shown under the hierarchy's add controls. Every type in
// GUI_EDITOR_WIDGET_TYPES is listed once in a collapsible category.
GUI_EDITOR_WIDGET_CATEGORIES := [?]GUI_Editor_Widget_Category {
	{"Containers", []string{
		"Panel", "PanelContainer", "VBox", "HBox", "GridContainer",
		"MarginContainer", "CenterContainer", "ScrollContainer", "FlowContainer",
		"AspectRatioContainer", "Split", "Tabs", "TabContainer", "Accordion",
		"HSeparator", "VSeparator",
	}},
	{"Basic Controls", []string{
		"Button", "CheckBox", "OptionButton", "ComboBox", "MenuButton",
		"LinkButton", "ToggleSwitch", "Segmented", "Rating",
	}},
	{"Input", []string{
		"TextBox", "SearchField", "NumberInput", "HSlider", "VSlider",
		"SpinBox", "DatePicker", "TimePicker", "ColorPicker", "EmojiPicker",
		"ChatInput",
	}},
	{"Display", []string{
		"Label", "RichTextLabel", "ProgressBar", "ColorRect", "TextureRect",
		"NinePatchRect", "ReferenceRect", "Chart", "Canvas", "VectorDrawing",
		"Tooltip",
	}},
	{"Lists & Data", []string{
		"ItemList", "Tree", "TabBar", "VirtualList", "DataTable",
		"FileViewer", "RichTextEditor", "AudioPlayer", "Gizmo",
	}},
	{"Menus & Popups", []string{
		"MenuBar", "PopupMenu", "PopupPanel", "ContextMenu", "AcceptDialog",
		"ConfirmationDialog", "FileDialog", "CommandPalette", "Toast",
	}},
}

GUI_Editor_Device_Preset :: struct {
	label: string,
	w, h:  f32,
}

GUI_EDITOR_DEVICE_PRESETS := [?]GUI_Editor_Device_Preset {
	{"Default 960 x 540", 960, 540},
	{"Desktop 1280 x 720", 1280, 720},
	{"Full HD 1920 x 1080", 1920, 1080},
	{"Tablet 768 x 1024", 768, 1024},
	{"Handheld 1280 x 800", 1280, 800},
	{"Mobile 390 x 844", 390, 844},
}

GUI_EDITOR_DEVICE_NAMES := [len(GUI_EDITOR_DEVICE_PRESETS)]string {
	"Default 960 x 540",
	"Desktop 1280 x 720",
	"Full HD 1920 x 1080",
	"Tablet 768 x 1024",
	"Handheld 1280 x 800",
	"Mobile 390 x 844",
}

// Types for which CalcUI scene constructors accept a text property.
gui_editor_type_has_text :: proc(type: string) -> bool {
	switch type {
	case "Button", "Label", "TextBox", "CheckBox", "MenuButton", "LinkButton",
	     "RichTextLabel", "AcceptDialog", "ConfirmationDialog", "Toast",
	     "CommandPalette", "ToggleSwitch", "RichTextEditor", "ChatInput",
	     "SearchField", "Tooltip", "EmojiPicker", "NodeGraph":
		return true
	}
	return false
}

// Containers lay out their children themselves; anchors and offsets of direct
// children are not free placement handles.
gui_editor_type_is_layout_container :: proc(type: string) -> bool {
	switch type {
	case "VBox", "HBox", "GridContainer", "MarginContainer", "CenterContainer",
	     "PanelContainer", "ScrollContainer", "ScrollArea", "FlowContainer",
	     "AspectRatioContainer", "Split", "Tabs", "TabContainer", "Accordion",
	     "MenuBar", "TabBar":
		return true
	}
	return false
}

gui_editor_rect_contains :: proc(rect: [4]f32, x, y: f32) -> bool {
	if rect[2] <= 0 || rect[3] <= 0 do return false
	return x >= rect[0] && x <= rect[0] + rect[2] &&
	       y >= rect[1] && y <= rect[1] + rect[3]
}

gui_editor_format_numbers :: proc(values: []f32, allocator := context.allocator) -> string {
	builder: strings.Builder
	if _, err := strings.builder_init(&builder, allocator); err != nil do return ""
	strings.write_byte(&builder, '{')
	for value, i in values {
		if i > 0 do strings.write_string(&builder, ", ")
		if value == f32(int(value)) {
			strings.write_int(&builder, int(value))
		} else {
			text := fmt.aprintf("%v", value, allocator = allocator)
			strings.write_string(&builder, text)
			delete(text, allocator)
		}
	}
	strings.write_byte(&builder, '}')
	return strings.to_string(builder)
}

gui_editor_format_rect_vec :: proc(values: []f32, allocator := context.allocator) -> string {
	return gui_editor_format_numbers(values, allocator)
}

// Parses comma or space separated numbers, with optional braces.
gui_editor_parse_numbers :: proc(text: string, out: []f32) -> int {
	count := 0
	i := 0
	braced := false
	for i < len(text) {
		if text[i] == '{' {
			braced = true
			i += 1
			break
		}
		if !gui_editor_is_space(text[i]) do break
		i += 1
	}
	for i < len(text) {
		for i < len(text) && (gui_editor_is_space(text[i]) || text[i] == ',') do i += 1
		if i >= len(text) do break
		if braced && (text[i] == '}' || text[i] == ']') do break
		start := i
		for i < len(text) && text[i] != ',' && text[i] != '}' do i += 1
		part := strings.trim_space(text[start:i])
		if len(part) == 0 do continue
		value, ok := strconv.parse_f32(part)
		if !ok do return -1
		if count < len(out) do out[count] = value
		count += 1
	}
	return count
}

gui_editor_is_space :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

//* The zoom that fits a stage inside a viewport with a visible margin.
//* It never magnifies past 100%: fitting a small stage should not inflate it.
gui_editor_fit_zoom :: proc(viewport_w, viewport_h, stage_w, stage_h: f32) -> f32 {
	if viewport_w <= 0 || viewport_h <= 0 || stage_w <= 0 || stage_h <= 0 do return 1
	avail_w := max(viewport_w - GUI_EDITOR_VIEWPORT_MARGIN * 2, 1)
	avail_h := max(viewport_h - GUI_EDITOR_VIEWPORT_MARGIN * 2, 1)
	zoom := min(min(avail_w / stage_w, avail_h / stage_h), 1)
	return clamp(zoom, GUI_EDITOR_MIN_ZOOM, GUI_EDITOR_MAX_ZOOM)
}

//* Scene properties whose numeric value is a pixel length, so a scaled preview
//* document can display the stage zoomed without a separate render transform.
gui_editor_property_scales_with_zoom :: proc(key: string) -> bool {
	switch key {
	case "offsets", "min_size", "custom_min_size", "font_size",
	     "border_width", "padding", "corner_radius", "backdrop_blur",
	     "shadow_size", "shadow_offset", "shadow_spread", "float_pos", "float_size":
		return true
	}
	return false
}

@(private)
gui_editor_format_scalar :: proc(value: f32, allocator := context.allocator) -> string {
	if value == f32(int(value)) do return fmt.aprintf("%d", int(value), allocator = allocator)
	return fmt.aprintf("%v", value, allocator = allocator)
}

//* Multiplies every number in a scene value by `zoom`, preserving scalar vs
//* vector formatting. Non-numeric values are returned unchanged.
gui_editor_scale_property_value :: proc(
	raw: string, zoom: f32, allocator := context.temp_allocator,
) -> string {
	if zoom == 1 || len(raw) == 0 do return raw
	values: [4]f32
	count := gui_editor_parse_numbers(raw, values[:])
	if count <= 0 || count > len(values) do return raw
	for i in 0 ..< count do values[i] *= zoom
	if count == 1 do return gui_editor_format_scalar(values[0], allocator)
	return gui_editor_format_numbers(values[:count], allocator)
}

gui_editor_preset_anchors :: proc(preset: GUI_Editor_Layout_Preset) -> [4]f32 {
	switch preset {
	case .Top_Left:       return {0, 0, 0, 0}
	case .Top_Right:      return {1, 0, 1, 0}
	case .Bottom_Left:    return {0, 1, 0, 1}
	case .Bottom_Right:   return {1, 1, 1, 1}
	case .Center_Left:    return {0, 0.5, 0, 0.5}
	case .Center_Top:     return {0.5, 0, 0.5, 0}
	case .Center_Right:   return {1, 0.5, 1, 0.5}
	case .Center_Bottom:  return {0.5, 1, 0.5, 1}
	case .Center:         return {0.5, 0.5, 0.5, 0.5}
	case .Left_Wide:      return {0, 0, 0, 1}
	case .Top_Wide:       return {0, 0, 1, 0}
	case .Right_Wide:     return {1, 0, 1, 1}
	case .Bottom_Wide:    return {0, 1, 1, 1}
	case .VCenter_Wide:   return {0.5, 0, 0.5, 1}
	case .HCenter_Wide:   return {0, 0.5, 1, 0.5}
	case .Full_Rect:      return {0, 0, 1, 1}
	case .Custom:
	}
	return {0, 0, 1, 1}
}

gui_editor_preset_from_anchors :: proc(anchors: [4]f32) -> GUI_Editor_Layout_Preset {
	for preset in GUI_Editor_Layout_Preset {
		if preset == .Custom do continue
		a := gui_editor_preset_anchors(preset)
		if abs(a[0] - anchors[0]) < 0.0001 && abs(a[1] - anchors[1]) < 0.0001 &&
		   abs(a[2] - anchors[2]) < 0.0001 && abs(a[3] - anchors[3]) < 0.0001 {
			return preset
		}
	}
	return .Custom
}

// Replaces anchors/offsets for a preset while preserving the current rect for
// corner and edge presets. Full Rect fills the parent.
gui_editor_apply_preset :: proc(
	anchors, offsets: [4]f32,
	preset: GUI_Editor_Layout_Preset,
	parent_w, parent_h: f32,
) -> (new_anchors, new_offsets: [4]f32, ok: bool) {
	if preset == .Custom do return {}, {}, false
	pw := parent_w
	if pw <= 0 do pw = GUI_EDITOR_DEFAULT_STAGE_W
	ph := parent_h
	if ph <= 0 do ph = GUI_EDITOR_DEFAULT_STAGE_H

	x := anchors[0] * pw + offsets[0]
	y := anchors[1] * ph + offsets[1]
	w := (anchors[2] - anchors[0]) * pw + offsets[2] - offsets[0]
	h := (anchors[3] - anchors[1]) * ph + offsets[3] - offsets[1]

	switch preset {
	case .Full_Rect:
		new_anchors = {0, 0, 1, 1}
		new_offsets = {0, 0, 0, 0}
	case .Top_Left:
		new_anchors = {0, 0, 0, 0}
		new_offsets = {x, y, x + w, y + h}
	case .Top_Right:
		new_anchors = {1, 0, 1, 0}
		new_offsets = {x - pw, y, x + w - pw, y + h}
	case .Bottom_Left:
		new_anchors = {0, 1, 0, 1}
		new_offsets = {x, y - ph, x + w, y + h - ph}
	case .Bottom_Right:
		new_anchors = {1, 1, 1, 1}
		new_offsets = {x - pw, y - ph, x + w - pw, y + h - ph}
	case .Center_Left:
		new_anchors = {0, 0.5, 0, 0.5}
		new_offsets = {x, y - ph * 0.5, x + w, y + h - ph * 0.5}
	case .Center_Top:
		new_anchors = {0.5, 0, 0.5, 0}
		new_offsets = {x - pw * 0.5, y, x + w - pw * 0.5, y + h}
	case .Center_Right:
		new_anchors = {1, 0.5, 1, 0.5}
		new_offsets = {x - pw, y - ph * 0.5, x + w - pw, y + h - ph * 0.5}
	case .Center_Bottom:
		new_anchors = {0.5, 1, 0.5, 1}
		new_offsets = {x - pw * 0.5, y - ph, x + w - pw * 0.5, y + h - ph}
	case .Center:
		new_anchors = {0.5, 0.5, 0.5, 0.5}
		new_offsets = {x - pw * 0.5, y - ph * 0.5, x + w - pw * 0.5, y + h - ph * 0.5}
	case .Left_Wide:
		new_anchors = {0, 0, 0, 1}
		new_offsets = {x, y, x + w, y + h - ph}
	case .Top_Wide:
		new_anchors = {0, 0, 1, 0}
		new_offsets = {x, y, x + w - pw, y + h}
	case .Right_Wide:
		new_anchors = {1, 0, 1, 1}
		new_offsets = {x - pw, y, x + w - pw, y + h - ph}
	case .Bottom_Wide:
		new_anchors = {0, 1, 1, 1}
		new_offsets = {x, y - ph, x + w - pw, y + h - ph}
	case .VCenter_Wide:
		new_anchors = {0.5, 0, 0.5, 1}
		new_offsets = {x - pw * 0.5, y, x + w - pw * 0.5, y + h - ph}
	case .HCenter_Wide:
		new_anchors = {0, 0.5, 1, 0.5}
		new_offsets = {x, y - ph * 0.5, x + w - pw, y + h - ph * 0.5}
	case .Custom:
		return {}, {}, false
	}
	return new_anchors, new_offsets, true
}

// Returns the closest candidate line within `threshold` for one coordinate.
gui_editor_snap_value :: proc(
	value: f32,
	candidates: []f32,
	threshold: f32,
) -> (adjust: f32, guide: f32, ok: bool) {
	best := threshold + 1
	best_adjust := f32(0)
	best_guide := f32(0)
	for candidate in candidates {
		delta := candidate - value
		d := abs(delta)
		if d <= threshold && d < best {
			best = d
			best_adjust = delta
			best_guide = candidate
		}
	}
	if best > threshold do return 0, 0, false
	return best_adjust, best_guide, true
}

// Snaps a moving rectangle by its left/centre/right and top/centre/bottom
// lines against candidate lines. Returns the adjustment and guide positions.
gui_editor_snap_rect :: proc(
	rect: [4]f32,
	x_lines, y_lines: []f32,
	threshold: f32,
) -> (dx, dy: f32, guide_x, guide_y: f32, has_x, has_y: bool) {
	x0 := rect[0]
	x1 := rect[0] + rect[2]
	xc := rect[0] + rect[2] * 0.5
	y0 := rect[1]
	y1 := rect[1] + rect[3]
	yc := rect[1] + rect[3] * 0.5

	best_x := threshold + 1
	for point in ([3]f32{x0, xc, x1}) {
		if adjust, guide, ok := gui_editor_snap_value(point, x_lines, threshold); ok {
			if abs(adjust) < best_x {
				best_x = abs(adjust)
				dx = adjust
				guide_x = guide
				has_x = true
			}
		}
	}
	best_y := threshold + 1
	for point in ([3]f32{y0, yc, y1}) {
		if adjust, guide, ok := gui_editor_snap_value(point, y_lines, threshold); ok {
			if abs(adjust) < best_y {
				best_y = abs(adjust)
				dy = adjust
				guide_y = guide
				has_y = true
			}
		}
	}
	return
}

gui_editor_rect_union :: proc(a, b: [4]f32, has_a, has_b: bool) -> ([4]f32, bool) {
	if !has_a && !has_b do return {}, false
	if !has_a do return b, true
	if !has_b do return a, true
	left := min(a[0], b[0])
	top := min(a[1], b[1])
	right := max(a[0] + a[2], b[0] + b[2])
	bottom := max(a[1] + a[3], b[1] + b[3])
	return [4]f32{left, top, right - left, bottom - top}, true
}

// Path of a node in the document, built from the parent chain of names.
gui_editor_node_path :: proc(parent_name, name: string) -> string {
	if len(parent_name) == 0 do return name
	return fmt.aprintf("%s/%s", parent_name, name)
}
