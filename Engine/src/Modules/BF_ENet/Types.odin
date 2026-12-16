// BF_ENet/Types.odin
//
// Transport-independent types, settings and wire helpers for the BF_ENet
// networking layer. The protocol sits on top of a small raw datagram backend
// (`Net_Backend_Interface`): the loopback backend drives deterministic tests,
// while the GNS backend maps the same datagrams onto GameNetworkingSockets.

package BF_ENet

import "base:runtime"
import "core:crypto"
import "core:crypto/chacha20poly1305"
import "core:crypto/ecdh"
import "core:crypto/sha2"
import "core:mem"

// ============================================================================
// Connections, channels and events
// ============================================================================

Net_Connection_ID :: distinct u32
NET_CONNECTION_INVALID :: Net_Connection_ID(0)

Net_Channel :: enum u8 {
	Reliable_Ordered,
	Unreliable_Sequenced,
	Unreliable_Unsequenced,
}

NET_CHANNEL_COUNT :: 3

Net_Role :: enum u8 {
	Server,
	Client,
}

Net_Backend_Kind :: enum u8 {
	Loopback,
	GNS,
	// Explicit non-GNS socket backend carrying the custom BF_ENet protocol over
	// UDP for detached local/dev play and tests when GNS is unavailable.
	UDP,
}

Raw_Peer :: distinct u32
RAW_PEER_INVALID :: Raw_Peer(0)

Net_Error :: enum {
	None,
	Bad_Input,
	Already_Started,
	Not_Listening,
	Connect_Failed,
	Not_Connected,
	Too_Large,
	Backend_Unavailable,
	Send_Failed,
	Out_Of_Memory,
	Resolve_Failed,
	Invalid_Address,
	Protocol_Mismatch,
	Admission_Rejected,
	Backpressure,
	Queue_Full,
	Not_Supported,
}

Net_Disconnect_Reason :: enum u8 {
	None,
	Local_Close,
	Remote_Close,
	Handshake_Timeout,
	Handshake_Rejected,
	Too_Many_Connections,
	Protocol_Error,
	Encryption_Failed,
	Timeout,
	Connect_Failed,
	Protocol_Mismatch,
	Schema_Mismatch,
	Password_Required,
	Server_Full,
	Admission_Timeout,
	Malformed_Packet,
}

Net_Event_Kind :: enum u8 {
	Connected,
	Disconnected,
	Message,
}

Net_Query_Response_Event :: struct {
	connection: Net_Connection_ID,
	// Owned by the caller; free with net_query_response_destroy.
	payload:    []u8,
}

Net_Event :: struct {
	kind:       Net_Event_Kind,
	connection: Net_Connection_ID,
	channel:    Net_Channel,
	reason:     Net_Disconnect_Reason,
	// Owned by the caller for .Message events; free with net_event_destroy or
	// `delete(payload, transport_allocator)`.
	payload:    []u8,
}

Net_Simulation_Settings :: struct {
	// Application-visible fault rates in 0..1. Loopback applies these to its
	// deterministic scheduler; GNS maps them to its fake-packet config when
	// per-connection config bindings are available.
	loss:        f32,
	lag_ms:      u32,
	jitter_ms:   u32,
	reorder:     f32,
	duplicate:   f32,
}

Net_Connection_State :: enum u8 {
	Connecting,
	Connected,
	Closed,
}

Net_Connection_Info :: struct {
	state:                        Net_Connection_State,
	remote_address:               [64]u8,
	remote_address_len:           u8,
	ping_ms:                      i32,
	send_rate_bytes_per_second:   i32,
	pending_unreliable_bytes:     i32,
	pending_reliable_bytes:       i32,
	sent_unacked_reliable_bytes:  i32,
	queued_bytes:                 i32,
	rtt_us:                       i64,
	user_data:                    i64,
}

Net_Transport_Stats :: struct {
	messages_sent:         u64,
	bytes_sent:            u64,
	messages_received:     u64,
	bytes_received:        u64,
	messages_dropped:      u64,
	connections_accepted:  u64,
	connections_rejected:  u64,
	admission_rejections:  u64,
	queries_handled:       u64,
	queries_rate_limited:  u64,
}

Net_Transport_Settings :: struct {
	backend:                 Net_Backend_Kind,
	role:                    Net_Role,
	// Server-side connection cap (handshakes + connected). 0 = uncapped.
	max_connections:         u32,
	// Maximum wire datagram size. Fragmentation keeps every datagram <= mtu.
	mtu:                     u32,
	// Maximum reassembled application message size.
	max_message_size:        u32,
	handshake_retry_ms:      u32,
	handshake_timeout_ms:    u32,
	retransmit_ms:           u32,
	connection_timeout_ms:   u32,
	heartbeat_ms:            u32,
	reassembly_timeout_ms:   u32,
	// Optional pre-shared key mixed into the handshake KDF. When non-nil a
	// peer without the same key cannot complete the handshake.
	pre_shared_key:          []u8,
	// Required when backend == .Loopback.
	loopback_network:        ^Loopback_Network,
	// Optional path/name of the GameNetworkingSockets shared library for the
	// GNS backend. Empty tries the platform default names.
	gns_library:             string,
	// GNS owns encryption/authentication in the production backend. Set true
	// only for explicit local/dev deployments that opt out of encryption.
	gns_allow_unencrypted:   bool,
	// Optional application-level admission handshake.
	admission:               Net_Admission_Settings,
	// Optional server metadata query responder/client framing.
	query:                   Net_Query_Settings,
	// Optional simulated-network faults for editor/dev testing.
	simulation:              Net_Simulation_Settings,
	// Native backend outbound queue caps (0 = backend/library default).
	max_queued_messages:     u32,
	max_queued_bytes:        u32,
}

NET_TRANSPORT_DEFAULT_SETTINGS :: Net_Transport_Settings {
	backend                 = .Loopback,
	role                    = .Server,
	max_connections         = 64,
	mtu                     = 1200,
	max_message_size        = 512 * 1024,
	handshake_retry_ms      = 100,
	handshake_timeout_ms    = 5000,
	retransmit_ms           = 75,
	connection_timeout_ms   = 15000,
	heartbeat_ms            = 1000,
	reassembly_timeout_ms   = 2000,
	max_queued_messages     = 1024,
	max_queued_bytes        = 4 * 1024 * 1024,
}

// ============================================================================
// Raw datagram backend interface
// ============================================================================

Raw_Event_Kind :: enum u8 {
	Peer_Opened,
	Peer_Closed,
	Datagram,
	Message,
}

Raw_Event :: struct {
	kind:     Raw_Event_Kind,
	peer:     Raw_Peer,
	channel:  Net_Channel,
	reason:   Net_Disconnect_Reason,
	// Borrowed, valid until the next poll_event call on the same backend.
	data:     []u8,
}

Net_Backend_Interface :: struct {
	kind:       Net_Backend_Kind,
	impl:       rawptr,
	destroy:    proc(impl: rawptr),
	listen:     proc(impl: rawptr, host: string, port: u16) -> bool,
	connect:    proc(impl: rawptr, host: string, port: u16) -> Raw_Peer,
	poll_event: proc(impl: rawptr, out_event: ^Raw_Event) -> bool,
	send:       proc(impl: rawptr, peer: Raw_Peer, channel: Net_Channel, data: []u8) -> bool,
	close_peer: proc(impl: rawptr, peer: Raw_Peer),
	update:     proc(impl: rawptr, now_ms: u64),
	last_error: proc(impl: rawptr) -> (Net_Error, string),
	connection_info: proc(impl: rawptr, peer: Raw_Peer, out_info: ^Net_Connection_Info) -> bool,
	set_user_data: proc(impl: rawptr, peer: Raw_Peer, value: i64) -> bool,
}

// ============================================================================
// Wire protocol constants and framing
// ============================================================================

NET_WIRE_MAGIC :: u16(0xBFE0)
NET_PROTOCOL_VERSION :: u8(1)
NET_PACKET_HEADER_SIZE :: 4
NET_ENCRYPTED_HEADER_SIZE :: 12
NET_FRAGMENT_HEADER_SIZE :: 18
NET_AEAD_TAG_SIZE :: 16
NET_NONCE_SIZE :: 24
NET_KEY_SIZE :: 32
NET_HANDSHAKE_NONCE_SIZE :: 16
NET_PUBLIC_KEY_SIZE :: 32
NET_ACCEPT_TAG_SIZE :: 16

Net_Packet_Type :: enum u8 {
	Hello  = 1,
	Accept = 2,
	Reject = 3,
	Data   = 4,
}

Net_Inner_Kind :: enum u8 {
	Data_Record = 0,
	Ack         = 1,
	Confirm     = 2,
}

net_put_u16 :: proc(dst: []u8, offset: int, value: u16) {
	dst[offset + 0] = u8(value)
	dst[offset + 1] = u8(value >> 8)
}

net_put_u32 :: proc(dst: []u8, offset: int, value: u32) {
	for i in 0 ..< 4 do dst[offset + i] = u8(value >> (u32(i) * 8))
}

net_put_u64 :: proc(dst: []u8, offset: int, value: u64) {
	for i in 0 ..< 8 do dst[offset + i] = u8(value >> (u64(i) * 8))
}

net_get_u16 :: proc(src: []u8, offset: int) -> u16 {
	return u16(src[offset + 0]) | (u16(src[offset + 1]) << 8)
}

net_get_u32 :: proc(src: []u8, offset: int) -> u32 {
	value: u32
	for i in 0 ..< 4 do value |= u32(src[offset + i]) << (u32(i) * 8)
	return value
}

net_get_u64 :: proc(src: []u8, offset: int) -> u64 {
	value: u64
	for i in 0 ..< 8 do value |= u64(src[offset + i]) << (u64(i) * 8)
	return value
}

net_write_header :: proc(dst: []u8, packet_type: Net_Packet_Type) {
	net_put_u16(dst, 0, NET_WIRE_MAGIC)
	dst[2] = NET_PROTOCOL_VERSION
	dst[3] = u8(packet_type)
}

net_parse_header :: proc(src: []u8) -> (packet_type: Net_Packet_Type, ok: bool) {
	if len(src) < NET_PACKET_HEADER_SIZE do return .Hello, false
	if net_get_u16(src, 0) != NET_WIRE_MAGIC do return .Hello, false
	if src[2] != NET_PROTOCOL_VERSION do return .Hello, false
	t := src[3]
	if t < u8(Net_Packet_Type.Hello) || t > u8(Net_Packet_Type.Data) do return .Hello, false
	return Net_Packet_Type(t), true
}

net_write_nonce :: proc(nonce: ^[NET_NONCE_SIZE]u8, seq: u64) {
	mem.zero(nonce, NET_NONCE_SIZE)
	for i in 0 ..< 8 do nonce[i] = u8(seq >> (u64(i) * 8))
}

// ============================================================================
// Handshake crypto helpers
// ============================================================================

net_derive_session_key :: proc(
	shared: []u8,
	client_nonce: []u8,
	server_nonce: []u8,
	psk: []u8,
) -> [NET_KEY_SIZE]u8 {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, transmute([]u8)string("BFENet-v1"))
	sha2.update(&ctx, shared)
	sha2.update(&ctx, client_nonce)
	sha2.update(&ctx, server_nonce)
	if len(psk) > 0 do sha2.update(&ctx, psk)
	digest: [NET_KEY_SIZE]u8
	sha2.final(&ctx, digest[:])
	return digest
}

net_accept_tag :: proc(key: [NET_KEY_SIZE]u8) -> [NET_ACCEPT_TAG_SIZE]u8 {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, transmute([]u8)string("BFENet-accept"))
	key_copy := key
	sha2.update(&ctx, key_copy[:])
	digest: [32]u8
	sha2.final(&ctx, digest[:])
	tag: [NET_ACCEPT_TAG_SIZE]u8
	copy(tag[:], digest[:NET_ACCEPT_TAG_SIZE])
	crypto.zero_explicit(&digest, size_of(digest))
	return tag
}

net_generate_handshake_keypair :: proc(priv: ^ecdh.Private_Key, public_bytes: ^[NET_PUBLIC_KEY_SIZE]u8) -> bool {
	if !ecdh.private_key_generate(priv, .X25519) do return false
	ecdh.private_key_public_bytes(priv, public_bytes[:])
	return true
}

net_agree_session_key :: proc(
	local_priv: ^ecdh.Private_Key,
	peer_public: []u8,
	client_nonce: []u8,
	server_nonce: []u8,
	psk: []u8,
) -> (key: [NET_KEY_SIZE]u8, ok: bool) {
	if local_priv == nil || len(peer_public) != NET_PUBLIC_KEY_SIZE do return {}, false
	peer_pub: ecdh.Public_Key
	if !ecdh.public_key_set_bytes(&peer_pub, .X25519, peer_public) do return {}, false
	shared: [NET_PUBLIC_KEY_SIZE]u8
	if !ecdh.ecdh(local_priv, &peer_pub, shared[:]) {
		crypto.zero_explicit(&shared, size_of(shared))
		return {}, false
	}
	key = net_derive_session_key(shared[:], client_nonce, server_nonce, psk)
	crypto.zero_explicit(&shared, size_of(shared))
	return key, true
}

// ============================================================================
// AEAD helpers
// ============================================================================

net_seal_packet :: proc(
	aead: ^chacha20poly1305.Context,
	wire: ^[dynamic]u8,
	seq: u64,
	plaintext: []u8,
	allocator: runtime.Allocator,
) -> bool {
	header_size := NET_ENCRYPTED_HEADER_SIZE
	total := header_size + NET_AEAD_TAG_SIZE + len(plaintext)
	resize(wire, total)
	net_write_header(wire^[:], .Data)
	net_put_u64(wire^[:], NET_PACKET_HEADER_SIZE, seq)
	nonce: [NET_NONCE_SIZE]u8
	net_write_nonce(&nonce, seq)
	header := wire^[:header_size]
	tag := wire^[header_size:header_size + NET_AEAD_TAG_SIZE]
	ciphertext := wire^[header_size + NET_AEAD_TAG_SIZE:]
	chacha20poly1305.seal(aead, ciphertext, tag, nonce[:], header, plaintext)
	_ = allocator
	return true
}

net_open_packet :: proc(
	aead: ^chacha20poly1305.Context,
	wire: []u8,
	out_plaintext: ^[dynamic]u8,
) -> bool {
	if len(wire) < NET_ENCRYPTED_HEADER_SIZE + NET_AEAD_TAG_SIZE do return false
	seq := net_get_u64(wire, NET_PACKET_HEADER_SIZE)
	nonce: [NET_NONCE_SIZE]u8
	net_write_nonce(&nonce, seq)
	header := wire[:NET_ENCRYPTED_HEADER_SIZE]
	tag := wire[NET_ENCRYPTED_HEADER_SIZE:NET_ENCRYPTED_HEADER_SIZE + NET_AEAD_TAG_SIZE]
	ciphertext := wire[NET_ENCRYPTED_HEADER_SIZE + NET_AEAD_TAG_SIZE:]
	resize(out_plaintext, len(ciphertext))
	if !chacha20poly1305.open(aead, out_plaintext^[:], nonce[:], header, ciphertext, tag) {
		clear(out_plaintext)
		return false
	}
	return true
}
