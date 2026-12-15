package Core

REPLICATION_MAX_COMPONENTS :: 8
REPLICATION_SERVICE_NAME :: "BF_REP.Service"
REPLICATION_SERVICE_ABI_VERSION :: u32(1)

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

Replication_Service_Status :: struct {
	mode:         Session_Mode,
	state:        Replication_Service_State,
	tick:         u64,
	client_count: u32,
	entity_count: u32,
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
	set_interest:    proc(instance: rawptr, client: u32, position: [3]f32, radius: f32) -> bool,
	request_chunk:   proc(instance: rawptr, client: u32, chunk: u64, release: bool) -> bool,

	server_info: proc(instance: rawptr, out: ^Replication_Server_Info) -> bool,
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

engine_replication_set_interest :: proc(client: u32, position: [3]f32, radius: f32) -> bool {
	svc := replication_service()
	if svc == nil || svc.set_interest == nil do return false
	return svc.set_interest(svc.instance, client, position, radius)
}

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
