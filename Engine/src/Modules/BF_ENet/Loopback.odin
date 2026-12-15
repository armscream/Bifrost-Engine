// BF_ENet/Loopback.odin
//
// In-memory raw datagram backend used for deterministic tests and the LOCAL
// loopback path. It preserves the same packet framing and fault boundary as a
// real UDP/GNS link, with optional drop/corrupt/hold/duplicate controls plus
// persistent simulated loss/lag/jitter/reorder/duplicate scheduling so
// channels, retransmission, sequencing and encryption are exercised without
// sockets.

package BF_ENet

import "base:runtime"

Loopback_Network :: struct {
	allocator:         runtime.Allocator,
	listeners:         map[u16]^Loopback_Endpoint,
	held:              [dynamic]Loopback_Held_Packet,
	scheduled:         [dynamic]Loopback_Scheduled_Packet,
	drop_next:         u32,
	corrupt_next:      bool,
	hold_next:         bool,
	duplicate_next:    bool,
	datagram_count:    u64,
	max_datagram_size: int,
	last_datagram:     [dynamic]u8,
	simulation:        Net_Simulation_Settings,
	sim_rng:           u64,
	current_time_ms:    u64,
}

Loopback_Queued_Event :: struct {
	kind: Raw_Event_Kind,
	peer: Raw_Peer,
	data: [dynamic]u8,
}

Loopback_Link :: struct {
	endpoint: ^Loopback_Endpoint,
	peer:     Raw_Peer,
}

Loopback_Held_Packet :: struct {
	target: ^Loopback_Endpoint,
	peer:   Raw_Peer,
	data:   [dynamic]u8,
}

Loopback_Scheduled_Packet :: struct {
	deliver_ms: u64,
	target:     ^Loopback_Endpoint,
	peer:       Raw_Peer,
	data:       [dynamic]u8,
}

Loopback_Endpoint :: struct {
	network:      ^Loopback_Network,
	port:         u16,
	server:       bool,
	events:       [dynamic]Loopback_Queued_Event,
	event_head:   int,
	peers:        map[Raw_Peer]Loopback_Link,
	next_peer:    u32,
	current_data: [dynamic]u8,
}

Loopback_Backend_State :: struct {
	network:  ^Loopback_Network,
	endpoint: ^Loopback_Endpoint,
}

loopback_network_init :: proc(
	network: ^Loopback_Network,
	allocator := context.allocator,
) -> bool {
	if network == nil do return false
	if network.allocator.procedure != nil do return false
	network^ = {}
	network.allocator = allocator
	network.listeners = make(map[u16]^Loopback_Endpoint, allocator)
	network.held = make([dynamic]Loopback_Held_Packet, 0, 4, allocator)
	network.scheduled = make([dynamic]Loopback_Scheduled_Packet, 0, 16, allocator)
	network.last_datagram = make([dynamic]u8, 0, 128, allocator)
	network.sim_rng = 0x1234_5678_9ABC_DEF0
	return true
}

loopback_network_destroy :: proc(network: ^Loopback_Network) {
	if network == nil do return
	for held in network.held {
		data := held.data
		delete(data)
	}
	for scheduled in network.scheduled {
		data := scheduled.data
		delete(data)
	}
	delete(network.held)
	delete(network.scheduled)
	delete(network.listeners)
	delete(network.last_datagram)
	network^ = {}
}

loopback_network_drop_next :: proc(network: ^Loopback_Network, count: u32) {
	if network == nil do return
	network.drop_next = count
}

loopback_network_corrupt_next :: proc(network: ^Loopback_Network, on: bool) {
	if network == nil do return
	network.corrupt_next = on
}

loopback_network_hold_next :: proc(network: ^Loopback_Network, on: bool) {
	if network == nil do return
	network.hold_next = on
}

loopback_network_duplicate_next :: proc(network: ^Loopback_Network, on: bool) {
	if network == nil do return
	network.duplicate_next = on
}

net_simulation_is_active :: proc(settings: Net_Simulation_Settings) -> bool {
	return settings.loss > 0 || settings.lag_ms > 0 || settings.jitter_ms > 0 ||
	       settings.reorder > 0 || settings.duplicate > 0
}

loopback_network_set_simulation :: proc(
	network: ^Loopback_Network,
	settings: Net_Simulation_Settings,
) {
	if network == nil do return
	network.simulation = settings
}

loopback_network_advance :: proc(network: ^Loopback_Network, now_ms: u64) {
	if network == nil do return
	network.current_time_ms = now_ms
	if len(network.scheduled) == 0 do return
	write := 0
	for i in 0 ..< len(network.scheduled) {
		packet := network.scheduled[i]
		if packet.deliver_ms > now_ms {
			network.scheduled[write] = packet
			write += 1
			continue
		}
		if packet.target != nil && packet.target.peers != nil {
			loopback_enqueue_datagram(packet.target, packet.peer, packet.data[:])
		}
		delete(packet.data)
	}
	resize(&network.scheduled, write)
}

loopback_network_flush_held :: proc(network: ^Loopback_Network) {
	if network == nil do return
	for held in network.held {
		data := held.data
		if held.target != nil && held.target.peers != nil {
			loopback_enqueue_datagram(held.target, held.peer, data[:])
		}
		delete(data)
	}
	clear(&network.held)
}

loopback_network_last_datagram :: #force_inline proc(network: ^Loopback_Network) -> []u8 {
	if network == nil do return nil
	return network.last_datagram[:]
}

loopback_network_datagram_count :: #force_inline proc(network: ^Loopback_Network) -> u64 {
	if network == nil do return 0
	return network.datagram_count
}

loopback_network_max_datagram_size :: #force_inline proc(network: ^Loopback_Network) -> int {
	if network == nil do return 0
	return network.max_datagram_size
}

loopback_network_reset_stats :: proc(network: ^Loopback_Network) {
	if network == nil do return
	network.datagram_count = 0
	network.max_datagram_size = 0
	clear(&network.last_datagram)
}

@(private = "file")
loopback_random_unit :: proc(network: ^Loopback_Network) -> f32 {
	network.sim_rng = network.sim_rng * 6364136223846793005 + 1442695040888963407
	return f32(network.sim_rng >> 40) / f32(1 << 24)
}

@(private = "file")
loopback_random_u32 :: proc(network: ^Loopback_Network) -> u32 {
	network.sim_rng = network.sim_rng * 6364136223846793005 + 1442695040888963407
	return u32(network.sim_rng >> 32)
}

@(private = "file")
loopback_endpoint_create :: proc(
	network: ^Loopback_Network,
	server: bool,
	port: u16,
) -> ^Loopback_Endpoint {
	ep := new(Loopback_Endpoint, network.allocator)
	ep.network = network
	ep.port = port
	ep.server = server
	ep.events = make([dynamic]Loopback_Queued_Event, 0, 16, network.allocator)
	ep.peers = make(map[Raw_Peer]Loopback_Link, network.allocator)
	ep.current_data = make([dynamic]u8, 0, 128, network.allocator)
	return ep
}

@(private = "file")
loopback_endpoint_destroy :: proc(ep: ^Loopback_Endpoint) {
	if ep == nil do return
	network := ep.network
	if network != nil {
		if ep.server {
			if listener, exists := network.listeners[ep.port]; exists && listener == ep {
				delete_key(&network.listeners, ep.port)
			}
		}
		for peer, link in ep.peers {
			if link.endpoint == nil do continue
			remote_link, has_remote := link.endpoint.peers[link.peer]
			if has_remote && remote_link.endpoint == ep {
				delete_key(&link.endpoint.peers, link.peer)
				loopback_enqueue_simple(link.endpoint, .Peer_Closed, link.peer)
			}
			_ = peer
		}
	}
	for event in ep.events {
		data := event.data
		delete(data)
	}
	delete(ep.events)
	delete(ep.peers)
	delete(ep.current_data)
	free(ep, network.allocator)
}

@(private = "file")
loopback_enqueue_simple :: proc(ep: ^Loopback_Endpoint, kind: Raw_Event_Kind, peer: Raw_Peer) {
	if ep == nil do return
	if ep.event_head >= len(ep.events) {
		clear(&ep.events)
		ep.event_head = 0
	}
	append(&ep.events, Loopback_Queued_Event{kind = kind, peer = peer})
}

@(private = "file")
loopback_enqueue_datagram :: proc(ep: ^Loopback_Endpoint, peer: Raw_Peer, data: []u8) {
	if ep == nil do return
	if ep.event_head >= len(ep.events) {
		clear(&ep.events)
		ep.event_head = 0
	}
	owned := make([dynamic]u8, len(data), ep.network.allocator)
	if len(data) > 0 do copy(owned[:], data)
	append(&ep.events, Loopback_Queued_Event{kind = .Datagram, peer = peer, data = owned})
}

@(private = "file")
loopback_deliver :: proc(target: ^Loopback_Endpoint, peer: Raw_Peer, data: []u8) {
	loopback_enqueue_datagram(target, peer, data)
	if target != nil && target.network != nil && target.network.duplicate_next {
		target.network.duplicate_next = false
		loopback_enqueue_datagram(target, peer, data)
	}
}

@(private = "file")
loopback_schedule_packet :: proc(
	network: ^Loopback_Network,
	target: ^Loopback_Endpoint,
	peer: Raw_Peer,
	data: []u8,
	delay_ms: u64,
) {
	if network == nil || target == nil do return
	if delay_ms == 0 {
		loopback_deliver(target, peer, data)
		return
	}
	owned := make([dynamic]u8, len(data), network.allocator)
	if len(data) > 0 do copy(owned[:], data)
	append(&network.scheduled, Loopback_Scheduled_Packet{
		deliver_ms = network.current_time_ms + delay_ms,
		target     = target,
		peer       = peer,
		data       = owned,
	})
}

@(private = "file")
loopback_send_with_simulation :: proc(
	network: ^Loopback_Network,
	target: ^Loopback_Endpoint,
	peer: Raw_Peer,
	data: []u8,
) {
	if network == nil do return
	sim := &network.simulation
	if !net_simulation_is_active(sim^) {
		loopback_deliver(target, peer, data)
		return
	}
	duplicate := false
	if sim.loss > 0 && loopback_random_unit(network) < sim.loss {
		return
	}
	delay := u64(sim.lag_ms)
	if sim.jitter_ms > 0 {
		delay += u64(loopback_random_u32(network) % u32(sim.jitter_ms + 1))
	}
	if sim.reorder > 0 && loopback_random_unit(network) < sim.reorder {
		delay += u64(max(sim.lag_ms, 1) + 15 + loopback_random_u32(network) % 31)
	}
	if sim.duplicate > 0 && loopback_random_unit(network) < sim.duplicate {
		duplicate = true
	}
	loopback_schedule_packet(network, target, peer, data, delay)
	if duplicate {
		loopback_schedule_packet(network, target, peer, data, delay + 10)
	}
}

@(private = "file")
loopback_listen_proc :: proc(impl: rawptr, host: string, port: u16) -> bool {
	_ = host
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.network == nil do return false
	if state.endpoint != nil do return false
	if _, exists := state.network.listeners[port]; exists do return false
	ep := loopback_endpoint_create(state.network, true, port)
	state.endpoint = ep
	state.network.listeners[port] = ep
	return true
}

@(private = "file")
loopback_connect_proc :: proc(impl: rawptr, host: string, port: u16) -> Raw_Peer {
	_ = host
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.network == nil do return RAW_PEER_INVALID
	if state.endpoint != nil do return RAW_PEER_INVALID
	listener, exists := state.network.listeners[port]
	if !exists || listener == nil do return RAW_PEER_INVALID

	client := loopback_endpoint_create(state.network, false, port)
	state.endpoint = client
	client.next_peer += 1
	client_peer := Raw_Peer(client.next_peer)
	listener.next_peer += 1
	server_peer := Raw_Peer(listener.next_peer)

	client.peers[client_peer] = Loopback_Link{endpoint = listener, peer = server_peer}
	listener.peers[server_peer] = Loopback_Link{endpoint = client, peer = client_peer}
	loopback_enqueue_simple(client, .Peer_Opened, client_peer)
	loopback_enqueue_simple(listener, .Peer_Opened, server_peer)
	return client_peer
}

@(private = "file")
loopback_poll_event_proc :: proc(impl: rawptr, out_event: ^Raw_Event) -> bool {
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.endpoint == nil || out_event == nil do return false
	ep := state.endpoint
	if ep.event_head >= len(ep.events) {
		if len(ep.events) > 0 {
			clear(&ep.events)
			ep.event_head = 0
		}
		return false
	}
	event := ep.events[ep.event_head]
	ep.events[ep.event_head].data = nil
	ep.event_head += 1
	out_event.kind = event.kind
	out_event.peer = event.peer
	out_event.channel = .Reliable_Ordered
	out_event.reason = .None
	if event.kind == .Datagram {
		resize(&ep.current_data, len(event.data))
		if len(event.data) > 0 do copy(ep.current_data[:], event.data[:])
		out_event.data = ep.current_data[:]
	} else {
		out_event.data = nil
	}
	data := event.data
	delete(data)
	return true
}

@(private = "file")
loopback_send_proc :: proc(impl: rawptr, peer: Raw_Peer, channel: Net_Channel, data: []u8) -> bool {
	_ = channel
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.endpoint == nil do return false
	ep := state.endpoint
	network := ep.network
	link, exists := ep.peers[peer]
	if !exists || link.endpoint == nil do return false

	// Record attempts for tests even if the fault hook drops/corrupts them.
	network.datagram_count += 1
	if len(data) > network.max_datagram_size do network.max_datagram_size = len(data)
	resize(&network.last_datagram, len(data))
	if len(data) > 0 do copy(network.last_datagram[:], data)

	if network.drop_next > 0 {
		network.drop_next -= 1
		return true
	}

	if network.corrupt_next {
		network.corrupt_next = false
		corrupted := make([dynamic]u8, len(data), network.allocator)
		if len(data) > 0 {
			copy(corrupted[:], data)
			idx := len(corrupted) - 1
			corrupted[idx] ~= 0x5A
		}
		loopback_deliver(link.endpoint, link.peer, corrupted[:])
		delete(corrupted)
		return true
	}

	if network.hold_next {
		network.hold_next = false
		held := make([dynamic]u8, len(data), network.allocator)
		if len(data) > 0 do copy(held[:], data)
		append(&network.held, Loopback_Held_Packet{
			target = link.endpoint,
			peer   = link.peer,
			data   = held,
		})
		return true
	}

	loopback_send_with_simulation(network, link.endpoint, link.peer, data)
	return true
}

@(private = "file")
loopback_update_proc :: proc(impl: rawptr, now_ms: u64) {
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.network == nil do return
	loopback_network_advance(state.network, now_ms)
}

@(private = "file")
loopback_last_error_proc :: proc(impl: rawptr) -> (Net_Error, string) {
	_ = impl
	return .None, ""
}

@(private = "file")
loopback_connection_info_proc :: proc(
	impl: rawptr,
	peer: Raw_Peer,
	out_info: ^Net_Connection_Info,
) -> bool {
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.endpoint == nil || out_info == nil do return false
	_, exists := state.endpoint.peers[peer]
	if !exists do return false
	out_info^ = {}
	out_info.state = .Connected
	address := "loopback"
	copy(out_info.remote_address[:], transmute([]u8)address)
	out_info.remote_address_len = u8(len(address))
	return true
}

@(private = "file")
loopback_set_user_data_proc :: proc(impl: rawptr, peer: Raw_Peer, value: i64) -> bool {
	_ = impl
	_ = peer
	_ = value
	return true
}

@(private = "file")
loopback_close_peer_proc :: proc(impl: rawptr, peer: Raw_Peer) {
	state := cast(^Loopback_Backend_State)impl
	if state == nil || state.endpoint == nil do return
	ep := state.endpoint
	link, exists := ep.peers[peer]
	if !exists do return
	delete_key(&ep.peers, peer)
	if link.endpoint != nil {
		remote_link, has_remote := link.endpoint.peers[link.peer]
		if has_remote && remote_link.endpoint == ep {
			delete_key(&link.endpoint.peers, link.peer)
			loopback_enqueue_simple(link.endpoint, .Peer_Closed, link.peer)
		}
	}
}

@(private = "file")
loopback_destroy_proc :: proc(impl: rawptr) {
	state := cast(^Loopback_Backend_State)impl
	if state == nil do return
	allocator := state.network.allocator
	if state.endpoint != nil {
		loopback_endpoint_destroy(state.endpoint)
		state.endpoint = nil
	}
	free(state, allocator)
}

loopback_backend_create :: proc(
	network: ^Loopback_Network,
	settings: ^Net_Transport_Settings,
	out_backend: ^Net_Backend_Interface,
) -> bool {
	if network == nil || out_backend == nil do return false
	if network.allocator.procedure == nil do return false
	if settings != nil && net_simulation_is_active(settings.simulation) {
		loopback_network_set_simulation(network, settings.simulation)
	}
	state := new(Loopback_Backend_State, network.allocator)
	state.network = network
	state.endpoint = nil
	out_backend^ = Net_Backend_Interface{
		kind            = .Loopback,
		impl            = state,
		destroy         = loopback_destroy_proc,
		listen          = loopback_listen_proc,
		connect         = loopback_connect_proc,
		poll_event      = loopback_poll_event_proc,
		send            = loopback_send_proc,
		close_peer      = loopback_close_peer_proc,
		update          = loopback_update_proc,
		last_error      = loopback_last_error_proc,
		connection_info = loopback_connection_info_proc,
		set_user_data   = loopback_set_user_data_proc,
	}
	return true
}
