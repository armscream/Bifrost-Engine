package BF_ENet

import "core:testing"
import Core "../../Core"

@(test)
enet_server_browser_widget_pick_endpoint :: proc(t: ^testing.T) {
	browser: Server_Browser
	if !server_browser_init(&browser, 10000) {
		testing.fail(t)
		return
	}
	defer server_browser_destroy(&browser)

	meta := Net_Server_Metadata{server_name = "Pick Me", map_key = "Hills"}
	if !server_browser_upsert(&browser, "10.0.0.1", 14600, meta, .LAN, 100, 12) {
		testing.fail(t)
		return
	}
	rows: [dynamic]Server_Browser_Row
	defer delete(rows)
	filter := Server_Browser_Filter{}
	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Name, &rows), 1)

	host, port, ok := server_browser_pick_endpoint(rows[:], 0, "", Core.SESSION_DEFAULT_PORT)
	testing.expect(t, ok)
	testing.expect_value(t, host, "10.0.0.1")
	testing.expect_value(t, port, u16(14600))

	host, port, ok = server_browser_pick_endpoint(rows[:], -1, "direct.example:14650", Core.SESSION_DEFAULT_PORT)
	testing.expect(t, ok)
	testing.expect_value(t, host, "direct.example")
	testing.expect_value(t, port, u16(14650))

	_, _, ok = server_browser_pick_endpoint(rows[:], -1, "not an endpoint", Core.SESSION_DEFAULT_PORT)
	testing.expect(t, !ok)

	_, _, ok = server_browser_pick_endpoint(nil, 0, "", Core.SESSION_DEFAULT_PORT)
	testing.expect(t, !ok)
}
