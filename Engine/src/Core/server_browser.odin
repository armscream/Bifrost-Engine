// Reusable game-facing server browser widget contract. BF_ENet owns the
// browser provider (direct endpoints, LAN discovery, query metadata) and builds
// a small panel over the Core UI widget facade; games resolve this service
// through the engine registry instead of importing the module.
package Core

SERVER_BROWSER_SERVICE_NAME    :: "BF_ENet.ServerBrowser"
SERVER_BROWSER_SERVICE_VERSION :: u32(1)

SERVER_BROWSER_HOST_MAX :: 256

Server_Browser_Connect_Handler :: proc "c" (
	user: rawptr,
	host: [^]u8,
	host_len: u32,
	port: u16,
)

Server_Browser_Close_Handler :: proc "c" (user: rawptr)

Server_Browser_UI_Config :: struct {
	// The active BF_UI context and the parent widget (0 = the context root).
	ui_ctx:     rawptr,
	parent:     u64,
	offsets:    [4]f32,
	on_connect: Server_Browser_Connect_Handler,
	on_close:   Server_Browser_Close_Handler,
	user:       rawptr,
}

Server_Browser_Endpoint :: struct {
	host:     [SERVER_BROWSER_HOST_MAX]u8,
	host_len: u32,
	port:     u16,
}

Server_Browser_Service_ABI :: struct {
	instance:    rawptr,
	api_version: u32,
	destroy:     proc(instance: rawptr),

	create_ui: proc(instance: rawptr, config: ^Server_Browser_UI_Config) -> rawptr,
	destroy_ui: proc(instance: rawptr, handle: rawptr),
	step_ui:    proc(instance: rawptr, handle: rawptr),
	set_visible: proc(instance: rawptr, handle: rawptr, visible: bool),
	refresh:     proc(instance: rawptr, handle: rawptr) -> bool,
	add_direct:  proc(instance: rawptr, handle: rawptr, endpoint: string) -> bool,
	selected_endpoint: proc(
		instance: rawptr,
		handle: rawptr,
		out: ^Server_Browser_Endpoint,
	) -> bool,
	ui_handle: proc(instance: rawptr, handle: rawptr) -> u64,
}

@(private)
server_browser_service :: proc() -> ^Server_Browser_Service_ABI {
	return service_abi(SERVER_BROWSER_SERVICE_NAME, Server_Browser_Service_ABI)
}

engine_server_browser_create_ui :: proc(config: Server_Browser_UI_Config) -> rawptr {
	svc := server_browser_service()
	if svc == nil || svc.create_ui == nil do return nil
	copy := config
	return svc.create_ui(svc.instance, &copy)
}

engine_server_browser_destroy_ui :: proc(handle: rawptr) {
	svc := server_browser_service()
	if svc == nil || svc.destroy_ui == nil do return
	svc.destroy_ui(svc.instance, handle)
}

engine_server_browser_step_ui :: proc(handle: rawptr) {
	svc := server_browser_service()
	if svc == nil || svc.step_ui == nil do return
	svc.step_ui(svc.instance, handle)
}

engine_server_browser_set_visible :: proc(handle: rawptr, visible: bool) {
	svc := server_browser_service()
	if svc == nil || svc.set_visible == nil do return
	svc.set_visible(svc.instance, handle, visible)
}

engine_server_browser_refresh :: proc(handle: rawptr) -> bool {
	svc := server_browser_service()
	if svc == nil || svc.refresh == nil do return false
	return svc.refresh(svc.instance, handle)
}

engine_server_browser_add_direct :: proc(handle: rawptr, endpoint: string) -> bool {
	svc := server_browser_service()
	if svc == nil || svc.add_direct == nil do return false
	return svc.add_direct(svc.instance, handle, endpoint)
}

engine_server_browser_selected_endpoint :: proc(
	handle: rawptr,
	out: ^Server_Browser_Endpoint,
) -> bool {
	if out == nil do return false
	svc := server_browser_service()
	if svc == nil || svc.selected_endpoint == nil do return false
	return svc.selected_endpoint(svc.instance, handle, out)
}

engine_server_browser_ui_handle :: proc(handle: rawptr) -> u64 {
	svc := server_browser_service()
	if svc == nil || svc.ui_handle == nil do return 0
	return svc.ui_handle(svc.instance, handle)
}
