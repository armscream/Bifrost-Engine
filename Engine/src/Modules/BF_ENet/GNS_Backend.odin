// BF_ENet/GNS_Backend.odin
//
// GameNetworkingSockets native message backend. GNS owns connection
// lifecycle, reliability/ordering, encryption/authentication and optional
// P2P/relay; BF_ENet maps its channel semantics onto GNS send flags and adds
// a tiny channel/sequenced envelope plus application-level admission/query
// frames above it. All GNS access goes through the process-owned GNS_Runtime.

package BF_ENet

import "base:runtime"
import "core:c/libc"
import "core:fmt"

GNS_MAX_PENDING_STATUS :: 128
GNS_POLL_MESSAGE_BATCH :: 32
GNS_DEFAULT_QUEUE_MESSAGES :: 1024
GNS_DEFAULT_QUEUE_BYTES :: 4 * 1024 * 1024

GNS_Status_Record :: struct {
	conn:          HSteamNetConnection,
	state:         EConnectionState,
	old_state:     EConnectionState,
	listen_socket: HSteamListenSocket,
	end_reason:    i32,
	addr:          IPAddr,
	debug:         [k_cchSteamNetworkingMaxConnectionCloseReason]u8,
	debug_len:     int,
}

GNS_Pending_Send :: struct {
	channel: Net_Channel,
	data:    [dynamic]u8,
}

GNS_Connection_State :: struct {
	conn:                         HSteamNetConnection,
	addr:                         IPAddr,
	remote_text:                  [64]u8,
	remote_text_len:              int,
	user_data:                    i64,
	next_unreliable_seq:          [NET_CHANNEL_COUNT]u32,
	last_unreliable_recv_seq:     [NET_CHANNEL_COUNT]u32,
	has_recv_seq:                 [NET_CHANNEL_COUNT]bool,
	queued_messages:              [dynamic]GNS_Pending_Send,
	send_head:                    int,
	queued_bytes:                 int,
	closed:                       bool,
}

GNS_Queued_Event :: struct {
	kind:   Raw_Event_Kind,
	peer:   Raw_Peer,
	reason: Net_Disconnect_Reason,
}

GNS_Queued_Message :: struct {
	peer:   Raw_Peer,
	channel: Net_Channel,
	offset: int,
	length: int,
}

GNS_Backend_State :: struct {
	allocator:            runtime.Allocator,
	runtime:              ^GNS_Runtime,
	settings:             Net_Transport_Settings,
	poll_group:           HSteamNetPollGroup,
	listen_socket:        HSteamListenSocket,
	is_server:            bool,
	connections:          map[HSteamNetConnection]^GNS_Connection_State,

	status_records:       [GNS_MAX_PENDING_STATUS]GNS_Status_Record,
	status_head:          int,
	status_count:         int,
	status_dropped:       u64,

	events:               [dynamic]GNS_Queued_Event,
	event_head:           int,
	deferred_closes:      [dynamic]GNS_Queued_Event,
	deferred_head:        int,

	messages:             [dynamic]GNS_Queued_Message,
	message_head:         int,
	recv_arena:           [dynamic]u8,
	scratch_send:         [dynamic]u8,

	last_error:           Net_Error,
	last_error_message:   [GNS_ERROR_MESSAGE_CAP]u8,
}

@(private = "file")
gns_backend_set_error :: proc(state: ^GNS_Backend_State, err: Net_Error, message: string) {
	if state == nil do return
	state.last_error = err
	state.last_error_message = {}
	if len(message) > 0 {
		length := min(len(message), len(state.last_error_message) - 1)
		copy(state.last_error_message[:length], transmute([]u8)message[:length])
	}
}

@(private = "file")
gns_backend_copy_ip_text :: proc(state: ^GNS_Backend_State, addr: ^IPAddr, out: ^GNS_Connection_State) {
	if state == nil || out == nil do return
	out.remote_text = {}
	out.remote_text_len = 0
	api := &state.runtime.api
	if api.IPAddr_ToString == nil || addr == nil do return
	buffer: [64]libc.char
	api.IPAddr_ToString(addr, &buffer[0], len(buffer))
	text := string(cstring(&buffer[0]))
	length := min(len(text), len(out.remote_text))
	if length > 0 do copy(out.remote_text[:length], transmute([]u8)text[:length])
	out.remote_text_len = length
}

@(private = "file")
gns_backend_create_connection_state :: proc(
	state: ^GNS_Backend_State,
	conn: HSteamNetConnection,
	addr: ^IPAddr,
) -> ^GNS_Connection_State {
	if state == nil || conn == k_HSteamNetConnection_Invalid do return nil
	cs := new(GNS_Connection_State, state.allocator)
	cs^ = GNS_Connection_State{
		conn         = conn,
		queued_messages = make([dynamic]GNS_Pending_Send, 0, 4, state.allocator),
	}
	if addr != nil do cs.addr = addr^
	gns_backend_copy_ip_text(state, addr, cs)
	state.connections[conn] = cs
	gns_backend_apply_connection_config(state, cs)
	return cs
}

@(private = "file")
gns_backend_destroy_connection_state :: proc(
	state: ^GNS_Backend_State,
	cs: ^GNS_Connection_State,
) {
	if state == nil || cs == nil do return
	if current, found := state.connections[cs.conn]; found && current == cs {
		delete_key(&state.connections, cs.conn)
	}
	for &pending in cs.queued_messages {
		delete(pending.data)
	}
	delete(cs.queued_messages)
	free(cs, state.allocator)
}

@(private = "file")
gns_backend_udp_flags :: proc(channel: Net_Channel) -> i32 {
	switch channel {
	case .Reliable_Ordered:
		return i32(k_nSteamNetworkingSend_Reliable)
	case .Unreliable_Sequenced, .Unreliable_Unsequenced:
		return i32(k_nSteamNetworkingSend_UnreliableNoDelay)
	}
	return i32(k_nSteamNetworkingSend_UnreliableNoDelay)
}

@(private = "file")
gns_backend_apply_global_config :: proc(state: ^GNS_Backend_State) {
	if state == nil || state.runtime == nil do return
	runtime := state.runtime
	api := &runtime.api
	settings := &state.settings

	// GNS owns encryption/authentication in the production path.
	_ = api.Utils_SetGlobalConfigValueInt32(
		runtime.utils,
		.Unencrypted,
		settings.gns_allow_unencrypted ? 1 : 0,
	)
	mpu := max(int(settings.mtu), 1200)
	_ = api.Utils_SetGlobalConfigValueInt32(runtime.utils, .MTU_PacketSize, i32(mpu))
	_ = api.Utils_SetGlobalConfigValueInt32(
		runtime.utils,
		.TimeoutInitial,
		i32(max(settings.handshake_timeout_ms, 1000)),
	)
	_ = api.Utils_SetGlobalConfigValueInt32(
		runtime.utils,
		.TimeoutConnected,
		i32(max(settings.connection_timeout_ms, 1000)),
	)

	sim := &settings.simulation
	if api.Utils_SetGlobalConfigValueFloat != nil {
		loss := clamp(sim.loss, 0, 1) * 100
		reorder := clamp(sim.reorder, 0, 1) * 100
		duplicate := clamp(sim.duplicate, 0, 1) * 100
		_ = api.Utils_SetGlobalConfigValueFloat(runtime.utils, .FakePacketLoss_Send, loss)
		_ = api.Utils_SetGlobalConfigValueFloat(runtime.utils, .FakePacketLoss_Recv, loss)
		_ = api.Utils_SetGlobalConfigValueFloat(runtime.utils, .FakePacketReorder_Send, reorder)
		_ = api.Utils_SetGlobalConfigValueFloat(runtime.utils, .FakePacketReorder_Recv, reorder)
		_ = api.Utils_SetGlobalConfigValueFloat(runtime.utils, .FakePacketDup_Send, duplicate)
		_ = api.Utils_SetGlobalConfigValueFloat(runtime.utils, .FakePacketDup_Recv, duplicate)
	}
	lag := i32(sim.lag_ms)
	_ = api.Utils_SetGlobalConfigValueInt32(runtime.utils, .FakePacketLag_Send, lag)
	_ = api.Utils_SetGlobalConfigValueInt32(runtime.utils, .FakePacketLag_Recv, lag)
}

@(private = "file")
gns_backend_apply_connection_config :: proc(state: ^GNS_Backend_State, cs: ^GNS_Connection_State) {
	if state == nil || cs == nil || state.runtime == nil do return
	api := &state.runtime.api
	if api.Utils_SetConnectionConfigValueInt32 == nil && api.Utils_SetConnectionConfigValueFloat == nil {
		return
	}
	sim := &state.settings.simulation
	// Per-connection fake-packet settings keep multiple transports in one
	// process from stepping on each other's simulated faults where supported.
	if api.Utils_SetConnectionConfigValueFloat != nil {
		loss := clamp(sim.loss, 0, 1) * 100
		reorder := clamp(sim.reorder, 0, 1) * 100
		duplicate := clamp(sim.duplicate, 0, 1) * 100
		_ = api.Utils_SetConnectionConfigValueFloat(state.runtime.utils, cs.conn, .FakePacketLoss_Send, loss)
		_ = api.Utils_SetConnectionConfigValueFloat(state.runtime.utils, cs.conn, .FakePacketLoss_Recv, loss)
		_ = api.Utils_SetConnectionConfigValueFloat(state.runtime.utils, cs.conn, .FakePacketReorder_Send, reorder)
		_ = api.Utils_SetConnectionConfigValueFloat(state.runtime.utils, cs.conn, .FakePacketReorder_Recv, reorder)
		_ = api.Utils_SetConnectionConfigValueFloat(state.runtime.utils, cs.conn, .FakePacketDup_Send, duplicate)
		_ = api.Utils_SetConnectionConfigValueFloat(state.runtime.utils, cs.conn, .FakePacketDup_Recv, duplicate)
	}
	if api.Utils_SetConnectionConfigValueInt32 != nil {
		lag := i32(sim.lag_ms)
		_ = api.Utils_SetConnectionConfigValueInt32(state.runtime.utils, cs.conn, .FakePacketLag_Send, lag)
		_ = api.Utils_SetConnectionConfigValueInt32(state.runtime.utils, cs.conn, .FakePacketLag_Recv, lag)
	}
}

// gns_backend_push_status is called from the process-owned GNS runtime
// callback; it only touches fixed storage.
gns_backend_push_status :: proc(owner: ^GNS_Backend_State, info: ^SteamNetConnectionStatusChangedCallback_t) {
	if owner == nil || info == nil do return
	if owner.status_count >= GNS_MAX_PENDING_STATUS {
		owner.status_dropped += 1
		return
	}
	index := (owner.status_head + owner.status_count) % GNS_MAX_PENDING_STATUS
	record := &owner.status_records[index]
	record^ = {
		conn          = info.m_hConn,
		state         = info.m_info.m_eState,
		old_state     = info.m_eOldState,
		listen_socket = info.m_info.m_hListenSocket,
		end_reason    = i32(info.m_info.m_eEndReason),
		addr          = info.m_info.m_addrRemote,
	}
	for i in 0 ..< len(info.m_info.m_szEndDebug) {
		ch := u8(info.m_info.m_szEndDebug[i])
		if ch == 0 do break
		record.debug[record.debug_len] = ch
		record.debug_len += 1
	}
	owner.status_count += 1
}

@(private = "file")
gns_backend_pop_status :: proc(state: ^GNS_Backend_State) -> (record: GNS_Status_Record, ok: bool) {
	if state == nil || state.status_count <= 0 do return {}, false
	record = state.status_records[state.status_head]
	state.status_head = (state.status_head + 1) % GNS_MAX_PENDING_STATUS
	state.status_count -= 1
	return record, true
}

@(private = "file")
gns_backend_reset_if_drained :: proc(state: ^GNS_Backend_State) {
	if state == nil do return
	if state.event_head >= len(state.events) {
		clear(&state.events)
		state.event_head = 0
	}
	if state.deferred_head >= len(state.deferred_closes) {
		clear(&state.deferred_closes)
		state.deferred_head = 0
	}
	if state.message_head >= len(state.messages) {
		clear(&state.messages)
		state.message_head = 0
		clear(&state.recv_arena)
	}
}

@(private = "file")
gns_backend_process_statuses :: proc(state: ^GNS_Backend_State) {
	if state == nil do return
	for {
		record, ok := gns_backend_pop_status(state)
		if !ok do break
		peer := Raw_Peer(u32(record.conn))
		switch record.state {
		case .k_ESteamNetworkingConnectionState_Connected:
			if record.old_state != .k_ESteamNetworkingConnectionState_Connected {
				if _, exists := state.connections[record.conn]; !exists {
					_ = gns_backend_create_connection_state(state, record.conn, &record.addr)
				}
				append(&state.events, GNS_Queued_Event{kind = .Peer_Opened, peer = peer})
			}
		case .k_ESteamNetworkingConnectionState_ClosedByPeer,
		     .k_ESteamNetworkingConnectionState_ProblemDetectedLocally:
			if cs, exists := state.connections[record.conn]; exists && !cs.closed {
				cs.closed = true
				reason: Net_Disconnect_Reason = .Remote_Close
				if record.state == .k_ESteamNetworkingConnectionState_ProblemDetectedLocally {
					reason = .Timeout
				}
				append(&state.deferred_closes, GNS_Queued_Event{
					kind   = .Peer_Closed,
					peer   = peer,
					reason = reason,
				})
			}
		case .k_ESteamNetworkingConnectionState_Connecting,
		     .k_ESteamNetworkingConnectionState_FindingRoute,
		     .k_ESteamNetworkingConnectionState_None,
		     .k_ESteamNetworkingConnectionState_FinWait,
		     .k_ESteamNetworkingConnectionState_Linger,
		     .k_ESteamNetworkingConnectionState_Dead,
		     .k_ESteamNetworkingConnectionState__Force32Bit:
		}
	}
}

@(private = "file")
gns_backend_receive_batch :: proc(state: ^GNS_Backend_State) {
	if state == nil || state.poll_group == k_HSteamNetPollGroup_Invalid do return
	runtime := state.runtime
	api := &runtime.api
	messages: [GNS_POLL_MESSAGE_BATCH]^Message
	count := api.ReceiveMessagesOnPollGroup(
		runtime.sockets,
		state.poll_group,
		raw_data(messages[:]),
		len(messages),
	)
	if count <= 0 do return
	if count > len(messages) do count = len(messages)
	for i in 0 ..< count {
		msg := messages[i]
		if msg == nil do continue
		conn := msg.m_conn
		cs, has_cs := state.connections[conn]
		if !has_cs || cs == nil || cs.closed {
			api.Message_Release(msg)
			continue
		}
		size := int(msg.m_cbSize)
		if size <= 0 || msg.m_pData == nil {
			api.Message_Release(msg)
			continue
		}
		src := (cast([^]u8)msg.m_pData)[:size]
		if len(src) < 1 {
			api.Message_Release(msg)
			continue
		}
		channel_raw := src[0]
		if channel_raw >= u8(NET_CHANNEL_COUNT) {
			api.Message_Release(msg)
			continue
		}
		channel := Net_Channel(channel_raw)
		offset := 1
		if channel == .Unreliable_Sequenced {
			if len(src) < 5 {
				api.Message_Release(msg)
				continue
			}
			seq := net_get_u32(src, 1)
			offset = 5
			if cs.has_recv_seq[channel] && seq <= cs.last_unreliable_recv_seq[channel] {
				api.Message_Release(msg)
				continue
			}
			cs.has_recv_seq[channel] = true
			cs.last_unreliable_recv_seq[channel] = seq
		}
		payload := src[offset:]
		arena_offset := len(state.recv_arena)
		if len(payload) > 0 {
			resize(&state.recv_arena, arena_offset + len(payload))
			copy(state.recv_arena[arena_offset:], payload)
		}
		append(&state.messages, GNS_Queued_Message{
			peer    = Raw_Peer(u32(conn)),
			channel = channel,
			offset  = arena_offset,
			length  = len(payload),
		})
		api.Message_Release(msg)
	}
}

@(private = "file")
gns_backend_try_send_raw :: proc(
	state: ^GNS_Backend_State,
	conn: HSteamNetConnection,
	flags: i32,
	data: []u8,
) -> EResult {
	if state == nil || state.runtime == nil do return .k_EResultFail
	address: rawptr
	if len(data) > 0 do address = raw_data(data)
	return state.runtime.api.SendMessageToConnection(
		state.runtime.sockets,
		conn,
		address,
		u32(len(data)),
		flags,
		nil,
	)
}

@(private = "file")
gns_backend_drain_send_queue :: proc(state: ^GNS_Backend_State, cs: ^GNS_Connection_State) {
	if state == nil || cs == nil do return
	for cs.send_head < len(cs.queued_messages) {
		pending := &cs.queued_messages[cs.send_head]
		result := gns_backend_try_send_raw(
			state,
			cs.conn,
			gns_backend_udp_flags(pending.channel),
			pending.data[:],
		)
		if result != .k_EResultOK {
			if result == .k_EResultLimitExceeded || result == .k_EResultBusy {
				return
			}
			// Permanent failure: drop the failed item and continue with the rest.
			cs.queued_bytes -= len(pending.data)
			delete(pending.data)
			pending.data = {}
			cs.send_head += 1
			continue
		}
		cs.queued_bytes -= len(pending.data)
		delete(pending.data)
		pending.data = {}
		cs.send_head += 1
	}
	if cs.send_head >= len(cs.queued_messages) {
		clear(&cs.queued_messages)
		cs.send_head = 0
		cs.queued_bytes = 0
	}
}

@(private = "file")
gns_backend_queue_cap :: proc(state: ^GNS_Backend_State) -> (max_messages: int, max_bytes: int) {
	max_messages = int(state.settings.max_queued_messages)
	if max_messages <= 0 do max_messages = GNS_DEFAULT_QUEUE_MESSAGES
	max_bytes = int(state.settings.max_queued_bytes)
	if max_bytes <= 0 do max_bytes = GNS_DEFAULT_QUEUE_BYTES
	return
}

@(private = "file")
gns_backend_enqueue_send :: proc(
	state: ^GNS_Backend_State,
	cs: ^GNS_Connection_State,
	channel: Net_Channel,
	encoded: []u8,
) -> bool {
	max_messages, max_bytes := gns_backend_queue_cap(state)
	pending_count := len(cs.queued_messages) - cs.send_head
	if pending_count >= max_messages || cs.queued_bytes + len(encoded) > max_bytes {
		gns_backend_set_error(state, .Queue_Full, "GNS send queue limit reached")
		return false
	}
	copy_data := make([dynamic]u8, len(encoded), state.allocator)
	if len(encoded) > 0 do copy(copy_data[:], encoded)
	append(&cs.queued_messages, GNS_Pending_Send{channel = channel, data = copy_data})
	cs.queued_bytes += len(encoded)
	return true
}

@(private = "file")
gns_backend_listen_proc :: proc(impl: rawptr, host: string, port: u16) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil do return false
	if state.listen_socket != k_HSteamListenSocket_Invalid {
		gns_backend_set_error(state, .Already_Started, "GNS listen socket already active")
		return false
	}
	if port == 0 {
		gns_backend_set_error(state, .Invalid_Address, "invalid listen port")
		return false
	}
	runtime := state.runtime
	api := &runtime.api

	addr: IPAddr
	trimmed := host
	if len(trimmed) == 0 || trimmed == "*" || trimmed == "0.0.0.0" || trimmed == "::" {
		api.IPAddr_Clear(&addr)
		addr.m_port = port
	} else {
		resolved, resolve_err := net_resolve_host_port(host, port, context.temp_allocator)
		if resolve_err != .None {
			gns_backend_set_error(state, resolve_err, "failed to resolve listen address")
			return false
		}
		resolved_cstr := fmt.ctprintf("%s", resolved)
		if !api.IPAddr_ParseString(&addr, resolved_cstr) {
			gns_backend_set_error(state, .Invalid_Address, "invalid listen address")
			return false
		}
		addr.m_port = port
	}

	socket := api.CreateListenSocketIP(runtime.sockets, &addr, 0, nil)
	if socket == k_HSteamListenSocket_Invalid {
		gns_backend_set_error(state, .Connect_Failed, "GNS CreateListenSocketIP failed")
		return false
	}
	state.listen_socket = socket
	state.is_server = true
	gns_runtime_register_owner(runtime, state)
	return true
}

@(private = "file")
gns_backend_connect_proc :: proc(impl: rawptr, host: string, port: u16) -> Raw_Peer {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil do return RAW_PEER_INVALID
	if port == 0 {
		gns_backend_set_error(state, .Invalid_Address, "invalid connect port")
		return RAW_PEER_INVALID
	}
	runtime := state.runtime
	api := &runtime.api

	resolved, host_only, resolved_port, resolve_err := net_resolve_direct(
		host, port, context.temp_allocator,
	)
	if resolve_err != .None {
		message := "failed to resolve destination host"
		if resolve_err == .Invalid_Address do message = "invalid destination address"
		gns_backend_set_error(state, resolve_err, message)
		return RAW_PEER_INVALID
	}
	_ = host_only
	_ = resolved_port
	resolved_cstr := fmt.ctprintf("%s", resolved)
	addr: IPAddr
	if !api.IPAddr_ParseString(&addr, resolved_cstr) {
		gns_backend_set_error(state, .Invalid_Address, "invalid destination address")
		return RAW_PEER_INVALID
	}

	conn := api.ConnectByIPAddress(runtime.sockets, &addr, 0, nil)
	if conn == k_HSteamNetConnection_Invalid {
		gns_backend_set_error(state, .Connect_Failed, "GNS ConnectByIPAddress failed")
		return RAW_PEER_INVALID
	}
	gns_runtime_bind_connection(runtime, state, conn)
	state.is_server = false
	_ = gns_backend_create_connection_state(state, conn, &addr)
	return Raw_Peer(u32(conn))
}

@(private = "file")
gns_backend_poll_event_proc :: proc(impl: rawptr, out_event: ^Raw_Event) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil || out_event == nil do return false
	runtime := state.runtime

	ran_callbacks := false
	for attempt in 0 ..< 8 {
		if !ran_callbacks {
			runtime.api.RunCallbacks(runtime.sockets)
			ran_callbacks = true
		}
		for conn, cs in state.connections {
			_ = conn
			gns_backend_drain_send_queue(state, cs)
		}
		gns_backend_process_statuses(state)
		gns_backend_reset_if_drained(state)

		if state.event_head < len(state.events) {
			event := state.events[state.event_head]
			state.event_head += 1
			out_event^ = Raw_Event{
				kind    = event.kind,
				peer    = event.peer,
				channel = .Reliable_Ordered,
				reason  = event.reason,
			}
			return true
		}
		if state.message_head < len(state.messages) {
			message := state.messages[state.message_head]
			state.message_head += 1
			data: []u8
			if message.length > 0 {
				data = state.recv_arena[message.offset:message.offset + message.length]
			}
			out_event^ = Raw_Event{
				kind    = .Message,
				peer    = message.peer,
				channel = message.channel,
				data    = data,
			}
			return true
		}
		if state.deferred_head < len(state.deferred_closes) {
			event := state.deferred_closes[state.deferred_head]
			state.deferred_head += 1
			if cs, found := state.connections[HSteamNetConnection(u32(event.peer))]; found && cs != nil {
				gns_backend_destroy_connection_state(state, cs)
			}
			gns_runtime_forget_connection(runtime, HSteamNetConnection(u32(event.peer)))
			out_event^ = Raw_Event{
				kind   = event.kind,
				peer   = event.peer,
				reason = event.reason,
			}
			return true
		}
		if attempt == 0 {
			gns_backend_receive_batch(state)
			if state.message_head < len(state.messages) do continue
		}
		break
	}
	return false
}

@(private = "file")
gns_backend_send_proc :: proc(
	impl: rawptr,
	peer: Raw_Peer,
	channel: Net_Channel,
	data: []u8,
) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil || peer == RAW_PEER_INVALID {
		gns_backend_set_error(state, .Bad_Input, "invalid send target")
		return false
	}
	if int(channel) < 0 || int(channel) >= NET_CHANNEL_COUNT {
		gns_backend_set_error(state, .Bad_Input, "invalid channel")
		return false
	}
	if len(data) > int(state.settings.max_message_size) {
		gns_backend_set_error(state, .Too_Large, "message exceeds max_message_size")
		return false
	}
	conn := HSteamNetConnection(u32(peer))
	cs, found := state.connections[conn]
	if !found || cs == nil || cs.closed {
		gns_backend_set_error(state, .Not_Connected, "GNS connection not found")
		return false
	}

	// Envelope: channel byte plus a 32-bit sequence for unreliable-sequenced.
	header_size := 1
	if channel == .Unreliable_Sequenced do header_size = 5
	clear(&state.scratch_send)
	resize(&state.scratch_send, header_size + len(data))
	encoded := state.scratch_send[:]
	encoded[0] = u8(channel)
	if channel == .Unreliable_Sequenced {
		seq := cs.next_unreliable_seq[channel]
		cs.next_unreliable_seq[channel] = seq + 1
		net_put_u32(encoded, 1, seq)
	}
	if len(data) > 0 do copy(encoded[header_size:], data)

	// Preserve order relative to anything already waiting in the queue.
	if len(cs.queued_messages) > cs.send_head {
		return gns_backend_enqueue_send(state, cs, channel, encoded)
	}

	result := gns_backend_try_send_raw(state, conn, gns_backend_udp_flags(channel), encoded)
	if result == .k_EResultOK {
		state.last_error = .None
		return true
	}
	if result == .k_EResultLimitExceeded || result == .k_EResultBusy {
		if gns_backend_enqueue_send(state, cs, channel, encoded) do return true
		if state.last_error == .None {
			gns_backend_set_error(state, .Backpressure, "GNS rejected send under backpressure")
		}
		return false
	}
	gns_backend_set_error(state, .Send_Failed, "GNS SendMessageToConnection failed")
	return false
}

@(private = "file")
gns_backend_close_peer_proc :: proc(impl: rawptr, peer: Raw_Peer) {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil || peer == RAW_PEER_INVALID do return
	conn := HSteamNetConnection(u32(peer))
	if cs, found := state.connections[conn]; found && cs != nil {
		gns_backend_destroy_connection_state(state, cs)
		_ = state.runtime.api.CloseConnection(state.runtime.sockets, conn, 0, nil, true)
	}
	gns_runtime_forget_connection(state.runtime, conn)
}

@(private = "file")
gns_backend_update_proc :: proc(impl: rawptr, now_ms: u64) {
	_ = now_ms
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil do return
	state.runtime.api.RunCallbacks(state.runtime.sockets)
	for conn, cs in state.connections {
		_ = conn
		gns_backend_drain_send_queue(state, cs)
	}
	gns_backend_process_statuses(state)
}

@(private = "file")
gns_backend_last_error_proc :: proc(impl: rawptr) -> (Net_Error, string) {
	state := cast(^GNS_Backend_State)impl
	if state == nil do return .Bad_Input, "invalid GNS backend"
	if state.last_error == .None do return .None, ""
	return state.last_error, string(cstring(&state.last_error_message[0]))
}

@(private = "file")
gns_backend_connection_info_proc :: proc(
	impl: rawptr,
	peer: Raw_Peer,
	out_info: ^Net_Connection_Info,
) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil || out_info == nil || peer == RAW_PEER_INVALID {
		return false
	}
	conn := HSteamNetConnection(u32(peer))
	cs, found := state.connections[conn]
	if !found || cs == nil do return false
	api := &state.runtime.api

	info: ConnectionInfo
	if !api.GetConnectionInfo(state.runtime.sockets, conn, &info) do return false
	out_info^ = {}
	out_info.state = .Closed
	switch info.m_eState {
	case .k_ESteamNetworkingConnectionState_Connecting,
	     .k_ESteamNetworkingConnectionState_FindingRoute:
		out_info.state = .Connecting
	case .k_ESteamNetworkingConnectionState_Connected:
		out_info.state = .Connected
	case .k_ESteamNetworkingConnectionState_None,
	     .k_ESteamNetworkingConnectionState_ClosedByPeer,
	     .k_ESteamNetworkingConnectionState_ProblemDetectedLocally,
	     .k_ESteamNetworkingConnectionState_FinWait,
	     .k_ESteamNetworkingConnectionState_Linger,
	     .k_ESteamNetworkingConnectionState_Dead,
	     .k_ESteamNetworkingConnectionState__Force32Bit:
	}
	if cs.remote_text_len > 0 {
		length := min(cs.remote_text_len, len(out_info.remote_address))
		copy(out_info.remote_address[:length], cs.remote_text[:length])
		out_info.remote_address_len = u8(length)
	}
	out_info.user_data = cs.user_data
	out_info.queued_bytes = i32(cs.queued_bytes)

	if api.GetConnectionRealTimeStatus != nil {
		status: RealTimeConnectionStatus
		if api.GetConnectionRealTimeStatus(state.runtime.sockets, conn, &status, 0, nil) == .k_EResultOK {
			out_info.ping_ms = i32(status.m_nPing)
			out_info.send_rate_bytes_per_second = i32(status.m_nSendRateBytesPerSecond)
			out_info.pending_unreliable_bytes = i32(status.m_cbPendingUnreliable)
			out_info.pending_reliable_bytes = i32(status.m_cbPendingReliable)
			out_info.sent_unacked_reliable_bytes = i32(status.m_cbSentUnackedReliable)
		}
	} else if api.GetQuickConnectionStatus != nil {
		status: QuickConnectionStatus
		if api.GetQuickConnectionStatus(state.runtime.sockets, conn, &status) == .k_EResultOK {
			out_info.ping_ms = i32(status.m_nPing)
			out_info.send_rate_bytes_per_second = i32(status.m_nSendRateBytesPerSecond)
			out_info.pending_unreliable_bytes = i32(status.m_cbPendingUnreliable)
			out_info.pending_reliable_bytes = i32(status.m_cbPendingReliable)
			out_info.sent_unacked_reliable_bytes = i32(status.m_cbSentUnackedReliable)
		}
	}
	return true
}

@(private = "file")
gns_backend_set_user_data_proc :: proc(impl: rawptr, peer: Raw_Peer, value: i64) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.runtime == nil || peer == RAW_PEER_INVALID do return false
	conn := HSteamNetConnection(u32(peer))
	if cs, found := state.connections[conn]; found && cs != nil {
		cs.user_data = value
	}
	return state.runtime.api.SetConnectionUserData(state.runtime.sockets, conn, value)
}

@(private = "file")
gns_backend_destroy_proc :: proc(impl: rawptr) {
	state := cast(^GNS_Backend_State)impl
	if state == nil do return
	runtime := state.runtime
	if runtime != nil {
		api := &runtime.api
		if state.listen_socket != k_HSteamListenSocket_Invalid {
			_ = api.CloseListenSocket(runtime.sockets, state.listen_socket)
			state.listen_socket = k_HSteamListenSocket_Invalid
		}
		for len(state.connections) > 0 {
			conn: HSteamNetConnection
			cs: ^GNS_Connection_State
			for handle, candidate in state.connections {
				conn = handle
				cs = candidate
				break
			}
			if cs != nil do gns_backend_destroy_connection_state(state, cs)
			if conn != k_HSteamNetConnection_Invalid {
				_ = api.CloseConnection(runtime.sockets, conn, 0, nil, false)
			}
		}
		gns_runtime_unregister_owner(runtime, state)
		if state.poll_group != k_HSteamNetPollGroup_Invalid {
			_ = api.DestroyPollGroup(runtime.sockets, state.poll_group)
			state.poll_group = k_HSteamNetPollGroup_Invalid
		}
	}
	delete(state.connections)
	delete(state.events)
	delete(state.deferred_closes)
	delete(state.messages)
	delete(state.recv_arena)
	delete(state.scratch_send)
	allocator := state.allocator
	if runtime != nil do gns_runtime_release(runtime)
	free(state, allocator)
}

gns_backend_create :: proc(
	settings: ^Net_Transport_Settings,
	allocator: runtime.Allocator,
	out_backend: ^Net_Backend_Interface,
	error_out: ^GNS_Runtime_Error = nil,
) -> bool {
	if settings == nil || out_backend == nil {
		if error_out != nil {
			error_out^ = {}
			gns_set_error(error_out, "invalid GNS backend settings")
		}
		return false
	}
	alloc := allocator
	if alloc.procedure == nil do alloc = context.allocator

	error_buf: GNS_Runtime_Error
	runtime, runtime_ok := gns_runtime_acquire(settings.gns_library, alloc, &error_buf)
	if !runtime_ok {
		if error_out != nil {
			error_out^ = error_buf
		}
		return false
	}

	state := new(GNS_Backend_State, alloc)
	state^ = GNS_Backend_State{
		allocator = alloc,
		runtime   = runtime,
		settings  = settings^,
		poll_group = k_HSteamNetPollGroup_Invalid,
		listen_socket = k_HSteamListenSocket_Invalid,
		connections = make(map[HSteamNetConnection]^GNS_Connection_State, alloc),
		events = make([dynamic]GNS_Queued_Event, 0, 16, alloc),
		deferred_closes = make([dynamic]GNS_Queued_Event, 0, 4, alloc),
		messages = make([dynamic]GNS_Queued_Message, 0, 16, alloc),
		recv_arena = make([dynamic]u8, 0, 1024, alloc),
		scratch_send = make([dynamic]u8, 0, 512, alloc),
	}
	state.poll_group = runtime.api.CreatePollGroup(runtime.sockets)
	if state.poll_group == k_HSteamNetPollGroup_Invalid {
		delete(state.connections)
		delete(state.events)
		delete(state.deferred_closes)
		delete(state.messages)
		delete(state.recv_arena)
		delete(state.scratch_send)
		free(state, alloc)
		gns_runtime_release(runtime)
		if error_out != nil {
			error_out^ = {}
			gns_set_error(error_out, "GNS CreatePollGroup failed")
		}
		return false
	}

	gns_backend_apply_global_config(state)
	out_backend^ = Net_Backend_Interface{
		kind            = .GNS,
		impl            = state,
		destroy         = gns_backend_destroy_proc,
		listen          = gns_backend_listen_proc,
		connect         = gns_backend_connect_proc,
		poll_event      = gns_backend_poll_event_proc,
		send            = gns_backend_send_proc,
		close_peer      = gns_backend_close_peer_proc,
		update          = gns_backend_update_proc,
		last_error      = gns_backend_last_error_proc,
		connection_info = gns_backend_connection_info_proc,
		set_user_data   = gns_backend_set_user_data_proc,
	}
	return true
}
