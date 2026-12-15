// BF_ENet/GNS_Bindings.odin
//
// Minimal dynamically-loaded bindings to Valve's GameNetworkingSockets flat C
// API. Types and symbol names follow the binding reference at
// https://github.com/Smilex/GameNetworkingSockets-Odin (MIT).
//
// Loading dynamically keeps BF_ENet buildable and testable without a GNS
// static library present; the GNS backend is only activated when a shared
// GameNetworkingSockets library can be found at runtime.

package BF_ENet

import "core:c/libc"
import "core:dynlib"

k_cchSteamNetworkingMaxConnectionCloseReason :: 128
k_cchSteamNetworkingMaxConnectionDescription :: 128
k_cchMaxSteamNetworkingErrMsg :: 1024

k_HSteamNetConnection_Invalid :: HSteamNetConnection(0)
k_nSteamNetworkingSend_Unreliable :: libc.int(0)
k_nSteamNetworkingSend_NoNagle :: libc.int(1)
k_nSteamNetworkingSend_NoDelay :: libc.int(4)
k_nSteamNetworkingSend_UnreliableNoDelay :: libc.int(0) | libc.int(4) | libc.int(1)
k_nSteamNetworkingSend_Reliable :: libc.int(8)

SocketsPtr :: distinct rawptr
UtilsPtr :: distinct rawptr
HSteamListenSocket :: distinct libc.uint
HSteamNetConnection :: distinct libc.uint
HSteamNetPollGroup :: distinct libc.uint
POPID :: distinct libc.uint
Microseconds :: distinct i64
ErrMsg :: [k_cchMaxSteamNetworkingErrMsg]libc.char
DatagramErrMsg :: distinct ErrMsg

EResult :: enum libc.int {
	k_EResultNone         = 0,
	k_EResultOK           = 1,
	k_EResultFail         = 2,
	k_EResultNoConnection = 3,
	k_EResultInvalidParam = 8,
	k_EResultLimitExceeded = 25,
}

IPAddr :: struct {
	using _: struct #raw_union {
		m_ipv6: [16]u8,
	},
	m_port: u16,
}

EIdentityType :: enum libc.int {
	k_ESteamNetworkingIdentityType_Invalid     = 0,
	k_ESteamNetworkingIdentityType_IPAddress   = 1,
	k_ESteamNetworkingIdentityType_GenericString = 2,
	k_ESteamNetworkingIdentityType_GenericBytes = 3,
	k_ESteamNetworkingIdentityType_UnknownType = 4,
	k_ESteamNetworkingIdentityType__Force32Bit = 0x7fffffff,
}

Identity :: struct #packed {
	m_eType:   EIdentityType,
	m_cbSize:  libc.int,
	using _:   struct #raw_union {
		m_ip:       IPAddr,
		m_reserved: [32]u32,
	},
}

EConnectionState :: enum libc.int {
	k_ESteamNetworkingConnectionState_None                  = 0,
	k_ESteamNetworkingConnectionState_Connecting            = 1,
	k_ESteamNetworkingConnectionState_FindingRoute          = 2,
	k_ESteamNetworkingConnectionState_Connected             = 3,
	k_ESteamNetworkingConnectionState_ClosedByPeer          = 4,
	k_ESteamNetworkingConnectionState_ProblemDetectedLocally = 5,
	k_ESteamNetworkingConnectionState_FinWait               = -1,
	k_ESteamNetworkingConnectionState_Linger                = -2,
	k_ESteamNetworkingConnectionState_Dead                  = -3,
	k_ESteamNetworkingConnectionState__Force32Bit           = 0x7fffffff,
}

EConfigDataType :: enum libc.int {
	k_ESteamNetworkingConfig_Int32  = 1,
	k_ESteamNetworkingConfig_Int64  = 2,
	k_ESteamNetworkingConfig_Float  = 3,
	k_ESteamNetworkingConfig_String = 4,
	k_ESteamNetworkingConfig_Ptr    = 5,
	k_ESteamNetworkingConfigDataType__Force32Bit = 0x7fffffff,
}

ESteamNetworkingConfigValue :: enum libc.int {
	k_ESteamNetworkingConfig_Invalid      = 0,
	k_ESteamNetworkingConfig_TimeoutInitial = 24,
	k_ESteamNetworkingConfig_TimeoutConnected = 25,
	k_ESteamNetworkingConfig_MTU_PacketSize = 32,
	k_ESteamNetworkingConfig_MTU_DataSize = 33,
	k_ESteamNetworkingConfig_Unencrypted = 34,
	k_ESteamNetworkingConfig_Callback_ConnectionStatusChanged = 201,
}

ConfigValue :: struct {
	m_eValue:    ESteamNetworkingConfigValue,
	m_eDataType: EConfigDataType,
	m_val:       struct #raw_union {
		m_int32:  i32,
		m_int64:  i64,
		m_float:  f32,
		m_string: cstring,
		m_ptr:    rawptr,
	},
}

ConnectionInfo :: struct {
	m_identityRemote:            Identity,
	m_nUserData:                 i64,
	m_hListenSocket:             HSteamListenSocket,
	m_addrRemote:                IPAddr,
	m__pad1:                     u16,
	m_idPOPRemote:               POPID,
	m_idPOPRelay:                POPID,
	m_eState:                    EConnectionState,
	m_eEndReason:                libc.int,
	m_szEndDebug:                [k_cchSteamNetworkingMaxConnectionCloseReason]libc.char,
	m_szConnectionDescription:   [k_cchSteamNetworkingMaxConnectionDescription]libc.char,
	m_nFlags:                    libc.int,
	reserved:                    [63]libc.uint,
}

SteamNetConnectionStatusChangedCallback_t :: struct {
	m_hConn:     HSteamNetConnection,
	m_info:      ConnectionInfo,
	m_eOldState: EConnectionState,
}

Message :: struct {
	m_pData:             rawptr,
	m_cbSize:            libc.int,
	m_conn:              HSteamNetConnection,
	m_identityPeer:      Identity,
	m_nConnUserData:     i64,
	m_usecTimeReceived:  Microseconds,
	m_nMessageNumber:    i64,
	m_pfnFreeData:       proc "c" (pMsg: ^Message),
	m_pfnRelease:        proc "c" (pMsg: ^Message),
	m_nChannel:          libc.int,
	m_nFlags:            libc.int,
	m_nUserData:         i64,
	m_idxLane:           u16,
	_pad1__:             u16,
}

GNS_Status_Record :: struct {
	conn:      HSteamNetConnection,
	state:     EConnectionState,
	old_state: EConnectionState,
}

GNS_API :: struct {
	Init:                   proc "c" (pIdentity: ^Identity, errMsg: ^DatagramErrMsg) -> bool,
	Sockets_v009:           proc "c" () -> SocketsPtr,
	Utils_v003:             proc "c" () -> UtilsPtr,
	CreateListenSocketIP:   proc "c" (self: SocketsPtr, localAddress: ^IPAddr, nOptions: libc.int, pOptions: [^]ConfigValue) -> HSteamListenSocket,
	ConnectByIPAddress:     proc "c" (self: SocketsPtr, address: ^IPAddr, nOptions: libc.int, pOptions: [^]ConfigValue) -> HSteamNetConnection,
	RunCallbacks:           proc "c" (self: SocketsPtr),
	CreatePollGroup:        proc "c" (self: SocketsPtr) -> HSteamNetPollGroup,
	SetConnectionPollGroup: proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, hPollGroup: HSteamNetPollGroup) -> bool,
	AcceptConnection:       proc "c" (self: SocketsPtr, hConn: HSteamNetConnection) -> EResult,
	CloseConnection:        proc "c" (self: SocketsPtr, hPeer: HSteamNetConnection, nReason: libc.int, pszDebug: cstring, bEnableLinger: bool) -> bool,
	SendMessageToConnection: proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, pData: rawptr, cbData: u32, nSendFlags: libc.int, pOutMessageNumber: ^i64) -> EResult,
	CloseListenSocket:      proc "c" (self: SocketsPtr, hSocket: HSteamListenSocket) -> bool,
	ReceiveMessagesOnPollGroup: proc "c" (self: SocketsPtr, hPollGroup: HSteamNetPollGroup, ppOutMessages: [^]^Message, nMaxMessages: libc.int) -> libc.int,
	IPAddr_Clear:           proc "c" (self: ^IPAddr),
	IPAddr_ParseString:     proc "c" (self: ^IPAddr, pszStr: cstring) -> bool,
	Message_Release:        proc "c" (self: ^Message),
	Utils_SetGlobalConfigValueInt32: proc "c" (self: UtilsPtr, eValue: ESteamNetworkingConfigValue, val: i32) -> bool,
	Utils_SetGlobalCallback_SteamNetConnectionStatusChanged: proc "c" (self: UtilsPtr, callback: proc "c" (info: SteamNetConnectionStatusChangedCallback_t)) -> bool,
}



// gns_api_load loads the subset of flat GNS C symbols BF_ENet needs. All
// symbols are mandatory for the backend to start.
gns_api_load :: proc(api: ^GNS_API, library_path: string) -> (library: dynlib.Library, ok: bool) {
	if api == nil do return nil, false
	api^ = {}

	try_load := proc(path: string) -> (dynlib.Library, bool) {
		if len(path) == 0 do return nil, false
		return dynlib.load_library(path)
	}

	loaded: dynlib.Library
	found := false
	if len(library_path) > 0 {
		lib, did_load := try_load(library_path)
		if did_load {
			loaded = lib
			found = true
		}
	} else {
		candidates: [4]string
		count := 0
		when ODIN_OS == .Windows {
			candidates[0] = "GameNetworkingSockets.dll"
			candidates[1] = "libGameNetworkingSockets.dll"
			count = 2
		} else when ODIN_OS == .Darwin {
			candidates[0] = "libGameNetworkingSockets.dylib"
			candidates[1] = "GameNetworkingSockets.dylib"
			count = 2
		} else {
			candidates[0] = "libGameNetworkingSockets.so"
			candidates[1] = "GameNetworkingSockets.so"
			count = 2
		}
		for i in 0 ..< count {
			lib, did_load := try_load(candidates[i])
			if did_load {
				loaded = lib
				found = true
				break
			}
		}
	}
	if !found do return nil, false

	load := proc(lib: dynlib.Library, dst: rawptr, symbol: string) -> bool {
		address, found_symbol := dynlib.symbol_address(lib, symbol)
		if !found_symbol || address == nil do return false
		(^rawptr)(dst)^ = address
		return true
	}

	checks := [?]struct {
		dst:    rawptr,
		symbol: string,
	}{
		{&api.Init, "GameNetworkingSockets_Init"},
		{&api.Sockets_v009, "SteamAPI_SteamNetworkingSockets_v009"},
		{&api.Utils_v003, "SteamAPI_SteamNetworkingUtils_v003"},
		{&api.CreateListenSocketIP, "SteamAPI_ISteamNetworkingSockets_CreateListenSocketIP"},
		{&api.ConnectByIPAddress, "SteamAPI_ISteamNetworkingSockets_ConnectByIPAddress"},
		{&api.RunCallbacks, "SteamAPI_ISteamNetworkingSockets_RunCallbacks"},
		{&api.CreatePollGroup, "SteamAPI_ISteamNetworkingSockets_CreatePollGroup"},
		{&api.SetConnectionPollGroup, "SteamAPI_ISteamNetworkingSockets_SetConnectionPollGroup"},
		{&api.AcceptConnection, "SteamAPI_ISteamNetworkingSockets_AcceptConnection"},
		{&api.CloseConnection, "SteamAPI_ISteamNetworkingSockets_CloseConnection"},
		{&api.SendMessageToConnection, "SteamAPI_ISteamNetworkingSockets_SendMessageToConnection"},
		{&api.CloseListenSocket, "SteamAPI_ISteamNetworkingSockets_CloseListenSocket"},
		{&api.ReceiveMessagesOnPollGroup, "SteamAPI_ISteamNetworkingSockets_ReceiveMessagesOnPollGroup"},
		{&api.IPAddr_Clear, "SteamAPI_SteamNetworkingIPAddr_Clear"},
		{&api.IPAddr_ParseString, "SteamAPI_SteamNetworkingIPAddr_ParseString"},
		{&api.Message_Release, "SteamAPI_SteamNetworkingMessage_t_Release"},
		{&api.Utils_SetGlobalConfigValueInt32, "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueInt32"},
		{&api.Utils_SetGlobalCallback_SteamNetConnectionStatusChanged, "SteamAPI_ISteamNetworkingUtils_SetGlobalCallback_SteamNetConnectionStatusChanged"},
	}
	for check in checks {
		if !load(loaded, check.dst, check.symbol) {
			dynlib.unload_library(loaded)
			api^ = {}
			return nil, false
		}
	}
	return loaded, true
}
