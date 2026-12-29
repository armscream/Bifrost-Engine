// Project/tests_demo_session.odin
//
// Stubbed Core service ABIs verify the demo session wiring: hook/RPC
// registration, runtime-spawn replication entries, server-side join ownership,
// client spawn response/input handlers, and listen-host renderer world safety.

package demo

import "core:testing"
import Core "../../Engine/src/Core"

@(private = "file")
Demo_Session_Test_Component_Key :: struct {
	entity:        Core.Entity_Handle,
	type_key:      string,
	instance_name: string,
}

@(private = "file")
Demo_Session_Test_State :: struct {
	spawn_hook:             Core.Replication_Entity_Spawn_Proc,
	spawn_hook_user_data:   rawptr,
	rpc_handlers:           map[u32]rawptr,
	rpc_user_data_calls:    int,
	rpc_user_data:          rawptr,
	entry_adds:             [dynamic]Core.Replication_Entry,
	entry_add_entity:       Core.Entity_Handle,
	owner_calls:            int,
	owner_entity:           Core.Entity_Handle,
	owner_client:           u32,
	network_id_calls:       int,
	network_id_entity:      Core.Entity_Handle,
	network_id_value:       u64,
	sent_rpc_calls:         int,
	sent_rpc_id:            u32,
	sent_rpc_target:        Core.Replication_RPC_Target,
	sent_rpc_client:        u32,
	sent_rpc_payload:       [64]u8,
	sent_rpc_len:           int,
	local_view_active:      bool,
	interpolation_enabled:  bool,
	interpolation_enable_calls: int,
	sample_present_calls:   int,
	sample_present_available: bool,
	sample_present_transform: Core.Map_DB_Transform,
	transform_available:    bool,
	transform_result:       Core.Map_DB_Transform,
	transform_get_calls:    int,
	alive_entities:         map[Core.Entity_Handle]bool,
	archetypes:             map[Core.Entity_Handle]string,
	components:             map[Demo_Session_Test_Component_Key]bool,
	spawn_node:             Core.Entity_Handle,
	spawned_player:         Core.Entity_Handle,
	spawn_player_calls:     int,
	component_set_calls:    int,
	component_set_entity:   Core.Entity_Handle,
	component_set_key:      string,
	component_set_instance: string,
	component_set_fields:   [16]Core.Component_Field_Value,
	component_set_count:    int,
	active_world:           rawptr,
	renderer_world:         rawptr,
	renderer_set_calls:     int,
	renderer_set_world:     rawptr,
	atmosphere_available:   bool,
	atmosphere:             Core.Atmosphere_Settings,
	atmosphere_set_calls:   int,
	atmosphere_set_value:   Core.Atmosphere_Settings,
	climate_available:      bool,
	climate:                Core.Climate_Settings,
	climate_set_calls:      int,
	climate_set_value:      Core.Climate_Settings,
	connect_client_result:  bool,
	connect_client_calls:   int,
	stop_calls:             int,
	status_available:       bool,
	status_calls:           int,
	status:                 Core.Replication_Service_Status,
}

@(private = "file")
DEMO_SESSION_TEST := Demo_Session_Test_State{}

@(private = "file")
demo_session_test_begin :: proc() {
	DEMO_SESSION_TEST = Demo_Session_Test_State{
		rpc_handlers       = make(map[u32]rawptr),
		entry_adds         = make([dynamic]Core.Replication_Entry, 0, 8),
		alive_entities     = make(map[Core.Entity_Handle]bool),
		archetypes         = make(map[Core.Entity_Handle]string),
		components         = make(map[Demo_Session_Test_Component_Key]bool),
		spawn_node         = Core.ENTITY_HANDLE_INVALID,
		spawned_player     = Core.ENTITY_HANDLE_INVALID,
		entry_add_entity   = Core.ENTITY_HANDLE_INVALID,
		owner_entity       = Core.ENTITY_HANDLE_INVALID,
		network_id_entity  = Core.ENTITY_HANDLE_INVALID,
		component_set_entity = Core.ENTITY_HANDLE_INVALID,
	}
}

@(private = "file")
demo_session_test_end :: proc() {
	delete(DEMO_SESSION_TEST.rpc_handlers)
	delete(DEMO_SESSION_TEST.entry_adds)
	delete(DEMO_SESSION_TEST.alive_entities)
	delete(DEMO_SESSION_TEST.archetypes)
	delete(DEMO_SESSION_TEST.components)
	DEMO_SESSION_TEST = {}
}

@(private = "file")
demo_session_test_mark_character :: proc(entity: Core.Entity_Handle) {
	st := &DEMO_SESSION_TEST
	st.alive_entities[entity] = true
	st.archetypes[entity] = DEMO_MAP_CHARACTER_ARCHETYPE
	keys := [7]Demo_Session_Test_Component_Key{
		{entity = entity, type_key = "transform", instance_name = ""},
		{entity = entity, type_key = "render_model", instance_name = ""},
		{entity = entity, type_key = "character_move_intent", instance_name = ""},
		{entity = entity, type_key = "character_mover", instance_name = ""},
		{entity = entity, type_key = "camera", instance_name = "FirstPerson"},
		{entity = entity, type_key = "camera", instance_name = "ThirdPerson"},
		{entity = entity, type_key = "spring_arm", instance_name = "ThirdPersonArm"},
	}
	for key in keys do st.components[key] = true
}

@(private = "file")
demo_session_test_put_u64_le :: proc(buf: []u8, value: u64) {
	for i in 0 ..< 8 do buf[i] = u8(value >> (u64(i) * 8))
}

@(private = "file")
demo_session_test_put_f32_le :: proc(buf: []u8, value: f32) {
	raw := transmute(u32)value
	for i in 0 ..< 4 do buf[i] = u8(raw >> (u32(i) * 8))
}

@(private = "file")
demo_session_test_get_u64_le :: proc(buf: []u8) -> u64 {
	value: u64
	for i in 0 ..< 8 do value |= u64(buf[i]) << (u64(i) * 8)
	return value
}

// -- replication service stubs -------------------------------------------------

@(private = "file")
demo_session_test_rep_state :: proc(instance: rawptr) -> ^Demo_Session_Test_State {
	return cast(^Demo_Session_Test_State)instance
}

@(private = "file")
demo_session_test_set_spawn_hook :: proc(
	instance: rawptr,
	hook: Core.Replication_Entity_Spawn_Proc,
	user_data: rawptr,
) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.spawn_hook = hook
	st.spawn_hook_user_data = user_data
	return true
}

@(private = "file")
demo_session_test_rpc_register :: proc(
	instance: rawptr,
	id: u32,
	name: string,
	handler: rawptr,
) -> bool {
	_ = name
	st := demo_session_test_rep_state(instance)
	if st == nil || handler == nil do return false
	st.rpc_handlers[id] = handler
	return true
}

@(private = "file")
demo_session_test_rpc_set_user_data :: proc(instance: rawptr, user_data: rawptr) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.rpc_user_data = user_data
	st.rpc_user_data_calls += 1
	return true
}

@(private = "file")
demo_session_test_entry_add :: proc(
	instance: rawptr,
	entity: Core.Entity_Handle,
	entry: Core.Replication_Entry,
) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	append(&st.entry_adds, entry)
	st.entry_add_entity = entity
	return true
}

@(private = "file")
demo_session_test_set_owner :: proc(
	instance: rawptr,
	entity: Core.Entity_Handle,
	owner: u32,
) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.owner_calls += 1
	st.owner_entity = entity
	st.owner_client = owner
	return true
}

@(private = "file")
demo_session_test_ensure_network_id :: proc(
	instance: rawptr,
	entity: Core.Entity_Handle,
	out: ^u64,
) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil || out == nil do return false
	st.network_id_calls += 1
	st.network_id_entity = entity
	out^ = st.network_id_value
	return true
}

@(private = "file")
demo_session_test_rpc_send_ex :: proc(
	instance: rawptr,
	id: u32,
	target: Core.Replication_RPC_Target,
	target_client: u32,
	payload: []u8,
) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.sent_rpc_calls += 1
	st.sent_rpc_id = id
	st.sent_rpc_target = target
	st.sent_rpc_client = target_client
	n := min(len(payload), len(st.sent_rpc_payload))
	if n > 0 do copy(st.sent_rpc_payload[:n], payload[:n])
	st.sent_rpc_len = n
	return true
}

@(private = "file")
demo_session_test_connect_client :: proc(
	instance: rawptr,
	host: string,
	port: u16,
	config: ^Core.Session_Config,
) -> bool {
	_ = host
	_ = port
	_ = config
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.connect_client_calls += 1
	return st.connect_client_result
}

@(private = "file")
demo_session_test_stop :: proc(instance: rawptr) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.stop_calls += 1
	return true
}

@(private = "file")
demo_session_test_status :: proc(
	instance: rawptr,
	out: ^Core.Replication_Service_Status,
) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil || out == nil do return false
	st.status_calls += 1
	if !st.status_available do return false
	out^ = st.status
	return true
}

@(private = "file")
demo_session_test_local_view_active :: proc(instance: rawptr) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	return st.local_view_active
}

@(private = "file")
demo_session_test_interpolation_enable :: proc(instance: rawptr, enabled: bool) -> bool {
	st := demo_session_test_rep_state(instance)
	if st == nil do return false
	st.interpolation_enabled = enabled
	st.interpolation_enable_calls += 1
	return true
}

@(private = "file")
demo_session_test_sample_present_transform :: proc(
	instance: rawptr,
	entity: Core.Entity_Handle,
	out: ^Core.Map_DB_Transform,
) -> bool {
	_ = entity
	st := demo_session_test_rep_state(instance)
	if st == nil || out == nil do return false
	st.sample_present_calls += 1
	if !st.sample_present_available do return false
	out^ = st.sample_present_transform
	return true
}

@(private = "file")
demo_session_test_get_transform :: proc(
	entity: Core.Entity_Handle,
	out: ^Core.Map_DB_Transform,
) -> bool {
	_ = entity
	if out == nil do return false
	DEMO_SESSION_TEST.transform_get_calls += 1
	if !DEMO_SESSION_TEST.transform_available do return false
	out^ = DEMO_SESSION_TEST.transform_result
	return true
}

// -- ECS / renderer / map service stubs ---------------------------------------

@(private = "file")
demo_session_test_entity_is_alive :: proc(entity: Core.Entity_Handle) -> bool {
	return DEMO_SESSION_TEST.alive_entities[entity]
}

@(private = "file")
demo_session_test_get_archetype :: proc(entity: Core.Entity_Handle) -> string {
	return DEMO_SESSION_TEST.archetypes[entity]
}

@(private = "file")
demo_session_test_component_has :: proc(
	entity: Core.Entity_Handle,
	type_key: string,
	instance_name: string,
) -> bool {
	return DEMO_SESSION_TEST.components[Demo_Session_Test_Component_Key{
		entity        = entity,
		type_key      = type_key,
		instance_name = instance_name,
	}]
}

@(private = "file")
demo_session_test_component_set :: proc(
	entity: Core.Entity_Handle,
	type_key: string,
	instance_name: string,
	fields: [^]Core.Component_Field_Value,
	field_count: u32,
) -> bool {
	st := &DEMO_SESSION_TEST
	st.component_set_calls += 1
	st.component_set_entity = entity
	st.component_set_key = type_key
	st.component_set_instance = instance_name
	n := min(int(field_count), len(st.component_set_fields))
	if fields != nil {
		for i in 0 ..< n do st.component_set_fields[i] = fields[i]
	}
	st.component_set_count = n
	return true
}

@(private = "file")
demo_session_test_component_get :: proc(
	entity: Core.Entity_Handle,
	type_key: string,
	instance_name: string,
	out_fields: [^]Core.Component_Field_Value,
	capacity: u32,
	out_count: ^u32,
) -> bool {
	_ = entity
	_ = type_key
	_ = instance_name
	if out_count != nil do out_count^ = 1
	if out_fields != nil && capacity >= 1 {
		out_fields[0] = Core.Component_Field_Value{
			name  = "orientation_mode",
			value = Core.component_value_i32(0),
		}
	}
	return true
}

@(private = "file")
demo_session_test_entry_get :: proc(
	entity: Core.Entity_Handle,
	component: Core.Network_Component_ID,
	out: ^Core.Replication_Entry,
) -> bool {
	_ = entity
	_ = component
	_ = out
	return false
}

@(private = "file")
demo_session_test_entry_remove :: proc(
	entity: Core.Entity_Handle,
	component: Core.Network_Component_ID,
) -> bool {
	_ = entity
	_ = component
	return true
}

@(private = "file")
demo_session_test_spawner_find_player_spawn :: proc() -> Core.Entity_Handle {
	return DEMO_SESSION_TEST.spawn_node
}

@(private = "file")
demo_session_test_spawner_spawn_player :: proc(node: Core.Entity_Handle) -> Core.Entity_Handle {
	_ = node
	DEMO_SESSION_TEST.spawn_player_calls += 1
	return DEMO_SESSION_TEST.spawned_player
}

@(private = "file")
demo_session_test_active_world :: proc() -> rawptr {
	return DEMO_SESSION_TEST.active_world
}

@(private = "file")
demo_session_test_renderer_set_world :: proc(world: rawptr) -> bool {
	DEMO_SESSION_TEST.renderer_set_calls += 1
	DEMO_SESSION_TEST.renderer_set_world = world
	DEMO_SESSION_TEST.renderer_world = world
	return true
}

@(private = "file")
demo_session_test_renderer_active_world :: proc() -> rawptr {
	return DEMO_SESSION_TEST.renderer_world
}

@(private = "file")
demo_session_test_atmosphere_settings :: proc(out: ^Core.Atmosphere_Settings) {
	if out != nil && DEMO_SESSION_TEST.atmosphere_available do out^ = DEMO_SESSION_TEST.atmosphere
}

@(private = "file")
demo_session_test_set_atmosphere_settings :: proc(settings: ^Core.Atmosphere_Settings) {
	if settings == nil do return
	DEMO_SESSION_TEST.atmosphere_set_calls += 1
	DEMO_SESSION_TEST.atmosphere_set_value = settings^
	if DEMO_SESSION_TEST.atmosphere_available do DEMO_SESSION_TEST.atmosphere = settings^
}

@(private = "file")
demo_session_test_climate_settings :: proc(out: ^Core.Climate_Settings) {
	if out != nil && DEMO_SESSION_TEST.climate_available do out^ = DEMO_SESSION_TEST.climate
}

@(private = "file")
demo_session_test_set_climate_settings :: proc(settings: ^Core.Climate_Settings) {
	if settings == nil do return
	DEMO_SESSION_TEST.climate_set_calls += 1
	DEMO_SESSION_TEST.climate_set_value = settings^
	if DEMO_SESSION_TEST.climate_available do DEMO_SESSION_TEST.climate = settings^
}

@(private = "file")
demo_session_test_active_map_name :: proc() -> string {
	return ""
}

@(private = "file")
Demo_Session_Test_Services :: struct {
	registry:     Core.Service_Registry,
	rep_abi:      Core.Replication_Service_ABI,
	ecs_abi:      Core.ECS_Service_ABI,
	renderer_abi: Core.Renderer_Service_ABI,
	map_abi:      Core.Map_DB_Service_ABI,
	live:         bool,
}

@(private = "file")
demo_session_test_services_begin :: proc(svc: ^Demo_Session_Test_Services) -> bool {
	demo_session_test_begin()
	svc^ = {}
	if !Core.service_registry_init(&svc.registry, context.allocator) {
		demo_session_test_end()
		return false
	}
	svc.live = true
	Core.engine_sdk_bind_registry(&svc.registry)

	svc.rep_abi = Core.Replication_Service_ABI{
		instance                 = rawptr(&DEMO_SESSION_TEST),
		set_spawn_hook           = demo_session_test_set_spawn_hook,
		rpc_register             = demo_session_test_rpc_register,
		rpc_set_user_data        = demo_session_test_rpc_set_user_data,
		entry_add                = demo_session_test_entry_add,
		set_owner                = demo_session_test_set_owner,
		ensure_entity_network_id = demo_session_test_ensure_network_id,
		rpc_send_ex              = demo_session_test_rpc_send_ex,
		connect_client           = demo_session_test_connect_client,
		stop                     = demo_session_test_stop,
		status                   = demo_session_test_status,
		local_view_active        = demo_session_test_local_view_active,
		interpolation_enable     = demo_session_test_interpolation_enable,
		sample_present_transform = demo_session_test_sample_present_transform,
	}
	svc.ecs_abi = Core.ECS_Service_ABI{
		entity_is_alive          = demo_session_test_entity_is_alive,
		get_transform            = demo_session_test_get_transform,
		get_archetype            = demo_session_test_get_archetype,
		component_has            = demo_session_test_component_has,
		component_set            = demo_session_test_component_set,
		component_get            = demo_session_test_component_get,
		replication_entry_get    = demo_session_test_entry_get,
		replication_entry_remove = demo_session_test_entry_remove,
		spawner_find_player_spawn = demo_session_test_spawner_find_player_spawn,
		spawner_spawn_player     = demo_session_test_spawner_spawn_player,
		active_world             = demo_session_test_active_world,
	}
	svc.renderer_abi = Core.Renderer_Service_ABI{
		set_world                = demo_session_test_renderer_set_world,
		active_world             = demo_session_test_renderer_active_world,
		atmosphere_settings      = demo_session_test_atmosphere_settings,
		set_atmosphere_settings  = demo_session_test_set_atmosphere_settings,
		climate_settings         = demo_session_test_climate_settings,
		set_climate_settings     = demo_session_test_set_climate_settings,
	}
	svc.map_abi = Core.Map_DB_Service_ABI{
		active_map_name = demo_session_test_active_map_name,
	}

	ok := true
	_, ok_rep := Core.service_register(
		&svc.registry, Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.REPLICATION_SERVICE_NAME,
			instance = rawptr(&svc.rep_abi),
		},
	)
	_, ok_ecs := Core.service_register(
		&svc.registry, Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.ECS_SERVICE_NAME,
			instance = rawptr(&svc.ecs_abi),
		},
	)
	_, ok_renderer := Core.service_register(
		&svc.registry, Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.RENDERER_SERVICE_NAME,
			instance = rawptr(&svc.renderer_abi),
		},
	)
	_, ok_map := Core.service_register(
		&svc.registry, Core.INVALID_COMPONENT_HANDLE,
		Core.Service_Registration{
			name     = Core.MAPDB_SERVICE_NAME,
			instance = rawptr(&svc.map_abi),
		},
	)
	ok = ok_rep && ok_ecs && ok_renderer && ok_map
	if !ok do demo_session_test_services_end(svc)
	return ok
}

@(private = "file")
demo_session_test_services_end :: proc(svc: ^Demo_Session_Test_Services) {
	if svc == nil || !svc.live do return
	Core.engine_sdk_bind_registry(nil)
	Core.service_registry_destroy(&svc.registry)
	svc.live = false
	demo_session_test_end()
}

@(private = "file")
demo_session_test_shutdown :: proc() {
	PROJECT_DEMO_SESSION.role = .None
	PROJECT_DEMO_CONTROL.possessed = Core.ENTITY_HANDLE_INVALID
	project_demo_session_shutdown()
}

@(private = "file")
demo_session_test_rpc_handler :: proc(id: u32) -> Core.Replication_RPC_Handler {
	raw := DEMO_SESSION_TEST.rpc_handlers[id]
	if raw == nil do return nil
	return cast(Core.Replication_RPC_Handler)raw
}

@(test)
demo_session_init_installs_hooks_and_registers_rpcs :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()

	testing.expect_value(t, PROJECT_DEMO_SESSION.initialized, true)
	testing.expect_value(t, PROJECT_DEMO_SESSION.hook_registered, true)
	testing.expect_value(t, PROJECT_DEMO_SESSION.rpc_registered, true)
	testing.expect(t, DEMO_SESSION_TEST.spawn_hook != nil)
	testing.expect_value(t, DEMO_SESSION_TEST.spawn_hook_user_data, rawptr(nil))
	testing.expect_value(t, DEMO_SESSION_TEST.rpc_user_data_calls, 1)

	ids := [5]u32{
		DEMO_RPC_JOIN, DEMO_RPC_PLAYER_SPAWNED, DEMO_RPC_PLAYER_INPUT,
		DEMO_RPC_TOGGLE_ORIENTATION, DEMO_RPC_DAY_SEED,
	}
	for id in ids {
		handler := demo_session_test_rpc_handler(id)
		testing.expect(t, handler != nil)
	}
}

@(test)
demo_session_spawn_hook_registers_character_gameplay_components :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()

	hook := DEMO_SESSION_TEST.spawn_hook
	if hook == nil {
		testing.fail(t)
		return
	}
	character := Core.Entity_Handle(101)
	demo_session_test_mark_character(character)
	other := Core.Entity_Handle(102)
	DEMO_SESSION_TEST.alive_entities[other] = true
	DEMO_SESSION_TEST.archetypes[other] = "entity-spawn"

	hook(character, nil)
	testing.expect_value(t, len(DEMO_SESSION_TEST.entry_adds), 6)
	testing.expect_value(t, DEMO_SESSION_TEST.entry_add_entity, character)

	expected := [6]struct {
		key:            string,
		policy:         Core.Replication_Policy,
		ownership:      Core.Replication_Ownership,
		rate_floor:     u32,
	}{
		{"transform", .Continuous, .All, 0},
		{"render_model", .Static, .All, 0},
		{"character_move_intent", .Dormant, .Skip_Owner, 4},
		{"character_mover", .Dormant, .All, 4},
		{"camera", .Static, .All, 0},
		{"spring_arm", .Static, .All, 0},
	}
	for item in expected {
		net_id := Core.network_component_id_from_key(item.key)
		found := false
		for entry in DEMO_SESSION_TEST.entry_adds {
			if entry.component != net_id do continue
			found = true
			testing.expect_value(t, entry.policy, item.policy)
			testing.expect_value(t, entry.ownership, item.ownership)
			testing.expect_value(t, entry.rate_floor_ticks, item.rate_floor)
		}
		testing.expect(t, found, item.key)
	}

	hook(other, nil)
	hook(Core.ENTITY_HANDLE_INVALID, nil)
	testing.expect_value(t, len(DEMO_SESSION_TEST.entry_adds), 6)
}

@(test)
demo_session_join_rpc_spawns_owned_player_with_network_id :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()
	PROJECT_DEMO_SESSION.role = .Hosting

	node := Core.Entity_Handle(201)
	player := Core.Entity_Handle(202)
	DEMO_SESSION_TEST.spawn_node = node
	DEMO_SESSION_TEST.spawned_player = player
	DEMO_SESSION_TEST.network_id_value = u64(0x1122334455667788)
	demo_session_test_mark_character(player)

	handler := demo_session_test_rpc_handler(DEMO_RPC_JOIN)
	if handler == nil {
		testing.fail(t)
		return
	}
	message := Core.Replication_RPC_Message{
		id     = DEMO_RPC_JOIN,
		target = .Server,
		sender = 7,
	}
	testing.expect(t, handler(&message, nil))
	testing.expect_value(t, DEMO_SESSION_TEST.spawn_player_calls, 1)
	testing.expect_value(t, PROJECT_DEMO_SESSION.server_players[7], player)
	testing.expect_value(t, DEMO_SESSION_TEST.owner_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.owner_entity, player)
	testing.expect_value(t, DEMO_SESSION_TEST.owner_client, u32(7))
	testing.expect_value(t, DEMO_SESSION_TEST.network_id_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.network_id_entity, player)
	testing.expect_value(t, len(DEMO_SESSION_TEST.entry_adds), 6)
	// The owner simulates its own character; the server copy is for the others.
	for entry in DEMO_SESSION_TEST.entry_adds {
		testing.expect_value(t, entry.ownership, Core.Replication_Ownership.Skip_Owner)
	}
	// The join response sends the day seed before the spawn response.
	testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_calls, 2)
	testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_id, DEMO_RPC_PLAYER_SPAWNED)
	testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_target, Core.Replication_RPC_Target.Client)
	testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_client, u32(7))
	testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_len, 20)
	testing.expect_value(
		t,
		demo_session_test_get_u64_le(DEMO_SESSION_TEST.sent_rpc_payload[:8]),
		DEMO_SESSION_TEST.network_id_value,
	)
	// The spawn response carries the server-side spawn position so the owner
	// can place its local simulation copy at the same spot.
	for i in 8 ..< 20 {
		testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_payload[i], u8(0))
	}

	// A repeated join from the same client reuses the entity and resends the
	// spawn response without spawning a duplicate.
	testing.expect(t, handler(&message, nil))
	testing.expect_value(t, DEMO_SESSION_TEST.spawn_player_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.owner_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.network_id_calls, 2)
	testing.expect_value(t, DEMO_SESSION_TEST.sent_rpc_calls, 4)
	testing.expect_value(t, PROJECT_DEMO_SESSION.server_players[7], player)
}

@(test)
demo_session_day_seed_rpc_replicates_seed_to_renderer :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()

	handler := demo_session_test_rpc_handler(DEMO_RPC_DAY_SEED)
	if handler == nil {
		testing.fail(t)
		return
	}
	PROJECT_DEMO_SESSION.role = .Client
	DEMO_SESSION_TEST.atmosphere_available = true
	DEMO_SESSION_TEST.atmosphere = Core.atmosphere_settings_default()
	DEMO_SESSION_TEST.atmosphere.day_seed = 7
	DEMO_SESSION_TEST.atmosphere.wind_direction = 2.5
	DEMO_SESSION_TEST.climate_available = true
	DEMO_SESSION_TEST.climate = Core.climate_settings_default()

	payload: [DEMO_DAY_SYNC_SIZE]u8
	seed := u64(0x1122334455667788)
	next_seed := u64(seed + 1)
	demo_session_test_put_u64_le(payload[0:8], seed)
	demo_session_test_put_u64_le(payload[8:16], next_seed)
	demo_session_test_put_f32_le(payload[16:20], 21.5)
	payload[20] = u8(Core.Climate_Season.Autumn)
	demo_session_test_put_f32_le(payload[21:25], 0.4)
	payload[25] = 1
	message := Core.Replication_RPC_Message{
		id      = DEMO_RPC_DAY_SEED,
		target  = .Client,
		sender  = 0,
		payload = payload[:],
	}
	testing.expect(t, handler(&message, nil))
	testing.expect_value(t, PROJECT_DEMO_SESSION.day_seed, seed)
	testing.expect_value(t, PROJECT_DEMO_SESSION.next_day_seed, next_seed)
	testing.expect_value(t, PROJECT_DEMO_SESSION.day_seed_known, true)
	testing.expect_value(t, DEMO_SESSION_TEST.atmosphere_set_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.atmosphere_set_value.day_seed, seed)
	testing.expect_value(t, DEMO_SESSION_TEST.atmosphere_set_value.time_of_day, f32(21.5))
	testing.expect_value(t, DEMO_SESSION_TEST.atmosphere_set_value.wind_direction, f32(2.5))
	testing.expect_value(t, DEMO_SESSION_TEST.climate_set_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.climate_set_value.season, Core.Climate_Season.Autumn)
	testing.expect_value(t, DEMO_SESSION_TEST.climate_set_value.season_phase, f32(0.4))

	// Malformed payloads and non-client roles are rejected.
	testing.expect(t, !handler(&Core.Replication_RPC_Message{
		id = DEMO_RPC_DAY_SEED, target = .Client, payload = payload[:DEMO_DAY_SYNC_SIZE - 1],
	}, nil))
	PROJECT_DEMO_SESSION.role = .Hosting
	testing.expect(t, !handler(&message, nil))
}

@(test)
demo_session_client_spawn_response_and_input_handlers :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()

	spawn_handler := demo_session_test_rpc_handler(DEMO_RPC_PLAYER_SPAWNED)
	input_handler := demo_session_test_rpc_handler(DEMO_RPC_PLAYER_INPUT)
	orientation_handler := demo_session_test_rpc_handler(DEMO_RPC_TOGGLE_ORIENTATION)
	if spawn_handler == nil || input_handler == nil || orientation_handler == nil {
		testing.fail(t)
		return
	}

	PROJECT_DEMO_SESSION.role = .Client
	payload: [8]u8
	network_id := u64(0xA1B2C3D4E5F60718)
	demo_session_test_put_u64_le(payload[:], network_id)
	spawn_message := Core.Replication_RPC_Message{
		id      = DEMO_RPC_PLAYER_SPAWNED,
		target  = .Client,
		sender  = 0,
		payload = payload[:],
	}
	testing.expect(t, spawn_handler(&spawn_message, nil))
	testing.expect_value(t, PROJECT_DEMO_SESSION.remote_spawned, true)
	testing.expect_value(t, PROJECT_DEMO_SESSION.remote_network_id, network_id)
	testing.expect_value(t, PROJECT_DEMO_SESSION.remote_entity, Core.ENTITY_HANDLE_INVALID)
	testing.expect_value(t, PROJECT_DEMO_SESSION.has_remote_spawn_position, false)

	// A 20-byte response carries the authoritative spawn position.
	position_payload: [20]u8
	demo_session_test_put_u64_le(position_payload[0:8], network_id)
	demo_session_test_put_f32_le(position_payload[8:12], 3.5)
	demo_session_test_put_f32_le(position_payload[12:16], 10)
	demo_session_test_put_f32_le(position_payload[16:20], -2.25)
	spawn_message.payload = position_payload[:]
	testing.expect(t, spawn_handler(&spawn_message, nil))
	testing.expect_value(t, PROJECT_DEMO_SESSION.has_remote_spawn_position, true)
	testing.expect_value(t, PROJECT_DEMO_SESSION.remote_spawn_position[0], f32(3.5))
	testing.expect_value(t, PROJECT_DEMO_SESSION.remote_spawn_position[1], f32(10))
	testing.expect_value(t, PROJECT_DEMO_SESSION.remote_spawn_position[2], f32(-2.25))

	// Non-finite positions are ignored instead of poisoning the local spawn.
	demo_session_test_put_f32_le(position_payload[8:12], transmute(f32)u32(0x7fc00000))
	testing.expect(t, spawn_handler(&spawn_message, nil))
	testing.expect_value(t, PROJECT_DEMO_SESSION.has_remote_spawn_position, false)

	short_payload: [4]u8
	spawn_message.payload = short_payload[:]
	testing.expect(t, !spawn_handler(&spawn_message, nil))

	// Server-side player input writes the authoritative move intent.
	PROJECT_DEMO_SESSION.role = .Hosting
	player := Core.Entity_Handle(301)
	demo_session_test_mark_character(player)
	PROJECT_DEMO_SESSION.server_players[7] = player

	input_payload: [13]u8
	demo_session_test_put_f32_le(input_payload[0:4], 0.5)
	demo_session_test_put_f32_le(input_payload[4:8], 0)
	demo_session_test_put_f32_le(input_payload[8:12], -0.5)
	input_payload[12] = 1
	input_message := Core.Replication_RPC_Message{
		id      = DEMO_RPC_PLAYER_INPUT,
		target  = .Server,
		sender  = 7,
		payload = input_payload[:],
	}
	testing.expect(t, input_handler(&input_message, nil))
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_entity, player)
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_key, "character_move_intent")
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_count, 2)
	stored, has_stored := PROJECT_DEMO_SESSION.server_inputs[7]
	testing.expect(t, has_stored)
	if has_stored {
		testing.expect(t, abs(stored.move.x - 0.5) < 1e-5)
		testing.expect(t, abs(stored.move.z + 0.5) < 1e-5)
		testing.expect_value(t, stored.jump, true)
	}
	if found, ok := Core.component_field_values_find(
		DEMO_SESSION_TEST.component_set_fields[:2], "move_dir",
	); ok {
		testing.expect(t, abs(found.value.vec3.x - 0.5) < 1e-5)
		testing.expect(t, abs(found.value.vec3.z + 0.5) < 1e-5)
	} else {
		testing.fail(t)
	}
	if found, ok := Core.component_field_values_find(
		DEMO_SESSION_TEST.component_set_fields[:2], "jump",
	); ok {
		testing.expect_value(t, found.value.bool_value, true)
	} else {
		testing.fail(t)
	}

	// NaN input is rejected without touching the entity.
	demo_session_test_put_f32_le(input_payload[0:4], transmute(f32)u32(0x7fc00000))
	testing.expect(t, !input_handler(&input_message, nil))
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_calls, 1)

	// Orientation toggle writes character_mover on the server entity.
	orientation_message := Core.Replication_RPC_Message{
		id     = DEMO_RPC_TOGGLE_ORIENTATION,
		target = .Server,
		sender = 7,
	}
	testing.expect(t, orientation_handler(&orientation_message, nil))
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_calls, 2)
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_entity, player)
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_key, "character_mover")
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_count, 1)
	if found, ok := Core.component_field_values_find(
		DEMO_SESSION_TEST.component_set_fields[:1], "orientation_mode",
	); ok {
		testing.expect_value(t, found.value.i32_value, i32(1))
	} else {
		testing.fail(t)
	}
}

@(test)
demo_session_host_view_sync_defers_to_local_view_renderer :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()
	PROJECT_DEMO_SESSION.role = .Hosting

	server_world := rawptr(uintptr(0x1000))
	local_world := rawptr(uintptr(0x2000))
	DEMO_SESSION_TEST.active_world = server_world
	DEMO_SESSION_TEST.renderer_world = local_world

	// A listen host's loopback client view owns the renderer while active.
	DEMO_SESSION_TEST.local_view_active = true
	project_demo_session_tick()
	testing.expect_value(t, DEMO_SESSION_TEST.renderer_set_calls, 0)
	testing.expect_value(t, DEMO_SESSION_TEST.renderer_world, local_world)

	// Without a local view the renderer follows the active server world.
	DEMO_SESSION_TEST.local_view_active = false
	project_demo_session_tick()
	testing.expect_value(t, DEMO_SESSION_TEST.renderer_set_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.renderer_set_world, server_world)
	testing.expect_value(t, DEMO_SESSION_TEST.renderer_world, server_world)
}

@(test)
demo_session_client_connect_stays_loading_until_connected_and_fails_cleanly :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()

	prev_menu := PROJECT_MAIN_MENU
	defer PROJECT_MAIN_MENU = prev_menu
	PROJECT_MAIN_MENU.active = true
	PROJECT_MAIN_MENU.loading = false
	PROJECT_MAIN_MENU.load_error = false
	PROJECT_MAIN_MENU.connect_error = false

	DEMO_SESSION_TEST.connect_client_result = true
	DEMO_SESSION_TEST.status_available = true
	DEMO_SESSION_TEST.status = Core.Replication_Service_Status{
		mode             = .Client,
		state            = .Running,
		connection_state = .Connecting,
	}

	host := "127.0.0.1"
	copy(PROJECT_DEMO_SESSION.connect_host_buf[:], transmute([]u8)host)
	PROJECT_DEMO_SESSION.connect_host_len = len(host)
	PROJECT_DEMO_SESSION.connect_port = 14544
	PROJECT_DEMO_SESSION.pending_connect = true

	// The connect tick starts the client session and shows loading, but does
	// not load the map while the transport/admission handshake is pending.
	project_demo_session_tick()
	testing.expect_value(t, DEMO_SESSION_TEST.connect_client_calls, 1)
	testing.expect_value(t, PROJECT_DEMO_SESSION.role, Demo_Session_Role.Client)
	testing.expect_value(t, PROJECT_DEMO_SESSION.connecting, true)
	testing.expect_value(t, PROJECT_MAIN_MENU.active, true)
	testing.expect_value(t, PROJECT_MAIN_MENU.loading, true)
	testing.expect_value(t, PROJECT_DEMO_MAP.prepared_map_id, u64(0))

	project_demo_session_tick()
	testing.expect_value(t, PROJECT_DEMO_SESSION.connecting, true)
	testing.expect_value(t, PROJECT_DEMO_SESSION.error, Demo_Session_Error.None)

	// A failed admission/disconnect while connecting returns to the menu with a
	// visible error instead of loading the map.
	DEMO_SESSION_TEST.status.connection_state = .Disconnected
	DEMO_SESSION_TEST.status.disconnect_reason = .Handshake_Rejected
	project_demo_session_tick()
	testing.expect_value(t, PROJECT_DEMO_SESSION.role, Demo_Session_Role.None)
	testing.expect_value(t, PROJECT_DEMO_SESSION.connecting, false)
	testing.expect_value(t, PROJECT_DEMO_SESSION.error, Demo_Session_Error.Connect_Failed)
	testing.expect_value(t, PROJECT_MAIN_MENU.active, true)
	testing.expect_value(t, PROJECT_MAIN_MENU.loading, false)
	testing.expect_value(t, PROJECT_MAIN_MENU.connect_error, true)
	testing.expect(t, DEMO_SESSION_TEST.stop_calls >= 1)
	testing.expect_value(t, PROJECT_DEMO_MAP.prepared_map_id, u64(0))
}

@(test)
demo_animation_presentation_prefers_interpolated_transform :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	DEMO_SESSION_TEST.sample_present_available = true
	DEMO_SESSION_TEST.sample_present_transform.position = {7, 2, -1}
	DEMO_SESSION_TEST.transform_available = true
	DEMO_SESSION_TEST.transform_result.position = {99, 0, 0}

	out: Core.Map_DB_Transform
	testing.expect(t, project_demo_animation_present_transform(123, &out))
	testing.expect_value(t, DEMO_SESSION_TEST.sample_present_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.transform_get_calls, 0)
	testing.expect_value(t, out.position.x, f32(7))

	// Fall back to the authoritative ECS transform when no segment is tracked.
	DEMO_SESSION_TEST.sample_present_available = false
	testing.expect(t, project_demo_animation_present_transform(123, &out))
	testing.expect_value(t, DEMO_SESSION_TEST.sample_present_calls, 2)
	testing.expect_value(t, DEMO_SESSION_TEST.transform_get_calls, 1)
	testing.expect_value(t, out.position.x, f32(99))

	DEMO_SESSION_TEST.transform_available = false
	testing.expect(t, !project_demo_animation_present_transform(123, &out))
	testing.expect(t, Core.engine_replication_set_interpolation(true))
	testing.expect_value(t, DEMO_SESSION_TEST.interpolation_enabled, true)
}

@(test)
demo_session_spawn_position_spreads_players_around_node :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()

	DEMO_SESSION_TEST.spawn_node = Core.Entity_Handle(501)
	DEMO_SESSION_TEST.alive_entities[DEMO_SESSION_TEST.spawn_node] = true
	DEMO_SESSION_TEST.transform_available = true
	DEMO_SESSION_TEST.transform_result.position = {10, 2, 20}

	center, center_ok := project_demo_session_spawn_position(0)
	testing.expect(t, center_ok)
	testing.expect_value(t, center, [3]f32{10, 2, 20})

	first, first_ok := project_demo_session_spawn_position(1)
	testing.expect(t, first_ok)
	testing.expect_value(t, first[1], f32(2))
	testing.expectf(
		t,
		abs(first[0] - (10 + DEMO_SESSION_SPAWN_RADIUS * 0.70710678)) < 1e-3,
		"first x=%f", first[0],
	)
	testing.expectf(
		t,
		abs(first[2] - (20 + DEMO_SESSION_SPAWN_RADIUS * 0.70710678)) < 1e-3,
		"first z=%f", first[2],
	)
}

@(test)
demo_session_server_apply_inputs_holds_and_expires_input :: proc(t: ^testing.T) {
	svc: Demo_Session_Test_Services
	if !demo_session_test_services_begin(&svc) {
		testing.fail(t)
		return
	}
	defer demo_session_test_services_end(&svc)

	project_demo_session_init()
	defer demo_session_test_shutdown()
	PROJECT_DEMO_SESSION.role = .Hosting

	player := Core.Entity_Handle(401)
	demo_session_test_mark_character(player)
	PROJECT_DEMO_SESSION.server_players[9] = player
	PROJECT_DEMO_SESSION.server_inputs[9] = Demo_Player_Input{
		move       = {1, 0, 0},
		jump       = true,
		last_frame = PROJECT_DEMO_SESSION.server_frame,
	}

	project_demo_session_server_apply_inputs()
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_calls, 1)
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_entity, player)
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_key, "character_move_intent")
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_count, 2)
	if found, ok := Core.component_field_values_find(
		DEMO_SESSION_TEST.component_set_fields[:2], "move_dir",
	); ok {
		testing.expect_value(t, found.value.vec3.x, f32(1))
	} else {
		testing.fail(t)
	}
	if found, ok := Core.component_field_values_find(
		DEMO_SESSION_TEST.component_set_fields[:2], "jump",
	); ok {
		testing.expect_value(t, found.value.bool_value, true)
	} else {
		testing.fail(t)
	}
	stored := PROJECT_DEMO_SESSION.server_inputs[9]
	testing.expect_value(t, stored.jump, false)

	// Held movement is reapplied every server frame without repeating jump.
	project_demo_session_server_apply_inputs()
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_calls, 2)
	if found, ok := Core.component_field_values_find(
		DEMO_SESSION_TEST.component_set_fields[:2], "jump",
	); ok {
		testing.expect_value(t, found.value.bool_value, false)
	} else {
		testing.fail(t)
	}

	// A disconnected client's stale input stops being applied.
	PROJECT_DEMO_SESSION.server_inputs[9] = Demo_Player_Input{
		move       = {0, 0, 1},
		last_frame = 0,
	}
	PROJECT_DEMO_SESSION.server_frame = DEMO_SERVER_INPUT_TIMEOUT_FRAMES + 5
	project_demo_session_server_apply_inputs()
	testing.expect_value(t, DEMO_SESSION_TEST.component_set_calls, 2)
	stored = PROJECT_DEMO_SESSION.server_inputs[9]
	testing.expect_value(t, stored.move.x, f32(0))
	testing.expect_value(t, stored.move.z, f32(0))
	testing.expect_value(t, stored.jump, false)
}
