// BF_ENet/Admission.odin
//
// Application-level connection admission handshake. GNS (and the loopback
// transport) establish the transport connection first; gameplay is only
// notified with a Connected event after this handshake validates protocol,
// game version, schema hash, password and any custom validator.

package BF_ENet

NET_ADMISSION_WIRE_MAGIC :: u32(0x42464131)
NET_ADMISSION_WIRE_VERSION :: u8(1)
NET_ADMISSION_MAX_STRING :: 256

Net_Admission_State :: enum u8 {
	Disabled = 0,
	Await_Hello,
	Await_Accept,
	Accepted,
	Rejected,
}

Net_Admission_Hello :: struct {
	protocol_version: u32,
	schema_hash:      u64,
	game_version:     string,
	password:         string,
}

Net_Admission_Accept :: struct {
	protocol_version: u32,
	schema_hash:      u64,
}

Net_Admission_Reject :: struct {
	reason:  Net_Disconnect_Reason,
	message: string,
}

Net_Admission_Settings :: struct {
	enabled:          bool,
	protocol_version: u32,
	schema_hash:      u64,
	game_version:     string,
	password:         string,
	// Optional application validator run after the built-in checks.
	validate:         proc(user_data: rawptr, hello: ^Net_Admission_Hello) -> bool,
	validate_user_data: rawptr,
}

net_admission_hello_encode :: proc(dst: ^[dynamic]u8, hello: Net_Admission_Hello) -> bool {
	if dst == nil do return false
	clear(dst)
	resize(dst, 4 + 1 + 4 + 8)
	out := dst^[:]
	net_put_u32(out, 0, NET_ADMISSION_WIRE_MAGIC)
	out[4] = NET_ADMISSION_WIRE_VERSION
	net_put_u32(out, 5, hello.protocol_version)
	net_put_u64(out, 9, hello.schema_hash)
	offset := 17
	if !net_wire_write_string(dst, &offset, hello.game_version, NET_ADMISSION_MAX_STRING) do return false
	if !net_wire_write_string(dst, &offset, hello.password, NET_ADMISSION_MAX_STRING) do return false
	return true
}

net_admission_hello_decode :: proc(payload: []u8) -> (hello: Net_Admission_Hello, ok: bool) {
	if len(payload) < 17 do return {}, false
	if net_get_u32(payload, 0) != NET_ADMISSION_WIRE_MAGIC do return {}, false
	if payload[4] != NET_ADMISSION_WIRE_VERSION do return {}, false
	hello.protocol_version = net_get_u32(payload, 5)
	hello.schema_hash = net_get_u64(payload, 9)
	offset := 17
	hello.game_version, ok = net_wire_read_string(payload, &offset, NET_ADMISSION_MAX_STRING)
	if !ok do return {}, false
	hello.password, ok = net_wire_read_string(payload, &offset, NET_ADMISSION_MAX_STRING)
	if !ok do return {}, false
	if offset != len(payload) do return {}, false
	return hello, true
}

net_admission_accept_encode :: proc(dst: ^[dynamic]u8, accept: Net_Admission_Accept) -> bool {
	if dst == nil do return false
	resize(dst, 4 + 1 + 4 + 8)
	out := dst^[:]
	net_put_u32(out, 0, NET_ADMISSION_WIRE_MAGIC)
	out[4] = NET_ADMISSION_WIRE_VERSION
	net_put_u32(out, 5, accept.protocol_version)
	net_put_u64(out, 9, accept.schema_hash)
	return true
}

net_admission_accept_decode :: proc(payload: []u8) -> (accept: Net_Admission_Accept, ok: bool) {
	if len(payload) != 17 do return {}, false
	if net_get_u32(payload, 0) != NET_ADMISSION_WIRE_MAGIC do return {}, false
	if payload[4] != NET_ADMISSION_WIRE_VERSION do return {}, false
	accept.protocol_version = net_get_u32(payload, 5)
	accept.schema_hash = net_get_u64(payload, 9)
	return accept, true
}

net_admission_reject_encode :: proc(dst: ^[dynamic]u8, reject: Net_Admission_Reject) -> bool {
	if dst == nil do return false
	clear(dst)
	resize(dst, 4 + 1 + 1)
	out := dst^[:]
	net_put_u32(out, 0, NET_ADMISSION_WIRE_MAGIC)
	out[4] = NET_ADMISSION_WIRE_VERSION
	out[5] = u8(reject.reason)
	offset := 6
	return net_wire_write_string(dst, &offset, reject.message, NET_ADMISSION_MAX_STRING)
}

net_admission_reject_decode :: proc(
	payload: []u8,
) -> (reject: Net_Admission_Reject, ok: bool) {
	if len(payload) < 6 do return {}, false
	if net_get_u32(payload, 0) != NET_ADMISSION_WIRE_MAGIC do return {}, false
	if payload[4] != NET_ADMISSION_WIRE_VERSION do return {}, false
	reject.reason = Net_Disconnect_Reason(payload[5])
	if reject.reason == .None do reject.reason = .Handshake_Rejected
	offset := 6
	reject.message, ok = net_wire_read_string(payload, &offset, NET_ADMISSION_MAX_STRING)
	if !ok do return {}, false
	if offset != len(payload) do return {}, false
	return reject, true
}

// net_admission_validate applies the server-side admission policy.
net_admission_validate :: proc(
	settings: ^Net_Admission_Settings,
	hello: ^Net_Admission_Hello,
) -> (ok: bool, reason: Net_Disconnect_Reason, message: string) {
	if settings == nil || hello == nil do return false, .Malformed_Packet, "invalid admission request"
	if hello.protocol_version != settings.protocol_version {
		return false, .Protocol_Mismatch, "protocol version mismatch"
	}
	if len(settings.game_version) > 0 && hello.game_version != settings.game_version {
		return false, .Protocol_Mismatch, "game version mismatch"
	}
	if hello.schema_hash != settings.schema_hash {
		return false, .Schema_Mismatch, "component schema mismatch"
	}
	if len(settings.password) > 0 {
		if len(hello.password) == 0 do return false, .Password_Required, "password required"
		if !net_wire_string_equals_constant_time(hello.password, settings.password) {
			return false, .Password_Required, "invalid password"
		}
	}
	if settings.validate != nil && !settings.validate(settings.validate_user_data, hello) {
		return false, .Handshake_Rejected, "admission rejected by server"
	}
	return true, .None, ""
}
