// Engine/src/Core/spawn.odin
//
// Entity spawner SDK surface. An authored `entity-spawn` node carries the
// `entity_spawner` system attachment; BF_ECS binds its runtime callback and
// implements the player-spawn selection helpers through the ECS service ABI.
package Core

SPAWNER_SYSTEM_KEY :: "entity_spawner"

SPAWNER_DEFAULT_TARGET_ARCHETYPE :: "human-character"
SPAWNER_DEFAULT_SPAWN_COUNT :: i32(1)
SPAWNER_DEFAULT_MAX_ACTIVE :: i32(4)
SPAWNER_DEFAULT_SPAWN_FREQUENCY :: f32(1.0)
SPAWNER_DEFAULT_SPAWN_RADIUS :: f32(5.0)
SPAWNER_DEFAULT_PLACE_ON_TERRAIN :: true
SPAWNER_DEFAULT_ALLOW_PLAYER_SPAWN :: true
SPAWNER_DEFAULT_SPAWN_ON_START :: true
SPAWNER_DEFAULT_SEED :: i32(0)
SPAWNER_DEFAULT_MIN_SPACING :: f32(0.0)

Spawner_Config :: struct {
	target_archetype:   string,
	spawn_count:        i32,
	max_active:         i32,
	spawn_frequency:    f32,
	spawn_radius:       f32,
	place_on_terrain:   bool,
	allow_player_spawn: bool,
	spawn_on_start:     bool,
	seed:               i32,
	min_spacing:        f32,
}

// Spawn_Failure reports why an entity spawner could not produce a candidate.
// Not-ready failures are deferred and retried; the rest are recorded as failed
// attempts until terrain/nav/config allows a retry.
Spawn_Failure :: enum u8 {
	None,
	Terrain_Not_Ready,
	Nav_Not_Ready,
	No_Walkable_Position,
	Archetype_Missing,
	Spawn_Failed,
}

Spawner_Stats :: struct {
	active:         i32,
	spawned_total:  u64,
	failed_count:   u64,
	deferred_count: u64,
	last_failure:   Spawn_Failure,
}

spawner_config_default :: proc() -> Spawner_Config {
	return Spawner_Config {
		target_archetype   = SPAWNER_DEFAULT_TARGET_ARCHETYPE,
		spawn_count        = SPAWNER_DEFAULT_SPAWN_COUNT,
		max_active         = SPAWNER_DEFAULT_MAX_ACTIVE,
		spawn_frequency    = SPAWNER_DEFAULT_SPAWN_FREQUENCY,
		spawn_radius       = SPAWNER_DEFAULT_SPAWN_RADIUS,
		place_on_terrain   = SPAWNER_DEFAULT_PLACE_ON_TERRAIN,
		allow_player_spawn = SPAWNER_DEFAULT_ALLOW_PLAYER_SPAWN,
		spawn_on_start     = SPAWNER_DEFAULT_SPAWN_ON_START,
		seed               = SPAWNER_DEFAULT_SEED,
		min_spacing        = SPAWNER_DEFAULT_MIN_SPACING,
	}
}

@(private = "file")
spawner_field_f32 :: proc(fields: []Component_Field_Value, name: string, default: f32) -> f32 {
	if value, ok := component_field_values_find(fields, name); ok {
		#partial switch value.value.type {
		case .F32: return value.value.f32_value
		case .I32: return f32(value.value.i32_value)
		}
	}
	return default
}

@(private = "file")
spawner_field_i32 :: proc(fields: []Component_Field_Value, name: string, default: i32) -> i32 {
	if value, ok := component_field_values_find(fields, name); ok {
		#partial switch value.value.type {
		case .I32, .Enum: return value.value.i32_value
		case .F32: return i32(value.value.f32_value)
		}
	}
	return default
}

@(private = "file")
spawner_field_bool :: proc(fields: []Component_Field_Value, name: string, default: bool) -> bool {
	if value, ok := component_field_values_find(fields, name); ok {
		if value.value.type == .Bool do return value.value.bool_value
	}
	return default
}

@(private = "file")
spawner_field_string :: proc(fields: []Component_Field_Value, name: string, default := "") -> string {
	if value, ok := component_field_values_find(fields, name); ok {
		#partial switch value.value.type {
		case .String, .Socket, .Asset:
			return value.value.string_value
		}
	}
	return default
}

spawner_config_from_fields :: proc(fields: []Component_Field_Value) -> Spawner_Config {
	cfg := Spawner_Config {
		target_archetype   = spawner_field_string(fields, "target_archetype", SPAWNER_DEFAULT_TARGET_ARCHETYPE),
		spawn_count        = spawner_field_i32(fields, "spawn_count", SPAWNER_DEFAULT_SPAWN_COUNT),
		max_active         = spawner_field_i32(fields, "max_active", SPAWNER_DEFAULT_MAX_ACTIVE),
		spawn_frequency    = spawner_field_f32(fields, "spawn_frequency", SPAWNER_DEFAULT_SPAWN_FREQUENCY),
		spawn_radius       = spawner_field_f32(fields, "spawn_radius", SPAWNER_DEFAULT_SPAWN_RADIUS),
		place_on_terrain   = spawner_field_bool(fields, "place_on_terrain", SPAWNER_DEFAULT_PLACE_ON_TERRAIN),
		allow_player_spawn = spawner_field_bool(fields, "allow_player_spawn", SPAWNER_DEFAULT_ALLOW_PLAYER_SPAWN),
		spawn_on_start     = spawner_field_bool(fields, "spawn_on_start", SPAWNER_DEFAULT_SPAWN_ON_START),
		seed               = spawner_field_i32(fields, "seed", SPAWNER_DEFAULT_SEED),
		min_spacing        = spawner_field_f32(fields, "min_spacing", SPAWNER_DEFAULT_MIN_SPACING),
	}
	if len(cfg.target_archetype) == 0 do cfg.target_archetype = SPAWNER_DEFAULT_TARGET_ARCHETYPE
	cfg.spawn_frequency = max(cfg.spawn_frequency, f32(0.01))
	cfg.spawn_radius = max(cfg.spawn_radius, f32(0))
	cfg.max_active = max(cfg.max_active, i32(0))
	cfg.spawn_count = max(cfg.spawn_count, i32(0))
	cfg.min_spacing = max(cfg.min_spacing, f32(0))
	return cfg
}

// engine_spawner_config_read reads an entity's `entity_spawner` system config
// with schema defaults applied. The returned target_archetype string borrows
// the entity's stored config and is valid until that config changes.
engine_spawner_config_read :: proc(entity: Entity_Handle, out: ^Spawner_Config) -> bool {
	if out == nil do return false
	fields_buf: [16]Component_Field_Value
	count, _, ok := engine_ecs_system_get(entity, SPAWNER_SYSTEM_KEY, fields_buf[:])
	if !ok do return false
	n := min(int(count), len(fields_buf))
	out^ = spawner_config_from_fields(fields_buf[:n])
	return true
}

engine_spawner_is_node :: proc(entity: Entity_Handle) -> bool {
	return engine_ecs_system_has(entity, SPAWNER_SYSTEM_KEY)
}

// engine_spawn_node_find_player_spawn selects the lowest-handle enabled
// entity-spawn node whose allow_player_spawn flag is true. Returns
// ENTITY_HANDLE_INVALID when no eligible node exists.
engine_spawn_node_find_player_spawn :: proc() -> Entity_Handle {
	svc := service_abi(ECS_SERVICE_NAME, ECS_Service_ABI)
	if svc == nil || svc.spawner_find_player_spawn == nil do return ENTITY_HANDLE_INVALID
	return svc.spawner_find_player_spawn()
}

// engine_spawn_entity_spawn_player spawns the selected player archetype at an
// eligible node. Passing ENTITY_HANDLE_INVALID selects the first eligible node
// with engine_spawn_node_find_player_spawn. The spawned entity is tracked by
// the node and cleaned up when the node or its map is removed.
engine_spawn_player_at_node :: proc(node: Entity_Handle = ENTITY_HANDLE_INVALID) -> Entity_Handle {
	svc := service_abi(ECS_SERVICE_NAME, ECS_Service_ABI)
	if svc == nil || svc.spawner_spawn_player == nil do return ENTITY_HANDLE_INVALID
	return svc.spawner_spawn_player(node)
}

engine_spawner_stats :: proc(node: Entity_Handle, out: ^Spawner_Stats) -> bool {
	if out == nil do return false
	svc := service_abi(ECS_SERVICE_NAME, ECS_Service_ABI)
	if svc == nil || svc.spawner_stats == nil do return false
	return svc.spawner_stats(node, out)
}
