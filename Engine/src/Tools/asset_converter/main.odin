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
import "core:path/filepath"
import "core:strconv"
import "core:strings"

import Core "../../Core"
import ProjectIO "../../Core/Project_IO"
import cook "../asset_cook"

// ============================================================================
// Main
// ============================================================================

main :: proc() {
	context.logger = log.create_console_logger()

	// `--self-test-meshopt` proves the vendored attribute simplifier before a
	// cook trusts it; see meshopt_selftest.odin. It runs standalone.
	if len(os.args) > 1 && os.args[1] == "--self-test-meshopt" {
		os.exit(run_meshopt_selftest() ? 0 : 1)
	}

	source, output, project_path, merge, merge_by_material, split_cells, lod_count, ok := parse_cli_args(os.args[1:])
	if !ok {
		fmt.eprintln("usage: asset_converter <source.gltf|.glb> <output.bmesh> [--project <project.toml>] [--merge-meshes] [--merge-by-material] [--no-cell-split] [--lod-count <n>] [--self-test-meshopt]")
		os.exit(2)
	}
	run_cli(source, output, project_path, merge, merge_by_material, split_cells, lod_count)
}

// parse_cli_args parses the positional source/output pair, an optional
// `--project <project.toml>`, `--merge-meshes`, `--merge-by-material`, an
// optional `--no-cell-split` (default: split a merged cook into per-cell
// BMODEL_Model entries), and an optional `--lod-count n` that overrides the
// project's baked LOD chain (the editor's Regenerate LODs).
parse_cli_args :: proc(
	args: []string,
) -> (
	source, output, project: string,
	merge, merge_by_material, split_cells: bool,
	lod_count: u32,
	ok: bool,
) {
	positional: [dynamic]string
	defer delete(positional)

	split_cells = true
	i := 0
	for i < len(args) {
		switch args[i] {
		case "--project":
			if i + 1 >= len(args) do return "", "", "", false, false, false, 0, false
			project = args[i + 1]
			i += 2
			continue
		case "--merge-meshes":
			merge = true
			i += 1
			continue
		case "--merge-by-material":
			// Grouping only applies to the merged model, so it implies the merge.
			merge = true
			merge_by_material = true
			i += 1
			continue
		case "--no-cell-split":
			split_cells = false
			i += 1
			continue
		case "--lod-count":
			if i + 1 >= len(args) do return "", "", "", false, false, false, 0, false
			if parsed, parse_ok := strconv.parse_u64(args[i + 1]); parse_ok {
				lod_count = u32(min(parsed, u64(Core.LOD_TARGET_ERROR_COUNT)))
			}
			i += 2
			continue
		}
		append(&positional, args[i])
		i += 1
	}

	if len(positional) < 2 do return "", "", "", false, false, false, 0, false
	return positional[0], positional[1], project, merge, merge_by_material, split_cells, lod_count, true
}

// import_source_for_manifest returns the scene path stored in each .bmodel.
// It prefers a path relative to the project root (the parent of config/) so a
// moved project still resolves its reimport source; otherwise it keeps the
// absolute path. The caller owns the result.
import_source_for_manifest :: proc(source, project_path: string) -> string {
	if len(source) == 0 do return ""
	abs_source, src_err := filepath.abs(source, context.allocator)
	if src_err != nil do return strings.clone(source, context.allocator)

	if len(project_path) > 0 {
		if abs_project, proj_err := filepath.abs(project_path, context.allocator); proj_err == nil {
			defer delete(abs_project, context.allocator)
			project_root := filepath.dir(filepath.dir(abs_project))
			if rel, rel_err := filepath.rel(project_root, abs_source, context.allocator); rel_err == nil {
				if !filepath.is_abs(rel) && rel != "." && !strings.has_prefix(rel, "..") {
					delete(abs_source, context.allocator)
					return rel
				}
				delete(rel, context.allocator)
			}
		}
	}
	return abs_source
}

// MESHOPT_STALE_MARKER mirrors Project/rbs/asset_converter_build.odin. The
// build writes it next to this executable when the static lib cannot be
// refreshed from the vendored C++ source; while it exists the attribute
// simplifier is not trusted and the cook stays on position-only LODs.
MESHOPT_STALE_MARKER :: "meshopt_stale"

// meshopt_lib_is_stale reports whether the meshoptimizer.lib behind this
// executable was NOT rebuilt successfully. A missing executable directory is
// treated as stale so an unproven lib never reaches the attribute simplifier.
@(private)
meshopt_lib_is_stale :: proc() -> bool {
	exe_dir, dir_err := os.get_executable_directory(context.allocator)
	if dir_err != nil do return true
	defer delete(exe_dir)
	marker, join_err := filepath.join({exe_dir, MESHOPT_STALE_MARKER}, context.allocator)
	if join_err != nil do return true
	defer delete(marker)
	return os.exists(marker)
}

// run_cli performs a single glTF -> .bmesh conversion with the loaded
// project settings and prints a one-line summary to stdout.
run_cli :: proc(
	source, output, project_path: string,
	merge, merge_by_material, split_cells: bool,
	lod_count: u32,
) {
	if len(project_path) > 0 {
		if !ProjectIO.load_project_settings(project_path) {
			fmt.eprintfln("asset_converter: could not load %s; using the built-in defaults", project_path)
			ProjectIO.inject_default_project_settings()
		}
	} else {
		fmt.eprintln("asset_converter: no --project path given; using the built-in defaults")
		ProjectIO.inject_default_project_settings()
	}

	ap := Core.asset_pipeline_settings_get()
	if lod_count > 0 do ap.lod_count = lod_count

	// Attribute-aware LODs require a meshoptimizer.lib that was rebuilt from the
	// vendored source. The build profile removes MESHOPT_STALE_MARKER on a
	// successful rebuild and writes it when it cannot (for example, no MSVC),
	// so a stale lib falls back to the position-only simplifier + clustering
	// path instead of calling the attribute simplifier.
	if ap.mesh_simplify_attributes && meshopt_lib_is_stale() {
		fmt.println("asset_converter: meshoptimizer.lib could not be rebuilt from source; using position-only LODs")
		ap.mesh_simplify_attributes = false
	}

	import_source := import_source_for_manifest(source, project_path)
	defer delete(import_source, context.allocator)

	settings := Conversion_Settings {
		source_path = source,
		output_path = output,
		opt  = cook.options_from_settings(ap),
		lods = cook.lod_config_from_settings(ap),
		emit_skin = ap.emit_skinning,
		merge_meshes = merge,
		merge_by_material = merge_by_material,
		split_cells = split_cells,
		import_source = import_source,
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
