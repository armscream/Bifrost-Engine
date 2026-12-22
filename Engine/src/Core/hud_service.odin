// Engine/src/Core/hud_service.odin
//
// Minimal screen-space HUD overlay SDK. Game code sets lines/rectangles each
// frame through these wrappers; BF_UI implements the service with its CalcUI
// renderer. Calls are no-ops (and return false) in editor/headless builds or
// when no HUD host is registered.
package Core

HUD_SERVICE_NAME    :: "BF_HUD.Service"
HUD_SERVICE_VERSION :: u32(3)

HUD_Anchor :: enum u32 {
	Top_Left,
	Top_Center,
	Top_Right,
	Middle_Left,
	Center,
	Middle_Right,
	Bottom_Left,
	Bottom_Center,
	Bottom_Right,
}

// Coordinates are logical pixels relative to the anchor point, +x right and +y
// down. A bottom-center line with position {0, -24} sits 24 px above the bottom
// edge.
HUD_Text_Desc :: struct {
	text:     string,
	anchor:   HUD_Anchor,
	position: [2]f32,
	size:     f32,
	colour:   [4]f32,
}

HUD_Rect_Desc :: struct {
	anchor:   HUD_Anchor,
	position: [2]f32,
	size:     [2]f32,
	colour:   [4]f32,
}

HUD_Layer_Handle :: distinct u32
HUD_LAYER_DEFAULT :: HUD_Layer_Handle(0)
HUD_LAYER_INVALID :: HUD_Layer_Handle(0xFFFF_FFFF)

HUD_Layer_Desc :: struct {
	name:              string,
	map_scope_include: []string,
	map_scope_exclude: []string,
}

HUD_Service_ABI :: struct {
	instance:         rawptr,
	destroy:          proc(instance: rawptr),
	layer_register:   proc(instance: rawptr, desc: ^HUD_Layer_Desc) -> HUD_Layer_Handle,
	layer_unregister: proc(instance: rawptr, layer: HUD_Layer_Handle),
	clear:            proc(instance: rawptr, layer: HUD_Layer_Handle),
	text:             proc(instance: rawptr, layer: HUD_Layer_Handle, desc: ^HUD_Text_Desc) -> bool,
	rect:             proc(instance: rawptr, layer: HUD_Layer_Handle, desc: ^HUD_Rect_Desc) -> bool,
	available:        proc(instance: rawptr) -> bool,
	api_version:      u32,
	// Logical client size in points; matches the coordinate space HUD draws in.
	window_size:      proc(instance: rawptr, width, height: ^f32) -> bool,
	// The HUD host's CalcUI context, for interactive overlays (toolkits such as
	// the shared server browser) that must share the HUD's draw list and atlas.
	ui_context:       proc(instance: rawptr) -> rawptr,
}

@(private)
hud_service :: proc() -> ^HUD_Service_ABI {
	return service_abi(HUD_SERVICE_NAME, HUD_Service_ABI)
}

engine_hud_available :: proc() -> bool {
	svc := hud_service()
	if svc == nil || svc.available == nil do return false
	return svc.available(svc.instance)
}

engine_hud_layer_register :: proc(desc: HUD_Layer_Desc) -> HUD_Layer_Handle {
	svc := hud_service()
	if svc == nil || svc.layer_register == nil do return HUD_LAYER_INVALID
	d := desc
	return svc.layer_register(svc.instance, &d)
}

engine_hud_layer_unregister :: proc(layer: HUD_Layer_Handle) {
	svc := hud_service()
	if svc == nil || svc.layer_unregister == nil do return
	svc.layer_unregister(svc.instance, layer)
}

engine_hud_clear :: proc(layer: HUD_Layer_Handle = HUD_LAYER_DEFAULT) {
	svc := hud_service()
	if svc == nil || svc.clear == nil do return
	svc.clear(svc.instance, layer)
}

engine_hud_text :: proc(
	desc: HUD_Text_Desc,
	layer: HUD_Layer_Handle = HUD_LAYER_DEFAULT,
) -> bool {
	svc := hud_service()
	if svc == nil || svc.text == nil do return false
	d := desc
	return svc.text(svc.instance, layer, &d)
}

engine_hud_rect :: proc(
	desc: HUD_Rect_Desc,
	layer: HUD_Layer_Handle = HUD_LAYER_DEFAULT,
) -> bool {
	svc := hud_service()
	if svc == nil || svc.rect == nil do return false
	d := desc
	return svc.rect(svc.instance, layer, &d)
}

engine_hud_window_size :: proc() -> (width, height: f32, ok: bool) {
	svc := hud_service()
	if svc == nil || svc.window_size == nil do return 0, 0, false
	w, h: f32
	if !svc.window_size(svc.instance, &w, &h) || !(w > 0) || !(h > 0) do return 0, 0, false
	return w, h, true
}

// engine_hud_ui_context borrows the HUD's CalcUI context. UI toolkits built on
// the Core UI widget facade (for example BF_ENet's server browser) should attach
// to it instead of creating a second same-window context: BF_GPU keeps one
// retained UI draw list and one texture-id namespace per window.
engine_hud_ui_context :: proc() -> rawptr {
	svc := hud_service()
	if svc == nil || svc.ui_context == nil do return nil
	return svc.ui_context(svc.instance)
}
