package build

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "base:runtime"

import "../../Engine/src/Tools/rbs"
import toml_serializer "../../Engine/src/dependencies/toml_serializer"

import "../../Engine/src/Core"


import ProjectIO "../../Engine/src/Core/Project_IO"
// ============================================================================
// PROJECT CONFIGURATION
// ============================================================================
//
// The project configuration schema is owned by the engine
// (Engine/src/Core/engine.odin). We import and reuse those types here so the
// build system and runtime always agree on what project.toml contains.
//


// ============================================================================
// PROJECT PATHS
// ============================================================================
//
// IMPORTANT:
//
// rune.exe lives at the project root and chdirs into it at startup (see
// main()). After that, all relative paths below are anchored to the project
// root, so this code is correct no matter what the project folder is called
// or where the user invoked rune from.
//
// Project layout:
//
//     Ymir Engine/
//     ├── Engine/
//     │   └── src/
//     │       └── Modules/
//     │
//     ├── Project/
//     │   ├── config/
//     │   ├── modules/
//     │   ├── bin/
//     │   └── rbs/
//     │       └── rbs.odin
//     │
//     └── Tools/
//         └── rbs/
//
// ============================================================================

PROJECT_CONFIG_PATH :: "../config/project.toml"

ENGINE_MODULES_PATH    :: "../../Engine/src/Modules"
PROJECT_MODULES_PATH   :: "../modules"

ENGINE_EXTENSIONS_PATH :: "../../Engine/src/Extensions"
PROJECT_EXTENSIONS_PATH :: "../extensions"

ENGINE_PLUGINS_PATH    :: "../../Engine/src/Plugins"
PROJECT_PLUGINS_PATH   :: "../plugins"

DEBUG_OUTPUT_PATH   :: "../bin/Debug"
EDITOR_OUTPUT_PATH  :: "../bin/Editor"
RELEASE_OUTPUT_PATH :: "../bin/Release"
HEADLESS_OUTPUT_PATH       :: "../bin/Headless"
HEADLESS_LINUX_OUTPUT_PATH :: "../bin/HeadlessLinux"
ASSET_CONVERTER_OUTPUT_PATH :: "../bin/Tools"

// Stable, filename-safe identifiers used for profile-aware switches below.
// The executable output name (`Profile.name`) is built from `project_name`
// and may contain spaces; use these constants when matching a profile by
// identity instead of by display name.
DEBUG_NAME           :: "Debug"
EDITOR_NAME          :: "Editor"
RELEASE_NAME         :: "Release"
ASSET_CONVERTER_NAME :: "Tools"

ConfigState :: enum {
	None, // none found, continue and lets the engine create one
	Failed,
	Loaded, // loaded successfully
}
CONFIG_STATE := ConfigState.None
// ============================================================================
// GLOBAL CONFIGURATION
// ============================================================================
//
// RBS pre-build callbacks only receive Context + Profile.
//
// The project configuration is therefore loaded once and kept here for the
// duration of the RBS process.
//
project_config: Core.Project_Settings


// ============================================================================
// FATAL ERROR
// ============================================================================
fatal :: proc(message: string) -> ! {
	log.error(message)
	os.exit(1)
}


// ============================================================================
// PATH JOIN
// ============================================================================
join_project_path :: proc(a: string, b: string) -> string {
	result, err := filepath.join({a, b}, context.allocator)
	if err != nil {
		fatal(fmt.aprintf("Could not join paths:\n  %s\n  %s\n  %s", a, b, err))
	}

	return result
}


// ============================================================================
// COMMAND PATH
// ============================================================================
//
// RBS currently executes commands by splitting them on spaces.
//
// Because the repository itself is located at:
//
//     Ymir Engine
//
// absolute paths would introduce spaces into the Odin command.
//
// Therefore commands use repository-relative paths:
//
//     ../../Engine/src/Modules/...
//     ../bin/Editor/...
//
// Both contain no spaces.
//
command_path :: proc(path: string) -> string {
	result := strings.clone(path)
	result, _ = strings.replace(result, "\\", "/", -1)
	return result
}


// ============================================================================
// LOAD PROJECT CONFIGURATION
// ============================================================================
load_project_config :: proc() -> Core.Project_Settings {
	if !os.exists(PROJECT_CONFIG_PATH) {
		// No project.toml on disk: ask Core to seed its in-memory
		// defaults, then persist that default file to Project/config/
		// so the engine can find it next launch. pre_build_*
		// calls seed_default_project_config to actually write the
		// file; we just need to keep CONFIG_STATE = .Loaded so
		// pre_build runs (don't bail with .None).
		log.warn("Project configuration not found: %s", PROJECT_CONFIG_PATH)
		log.warn("Seeding defaults via Core.inject_default_project_settings().")

		ProjectIO.inject_default_project_settings()
		CONFIG_STATE = .Loaded
		return Core.project_settings_get()^
	}

	// ------------------------------------------------------------------------
	// Load through Core so the build tool, the engine and the cook tools
	// all see the same settings (including the legacy cook-key migration).
	// ------------------------------------------------------------------------
	if !ProjectIO.load_project_settings(PROJECT_CONFIG_PATH) {
		log.error("Could not load project configuration:\n  %s", PROJECT_CONFIG_PATH)
		CONFIG_STATE = .Failed
		return Core.Project_Settings{}
	}

	config := Core.project_settings_get()^
	CONFIG_STATE = .Loaded
	return config
}


// ============================================================================
// CLEANUP PROJECT CONFIGURATION
// ============================================================================
//
// Core.Project_Settings owns three [dynamic] arrays TOML unmarshalling fills
// them with heap allocations that we own. Free them here.
//
cleanup_project_config :: proc(s: ^Core.Project_Settings) {
	delete(s.modules)
	delete(s.extensions)
	delete(s.plugins)
}


// ============================================================================
// NORMALIZE MODULE NAME
// ============================================================================
//
// Accepts:
//
//     Bifrost_Renderer
//
// or:
//
//     Bifrost_Renderer.dll
//
// Internally:
//
//     Bifrost_Renderer
//

normalize_module_name :: proc(input: string) -> string {
	module := strings.clone(input)

	if strings.has_suffix(module, ".dll") {
		module = strings.trim_suffix(module, ".dll")
	}

	return module
}


// ============================================================================
// RESOLVE COMPONENT SOURCE
// ============================================================================
//
// Each component kind has its own project/engine source roots. Search
// order is the same for every kind:
//
//     1. Project/<kind>s/<name>
//     2. Engine/src/<Kind>s/<name>
//
// Project sources override engine sources of the same name.
//
// IMPORTANT:
//
// These return RELATIVE paths. Do not convert them to absolute paths
// because the RBS command runner currently splits commands on spaces.
//

resolve_module_source :: proc(input: string) -> string {
	return _resolve_component_source(input, "module", PROJECT_MODULES_PATH, ENGINE_MODULES_PATH)
}

resolve_extension_source :: proc(input: string) -> string {
	return _resolve_component_source(input, "extension", PROJECT_EXTENSIONS_PATH, ENGINE_EXTENSIONS_PATH)
}

resolve_plugin_source :: proc(input: string) -> string {
	return _resolve_component_source(input, "plugin", PROJECT_PLUGINS_PATH, ENGINE_PLUGINS_PATH)
}

@(private)
_resolve_component_source :: proc(input, kind, project_root, engine_root: string) -> string {
	name := normalize_module_name(input)

	// ------------------------------------------------------------------------
	// Project override
	// ------------------------------------------------------------------------

	project_source := join_project_path(project_root, name)

	if os.exists(project_source) && os.is_dir(project_source) {
		return project_source
	}

	// ------------------------------------------------------------------------
	// Engine fallback
	// ------------------------------------------------------------------------

	engine_source := join_project_path(engine_root, name)

	if os.exists(engine_source) && os.is_dir(engine_source) {
		return engine_source
	}

	// ------------------------------------------------------------------------
	// Not found
	// ------------------------------------------------------------------------
	fatal(
		fmt.aprintf(
			"ERROR: Required %s source was not found:\n\n" +
			"  %s\n\n" +
			"Searched:\n" +
			"  %s\n" +
			"  %s",
			kind,
			name,
			project_source,
			engine_source,
		),
	)
}


// ============================================================================
// BUILD ONE COMPONENT DLL
// ============================================================================
//
// `kind_label` is the human label printed in the section header
// ("module", "extension", "plugin"). `source_resolver` looks up the
// source directory for the component. Everything else — output paths,
// flags, command construction, verification — is identical for every
// component kind because every kind is just an Odin -build-mode:dll.
//
build_component :: proc(
	input, kind_label: string,
	source_resolver: proc(string) -> string,
	profile: rbs.Profile,
) {
	if input == "" {
		return
	}

	name := normalize_module_name(input)

	// ------------------------------------------------------------------------
	// Resolve source
	// ------------------------------------------------------------------------

	source := source_resolver(name)

	// ------------------------------------------------------------------------
	// DLL output
	// ------------------------------------------------------------------------

	dll_name := fmt.aprintf("%s.dll", name)

	defer delete(dll_name)

	output := join_project_path(profile.output, dll_name)

	// ------------------------------------------------------------------------
	// Ensure output directory
	// ------------------------------------------------------------------------

	if !os.exists(profile.output) {
		err := os.make_directory_all(profile.output)

		if err != nil {
			fatal(
				fmt.aprintf(
					"ERROR: Could not create output directory:\n" + "  %s\n" + "  %s",
					profile.output,
					err,
				),
			)
		}
	}

	// ------------------------------------------------------------------------
	// Remove old DLL
	// ------------------------------------------------------------------------
	//
	// This is important.
	//
	// Otherwise Odin can fail while an old DLL remains on disk and the build
	// system could incorrectly report success merely because the DLL exists.
	//

	if os.exists(output) {
		remove_err := os.remove(output)

		if remove_err != nil {
			fatal(
				fmt.aprintf(
					"ERROR: Could not remove previous component DLL:\n\n" + "  %s\n\n" + "  %s",
					output,
					remove_err,
				),
			)
		}
	}

	// ------------------------------------------------------------------------
	// Build flags
	// ------------------------------------------------------------------------
	//
	// Do NOT inherit profile.flags.
	//
	// EDITOR contains:
	//
	//     -define:RUN_EDITOR=true
	//
	// That define belongs to the executable, not the component DLL.
	//
	// We also pass `-define:BUILDING_<NAME>_DLL=true` so that the
	// component's @export gate (see each mod.odin's `when BUILDING_...`)
	// is set ONLY when that specific DLL is being built. When another
	// component (e.g. an extension) imports this package, the flag is
	// absent and the @export proc is not emitted, so we don't get a
	// duplicate-symbol link error. rbs generates the flag uniformly
	// from the DLL name — no per-module hand-maintenance.
	//

	mode_flag := "-debug"
	if strings.contains(profile.flags, "-release") || strings.contains(profile.flags, "-o:speed") {
		mode_flag = "-o:speed"
	}
	component_flags := fmt.tprintf("%s -define:BUILDING_%s_DLL=true", mode_flag, strings.to_upper(name))

	// Headless is a build-wide property; pass it to modules so engine-process
	// services (for example BF_REP's session autostart) can select the server
	// mode without peeking at the executable's defines.
	if profile_is_headless(profile.output) {
		component_flags = fmt.tprintf("%s -define:BF_HEADLESS=true", component_flags)
	}

	// Debug builds always carry GPU validation so BF_GPU_DIAG_ENABLE_VALIDATION
	// (#config(BF_GPU_ENABLE_VALIDATION, false)) resolves to true. EDITOR builds
	// leave it off: validation is the wrong trade on the weak GPUs the editor
	// targets, and RELEASE never enables it.
	if profile.output == DEBUG_OUTPUT_PATH && name == "BF_GPU" {
		component_flags = fmt.tprintf("%s -define:BF_GPU_ENABLE_VALIDATION=true", component_flags)
	}

	// ------------------------------------------------------------------------
	// Convert paths for Odin command
	// ------------------------------------------------------------------------

	command_source := command_path(source)
	command_output := command_path(output)

	// ------------------------------------------------------------------------
	// Construct command
	// ------------------------------------------------------------------------
	//
	// No quotes are used because the current RBS runner splits commands on
	// spaces. The relative paths contain no spaces.
	//

	command := fmt.aprintf(
		"odin build %s -build-mode:dll -out:%s %s",
		command_source,
		command_output,
		component_flags,
	)

	defer delete(command)

	fmt.printfln("[build] %s %s", kind_label, name)

	// ------------------------------------------------------------------------
	// Run Odin
	// ------------------------------------------------------------------------
	err := rbs.run_script(command)

	if err != nil {
		fatal(
			fmt.aprintf(
				"ERROR: Failed to build %s:\n\n" +
				"  %s\n\n" +
				"Source:\n" +
				"  %s\n\n" +
				"Command:\n" +
				"  %s\n\n" +
				"RBS error:\n" +
				"  %s",
				kind_label,
				name,
				source,
				command,
				err,
			),
		)
	}

	// ------------------------------------------------------------------------
	// Verify DLL
	// ------------------------------------------------------------------------
	if !os.exists(output) {
		fatal(
			fmt.aprintf(
				"ERROR: Odin finished, but the DLL was not produced:\n\n" + "  %s",
				output,
			),
		)
	}

	fmt.printfln("  [ok] %s.dll", name)
}

// Backwards-compatible alias — older callers used build_module.
build_module :: proc(input: string, profile: rbs.Profile) {
	build_component(input, "module", resolve_module_source, profile)
}

build_extension :: proc(input: string, profile: rbs.Profile) {
	build_component(input, "extension", resolve_extension_source, profile)
}

build_plugin :: proc(input: string, profile: rbs.Profile) {
	build_component(input, "plugin", resolve_plugin_source, profile)
}


// ============================================================================
// EDITOR MODULE NAME
// ============================================================================
//
// The Editor entry lives in settings.modules. A single constant lets us filter
// it consistently for non-editor profiles.
//
EDITOR_MODULE_NAME :: "BF_Editor"


// ============================================================================
// HEADLESS GATING
// ============================================================================
//
// A headless build is a server binary: it has no GPU or editing surface, so
// RBS does not compile BF_GPU/BF_UI/BF_Editor nor the editor-only extensions,
// and the copied project.toml disables them. Keeping explicit names here (as
// opposed to a manifest flag) avoids churning every component's .toml while
// the headless target is being brought up.
HEADLESS_SKIP_MODULES      :: []string{"BF_GPU", "BF_UI", EDITOR_MODULE_NAME}
HEADLESS_SKIP_EXTENSIONS   :: []string{"BF_Editor_Level", "BF_Foliage", "BF_Editor_Anim", "BF_Editor_Physics", "BF_Editor_Ballistics"}

profile_is_headless :: proc(profile_output: string) -> bool {
	return profile_output == HEADLESS_OUTPUT_PATH || profile_output == HEADLESS_LINUX_OUTPUT_PATH
}

@(private)
contains_name :: proc(list: []string, name: string) -> bool {
	for item in list do if item == name do return true
	return false
}


// ============================================================================
// SHOULD BUILD MODULE / EXTENSION
// ============================================================================
//
// should_build_module is the profile gating policy for an enabled module.
// Editor_Only builds only for the editor profile, Game_Only for every other
// profile. The runtime enforces the same rule in component_build_scope_allows.
// Headless additionally drops the GPU/UI/Editor components entirely.
should_build_module :: proc(name, profile_output, source_dir: string) -> bool {
	if profile_is_headless(profile_output) && contains_name(HEADLESS_SKIP_MODULES, name) do return false
	if name == EDITOR_MODULE_NAME && profile_output != EDITOR_OUTPUT_PATH do return false
	if module_manifest_flag(source_dir, name, "Editor_Only") do return profile_output == EDITOR_OUTPUT_PATH
	if module_manifest_flag(source_dir, name, "Game_Only") do return profile_output != EDITOR_OUTPUT_PATH
	return true
}

// should_build_extension mirrors should_build_module for extensions. It is the
// policy used by both job collection and the staleness check so the two never
// disagree about which DLLs this profile is supposed to produce.
should_build_extension :: proc(name, profile_output, source_dir: string) -> bool {
	if profile_is_headless(profile_output) && contains_name(HEADLESS_SKIP_EXTENSIONS, name) do return false
	if module_manifest_flag(source_dir, name, "Editor_Only") do return profile_output == EDITOR_OUTPUT_PATH
	if module_manifest_flag(source_dir, name, "Game_Only") do return profile_output != EDITOR_OUTPUT_PATH
	return true
}

@(private)
MANIFEST_FLAG_CACHE_MUTEX: sync.Mutex
@(private)
MANIFEST_FLAG_CACHE: map[string]bool

@(private)
module_manifest_flag :: proc(source_dir, name, flag: string) -> bool {
	if len(source_dir) == 0 do return false
	path := join_project_path(source_dir, fmt.tprintf("%s.toml", name))
	defer delete(path)
	key := fmt.aprintf("%s\x00%s", path, flag)
	defer delete(key)

	sync.mutex_lock(&MANIFEST_FLAG_CACHE_MUTEX)
	if cached, ok := MANIFEST_FLAG_CACHE[key]; ok {
		sync.mutex_unlock(&MANIFEST_FLAG_CACHE_MUTEX)
		return cached
	}
	sync.mutex_unlock(&MANIFEST_FLAG_CACHE_MUTEX)

	value := false
	if os.exists(path) {
		value = toml_serializer.manifest_file_has_flag(path, flag)
	}

	sync.mutex_lock(&MANIFEST_FLAG_CACHE_MUTEX)
	defer sync.mutex_unlock(&MANIFEST_FLAG_CACHE_MUTEX)
	if MANIFEST_FLAG_CACHE == nil do MANIFEST_FLAG_CACHE = make(map[string]bool)
	if cached, ok := MANIFEST_FLAG_CACHE[key]; ok do return cached
	MANIFEST_FLAG_CACHE[strings.clone(key)] = value
	return value
}


// ============================================================================
// STALE-SOURCE CHECK
// ============================================================================
//
// Odin has no incremental linker on Windows — every `odin build -build-mode:dll`
// re-runs the full link (~3-4s per DLL on this machine) even when nothing
// changed. We side-step that by comparing the source tree's mtime to the
// output DLL's mtime: if every .odin file is older than the .dll, we skip
// the odin invocation entirely. Warm rebuilds used to take ~17s of pure
// linker work; with this they take 0s for any unchanged module.
//
// Set RUNE_FORCE_REBUILD=1 to disable the optimisation (debug rbs itself).
//
// Trade-off: this walks the source dir on every build. For the engine's
// small modules (a few hundred files each) that's a few ms — well under
// the 3-4s saved per skipped module. The check is shallow: mtime only,
// not content hash, so a `touch` to a source file triggers a rebuild
// even if content is unchanged. That's the right behaviour for rbs.

SOURCE_EXTS :: []string{".odin"}

// The source-mtime walk is memoized per absolute root for the life of the
// process: one build checks Core, Shared and every component tree several times
// (exe staleness, component staleness, then each build job), and sources do not
// change during a single `rune` invocation. `prefetch_source_mtimes` fills the
// memo in parallel so the later checks are pure lookups.
@(private)
MTIME_CACHE_MUTEX: sync.Mutex
@(private)
MTIME_CACHE: map[string]time.Time

@(private)
source_mtime_key :: proc(root: string) -> string {
	if filepath.is_abs(root) do return strings.clone(root)
	abs, err := filepath.abs(root, context.allocator)
	if err != nil do return strings.clone(root)
	defer delete(abs)
	return strings.clone(abs)
}

// Returns the newest .odin mtime under `root`, memoized per absolute
// directory. Recursive walks populate the memo for every subdirectory too, so
// a prefetch of a module root makes the later per-package dependency-cache
// validation a pure map lookup.
walk_max_source_mtime :: proc(root: string) -> time.Time {
	key := source_mtime_key(root)
	defer delete(key)

	sync.mutex_lock(&MTIME_CACHE_MUTEX)
	cached, ok := MTIME_CACHE[key]
	sync.mutex_unlock(&MTIME_CACHE_MUTEX)
	if ok do return cached

	// os.read_all_directory_by_path on Windows returns garbled UTF-16
	// bytes when given a relative path. Walk an absolute root so the
	// comparison is reliable across platforms.
	abs_root, aerr := filepath.abs(root, context.allocator)
	if aerr != nil do return {}
	defer delete(abs_root)

	// time.Time zero value is "very old" — safe as initial accumulator.
	max_mt: time.Time
	entries, err := rbs.read_dir_entries_fast(abs_root, context.allocator)
	if err == nil {
		defer {
			for e in entries do os.file_info_delete(e, context.allocator)
			delete(entries)
		}
		for e in entries {
			if e.type == .Directory {
				// Skip rbs/rcc/rcp build-time caches and version-control
				// dirs so a stray git checkout doesn't trigger a rebuild.
				base := e.name
				if base == ".git" || base == ".odin-cache" || base == "bin" || base == "node_modules" do continue
				child, jerr := filepath.join({abs_root, base}, context.allocator)
				if jerr != nil do continue
				child_mt := walk_max_source_mtime(child)
				delete(child)
				if time.diff(max_mt, child_mt) > 0 {
					max_mt = child_mt
				}
			} else if e.type == .Regular {
				ext := filepath.ext(e.name)
				match := false
				for s in SOURCE_EXTS do if ext == s { match = true; break }
				if !match do continue
				// Modtime comparison: any newer file wins.
				// Empirically time.diff(max_mt, e) > 0 when e > max_mt.
				if time.diff(max_mt, e.modification_time) > 0 {
					max_mt = e.modification_time
				}
			}
		}
	}

	sync.mutex_lock(&MTIME_CACHE_MUTEX)
	defer sync.mutex_unlock(&MTIME_CACHE_MUTEX)
	if MTIME_CACHE == nil do MTIME_CACHE = make(map[string]time.Time)
	if existing, present := MTIME_CACHE[key]; present do return existing
	MTIME_CACHE[strings.clone(key)] = max_mt
	return max_mt
}

@(private)
Prefetch_Context :: struct {
	roots: ^[dynamic]string,
	next:  ^int,
}

@(private)
prefetch_worker :: proc(ctx: Prefetch_Context) {
	for {
		idx := sync.atomic_add(ctx.next, 1)
		if idx >= len(ctx.roots^) do return
		_ = walk_max_source_mtime(ctx.roots^[idx])
	}
}

// prefetch_source_mtimes walks `roots` in parallel and memoizes each result so
// the serial staleness checks that follow become cheap lookups. Roots already
// in the memo (or empty/duplicate entries) are skipped.
@(private="package")
prefetch_source_mtimes :: proc(roots: []string) {
	pending: [dynamic]string
	defer delete(pending)

	for root in roots {
		if len(root) == 0 do continue

		duplicate := false
		for seen in pending do if seen == root { duplicate = true; break }
		if duplicate do continue

		key := source_mtime_key(root)
		sync.mutex_lock(&MTIME_CACHE_MUTEX)
		_, cached := MTIME_CACHE[key]
		sync.mutex_unlock(&MTIME_CACHE_MUTEX)
		delete(key)
		if cached do continue

		append(&pending, root)
	}

	if len(pending) == 0 do return

	n := detect_parallelism()
	if n > len(pending) do n = len(pending)
	if n <= 1 {
		for root in pending do _ = walk_max_source_mtime(root)
		return
	}

	next: int
	ctx := Prefetch_Context{&pending, &next}

	threads: [dynamic]^thread.Thread
	defer delete(threads)
	for _ in 0 ..< n {
		append(&threads, thread.create_and_start_with_poly_data(ctx, prefetch_worker))
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
}

@(private)
forced_rebuild :: proc() -> bool {
	v := os.get_env("RUNE_FORCE_REBUILD", context.allocator)
	defer if len(v) > 0 do delete(v)
	return len(v) > 0
}

// Odin packages import sibling packages by relative path (BF_MapDB imports
// "../BF_ECS"), and each component DLL compiles those packages into itself. A
// struct-layout change in an imported package must therefore invalidate the
// importer's DLL even when none of the importer's own files were touched.
@(private)
odin_relative_import :: proc(line: string) -> (path: string, ok: bool) {
	s := strings.trim_space(line)
	if !strings.has_prefix(s, "import") do return "", false
	if len(s) <= len("import") do return "", false
	if s[6] != ' ' && s[6] != '\t' do return "", false
	s = strings.trim_space(s[6:])

	start := -1
	for i in 0 ..< len(s) {
		if s[i] == '"' {
			start = i + 1
			break
		}
	}
	if start < 0 do return "", false
	rest := s[start:]
	end := strings.index_byte(rest, '"')
	if end < 0 do return "", false
	imp := rest[:end]
	if !strings.has_prefix(imp, ".") do return "", false
	return imp, true
}

// Walks one package directory and appends the cleaned absolute paths of the
// packages it imports via relative import paths. Results are cached in memory
// and on disk (under rbs/.rcp-cache) keyed by the package's absolute directory
// and invalidated when its recursive source mtime changes. Without the disk
// cache every rune invocation re-reads every .odin file in every imported
// package, which dominates no-op builds under real-time AV scanning.
@(private)
PACKAGE_IMPORT_CACHE_MUTEX: sync.Mutex
@(private)
PACKAGE_IMPORT_CACHE_FILE :: ".rcp-cache/rune-imports.cache"
@(private)
PACKAGE_IMPORT_CACHE_HEADER :: "RUNE_IMPORTS_V1\n"

@(private)
Import_Cache_Entry :: struct {
	mtime:     time.Time,
	imports:   []string,
	validated: bool,
}

@(private)
PACKAGE_IMPORT_CACHE: map[string]Import_Cache_Entry
@(private)
PACKAGE_IMPORT_CACHE_LOADED: bool
@(private)
PACKAGE_IMPORT_CACHE_DIRTY: bool

// expect_package_import_cache_loaded_locked loads the persisted import graph
// once. Caller must hold PACKAGE_IMPORT_CACHE_MUTEX.
@(private)
expect_package_import_cache_loaded_locked :: proc() {
	if PACKAGE_IMPORT_CACHE_LOADED do return
	PACKAGE_IMPORT_CACHE_LOADED = true
	if PACKAGE_IMPORT_CACHE == nil do PACKAGE_IMPORT_CACHE = make(map[string]Import_Cache_Entry)

	data, read_err := os.read_entire_file_from_path(PACKAGE_IMPORT_CACHE_FILE, context.allocator)
	if read_err != nil do return
	defer delete(data)

	s := string(data)
	if !strings.has_prefix(s, PACKAGE_IMPORT_CACHE_HEADER) do return
	s = s[len(PACKAGE_IMPORT_CACHE_HEADER):]

	cur_key: string
	cur_entry: Import_Cache_Entry
	cur_imports: [dynamic]string
	for len(s) > 0 {
		line := s
		if nl := strings.index_byte(s, '\n'); nl >= 0 {
			line = s[:nl]
			s = s[nl + 1:]
		} else {
			s = ""
		}
		if strings.has_prefix(line, "D\t") {
			if len(cur_key) > 0 {
				cur_entry.imports = cur_imports[:]
				PACKAGE_IMPORT_CACHE[cur_key] = cur_entry
				cur_imports = nil
			}
			rest := line[2:]
			tab := strings.index_byte(rest, '\t')
			if tab < 0 {
				cur_key = ""
				continue
			}
			nsec, _ := strconv.parse_i64(rest[:tab])
			cur_entry = Import_Cache_Entry {mtime = time.from_nanoseconds(nsec)}
			cur_key = strings.clone(rest[tab + 1:])
		} else if strings.has_prefix(line, "I\t") && len(cur_key) > 0 {
			append(&cur_imports, strings.clone(line[2:]))
		}
	}
	if len(cur_key) > 0 {
		cur_entry.imports = cur_imports[:]
		PACKAGE_IMPORT_CACHE[cur_key] = cur_entry
	}
}

// save_package_import_cache flushes new/updated entries to disk. Called once at
// process exit; a no-op when nothing was scanned.
save_package_import_cache :: proc() {
	sync.mutex_lock(&PACKAGE_IMPORT_CACHE_MUTEX)
	if !PACKAGE_IMPORT_CACHE_DIRTY || !PACKAGE_IMPORT_CACHE_LOADED {
		sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)
		return
	}
	keys := make([dynamic]string)
	defer delete(keys)
	entries := make([dynamic]Import_Cache_Entry)
	defer delete(entries)
	for k, e in PACKAGE_IMPORT_CACHE {
		append(&keys, k)
		append(&entries, e)
	}
	PACKAGE_IMPORT_CACHE_DIRTY = false
	sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)

	builder := strings.builder_make()
	defer strings.builder_destroy(&builder)
	strings.write_string(&builder, PACKAGE_IMPORT_CACHE_HEADER)
	for k, i in keys {
		e := entries[i]
		fmt.sbprintf(&builder, "D\t%d\t%s\n", time.time_to_unix_nano(e.mtime), k)
		for imp in e.imports {
			fmt.sbprintf(&builder, "I\t%s\n", imp)
		}
	}
	if !os.exists(".rcp-cache") {
		_ = os.make_directory(".rcp-cache")
	}
	_ = os.write_entire_file(PACKAGE_IMPORT_CACHE_FILE, transmute([]byte)strings.to_string(builder))
}

@(private)
collect_package_import_roots :: proc(dir: string, out: ^[dynamic]string) {
	key := source_mtime_key(dir)
	defer delete(key)

	sync.mutex_lock(&PACKAGE_IMPORT_CACHE_MUTEX)
	expect_package_import_cache_loaded_locked()
	if entry, ok := PACKAGE_IMPORT_CACHE[key]; ok && entry.validated {
		defer sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)
		for imp in entry.imports do append(out, strings.clone(imp))
		return
	}
	sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)

	// Validate persisted entries against the package's recursive source mtime.
	own_mtime := walk_max_source_mtime(dir)

	sync.mutex_lock(&PACKAGE_IMPORT_CACHE_MUTEX)
	if entry, ok := PACKAGE_IMPORT_CACHE[key]; ok && (entry.validated || time.diff(entry.mtime, own_mtime) == 0) {
		if !entry.validated {
			entry.validated = true
			PACKAGE_IMPORT_CACHE[key] = entry
		}
		defer sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)
		for imp in entry.imports do append(out, strings.clone(imp))
		return
	}
	sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)

	imported: [dynamic]string
	collect_package_import_roots_uncached(dir, &imported)

	stored := make([]string, len(imported))
	for imp, i in imported do stored[i] = strings.clone(imp)

	sync.mutex_lock(&PACKAGE_IMPORT_CACHE_MUTEX)
	PACKAGE_IMPORT_CACHE[strings.clone(key)] = Import_Cache_Entry {
		mtime = own_mtime,
		imports = stored,
		validated = true,
	}
	PACKAGE_IMPORT_CACHE_DIRTY = true
	sync.mutex_unlock(&PACKAGE_IMPORT_CACHE_MUTEX)

	for imp in imported do append(out, imp)
	delete(imported)
}

@(private)
collect_package_import_roots_uncached :: proc(dir: string, out: ^[dynamic]string) {
	abs_dir, abs_err := filepath.abs(dir, context.allocator)
	if abs_err != nil do return

	stack: [dynamic]string
	defer delete(stack)
	append(&stack, abs_dir)

	for len(stack) > 0 {
		current := pop(&stack)
		entries, read_err := rbs.read_dir_entries_fast(current, context.allocator)
		if read_err != nil {
			delete(current)
			continue
		}
		for e in entries {
			full, jerr := filepath.join({current, e.name}, context.allocator)
			if jerr != nil {
				os.file_info_delete(e, context.allocator)
				continue
			}
			if e.type == .Directory {
				base := e.name
				if base == ".git" || base == ".odin-cache" || base == "bin" || base == "node_modules" {
					delete(full)
					os.file_info_delete(e, context.allocator)
					continue
				}
				append(&stack, full)
			} else if e.type == .Regular && filepath.ext(e.name) == ".odin" {
				data, ferr := os.read_entire_file_from_path(full, context.allocator)
				if ferr == nil {
					remaining := string(data)
					for len(remaining) > 0 {
						line := remaining
						if nl := strings.index_byte(remaining, '\n'); nl >= 0 {
							line = remaining[:nl]
							remaining = remaining[nl + 1:]
						} else {
							remaining = ""
						}
						imp, ok := odin_relative_import(line)
						if !ok do continue
						joined, ijerr := filepath.join({current, imp}, context.allocator)
						if ijerr != nil do continue
						cleaned, cerr := filepath.clean(joined, context.allocator)
						delete(joined)
						if cerr != nil do continue
						if os.is_dir(cleaned) {
							append(out, cleaned)
						} else {
							delete(cleaned)
						}
					}
					delete(data)
				}
				delete(full)
			} else {
				delete(full)
			}
			os.file_info_delete(e, context.allocator)
		}
		delete(entries)
		delete(current)
	}
}

// Returns the transitive closure of relative package imports for `source_dir`,
// excluding `source_dir` itself. Returned strings are owned by the caller.
// The closure is cached per absolute source dir so repeated staleness checks
// (component check, job collection, asset converter) do no file I/O at all.
@(private)
COMPONENT_DEP_CACHE_MUTEX: sync.Mutex
@(private)
COMPONENT_DEP_CACHE: map[string][]string

@(private)
component_dependency_roots :: proc(source_dir: string) -> [dynamic]string {
	key := source_mtime_key(source_dir)
	defer delete(key)

	sync.mutex_lock(&COMPONENT_DEP_CACHE_MUTEX)
	cached, ok := COMPONENT_DEP_CACHE[key]
	sync.mutex_unlock(&COMPONENT_DEP_CACHE_MUTEX)
	if ok {
		roots: [dynamic]string
		for root in cached do append(&roots, strings.clone(root))
		return roots
	}

	roots: [dynamic]string

	seen := make(map[string]bool)
	defer {
		for seen_key in seen do delete(seen_key)
		delete(seen)
	}

	queue: [dynamic]string
	defer delete(queue)

	start := strings.clone(key)
	seen[start] = true
	append(&queue, strings.clone(start))

	for len(queue) > 0 {
		dir := pop(&queue)
		imported: [dynamic]string
		collect_package_import_roots(dir, &imported)
		for imp in imported {
			imp_key := source_mtime_key(imp)
			if imp_key in seen {
				delete(imp_key)
				delete(imp)
				continue
			}
			seen[imp_key] = true
			append(&roots, imp)
			append(&queue, strings.clone(imp))
		}
		delete(imported)
		delete(dir)
	}

	sync.mutex_lock(&COMPONENT_DEP_CACHE_MUTEX)
	if COMPONENT_DEP_CACHE == nil do COMPONENT_DEP_CACHE = make(map[string][]string)
	if _, present := COMPONENT_DEP_CACHE[key]; !present {
		stored := make([]string, len(roots))
		for root, i in roots do stored[i] = strings.clone(root)
		COMPONENT_DEP_CACHE[strings.clone(key)] = stored
	}
	sync.mutex_unlock(&COMPONENT_DEP_CACHE_MUTEX)

	return roots
}

needs_rebuild :: proc(source_dir, output_dll: string) -> bool {
	if forced_rebuild() do return true

	// No prior build → must build.
	dll_info, dll_err := os.stat(output_dll, context.allocator)
	if dll_err != nil do return true
	defer os.file_info_delete(dll_info, context.allocator)

	// No sources → can't tell; rebuild to be safe.
	src_max := walk_max_source_mtime(source_dir)

	// Every component links the engine's Core package DIRECTLY (Core is
	// not a DLL), so a change in Core has to invalidate every component
	// that imports it. Without this a component keeps running against a
	// stale Core - for example an old PROJECT_SETTINGS_API_VERSION, which
	// makes the engine silently refuse to hand the settings over.
	core_rels := []string {
		"../../Engine/src/Core",
		"../../Engine/src/Shared",
	}
	for core_rel in core_rels {
		core_mt := walk_max_source_mtime(core_rel)
		if time.diff(src_max, core_mt) > 0 {
			src_max = core_mt
		}
	}

	// Imported component packages (BF_MapDB -> ../BF_ECS, ...) are compiled into
	// this DLL, so their sources are part of its staleness check too.
	dep_roots := component_dependency_roots(source_dir)
	defer {
		for root in dep_roots do delete(root)
		delete(dep_roots)
	}
	for dep_root in dep_roots {
		dep_mt := walk_max_source_mtime(dep_root)
		if time.diff(src_max, dep_mt) > 0 {
			src_max = dep_mt
		}
	}

	// A zero Time means we found nothing .odin — fall back to rebuild.
	// time.diff(zero, zero) returns a non-negative zero duration, so
	// comparing to zero is the natural "is this still the zero value" check.
	if time.diff(src_max, {}) == 0 do return true

	// Source newer than DLL → rebuild. Older → skip.
	if time.diff(dll_info.modification_time, src_max) > 0 do return true
	return false
}


// ============================================================================
// BUILD MODULES / EXTENSIONS / PLUGINS (parallel)
// ============================================================================
//
// All component kinds (modules, extensions, plugins) are independent
// `odin -build-mode:dll` invocations. They used to run serially here;
// now they share a single worker pool. Typical 4-module + 1-extension
// project dropped from ~15s to ~4s on a 4-core box.
//
// Failure model: build_component / build_* call fatal() on error which
// os.exit()s the process. That kills every worker thread, so we don't
// need to coordinate shutdown. Logs interleave intentionally — that's
// the speed tradeoff.

Build_Job :: struct {
	name:       string,
	kind:       string, // "module" | "extension" | "plugin"
	profile:    rbs.Profile,
	source_dir: string, // resolved source directory; used by needs_rebuild
}

Build_Job_Context :: struct {
	jobs:     ^[dynamic]Build_Job,
	next_idx: ^int,
}

resolve_job_source :: proc(kind, name: string) -> string {
	#no_bounds_check switch kind {
	case "module":   return resolve_module_source(name)
	case "extension": return resolve_extension_source(name)
	case "plugin":   return resolve_plugin_source(name)
	}
	return ""
}

// dispatch_job invokes the matching build_* proc. Callers have already
// filtered out up-to-date components with needs_rebuild().
dispatch_job :: proc(job: ^Build_Job) {
	#no_bounds_check switch job.kind {
	case "module":
		build_module(job.name, job.profile)
	case "extension":
		build_extension(job.name, job.profile)
	case "plugin":
		build_plugin(job.name, job.profile)
	}
}

build_job_worker :: proc(ctx: Build_Job_Context) {
	for {
		// sync.atomic_add returns the PRIOR value, so the first
		// call returns 0 (the first job), subsequent calls return
		// 1, 2, ... Use the return value directly as the index.
		idx := sync.atomic_add(ctx.next_idx, 1)
		if idx >= len(ctx.jobs^) do return
		job := &ctx.jobs^[idx]
		dispatch_job(job)
	}
}

collect_build_jobs :: proc(settings: ^Core.Project_Settings, profile: rbs.Profile) -> [dynamic]Build_Job {
	jobs: [dynamic]Build_Job
	for m in settings.modules {
		if !m.enabled do continue
		src := resolve_module_source(m.name)
		if !should_build_module(m.name, profile.output, src) do continue
		append(&jobs, Build_Job{m.name, "module", profile, src})
	}
	for e in settings.extensions {
		if !e.enabled do continue
		src := resolve_extension_source(e.name)
		if !should_build_extension(e.name, profile.output, src) do continue
		append(&jobs, Build_Job{e.name, "extension", profile, src})
	}
	for p in settings.plugins {
		if !p.enabled do continue
		src := resolve_plugin_source(p.name)
		append(&jobs, Build_Job{p.name, "plugin", profile, src})
	}
	return jobs
}

detect_parallelism :: proc() -> int {
	// ODIN_BUILD_PARALLELISM wins if set.
	if v := os.get_env("ODIN_BUILD_PARALLELISM", context.allocator); len(v) > 0 {
		defer delete(v)
		if n, ok := strconv.parse_int(v); ok && n > 0 do return n
	}
	// Otherwise a conservative cap. Windows job objects and Odin's own
	// -thread-count inside each subprocess already parallelize the
	// heavy lifting; 8 is plenty for the outer dispatch.
	return 8
}

// ============================================================================
// EXE STALE-SOURCE CHECK
// ============================================================================
//
// The final exe links against every DLL's import library (.lib) plus
// Project/main.odin's own source tree. If none of those have been
// touched since the exe was built, skip the odin invocation that
// would otherwise re-link for ~3-4s.
//
// We compare the maximum mtime of any tracked dependency against the
// exe's mtime. Tracked dependencies:
//   1. Project/*.odin (the project source tree; excludes rbs/, bin/, etc.)
//   2. <output>/*.dll + <output>/*.lib (every DLL produced by step 1)
//      - .dll is what survives the post_build_cleanup_bin pass; it's
//        tracked alongside .lib so the cache stays valid whether or
//        not the cleanup has run yet (e.g. fresh checkout, disabled
//        post-build hook, etc.). .dll and .lib share the same mtime
//        (produced by the same linker invocation) so tracking both is
//        redundant but harmless.
//   3. Engine/src/{Modules,Extensions}/* (every module/extension
//      source dir listed in project.toml). The DLL staleness check
//      inside needs_rebuild() catches source-vs-DLL mtimes, but that
//      check only runs AFTER the DLL has been rebuilt. On the first
//      invocation after editing a source file the DLL is still stale,
//      so the exe check would otherwise see an old DLL mtime and skip
//      the entire build chain. Walking engine source dirs here lets the
//      exe check detect "source edited since last build" directly.

EXE_TRACKED_EXTS   :: []string{".odin", ".lib", ".dll"}

// DLL_DEPS_EXTS is the subset of EXE_TRACKED_EXTS matched by the
// DLL-specific walker inside exe_max_dep_mtime (it only walks the
// profile output dir, not the project source tree, so .odin is
// irrelevant here).
DLL_DEPS_EXTS      :: []string{".lib", ".dll"}

exe_max_dep_mtime :: proc(project_root, profile_output: string) -> time.Time {
	max_mt: time.Time

	// Walk Project/ source files.
	proj_abs, _ := filepath.abs(project_root, context.allocator)
	defer delete(proj_abs)
	stack: [dynamic]string
	defer delete(stack)
	append(&stack, proj_abs)

	for len(stack) > 0 {
		dir := pop(&stack)
		entries, err := rbs.read_dir_entries_fast(dir, context.allocator)
		if err != nil do continue
		for e in entries {
			full, jerr := filepath.join({dir, e.name}, context.allocator)
			if jerr != nil {
				os.file_info_delete(e, context.allocator)
				continue
			}
			if e.type == .Directory {
				base := e.name
				if base == ".git" || base == ".odin-cache" || base == "bin" || base == "rbs" || base == "config" || base == "scripts" || base == "assets" || base == "node_modules" {
					os.file_info_delete(e, context.allocator)
					delete(full)
					continue
				}
				append(&stack, full)
			} else if e.type == .Regular {
				ext := filepath.ext(e.name)
				match := false
				for s in EXE_TRACKED_EXTS do if ext == s { match = true; break }
				if !match {
					delete(full)
					os.file_info_delete(e, context.allocator)
					continue
				}
				if time.diff(max_mt, e.modification_time) > 0 {
					max_mt = e.modification_time
				}
				delete(full)
			}
			os.file_info_delete(e, context.allocator)
		}
		delete(entries)
	}

	// The executable links the engine's Core package and the shared asset
	// formats DIRECTLY - they are not DLLs - so a change in those sources
	// has to invalidate the cached executable. Without this the engine
	// keeps running against a stale Core after a Core-only edit.
	//
	// Warm Core/Shared and every component source tree in parallel: the
	// accumulation below and the later per-component checks then read the memo
	// instead of re-walking the same trees.
	core_rels := []string {
		"../../Engine/src/Core",
		"../../Engine/src/Shared",
	}

	prefetch_roots: [dynamic]string
	defer delete(prefetch_roots)
	append(&prefetch_roots, core_rels[0], core_rels[1])
	for m in project_config.modules {
		if !m.enabled do continue
		if src := resolve_module_source(m.name); src != "" do append(&prefetch_roots, src)
	}
	for e in project_config.extensions {
		if !e.enabled do continue
		if src := resolve_extension_source(e.name); src != "" do append(&prefetch_roots, src)
	}
	prefetch_source_mtimes(prefetch_roots[:])

	for core_rel in core_rels {
		core_mt := walk_max_source_mtime(core_rel)
		if time.diff(max_mt, core_mt) > 0 {
			max_mt = core_mt
		}
	}

	// Also check the DLL .lib + .dll files — the exe links the .lib
	// produced by each DLL build, and the .dll is what survives the
	// post_build_cleanup_bin pass (see EXE_TRACKED_EXTS). Both share
	// the same mtime, but tracking both keeps the cache correct on a
	// fresh checkout where cleanup hasn't run yet.
	out_abs, _ := filepath.abs(profile_output, context.allocator)
	defer delete(out_abs)
	libs, lerr := rbs.read_dir_entries_fast(out_abs, context.allocator)
	if lerr == nil {
		for e in libs {
			if e.type != .Regular {
				os.file_info_delete(e, context.allocator)
				continue
			}
			ext := filepath.ext(e.name)
			match := false
			for t in DLL_DEPS_EXTS do if ext == t { match = true; break }
			if match && time.diff(max_mt, e.modification_time) > 0 {
				max_mt = e.modification_time
			}
			os.file_info_delete(e, context.allocator)
		}
		delete(libs)
	}

	// Engine module / extension source dirs. This catches edits made since
	// the last build before the component DLLs have been rebuilt.
	for m in project_config.modules {
		if !m.enabled do continue
		src := resolve_module_source(m.name)
		if src == "" do continue
		t := walk_max_source_mtime(src)
		if time.diff(max_mt, t) > 0 {
			max_mt = t
		}
	}
	for e in project_config.extensions {
		if !e.enabled do continue
		src := resolve_extension_source(e.name)
		if src == "" do continue
		t := walk_max_source_mtime(src)
		if time.diff(max_mt, t) > 0 {
			max_mt = t
		}
	}

	return max_mt
}

needs_exe_rebuild :: proc(profile: rbs.Profile) -> bool {
	if forced_rebuild() do return true

	// Exe path: <output>/<project_name>.exe — matches the pattern
	// used by rbs.exec_odin_cmd to write the exe.
	exe_name := fmt.tprintf("%s%s", profile.name, exe_ext_for(profile))
	exe_rel := join_project_path(profile.output, exe_name)
	exe_abs, _ := filepath.abs(exe_rel, context.allocator)
	defer delete(exe_abs)

	exe_info, err := os.stat(exe_abs, context.allocator)
	if err != nil do return true
	defer os.file_info_delete(exe_info, context.allocator)

	// Project source root is `..` from CWD=Project/rbs.
	project_root := ".."
	dep_max := exe_max_dep_mtime(project_root, profile.output)
	if time.diff(dep_max, {}) == 0 do return true

	// If any dependency is newer than the exe, rebuild.
	// Empirically: time.diff(exe, dep) > 0 when dep > exe (newer).
	if time.diff(exe_info.modification_time, dep_max) > 0 do return true
	return false
}

// exe_ext_for returns the platform-correct binary extension. Mirrors
// rbs.exec_odin's get_extension but is duplicated here so the cache
// check doesn't have to depend on a private rbs helper.
exe_ext_for :: proc(profile: rbs.Profile) -> string {
	#partial switch profile.os {
	case .Windows: return ".exe"
	case .Linux, .Darwin: return ""
	}
	return ".exe"
}

// build_cached runs the full build pipeline only when the executable or a
// component DLL is stale. On a hit it still refreshes the copied config,
// scripts, shaders, runtime DLLs and asset tree so `rune run` picks up
// non-code changes without re-linking the executable.
build_cached :: proc(ctx: rbs.Context, profile: rbs.Profile) -> rbs.Error {
	exe_fresh := !needs_exe_rebuild(profile)
	comps_fresh := false
	if exe_fresh {
		comps_fresh = !components_need_rebuild(profile)
	}
	if !exe_fresh || !comps_fresh {
		fmt.printfln("[build] compiling %s", profile.name)
		return rbs.exec_odin_cmd(ctx, .Build, profile)
	}

	if profile.output == EDITOR_OUTPUT_PATH do ensure_asset_converter_tool()
	seed_default_project_config()
	exe_name := fmt.tprintf("%s%s", profile.name, exe_ext_for(profile))
	cleanup_bin(profile)
	copy_project_config(profile)
	copy_project_scripts(profile)
	copy_sdl3_runtime(profile)
	copy_gns_runtime(profile)
	copy_project_assets(profile)
	if !profile_is_headless(profile.output) do compile_shaders(profile)
	fmt.printfln("[cached] %s", exe_name)
	return nil
}

// components_need_rebuild reports whether any enabled component DLL is
// older than its sources.
//
// The component build lives in the pre-build step, so a stale component
// has to be detected HERE - otherwise the cached path would skip the
// component build entirely and the engine would keep loading a DLL that
// was compiled against a different Core.
components_need_rebuild :: proc(profile: rbs.Profile) -> bool {
	// Warm every component / Core source mtime in parallel so the
	// per-component needs_rebuild calls below are memo lookups. On the
	// cached-build path exe_max_dep_mtime has already warmed these, making this
	// a cheap no-op.
	roots: [dynamic]string
	defer delete(roots)
	append(&roots, "../../Engine/src/Core", "../../Engine/src/Shared")
	for m in project_config.modules {
		if !m.enabled do continue
		if src := resolve_module_source(m.name); src != "" do append(&roots, src)
	}
	for e in project_config.extensions {
		if !e.enabled do continue
		if src := resolve_extension_source(e.name); src != "" do append(&roots, src)
	}
	for p in project_config.plugins {
		if !p.enabled do continue
		if src := resolve_plugin_source(p.name); src != "" do append(&roots, src)
	}
	prefetch_source_mtimes(roots[:])

	for m in project_config.modules {
		if !m.enabled do continue
		src := resolve_module_source(m.name)
		if src == "" do continue
		if !should_build_module(m.name, profile.output, src) do continue
		dll_path := join_project_path(profile.output, fmt.tprintf("%s.dll", m.name))
		if needs_rebuild(src, dll_path) do return true
	}
	for e in project_config.extensions {
		if !e.enabled do continue
		src := resolve_extension_source(e.name)
		if src == "" do continue
		if !should_build_extension(e.name, profile.output, src) do continue
		dll_path := join_project_path(profile.output, fmt.tprintf("%s.dll", e.name))
		if needs_rebuild(src, dll_path) do return true
	}
	for p in project_config.plugins {
		if !p.enabled do continue
		src := resolve_plugin_source(p.name)
		if src == "" do continue
		dll_path := join_project_path(profile.output, fmt.tprintf("%s.dll", p.name))
		if needs_rebuild(src, dll_path) do return true
	}
	return false
}


run_build_jobs_parallel :: proc(jobs_in: [dynamic]Build_Job, parallelism: int) {
	n := parallelism
	if n < 1 do n = 1
	if n > len(jobs_in) do n = len(jobs_in)
	if n == 1 {
		for i in 0 ..< len(jobs_in) {
			dispatch_job(&jobs_in[i])
		}
		return
	}

	// Heap-allocate so the workers can take its address (parameters
	// in Odin can't be addressed).
	jobs := make([dynamic]Build_Job, len(jobs_in), context.allocator)
	defer delete(jobs)
	for j, i in jobs_in {
		jobs[i] = j
	}

	next_idx: int
	ctx := Build_Job_Context{&jobs, &next_idx}

	threads: [dynamic]^thread.Thread
	defer delete(threads)
	for _ in 0 ..< n {
		append(&threads, thread.create_and_start_with_poly_data(ctx, build_job_worker))
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
}


// ============================================================================
// BUILD MODULES
// ============================================================================
build_modules :: proc(settings: ^Core.Project_Settings, profile: rbs.Profile) {
	jobs := collect_build_jobs(settings, profile)
	defer delete(jobs)

	if len(jobs) == 0 do return

	// Warm source mtimes in parallel before the worker pool dispatches jobs, so
	// each job's needs_rebuild is a memo lookup rather than a fresh tree walk.
	roots: [dynamic]string
	defer delete(roots)
	for j in jobs do append(&roots, j.source_dir)
	append(&roots, "../../Engine/src/Core", "../../Engine/src/Shared")
	prefetch_source_mtimes(roots[:])

	stale: [dynamic]Build_Job
	defer delete(stale)
	for j in jobs {
		dll_rel := join_project_path(j.profile.output, fmt.tprintf("%s.dll", j.name))
		dll_abs, abs_err := filepath.abs(dll_rel, context.allocator)
		if abs_err == nil && needs_rebuild(j.source_dir, dll_abs) {
			append(&stale, j)
		}
		delete(dll_abs)
		delete(dll_rel)
	}

	if len(stale) == 0 {
		fmt.printfln("[build] %d components up to date", len(jobs))
		return
	}

	fmt.printfln("[build] compiling %d of %d component(s)", len(stale), len(jobs))
	run_build_jobs_parallel(stale, detect_parallelism())
}


// ============================================================================
// BUILD EXTENSIONS / PLUGINS (no-op stubs — modules/extensions/plugins
// are folded into build_modules via collect_build_jobs).
// ============================================================================
//
// Kept so the existing pre_build_* call sites continue to compile.
// Calling them is harmless: they just run build_modules a second time
// if invoked AFTER it, so pre_build_* should pick ONE of the three.
//
build_extensions :: proc(settings: ^Core.Project_Settings, profile: rbs.Profile) {
	_ = settings; _ = profile
}
build_plugins :: proc(settings: ^Core.Project_Settings, profile: rbs.Profile) {
	_ = settings; _ = profile
}


// ============================================================================
// COPY CONFIGURATION
// ============================================================================
//
// From:
//
//     Project/config
//
// To:
//
//     Project/bin/<Profile>/config
//
// Since RBS executes from:
//
//     Project/rbs
//
// the source path is:
//
//     ../config
//
// and the destination is relative to profile.output:
//
//     config
//

copy_project_config :: proc(profile: rbs.Profile) {
	output_config_dir := join_project_path(profile.output, "config")
	defer delete(output_config_dir)
	if mkdir_err := os.make_directory_all(output_config_dir); mkdir_err != nil {
		fatal(fmt.aprintf("ERROR: Failed to create config output directory:\n\n  %s\n  %v", output_config_dir, mkdir_err))
	}

	// Copy everything except project.toml; that one is rendered below with
	// entries this profile does not build disabled.
	entries, read_err := rbs.read_dir_entries_fast("../config", context.allocator)
	if read_err != nil {
		fatal(fmt.aprintf("ERROR: Failed to read project configuration:\n\n  ../config\n  %s", read_err))
	}
	defer {
		for e in entries do os.file_info_delete(e, context.allocator)
		delete(entries)
	}

	for e in entries {
		if e.name == "project.toml" do continue
		from := fmt.aprintf("../config/%s", e.name)
		to := fmt.aprintf("config/%s", e.name)
		err := rbs.copy(profile, from, to, overwrite = true)
		delete(from)
		delete(to)
		if err != nil {
			fatal(
				fmt.aprintf(
					"ERROR: Failed to copy project configuration:\n\n" +
					"  Source: ../config/%s\n" +
					"  Destination: %s/config/%s\n" +
					"  Error: %s",
					e.name,
					profile.output,
					e.name,
					err,
				),
			)
		}
	}

	write_profile_project_config(profile)

	if profile_is_headless(profile.output) {
		prepare_headless_output(profile)
	}
}

// prepare_headless_output keeps the headless output dir consistent with the
// profile: stale DLLs from an older build are removed and compiled shaders are
// dropped because no GPU module is built.
prepare_headless_output :: proc(profile: rbs.Profile) {
	if !profile_is_headless(profile.output) do return
	prune_headless_component_dlls(profile)
	// No GPU module is built, so compiled shaders are dead weight in the
	// server distribution. A fresh headless build never creates them; this
	// clears any left behind by an older build.
	remove_optional_dir(profile.output, "shaders")
}

// write_profile_project_config renders the copied project.toml so it matches
// the components this profile actually builds: Editor_Only entries are disabled
// in game/debug builds, Game_Only entries in editor builds, and headless skips
// GPU/UI/Editor entries. `required` is cleared alongside `enabled` because the
// runtime's validate_entry_list rejects a required-but-disabled entry.
write_profile_project_config :: proc(profile: rbs.Profile) {
	filtered := project_config

	filtered.modules = make([dynamic]Core.Component_Project_Entry, len(project_config.modules))
	defer delete(filtered.modules)
	for entry, i in project_config.modules {
		filtered.modules[i] = entry
		if !entry.enabled do continue
		src := resolve_module_source(entry.name)
		if should_build_module(entry.name, profile.output, src) do continue
		filtered.modules[i].enabled = false
		filtered.modules[i].required = false
	}

	filtered.extensions = make([dynamic]Core.Component_Project_Entry, len(project_config.extensions))
	defer delete(filtered.extensions)
	for entry, i in project_config.extensions {
		filtered.extensions[i] = entry
		if !entry.enabled do continue
		src := resolve_extension_source(entry.name)
		if should_build_extension(entry.name, profile.output, src) do continue
		filtered.extensions[i].enabled = false
		filtered.extensions[i].required = false
	}

	text := ProjectIO.render_project_settings_toml(filtered)
	defer delete(text)

	path := join_project_path(profile.output, "config/project.toml")
	defer delete(path)

	if existing, read_err := os.read_entire_file_from_path(path, context.allocator); read_err == nil {
		same := string(existing) == text
		delete(existing)
		if same do return
	}

	if write_err := os.write_entire_file(path, transmute([]byte)text); write_err != nil {
		fatal(fmt.aprintf("ERROR: Failed to write profile config:\n\n  %s\n  %v", path, write_err))
	}
}

// prune_headless_component_dlls removes DLLs that a previous build left in
// the headless output dir for components this profile no longer builds. The
// runtime already ignores them (project.toml disables them), but a server
// distribution should not ship GPU/UI/Editor binaries to begin with.
prune_headless_component_dlls :: proc(profile: rbs.Profile) {
	for m in project_config.modules {
		if !m.enabled do continue
		src := resolve_module_source(m.name)
		if src == "" do continue
		if should_build_module(m.name, profile.output, src) do continue
		remove_optional_dll(profile.output, m.name)
	}
	for e in project_config.extensions {
		if !e.enabled do continue
		src := resolve_extension_source(e.name)
		if src == "" do continue
		if should_build_extension(e.name, profile.output, src) do continue
		remove_optional_dll(profile.output, e.name)
	}
}

@(private)
remove_optional_dll :: proc(output, name: string) {
	path := join_project_path(output, fmt.tprintf("%s.dll", name))
	defer delete(path)
	if !os.exists(path) do return
	if rm_err := os.remove(path); rm_err != nil {
		fmt.eprintfln("  [warn] could not remove stale %s: %v", path, rm_err)
		return
	}
	fmt.printfln("  [remove] stale %s (not part of headless build)", path)
}

@(private)
remove_optional_dir :: proc(output, name: string) {
	path := join_project_path(output, name)
	defer delete(path)
	if !os.exists(path) do return
	if rm_err := os.remove_all(path); rm_err != nil {
		fmt.eprintfln("  [warn] could not remove stale %s: %v", path, rm_err)
		return
	}
	fmt.printfln("  [remove] stale %s (not part of headless build)", path)
}

copy_project_scripts :: proc(profile: rbs.Profile) {
	if !os.exists("../scripts") {
		fmt.eprintln("  [warn] ../scripts does not exist; skipping scripts copy.")
		return
	}

	err := rbs.copy(profile, "../scripts", "scripts")

	if err != nil {
		fatal(
			fmt.aprintf(
				"ERROR: Failed to copy project scripts:\n\n" +
				"  Source: ../scripts\n" +
				"  Destination: %s/scripts\n" +
				"  Error: %s",
				profile.output,
				err,
			),
		)
	}
}

copy_project_assets :: proc(profile: rbs.Profile) {
	if !sync_project_assets(profile, true) do fatal(fmt.aprintf("ERROR: Failed to copy the project asset trees into %s", profile.output))
}

// sync_project_assets mirrors the cooked (../import) and raw (../assets) trees
// into the profile output. Both copies are content-checked (size + mtime), so a
// watcher can call this repeatedly without rewriting unchanged payloads. When
// `prune` is set, destination files with no source counterpart are removed.
// Serialized because the live watcher and the post-build sync can overlap.
@(private)
ASSET_SYNC_MUTEX: sync.Mutex

@(private)
sync_project_assets :: proc(profile: rbs.Profile, prune: bool) -> bool {
	sync.mutex_lock(&ASSET_SYNC_MUTEX)
	defer sync.mutex_unlock(&ASSET_SYNC_MUTEX)

	ok := true
	if os.exists("../import") {
		if import_err := rbs.copy_parallel(profile, "../import", "import", prune = prune); import_err != nil {
			fmt.eprintfln("ERROR: Failed to copy the cooked asset tree:\n  Source: ../import\n  Destination: %s/import\n  Error: %s", profile.output, import_err)
			ok = false
		}
	}
	if os.exists("../assets") {
		if assets_err := rbs.copy_parallel(profile, "../assets", "assets", prune = prune); assets_err != nil {
			fmt.eprintfln("ERROR: Failed to copy project assets:\n  Source: ../assets\n  Destination: %s/assets\n  Error: %s", profile.output, assets_err)
			ok = false
		}
	}
	return ok
}

// ============================================================================
// LIVE ASSET WATCHER
// ============================================================================
//
// `rune run` keeps the runtime asset tree current while the program is alive,
// not just after it exits. The editor's Open Level reads the bin/<profile>
// copy, so a .bmap baked (or an asset re-cooked) while the editor is open must
// reach that copy before the user picks it.
//
// The watcher is a background thread that re-runs the same content-checked
// mirror the build uses. Unchanged files are skipped by size + mtime, so a
// tick over a 70 MB HDR costs a stat, not a copy.

// ASSET_WATCH_INTERVAL is the poll period. The sync walks both source trees
// (~4k files) doing a stat per file; at 750ms that is a constant metadata load
// while the engine or editor is running. 1.5s halves it and still feels instant
// when a baker writes a new asset.
ASSET_WATCH_INTERVAL :: 1500 * time.Millisecond

@(private)
Asset_Watch_State :: struct {
	mutex: sync.Mutex,
	stop:  bool,
}

@(private)
ASSET_WATCH_STATE: Asset_Watch_State

@(private)
asset_watch_stop_requested :: proc() -> bool {
	sync.mutex_lock(&ASSET_WATCH_STATE.mutex)
	defer sync.mutex_unlock(&ASSET_WATCH_STATE.mutex)
	return ASSET_WATCH_STATE.stop
}

@(private)
asset_watch_worker :: proc(profile: ^rbs.Profile) {
	context = runtime.default_context()
	for !asset_watch_stop_requested() {
		time.sleep(ASSET_WATCH_INTERVAL)
		if asset_watch_stop_requested() do break
		// No prune while the engine is live: just keep new/changed files in step.
		_ = sync_project_assets(profile^, false)
	}
}

// run_built_exe launches the compiled executable directly. `rune run` used
// to delegate to `odin run`, which recompiles and re-links the entry package on
// every invocation even when the cached executable was already current.
@(private)
run_built_exe :: proc(exe_path: string) {
	p, start_err := os.process_start({
		command = {exe_path},
		stdin   = os.stdin,
		stdout  = os.stdout,
		stderr  = os.stderr,
	})
	if start_err != nil {
		fmt.eprintfln("Failed to start %s: %v", exe_path, start_err)
		return
	}
	state, wait_err := os.process_wait(p)
	if wait_err != nil {
		fmt.eprintfln("Process %s failed: %v", exe_path, wait_err)
		return
	}
	if state.exit_code != 0 {
		fmt.eprintfln("Process %s exited with code: %d", exe_path, state.exit_code)
	}
}

// run_with_asset_watch builds when needed, then keeps the runtime asset tree
// current while the program is alive. Tool profiles have no runtime asset tree,
// so they run unwatched.
@(private)
run_with_asset_watch :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	if profile.output == ASSET_CONVERTER_OUTPUT_PATH {
		rbs.exec_odin_cmd(ctx, .Run, profile)
		return
	}

	if build_cached(ctx, profile) != nil do os.exit(1)

	sync.mutex_lock(&ASSET_WATCH_STATE.mutex)
	ASSET_WATCH_STATE.stop = false
	sync.mutex_unlock(&ASSET_WATCH_STATE.mutex)

	// Thread entry arguments must fit in a few machine words; a pointer does.
	profile_local := profile
	watch := thread.create_and_start_with_poly_data(&profile_local, asset_watch_worker)
	defer {
		sync.mutex_lock(&ASSET_WATCH_STATE.mutex)
		ASSET_WATCH_STATE.stop = true
		sync.mutex_unlock(&ASSET_WATCH_STATE.mutex)
		thread.join(watch)
		thread.destroy(watch)
	}

	exe_name := fmt.tprintf("%s%s", profile.name, exe_ext_for(profile))
	exe_path := join_project_path(profile.output, exe_name)
	defer delete(exe_path)
	run_built_exe(exe_path)
}


// ============================================================================
// NATIVE RUNTIME LIBRARIES (SDL3.dll)
// ============================================================================
//
// Modules built against `vendor:sdl3` link against `SDL3.lib` at build
// time, but at runtime the resulting DLL has a soft dependency on
// `SDL3.dll`. The Windows DLL loader searches:
//   1. The directory of the loaded module (bin/<config>/)
//   2. The current working directory
//   3. System directories + PATH
//
// Running the engine from the project root with CWD != bin/<config>
// makes #1 miss and #2 unreliable. The safest fix is to deploy SDL3.dll
// into the profile output directory alongside the built engine binary.
//
// On Linux/macOS `vendor:sdl3` links against `system:SDL3` (no DLL to
// copy), so this step is a no-op there.

// find_odin_root locates the Odin installation by running `odin root`
// and reading stdout. Returns "" on failure. Prefer the ODIN_ROOT env
// var if set (some CI / package managers set it explicitly).
@(private)
find_odin_root :: proc() -> string {
	if env_root, ok := os.lookup_env_alloc("ODIN_ROOT", context.allocator); ok {
		defer delete(env_root)
		root := strings.trim_space(env_root)
		if len(root) > 0 do return strings.clone(root, context.allocator)
	}

	// Look for the odin binary on PATH first: its directory is the install root
	// on the standard layouts, so the common case avoids spawning `odin root`.
	if probe_path, ok := os.lookup_env_alloc("PATH", context.allocator); ok {
		defer delete(probe_path)
		sep_buf := [1]u8{u8(os.Path_List_Separator)}
		sep := string(sep_buf[:])
		exe_name := "odin"
		when ODIN_OS == .Windows {
			exe_name = "odin.exe"
		}
		parts := strings.split(probe_path, sep)
		defer delete(parts)
		for dir in parts {
			if len(dir) == 0 do continue
			candidate, jerr := filepath.join({dir, exe_name}, context.allocator)
			if jerr != nil do continue
			found := os.exists(candidate)
			delete(candidate)
			if !found do continue
			root, jerr2 := filepath.join({dir, "core"}, context.allocator)
			if jerr2 != nil do continue
			has_core := os.is_dir(root)
			delete(root)
			if has_core do return strings.clone(dir, context.allocator)
		}
	}

	stdout_r, stdout_w, _ := os.pipe()
	defer os.close(stdout_r)

	p, start_err := os.process_start({
		command = {"odin", "root"},
		stdout  = stdout_w,
	})
	if start_err != nil do return ""

	state, _ := os.process_wait(p)
	os.close(stdout_w)
	if state.exit_code != 0 do return ""

	buf: [4096]u8
	n, read_err := os.read(stdout_r, buf[:])
	if read_err != nil || n <= 0 do return ""

	// `odin root` prints the path with a trailing newline; strip it. Clone so the
	// returned string does not point into this stack buffer.
	return strings.clone(strings.trim_space(string(buf[:n])), context.allocator)
}

// copy_file_if_different copies src to dst only when the destination is missing
// or has a different size/mtime. The destination keeps the source mtime so
// subsequent builds skip the copy.
@(private)
copy_file_if_different :: proc(src, dst: string) -> (copied: bool, err: os.Error) {
	src_info, src_err := os.stat(src, context.allocator)
	if src_err != nil do return false, src_err
	defer os.file_info_delete(src_info, context.allocator)

	if dst_info, dst_err := os.stat(dst, context.allocator); dst_err == nil {
		same := dst_info.size == src_info.size &&
			dst_info.modification_time == src_info.modification_time
		os.file_info_delete(dst_info, context.allocator)
		if same do return false, nil
	}

	if copy_err := os.copy_file(dst, src); copy_err != nil do return false, copy_err
	_ = os.chtimes(dst, src_info.modification_time, src_info.modification_time)
	return true, nil
}

// copy_sdl3_runtime copies SDL3.dll from `<odin_root>/vendor/sdl3/` to
// `<profile.output>/`. Silently no-ops if the source file doesn't
// exist (e.g. platforms where SDL3 is system-linked rather than
// vendored). Logs a warning and returns on copy failure so a missing
// DLL doesn't fail the build outright.
copy_sdl3_runtime :: proc(profile: rbs.Profile) {
	root := find_odin_root()
	if len(root) == 0 {
		fmt.eprintln("  [warn] could not locate Odin root (ODIN_ROOT / `odin root` failed); SDL3.dll not deployed")
		return
	}
	defer delete(root)

	src_path: string
	src_path, _ = filepath.join({root, "vendor", "sdl3", "SDL3.dll"}, context.allocator)
	defer delete(src_path)

	if !os.exists(src_path) {
		// Not all Odin installs ship the sdl3 vendor directory (e.g.
		// older builds, custom installs). On Linux/macOS the SDL3
		// binding links via system:SDL3 so there's nothing to copy.
		return
	}

	dst_path: string
	dst_path, _ = filepath.join({profile.output, "SDL3.dll"}, context.allocator)
	defer delete(dst_path)

	if _, copy_err := copy_file_if_different(src_path, dst_path); copy_err != nil {
		fmt.eprintf("  [warn] failed to copy SDL3.dll (%s -> %s): %s\n", src_path, dst_path, copy_err)
	}
}

// gns_native_library_name returns the platform GameNetworkingSockets shared
// library filename deployed next to the engine binary.
@(private)
gns_native_library_name :: proc() -> string {
	when ODIN_OS == .Windows do return "GameNetworkingSockets.dll"
	else when ODIN_OS == .Darwin do return "libGameNetworkingSockets.dylib"
	else do return "libGameNetworkingSockets.so"
}

// copy_gns_runtime deploys GameNetworkingSockets from BF_GNS_LIBRARY, the
// BF_ENet native/ directory or the module directory into profile.output. A
// missing library is reported clearly; the runtime also fails with an explicit
// message when GNS is requested and the library is absent.
copy_gns_runtime :: proc(profile: rbs.Profile) {
	lib_name := gns_native_library_name()
	candidates: [dynamic]string
	defer {
		for candidate in candidates do delete(candidate, context.allocator)
		delete(candidates)
	}

	if env_path, has_env := os.lookup_env_alloc("BF_GNS_LIBRARY", context.allocator); has_env && len(env_path) > 0 {
		if os.exists(env_path) {
			append(&candidates, strings.clone(env_path, context.allocator))
		}
		delete(env_path, context.allocator)
	}

	path_a, _ := filepath.join({ENGINE_MODULES_PATH, "BF_ENet", "native", lib_name}, context.allocator)
	defer delete(path_a, context.allocator)
	path_b, _ := filepath.join({ENGINE_MODULES_PATH, "BF_ENet", lib_name}, context.allocator)
	defer delete(path_b, context.allocator)
	path_c, _ := filepath.join({PROJECT_MODULES_PATH, "BF_ENet", "native", lib_name}, context.allocator)
	defer delete(path_c, context.allocator)
	paths := [?]string{path_a, path_b, path_c}
	for path in paths {
		if len(path) > 0 && os.exists(path) do append(&candidates, strings.clone(path, context.allocator))
	}

	src := ""
	for candidate in candidates {
		if os.exists(candidate) {
			src = candidate
			break
		}
	}
	if len(src) == 0 {
		fmt.printfln("  [warn] %s not found (place it in BF_ENet/native/ or set BF_GNS_LIBRARY)", lib_name)
		return
	}
	dst, dst_err := filepath.join({profile.output, lib_name}, context.allocator)
	if dst_err != nil do return
	defer delete(dst, context.allocator)
	if _, copy_err := copy_file_if_different(src, dst); copy_err != nil {
		fmt.eprintf("  [warn] failed to copy %s (%s -> %s): %s\n", lib_name, src, dst, copy_err)
	}
}


// ============================================================================
// VERIFY MANIFESTS
// ============================================================================
//
// Runs `rbs manifest codegen --check` semantics: every package on disk
// must produce a <PackageName>.toml that matches what its IDENTITY/
// DEPENDENCIES blocks declare. Fails the build if anything is stale or
// missing.

verify_manifests :: proc() {
    if rbs.manifest_codegen_run_check() != 0 {
        fatal(
            "ERROR: Manifest check failed. Run `rune manifest` to regenerate, " +
            "or fix the offending IDENTITY/DEPENDENCIES blocks before building.",
        )
    }
}


// ============================================================================
// SEED DEFAULT PROJECT CONFIG
// ============================================================================
//
// When Project/config/project.toml is missing, write one based on Core's
// already-populated defaults. The default injection happens ONCE — in
// load_project_config when it detects the missing file. This proc only
// persists what is already in GLOBAL_PROJECT_SETTINGS; calling inject
// again here would double the default module/extension/plugin entries.
//
// Core's render_project_settings_toml helper is the canonical writer; we
// just provide the path plumbing here.
//
seed_default_project_config :: proc() {
    if os.exists(PROJECT_CONFIG_PATH) do return

    fmt.println("")
    fmt.println("--------------------------------------------------")
    fmt.println("Seeding default project configuration")
    fmt.println("--------------------------------------------------")

    // os.write_entire_file only creates the file itself; we ensure the
    // parent dir (Project/config/) exists here. os.make_directory_all is
    // a no-op if the path already exists.
    if mkdir_err := os.make_directory_all("../config"); mkdir_err != nil {
        log.warnf("Could not create ../config: %v", mkdir_err)
        return
    }

    toml_text := ProjectIO.render_project_settings_toml(Core.project_settings_get()^)
    defer delete(toml_text)

    if write_err := os.write_entire_file(PROJECT_CONFIG_PATH, transmute([]byte)toml_text); write_err != nil {
        log.warnf("Could not write default %s: %v", PROJECT_CONFIG_PATH, write_err)
        return
    }
    fmt.printfln("  Wrote default project configuration to %s", PROJECT_CONFIG_PATH)
}


// canonicalize_project_config rewrites project.toml in the canonical
// format produced by Core.render_project_settings_toml.
//
// The file is only rewritten when the canonical text differs from what
// is on disk, so a build never touches an up-to-date file. This keeps
// the committed project.toml in the current schema (including the
// [asset_pipeline] section) without every tool having to migrate it.
canonicalize_project_config :: proc() {
    if !os.exists(PROJECT_CONFIG_PATH) do return

    existing, read_err := os.read_entire_file(PROJECT_CONFIG_PATH, context.allocator)
    if read_err != nil do return
    defer delete(existing)

    canonical := ProjectIO.render_project_settings_toml(Core.project_settings_get()^)
    defer delete(canonical)

    if string(existing) == canonical do return

    if write_err := os.write_entire_file(PROJECT_CONFIG_PATH, transmute([]byte)canonical); write_err != nil {
        log.warnf("Could not rewrite %s: %v", PROJECT_CONFIG_PATH, write_err)
        return
    }
    fmt.printfln("  Rewrote %s in the canonical format", PROJECT_CONFIG_PATH)
}


// ============================================================================
// CLEANUP BUILD ARTIFACTS (post-build)
// ============================================================================
//
// Windows MSVC linker emits four files per DLL build:
//
//     <name>.dll   - the dynamic library (KEEP: loaded at runtime)
//     <name>.exp   - exports file        (REMOVE: build-time only)
//     <name>.lib   - import library      (REMOVE: build-time only;
//                                          the exe already linked it)
//     <name>.pdb   - debug symbols       (REMOVE: not shipped in
//                                          shipped builds; keeping it
//                                          bloats the output dir)
//
// The exe itself also produces a .pdb; we strip that too. .dll files
// are the only runtime-relevant artifact and are preserved.
//
// On Linux/macOS these extensions never appear, so the cleanup is a
// no-op there.
//
// Best-effort: a locked file (e.g. a debugger holding a .pdb open)
// logs a warning and is skipped. The build succeeds either way.
//
// Registered as a post_build_step for every profile via main().
//

CLEANUP_TARGET_EXTS :: []string{".exp", ".pdb", ".lib"}

cleanup_bin :: proc(profile: rbs.Profile) {
	if !os.exists(profile.output) do return

	removed, failed: int
	cleanup_walk(profile.output, &removed, &failed)

	if removed > 0 {
		fmt.printfln("  [clean] removed %d build artifact(s)", removed)
	}
	if failed > 0 {
		fmt.eprintfln(
			"  [warn] %d file(s) could not be removed (likely in use).",
			failed,
		)
	}
}

// cleanup_walk recursively deletes every regular file under `dir`
// whose extension matches CLEANUP_TARGET_EXTS. Subdirectories are
// descended into so e.g. a future bin/<config>/intermediate/*.pdb
// would still be cleaned. Removed files are logged one per line;
// failures (locked file, permission denied) are logged as warnings.
@(private)
cleanup_walk :: proc(dir: string, removed, failed: ^int) {
	// Windows UTF-16 quirk: resolve to absolute before read_dir so
	// the returned names are not garbled (see walk_max_source_mtime).
	abs_dir, abs_err := filepath.abs(dir, context.allocator)
	if abs_err != nil do return
	defer delete(abs_dir)

	entries, err := rbs.read_dir_entries_fast(abs_dir, context.allocator)
	if err != nil do return
	defer {
		for e in entries {
			os.file_info_delete(e, context.allocator)
		}
		delete(entries)
	}

	for e in entries {
		full, jerr := filepath.join({abs_dir, e.name}, context.allocator)
		if jerr != nil do continue

		#partial switch e.type {
		case .Directory:
			cleanup_walk(full, removed, failed)
		case .Regular:
			ext := filepath.ext(e.name)
			match := false
			for t in CLEANUP_TARGET_EXTS do if ext == t { match = true; break }
			if !match do break

			if rm_err := os.remove(full); rm_err != nil {
				fmt.eprintfln("  [warn] could not remove %s: %v", full, rm_err)
				failed^ += 1
			} else {
				removed^ += 1
			}
		case .Symlink, .Named_Pipe, .Socket, .Block_Device, .Character_Device, .Undetermined:
			// not relevant for cleanup
		}
		delete(full)
	}
}

// post_build_cleanup_bin adapts cleanup_bin to the
// `proc(ctx, profile)` signature that rbs.add_post_build_step
// requires. Registered once in main(); fires after every odin
// build/run for every profile.
post_build_cleanup_bin :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx
	cleanup_bin(profile)

	// The runtime asset tree is refreshed AFTER the build so the
	// executable always serves the freshly cooked assets. The cached
	// path calls copy_project_assets directly as well, so a build that
	// changed nothing still re-syncs the asset tree with the source tree.
	copy_project_assets(profile)
}


// ============================================================================
// DEBUG PRE-BUILD
// ============================================================================

pre_build_debug :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx

	seed_default_project_config()
	canonicalize_project_config()

	verify_manifests()

	// build_modules is now the unified dispatcher (modules +
	// extensions + plugins all flow through the parallel pool). The
	// legacy build_extensions/build_plugins entry points are kept as
	// no-ops for source compatibility.
	build_modules(&project_config, profile)

	compile_shaders(profile)

	copy_project_config(profile)

	copy_project_scripts(profile)

	copy_sdl3_runtime(profile)

	copy_gns_runtime(profile)
}


// ============================================================================
// EDITOR PRE-BUILD
// ============================================================================

pre_build_editor :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx

	seed_default_project_config()

	verify_manifests()

	ensure_asset_converter_tool()

	build_modules(&project_config, profile)

	build_extensions(&project_config, profile)

	build_plugins(&project_config, profile)

 	compile_shaders(profile)

	copy_project_config(profile)

	copy_project_scripts(profile)

	copy_sdl3_runtime(profile)

	copy_gns_runtime(profile)
}


// ============================================================================
// RELEASE PRE-BUILD
// ============================================================================

pre_build_release :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx

	seed_default_project_config()

	verify_manifests()

	// build_modules is now the unified dispatcher (modules +
	// extensions + plugins all flow through the parallel pool). The
	// legacy build_extensions/build_plugins entry points are kept as
	// no-ops for source compatibility.
	build_modules(&project_config, profile)

	// Headless has no GPU module, so shader compilation is dead work on the
	// server target.
	if !profile_is_headless(profile.output) {
		compile_shaders(profile)
	}

	copy_project_config(profile)

	copy_project_scripts(profile)

	copy_sdl3_runtime(profile)

	copy_gns_runtime(profile)
}


// ============================================================================
// PRE-BUILD DISPATCH
// ============================================================================

pre_build :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	switch profile.output {
	case DEBUG_OUTPUT_PATH:
		pre_build_debug(ctx, profile)

	case EDITOR_OUTPUT_PATH:
		pre_build_editor(ctx, profile)

	case RELEASE_OUTPUT_PATH:
		pre_build_release(ctx, profile)

	case HEADLESS_OUTPUT_PATH, HEADLESS_LINUX_OUTPUT_PATH:
		// Headless reuses the release pipeline (game modules, no editor).
		// The scheduler additionally drops .GPU systems via BF_HEADLESS.
		pre_build_release(ctx, profile)

	case ASSET_CONVERTER_OUTPUT_PATH:
		// Both ASSET_CONVERTER and BMAP_BAKER live in
		// ASSET_CONVERTER_OUTPUT_PATH. Dispatch on profile.name.
		switch profile.name {
		case "asset_converter":
			pre_build_asset_converter(ctx, profile)
		case "bmap_baker":
			pre_build_bmap_baker(ctx, profile)
		case "texture_baker":
			pre_build_texture_baker(ctx, profile)
		case:
			pre_build_asset_converter(ctx, profile)
		}

	case:
		fatal(fmt.aprintf("ERROR: Unknown build profile: %s", profile.output))
	}
}


// ============================================================================
// ASSET CONVERTER PRE-BUILD
// ============================================================================
//
// Builds Engine/src/Tools/asset_converter (offline glTF -> .bmesh
// conversion). Does NOT touch the engine runtime.
// See Project/rbs/asset_converter_build.odin for the tool pipeline.
//
pre_build_asset_converter :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx
	build_asset_converter(profile)
}


// ============================================================================
// BMAP BAKER PRE-BUILD
// ============================================================================
//
// Builds Engine/src/Tools/bmap_baker (offline GLTF -> .bmap
// converter). Statically links Core + BF_MapDB. See
// Project/rbs/bmap_baker_build.odin for the build pipeline.
//
pre_build_bmap_baker :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx
	build_bmap_baker(profile)
}


// ============================================================================
// TEXTURE BAKER PRE-BUILD
// ============================================================================
//
// Builds Engine/src/Tools/texture_baker (offline PNG -> .btex / .bmat
// converter). Statically links Core for project settings; see
// Project/rbs/texture_baker_build.odin for the build pipeline.
//
pre_build_texture_baker :: proc(ctx: rbs.Context, profile: rbs.Profile) {
	_ = ctx
	build_texture_baker(profile)
}


// ============================================================================
// MAIN
// ============================================================================

main :: proc() {
	context.logger = log.create_console_logger()

	// ------------------------------------------------------------------------
	// PROJECT ROOT
	// ------------------------------------------------------------------------
	//
	// rune.exe always lives at the root of the project directory, alongside
	// rbs/, config/, modules/, etc. All relative paths in this file are
	// written from the rbs/ subdirectory (so `../` is the project root and
	// `../../` is the engine root). Resolve the executable directory and
	// chdir into <project_root>/rbs/ so those paths stay valid regardless of
	// the project's folder name or where the user invoked rune from.
	//
	exe_dir, exe_err := os.get_executable_directory(context.allocator)
	if exe_err == nil {
		build_dir, join_err := filepath.join({exe_dir, "rbs"}, context.allocator)
		delete(exe_dir)
		if join_err == nil {
			if chdir_err := os.chdir(build_dir); chdir_err != nil {
				log.warnf(
					"Could not chdir to project build directory (%s): %s",
					build_dir,
					chdir_err,
				)
			}
			delete(build_dir)
		} else {
			log.warnf("Could not resolve build directory path: %s", join_err)
		}
	} else {
		log.warnf("Could not determine executable directory: %s", exe_err)
	}

	// ------------------------------------------------------------------------
	// RBS context
	// ------------------------------------------------------------------------
	ctx := rbs.init_context()
	defer rbs.dispose_context(ctx)

	// ------------------------------------------------------------------------
	// Load project configuration
	// ------------------------------------------------------------------------
	project_config = load_project_config()

	// Free the dynamic arrays owned by Core.Project_Settings at exit. Safe to
	// call on the zero-value returned by the .None / failed-read paths.
	defer cleanup_project_config(&project_config)
	defer save_package_import_cache()

	// ========================================================================
	// DEBUG PROFILE
	// ========================================================================
	rbs.add_profile(
		&ctx,
		"DEBUG",
		{
			entry = "..",
			flags = "-vet -debug",
			mode = .Executable,
			name = fmt.aprintf("%s - Debug", project_config.project_name),
			output = DEBUG_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	// ========================================================================
	// EDITOR PROFILE
	// ========================================================================

	rbs.add_profile(
		&ctx,
		"EDITOR",
		{
			entry = "..",
			flags = "-vet -debug -define:RUN_EDITOR=true",
			mode = .Executable,
			name = fmt.aprintf("%s - Editor", project_config.project_name),
			output = EDITOR_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	// ========================================================================
	// RELEASE PROFILE
	// ========================================================================

	rbs.add_profile(
		&ctx,
		"RELEASE",
		{
			entry = "..",
			flags = "-vet -o:speed",
			mode = .Executable,
			name = project_config.project_name,
			output = RELEASE_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	// ========================================================================
	// HEADLESS PROFILE (host)
	// ========================================================================
	//
	// Same executable with -define:BF_HEADLESS=true. Core's scheduler drops every
	// system flagged .GPU (BF_GPU.SceneExtract.*, Render_Upload, Render_Submit,
	// FramePresent) from the DAG before it is compiled. Builds/runs on the host so
	// the headless path can be exercised on a workstation.
	//
	// Usage: rune run HEADLESS
	//
	rbs.add_profile(
		&ctx,
		"HEADLESS",
		{
			entry = "..",
			flags = "-vet -o:speed -define:BF_HEADLESS=true",
			mode = .Executable,
			// Keep the output name free of spaces: rbs joins argv through bash on
			// Linux, where an embedded space would split the -out: argument.
			name = "Headless",
			output = HEADLESS_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	// ========================================================================
	// HEADLESS_LINUX PROFILE (future server target)
	// ========================================================================
	//
	// The deployable headless server: -target:linux_amd64 with the same
	// -define:BF_HEADLESS=true, so GPU systems are compiled out of the DAG.
	// Odin cannot cross-link to Linux from Windows; build this on a Linux host
	// (or CI runner).
	//
	// Usage: rune build HEADLESS_LINUX
	//
	rbs.add_profile(
		&ctx,
		"HEADLESS_LINUX",
		{
			entry = "..",
			flags = "-vet -o:speed -define:BF_HEADLESS=true",
			mode = .Executable,
			name = "BFServer",
			output = HEADLESS_LINUX_OUTPUT_PATH,
			arch = .amd64,
			os = .Linux,
		},
	)

	// ========================================================================
	// ASSET_CONVERTER PROFILE
	// ========================================================================
	//
	// Build the asset conversion tool (Engine/src/Tools/asset_converter).
	// Not part of the engine runtime -- used at import time. Building it
	// requires MSVC (cl.exe) on Windows because meshoptimizer is a C++
	// library. See Project/rbs/asset_converter_build.odin.
	//
	rbs.add_profile(
		&ctx,
		"ASSET_CONVERTER",
		{
			entry = ASSET_CONVERTER_PACKAGE,
			flags = "-debug",
			mode = .Executable,
			name = "asset_converter",
			output = ASSET_CONVERTER_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	// ========================================================================
	// BMAP_BAKER profile (Engine/src/Tools/bmap_baker)
	// ========================================================================
	//
	// Offline GLTF -> .bmap conversion. Output lands in the same dir
	// as the asset_converter (../bin/Tools). Run with
	//     rune bake <gltf_path> <bmap_path> [--name=<map_name>]
	// after a one-time `rune build BMAP_BAKER`.
	//
	rbs.add_profile(
		&ctx,
		"BMAP_BAKER",
		{
			entry = BMAP_BAKER_PACKAGE,
			flags = "-vet -vet-packages:main -debug",
			mode = .Executable,
			name = "bmap_baker",
			output = ASSET_CONVERTER_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	// ========================================================================
	// TEXTURE_BAKER profile (Engine/src/Tools/texture_baker)
	// ========================================================================
	//
	// Offline PNG -> .btex / .bmat conversion. Reads every PNG in
	// `<gltf_dir>/textures/` and writes one .btex per PNG plus one
	// master `materials.bmat` that groups them by the slot-suffix
	// naming convention. Output lands alongside the asset_converter
	// and bmap_baker in `../bin/Tools`. Run with
	//     rune build TEXTURE_BAKER
	//     texture_baker.exe <gltf_dir> <output_dir>
	// (or wire a dedicated `rune bake-textures` command in the future).
	//
	rbs.add_profile(
		&ctx,
		"TEXTURE_BAKER",
		{
			entry = TEXTURE_BAKER_PACKAGE,
			flags = "-vet -debug",
			mode = .Executable,
			name = "texture_baker",
			output = ASSET_CONVERTER_OUTPUT_PATH,
			arch = ODIN_ARCH,
			os = ODIN_OS,
		},
	)

	switch CONFIG_STATE {
	case .None:
		log.warn("Starting engine without project.toml..")
		return
	case .Failed:
		log.error(
			"Failed to load project configuration, please check your project.toml file format.",
		)
		log.destroy_console_logger(context.logger)
		os.exit(1)
	case .Loaded:
		// Configuration loaded; commands print their own concise status.
	}

	// ========================================================================
	// PRE-BUILD
	// ========================================================================
	rbs.add_pre_build_step(&ctx, pre_build)

	// ========================================================================
	// POST-BUILD
	// ========================================================================
	//
	// Strip Windows MSVC linker artifacts (.exp, .pdb, .lib) from the
	// profile output dir after every odin build/run. Runs once per
	// profile invocation, after pre_build and after odin.
	//
	rbs.add_post_build_step(&ctx, post_build_cleanup_bin)

	// ========================================================================
	// DEFAULT RUN COMMAND
	// ========================================================================
	rbs.add_command(&ctx, "", proc(ctx: rbs.Context, profile: rbs.Profile) {
		run_with_asset_watch(ctx, profile)
	})

	// ========================================================================
	// RUN COMMAND
	// ========================================================================
	rbs.add_command(&ctx, "run", proc(ctx: rbs.Context, profile: rbs.Profile) {
		run_with_asset_watch(ctx, profile)
	})
	// ========================================================================
	// BUILD COMMAND
	// ========================================================================

	rbs.add_command(&ctx, "build", proc(ctx: rbs.Context, profile: rbs.Profile) {
		if build_cached(ctx, profile) != nil do os.exit(1)
	})

	// ========================================================================
	// TEST COMMAND (CI hook)
	// ========================================================================
	//
	// `rune test` runs every package listed in test_runner.odin through
	// `odin test` and exits non-zero if any package fails. It deliberately skips
	// the module/DLL pre-build: the test packages compile directly.
	//
	// Usage: rune test
	//
	rbs.add_command(&ctx, "test", proc(ctx: rbs.Context, profile: rbs.Profile) {
		_ = ctx
		_ = profile
		if !run_tests() do os.exit(1)
	})

// ========================================================================
	// MANIFEST COMMAND
	// ========================================================================
	//
	// `rbs manifest` walks Engine/src/Modules, Engine/src/Extensions, and
	// Project/Plugins, extracts the IDENTITY/DEPENDENCIES/TARGETS blocks
	// from each package's .odin source, and emits <PackageName>.toml next
	// to the source.
	//
	// Usage:
	//     rune manifest                       # generate everything
	//     rune manifest Bifrost_Renderer      # one package, relative path
	//     rune manifest --check               # exit 1 if any manifest is stale
	//
	rbs.add_command(&ctx, "manifest", proc(ctx: rbs.Context, profile: rbs.Profile) {
		rbs.manifest_codegen_run(ctx, profile)
	})

	// ========================================================================
	// SHADERS COMMAND
	// ========================================================================
	//
	// `rune shaders` runs only the shader compile pipeline (GLSL -> SPIR-V
	// under <profile.output>/shaders/). The other module/extension/plugin
	// builds are skipped - useful when iterating on shaders while the rest
	// of the build chain is broken upstream.
	//
	// Usage:
	//     rune shaders       # uses default profile (DEBUG)
	//     rune shaders DEBUG
	//
	rbs.add_command(&ctx, "shaders", proc(ctx: rbs.Context, profile: rbs.Profile) {
		_ = ctx
		// Make sure the output directory exists so glslangValidator can
		// write into it.
		if mk_err := os.make_directory_all(profile.output); mk_err != nil {
			log.warnf("Could not create %s: %s", profile.output, mk_err)
		}
		run_shaders_only(profile)
	})

	// ========================================================================
	// BAKE COMMAND (BMAP_BAKER)
	// ========================================================================
	//
	// `rune bake` builds (if needed) + runs the offline bmap_baker
	// tool against a GLTF source. Forwards everything after the
	// profile name straight to the binary so callers can use the
	// tool's native CLI.
	//
	// Usage:
	//     rune bake BMAP_BAKER <gltf_path> <bmap_path> [--name=<map_name>]
	//
	rbs.add_command(&ctx, "bake", proc(ctx: rbs.Context, profile: rbs.Profile) {
		_ = ctx
		exe_path, _ := filepath.join({profile.output, "bmap_baker.exe"}, context.allocator)
		defer delete(exe_path)

		// Auto-build if the binary is missing. Mirrors build_cached's
		// "needs_rebuild" heuristic for the bake tool's output binary.
		if !os.exists(exe_path) {
			fmt.printfln("[bake] %s missing; building", exe_path)
			build_bmap_baker(profile)
		}

		// Forward any extra CLI args after the profile name.
		// os.args: [rune.exe, "bake", "BMAP_BAKER", <gltf>, <bmap>, --name=...]
		forward_args: [dynamic]string
		defer delete(forward_args)
		append(&forward_args, exe_path)
		for arg, i in os.args {
			if i < 3 do continue // skip exe, cmd, profile
			append(&forward_args, arg)
		}

		if len(forward_args) < 3 {
			fmt.eprintln("usage: rune bake BMAP_BAKER <gltf_path> <bmap_path> [--name=<map_name>]")
			os.exit(2)
		}

		cmd_str := strings.join(forward_args[:], " ")
		fmt.printfln("[bake] %s", cmd_str)
		if !run_cmd(cmd_str) {
			os.exit(1)
		}
	})

	// ========================================================================
	// BAKE-TEXTURES COMMAND (TEXTURE_BAKER)
	// ========================================================================
	//
	// `rune bake-textures` builds (if needed) + runs the offline
	// texture_baker tool against a GLTF source. Forwards everything
	// after the profile name straight to the binary so callers can
	// use the tool's native CLI.
	//
	// Usage:
	//     rune bake-textures TEXTURE_BAKER <gltf_dir> <output_dir>
	//
	rbs.add_command(&ctx, "bake-textures", proc(ctx: rbs.Context, profile: rbs.Profile) {
		_ = ctx
		exe_path, _ := filepath.join({profile.output, "texture_baker.exe"}, context.allocator)
		defer delete(exe_path)

		if !os.exists(exe_path) {
			fmt.printfln("[bake-textures] %s missing; building", exe_path)
			build_texture_baker(profile)
		}

		forward_args: [dynamic]string
		defer delete(forward_args)
		append(&forward_args, exe_path)
		for arg, i in os.args {
			if i < 3 do continue
			append(&forward_args, arg)
		}

		if len(forward_args) < 3 {
			fmt.eprintln("usage: rune bake-textures TEXTURE_BAKER <gltf_dir> <output_dir>")
			os.exit(2)
		}

		cmd_str := strings.join(forward_args[:], " ")
		fmt.printfln("[bake-textures] %s", cmd_str)
		if !run_cmd(cmd_str) {
			os.exit(1)
		}
	})

	// ========================================================================
	// PROCESS CLI
	// ========================================================================
	rbs.process(ctx)
	log.destroy_console_logger(context.logger)
}
