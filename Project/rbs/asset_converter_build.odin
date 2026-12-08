// Project/rbs/asset_converter_build.odin
//
// Build pipeline for the asset_converter tool
// (Engine/src/Tools/asset_converter/).
//
// Responsibilities:
//   1. Compile zeux/meshoptimizer (C++) into a static lib that the
//      asset_converter links against. This requires MSVC (cl.exe).
//      On platforms without MSVC the step warns and skips; the tool
//      will then fail to link until MSVC is available.
//   2. Invoke `odin build` for the asset_converter package, writing
//      the binary into <profile.output>.
//
// The asset_converter does NOT consume any engine module - it links
// only Core (for project settings) plus its own dependencies
// (gltf, meshoptimizer).

package build

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

import "../../Engine/src/Tools/rbs"

ASSET_CONVERTER_PACKAGE :: "../../Engine/src/Tools/asset_converter"

// MESHOPT_BUILD_FLAGS records the cl.exe flags used to compile the
// vendored meshoptimizer C++ source. Two flags matter for the link:
//
//   /MD     - dynamic CRT (matches Odin's default). /MT would emit
//             LNK4098 + LNK4286 for `_wassert` because the linker
//             would mix defaultlibs from two CRTs.
//   /D NDEBUG
//           - mandatory. cl.exe defaults to _DEBUG=1, which turns
//             <assert.h>'s `assert()` into `_wassert` (a CRT debug
//             helper). meshoptimizer uses `assert()` for invariants
//             in many TUs; with NDEBUG those expand to no-ops, so
//             no `_wassert` reference survives into the .lib.
//             Without NDEBUG every TU emits `_wassert` and Odin
//             (which links the release CRT) flags it as unresolved.
//
// Any change to these flags invalidates the cached lib via the
// sentinel file written next to meshoptimizer.lib - see
// meshopt_cache_valid below.
MESHOPT_BUILD_FLAGS :: "/c /EHsc /O2 /Ob2 /std:c++17 /MD /D NDEBUG"
MESHOPT_LIB_PATH        :: "../../Engine/src/dependencies/meshoptimizer/meshoptimizer.lib"
MESHOPT_SRC_DIR         :: "../../Engine/src/dependencies/meshoptimizer/src"

// build_asset_converter is invoked from pre_build_asset_converter in
// rbs.odin. It runs the full tool build pipeline:
//
//   - compile meshopt C++ source -> static lib
//   - build the asset_converter Odin binary
build_asset_converter :: proc(profile: rbs.Profile) {
	fmt.println("")
	fmt.println("--------------------------------------------------")
	fmt.println("Building asset_converter")
	fmt.println("--------------------------------------------------")

	if !os.exists(profile.output) {
		if mk_err := os.make_directory_all(profile.output); mk_err != nil {
			fmt.eprintf("  [fail] could not create %s: %v\n", profile.output, mk_err)
			return
		}
	}

	// 1. meshoptimizer static lib.
	compile_meshoptimizer_static_lib(profile)

	// 2. Odin binary.
	build_asset_converter_binary(profile)
}

// compile_meshoptimizer_static_lib compiles the vendored meshopt C++
// source into a Windows static library (lib). On non-Windows the
// step is skipped (the binding expects libmeshoptimizer.a / .so).
//
// Returns true when the lib is current (freshly built or already
// up to date), false when a stale lib could not be refreshed.
// We invoke cl.exe directly via os.process_start. When cl.exe is not
// on PATH (no MSVC / VS Build Tools installed) the step warns and
// returns; the odin build will then surface a link error and the
// user can install MSVC.
@(private)
compile_meshoptimizer_static_lib :: proc(profile: rbs.Profile) -> bool {
	when ODIN_OS != .Windows {
		fmt.println("  [skip] meshopt static-lib build: only Windows is wired (cl.exe)")
		return true
	}
	else {
		lib_path, _ := filepath.abs(MESHOPT_LIB_PATH, context.allocator)
		defer delete(lib_path)

		if os.exists(lib_path) && meshopt_cache_valid(lib_path) {
			fmt.printfln("  [cached] %s", lib_path)
			meshopt_set_stale_marker(profile, false)
			return true
		}

		fmt.println("  Compiling meshoptimizer C++ source -> meshoptimizer.lib ...")

		have_cl := command_on_path("cl.exe")
		vcvars, have_vcvars := "", false
		if !have_cl {
			vcvars, have_vcvars = find_msvc_vcvars()
		}
		if !have_cl && !have_vcvars {
			fmt.println("  [warn] no MSVC compiler found; cannot rebuild the meshoptimizer static lib.")
			fmt.println("         Install MSVC Build Tools (the build detects vcvars64.bat automatically).")
			fmt.println("         The asset_converter will fall back to position-only LODs so imports still work.")
			meshopt_set_stale_marker(profile, true)
			return false
		}

		src_dir := "../../Engine/src/dependencies/meshoptimizer/src"
		// Flags:
		//   /c            compile only (no link)
		//   /EHsc         enable C++ exceptions (meshopt doesn't throw
		//                  but the runtime needs it for new/delete)
		//   /O2 /Ob2      optimize for release-speed (meshopt is perf-
		//                  sensitive)
		//   /std:c++17    modern enough for meshopt
		//   /MD           link the dynamic CRT (matches Odin default)
		//   /D NDEBUG     disable <assert.h>'s debug `_wassert`; see
		//                 MESHOPT_BUILD_FLAGS
		//   /Fo:<dir>\\   object files land in a stable temp dir
		obj_dir, _ := filepath.join({profile.output, "meshopt_obj"}, context.allocator)
		defer delete(obj_dir)
		if !os.exists(obj_dir) {
			os.make_directory_all(obj_dir)
		}

		// Build lib command:
		//   cl.exe <flags> /Fo:<obj_dir>\ /I<src_dir> <src_dir>\*.cpp
		//   lib.exe /OUT:<lib_rel> <obj_dir>\*.obj
		//
		// cl.exe / lib.exe must already be reachable through a
		// configured MSVC environment (INCLUDE / LIB / PATH set by
		// vcvars64.bat or an equivalent Developer Command Prompt).
		// The simplest way is to run `rune` from a Developer Command
		// Prompt; if cl.exe isn't on PATH the warning above fires.
		//
		// We pass the RELATIVE lib path (../..\Engine\...) rather
		// than the absolute one. Both are valid, but the absolute
		// path contains `Bifrost Engine\` with a space, and cmd.exe
		// tokenises on that space, splitting the /OUT arg across
		// two tokens and breaking the build. cmd.exe has no way to
		// know about the surrounding quotes because Odin's
		// process_start on Windows escapes them as `\"` for the
		// underlying CommandLine string.
		cmd := fmt.tprintf(
			"cl.exe %s /Fo:%s\\ /I%s %s\\*.cpp",
			MESHOPT_BUILD_FLAGS, obj_dir, src_dir, src_dir,
		)
		lib_cmd := fmt.tprintf(
			"lib.exe /OUT:%s %s\\*.obj",
			MESHOPT_LIB_PATH, obj_dir,
		)

		if have_cl {
			if !run_cmd(cmd) {
				meshopt_set_stale_marker(profile, true)
				return false
			}
			if !run_cmd(lib_cmd) {
				meshopt_set_stale_marker(profile, true)
				return false
			}
		} else {
			// vcvars64.bat sets INCLUDE/LIB/PATH for this shell. A batch file is
			// used because cmd.exe receives quotes from argv as literal `\"`;
			// inside a .bat the vcvars path can be quoted normally.
			batch := fmt.tprintf(
				"@echo off\r\ncall \"%s\" >nul || exit /b 1\r\n%s || exit /b 1\r\n%s || exit /b 1\r\n",
				vcvars, cmd, lib_cmd,
			)
			if !run_batch(batch) {
				meshopt_set_stale_marker(profile, true)
				return false
			}
		}

		// Write a sentinel next to the lib recording the flags we
		// used. Future runs compare the sentinel to MESHOPT_BUILD_FLAGS
		// and rebuild if they diverge. This catches the case where a
		// stale lib was checked in (or left over from a previous
		// /MT or no-NDEBUG build) and would otherwise silently
		// LNK4098 against Odin's /MD release runtime.
		write_meshopt_sentinel(lib_path)

		fmt.printfln("  [ok] %s", lib_path)
		meshopt_set_stale_marker(profile, false)
		return true
	}
}

// MESHOPT_STALE_MARKER is written next to the built tool when the static lib
// could not be refreshed. The converter checks for it at runtime and falls
// back to position-only LODs instead of calling the stale attribute simplifier.
MESHOPT_STALE_MARKER :: "meshopt_stale"

@(private)
meshopt_set_stale_marker :: proc(profile: rbs.Profile, stale: bool) {
	path, join_err := filepath.join({profile.output, MESHOPT_STALE_MARKER}, context.allocator)
	if join_err != nil do return
	defer delete(path)

	if stale {
		_ = os.write_entire_file(path, "meshoptimizer.lib is older than its C++ sources\n")
	} else if os.exists(path) {
		_ = os.remove(path)
	}
}

// build_asset_converter_binary invokes `odin build` for the
// asset_converter package, producing <profile.output>/asset_converter.exe.
@(private)
build_asset_converter_binary :: proc(profile: rbs.Profile) {
	out_path, _ := filepath.join({profile.output, "asset_converter.exe"}, context.allocator)
	defer delete(out_path)

	args := []string{
		"build",
		ASSET_CONVERTER_PACKAGE,
		strings.concatenate({"-out:", out_path}),
		"-vet",
		"-debug",
	}
	fmt.printfln("  odin %s", strings.join(args, " "))
	if !run_cmd(strings.concatenate({"odin ", strings.join(args, " ")})) {
		fmt.println("  [fail] asset_converter odin build returned non-zero")
	}
}

// meshopt_sentinel_path returns the path of the sentinel file that
// records which flags the cached lib was built with. We store it
// alongside the .lib so a `git clean` (or move) drops both atomically.
meshopt_sentinel_path :: proc(lib_path: string) -> string {
	return fmt.tprintf("%s.build_flags", lib_path)
}

// write_meshopt_sentinel persists the current MESHOPT_BUILD_FLAGS
// next to the freshly-built .lib. Best-effort: a failure to write
// the sentinel only costs us a future rebuild, never a bad cache.
write_meshopt_sentinel :: proc(lib_path: string) {
	sentinel := meshopt_sentinel_path(lib_path)
	flags_str := MESHOPT_BUILD_FLAGS
	if err := os.write_entire_file(sentinel, flags_str); err != nil {
		fmt.eprintf("  [warn] could not write sentinel %s: %v\n", sentinel, err)
	}
}

// ensure_asset_converter_tool refreshes the offline import tools during a
// normal editor build. It only runs when the tool is missing, its sources
// changed, the meshopt lib was rebuilt, or a stale-lib marker can now be
// cleared with a discovered MSVC compiler.
ensure_asset_converter_tool :: proc() {
	tool_dir := ASSET_CONVERTER_OUTPUT_PATH
	tool_path, join_err := filepath.join({tool_dir, "asset_converter.exe"}, context.allocator)
	if join_err != nil do return
	defer delete(tool_path)
	marker, marker_err := filepath.join({tool_dir, MESHOPT_STALE_MARKER}, context.allocator)
	if marker_err != nil do return
	defer delete(marker)

	stale_marker := os.exists(marker)
	lib_stale := !meshopt_cache_valid(MESHOPT_LIB_PATH)
	if stale_marker && !lib_stale {
		// The lib was rebuilt outside this build; drop the old fallback marker.
		_ = os.remove(marker)
		stale_marker = false
	}

	needs_tool := !os.exists(tool_path) || needs_rebuild(ASSET_CONVERTER_PACKAGE, tool_path)

	// A rebuilt meshopt lib changes the linked binary even when no Odin source
	// changed. Compare their mtimes so the tool picks the new lib up.
	if !needs_tool {
		if lib_info, lib_err := os.stat(MESHOPT_LIB_PATH, context.allocator); lib_err == nil {
			if tool_info, tool_err := os.stat(tool_path, context.allocator); tool_err == nil {
				needs_tool = time.diff(tool_info.modification_time, lib_info.modification_time) > 0
				os.file_info_delete(tool_info, context.allocator)
			}
			os.file_info_delete(lib_info, context.allocator)
		}
	}

	// Only attempt an automatic lib rebuild when a compiler is present. Without
	// one the converter stays on the position-only fallback (and we avoid
	// rebuilding the tool on every editor launch).
	if lib_stale && msvc_available() do needs_tool = true

	if needs_tool {
		build_asset_converter(rbs.Profile{output = tool_dir, name = "asset_converter"})
	}
}

// msvc_available reports whether a C++ compiler can be found, either on PATH
// or through a Visual Studio installation.
@(private)
msvc_available :: proc() -> bool {
	if command_on_path("cl.exe") do return true
	_, found := find_msvc_vcvars()
	return found
}

// find_msvc_vcvars locates a Visual Studio Developer Command environment so
// the build can rebuild the C++ meshoptimizer lib without the user having to
// start rune from a Developer Command Prompt. Returns the vcvars64.bat path.
@(private)
find_msvc_vcvars :: proc() -> (string, bool) {
	// An existing dev-prompt environment already points at the right VS.
	if vc_dir := os.get_env("VCINSTALLDIR", context.temp_allocator); len(vc_dir) > 0 {
		path, _ := filepath.join({vc_dir, "Auxiliary", "Build", "vcvars64.bat"}, context.temp_allocator)
		if os.exists(path) do return path, true
	}

	// Standalone Build Tools installs that live outside Program Files (for
	// example C:\BuildTools) are not always registered with vswhere.
	explicit := []string{
		"C:\\BuildTools\\VC\\Auxiliary\\Build\\vcvars64.bat",
		"C:\\BuildTools\\BuildTools\\VC\\Auxiliary\\Build\\vcvars64.bat",
	}
	for candidate in explicit {
		if os.exists(candidate) do return candidate, true
	}

	// vswhere finds installs outside the default Program Files layout (custom
	// drives, Build Tools-only installs).
	if path, found := find_vcvars_with_vswhere(); found do return path, true

	roots := []string{
		"C:\\Program Files\\Microsoft Visual Studio",
		"C:\\Program Files (x86)\\Microsoft Visual Studio",
	}
	for root in roots {
		if !os.exists(root) do continue
		if path, found := find_vcvars_under_vs_root(root); found do return path, true
	}
	return "", false
}

@(private)
find_vcvars_with_vswhere :: proc() -> (string, bool) {
	vswhere_candidates := []string{
		"C:\\Program Files (x86)\\Microsoft Visual Studio\\Installer\\vswhere.exe",
		"C:\\Program Files\\Microsoft Visual Studio\\Installer\\vswhere.exe",
	}
	vswhere := ""
	for candidate in vswhere_candidates {
		if os.exists(candidate) {
			vswhere = candidate
			break
		}
	}
	if len(vswhere) == 0 do return "", false

	out_dir, out_dir_err := os.get_executable_directory(context.temp_allocator)
	if out_dir_err != nil do return "", false
	out_path, out_join_err := filepath.join({out_dir, "meshopt_vswhere.tmp"}, context.temp_allocator)
	if out_join_err != nil do return "", false
	defer {
		if os.exists(out_path) do _ = os.remove(out_path)
	}
	cmd := fmt.tprintf(
		"@echo off\r\n\"%s\" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath > \"%s\"\r\n",
		vswhere, out_path,
	)
	if !run_batch(cmd) do return "", false

	data, read_err := os.read_entire_file(out_path, context.temp_allocator)
	if read_err != nil do return "", false
	install_path := strings.trim_space(string(data))
	if len(install_path) == 0 do return "", false

	path, join_err := filepath.join(
		{install_path, "VC", "Auxiliary", "Build", "vcvars64.bat"},
		context.temp_allocator,
	)
	if join_err == nil && os.exists(path) do return path, true
	return "", false
}

@(private)
find_vcvars_under_vs_root :: proc(root: string) -> (string, bool) {
	years, years_err := os.read_all_directory_by_path(root, context.temp_allocator)
	if years_err != nil do return "", false

	for year in years {
		if year.type != .Directory do continue
		year_dir, year_err := filepath.join({root, year.name}, context.temp_allocator)
		if year_err != nil do continue
		editions, editions_err := os.read_all_directory_by_path(year_dir, context.temp_allocator)
		if editions_err != nil do continue

		for edition in editions {
			if edition.type != .Directory do continue
			path, path_err := filepath.join(
				{root, year.name, edition.name, "VC", "Auxiliary", "Build", "vcvars64.bat"},
				context.temp_allocator,
			)
			if path_err == nil && os.exists(path) do return path, true
		}
	}
	return "", false
}

// meshopt_cache_valid returns true when the sentinel file exists,
// its contents match MESHOPT_BUILD_FLAGS exactly, and the lib is newer
// than every C++ source it was built from. A missing sentinel (the
// original v1 cache had none), mismatched flags, unreadable files, or
// stale source mtimes all force a rebuild to be safe.
meshopt_cache_valid :: proc(lib_path: string) -> bool {
	sentinel := meshopt_sentinel_path(lib_path)
	data, err := os.read_entire_file(sentinel, context.allocator)
	if err != nil {
		return false
	}
	defer delete(data)
	if string(data) != MESHOPT_BUILD_FLAGS do return false

	// The flags can stay identical while the vendored meshoptimizer source
	// changes (the submodule is updated independently). A lib built from an
	// older simplifier/vertex codec produces corrupted cooked meshes, so the
	// source mtime has to invalidate it too.
	lib_info, stat_err := os.stat(lib_path, context.allocator)
	if stat_err != nil do return false
	defer os.file_info_delete(lib_info, context.allocator)

	src_mtime := meshopt_source_max_mtime()
	if time.diff(src_mtime, {}) == 0 do return false
	if time.diff(lib_info.modification_time, src_mtime) > 0 do return false
	return true
}

// meshopt_source_max_mtime returns the newest mtime of the flat C++
// sources and headers under MESHOPT_SRC_DIR.
@(private)
meshopt_source_max_mtime :: proc() -> time.Time {
	max_mt: time.Time
	entries, err := os.read_all_directory_by_path(MESHOPT_SRC_DIR, context.allocator)
	if err != nil do return max_mt
	defer delete(entries)

	for e in entries {
		defer os.file_info_delete(e, context.allocator)
		if e.type != .Regular do continue
		ext := filepath.ext(e.name)
		if ext != ".cpp" && ext != ".h" do continue
		if time.diff(max_mt, e.modification_time) > 0 do max_mt = e.modification_time
	}
	return max_mt
}

// run_batch writes `contents` to a temporary .bat and runs it through cmd.exe.
// The path is passed as its own argv element so spaces are quoted by the
// process API rather than embedded in a command string.
@(private)
run_batch :: proc(contents: string) -> bool {
	temp_dir := os.get_env("TEMP", context.temp_allocator)
	if len(temp_dir) == 0 do temp_dir = "."
	path, join_err := filepath.join({temp_dir, "bf_meshopt_build.bat"}, context.temp_allocator)
	if join_err != nil do return false
	defer {
		if os.exists(path) do _ = os.remove(path)
	}
	if err := os.write_entire_file(path, contents); err != nil {
		fmt.eprintf("  [fail] could not write %s: %v\n", path, err)
		return false
	}

	p, start_err := os.process_start({
		command = {"cmd.exe", "/c", path},
		stdin   = os.stdin,
		stdout  = os.stdout,
		stderr  = os.stderr,
	})
	if start_err != nil {
		fmt.eprintf("  [fail] could not start %s: %v\n", path, start_err)
		return false
	}
	state, _ := os.process_wait(p)
	return state.exit_code == 0
}

// run_cmd invokes a shell command via cmd.exe. Returns true on success.
// success. Output streams directly to the terminal.
run_cmd :: proc(cmd: string) -> bool {
	p, start_err := os.process_start({
		command = {"cmd.exe", "/c", cmd},
		stdin   = os.stdin,
		stdout  = os.stdout,
		stderr  = os.stderr,
	})
	if start_err != nil {
		fmt.eprintf("  [fail] could not start %q: %v\n", cmd, start_err)
		return false
	}
	state, _ := os.process_wait(p)
	return state.exit_code == 0
}

// command_on_path checks whether a command is on the Windows PATH
// (via `where`). Linux/macOS use `command -v`.
command_on_path :: proc(name: string) -> bool {
	when ODIN_OS == .Windows {
		p, start_err := os.process_start({
			command = {"cmd.exe", "/c", fmt.tprintf("where %s >nul 2>nul", name)},
			stdout = os.stdout,
			stderr = os.stderr,
		})
		if start_err != nil do return false
		state, _ := os.process_wait(p)
		return state.exit_code == 0
	}
	else {
		p, start_err := os.process_start({
			command = {"sh", "-c", fmt.tprintf("command -v %s >/dev/null 2>&1", name)},
			stdout = os.stdout,
			stderr = os.stderr,
		})
		if start_err != nil do return false
		state, _ := os.process_wait(p)
		return state.exit_code == 0
	}
}
