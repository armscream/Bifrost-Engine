// Pins BF_ENet: handshake/auth/encryption, channels, reliability/sequencing,
// MTU fragmentation/reassembly, connection limits, timeouts and the loopback
// fault hooks used to exercise loss/corruption/reordering.

package BF_ENet

import "core:testing"
import "core:mem"

@(private)
Enet_Test_Pair :: struct {
	network: Loopback_Network,
	server:  Net_Transport,
	client:  Net_Transport,
	now:     u64,
}

@(private)
enet_test_settings :: proc(role: Net_Role, network: ^Loopback_Network) -> Net_Transport_Settings {
	settings := NET_TRANSPORT_DEFAULT_SETTINGS
	settings.backend = .Loopback
	settings.role = role
	settings.loopback_network = network
	return settings
}

@(private)
enet_pair_init :: proc(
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
	if net_transport_listen(&pair.server, "127.0.0.1", 14544) != .None do return false
	if net_transport_connect(&pair.client, "127.0.0.1", 14544) != .None do return false
	return true
}

@(private)
enet_pair_destroy :: proc(pair: ^Enet_Test_Pair) {
	net_transport_destroy(&pair.client)
	net_transport_destroy(&pair.server)
	loopback_network_destroy(&pair.network)
	pair^ = {}
}

@(private)
enet_collect_events :: proc(transport: ^Net_Transport, out: ^[dynamic]Net_Event) {
	event: Net_Event
	for net_transport_poll_event(transport, &event) {
		append(out, event)
	}
}

@(private)
enet_free_events :: proc(transport: ^Net_Transport, events: ^[dynamic]Net_Event) {
	for &event in events^ {
		net_event_destroy(transport, &event)
	}
	clear(events)
}

@(private)
enet_pair_connect :: proc(pair: ^Enet_Test_Pair) -> (server_id: Net_Connection_ID, client_id: Net_Connection_ID, ok: bool) {
	events: [dynamic]Net_Event
	defer delete(events)
	for step in 0 ..< 200 {
		net_transport_update(&pair.server, pair.now)
		net_transport_update(&pair.client, pair.now)

		enet_collect_events(&pair.server, &events)
		for &event in events {
			if event.kind == .Connected do server_id = event.connection
			if event.kind == .Disconnected {
				enet_free_events(&pair.server, &events)
				return server_id, client_id, false
			}
			net_event_destroy(&pair.server, &event)
		}
		clear(&events)

		enet_collect_events(&pair.client, &events)
		for &event in events {
			if event.kind == .Connected do client_id = event.connection
			if event.kind == .Disconnected {
				enet_free_events(&pair.client, &events)
				return server_id, client_id, false
			}
			net_event_destroy(&pair.client, &event)
		}
		clear(&events)

		if server_id != NET_CONNECTION_INVALID && client_id != NET_CONNECTION_INVALID {
			return server_id, client_id, true
		}
		pair.now += 10
	}
	return server_id, client_id, false
}

@(private)
enet_pump_pair :: proc(pair: ^Enet_Test_Pair, dt: u64 = 10) {
	net_transport_update(&pair.server, pair.now)
	net_transport_update(&pair.client, pair.now)
	pair.now += dt
}

@(private)
enet_contains_bytes :: proc(haystack, needle: []u8) -> bool {
	if len(needle) == 0 do return true
	if len(needle) > len(haystack) do return false
	for start in 0 ..= len(haystack) - len(needle) {
		matched := true
		for i in 0 ..< len(needle) {
			if haystack[start + i] != needle[i] {
				matched = false
				break
			}
		}
		if matched do return true
	}
	return false
}

@(test)
enet_handshake_replicates_both_directions_and_closes :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	if !enet_pair_init(&pair) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)

	server_id, client_id, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}
	testing.expect_value(t, server_id, client_id)
	testing.expect_value(t, net_transport_connected_count(&pair.server), 1)
	testing.expect_value(t, net_transport_connected_count(&pair.client), 1)

	to_server := transmute([]u8)string("hello server")
	to_client := transmute([]u8)string("hello client")
	testing.expect_value(
		t,
		net_transport_send(&pair.client, client_id, .Reliable_Ordered, to_server),
		Net_Error.None,
	)
	testing.expect_value(
		t,
		net_transport_send(&pair.server, server_id, .Reliable_Ordered, to_client),
		Net_Error.None,
	)
	enet_pump_pair(&pair)
	enet_pump_pair(&pair)

	server_events: [dynamic]Net_Event
	client_events: [dynamic]Net_Event
	defer delete(server_events)
	defer delete(client_events)
	enet_collect_events(&pair.server, &server_events)
	enet_collect_events(&pair.client, &client_events)

	saw_server_message := false
	for &event in server_events {
		if event.kind == .Message {
			saw_server_message = true
			testing.expect_value(t, event.channel, Net_Channel.Reliable_Ordered)
			testing.expect_value(t, string(event.payload), "hello server")
		}
	}
	saw_client_message := false
	for &event in client_events {
		if event.kind == .Message {
			saw_client_message = true
			testing.expect_value(t, string(event.payload), "hello client")
		}
	}
	testing.expect(t, saw_server_message)
	testing.expect(t, saw_client_message)
	enet_free_events(&pair.server, &server_events)
	enet_free_events(&pair.client, &client_events)

	testing.expect(t, net_transport_close(&pair.client, client_id))
	enet_pump_pair(&pair)
	enet_pump_pair(&pair)

	enet_collect_events(&pair.server, &server_events)
	enet_collect_events(&pair.client, &client_events)
	saw_disconnect := false
	for &event in server_events {
		if event.kind == .Disconnected {
			saw_disconnect = true
			testing.expect_value(t, event.reason, Net_Disconnect_Reason.Remote_Close)
		}
	}
	testing.expect(t, saw_disconnect)
	testing.expect_value(t, net_transport_connected_count(&pair.server), 0)
	testing.expect_value(t, net_transport_connected_count(&pair.client), 0)
	enet_free_events(&pair.server, &server_events)
	enet_free_events(&pair.client, &client_events)
}

@(test)
enet_reliable_ordered_recovers_loss_and_duplicates :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	if !enet_pair_init(&pair) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)

	_, client_id, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}

	events: [dynamic]Net_Event
	defer delete(events)

	// Drop the first transmission of "one"; "two" and "three" arrive first and
	// must wait for ordered delivery after "one" is retransmitted.
	loopback_network_drop_next(&pair.network, 1)
	loopback_network_duplicate_next(&pair.network, true)
	_ = net_transport_send(&pair.client, client_id, .Reliable_Ordered, transmute([]u8)string("one"))
	_ = net_transport_send(&pair.client, client_id, .Reliable_Ordered, transmute([]u8)string("two"))
	_ = net_transport_send(&pair.client, client_id, .Reliable_Ordered, transmute([]u8)string("three"))

	// Deliver nothing yet: two/three may be queued but one is missing.
	enet_pump_pair(&pair, 10)
	enet_collect_events(&pair.server, &events)
	for &event in events {
		if event.kind == .Message do testing.fail(t)
	}
	enet_free_events(&pair.server, &events)

	delivered_count := 0
	expected := [3]string{"one", "two", "three"}
	for step in 0 ..< 20 {
		if delivered_count >= 3 do break
		enet_pump_pair(&pair, 25)
		enet_collect_events(&pair.server, &events)
		for &event in events {
			if event.kind != .Message do continue
			if delivered_count < len(expected) {
				testing.expect_value(t, string(event.payload), expected[delivered_count])
			}
			delivered_count += 1
		}
		enet_free_events(&pair.server, &events)
	}
	testing.expect_value(t, delivered_count, 3)
}

@(test)
enet_unreliable_channels_sequence_and_pass_through :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	if !enet_pair_init(&pair) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)
	_, client_id, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}
	events: [dynamic]Net_Event
	defer delete(events)

	// Sequenced: hold "first", deliver "second", then release "first" later.
	loopback_network_hold_next(&pair.network, true)
	_ = net_transport_send(&pair.client, client_id, .Unreliable_Sequenced, transmute([]u8)string("first"))
	_ = net_transport_send(&pair.client, client_id, .Unreliable_Sequenced, transmute([]u8)string("second"))
	enet_pump_pair(&pair)
	loopback_network_flush_held(&pair.network)
	enet_pump_pair(&pair)
	enet_collect_events(&pair.server, &events)
	sequenced: [dynamic]string
	defer delete(sequenced)
	for &event in events {
		if event.kind == .Message do append(&sequenced, string(event.payload))
	}
	testing.expect_value(t, len(sequenced), 1)
	if len(sequenced) == 1 do testing.expect_value(t, sequenced[0], "second")
	enet_free_events(&pair.server, &events)

	// Unsequenced: the held older message is still delivered after the newer one.
	loopback_network_hold_next(&pair.network, true)
	_ = net_transport_send(&pair.client, client_id, .Unreliable_Unsequenced, transmute([]u8)string("first"))
	_ = net_transport_send(&pair.client, client_id, .Unreliable_Unsequenced, transmute([]u8)string("second"))
	enet_pump_pair(&pair)
	loopback_network_flush_held(&pair.network)
	enet_pump_pair(&pair)
	enet_collect_events(&pair.server, &events)
	unsequenced: [dynamic]string
	defer delete(unsequenced)
	for &event in events {
		if event.kind == .Message do append(&unsequenced, string(event.payload))
	}
	testing.expect_value(t, len(unsequenced), 2)
	enet_free_events(&pair.server, &events)
}

@(test)
enet_mtu_fragmentation_reassembles_and_limits_size :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.mtu = 96
	client_settings.mtu = 96
	server_settings.max_message_size = 1024
	client_settings.max_message_size = 1024
	if !enet_pair_init(&pair, server_settings, client_settings) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)
	_, client_id, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}

	payload := make([]u8, 600)
	defer delete(payload)
	for i in 0 ..< len(payload) do payload[i] = u8((i * 37) & 0xFF)

	loopback_network_reset_stats(&pair.network)
	testing.expect_value(
		t,
		net_transport_send(&pair.client, client_id, .Reliable_Ordered, payload),
		Net_Error.None,
	)
	enet_pump_pair(&pair)
	enet_pump_pair(&pair)

	events: [dynamic]Net_Event
	defer delete(events)
	enet_collect_events(&pair.server, &events)
	found := false
	for &event in events {
		if event.kind != .Message do continue
		found = true
		testing.expect_value(t, len(event.payload), len(payload))
		if len(event.payload) == len(payload) {
			for i in 0 ..< len(payload) {
				if event.payload[i] != payload[i] {
					testing.fail(t)
					break
				}
			}
		}
	}
	testing.expect(t, found)
	testing.expect(t, loopback_network_max_datagram_size(&pair.network) <= 96)
	enet_free_events(&pair.server, &events)

	// Unreliable fragmented message also reassembles.
	unreliable_payload := make([]u8, 300)
	defer delete(unreliable_payload)
	for i in 0 ..< len(unreliable_payload) do unreliable_payload[i] = u8((i * 11 + 7) & 0xFF)
	testing.expect_value(
		t,
		net_transport_send(&pair.client, client_id, .Unreliable_Unsequenced, unreliable_payload),
		Net_Error.None,
	)
	enet_pump_pair(&pair)
	enet_collect_events(&pair.server, &events)
	found = false
	for &event in events {
		if event.kind == .Message && len(event.payload) == len(unreliable_payload) {
			found = true
			for i in 0 ..< len(unreliable_payload) {
				if event.payload[i] != unreliable_payload[i] {
					testing.fail(t)
					break
				}
			}
		}
	}
	testing.expect(t, found)
	enet_free_events(&pair.server, &events)

	oversize := make([]u8, 1025)
	defer delete(oversize)
	testing.expect_value(
		t,
		net_transport_send(&pair.client, client_id, .Reliable_Ordered, oversize),
		Net_Error.Too_Large,
	)
}

@(test)
enet_encryption_hides_payload_and_drops_tampered_packets :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	if !enet_pair_init(&pair) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)
	_, client_id, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}

	marker := "SECRET-PAYLOAD-MARKER-0123456789"
	testing.expect_value(
		t,
		net_transport_send(&pair.client, client_id, .Reliable_Ordered, transmute([]u8)string(marker)),
		Net_Error.None,
	)
	last := loopback_network_last_datagram(&pair.network)
	testing.expect(t, len(last) > 0)
	testing.expect(t, !enet_contains_bytes(last, transmute([]u8)string(marker)))
	// Ciphertext is authenticated: a corrupted packet is dropped and the
	// reliable channel retransmits it cleanly.
	enet_pump_pair(&pair)

	events: [dynamic]Net_Event
	defer delete(events)
	enet_collect_events(&pair.server, &events)
	saw_marker := false
	for &event in events {
		if event.kind == .Message && string(event.payload) == marker do saw_marker = true
	}
	testing.expect(t, saw_marker)
	enet_free_events(&pair.server, &events)

	loopback_network_corrupt_next(&pair.network, true)
	corrupt_marker := "CORRUPT-RECOVERY-MESSAGE"
	testing.expect_value(
		t,
		net_transport_send(&pair.client, client_id, .Reliable_Ordered, transmute([]u8)string(corrupt_marker)),
		Net_Error.None,
	)
	enet_pump_pair(&pair)
	// Corrupted packet is rejected; nothing delivered yet.
	enet_collect_events(&pair.server, &events)
	for &event in events {
		if event.kind == .Message do testing.fail(t)
	}
	enet_free_events(&pair.server, &events)
	for step in 0 ..< 10 {
		enet_pump_pair(&pair, 25)
		enet_collect_events(&pair.server, &events)
		saw_recovered := false
		for &event in events {
			if event.kind == .Message && string(event.payload) == corrupt_marker do saw_recovered = true
		}
		if saw_recovered {
			enet_free_events(&pair.server, &events)
			return
		}
		enet_free_events(&pair.server, &events)
	}
	testing.fail(t)
}

@(test)
enet_handshake_psk_mismatch_and_timeout :: proc(t: ^testing.T) {
	// Wrong pre-shared key: the client rejects the Accept tag.
	pair: Enet_Test_Pair
	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_key := [4]u8{1, 2, 3, 4}
	client_key := [4]u8{9, 8, 7, 6}
	server_settings.pre_shared_key = server_key[:]
	client_settings.pre_shared_key = client_key[:]
	server_settings.handshake_timeout_ms = 500
	client_settings.handshake_timeout_ms = 500
	if !enet_pair_init(&pair, server_settings, client_settings) {
		testing.fail(t)
		return
	}
	client_events: [dynamic]Net_Event
	defer delete(client_events)
	saw_reject := false
	for step in 0 ..< 80 {
		enet_pump_pair(&pair, 10)
		enet_collect_events(&pair.client, &client_events)
		for &event in client_events {
			if event.kind == .Disconnected {
				saw_reject = true
				testing.expect_value(t, event.reason, Net_Disconnect_Reason.Handshake_Rejected)
			}
		}
		enet_free_events(&pair.client, &client_events)
		if saw_reject do break
	}
	testing.expect(t, saw_reject)
	testing.expect_value(t, net_transport_connected_count(&pair.client), 0)
	enet_pair_destroy(&pair)

	// Handshake timeout when the server never answers.
	if !loopback_network_init(&pair.network) {
		testing.fail(t)
		return
	}
	client_ok := false
	defer loopback_network_destroy(&pair.network)
	{
		server_settings = NET_TRANSPORT_DEFAULT_SETTINGS
		client_settings = NET_TRANSPORT_DEFAULT_SETTINGS
		server_settings.backend = .Loopback
		server_settings.role = .Server
		server_settings.loopback_network = &pair.network
		client_settings.backend = .Loopback
		client_settings.role = .Client
		client_settings.loopback_network = &pair.network
		server_settings.handshake_timeout_ms = 400
		client_settings.handshake_timeout_ms = 400
		client_settings.handshake_retry_ms = 50
		if !net_transport_init(&pair.server, server_settings) do return
		if !net_transport_init(&pair.client, client_settings) {
			net_transport_destroy(&pair.server)
			return
		}
		defer net_transport_destroy(&pair.client)
		defer net_transport_destroy(&pair.server)
		if net_transport_listen(&pair.server, "127.0.0.1", 14544) != .None do return
		if net_transport_connect(&pair.client, "127.0.0.1", 14544) != .None do return
		now := u64(0)
		saw_timeout := false
		for step in 0 ..< 80 {
			// Deliberately never update the server: Hello retries remain queued.
			net_transport_update(&pair.client, now)
			enet_collect_events(&pair.client, &client_events)
			for &event in client_events {
				if event.kind == .Disconnected && event.reason == .Handshake_Timeout {
					saw_timeout = true
				}
			}
			enet_free_events(&pair.client, &client_events)
			if saw_timeout do break
			now += 10
		}
		testing.expect(t, saw_timeout)
		client_ok = true
	}
	_ = client_ok
}

@(test)
enet_hello_retry_recovers_dropped_handshake_packet :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	if !enet_pair_init(&pair) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)

	// Drop the first Hello datagram; the client retries after the retry delay.
	loopback_network_drop_next(&pair.network, 1)
	_, _, connected := enet_pair_connect(&pair)
	testing.expect(t, connected)
	testing.expect_value(t, net_transport_connected_count(&pair.server), 1)
	testing.expect_value(t, net_transport_connected_count(&pair.client), 1)
}

@(test)
enet_connection_limit_rejects_excess_clients :: proc(t: ^testing.T) {
	network: Loopback_Network
	if !loopback_network_init(&network) {
		testing.fail(t)
		return
	}
	defer loopback_network_destroy(&network)

	server_settings := enet_test_settings(.Server, &network)
	server_settings.max_connections = 1
	server: Net_Transport
	if !net_transport_init(&server, server_settings) {
		testing.fail(t)
		return
	}
	defer net_transport_destroy(&server)
	if net_transport_listen(&server, "127.0.0.1", 14544) != .None do return

	client_a, client_b: Net_Transport
	settings_a := enet_test_settings(.Client, &network)
	settings_b := enet_test_settings(.Client, &network)
	if !net_transport_init(&client_a, settings_a) || !net_transport_init(&client_b, settings_b) {
		testing.fail(t)
		return
	}
	defer net_transport_destroy(&client_a)
	defer net_transport_destroy(&client_b)
	if net_transport_connect(&client_a, "127.0.0.1", 14544) != .None do return
	if net_transport_connect(&client_b, "127.0.0.1", 14544) != .None do return

	now := u64(0)
	events_a: [dynamic]Net_Event
	events_b: [dynamic]Net_Event
	defer delete(events_a)
	defer delete(events_b)
	connected_a := false
	rejected_b := false
	for step in 0 ..< 100 {
		net_transport_update(&server, now)
		net_transport_update(&client_a, now)
		net_transport_update(&client_b, now)
		enet_collect_events(&client_a, &events_a)
		for &event in events_a {
			if event.kind == .Connected do connected_a = true
		}
		enet_free_events(&client_a, &events_a)
		enet_collect_events(&client_b, &events_b)
		for &event in events_b {
			if event.kind == .Disconnected &&
			   event.reason == .Too_Many_Connections {
				rejected_b = true
			}
		}
		enet_free_events(&client_b, &events_b)
		if connected_a && rejected_b && net_transport_connected_count(&server) == 1 do break
		now += 10
	}
	testing.expect(t, connected_a)
	testing.expect(t, rejected_b)
	testing.expect_value(t, net_transport_connected_count(&server), 1)
}

@(test)
enet_connection_timeout_drops_silent_connection :: proc(t: ^testing.T) {
	pair: Enet_Test_Pair
	server_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	client_settings := NET_TRANSPORT_DEFAULT_SETTINGS
	server_settings.connection_timeout_ms = 400
	client_settings.connection_timeout_ms = 400
	server_settings.heartbeat_ms = 50
	client_settings.heartbeat_ms = 50
	if !enet_pair_init(&pair, server_settings, client_settings) {
		testing.fail(t)
		return
	}
	defer enet_pair_destroy(&pair)
	_, _, connected := enet_pair_connect(&pair)
	if !connected {
		testing.fail(t)
		return
	}

	// Drop all traffic so neither side sees heartbeats; both time out.
	loopback_network_drop_next(&pair.network, 1000)
	events: [dynamic]Net_Event
	defer delete(events)
	saw_timeout := false
	for step in 0 ..< 80 {
		enet_pump_pair(&pair, 20)
		enet_collect_events(&pair.server, &events)
		for &event in events {
			if event.kind == .Disconnected && event.reason == .Timeout do saw_timeout = true
		}
		enet_free_events(&pair.server, &events)
		if saw_timeout do break
	}
	testing.expect(t, saw_timeout)
}

@(test)
enet_gns_loader_reports_missing_library :: proc(t: ^testing.T) {
	api: GNS_API
	library, loaded := gns_api_load(&api, "definitely-missing-gns-library-xyz")
	testing.expect(t, !loaded)
	testing.expect(t, library == nil)
}
