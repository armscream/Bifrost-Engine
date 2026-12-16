// BF_ENet/Endpoint.odin
//
// Direct connection endpoint parsing and DNS resolution helpers. Supports
// host:port, [IPv6]:port, bare IPv4/IPv6 and hostnames (IPv4 preferred, then
// IPv6) and produces clear errors for invalid or unresolvable input.

package BF_ENet

import "base:runtime"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"

@(private = "file")
net_parse_host_text_valid :: proc(host: string) -> bool {
	if len(host) == 0 do return false
	for r in host {
		if r <= ' ' do return false
	}
	return true
}

// net_parse_host_port splits a host:port string. A missing port uses
// default_port. Hostnames and bare IPv4/IPv6 literals are accepted.
net_parse_host_port :: proc(text: string, default_port: u16 = 0) -> (host: string, port: u16, ok: bool) {
	trimmed := strings.trim_space(text)
	if len(trimmed) == 0 do return "", default_port, false
	host = trimmed
	port = default_port

	if trimmed[0] == '[' {
		close := strings.index_byte(trimmed, ']')
		if close <= 1 do return "", default_port, false
		host = trimmed[1:close]
		if close + 1 < len(trimmed) {
			if trimmed[close + 1] != ':' do return "", default_port, false
			parsed, parsed_ok := net_parse_port_text(trimmed[close + 2:])
			if !parsed_ok do return "", default_port, false
			port = parsed
		}
		if !net_parse_host_text_valid(host) do return "", default_port, false
		return host, port, port != 0 || default_port != 0
	}

	colon_count := strings.count(trimmed, ":")
	if colon_count == 1 {
		colon := strings.index_byte(trimmed, ':')
		host = trimmed[:colon]
		parsed, parsed_ok := net_parse_port_text(trimmed[colon + 1:])
		if !parsed_ok do return "", default_port, false
		port = parsed
	} else if colon_count > 1 {
		// Bare IPv6 literal without brackets and without a port.
		host = trimmed
	}
	if !net_parse_host_text_valid(host) do return "", default_port, false
	return host, port, port != 0 || default_port != 0
}

@(private = "file")
net_parse_port_text :: proc(text: string) -> (u16, bool) {
	trimmed := strings.trim_space(text)
	if len(trimmed) == 0 do return 0, false
	value, ok := strconv.parse_uint(trimmed, 10)
	if !ok || value == 0 || value > 0xFFFF do return 0, false
	return u16(value), true
}

// net_resolve_host_port resolves host to a numeric endpoint string suitable
// for GNS IPAddr_ParseString. The returned string is allocated with allocator.
net_resolve_host_port :: proc(
	host: string,
	port: u16,
	allocator: runtime.Allocator = context.temp_allocator,
) -> (endpoint_text: string, err: Net_Error) {
	if len(strings.trim_space(host)) == 0 || port == 0 do return "", .Invalid_Address
	alloc := allocator
	if alloc.procedure == nil do alloc = context.allocator

	target: string
	if strings.index_byte(host, ':') >= 0 && host[0] != '[' {
		target = fmt.aprintf("[%s]:%d", host, int(port), allocator = alloc)
	} else {
		target = fmt.aprintf("%s:%d", host, int(port), allocator = alloc)
	}
	defer delete(target, alloc)

	ep4, ep6, resolve_err := net.resolve(target)
	if resolve_err != nil {
		return "", .Resolve_Failed
	}
	ep: net.Endpoint
	if ep4.address != nil {
		ep = ep4
	} else if ep6.address != nil {
		ep = ep6
	} else {
		return "", .Resolve_Failed
	}
	ep.port = int(port)
	address_text := net.address_to_string_allocator(ep.address, alloc)
	defer delete(address_text, alloc)
	if strings.index_byte(address_text, ':') >= 0 {
		return fmt.aprintf("[%s]:%d", address_text, int(port), allocator = alloc), .None
	}
	return fmt.aprintf("%s:%d", address_text, int(port), allocator = alloc), .None
}

// net_resolve_direct parses host:port (or host + default port) and resolves
// it. Returned host is numeric and endpoint_text is formatted for GNS.
net_resolve_direct :: proc(
	host_or_endpoint: string,
	default_port: u16 = 0,
	allocator: runtime.Allocator = context.temp_allocator,
) -> (endpoint_text: string, host: string, port: u16, err: Net_Error) {
	parsed_host, parsed_port, parsed := net_parse_host_port(host_or_endpoint, default_port)
	if !parsed do return "", "", 0, .Invalid_Address
	if parsed_port == 0 do return "", parsed_host, 0, .Invalid_Address
	resolved_text, resolve_err := net_resolve_host_port(parsed_host, parsed_port, allocator)
	if resolve_err != .None do return "", parsed_host, parsed_port, resolve_err
	return resolved_text, parsed_host, parsed_port, .None
}
