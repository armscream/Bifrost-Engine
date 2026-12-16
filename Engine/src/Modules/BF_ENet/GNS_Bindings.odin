// BF_ENet/GNS_Bindings.odin
//
// Dynamically-loaded bindings to Valve's GameNetworkingSockets flat C API.
// Signatures follow the GNS headers (callback pointers by pointer, Init error
// message buffer as char*, C calling convention on message callbacks) and
// loading stays dynamic so BF_ENet builds and tests without the native library.

package BF_ENet

import "core:c/libc"
import "core:dynlib"
import "core:os"

k_cchSteamNetworkingMaxConnectionCloseReason :: 128
k_cchSteamNetworkingMaxConnectionDescription :: 128
k_cchMaxSteamNetworkingErrMsg :: 1024

k_HSteamNetConnection_Invalid :: HSteamNetConnection(0)
k_HSteamListenSocket_Invalid :: HSteamListenSocket(0)
k_HSteamNetPollGroup_Invalid :: HSteamNetPollGroup(0)

k_nSteamNetworkingSend_Unreliable :: libc.int(0)
k_nSteamNetworkingSend_NoNagle :: libc.int(1)
k_nSteamNetworkingSend_UnreliableNoNagle :: libc.int(0) | libc.int(1)
k_nSteamNetworkingSend_NoDelay :: libc.int(4)
k_nSteamNetworkingSend_UnreliableNoDelay :: libc.int(0) | libc.int(4) | libc.int(1)
k_nSteamNetworkingSend_Reliable :: libc.int(8)
k_nSteamNetworkingSend_ReliableNoNagle :: libc.int(8) | libc.int(1)
k_nSteamNetworkingSend_UseCurrentThread :: libc.int(16)
k_nSteamNetworkingSend_AutoRestartBrokenSession :: libc.int(32)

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
	k_EResultNone          = 0,
	k_EResultOK            = 1,
	k_EResultFail          = 2,
	k_EResultNoConnection  = 3,
	k_EResultInvalidParam  = 8,
	k_EResultLimitExceeded = 25,
	k_EResultBusy          = 10,
	k_EResultTimeout       = 16,
}

IPAddr :: struct {
	using _: struct #raw_union {
		m_ipv6: [16]u8,
	},
	m_port: u16,
}

EIdentityType :: enum libc.int {
	k_ESteamNetworkingIdentityType_Invalid       = 0,
	k_ESteamNetworkingIdentityType_IPAddress     = 1,
	k_ESteamNetworkingIdentityType_GenericString = 2,
	k_ESteamNetworkingIdentityType_GenericBytes  = 3,
	k_ESteamNetworkingIdentityType_UnknownType   = 4,
	k_ESteamNetworkingIdentityType__Force32Bit   = 0x7fffffff,
}

Identity :: struct #packed {
	m_eType:  EIdentityType,
	m_cbSize: libc.int,
	using _:  struct #raw_union {
		m_ip:       IPAddr,
		m_reserved: [32]u32,
	},
}

EConnectionState :: enum libc.int {
	k_ESteamNetworkingConnectionState_None                   = 0,
	k_ESteamNetworkingConnectionState_Connecting             = 1,
	k_ESteamNetworkingConnectionState_FindingRoute           = 2,
	k_ESteamNetworkingConnectionState_Connected              = 3,
	k_ESteamNetworkingConnectionState_ClosedByPeer           = 4,
	k_ESteamNetworkingConnectionState_ProblemDetectedLocally = 5,
	k_ESteamNetworkingConnectionState_FinWait                = -1,
	k_ESteamNetworkingConnectionState_Linger                 = -2,
	k_ESteamNetworkingConnectionState_Dead                   = -3,
	k_ESteamNetworkingConnectionState__Force32Bit            = 0x7fffffff,
}

EConfigDataType :: enum libc.int {
	k_ESteamNetworkingConfig_Int32               = 1,
	k_ESteamNetworkingConfig_Int64               = 2,
	k_ESteamNetworkingConfig_Float               = 3,
	k_ESteamNetworkingConfig_String              = 4,
	k_ESteamNetworkingConfig_Ptr                 = 5,
	k_ESteamNetworkingConfigDataType__Force32Bit = 0x7fffffff,
}

ESteamNetworkingConfigValue :: enum libc.int {
	Invalid                          = 0,
	FakePacketLoss_Send              = 2,
	FakePacketLoss_Recv              = 3,
	FakePacketLag_Send               = 4,
	FakePacketLag_Recv               = 5,
	FakePacketReorder_Send           = 6,
	FakePacketReorder_Recv           = 7,
	FakePacketReorder_Time           = 8,
	SendBufferSize                   = 9,
	SendRateMin                      = 10,
	SendRateMax                      = 11,
	NagleTime                        = 12,
	IP_AllowWithoutAuth              = 23,
	TimeoutInitial                   = 24,
	TimeoutConnected                 = 25,
	FakePacketDup_Send               = 26,
	FakePacketDup_Recv               = 27,
	FakePacketDup_TimeMax            = 28,
	MTU_PacketSize                   = 32,
	MTU_DataSize                     = 33,
	Unencrypted                      = 34,
	SymmetricConnect                 = 37,
	LocalVirtualPort                 = 38,
	ConnectionUserData               = 40,
	Callback_ConnectionStatusChanged = 201,
	P2P_STUN_ServerList              = 103,
	P2P_Transport_ICE_Enable         = 104,
	P2P_Transport_ICE_Penalty        = 105,
	P2P_Transport_SDR_Penalty        = 106,
	P2P_TURN_ServerList              = 107,
	P2P_TURN_UserList                = 108,
	P2P_TURN_PassList                = 109,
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
	m_identityRemote:          Identity,
	m_nUserData:               i64,
	m_hListenSocket:           HSteamListenSocket,
	m_addrRemote:              IPAddr,
	m__pad1:                   u16,
	m_idPOPRemote:             POPID,
	m_idPOPRelay:              POPID,
	m_eState:                  EConnectionState,
	m_eEndReason:              libc.int,
	m_szEndDebug:              [k_cchSteamNetworkingMaxConnectionCloseReason]libc.char,
	m_szConnectionDescription: [k_cchSteamNetworkingMaxConnectionDescription]libc.char,
	m_nFlags:                  libc.int,
	reserved:                  [63]libc.uint,
}

QuickConnectionStatus :: struct {
	m_eState:                     EConnectionState,
	m_nPing:                      libc.int,
	m_flConnectionQualityLocal:   f32,
	m_flConnectionQualityRemote:  f32,
	m_flOutPacketsPerSec:         f32,
	m_flOutBytesPerSec:           f32,
	m_flInPacketsPerSec:          f32,
	m_flInBytesPerSec:            f32,
	m_nSendRateBytesPerSecond:    libc.int,
	m_cbPendingUnreliable:        libc.int,
	m_cbPendingReliable:          libc.int,
	m_cbSentUnackedReliable:      libc.int,
	m_usecQueueTime:              Microseconds,
	reserved:                     [16]u32,
}

RealTimeConnectionStatus :: struct {
	m_eState:                    EConnectionState,
	m_nPing:                     libc.int,
	m_flConnectionQualityLocal:  f32,
	m_flConnectionQualityRemote: f32,
	m_flOutPacketsPerSec:        f32,
	m_flOutBytesPerSec:          f32,
	m_flInPacketsPerSec:         f32,
	m_flInBytesPerSec:           f32,
	m_nSendRateBytesPerSecond:   libc.int,
	m_cbPendingUnreliable:       libc.int,
	m_cbPendingReliable:         libc.int,
	m_cbSentUnackedReliable:     libc.int,
	m_usecQueueTime:             Microseconds,
	reserved:                    [16]u32,
}

SteamNetConnectionStatusChangedCallback_t :: struct {
	m_hConn:     HSteamNetConnection,
	m_info:      ConnectionInfo,
	m_eOldState: EConnectionState,
}

Message :: struct {
	m_pData:            rawptr,
	m_cbSize:           libc.int,
	m_conn:             HSteamNetConnection,
	m_identityPeer:     Identity,
	m_nConnUserData:    i64,
	m_usecTimeReceived: Microseconds,
	m_nMessageNumber:   i64,
	m_pfnFreeData:      proc "c" (pMsg: ^Message),
	m_pfnRelease:       proc "c" (pMsg: ^Message),
	m_nChannel:         libc.int,
	m_nFlags:           libc.int,
	m_nUserData:        i64,
	m_idxLane:          u16,
	_pad1__:            u16,
}

GNS_Status_Callback :: proc "c" (info: ^SteamNetConnectionStatusChangedCallback_t)
GNS_Debug_Output_Callback :: proc "c" (nType: libc.int, pszMsg: cstring)

GNS_API :: struct {
	// Mandatory flat API surface.
	Init:                        proc "c" (pIdentity: ^Identity, errMsg: ^DatagramErrMsg) -> bool,
	Kill:                        proc "c" (),
	Sockets_v009:                proc "c" () -> SocketsPtr,
	Utils_v003:                  proc "c" () -> UtilsPtr,
	CreateListenSocketIP:        proc "c" (self: SocketsPtr, localAddress: ^IPAddr, nOptions: libc.int, pOptions: [^]ConfigValue) -> HSteamListenSocket,
	ConnectByIPAddress:          proc "c" (self: SocketsPtr, address: ^IPAddr, nOptions: libc.int, pOptions: [^]ConfigValue) -> HSteamNetConnection,
	RunCallbacks:                proc "c" (self: SocketsPtr),
	CreatePollGroup:             proc "c" (self: SocketsPtr) -> HSteamNetPollGroup,
	DestroyPollGroup:            proc "c" (self: SocketsPtr, hPollGroup: HSteamNetPollGroup) -> bool,
	SetConnectionPollGroup:      proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, hPollGroup: HSteamNetPollGroup) -> bool,
	AcceptConnection:            proc "c" (self: SocketsPtr, hConn: HSteamNetConnection) -> EResult,
	CloseConnection:             proc "c" (self: SocketsPtr, hPeer: HSteamNetConnection, nReason: libc.int, pszDebug: cstring, bEnableLinger: bool) -> bool,
	SendMessageToConnection:     proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, pData: rawptr, cbData: u32, nSendFlags: libc.int, pOutMessageNumber: ^i64) -> EResult,
	CloseListenSocket:           proc "c" (self: SocketsPtr, hSocket: HSteamListenSocket) -> bool,
	ReceiveMessagesOnPollGroup:  proc "c" (self: SocketsPtr, hPollGroup: HSteamNetPollGroup, ppOutMessages: [^]^Message, nMaxMessages: libc.int) -> libc.int,
	ReceiveMessagesOnConnection: proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, ppOutMessages: [^]^Message, nMaxMessages: libc.int) -> libc.int,
	GetConnectionInfo:           proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, pInfo: ^ConnectionInfo) -> bool,
	GetConnectionUserData:       proc "c" (self: SocketsPtr, hConn: HSteamNetConnection) -> i64,
	SetConnectionUserData:       proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, nUserData: i64) -> bool,
	IPAddr_Clear:                proc "c" (self: ^IPAddr),
	IPAddr_ParseString:          proc "c" (self: ^IPAddr, pszStr: cstring) -> bool,
	Message_Release:             proc "c" (self: ^Message),
	Utils_SetGlobalConfigValueInt32: proc "c" (self: UtilsPtr, eValue: ESteamNetworkingConfigValue, val: i32) -> bool,
	Utils_SetGlobalCallback_SteamNetConnectionStatusChanged: proc "c" (self: UtilsPtr, callback: GNS_Status_Callback) -> bool,

	// Optional bindings; loaded when present.
	IPAddr_ToString:             proc "c" (self: ^IPAddr, buf: [^]libc.char, cbBuf: libc.size_t),
	GetQuickConnectionStatus:    proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, pStatus: ^QuickConnectionStatus) -> EResult,
	GetConnectionRealTimeStatus: proc "c" (self: SocketsPtr, hConn: HSteamNetConnection, pStatus: ^RealTimeConnectionStatus, nLanes: libc.int, pLaneStatus: rawptr) -> EResult,
	CreateListenSocketP2P:       proc "c" (self: SocketsPtr, nLocalVirtualPort: libc.int, nOptions: libc.int, pOptions: [^]ConfigValue) -> HSteamListenSocket,
	ConnectP2P:                  proc "c" (self: SocketsPtr, identityRemote: ^Identity, nRemoteVirtualPort: libc.int, nOptions: libc.int, pOptions: [^]ConfigValue) -> HSteamNetConnection,
	Utils_SetGlobalConfigValueFloat: proc "c" (self: UtilsPtr, eValue: ESteamNetworkingConfigValue, val: f32) -> bool,
	Utils_SetGlobalConfigValueString: proc "c" (self: UtilsPtr, eValue: ESteamNetworkingConfigValue, val: cstring) -> bool,
	Utils_SetGlobalConfigValuePtr: proc "c" (self: UtilsPtr, eValue: ESteamNetworkingConfigValue, val: rawptr) -> bool,
	Utils_SetConnectionConfigValueInt32: proc "c" (self: UtilsPtr, hConn: HSteamNetConnection, eValue: ESteamNetworkingConfigValue, val: i32) -> bool,
	Utils_SetConnectionConfigValueFloat: proc "c" (self: UtilsPtr, hConn: HSteamNetConnection, eValue: ESteamNetworkingConfigValue, val: f32) -> bool,
	Utils_SetDebugOutputFunction: proc "c" (self: UtilsPtr, eDetailLevel: libc.int, pfnFunc: GNS_Debug_Output_Callback),
}

// gns_api_load loads the flat GNS C symbols BF_ENet needs. Mandatory symbols
// must resolve; optional symbols are populated when available. Returns a nil
// library and false with api zeroed on failure.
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

	load_symbol :: proc(lib: dynlib.Library, dst: rawptr, symbol: string) -> bool {
		address, found_symbol := dynlib.symbol_address(lib, symbol)
		if !found_symbol || address == nil do return false
		(^rawptr)(dst)^ = address
		return true
	}

	mandatory := [?]struct {
		dst:    rawptr,
		symbol: string,
	}{
		{&api.Init, "GameNetworkingSockets_Init"},
		{&api.Kill, "GameNetworkingSockets_Kill"},
		{&api.Sockets_v009, "SteamAPI_SteamNetworkingSockets_v009"},
		{&api.Utils_v003, "SteamAPI_SteamNetworkingUtils_v003"},
		{&api.CreateListenSocketIP, "SteamAPI_ISteamNetworkingSockets_CreateListenSocketIP"},
		{&api.ConnectByIPAddress, "SteamAPI_ISteamNetworkingSockets_ConnectByIPAddress"},
		{&api.RunCallbacks, "SteamAPI_ISteamNetworkingSockets_RunCallbacks"},
		{&api.CreatePollGroup, "SteamAPI_ISteamNetworkingSockets_CreatePollGroup"},
		{&api.DestroyPollGroup, "SteamAPI_ISteamNetworkingSockets_DestroyPollGroup"},
		{&api.SetConnectionPollGroup, "SteamAPI_ISteamNetworkingSockets_SetConnectionPollGroup"},
		{&api.AcceptConnection, "SteamAPI_ISteamNetworkingSockets_AcceptConnection"},
		{&api.CloseConnection, "SteamAPI_ISteamNetworkingSockets_CloseConnection"},
		{&api.SendMessageToConnection, "SteamAPI_ISteamNetworkingSockets_SendMessageToConnection"},
		{&api.CloseListenSocket, "SteamAPI_ISteamNetworkingSockets_CloseListenSocket"},
		{&api.ReceiveMessagesOnPollGroup, "SteamAPI_ISteamNetworkingSockets_ReceiveMessagesOnPollGroup"},
		{&api.ReceiveMessagesOnConnection, "SteamAPI_ISteamNetworkingSockets_ReceiveMessagesOnConnection"},
		{&api.GetConnectionInfo, "SteamAPI_ISteamNetworkingSockets_GetConnectionInfo"},
		{&api.GetConnectionUserData, "SteamAPI_ISteamNetworkingSockets_GetConnectionUserData"},
		{&api.SetConnectionUserData, "SteamAPI_ISteamNetworkingSockets_SetConnectionUserData"},
		{&api.IPAddr_Clear, "SteamAPI_SteamNetworkingIPAddr_Clear"},
		{&api.IPAddr_ParseString, "SteamAPI_SteamNetworkingIPAddr_ParseString"},
		{&api.Message_Release, "SteamAPI_SteamNetworkingMessage_t_Release"},
		{&api.Utils_SetGlobalConfigValueInt32, "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueInt32"},
		{&api.Utils_SetGlobalCallback_SteamNetConnectionStatusChanged, "SteamAPI_ISteamNetworkingUtils_SetGlobalCallback_SteamNetConnectionStatusChanged"},
	}
	for check in mandatory {
		if !load_symbol(loaded, check.dst, check.symbol) {
			dynlib.unload_library(loaded)
			api^ = {}
			return nil, false
		}
	}

	optional := [?]struct {
		dst:    rawptr,
		symbol: string,
	}{
		{&api.IPAddr_ToString, "SteamAPI_SteamNetworkingIPAddr_ToString"},
		{&api.GetQuickConnectionStatus, "SteamAPI_ISteamNetworkingSockets_GetQuickConnectionStatus"},
		{&api.GetConnectionRealTimeStatus, "SteamAPI_ISteamNetworkingSockets_GetConnectionRealTimeStatus"},
		{&api.CreateListenSocketP2P, "SteamAPI_ISteamNetworkingSockets_CreateListenSocketP2P"},
		{&api.ConnectP2P, "SteamAPI_ISteamNetworkingSockets_ConnectP2P"},
		{&api.Utils_SetGlobalConfigValueFloat, "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueFloat"},
		{&api.Utils_SetGlobalConfigValueString, "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueString"},
		{&api.Utils_SetGlobalConfigValuePtr, "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValuePtr"},
		{&api.Utils_SetConnectionConfigValueInt32, "SteamAPI_ISteamNetworkingUtils_SetConnectionConfigValueInt32"},
		{&api.Utils_SetConnectionConfigValueFloat, "SteamAPI_ISteamNetworkingUtils_SetConnectionConfigValueFloat"},
		{&api.Utils_SetDebugOutputFunction, "SteamAPI_ISteamNetworkingUtils_SetDebugOutputFunction"},
	}
	for check in optional {
		_ = load_symbol(loaded, check.dst, check.symbol)
	}
	return loaded, true
}

// gns_library_available probes whether the GNS library can be loaded and all
// mandatory symbols are present, without initializing GNS.
gns_library_available :: proc(library_path := "") -> bool {
	api: GNS_API
	resolved := library_path
	if len(resolved) == 0 {
		if env_path, has_env := os.lookup_env_alloc(GNS_LIBRARY_ENV, context.temp_allocator); has_env && len(env_path) > 0 {
			resolved = env_path
		}
	}
	library, loaded := gns_api_load(&api, resolved)
	if !loaded do return false
	_ = dynlib.unload_library(library)
	return true
}
