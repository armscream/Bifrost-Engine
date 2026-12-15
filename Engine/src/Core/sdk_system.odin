// Engine/src/Core/sdk_system.odin
package Core

import "core:log"

//* GAME-SIDE SYSTEM REGISTRATION
//
// Game code (i.e. the application embedding the engine) registers systems
// here during Engine_App_Interface.on_init. Modules register theirs through
// their own `module_registration.add_system` path; the engine merges both
// sources during scheduler_build.
//
// Game code MUST go through this SDK and MUST NOT import any module
// package (BF_DAG, BF_ECS, Bifrost_Renderer, ...) directly. Module choice
// for "the scheduler", "the ECS World", etc. is the engine's decision;
// concrete services are still looked up by stable name by Core helpers
// (e.g. engine_get_ecs_world) rather than by the application importing
// BF_ECS.

GLOBAL_GAME_SYSTEMS: [dynamic]System_Entry

// Game-side dependency edges between named systems. Resolved to
// System_Dependency (with numeric IDs) by scheduler_build.
Game_System_Dependency :: struct {
	before_name: string,
	after_name:  string,
}
GLOBAL_GAME_DEPENDENCIES: [dynamic]Game_System_Dependency
GLOBAL_GAME_REGISTRY_INITIALIZED: bool

game_registry_init_if_needed :: proc() {
	if GLOBAL_GAME_REGISTRY_INITIALIZED do return
	GLOBAL_GAME_SYSTEMS = make([dynamic]System_Entry, context.allocator)
	GLOBAL_GAME_DEPENDENCIES = make(
		[dynamic]Game_System_Dependency,
		context.allocator,
	)
	GLOBAL_GAME_REGISTRY_INITIALIZED = true
}

// engine_register_system adds a system to the game-side registry. The
// engine merges this list into the Frame_DAG during scheduler_build.
//
// Returns false on duplicate name or nil callback. Game code is expected
// to register all systems during Engine_App_Interface.on_init; runtime
// registration (or recompilation of the DAG) is not supported in v1.
engine_register_system :: proc(
	name: string,
	execute: proc(rawptr),
	info: System_Info = {}, // defaults: stage=.Update, empty masks
) -> bool {
	game_registry_init_if_needed()
	if execute == nil do return false
	if len(name) == 0 do return false

	// Reject duplicate game names so we get a clean DAG.
	for s in GLOBAL_GAME_SYSTEMS {
		if s.name == name {
			log.warnf("[SDK] engine_register_system: duplicate name '%s'", name)
			return false
		}
	}

	entry := System_Entry {
		name     = name,
		callback = execute,
		info     = info,
		id       = System_ID(u32(len(GLOBAL_GAME_SYSTEMS)) + 1),
	}
	append(&GLOBAL_GAME_SYSTEMS, entry)
	return true
}

// engine_register_system_scoped registers a system that only runs while one of
// `include` (or any map when empty) is active and none of `exclude` is active.
engine_register_system_scoped :: proc(
	name: string,
	execute: proc(rawptr),
	info: System_Info = {},
	include: []string = nil,
	exclude: []string = nil,
) -> bool {
	if !engine_register_system(name, execute, info) do return false
	_ = engine_system_set_map_scope(name, include, exclude)
	return true
}

// engine_system_scope_apply fills info's map scope from the shared table when
// the system was configured through engine_system_set_map_scope. Called by the
// engine scheduler collector.
engine_system_scope_apply :: proc(name: string, info: ^System_Info) {
	if info == nil do return
	if inc, exc, found := engine_system_map_scope(name); found {
		info.map_scope_include = inc
		info.map_scope_exclude = exc
	}
}

// engine_register_system_dependency adds an explicit before/after edge
// between two game-registered systems. The IDs come back from
// engine_register_system and are reassigned by the engine during the DAG
// build; the engine resolves them by name at build time so callers don't
// have to track the internal ID space.
//
// Module-side systems are not reachable from this entry point; modules
// expose their own dependency mechanism via System_Info masks.
engine_register_system_dependency :: proc(before_name, after_name: string) -> bool {
	game_registry_init_if_needed()
	dep := Game_System_Dependency{before_name = before_name, after_name = after_name}
	append(&GLOBAL_GAME_DEPENDENCIES, dep)
	return true
}


