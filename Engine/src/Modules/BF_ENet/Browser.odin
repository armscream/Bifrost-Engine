// BF_ENet/Browser.odin
//
// Server browser data provider over direct query, LAN discovery and relay
// results. GNS itself is not a server browser; this provider deduplicates
// results by address/port and expires stale entries.

package BF_ENet

import "base:runtime"

Server_Browser_Source :: enum u8 {
	Direct,
	LAN,
	Relay,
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
