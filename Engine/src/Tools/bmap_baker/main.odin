// Engine/src/Tools/bmap_baker/main.odin
//
// Offline .bmap baking tool: consumes a GLTF / GLB source and
// produces a versioned .bmap for BF_MapDB to stream at runtime.
//
// Usage:
//   bmap_baker <gltf_path> <bmap_path> [--name=<map_name>] [--project <project.toml>]
//
// chunk_size + cell_size come from the project's Project_Settings
// (Project/config/project.toml -> [spatial_settings]). The tool does NOT
// call Engine.init; it loads the project configuration through
// Core.load_project_settings and calls into BF_MapDB through the public
// package proc `mapdb_bake_gltf_to_file`.
//
// The tool never parses TOML itself: Core owns the schema, the parser and
// the serializer, and the project configuration path is passed explicitly
// so every tool resolves the same settings.
//
// Built by `./rune build BMAP_BAKER` and run by
// `./rune run BMAP_BAKER` (or directly).

package main

import "core:fmt"
import "core:os"
import "core:path/filepath"

import Core "../../Core"
import MapDB "../../Modules/BF_MapDB"

// ---------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------

Baker_CLI :: struct {
	gltf_path: string,
	bmap_path: string,
	map_name:  string,
	// project_toml is the explicit path to the project configuration.
	// Empty means "use the compile-time defaults" (the tool warns).
	project_toml: string,
}

parse_cli :: proc(args: []string) -> (Baker_CLI, bool) {
	cli: Baker_CLI
	positional: [dynamic]string
	defer delete(positional)

	i := 0
	for i < len(args) {
		arg := args[i]
		if arg == "--project" {
			if i + 1 >= len(args) {
				fmt.eprintln("bmap_baker: --project needs a path")
				return cli, false
			}
			cli.project_toml = args[i + 1]
			i += 2
			continue
		}
		if arg == "--name" {
			if i + 1 >= len(args) {
				fmt.eprintln("bmap_baker: --name needs a value")
				return cli, false
			}
			cli.map_name = args[i + 1]
			i += 2
			continue
		}
		if len(arg) > 7 && arg[:7] == "--name=" {
			cli.map_name = arg[7:]
			i += 1
			continue
		}
		append(&positional, arg)
		i += 1
	}

	if len(positional) < 2 {
		fmt.eprintln("usage: bmap_baker <gltf_path> <bmap_path> [--name=<map_name>] [--project <project.toml>]")
		return cli, false
	}
	cli.gltf_path = positional[0]
	cli.bmap_path = positional[1]
	return cli, true
}

// ---------------------------------------------------------------------------
// Project settings
// ---------------------------------------------------------------------------

// load_project_settings loads the project configuration through Core.
// The path is explicit; the tool never scans the working directory.
load_project_settings :: proc(project_toml: string) -> bool {
	if len(project_toml) == 0 {
		fmt.eprintln("warn: no --project path given; using default spatial settings")
		Core.inject_default_project_settings()
		return false
	}
	if !Core.load_project_settings(project_toml) {
		fmt.eprintfln("warn: could not load %s; using default spatial settings", project_toml)
		Core.inject_default_project_settings()
		return false
	}
	return true
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

main :: proc() {
	cli, ok := parse_cli(os.args[1:])
	if !ok {
		os.exit(2)
	}

	loaded := load_project_settings(cli.project_toml)

	ps := Core.project_settings_get()
	spatial := ps.spatial_settings
	chunk_world := Core.spatial_chunk_edge(spatial.chunk_size, spatial.cell_size)

	fmt.println("=================================================")
	fmt.println(" BIFROST BMAP BAKER")
	fmt.println("=================================================")
	fmt.printfln("  gltf      : %s", cli.gltf_path)
	fmt.printfln("  out       : %s", cli.bmap_path)
	fmt.printfln("  name      : %s", cli.map_name)
	fmt.printfln("  project.toml: %s", cli.project_toml if len(cli.project_toml) > 0 else "<none>")
	fmt.printfln("  chunk_size: %d cells * %.2f m = %.2f m",
		spatial.chunk_size, spatial.cell_size, chunk_world)
	fmt.println("=================================================")

	// Initialise Core's project settings so BF_MapDB's
	// project_chunk_size_get() pulls the right values. The baker
	// is a static-link consumer; Engine.init is never called.
	if ps != nil {
		// The baker never runs Engine.init, so BF_MapDB's cached settings
		// pointer must be injected explicitly.
		MapDB.mapdb_set_project_settings(ps)
	}
	_ = loaded

	if dir := filepath.dir(cli.bmap_path); len(dir) > 0 && dir != "." && dir != ".." {
		if mk_err := os.make_directory_all(dir); mk_err != nil {
			fmt.eprintf("error: could not create %s: %v\n", dir, mk_err)
			os.exit(3)
		}
	}

	res := MapDB.mapdb_bake_gltf_to_file(cli.gltf_path, cli.bmap_path, cli.map_name)
	if res.error != .None {
		fmt.eprintf("error: bake failed: %v (%s)\n", res.error, res.message)
		os.exit(1)
	}

	fmt.println("[ok] baked .bmap")
}
