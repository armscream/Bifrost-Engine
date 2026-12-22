package Core

REPLICATION_MAX_COMPONENTS :: 8
REPLICATION_SERVICE_NAME :: "BF_REP.Service"
REPLICATION_SERVICE_ABI_VERSION :: u32(3)

// Input buttons use the same bit order as BF_REP's Rep_Input_Buttons.
REPLICATION_INPUT_JUMP     :: u16(1 << 0)
REPLICATION_INPUT_SPRINT   :: u16(1 << 1)
REPLICATION_INPUT_INTERACT :: u16(1 << 2)
REPLICATION_INPUT_FIRE     :: u16(1 << 3)

Replication_Ownership :: enum u8 {
	All = 0,
	Owner_Only,
	Skip_Owner,
}

Replication_Policy :: enum u8 {
	Static = 0,
	Dormant,
	Continuous,
}

Replication_Channel :: enum u8 {
	Unreliable = 0,
	Unreliable_Sequenced,
	Reliable,
	Reliable_Ordered,
}

Replication_Entry :: struct {
	component:        Network_Component_ID,
	ownership:        Replication_Ownership,
	policy:           Replication_Policy,
	priority:         u8,
	channel:          Replication_Channel,
	rate_floor_ticks: u32,
}

Replication :: struct {
	count:   u8,
	entries: [REPLICATION_MAX_COMPONENTS]Replication_Entry,
}

replication_make_entry :: proc(
	component_key: string,
	policy := Replication_Policy.Dormant,
	ownership := Replication_Ownership.All,
	priority: u8 = 0,
	channel := Replication_Channel.Reliable_Ordered,
	rate_floor_ticks: u32 = 0,
) -> Replication_Entry {
	return Replication_Entry {
		component        = network_component_id_from_key(component_key),
		ownership        = ownership,
		policy           = policy,
		priority         = priority,
		channel          = channel,
		rate_floor_ticks = rate_floor_ticks,
	}
}

replication_find_entry :: proc(
	component: ^Replication,
	id: Network_Component_ID,
) -> ^Replication_Entry {
	if component == nil || id == NETWORK_COMPONENT_ID_INVALID do return nil
	for i in 0 ..< int(component.count) {
		if component.entries[i].component == id {
			return &component.entries[i]
		}
	}
	return nil
}

replication_add_entry :: proc(
	component: ^Replication,
	entry: Replication_Entry,
) -> bool {
	if component == nil || entry.component == NETWORK_COMPONENT_ID_INVALID do return false
	if int(component.count) >= REPLICATION_MAX_COMPONENTS do return false
	if replication_find_entry(component, entry.component) != nil do return false
	component.entries[component.count] = entry
	component.count += 1
	return true
}

replication_remove_entry :: proc(
	component: ^Replication,
	id: Network_Component_ID,
) -> bool {
	if component == nil || id == NETWORK_COMPONENT_ID_INVALID do return false
	for i in 0 ..< int(component.count) {
		if component.entries[i].component != id do continue
		for j in i ..< int(component.count) - 1 {
			component.entries[j] = component.entries[j + 1]
		}
		component.count -= 1
		component.entries[component.count] = {}
		return true
	}
	return false
}

// Replication service ABI. BF_REP implements this contract and game code
// reaches it through the engine_replication_* SDK wrappers.
Replication_Service_State :: enum u8 {
	Offline = 0,
	Starting,
	Running,
	Stopping,
	Failed,
}

Replication_Connection_State :: enum u8 {
	Unknown = 0,
	Disconnected,
	Connecting,
	Connected,
}

Replication_Disconnect_Reason :: enum u8 {
	None = 0,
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

Replication_Service_Status :: struct {
	mode:              Session_Mode,
	state:             Replication_Service_State,
	tick:              u64,
	client_count:      u32,
	entity_count:      u32,
	connection_state:  Replication_Connection_State,
	disconnect_reason: Replication_Disconnect_Reason,
}

Replication_Component_Desc :: struct {
	key:       string,
	stable_id: Network_Component_ID,
	codec:     rawptr,
}

Replication_Server_Info :: struct {
	server_name:       string,
	map_key:           string,
	protocol_version:  u32,
	engine_version:    Version,
	game_version:      Version,
	schema_hash:       u64,
	player_count:      u32,
	max_players:       u32,
	password_required: bool,
}

Replication_Entity_State :: struct {
	network_entity_id: u64,
	owner:             u32,
	replicated:        bool,
}

// -- RPC ----------------------------------------------------------------------

Replication_RPC_Target :: enum u8 {
	Server = 0,
	Client,
	Multicast,
}

Replication_RPC_Message :: struct {
	id:            u32,
	target:        Replication_RPC_Target,
	sender:        u32,
	target_client: u32,
	// Borrowed for the duration of the handler call.
	payload:       []u8,
}

Replication_RPC_Handler :: proc(
	message: ^Replication_RPC_Message,
	user_data: rawptr,
) -> bool

// -- Component codecs ----------------------------------------------------------
//
// Replication_Component_Desc.codec points at a Replication_Codec. Codecs own
// the wire layout for one stable network component key. Encode/decode operate
// on the active ECS world for the session; handles are entity handles.

Replication_Codec_Encode_Proc :: proc(
	entity: Entity_Handle,
	out: ^[dynamic]u8,
	user_data: rawptr,
) -> bool

Replication_Codec_Decode_Proc :: proc(
	entity: Entity_Handle,
	payload: []u8,
	user_data: rawptr,
) -> bool

Replication_Codec_Validate_Proc :: proc(payload: []u8, user_data: rawptr) -> bool

Replication_Codec_Remove_Proc :: proc(entity: Entity_Handle, user_data: rawptr) -> bool

Replication_Codec :: struct {
	encode:    Replication_Codec_Encode_Proc,
	decode:    Replication_Codec_Decode_Proc,
	validate:  Replication_Codec_Validate_Proc,
	remove:    Replication_Codec_Remove_Proc,
	max_error: f32,
	user_data: rawptr,
}

// Generic runtime-spawn hook. Invoked for entities already present when a
// server starts and for entities spawned while it runs, so gameplay code can
// add replication declarations without polling archetypes every tick.
Replication_Entity_Spawn_Proc :: proc(entity: Entity_Handle, user_data: rawptr)

// -- RepNotify ----------------------------------------------------------------

Replication_Notify_Message :: struct {
	entity:            Entity_Handle,
	network_entity_id: u64,
	component:         Network_Component_ID,
	revision:          u64,
}

Replication_Notify_Handler :: proc(
	message: ^Replication_Notify_Message,
	user_data: rawptr,
)

// -- Prediction / input -------------------------------------------------------

Replication_Prediction_Config :: struct {
	fixed_dt:             f32,
	move_speed:           f32,
	max_inputs_per_tick:  u32,
	smoothing_ticks:      u32,
	correction_threshold: f32,
	position_min:         [3]f32,
	position_max:         [3]f32,
	velocity_min:         [3]f32,
	velocity_max:         [3]f32,
}

Replication_Move_State :: struct {
	position:       [3]f32,
	velocity:       [3]f32,
	yaw:            f32,
	interact_count: u16,
}

Replication_Input_Sample :: struct {
	move_x:  f32,
	move_z:  f32,
	yaw:     f32,
	buttons: u16,
}

Replication_Move_Step_Proc :: proc(
	state: ^Replication_Move_State,
	input: Replication_Input_Sample,
	dt: f32,
	user_data: rawptr,
)

Replication_Input_Validate_Proc :: proc(
	entity: Entity_Handle,
	input: Replication_Input_Sample,
	current: Replication_Move_State,
	candidate: Replication_Move_State,
	user_data: rawptr,
) -> bool

// -- Lag compensation ---------------------------------------------------------

Replication_Lag_Apply_Proc :: proc(
	entity: Entity_Handle,
	position: [3]f32,
	rotation: quaternion128,
	scale: [3]f32,
	user_data: rawptr,
)

Replication_Lag_Trace_Proc :: proc(
	entity: Entity_Handle,
	position: [3]f32,
	rotation: quaternion128,
	scale: [3]f32,
	user_data: rawptr,
) -> bool

Replication_Lag_Settings :: struct {
	history_ticks:        u32,
	use_physics_snapshot: bool,
	apply:                Replication_Lag_Apply_Proc,
	apply_data:           rawptr,
}

Replication_Lag_Trace_Result :: struct {
	hit:           Entity_Handle,
	hit_position:  [3]f32,
	hit_rotation:  quaternion128,
	hit_scale:     [3]f32,
	tested:        int,
}

// -- Terrain deformation hooks ------------------------------------------------

Replication_Terrain_Tool :: enum u8 {
	Raise = 0,
	Lower,
	Smooth,
	Flatten,
	Stamp,
	Squash,
}

Replication_Terrain_Command :: struct {
	tool:            Replication_Terrain_Tool,
	center_x:        i32,
	center_z:        i32,
	radius:          f32,
	strength:        f32,
	falloff:         f32,
	sequence:        u64,
	region:          u32,
	seed:            u32,
	profile_id:      u32,
	noise_amplitude: f32,
	noise_frequency: f32,
	noise_octaves:   u32,
	rim_offset:      f32,
	rim_width:       f32,
	rim_gain:        f32,
	max_depth:       f32,
}

Replication_Terrain_Page_Key :: struct {
	region: u32,
	page_x: u32,
	page_z: u32,
}

Replication_Terrain_Page :: struct {
	key:      Replication_Terrain_Page_Key,
	width:    u16,
	height:   u16,
	offset:   f32,
	scale:    f32,
	sequence: u64,
	samples:  []i16,
}

Replication_Terrain_Apply_Command_Proc :: proc(
	user: rawptr,
	command: Replication_Terrain_Command,
) -> bool

Replication_Terrain_Collect_Pages_Proc :: proc(
	user: rawptr,
	command: Replication_Terrain_Command,
	out: ^[dynamic]Replication_Terrain_Page_Key,
) -> bool

Replication_Terrain_Capture_Page_Proc :: proc(
	user: rawptr,
	key: Replication_Terrain_Page_Key,
	out: ^Replication_Terrain_Page,
) -> bool

Replication_Terrain_Apply_Page_Proc :: proc(
	user: rawptr,
	page: ^Replication_Terrain_Page,
) -> bool

Replication_Terrain_Persist_Page_Proc :: proc(
	user: rawptr,
	key: Replication_Terrain_Page_Key,
	data: []u8,
) -> bool

Replication_Terrain_Load_Page_Proc :: proc(
	user: rawptr,
	key: Replication_Terrain_Page_Key,
	out: ^[dynamic]u8,
) -> bool

Replication_Terrain_Backend :: struct {
	user:                  rawptr,
	apply_command:         Replication_Terrain_Apply_Command_Proc,
	collect_command_pages: Replication_Terrain_Collect_Pages_Proc,
	capture_page:          Replication_Terrain_Capture_Page_Proc,
	apply_page:            Replication_Terrain_Apply_Page_Proc,
	persist_page:          Replication_Terrain_Persist_Page_Proc,
	load_page:             Replication_Terrain_Load_Page_Proc,
}

// -- Service metrics and deterministic replay hooks ---------------------------

Replication_Service_Metrics :: struct {
	ticks:                         u64,
	gather_ns:                     u64,
	gather_calls:                  u64,
	interest_ns:                   u64,
	interest_calls:                u64,
	snapshot_build_ns:             u64,
	snapshot_build_calls:          u64,
	delta_build_ns:                u64,
	delta_build_calls:             u64,
	serialize_ns:                  u64,
	serialize_calls:               u64,
	update_ns:                     u64,
	update_calls:                  u64,
	records_out:                   u64,
	messages_out:                  u64,
	bytes_out:                     u64,
	bytes_in:                      u64,
	peak_client_bytes:             int,
	wire_bytes_per_client_second:  f32,
}

Replication_Replay_Event_Kind :: enum u8 {
	Tick = 0,
	Input,
	Terrain_Brush,
}

Replication_Replay_Input :: struct {
	tick:   u64,
	client: u32,
	entity: Entity_Handle,
	seq:    u64,
	sample: Replication_Input_Sample,
}

Replication_Replay_Event :: struct {
	kind:    Replication_Replay_Event_Kind,
	tick:    u64,
	client:  u32,
	entity:  Entity_Handle,
	seq:     u64,
	sample:  Replication_Input_Sample,
	terrain: Replication_Terrain_Command,
}

Replication_Replay_Event_Proc :: proc(
	event: ^Replication_Replay_Event,
	user_data: rawptr,
) -> bool

Replication_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	register_component: proc(
		instance: rawptr,
		desc: ^Replication_Component_Desc,
	) -> (Network_Component_ID, bool),

	start_dedicated_server: proc(instance: rawptr, config: ^Session_Config) -> bool,
	start_listen_server:    proc(instance: rawptr, config: ^Session_Config) -> bool,
	connect_client:         proc(instance: rawptr, host: string, port: u16, config: ^Session_Config) -> bool,
	stop:                   proc(instance: rawptr) -> bool,
	tick:                   proc(instance: rawptr, dt: f32) -> bool,
	status:                 proc(instance: rawptr, out: ^Replication_Service_Status) -> bool,

	entry_add:    proc(instance: rawptr, entity: Entity_Handle, entry: Replication_Entry) -> bool,
	entry_remove: proc(instance: rawptr, entity: Entity_Handle, component: Network_Component_ID) -> bool,
	entry_clear:  proc(instance: rawptr, entity: Entity_Handle) -> bool,
	set_owner:    proc(instance: rawptr, entity: Entity_Handle, owner: u32) -> bool,
	mark_dirty:   proc(instance: rawptr, entity: Entity_Handle, component: Network_Component_ID) -> bool,
	entity_state: proc(instance: rawptr, entity: Entity_Handle, out: ^Replication_Entity_State) -> bool,

	rpc_register:    proc(instance: rawptr, id: u32, name: string, handler: rawptr) -> bool,
	rpc_send:        proc(instance: rawptr, id: u32, target: u32, payload: []u8) -> bool,
	notify_register: proc(instance: rawptr, component: Network_Component_ID, handler: rawptr) -> bool,
	// In a Client session the local client sends these updates to the server;
	// on a server `client == 0` targets the listen host's local client view.
	set_interest:    proc(instance: rawptr, client: u32, position: [3]f32, radius: f32) -> bool,
	request_chunk:   proc(instance: rawptr, client: u32, chunk: u64, release: bool) -> bool,

	server_info: proc(instance: rawptr, out: ^Replication_Server_Info) -> bool,

	// ABI v2: explicit gameplay/service hooks. Existing fields above stay in
	// place; new operations are appended.
	rpc_set_user_data:     proc(instance: rawptr, user_data: rawptr) -> bool,
	rpc_send_ex:           proc(instance: rawptr, id: u32, target: Replication_RPC_Target, target_client: u32, payload: []u8) -> bool,
	notify_set_user_data:  proc(instance: rawptr, user_data: rawptr) -> bool,
	entity_from_network_id: proc(instance: rawptr, network_id: u64, out: ^Entity_Handle) -> bool,

	prediction_configure_server: proc(
		instance: rawptr,
		config: ^Replication_Prediction_Config,
		mover: Replication_Move_Step_Proc,
		mover_data: rawptr,
		validate: Replication_Input_Validate_Proc,
		validate_data: rawptr,
	) -> bool,
	prediction_configure_client: proc(
		instance: rawptr,
		config: ^Replication_Prediction_Config,
		mover: Replication_Move_Step_Proc,
		mover_data: rawptr,
	) -> bool,
	prediction_track: proc(instance: rawptr, entity: Entity_Handle, owner: u32) -> bool,
	prediction_send_input: proc(instance: rawptr, entity: Entity_Handle, sample: Replication_Input_Sample) -> bool,
	prediction_server_state: proc(instance: rawptr, entity: Entity_Handle, out: ^Replication_Move_State, out_last_seq: ^u64) -> bool,
	prediction_client_state: proc(instance: rawptr, entity: Entity_Handle, out: ^Replication_Move_State, out_acked_seq: ^u64) -> bool,

	lag_configure: proc(instance: rawptr, settings: ^Replication_Lag_Settings) -> bool,
	lag_trace: proc(
		instance: rawptr,
		target_tick: f32,
		exclude: Entity_Handle,
		trace: Replication_Lag_Trace_Proc,
		trace_data: rawptr,
		out: ^Replication_Lag_Trace_Result,
	) -> bool,

	terrain_set_server_backend: proc(instance: rawptr, backend: ^Replication_Terrain_Backend) -> bool,
	terrain_set_client_backend: proc(instance: rawptr, backend: ^Replication_Terrain_Backend) -> bool,
	terrain_apply_command: proc(instance: rawptr, command: Replication_Terrain_Command) -> bool,

	// Session worlds for in-process local-host/PIE rendering. Appended so older
	// offsets stay valid: the server world is authoritative and the local world
	// is the listen host's client view.
	session_world: proc(instance: rawptr) -> rawptr,
	local_world:   proc(instance: rawptr) -> rawptr,

	// ABI v3: service-level metrics and deterministic replay hooks. Appended
	// after the v2 and world operations so older offsets remain valid.
	metrics:                proc(instance: rawptr, out: ^Replication_Service_Metrics) -> bool,
	replay_clear:           proc(instance: rawptr) -> bool,
	replay_record_tick:     proc(instance: rawptr, tick: u64) -> bool,
	replay_record_input:    proc(instance: rawptr, input: ^Replication_Replay_Input) -> bool,
	replay_record_terrain:  proc(instance: rawptr, tick: u64, command: Replication_Terrain_Command) -> bool,
	replay_export:          proc(instance: rawptr, buffer: []u8, out_size: ^int) -> bool,
	replay_import:          proc(instance: rawptr, data: []u8) -> bool,
	replay_play:            proc(instance: rawptr, callback: Replication_Replay_Event_Proc, user_data: rawptr) -> bool,
	replay_event_count:     proc(instance: rawptr) -> int,

	// ABI v3 addendum: listen-host view ownership, runtime-spawn hooks and
	// explicit network id assignment. Appended so older offsets stay valid.
	local_view_active:    proc(instance: rawptr) -> bool,
	set_spawn_hook:       proc(
		instance: rawptr,
		hook: Replication_Entity_Spawn_Proc,
		user_data: rawptr,
	) -> bool,
	ensure_entity_network_id: proc(
		instance: rawptr,
		entity: Entity_Handle,
		out: ^u64,
	) -> bool,

	// ABI v3 addendum: client presentation interpolation. `interpolation_enable`
	// turns on per-delta transform tracking for the session's client view;
	// `sample_present_transform` returns the interpolated presentation transform
	// for an entity at the session's current presentation time. Appended so older
	// offsets stay valid.
	interpolation_enable: proc(instance: rawptr, enabled: bool) -> bool,
	sample_present_transform: proc(
		instance: rawptr,
		entity: Entity_Handle,
		out: ^Map_DB_Transform,
	) -> bool,
}

@(private)
replication_service :: proc() -> ^Replication_Service_ABI {
	return service_abi(REPLICATION_SERVICE_NAME, Replication_Service_ABI)
}

engine_replication_register_component :: proc(
	desc: Replication_Component_Desc,
) -> (Network_Component_ID, bool) {
	svc := replication_service()
	if svc == nil || svc.register_component == nil do return NETWORK_COMPONENT_ID_INVALID, false
	copy := desc
	return svc.register_component(svc.instance, &copy)
}

engine_replication_start_dedicated_server :: proc(config: Session_Config) -> bool {
	svc := replication_service()
	if svc == nil || svc.start_dedicated_server == nil do return false
	copy := config
	return svc.start_dedicated_server(svc.instance, &copy)
}

engine_replication_start_listen_server :: proc(config: Session_Config) -> bool {
	svc := replication_service()
	if svc == nil || svc.start_listen_server == nil do return false
	copy := config
	return svc.start_listen_server(svc.instance, &copy)
}

engine_replication_connect_client :: proc(config: Session_Config) -> bool {
	svc := replication_service()
	if svc == nil || svc.connect_client == nil do return false
	copy := config
	return svc.connect_client(svc.instance, config.host, config.port, &copy)
}

engine_replication_stop :: proc() -> bool {
	svc := replication_service()
	if svc == nil || svc.stop == nil do return false
	return svc.stop(svc.instance)
}

engine_replication_session_world :: proc() -> rawptr {
	svc := replication_service()
	if svc == nil || svc.session_world == nil do return nil
	return svc.session_world(svc.instance)
}

engine_replication_local_world :: proc() -> rawptr {
	svc := replication_service()
	if svc == nil || svc.local_world == nil do return nil
	return svc.local_world(svc.instance)
}

engine_replication_tick :: proc(dt: f32) -> bool {
	svc := replication_service()
	if svc == nil || svc.tick == nil do return false
	return svc.tick(svc.instance, dt)
}

engine_replication_status :: proc(out: ^Replication_Service_Status) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.status == nil do return false
	return svc.status(svc.instance, out)
}

engine_replication_entry_add :: proc(entity: Entity_Handle, entry: Replication_Entry) -> bool {
	svc := replication_service()
	if svc == nil || svc.entry_add == nil do return false
	return svc.entry_add(svc.instance, entity, entry)
}

engine_replication_entry_remove :: proc(entity: Entity_Handle, component_key: string) -> bool {
	if len(component_key) == 0 do return false
	svc := replication_service()
	if svc == nil || svc.entry_remove == nil do return false
	return svc.entry_remove(svc.instance, entity, network_component_id_from_key(component_key))
}

engine_replication_entry_clear :: proc(entity: Entity_Handle) -> bool {
	svc := replication_service()
	if svc == nil || svc.entry_clear == nil do return false
	return svc.entry_clear(svc.instance, entity)
}

engine_replication_set_owner :: proc(entity: Entity_Handle, owner: u32) -> bool {
	svc := replication_service()
	if svc == nil || svc.set_owner == nil do return false
	return svc.set_owner(svc.instance, entity, owner)
}

engine_replication_mark_dirty :: proc(entity: Entity_Handle, component_key: string) -> bool {
	if len(component_key) == 0 do return false
	svc := replication_service()
	if svc == nil || svc.mark_dirty == nil do return false
	return svc.mark_dirty(svc.instance, entity, network_component_id_from_key(component_key))
}

engine_replication_entity_state :: proc(entity: Entity_Handle, out: ^Replication_Entity_State) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.entity_state == nil do return false
	return svc.entity_state(svc.instance, entity, out)
}

engine_replication_rpc_register :: proc(id: u32, name: string, handler: rawptr) -> bool {
	svc := replication_service()
	if svc == nil || svc.rpc_register == nil do return false
	return svc.rpc_register(svc.instance, id, name, handler)
}

engine_replication_rpc_send :: proc(id: u32, target: u32, payload: []u8) -> bool {
	svc := replication_service()
	if svc == nil || svc.rpc_send == nil do return false
	return svc.rpc_send(svc.instance, id, target, payload)
}

engine_replication_notify_register :: proc(component_key: string, handler: rawptr) -> bool {
	if len(component_key) == 0 do return false
	svc := replication_service()
	if svc == nil || svc.notify_register == nil do return false
	return svc.notify_register(svc.instance, network_component_id_from_key(component_key), handler)
}

// engine_replication_set_interest updates chunk interest for a server-side
// client id, or sends the local client's interest update in a Client session.
// On a listen host client id 0 targets the local client view.
engine_replication_set_interest :: proc(client: u32, position: [3]f32, radius: f32) -> bool {
	svc := replication_service()
	if svc == nil || svc.set_interest == nil do return false
	return svc.set_interest(svc.instance, client, position, radius)
}

// engine_replication_request_chunk requests or releases one chunk subscription.
engine_replication_request_chunk :: proc(client: u32, chunk: u64, release: bool) -> bool {
	svc := replication_service()
	if svc == nil || svc.request_chunk == nil do return false
	return svc.request_chunk(svc.instance, client, chunk, release)
}

engine_replication_server_info :: proc(out: ^Replication_Server_Info) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.server_info == nil do return false
	return svc.server_info(svc.instance, out)
}

engine_replication_rpc_set_user_data :: proc(user_data: rawptr) -> bool {
	svc := replication_service()
	if svc == nil || svc.rpc_set_user_data == nil do return false
	return svc.rpc_set_user_data(svc.instance, user_data)
}

// engine_replication_rpc_send_ex sends an RPC with an explicit target role.
engine_replication_rpc_send_ex :: proc(
	id: u32,
	target: Replication_RPC_Target,
	target_client: u32 = 0,
	payload: []u8 = nil,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.rpc_send_ex == nil do return false
	return svc.rpc_send_ex(svc.instance, id, target, target_client, payload)
}

engine_replication_rpc_send_to_server :: proc(id: u32, payload: []u8 = nil) -> bool {
	return engine_replication_rpc_send_ex(id, .Server, 0, payload)
}

engine_replication_rpc_send_to_client :: proc(id: u32, client: u32, payload: []u8 = nil) -> bool {
	if client == 0 do return false
	return engine_replication_rpc_send_ex(id, .Client, client, payload)
}

engine_replication_rpc_send_multicast :: proc(id: u32, payload: []u8 = nil) -> bool {
	return engine_replication_rpc_send_ex(id, .Multicast, 0, payload)
}

engine_replication_notify_set_user_data :: proc(user_data: rawptr) -> bool {
	svc := replication_service()
	if svc == nil || svc.notify_set_user_data == nil do return false
	return svc.notify_set_user_data(svc.instance, user_data)
}

engine_replication_entity_from_network_id :: proc(network_id: u64) -> (Entity_Handle, bool) {
	if network_id == 0 do return ENTITY_HANDLE_INVALID, false
	svc := replication_service()
	if svc == nil || svc.entity_from_network_id == nil {
		return ENTITY_HANDLE_INVALID, false
	}
	out: Entity_Handle
	if !svc.entity_from_network_id(svc.instance, network_id, &out) {
		return ENTITY_HANDLE_INVALID, false
	}
	return out, true
}

engine_replication_prediction_configure_server :: proc(
	config: Replication_Prediction_Config,
	mover: Replication_Move_Step_Proc = nil,
	mover_data: rawptr = nil,
	validate: Replication_Input_Validate_Proc = nil,
	validate_data: rawptr = nil,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.prediction_configure_server == nil do return false
	copy := config
	return svc.prediction_configure_server(
		svc.instance, &copy, mover, mover_data, validate, validate_data,
	)
}

engine_replication_prediction_configure_client :: proc(
	config: Replication_Prediction_Config,
	mover: Replication_Move_Step_Proc = nil,
	mover_data: rawptr = nil,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.prediction_configure_client == nil do return false
	copy := config
	return svc.prediction_configure_client(svc.instance, &copy, mover, mover_data)
}

engine_replication_prediction_track :: proc(entity: Entity_Handle, owner: u32 = 0) -> bool {
	svc := replication_service()
	if svc == nil || svc.prediction_track == nil do return false
	return svc.prediction_track(svc.instance, entity, owner)
}

engine_replication_prediction_send_input :: proc(
	entity: Entity_Handle,
	sample: Replication_Input_Sample,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.prediction_send_input == nil do return false
	return svc.prediction_send_input(svc.instance, entity, sample)
}

engine_replication_prediction_server_state :: proc(
	entity: Entity_Handle,
	out: ^Replication_Move_State,
	out_last_seq: ^u64 = nil,
) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.prediction_server_state == nil do return false
	return svc.prediction_server_state(svc.instance, entity, out, out_last_seq)
}

engine_replication_prediction_client_state :: proc(
	entity: Entity_Handle,
	out: ^Replication_Move_State,
	out_acked_seq: ^u64 = nil,
) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.prediction_client_state == nil do return false
	return svc.prediction_client_state(svc.instance, entity, out, out_acked_seq)
}

engine_replication_lag_configure :: proc(settings: Replication_Lag_Settings) -> bool {
	svc := replication_service()
	if svc == nil || svc.lag_configure == nil do return false
	copy := settings
	return svc.lag_configure(svc.instance, &copy)
}

engine_replication_lag_trace :: proc(
	target_tick: f32,
	trace: Replication_Lag_Trace_Proc,
	trace_data: rawptr = nil,
	exclude: Entity_Handle = ENTITY_HANDLE_INVALID,
	out: ^Replication_Lag_Trace_Result = nil,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.lag_trace == nil || trace == nil do return false
	local: Replication_Lag_Trace_Result
	if !svc.lag_trace(svc.instance, target_tick, exclude, trace, trace_data, &local) {
		return false
	}
	if out != nil do out^ = local
	return true
}

engine_replication_terrain_set_server_backend :: proc(backend: Replication_Terrain_Backend) -> bool {
	svc := replication_service()
	if svc == nil || svc.terrain_set_server_backend == nil do return false
	copy := backend
	return svc.terrain_set_server_backend(svc.instance, &copy)
}

engine_replication_terrain_set_client_backend :: proc(backend: Replication_Terrain_Backend) -> bool {
	svc := replication_service()
	if svc == nil || svc.terrain_set_client_backend == nil do return false
	copy := backend
	return svc.terrain_set_client_backend(svc.instance, &copy)
}

engine_replication_terrain_apply_command :: proc(command: Replication_Terrain_Command) -> bool {
	svc := replication_service()
	if svc == nil || svc.terrain_apply_command == nil do return false
	return svc.terrain_apply_command(svc.instance, command)
}

engine_replication_metrics :: proc(out: ^Replication_Service_Metrics) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.metrics == nil do return false
	return svc.metrics(svc.instance, out)
}

engine_replication_replay_clear :: proc() -> bool {
	svc := replication_service()
	if svc == nil || svc.replay_clear == nil do return false
	return svc.replay_clear(svc.instance)
}

engine_replication_replay_record_tick :: proc(tick: u64) -> bool {
	svc := replication_service()
	if svc == nil || svc.replay_record_tick == nil do return false
	return svc.replay_record_tick(svc.instance, tick)
}

engine_replication_replay_record_input :: proc(input: Replication_Replay_Input) -> bool {
	svc := replication_service()
	if svc == nil || svc.replay_record_input == nil do return false
	copy := input
	return svc.replay_record_input(svc.instance, &copy)
}

engine_replication_replay_record_terrain :: proc(
	tick: u64,
	command: Replication_Terrain_Command,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.replay_record_terrain == nil do return false
	return svc.replay_record_terrain(svc.instance, tick, command)
}

engine_replication_replay_export :: proc(buffer: []u8, out_size: ^int = nil) -> bool {
	if out_size == nil do return false
	svc := replication_service()
	if svc == nil || svc.replay_export == nil do return false
	return svc.replay_export(svc.instance, buffer, out_size)
}

engine_replication_replay_import :: proc(data: []u8) -> bool {
	svc := replication_service()
	if svc == nil || svc.replay_import == nil do return false
	return svc.replay_import(svc.instance, data)
}

engine_replication_replay_play :: proc(
	callback: Replication_Replay_Event_Proc,
	user_data: rawptr = nil,
) -> bool {
	if callback == nil do return false
	svc := replication_service()
	if svc == nil || svc.replay_play == nil do return false
	return svc.replay_play(svc.instance, callback, user_data)
}

engine_replication_replay_event_count :: proc() -> int {
	svc := replication_service()
	if svc == nil || svc.replay_event_count == nil do return 0
	return svc.replay_event_count(svc.instance)
}

// engine_replication_local_view_active reports whether a listen server has
// attached its loopback client view world to the renderer. Host-side code must
// not overwrite the renderer world while this is true.
engine_replication_local_view_active :: proc() -> bool {
	svc := replication_service()
	if svc == nil || svc.local_view_active == nil do return false
	return svc.local_view_active(svc.instance)
}

engine_replication_set_spawn_hook :: proc(
	hook: Replication_Entity_Spawn_Proc,
	user_data: rawptr = nil,
) -> bool {
	svc := replication_service()
	if svc == nil || svc.set_spawn_hook == nil do return false
	return svc.set_spawn_hook(svc.instance, hook, user_data)
}

// engine_replication_set_interpolation toggles client-side transform
// interpolation tracking. Presentation code enables it and samples poses with
// engine_replication_sample_present_transform.
engine_replication_set_interpolation :: proc(enabled: bool) -> bool {
	svc := replication_service()
	if svc == nil || svc.interpolation_enable == nil do return false
	return svc.interpolation_enable(svc.instance, enabled)
}

// engine_replication_sample_present_transform samples the interpolated
// presentation transform for `entity` at the session's current presentation
// time. Returns false when interpolation is disabled or no segment is tracked.
engine_replication_sample_present_transform :: proc(
	entity: Entity_Handle,
	out: ^Map_DB_Transform,
) -> bool {
	if out == nil do return false
	svc := replication_service()
	if svc == nil || svc.sample_present_transform == nil do return false
	return svc.sample_present_transform(svc.instance, entity, out)
}

engine_replication_ensure_entity_network_id :: proc(
	entity: Entity_Handle,
) -> (network_id: u64, ok: bool) {
	if entity == ENTITY_HANDLE_INVALID do return 0, false
	svc := replication_service()
	if svc == nil || svc.ensure_entity_network_id == nil do return 0, false
	out: u64
	if !svc.ensure_entity_network_id(svc.instance, entity, &out) {
		return 0, false
	}
	return out, out != 0
}
