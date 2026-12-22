// Engine/src/Modules/BF_ENet/Server_Browser_Widget.odin
//
// Game-facing server browser panel over the BF_ENet provider. The widget is
// built from the Core UI widget facade only (no CalcUI/BF_UI import); games
// resolve "BF_ENet.ServerBrowser" and create/step/destroy a panel through the
// Core SDK wrappers.

package BF_ENet

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:time"
import Core "../../Core"
import CoreUI "../../Core/UI"

@(private)
SERVER_BROWSER_SERVICE_BLOCK :: struct {
	vtable:   Core.Server_Browser_Service_ABI,
	registry: ^Core.Service_Registry,
}

@(private = "file")
SERVER_BROWSER_UI_W :: f32(760)
@(private = "file")
SERVER_BROWSER_UI_H :: f32(520)
@(private = "file")
SERVER_BROWSER_ROW_MAX :: 12
@(private = "file")
SERVER_BROWSER_ROW_H :: f32(27)
@(private = "file")
SERVER_BROWSER_ROW_TOP :: f32(132)
@(private = "file")
SERVER_BROWSER_TTL_MS :: u64(60000)

@(private = "file")
SERVER_BROWSER_ABS_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 0, 0},
}

@(private = "file")
SERVER_BROWSER_LABEL_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 0, 0},
	text        = {size = 13, valign = 1, clip = true, overrun = 1},
}

@(private = "file")
SERVER_BROWSER_TITLE_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 0, 0},
	text        = {size = 18},
}

@(private = "file")
SERVER_BROWSER_ROW_STYLE := CoreUI.UI_Widget_Style {
	has_anchors = true,
	anchors     = {0, 0, 0, 0},
	square      = true,
	text        = {size = 12, valign = 1, clip = true, overrun = 1},
}

@(private = "file")
SERVER_BROWSER_SOURCE_NAMES := [4]string{"All", "Direct", "LAN", "Relay"}
@(private = "file")
SERVER_BROWSER_SORT_NAMES := [5]string{"Name", "Players", "Ping", "Source", "Recent"}

@(private)
Server_Browser_Widget :: struct {
	allocator:           mem.Allocator,
	widgets:             ^CoreUI.UI_Widget_Service,
	ui_ctx:              rawptr,
	config:              Core.Server_Browser_UI_Config,
	dialog:              u64,
	filter_box:          u64,
	source_combo:        u64,
	sort_combo:          u64,
	hide_full_check:     u64,
	hide_password_check: u64,
	direct_box:          u64,
	add_button:          u64,
	refresh_button:      u64,
	connect_button:      u64,
	close_button:        u64,
	status_label:        u64,
	row_buttons:         [SERVER_BROWSER_ROW_MAX]u64,
	rows:                [dynamic]Server_Browser_Row,
	browser:             Server_Browser,
	lan:                 Lan_Browser,
	has_lan:             bool,
	initialized:         bool,
	visible:             bool,
	selected_index:      int,
	notice:              string,
}

@(private)
server_browser_widget_now_ms :: proc() -> u64 {
	return u64(time.tick_now()._nsec / 1_000_000)
}

@(private)
server_browser_widget_ctx :: proc(
	w: ^Server_Browser_Widget,
	parent: u64,
	name: string,
	offsets: [4]f32,
	style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	if w == nil || w.widgets == nil || w.widgets.make_panel == nil do return 0
	return w.widgets.make_panel(
		w.widgets.instance, w.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets, style,
	)
}

@(private)
server_browser_widget_label :: proc(
	w: ^Server_Browser_Widget,
	parent: u64,
	name, text: string,
	offsets: [4]f32,
	style: ^CoreUI.UI_Widget_Style,
) -> u64 {
	if w == nil || w.widgets == nil || w.widgets.make_label == nil do return 0
	return w.widgets.make_label(
		w.widgets.instance, w.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets,
		raw_data(text), u32(len(text)), style,
	)
}

@(private)
server_browser_widget_button :: proc(
	w: ^Server_Browser_Widget,
	parent: u64,
	name, text: string,
	offsets: [4]f32,
	style: ^CoreUI.UI_Widget_Style,
	callback: CoreUI.UI_Widget_Pressed,
	user: rawptr = nil,
) -> u64 {
	if w == nil || w.widgets == nil || w.widgets.make_button == nil do return 0
	return w.widgets.make_button(
		w.widgets.instance, w.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets,
		raw_data(text), u32(len(text)), style, callback, user,
	)
}

@(private)
server_browser_widget_text_box :: proc(
	w: ^Server_Browser_Widget,
	parent: u64,
	name: string,
	offsets: [4]f32,
	style: ^CoreUI.UI_Widget_Style,
	max_length: i32,
) -> u64 {
	if w == nil || w.widgets == nil || w.widgets.make_text_box == nil do return 0
	return w.widgets.make_text_box(
		w.widgets.instance, w.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets,
		nil, 0, style, max_length,
	)
}

@(private)
server_browser_widget_check_box :: proc(
	w: ^Server_Browser_Widget,
	parent: u64,
	name, text: string,
	offsets: [4]f32,
	style: ^CoreUI.UI_Widget_Style,
	on: bool,
) -> u64 {
	if w == nil || w.widgets == nil || w.widgets.make_check_box == nil do return 0
	return w.widgets.make_check_box(
		w.widgets.instance, w.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets,
		raw_data(text), u32(len(text)), style, on,
	)
}

@(private)
server_browser_widget_combo_box :: proc(
	w: ^Server_Browser_Widget,
	parent: u64,
	name: string,
	offsets: [4]f32,
	items: []CoreUI.UI_Widget_String,
) -> u64 {
	if w == nil || w.widgets == nil || w.widgets.make_combo_box == nil do return 0
	if len(items) == 0 do return 0
	return w.widgets.make_combo_box(
		w.widgets.instance, w.ui_ctx, parent,
		raw_data(name), u32(len(name)), offsets, &SERVER_BROWSER_ABS_STYLE,
		raw_data(items), u32(len(items)), 0,
	)
}

@(private)
server_browser_widget_set_text :: proc(w: ^Server_Browser_Widget, widget: u64, text: string) {
	if w == nil || w.widgets == nil || w.widgets.set_text == nil || widget == 0 do return
	w.widgets.set_text(w.widgets.instance, w.ui_ctx, widget, raw_data(text), u32(len(text)))
}

@(private)
server_browser_widget_get_text :: proc(w: ^Server_Browser_Widget, widget: u64, buf: []u8) -> string {
	if w == nil || w.widgets == nil || w.widgets.get_text == nil || widget == 0 do return ""
	n := w.widgets.get_text(w.widgets.instance, w.ui_ctx, widget, raw_data(buf), u32(len(buf)))
	if n > u32(len(buf)) do n = u32(len(buf))
	return string(buf[:n])
}

@(private)
server_browser_widget_set_visible_widget :: proc(w: ^Server_Browser_Widget, widget: u64, visible: bool) {
	if w == nil || w.widgets == nil || w.widgets.set_visible == nil || widget == 0 do return
	w.widgets.set_visible(w.widgets.instance, w.ui_ctx, widget, visible)
}

@(private)
server_browser_widget_set_enabled :: proc(w: ^Server_Browser_Widget, widget: u64, enabled: bool) {
	if w == nil || w.widgets == nil || w.widgets.set_enabled == nil || widget == 0 do return
	w.widgets.set_enabled(w.widgets.instance, w.ui_ctx, widget, enabled)
}

@(private)
server_browser_widget_set_checked :: proc(w: ^Server_Browser_Widget, widget: u64, on: bool) {
	if w == nil || w.widgets == nil || w.widgets.set_checked == nil || widget == 0 do return
	w.widgets.set_checked(w.widgets.instance, w.ui_ctx, widget, on)
}

@(private)
server_browser_widget_set_selected :: proc(w: ^Server_Browser_Widget, widget: u64, index: i32) {
	if w == nil || w.widgets == nil || w.widgets.set_selected == nil || widget == 0 do return
	w.widgets.set_selected(w.widgets.instance, w.ui_ctx, widget, index)
}

@(private)
server_browser_widget_set_notice :: proc(w: ^Server_Browser_Widget, text: string) {
	if len(w.notice) > 0 do delete(w.notice, w.allocator)
	w.notice = ""
	if len(text) > 0 do w.notice = strings.clone(text, w.allocator)
}

@(private)
server_browser_widget_filter_sources :: proc(index: i32) -> Server_Browser_Source_Filter {
	switch index {
	case 1: return {.Direct}
	case 2: return {.LAN}
	case 3: return {.Relay}
	}
	return {}
}

@(private)
server_browser_widget_sort_from_index :: proc(index: i32) -> Server_Browser_Sort {
	switch index {
	case 1: return .Players
	case 2: return .Ping
	case 3: return .Source
	case 4: return .Recent
	}
	return .Name
}

@(private)
server_browser_widget_row_text :: proc(entry: ^Server_Browser_Entry, selected: bool) -> string {
	if entry == nil do return ""
	prefix := selected ? ">" : " "
	return fmt.tprintf(
		"%s %s  |  %s  |  %d/%d  |  %d ms  |  %s",
		prefix,
		len(entry.metadata.server_name) > 0 ? entry.metadata.server_name : entry.address,
		len(entry.metadata.map_key) > 0 ? entry.metadata.map_key : "-",
		entry.metadata.player_count,
		entry.metadata.max_players,
		entry.ping_ms,
		server_browser_source_name(entry.source),
	)
}

// server_browser_pick_endpoint resolves the row or direct-box endpoint. The
// returned host borrows the row entry or direct_text buffer.
server_browser_pick_endpoint :: proc(
	rows: []Server_Browser_Row,
	selected: int,
	direct_text: string,
	default_port: u16 = Core.SESSION_DEFAULT_PORT,
) -> (host: string, port: u16, ok: bool) {
	if selected >= 0 && selected < len(rows) {
		entry := rows[selected].entry
		if entry != nil && len(entry.address) > 0 && entry.port != 0 {
			return entry.address, entry.port, true
		}
	}
	if len(direct_text) > 0 {
		host_text, port_value, parsed := net_parse_host_port(direct_text, default_port)
		if parsed && len(host_text) > 0 && port_value != 0 {
			return host_text, port_value, true
		}
	}
	return "", 0, false
}

@(private)
server_browser_widget_refresh_state :: proc(w: ^Server_Browser_Widget) {
	if w == nil || !w.initialized do return
	now_ms := server_browser_widget_now_ms()
	if w.has_lan {
		_ = lan_browser_probe(&w.lan, now_ms)
		_ = lan_browser_update(&w.lan, now_ms)
		_ = server_browser_apply_lan(&w.browser, &w.lan, now_ms)
	}
	_ = server_browser_remove_expired(&w.browser, now_ms)
	if w.selected_index >= len(w.rows) do w.selected_index = -1

	for i in 0 ..< SERVER_BROWSER_ROW_MAX {
		visible := i < len(w.rows)
		server_browser_widget_set_visible_widget(w, w.row_buttons[i], visible)
		if !visible do continue
		text := server_browser_widget_row_text(w.rows[i].entry, i == w.selected_index)
		server_browser_widget_set_text(w, w.row_buttons[i], text)
	}
	if len(w.notice) > 0 {
		server_browser_widget_set_text(w, w.status_label, w.notice)
	} else {
		tracked := server_browser_count(&w.browser)
		server_browser_widget_set_text(
			w, w.status_label,
			fmt.tprintf(
				"%d shown / %d tracked%s",
				len(w.rows), tracked,
				w.has_lan ? fmt.tprintf("  (%d LAN)", lan_browser_count(&w.lan)) : "",
			),
		)
	}
	if w.connect_button != 0 {
		server_browser_widget_set_enabled(w, w.connect_button, len(w.rows) > 0 || w.direct_box != 0)
	}
}

@(private = "file")
server_browser_widget_row_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	w := cast(^Server_Browser_Widget)user
	if w == nil do return
	index := -1
	for row_button, i in w.row_buttons {
		if row_button == widget {
			index = i
			break
		}
	}
	if index < 0 || index >= len(w.rows) do return
	w.selected_index = index
	server_browser_widget_set_notice(w, "")
}

@(private = "file")
server_browser_widget_add_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	w := cast(^Server_Browser_Widget)user
	if w == nil || !w.initialized || w.direct_box == 0 do return
	buf: [256]u8
	text := server_browser_widget_get_text(w, w.direct_box, buf[:])
	if len(text) == 0 {
		server_browser_widget_set_notice(w, "enter host:port")
		return
	}
	now_ms := server_browser_widget_now_ms()
	if server_browser_add_direct_endpoint(&w.browser, text, now_ms, Core.SESSION_DEFAULT_PORT) {
		clear(&w.rows)
		w.selected_index = -1
		server_browser_widget_set_notice(w, "")
		server_browser_widget_set_text(w, w.direct_box, "")
	} else {
		server_browser_widget_set_notice(w, "invalid endpoint (expected host:port)")
	}
}

@(private = "file")
server_browser_widget_refresh_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	w := cast(^Server_Browser_Widget)user
	if w == nil do return
	server_browser_widget_set_notice(w, "")
	if w.initialized && w.has_lan {
		_ = lan_browser_probe(&w.lan, server_browser_widget_now_ms(), true)
	}
}

@(private = "file")
server_browser_widget_connect_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	w := cast(^Server_Browser_Widget)user
	if w == nil do return
	direct_buf: [256]u8
	direct_text := server_browser_widget_get_text(w, w.direct_box, direct_buf[:])
	host, port, ok := server_browser_pick_endpoint(
		w.rows[:], w.selected_index, direct_text, Core.SESSION_DEFAULT_PORT,
	)
	if !ok {
		server_browser_widget_set_notice(w, "select a server or enter host:port")
		return
	}
	server_browser_widget_set_notice(w, "")
	if w.config.on_connect != nil {
		w.config.on_connect(w.config.user, raw_data(host), u32(len(host)), port)
	}
}

@(private = "file")
server_browser_widget_close_pressed :: proc "c" (user: rawptr, widget: u64) {
	context = runtime.default_context()
	_ = widget
	w := cast(^Server_Browser_Widget)user
	if w == nil do return
	if w.config.on_close != nil {
		w.config.on_close(w.config.user)
	} else {
		w.visible = false
		server_browser_widget_set_visible_widget(w, w.dialog, false)
	}
}

@(private)
server_browser_widget_build :: proc(w: ^Server_Browser_Widget, parent: u64) -> bool {
	if w == nil || w.widgets == nil do return false
	offsets := w.config.offsets
	width := offsets[2] - offsets[0]
	height := offsets[3] - offsets[1]
	if width < SERVER_BROWSER_UI_W do width = SERVER_BROWSER_UI_W
	if height < SERVER_BROWSER_UI_H do height = SERVER_BROWSER_UI_H
	rect := [4]f32{offsets[0], offsets[1], offsets[0] + width, offsets[1] + height}

	dialog_style := CoreUI.UI_Widget_Style {
		has_anchors = true,
		anchors     = {0, 0, 0, 0},
		no_margin   = true,
		clip        = true,
	}
	dialog := server_browser_widget_ctx(w, parent, "bf.server_browser", rect, &dialog_style)
	if dialog == 0 do return false
	w.dialog = dialog

	server_browser_widget_label(
		w, dialog, "bf.server_browser.title", "Server Browser",
		{16, 10, width - 16, 36}, &SERVER_BROWSER_TITLE_STYLE,
	)
	server_browser_widget_label(
		w, dialog, "bf.server_browser.filter.label", "Filter",
		{16, 46, 66, 68}, &SERVER_BROWSER_LABEL_STYLE,
	)
	w.filter_box = server_browser_widget_text_box(
		w, dialog, "bf.server_browser.filter", {70, 46, 260, 68}, &SERVER_BROWSER_ABS_STYLE, 128,
	)

	server_browser_widget_label(
		w, dialog, "bf.server_browser.source.label", "Source",
		{268, 46, 316, 68}, &SERVER_BROWSER_LABEL_STYLE,
	)
	source_items: [4]CoreUI.UI_Widget_String
	for name, i in SERVER_BROWSER_SOURCE_NAMES {
		source_items[i] = {ptr = raw_data(name), len = u32(len(name))}
	}
	w.source_combo = server_browser_widget_combo_box(
		w, dialog, "bf.server_browser.source", {320, 44, 420, 70}, source_items[:],
	)

	server_browser_widget_label(
		w, dialog, "bf.server_browser.sort.label", "Sort",
		{430, 46, 470, 68}, &SERVER_BROWSER_LABEL_STYLE,
	)
	sort_items: [5]CoreUI.UI_Widget_String
	for name, i in SERVER_BROWSER_SORT_NAMES {
		sort_items[i] = {ptr = raw_data(name), len = u32(len(name))}
	}
	w.sort_combo = server_browser_widget_combo_box(
		w, dialog, "bf.server_browser.sort", {474, 44, 574, 70}, sort_items[:],
	)

	w.refresh_button = server_browser_widget_button(
		w, dialog, "bf.server_browser.refresh", "Refresh",
		{width - 132, 44, width - 16, 70}, &SERVER_BROWSER_ABS_STYLE,
		server_browser_widget_refresh_pressed, rawptr(w),
	)
	w.hide_full_check = server_browser_widget_check_box(
		w, dialog, "bf.server_browser.hide_full", "Hide full",
		{16, 74, 132, 96}, &SERVER_BROWSER_ABS_STYLE, false,
	)
	w.hide_password_check = server_browser_widget_check_box(
		w, dialog, "bf.server_browser.hide_password", "Hide password",
		{140, 74, 296, 96}, &SERVER_BROWSER_ABS_STYLE, false,
	)
	w.direct_box = server_browser_widget_text_box(
		w, dialog, "bf.server_browser.direct", {310, 74, width - 132, 96},
		&SERVER_BROWSER_ABS_STYLE, 256,
	)
	w.add_button = server_browser_widget_button(
		w, dialog, "bf.server_browser.add", "Add",
		{width - 124, 74, width - 16, 96}, &SERVER_BROWSER_ABS_STYLE,
		server_browser_widget_add_pressed, rawptr(w),
	)
	w.status_label = server_browser_widget_label(
		w, dialog, "bf.server_browser.status", "",
		{16, 104, width - 16, 126}, &SERVER_BROWSER_LABEL_STYLE,
	)

	for i in 0 ..< SERVER_BROWSER_ROW_MAX {
		y := SERVER_BROWSER_ROW_TOP + f32(i) * SERVER_BROWSER_ROW_H
		row_button := server_browser_widget_button(
			w, dialog, fmt.tprintf("bf.server_browser.row.%d", i), "",
			{16, y, width - 16, y + SERVER_BROWSER_ROW_H - 3},
			&SERVER_BROWSER_ROW_STYLE, server_browser_widget_row_pressed, rawptr(w),
		)
		w.row_buttons[i] = row_button
		server_browser_widget_set_visible_widget(w, row_button, false)
	}
	w.connect_button = server_browser_widget_button(
		w, dialog, "bf.server_browser.connect", "Connect",
		{width - 196, height - 40, width - 112, height - 12},
		&SERVER_BROWSER_ABS_STYLE, server_browser_widget_connect_pressed, rawptr(w),
	)
	w.close_button = server_browser_widget_button(
		w, dialog, "bf.server_browser.close", "Close",
		{width - 104, height - 40, width - 16, height - 12},
		&SERVER_BROWSER_ABS_STYLE, server_browser_widget_close_pressed, rawptr(w),
	)
	return true
}

@(private)
server_browser_resolve_widgets :: proc(block: ^SERVER_BROWSER_SERVICE_BLOCK) -> ^CoreUI.UI_Widget_Service {
	if block == nil || block.registry == nil do return nil
	handle, found := Core.service_find(block.registry, CoreUI.UI_WIDGET_SERVICE_NAME)
	if !found do return nil
	raw := Core.service_get(block.registry, handle)
	if raw == nil do return nil
	svc := cast(^CoreUI.UI_Widget_Service)raw
	if svc.make_panel == nil || svc.make_button == nil || svc.make_label == nil {
		return nil
	}
	return svc
}

@(private)
server_browser_service_create_ui :: proc(
	instance: rawptr,
	config: ^Core.Server_Browser_UI_Config,
) -> rawptr {
	block := cast(^SERVER_BROWSER_SERVICE_BLOCK)instance
	if block == nil || config == nil || config.ui_ctx == nil do return nil
	widgets := server_browser_resolve_widgets(block)
	if widgets == nil do return nil

	allocator := context.allocator
	w := new(Server_Browser_Widget, allocator)
	if w == nil do return nil
	w^ = Server_Browser_Widget{
		allocator = allocator,
		widgets   = widgets,
		ui_ctx    = config.ui_ctx,
		config    = config^,
		selected_index = -1,
	}
	if !server_browser_init(&w.browser, SERVER_BROWSER_TTL_MS, allocator) {
		free(w, allocator)
		return nil
	}
	w.rows = make([dynamic]Server_Browser_Row, 0, SERVER_BROWSER_ROW_MAX, allocator)
	w.has_lan = lan_browser_init(&w.lan, NET_DISCOVERY_DEFAULT_PORT, allocator)
	parent := config.parent
	if parent == 0 && widgets.root != nil {
		parent = widgets.root(widgets.instance, w.ui_ctx)
	}
	if !server_browser_widget_build(w, parent) {
		lan_browser_destroy(&w.lan)
		server_browser_destroy(&w.browser)
		delete(w.rows)
		free(w, allocator)
		return nil
	}
	w.initialized = true
	w.visible = true
	server_browser_widget_refresh_state(w)
	return rawptr(w)
}

@(private)
server_browser_service_destroy_ui :: proc(instance: rawptr, handle: rawptr) {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil do return
	if w.dialog != 0 && w.widgets != nil && w.widgets.widget_free != nil {
		_ = w.widgets.widget_free(w.widgets.instance, w.ui_ctx, w.dialog)
	}
	if w.has_lan do lan_browser_destroy(&w.lan)
	server_browser_destroy(&w.browser)
	delete(w.rows)
	if len(w.notice) > 0 do delete(w.notice, w.allocator)
	free(w, w.allocator)
}

@(private)
server_browser_service_step_ui :: proc(instance: rawptr, handle: rawptr) {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil || !w.initialized || !w.visible do return
	server_browser_widget_refresh_state(w)
	// Rebuild every step: direct endpoints must appear even when LAN discovery
	// is unavailable, and rebuilt rows keep the selection index current.
	filter := Server_Browser_Filter{
		sources       = server_browser_widget_filter_sources(
			w.widgets.get_selected(w.widgets.instance, w.ui_ctx, w.source_combo),
		),
		hide_full     = w.widgets.get_checked(w.widgets.instance, w.ui_ctx, w.hide_full_check),
		hide_password = w.widgets.get_checked(w.widgets.instance, w.ui_ctx, w.hide_password_check),
	}
	query_buf: [256]u8
	filter.query = server_browser_widget_get_text(w, w.filter_box, query_buf[:])
	order := server_browser_widget_sort_from_index(
		w.widgets.get_selected(w.widgets.instance, w.ui_ctx, w.sort_combo),
	)
	_ = server_browser_build_rows(&w.browser, filter, order, &w.rows)
	if w.selected_index < 0 && len(w.rows) > 0 do w.selected_index = 0
	server_browser_widget_refresh_state(w)
}

@(private)
server_browser_service_set_visible :: proc(instance: rawptr, handle: rawptr, visible: bool) {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil do return
	w.visible = visible
	server_browser_widget_set_visible_widget(w, w.dialog, visible)
}

@(private)
server_browser_service_refresh :: proc(instance: rawptr, handle: rawptr) -> bool {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil || !w.initialized || !w.has_lan do return false
	server_browser_widget_set_notice(w, "")
	return lan_browser_probe(&w.lan, server_browser_widget_now_ms(), true)
}

@(private)
server_browser_service_add_direct :: proc(
	instance: rawptr,
	handle: rawptr,
	endpoint: string,
) -> bool {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil || !w.initialized || len(endpoint) == 0 do return false
	now_ms := server_browser_widget_now_ms()
	if !server_browser_add_direct_endpoint(&w.browser, endpoint, now_ms, Core.SESSION_DEFAULT_PORT) {
		return false
	}
	clear(&w.rows)
	w.selected_index = -1
	server_browser_widget_refresh_state(w)
	return true
}

@(private)
server_browser_service_selected_endpoint :: proc(
	instance: rawptr,
	handle: rawptr,
	out: ^Core.Server_Browser_Endpoint,
) -> bool {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil || !w.initialized || out == nil do return false
	direct_buf: [256]u8
	direct_text := server_browser_widget_get_text(w, w.direct_box, direct_buf[:])
	host, port, ok := server_browser_pick_endpoint(
		w.rows[:], w.selected_index, direct_text, Core.SESSION_DEFAULT_PORT,
	)
	if !ok do return false
	out^ = {}
	out.port = port
	out.host_len = u32(min(len(host), len(out.host)))
	copy(out.host[:out.host_len], transmute([]u8)host[:out.host_len])
	return true
}

@(private)
server_browser_service_ui_handle :: proc(instance: rawptr, handle: rawptr) -> u64 {
	_ = instance
	w := cast(^Server_Browser_Widget)handle
	if w == nil do return 0
	return w.dialog
}

@(private)
server_browser_service_destroy :: proc(instance: rawptr) {
	block := cast(^SERVER_BROWSER_SERVICE_BLOCK)instance
	if block == nil do return
	free(block, context.allocator)
}

server_browser_register_service :: proc(ctx: ^Core.Lib_Context) -> bool {
	if ctx == nil do return false
	raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	)
	if raw == nil do return false
	api := cast(^Core.Component_Registration_API)raw
	registry_raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY,
		Core.SERVICE_REGISTRY_API_VERSION,
	)
	registry := cast(^Core.Service_Registry)registry_raw

	block := new(SERVER_BROWSER_SERVICE_BLOCK, context.allocator)
	if block == nil do return false
	block.registry = registry
	block.vtable = Core.Server_Browser_Service_ABI{
		instance    = rawptr(block),
		api_version = Core.SERVER_BROWSER_SERVICE_VERSION,
		destroy     = server_browser_service_destroy,
		create_ui   = server_browser_service_create_ui,
		destroy_ui  = server_browser_service_destroy_ui,
		step_ui     = server_browser_service_step_ui,
		set_visible = server_browser_service_set_visible,
		refresh     = server_browser_service_refresh,
		add_direct  = server_browser_service_add_direct,
		selected_endpoint = server_browser_service_selected_endpoint,
		ui_handle   = server_browser_service_ui_handle,
	}
	if !api.add_service(ctx, Core.Service_Registration{
		name     = Core.SERVER_BROWSER_SERVICE_NAME,
		instance = rawptr(block),
		destroy  = server_browser_service_destroy,
	}) {
		free(block, context.allocator)
		return false
	}
	return true
}
