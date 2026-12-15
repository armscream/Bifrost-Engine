// BF_ENet/Browser.odin
//
// Server browser data provider over direct query, LAN discovery and relay
// results. GNS itself is not a server browser; this provider deduplicates
// results by address/port and expires stale entries.

package BF_ENet

import "base:runtime"
import "core:strings"

Server_Browser_Source :: enum u8 {
	Direct,
	LAN,
	Relay,
}

Server_Browser_Source_Filter :: bit_set[Server_Browser_Source]

Server_Browser_Filter :: struct {
	query:         string,
	map_key:       string,
	sources:       Server_Browser_Source_Filter,
	hide_full:     bool,
	hide_password: bool,
}

Server_Browser_Sort :: enum u8 {
	Name,
	Players,
	Ping,
	Source,
	Recent,
}

Server_Browser_Row :: struct {
	index: int,
	entry: ^Server_Browser_Entry,
}

Server_Browser_Entry :: struct {
	address:      string,
	port:         u16,
	metadata:     Net_Server_Metadata,
	source:       Server_Browser_Source,
	last_seen_ms: u64,
	ping_ms:      u32,
}

Server_Browser :: struct {
	allocator: runtime.Allocator,
	entries:   [dynamic]Server_Browser_Entry,
	ttl_ms:    u64,
}

server_browser_init :: proc(
	browser: ^Server_Browser,
	ttl_ms: u64 = NET_DISCOVERY_DEFAULT_TTL_MS,
	allocator: runtime.Allocator = context.allocator,
) -> bool {
	if browser == nil || allocator.procedure == nil do return false
	if browser.allocator.procedure != nil do return false
	browser^ = Server_Browser{
		allocator = allocator,
		entries   = make([dynamic]Server_Browser_Entry, 0, 8, allocator),
		ttl_ms    = ttl_ms,
	}
	return true
}

server_browser_destroy :: proc(browser: ^Server_Browser) {
	if browser == nil || browser.allocator.procedure == nil do return
	for &entry in browser.entries {
		if len(entry.address) > 0 do delete(entry.address, browser.allocator)
		net_server_metadata_destroy(&entry.metadata, browser.allocator)
	}
	delete(browser.entries)
	browser^ = {}
}

@(private = "file")
server_browser_remove_at :: proc(browser: ^Server_Browser, index: int) {
	if browser == nil || index < 0 || index >= len(browser.entries) do return
	entry := browser.entries[index]
	if len(entry.address) > 0 do delete(entry.address, browser.allocator)
	net_server_metadata_destroy(&entry.metadata, browser.allocator)
	last := len(browser.entries) - 1
	if index != last do browser.entries[index] = browser.entries[last]
	resize(&browser.entries, last)
}

server_browser_find :: proc(
	browser: ^Server_Browser,
	address: string,
	port: u16,
) -> ^Server_Browser_Entry {
	if browser == nil do return nil
	for &entry in browser.entries {
		if entry.port == port && entry.address == address do return &entry
	}
	return nil
}

server_browser_upsert :: proc(
	browser: ^Server_Browser,
	address: string,
	port: u16,
	metadata: Net_Server_Metadata,
	source: Server_Browser_Source,
	now_ms: u64,
	ping_ms: u32 = 0,
) -> bool {
	if browser == nil || len(address) == 0 || port == 0 do return false
	cloned_meta, meta_ok := net_server_metadata_clone(metadata, browser.allocator)
	if !meta_ok do return false
	if existing := server_browser_find(browser, address, port); existing != nil {
		net_server_metadata_destroy(&existing.metadata, browser.allocator)
		existing.metadata = cloned_meta
		existing.source = source
		existing.last_seen_ms = now_ms
		existing.ping_ms = ping_ms
		return true
	}
	host_copy := make([]u8, len(address), browser.allocator)
	copy(host_copy, transmute([]u8)address)
	append(&browser.entries, Server_Browser_Entry{
		address      = string(host_copy),
		port         = port,
		metadata     = cloned_meta,
		source       = source,
		last_seen_ms = now_ms,
		ping_ms      = ping_ms,
	})
	return true
}

server_browser_apply_query_response :: proc(
	browser: ^Server_Browser,
	address: string,
	port: u16,
	payload: []u8,
	source: Server_Browser_Source,
	now_ms: u64,
) -> bool {
	if browser == nil do return false
	meta, decoded := server_query_decode_response(payload, browser.allocator)
	if !decoded do return false
	defer net_server_metadata_destroy(&meta, browser.allocator)
	return server_browser_upsert(browser, address, port, meta, source, now_ms)
}

server_browser_apply_lan :: proc(
	browser: ^Server_Browser,
	lan: ^Lan_Browser,
	now_ms: u64,
) -> int {
	if browser == nil || lan == nil do return 0
	applied := 0
	for &entry in lan.entries {
		if server_browser_upsert(
			browser, entry.host, entry.game_port, entry.metadata, .LAN, now_ms,
		) {
			applied += 1
		}
	}
	return applied
}

server_browser_remove_expired :: proc(browser: ^Server_Browser, now_ms: u64) -> int {
	if browser == nil || browser.ttl_ms == 0 do return 0
	removed := 0
	index := 0
	for index < len(browser.entries) {
		if now_ms >= browser.entries[index].last_seen_ms + browser.ttl_ms {
			server_browser_remove_at(browser, index)
			removed += 1
			continue
		}
		index += 1
	}
	return removed
}

server_browser_count :: proc(browser: ^Server_Browser) -> int {
	if browser == nil do return 0
	return len(browser.entries)
}

server_browser_entries :: proc(browser: ^Server_Browser) -> []Server_Browser_Entry {
	if browser == nil do return nil
	return browser.entries[:]
}

server_browser_source_name :: proc(source: Server_Browser_Source) -> string {
	switch source {
	case .Direct: return "Direct"
	case .LAN:    return "LAN"
	case .Relay:  return "Relay"
	}
	return "Unknown"
}

@(private = "file")
server_browser_contains_fold :: proc(haystack, needle: string) -> bool {
	if len(needle) == 0 do return true
	if len(needle) > len(haystack) do return false
	for start in 0 ..= len(haystack) - len(needle) {
		matched := true
		for i in 0 ..< len(needle) {
			a := haystack[start + i]
			b := needle[i]
			if a >= 'A' && a <= 'Z' do a += 'a' - 'A'
			if b >= 'A' && b <= 'Z' do b += 'a' - 'A'
			if a != b {
				matched = false
				break
			}
		}
		if matched do return true
	}
	return false
}

server_browser_matches :: proc(entry: ^Server_Browser_Entry, filter: Server_Browser_Filter) -> bool {
	if entry == nil do return false
	if card(filter.sources) > 0 && !(entry.source in filter.sources) do return false
	if filter.hide_full && entry.metadata.max_players > 0 &&
	   entry.metadata.player_count >= entry.metadata.max_players {
		return false
	}
	if filter.hide_password && entry.metadata.password_required do return false
	if len(filter.map_key) > 0 && !strings.equal_fold(entry.metadata.map_key, filter.map_key) {
		return false
	}
	if len(filter.query) > 0 {
		if server_browser_contains_fold(entry.metadata.server_name, filter.query) ||
		   server_browser_contains_fold(entry.metadata.map_key, filter.query) ||
		   server_browser_contains_fold(entry.address, filter.query) {
			return true
		}
		return false
	}
	return true
}

@(private = "file")
server_browser_compare_fold :: proc(a, b: string) -> int {
	n := min(len(a), len(b))
	for i in 0 ..< n {
		x := a[i]
		y := b[i]
		if x >= 'A' && x <= 'Z' do x += 'a' - 'A'
		if y >= 'A' && y <= 'Z' do y += 'a' - 'A'
		if x < y do return -1
		if x > y do return 1
	}
	if len(a) < len(b) do return -1
	if len(a) > len(b) do return 1
	return 0
}

@(private = "file")
server_browser_row_less :: proc(a, b: Server_Browser_Row, order: Server_Browser_Sort) -> bool {
	ae := a.entry^
	be := b.entry^
	switch order {
	case .Name:
		if cmp := server_browser_compare_fold(ae.metadata.server_name, be.metadata.server_name); cmp != 0 {
			return cmp < 0
		}
	case .Players:
		if ae.metadata.player_count != be.metadata.player_count {
			return ae.metadata.player_count > be.metadata.player_count
		}
	case .Ping:
		if ae.ping_ms != be.ping_ms do return ae.ping_ms < be.ping_ms
	case .Source:
		if ae.source != be.source do return u8(ae.source) < u8(be.source)
	case .Recent:
		if ae.last_seen_ms != be.last_seen_ms do return ae.last_seen_ms > be.last_seen_ms
	}
	if ae.port != be.port do return ae.port < be.port
	return ae.address < be.address
}

// server_browser_build_rows filters and sorts the current entries into a caller
// owned row list. Rows point into browser.entries, so they are valid until the
// browser is mutated.
server_browser_build_rows :: proc(
	browser: ^Server_Browser,
	filter: Server_Browser_Filter,
	order: Server_Browser_Sort,
	out: ^[dynamic]Server_Browser_Row,
) -> int {
	if browser == nil || out == nil do return 0
	clear(out)
	for &entry, index in browser.entries {
		if !server_browser_matches(&entry, filter) do continue
		append(out, Server_Browser_Row{index = index, entry = &entry})
	}
	for i in 1 ..< len(out) {
		current := out[i]
		j := i
		for j > 0 && server_browser_row_less(current, out[j - 1], order) {
			out[j] = out[j - 1]
			j -= 1
		}
		out[j] = current
	}
	return len(out)
}

// server_browser_upsert_direct adds or refreshes a direct-connect address in the
// browser. The caller supplies metadata when a query response already exists;
// otherwise the host name is shown as the display name.
server_browser_upsert_direct :: proc(
	browser: ^Server_Browser,
	host: string,
	port: u16,
	metadata: Net_Server_Metadata = {},
	now_ms: u64,
) -> bool {
	if browser == nil || len(host) == 0 || port == 0 do return false
	meta := metadata
	if len(meta.server_name) == 0 do meta.server_name = host
	meta.port = port
	return server_browser_upsert(browser, host, port, meta, .Direct, now_ms)
}

server_browser_add_direct_endpoint :: proc(
	browser: ^Server_Browser,
	endpoint_text: string,
	now_ms: u64,
	default_port: u16 = 0,
) -> bool {
	host, port, ok := net_parse_host_port(endpoint_text, default_port)
	if !ok do return false
	return server_browser_upsert_direct(browser, host, port, {}, now_ms)
}
