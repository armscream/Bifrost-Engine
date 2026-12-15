// BF_ENet/Protocol.odin
//
// Shared wire helpers for BF_ENet's application-level control frames
// (admission and server metadata queries). The frame envelope is only used
// when a transport enables admission or query framing; the legacy loopback
// test transport keeps raw payload compatibility otherwise.

package BF_ENet

import "base:runtime"

NET_FRAME_MAGIC :: u16(0xBFF1)
NET_FRAME_HEADER_SIZE :: 3

Net_Frame_Kind :: enum u8 {
	Data             = 1,
	Admission_Hello  = 2,
	Admission_Accept = 3,
	Admission_Reject = 4,
	Query_Request    = 5,
	Query_Response   = 6,
}

net_frame_encode :: proc(dst: ^[dynamic]u8, kind: Net_Frame_Kind, payload: []u8) -> bool {
	if dst == nil do return false
	resize(dst, NET_FRAME_HEADER_SIZE + len(payload))
	out := dst[:]
	net_put_u16(out, 0, NET_FRAME_MAGIC)
	out[2] = u8(kind)
	if len(payload) > 0 do copy(out[NET_FRAME_HEADER_SIZE:], payload)
	return true
}

net_frame_decode :: proc(frame: []u8) -> (kind: Net_Frame_Kind, payload: []u8, ok: bool) {
	if len(frame) < NET_FRAME_HEADER_SIZE do return .Data, nil, false
	if net_get_u16(frame, 0) != NET_FRAME_MAGIC do return .Data, nil, false
	raw_kind := frame[2]
	if raw_kind < u8(Net_Frame_Kind.Data) || raw_kind > u8(Net_Frame_Kind.Query_Response) {
		return .Data, nil, false
	}
	return Net_Frame_Kind(raw_kind), frame[NET_FRAME_HEADER_SIZE:], true
}

// net_wire_write_string writes a 16-bit length-prefixed UTF-8 string.
net_wire_write_string :: proc(
	dst: ^[dynamic]u8,
	offset: ^int,
	text: string,
	max_len: int,
) -> bool {
	if dst == nil || offset == nil do return false
	if len(text) > max_len || len(text) > 0xFFFF do return false
	start := offset^
	resize(dst, start + 2 + len(text))
	net_put_u16(dst^[:], start, u16(len(text)))
	if len(text) > 0 do copy(dst^[start + 2:], transmute([]u8)text)
	offset^ = start + 2 + len(text)
	return true
}

net_wire_read_string :: proc(
	src: []u8,
	offset: ^int,
	max_len: int,
) -> (text: string, ok: bool) {
	if offset == nil || offset^ < 0 || offset^ + 2 > len(src) do return "", false
	length := int(net_get_u16(src, offset^))
	start := offset^ + 2
	if length > max_len || start + length > len(src) do return "", false
	text = string(src[start:start + length])
	offset^ = start + length
	return text, true
}

// net_wire_write_i64 / read_i64 are used by metadata responses.
net_wire_put_bytes :: proc(dst: ^[dynamic]u8, offset: ^int, data: []u8) -> bool {
	if dst == nil || offset == nil do return false
	resize(dst, offset^ + len(data))
	if len(data) > 0 do copy(dst^[offset^:], data)
	offset^ += len(data)
	return true
}

net_wire_get_bytes :: proc(src: []u8, offset: ^int, length: int) -> (data: []u8, ok: bool) {
	if offset == nil || offset^ < 0 || length < 0 || offset^ + length > len(src) do return nil, false
	data = src[offset^:offset^ + length]
	offset^ += length
	return data, true
}

net_wire_string_equals_constant_time :: proc(a, b: string) -> bool {
	if len(a) != len(b) do return false
	diff := u8(0)
	for i in 0 ..< len(a) do diff |= a[i] ~ b[i]
	return diff == 0
}

