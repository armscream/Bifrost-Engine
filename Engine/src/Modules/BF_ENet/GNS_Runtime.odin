// BF_ENet/GNS_Runtime.odin
//
// One process-owned GameNetworkingSockets runtime. It loads the native
// library once, performs Init/Kill once, owns global callbacks/configuration
// and routes status callbacks to the transport backend that owns the
// connection or listen socket.

package BF_ENet

import "base:runtime"
import "core:dynlib"
import "core:fmt"
import "core:os"
import "core:strings"

GNS_LIBRARY_ENV :: "BF_GNS_LIBRARY"
GNS_ERROR_MESSAGE_CAP :: 256
GNS_Runtime_Error :: [GNS_ERROR_MESSAGE_CAP]u8

GNS_Runtime :: struct {
	allocator:    runtime.Allocator,
	api:          GNS_API,
	library:      dynlib.Library,
	library_path: string,
	sockets:      SocketsPtr,
	utils:        UtilsPtr,
	ref_count:    int,
	conn_owners:  map[HSteamNetConnection]^GNS_Backend_State,
	listen_owners: map[HSteamListenSocket]^GNS_Backend_State,
}

@(private = "file")
GNS_RUNTIME: ^GNS_Runtime

gns_set_error :: proc(out: ^GNS_Runtime_Error, text: string) {
	if out == nil do return
	out^ = {}
	length := min(len(text), len(out) - 1)
	if length > 0 do copy(out[:length], transmute([]u8)text[:length])
}

@(private = "file")
gns_default_library_name :: proc() -> string {
	when ODIN_OS == .Windows do return "GameNetworkingSockets.dll"
	else when ODIN_OS == .Darwin do return "libGameNetworkingSockets.dylib"
	else do return "libGameNetworkingSockets.so"
}

@(private = "file")
gns_runtime_route :: proc(
	runtime: ^GNS_Runtime,
	info: ^SteamNetConnectionStatusChangedCallback_t,
) -> ^GNS_Backend_State {
	if runtime == nil || info == nil do return nil
	if owner, found := runtime.conn_owners[info.m_hConn]; found do return owner
	if info.m_info.m_hListenSocket != 0 {
		if owner, found := runtime.listen_owners[info.m_info.m_hListenSocket]; found {
			return owner
		}
	}
	return nil
}

@(private = "file")
gns_runtime_status_callback :: proc "c" (info_ptr: ^SteamNetConnectionStatusChangedCallback_t) {
	context = runtime.default_context()
	runtime := GNS_RUNTIME
	if runtime == nil || info_ptr == nil do return
	info := info_ptr^
	owner := gns_runtime_route(runtime, info_ptr)

	// Incoming connection on a registered listen socket: accept it at the
	// transport level and route future callbacks by connection handle.
	if info.m_info.m_eState == .k_ESteamNetworkingConnectionState_Connecting &&
	   info.m_info.m_hListenSocket != 0 {
		if _, mapped := runtime.conn_owners[info.m_hConn]; !mapped {
			if listen_owner, found := runtime.listen_owners[info.m_info.m_hListenSocket]; found {
				owner = listen_owner
				if runtime.api.AcceptConnection(runtime.sockets, info.m_hConn) != .k_EResultOK {
					_ = runtime.api.CloseConnection(runtime.sockets, info.m_hConn, 0, nil, false)
					return
				}
				if owner.poll_group != k_HSteamNetPollGroup_Invalid {
					if !runtime.api.SetConnectionPollGroup(runtime.sockets, info.m_hConn, owner.poll_group) {
						_ = runtime.api.CloseConnection(runtime.sockets, info.m_hConn, 0, nil, false)
						return
					}
				}
				runtime.conn_owners[info.m_hConn] = owner
			}
		}
	}
	if owner == nil do return

	// If this is a client-side outgoing connection in Connecting state, make
	// sure it is associated with the poll group as soon as it exists.
	switch info.m_info.m_eState {
	case .k_ESteamNetworkingConnectionState_Connecting:
		if owner.poll_group != k_HSteamNetPollGroup_Invalid && info.m_info.m_hListenSocket == 0 {
			_ = runtime.api.SetConnectionPollGroup(runtime.sockets, info.m_hConn, owner.poll_group)
		}
	case .k_ESteamNetworkingConnectionState_Connected:
		if owner.poll_group != k_HSteamNetPollGroup_Invalid {
			_ = runtime.api.SetConnectionPollGroup(runtime.sockets, info.m_hConn, owner.poll_group)
		}
	case .k_ESteamNetworkingConnectionState_ClosedByPeer,
	     .k_ESteamNetworkingConnectionState_ProblemDetectedLocally:
		// The application processes the queued close status; close the GNS
		// handle here so cleanup completes even if the app is slow to poll.
		_ = runtime.api.CloseConnection(runtime.sockets, info.m_hConn, 0, nil, false)
	case .k_ESteamNetworkingConnectionState_None,
	     .k_ESteamNetworkingConnectionState_FindingRoute,
	     .k_ESteamNetworkingConnectionState_FinWait,
	     .k_ESteamNetworkingConnectionState_Linger,
	     .k_ESteamNetworkingConnectionState_Dead,
	     .k_ESteamNetworkingConnectionState__Force32Bit:
	}

	gns_backend_push_status(owner, &info)
}

// gns_runtime_acquire returns the shared runtime, initializing it on first
// use. error_out receives a human-readable reason on failure.
gns_runtime_acquire :: proc(
	library_path: string,
	allocator: runtime.Allocator,
	error_out: ^GNS_Runtime_Error = nil,
) -> (runtime: ^GNS_Runtime, ok: bool) {
	if GNS_RUNTIME != nil {
		if len(library_path) > 0 && GNS_RUNTIME.library_path != library_path {
			gns_set_error(error_out, "GNS runtime already initialized with a different library")
			return nil, false
		}
		GNS_RUNTIME.ref_count += 1
		return GNS_RUNTIME, true
	}
	alloc := allocator
	if alloc.procedure == nil do alloc = context.allocator

	owned_path: string
	if len(library_path) > 0 {
		owned_path = strings.clone(library_path, alloc)
	} else if env_path, has_env := lookup_env_string(GNS_LIBRARY_ENV, alloc); has_env && len(env_path) > 0 {
		owned_path = env_path
	}
	resolved_path := owned_path

	rt := new(GNS_Runtime, alloc)
	rt^ = GNS_Runtime{
		allocator     = alloc,
		library_path  = owned_path,
		conn_owners   = make(map[HSteamNetConnection]^GNS_Backend_State, alloc),
		listen_owners = make(map[HSteamListenSocket]^GNS_Backend_State, alloc),
	}

	library, loaded := gns_api_load(&rt.api, resolved_path)
	if !loaded {
		message := fmt.tprintf(
			"GameNetworkingSockets library not found ({%s} or %s)",
			GNS_LIBRARY_ENV, gns_default_library_name(),
		)
		gns_set_error(error_out, message)
		if len(owned_path) > 0 do delete(owned_path, alloc)
		delete(rt.conn_owners)
		delete(rt.listen_owners)
		free(rt, alloc)
		return nil, false
	}
	rt.library = library

	init_error: DatagramErrMsg
	if !rt.api.Init(nil, &init_error) {
		message := string(cstring(&init_error[0]))
		if len(message) == 0 do message = "GameNetworkingSockets_Init failed"
		gns_set_error(error_out, message)
		_ = dynlib.unload_library(rt.library)
		if len(owned_path) > 0 do delete(owned_path, alloc)
		delete(rt.conn_owners)
		delete(rt.listen_owners)
		free(rt, alloc)
		return nil, false
	}
	rt.sockets = rt.api.Sockets_v009()
	rt.utils = rt.api.Utils_v003()
	if rt.sockets == nil || rt.utils == nil {
		gns_set_error(error_out, "GameNetworkingSockets interface lookup failed")
		rt.api.Kill()
		_ = dynlib.unload_library(rt.library)
		if len(owned_path) > 0 do delete(owned_path, alloc)
		delete(rt.conn_owners)
		delete(rt.listen_owners)
		free(rt, alloc)
		return nil, false
	}
	if !rt.api.Utils_SetGlobalCallback_SteamNetConnectionStatusChanged(
		rt.utils, gns_runtime_status_callback,
	) {
		gns_set_error(error_out, "failed to install GNS connection status callback")
		rt.api.Kill()
		_ = dynlib.unload_library(rt.library)
		if len(owned_path) > 0 do delete(owned_path, alloc)
		delete(rt.conn_owners)
		delete(rt.listen_owners)
		free(rt, alloc)
		return nil, false
	}

	rt.ref_count = 1
	GNS_RUNTIME = rt
	return rt, true
}

// Public global GNS configuration helpers for P2P/relay/auth and transport
// tuning where the native runtime supports them. Return false when the GNS
// runtime is not active or the optional binding is unavailable.
net_gns_runtime_active :: proc() -> bool {
	return GNS_RUNTIME != nil
}

net_gns_set_global_config_int32 :: proc(value: ESteamNetworkingConfigValue, val: i32) -> bool {
	runtime := GNS_RUNTIME
	if runtime == nil do return false
	return runtime.api.Utils_SetGlobalConfigValueInt32(runtime.utils, value, val)
}

net_gns_set_global_config_float :: proc(value: ESteamNetworkingConfigValue, val: f32) -> bool {
	runtime := GNS_RUNTIME
	if runtime == nil || runtime.api.Utils_SetGlobalConfigValueFloat == nil do return false
	return runtime.api.Utils_SetGlobalConfigValueFloat(runtime.utils, value, val)
}

net_gns_set_global_config_string :: proc(value: ESteamNetworkingConfigValue, val: string) -> bool {
	runtime := GNS_RUNTIME
	if runtime == nil || runtime.api.Utils_SetGlobalConfigValueString == nil do return false
	cval := strings.clone_to_cstring(val, context.temp_allocator)
	return runtime.api.Utils_SetGlobalConfigValueString(runtime.utils, value, cval)
}

net_gns_set_global_config_ptr :: proc(value: ESteamNetworkingConfigValue, val: rawptr) -> bool {
	runtime := GNS_RUNTIME
	if runtime == nil || runtime.api.Utils_SetGlobalConfigValuePtr == nil do return false
	return runtime.api.Utils_SetGlobalConfigValuePtr(runtime.utils, value, val)
}

gns_runtime_release :: proc(runtime: ^GNS_Runtime) {
	if runtime == nil do return
	if runtime != GNS_RUNTIME do return
	runtime.ref_count -= 1
	if runtime.ref_count > 0 do return
	GNS_RUNTIME = nil
	// Every owner must have unregistered itself before releasing the runtime.
	clear(&runtime.conn_owners)
	clear(&runtime.listen_owners)
	runtime.api.Kill()
	_ = dynlib.unload_library(runtime.library)
	delete(runtime.conn_owners)
	delete(runtime.listen_owners)
	if len(runtime.library_path) > 0 do delete(runtime.library_path, runtime.allocator)
	allocator := runtime.allocator
	free(runtime, allocator)
}

gns_runtime_register_owner :: proc(runtime: ^GNS_Runtime, owner: ^GNS_Backend_State) {
	if runtime == nil || owner == nil do return
	if owner.listen_socket != k_HSteamListenSocket_Invalid {
		runtime.listen_owners[owner.listen_socket] = owner
	}
}

gns_runtime_unregister_owner :: proc(runtime: ^GNS_Runtime, owner: ^GNS_Backend_State) {
	if runtime == nil || owner == nil do return
	if owner.listen_socket != k_HSteamListenSocket_Invalid {
		if existing, found := runtime.listen_owners[owner.listen_socket]; found && existing == owner {
			delete_key(&runtime.listen_owners, owner.listen_socket)
		}
	}
	to_remove: [dynamic]HSteamNetConnection
	defer delete(to_remove)
	for conn, mapped in runtime.conn_owners {
		if mapped == owner do append(&to_remove, conn)
	}
	for conn in to_remove {
		delete_key(&runtime.conn_owners, conn)
	}
}

gns_runtime_bind_connection :: proc(
	runtime: ^GNS_Runtime,
	owner: ^GNS_Backend_State,
	conn: HSteamNetConnection,
) {
	if runtime == nil || owner == nil || conn == k_HSteamNetConnection_Invalid do return
	runtime.conn_owners[conn] = owner
}

gns_runtime_forget_connection :: proc(runtime: ^GNS_Runtime, conn: HSteamNetConnection) {
	if runtime == nil || conn == k_HSteamNetConnection_Invalid do return
	delete_key(&runtime.conn_owners, conn)
}

@(private = "file")
lookup_env_string :: proc(key: string, allocator: runtime.Allocator) -> (string, bool) {
	value, found := os.lookup_env_alloc(key, allocator)
	if !found || len(value) == 0 {
		if found && len(value) == 0 do delete(value, allocator)
		return "", false
	}
	return value, true
}
