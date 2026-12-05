// Engine/src/Tools/asset_converter/main.odin
//
// Entry point for the Bifrost Asset Converter.
//
// Headless glTF -> .bmesh conversion. The editor's import cook launches
// this tool; it also runs standalone for scripted asset import / CI.
//
// Usage:
//
//     asset_converter <source.gltf|.glb> <output.bmesh> [--project <project.toml>]
//
// Build:
//
//     odin build Engine\\src\\Tools\\asset_converter\\ -out:Project\\bin\\Tools\\asset_converter.exe
//
// The asset_converter shares Engine/src/Core for project settings
// (no engine runtime, no DAG, no render modules).

package asset_converter

import "core:fmt"
import "core:log"
import "core:os"

import Core "../../Core"

// build_mesh_opt_options maps the asset pipeline settings onto the
// optimizer's option struct. Every flag comes from exactly one key.
build_mesh_opt_options :: proc(s: ^Core.Asset_Pipeline_Settings) -> Mesh_Opt_Options {
	return Mesh_Opt_Options {
		vertex_cache_reordering   = s.mesh_vertex_cache_reordering,
		vertex_fetch_optimization = s.mesh_vertex_fetch_optimization,
		overdraw_reordering       = s.mesh_overdraw_reordering,
		overdraw_threshold        = s.mesh_overdraw_threshold,
		simplify_attributes       = s.mesh_simplify_attributes,
		weight_normal             = s.mesh_weight_normal,
		weight_uv                 = s.mesh_weight_uv,
		weight_tangent            = s.mesh_weight_tangent,
		lock_border               = s.mesh_lock_border,
		generate_tangents         = s.mesh_generate_tangents,
		triangle_stripification   = s.mesh_triangle_stripification,
	}
}

// build_lod_config maps the asset pipeline settings onto the LOD chain
// configuration. The ratios are computed by Core so the CLI and the
// converter cannot disagree.
build_lod_config :: proc(s: ^Core.Asset_Pipeline_Settings) -> LOD_Config {
	cfg: LOD_Config
	cfg.count = s.lod_count
	cfg.ratio_mode = s.lod_ratio_mode
	cfg.simplification = s.lod_simplification
	for level in 0 ..< Core.LOD_TARGET_ERROR_COUNT {
		cfg.target_errors[level] = Core.lod_target_error(s, level)
	}
	return cfg
}

// ============================================================================
// Main
// ============================================================================

main :: proc() {
	context.logger = log.create_console_logger()

	source, output, project_path, merge, ok := parse_cli_args(os.args[1:])
	if !ok {
		fmt.eprintln("usage: asset_converter <source.gltf|.glb> <output.bmesh> [--project <project.toml>] [--merge-meshes]")
		os.exit(2)
	}
	run_cli(source, output, project_path, merge)
}

// parse_cli_args parses the positional source/output pair and an optional
// `--project <project.toml>`.
parse_cli_args :: proc(args: []string) -> (source, output, project: string, merge: bool, ok: bool) {
	positional: [dynamic]string
	defer delete(positional)

	i := 0
	for i < len(args) {
		switch args[i] {
		case "--project":
			if i + 1 >= len(args) do return "", "", "", false, false
			project = args[i + 1]
			i += 2
			continue
		case "--merge-meshes":
			merge = true
			i += 1
			continue
		}
		append(&positional, args[i])
		i += 1
	}

	if len(positional) < 2 do return "", "", "", false, false
	return positional[0], positional[1], project, merge, true
}

// run_cli performs a single glTF -> .bmesh conversion with the loaded
// project settings and prints a one-line summary to stdout.
run_cli :: proc(source, output, project_path: string, merge: bool) {
	if len(project_path) > 0 {
		if !Core.load_project_settings(project_path) {
			fmt.eprintfln("asset_converter: could not load %s; using the built-in defaults", project_path)
			Core.inject_default_project_settings()
		}
	} else {
		fmt.eprintln("asset_converter: no --project path given; using the built-in defaults")
		Core.inject_default_project_settings()
	}

	ap := Core.asset_pipeline_settings_get()

	settings := Conversion_Settings {
		source_path = source,
		output_path = output,
		opt  = build_mesh_opt_options(ap),
		lods = build_lod_config(ap),
		emit_skin = ap.emit_skinning,
		merge_meshes = merge,
	}

	res := convert_asset(settings)
	if res.ok {
		fmt.printfln("OK %s -> %s (%d verts, %d tris)",
			source, res.output_path,
			res.stats.vertex_count, res.stats.triangle_count)
		fmt.printfln("  acmr=%.3f atvr=%.3f overfetch=%.3f lods=%d material=%q",
			res.stats.acmr, res.stats.atvr, res.stats.overfetch,
			res.lod_count, res.material_name)
	} else {
		fmt.eprintf("FAILED %s: %s\n", source, res.message)
		os.exit(1)
	}
}
