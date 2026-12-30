// Project/demo_session.odin
//
// Menu-driven BF_REP session host/join for the demo. The main menu asks this
// module to host Ccdemo as a listen server or to join a discovered endpoint as
// a client. The server browser panel is the shared BF_ENet widget hosted on a
// dedicated game UI context.
package demo

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:math"
import "core:os"
import Core "../../Engine/src/Core"
import mth "../../Engine/src/Core/BF_Math"

DEMO_SESSION_HOST_NAME :: "Ccdemo Host"
DEMO_SESSION_HOST_ADDRESS :: "0.0.0.0"
// Gameplay-scale interest sphere around the client's possessed player.
DEMO_SESSION_JOIN_RADIUS :: f32(256)
DEMO_SESSION_INTEREST_STEP :: f32(0.5)
DEMO_SESSION_SPAWN_RADIUS :: f32(1.75)
DEMO_SESSION_SPAWN_RING_SIZE :: u32(8)
DEMO_SESSION_CONNECT_HOST_MAX :: 256
DEMO_SESSION_JOIN_RETRY_FRAMES :: u32(120)
// Frames to wait for the transport/admission handshake before failing a join.
DEMO_SESSION_CONNECT_TIMEOUT_FRAMES :: u32(600)
DEMO_SERVER_INPUT_TIMEOUT_FRAMES :: u64(60)

// Demo RPC ids (client -> server and server -> client).
DEMO_RPC_JOIN :: u32(1)
DEMO_RPC_PLAYER_SPAWNED :: u32(2)
DEMO_RPC_PLAYER_INPUT :: u32(3)
DEMO_RPC_TOGGLE_ORIENTATION :: u32(4)
DEMO_RPC_DAY_SEED :: u32(5)
// Day clock sync payload: current seed (8), next day seed (8), solar time (4),
// climate season (1), season phase (4), has-climate flag (1), 2 bytes pad.
DEMO_DAY_SYNC_SIZE :: 28

Demo_Session_Role :: enum u8 {
	None,
	Hosting,
	Client,
}

Demo_Session_Error :: enum u8 {
	None,
	Host_Failed,
	Connect_Failed,
}

Demo_Player_Input :: struct {
	move:       mth.Vec3,
	jump:       bool,
	last_frame: u64,
}

Demo_Day_Clock :: struct {
	day_seed:      u64,
	next_day_seed: u64,
	time_of_day:   f32,
	climate:       Core.Climate_Settings,
	has_climate:   bool,
}

Demo_Session_State :: struct {
	initialized:          bool,
	role:                 Demo_Session_Role,
	error:                Demo_Session_Error,
	pending_host:         bool,
	pending_connect:      bool,
	connecting:           bool,
	connect_frames:       u32,
	join_close_requested: bool,
	join_open:            bool,
	connect_host_buf:    [DEMO_SESSION_CONNECT_HOST_MAX]u8,
	connect_host_len:     int,
	connect_port:         u16,
	host_port:            u16,
	browser:              rawptr,
	hud_layer:            Core.HUD_Layer_Handle,
	hud_used:             bool,
	rpc_registered:       bool,
	hook_registered:      bool,
	server_players:       map[u32]Core.Entity_Handle,
	server_inputs:        map[u32]Demo_Player_Input,
	server_frame:         u64,
	day_seed:             u64,
	next_day_seed:        u64,
	day_seed_known:       bool,
	server_spawn_slot:    u32,
	client_player:        Core.Entity_Handle,
	remote_network_id:    u64,
	remote_entity:        Core.Entity_Handle,
	remote_spawned:       bool,
	remote_spawn_position: [3]f32,
	has_remote_spawn_position: bool,
	join_sent:            bool,
	join_retry_frames:    u32,
	interest_center:      [3]f32,
	has_interest_center:  bool,
	last_input_move:      [3]f32,
	last_input_jump:      bool,
	has_last_input:       bool,
}

PROJECT_DEMO_SESSION := Demo_Session_State{
	hud_layer     = Core.HUD_LAYER_INVALID,
	client_player = Core.ENTITY_HANDLE_INVALID,
	remote_entity = Core.ENTITY_HANDLE_INVALID,
}

@(private = "file")
project_demo_session_default_port :: proc() -> u16 {
	if ps := Core.project_settings_get(); ps != nil && ps.network_settings.port > 0 {
		return ps.network_settings.port
	}
	return Core.SESSION_DEFAULT_PORT
}

@(private = "file")
project_demo_session_base_config :: proc() -> Core.Session_Config {
	config := Core.session_config_default()
	if ps := Core.project_settings_get(); ps != nil {
		settings := ps.network_settings
		config.mode = settings.default_mode
		if settings.port > 0 do config.port = settings.port
		if settings.max_players > 0 do config.max_players = settings.max_players
		config.server_name = settings.server_name
	}
	config = Core.session_config_parse_env(config)
	if len(os.args) > 1 {
		config = Core.session_config_parse_args(os.args[1:], config)
	}
	return config
}

@(private = "file")
project_demo_session_host_config :: proc() -> Core.Session_Config {
	config := project_demo_session_base_config()
	config.mode = .Listen_Server
	config.host = DEMO_SESSION_HOST_ADDRESS
	if len(config.server_name) == 0 do config.server_name = DEMO_SESSION_HOST_NAME
	config.map_key = project_demo_active_map_name()
	config.local_only = false
	return config
}

project_demo_session_init :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st.initialized do return
	st.initialized = true
	st.hud_layer = Core.HUD_LAYER_INVALID
	st.client_player = Core.ENTITY_HANDLE_INVALID
	st.remote_entity = Core.ENTITY_HANDLE_INVALID
	st.server_players = make(map[u32]Core.Entity_Handle)
	st.server_inputs = make(map[u32]Demo_Player_Input)
	project_demo_session_install_hooks()
}

@(private = "file")
project_demo_session_clear_runtime_state :: proc() {
	st := &PROJECT_DEMO_SESSION
	st.remote_network_id = 0
	st.remote_entity = Core.ENTITY_HANDLE_INVALID
	st.client_player = Core.ENTITY_HANDLE_INVALID
	st.remote_spawned = false
	st.join_sent = false
	st.join_retry_frames = 0
	st.connecting = false
	st.connect_frames = 0
	st.has_interest_center = false
	st.has_last_input = false
	st.last_input_move = {}
	st.last_input_jump = false
	st.server_frame = 0
	st.server_spawn_slot = 0
	st.day_seed = 0
	st.next_day_seed = 0
	st.day_seed_known = false
	st.remote_spawn_position = {}
	st.has_remote_spawn_position = false
	if st.server_players != nil do clear(&st.server_players)
	if st.server_inputs != nil do clear(&st.server_inputs)
}

project_demo_session_shutdown :: proc() {
	st := &PROJECT_DEMO_SESSION
	if !st.initialized do return
	project_demo_session_stop()
	project_demo_session_close_join_ui()
	if st.hud_layer != Core.HUD_LAYER_INVALID {
		Core.engine_hud_layer_unregister(st.hud_layer)
	}
	if st.server_players != nil do delete(st.server_players)
	if st.server_inputs != nil do delete(st.server_inputs)
	st^ = Demo_Session_State{
		hud_layer     = Core.HUD_LAYER_INVALID,
		client_player = Core.ENTITY_HANDLE_INVALID,
		remote_entity = Core.ENTITY_HANDLE_INVALID,
	}
}

project_demo_session_stop :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st.role != .None {
		project_demo_release_possession()
		if st.role == .Client && st.client_player != Core.ENTITY_HANDLE_INVALID &&
		   Core.engine_ecs_entity_is_alive(st.client_player) {
			_ = Core.engine_ecs_destroy_entity(st.client_player)
		}
		if !Core.engine_replication_stop() {
			log.warn("[Demo] replication stop failed or no session was running")
		}
		st.role = .None
	}
	project_demo_session_clear_runtime_state()
	st.pending_host = false
	st.pending_connect = false
	st.error = .None
}

project_demo_session_request_host :: proc() {
	st := &PROJECT_DEMO_SESSION
	if !st.initialized || st.role != .None || st.pending_host do return
	st.error = .None
	project_demo_session_close_join_ui()
	if project_demo_map_is_active() {
		PROJECT_MAIN_MENU.active = false
		PROJECT_MAIN_MENU.loading = false
		PROJECT_MAIN_MENU.load_error = false
		PROJECT_MAIN_MENU.connect_error = false
		project_demo_session_start_host()
		return
	}
	st.pending_host = true
	project_main_menu_enter(DEMO_MAP_NAME)
	if PROJECT_MAIN_MENU.load_error || !PROJECT_DEMO_MAP.travel_in_flight {
		st.pending_host = false
	}
}

@(private = "file")
project_demo_put_u64_le :: proc(buf: []u8, value: u64) {
	for i in 0 ..< 8 do buf[i] = u8(value >> (u64(i) * 8))
}

@(private = "file")
project_demo_get_u64_le :: proc(buf: []u8) -> u64 {
	value: u64
	for i in 0 ..< 8 do value |= u64(buf[i]) << (u64(i) * 8)
	return value
}

@(private = "file")
project_demo_put_f32_le :: proc(buf: []u8, value: f32) {
	raw := transmute(u32)value
	for i in 0 ..< 4 do buf[i] = u8(raw >> (u32(i) * 8))
}

@(private = "file")
project_demo_get_f32_le :: proc(buf: []u8) -> f32 {
	raw: u32
	for i in 0 ..< 4 do raw |= u32(buf[i]) << (u32(i) * 8)
	return transmute(f32)raw
}

@(private = "file")
project_demo_encode_day_clock :: proc(payload: []u8, clock: Demo_Day_Clock) {
	project_demo_put_u64_le(payload[0:8], clock.day_seed)
	project_demo_put_u64_le(payload[8:16], clock.next_day_seed)
	project_demo_put_f32_le(payload[16:20], clock.time_of_day)
	payload[20] = u8(clock.climate.season)
	project_demo_put_f32_le(payload[21:25], clock.climate.season_phase)
	payload[25] = clock.has_climate ? 1 : 0
	payload[26] = 0
	payload[27] = 0
}

@(private = "file")
project_demo_decode_day_clock :: proc(payload: []u8) -> (clock: Demo_Day_Clock, ok: bool) {
	if len(payload) < DEMO_DAY_SYNC_SIZE do return clock, false
	clock.day_seed = project_demo_get_u64_le(payload[0:8])
	clock.next_day_seed = project_demo_get_u64_le(payload[8:16])
	clock.time_of_day = project_demo_get_f32_le(payload[16:20])
	season := payload[20]
	if season >= u8(Core.CLIMATE_SEASON_COUNT) do return clock, false
	clock.climate.season = Core.Climate_Season(season)
	clock.climate.season_phase = clamp(project_demo_get_f32_le(payload[21:25]), 0.0, 1.0)
	clock.has_climate = payload[25] != 0
	if !(clock.time_of_day >= 0.0 && clock.time_of_day < 24.0) do return clock, false
	if math.is_nan(clock.climate.season_phase) || math.is_inf(clock.climate.season_phase) do return clock, false
	return clock, true
}

@(private = "file")
project_demo_session_read_day_clock :: proc() -> (clock: Demo_Day_Clock, ok: bool) {
	atmo: Core.Atmosphere_Settings
	if Core.engine_renderer_atmosphere_settings(&atmo) {
		ok = true
	} else if Core.engine_mapdb_atmosphere_settings(&atmo) {
		ok = true
	}
	if !ok do return clock, false
	clock.day_seed = atmo.day_seed
	clock.next_day_seed = Core.weather_next_day_seed(atmo.day_seed)
	clock.time_of_day = atmo.time_of_day
	climate: Core.Climate_Settings
	if Core.engine_renderer_climate_settings(&climate) {
		clock.climate = climate
		clock.has_climate = true
	}
	return clock, true
}

@(private = "file")
project_demo_session_apply_day_clock :: proc(clock: Demo_Day_Clock) {
	atmo: Core.Atmosphere_Settings
	if !Core.engine_renderer_atmosphere_settings(&atmo) do return
	atmo.day_seed = clock.day_seed
	atmo.time_of_day = clock.time_of_day
	_ = Core.engine_renderer_set_atmosphere_settings(&atmo)
	if clock.has_climate {
		climate: Core.Climate_Settings
		if !Core.engine_renderer_climate_settings(&climate) do climate = Core.climate_settings_default()
		climate.season = clock.climate.season
		climate.season_phase = clock.climate.season_phase
		_ = Core.engine_renderer_set_climate_settings(&climate)
	}
}

@(private = "file")
project_demo_session_send_day_seed :: proc(client: u32) -> bool {
	st := &PROJECT_DEMO_SESSION
	clock := Demo_Day_Clock{day_seed = st.day_seed, next_day_seed = st.next_day_seed}
	if live, ok := project_demo_session_read_day_clock(); ok do clock = live
	payload: [DEMO_DAY_SYNC_SIZE]u8
	project_demo_encode_day_clock(payload[:], clock)
	return Core.engine_replication_rpc_send_to_client(DEMO_RPC_DAY_SEED, client, payload[:])
}

@(private = "file")
project_demo_session_host_sync_day_seed :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Hosting do return
	clock, ok := project_demo_session_read_day_clock()
	if !ok do return
	if !st.day_seed_known {
		st.day_seed = clock.day_seed
		st.next_day_seed = clock.next_day_seed
		st.day_seed_known = true
		return
	}
	if clock.day_seed == st.day_seed && clock.next_day_seed == st.next_day_seed do return
	st.day_seed = clock.day_seed
	st.next_day_seed = clock.next_day_seed
	payload: [DEMO_DAY_SYNC_SIZE]u8
	project_demo_encode_day_clock(payload[:], clock)
	_ = Core.engine_replication_rpc_send_multicast(DEMO_RPC_DAY_SEED, payload[:])
}

// project_demo_session_tick_day_clock runs the contiguous day-night cycle while a
// level is being played. The day seed advances with the lunar phase and season
// state on every midnight crossing; the host replicates the seed pair to clients.
@(private = "file")
project_demo_session_tick_day_clock :: proc() {
	if PROJECT_MAIN_MENU.active || PROJECT_GAME_MENU.active do return
	if !project_demo_map_is_active() do return
	// The stress field keeps its authored clear mid-day look; letting the day
	// clock advance would drift the seeded weather away from the map defaults.
	if project_demo_stress_map_active() do return
	dt := PROJECT_DEMO_FRAME_DT
	if !(dt > 0.0) do return
	atmo: Core.Atmosphere_Settings
	if !Core.engine_renderer_atmosphere_settings(&atmo) do return
	climate: Core.Climate_Settings
	have_climate := Core.engine_renderer_climate_settings(&climate)
	_ = Core.atmosphere_advance_clock(&atmo, have_climate ? &climate : nil, dt)
	_ = Core.engine_renderer_set_atmosphere_settings(&atmo)
	if have_climate do _ = Core.engine_renderer_set_climate_settings(&climate)
	if PROJECT_DEMO_SKY.override {
		PROJECT_DEMO_SKY.time_of_day = atmo.time_of_day
		PROJECT_DEMO_SKY.day_seed = atmo.day_seed
	}
}

@(private = "file")
project_demo_session_ensure_entry :: proc(
	entity: Core.Entity_Handle,
	component_key: string,
	policy: Core.Replication_Policy,
	ownership: Core.Replication_Ownership,
	priority: u8 = 0,
	rate_floor_ticks: u32 = 0,
) {
	want := Core.replication_make_entry(
		component_key, policy, ownership, priority, .Reliable_Ordered, rate_floor_ticks,
	)
	existing: Core.Replication_Entry
	if Core.engine_ecs_replication_get(entity, component_key, &existing) {
		if existing == want do return
		_ = Core.engine_ecs_replication_remove(entity, component_key)
	}
	_ = Core.engine_replication_entry_add(entity, want)
}

@(private = "file")
project_demo_session_entity_owned_by_client :: proc(entity: Core.Entity_Handle) -> bool {
	for _, player in PROJECT_DEMO_SESSION.server_players {
		if player == entity do return true
	}
	return false
}

@(private = "file")
project_demo_session_apply_character_replication :: proc(entity: Core.Entity_Handle, owned := false) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return

	owner := owned ? Core.Replication_Ownership.Skip_Owner : Core.Replication_Ownership.All
	if Core.engine_ecs_component_has(entity, "transform", "") {
		project_demo_session_ensure_entry(entity, "transform", .Continuous, owner)
	}
	if Core.engine_ecs_component_has(entity, "render_model", "") {
		project_demo_session_ensure_entry(entity, "render_model", .Static, owner)
	}
	if Core.engine_ecs_component_has(entity, "character_move_intent", "") {
		project_demo_session_ensure_entry(entity, "character_move_intent", .Dormant, .Skip_Owner, 1, 4)
	}
	if Core.engine_ecs_component_has(entity, "character_mover", "") {
		project_demo_session_ensure_entry(entity, "character_mover", .Dormant, owner, 1, 4)
	}
	if Core.engine_ecs_component_has(entity, "camera", "FirstPerson") ||
	   Core.engine_ecs_component_has(entity, "camera", "ThirdPerson") {
		project_demo_session_ensure_entry(entity, "camera", .Static, owner)
	}
	if Core.engine_ecs_component_has(entity, "spring_arm", "ThirdPersonArm") {
		project_demo_session_ensure_entry(entity, "spring_arm", .Static, owner)
	}
}

@(private = "file")
project_demo_session_spawn_hook :: proc(entity: Core.Entity_Handle, user_data: rawptr) {
	_ = user_data
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	if Core.engine_ecs_get_archetype(entity) != DEMO_MAP_CHARACTER_ARCHETYPE do return
	project_demo_disable_ai(entity)
	owned := project_demo_session_entity_owned_by_client(entity)
	project_demo_session_apply_character_replication(entity, owned)
}

@(private = "file")
project_demo_session_send_spawn_response :: proc(
	client: u32,
	network_id: u64,
	position: [3]f32,
) -> bool {
	payload: [20]u8
	project_demo_put_u64_le(payload[0:8], network_id)
	project_demo_put_f32_le(payload[8:12], position[0])
	project_demo_put_f32_le(payload[12:16], position[1])
	project_demo_put_f32_le(payload[16:20], position[2])
	return Core.engine_replication_rpc_send_to_client(
		DEMO_RPC_PLAYER_SPAWNED, client, payload[:],
	)
}

project_demo_session_spawn_position :: proc(slot: u32) -> (position: [3]f32, ok: bool) {
	node := Core.engine_spawn_node_find_player_spawn()
	if node == Core.ENTITY_HANDLE_INVALID do return {}, false
	node_transform: Core.Map_DB_Transform
	if !Core.engine_ecs_get_transform(node, &node_transform) do return {}, false
	position = node_transform.position
	if slot == 0 do return position, true
	ring := slot / DEMO_SESSION_SPAWN_RING_SIZE
	index := slot % DEMO_SESSION_SPAWN_RING_SIZE
	angle := f64(index) * (2 * f64(math.PI) / f64(DEMO_SESSION_SPAWN_RING_SIZE))
	radius := DEMO_SESSION_SPAWN_RADIUS * f32(ring + 1)
	position[0] += f32(math.cos(angle)) * radius
	position[2] += f32(math.sin(angle)) * radius
	nav := Core.engine_nav_default_world()
	if nav != Core.NAV_WORLD_HANDLE_INVALID && Core.engine_nav_world_ready(nav) {
		if snapped, snap_ok := Core.engine_nav_nearest_walkable(
			nav, {position[0], position[1], position[2]}, 2.5,
		); snap_ok {
			position = snapped
		}
	}
	if height, height_ok := Core.engine_runtime_terrain_height_at(position[0], position[2]);
	   height_ok {
		position[1] = height + 0.02
	}
	return position, true
}

@(private = "file")
project_demo_session_place_player :: proc(entity: Core.Entity_Handle, position: [3]f32) {
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if !Core.engine_ecs_entity_is_alive(entity) do return
	transform: Core.Map_DB_Transform
	if !Core.engine_ecs_get_transform(entity, &transform) do return
	transform.position = position
	if !Core.engine_ecs_set_transform(entity, transform) do return
	_ = Core.engine_ecs_assign_spawn_chunk(entity, position)
}

@(private = "file")
project_demo_session_spawn_server_player :: proc(client: u32) -> Core.Entity_Handle {
	_ = client
	node := Core.engine_spawn_node_find_player_spawn()
	if node == Core.ENTITY_HANDLE_INVALID do return Core.ENTITY_HANDLE_INVALID
	entity := Core.engine_spawn_player_at_node(node)
	if entity == Core.ENTITY_HANDLE_INVALID do return Core.ENTITY_HANDLE_INVALID
	st := &PROJECT_DEMO_SESSION
	slot := st.server_spawn_slot + 1
	if position, ok := project_demo_session_spawn_position(slot); ok {
		project_demo_session_place_player(entity, position)
	}
	st.server_spawn_slot = slot
	return entity
}

@(private = "file")
project_demo_session_rpc_join :: proc(message: ^Core.Replication_RPC_Message) -> bool {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Hosting || message.sender == 0 do return false
	client := u32(message.sender)
	if st.server_players == nil do st.server_players = make(map[u32]Core.Entity_Handle)
	if st.server_inputs == nil do st.server_inputs = make(map[u32]Demo_Player_Input)

	entity, exists := st.server_players[client]
	if exists && Core.engine_ecs_entity_is_alive(entity) {
		if !st.day_seed_known {
			if clock, ok := project_demo_session_read_day_clock(); ok {
				st.day_seed = clock.day_seed
				st.next_day_seed = clock.next_day_seed
				st.day_seed_known = true
			}
		}
		if st.day_seed_known do _ = project_demo_session_send_day_seed(client)
		if net_id, ok := Core.engine_replication_ensure_entity_network_id(entity); ok {
			position: [3]f32
			transform: Core.Map_DB_Transform
			if Core.engine_ecs_get_transform(entity, &transform) do position = transform.position
			_ = project_demo_session_send_spawn_response(client, net_id, position)
		}
		return true
	}
	if exists do delete_key(&st.server_players, client)

	entity = project_demo_session_spawn_server_player(client)
	if entity == Core.ENTITY_HANDLE_INVALID do return false
	st.server_players[client] = entity
	st.server_inputs[client] = {}
	project_demo_disable_ai(entity)
	_ = Core.engine_replication_set_owner(entity, client)
	project_demo_session_apply_character_replication(entity, true)
	net_id, has_id := Core.engine_replication_ensure_entity_network_id(entity)
	if !has_id do return false
	position: [3]f32
	transform: Core.Map_DB_Transform
	if Core.engine_ecs_get_transform(entity, &transform) do position = transform.position
	if !st.day_seed_known {
		if clock, ok := project_demo_session_read_day_clock(); ok {
			st.day_seed = clock.day_seed
			st.next_day_seed = clock.next_day_seed
			st.day_seed_known = true
		}
	}
	if st.day_seed_known do _ = project_demo_session_send_day_seed(client)
	_ = project_demo_session_send_spawn_response(client, net_id, position)
	return true
}

@(private = "file")
project_demo_session_rpc_player_input :: proc(message: ^Core.Replication_RPC_Message) -> bool {
	st := &PROJECT_DEMO_SESSION
	if st.server_players == nil || message.sender == 0 do return false
	entity, exists := st.server_players[u32(message.sender)]
	if !exists || entity == Core.ENTITY_HANDLE_INVALID do return false
	if !Core.engine_ecs_entity_is_alive(entity) do return false
	if len(message.payload) != 13 do return false
	x := project_demo_get_f32_le(message.payload[0:4])
	y := project_demo_get_f32_le(message.payload[4:8])
	z := project_demo_get_f32_le(message.payload[8:12])
	if math.is_nan(x) || math.is_inf(x) || math.is_nan(y) || math.is_inf(y) ||
	   math.is_nan(z) || math.is_inf(z) {
		return false
	}
	jump := message.payload[12] != 0
	if st.server_inputs == nil do st.server_inputs = make(map[u32]Demo_Player_Input)
	st.server_inputs[u32(message.sender)] = Demo_Player_Input{
		move       = mth.Vec3{x, y, z},
		jump       = jump,
		last_frame = st.server_frame,
	}
	fields := [2]Core.Component_Field_Value{
		{name = "move_dir", value = Core.component_value_vec3(mth.Vec3{x, y, z})},
		{name = "jump", value = Core.component_value_bool(jump)},
	}
	return Core.engine_ecs_component_set(entity, "character_move_intent", "", fields[:])
}

@(private = "file")
project_demo_session_rpc_toggle_orientation :: proc(message: ^Core.Replication_RPC_Message) -> bool {
	st := &PROJECT_DEMO_SESSION
	if st.server_players == nil || message.sender == 0 do return false
	entity, exists := st.server_players[u32(message.sender)]
	if !exists || entity == Core.ENTITY_HANDLE_INVALID do return false
	if !Core.engine_ecs_entity_is_alive(entity) do return false
	fields_buf: [16]Core.Component_Field_Value
	count, ok := Core.engine_ecs_component_get(entity, "character_mover", "", fields_buf[:])
	current := i32(0)
	if ok && count > 0 {
		fields := fields_buf[:min(int(count), len(fields_buf))]
		if field, found := Core.component_field_values_find(fields, "orientation_mode"); found {
			#partial switch field.value.type {
			case .I32, .Enum: current = field.value.i32_value
			case .F32: current = i32(field.value.f32_value)
			}
		}
	}
	next := current == 0 ? i32(1) : i32(0)
	update := [1]Core.Component_Field_Value{
		{name = "orientation_mode", value = Core.component_value_i32(next)},
	}
	return Core.engine_ecs_component_set(entity, "character_mover", "", update[:])
}

@(private = "file")
project_demo_session_rpc_player_spawned :: proc(message: ^Core.Replication_RPC_Message) -> bool {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Client || len(message.payload) < 8 do return false
	network_id := project_demo_get_u64_le(message.payload[0:8])
	if network_id == 0 do return false
	if st.remote_entity != Core.ENTITY_HANDLE_INVALID {
		if PROJECT_DEMO_CONTROL.possessed == st.remote_entity {
			project_demo_release_possession()
		}
	}
	st.remote_network_id = network_id
	st.remote_entity = Core.ENTITY_HANDLE_INVALID
	st.remote_spawned = true
	st.has_remote_spawn_position = false
	if len(message.payload) >= 20 {
		x := project_demo_get_f32_le(message.payload[8:12])
		y := project_demo_get_f32_le(message.payload[12:16])
		z := project_demo_get_f32_le(message.payload[16:20])
		if !math.is_nan(x) && !math.is_inf(x) && !math.is_nan(y) && !math.is_inf(y) &&
		   !math.is_nan(z) && !math.is_inf(z) {
			st.remote_spawn_position = {x, y, z}
			st.has_remote_spawn_position = true
		}
	}
	st.join_sent = false
	st.join_retry_frames = 0
	return true
}

@(private = "file")
project_demo_session_rpc_day_seed :: proc(message: ^Core.Replication_RPC_Message) -> bool {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Client do return false
	clock, ok := project_demo_decode_day_clock(message.payload)
	if !ok do return false
	st.day_seed = clock.day_seed
	st.next_day_seed = clock.next_day_seed
	st.day_seed_known = true
	project_demo_session_apply_day_clock(clock)
	return true
}

@(private = "file")
project_demo_session_rpc :: proc(
	message: ^Core.Replication_RPC_Message,
	user_data: rawptr,
) -> bool {
	_ = user_data
	if message == nil do return false
	switch message.id {
	case DEMO_RPC_JOIN:               return project_demo_session_rpc_join(message)
	case DEMO_RPC_PLAYER_SPAWNED:     return project_demo_session_rpc_player_spawned(message)
	case DEMO_RPC_PLAYER_INPUT:       return project_demo_session_rpc_player_input(message)
	case DEMO_RPC_TOGGLE_ORIENTATION: return project_demo_session_rpc_toggle_orientation(message)
	case DEMO_RPC_DAY_SEED:           return project_demo_session_rpc_day_seed(message)
	}
	return false
}

@(private = "file")
project_demo_session_install_hooks :: proc() -> bool {
	st := &PROJECT_DEMO_SESSION
	if !st.hook_registered {
		if Core.engine_replication_set_spawn_hook(project_demo_session_spawn_hook, nil) {
			st.hook_registered = true
		}
	}
	if !st.rpc_registered {
		_ = Core.engine_replication_rpc_set_user_data(nil)
		ok := true
		ok = Core.engine_replication_rpc_register(
			DEMO_RPC_JOIN, "demo_join", rawptr(project_demo_session_rpc),
		) && ok
		ok = Core.engine_replication_rpc_register(
			DEMO_RPC_PLAYER_SPAWNED, "demo_player_spawned", rawptr(project_demo_session_rpc),
		) && ok
		ok = Core.engine_replication_rpc_register(
			DEMO_RPC_PLAYER_INPUT, "demo_player_input", rawptr(project_demo_session_rpc),
		) && ok
		ok = Core.engine_replication_rpc_register(
			DEMO_RPC_TOGGLE_ORIENTATION, "demo_toggle_orientation",
			rawptr(project_demo_session_rpc),
		) && ok
		ok = Core.engine_replication_rpc_register(
			DEMO_RPC_DAY_SEED, "demo_day_seed",
			rawptr(project_demo_session_rpc),
		) && ok
		if ok do st.rpc_registered = true
	}
	return st.hook_registered && st.rpc_registered
}

project_demo_session_send_client_input :: proc(move: mth.Vec3, jump: bool) {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Client || !st.remote_spawned do return
	if st.client_player == Core.ENTITY_HANDLE_INVALID ||
	   PROJECT_DEMO_CONTROL.possessed != st.client_player {
		return
	}
	active := jump || move.x != 0 || move.z != 0
	if !active {
		if !st.has_last_input do return
		if !st.last_input_jump && st.last_input_move[0] == 0 && st.last_input_move[2] == 0 do return
	}
	payload: [13]u8
	project_demo_put_f32_le(payload[0:4], move.x)
	project_demo_put_f32_le(payload[4:8], move.y)
	project_demo_put_f32_le(payload[8:12], move.z)
	payload[12] = jump ? 1 : 0
	if Core.engine_replication_rpc_send_to_server(DEMO_RPC_PLAYER_INPUT, payload[:]) {
		st.last_input_move = {move.x, move.y, move.z}
		st.last_input_jump = jump
		st.has_last_input = true
	}
}

project_demo_session_send_toggle_orientation :: proc() -> bool {
	if PROJECT_DEMO_SESSION.role != .Client do return false
	return Core.engine_replication_rpc_send_to_server(DEMO_RPC_TOGGLE_ORIENTATION)
}

// project_demo_session_server_apply_inputs keeps each client-owned server
// character moving between input RPCs and stops it if input goes stale.
project_demo_session_server_apply_inputs :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Hosting do return
	st.server_frame += 1
	if len(st.server_players) == 0 || len(st.server_inputs) == 0 do return

	for client, entity in st.server_players {
		if entity == Core.ENTITY_HANDLE_INVALID do continue
		if !Core.engine_ecs_entity_is_alive(entity) do continue
		input, has_input := st.server_inputs[client]
		if !has_input do continue
		if st.server_frame > input.last_frame + DEMO_SERVER_INPUT_TIMEOUT_FRAMES {
			st.server_inputs[client] = {}
			continue
		}
		move := input.move
		jump := input.jump
		if move.x == 0 && move.y == 0 && move.z == 0 && !jump do continue
		fields := [2]Core.Component_Field_Value {
			{name = "move_dir", value = Core.component_value_vec3(move)},
			{name = "jump", value = Core.component_value_bool(jump)},
		}
		_ = Core.engine_ecs_component_set(entity, "character_move_intent", "", fields[:])
		if jump {
			input.jump = false
			st.server_inputs[client] = input
		}
	}
}

@(private = "file")
project_demo_session_update_interest :: proc(position: [3]f32) {
	st := &PROJECT_DEMO_SESSION
	if st.has_interest_center {
		dx := position[0] - st.interest_center[0]
		dy := position[1] - st.interest_center[1]
		dz := position[2] - st.interest_center[2]
		step := DEMO_SESSION_INTEREST_STEP
		if dx * dx + dy * dy + dz * dz < step * step do return
	}
	if Core.engine_replication_set_interest(0, position, DEMO_SESSION_JOIN_RADIUS) {
		st.interest_center = position
		st.has_interest_center = true
	}
}

@(private = "file")
project_demo_status_connected :: proc(status: Core.Replication_Service_Status) -> bool {
	switch status.connection_state {
	case .Connected: return true
	case .Unknown:   return status.client_count > 0
	case .Disconnected, .Connecting:
	}
	return false
}

@(private = "file")
project_demo_status_disconnected :: proc(status: Core.Replication_Service_Status) -> bool {
	switch status.connection_state {
	case .Disconnected: return true
	case .Unknown:      return status.state == .Failed
	case .Connecting, .Connected:
	}
	return false
}

@(private = "file")
project_demo_session_fail_client :: proc(reason: Core.Replication_Disconnect_Reason) {
	st := &PROJECT_DEMO_SESSION
	host := string(st.connect_host_buf[:st.connect_host_len])
	log.warnf(
		"[Demo] client connection to %s:%d lost or failed (%v); returning to main menu",
		host, int(st.connect_port), reason,
	)
	if !PROJECT_MAIN_MENU.active && PROJECT_MAIN_MENU.initialized {
		project_main_menu_open()
	} else {
		project_demo_session_stop()
		PROJECT_MAIN_MENU.active = true
		PROJECT_MAIN_MENU.loading = false
		PROJECT_MAIN_MENU.load_error = false
		PROJECT_MAIN_MENU.page = .Main
	}
	project_demo_session_close_join_ui()
	st.pending_connect = false
	st.pending_host = false
	st.connecting = false
	st.connect_frames = 0
	st.error = .Connect_Failed
	PROJECT_MAIN_MENU.connect_error = true
	PROJECT_MAIN_MENU.loading = false
	Core.engine_ui_set_game_capture(true)
}

@(private = "file")
project_demo_session_enter_client_game :: proc() -> bool {
	st := &PROJECT_DEMO_SESSION
	host := string(st.connect_host_buf[:st.connect_host_len])
	if !project_demo_map_load_local() {
		log.errorf("[Demo] failed to load local map %s", DEMO_MAP_NAME)
		return false
	}
	project_demo_map_prepare()
	// Start interest around the player spawn; the client session tick then
	// follows the possessed player's position.
	spawn_pos := [3]f32{0, 0, 0}
	if node := Core.engine_spawn_node_find_player_spawn(); node != Core.ENTITY_HANDLE_INVALID {
		transform: Core.Map_DB_Transform
		if Core.engine_ecs_get_transform(node, &transform) do spawn_pos = transform.position
	}
	project_demo_session_update_interest(spawn_pos)
	project_demo_session_close_join_ui()
	PROJECT_MAIN_MENU.active = false
	PROJECT_MAIN_MENU.loading = false
	PROJECT_MAIN_MENU.load_error = false
	PROJECT_MAIN_MENU.connect_error = false
	PROJECT_MAIN_MENU.page = .Main
	PROJECT_MAIN_MENU.selected_save = -1
	Core.engine_ui_set_game_capture(PROJECT_GAME_MENU.active)
	st.connecting = false
	st.connect_frames = 0
	log.infof("[Demo] client connected to %s:%d", host, int(st.connect_port))
	return true
}

@(private = "file")
project_demo_session_client_tick :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st.role != .Client do return

	status: Core.Replication_Service_Status
	has_status := Core.engine_replication_status(&status)

	if st.connecting {
		st.connect_frames += 1
		if has_status && project_demo_status_disconnected(status) {
			project_demo_session_fail_client(status.disconnect_reason)
			return
		}
		if has_status && project_demo_status_connected(status) {
			if !project_demo_session_enter_client_game() {
				project_demo_session_fail_client(.Connect_Failed)
			}
			return
		}
		if st.connect_frames >= DEMO_SESSION_CONNECT_TIMEOUT_FRAMES {
			project_demo_session_fail_client(.Timeout)
		}
		return
	}

	if !has_status || status.state != .Running || project_demo_status_disconnected(status) {
		reason := Core.Replication_Disconnect_Reason.Remote_Close
		if has_status && status.disconnect_reason != .None {
			reason = status.disconnect_reason
		} else if !has_status {
			reason = .Connect_Failed
		}
		project_demo_session_fail_client(reason)
		return
	}
	if status.connection_state != .Unknown && !project_demo_status_connected(status) {
		reason := status.disconnect_reason != .None ? status.disconnect_reason : Core.Replication_Disconnect_Reason.Remote_Close
		project_demo_session_fail_client(reason)
		return
	}

	if !st.remote_spawned {
		st.join_retry_frames += 1
		if !st.join_sent || st.join_retry_frames >= DEMO_SESSION_JOIN_RETRY_FRAMES {
			join_status: Core.Replication_Service_Status
			if Core.engine_replication_status(&join_status) && join_status.client_count > 0 {
				if Core.engine_replication_rpc_send_to_server(DEMO_RPC_JOIN) {
					st.join_sent = true
					st.join_retry_frames = 0
				}
			}
		}
	}

	possessed := PROJECT_DEMO_CONTROL.possessed
	if possessed != Core.ENTITY_HANDLE_INVALID && Core.engine_ecs_entity_is_alive(possessed) {
		transform: Core.Map_DB_Transform
		if Core.engine_ecs_get_transform(possessed, &transform) {
			project_demo_session_update_interest(transform.position)
		}
	}
}

@(private = "file")
project_demo_session_host_clear_static_replication :: proc() {
	total := Core.engine_ecs_component_query("replication", nil)
	if total == 0 do return
	list := make([]Core.Entity_Handle, int(total), context.temp_allocator)
	count := Core.engine_ecs_component_query("replication", list)
	n := min(int(count), len(list))
	for i in 0 ..< n {
		entity := list[i]
		if !Core.engine_ecs_entity_is_alive(entity) do continue
		if Core.engine_ecs_get_archetype(entity) == DEMO_MAP_CHARACTER_ARCHETYPE {
			project_demo_session_apply_character_replication(
				entity, project_demo_session_entity_owned_by_client(entity),
			)
		} else {
			_ = Core.engine_ecs_replication_clear(entity)
		}
	}
}

@(private = "file")
project_demo_session_host_view_sync :: proc() {
	if PROJECT_DEMO_SESSION.role != .Hosting do return
	// BF_REP attaches the loopback client view world to the renderer for a
	// listen server; never override that with the authoritative server world.
	if Core.engine_replication_local_view_active() do return
	active := Core.engine_ecs_active_world()
	if active == nil do return
	if Core.engine_renderer_active_world() != active {
		_ = Core.engine_renderer_set_world(active)
	}
}

@(private = "file")
project_demo_session_start_host :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st == nil || !st.initialized || st.role != .None do return
	if project_demo_map_is_active() {
		project_demo_map_prepare()
	}
	if !project_demo_session_install_hooks() {
		log.warn("[Demo] host could not install replication RPC/spawn hooks")
	}
	config := project_demo_session_host_config()
	st.host_port = config.port
	if !Core.engine_replication_start_listen_server(config) {
		st.error = .Host_Failed
		log.errorf("[Demo] failed to start listen server on %s:%d", config.host, int(config.port))
		return
	}
	st.role = .Hosting
	if clock, ok := project_demo_session_read_day_clock(); ok {
		st.day_seed = clock.day_seed
		st.next_day_seed = clock.next_day_seed
		st.day_seed_known = true
	}
	project_demo_session_host_clear_static_replication()
	project_demo_session_host_view_sync()
	log.infof("[Demo] hosting %s on %s:%d", project_demo_active_map_name(), config.host, int(config.port))
}

@(private = "file")
project_demo_session_on_join_connect :: proc "c" (
	user: rawptr,
	host: [^]u8,
	host_len: u32,
	port: u16,
) {
	context = runtime.default_context()
	_ = user
	st := &PROJECT_DEMO_SESSION
	if host == nil || host_len == 0 || port == 0 {
		st.error = .Connect_Failed
		return
	}
	count := min(int(host_len), len(st.connect_host_buf))
	copy(st.connect_host_buf[:count], host[:count])
	st.connect_host_len = count
	st.connect_port = port
	st.pending_connect = true
	st.join_close_requested = false
	st.error = .None
	PROJECT_MAIN_MENU.connect_error = false
}

@(private = "file")
project_demo_session_on_join_close :: proc "c" (user: rawptr) {
	context = runtime.default_context()
	_ = user
	PROJECT_DEMO_SESSION.join_close_requested = true
}

project_demo_session_open_join_ui :: proc() -> bool {
	st := &PROJECT_DEMO_SESSION
	if !st.initialized do return false
	if st.join_open do return true
	st.error = .None
	PROJECT_MAIN_MENU.connect_error = false
	hud_ctx := Core.engine_hud_ui_context()
	if hud_ctx == nil {
		st.error = .Connect_Failed
		return false
	}
	vw, vh := f32(800), f32(600)
	if w, h, ok := Core.engine_hud_window_size(); ok {
		vw = w
		vh = h
	}
	panel_w := min(f32(760), max(vw - 24, f32(320)))
	panel_h := min(f32(520), max(vh - 24, f32(280)))
	x0 := max((vw - panel_w) * 0.5, f32(0))
	y0 := max((vh - panel_h) * 0.5, f32(0))
	config := Core.Server_Browser_UI_Config {
		ui_ctx     = hud_ctx,
		parent     = 0,
		offsets    = {x0, y0, x0 + panel_w, y0 + panel_h},
		on_connect = project_demo_session_on_join_connect,
		on_close   = project_demo_session_on_join_close,
		user       = nil,
	}
	handle := Core.engine_server_browser_create_ui(config)
	if handle == nil {
		st.error = .Connect_Failed
		return false
	}
	st.browser = handle
	st.join_open = true
	st.join_close_requested = false
	// Always offer the local host as a direct endpoint in addition to LAN
	// discovery so two processes on one machine can connect without broadcast.
	port := project_demo_session_default_port()
	endpoint_buf: [64]u8
	endpoint := fmt.bprintf(endpoint_buf[:], "127.0.0.1:%d", int(port))
	_ = Core.engine_server_browser_add_direct(handle, endpoint)
	_ = Core.engine_server_browser_refresh(handle)
	return true
}

project_demo_session_close_join_ui :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st == nil do return
	if st.browser != nil {
		Core.engine_server_browser_destroy_ui(st.browser)
		st.browser = nil
	}
	st.join_open = false
	st.join_close_requested = false
}

@(private = "file")
project_demo_session_start_client :: proc() {
	st := &PROJECT_DEMO_SESSION
	if st == nil || !st.initialized || st.role != .None do return
	if st.connect_host_len == 0 || st.connect_port == 0 {
		st.error = .Connect_Failed
		PROJECT_MAIN_MENU.loading = false
		PROJECT_MAIN_MENU.connect_error = true
		return
	}
	host := string(st.connect_host_buf[:st.connect_host_len])
	config := project_demo_session_base_config()
	config.mode = .Client
	config.host = host
	config.port = st.connect_port
	config.map_key = DEMO_MAP_NAME
	config.local_only = false
	if !project_demo_session_install_hooks() {
		log.warn("[Demo] client could not install replication RPC/spawn hooks")
	}
	project_demo_session_clear_runtime_state()
	log.infof("[Demo] joining %s:%d", host, int(config.port))
	connect_ok := Core.engine_replication_connect_client(config)
	if !connect_ok {
		st.error = .Connect_Failed
		PROJECT_MAIN_MENU.loading = false
		PROJECT_MAIN_MENU.connect_error = true
		log.errorf("[Demo] failed to start client session to %s:%d", host, int(config.port))
		return
	}
	st.role = .Client
	st.connecting = true
	st.connect_frames = 0
	// Stay in the menu and show the loading state until the transport and
	// replication admission finish. Map loading happens on the connected tick.
	project_demo_session_close_join_ui()
	PROJECT_MAIN_MENU.active = true
	PROJECT_MAIN_MENU.loading = true
	PROJECT_MAIN_MENU.load_error = false
	PROJECT_MAIN_MENU.connect_error = false
	PROJECT_MAIN_MENU.page = .Main
	Core.engine_ui_set_game_capture(true)
	log.infof("[Demo] client session connecting to %s:%d", host, int(config.port))
}

project_demo_session_on_travel_failed :: proc "contextless" () {
	PROJECT_DEMO_SESSION.pending_host = false
}

@(private = "file")
project_demo_session_ensure_status_layer :: proc() -> bool {
	st := &PROJECT_DEMO_SESSION
	if st.hud_layer != Core.HUD_LAYER_INVALID do return true
	if !Core.engine_hud_available() do return false
	st.hud_layer = Core.engine_hud_layer_register(Core.HUD_Layer_Desc{
		name = "Game.SessionStatus",
	})
	return st.hud_layer != Core.HUD_LAYER_INVALID
}

@(private = "file")
project_demo_session_update_status_hud :: proc() {
	st := &PROJECT_DEMO_SESSION
	active := st.role != .None || st.error != .None
	if !active {
		if st.hud_used && st.hud_layer != Core.HUD_LAYER_INVALID {
			Core.engine_hud_clear(st.hud_layer)
		}
		st.hud_used = false
		return
	}
	if !project_demo_session_ensure_status_layer() {
		return
	}
	st.hud_used = true
	Core.engine_hud_clear(st.hud_layer)

	buf: [192]u8
	text := ""
	colour := [4]f32{0.92, 0.95, 0.98, 1.0}
	status: Core.Replication_Service_Status
	has_status := Core.engine_replication_status(&status)
	switch st.role {
	case .Hosting:
		colour = {0.55, 0.95, 0.65, 1.0}
		if has_status {
			text = fmt.bprintf(
				buf[:], "HOST  port %d  clients %d  entities %d  tick %d",
				int(st.host_port), status.client_count, status.entity_count, status.tick,
			)
		} else {
			text = fmt.bprintf(buf[:], "HOST  port %d", int(st.host_port))
		}
	case .Client:
		colour = {0.60, 0.85, 1.0, 1.0}
		if has_status {
			state_text := "CONNECTING"
			if project_demo_status_disconnected(status) {
				state_text = "DISCONNECTED"
				colour = {0.98, 0.42, 0.38, 1.0}
			} else if project_demo_status_connected(status) {
				state_text = "CONNECTED"
			}
			text = fmt.bprintf(
				buf[:], "CLIENT  %s  entities %d  tick %d",
				state_text, status.entity_count, status.tick,
			)
		} else {
			text = "CLIENT  CONNECTING"
		}
	case .None:
		colour = {0.98, 0.42, 0.38, 1.0}
		switch st.error {
		case .Host_Failed:    text = "HOST FAILED - see log"
		case .Connect_Failed: text = "JOIN FAILED - see log"
		case .None:
		}
	}
	if len(text) > 0 {
		_ = Core.engine_hud_text(Core.HUD_Text_Desc{
			text     = text,
			anchor   = .Top_Left,
			position = {12, 10},
			size     = 14,
			colour   = colour,
		}, st.hud_layer)
	}
}

project_demo_session_tick :: proc() {
	st := &PROJECT_DEMO_SESSION
	if !st.initialized do return
	// Map preparation mutates the map document and ECS world; run it at the
	// PreRender safe point so it never races BF_MapDB's PreUpdate streamer.
	project_demo_map_prepare()
	if st.join_close_requested {
		st.join_close_requested = false
		project_demo_session_close_join_ui()
		if PROJECT_MAIN_MENU.page == .Join do PROJECT_MAIN_MENU.page = .Main
	}
	if st.pending_host && project_demo_map_is_active() {
		st.pending_host = false
		project_demo_session_start_host()
	}
	if st.pending_connect {
		st.pending_connect = false
		project_demo_session_start_client()
	}
	project_demo_session_tick_day_clock()
	if st.role == .Hosting {
		project_demo_session_host_sync_day_seed()
		project_demo_session_host_view_sync()
	}
	if st.role == .Client {
		project_demo_session_client_tick()
	}
	if st.join_open && st.browser != nil {
		Core.engine_server_browser_step_ui(st.browser)
	}
	project_demo_session_update_status_hud()
}
