// BF_ENet/Loopback.odin
//
// In-memory raw datagram backend used for deterministic tests and the LOCAL
// loopback path. It preserves the same packet framing and fault boundary as a
// real UDP/GNS link, with optional drop/corrupt/hold controls so channels,
// retransmission, sequencing and encryption are exercised without sockets.

package BF_ENet

import "base:runtime"
import "core:mem"

Loopback_Network :: struct {
	allocator:        runtime.Allocator,
	listeners:        map[u16]^Loopback_Endpoint,
	held:             [dynamic]Loopback_Held_Packet,
	drop_next:        u32,
	corrupt_next:     bool,
	hold_next:        bool,
	duplicate_next:   bool,
	datagram_count:   u64,
	max_datagram_size: int,
	last_datagram:    [dynamic]u8,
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

Loopback_Endpoint :: struct {
	network:      ^Loopback_Network,
	port:         u16,
	server:       bool,
	events:       [dynamic]Loopback_Queued_Event,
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
	network.last_datagram = make([dynamic]u8, 0, 128, allocator)
	return true
}

loopback_network_destroy :: proc(network: ^Loopback_Network) {
	if network == nil do return
	for held in network.held {
		data := held.data
		delete(data)
	}
	delete(network.held)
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
	append(&ep.events, Loopback_Queued_Event{kind = kind, peer = peer})
}

@(private = "file")
loopback_enqueue_datagram :: proc(ep: ^Loopback_Endpoint, peer: Raw_Peer, data: []u8) {
	if ep == nil do return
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
	if len(ep.events) == 0 do return false
	event := ep.events[0]
	ordered_remove(&ep.events, 0)
	out_event.kind = event.kind
	out_event.peer = event.peer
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
loopback_send_proc :: proc(impl: rawptr, peer: Raw_Peer, data: []u8) -> bool {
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

	loopback_deliver(link.endpoint, link.peer, data)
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
	out_backend: ^Net_Backend_Interface,
) -> bool {
	if network == nil || out_backend == nil do return false
	if network.allocator.procedure == nil do return false
	state := new(Loopback_Backend_State, network.allocator)
	state.network = network
	state.endpoint = nil
	out_backend^ = Net_Backend_Interface {
		kind       = .Loopback,
		impl       = state,
		destroy    = loopback_destroy_proc,
		listen     = loopback_listen_proc,
		connect    = loopback_connect_proc,
		poll_event = loopback_poll_event_proc,
		send       = loopback_send_proc,
		close_peer = loopback_close_peer_proc,
	}
	return true
}
