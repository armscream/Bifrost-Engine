// Engine/src/Tools/stress_map_gen/main.odin
//
// Offline generator for the StressField demo map: a 10 km x 10 km terrain with
// 80 m of height variation, animated modular forests (every tree species),
// undergrowth (grass/fern/bush), roaming AI characters and a clear midday
// climate. Placement is authored with editable PCG `.bgraph` assets and the
// `.blevel` sidecar keeps the generator records so the editor can open the map
// and regenerate/edit every node.
//
// Usage:
//   stress_map_gen [--project <project.toml>] [--out <maps_dir>] [--template <bmap>]
//
// The executable is expected under <project>/bin/Tools/ so the editor's project
// root resolution (two levels above the executable) matches the Project folder.

package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

import Core "../../Core"
import CoreSchema "../../Core/Schema"
import ProjectIO "../../Core/Project_IO"
import Level "../../Extensions/BF_Editor_Level"
import MapDB "../../Modules/BF_MapDB"
import mth "../../Core/BF_Math"
import NG "../../Modules/BF_UI/facade"

MAP_NAME :: "StressField"

TERRAIN_CELLS :: u32(2500)
TERRAIN_CELL_SIZE :: f32(4.0)
TERRAIN_SPAN :: f32(TERRAIN_CELLS) * TERRAIN_CELL_SIZE
TERRAIN_HEIGHT_RANGE :: f32(80.0)
TERRAIN_ORIGIN := [3]f32{-TERRAIN_SPAN * 0.5, 0, -TERRAIN_SPAN * 0.5}

// PCG graph assets live under the project's assets/graphs/pcg tree; generator
// records reference them with project-relative paths.
FOREST_GRAPH_SOURCE :: "assets/graphs/pcg/stress_forest.bgraph"
UNDERGROWTH_GRAPH_SOURCE :: "assets/graphs/pcg/stress_undergrowth.bgraph"
CHARACTER_SPAWNER_GRAPH_SOURCE :: "assets/graphs/pcg/stress_character_spawners.bgraph"

// Terrain material sources are re-emitted from this graph so the saved .bmap
// always matches the current engine shader interface.
TERRAIN_MATERIAL_GRAPH_SOURCE :: "assets/graphs/terrain/terrain_material.bgraph"

FOREST_GRAPH_FILE :: "stress_forest.bgraph"
UNDERGROWTH_GRAPH_FILE :: "stress_undergrowth.bgraph"
CHARACTER_SPAWNER_GRAPH_FILE :: "stress_character_spawners.bgraph"

SPLAT_LAYER_FOREST :: u8(1)
SPLAT_LAYER_MEADOW :: u8(2)

LOCAL_FOREST_HALF_EXTENT :: f32(320.0)
SPAWN_CLEARING_RADIUS :: f32(24.0)

TOOL_SCHEMAS: CoreSchema.Schema_Registry

CLI :: struct {
	project_toml: string,
	out_dir:      string,
	graphs_dir:   string,
	template:     string,
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

main :: proc() {
	cli, ok := parse_cli()
	if !ok {
		usage()
		os.exit(2)
	}

	root, root_ok := project_root()
	if !root_ok {
		fmt.eprintln("stress_map_gen: could not resolve the project root from the executable path")
		os.exit(1)
	}
	defer delete(root)
	project_toml := len(cli.project_toml) > 0 ? cli.project_toml : must_join({root, "config", "project.toml"})
	if !ProjectIO.load_project_settings(project_toml) {
		fmt.eprintfln("stress_map_gen: could not load %s", project_toml)
		os.exit(1)
	}
	ps := Core.project_settings_get()
	if ps == nil {
		fmt.eprintln("stress_map_gen: project settings unavailable")
		os.exit(1)
	}
	MapDB.mapdb_set_project_settings(ps)
	if len(ps.asset_root_absolute) == 0 {
		fmt.eprintln("stress_map_gen: project asset root is not resolved")
		os.exit(1)
	}
	if !CoreSchema.schema_registry_init(&TOOL_SCHEMAS, context.allocator) {
		fmt.eprintln("stress_map_gen: could not initialise schema registry")
		os.exit(1)
	}
	defer CoreSchema.schema_registry_destroy(&TOOL_SCHEMAS)

	asset_root := ps.asset_root_absolute
	maps_dir := len(cli.out_dir) > 0 ? cli.out_dir : must_join({asset_root, "maps"})
	if err := os.make_directory_all(maps_dir); err != nil {
		fmt.eprintfln("stress_map_gen: could not create %s: %v", maps_dir, err)
		os.exit(1)
	}
	graphs_dir := len(cli.graphs_dir) > 0 ? cli.graphs_dir : must_join({root, "assets", "graphs", "pcg"})
	if err := os.make_directory_all(graphs_dir); err != nil {
		fmt.eprintfln("stress_map_gen: could not create %s: %v", graphs_dir, err)
		os.exit(1)
	}
	template_path := len(cli.template) > 0 ? cli.template : must_join({maps_dir, "CCdemo.bmap"})

	fmt.println("[stress_map_gen] building PCG graph assets")
	if !build_forest_graph(must_join({graphs_dir, FOREST_GRAPH_FILE})) do os.exit(1)
	if !build_undergrowth_graph(must_join({graphs_dir, UNDERGROWTH_GRAPH_FILE})) do os.exit(1)
	if !build_character_spawner_graph(must_join({graphs_dir, CHARACTER_SPAWNER_GRAPH_FILE})) do os.exit(1)

	map_path := must_join({maps_dir, fmt.tprintf("%s.bmap", MAP_NAME)})
	blevel_path := must_join({maps_dir, fmt.tprintf("%s.blevel", MAP_NAME)})

	if !Level.level_tool_begin(map_path, ps) {
		fmt.eprintln("stress_map_gen: level authoring document could not be opened")
		os.exit(1)
	}
	defer Level.level_tool_end()

	// --- Level document terrain + splat -------------------------------------
	if !Level.level_tool_terrain_reserve(TERRAIN_CELLS, TERRAIN_CELL_SIZE, TERRAIN_HEIGHT_RANGE, TERRAIN_ORIGIN) {
		fmt.eprintln("stress_map_gen: terrain reserve failed")
		os.exit(1)
	}
	sample_count := (int(TERRAIN_CELLS) + 1) * (int(TERRAIN_CELLS) + 1)
	heights := make([]f32, sample_count, context.allocator)
	defer delete(heights, context.allocator)

	fmt.printfln("[stress_map_gen] generating %d x %d terrain samples (%.0f m span, %.0f m relief)",
		TERRAIN_CELLS + 1, TERRAIN_CELLS + 1, TERRAIN_SPAN, TERRAIN_HEIGHT_RANGE)
	generate_heights(heights)
	if !Level.level_tool_terrain_copy_heights(heights) {
		fmt.eprintln("stress_map_gen: level terrain height upload failed")
		os.exit(1)
	}

	if !Level.level_tool_splat_set_layers([]string{"Forest", "Meadow"}) {
		fmt.eprintln("stress_map_gen: splat layer setup failed")
		os.exit(1)
	}
	paint_splat()

	spawn_height := sample_height(heights, 0, 0)
	fmt.printfln("[stress_map_gen] terrain range %.2f..%.2f m, spawn height %.2f m",
		terrain_min_height, terrain_max_height, spawn_height)

	// --- Climate / atmosphere: clear midday day -------------------------------
	climate, atmo, day := configure_clear_weather()
	Level.level_tool_set_atmosphere(atmo)
	Level.level_tool_set_climate(climate)
	fmt.printfln(
		"[stress_map_gen] weather seed=%d overcast=%.2f precip=%.2f (%v) wind=%.1f m/s " +
		"ground_fog=%.2f froxel_fog=%.2f",
		atmo.day_seed, day.overcast, day.precip_intensity, day.precip_type,
		day.wind_speed, day.ground_fog, day.froxel_fog,
	)

	// --- Map document --------------------------------------------------------
	allocator := context.allocator
	doc: MapDB.Map_DB_Document
	MapDB.map_db_init(&doc, allocator)
	defer MapDB.map_db_destroy(&doc)

	chunk_edge := Core.spatial_chunk_edge(ps.spatial_settings.chunk_size, ps.spatial_settings.cell_size)
	if !(chunk_edge > 0) do chunk_edge = 64.0
	doc.metadata = MapDB.Map_Metadata {
		name              = MAP_NAME,
		source_format     = "Editor",
		source_path       = "",
		generator         = "stress_map_gen",
		generator_version = "1",
		created_at_unix   = time.time_to_unix(time.now()),
		flags             = {},
		chunk_size        = chunk_edge,
	}
	doc.atmosphere = atmo
	doc.has_atmosphere = true
	doc.climate = climate
	doc.has_climate = true
	doc.environment_hdr = strings.clone("assets/env/kloppenheim_02_puresky_4k.exr", allocator)
	if len(ps.renderer_settings.environment_hdr) > 0 {
		delete(doc.environment_hdr, allocator)
		doc.environment_hdr = strings.clone(ps.renderer_settings.environment_hdr, allocator)
	}

	// Reuse the template map's terrain look values and post settings when
	// available (CCdemo ships the authored soil base colour and exposure look).
	template_doc: MapDB.Map_DB_Document
	template_loaded := false
	defer if template_loaded do MapDB.map_db_destroy(&template_doc)
	if os.exists(template_path) {
		if data, err := os.read_entire_file(template_path, allocator); err == nil {
			MapDB.map_db_init(&template_doc, allocator)
			res := MapDB.bmap_load_from_bytes(&template_doc, data)
			delete(data, allocator)
			if res.error == .None {
				template_loaded = true
				if template_doc.has_post {
					doc.post = template_doc.post
					doc.has_post = true
				}
				if len(template_doc.environment_hdr) > 0 {
					delete(doc.environment_hdr, allocator)
					doc.environment_hdr = strings.clone(template_doc.environment_hdr, allocator)
				}
				fmt.printfln("[stress_map_gen] template look copied from %s", template_path)
			} else {
				fmt.eprintfln("[stress_map_gen] template %s could not be read (%v); using prototype look",
					template_path, res.error)
			}
		}
	} else {
		fmt.printfln("[stress_map_gen] template %s missing; using prototype terrain look", template_path)
	}

	// Terrain material: take the authored base values from the template and
	// re-emit the generated shader sources with this build's emitter so the map
	// keeps the soil texture instead of a stale shader from an older tool.
	doc.terrain_material = MapDB.Terrain_Material_Data {
		present       = true,
		applied       = true,
		base_color    = {0.94, 0.90, 0.62, 1},
		grid_spacing  = 2.0,
		grid_strength = 0.35,
	}
	if template_loaded && template_doc.terrain_material.present {
		tm := &template_doc.terrain_material
		if tm.base_color[3] > 0 do doc.terrain_material.base_color = tm.base_color
		if tm.grid_spacing > 0 do doc.terrain_material.grid_spacing = tm.grid_spacing
		doc.terrain_material.grid_strength = tm.grid_strength
		if len(tm.asset) > 0 {
			doc.terrain_material.asset = strings.clone(tm.asset, allocator)
		}
	}
	material_graph_path := must_join({root, TERRAIN_MATERIAL_GRAPH_SOURCE})
	emitted := Level.terrain_material_emit_from_graph_file(material_graph_path, allocator)
	defer Level.terrain_material_emit_destroy(&emitted, allocator)
	if !emitted.ok {
		fmt.eprintfln("[stress_map_gen] could not emit %s; terrain will use the prototype look", material_graph_path)
		doc.terrain_material.applied = false
	} else {
		doc.terrain_material.samplers = make([]string, len(emitted.samplers), allocator)
		for sampler, i in emitted.samplers do doc.terrain_material.samplers[i] = strings.clone(sampler, allocator)
		doc.terrain_material.surface_source = strings.clone(emitted.surface, allocator)
		doc.terrain_material.depth_source = strings.clone(emitted.depth, allocator)
		doc.terrain_material.thermal_source = strings.clone(emitted.thermal, allocator)
		fmt.printfln("[stress_map_gen] terrain material emitted from %s", material_graph_path)
	}

	// Flatten the editor terrain into the runtime document (save auto-tiles it).
	if !MapDB.map_db_set_terrain(
		&doc, TERRAIN_CELLS, TERRAIN_CELL_SIZE, TERRAIN_HEIGHT_RANGE, TERRAIN_ORIGIN, heights,
	) {
		fmt.eprintln("stress_map_gen: map_db_set_terrain failed")
		os.exit(1)
	}

	spawn_pos := [3]f32{0, spawn_height, 0}
	add_terrain_and_spawn_nodes(&doc, heights, spawn_pos)
	Level.level_tool_terrain_set_entity(0)

	// --- PCG generators ------------------------------------------------------
	fmt.println("[stress_map_gen] creating PCG generators")
	create_generators()

	hooks_state := Tool_Hook_State{doc = &doc}
	hooks := Level.LEVEL_PCG_COMMIT_HOOKS {
		user          = rawptr(&hooks_state),
		spawn         = tool_hook_spawn,
		spawn_at      = tool_hook_spawn_at,
		remove        = tool_hook_remove,
		get           = tool_hook_get,
		set_transform = tool_hook_set_transform,
		set_archetype = tool_hook_set_archetype,
	}
	generators := Level.level_tool_generators()
	total_committed := 0
	for &generator, index in generators {
		start := time.tick_now()
		committed_ok := Level.level_tool_commit_generator(index, &hooks)
		elapsed_ms := time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
		points := Level.level_tool_generator_point_count(index)
		fmt.printfln(
			"  [%02d] %-26s points=%d committed=%d %v (%.0f ms) status=%s",
			index, generator.name, points, len(generator.committed),
			committed_ok ? "ok" : "FAILED", elapsed_ms, generator.status_message,
		)
		if !committed_ok {
			fmt.eprintfln("stress_map_gen: generator %s failed: %s", generator.name, generator.status_message)
			os.exit(1)
		}
		total_committed += len(generator.committed)
	}

	// --- Save .bmap + .blevel ------------------------------------------------
	fmt.printfln("[stress_map_gen] writing %s (%d entities, %d chunks)",
		map_path, len(doc.entities), len(doc.chunks))
	save_res := MapDB.bmap_save_to_file(&doc, map_path)
	if save_res.error != .None {
		fmt.eprintfln("stress_map_gen: .bmap save failed: %v (%s)", save_res.error, save_res.message)
		os.exit(1)
	}
	if !Level.level_tool_save_sidecar(blevel_path) {
		fmt.eprintfln("stress_map_gen: .blevel save failed: %s", blevel_path)
		os.exit(1)
	}
	fmt.printfln("[stress_map_gen] done: %d PCG-committed entities across %d generators", total_committed, len(generators))
}

usage :: proc() {
	fmt.eprintln("usage: stress_map_gen [--project <project.toml>] [--out <maps_dir>] [--template <bmap>] [--graphs <dir>]")
}

parse_cli :: proc() -> (cli: CLI, ok: bool) {
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		value := ""
		has_value := false
		switch arg {
		case "--project", "--out", "--template", "--graphs":
			if i + 1 >= len(args) do return cli, false
			value = args[i + 1]
			has_value = true
			i += 1
		case:
			if strings.has_prefix(arg, "--project=") {
				value, has_value = arg[len("--project="):], true
				cli.project_toml = value
			} else if strings.has_prefix(arg, "--out=") {
				cli.out_dir = arg[len("--out="):]
			} else if strings.has_prefix(arg, "--template=") {
				cli.template = arg[len("--template="):]
			} else if strings.has_prefix(arg, "--graphs=") {
				cli.graphs_dir = arg[len("--graphs="):]
			} else {
				return cli, false
			}
			continue
		}
		if has_value {
			switch arg {
			case "--project": cli.project_toml = value
			case "--out": cli.out_dir = value
			case "--template": cli.template = value
			case "--graphs": cli.graphs_dir = value
			}
		}
	}
	return cli, true
}

project_root :: proc() -> (string, bool) {
	exe_dir, err := os.get_executable_directory(context.allocator)
	if err != nil do return "", false
	defer delete(exe_dir, context.allocator)
	joined, join_err := filepath.join({exe_dir, "..", ".."}, context.allocator)
	if join_err != nil do return "", false
	cleaned, clean_err := filepath.clean(joined, context.allocator)
	delete(joined, context.allocator)
	if clean_err != nil do return "", false
	return cleaned, true
}

must_join :: proc(parts: []string) -> string {
	joined, err := filepath.join(parts, context.allocator)
	if err != nil do return ""
	return joined
}

// ---------------------------------------------------------------------------
// Terrain + splat
// ---------------------------------------------------------------------------

terrain_min_height: f32
terrain_max_height: f32

n_hash :: proc(ix, iz: i32, seed: u32) -> f32 {
	h := u32(ix) * 374761393 + u32(iz) * 668265263 + seed * 362437
	h = (h ~ (h >> 13)) * 1274126177
	h = h ~ (h >> 16)
	return f32(h & 0xFFFFFF) / f32(0xFFFFFF) * 2.0 - 1.0
}

n_value :: proc(x, z: f32, seed: u32) -> f32 {
	ix := i32(math.floor(f64(x)))
	iz := i32(math.floor(f64(z)))
	tx := x - f32(ix)
	tz := z - f32(iz)
	sx := tx * tx * (3.0 - 2.0 * tx)
	sz := tz * tz * (3.0 - 2.0 * tz)
	a := n_hash(ix, iz, seed)
	b := n_hash(ix + 1, iz, seed)
	c := n_hash(ix, iz + 1, seed)
	d := n_hash(ix + 1, iz + 1, seed)
	top := a + (b - a) * sx
	bottom := c + (d - c) * sx
	return top + (bottom - top) * sz
}

n_fbm :: proc(x, z: f32, seed: u32, octaves: int) -> f32 {
	amp := f32(0.5)
	freq := f32(1.0)
	sum := f32(0.0)
	norm := f32(0.0)
	for i in 0 ..< octaves {
		sum += amp * n_value(x * freq, z * freq, seed + u32(i) * 101)
		norm += amp
		amp *= 0.5
		freq *= 2.0
	}
	return norm > 0 ? sum / norm : 0
}

smoothstep :: proc(edge0, edge1, x: f32) -> f32 {
	if edge1 <= edge0 do return x >= edge1 ? 1 : 0
	t := clamp((x - edge0) / (edge1 - edge0), 0, 1)
	return t * t * (3.0 - 2.0 * t)
}

raw_height :: proc(x, z: f32) -> f32 {
	macro := n_fbm(x / 2400.0 + 3.1, z / 2400.0 - 7.7, 101, 3)
	medium := n_fbm(x / 620.0 - 11.3, z / 620.0 + 4.9, 211, 2)
	detail := n_value(x / 150.0 + 1.7, z / 150.0 - 2.3, 307)
	return 0.60 * macro + 0.30 * medium + 0.10 * detail
}

generate_heights :: proc(heights: []f32) {
	stride := int(TERRAIN_CELLS) + 1
	samples := stride * stride
	raw := make([]f32, samples, context.allocator)
	defer delete(raw, context.allocator)

	spawn_raw := raw_height(0, 0)
	raw_min := f32(1e30)
	raw_max := f32(-1e30)
	for iz in 0 ..< stride {
		z := TERRAIN_ORIGIN.z + f32(iz) * TERRAIN_CELL_SIZE
		for ix in 0 ..< stride {
			x := TERRAIN_ORIGIN.x + f32(ix) * TERRAIN_CELL_SIZE
			value := raw_height(x, z)
			// Flatten the spawn clearing so the player spawns on a gentle field.
			dist := f32(math.sqrt(f64(x * x + z * z)))
			blend := smoothstep(SPAWN_CLEARING_RADIUS, 200.0, dist)
			value = spawn_raw + (value - spawn_raw) * blend
			raw[iz * stride + ix] = value
			raw_min = min(raw_min, value)
			raw_max = max(raw_max, value)
		}
	}
	span := max(raw_max - raw_min, f32(1e-5))
	for index in 0 ..< samples {
		normalized := (raw[index] - raw_min) / span
		heights[index] = normalized * TERRAIN_HEIGHT_RANGE
	}
	terrain_min_height = 0
	terrain_max_height = TERRAIN_HEIGHT_RANGE
}

sample_height :: proc(heights: []f32, x, z: f32) -> f32 {
	stride := int(TERRAIN_CELLS) + 1
	fx := (x - TERRAIN_ORIGIN.x) / TERRAIN_CELL_SIZE
	fz := (z - TERRAIN_ORIGIN.z) / TERRAIN_CELL_SIZE
	if fx < 0 || fz < 0 || fx > f32(TERRAIN_CELLS) || fz > f32(TERRAIN_CELLS) do return TERRAIN_ORIGIN.y
	x0 := int(math.floor(f64(fx)))
	z0 := int(math.floor(f64(fz)))
	x1 := min(x0 + 1, int(TERRAIN_CELLS))
	z1 := min(z0 + 1, int(TERRAIN_CELLS))
	tx := fx - f32(x0)
	tz := fz - f32(z0)
	h00 := heights[z0 * stride + x0]
	h10 := heights[z0 * stride + x1]
	h01 := heights[z1 * stride + x0]
	h11 := heights[z1 * stride + x1]
	top := h00 + (h10 - h00) * tx
	bottom := h01 + (h11 - h01) * tx
	return top + (bottom - top) * tz
}

splat_layer_at :: proc(x, z: f32) -> u8 {
	dist := f32(math.sqrt(f64(x * x + z * z)))
	if dist <= SPAWN_CLEARING_RADIUS do return SPLAT_LAYER_MEADOW
	if dist <= LOCAL_FOREST_HALF_EXTENT {
		// Local forest belt around the spawn with a few small glades.
		glade := n_value(x / 52.0 + 12.0, z / 52.0 - 4.0, 501)
		if glade > 0.66 do return SPLAT_LAYER_MEADOW
		return SPLAT_LAYER_FOREST
	}
	band := n_fbm(x / 1300.0 + 5.5, z / 1300.0 - 2.5, 601, 2) +
		0.35 * n_value(x / 410.0, z / 410.0, 701)
	if band > 0.02 do return SPLAT_LAYER_FOREST
	meadow := n_value(x / 240.0 - 3.0, z / 240.0 + 8.0, 811)
	if meadow > 0.42 do return SPLAT_LAYER_MEADOW
	return 0
}

paint_splat :: proc() {
	texels, width, height := Level.level_tool_splat_texels()
	res := int(width)
	if res <= 0 || len(texels) != res * int(height) do return
	texel_x := TERRAIN_SPAN / f32(width)
	texel_z := TERRAIN_SPAN / f32(height)
	// Paint in 4-texel blocks away from the local belt (cheap noise evaluation)
	// and per texel inside it so the spawn clearing keeps a clean edge.
	block := 4
	forest_raw := 0
	total := 0
	for by := 0; by < res; by += block {
		for bx := 0; bx < res; bx += block {
			wx := TERRAIN_ORIGIN.x + (f32(bx) + f32(block) * 0.5) * texel_x
			wz := TERRAIN_ORIGIN.z + (f32(by) + f32(block) * 0.5) * texel_z
			inner := abs(wx) < LOCAL_FOREST_HALF_EXTENT + 120.0 &&
				abs(wz) < LOCAL_FOREST_HALF_EXTENT + 120.0
			if inner {
				for ty in 0 ..< block {
					y := by + ty
					if y >= res do break
					tz := TERRAIN_ORIGIN.z + (f32(y) + 0.5) * texel_z
					for tx in 0 ..< block {
						x := bx + tx
						if x >= res do break
						txt := TERRAIN_ORIGIN.x + (f32(x) + 0.5) * texel_x
						layer := splat_layer_at(txt, tz)
						texels[y * res + x] = layer
						total += 1
						if layer == SPLAT_LAYER_FOREST do forest_raw += 1
					}
				}
				continue
			}
			layer := splat_layer_at(wx, wz)
			for ty in 0 ..< block {
				y := by + ty
				if y >= res do break
				for tx in 0 ..< block {
					x := bx + tx
					if x >= res do break
					texels[y * res + x] = layer
					total += 1
					if layer == SPLAT_LAYER_FOREST do forest_raw += 1
				}
			}
		}
	}
	coverage := total > 0 ? f32(forest_raw) / f32(total) * 100.0 : 0
	fmt.printfln("[stress_map_gen] splat %dx%d painted (forest coverage %.1f%%)", res, res, coverage)
}

// ---------------------------------------------------------------------------
// Weather
// ---------------------------------------------------------------------------

configure_clear_weather :: proc() -> (climate: Core.Climate_Settings, atmo: Core.Atmosphere_Settings, best: Core.Day_Weather) {
	climate = Core.climate_settings_default()
	climate.biome = .Tropical
	climate.season = .Summer
	climate.season_phase = 0.0
	climate.latitude_deg = 40.0
	climate.elevation_m = 40.0
	climate.world_seed = 0x5354_5245_5353_4649 // "STRESSFI"
	climate.precip_bias = 0.30
	climate.humidity_bias = 0.0
	climate.wind_bias = 0.25
	climate.dust_bias = 0.0
	climate.weather_enabled = true

	atmo = Core.atmosphere_settings_default()
	atmo.mode = .Procedural
	// Morning sun gives long raking shadows across the meadow and forest edge.
	atmo.time_of_day = 10.0
	atmo.sun_azimuth = 0.55
	atmo.haze = 0.12
	atmo.wind_speed = 8.0
	atmo.wind_direction = 0.6
	atmo.cloud_layers[0].coverage = 0.26
	atmo.cloud_layers[0].density = 0.85
	atmo.cloud_layers[1].coverage = 0.16
	atmo.cloud_layers[1].density = 0.55
	atmo.cloud_layers[2].coverage = 0.12
	atmo.cloud_layers[2].density = 0.40

	// Search a day seed whose seeded day sample is clear and sunlit so the map
	// shows terrain material, foliage shadows and ambient occlusion by default.
	best_score := f32(-1e9)
	best_seed := u64(0)
	for seed in u64(1) ..= u64(20000) {
		atmo.day_seed = seed
		weather := Core.weather_day_sample(atmo, climate)
		if weather.precip_type != .None || weather.storm_intensity > 0.05 do continue
		score := -weather.overcast * 2.0 - weather.ground_fog * 2.0 -
			weather.froxel_fog * 1.0 - weather.haze * 0.5
		if score > best_score {
			best_score = score
			best_seed = seed
			best = weather
		}
	}
	if best_seed == 0 {
		best_seed = 1
		atmo.day_seed = best_seed
		best = Core.weather_day_sample(atmo, climate)
	} else {
		atmo.day_seed = best_seed
	}
	return
}

// ---------------------------------------------------------------------------
// Map entities
// ---------------------------------------------------------------------------

add_terrain_and_spawn_nodes :: proc(
	doc: ^MapDB.Map_DB_Document,
	heights: []f32,
	spawn_pos: [3]f32,
) {
	identity_rot: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	terrain_res, terrain_index := MapDB.map_db_mutation_add(doc, Core.Map_DB_Entity_Desc {
		name          = "Terrain",
		has_transform = true,
		transform     = Core.Map_DB_Transform {
			position = {0, sample_height(heights, 0, 0), 0},
			rotation = identity_rot,
			scale    = {1, 1, 1},
		},
	})
	if terrain_res.error != .None || terrain_index != 0 {
		fmt.eprintfln("stress_map_gen: could not add Terrain node (%v)", terrain_res.error)
		os.exit(1)
	}

	spawn_res, spawn_index := MapDB.map_db_mutation_add(doc, Core.Map_DB_Entity_Desc {
		name          = "Player Spawn",
		has_transform = true,
		transform     = Core.Map_DB_Transform {
			position = spawn_pos,
			rotation = identity_rot,
			scale    = {1, 1, 1},
		},
	})
	if spawn_res.error != .None {
		fmt.eprintfln("stress_map_gen: could not add Player Spawn node (%v)", spawn_res.error)
		os.exit(1)
	}
	_ = MapDB.map_db_mutation_set_archetype(doc, spawn_index, "entity-spawn")
	fields := [?]Core.Component_Field_Value{
		{name = "target_archetype", value = Core.component_value_string("human-character")},
		{name = "spawn_count", value = Core.component_value_i32(0)},
		{name = "max_active", value = Core.component_value_i32(0)},
		{name = "spawn_frequency", value = Core.component_value_f32(2.0)},
		{name = "spawn_radius", value = Core.component_value_f32(10.0)},
		{name = "place_on_terrain", value = Core.component_value_bool(true)},
		{name = "allow_player_spawn", value = Core.component_value_bool(true)},
		{name = "spawn_on_start", value = Core.component_value_bool(false)},
		{name = "seed", value = Core.component_value_i32(0)},
		{name = "min_spacing", value = Core.component_value_f32(0.0)},
	}
	if res := MapDB.map_db_mutation_set_system_attachment(
		doc, spawn_index, Core.SPAWNER_SYSTEM_KEY, true, fields[:],
	); res.error != .None {
		fmt.eprintfln("stress_map_gen: could not add spawner system (%v)", res.error)
		os.exit(1)
	}
}


// ---------------------------------------------------------------------------
// PCG graphs
// ---------------------------------------------------------------------------

graph_add_node :: proc(graph: ^NG.Node_Graph, type_name: string, x, y: f32) -> NG.Graph_Node_ID {
	id := NG.Graph_Add_Typed_Node(graph, type_name, {x, y})
	if id.index == 0 {
		fmt.eprintfln("stress_map_gen: graph node type '%s' is not registered", type_name)
	}
	return id
}

graph_connect :: proc(graph: ^NG.Node_Graph, from: NG.Graph_Node_ID, from_port: string, to: NG.Graph_Node_ID, to_port: string) {
	if !Level.level_tool_pcg_graph_connect(graph, from, from_port, to, to_port) {
		fmt.eprintfln("stress_map_gen: could not connect %s -> %s", from_port, to_port)
	}
}

graph_parameter :: proc(graph: ^NG.Node_Graph, name: string, default, min_value, max_value: f32, description: string) {
	NG.Graph_Metadata_Set(graph, fmt.tprintf("parameter:%s", name), fmt.tprintf("%v", default))
	NG.Graph_Metadata_Set(graph, fmt.tprintf("parameter:%s.min", name), fmt.tprintf("%v", min_value))
	NG.Graph_Metadata_Set(graph, fmt.tprintf("parameter:%s.max", name), fmt.tprintf("%v", max_value))
	NG.Graph_Metadata_Set(graph, fmt.tprintf("parameter:%s.description", name), description)
}

build_forest_graph :: proc(path: string) -> bool {
	graph: NG.Node_Graph
	if !Level.level_tool_pcg_graph_new(&graph) do return false
	defer NG.Graph_Free_Storage(&graph)
	NG.Graph_Metadata_Set(&graph, "display_name", "Stress Forest Clusters")
	NG.Graph_Metadata_Set(&graph, "description", "Clusters of forest trees scattered over the splat Forest layer. Bind to one generator per species.")
	NG.Graph_Metadata_Set(&graph, "version", "1")
	graph_parameter(&graph, "Clusters", 120, 1, 4000, "Number of forest clusters to scatter inside the generator bounds")
	graph_parameter(&graph, "PointsPerCluster", 8, 1, 64, "Trees placed inside each cluster")
	graph_parameter(&graph, "ClusterRadius", 13, 1, 100, "Cluster radius in metres")

	asset_type := graph_add_node(&graph, "Asset Type", 0, 0)
	place := graph_add_node(&graph, "Place on Terrain", 300, 0)
	splat := graph_add_node(&graph, "Splat Filter", 600, 0)
	output := graph_add_node(&graph, "Commit Output", 900, 0)

	NG.Graph_Set_Config_Value(&graph, asset_type, "Variant Filter", NG.Graph_Value(""))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Pick Mode", NG.Graph_Value("Weighted"))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale X Min", NG.Graph_Value(f32(0.82)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale X Max", NG.Graph_Value(f32(1.22)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Y Min", NG.Graph_Value(f32(0.82)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Y Max", NG.Graph_Value(f32(1.22)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Z Min", NG.Graph_Value(f32(0.82)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Z Max", NG.Graph_Value(f32(1.22)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Uniform Scale", NG.Graph_Value(true))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Yaw Range", NG.Graph_Value(f32(360)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Align to Surface", NG.Graph_Value(true))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Max Tilt Degrees", NG.Graph_Value(f32(7)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Sink Offset", NG.Graph_Value(f32(0.25)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Density Scale", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Use Foliage Seed Semantics", NG.Graph_Value(true))

	NG.Graph_Set_Config_Value(&graph, place, "Method", NG.Graph_Value("Clusters"))
	NG.Graph_Set_Config_Value(&graph, place, "Clusters", NG.Graph_Value("$Clusters"))
	NG.Graph_Set_Config_Value(&graph, place, "Points Per Cluster", NG.Graph_Value("$PointsPerCluster"))
	NG.Graph_Set_Config_Value(&graph, place, "Cluster Radius", NG.Graph_Value("$ClusterRadius"))
	NG.Graph_Set_Config_Value(&graph, place, "Min Spacing", NG.Graph_Value(f32(2.5)))
	NG.Graph_Set_Config_Value(&graph, place, "Seed", NG.Graph_Value(i32(0)))
	NG.Graph_Set_Config_Value(&graph, place, "Max Slope Degrees", NG.Graph_Value(f32(32)))
	NG.Graph_Set_Config_Value(&graph, place, "Project To Terrain", NG.Graph_Value(true))

	NG.Graph_Set_Config_Value(&graph, splat, "Mode", NG.Graph_Value("Selected Layers"))
	NG.Graph_Set_Config_Value(&graph, splat, "Layers", NG.Graph_Value("Forest"))

	NG.Graph_Set_Config_Value(&graph, output, "Name Prefix", NG.Graph_Value("Forest"))
	NG.Graph_Set_Config_Value(&graph, output, "Max Entities", NG.Graph_Value(i32(0)))

	graph_connect(&graph, asset_type, "Asset Type", place, "Asset Type")
	graph_connect(&graph, place, "Placements", splat, "Points")
	graph_connect(&graph, splat, "Points", output, "Points")
	return Level.level_tool_pcg_graph_save(&graph, path)
}

build_undergrowth_graph :: proc(path: string) -> bool {
	graph: NG.Node_Graph
	if !Level.level_tool_pcg_graph_new(&graph) do return false
	defer NG.Graph_Free_Storage(&graph)
	NG.Graph_Metadata_Set(&graph, "display_name", "Stress Undergrowth Clusters")
	NG.Graph_Metadata_Set(&graph, "description", "Clusters of ground cover (grass, ferns, bushes) on the Forest/Meadow splat layers.")
	NG.Graph_Metadata_Set(&graph, "version", "1")
	graph_parameter(&graph, "Clusters", 60, 1, 4000, "Number of ground-cover clusters")
	graph_parameter(&graph, "PointsPerCluster", 12, 1, 256, "Plants placed inside each cluster")
	graph_parameter(&graph, "ClusterRadius", 5.5, 0.5, 100, "Cluster radius in metres")
	graph_parameter(&graph, "MinSpacing", 0.8, 0, 20, "Minimum spacing between plants in metres")

	asset_type := graph_add_node(&graph, "Asset Type", 0, 0)
	place := graph_add_node(&graph, "Place on Terrain", 300, 0)
	splat := graph_add_node(&graph, "Splat Filter", 600, 0)
	output := graph_add_node(&graph, "Commit Output", 900, 0)

	NG.Graph_Set_Config_Value(&graph, asset_type, "Variant Filter", NG.Graph_Value(""))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Pick Mode", NG.Graph_Value("Weighted"))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale X Min", NG.Graph_Value(f32(0.80)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale X Max", NG.Graph_Value(f32(1.28)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Y Min", NG.Graph_Value(f32(0.80)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Y Max", NG.Graph_Value(f32(1.28)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Z Min", NG.Graph_Value(f32(0.80)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Z Max", NG.Graph_Value(f32(1.28)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Uniform Scale", NG.Graph_Value(true))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Yaw Range", NG.Graph_Value(f32(360)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Align to Surface", NG.Graph_Value(true))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Max Tilt Degrees", NG.Graph_Value(f32(18)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Sink Offset", NG.Graph_Value(f32(0.03)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Density Scale", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Use Foliage Seed Semantics", NG.Graph_Value(true))

	NG.Graph_Set_Config_Value(&graph, place, "Method", NG.Graph_Value("Clusters"))
	NG.Graph_Set_Config_Value(&graph, place, "Clusters", NG.Graph_Value("$Clusters"))
	NG.Graph_Set_Config_Value(&graph, place, "Points Per Cluster", NG.Graph_Value("$PointsPerCluster"))
	NG.Graph_Set_Config_Value(&graph, place, "Cluster Radius", NG.Graph_Value("$ClusterRadius"))
	NG.Graph_Set_Config_Value(&graph, place, "Min Spacing", NG.Graph_Value("$MinSpacing"))
	NG.Graph_Set_Config_Value(&graph, place, "Seed", NG.Graph_Value(i32(0)))
	NG.Graph_Set_Config_Value(&graph, place, "Max Slope Degrees", NG.Graph_Value(f32(34)))
	NG.Graph_Set_Config_Value(&graph, place, "Project To Terrain", NG.Graph_Value(true))

	NG.Graph_Set_Config_Value(&graph, splat, "Mode", NG.Graph_Value("Selected Layers"))
	NG.Graph_Set_Config_Value(&graph, splat, "Layers", NG.Graph_Value("Forest,Meadow"))

	NG.Graph_Set_Config_Value(&graph, output, "Name Prefix", NG.Graph_Value("Ground Cover"))
	NG.Graph_Set_Config_Value(&graph, output, "Max Entities", NG.Graph_Value(i32(0)))

	graph_connect(&graph, asset_type, "Asset Type", place, "Asset Type")
	graph_connect(&graph, place, "Placements", splat, "Points")
	graph_connect(&graph, splat, "Points", output, "Points")
	return Level.level_tool_pcg_graph_save(&graph, path)
}

build_character_spawner_graph :: proc(path: string) -> bool {
	graph: NG.Node_Graph
	if !Level.level_tool_pcg_graph_new(&graph) do return false
	defer NG.Graph_Free_Storage(&graph)
	NG.Graph_Metadata_Set(&graph, "display_name", "Stress Character Spawners")
	NG.Graph_Metadata_Set(&graph, "description", "Scatters entity-spawn character spawners that spawn human-character entities with the shared first- and third-person cameras.")
	NG.Graph_Metadata_Set(&graph, "version", "1")
	graph_parameter(&graph, "Count", 24, 1, 2000, "Number of character spawners to scatter")
	graph_parameter(&graph, "Spacing", 18, 0, 500, "Minimum spacing between spawners in metres")

	asset_type := graph_add_node(&graph, "Asset Type", 0, 0)
	place := graph_add_node(&graph, "Place on Terrain", 300, 0)
	spawner := graph_add_node(&graph, "Entity Spawner", 600, 0)
	splat := graph_add_node(&graph, "Splat Filter", 900, 0)
	output := graph_add_node(&graph, "Commit Output", 1200, 0)

	NG.Graph_Set_Config_Value(&graph, asset_type, "Variant Filter", NG.Graph_Value(""))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Pick Mode", NG.Graph_Value("Weighted"))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale X Min", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale X Max", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Y Min", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Y Max", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Z Min", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Scale Z Max", NG.Graph_Value(f32(1)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Uniform Scale", NG.Graph_Value(true))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Yaw Range", NG.Graph_Value(f32(360)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Align to Surface", NG.Graph_Value(false))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Sink Offset", NG.Graph_Value(f32(0)))
	NG.Graph_Set_Config_Value(&graph, asset_type, "Density Scale", NG.Graph_Value(f32(1)))

	NG.Graph_Set_Config_Value(&graph, place, "Method", NG.Graph_Value("Scatter"))
	NG.Graph_Set_Config_Value(&graph, place, "Count", NG.Graph_Value("$Count"))
	NG.Graph_Set_Config_Value(&graph, place, "Min Spacing", NG.Graph_Value("$Spacing"))
	NG.Graph_Set_Config_Value(&graph, place, "Seed", NG.Graph_Value(i32(0)))
	NG.Graph_Set_Config_Value(&graph, place, "Max Slope Degrees", NG.Graph_Value(f32(22)))
	NG.Graph_Set_Config_Value(&graph, place, "Project To Terrain", NG.Graph_Value(true))

	NG.Graph_Set_Config_Value(&graph, spawner, "Archetype", NG.Graph_Value("entity-spawn"))

	NG.Graph_Set_Config_Value(&graph, splat, "Mode", NG.Graph_Value("Selected Layers"))
	NG.Graph_Set_Config_Value(&graph, splat, "Layers", NG.Graph_Value("Forest,Meadow"))

	NG.Graph_Set_Config_Value(&graph, output, "Name Prefix", NG.Graph_Value("Character Spawner"))
	NG.Graph_Set_Config_Value(&graph, output, "Max Entities", NG.Graph_Value(i32(0)))

	graph_connect(&graph, asset_type, "Asset Type", place, "Asset Type")
	graph_connect(&graph, place, "Placements", spawner, "Points")
	graph_connect(&graph, spawner, "Out", splat, "Points")
	graph_connect(&graph, splat, "Points", output, "Points")
	return Level.level_tool_pcg_graph_save(&graph, path)
}

// ---------------------------------------------------------------------------
// Generator table
// ---------------------------------------------------------------------------

Tree_Species :: struct {
	label: string,
	asset: string,
}

TREE_SPECIES := [?]Tree_Species {
	{"Oak", "foliage/models/oak.bvar"},
	{"Maple", "foliage/models/maple.bvar"},
	{"Pine", "foliage/models/pine.bvar"},
	{"Spruce", "foliage/models/spruce.bvar"},
	{"Birch", "foliage/models/birch.bvar"},
	{"Willow", "foliage/models/willow.bvar"},
}

world_bounds :: proc() -> mth.AABB {
	half := TERRAIN_SPAN * 0.5
	return mth.AABB{min = {-half, -20.0, -half}, max = {half, 130.0, half}}
}

local_bounds :: proc(half_extent: f32) -> mth.AABB {
	return mth.AABB{min = {-half_extent, -20.0, -half_extent}, max = {half_extent, 130.0, half_extent}}
}

add_generator :: proc(
	name, graph_source, asset: string,
	bounds: mth.AABB,
	seed: u64,
	params: []Level.LEVEL_PCG_PARAMETER_VALUE,
) {
	index := Level.level_tool_generator_add(name, graph_source, bounds, seed)
	if index < 0 {
		fmt.eprintfln("stress_map_gen: could not add generator %s", name)
		os.exit(1)
	}
	if asset_added := Level.level_tool_generator_add_asset(index, asset); asset_added < 0 {
		fmt.eprintfln("stress_map_gen: generator %s could not add asset %s", name, asset)
		os.exit(1)
	}
	for parameter in params {
		_ = Level.level_tool_generator_set_parameter(index, parameter.name, parameter.value)
	}
}

p :: proc(name: string, value: f32) -> Level.LEVEL_PCG_PARAMETER_VALUE {
	return Level.LEVEL_PCG_PARAMETER_VALUE{name = name, value = value}
}

create_generators :: proc() {
	// Local forest belt around the spawn clearing: dense mixed woodland.
	for species, i in TREE_SPECIES {
		add_generator(
			fmt.tprintf("%s Forest Near", species.label),
			FOREST_GRAPH_SOURCE, species.asset, local_bounds(LOCAL_FOREST_HALF_EXTENT),
			u64(101 + i),
			[]Level.LEVEL_PCG_PARAMETER_VALUE{
				p("Clusters", 46), p("PointsPerCluster", 7), p("ClusterRadius", 13),
			},
		)
	}
	// Wide-map groves across the whole 10 km terrain.
	for species, i in TREE_SPECIES {
		add_generator(
			fmt.tprintf("%s Groves World", species.label),
			FOREST_GRAPH_SOURCE, species.asset, world_bounds(),
			u64(201 + i),
			[]Level.LEVEL_PCG_PARAMETER_VALUE{
				p("Clusters", 300), p("PointsPerCluster", 8), p("ClusterRadius", 13),
			},
		)
	}
	// Local undergrowth around the spawn clearing / forest belt.
	add_generator(
		"Grass Near", UNDERGROWTH_GRAPH_SOURCE, "foliage/models/grass.bvar",
		local_bounds(64), 301,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{
			p("Clusters", 36), p("PointsPerCluster", 90), p("ClusterRadius", 5.5), p("MinSpacing", 0.55),
		},
	)
	add_generator(
		"Fern Near", UNDERGROWTH_GRAPH_SOURCE, "foliage/models/fern.bvar",
		local_bounds(120), 302,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{
			p("Clusters", 90), p("PointsPerCluster", 20), p("ClusterRadius", 5.0), p("MinSpacing", 0.8),
		},
	)
	add_generator(
		"Bush Near", UNDERGROWTH_GRAPH_SOURCE, "foliage/models/bush.bvar",
		local_bounds(150), 303,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{
			p("Clusters", 60), p("PointsPerCluster", 14), p("ClusterRadius", 7.0), p("MinSpacing", 1.5),
		},
	)
	// Wide-map undergrowth groves.
	add_generator(
		"Grass Groves World", UNDERGROWTH_GRAPH_SOURCE, "foliage/models/grass.bvar",
		world_bounds(), 401,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{
			p("Clusters", 220), p("PointsPerCluster", 12), p("ClusterRadius", 6.0), p("MinSpacing", 0.8),
		},
	)
	add_generator(
		"Fern Groves World", UNDERGROWTH_GRAPH_SOURCE, "foliage/models/fern.bvar",
		world_bounds(), 402,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{
			p("Clusters", 160), p("PointsPerCluster", 10), p("ClusterRadius", 5.5), p("MinSpacing", 0.9),
		},
	)
	add_generator(
		"Bush Groves World", UNDERGROWTH_GRAPH_SOURCE, "foliage/models/bush.bvar",
		world_bounds(), 403,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{
			p("Clusters", 130), p("PointsPerCluster", 8), p("ClusterRadius", 7.5), p("MinSpacing", 1.8),
		},
	)
	// Character spawners: a local population plus distant spawners. Each spawner
	// produces one human-character through the entity_spawner system.
	add_generator(
		"Character Spawners Near", CHARACTER_SPAWNER_GRAPH_SOURCE, "models/Mesh.bmodel",
		local_bounds(260), 501,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{p("Count", 24), p("Spacing", 18)},
	)
	add_generator(
		"Character Spawners World", CHARACTER_SPAWNER_GRAPH_SOURCE, "models/Mesh.bmodel",
		world_bounds(), 502,
		[]Level.LEVEL_PCG_PARAMETER_VALUE{p("Count", 62), p("Spacing", 55)},
	)
}

// ---------------------------------------------------------------------------
// Commit hooks backed by the offline MapDB document
// ---------------------------------------------------------------------------

Tool_Hook_State :: struct {
	doc: ^MapDB.Map_DB_Document,
}

tool_result :: proc(res: MapDB.Map_DB_Service_Result) -> Core.Map_DB_Service_Result {
	return Core.Map_DB_Service_Result {
		error   = Core.Map_DB_Service_Error(res.error),
		message = res.message,
	}
}

tool_hook_spawn :: proc(user: rawptr, desc: Core.Map_DB_Entity_Desc) -> (Core.Map_DB_Service_Result, u32) {
	st := cast(^Tool_Hook_State)user
	res, index := MapDB.map_db_mutation_add(st.doc, desc)
	return tool_result(res), index
}

tool_hook_spawn_at :: proc(user: rawptr, entity_index: u32, desc: Core.Map_DB_Entity_Desc) -> Core.Map_DB_Service_Result {
	st := cast(^Tool_Hook_State)user
	return tool_result(MapDB.map_db_mutation_add_at(st.doc, entity_index, desc))
}

tool_hook_remove :: proc(user: rawptr, entity_index: u32) -> Core.Map_DB_Service_Result {
	st := cast(^Tool_Hook_State)user
	return tool_result(MapDB.map_db_mutation_remove(st.doc, entity_index))
}

tool_hook_get :: proc(user: rawptr, entity_index: u32, out: ^Core.Map_DB_Entity_Info) -> Core.Map_DB_Service_Result {
	st := cast(^Tool_Hook_State)user
	return tool_result(MapDB.map_db_mutation_get(st.doc, entity_index, out))
}

tool_hook_set_transform :: proc(user: rawptr, entity_index: u32, transform: Core.Map_DB_Transform) -> Core.Map_DB_Service_Result {
	st := cast(^Tool_Hook_State)user
	return tool_result(MapDB.map_db_mutation_set_transform(st.doc, entity_index, transform))
}

tool_hook_set_archetype :: proc(user: rawptr, entity_index: u32, archetype: string) -> Core.Map_DB_Service_Result {
	st := cast(^Tool_Hook_State)user
	res := MapDB.map_db_mutation_set_archetype(st.doc, entity_index, archetype)
	if res.error != .None do return tool_result(res)
	tool_apply_archetype_defaults(st.doc, entity_index, archetype)
	if strings.equal_fold(archetype, "entity-spawn") {
		tool_configure_character_spawner(st.doc, entity_index)
	}
	return tool_result(res)
}

// tool_configure_character_spawner turns a committed PCG spawner point into a
// runtime character spawner for the same human-character archetype the demo
// uses for the player (both first- and third-person cameras). The PCG generator
// binds a model asset so points can carry a render model; spawners are invisible
// placement nodes, so drop that binding and drive one human-character per point.
tool_configure_character_spawner :: proc(doc: ^MapDB.Map_DB_Document, entity_index: u32) {
	if doc == nil do return
	_ = MapDB.map_db_mutation_remove_component(doc, entity_index, "render_model", "")
	for &entity in doc.entities {
		if entity.entity_index != entity_index do continue
		entity.kind = .Node
		entity.asset_id = 0
		entity.asset_source = ""
		break
	}
	fields := []Core.Component_Field_Value{
		{name = "target_archetype", value = Core.component_value_string("human-character")},
		{name = "spawn_count", value = Core.component_value_i32(1)},
		{name = "max_active", value = Core.component_value_i32(1)},
		{name = "spawn_frequency", value = Core.component_value_f32(2.0)},
		{name = "spawn_radius", value = Core.component_value_f32(4.0)},
		{name = "place_on_terrain", value = Core.component_value_bool(true)},
		{name = "allow_player_spawn", value = Core.component_value_bool(false)},
		{name = "spawn_on_start", value = Core.component_value_bool(true)},
		{name = "seed", value = Core.component_value_i32(i32(entity_index))},
		{name = "min_spacing", value = Core.component_value_f32(0)},
	}
	_ = MapDB.map_db_mutation_set_system_attachment(
		doc, entity_index, Core.SPAWNER_SYSTEM_KEY, true, fields,
	)
}

// tool_apply_archetype_defaults mirrors the editor commit hook: the point owns
// the placement transform and the generator asset supplies the model, so the
// archetype's transform/render model source are not copied; its gameplay
// components, render flags and system attachments are.
tool_apply_archetype_defaults :: proc(doc: ^MapDB.Map_DB_Document, entity_index: u32, archetype_key: string) {
	if doc == nil || len(archetype_key) == 0 do return
	desc := CoreSchema.archetype_find(&TOOL_SCHEMAS.archetypes, archetype_key)
	if desc == nil do return

	slot := -1
	for &entity, i in doc.entities {
		if entity.entity_index == entity_index {
			slot = i
			break
		}
	}
	if slot < 0 do return
	entity := &doc.entities[slot]

	for component in desc.components {
		if component.type_key == "transform" || component.type_key == "light" do continue
		if component.type_key == "render_model" {
			for field in component.fields {
				if field.name != "flags" do continue
				flags := [1]Core.Component_Field_Value{field}
				_ = MapDB.map_db_mutation_set_component(doc, entity_index, "render_model", "", flags[:])
			}
			continue
		}
		found := false
		for existing in entity.components {
			if strings.equal_fold(existing.type_key, component.type_key) &&
			   strings.equal_fold(existing.name, component.name) {
				found = true
				break
			}
		}
		if found do continue
		_ = MapDB.map_db_mutation_add_component(
			doc, entity_index, component.type_key, component.name, component.fields,
		)
	}
	for system in desc.systems {
		found := false
		for existing in entity.systems {
			if strings.equal_fold(existing.type_key, system.type_key) {
				found = true
				break
			}
		}
		if found do continue
		_ = MapDB.map_db_mutation_set_system_attachment(
			doc, entity_index, system.type_key, system.enabled, system.config,
		)
	}
}
