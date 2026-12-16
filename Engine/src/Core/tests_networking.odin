#+test
// Engine/src/Core/tests_networking.odin
package Core

import "core:testing"

@(private)
test_session_env_lookup :: proc(user_data: rawptr, key: string) -> (string, bool) {
	env := cast(^map[string]string)user_data
	if env == nil do return "", false
	lookup := env^
	value, ok := lookup[key]
	return value, ok
}

@(test)
test_session_mode_networked_predicate :: proc(t: ^testing.T) {
	testing.expect(t, !session_mode_is_networked(.Offline))
	testing.expect(t, session_mode_is_networked(.Dedicated_Server))
	testing.expect(t, session_mode_is_networked(.Listen_Server))
	testing.expect(t, session_mode_is_networked(.Client))
}

@(test)
test_network_component_id_is_stable :: proc(t: ^testing.T) {
	transform := network_component_id_from_key("transform")
	replication := network_component_id_from_key("replication")
	testing.expect(t, transform != NETWORK_COMPONENT_ID_INVALID)
	testing.expect(t, replication != NETWORK_COMPONENT_ID_INVALID)
	testing.expect(t, transform != replication)
	testing.expect_value(t, transform, network_component_id_from_key("transform"))
}

@(test)
test_replication_selection_helpers :: proc(t: ^testing.T) {
	component: Replication
	entry := replication_make_entry("transform")
	testing.expect(t, replication_add_entry(&component, entry))
	testing.expect_value(t, component.count, 1)
	testing.expect(t, replication_find_entry(&component, entry.component) != nil)
	testing.expect(t, !replication_add_entry(&component, entry), "duplicate entry rejected")
	testing.expect(t, replication_remove_entry(&component, entry.component))
	testing.expect_value(t, component.count, 0)
	testing.expect(t, replication_find_entry(&component, entry.component) == nil)
}

@(test)
test_network_component_registry_dedupes_detects_collisions_and_hashes_independent_of_order :: proc(t: ^testing.T) {
	registry: Network_Component_Registry
	if !network_component_registry_init(&registry) {
		testing.fail(t)
		return
	}
	defer network_component_registry_destroy(&registry)

	transform, ok := network_component_registry_register(&registry, "transform")
	testing.expect(t, ok)
	transform_again, ok_again := network_component_registry_register(&registry, "transform")
	testing.expect(t, ok_again)
	testing.expect_value(t, transform_again, transform)
	testing.expect_value(t, network_component_registry_count(&registry), 1)

	key, key_ok := network_component_registry_key(&registry, transform)
	testing.expect(t, key_ok)
	testing.expect_value(t, key, "transform")

	_, collision_ok := network_component_registry_register_explicit(&registry, transform, "other")
	testing.expect(t, !collision_ok, "different key cannot reuse an owned network component id")
	_, bad_key_ok := network_component_registry_register_explicit(&registry, transform, "transform")
	testing.expect(t, bad_key_ok)

	_, health_ok := network_component_registry_register(&registry, "health")
	testing.expect(t, health_ok)
	hash_a := network_component_registry_schema_hash(&registry)

	other_order: Network_Component_Registry
	if !network_component_registry_init(&other_order) {
		testing.fail(t)
		return
	}
	defer network_component_registry_destroy(&other_order)
	_, ok = network_component_registry_register(&other_order, "health")
	testing.expect(t, ok)
	_, ok = network_component_registry_register(&other_order, "transform")
	testing.expect(t, ok)

	hash_b := network_component_registry_schema_hash(&other_order)
	testing.expect(t, hash_a != 0)
	testing.expect_value(t, hash_a, hash_b)
}

@(test)
test_default_session_settings_are_single_player_offline :: proc(t: ^testing.T) {
	testing.expect_value(t, DEFAULT_NETWORK_SETTINGS.default_mode, Session_Mode.Offline)
	testing.expect_value(t, session_config_default().mode, Session_Mode.Offline)
}

@(test)
test_session_config_parses_cli_and_environment :: proc(t: ^testing.T) {
	config := session_config_parse_args([]string{
		"--listen",
		"--port", "14545",
		"--max-players=16",
		"--server-name", "Test Realm",
		"--map=Arena",
		"--sim-loss=0.25",
		"--sim-lag", "35",
		"--sim-reorder", "0.5",
		"--password", "secret",
	})
	testing.expect_value(t, config.mode, Session_Mode.Listen_Server)
	testing.expect_value(t, config.port, u16(14545))
	testing.expect_value(t, config.max_players, u32(16))
	testing.expect_value(t, config.server_name, "Test Realm")
	testing.expect_value(t, config.map_key, "Arena")
	testing.expect_value(t, config.password, "secret")
	testing.expect_value(t, config.sim_loss, f32(0.25))
	testing.expect_value(t, config.sim_lag_ms, f32(35))
	testing.expect_value(t, config.sim_reorder, f32(0.5))

	client := session_config_parse_args([]string{"--connect", "example.com:9000"})
	testing.expect_value(t, client.mode, Session_Mode.Client)
	testing.expect_value(t, client.host, "example.com")
	testing.expect_value(t, client.port, u16(9000))

	ipv6 := session_config_parse_args([]string{"--connect=[::1]:25000"})
	testing.expect_value(t, ipv6.host, "::1")
	testing.expect_value(t, ipv6.port, u16(25000))

	env := make(map[string]string)
	defer delete(env)
	env["BF_SESSION_MODE"] = "client"
	env["BF_CONNECT"] = "127.0.0.1:27015"
	env["BF_MAX_PLAYERS"] = "32"
	env["BF_SERVER_NAME"] = "Env Realm"
	env["BF_SIM_LAG"] = "12"
	from_env := session_config_parse_env(session_config_default(), test_session_env_lookup, rawptr(&env))
	testing.expect_value(t, from_env.mode, Session_Mode.Client)
	testing.expect_value(t, from_env.host, "127.0.0.1")
	testing.expect_value(t, from_env.port, u16(27015))
	testing.expect_value(t, from_env.max_players, u32(32))
	testing.expect_value(t, from_env.server_name, "Env Realm")
	testing.expect_value(t, from_env.sim_lag_ms, f32(12))

	cmdline := session_config_parse_args([]string{"--offline"}, from_env)
	testing.expect_value(t, cmdline.mode, Session_Mode.Offline)
}

@(test)
test_replication_service_wrappers_fail_without_service :: proc(t: ^testing.T) {
	status: Replication_Service_Status
	testing.expect(t, !engine_replication_status(&status))
	testing.expect(t, !engine_replication_tick(0.016))
	testing.expect(t, !engine_replication_stop())
	component, registered := engine_replication_register_component(Replication_Component_Desc{key = "transform"})
	testing.expect(t, !registered)
	testing.expect_value(t, component, NETWORK_COMPONENT_ID_INVALID)
}
