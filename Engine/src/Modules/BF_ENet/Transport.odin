// BF_ENet/Transport.odin
//
// BF_ENet transport facade. The Loopback backend runs the custom BF_ENet
// wire protocol (X25519 handshake, XChaCha20-Poly1305, channels, reliable
// retransmission, MTU fragmentation) for deterministic tests/dev. The GNS
// backend is a native message facade: GNS owns connection lifecycle,
// reliability/ordering, encryption and framing, while BF_ENet adds channel
// mapping, admission and server-query control frames.
//
// Time is supplied explicitly to `net_transport_update` so tests and the game
// loop control cadence deterministically.

package BF_ENet

import "base:runtime"
import "core:crypto"
import "core:crypto/chacha20poly1305"
import "core:crypto/ecdh"
import "core:mem"

Net_Conn_State :: enum u8 {
	Await_Open,
	Await_Hello,
	Await_Accept,
	Await_Confirm,
	Connected,
	Dead,
}

Reassembly_Key :: struct {
	channel: Net_Channel,
	seq:     u32,
}

Reassembly_State :: struct {
	frag_count:     u16,
	received_count: u16,
	total_size:     u32,
	received:       []bool,
	buffer:         [dynamic]u8,
	last_touch_ms:  u64,
}

Reliable_Out :: struct {
	seq:           u32,
	payload:       []u8,
	first_send_ms: u64,
	last_send_ms:  u64,
	attempts:      u32,
}

Net_Connection :: struct {
	id:                Net_Connection_ID,
	raw_peer:          Raw_Peer,
	is_server:         bool,
	state:             Net_Conn_State,
	was_connected:     bool,
	connected_emitted: bool,
	admitted:          bool,
	admission_state:   Net_Admission_State,
	admission_deadline_ms: u64,
	admission_reject_reason: Net_Disconnect_Reason,
	pending_disconnect: bool,
	pending_disconnect_reason: Net_Disconnect_Reason,
	pending_disconnect_emit: bool,
	user_data:         i64,
	query_window_start_ms: u64,
	query_count:       u32,
	created_ms:        u64,
	handshake_start_ms: u64,
	last_recv_ms:      u64,
	last_send_ms:      u64,
	last_hello_ms:     u64,
	hello_attempts:    u32,
	client_nonce:      [NET_HANDSHAKE_NONCE_SIZE]u8,
	server_nonce:      [NET_HANDSHAKE_NONCE_SIZE]u8,
	local_priv:        ecdh.Private_Key,
	local_pub:         [NET_PUBLIC_KEY_SIZE]u8,
	accept_tag:        [NET_ACCEPT_TAG_SIZE]u8,
	session_key:       [NET_KEY_SIZE]u8,
	aead:              chacha20poly1305.Context,
	key_ready:         bool,
	next_send_seq:     u64,
	replay_seen_max:   u64,
	replay_window:     u64,
	next_reliable_seq: u32,
	reliable_out:      [dynamic]Reliable_Out,
	reliable_next_recv: u32,
	reliable_ready:    map[u32][]u8,
	next_unreliable_seq: [NET_CHANNEL_COUNT]u32,
	channel_last_seq:  [NET_CHANNEL_COUNT]u32,
	reassembly:        map[Reassembly_Key]^Reassembly_State,
	packets_sent:      u64,
	packets_received:  u64,
	packets_dropped:   u64,
}

Net_Transport :: struct {
	allocator:          runtime.Allocator,
	settings:           Net_Transport_Settings,
	psk:                []u8,
	backend:            Net_Backend_Interface,
	native:             bool,
	listening:          bool,
	next_id:            u32,
	connections:        map[Net_Connection_ID]^Net_Connection,
	by_peer:            map[Raw_Peer]^Net_Connection,
	events:             [dynamic]Net_Event,
	event_head:         int,
	query_responses:    [dynamic]Net_Query_Response_Event,
	query_response_head: int,
	scratch_plaintext:  [dynamic]u8,
	scratch_receive:    [dynamic]u8,
	scratch_wire:       [dynamic]u8,
	scratch_frame:      [dynamic]u8,
	scratch_control:    [dynamic]u8,
	scratch_connections: [dynamic]^Net_Connection,
	scratch_reassembly: [dynamic]Reassembly_Key,
	admission_game_version: string,
	admission_password:     string,
	query_metadata:     Net_Server_Metadata,
	last_error:         Net_Error,
	last_error_message: [GNS_ERROR_MESSAGE_CAP]u8,
	stats:              Net_Transport_Stats,
	now_ms:             u64,
}

net_transport_frames_enabled :: #force_inline proc(transport: ^Net_Transport) -> bool {
	return transport != nil &&
	       (transport.settings.admission.enabled || transport.settings.query.enabled)
}

net_transport_set_error :: proc(transport: ^Net_Transport, err: Net_Error, message: string) {
	if transport == nil do return
	transport.last_error = err
	transport.last_error_message = {}
	if len(message) > 0 {
		length := min(len(message), len(transport.last_error_message) - 1)
		copy(transport.last_error_message[:length], transmute([]u8)message[:length])
	}
}

net_transport_last_error :: proc(transport: ^Net_Transport) -> (Net_Error, string) {
	if transport == nil do return .Bad_Input, "invalid transport"
	if transport.last_error == .None do return .None, ""
	return transport.last_error, string(cstring(&transport.last_error_message[0]))
}

@(private = "file")
net_transport_backend_error :: proc(transport: ^Net_Transport) -> (Net_Error, string) {
	if transport != nil && transport.backend.last_error != nil {
		return transport.backend.last_error(transport.backend.impl)
	}
	return .None, ""
}

@(private = "file")
net_events_append :: proc(transport: ^Net_Transport, event: Net_Event) {
	if transport.event_head >= len(transport.events) {
		clear(&transport.events)
		transport.event_head = 0
	}
	append(&transport.events, event)
}

// ============================================================================
// Init / destroy
// ============================================================================

net_transport_init :: proc(
	transport: ^Net_Transport,
	settings: Net_Transport_Settings = NET_TRANSPORT_DEFAULT_SETTINGS,
	allocator := context.allocator,
) -> bool {
	return net_transport_init_ex(transport, settings, allocator, nil)
}

net_transport_init_ex :: proc(
	transport: ^Net_Transport,
	settings: Net_Transport_Settings,
	allocator: runtime.Allocator,
	error_out: ^GNS_Runtime_Error = nil,
) -> bool {
	if transport == nil do return false
	if transport.allocator.procedure != nil do return false
	resolved := settings
	if resolved.mtu < 72 do return false
	if resolved.max_message_size == 0 do return false
	if resolved.max_message_size > 512 * 1024 do return false
	if resolved.retransmit_ms == 0 do resolved.retransmit_ms = NET_TRANSPORT_DEFAULT_SETTINGS.retransmit_ms
	if resolved.handshake_retry_ms == 0 do resolved.handshake_retry_ms = NET_TRANSPORT_DEFAULT_SETTINGS.handshake_retry_ms
	if resolved.handshake_timeout_ms == 0 do resolved.handshake_timeout_ms = NET_TRANSPORT_DEFAULT_SETTINGS.handshake_timeout_ms
	if resolved.connection_timeout_ms == 0 do resolved.connection_timeout_ms = NET_TRANSPORT_DEFAULT_SETTINGS.connection_timeout_ms
	if resolved.heartbeat_ms == 0 do resolved.heartbeat_ms = NET_TRANSPORT_DEFAULT_SETTINGS.heartbeat_ms
	if resolved.reassembly_timeout_ms == 0 do resolved.reassembly_timeout_ms = NET_TRANSPORT_DEFAULT_SETTINGS.reassembly_timeout_ms
	if resolved.max_queued_messages == 0 do resolved.max_queued_messages = NET_TRANSPORT_DEFAULT_SETTINGS.max_queued_messages
	if resolved.max_queued_bytes == 0 do resolved.max_queued_bytes = NET_TRANSPORT_DEFAULT_SETTINGS.max_queued_bytes

	transport^ = {}
	transport.allocator = allocator
	transport.settings = resolved
	transport.native = resolved.backend == .GNS
	if len(resolved.pre_shared_key) > 0 {
		psk := make([]u8, len(resolved.pre_shared_key), allocator)
		copy(psk, resolved.pre_shared_key)
		transport.psk = psk
		transport.settings.pre_shared_key = psk
	}
	if len(resolved.admission.game_version) > 0 {
		text := make([]u8, len(resolved.admission.game_version), allocator)
		copy(text, transmute([]u8)resolved.admission.game_version)
		transport.admission_game_version = string(text)
		transport.settings.admission.game_version = transport.admission_game_version
	}
	if len(resolved.admission.password) > 0 {
		text := make([]u8, len(resolved.admission.password), allocator)
		copy(text, transmute([]u8)resolved.admission.password)
		transport.admission_password = string(text)
		transport.settings.admission.password = transport.admission_password
	}
	if resolved.query.enabled {
		cloned, cloned_ok := net_server_metadata_clone(resolved.query.metadata, allocator)
		if !cloned_ok {
			net_transport_cleanup_partial(transport)
			return false
		}
		transport.query_metadata = cloned
		transport.settings.query.metadata = cloned
	}

	backend_ok := false
	switch resolved.backend {
	case .Loopback:
		backend_ok = loopback_backend_create(resolved.loopback_network, &transport.settings, &transport.backend)
	case .GNS:
		backend_ok = gns_backend_create(&transport.settings, allocator, &transport.backend, error_out)
		if !backend_ok {
			net_transport_cleanup_partial(transport)
			return false
		}
	case .UDP:
		backend_ok = udp_backend_create(&transport.settings, allocator, &transport.backend)
	}
	if !backend_ok {
		net_transport_cleanup_partial(transport)
		return false
	}

	transport.next_id = 1
	transport.connections = make(map[Net_Connection_ID]^Net_Connection, allocator)
	transport.by_peer = make(map[Raw_Peer]^Net_Connection, allocator)
	transport.events = make([dynamic]Net_Event, 0, 32, allocator)
	transport.query_responses = make([dynamic]Net_Query_Response_Event, 0, 4, allocator)
	transport.scratch_plaintext = make([dynamic]u8, 0, 256, allocator)
	transport.scratch_receive = make([dynamic]u8, 0, 256, allocator)
	transport.scratch_wire = make([dynamic]u8, 0, 256, allocator)
	transport.scratch_frame = make([dynamic]u8, 0, 256, allocator)
	transport.scratch_control = make([dynamic]u8, 0, 256, allocator)
	transport.scratch_connections = make([dynamic]^Net_Connection, 0, 16, allocator)
	transport.scratch_reassembly = make([dynamic]Reassembly_Key, 0, 16, allocator)
	return true
}

@(private = "file")
net_transport_cleanup_partial :: proc(transport: ^Net_Transport) {
	if transport == nil do return
	if transport.backend.destroy != nil {
		transport.backend.destroy(transport.backend.impl)
		transport.backend = {}
	}
	if transport.psk != nil do delete(transport.psk, transport.allocator)
	if len(transport.admission_game_version) > 0 {
		delete(transmute([]u8)transport.admission_game_version, transport.allocator)
	}
	if len(transport.admission_password) > 0 {
		delete(transmute([]u8)transport.admission_password, transport.allocator)
	}
	if len(transport.query_metadata.server_name) > 0 || len(transport.query_metadata.map_key) > 0 ||
	   len(transport.query_metadata.game_version) > 0 || len(transport.query_metadata.rules) > 0 {
		net_server_metadata_destroy(&transport.query_metadata, transport.allocator)
	}
	transport^ = {}
}

net_transport_destroy :: proc(transport: ^Net_Transport) {
	if transport == nil do return
	if transport.allocator.procedure == nil do return
	clear(&transport.scratch_connections)
	for _, conn in transport.by_peer do append(&transport.scratch_connections, conn)
	for conn in transport.scratch_connections {
		net_connection_destroy(transport, conn)
	}
	clear(&transport.scratch_connections)
	delete(transport.scratch_connections)
	delete(transport.scratch_reassembly)
	delete(transport.scratch_plaintext)
	delete(transport.scratch_receive)
	delete(transport.scratch_wire)
	delete(transport.scratch_frame)
	delete(transport.scratch_control)
	for i in transport.event_head ..< len(transport.events) {
		event := transport.events[i]
		if event.payload != nil do delete(event.payload, transport.allocator)
	}
	delete(transport.events)
	for i in transport.query_response_head ..< len(transport.query_responses) {
		response := transport.query_responses[i]
		if response.payload != nil do delete(response.payload, transport.allocator)
	}
	delete(transport.query_responses)
	delete(transport.connections)
	delete(transport.by_peer)
	if transport.psk != nil do delete(transport.psk, transport.allocator)
	if len(transport.admission_game_version) > 0 {
		delete(transmute([]u8)transport.admission_game_version, transport.allocator)
	}
	if len(transport.admission_password) > 0 {
		delete(transmute([]u8)transport.admission_password, transport.allocator)
	}
	transport.admission_game_version = ""
	transport.admission_password = ""
	if len(transport.query_metadata.server_name) > 0 || len(transport.query_metadata.map_key) > 0 ||
	   len(transport.query_metadata.game_version) > 0 || len(transport.query_metadata.rules) > 0 {
		net_server_metadata_destroy(&transport.query_metadata, transport.allocator)
	}
	if transport.backend.destroy != nil {
		transport.backend.destroy(transport.backend.impl)
	}
	transport^ = {}
}

// ============================================================================
// Listen / connect
// ============================================================================

net_transport_listen :: proc(transport: ^Net_Transport, host: string, port: u16) -> Net_Error {
	if transport == nil || transport.allocator.procedure == nil do return .Bad_Input
	if transport.listening do return .Already_Started
	if transport.backend.listen == nil do return .Backend_Unavailable
	if !transport.backend.listen(transport.backend.impl, host, port) {
		err, message := net_transport_backend_error(transport)
		if err == .None {
			err = .Connect_Failed
			message = "failed to listen"
		}
		net_transport_set_error(transport, err, message)
		return err
	}
	transport.listening = true
	transport.last_error = .None
	return .None
}

net_transport_connect :: proc(transport: ^Net_Transport, host: string, port: u16) -> Net_Error {
	if transport == nil || transport.allocator.procedure == nil do return .Bad_Input
	if transport.backend.connect == nil do return .Backend_Unavailable
	if len(transport.by_peer) > 0 do return .Already_Started
	raw_peer := transport.backend.connect(transport.backend.impl, host, port)
	if raw_peer == RAW_PEER_INVALID {
		err, message := net_transport_backend_error(transport)
		if err == .None {
			err = .Connect_Failed
			message = "failed to connect"
		}
		net_transport_set_error(transport, err, message)
		return err
	}
	conn := net_connection_create(transport, raw_peer, false, .Await_Open)
	if conn == nil do return .Out_Of_Memory
	conn.id = net_allocate_connection_id(transport)
	transport.connections[conn.id] = conn
	conn.created_ms = transport.now_ms
	conn.handshake_start_ms = transport.now_ms
	transport.last_error = .None
	return .None
}

// ============================================================================
// Send
// ============================================================================

@(private = "file")
net_transport_send_prepared :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	channel: Net_Channel,
	payload: []u8,
) -> Net_Error {
	if len(payload) > int(transport.settings.max_message_size) do return .Too_Large
	if transport.native {
		if !transport.backend.send(transport.backend.impl, conn.raw_peer, channel, payload) {
			err, message := net_transport_backend_error(transport)
			if err == .None {
				err = .Send_Failed
				message = "backend send failed"
			}
			net_transport_set_error(transport, err, message)
			return err
		}
		conn.last_send_ms = transport.now_ms
		return .None
	}

	now := transport.now_ms
	switch channel {
	case .Reliable_Ordered:
		seq := conn.next_reliable_seq
		conn.next_reliable_seq += 1
		owned := make([]u8, len(payload), transport.allocator)
		if len(payload) > 0 do copy(owned, payload)
		append(&conn.reliable_out, Reliable_Out{
			seq           = seq,
			payload       = owned,
			first_send_ms = now,
			last_send_ms  = now,
			attempts      = 1,
		})
		if !net_send_fragments(transport, conn, channel, seq, owned, now) do return .Send_Failed
	case .Unreliable_Sequenced, .Unreliable_Unsequenced:
		seq := conn.next_unreliable_seq[int(channel)]
		conn.next_unreliable_seq[int(channel)] = seq + 1
		if !net_send_fragments(transport, conn, channel, seq, payload, now) do return .Send_Failed
	}
	return .None
}

@(private = "file")
net_transport_send_control :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	kind: Net_Frame_Kind,
	control_payload: []u8,
) -> Net_Error {
	if !net_frame_encode(&transport.scratch_frame, kind, control_payload) do return .Out_Of_Memory
	return net_transport_send_prepared(transport, conn, .Reliable_Ordered, transport.scratch_frame[:])
}

net_transport_send :: proc(
	transport: ^Net_Transport,
	connection: Net_Connection_ID,
	channel: Net_Channel,
	payload: []u8,
) -> Net_Error {
	if transport == nil || transport.allocator.procedure == nil do return .Bad_Input
	if connection == NET_CONNECTION_INVALID do return .Not_Connected
	if len(payload) > int(transport.settings.max_message_size) do return .Too_Large
	conn, exists := transport.connections[connection]
	if !exists || conn == nil || conn.state != .Connected || !conn.admitted {
		return .Not_Connected
	}
	if !transport.native && !conn.key_ready do return .Not_Connected

	out_payload := payload
	if net_transport_frames_enabled(transport) {
		if len(payload) + NET_FRAME_HEADER_SIZE > int(transport.settings.max_message_size) do return .Too_Large
		if !net_frame_encode(&transport.scratch_frame, .Data, payload) do return .Out_Of_Memory
		out_payload = transport.scratch_frame[:]
	}
	err := net_transport_send_prepared(transport, conn, channel, out_payload)
	if err == .None {
		transport.stats.messages_sent += 1
		transport.stats.bytes_sent += u64(len(payload))
	}
	return err
}

net_transport_send_server_query :: proc(
	transport: ^Net_Transport,
	connection: Net_Connection_ID,
) -> Net_Error {
	if transport == nil || connection == NET_CONNECTION_INVALID do return .Bad_Input
	conn, exists := transport.connections[connection]
	if !exists || conn == nil || conn.state != .Connected do return .Not_Connected
	if !server_query_encode_request(&transport.scratch_control) do return .Out_Of_Memory
	return net_transport_send_control(transport, conn, .Query_Request, transport.scratch_control[:])
}

net_transport_set_server_metadata :: proc(
	transport: ^Net_Transport,
	metadata: Net_Server_Metadata,
) -> bool {
	if transport == nil || transport.allocator.procedure == nil do return false
	cloned, ok := net_server_metadata_clone(metadata, transport.allocator)
	if !ok do return false
	if len(transport.query_metadata.server_name) > 0 || len(transport.query_metadata.map_key) > 0 ||
	   len(transport.query_metadata.game_version) > 0 || len(transport.query_metadata.rules) > 0 {
		net_server_metadata_destroy(&transport.query_metadata, transport.allocator)
	}
	transport.query_metadata = cloned
	transport.settings.query.metadata = cloned
	return true
}

net_transport_close :: proc(
	transport: ^Net_Transport,
	connection: Net_Connection_ID,
	reason: Net_Disconnect_Reason = .Local_Close,
) -> bool {
	if transport == nil || connection == NET_CONNECTION_INVALID do return false
	conn, exists := transport.connections[connection]
	if !exists || conn == nil do return false
	net_disconnect_connection(transport, conn, reason, true)
	return true
}

// ============================================================================
// Events / queries / info
// ============================================================================

net_transport_poll_event :: proc(transport: ^Net_Transport, out_event: ^Net_Event) -> bool {
	if transport == nil || out_event == nil do return false
	if transport.event_head >= len(transport.events) {
		if len(transport.events) > 0 {
			clear(&transport.events)
			transport.event_head = 0
		}
		return false
	}
	out_event^ = transport.events[transport.event_head]
	transport.events[transport.event_head] = {}
	transport.event_head += 1
	return true
}

net_event_destroy :: proc(transport: ^Net_Transport, event: ^Net_Event) {
	if transport == nil || event == nil do return
	if event.payload != nil {
		delete(event.payload, transport.allocator)
		event.payload = nil
	}
}

net_transport_poll_query_response :: proc(
	transport: ^Net_Transport,
	out_event: ^Net_Query_Response_Event,
) -> bool {
	if transport == nil || out_event == nil do return false
	if transport.query_response_head >= len(transport.query_responses) {
		if len(transport.query_responses) > 0 {
			clear(&transport.query_responses)
			transport.query_response_head = 0
		}
		return false
	}
	out_event^ = transport.query_responses[transport.query_response_head]
	transport.query_responses[transport.query_response_head] = {}
	transport.query_response_head += 1
	return true
}

net_query_response_destroy :: proc(
	transport: ^Net_Transport,
	event: ^Net_Query_Response_Event,
) {
	if transport == nil || event == nil do return
	if event.payload != nil {
		delete(event.payload, transport.allocator)
		event.payload = nil
	}
}

net_transport_connection_count :: proc(transport: ^Net_Transport) -> int {
	if transport == nil do return 0
	return len(transport.by_peer)
}

net_transport_connected_count :: proc(transport: ^Net_Transport) -> int {
	if transport == nil do return 0
	count := 0
	for _, conn in transport.by_peer {
		if conn.state == .Connected && conn.admitted do count += 1
	}
	return count
}

net_transport_is_connected :: proc(transport: ^Net_Transport, connection: Net_Connection_ID) -> bool {
	if transport == nil do return false
	conn, exists := transport.connections[connection]
	return exists && conn != nil && conn.state == .Connected && conn.admitted
}

net_transport_connection_info :: proc(
	transport: ^Net_Transport,
	connection: Net_Connection_ID,
) -> (info: Net_Connection_Info, ok: bool) {
	if transport == nil || connection == NET_CONNECTION_INVALID do return {}, false
	conn, exists := transport.connections[connection]
	if !exists || conn == nil do return {}, false
	if transport.backend.connection_info != nil {
		if transport.backend.connection_info(transport.backend.impl, conn.raw_peer, &info) {
			info.user_data = conn.user_data
			return info, true
		}
	}
	info.state = .Closed
	if conn.state == .Connected do info.state = .Connected
	else if conn.state != .Dead do info.state = .Connecting
	info.user_data = conn.user_data
	return info, true
}

net_transport_set_connection_user_data :: proc(
	transport: ^Net_Transport,
	connection: Net_Connection_ID,
	value: i64,
) -> bool {
	if transport == nil || connection == NET_CONNECTION_INVALID do return false
	conn, exists := transport.connections[connection]
	if !exists || conn == nil do return false
	conn.user_data = value
	if transport.backend.set_user_data != nil {
		return transport.backend.set_user_data(transport.backend.impl, conn.raw_peer, value)
	}
	return true
}

net_transport_stats :: proc(transport: ^Net_Transport) -> Net_Transport_Stats {
	if transport == nil do return {}
	return transport.stats
}

// ============================================================================
// Update loop
// ============================================================================

net_transport_update :: proc(transport: ^Net_Transport, now_ms: u64) -> bool {
	if transport == nil || transport.allocator.procedure == nil do return false
	transport.now_ms = now_ms
	if transport.backend.update != nil {
		transport.backend.update(transport.backend.impl, now_ms)
	}

	raw_event: Raw_Event
	for guard in 0 ..< 8192 {
		if !transport.backend.poll_event(transport.backend.impl, &raw_event) do break
		net_transport_process_raw_event(transport, &raw_event, now_ms)
	}

	clear(&transport.scratch_connections)
	for _, conn in transport.by_peer do append(&transport.scratch_connections, conn)
	for conn in transport.scratch_connections {
		if conn.state == .Dead || !conn.pending_disconnect do continue
		net_disconnect_connection(transport, conn, conn.pending_disconnect_reason, conn.pending_disconnect_emit)
	}
	clear(&transport.scratch_connections)
	for _, conn in transport.by_peer do append(&transport.scratch_connections, conn)
	for conn in transport.scratch_connections {
		if conn.state == .Dead do continue
		if transport.native {
			net_transport_tick_native_connection(transport, conn, now_ms)
		} else {
			net_transport_tick_connection(transport, conn, now_ms)
		}
	}
	clear(&transport.scratch_connections)
	return true
}

@(private = "file")
net_transport_tick_native_connection :: proc(transport: ^Net_Transport, conn: ^Net_Connection, now_ms: u64) {
	if transport == nil || conn == nil do return
	if transport.settings.admission.enabled && conn.was_connected && !conn.admitted && conn.state == .Connected {
		if now_ms >= conn.admission_deadline_ms {
			net_disconnect_connection(transport, conn, .Admission_Timeout, conn.connected_emitted || !conn.is_server)
		}
	}
}

@(private = "file")
net_transport_tick_connection :: proc(transport: ^Net_Transport, conn: ^Net_Connection, now_ms: u64) {
	if transport == nil || conn == nil do return
	settings := &transport.settings

	if settings.admission.enabled && conn.was_connected && !conn.admitted && conn.state == .Connected {
		if now_ms >= conn.admission_deadline_ms {
			net_disconnect_connection(transport, conn, .Admission_Timeout, conn.connected_emitted || !conn.is_server)
			return
		}
	}

	// Reassembly timeout cleanup.
	clear(&transport.scratch_reassembly)
	for key, state in conn.reassembly {
		if now_ms >= state.last_touch_ms + u64(settings.reassembly_timeout_ms) {
			append(&transport.scratch_reassembly, key)
		}
	}
	for key in transport.scratch_reassembly {
		state, exists := conn.reassembly[key]
		if !exists do continue
		delete_key(&conn.reassembly, key)
		net_reassembly_destroy(transport, state)
	}
	clear(&transport.scratch_reassembly)

	switch conn.state {
	case .Await_Open:
		if now_ms >= conn.handshake_start_ms + u64(settings.handshake_timeout_ms) {
			net_disconnect_connection(transport, conn, .Connect_Failed, true)
		}
	case .Await_Hello:
		if now_ms >= conn.handshake_start_ms + u64(settings.handshake_timeout_ms) {
			net_disconnect_connection(transport, conn, .Handshake_Timeout, false)
		}
	case .Await_Accept:
		timeout := conn.handshake_start_ms + u64(settings.handshake_timeout_ms)
		if now_ms >= timeout {
			net_disconnect_connection(transport, conn, .Handshake_Timeout, true)
			return
		}
		if now_ms >= conn.last_hello_ms + u64(settings.handshake_retry_ms) {
			conn.last_hello_ms = now_ms
			conn.hello_attempts += 1
			_ = net_send_hello(transport, conn)
		}
	case .Await_Confirm:
		if now_ms >= conn.handshake_start_ms + u64(settings.handshake_timeout_ms) {
			net_disconnect_connection(transport, conn, .Handshake_Timeout, false)
		}
	case .Connected:
		for &record in conn.reliable_out {
			if now_ms >= record.last_send_ms + u64(settings.retransmit_ms) {
				record.last_send_ms = now_ms
				record.attempts += 1
				_ = net_send_fragments(
					transport, conn, .Reliable_Ordered, record.seq, record.payload, now_ms,
				)
			}
		}
		if now_ms >= conn.last_recv_ms + u64(settings.connection_timeout_ms) {
			net_disconnect_connection(transport, conn, .Timeout, true)
			return
		}
		if now_ms >= conn.last_send_ms + u64(settings.heartbeat_ms) {
			conn.last_send_ms = now_ms
			_ = net_send_ack(transport, conn, now_ms)
		}
	case .Dead:
	}
}

// ============================================================================
// Connection lifecycle
// ============================================================================

@(private = "file")
net_allocate_connection_id :: proc(transport: ^Net_Transport) -> Net_Connection_ID {
	for {
		id := Net_Connection_ID(transport.next_id)
		transport.next_id += 1
		if transport.next_id == 0 do transport.next_id = 1
		if id == NET_CONNECTION_INVALID do continue
		_, exists := transport.connections[id]
		if !exists do return id
	}
}

@(private = "file")
net_connection_create :: proc(
	transport: ^Net_Transport,
	raw_peer: Raw_Peer,
	is_server: bool,
	state: Net_Conn_State,
) -> ^Net_Connection {
	conn := new(Net_Connection, transport.allocator)
	conn^ = Net_Connection {
		id                  = NET_CONNECTION_INVALID,
		raw_peer            = raw_peer,
		is_server           = is_server,
		state               = state,
		next_send_seq       = 1,
		next_reliable_seq   = 1,
		reliable_next_recv  = 1,
		reliable_out        = make([dynamic]Reliable_Out, 0, 8, transport.allocator),
		reliable_ready      = make(map[u32][]u8, transport.allocator),
		reassembly          = make(map[Reassembly_Key]^Reassembly_State, transport.allocator),
	}
	conn.next_unreliable_seq = {1, 1, 1}
	transport.by_peer[raw_peer] = conn
	return conn
}

@(private = "file")
net_connection_destroy :: proc(transport: ^Net_Transport, conn: ^Net_Connection) {
	if transport == nil || conn == nil do return
	if conn.id != NET_CONNECTION_INVALID {
		if current, exists := transport.connections[conn.id]; exists && current == conn {
			delete_key(&transport.connections, conn.id)
		}
	}
	if current, exists := transport.by_peer[conn.raw_peer]; exists && current == conn {
		delete_key(&transport.by_peer, conn.raw_peer)
	}
	for record in conn.reliable_out {
		delete(record.payload, transport.allocator)
	}
	delete(conn.reliable_out)
	for seq, payload in conn.reliable_ready {
		_ = seq
		if payload != nil do delete(payload, transport.allocator)
	}
	delete(conn.reliable_ready)
	for key, state in conn.reassembly {
		_ = key
		net_reassembly_destroy(transport, state)
	}
	delete(conn.reassembly)
	crypto.zero_explicit(&conn.session_key, size_of(conn.session_key))
	ecdh.private_key_clear(&conn.local_priv)
	free(conn, transport.allocator)
}

@(private = "file")
net_reassembly_destroy :: proc(transport: ^Net_Transport, state: ^Reassembly_State) {
	if state == nil do return
	if state.received != nil do delete(state.received, transport.allocator)
	delete(state.buffer)
	free(state, transport.allocator)
}

@(private = "file")
net_connection_request_disconnect :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	reason: Net_Disconnect_Reason,
	emit_event: bool,
) {
	_ = transport
	if conn == nil || conn.state == .Dead do return
	if conn.pending_disconnect do return
	conn.pending_disconnect = true
	conn.pending_disconnect_reason = reason
	conn.pending_disconnect_emit = emit_event
}

@(private = "file")
net_disconnect_connection :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	reason: Net_Disconnect_Reason,
	emit_event: bool,
) {
	if transport == nil || conn == nil || conn.state == .Dead do return
	conn.state = .Dead
	emit := emit_event && (conn.connected_emitted || (!conn.is_server && conn.id != NET_CONNECTION_INVALID))
	if emit {
		net_events_append(transport, Net_Event{
			kind       = .Disconnected,
			connection = conn.id,
			reason     = reason,
		})
	}
	if transport.backend.close_peer != nil && conn.raw_peer != RAW_PEER_INVALID {
		transport.backend.close_peer(transport.backend.impl, conn.raw_peer)
	}
	net_connection_destroy(transport, conn)
}

@(private = "file")
net_emit_connected :: proc(transport: ^Net_Transport, conn: ^Net_Connection) {
	if transport == nil || conn == nil || conn.connected_emitted do return
	conn.connected_emitted = true
	transport.stats.connections_accepted += 1
	net_events_append(transport, Net_Event{
		kind       = .Connected,
		connection = conn.id,
	})
}

@(private = "file")
net_connection_send_admission_hello :: proc(transport: ^Net_Transport, conn: ^Net_Connection) -> bool {
	hello := Net_Admission_Hello{
		protocol_version = transport.settings.admission.protocol_version,
		schema_hash      = transport.settings.admission.schema_hash,
		game_version     = transport.settings.admission.game_version,
		password         = transport.settings.admission.password,
	}
	if !net_admission_hello_encode(&transport.scratch_control, hello) do return false
	return net_transport_send_control(transport, conn, .Admission_Hello, transport.scratch_control[:]) == .None
}

@(private = "file")
net_connection_send_admission_accept :: proc(transport: ^Net_Transport, conn: ^Net_Connection) -> bool {
	accept := Net_Admission_Accept{
		protocol_version = transport.settings.admission.protocol_version,
		schema_hash      = transport.settings.admission.schema_hash,
	}
	if !net_admission_accept_encode(&transport.scratch_control, accept) do return false
	return net_transport_send_control(transport, conn, .Admission_Accept, transport.scratch_control[:]) == .None
}

@(private = "file")
net_connection_send_admission_reject :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	reason: Net_Disconnect_Reason,
	message: string,
) -> bool {
	reject := Net_Admission_Reject{reason = reason, message = message}
	if !net_admission_reject_encode(&transport.scratch_control, reject) do return false
	return net_transport_send_control(transport, conn, .Admission_Reject, transport.scratch_control[:]) == .None
}

@(private = "file")
net_connection_mark_connected :: proc(transport: ^Net_Transport, conn: ^Net_Connection, now_ms: u64) {
	if transport == nil || conn == nil do return
	if conn.was_connected do return
	conn.state = .Connected
	conn.was_connected = true
	conn.last_recv_ms = now_ms
	if transport.settings.admission.enabled {
		conn.admitted = false
		conn.admission_deadline_ms = now_ms + u64(transport.settings.handshake_timeout_ms)
		if conn.is_server {
			conn.admission_state = .Await_Hello
		} else {
			conn.admission_state = .Await_Accept
			_ = net_connection_send_admission_hello(transport, conn)
		}
		return
	}
	conn.admitted = true
	conn.admission_state = .Accepted
	net_emit_connected(transport, conn)
}

@(private = "file")
net_emit_message :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	channel: Net_Channel,
	payload: []u8,
) {
	transport.stats.messages_received += 1
	transport.stats.bytes_received += u64(len(payload))
	if payload == nil {
		net_events_append(transport, Net_Event{
			kind       = .Message,
			connection = conn.id,
			channel    = channel,
			payload    = nil,
		})
		return
	}
	net_events_append(transport, Net_Event{
		kind       = .Message,
		connection = conn.id,
		channel    = channel,
		payload    = payload,
	})
}

@(private = "file")
net_emit_query_response :: proc(transport: ^Net_Transport, conn: ^Net_Connection, payload: []u8) {
	owned := make([]u8, len(payload), transport.allocator)
	if len(payload) > 0 do copy(owned, payload)
	if transport.query_response_head >= len(transport.query_responses) {
		clear(&transport.query_responses)
		transport.query_response_head = 0
	}
	append(&transport.query_responses, Net_Query_Response_Event{
		connection = conn.id,
		payload    = owned,
	})
}

@(private = "file")
net_transport_server_admitted_count :: proc(transport: ^Net_Transport) -> int {
	count := 0
	for _, conn in transport.by_peer {
		if conn != nil && conn.is_server && conn.state == .Connected && conn.admitted do count += 1
	}
	return count
}

@(private = "file")
net_connection_handle_admission_hello :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	control: []u8,
) {
	if transport == nil || conn == nil || !conn.is_server || conn.admission_state != .Await_Hello do return
	hello, decoded := net_admission_hello_decode(control)
	if !decoded {
		transport.stats.admission_rejections += 1
	                                    transport.stats.connections_rejected += 1
		_ = net_connection_send_admission_reject(transport, conn, .Malformed_Packet, "malformed admission request")
		net_connection_request_disconnect(transport, conn, .Malformed_Packet, false)
		return
	}
	valid, reason, message := net_admission_validate(&transport.settings.admission, &hello)
	if valid && transport.settings.max_connections > 0 {
		if net_transport_server_admitted_count(transport) >= int(transport.settings.max_connections) {
			valid = false
			reason = .Server_Full
			message = "server full"
		}
	}
	if !valid {
		transport.stats.admission_rejections += 1
		transport.stats.connections_rejected += 1
		_ = net_connection_send_admission_reject(transport, conn, reason, message)
		net_connection_request_disconnect(transport, conn, reason, false)
		return
	}
	conn.admission_state = .Accepted
	conn.admitted = true
	_ = net_connection_send_admission_accept(transport, conn)
	net_emit_connected(transport, conn)
}

@(private = "file")
net_connection_handle_admission_accept :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	control: []u8,
) {
	if transport == nil || conn == nil || conn.is_server || conn.admission_state != .Await_Accept do return
	accept, decoded := net_admission_accept_decode(control)
	if !decoded || accept.protocol_version != transport.settings.admission.protocol_version ||
	   accept.schema_hash != transport.settings.admission.schema_hash {
		conn.admission_reject_reason = .Handshake_Rejected
		net_connection_request_disconnect(transport, conn, .Handshake_Rejected, true)
		return
	}
	conn.admission_state = .Accepted
	conn.admitted = true
	net_emit_connected(transport, conn)
}

@(private = "file")
net_connection_handle_admission_reject :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	control: []u8,
) {
	if transport == nil || conn == nil || conn.is_server || conn.admission_state != .Await_Accept do return
	reject, decoded := net_admission_reject_decode(control)
	reason := Net_Disconnect_Reason.Handshake_Rejected
	if decoded do reason = reject.reason
	conn.admission_reject_reason = reason
	conn.admission_state = .Rejected
	transport.stats.admission_rejections += 1
	transport.stats.connections_rejected += 1
	net_connection_request_disconnect(transport, conn, reason, true)
}

@(private = "file")
net_connection_handle_query_request :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	control: []u8,
	now_ms: u64,
) {
	if transport == nil || conn == nil || !transport.settings.query.enabled do return
	protocol_version, decoded := server_query_decode_request(control)
	if !decoded || protocol_version != NET_QUERY_PROTOCOL_VERSION {
		transport.stats.messages_dropped += 1
		return
	}
	limit := transport.settings.query.rate_limit_per_second
	if limit == 0 do limit = 8
	if conn.query_window_start_ms == 0 || now_ms >= conn.query_window_start_ms + 1000 {
		conn.query_window_start_ms = now_ms
		conn.query_count = 0
	}
	if conn.query_count >= limit {
		transport.stats.queries_rate_limited += 1
		return
	}
	conn.query_count += 1
	if !server_query_encode_response(&transport.scratch_control, transport.query_metadata) {
		transport.stats.messages_dropped += 1
		return
	}
	if net_transport_send_control(transport, conn, .Query_Response, transport.scratch_control[:]) == .None {
		transport.stats.queries_handled += 1
	}
}

@(private = "file")
net_deliver_complete_message :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	channel: Net_Channel,
	payload: []u8,
	owned: bool,
	now_ms: u64,
) {
	if transport == nil || conn == nil do return

	if !net_transport_frames_enabled(transport) {
		if owned {
			net_emit_message(transport, conn, channel, payload)
		} else {
			owned_copy := make([]u8, len(payload), transport.allocator)
			if len(payload) > 0 do copy(owned_copy, payload)
			net_emit_message(transport, conn, channel, owned_copy)
		}
		return
	}

	kind, control, decoded := net_frame_decode(payload)
	if !decoded {
		conn.packets_dropped += 1
		transport.stats.messages_dropped += 1
		if owned && payload != nil do delete(payload, transport.allocator)
		return
	}
	switch kind {
	case .Data:
		if !conn.admitted || conn.admission_state != .Accepted {
			transport.stats.messages_dropped += 1
		} else {
			copy_payload := make([]u8, len(control), transport.allocator)
			if len(control) > 0 do copy(copy_payload, control)
			net_emit_message(transport, conn, channel, copy_payload)
		}
	case .Admission_Hello:
		net_connection_handle_admission_hello(transport, conn, control)
	case .Admission_Accept:
		net_connection_handle_admission_accept(transport, conn, control)
	case .Admission_Reject:
		net_connection_handle_admission_reject(transport, conn, control)
	case .Query_Request:
		net_connection_handle_query_request(transport, conn, control, now_ms)
	case .Query_Response:
		if transport.settings.query.enabled {
			net_emit_query_response(transport, conn, control)
		}
	}
	if owned && payload != nil do delete(payload, transport.allocator)
}

// ============================================================================
// Raw event processing
// ============================================================================

@(private = "file")
net_transport_process_raw_event :: proc(
	transport: ^Net_Transport,
	event: ^Raw_Event,
	now_ms: u64,
) {
	if transport == nil || event == nil do return
	switch event.kind {
	case .Peer_Opened:
		if transport.native {
			conn, exists := transport.by_peer[event.peer]
			if !exists || conn == nil {
				if transport.settings.role != .Server do return
				conn = net_connection_create(transport, event.peer, true, .Await_Open)
				if conn == nil do return
				conn.created_ms = now_ms
				conn.handshake_start_ms = now_ms
				conn.last_recv_ms = now_ms
				conn.last_send_ms = now_ms
				conn.id = net_allocate_connection_id(transport)
				transport.connections[conn.id] = conn
			}
			net_connection_mark_connected(transport, conn, now_ms)
			return
		}
		if transport.settings.role == .Server {
			if _, exists := transport.by_peer[event.peer]; exists do return
			conn := net_connection_create(transport, event.peer, true, .Await_Hello)
			if conn == nil do return
			conn.created_ms = now_ms
			conn.handshake_start_ms = now_ms
			conn.last_recv_ms = now_ms
			conn.last_send_ms = now_ms
			conn.last_hello_ms = now_ms
		} else {
			conn, exists := transport.by_peer[event.peer]
			if !exists || conn == nil do return
			if conn.state != .Await_Open do return
			net_start_client_handshake(transport, conn, now_ms)
		}
	case .Peer_Closed:
		conn, exists := transport.by_peer[event.peer]
		if !exists || conn == nil do return
		reason := Net_Disconnect_Reason.Remote_Close
		if event.reason != .None do reason = event.reason
		if conn.admission_reject_reason != .None do reason = conn.admission_reject_reason
		emit := conn.connected_emitted
		if !conn.was_connected && !conn.is_server {
			reason = .Connect_Failed
			emit = true
		}
		if !conn.is_server do emit = true
		net_disconnect_connection(transport, conn, reason, emit)
	case .Datagram:
		conn, exists := transport.by_peer[event.peer]
		if !exists || conn == nil do return
		net_transport_process_datagram(transport, conn, event.data, now_ms)
	case .Message:
		conn, exists := transport.by_peer[event.peer]
		if !exists || conn == nil do return
		conn.last_recv_ms = now_ms
		conn.packets_received += 1
		net_deliver_complete_message(transport, conn, event.channel, event.data, false, now_ms)
	}
}

// ============================================================================
// Handshake
// ============================================================================

@(private = "file")
net_start_client_handshake :: proc(transport: ^Net_Transport, conn: ^Net_Connection, now_ms: u64) {
	conn.state = .Await_Accept
	conn.handshake_start_ms = now_ms
	conn.last_recv_ms = now_ms
	conn.last_hello_ms = now_ms
	conn.hello_attempts = 1
	crypto.rand_bytes(conn.client_nonce[:])
	if !net_generate_handshake_keypair(&conn.local_priv, &conn.local_pub) {
		net_disconnect_connection(transport, conn, .Encryption_Failed, true)
		return
	}
	_ = net_send_hello(transport, conn)
}

@(private = "file")
net_send_hello :: proc(transport: ^Net_Transport, conn: ^Net_Connection) -> bool {
	payload_size := NET_PACKET_HEADER_SIZE + NET_HANDSHAKE_NONCE_SIZE + NET_PUBLIC_KEY_SIZE
	resize(&transport.scratch_wire, payload_size)
	wire := transport.scratch_wire[:]
	net_write_header(wire, .Hello)
	offset := NET_PACKET_HEADER_SIZE
	copy(wire[offset:offset + NET_HANDSHAKE_NONCE_SIZE], conn.client_nonce[:])
	offset += NET_HANDSHAKE_NONCE_SIZE
	copy(wire[offset:offset + NET_PUBLIC_KEY_SIZE], conn.local_pub[:])
	if !transport.backend.send(transport.backend.impl, conn.raw_peer, .Reliable_Ordered, wire) {
		return false
	}
	conn.packets_sent += 1
	conn.last_send_ms = transport.now_ms
	return true
}

@(private = "file")
net_send_accept :: proc(transport: ^Net_Transport, conn: ^Net_Connection) -> bool {
	payload_size := NET_PACKET_HEADER_SIZE + 4 +
		NET_HANDSHAKE_NONCE_SIZE + NET_PUBLIC_KEY_SIZE + NET_ACCEPT_TAG_SIZE
	resize(&transport.scratch_wire, payload_size)
	wire := transport.scratch_wire[:]
	net_write_header(wire, .Accept)
	offset := NET_PACKET_HEADER_SIZE
	net_put_u32(wire, offset, u32(conn.id))
	offset += 4
	copy(wire[offset:offset + NET_HANDSHAKE_NONCE_SIZE], conn.server_nonce[:])
	offset += NET_HANDSHAKE_NONCE_SIZE
	copy(wire[offset:offset + NET_PUBLIC_KEY_SIZE], conn.local_pub[:])
	offset += NET_PUBLIC_KEY_SIZE
	copy(wire[offset:offset + NET_ACCEPT_TAG_SIZE], conn.accept_tag[:])
	if !transport.backend.send(transport.backend.impl, conn.raw_peer, .Reliable_Ordered, wire) {
		return false
	}
	conn.packets_sent += 1
	conn.last_send_ms = transport.now_ms
	return true
}

@(private = "file")
net_send_reject :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	reason: Net_Disconnect_Reason,
) {
	resize(&transport.scratch_wire, NET_PACKET_HEADER_SIZE + 1)
	wire := transport.scratch_wire[:]
	net_write_header(wire, .Reject)
	wire[NET_PACKET_HEADER_SIZE] = u8(reason)
	_ = transport.backend.send(transport.backend.impl, conn.raw_peer, .Reliable_Ordered, wire)
	conn.packets_sent += 1
}

@(private = "file")
net_server_connection_count :: proc(transport: ^Net_Transport) -> int {
	count := 0
	for _, conn in transport.by_peer {
		// Only count connections that were admitted (Accept sent) so pending
		// Hello peers do not consume slots before they are accepted.
		if conn.is_server && conn.state >= .Await_Confirm && conn.state != .Dead do count += 1
	}
	return count
}

@(private = "file")
net_process_hello :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	data: []u8,
	now_ms: u64,
) {
	if !conn.is_server do return
	if len(data) < NET_PACKET_HEADER_SIZE + NET_HANDSHAKE_NONCE_SIZE + NET_PUBLIC_KEY_SIZE do return
	if conn.state >= .Await_Confirm && conn.key_ready {
		// Client did not receive Accept; resend it rather than re-keying.
		_ = net_send_accept(transport, conn)
		return
	}
	if conn.state != .Await_Hello do return

	max_connections := transport.settings.max_connections
	if max_connections > 0 && net_server_connection_count(transport) >= int(max_connections) {
		net_send_reject(transport, conn, .Too_Many_Connections)
		net_disconnect_connection(transport, conn, .Too_Many_Connections, false)
		return
	}

	offset := NET_PACKET_HEADER_SIZE
	copy(conn.client_nonce[:], data[offset:offset + NET_HANDSHAKE_NONCE_SIZE])
	offset += NET_HANDSHAKE_NONCE_SIZE
	client_pub := data[offset:offset + NET_PUBLIC_KEY_SIZE]

	crypto.rand_bytes(conn.server_nonce[:])
	if !net_generate_handshake_keypair(&conn.local_priv, &conn.local_pub) {
		net_send_reject(transport, conn, .Encryption_Failed)
		net_disconnect_connection(transport, conn, .Encryption_Failed, false)
		return
	}
	key, agreed := net_agree_session_key(
		&conn.local_priv, client_pub, conn.client_nonce[:], conn.server_nonce[:], transport.psk,
	)
	if !agreed {
		net_send_reject(transport, conn, .Encryption_Failed)
		net_disconnect_connection(transport, conn, .Encryption_Failed, false)
		return
	}
	conn.session_key = key
	conn.accept_tag = net_accept_tag(key)
	chacha20poly1305.init_xchacha(&conn.aead, conn.session_key[:])
	conn.key_ready = true
	conn.id = net_allocate_connection_id(transport)
	transport.connections[conn.id] = conn
	conn.state = .Await_Confirm
	conn.handshake_start_ms = now_ms
	conn.last_recv_ms = now_ms
	if !net_send_accept(transport, conn) {
		net_disconnect_connection(transport, conn, .Handshake_Timeout, false)
	}
}

@(private = "file")
net_process_accept :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	data: []u8,
	now_ms: u64,
) {
	if conn.is_server do return
	expected := NET_PACKET_HEADER_SIZE + 4 +
		NET_HANDSHAKE_NONCE_SIZE + NET_PUBLIC_KEY_SIZE + NET_ACCEPT_TAG_SIZE
	if len(data) < expected do return
	if conn.state != .Await_Accept do return

	offset := NET_PACKET_HEADER_SIZE
	server_id := Net_Connection_ID(net_get_u32(data, offset))
	offset += 4
	copy(conn.server_nonce[:], data[offset:offset + NET_HANDSHAKE_NONCE_SIZE])
	offset += NET_HANDSHAKE_NONCE_SIZE
	server_pub := data[offset:offset + NET_PUBLIC_KEY_SIZE]
	offset += NET_PUBLIC_KEY_SIZE
	received_tag := data[offset:offset + NET_ACCEPT_TAG_SIZE]

	key, agreed := net_agree_session_key(
		&conn.local_priv, server_pub, conn.client_nonce[:], conn.server_nonce[:], transport.psk,
	)
	if !agreed {
		net_disconnect_connection(transport, conn, .Handshake_Rejected, true)
		return
	}
	computed_tag := net_accept_tag(key)
	if crypto.compare_constant_time(received_tag, computed_tag[:]) != 1 || server_id == NET_CONNECTION_INVALID {
		net_disconnect_connection(transport, conn, .Handshake_Rejected, true)
		return
	}
	conn.session_key = key
	conn.accept_tag = computed_tag
	chacha20poly1305.init_xchacha(&conn.aead, conn.session_key[:])
	conn.key_ready = true
	conn.replay_seen_max = 0
	conn.replay_window = 0

	if conn.id != server_id {
		if current, exists := transport.connections[conn.id]; exists && current == conn {
			delete_key(&transport.connections, conn.id)
		}
		conn.id = server_id
		transport.connections[conn.id] = conn
	}
	conn.state = .Connected
	conn.handshake_start_ms = now_ms
	conn.last_recv_ms = now_ms
	_ = net_send_confirm(transport, conn, now_ms)
	net_connection_mark_connected(transport, conn, now_ms)
}

@(private = "file")
net_process_reject :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	data: []u8,
) {
	if conn.is_server do return
	if len(data) < NET_PACKET_HEADER_SIZE + 1 do return
	reason := Net_Disconnect_Reason(data[NET_PACKET_HEADER_SIZE])
	if reason == .None do reason = .Handshake_Rejected
	net_disconnect_connection(transport, conn, reason, true)
}

// ============================================================================
// Encrypted packet send / receive
// ============================================================================

@(private = "file")
net_send_inner :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	plaintext: []u8,
	now_ms: u64,
) -> bool {
	if !conn.key_ready do return false
	seq := conn.next_send_seq
	conn.next_send_seq += 1
	if !net_seal_packet(&conn.aead, &transport.scratch_wire, seq, plaintext, transport.allocator) {
		return false
	}
	if !transport.backend.send(transport.backend.impl, conn.raw_peer, .Reliable_Ordered, transport.scratch_wire[:]) {
		return false
	}
	conn.packets_sent += 1
	conn.last_send_ms = now_ms
	return true
}

@(private = "file")
net_send_confirm :: proc(transport: ^Net_Transport, conn: ^Net_Connection, now_ms: u64) -> bool {
	clear(&transport.scratch_plaintext)
	append(&transport.scratch_plaintext, u8(Net_Inner_Kind.Confirm))
	return net_send_inner(transport, conn, transport.scratch_plaintext[:], now_ms)
}

@(private = "file")
net_send_ack :: proc(transport: ^Net_Transport, conn: ^Net_Connection, now_ms: u64) -> bool {
	clear(&transport.scratch_plaintext)
	append(&transport.scratch_plaintext, u8(Net_Inner_Kind.Ack))
	base := conn.reliable_next_recv
	bits: u32
	for seq in conn.reliable_ready {
		if seq >= base && seq - base < 32 {
			bits |= u32(1) << u32(seq - base)
		}
	}
	start := len(transport.scratch_plaintext)
	resize(&transport.scratch_plaintext, start + 8)
	net_put_u32(transport.scratch_plaintext[:], start, base)
	net_put_u32(transport.scratch_plaintext[:], start + 4, bits)
	return net_send_inner(transport, conn, transport.scratch_plaintext[:], now_ms)
}

@(private = "file")
net_fragment_capacity :: #force_inline proc(transport: ^Net_Transport) -> int {
	return int(transport.settings.mtu) - NET_ENCRYPTED_HEADER_SIZE - NET_AEAD_TAG_SIZE - NET_FRAGMENT_HEADER_SIZE
}

@(private = "file")
net_send_fragments :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	channel: Net_Channel,
	seq: u32,
	payload: []u8,
	now_ms: u64,
) -> bool {
	capacity := net_fragment_capacity(transport)
	if capacity <= 0 do return false
	frag_count := 1
	if len(payload) > 0 {
		frag_count = (len(payload) + capacity - 1) / capacity
	}
	if frag_count > 65535 do return false

	for index in 0 ..< frag_count {
		start := index * capacity
		end := min(start + capacity, len(payload))
		fragment: []u8
		if start < len(payload) do fragment = payload[start:end]
		clear(&transport.scratch_plaintext)
		resize(&transport.scratch_plaintext, NET_FRAGMENT_HEADER_SIZE + len(fragment))
		inner := transport.scratch_plaintext[:]
		inner[0] = u8(Net_Inner_Kind.Data_Record)
		inner[1] = u8(channel)
		net_put_u32(inner, 2, seq)
		net_put_u16(inner, 6, u16(index))
		net_put_u16(inner, 8, u16(frag_count))
		net_put_u32(inner, 10, u32(start))
		net_put_u32(inner, 14, u32(len(payload)))
		if len(fragment) > 0 {
			copy(inner[NET_FRAGMENT_HEADER_SIZE:], fragment)
		}
		if !net_send_inner(transport, conn, inner, now_ms) {
			return false
		}
	}
	return true
}

@(private = "file")
net_replay_allows :: proc(seen_max, window: u64, seq: u64) -> bool {
	if seq == 0 do return false
	if seq > seen_max do return true
	diff := seen_max - seq
	if diff >= 64 do return false
	return (window & (u64(1) << diff)) == 0
}

@(private = "file")
net_replay_commit :: proc(seen_max: ^u64, window: ^u64, seq: u64) {
	if seq > seen_max^ {
		diff := seq - seen_max^
		if diff >= 64 {
			window^ = 1
		} else {
			window^ = (window^ << diff) | 1
		}
		seen_max^ = seq
	} else {
		diff := seen_max^ - seq
		if diff < 64 do window^ |= u64(1) << diff
	}
}

@(private = "file")
net_transport_process_datagram :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	data: []u8,
	now_ms: u64,
) {
	if conn == nil do return
	packet_type, ok := net_parse_header(data)
	if !ok {
		conn.packets_dropped += 1
		return
	}
	switch packet_type {
	case .Hello:
		net_process_hello(transport, conn, data, now_ms)
	case .Accept:
		net_process_accept(transport, conn, data, now_ms)
	case .Reject:
		net_process_reject(transport, conn, data)
	case .Data:
		if !conn.key_ready do return
		if conn.state != .Connected && !(conn.is_server && conn.state == .Await_Confirm) do return
		if len(data) < NET_ENCRYPTED_HEADER_SIZE + NET_AEAD_TAG_SIZE do return
		seq := net_get_u64(data, NET_PACKET_HEADER_SIZE)
		if !net_replay_allows(conn.replay_seen_max, conn.replay_window, seq) do return
		if !net_open_packet(&conn.aead, data, &transport.scratch_receive) {
			conn.packets_dropped += 1
			return
		}
		net_replay_commit(&conn.replay_seen_max, &conn.replay_window, seq)
		conn.packets_received += 1
		conn.last_recv_ms = now_ms
		if !net_process_inner(transport, conn, transport.scratch_receive[:], now_ms) {
			conn.packets_dropped += 1
		}
	}
}

@(private = "file")
net_process_inner :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	plaintext: []u8,
	now_ms: u64,
) -> bool {
	if len(plaintext) < 1 do return false
	kind := Net_Inner_Kind(plaintext[0])
	switch kind {
	case .Confirm:
		if conn.is_server && conn.state == .Await_Confirm {
			net_connection_mark_connected(transport, conn, now_ms)
		}
		return true
	case .Ack:
		if len(plaintext) < 1 + 8 do return false
		ack_base := net_get_u32(plaintext, 1)
		ack_bits := net_get_u32(plaintext, 5)
		net_process_ack(conn, ack_base, ack_bits, transport.allocator)
		if conn.is_server && conn.state == .Await_Confirm {
			net_connection_mark_connected(transport, conn, now_ms)
		}
		return true
	case .Data_Record:
		if len(plaintext) < NET_FRAGMENT_HEADER_SIZE do return false
		if conn.is_server && conn.state == .Await_Confirm {
			net_connection_mark_connected(transport, conn, now_ms)
		}
		return net_process_data_fragment(transport, conn, plaintext, now_ms)
	}
	return false
}

@(private = "file")
net_process_ack :: proc(conn: ^Net_Connection, ack_base: u32, ack_bits: u32, allocator: runtime.Allocator) {
	write := 0
	for index in 0 ..< len(conn.reliable_out) {
		record := conn.reliable_out[index]
		acked := record.seq < ack_base
		if !acked && record.seq >= ack_base && record.seq - ack_base < 32 {
			if (ack_bits & (u32(1) << u32(record.seq - ack_base))) != 0 do acked = true
		}
		if acked {
			delete(record.payload, allocator)
			continue
		}
		conn.reliable_out[write] = record
		write += 1
	}
	resize(&conn.reliable_out, write)
}

@(private = "file")
net_connection_reliable_delivered :: proc(conn: ^Net_Connection, seq: u32) -> bool {
	if seq < conn.reliable_next_recv do return true
	_, ready := conn.reliable_ready[seq]
	return ready
}

@(private = "file")
net_process_data_fragment :: proc(
	transport: ^Net_Transport,
	conn: ^Net_Connection,
	plaintext: []u8,
	now_ms: u64,
) -> bool {
	channel_num := plaintext[1]
	if channel_num >= u8(NET_CHANNEL_COUNT) do return false
	channel := Net_Channel(channel_num)
	seq := net_get_u32(plaintext, 2)
	frag_index := int(net_get_u16(plaintext, 6))
	frag_count := int(net_get_u16(plaintext, 8))
	frag_offset := int(net_get_u32(plaintext, 10))
	total_size := int(net_get_u32(plaintext, 14))
	if frag_count <= 0 || frag_index < 0 || frag_index >= frag_count do return false
	if total_size < 0 || total_size > int(transport.settings.max_message_size) do return false
	payload := plaintext[NET_FRAGMENT_HEADER_SIZE:]
	if frag_offset < 0 || frag_offset + len(payload) > total_size do return false

	if channel == .Reliable_Ordered && net_connection_reliable_delivered(conn, seq) {
		_ = net_send_ack(transport, conn, now_ms)
		return true
	}
	if channel == .Unreliable_Sequenced && seq <= conn.channel_last_seq[int(channel)] {
		return true
	}

	key := Reassembly_Key{channel = channel, seq = seq}
	state, exists := conn.reassembly[key]
	if !exists {
		state = new(Reassembly_State, transport.allocator)
		state^ = Reassembly_State {
			frag_count      = u16(frag_count),
			total_size      = u32(total_size),
			received        = make([]bool, frag_count, transport.allocator),
			buffer          = make([dynamic]u8, 0, total_size, transport.allocator),
			last_touch_ms   = now_ms,
		}
		resize(&state.buffer, total_size)
		conn.reassembly[key] = state
	} else {
		if int(state.frag_count) != frag_count || int(state.total_size) != total_size {
			return false
		}
	}
	state.last_touch_ms = now_ms
	if !state.received[frag_index] {
		state.received[frag_index] = true
		state.received_count += 1
		if len(payload) > 0 {
			copy(state.buffer[frag_offset:frag_offset + len(payload)], payload)
		}
	}
	if state.received_count < state.frag_count do return true

	// Complete message: transfer the reassembled buffer to a caller-owned slice.
	delete_key(&conn.reassembly, key)
	complete := make([]u8, int(state.total_size), transport.allocator)
	if len(state.buffer) > 0 do copy(complete, state.buffer[:])
	net_reassembly_destroy(transport, state)

	switch channel {
	case .Reliable_Ordered:
		if seq < conn.reliable_next_recv {
			delete(complete, transport.allocator)
			_ = net_send_ack(transport, conn, now_ms)
			return true
		}
		if _, ready := conn.reliable_ready[seq]; !ready {
			conn.reliable_ready[seq] = complete
		} else {
			delete(complete, transport.allocator)
		}
		for {
			ready_payload, has_next := conn.reliable_ready[conn.reliable_next_recv]
			if !has_next do break
			delete_key(&conn.reliable_ready, conn.reliable_next_recv)
			net_deliver_complete_message(transport, conn, .Reliable_Ordered, ready_payload, true, now_ms)
			conn.reliable_next_recv += 1
		}
		_ = net_send_ack(transport, conn, now_ms)
	case .Unreliable_Sequenced:
		if seq <= conn.channel_last_seq[int(channel)] {
			delete(complete, transport.allocator)
			return true
		}
		conn.channel_last_seq[int(channel)] = seq
		net_deliver_complete_message(transport, conn, channel, complete, true, now_ms)
	case .Unreliable_Unsequenced:
		net_deliver_complete_message(transport, conn, channel, complete, true, now_ms)
	}
	return true
}
