package Project

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import Engine "../Engine/src/Core"
import mth "../Engine/src/Core/BF_Math"

RUN_EDITOR :: #config(RUN_EDITOR, false)

main :: proc() {
	fmt.println("========================================")
	fmt.println(" PROJECT START")
	fmt.println("========================================")

	fmt.println("RUN_EDITOR: ", RUN_EDITOR)

	fmt.println("Calling Engine.init()...")

	init_ok := Engine.init(
		&APP,          // ^Engine_App_Interface
		RUN_EDITOR,
	)

	fmt.println("Engine.init() returned: ", init_ok)

	if !init_ok {
		fmt.println("Engine initialization failed.")
		return
	}

	fmt.println("Calling Engine.run()...")

	Engine.run()

	fmt.println("Engine.run() returned.")

	fmt.println("Calling Engine.destroy()...")

	destroy_ok := Engine.destroy()

	fmt.println("Engine.destroy() returned: ", destroy_ok)

	if !destroy_ok {
		fmt.println("Failed to destroy engine properly.")
		return
	}

	fmt.println("========================================")
	fmt.println(" PROJECT EXIT")
	fmt.println("========================================")
}


//* ENGINE_APPLICATION_INTERFACE
// The application fills this struct in once, before Engine.init, and the
// engine calls each hook at the appropriate point in the lifecycle.
//
// The struct is intentionally package-level (not a local in main) so the
// hook procs can capture it without a closure. Hooks are proc literals,
// so we store the necessary state in module-level globals below.
APP: Engine.Engine_App_Interface = Engine.Engine_App_Interface {
	on_init     = on_init,
	on_pre_tick = on_pre_tick,
	on_present  = on_present,
	on_shutdown = on_shutdown,
}

//* APPLICATION STATE
// 
// Game-side state the sample "gameplay" code reaches for. Real games
// would put their own structs here; this is the bare minimum that proves
// the DAG is firing per-frame.
TICK_COUNT:      u64
LAST_FRAME_INDEX: u64
LAST_DT:         f32
// BF_SAVE_MAP: headless one-shot save of the loaded map, so a test run can
// produce a .bmap (including its TERRAIN section) before exiting.
MAP_SAVED:       bool

// Cached ^World recovered during on_init via engine_get_ecs_world. The
// engine puts the same pointer into every Scheduler_Frame.world.ptr so
// the sample system can reach it without an extra lookup.
ECS_WORLD: rawptr

//* HELPERS
@(private)
env_enabled :: proc(name: string) -> bool {
	value := os.get_env(name, context.allocator)
	defer delete(value)
	return len(value) > 0 && value != "0"
}


//* HOOKS
on_init :: proc() {
	fmt.println("[App] on_init: registering game systems + fetching ECS world")

	// Game build only: make a fatal crash leave one line on stderr, which the
	// editor's play terminal shows. The editor build never installs it.
	when ODIN_OS == .Windows && !RUN_EDITOR {
		crash_install()
	}

	// Gameplay systems exist only in the game build. `domain = .Game` is the
	// runtime safety net; `when !RUN_EDITOR` keeps them out of the editor DAG.
	when !RUN_EDITOR {
		// INPUT must run before PHYSICS; names resolve at scheduler_build.
		ok := Engine.engine_register_system_dependency("Game.Input", "Game.Physics")
		if !ok {
			fmt.println("[App] dependency registration failed")
		}

		when ODIN_DEBUG {
			_ = Engine.engine_register_system_dependency("BF_Input.Update", "Game.Input")
		}

		Engine.engine_register_system(
			"Game.Input",
			game_system_input,
			Engine.System_Info{
				stage  = .PreUpdate,
				domain = .Game,
			},
		)

		Engine.engine_register_system(
			"Game.Physics",
			game_system_physics,
			Engine.System_Info{
				stage  = .PreUpdate,
				domain = .Game,
			},
		)
	}

	// Optional: pull the BF_ECS World if the module is loaded. Game
	// code uses the SDK helper, never imports BF_ECS directly.
	ECS_WORLD = Engine.engine_get_ecs_world()
	fmt.println("[App] ecs world =", ECS_WORLD)

	// Load the boot map, if one exists.
	load_default_map_if_present()
	// The editor build leaves the camera to BF_Editor.
	when !RUN_EDITOR {
		bind_camera_input()
	}
}

load_default_map_if_present :: proc() {
	root := Engine.engine_get_asset_root()
	if len(root) == 0 do root = "../import"

	// Boot map precedence:
	//   1. BF_MAP_PATH: a filesystem path, used verbatim. The editor hands the
	//      level it is authoring to the play child this way.
	//   2. BF_MAP: a map name, resolved as <asset_root>/maps/<name>.bmap.
	//   3. startup_map from project.toml, resolved the same way.
	env_path := os.get_env("BF_MAP_PATH", context.allocator)
	defer delete(env_path)

	bmap_path: string
	map_name: string
	if len(env_path) > 0 {
		bmap_path = env_path
		map_name = filepath.stem(filepath.base(env_path))
	} else {
		map_name = Engine.engine_get_startup_map()
		env_map := os.get_env("BF_MAP", context.allocator)
		defer delete(env_map)
		if len(env_map) > 0 {
			map_name = env_map
		}
		if len(map_name) == 0 {
			fmt.println("[App] no startup map configured; skipping auto-load")
			return
		}
		bmap_path = fmt.tprintf("%s/maps/%s.bmap", root, map_name)
	}

	CURRENT_MAP_IS_BISTRO = map_name == "Bistro"

	if !os.exists(bmap_path) {
		fmt.println("[App] no bmap at ", bmap_path, "; skipping auto-load")
		return
	}
	handle := Engine.engine_load_bmap(bmap_path, map_name)
	if handle == Engine.MAP_DB_HANDLE_INVALID {
		fmt.println("[App] engine_load_bmap failed (see logs above)")
		return
	}
	fmt.println("[App] loaded ", bmap_path, " handle=", handle,
		" chunk_size=", Engine.engine_get_project_chunk_size(),
		" has_map=", Engine.engine_mapdb_has_map())
}

// BF_LIGHTS=1 spawns a point and spot light framed to the scene bounds.
LIGHTS_SPAWNED: bool

spawn_demo_lights_if_requested :: proc(frame_index: u64) {
	if LIGHTS_SPAWNED do return
	if !env_enabled("BF_LIGHTS") do return
	// Anchor the lights to the fully streamed bounds: sizing them from a
	// partially loaded scene made the demo image differ between runs.
	if frame_index < 45 do return

	stats: Engine.Renderer_Stats
	if !Engine.engine_renderer_stats(&stats) || stats.models == 0 do return
	lo, hi: [3]f32
	if !Engine.engine_scene_bounds(&lo, &hi) do return
	center, radius := mth.aabb_center_radius(lo, hi)
	scale := radius * radius

	point := Engine.Light_Desc {
		kind      = .Point,
		position  = {center[0], center[1] + radius * 0.6, center[2]},
		color     = {1.0, 0.86, 0.70},
		intensity = scale * 4.0,
		range     = radius * 1.5,
	}
	_ = Engine.engine_light_create(&point)

	spot_pos := [3]f32{center[0] + radius, center[1] + radius * 0.8, center[2] + radius}
	spot := Engine.Light_Desc {
		kind       = .Spot,
		position   = spot_pos,
		direction  = {center[0] - spot_pos[0], center[1] - spot_pos[1], center[2] - spot_pos[2]},
		color      = {0.80, 0.88, 1.0},
		intensity  = scale * 8.0,
		range      = radius * 2.5,
		inner_cone = 20.0 * 3.14159265 / 180.0,
		outer_cone = 30.0 * 3.14159265 / 180.0,
	}
	_ = Engine.engine_light_create(&spot)

	LIGHTS_SPAWNED = true
	fmt.printfln(
		"[App] spawned demo point+spot lights (BF_LIGHTS) center=%v radius=%f",
		center, radius,
	)
}

// BF_LIGHTS_DENSE=<n> spawns a tight cluster of point lights so one Forward+
// tile column definitely overflows its admitted-light list. Every light sits
// at the scene centre with a scene-sized range, so the columns that see the
// scene admit all of them; the image must then match the full-scan fallback.
DENSE_LIGHTS_SPAWNED: bool

spawn_dense_lights_if_requested :: proc(frame_index: u64) {
	if DENSE_LIGHTS_SPAWNED do return
	// Wait for streaming to settle: the cluster is anchored to the scene
	// bounds, and a partially loaded scene would move the lights between runs.
	if frame_index < 45 do return
	raw := os.get_env("BF_LIGHTS_DENSE", context.temp_allocator)
	if len(raw) == 0 || raw == "0" do return
	count, ok := strconv.parse_int(raw, 10)
	if !ok || count <= 0 do return

	stats: Engine.Renderer_Stats
	if !Engine.engine_renderer_stats(&stats) || stats.models == 0 do return
	lo, hi: [3]f32
	if !Engine.engine_scene_bounds(&lo, &hi) do return
	center, radius := mth.aabb_center_radius(lo, hi)
	scale := radius * radius

	for _ in 0 ..< count {
		// Uniform colour keeps the additive sum independent of pool order, so
		// the parity capture is byte-stable.
		desc := Engine.Light_Desc {
			kind      = .Point,
			position  = {center[0], center[1] + radius * 0.6, center[2]},
			color     = {1.0, 0.86, 0.70},
			// Keep the aggregate close to one demo point light so the capture
			// does not saturate.
			intensity = scale * 4.0 / f32(count),
			range     = radius * 1.5,
		}
		_ = Engine.engine_light_create(&desc)
	}

	DENSE_LIGHTS_SPAWNED = true
	fmt.printfln(
		"[App] spawned %d dense point lights (BF_LIGHTS_DENSE) center=%v radius=%f",
		count, center, radius,
	)
}

// BF_PARTICLES=1 spawns an additive emitter above the scene for the GPU
// particle path. Spawning waits for streaming to settle so the scene bounds
// (and therefore the emitter anchor) are stable.
PARTICLES_SPAWNED: bool

// save_map_if_requested (BF_SAVE_MAP) saves the loaded map once after the editor
// has synced its terrain, so a headless run writes a .bmap that carries terrain.
@(private)
save_map_if_requested :: proc(frame_index: u64) {
	if MAP_SAVED || frame_index < 45 do return
	if !env_enabled("BF_SAVE_MAP") do return
	MAP_SAVED = true
	res := Engine.engine_save_bmap("")
	if res.error != .None {
		fmt.printfln("[App] BF_SAVE_MAP save failed: %v (%s)", res.error, res.message)
		return
	}
	fmt.printfln("[App] BF_SAVE_MAP saved %s", Engine.engine_current_bmap_path())
}

spawn_demo_particles_if_requested :: proc(frame_index: u64) {
	if PARTICLES_SPAWNED do return
	if frame_index < 45 do return
	if !env_enabled("BF_PARTICLES") do return

	stats: Engine.Renderer_Stats
	if !Engine.engine_renderer_stats(&stats) || stats.models == 0 do return
	lo, hi: [3]f32
	if !Engine.engine_scene_bounds(&lo, &hi) do return
	_, radius := mth.aabb_center_radius(lo, hi)

	desc := Engine.Particle_Desc {
		position      = {0.0, 1.0, 0.0},
		seed          = 0x5EED_1234,
		enabled       = true,
		rate          = 220.0,
		lifetime      = 2.5,
		max_particles = 640,
		speed         = radius * 0.35,
		spread        = 0.55,
		size          = radius * 0.035,
		color         = {1.0, 0.55, 0.18},
		gravity       = {0.0, -1.2, 0.0},
		drag          = 0.35,
		atlas_index   = 0,
		blend         = .Additive,
	}
	_ = Engine.engine_particle_create(&desc)

	PARTICLES_SPAWNED = true
	fmt.println("[App] spawned demo particle emitter (BF_PARTICLES)")
}

on_pre_tick :: proc(dt: f32, frame_index: u64) {
	LAST_DT = dt
	LAST_FRAME_INDEX = frame_index
	// The editor build drives its own camera from BF_Editor.CameraStep.
	when !RUN_EDITOR {
		create_camera_from_scene_bounds()
		update_camera_wasd(dt)
		update_camera_editor_look()
		update_bench_cam_spin()
	}
	spawn_demo_lights_if_requested(frame_index)
	spawn_dense_lights_if_requested(frame_index)
	spawn_demo_particles_if_requested(frame_index)
	save_map_if_requested(frame_index)
}

on_present :: proc(dt: f32, frame_index: u64) {
	_ = dt
	// Quit after a small number of frames so the demo terminates.
	if frame_index >= 3000000 {
		fmt.println("[App] present reached frame_index 3,000,000 — quitting")
		Engine.engine_quit()
	}
}

on_shutdown :: proc() {
	fmt.println("[App] on_shutdown")
	ECS_WORLD = nil
}

//* SYSTEM CALLBACKS
// Each proc(rawptr) is invoked by the DAG scheduler on whatever worker
// thread claimed the node. The ctx points at a Scheduler_System_Context
// (`frame` + `worker_id`) that is execution-local: don't store it past the
// callback's return. A system that needs the world reads `ctx.frame.world`
// or `Engine.engine_get_ecs_world()`.
game_system_input :: proc(ctx: rawptr) {
	if ctx == nil do return

	// Debug view cycling: F1 next, F2 previous, F3 off. Edges are tracked
	// here because the input service exposes level state only.
	when ODIN_DEBUG {
		next := Engine.engine_input_bool("Debug.Next")
		prev := Engine.engine_input_bool("Debug.Prev")
		off  := Engine.engine_input_bool("Debug.Off")
		if next && !DEBUG_KEY_NEXT_HELD do cycle_debug_view(1)
		if prev && !DEBUG_KEY_PREV_HELD do cycle_debug_view(-1)
		if off && !DEBUG_KEY_OFF_HELD do set_debug_view(.Off)
		DEBUG_KEY_NEXT_HELD = next
		DEBUG_KEY_PREV_HELD = prev
		DEBUG_KEY_OFF_HELD  = off
	}
}

game_system_physics :: proc(ctx: rawptr) {
	if ctx == nil do return
	TICK_COUNT += 1
	// Box3D is an optional module; the SDK wrapper is a no-op when it is not
	// loaded. Terrain colliders are published by the level's terrain sync step.
	Engine.engine_physics_world_step(LAST_DT, 4)
}
