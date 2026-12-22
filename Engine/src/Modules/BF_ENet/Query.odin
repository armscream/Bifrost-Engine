// BF_ENet/Query.odin
//
// Server metadata/query codec and transport settings. Queries use the BF_ENet
// control frame path, separate from BF_REP snapshot state, so a browser or LAN
// probe can ask a server for metadata without opening a gameplay session.

package BF_ENet

import "base:runtime"

NET_QUERY_PROTOCOL_VERSION :: u32(1)
NET_QUERY_WIRE_MAGIC :: u32(0x42465131)
NET_QUERY_MAX_STRING :: 160
NET_SERVER_METADATA_MAX_STRING :: 160
NET_QUERY_MAX_RULES :: 512

Net_Server_Metadata :: struct {
	server_name:       string,
	map_key:           string,
	game_version:      string,
	rules:             string,
	protocol_version:  u32,
	schema_hash:       u64,
	player_count:      u32,
	max_players:       u32,
	password_required: bool,
	port:              u16,
}

Net_Query_Settings :: struct {
	enabled:                bool,
	rate_limit_per_second:  u32,
	metadata:               Net_Server_Metadata,
}

net_server_metadata_clone :: proc(
	meta: Net_Server_Metadata,
	allocator: runtime.Allocator,
) -> (out: Net_Server_Metadata, ok: bool) {
	if allocator.procedure == nil do return {}, false
	out = meta
	out.server_name = len(meta.server_name) > 0 ? clone_string(meta.server_name, allocator) : ""
	out.map_key = len(meta.map_key) > 0 ? clone_string(meta.map_key, allocator) : ""
	out.game_version = len(meta.game_version) > 0 ? clone_string(meta.game_version, allocator) : ""
	out.rules = len(meta.rules) > 0 ? clone_string(meta.rules, allocator) : ""
	return out, true
}

net_server_metadata_destroy :: proc(meta: ^Net_Server_Metadata, allocator: runtime.Allocator) {
	if meta == nil do return
	if len(meta.server_name) > 0 do delete(meta.server_name, allocator)
	if len(meta.map_key) > 0 do delete(meta.map_key, allocator)
	if len(meta.game_version) > 0 do delete(meta.game_version, allocator)
	if len(meta.rules) > 0 do delete(meta.rules, allocator)
	meta^ = {}
}

@(private = "file")
clone_string :: proc(text: string, allocator: runtime.Allocator) -> string {
	data := make([]u8, len(text), allocator)
	copy(data, transmute([]u8)text)
	return string(data)
}

server_query_encode_request :: proc(
	dst: ^[dynamic]u8,
	protocol_version := NET_QUERY_PROTOCOL_VERSION,
) -> bool {
	if dst == nil do return false
	resize(dst, 4 + 4)
	out := dst^[:]
	net_put_u32(out, 0, NET_QUERY_WIRE_MAGIC)
	net_put_u32(out, 4, protocol_version)
	return true
}

server_query_decode_request :: proc(payload: []u8) -> (protocol_version: u32, ok: bool) {
	if len(payload) != 8 do return 0, false
	if net_get_u32(payload, 0) != NET_QUERY_WIRE_MAGIC do return 0, false
	return net_get_u32(payload, 4), true
}

server_query_encode_response :: proc(
	dst: ^[dynamic]u8,
	meta: Net_Server_Metadata,
) -> bool {
	if dst == nil do return false
	if len(meta.rules) > NET_QUERY_MAX_RULES do return false
	clear(dst)
	resize(dst, 4 + 4 + 8 + 4 + 4 + 1 + 2)
	out := dst^[:]
	net_put_u32(out, 0, NET_QUERY_WIRE_MAGIC)
	net_put_u32(out, 4, meta.protocol_version)
	net_put_u64(out, 8, meta.schema_hash)
	net_put_u32(out, 16, meta.player_count)
	net_put_u32(out, 20, meta.max_players)
	out[24] = meta.password_required ? 1 : 0
	net_put_u16(out, 25, meta.port)
	offset := 27
	if !net_wire_write_string(dst, &offset, meta.server_name, NET_SERVER_METADATA_MAX_STRING) do return false
	if !net_wire_write_string(dst, &offset, meta.map_key, NET_SERVER_METADATA_MAX_STRING) do return false
	if !net_wire_write_string(dst, &offset, meta.game_version, NET_SERVER_METADATA_MAX_STRING) do return false
	if !net_wire_write_string(dst, &offset, meta.rules, NET_QUERY_MAX_RULES) do return false
	return true
}

server_query_decode_response :: proc(
	payload: []u8,
	allocator: runtime.Allocator,
) -> (meta: Net_Server_Metadata, ok: bool) {
	if len(payload) < 27 do return {}, false
	if net_get_u32(payload, 0) != NET_QUERY_WIRE_MAGIC do return {}, false
	meta.protocol_version = net_get_u32(payload, 4)
	meta.schema_hash = net_get_u64(payload, 8)
	meta.player_count = net_get_u32(payload, 16)
	meta.max_players = net_get_u32(payload, 20)
	meta.password_required = payload[24] != 0
	meta.port = net_get_u16(payload, 25)
	offset := 27
	server_name, ok_name := net_wire_read_string(payload, &offset, NET_SERVER_METADATA_MAX_STRING)
	if !ok_name do return {}, false
	map_key, ok_map := net_wire_read_string(payload, &offset, NET_SERVER_METADATA_MAX_STRING)
	if !ok_map do return {}, false
	game_version, ok_game := net_wire_read_string(payload, &offset, NET_SERVER_METADATA_MAX_STRING)
	if !ok_game do return {}, false
	rules, ok_rules := net_wire_read_string(payload, &offset, NET_QUERY_MAX_RULES)
	if !ok_rules || offset != len(payload) do return {}, false

	if allocator.procedure == nil do return {}, false
	meta.server_name = clone_string(server_name, allocator)
	meta.map_key = clone_string(map_key, allocator)
	meta.game_version = clone_string(game_version, allocator)
	meta.rules = clone_string(rules, allocator)
	return meta, true
}
