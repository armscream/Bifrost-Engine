package Core

import "core:log"

ECS_SERVICE_NAME :: "BF_ECS.Service"

// Entity-system execution context shared by Core, schema registries and game
// code. BF_ECS dispatches authored entity systems through the callbacks bound to
// Core/Schema system schemas.
Entity_System_Context :: struct {
	entity:    Entity_Handle,
	dt:        f32,
	enabled:   bool,
	config:    []Component_Field_Value,
	user_data: rawptr,
}

Entity_System_Execute_Proc :: proc(ctx: ^Entity_System_Context)

ECS_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	spawn_empty:       proc() -> Entity_Handle,
	spawn_archetype:   proc(archetype: string, transform: Map_DB_Transform, has_transform: bool) -> Entity_Handle,
	destroy_entity:    proc(entity: Entity_Handle) -> bool,
	entity_is_alive:   proc(entity: Entity_Handle) -> bool,
	get_transform:     proc(entity: Entity_Handle, out: ^Map_DB_Transform) -> bool,
	set_transform:     proc(entity: Entity_Handle, transform: Map_DB_Transform) -> bool,
	get_archetype:     proc(entity: Entity_Handle) -> string,

	component_has:    proc(entity: Entity_Handle, type_key: string, instance_name: string) -> bool,
	component_add:    proc(
		entity: Entity_Handle,
		type_key: string,
		instance_name: string,
		fields: [^]Component_Field_Value,
		field_count: u32,
	) -> bool,
	component_set:    proc(
		entity: Entity_Handle,
		type_key: string,
		instance_name: string,
		fields: [^]Component_Field_Value,
		field_count: u32,
	) -> bool,
	component_get:    proc(
		entity: Entity_Handle,
		type_key: string,
		instance_name: string,
		out_fields: [^]Component_Field_Value,
		capacity: u32,
		out_count: ^u32,
	) -> bool,
	component_remove: proc(entity: Entity_Handle, type_key: string, instance_name: string) -> bool,
	component_query:  proc(
		type_key: string,
		out: [^]Entity_Handle,
		capacity: u32,
		out_count: ^u32,
	) -> u32,

	system_attachment_has: proc(entity: Entity_Handle, system_key: string) -> bool,
	system_attachment_add: proc(
		entity: Entity_Handle,
		system_key: string,
		enabled: bool,
		config: [^]Component_Field_Value,
		config_count: u32,
	) -> bool,
	system_attachment_set: proc(
		entity: Entity_Handle,
		system_key: string,
		enabled: bool,
		config: [^]Component_Field_Value,
		config_count: u32,
	) -> bool,
	system_attachment_get: proc(
		entity: Entity_Handle,
		system_key: string,
		out_enabled: ^bool,
		out_config: [^]Component_Field_Value,
		capacity: u32,
		out_count: ^u32,
	) -> bool,
	system_attachment_set_enabled: proc(
		entity: Entity_Handle,
		system_key: string,
		enabled: bool,
	) -> bool,
	system_attachment_remove: proc(entity: Entity_Handle, system_key: string) -> bool,
	system_attachment_query: proc(
		system_key: string,
		out: [^]Entity_Handle,
		capacity: u32,
		out_count: ^u32,
	) -> u32,

	archetype_query: proc(
		archetype_key: string,
		out: [^]Entity_Handle,
		capacity: u32,
		out_count: ^u32,
	) -> u32,

	set_physics_body: proc(entity: Entity_Handle, body: Physics_Body_Handle) -> bool,
	get_physics_body: proc(entity: Entity_Handle) -> Physics_Body_Handle,

	replication_entry_add: proc(entity: Entity_Handle, entry: Replication_Entry) -> bool,
	replication_entry_get: proc(
		entity: Entity_Handle,
		component: Network_Component_ID,
		out: ^Replication_Entry,
	) -> bool,
	replication_entry_remove: proc(entity: Entity_Handle, component: Network_Component_ID) -> bool,
	replication_entry_clear: proc(entity: Entity_Handle) -> bool,

	// Entity spawner / player spawn selection (appended so older offsets stay
	// valid).
	spawner_find_player_spawn: proc() -> Entity_Handle,
	spawner_spawn_player:      proc(node: Entity_Handle) -> Entity_Handle,
	spawner_stats:             proc(node: Entity_Handle, out: ^Spawner_Stats) -> bool,

	// World lifecycle and activation (appended so older offsets stay valid).
	// In-process PIE clones the editor world into an isolated simulation world,
	// switches the active SDK world to it, and restores both on stop.
	active_world:     proc() -> rawptr,
	set_active_world: proc(world: rawptr) -> rawptr,
	clone_world:      proc(source: rawptr) -> rawptr,
	destroy_world:    proc(world: rawptr) -> bool,

	// Runtime-spawned entities need a visible chunk membership before render
	// extraction can see them.
	assign_spawn_chunk: proc(entity: Entity_Handle, position: [3]f32) -> bool,

	// World-space wind sampled from the chunk cell containing the entity or
	// position. Zero when calm; returns false if no cell is resident. Appended
	// so older offsets stay valid.
	sample_wind:             proc(entity: Entity_Handle, out: ^[3]f32) -> bool,
	sample_wind_at_position: proc(position: [3]f32, out: ^[3]f32) -> bool,
	set_wind_at_position:    proc(position: [3]f32, wind: [3]f32) -> bool,
}

@(private)
ecs_service :: proc() -> ^ECS_Service_ABI {
	return service_abi(ECS_SERVICE_NAME, ECS_Service_ABI)
}

engine_ecs_spawn_empty :: proc() -> Entity_Handle {
	svc := ecs_service()
	if svc == nil || svc.spawn_empty == nil do return ENTITY_HANDLE_INVALID
	return svc.spawn_empty()
}

engine_ecs_spawn_archetype :: proc(
	archetype: string,
	transform: Map_DB_Transform = {},
	has_transform := false,
) -> Entity_Handle {
	svc := ecs_service()
	if svc == nil || svc.spawn_archetype == nil do return ENTITY_HANDLE_INVALID
	return svc.spawn_archetype(archetype, transform, has_transform)
}

engine_ecs_destroy_entity :: proc(entity: Entity_Handle) -> bool {
	svc := ecs_service()
	if svc == nil || svc.destroy_entity == nil do return false
	return svc.destroy_entity(entity)
}

engine_ecs_entity_is_alive :: proc(entity: Entity_Handle) -> bool {
	svc := ecs_service()
	if svc == nil || svc.entity_is_alive == nil do return false
	return svc.entity_is_alive(entity)
}

engine_ecs_get_transform :: proc(entity: Entity_Handle, out: ^Map_DB_Transform) -> bool {
	svc := ecs_service()
	if svc == nil || svc.get_transform == nil || out == nil do return false
	return svc.get_transform(entity, out)
}

engine_ecs_set_transform :: proc(entity: Entity_Handle, transform: Map_DB_Transform) -> bool {
	svc := ecs_service()
	if svc == nil || svc.set_transform == nil do return false
	return svc.set_transform(entity, transform)
}

engine_ecs_get_archetype :: proc(entity: Entity_Handle) -> string {
	svc := ecs_service()
	if svc == nil || svc.get_archetype == nil do return ""
	return svc.get_archetype(entity)
}

engine_ecs_component_has :: proc(
	entity: Entity_Handle,
	type_key: string,
	instance_name := "",
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.component_has == nil do return false
	return svc.component_has(entity, type_key, instance_name)
}

@(private)
field_slice_ptr :: proc(values: []Component_Field_Value) -> [^]Component_Field_Value {
	if len(values) == 0 do return nil
	return raw_data(values)
}

engine_ecs_assign_spawn_chunk :: proc(entity: Entity_Handle, position: [3]f32) -> bool {
	svc := ecs_service()
	if svc == nil || svc.assign_spawn_chunk == nil do return false
	return svc.assign_spawn_chunk(entity, position)
}

engine_ecs_sample_wind :: proc(entity: Entity_Handle, out: ^[3]f32) -> bool {
	svc := ecs_service()
	if svc == nil || svc.sample_wind == nil || out == nil do return false
	return svc.sample_wind(entity, out)
}

engine_ecs_sample_wind_at_position :: proc(position: [3]f32, out: ^[3]f32) -> bool {
	svc := ecs_service()
	if svc == nil || svc.sample_wind_at_position == nil || out == nil do return false
	return svc.sample_wind_at_position(position, out)
}

engine_ecs_set_wind_at_position :: proc(position: [3]f32, wind: [3]f32) -> bool {
	svc := ecs_service()
	if svc == nil || svc.set_wind_at_position == nil do return false
	return svc.set_wind_at_position(position, wind)
}

engine_ecs_component_add :: proc(
	entity: Entity_Handle,
	type_key: string,
	instance_name := "",
	fields: []Component_Field_Value = nil,
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.component_add == nil do return false
	return svc.component_add(entity, type_key, instance_name, field_slice_ptr(fields), u32(len(fields)))
}

engine_ecs_component_set :: proc(
	entity: Entity_Handle,
	type_key: string,
	instance_name := "",
	fields: []Component_Field_Value = nil,
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.component_set == nil do return false
	return svc.component_set(entity, type_key, instance_name, field_slice_ptr(fields), u32(len(fields)))
}

engine_ecs_component_get :: proc(
	entity: Entity_Handle,
	type_key: string,
	instance_name: string,
	out_fields: []Component_Field_Value,
) -> (count: u32, ok: bool) {
	svc := ecs_service()
	if svc == nil || svc.component_get == nil do return 0, false
	ptr: [^]Component_Field_Value
	if len(out_fields) > 0 do ptr = raw_data(out_fields)
	ok = svc.component_get(entity, type_key, instance_name, ptr, u32(len(out_fields)), &count)
	return count, ok
}

engine_ecs_component_remove :: proc(
	entity: Entity_Handle,
	type_key: string,
	instance_name := "",
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.component_remove == nil do return false
	return svc.component_remove(entity, type_key, instance_name)
}

engine_ecs_component_query :: proc(type_key: string, out: []Entity_Handle) -> u32 {
	svc := ecs_service()
	if svc == nil || svc.component_query == nil do return 0
	ptr: [^]Entity_Handle
	if len(out) > 0 do ptr = raw_data(out)
	return svc.component_query(type_key, ptr, u32(len(out)), nil)
}

engine_ecs_system_has :: proc(entity: Entity_Handle, system_key: string) -> bool {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_has == nil do return false
	return svc.system_attachment_has(entity, system_key)
}

engine_ecs_system_add :: proc(
	entity: Entity_Handle,
	system_key: string,
	enabled := true,
	config: []Component_Field_Value = nil,
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_add == nil do return false
	return svc.system_attachment_add(entity, system_key, enabled, field_slice_ptr(config), u32(len(config)))
}

engine_ecs_system_set :: proc(
	entity: Entity_Handle,
	system_key: string,
	enabled := true,
	config: []Component_Field_Value = nil,
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_set == nil do return false
	return svc.system_attachment_set(entity, system_key, enabled, field_slice_ptr(config), u32(len(config)))
}

engine_ecs_system_get :: proc(
	entity: Entity_Handle,
	system_key: string,
	out_config: []Component_Field_Value,
) -> (count: u32, enabled: bool, ok: bool) {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_get == nil do return 0, false, false
	ptr: [^]Component_Field_Value
	if len(out_config) > 0 do ptr = raw_data(out_config)
	ok = svc.system_attachment_get(entity, system_key, &enabled, ptr, u32(len(out_config)), &count)
	return count, enabled, ok
}

engine_ecs_system_set_enabled :: proc(
	entity: Entity_Handle,
	system_key: string,
	enabled: bool,
) -> bool {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_set_enabled == nil do return false
	return svc.system_attachment_set_enabled(entity, system_key, enabled)
}

engine_ecs_system_remove :: proc(entity: Entity_Handle, system_key: string) -> bool {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_remove == nil do return false
	return svc.system_attachment_remove(entity, system_key)
}

engine_ecs_system_query :: proc(system_key: string, out: []Entity_Handle) -> u32 {
	svc := ecs_service()
	if svc == nil || svc.system_attachment_query == nil do return 0
	ptr: [^]Entity_Handle
	if len(out) > 0 do ptr = raw_data(out)
	return svc.system_attachment_query(system_key, ptr, u32(len(out)), nil)
}

engine_ecs_archetype_query :: proc(archetype_key: string, out: []Entity_Handle) -> u32 {
	svc := ecs_service()
	if svc == nil || svc.archetype_query == nil do return 0
	ptr: [^]Entity_Handle
	if len(out) > 0 do ptr = raw_data(out)
	return svc.archetype_query(archetype_key, ptr, u32(len(out)), nil)
}

engine_ecs_set_physics_body :: proc(entity: Entity_Handle, body: Physics_Body_Handle) -> bool {
	svc := ecs_service()
	if svc == nil || svc.set_physics_body == nil do return false
	return svc.set_physics_body(entity, body)
}

engine_ecs_get_physics_body :: proc(entity: Entity_Handle) -> Physics_Body_Handle {
	svc := ecs_service()
	if svc == nil || svc.get_physics_body == nil do return PHYSICS_BODY_HANDLE_INVALID
	return svc.get_physics_body(entity)
}

engine_ecs_replication_add :: proc(entity: Entity_Handle, entry: Replication_Entry) -> bool {
	svc := ecs_service()
	if svc == nil || svc.replication_entry_add == nil do return false
	return svc.replication_entry_add(entity, entry)
}

engine_ecs_replication_get :: proc(
	entity: Entity_Handle,
	component_key: string,
	out: ^Replication_Entry,
) -> bool {
	if out == nil || len(component_key) == 0 do return false
	svc := ecs_service()
	if svc == nil || svc.replication_entry_get == nil do return false
	return svc.replication_entry_get(
		entity,
		network_component_id_from_key(component_key),
		out,
	)
}

engine_ecs_replication_remove :: proc(entity: Entity_Handle, component_key: string) -> bool {
	if len(component_key) == 0 do return false
	svc := ecs_service()
	if svc == nil || svc.replication_entry_remove == nil do return false
	return svc.replication_entry_remove(entity, network_component_id_from_key(component_key))
}

engine_ecs_replication_clear :: proc(entity: Entity_Handle) -> bool {
	svc := ecs_service()
	if svc == nil || svc.replication_entry_clear == nil do return false
	return svc.replication_entry_clear(entity)
}

engine_ecs_active_world :: proc() -> rawptr {
	svc := ecs_service()
	if svc == nil || svc.active_world == nil do return nil
	return svc.active_world()
}

engine_ecs_set_active_world :: proc(world: rawptr) -> (previous: rawptr, ok: bool) {
	svc := ecs_service()
	if svc == nil || svc.set_active_world == nil do return nil, false
	return svc.set_active_world(world), true
}

engine_ecs_clone_world :: proc(source: rawptr) -> rawptr {
	if source == nil do return nil
	svc := ecs_service()
	if svc == nil || svc.clone_world == nil do return nil
	return svc.clone_world(source)
}

engine_ecs_destroy_world :: proc(world: rawptr) -> bool {
	if world == nil do return false
	svc := ecs_service()
	if svc == nil || svc.destroy_world == nil do return false
	return svc.destroy_world(world)
}

@(private)
ecs_sdk_warn_missing :: proc() {
	log.warn("[SDK] BF_ECS.Service not registered")
}
