// Project/demo_map.odin
//
// Map-change event subscription and async travel helpers for the demo.
// Map-scoped gameplay/UI observes these flags rather than polling the travel
// worker directly.
package demo

import "core:fmt"
import "core:log"
import "core:os"
import Core "../../Engine/src/Core"

DEMO_MAP_CHARACTER_ARCHETYPE :: "human-character"

Demo_Map_State :: struct {
	subscription:     Core.Map_Subscription_Handle,
	travel_in_flight: bool,
	map_swapped:      bool,
	prepared_map_id:  u64,
}

PROJECT_DEMO_MAP := Demo_Map_State{
	subscription = Core.MAP_SUBSCRIPTION_INVALID,
}

@(private = "file")
project_demo_map_event :: proc "c" (event: Core.Map_Change_Event, user_data: rawptr) {
	_ = user_data
	st := &PROJECT_DEMO_MAP
	switch event.phase {
	case .Travel_Started, .Travel_Ready:
		st.travel_in_flight = true
	case .Map_Swapped:
		st.travel_in_flight = false
		st.map_swapped = true
		project_main_menu_on_map_swapped()
	case .Travel_Failed:
		st.travel_in_flight = false
		project_main_menu_on_travel_failed()
		project_demo_session_on_travel_failed()
	}
}

project_demo_map_init :: proc() {
	st := &PROJECT_DEMO_MAP
	if st.subscription != Core.MAP_SUBSCRIPTION_INVALID do return
	st.travel_in_flight = false
	st.map_swapped = false
	st.subscription = Core.engine_map_subscribe(project_demo_map_event)
}

project_demo_map_shutdown :: proc() {
	st := &PROJECT_DEMO_MAP
	if st.subscription != Core.MAP_SUBSCRIPTION_INVALID {
		_ = Core.engine_map_unsubscribe(st.subscription)
	}
	st^ = Demo_Map_State{subscription = Core.MAP_SUBSCRIPTION_INVALID}
}

project_demo_map_travel :: proc(target: string) -> bool {
	if len(target) == 0 do return false
	info := Core.engine_map_travel_status()
	if info.status == .Loading || info.status == .Ready || info.status == .Swapping {
		return false
	}
	return Core.engine_map_travel(target)
}

project_demo_map_load_local :: proc() -> bool {
	if Core.engine_map_is_active(DEMO_MAP_NAME) do return true
	if Core.engine_mapdb_has_map() {
		_ = Core.engine_release_map()
	}
	root := Core.engine_get_asset_root()
	if len(root) == 0 do root = "../import"
	path := fmt.tprintf("%s/maps/%s.bmap", root, DEMO_MAP_NAME)
	if !os.exists(path) {
		log.errorf("[Demo] local map missing: %s", path)
		return false
	}
	handle := Core.engine_load_bmap(path, DEMO_MAP_NAME)
	if handle == Core.MAP_DB_HANDLE_INVALID {
		log.errorf("[Demo] failed to load local map: %s", path)
		return false
	}
	mounted := Core.engine_map_mount_renderer_terrain()
	log.infof("[Demo] loaded local map %s active=%s terrain=%v", path, Core.engine_map_active_name(), mounted)
	if !mounted {
		log.warn("[Demo] local map terrain mount failed")
	}
	return true
}

@(private = "file")
project_demo_map_visit_entity :: proc(
	entity_index: u32,
	characters: ^[dynamic]u32,
	spawners: ^[dynamic]u32,
) {
	info: Core.Map_DB_Entity_Info
	if Core.engine_mapdb_get_entity(entity_index, &info).error == .None {
		is_character := info.archetype != nil && info.archetype_length > 0 &&
			string(info.archetype[:info.archetype_length]) == DEMO_MAP_CHARACTER_ARCHETYPE
		if is_character {
			append(characters, entity_index)
		} else {
			system_count := Core.engine_mapdb_system_count(entity_index)
			for i in 0 ..< system_count {
				sys: Core.Map_DB_System_Info
				if Core.engine_mapdb_system_at(entity_index, i, &sys).error != .None do continue
				if sys.type_key != nil && sys.type_key_length > 0 &&
				   string(sys.type_key[:sys.type_key_length]) == Core.SPAWNER_SYSTEM_KEY {
					append(spawners, entity_index)
					break
				}
			}
		}
	}

	children: [64]u32
	count := Core.engine_mapdb_children(entity_index, &children[0], u32(len(children)))
	if count <= u32(len(children)) {
		for i in 0 ..< int(count) {
			project_demo_map_visit_entity(children[i], characters, spawners)
		}
		return
	}
	wide := make([]u32, int(count), context.temp_allocator)
	n := Core.engine_mapdb_children(entity_index, raw_data(wide), u32(len(wide)))
	n = min(n, u32(len(wide)))
	for i in 0 ..< int(n) {
		project_demo_map_visit_entity(wide[i], characters, spawners)
	}
	delete(wide, context.temp_allocator)
}

@(private = "file")
project_demo_map_spawner_overrides :: proc(
	buf: []Core.Component_Field_Value,
	for_client: bool,
) -> []Core.Component_Field_Value {
	_ = for_client
	n := 0
	buf[n] = Core.Component_Field_Value{name = "target_archetype", value = Core.component_value_string(DEMO_MAP_CHARACTER_ARCHETYPE)}
	n += 1
	// StressField drives its population through authored character spawners, so
	// keep their spawn counts, flags and player eligibility intact. The other
	// maps keep AI bots disabled; their spawner still selects the player spawn.
	if project_demo_stress_map_active() do return buf[:n]
	buf[n] = Core.Component_Field_Value{name = "allow_player_spawn", value = Core.component_value_bool(true)}
	n += 1
	buf[n] = Core.Component_Field_Value{name = "spawn_count", value = Core.component_value_i32(0)}
	n += 1
	buf[n] = Core.Component_Field_Value{name = "max_active", value = Core.component_value_i32(0)}
	n += 1
	buf[n] = Core.Component_Field_Value{name = "spawn_on_start", value = Core.component_value_bool(false)}
	n += 1
	return buf[:n]
}

@(private = "file")
project_demo_map_merge_fields :: proc(
	existing: []Core.Component_Field_Value,
	overrides: []Core.Component_Field_Value,
	dst: []Core.Component_Field_Value,
) -> int {
	n := min(len(existing), len(dst))
	for i in 0 ..< n {
		dst[i] = Core.component_field_value_clone(existing[i], context.temp_allocator)
	}
	for ov in overrides {
		replaced := false
		for i in 0 ..< n {
			if dst[i].name == ov.name {
				dst[i].value = ov.value
				replaced = true
				break
			}
		}
		if !replaced && n < len(dst) {
			dst[n] = Core.Component_Field_Value{name = ov.name, value = ov.value}
			n += 1
		}
	}
	return n
}

@(private = "file")
project_demo_map_apply_spawner_document :: proc(entity_index: u32, for_client: bool) {
	buf: [16]Core.Component_Field_Value
	count, _, res := Core.engine_mapdb_get_system_attachment(
		entity_index, Core.SPAWNER_SYSTEM_KEY, buf[:],
	)
	if res.error != .None do return

	overrides_buf: [6]Core.Component_Field_Value
	overrides := project_demo_map_spawner_overrides(overrides_buf[:], for_client)
	merged: [16]Core.Component_Field_Value
	n := project_demo_map_merge_fields(
		buf[:min(int(count), len(buf))], overrides, merged[:],
	)
	_ = Core.engine_mapdb_set_system_attachment(
		entity_index, Core.SPAWNER_SYSTEM_KEY, true, merged[:n],
	)
}

@(private = "file")
project_demo_map_apply_spawner_runtime :: proc(for_client: bool) {
	total := Core.engine_ecs_system_query(Core.SPAWNER_SYSTEM_KEY, nil)
	if total == 0 do return
	list := make([]Core.Entity_Handle, int(total), context.temp_allocator)
	count := Core.engine_ecs_system_query(Core.SPAWNER_SYSTEM_KEY, list)
	n := min(int(count), len(list))
	for i in 0 ..< n {
		entity := list[i]
		if entity == Core.ENTITY_HANDLE_INVALID do continue
		if !Core.engine_ecs_entity_is_alive(entity) do continue

		buf: [16]Core.Component_Field_Value
		field_count, _, ok := Core.engine_ecs_system_get(entity, Core.SPAWNER_SYSTEM_KEY, buf[:])
		if !ok do continue

		overrides_buf: [6]Core.Component_Field_Value
		overrides := project_demo_map_spawner_overrides(overrides_buf[:], for_client)
		merged: [16]Core.Component_Field_Value
		m := project_demo_map_merge_fields(
			buf[:min(int(field_count), len(buf))], overrides, merged[:],
		)
		_ = Core.engine_ecs_system_set(entity, Core.SPAWNER_SYSTEM_KEY, true, merged[:m])
	}
}

project_demo_map_prepare :: proc() {
	st := &PROJECT_DEMO_MAP
	if !project_demo_map_is_active() do return
	map_id := Core.engine_active_map_id()
	if map_id != 0 && st.prepared_map_id == map_id do return
	st.prepared_map_id = map_id

	for_client := PROJECT_DEMO_SESSION.role == .Client
	characters := make([dynamic]u32, 0, 8, context.temp_allocator)
	spawners := make([dynamic]u32, 0, 4, context.temp_allocator)

	root_count := Core.engine_mapdb_roots(nil, 0)
	if root_count > 0 {
		roots := make([]u32, int(root_count), context.temp_allocator)
		written := Core.engine_mapdb_roots(raw_data(roots), u32(len(roots)))
		written = min(written, u32(len(roots)))
		for root in roots[:int(written)] {
			project_demo_map_visit_entity(root, &characters, &spawners)
		}
	}

	for entity_index in characters {
		_ = Core.engine_mapdb_remove_entity(entity_index)
	}
	for entity_index in spawners {
		project_demo_map_apply_spawner_document(entity_index, for_client)
	}

	stream_ok := false
	if Core.engine_mapdb_has_map() {
		if res := Core.engine_mapdb_stream_all(); res.error != .None {
			log.warnf("[Demo] map prepare stream_all failed: %v (%s)", res.error, res.message)
		} else {
			stream_ok = true
		}
	}

	project_demo_map_apply_spawner_runtime(for_client)
	log.infof(
		"[Demo] map prepare client=%v removed_chars=%d spawners=%d stream=%v entities=%d",
		for_client, len(characters), len(spawners), stream_ok,
		Core.engine_ecs_archetype_query(DEMO_MAP_CHARACTER_ARCHETYPE, nil),
	)
}
