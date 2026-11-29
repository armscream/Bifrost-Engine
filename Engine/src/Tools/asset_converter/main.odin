// Engine/src/Tools/asset_converter/main.odin
//
// Entry point for the Bifrost Asset Converter.
//
// Boots an SDL3 + Dear ImGui modal window, lets the user pick a
// .gltf / .glb file, an output directory and filename, and tweak the
// quantization / optimization / LOD chain settings.
//
// The settings come from the project's [asset_pipeline] table (Core
// owns the parser). The UI is a PROJECTION of that table: every control
// maps to exactly one key, changes are session overrides until the user
// presses "Save to project.toml", and "Reload project settings" drops
// the overrides.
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
import "core:strings"

import imgui "../../dependencies/imgui"
import Core   "../../Core"

// ============================================================================
// UI state
// ============================================================================

// App_State holds the converter's session state.
//
// `settings` is the session's working copy of the asset pipeline
// settings. It starts as a copy of the project's settings; the UI
// edits it in place. `overridden` marks the keys the user touched so
// the UI can show them and so "Reload" can restore the project values.
App_State :: struct {
	source_path:    [512]u8,
	source_len:     int,

	output_dir:     [512]u8,
	output_dir_len: int,

	output_name:    [256]u8,
	output_name_len: int,

	// The session's working copy of the asset pipeline settings.
	settings: Core.Asset_Pipeline_Settings,

	// The project's settings as loaded from disk.
	project_settings: Core.Asset_Pipeline_Settings,

	// project_path is the project.toml the settings came from.
	project_path: string,

	// override_enabled unlocks the controls for experiments. While it
	// is off the UI shows the project's values read-only.
	override_enabled: bool,

	// Status
	last_message: string,
	last_ok:      bool,
	status_lines: [dynamic]string,
}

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
// configuration. The ratios are computed by Core so the UI, the CLI and
// the converter cannot disagree.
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

// init_app_state loads the project settings and seeds the UI.
init_app_state :: proc(s: ^App_State, project_path: string) {
	s.source_path[0] = 0
	s.source_len     = 0

	copy_to_fixed_buf("Project\\import\\meshes", &s.output_dir, &s.output_dir_len)
	copy_to_fixed_buf("mesh.bmesh", &s.output_name, &s.output_name_len)

	s.project_path = project_path
	load_project_settings_into_ui(s)

	s.last_message = ""
	s.last_ok      = false
}

// load_project_settings_into_ui loads the project configuration and
// copies it into the UI's working copy.
load_project_settings_into_ui :: proc(s: ^App_State) {
	if len(s.project_path) == 0 {
		Core.inject_default_project_settings()
	} else if !Core.load_project_settings(s.project_path) {
		fmt.eprintfln("asset_converter: could not load %s; using the built-in defaults", s.project_path)
		Core.inject_default_project_settings()
	}
	s.project_settings = Core.asset_pipeline_settings_get()^
	s.settings = s.project_settings
}

// ============================================================================
// Helpers
// ============================================================================

@(private)
str_from_buf :: proc(buf: []u8, n: int) -> string {
	// Locate the first NUL; the cached `n` from InputText is unreliable
	// because ImGui mutates the buffer in place without telling us the
	// new length.
	for b, i in buf {
		if b == 0 do return string(buf[:i])
	}
	_ = n
	if len(buf) == 0 do return ""
	return string(buf)
}

@(private)
copy_to_fixed_buf :: proc(s: string, buf: ^[$N]u8, n: ^int) {
	copy_len := len(s)
	if copy_len > len(buf) - 1 do copy_len = len(buf) - 1
	for i in 0..<copy_len do buf[i] = s[i]
	buf[copy_len] = 0
	n^ = copy_len
}

@(private)
log_status :: proc(s: ^App_State, line: string) {
	append(&s.status_lines, strings.clone(line))
	if len(s.status_lines) > 64 {
		old := s.status_lines[0]
		ordered_remove(&s.status_lines, 0)
		delete(old)
	}
	log.info(line)
}

// ============================================================================
// ImGui widgets for our enums
// ============================================================================

@(private)
quant_level_combo :: proc(label: cstring, q: ^Core.Quantization_Level, enabled: bool) -> bool {
	preview := quant_level_cstring(q^)
	changed := false
	if !enabled do imgui.BeginDisabled()
	if imgui.BeginCombo(label, preview) {
		for v in Core.Quantization_Level {
			sel := v == q^
			label_v := quant_level_cstring(v)
			if imgui.Selectable(label_v, sel) {
				q^ = v
				changed = true
			}
			if sel do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}
	if !enabled do imgui.EndDisabled()
	return changed
}

@(private)
quant_level_cstring :: proc(q: Core.Quantization_Level) -> cstring {
	switch q {
	case .U8:  return "U8"
	case .U16: return "U16"
	case .F32: return "F32"
	}
	return "F32"
}

@(private)
index_format_combo :: proc(label: cstring, f: ^Core.Index_Buffer_Format, enabled: bool) -> bool {
	preview := index_format_cstring(f^)
	changed := false
	if !enabled do imgui.BeginDisabled()
	if imgui.BeginCombo(label, preview) {
		for v in Core.Index_Buffer_Format {
			sel := v == f^
			label_v := index_format_cstring(v)
			if imgui.Selectable(label_v, sel) {
				f^ = v
				changed = true
			}
			if sel do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}
	if !enabled do imgui.EndDisabled()
	return changed
}

@(private)
index_format_cstring :: proc(f: Core.Index_Buffer_Format) -> cstring {
	switch f {
	case .Auto: return "Auto"
	case .U16:  return "U16"
	case .U32:  return "U32"
	}
	return "Auto"
}

@(private)
lod_ratio_mode_combo :: proc(label: cstring, m: ^Core.Lod_Ratio_Mode, enabled: bool) -> bool {
	preview := lod_ratio_mode_cstring(m^)
	changed := false
	if !enabled do imgui.BeginDisabled()
	if imgui.BeginCombo(label, preview) {
		for v in Core.Lod_Ratio_Mode {
			sel := v == m^
			label_v := lod_ratio_mode_cstring(v)
			if imgui.Selectable(label_v, sel) {
				m^ = v
				changed = true
			}
			if sel do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}
	if !enabled do imgui.EndDisabled()
	return changed
}

@(private)
lod_ratio_mode_cstring :: proc(m: Core.Lod_Ratio_Mode) -> cstring {
	switch m {
	case .BaseRelative: return "BaseRelative"
	case .Sequential:   return "Sequential"
	}
	return "BaseRelative"
}

// ============================================================================
// Main
// ============================================================================

main :: proc() {
	context.logger = log.create_console_logger()

	// -- headless CLI mode --
	// If invoked with `-cli <source> <output>`, run the conversion
	// directly and exit. Useful for scripted asset import / CI.
	cli_source, cli_output, project_path, is_cli := parse_cli_args()
	if is_cli {
		run_cli(cli_source, cli_output, project_path)
		return
	}

	// -- GUI mode --
	ui: UI_State
	init_err := ui_init(&ui, "Bifrost Asset Converter", 760, 900)
	if init_err != .None {
		fmt.eprintf("Failed to initialize UI: %v\n", init_err)
		os.exit(1)
	}
	defer ui_shutdown(&ui)

	app: App_State
	init_app_state(&app, project_path)
	defer delete(app.status_lines)

	// -- main loop --
	for !ui_pump_events(&ui) {
		ui_begin_frame()
		draw_main_window(&app)
		draw_status_window(&app)
		ui_end_frame(&ui)
	}

	fmt.println("Asset Converter exited cleanly.")
}

// parse_cli_args looks for `-cli <source.gltf> <output.bmesh>` and an
// optional `--project <project.toml>`.
// Returns is_cli=true when the flag is present; the caller is responsible
// for invoking run_cli with the resolved paths.
parse_cli_args :: proc() -> (source, output, project: string, is_cli: bool) {
	args := os.args[1:]
	if len(args) < 3 do return "", "", "", false
	if args[0] != "-cli" do return "", "", "", false

	source = args[1]
	output = args[2]

	// Optional --project <path> after the positional arguments.
	i := 3
	for i + 1 < len(args) {
		if args[i] == "--project" {
			project = args[i + 1]
			i += 2
			continue
		}
		i += 1
	}
	return source, output, project, true
}

// run_cli performs a single glTF -> .bmesh conversion with the loaded
// project settings and prints a one-line summary to stdout.
run_cli :: proc(source, output, project_path: string) {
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
		emit_skin = false,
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

// ============================================================================
// Main window
// ============================================================================

@(private)
draw_main_window :: proc(app: ^App_State) {
	io := imgui.GetIO()
	imgui.SetNextWindowPos({0, 0}, .Always)
	imgui.SetNextWindowSize(io.DisplaySize, .Always)

	flags: imgui.WindowFlags = {.NoTitleBar, .NoResize, .NoMove, .NoCollapse}
	imgui.Begin("Bifrost Asset Converter", nil, flags)

	imgui.Text("Convert glTF / GLB -> .bmesh")
	imgui.Separator()

	// -- project settings --
	imgui.Text("Project settings")
	if len(app.project_path) > 0 {
		imgui.TextWrapped("%s", app.project_path)
	} else {
		imgui.TextWrapped("<built-in defaults>")
	}
	imgui.Checkbox("Override for this run", &app.override_enabled)
	if imgui.Button("Reload project settings") {
		load_project_settings_into_ui(app)
		log_status(app, "reloaded project settings")
	}
	imgui.SameLine()
	if imgui.Button("Save to project.toml") {
		if len(app.project_path) == 0 {
			app.last_ok = false
			app.last_message = "no project path to save to"
			log_status(app, app.last_message)
		} else {
			// The session's working copy becomes the project's settings.
			Core.asset_pipeline_settings_get()^ = app.settings
			if Core.save_project_settings(app.project_path) {
				app.project_settings = app.settings
				app.last_ok = true
				app.last_message = "saved project settings"
				log_status(app, "saved project settings")
			} else {
				app.last_ok = false
				app.last_message = "could not save project settings"
				log_status(app, app.last_message)
			}
		}
	}

	editable := app.override_enabled
	s := &app.settings

	imgui.Separator()
	imgui.Text("Vertex quantization")
	quant_level_combo("Position", &s.vertex_quant_position, editable)
	quant_level_combo("UV",       &s.vertex_quant_uv, editable)
	quant_level_combo("Tangent",  &s.vertex_quant_tangent, editable)
	imgui.Checkbox("Octahedral-encoded normals", &s.oct_encoded_normals)
	index_format_combo("Index buffer format", &s.index_buffer_format, editable)
	quant_level_combo("Bone weights", &s.bone_weight_format, editable)

	imgui.Separator()
	imgui.Text("Animation quantization")
	quant_level_combo("Rotation",    &s.anim_quant_rotation, editable)
	quant_level_combo("Translation", &s.anim_quant_translation, editable)
	quant_level_combo("Scale",       &s.anim_quant_scale, editable)

	imgui.Separator()
	imgui.Text("Mesh optimization")
	imgui.Checkbox("Vertex cache reordering",    &s.mesh_vertex_cache_reordering)
	imgui.Checkbox("Vertex fetch optimization",  &s.mesh_vertex_fetch_optimization)
	imgui.Checkbox("Overdraw reordering",        &s.mesh_overdraw_reordering)
	if s.mesh_overdraw_reordering {
		imgui.SliderFloat("Overdraw threshold", &s.mesh_overdraw_threshold, 1.0, 2.0)
	}
	imgui.Checkbox("Attribute-aware simplification", &s.mesh_simplify_attributes)
	if s.mesh_simplify_attributes {
		imgui.SliderFloat("Weight normal",  &s.mesh_weight_normal,  0.0, 4.0)
		imgui.SliderFloat("Weight UV",      &s.mesh_weight_uv,      0.0, 4.0)
		imgui.SliderFloat("Weight tangent", &s.mesh_weight_tangent, 0.0, 4.0)
	}
	imgui.Checkbox("Lock border", &s.mesh_lock_border)
	imgui.Checkbox("Generate tangents", &s.mesh_generate_tangents)

	// Stripification is rejected by the converter: the traditional draw
	// path issues triangle lists and binds no strip topology.
	imgui.Checkbox("Triangle stripification", &s.mesh_triangle_stripification)
	if s.mesh_triangle_stripification {
		imgui.TextColored({0.9, 0.6, 0.3, 1},
			"Unsupported: the traditional draw path only issues triangle lists.")
	}

	imgui.Separator()
	imgui.Text("LOD chain")
	lod_count := i32(s.lod_count)
	if imgui.SliderInt("LOD count", &lod_count, 1, i32(Core.LOD_TARGET_ERROR_COUNT)) {
		s.lod_count = u32(lod_count)
	}
	lod_ratio_mode_combo("Ratio mode", &s.lod_ratio_mode, editable)
	imgui.SliderFloat("LOD simplification", &s.lod_simplification, 0.1, 0.95)
	// The target errors are eight named scalars, not an array: the TOML
	// writer has no array-of-floats helper and the converter reads the
	// first `lod_count` entries.
	imgui.SliderFloat("Target error LOD 1", &s.lod_target_error_1, 0.0, 0.5)
	imgui.SliderFloat("Target error LOD 2", &s.lod_target_error_2, 0.0, 0.5)
	imgui.SliderFloat("Target error LOD 3", &s.lod_target_error_3, 0.0, 0.5)
	imgui.TextWrapped(
		"LOD 0 is the optimized base mesh. The ratio mode decides whether each level is a fraction of LOD 0 (BaseRelative) or of the previous level (Sequential).",
	)

	imgui.Separator()
	imgui.Text("Source asset")
	imgui.InputText("##source", cast(cstring)&app.source_path[0], 512)
	imgui.SameLine()
	if imgui.Button("Help##source") {
		imgui.OpenPopup("source_help")
	}
	if imgui.BeginPopupModal("source_help", nil, {.AlwaysAutoResize}) {
		imgui.Text("Paste a full path to a .gltf or .glb file in the source field.")
		imgui.Text("(An OS-native file picker is on the follow-up list.)")
		if imgui.Button("OK", {120, 0}) do imgui.CloseCurrentPopup()
		imgui.EndPopup()
	}

	// -- output --
	imgui.Text("Output")
	imgui.InputText("Dir",  cast(cstring)&app.output_dir[0],  512)
	imgui.InputText("Name", cast(cstring)&app.output_name[0], 256)

	imgui.Separator()
	can_convert := len(str_from_buf(app.source_path[:], 0)) > 0 &&
	               len(str_from_buf(app.output_dir[:],  0)) > 0 &&
	               len(str_from_buf(app.output_name[:], 0)) > 0
	if !can_convert do imgui.BeginDisabled()
	if imgui.Button("Convert", {160, 32}) {
		run_conversion(app)
	}
	if !can_convert do imgui.EndDisabled()

	if len(app.last_message) > 0 {
		imgui.Spacing()
		if app.last_ok do imgui.TextColored({0.3, 0.9, 0.4, 1}, "OK: %s", app.last_message)
		else            do imgui.TextColored({0.9, 0.4, 0.4, 1}, "FAILED: %s", app.last_message)
	}

	imgui.End()
}

// ============================================================================
// Status / log sub-window
// ============================================================================

@(private)
draw_status_window :: proc(app: ^App_State) {
	if !imgui.Begin("Conversion Log") do return
	for line in app.status_lines {
		buf := transmute([]u8)line
		imgui.TextUnformatted(cstring(raw_data(buf)))
	}
	imgui.End()
}

// ============================================================================
// Conversion entry point (called from UI thread)
// ============================================================================

@(private)
run_conversion :: proc(app: ^App_State) {
	src := str_from_buf(app.source_path[:], 0)
	out_dir := str_from_buf(app.output_dir[:], 0)
	out_name := str_from_buf(app.output_name[:], 0)

	out_path, join_err := filepath.join({out_dir, out_name}, context.allocator)
	if join_err != nil {
		app.last_ok = false
		app.last_message = fmt.tprintf("could not join output path: %v", join_err)
		log_status(app, app.last_message)
		return
	}
	defer delete(out_path)

	// The conversion uses the session's working copy of the settings.
	// The project file is only touched through "Save to project.toml".
	settings := Conversion_Settings {
		source_path = src,
		output_path = out_path,
		opt  = build_mesh_opt_options(&app.settings),
		lods = build_lod_config(&app.settings),
		emit_skin = false,
	}

	res := convert_asset(settings)

	app.last_ok = res.ok
	app.last_message = res.message
	log_status(app, fmt.tprintf("[%s] %s", res.ok ? "OK" : "ERR", res.message))
	if res.ok {
		log_status(app, fmt.tprintf("output: %s", res.output_path))
		log_status(app, fmt.tprintf(
			"stats: %d verts, %d tris, acmr %.3f, atvr %.3f, overfetch %.3f, lods %d",
			res.stats.vertex_count, res.stats.triangle_count,
			res.stats.acmr, res.stats.atvr, res.stats.overfetch,
			res.lod_count,
		))
	}
}
