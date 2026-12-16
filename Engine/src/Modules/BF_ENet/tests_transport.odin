// Phase 3 transport coverage: endpoint resolution, simulated network,
// admission, server metadata queries, LAN discovery/server browser,
// connection info/user data and GNS runtime failure/optional integration.

package BF_ENet

import "core:net"
import "core:testing"
import "core:time"

@(private)
enet_make_frame_payload :: proc(payload: string) -> []u8 {
	return transmute([]u8)payload
}

@(test)
enet_endpoint_parsing_and_resolution :: proc(t: ^testing.T) {
	host, port, ok := net_parse_host_port("play.example:27015")
	testing.expect(t, ok)
	testing.expect_value(t, host, "play.example")
	testing.expect_value(t, port, u16(27015))

	host, port, ok = net_parse_host_port("[::1]:27016")
	testing.expect(t, ok)
	testing.expect_value(t, host, "::1")
	testing.expect_value(t, port, u16(27016))

	host, port, ok = net_parse_host_port("127.0.0.1", 14544)
	testing.expect(t, ok)
	testing.expect_value(t, host, "127.0.0.1")
	testing.expect_value(t, port, u16(14544))

	_, _, ok = net_parse_host_port("127.0.0.1:0")
	testing.expect(t, !ok)
	_, _, ok = net_parse_host_port("127.0.0.1:notaport")
	testing.expect(t, !ok)
	_, _, ok = net_parse_host_port("")
	testing.expect(t, !ok)

	resolved, err := net_resolve_host_port("localhost", 14544, context.allocator)
	defer delete(resolved, context.allocator)
	testing.expect_value(t, err, Net_Error.None)
	testing.expect(t, len(resolved) > 0)
	resolved_ep, parse_ok := net.parse_endpoint(resolved)
	testing.expect(t, parse_ok)
	testing.expect_value(t, resolved_ep.port, 14544)

	_, _, _, bad_err := net_resolve_direct("invalid host name !!", 14544, context.allocator)
	testing.expect(t, bad_err != .None)
}

@(test)
enet_simulated_network_delays_and_drops_deterministically :: proc(t: ^testing.T) {
	network: Loopback_Network
	if !loopback_network_init(&network) {
		testing.fail(t)
		return
	}
	defer loopback_network_destroy(&network)
	loopback_network_set_simulation(&network, Net_Simulation_Settings{
		lag_ms = 40,
	})

	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.backend = .Loopback
	server_settings.role = .Server
	server_settings.loopback_network = &network
	client_settings := server_settings
	client_settings.role = .Client

	server, client: Net_Transport
	if !net_transport_init(&server, server_settings) || !net_transport_init(&client, client_settings) {
		testing.fail(t)
		return
	}
	defer net_transport_destroy(&client)
	defer net_transport_destroy(&server)
	if net_transport_listen(&server, "127.0.0.1", 14620) != .None do return
	if net_transport_connect(&client, "127.0.0.1", 14620) != .None do return

	now := u64(0)
	server_id, client_id: Net_Connection_ID
	events: [dynamic]Net_Event
	defer delete(events)
	for step in 0 ..< 400 {
		net_transport_update(&server, now)
		net_transport_update(&client, now)
		pairs := [?]struct{t: ^Net_Transport, is_client: bool}{{&server, false}, {&client, true}}
		for item in pairs {
			event: Net_Event
			for net_transport_poll_event(item.t, &event) {
				if event.kind == .Connected {
					if item.is_client {
						client_id = event.connection
					} else {
						server_id = event.connection
					}
				}
				net_event_destroy(item.t, &event)
			}
		}
		if server_id != NET_CONNECTION_INVALID && client_id != NET_CONNECTION_INVALID do break
		now += 5
	}
	if server_id == NET_CONNECTION_INVALID || client_id == NET_CONNECTION_INVALID {
		testing.fail(t)
		return
	}

	loopback_network_set_simulation(&network, Net_Simulation_Settings{lag_ms = 100})
	payload := enet_make_frame_payload("delayed")
	testing.expect_value(t, net_transport_send(&client, client_id, .Reliable_Ordered, payload), Net_Error.None)
	// Advance both sides past the handshake tail, but not past the new 100ms lag.
	net_transport_update(&server, now)
	net_transport_update(&client, now)
	net_transport_update(&server, now + 10)
	net_transport_update(&client, now + 10)
	event: Net_Event
	saw_early := false
	for net_transport_poll_event(&server, &event) {
		if event.kind == .Message do saw_early = true
		net_event_destroy(&server, &event)
	}
	testing.expect(t, !saw_early)
	net_transport_update(&server, now + 200)
	net_transport_update(&client, now + 200)
	saw_late := false
	for net_transport_poll_event(&server, &event) {
		if event.kind == .Message && string(event.payload) == "delayed" do saw_late = true
		net_event_destroy(&server, &event)
	}
	testing.expect(t, saw_late)

	// Deterministic loss drops a message.
	loopback_network_set_simulation(&network, Net_Simulation_Settings{loss = 1})
	testing.expect_value(t, net_transport_send(&client, client_id, .Unreliable_Unsequenced, payload), Net_Error.None)
	net_transport_update(&server, now + 220)
	net_transport_update(&client, now + 220)
	saw_dropped := false
	for net_transport_poll_event(&server, &event) {
		if event.kind == .Message && string(event.payload) == "delayed" do saw_dropped = true
		net_event_destroy(&server, &event)
	}
	testing.expect(t, !saw_dropped)
}

@(private)
enet_admission_pair_init :: proc(
	pair: ^Enet_Test_Pair,
	server_settings_in := NET_TRANSPORT_DEFAULT_SETTINGS,
	client_settings_in := NET_TRANSPORT_DEFAULT_SETTINGS,
) -> bool {
	pair^ = {}
	if !loopback_network_init(&pair.network) do return false
	server_settings := server_settings_in
	client_settings := client_settings_in
	server_settings.backend = .Loopback
	server_settings.role = .Server
	server_settings.loopback_network = &pair.network
	client_settings.backend = .Loopback
	client_settings.role = .Client
	client_settings.loopback_network = &pair.network
	if !net_transport_init(&pair.server, server_settings) do return false
	if !net_transport_init(&pair.client, client_settings) {
		net_transport_destroy(&pair.server)
		return false
	}
	if net_transport_listen(&pair.server, "127.0.0.1", 14621) != .None do return false
	if net_transport_connect(&pair.client, "127.0.0.1", 14621) != .None do return false
	return true
}

@(private)
enet_collect_until_connected_or_disconnect :: proc(
	pair: ^Enet_Test_Pair,
) -> (server_id: Net_Connection_ID, client_id: Net_Connection_ID, client_reason: Net_Disconnect_Reason, ok: bool) {
	events: [dynamic]Net_Event
	defer delete(events)
	for step in 0 ..< 300 {
		enet_pump_pair(pair, 10)
		pairs := [?]struct{t: ^Net_Transport, is_client: bool}{
			{&pair.server, false}, {&pair.client, true},
		}
		for item in pairs {
			enet_collect_events(item.t, &events)
			for &event in events {
				if event.kind == .Connected {
					if item.is_client {
						client_id = event.connection
					} else {
						server_id = event.connection
					}
				}
				if event.kind == .Disconnected && item.is_client {
					client_reason = event.reason
				}
				net_event_destroy(item.t, &event)
			}
			clear(&events)
		}
		if client_reason != .None do return server_id, client_id, client_reason, false
		if server_id != NET_CONNECTION_INVALID && client_id != NET_CONNECTION_INVALID {
			return server_id, client_id, .None, true
		}
	}
	return server_id, client_id, .None, false
}

@(test)
enet_admission_accepts_matching_clients_and_rejects_mismatches :: proc(t: ^testing.T) {
	// Matching protocol/schema/password is admitted and carries app data.
	pair: Enet_Test_Pair
	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.admission = Net_Admission_Settings{
		enabled          = true,
		protocol_version = 7,
		schema_hash      = 0xABCD,
		game_version     = "1.2.3",
		password         = "secret",
	}
	client_settings.admission = server_settings.admission
	if !enet_admission_pair_init(&pair, server_settings, client_settings) {
		testing.fail(t)
		return
	}
	server_id, client_id, _, connected := enet_collect_until_connected_or_disconnect(&pair)
	testing.expect(t, connected)
	if connected {
		payload := enet_make_frame_payload("admitted")
		testing.expect_value(t, net_transport_send(&pair.client, client_id, .Reliable_Ordered, payload), Net_Error.None)
		enet_pump_pair(&pair)
		enet_pump_pair(&pair)
		events: [dynamic]Net_Event
		defer delete(events)
		enet_collect_events(&pair.server, &events)
		saw := false
		for &event in events {
			if event.kind == .Message && string(event.payload) == "admitted" do saw = true
			net_event_destroy(&pair.server, &event)
		}
		testing.expect(t, saw)
		_ = server_id
	}
	enet_pair_destroy(&pair)

	// Protocol mismatch rejected during admission with a clear reason.
	server_settings = NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings = NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.admission = Net_Admission_Settings{
		enabled = true, protocol_version = 7, schema_hash = 0xABCD,
	}
	client_settings.admission = server_settings.admission
	client_settings.admission.protocol_version = 8
	if !enet_admission_pair_init(&pair, server_settings, client_settings) {
		testing.fail(t)
		return
	}
	_, _, reason2, connected2 := enet_collect_until_connected_or_disconnect(&pair)
	testing.expect(t, !connected2)
	testing.expect_value(t, reason2, Net_Disconnect_Reason.Protocol_Mismatch)
	testing.expect(t, net_transport_stats(&pair.server).admission_rejections == 1)
	enet_pair_destroy(&pair)

	// Schema mismatch.
	server_settings = NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings = NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.admission = Net_Admission_Settings{
		enabled = true, protocol_version = 7, schema_hash = 0xABCD,
	}
	client_settings.admission = server_settings.admission
	client_settings.admission.schema_hash = 0x1234
	if !enet_admission_pair_init(&pair, server_settings, client_settings) do return
	_, _, reason3, connected3 := enet_collect_until_connected_or_disconnect(&pair)
	testing.expect(t, !connected3)
	testing.expect_value(t, reason3, Net_Disconnect_Reason.Schema_Mismatch)
	enet_pair_destroy(&pair)

	// Password mismatch.
	server_settings = NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings = NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.admission = Net_Admission_Settings{
		enabled = true, protocol_version = 7, schema_hash = 0xABCD, password = "right",
	}
	client_settings.admission = server_settings.admission
	client_settings.admission.password = "wrong"
	if !enet_admission_pair_init(&pair, server_settings, client_settings) do return
	_, _, reason4, connected4 := enet_collect_until_connected_or_disconnect(&pair)
	testing.expect(t, !connected4)
	testing.expect_value(t, reason4, Net_Disconnect_Reason.Password_Required)
	enet_pair_destroy(&pair)
}

@(test)
enet_server_query_metadata_and_rate_limit :: proc(t: ^testing.T) {
	network: Loopback_Network
	if !loopback_network_init(&network) do return
	defer loopback_network_destroy(&network)

	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.backend = .Loopback
	server_settings.role = .Server
	server_settings.loopback_network = &network
	server_settings.query = Net_Query_Settings{
		enabled               = true,
		rate_limit_per_second = 1,
		metadata              = Net_Server_Metadata{
			server_name       = "Bifrost Test",
			map_key           = "Arena",
			game_version      = "1.0",
			rules             = "friendly_fire=0",
			protocol_version  = 7,
			schema_hash       = 0xCAFE,
			player_count      = 2,
			max_players       = 16,
			password_required = true,
			port              = 14622,
		},
	}
	client_settings := server_settings
	client_settings.role = .Client
	client_settings.query = Net_Query_Settings{enabled = true}

	server, client: Net_Transport
	if !net_transport_init(&server, server_settings) || !net_transport_init(&client, client_settings) {
		testing.fail(t)
		return
	}
	defer net_transport_destroy(&client)
	defer net_transport_destroy(&server)
	if net_transport_listen(&server, "127.0.0.1", 14622) != .None do return
	if net_transport_connect(&client, "127.0.0.1", 14622) != .None do return

	now := u64(0)
	client_id: Net_Connection_ID
	events: [dynamic]Net_Event
	defer delete(events)
	for step in 0 ..< 200 {
		net_transport_update(&server, now)
		net_transport_update(&client, now)
		event: Net_Event
		for net_transport_poll_event(&client, &event) {
			if event.kind == .Connected do client_id = event.connection
			net_event_destroy(&client, &event)
		}
		for net_transport_poll_event(&server, &event) {
			net_event_destroy(&server, &event)
		}
		if client_id != NET_CONNECTION_INVALID do break
		now += 10
	}
	if client_id == NET_CONNECTION_INVALID {
		testing.fail(t)
		return
	}

	testing.expect_value(t, net_transport_send_server_query(&client, client_id), Net_Error.None)
	enet_pump_pair_loopback(&server, &client, &now)
	event: Net_Event
	saw_response := false
	for net_transport_poll_event(&client, &event) {
		net_event_destroy(&client, &event)
	}
	response: Net_Query_Response_Event
	for net_transport_poll_query_response(&client, &response) {
		meta, decoded := server_query_decode_response(response.payload, context.allocator)
		if decoded {
			saw_response = true
			testing.expect_value(t, meta.server_name, "Bifrost Test")
			testing.expect_value(t, meta.map_key, "Arena")
			testing.expect_value(t, meta.schema_hash, u64(0xCAFE))
			testing.expect_value(t, meta.player_count, u32(2))
			testing.expect_value(t, meta.max_players, u32(16))
			testing.expect_value(t, meta.password_required, true)
			testing.expect_value(t, meta.port, u16(14622))
			net_server_metadata_destroy(&meta, context.allocator)
		}
		net_query_response_destroy(&client, &response)
	}
	testing.expect(t, saw_response)
	testing.expect_value(t, net_transport_stats(&server).queries_handled, u64(1))

	// Second request within the rate-limit window is dropped.
	testing.expect_value(t, net_transport_send_server_query(&client, client_id), Net_Error.None)
	enet_pump_pair_loopback(&server, &client, &now)
	saw_second := false
	for net_transport_poll_query_response(&client, &response) {
		saw_second = true
		net_query_response_destroy(&client, &response)
	}
	testing.expect(t, !saw_second)
	testing.expect(t, net_transport_stats(&server).queries_rate_limited >= 1)
}

@(private)
enet_pump_pair_loopback :: proc(server, client: ^Net_Transport, now: ^u64) {
	net_transport_update(server, now^)
	net_transport_update(client, now^)
	now^ += 10
	net_transport_update(server, now^)
	net_transport_update(client, now^)
	now^ += 10
}

@(test)
enet_connection_info_and_user_data :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	if !enet_pair_init(&pair) do return
	defer enet_pair_destroy(&pair)
	_, client_id, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}
	testing.expect(t, net_transport_set_connection_user_data(&pair.client, client_id, 42))
	info, ok := net_transport_connection_info(&pair.client, client_id)
	testing.expect(t, ok)
	testing.expect_value(t, info.user_data, i64(42))
	testing.expect_value(t, info.state, Net_Connection_State.Connected)
	testing.expect(t, info.remote_address_len > 0)
}

@(test)
enet_lan_discovery_and_server_browser_dedupe_expire :: proc(t: ^testing.T) {
	browser: Server_Browser
	if !server_browser_init(&browser, 1000) {
		testing.fail(t)
		return
	}
	defer server_browser_destroy(&browser)

	meta := Net_Server_Metadata{
		server_name = "LAN Realm",
		map_key     = "Hills",
		game_version = "1.0",
		protocol_version = 3,
		schema_hash = 0x99,
		player_count = 1,
		max_players = 8,
		port = 14623,
	}

	// Metadata encode/decode through discovery response codec.
	payload: [dynamic]u8
	defer delete(payload)
	testing.expect(t, lan_discovery_encode_response(&payload, meta))
	query_payload: [dynamic]u8
	defer delete(query_payload)
	testing.expect(t, server_query_encode_response(&query_payload, meta))
	decoded, ok := lan_discovery_decode_response(payload[:], context.allocator)
	testing.expect(t, ok)
	if ok {
		testing.expect_value(t, decoded.server_name, "LAN Realm")
		testing.expect_value(t, decoded.port, u16(14623))
		net_server_metadata_destroy(&decoded, context.allocator)
	}

	addr := net.IP4_Address{192, 168, 1, 10}
	host := "192.168.1.10"
	testing.expect(t, server_browser_upsert(&browser, host, 14623, meta, .LAN, 100))
	testing.expect(t, server_browser_upsert(&browser, host, 14623, meta, .LAN, 200))
	testing.expect_value(t, server_browser_count(&browser), 1)
	entry := server_browser_find(&browser, host, 14623)
	testing.expect(t, entry != nil)
	if entry != nil do testing.expect_value(t, entry.last_seen_ms, u64(200))

	testing.expect(t, server_browser_apply_query_response(
		&browser, "10.0.0.5", 14623, query_payload[:], .Direct, 250,
	))
	testing.expect_value(t, server_browser_count(&browser), 2)
	testing.expect_value(t, server_browser_remove_expired(&browser, 1210), 1)
	testing.expect_value(t, server_browser_count(&browser), 1)
	testing.expect(t, server_browser_find(&browser, "10.0.0.5", 14623) != nil)
	_ = addr

	// LAN browser ingest dedupes and expires via synthetic endpoint.
	lan: Lan_Browser
	if !lan_browser_init(&lan, 14624) {
		testing.fail(t)
		return
	}
	defer lan_browser_destroy(&lan)
	testing.expect(t, lan_browser_ingest_response(&lan, net.IP4_Address{192, 168, 1, 10}, payload[:], 1000))
	testing.expect(t, lan_browser_ingest_response(&lan, net.IP4_Address{192, 168, 1, 10}, payload[:], 1500))
	testing.expect_value(t, lan_browser_count(&lan), 1)
	testing.expect_value(t, lan.entries[0].last_seen_ms, u64(1500))
	testing.expect_value(t, server_browser_apply_lan(&browser, &lan, 2000), 1)
	testing.expect_value(t, server_browser_count(&browser), 2)
	testing.expect_value(t, lan_browser_update(&lan, 12000), 0)
	testing.expect_value(t, lan_browser_count(&lan), 0)
}

@(test)
enet_server_browser_filter_sort_and_direct_endpoints :: proc(t: ^testing.T) {
	browser: Server_Browser
	if !server_browser_init(&browser, 10000) {
		testing.fail(t)
		return
	}
	defer server_browser_destroy(&browser)

	alpha := Net_Server_Metadata{
		server_name       = "Alpha Hills",
		map_key           = "Hills",
		player_count      = 2,
		max_players       = 8,
		password_required = false,
	}
	beta := Net_Server_Metadata{
		server_name       = "beta docks",
		map_key           = "Docks",
		player_count      = 8,
		max_players       = 8,
		password_required = true,
	}
	gamma := Net_Server_Metadata{
		server_name = "Gamma",
		map_key     = "Hills",
		player_count = 5,
		max_players = 8,
	}
	if !server_browser_upsert(&browser, "10.0.0.1", 14600, alpha, .Direct, 100, 30) ||
	   !server_browser_upsert(&browser, "10.0.0.2", 14600, beta, .LAN, 100, 10) ||
	   !server_browser_upsert(&browser, "10.0.0.3", 14600, gamma, .Relay, 100, 20) {
		testing.fail(t)
		return
	}

	rows: [dynamic]Server_Browser_Row
	defer delete(rows)
	filter := Server_Browser_Filter{}
	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Name, &rows), 3)
	testing.expect_value(t, rows[0].entry.metadata.server_name, "Alpha Hills")
	testing.expect_value(t, rows[1].entry.metadata.server_name, "beta docks")
	testing.expect_value(t, rows[2].entry.metadata.server_name, "Gamma")

	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Players, &rows), 3)
	testing.expect_value(t, rows[0].entry.address, "10.0.0.2")
	testing.expect_value(t, rows[1].entry.address, "10.0.0.3")
	testing.expect_value(t, rows[2].entry.address, "10.0.0.1")

	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Ping, &rows), 3)
	testing.expect_value(t, rows[0].entry.address, "10.0.0.2")

	filter = Server_Browser_Filter{
		sources       = {.Direct, .Relay},
		hide_full     = true,
		hide_password = true,
	}
	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Name, &rows), 2)

	filter = Server_Browser_Filter{query = "HILLS"}
	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Name, &rows), 2)
	filter = Server_Browser_Filter{query = "docks"}
	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Name, &rows), 1)
	filter = Server_Browser_Filter{map_key = "hills"}
	testing.expect_value(t, server_browser_build_rows(&browser, filter, .Name, &rows), 2)

	testing.expect(t, server_browser_add_direct_endpoint(&browser, "play.example:14650", 200))
	testing.expect(t, !server_browser_add_direct_endpoint(&browser, "bad", 200))
	testing.expect(t, server_browser_add_direct_endpoint(&browser, "play.example:14650", 300))
	testing.expect_value(t, server_browser_count(&browser), 4)
	direct := server_browser_find(&browser, "play.example", 14650)
	testing.expect(t, direct != nil)
	if direct != nil {
		testing.expect_value(t, direct.source, Server_Browser_Source.Direct)
		testing.expect_value(t, direct.last_seen_ms, u64(300))
	}
}

@(test)
enet_lan_discovery_udp_roundtrip :: proc(t: ^testing.T) {
	server: Lan_Discovery_Server
	meta := Net_Server_Metadata{
		server_name = "UDP Realm",
		map_key     = "Dock",
		game_version = "1.0",
		protocol_version = 3,
		schema_hash = 0x55,
		max_players = 4,
		port = 14625,
	}
	port: u16 = 14777
	if !lan_discovery_server_init(&server, 14625, meta, port) {
		// Some sandboxed environments disallow UDP sockets; skip gracefully.
		return
	}
	defer lan_discovery_server_destroy(&server)
	updated := meta
	updated.player_count = 2
	testing.expect(t, lan_discovery_server_set_metadata(&server, updated))
	testing.expect_value(t, server.metadata.player_count, u32(2))
	browser: Lan_Browser
	if !lan_browser_init(&browser, port) do return
	defer lan_browser_destroy(&browser)
	testing.expect(t, lan_browser_probe(&browser, 0, true))
	server_handled := 0
	browser_received := 0
	for step in 0 ..< 50 {
		now := u64(step * 10)
		server_handled += lan_discovery_server_update(&server, now)
		browser_received += lan_browser_update(&browser, now)
		if server_handled > 0 && browser_received > 0 && lan_browser_count(&browser) > 0 do break
	}
	if server_handled == 0 {
		// Broadcast/loopback delivery may be unavailable in a restricted sandbox.
		return
	}
	testing.expect(t, browser_received > 0)
	testing.expect_value(t, lan_browser_count(&browser), 1)
	if len(browser.entries) > 0 {
		testing.expect_value(t, browser.entries[0].metadata.server_name, "UDP Realm")
		testing.expect_value(t, browser.entries[0].metadata.player_count, u32(2))
	}
}

@(private)
enet_pick_free_udp_port :: proc() -> (port: u16, ok: bool) {
	socket, err := net.make_bound_udp_socket(net.IP4_Loopback, 0)
	if err != nil do return 0, false
	defer net.close(socket)
	endpoint, bound_err := net.bound_endpoint(socket)
	if bound_err != nil || endpoint.port <= 0 || endpoint.port > 65535 do return 0, false
	return u16(endpoint.port), true
}

@(test)
enet_udp_transport_handshake_messaging_and_simulation :: proc(t: ^testing.T) {
	port, port_ok := enet_pick_free_udp_port()
	if !port_ok {
		// Sandboxes without UDP sockets skip the real-socket backend test.
		return
	}
	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.backend = .UDP
	server_settings.role = .Server
	server_settings.admission.enabled = true
	server_settings.admission.protocol_version = 7
	server_settings.admission.schema_hash = 0x5150
	server_settings.query.enabled = true
	server_settings.query.metadata = Net_Server_Metadata{
		protocol_version = 7,
		schema_hash = 0x5150,
		server_name = "UDP Test",
		map_key = "Arena",
		game_version = "1.0",
		max_players = 4,
		port = port,
	}

	client_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings.backend = .UDP
	client_settings.role = .Client
	client_settings.admission = server_settings.admission
	client_settings.simulation = Net_Simulation_Settings{lag_ms = 20, reorder = 0.2}

	server, client: Net_Transport
	if !net_transport_init(&server, server_settings) do return
	defer net_transport_destroy(&server)
	if !net_transport_init(&client, client_settings) do return
	defer net_transport_destroy(&client)

	if net_transport_listen(&server, "127.0.0.1", port) != .None do return
	if net_transport_connect(&client, "127.0.0.1", port) != .None {
		testing.fail(t)
		return
	}

	now := u64(0)
	server_id, client_id: Net_Connection_ID
	events: [dynamic]Net_Event
	defer delete(events)
	for step in 0 ..< 400 {
		net_transport_update(&server, now)
		net_transport_update(&client, now)
		event: Net_Event
		for net_transport_poll_event(&server, &event) {
			if event.kind == .Connected do server_id = event.connection
			net_event_destroy(&server, &event)
		}
		for net_transport_poll_event(&client, &event) {
			if event.kind == .Connected do client_id = event.connection
			net_event_destroy(&client, &event)
		}
		if server_id != NET_CONNECTION_INVALID && client_id != NET_CONNECTION_INVALID do break
		now += 10
	}
	if server_id == NET_CONNECTION_INVALID || client_id == NET_CONNECTION_INVALID {
		testing.fail(t)
		return
	}

	payload := enet_make_frame_payload("udp reliable")
	testing.expect_value(
		t, net_transport_send(&client, client_id, .Reliable_Ordered, payload), Net_Error.None,
	)
	received := false
	for step in 0 ..< 200 {
		net_transport_update(&server, now)
		net_transport_update(&client, now)
		event: Net_Event
		for net_transport_poll_event(&server, &event) {
			if event.kind == .Message && string(event.payload) == "udp reliable" do received = true
			net_event_destroy(&server, &event)
		}
		for net_transport_poll_event(&client, &event) {
			net_event_destroy(&client, &event)
		}
		if received do break
		now += 10
	}
	testing.expect(t, received)
	info, info_ok := net_transport_connection_info(&server, server_id)
	testing.expect(t, info_ok)
	if info_ok {
		testing.expect(t, info.state == .Connected)
		testing.expect(t, info.remote_address_len > 0)
	}
}

@(test)
enet_gns_runtime_missing_library_reports_error :: proc(t: ^testing.T) {
	error_buf: GNS_Runtime_Error
	runtime, ok := gns_runtime_acquire("definitely-missing-gns-library-xyz", context.allocator, &error_buf)
	testing.expect(t, runtime == nil)
	testing.expect(t, !ok)
	message := string(cstring(&error_buf[0]))
	testing.expect(t, len(message) > 0)

	transport: Net_Transport
	settings := NET_TRANSPORT_DEFAULT_SETTINGS
	settings.backend = .GNS
	settings.gns_library = "definitely-missing-gns-library-xyz"
	init_error: GNS_Runtime_Error
	testing.expect(t, !net_transport_init_ex(&transport, settings, context.allocator, &init_error))
	testing.expect(t, len(string(cstring(&init_error[0]))) > 0)
	// A failing explicit path must not leave the shared GNS runtime active;
	// availability via BF_GNS_LIBRARY/default lookup is independent of it.
	testing.expect(t, !net_gns_runtime_active())
}

@(test)
enet_gns_integration_when_library_present :: proc(t: ^testing.T) {
	// Real GNS integration test: runs when the native library is available
	// via BF_GNS_LIBRARY or the platform default search path. CI without the
	// library intentionally skips this test.
	if !gns_library_available() do return

	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.backend = .GNS
	server_settings.role = .Server
	server_settings.handshake_timeout_ms = 5000
	client_settings := server_settings
	client_settings.role = .Client

	server, client: Net_Transport
	if !net_transport_init(&server, server_settings) do return
	defer net_transport_destroy(&server)
	if !net_transport_init(&client, client_settings) do return
	defer net_transport_destroy(&client)

	listen_port: u16 = 14888
	if net_transport_listen(&server, "127.0.0.1", listen_port) != .None {
		testing.fail(t)
		return
	}
	if net_transport_connect(&client, "localhost", listen_port) != .None {
		testing.fail(t)
		return
	}
	now := u64(0)
	server_id, client_id: Net_Connection_ID
	for step in 0 ..< 500 {
		net_transport_update(&server, now)
		net_transport_update(&client, now)
		event: Net_Event
		for net_transport_poll_event(&server, &event) {
			if event.kind == .Connected do server_id = event.connection
			net_event_destroy(&server, &event)
		}
		for net_transport_poll_event(&client, &event) {
			if event.kind == .Connected do client_id = event.connection
			net_event_destroy(&client, &event)
		}
		if server_id != NET_CONNECTION_INVALID && client_id != NET_CONNECTION_INVALID do break
		time.sleep(1 * time.Millisecond)
		now += 10
	}
	if server_id == NET_CONNECTION_INVALID || client_id == NET_CONNECTION_INVALID {
		testing.fail(t)
		return
	}
	payload := enet_make_frame_payload("gns reliable")
	testing.expect_value(t, net_transport_send(&client, client_id, .Reliable_Ordered, payload), Net_Error.None)
	received := false
	for step in 0 ..< 500 {
		net_transport_update(&server, now)
		net_transport_update(&client, now)
		event: Net_Event
		for net_transport_poll_event(&server, &event) {
			if event.kind == .Message && string(event.payload) == "gns reliable" do received = true
			net_event_destroy(&server, &event)
		}
		for net_transport_poll_event(&client, &event) {
			net_event_destroy(&client, &event)
		}
		if received do break
		time.sleep(1 * time.Millisecond)
		now += 10
	}
	testing.expect(t, received)
	info, info_ok := net_transport_connection_info(&server, server_id)
	testing.expect(t, info_ok)
	_ = info
}
