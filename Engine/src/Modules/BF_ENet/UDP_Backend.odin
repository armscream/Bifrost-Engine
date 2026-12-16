// BF_ENet/UDP_Backend.odin
//
// Explicit non-GNS raw datagram backend. It carries the custom BF_ENet wire
// protocol (handshake, encryption, channels, reliability) over real UDP
// sockets, giving detached processes a socket path when the optional GNS
// native library is unavailable. GNS remains the production backend.

package BF_ENet

import "base:runtime"
import "core:fmt"
import "core:net"
import "core:strings"
import "core:time"

UDP_MAX_EVENT_QUEUE :: 1024
UDP_MAX_SCHEDULED :: 4096
UDP_ERROR_MESSAGE_CAP :: 256

UDP_Endpoint_Key :: struct {
	family: u8,
	port:   u16,
	addr:   [16]u8,
}

UDP_Peer_State :: struct {
	endpoint:  net.Endpoint,
	key:       UDP_Endpoint_Key,
	user_data: i64,
}

UDP_Queued_Event :: struct {
	kind: Raw_Event_Kind,
	peer: Raw_Peer,
	data: [dynamic]u8,
}

UDP_Scheduled_Packet :: struct {
	deliver_ms: u64,
	endpoint:   net.Endpoint,
	data:       [dynamic]u8,
}

UDP_Backend_State :: struct {
	allocator:         runtime.Allocator,
	socket:            net.UDP_Socket,
	socket_open:       bool,
	server:            bool,
	now_ms:            u64,
	next_peer:         u32,
	peers:             map[Raw_Peer]UDP_Peer_State,
	by_endpoint:       map[UDP_Endpoint_Key]Raw_Peer,
	events:            [dynamic]UDP_Queued_Event,
	event_head:        int,
	current_data:      [dynamic]u8,
	recv_buffer:       [dynamic]u8,
	scheduled:         [dynamic]UDP_Scheduled_Packet,
	simulation:        Net_Simulation_Settings,
	sim_rng:           u64,
	last_error:        Net_Error,
	last_error_message: [UDP_ERROR_MESSAGE_CAP]u8,
}

@(private = "file")
udp_set_error :: proc(state: ^UDP_Backend_State, err: Net_Error, message: string) {
	if state == nil do return
	state.last_error = err
	state.last_error_message = {}
	if len(message) == 0 do return
	length := min(len(message), len(state.last_error_message) - 1)
	copy(state.last_error_message[:length], transmute([]u8)message[:length])
}

@(private = "file")
udp_endpoint_key :: proc(endpoint: net.Endpoint) -> (key: UDP_Endpoint_Key, ok: bool) {
	if endpoint.port <= 0 || endpoint.port > 65535 do return {}, false
	key.port = u16(endpoint.port)
	switch address in endpoint.address {
	case net.IP4_Address:
		key.family = 4
		bytes := transmute([4]u8)address
		copy(key.addr[:4], bytes[:])
	case net.IP6_Address:
		key.family = 6
		bytes := transmute([16]u8)address
		copy(key.addr[:], bytes[:])
	}
	return key, true
}

@(private = "file")
udp_random_unit :: proc(state: ^UDP_Backend_State) -> f32 {
	state.sim_rng = state.sim_rng * 6364136223846793005 + 1442695040888963407
	return f32(state.sim_rng >> 40) / f32(1 << 24)
}

@(private = "file")
udp_random_u32 :: proc(state: ^UDP_Backend_State) -> u32 {
	state.sim_rng = state.sim_rng * 6364136223846793005 + 1442695040888963407
	return u32(state.sim_rng >> 32)
}

@(private = "file")
udp_send_raw :: proc(state: ^UDP_Backend_State, endpoint: net.Endpoint, data: []u8) -> bool {
	if state == nil || !state.socket_open do return false
	written, err := net.send_udp(state.socket, data, endpoint)
	if err != nil || written != len(data) {
		udp_set_error(state, .Send_Failed, "UDP send failed")
		return false
	}
	return true
}

@(private = "file")
udp_schedule_packet :: proc(
	state: ^UDP_Backend_State,
	endpoint: net.Endpoint,
	data: []u8,
	delay_ms: u64,
) {
	if state == nil do return
	if len(state.scheduled) >= UDP_MAX_SCHEDULED do return
	if delay_ms == 0 {
		_ = udp_send_raw(state, endpoint, data)
		return
	}
	owned := make([dynamic]u8, len(data), state.allocator)
	if len(data) > 0 do copy(owned[:], data)
	append(&state.scheduled, UDP_Scheduled_Packet{
		deliver_ms = state.now_ms + delay_ms,
		endpoint   = endpoint,
		data       = owned,
	})
}

@(private = "file")
udp_queue_event :: proc(
	state: ^UDP_Backend_State,
	kind: Raw_Event_Kind,
	peer: Raw_Peer,
	data: []u8,
) {
	if state == nil do return
	if state.event_head >= len(state.events) {
		clear(&state.events)
		state.event_head = 0
	}
	if len(state.events) - state.event_head >= UDP_MAX_EVENT_QUEUE do return
	owned: [dynamic]u8
	if data != nil {
		owned = make([dynamic]u8, len(data), state.allocator)
		if len(data) > 0 do copy(owned[:], data)
	}
	append(&state.events, UDP_Queued_Event{kind = kind, peer = peer, data = owned})
}

@(private = "file")
udp_peer_create :: proc(state: ^UDP_Backend_State, endpoint: net.Endpoint) -> Raw_Peer {
	if state == nil do return RAW_PEER_INVALID
	key, key_ok := udp_endpoint_key(endpoint)
	if !key_ok do return RAW_PEER_INVALID
	state.next_peer += 1
	if state.next_peer == 0 do state.next_peer = 1
	peer := Raw_Peer(state.next_peer)
	state.peers[peer] = UDP_Peer_State{endpoint = endpoint, key = key}
	state.by_endpoint[key] = peer
	return peer
}

@(private = "file")
udp_peer_find :: proc(state: ^UDP_Backend_State, endpoint: net.Endpoint) -> Raw_Peer {
	key, key_ok := udp_endpoint_key(endpoint)
	if !key_ok do return RAW_PEER_INVALID
	peer, exists := state.by_endpoint[key]
	if !exists do return RAW_PEER_INVALID
	return peer
}

@(private = "file")
udp_peer_remove :: proc(state: ^UDP_Backend_State, peer: Raw_Peer) {
	if state == nil do return
	info, exists := state.peers[peer]
	if !exists do return
	delete_key(&state.by_endpoint, info.key)
	delete_key(&state.peers, peer)
}

@(private = "file")
udp_resolve_listen_address :: proc(
	state: ^UDP_Backend_State,
	host: string,
	port: u16,
) -> (address: net.Address, ok: bool) {
	trimmed := strings.trim_space(host)
	if len(trimmed) == 0 || trimmed == "0.0.0.0" do return net.IP4_Any, true
	if trimmed == "::" do return net.IP6_Any, true
	if addr4, parsed := net.parse_ip4_address(trimmed); parsed do return addr4, true
	if addr6, parsed := net.parse_ip6_address(trimmed); parsed do return addr6, true

	target := fmt.aprintf("%s:%d", trimmed, int(port), allocator = state.allocator)
	defer delete(target, state.allocator)
	ep4, ep6, resolve_err := net.resolve(target)
	if resolve_err != nil do return nil, false
	if ep4.address != nil do return ep4.address, true
	if ep6.address != nil do return ep6.address, true
	return nil, false
}

@(private = "file")
udp_resolve_remote_endpoint :: proc(
	state: ^UDP_Backend_State,
	host: string,
	port: u16,
) -> (endpoint: net.Endpoint, ok: bool) {
	trimmed := strings.trim_space(host)
	if len(trimmed) == 0 || port == 0 do return {}, false
	target: string
	if strings.index_byte(trimmed, ':') >= 0 && trimmed[0] != '[' {
		target = fmt.aprintf("[%s]:%d", trimmed, int(port), allocator = state.allocator)
	} else {
		target = fmt.aprintf("%s:%d", trimmed, int(port), allocator = state.allocator)
	}
	defer delete(target, state.allocator)
	ep4, ep6, resolve_err := net.resolve(target)
	if resolve_err != nil do return {}, false
	if ep4.address != nil {
		ep4.port = int(port)
		return ep4, true
	}
	if ep6.address != nil {
		ep6.port = int(port)
		return ep6, true
	}
	return {}, false
}

@(private = "file")
udp_open_socket :: proc(state: ^UDP_Backend_State, address: net.Address, port: int) -> bool {
	socket, bind_err := net.make_bound_udp_socket(address, port)
	if bind_err != nil {
		udp_set_error(state, .Connect_Failed, "UDP socket bind failed")
		return false
	}
	_ = net.set_option(socket, .Reuse_Address, true)
	if set_err := net.set_blocking(socket, false); set_err != nil {
		_ = net.set_option(socket, .Receive_Timeout, time.Millisecond)
	}
	state.socket = socket
	state.socket_open = true
	return true
}

@(private = "file")
udp_listen_proc :: proc(impl: rawptr, host: string, port: u16) -> bool {
	state := cast(^UDP_Backend_State)impl
	if state == nil || state.socket_open do return false
	address, address_ok := udp_resolve_listen_address(state, host, port)
	if !address_ok {
		udp_set_error(state, .Invalid_Address, "invalid UDP listen address")
		return false
	}
	if !udp_open_socket(state, address, int(port)) do return false
	state.server = true
	state.last_error = .None
	return true
}

@(private = "file")
udp_connect_proc :: proc(impl: rawptr, host: string, port: u16) -> Raw_Peer {
	state := cast(^UDP_Backend_State)impl
	if state == nil || state.socket_open do return RAW_PEER_INVALID
	endpoint, endpoint_ok := udp_resolve_remote_endpoint(state, host, port)
	if !endpoint_ok {
		udp_set_error(state, .Resolve_Failed, "could not resolve UDP peer")
		return RAW_PEER_INVALID
	}
	bind_address: net.Address = net.IP4_Any
	switch address in endpoint.address {
	case net.IP4_Address:
		bind_address = net.IP4_Any
	case net.IP6_Address:
		bind_address = net.IP6_Any
	}
	if !udp_open_socket(state, bind_address, 0) do return RAW_PEER_INVALID
	state.server = false
	peer := udp_peer_create(state, endpoint)
	if peer == RAW_PEER_INVALID {
		net.close(state.socket)
		state.socket_open = false
		udp_set_error(state, .Out_Of_Memory, "could not allocate UDP peer")
		return RAW_PEER_INVALID
	}
	state.last_error = .None
	udp_queue_event(state, .Peer_Opened, peer, nil)
	return peer
}

@(private = "file")
udp_receive_available :: proc(state: ^UDP_Backend_State) {
	if state == nil || !state.socket_open do return
	for guard in 0 ..< 512 {
		n, from, recv_err := net.recv_udp(state.socket, state.recv_buffer[:])
		if recv_err != nil {
			if recv_err != .Would_Block && recv_err != .Timeout && recv_err != .Interrupted &&
			   recv_err != .Connection_Refused {
				udp_set_error(state, .Send_Failed, "UDP receive failed")
			}
			return
		}
		if n <= 0 do continue
		peer := udp_peer_find(state, from)
		if peer == RAW_PEER_INVALID {
			if !state.server do continue
			peer = udp_peer_create(state, from)
			if peer == RAW_PEER_INVALID do continue
			udp_queue_event(state, .Peer_Opened, peer, nil)
		}
		udp_queue_event(state, .Datagram, peer, state.recv_buffer[:n])
	}
}

@(private = "file")
udp_flush_scheduled :: proc(state: ^UDP_Backend_State) {
	if state == nil || len(state.scheduled) == 0 do return
	write := 0
	for i in 0 ..< len(state.scheduled) {
		packet := state.scheduled[i]
		if packet.deliver_ms > state.now_ms {
			state.scheduled[write] = packet
			write += 1
			continue
		}
		_ = udp_send_raw(state, packet.endpoint, packet.data[:])
		delete(packet.data)
	}
	resize(&state.scheduled, write)
}

@(private = "file")
udp_update_proc :: proc(impl: rawptr, now_ms: u64) {
	state := cast(^UDP_Backend_State)impl
	if state == nil do return
	state.now_ms = now_ms
	udp_flush_scheduled(state)
	udp_receive_available(state)
}

@(private = "file")
udp_poll_event_proc :: proc(impl: rawptr, out_event: ^Raw_Event) -> bool {
	state := cast(^UDP_Backend_State)impl
	if state == nil || out_event == nil do return false
	if state.event_head >= len(state.events) {
		if len(state.events) > 0 {
			clear(&state.events)
			state.event_head = 0
		}
		return false
	}
	event := state.events[state.event_head]
	state.events[state.event_head].data = nil
	state.event_head += 1
	out_event.kind = event.kind
	out_event.peer = event.peer
	out_event.channel = .Reliable_Ordered
	out_event.reason = .None
	if event.kind == .Datagram {
		resize(&state.current_data, len(event.data))
		if len(event.data) > 0 do copy(state.current_data[:], event.data[:])
		out_event.data = state.current_data[:]
	} else {
		out_event.data = nil
	}
	delete(event.data)
	return true
}

@(private = "file")
udp_send_proc :: proc(impl: rawptr, peer: Raw_Peer, channel: Net_Channel, data: []u8) -> bool {
	_ = channel
	state := cast(^UDP_Backend_State)impl
	if state == nil || !state.socket_open do return false
	info, exists := state.peers[peer]
	if !exists do return false

	sim := &state.simulation
	if net_simulation_is_active(sim^) {
		if sim.loss > 0 && udp_random_unit(state) < sim.loss {
			return true
		}
		delay := u64(sim.lag_ms)
		if sim.jitter_ms > 0 {
			delay += u64(udp_random_u32(state) % u32(sim.jitter_ms + 1))
		}
		if sim.reorder > 0 && udp_random_unit(state) < sim.reorder {
			delay += u64(max(sim.lag_ms, 1) + 15 + udp_random_u32(state) % 31)
		}
		duplicate := sim.duplicate > 0 && udp_random_unit(state) < sim.duplicate
		udp_schedule_packet(state, info.endpoint, data, delay)
		if duplicate do udp_schedule_packet(state, info.endpoint, data, delay + 10)
		return true
	}
	return udp_send_raw(state, info.endpoint, data)
}

@(private = "file")
udp_close_peer_proc :: proc(impl: rawptr, peer: Raw_Peer) {
	state := cast(^UDP_Backend_State)impl
	if state == nil do return
	udp_peer_remove(state, peer)
}

@(private = "file")
udp_last_error_proc :: proc(impl: rawptr) -> (Net_Error, string) {
	state := cast(^UDP_Backend_State)impl
	if state == nil do return .Bad_Input, "invalid UDP backend"
	if state.last_error == .None do return .None, ""
	return state.last_error, string(cstring(&state.last_error_message[0]))
}

@(private = "file")
udp_connection_info_proc :: proc(
	impl: rawptr,
	peer: Raw_Peer,
	out_info: ^Net_Connection_Info,
) -> bool {
	state := cast(^UDP_Backend_State)impl
	if state == nil || out_info == nil do return false
	info, exists := state.peers[peer]
	if !exists do return false
	out_info^ = {}
	out_info.state = .Connected
	out_info.user_data = info.user_data
	text := net.endpoint_to_string(info.endpoint, state.allocator)
	defer delete(text, state.allocator)
	length := min(len(text), len(out_info.remote_address))
	if length > 0 do copy(out_info.remote_address[:length], transmute([]u8)text[:length])
	out_info.remote_address_len = u8(length)
	return true
}

@(private = "file")
udp_set_user_data_proc :: proc(impl: rawptr, peer: Raw_Peer, value: i64) -> bool {
	state := cast(^UDP_Backend_State)impl
	if state == nil do return false
	info, exists := &state.peers[peer]
	_ = exists
	if !exists do return false
	info.user_data = value
	return true
}

@(private = "file")
udp_destroy_proc :: proc(impl: rawptr) {
	state := cast(^UDP_Backend_State)impl
	if state == nil do return
	allocator := state.allocator
	if state.socket_open {
		net.close(state.socket)
		state.socket_open = false
	}
	for scheduled in state.scheduled {
		data := scheduled.data
		delete(data)
	}
	delete(state.scheduled)
	for event in state.events {
		data := event.data
		delete(data)
	}
	delete(state.events)
	delete(state.current_data)
	delete(state.recv_buffer)
	delete(state.peers)
	delete(state.by_endpoint)
	free(state, allocator)
}

udp_backend_create :: proc(
	settings: ^Net_Transport_Settings,
	allocator: runtime.Allocator,
	out_backend: ^Net_Backend_Interface,
) -> bool {
	if out_backend == nil do return false
	alloc := allocator
	if alloc.procedure == nil do alloc = context.allocator
	recv_size := max(2048, settings != nil ? int(settings.mtu) + 64 : 2048)
	state := new(UDP_Backend_State, alloc)
	state^ = UDP_Backend_State{
		allocator    = alloc,
		next_peer    = 0,
		peers        = make(map[Raw_Peer]UDP_Peer_State, alloc),
		by_endpoint  = make(map[UDP_Endpoint_Key]Raw_Peer, alloc),
		events       = make([dynamic]UDP_Queued_Event, 0, 32, alloc),
		current_data = make([dynamic]u8, 0, 256, alloc),
		recv_buffer  = make([dynamic]u8, recv_size, recv_size, alloc),
		scheduled    = make([dynamic]UDP_Scheduled_Packet, 0, 16, alloc),
		sim_rng      = 0x9E37_79B9_7F4A_7C15,
	}
	if settings != nil do state.simulation = settings.simulation
	out_backend^ = Net_Backend_Interface{
		kind            = .UDP,
		impl            = state,
		destroy         = udp_destroy_proc,
		listen          = udp_listen_proc,
		connect         = udp_connect_proc,
		poll_event      = udp_poll_event_proc,
		send            = udp_send_proc,
		close_peer      = udp_close_peer_proc,
		update          = udp_update_proc,
		last_error      = udp_last_error_proc,
		connection_info = udp_connection_info_proc,
		set_user_data   = udp_set_user_data_proc,
	}
	return true
}
