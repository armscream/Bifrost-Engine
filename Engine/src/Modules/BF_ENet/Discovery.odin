// BF_ENet/Discovery.odin
//
// LAN discovery using UDP broadcast. Servers answer a small discovery request
// with the same metadata payload used by direct metadata queries; browsers
// collect, deduplicate and expire discovered server entries.

package BF_ENet

import "base:runtime"
import "core:net"
import "core:time"

NET_DISCOVERY_DEFAULT_PORT :: u16(14545)
NET_DISCOVERY_WIRE_MAGIC :: u32(0x42464431)
NET_DISCOVERY_WIRE_VERSION :: u8(1)
NET_DISCOVERY_HEADER_SIZE :: 6
NET_DISCOVERY_BROADCAST :: "255.255.255.255"
NET_DISCOVERY_REQUEST_INTERVAL_MS :: u64(1000)
NET_DISCOVERY_DEFAULT_TTL_MS :: u64(10000)
NET_DISCOVERY_MAX_PACKET :: 2048

Net_Discovery_Kind :: enum u8 {
	Request  = 1,
	Response = 2,
}

lan_discovery_encode_request :: proc(dst: ^[dynamic]u8) -> bool {
	if dst == nil do return false
	resize(dst, NET_DISCOVERY_HEADER_SIZE)
	out := dst^[:]
	net_put_u32(out, 0, NET_DISCOVERY_WIRE_MAGIC)
	out[4] = NET_DISCOVERY_WIRE_VERSION
	out[5] = u8(Net_Discovery_Kind.Request)
	return true
}

lan_discovery_decode_request :: proc(payload: []u8) -> bool {
	if len(payload) != NET_DISCOVERY_HEADER_SIZE do return false
	if net_get_u32(payload, 0) != NET_DISCOVERY_WIRE_MAGIC do return false
	if payload[4] != NET_DISCOVERY_WIRE_VERSION do return false
	return Net_Discovery_Kind(payload[5]) == .Request
}

lan_discovery_encode_response :: proc(dst: ^[dynamic]u8, meta: Net_Server_Metadata) -> bool {
	if dst == nil do return false
	encoded_meta: [dynamic]u8
	defer delete(encoded_meta)
	if !server_query_encode_response(&encoded_meta, meta) do return false
	resize(dst, NET_DISCOVERY_HEADER_SIZE + len(encoded_meta))
	out := dst^[:]
	net_put_u32(out, 0, NET_DISCOVERY_WIRE_MAGIC)
	out[4] = NET_DISCOVERY_WIRE_VERSION
	out[5] = u8(Net_Discovery_Kind.Response)
	if len(encoded_meta) > 0 do copy(out[NET_DISCOVERY_HEADER_SIZE:], encoded_meta[:])
	return true
}

lan_discovery_decode_response :: proc(
	payload: []u8,
	allocator: runtime.Allocator,
) -> (meta: Net_Server_Metadata, ok: bool) {
	if len(payload) <= NET_DISCOVERY_HEADER_SIZE do return {}, false
	if net_get_u32(payload, 0) != NET_DISCOVERY_WIRE_MAGIC do return {}, false
	if payload[4] != NET_DISCOVERY_WIRE_VERSION do return {}, false
	if Net_Discovery_Kind(payload[5]) != .Response do return {}, false
	return server_query_decode_response(payload[NET_DISCOVERY_HEADER_SIZE:], allocator)
}

Lan_Discovery_Server :: struct {
	allocator:       runtime.Allocator,
	socket:          net.UDP_Socket,
	socket_open:     bool,
	discovery_port:  u16,
	metadata:        Net_Server_Metadata,
	query_scratch:   [dynamic]u8,
	packet_scratch:  [dynamic]u8,
	window_start_ms: u64,
	window_count:    u32,
	max_per_second:  u32,
}

lan_discovery_server_init :: proc(
	server: ^Lan_Discovery_Server,
	game_port: u16,
	metadata: Net_Server_Metadata,
	discovery_port: u16 = NET_DISCOVERY_DEFAULT_PORT,
	allocator: runtime.Allocator = context.allocator,
) -> bool {
	if server == nil || allocator.procedure == nil do return false
	if server.socket_open do return false
	meta, cloned := net_server_metadata_clone(metadata, allocator)
	if !cloned do return false
	if meta.port == 0 do meta.port = game_port

	socket, bind_err := net.make_bound_udp_socket(net.IP4_Any, int(discovery_port))
	if bind_err != nil {
		net_server_metadata_destroy(&meta, allocator)
		return false
	}
	_ = net.set_option(socket, .Reuse_Address, true)
	_ = net.set_option(socket, .Broadcast, true)
	if set_err := net.set_blocking(socket, false); set_err != nil {
		_ = net.set_option(socket, .Receive_Timeout, time.Millisecond)
	}
	server^ = Lan_Discovery_Server{
		allocator      = allocator,
		socket         = socket,
		socket_open    = true,
		discovery_port = discovery_port,
		metadata       = meta,
		query_scratch  = make([dynamic]u8, 0, 64, allocator),
		packet_scratch = make([dynamic]u8, 0, 512, allocator),
		max_per_second = 32,
	}
	return true
}

lan_discovery_server_destroy :: proc(server: ^Lan_Discovery_Server) {
	if server == nil do return
	if server.socket_open {
		net.close(server.socket)
		server.socket_open = false
	}
	if len(server.metadata.server_name) > 0 || len(server.metadata.map_key) > 0 ||
	   len(server.metadata.game_version) > 0 || len(server.metadata.rules) > 0 {
		net_server_metadata_destroy(&server.metadata, server.allocator)
	}
	delete(server.query_scratch)
	delete(server.packet_scratch)
	server^ = {}
}

// lan_discovery_server_set_metadata replaces the metadata returned to probes.
// Used by the owning server to keep player counts and settings current.
lan_discovery_server_set_metadata :: proc(
	server: ^Lan_Discovery_Server,
	metadata: Net_Server_Metadata,
) -> bool {
	if server == nil || !server.socket_open do return false
	cloned, ok := net_server_metadata_clone(metadata, server.allocator)
	if !ok do return false
	if cloned.port == 0 do cloned.port = server.metadata.port
	old := server.metadata
	server.metadata = cloned
	net_server_metadata_destroy(&old, server.allocator)
	return true
}

lan_discovery_server_update :: proc(server: ^Lan_Discovery_Server, now_ms: u64) -> int {
	if server == nil || !server.socket_open do return 0
	handled := 0
	buffer: [NET_DISCOVERY_MAX_PACKET]u8
	for _ in 0 ..< 16 {
		length, from, recv_err := net.recv_udp(server.socket, buffer[:])
		if recv_err != nil || length <= 0 do break
		payload := buffer[:length]
		if !lan_discovery_decode_request(payload) do continue
		if server.max_per_second > 0 {
			if server.window_start_ms == 0 || now_ms >= server.window_start_ms + 1000 {
				server.window_start_ms = now_ms
				server.window_count = 0
			}
			if server.window_count >= server.max_per_second {
				continue
			}
			server.window_count += 1
		}
		if !lan_discovery_encode_response(&server.packet_scratch, server.metadata) do continue
		_, _ = net.send_udp(server.socket, server.packet_scratch[:], from)
		handled += 1
	}
	return handled
}

Lan_Browser_Entry :: struct {
	host:         string,
	address:      net.Address,
	game_port:    u16,
	metadata:     Net_Server_Metadata,
	last_seen_ms: u64,
}

Lan_Browser :: struct {
	allocator:       runtime.Allocator,
	socket:          net.UDP_Socket,
	socket_open:     bool,
	discovery_port:  u16,
	entries:         [dynamic]Lan_Browser_Entry,
	probe_scratch:   [dynamic]u8,
	last_probe_ms:   u64,
	has_probed:      bool,
	probe_interval_ms: u64,
	ttl_ms:          u64,
}

lan_browser_init :: proc(
	browser: ^Lan_Browser,
	discovery_port: u16 = NET_DISCOVERY_DEFAULT_PORT,
	allocator: runtime.Allocator = context.allocator,
) -> bool {
	if browser == nil || allocator.procedure == nil do return false
	if browser.socket_open do return false
	socket, bind_err := net.make_bound_udp_socket(net.IP4_Any, 0)
	if bind_err != nil do return false
	_ = net.set_option(socket, .Broadcast, true)
	if set_err := net.set_blocking(socket, false); set_err != nil {
		_ = net.set_option(socket, .Receive_Timeout, time.Millisecond)
	}
	browser^ = Lan_Browser{
		allocator         = allocator,
		socket            = socket,
		socket_open       = true,
		discovery_port    = discovery_port,
		entries           = make([dynamic]Lan_Browser_Entry, 0, 8, allocator),
		probe_scratch     = make([dynamic]u8, 0, 32, allocator),
		probe_interval_ms = NET_DISCOVERY_REQUEST_INTERVAL_MS,
		ttl_ms            = NET_DISCOVERY_DEFAULT_TTL_MS,
	}
	return true
}

lan_browser_destroy :: proc(browser: ^Lan_Browser) {
	if browser == nil do return
	if browser.socket_open {
		net.close(browser.socket)
		browser.socket_open = false
	}
	for &entry in browser.entries {
		if len(entry.host) > 0 do delete(entry.host, browser.allocator)
		net_server_metadata_destroy(&entry.metadata, browser.allocator)
	}
	delete(browser.entries)
	delete(browser.probe_scratch)
	browser^ = {}
}

// lan_browser_probe broadcasts a discovery request. Call periodically from
// the browser update loop; now_ms enforces the probe interval unless force.
lan_browser_probe :: proc(browser: ^Lan_Browser, now_ms: u64, force := false) -> bool {
	if browser == nil || !browser.socket_open do return false
	if !force && browser.has_probed && now_ms < browser.last_probe_ms + browser.probe_interval_ms {
		return false
	}
	if !lan_discovery_encode_request(&browser.probe_scratch) do return false
	broadcast := net.Endpoint{
		address = net.IP4_Address{255, 255, 255, 255},
		port    = int(browser.discovery_port),
	}
	_, send_err := net.send_udp(browser.socket, browser.probe_scratch[:], broadcast)
	if send_err != nil {
		loopback := net.Endpoint{
			address = net.IP4_Loopback,
			port    = int(browser.discovery_port),
		}
		_, _ = net.send_udp(browser.socket, browser.probe_scratch[:], loopback)
	}
	browser.last_probe_ms = now_ms
	browser.has_probed = true
	return true
}

@(private = "file")
lan_browser_remove_at :: proc(browser: ^Lan_Browser, index: int) {
	if browser == nil || index < 0 || index >= len(browser.entries) do return
	entry := browser.entries[index]
	if len(entry.host) > 0 do delete(entry.host, browser.allocator)
	net_server_metadata_destroy(&entry.metadata, browser.allocator)
	last := len(browser.entries) - 1
	if index != last do browser.entries[index] = browser.entries[last]
	resize(&browser.entries, last)
}

lan_browser_ingest_response :: proc(
	browser: ^Lan_Browser,
	from_address: net.Address,
	payload: []u8,
	now_ms: u64,
) -> bool {
	if browser == nil || len(payload) == 0 do return false
	meta, decoded := lan_discovery_decode_response(payload, browser.allocator)
	if !decoded do return false

	host := net.address_to_string_allocator(from_address, browser.allocator)
	game_port := meta.port
	existing_index := -1
	for &entry, i in browser.entries {
		if entry.game_port == game_port && entry.host == host {
			existing_index = i
			break
		}
	}
	if existing_index >= 0 {
		delete(host, browser.allocator)
		entry := &browser.entries[existing_index]
		net_server_metadata_destroy(&entry.metadata, browser.allocator)
		entry.metadata = meta
		entry.address = from_address
		entry.last_seen_ms = now_ms
		return true
	}
	append(&browser.entries, Lan_Browser_Entry{
		host         = host,
		address      = from_address,
		game_port    = game_port,
		metadata     = meta,
		last_seen_ms = now_ms,
	})
	return true
}

lan_browser_update :: proc(browser: ^Lan_Browser, now_ms: u64) -> int {
	if browser == nil || !browser.socket_open do return 0
	received := 0
	buffer: [NET_DISCOVERY_MAX_PACKET]u8
	for _ in 0 ..< 32 {
		length, from, recv_err := net.recv_udp(browser.socket, buffer[:])
		if recv_err != nil || length <= 0 do break
		if lan_browser_ingest_response(browser, from.address, buffer[:length], now_ms) {
			received += 1
		}
	}
	if browser.ttl_ms > 0 {
		index := 0
		for index < len(browser.entries) {
			if now_ms >= browser.entries[index].last_seen_ms + browser.ttl_ms {
				lan_browser_remove_at(browser, index)
				continue
			}
			index += 1
		}
	}
	return received
}

lan_browser_count :: proc(browser: ^Lan_Browser) -> int {
	if browser == nil do return 0
	return len(browser.entries)
}

lan_browser_entries :: proc(browser: ^Lan_Browser) -> []Lan_Browser_Entry {
	if browser == nil do return nil
	return browser.entries[:]
}
