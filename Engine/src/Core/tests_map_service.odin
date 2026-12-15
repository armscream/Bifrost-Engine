#+test
package Core

import "core:sync"
import "core:testing"

@(private = "file")
MAP_TEST_LOCK: sync.Mutex

@(private = "file")
map_test_reset_state :: proc() {
	st := &GLOBAL_MAP_STATE
	if st.initialized {
		delete(st.subscriptions)
		for _, scope in st.scopes {
			for s in scope.include do delete(s, st.allocator)
			for s in scope.exclude do delete(s, st.allocator)
			if len(scope.include) > 0 do delete(scope.include, st.allocator)
			if len(scope.exclude) > 0 do delete(scope.exclude, st.allocator)
		}
		delete(st.scopes)
	}
	GLOBAL_MAP_STATE = {}
}

@(test)
map_scope_allows_name_rules :: proc(t: ^testing.T) {
	testing.expect(t, map_scope_allows_name("CCdemo", nil, nil))
	testing.expect(t, map_scope_allows_name("", nil, nil))
	testing.expect(t, map_scope_allows_name("CCdemo", {"CCdemo"}, nil))
	testing.expect(t, !map_scope_allows_name("terrain", {"CCdemo"}, nil))
	testing.expect(t, !map_scope_allows_name("", {"CCdemo"}, nil))
	testing.expect(t, !map_scope_allows_name("CCdemo", nil, {"CCdemo"}))
	testing.expect(t, map_scope_allows_name("CCdemo", {"CCdemo", "other"}, {"terrain"}))
	testing.expect(t, !map_scope_allows_name("CCdemo", {"CCdemo"}, {"CCdemo"}))
	testing.expect(t, engine_map_scope_allows(nil, nil))
}

@(test)
map_system_scope_round_trip :: proc(t: ^testing.T) {
	sync.mutex_lock(&MAP_TEST_LOCK)
	defer sync.mutex_unlock(&MAP_TEST_LOCK)
	map_test_reset_state()
	defer map_test_reset_state()

	testing.expect(t, engine_system_set_map_scope("Scoped", {"CCdemo"}, {"TestMap"}))
	inc, exc, found := engine_system_map_scope("Scoped")
	testing.expect(t, found)
	testing.expect_value(t, len(inc), 1)
	testing.expect_value(t, inc[0], "CCdemo")
	testing.expect_value(t, len(exc), 1)
	testing.expect_value(t, exc[0], "TestMap")

	info := System_Info{}
	engine_system_scope_apply("Scoped", &info)
	testing.expect_value(t, len(info.map_scope_include), 1)
	testing.expect_value(t, info.map_scope_include[0], "CCdemo")

	// Clearing removes the stored scope so the system runs everywhere.
	testing.expect(t, engine_system_set_map_scope("Scoped", nil, nil))
	_, _, still_found := engine_system_map_scope("Scoped")
	testing.expect(t, !still_found)
}

@(private = "file")
Map_Test_Observer :: struct {
	started:      int,
	ready:        int,
	swapped:      int,
	failed:       int,
	last_new:     [32]u8,
	last_new_len: int,
	last_old:     [32]u8,
	last_old_len: int,
	last_err:     Map_DB_Service_Error,
}

@(private = "file")
map_test_copy :: proc "c" (dst: ^[32]u8, out_len: ^int, src: string) {
	n := min(len(src), len(dst))
	for i in 0 ..< n do dst[i] = src[i]
	out_len^ = n
}

@(private = "file")
map_test_callback :: proc "c" (event: Map_Change_Event, user_data: rawptr) {
	obs := cast(^Map_Test_Observer)user_data
	if obs == nil do return
	#partial switch event.phase {
	case .Travel_Started:
		obs.started += 1
	case .Travel_Ready:
		obs.ready += 1
	case .Map_Swapped:
		obs.swapped += 1
	case .Travel_Failed:
		obs.failed += 1
		obs.last_err = event.error
	}
	map_test_copy(&obs.last_new, &obs.last_new_len, event.new_name)
	map_test_copy(&obs.last_old, &obs.last_old_len, event.old_name)
}

@(test)
map_change_subscribe_and_unsubscribe :: proc(t: ^testing.T) {
	sync.mutex_lock(&MAP_TEST_LOCK)
	defer sync.mutex_unlock(&MAP_TEST_LOCK)
	map_test_reset_state()
	defer map_test_reset_state()

	obs := Map_Test_Observer{}
	handle := engine_map_subscribe(map_test_callback, &obs)
	testing.expect(t, handle != MAP_SUBSCRIPTION_INVALID)

	map_emit_change_event(.Travel_Started, "old_map", "new_map", 3, 0, .None, "")
	map_emit_change_event(.Map_Swapped, "old_map", "new_map", 3, 4, .None, "")
	map_emit_change_event(.Travel_Failed, "old_map", "new_map", 3, 0, .Invalid_Path, "missing")

	testing.expect_value(t, obs.started, 1)
	testing.expect_value(t, obs.swapped, 1)
	testing.expect_value(t, obs.failed, 1)
	testing.expect_value(t, string(obs.last_old[:obs.last_old_len]), "old_map")
	testing.expect_value(t, string(obs.last_new[:obs.last_new_len]), "new_map")
	testing.expect_value(t, obs.last_err, Map_DB_Service_Error.Invalid_Path)

	testing.expect(t, engine_map_unsubscribe(handle))
	testing.expect(t, !engine_map_unsubscribe(handle))
	map_emit_change_event(.Map_Swapped, "old_map", "new_map", 3, 4, .None, "")
	testing.expect_value(t, obs.swapped, 1)
}
