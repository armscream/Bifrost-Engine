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
//   3. Copy SDL3.dll next to the binary so the GUI tool can launch
//      outside the engine's runtime config.
//
// The asset_converter does NOT consume any engine module - it links
// only Core (for project settings) plus its own dependencies
// (gltf, meshoptimizer, sdl3, CalcUI). CalcUI and its Runa dependency
// are third-party code that is not `-vet` clean, so the tool is built
// without `-vet`.

package build

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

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

// build_asset_converter is invoked from pre_build_asset_converter in
// rbs.odin. It runs the full tool build pipeline:
//
//   - compile meshopt C++ source -> static lib
//   - build the asset_converter Odin binary
//   - copy SDL3.dll next to the binary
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

	// 3. SDL3.dll runtime.
	copy_sdl3_runtime(profile)
}

// compile_meshoptimizer_static_lib compiles the vendored meshopt C++
// source into a Windows static library (lib). On non-Windows the
// step is skipped (the binding expects libmeshoptimizer.a / .so).
//
// We invoke cl.exe directly via os.process_start. When cl.exe is not
// on PATH (no MSVC / VS Build Tools installed) the step warns and
// returns; the odin build will then surface a link error and the
// user can install MSVC.
compile_meshoptimizer_static_lib :: proc(profile: rbs.Profile) {
	when ODIN_OS != .Windows {
		fmt.println("  [skip] meshopt static-lib build: only Windows is wired (cl.exe)")
		return
	}
	else {
		lib_path, _ := filepath.abs(MESHOPT_LIB_PATH, context.allocator)
		defer delete(lib_path)

		if os.exists(lib_path) && meshopt_cache_valid(lib_path) {
			fmt.printfln("  [cached] %s", lib_path)
			return
		}

		fmt.println("  Compiling meshoptimizer C++ source -> meshoptimizer.lib ...")

		if !command_on_path("cl.exe") {
			fmt.println("  [warn] cl.exe not on PATH; install MSVC Build Tools and run")
			fmt.println("         this profile again to build the static lib.")
			fmt.println("         Skipping meshoptimizer build; the linker will fail.")
			return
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
		if !run_cmd(cmd) do return

		lib_cmd := fmt.tprintf(
			"lib.exe /OUT:%s %s\\*.obj",
			MESHOPT_LIB_PATH, obj_dir,
		)
		if !run_cmd(lib_cmd) do return

		// Write a sentinel next to the lib recording the flags we
		// used. Future runs compare the sentinel to MESHOPT_BUILD_FLAGS
		// and rebuild if they diverge. This catches the case where a
		// stale lib was checked in (or left over from a previous
		// /MT or no-NDEBUG build) and would otherwise silently
		// LNK4098 against Odin's /MD release runtime.
		write_meshopt_sentinel(lib_path)

		fmt.printfln("  [ok] %s", lib_path)
	}
}

// build_asset_converter_binary invokes `odin build` for the
// asset_converter package, producing <profile.output>/asset_converter.exe.
build_asset_converter_binary :: proc(profile: rbs.Profile) {
	out_path, _ := filepath.join({profile.output, "asset_converter.exe"}, context.allocator)
	defer delete(out_path)

	args := []string{
		"build",
		ASSET_CONVERTER_PACKAGE,
		strings.concatenate({"-out:", out_path}),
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

// meshopt_cache_valid returns true when the sentinel file exists
// and its contents match MESHOPT_BUILD_FLAGS exactly. A missing
// sentinel (the original v1 cache had none), mismatched flags, or
// unreadable file all force a rebuild to be safe. A v2 could also
// hash the .cpp sources here; for v1 the flag check is enough to
// catch the CRT / NDEBUG mismatch class of bug we just hit.
meshopt_cache_valid :: proc(lib_path: string) -> bool {
	sentinel := meshopt_sentinel_path(lib_path)
	data, err := os.read_entire_file(sentinel, context.allocator)
	if err != nil {
		return false
	}
	defer delete(data)
	return string(data) == MESHOPT_BUILD_FLAGS
}

// run_cmd invokes a shell command via cmd.exe. Returns true on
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
			command = {"cmd.exe", "/c", fmt.tprintf("where %s", name)},
			stdout = os.stdout,
			stderr = os.stderr,
		})
		if start_err != nil do return false
		state, _ := os.process_wait(p)
		return state.exit_code == 0
	}
	else {
		p, start_err := os.process_start({
			command = {"sh", "-c", fmt.tprintf("command -v %s", name)},
			stdout = os.stdout,
			stderr = os.stderr,
		})
		if start_err != nil do return false
		state, _ := os.process_wait(p)
		return state.exit_code == 0
	}
}
