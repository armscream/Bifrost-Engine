package Core

import "base:runtime"
import "core:os"
import "core:strconv"
import "core:strings"

Session_Mode :: enum u8 {
	Offline = 0,
	Dedicated_Server,
	Listen_Server,
	Client,
}

session_mode_is_networked :: proc(mode: Session_Mode) -> bool {
	return mode == .Dedicated_Server || mode == .Listen_Server || mode == .Client
}

session_mode_name :: proc(mode: Session_Mode) -> string {
	switch mode {
	case .Offline:          return "offline"
	case .Dedicated_Server: return "dedicated-server"
	case .Listen_Server:    return "listen-server"
	case .Client:           return "client"
	}
	return "unknown"
}

session_mode_variant_name :: proc(mode: Session_Mode) -> string {
	switch mode {
	case .Offline:          return "Offline"
	case .Dedicated_Server: return "Dedicated_Server"
	case .Listen_Server:    return "Listen_Server"
	case .Client:           return "Client"
	}
	return "Offline"
}

SESSION_DEFAULT_HOST :: "0.0.0.0"
SESSION_DEFAULT_CONNECT_HOST :: "127.0.0.1"
SESSION_DEFAULT_PORT :: u16(14544)
SESSION_DEFAULT_MAX_PLAYERS :: u32(64)

Session_Config :: struct {
	mode:        Session_Mode,
	host:        string,
	port:        u16,
	max_players: u32,
	server_name: string,
	map_key:     string,
	password:    string,
	sim_loss:    f32,
	sim_lag_ms:  f32,
	sim_reorder: f32,
	// local_only keeps a listen/dedicated session in-process: the local host
	// client path runs, but no transport socket is opened (editor PIE).
	local_only:  bool,
}

SESSION_CONFIG_DEFAULT :: Session_Config {
	mode        = .Offline,
	host        = SESSION_DEFAULT_HOST,
	port        = SESSION_DEFAULT_PORT,
	max_players = SESSION_DEFAULT_MAX_PLAYERS,
}

session_config_default :: proc() -> Session_Config {
	return SESSION_CONFIG_DEFAULT
}

Session_Env_Lookup :: proc(user_data: rawptr, key: string) -> (string, bool)

@(private)
session_env_lookup_default :: proc(user_data: rawptr, key: string) -> (string, bool) {
	_ = user_data
	return os.lookup_env_alloc(key, context.allocator)
}

@(private)
session_parse_u32 :: proc(text: string) -> (u32, bool) {
	value, ok := strconv.parse_uint(text, 10)
	if !ok || value > uint(0xFFFF_FFFF) do return 0, false
	return u32(value), true
}

@(private)
session_parse_port :: proc(text: string) -> (u16, bool) {
	value, ok := session_parse_u32(text)
	if !ok || value == 0 || value > 0xFFFF do return 0, false
	return u16(value), true
}

@(private)
session_parse_non_negative_f32 :: proc(text: string) -> (f32, bool) {
	value, ok := strconv.parse_f64(text)
	if !ok do return 0, false
	return f32(max(value, 0)), true
}

@(private)
session_parse_endpoint :: proc(text: string, base_port: u16) -> (host: string, port: u16) {
	host = text
	port = base_port
	trimmed := strings.trim_space(text)
	if len(trimmed) == 0 {
		return "", base_port
	}
	host = trimmed
	if trimmed[0] == '[' {
		close := strings.index_byte(trimmed, ']')
		if close > 0 {
			host = trimmed[1:close]
			if close + 1 < len(trimmed) && trimmed[close + 1] == ':' {
				if parsed, ok := session_parse_port(trimmed[close + 2:]); ok {
					port = parsed
				}
			}
			return
		}
	}
	colon := strings.last_index_byte(trimmed, ':')
	if colon > 0 && strings.index_byte(trimmed, ':') == colon {
		if parsed, ok := session_parse_port(trimmed[colon + 1:]); ok {
			host = trimmed[:colon]
			port = parsed
		}
	}
	return
}

@(private)
session_take_value :: proc(
	args: []string,
	index: ^int,
	inline_value: string,
	has_inline: bool,
) -> (value: string, ok: bool) {
	if has_inline do return inline_value, true
	if index^ >= len(args) do return "", false
	if strings.has_prefix(args[index^], "-") do return "", false
	value = args[index^]
	index^ += 1
	return value, true
}

session_config_parse_args :: proc(
	args: []string,
	base: Session_Config = SESSION_CONFIG_DEFAULT,
) -> Session_Config {
	config := base
	index := 0
	for index < len(args) {
		arg := args[index]
		index += 1
		if len(arg) == 0 || arg[0] != '-' do continue

		key := arg
		inline_value := ""
		has_inline := false
		if eq := strings.index_byte(arg, '='); eq >= 0 {
			key = arg[:eq]
			inline_value = arg[eq + 1:]
			has_inline = true
		}

		switch key {
		case "--offline":
			config.mode = .Offline
		case "--server", "--headless":
			config.mode = .Dedicated_Server
		case "--listen", "--local":
			config.mode = .Listen_Server
		case "--connect":
			config.mode = .Client
			value, ok := session_take_value(args, &index, inline_value, has_inline)
			if ok && len(value) > 0 {
				config.host, config.port = session_parse_endpoint(value, config.port)
			} else if len(config.host) == 0 || config.host == SESSION_DEFAULT_HOST {
				config.host = SESSION_DEFAULT_CONNECT_HOST
			}
		case "--port":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				if parsed, parsed_ok := session_parse_port(value); parsed_ok do config.port = parsed
			}
		case "--max-players":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				if parsed, parsed_ok := session_parse_u32(value); parsed_ok do config.max_players = parsed
			}
		case "--server-name":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				config.server_name = value
			}
		case "--map":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				config.map_key = value
			}
		case "--password":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				config.password = value
			}
		case "--sim-loss":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				if parsed, parsed_ok := session_parse_non_negative_f32(value); parsed_ok do config.sim_loss = parsed
			}
		case "--sim-lag":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				if parsed, parsed_ok := session_parse_non_negative_f32(value); parsed_ok do config.sim_lag_ms = parsed
			}
		case "--sim-reorder":
			if value, ok := session_take_value(args, &index, inline_value, has_inline); ok {
				if parsed, parsed_ok := session_parse_non_negative_f32(value); parsed_ok do config.sim_reorder = parsed
			}
		}
	}
	return config
}

@(private)
session_mode_from_env_value :: proc(value: string) -> (Session_Mode, bool) {
	switch {
	case strings.equal_fold(value, "offline"): return .Offline, true
	case strings.equal_fold(value, "server"), strings.equal_fold(value, "headless"),
	     strings.equal_fold(value, "dedicated-server"): return .Dedicated_Server, true
	case strings.equal_fold(value, "listen"), strings.equal_fold(value, "local"),
	     strings.equal_fold(value, "listen-server"): return .Listen_Server, true
	case strings.equal_fold(value, "client"), strings.equal_fold(value, "connect"): return .Client, true
	}
	return .Offline, false
}

session_config_parse_env :: proc(
	base: Session_Config = SESSION_CONFIG_DEFAULT,
	lookup: Session_Env_Lookup = nil,
	user_data: rawptr = nil,
) -> Session_Config {
	config := base
	get := lookup
	if get == nil do get = session_env_lookup_default

	if value, ok := get(user_data, "BF_SESSION_MODE"); ok {
		if mode, mode_ok := session_mode_from_env_value(value); mode_ok do config.mode = mode
	}
	if value, ok := get(user_data, "BF_CONNECT"); ok && len(value) > 0 {
		config.host, config.port = session_parse_endpoint(value, config.port)
		if config.mode == .Offline do config.mode = .Client
	}
	if value, ok := get(user_data, "BF_SERVER_PORT"); ok {
		if parsed, parsed_ok := session_parse_port(value); parsed_ok do config.port = parsed
	}
	if value, ok := get(user_data, "BF_MAX_PLAYERS"); ok {
		if parsed, parsed_ok := session_parse_u32(value); parsed_ok do config.max_players = parsed
	}
	if value, ok := get(user_data, "BF_SERVER_NAME"); ok do config.server_name = value
	if value, ok := get(user_data, "BF_MAP"); ok do config.map_key = value
	if value, ok := get(user_data, "BF_PASSWORD"); ok do config.password = value
	if value, ok := get(user_data, "BF_SIM_LOSS"); ok {
		if parsed, parsed_ok := session_parse_non_negative_f32(value); parsed_ok do config.sim_loss = parsed
	}
	if value, ok := get(user_data, "BF_SIM_LAG"); ok {
		if parsed, parsed_ok := session_parse_non_negative_f32(value); parsed_ok do config.sim_lag_ms = parsed
	}
	if value, ok := get(user_data, "BF_SIM_REORDER"); ok {
		if parsed, parsed_ok := session_parse_non_negative_f32(value); parsed_ok do config.sim_reorder = parsed
	}
	return config
}

Network_Component_ID :: distinct u64
NETWORK_COMPONENT_ID_INVALID :: Network_Component_ID(0)

network_component_id_from_key :: proc(key: string) -> Network_Component_ID {
	hash := u64(14695981039346656037)
	for i in 0 ..< len(key) {
		hash ~= u64(key[i])
		hash *= u64(1099511628211)
	}
	if hash == 0 do return Network_Component_ID(1)
	return Network_Component_ID(hash)
}

Network_Component_Entry :: struct {
	id:  Network_Component_ID,
	key: string,
}

Network_Component_Registry :: struct {
	allocator:   runtime.Allocator,
	entries:     [dynamic]Network_Component_Entry,
	by_key:      map[string]int,
	by_id:       map[Network_Component_ID]int,
	initialized: bool,
}

network_component_registry_init :: proc(
	registry: ^Network_Component_Registry,
	allocator := context.allocator,
) -> bool {
	if registry == nil || registry.initialized do return false
	registry.allocator = allocator
	registry.entries = make([dynamic]Network_Component_Entry, 0, 16, allocator)
	registry.by_key = make(map[string]int, allocator)
	registry.by_id = make(map[Network_Component_ID]int, allocator)
	registry.initialized = true
	return true
}

network_component_registry_destroy :: proc(registry: ^Network_Component_Registry) {
	if registry == nil || !registry.initialized do return
	for entry in registry.entries {
		if len(entry.key) > 0 do delete(entry.key, registry.allocator)
	}
	delete(registry.entries)
	delete(registry.by_key)
	delete(registry.by_id)
	registry^ = {}
}

network_component_registry_register_explicit :: proc(
	registry: ^Network_Component_Registry,
	id: Network_Component_ID,
	key: string,
) -> (Network_Component_ID, bool) {
	if registry == nil || !registry.initialized do return NETWORK_COMPONENT_ID_INVALID, false
	if id == NETWORK_COMPONENT_ID_INVALID || len(key) == 0 do return NETWORK_COMPONENT_ID_INVALID, false

	if existing, found := registry.by_key[key]; found {
		entry := registry.entries[existing]
		if entry.id != id do return NETWORK_COMPONENT_ID_INVALID, false
		return entry.id, true
	}
	if existing, found := registry.by_id[id]; found {
		// A different key already owns this ID: hash collision or bad explicit id.
		_ = existing
		return NETWORK_COMPONENT_ID_INVALID, false
	}

	index := len(registry.entries)
	append(&registry.entries, Network_Component_Entry{
		id  = id,
		key = strings.clone(key, registry.allocator),
	})
	registry.by_key[registry.entries[index].key] = index
	registry.by_id[id] = index
	return id, true
}

network_component_registry_register :: proc(
	registry: ^Network_Component_Registry,
	key: string,
) -> (Network_Component_ID, bool) {
	if len(key) == 0 do return NETWORK_COMPONENT_ID_INVALID, false
	id := network_component_id_from_key(key)
	return network_component_registry_register_explicit(registry, id, key)
}

network_component_registry_find :: proc(
	registry: ^Network_Component_Registry,
	key: string,
) -> (Network_Component_ID, bool) {
	if registry == nil || !registry.initialized || len(key) == 0 {
		return NETWORK_COMPONENT_ID_INVALID, false
	}
	index, found := registry.by_key[key]
	if !found || index < 0 || index >= len(registry.entries) {
		return NETWORK_COMPONENT_ID_INVALID, false
	}
	return registry.entries[index].id, true
}

network_component_registry_key :: proc(
	registry: ^Network_Component_Registry,
	id: Network_Component_ID,
) -> (string, bool) {
	if registry == nil || !registry.initialized || id == NETWORK_COMPONENT_ID_INVALID {
		return "", false
	}
	index, found := registry.by_id[id]
	if !found || index < 0 || index >= len(registry.entries) do return "", false
	return registry.entries[index].key, true
}

network_component_registry_count :: proc(registry: ^Network_Component_Registry) -> int {
	if registry == nil || !registry.initialized do return 0
	return len(registry.entries)
}

// Order-independent so clients and servers hash the same registry even when
// component registration order differs.
network_component_registry_schema_hash :: proc(registry: ^Network_Component_Registry) -> u64 {
	if registry == nil || !registry.initialized do return u64(14695981039346656037)
	aggregate := u64(0)
	for entry in registry.entries {
		hash := u64(14695981039346656037)
		hash ~= u64(entry.id)
		hash *= u64(1099511628211)
		for byte in transmute([]u8)entry.key {
			hash ~= u64(byte)
			hash *= u64(1099511628211)
		}
		aggregate ~= hash
	}
	if aggregate == 0 do return u64(14695981039346656037)
	return aggregate
}
