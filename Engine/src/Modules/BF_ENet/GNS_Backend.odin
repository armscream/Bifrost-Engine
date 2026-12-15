// BF_ENet/GNS_Backend.odin
//
// GameNetworkingSockets backend for the raw datagram interface. GNS provides
// the UDP transport, NAT-friendly socket handling and connection state; the
// BF_ENet protocol layer above it supplies the handshake, AEAD encryption,
// channel semantics, reliability and MTU-bounded fragmentation.
//
// The GNS C API is loaded dynamically so the rest of the module compiles and
// runs without the native library present.

package BF_ENet

import "base:runtime"
import "core:dynlib"
import "core:fmt"
import "core:mem"
import "core:strings"

GNS_MAX_PENDING_STATUS :: 64

GNS_Backend_Queue_Event :: struct {
	kind: Raw_Event_Kind,
	peer: Raw_Peer,
}

GNS_Backend_State :: struct {
	allocator:           runtime.Allocator,
	api:                 GNS_API,
	library:             dynlib.Library,
	sockets:             SocketsPtr,
	utils:               UtilsPtr,
	listen_socket:       HSteamListenSocket,
	poll_group:          HSteamNetPollGroup,
	is_server:           bool,
	events:              [dynamic]GNS_Backend_Queue_Event,
	current_data:        [dynamic]u8,
	pending_status:      [GNS_MAX_PENDING_STATUS]GNS_Status_Record,
	pending_status_count: int,
}

@(private = "file")
GNS_ACTIVE_BACKEND: ^GNS_Backend_State

@(private = "file")
gns_status_callback :: proc "c" (info: SteamNetConnectionStatusChangedCallback_t) {
	state := GNS_ACTIVE_BACKEND
	if state == nil do return
	api := state.api

	#partial switch info.m_info.m_eState {
	case .k_ESteamNetworkingConnectionState_Connecting:
		if state.is_server {
			if api.AcceptConnection(state.sockets, info.m_hConn) != .k_EResultOK {
				api.CloseConnection(state.sockets, info.m_hConn, 0, nil, false)
				return
			}
			if state.poll_group != 0 {
				if !api.SetConnectionPollGroup(state.sockets, info.m_hConn, state.poll_group) {
					api.CloseConnection(state.sockets, info.m_hConn, 0, nil, false)
					return
				}
			}
		}
	case .k_ESteamNetworkingConnectionState_Connected:
		if state.poll_group != 0 {
			_ = api.SetConnectionPollGroup(state.sockets, info.m_hConn, state.poll_group)
		}
	case .k_ESteamNetworkingConnectionState_ClosedByPeer,
	     .k_ESteamNetworkingConnectionState_ProblemDetectedLocally:
		_ = api.CloseConnection(state.sockets, info.m_hConn, 0, nil, false)
	}

	if state.pending_status_count < GNS_MAX_PENDING_STATUS {
		state.pending_status[state.pending_status_count] = GNS_Status_Record{
			conn      = info.m_hConn,
			state     = info.m_info.m_eState,
			old_state = info.m_eOldState,
		}
		state.pending_status_count += 1
	}
}

@(private = "file")
gns_backend_listen :: proc(impl: rawptr, host: string, port: u16) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.sockets == nil do return false
	if state.listen_socket != 0 do return false

	addr: IPAddr
	if len(host) == 0 || host == "0.0.0.0" || host == "*" {
		state.api.IPAddr_Clear(&addr)
		addr.m_port = port
	} else {
		address_text := fmt.aprintf("%s:%d", host, int(port))
		defer delete(address_text)
		address_cstr := strings.clone_to_cstring(address_text)
		defer delete(address_cstr)
		if !state.api.IPAddr_ParseString(&addr, address_cstr) do return false
		addr.m_port = port
	}
	socket := state.api.CreateListenSocketIP(state.sockets, &addr, 0, nil)
	if socket == 0 do return false
	state.listen_socket = socket
	state.is_server = true
	return true
}

@(private = "file")
gns_backend_connect :: proc(impl: rawptr, host: string, port: u16) -> Raw_Peer {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.sockets == nil do return RAW_PEER_INVALID
	address_text := fmt.aprintf("%s:%d", host, int(port))
	defer delete(address_text)
	address_cstr := strings.clone_to_cstring(address_text)
	defer delete(address_cstr)
	addr: IPAddr
	if !state.api.IPAddr_ParseString(&addr, address_cstr) do return RAW_PEER_INVALID
	addr.m_port = port
	conn := state.api.ConnectByIPAddress(state.sockets, &addr, 0, nil)
	if conn == k_HSteamNetConnection_Invalid do return RAW_PEER_INVALID
	state.is_server = false
	return Raw_Peer(u32(conn))
}

@(private = "file")
gns_backend_poll_event :: proc(impl: rawptr, out_event: ^Raw_Event) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.sockets == nil || out_event == nil do return false

	state.api.RunCallbacks(state.sockets)

	if state.pending_status_count > 0 {
		for i in 0 ..< state.pending_status_count {
			record := state.pending_status[i]
			peer := Raw_Peer(u32(record.conn))
			switch record.state {
			case .k_ESteamNetworkingConnectionState_Connected:
				if record.old_state != .k_ESteamNetworkingConnectionState_Connected {
					append(&state.events, GNS_Backend_Queue_Event{kind = .Peer_Opened, peer = peer})
				}
			case .k_ESteamNetworkingConnectionState_ClosedByPeer,
			     .k_ESteamNetworkingConnectionState_ProblemDetectedLocally:
				append(&state.events, GNS_Backend_Queue_Event{kind = .Peer_Closed, peer = peer})
			case .k_ESteamNetworkingConnectionState_Connecting,
			     .k_ESteamNetworkingConnectionState_FindingRoute,
			     .k_ESteamNetworkingConnectionState_None,
			     .k_ESteamNetworkingConnectionState_FinWait,
			     .k_ESteamNetworkingConnectionState_Linger,
			     .k_ESteamNetworkingConnectionState_Dead,
			     .k_ESteamNetworkingConnectionState__Force32Bit:
			}
		}
		state.pending_status_count = 0
	}

	if len(state.events) > 0 {
		event := state.events[0]
		ordered_remove(&state.events, 0)
		out_event.kind = event.kind
		out_event.peer = event.peer
		out_event.data = nil
		return true
	}

	if state.poll_group != 0 {
		messages: [1]^Message
		count := state.api.ReceiveMessagesOnPollGroup(
			state.sockets, state.poll_group, raw_data(messages[:]), 1,
		)
		if count > 0 && messages[0] != nil {
			message := messages[0]
			size := int(message.m_cbSize)
			if size < 0 do size = 0
			resize(&state.current_data, size)
			if size > 0 && message.m_pData != nil {
				source := cast([^]u8)message.m_pData
				copy(state.current_data[:], source[:size])
			}
			out_event.kind = .Datagram
			out_event.peer = Raw_Peer(u32(message.m_conn))
			out_event.data = state.current_data[:]
			state.api.Message_Release(message)
			return true
		}
	}
	return false
}

@(private = "file")
gns_backend_send :: proc(impl: rawptr, peer: Raw_Peer, data: []u8) -> bool {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.sockets == nil || peer == RAW_PEER_INVALID do return false
	address: rawptr
	if len(data) > 0 do address = raw_data(data)
	result := state.api.SendMessageToConnection(
		state.sockets,
		HSteamNetConnection(u32(peer)),
		address,
		u32(len(data)),
		k_nSteamNetworkingSend_UnreliableNoDelay,
		nil,
	)
	return result == .k_EResultOK
}

@(private = "file")
gns_backend_close_peer :: proc(impl: rawptr, peer: Raw_Peer) {
	state := cast(^GNS_Backend_State)impl
	if state == nil || state.sockets == nil || peer == RAW_PEER_INVALID do return
	_ = state.api.CloseConnection(state.sockets, HSteamNetConnection(u32(peer)), 0, nil, false)
}

@(private = "file")
gns_backend_destroy_proc :: proc(impl: rawptr) {
	state := cast(^GNS_Backend_State)impl
	if state == nil do return
	if GNS_ACTIVE_BACKEND == state do GNS_ACTIVE_BACKEND = nil
	if state.sockets != nil {
		if state.listen_socket != 0 {
			_ = state.api.CloseListenSocket(state.sockets, state.listen_socket)
		}
	}
	delete(state.events)
	delete(state.current_data)
	if state.library != nil {
		_ = dynlib.unload_library(state.library)
	}
	allocator := state.allocator
	free(state, allocator)
}

gns_backend_create :: proc(
	library_path: string,
	allocator: runtime.Allocator,
	out_backend: ^Net_Backend_Interface,
) -> bool {
	if out_backend == nil do return false
	if GNS_ACTIVE_BACKEND != nil do return false

	state := new(GNS_Backend_State, allocator)
	state^ = GNS_Backend_State{
		allocator       = allocator,
		events          = make([dynamic]GNS_Backend_Queue_Event, 0, 16, allocator),
		current_data    = make([dynamic]u8, 0, 512, allocator),
	}

	library, loaded := gns_api_load(&state.api, library_path)
	if !loaded {
		delete(state.events)
		delete(state.current_data)
		free(state, allocator)
		return false
	}
	state.library = library

	error_message: DatagramErrMsg
	if !state.api.Init(nil, &error_message) {
		_ = dynlib.unload_library(state.library)
		delete(state.events)
		delete(state.current_data)
		free(state, allocator)
		return false
	}
	state.sockets = state.api.Sockets_v009()
	state.utils = state.api.Utils_v003()
	if state.sockets == nil || state.utils == nil {
		_ = dynlib.unload_library(state.library)
		delete(state.events)
		delete(state.current_data)
		free(state, allocator)
		return false
	}
	state.poll_group = state.api.CreatePollGroup(state.sockets)
	if state.poll_group == 0 {
		_ = dynlib.unload_library(state.library)
		delete(state.events)
		delete(state.current_data)
		free(state, allocator)
		return false
	}

	// BF_ENet supplies its own AEAD handshake and packet encryption, so avoid
	// double-encrypting the raw datagram link. GNS MTU is kept above our
	// default datagram MTU.
	_ = state.api.Utils_SetGlobalConfigValueInt32(state.utils, .k_ESteamNetworkingConfig_Unencrypted, 1)
	_ = state.api.Utils_SetGlobalConfigValueInt32(state.utils, .k_ESteamNetworkingConfig_MTU_PacketSize, 1400)
	_ = state.api.Utils_SetGlobalCallback_SteamNetConnectionStatusChanged(state.utils, gns_status_callback)

	GNS_ACTIVE_BACKEND = state
	out_backend^ = Net_Backend_Interface{
		kind       = .GNS,
		impl       = state,
		destroy    = gns_backend_destroy_proc,
		listen     = gns_backend_listen,
		connect    = gns_backend_connect,
		poll_event = gns_backend_poll_event,
		send       = gns_backend_send,
		close_peer = gns_backend_close_peer,
	}
	return true
}
