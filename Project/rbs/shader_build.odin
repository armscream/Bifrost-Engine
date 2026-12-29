// Project/rbs/shader_build.odin
//
// Shader compile pipeline. Walks the engine shader trees, discovers
// every .comp/.vert/.frag/.task/.mesh shader, and produces SPIR-V
// (.spv) files under `<profile.output>/shaders/`. The layout mirrors
// the source tree so the renderer can resolve a source path like
// "Engine/src/Modules/BF_GPU/Shaders/Passes/Culling/Geometry/GeometryModelCulling.comp"
// to "shaders/Engine/src/Modules/BF_GPU/Shaders/Passes/Culling/Geometry/GeometryModelCulling.comp.spv"
// on disk.
//
// The hash cache (rcp/cache.odin) skips shaders whose content hash
// has not changed since the last build.
//
// Shaders compile in-process through the Vulkan SDK's shaderc_shared library
// when available, which removes per-shader process startup and is the fast
// path (set RUNE_DISABLE_SHADERC=1 to force the glslangValidator fallback).
// When neither compiler is found the step warns and continues rather than
// failing the build.
//
// Windows path encoding note:
//   os.read_all_directory_by_path on Windows returns garbled UTF-16
//   bytes when given a relative path. The shader walker therefore
//   converts every search root to absolute before descending. Paths
//   handed to glslangValidator are still project-relative (computed
//   against CWD = <repo>/Project/rbs) so include resolution matches
//   what the engine runtime would do.

package build

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sync"
import sysinfo "core:sys/info"
import "core:thread"

import "../../Engine/src/Tools/rbs"
import rcp "../../Engine/src/Tools/rbs/rcp"

// SHADER_SEARCH_ROOTS_REL are paths relative to CWD (<repo>/Project/rbs)
// that rbs walks for shader sources. Resolved to absolute before read_dir
// (Windows).
@(private="file")
SHADER_SEARCH_ROOTS_REL :: []string{
	"../../Engine/src/Modules",
	"../../Engine/src/Extensions",
	"../../Engine/src/Plugins",
	"../Shaders",
}

// SHADER_DIR_NAME is the subdirectory inside each component
// that holds the shader tree.
@(private="file")
SHADER_DIR_NAME :: "Shaders"

// compile_shaders is the entry point invoked from pre_build_* in
// rbs.odin. It walks SHADER_SEARCH_ROOTS_REL, collects every shader
// file, and calls process_shader for each.
compile_shaders :: proc(profile: rbs.Profile) {
	if !glslang_validator_available() {
		fmt.println("  [warn] glslangValidator not found on PATH; shader compile skipped.")
		return
	}

	discovered, ok := discover_shaders()
	if !ok {
		fmt.println("  [warn] shader discovery failed; check Engine/Modules and Engine/Extensions paths.")
		return
	}
	if discovered.count == 0 {
		fmt.println("  [warn] no shader sources discovered.")
		return
	}

	run_shaders_parallel(&discovered, profile)
	prune_stale_shader_outputs(profile, &discovered)
}

// prune_stale_shader_outputs removes .spv files under <profile.output>/shaders
// that no longer have a discovered source. Moving or deleting a shader would
// otherwise leave an orphaned artifact that the runtime can resolve from a
// different shader root.
@(private="file")
prune_stale_shader_outputs :: proc(profile: rbs.Profile, discovered: ^Discover_Result) {
	expected := make(map[string]bool, context.allocator)
	defer delete(expected)
	for i in 0 ..< discovered.count {
		expected[shader_output_key(discovered.infos[i].output)] = true
	}

	root := strings.join({profile.output, "shaders"}, "/")
	defer delete(root)
	if !os.exists(root) do return
	abs_root := absolute_path(root)
	defer delete(abs_root)
	prune_stale_shader_dir(abs_root, "shaders", expected)
}

@(private="file")
prune_stale_shader_dir :: proc(dir: string, rel_prefix: string, expected: map[string]bool) {
	entries, err := rbs.read_dir_entries_fast(dir, context.allocator)
	if err != nil do return
	defer {
		for e in entries do os.file_info_delete(e, context.allocator)
		delete(entries)
	}

	for e in entries {
		child, join_err := filepath.join({dir, e.name}, context.allocator)
		if join_err != nil do continue
		rel := strings.concatenate({rel_prefix, "/", e.name}, context.allocator)

		#partial switch e.type {
		case .Directory:
			prune_stale_shader_dir(child, rel, expected)
		case .Regular:
			if strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".spv") &&
			   !(shader_output_key(rel) in expected) {
				if os.remove(child) == nil {
					fmt.printfln("  [shaders] pruned stale %s", rel)
				}
			}
		}

		delete(rel)
		delete(child)
	}
}

@(private="file")
shader_output_key :: proc(path: string) -> string {
	slashed, slashed_allocated := strings.replace_all(path, "\\", "/")
	defer if slashed_allocated do delete(slashed)
	return strings.to_lower(slashed, context.temp_allocator)
}

// to_forward_slash replaces backslashes with forward slashes.
to_forward_slash :: proc(s: string) -> string {
	out, _ := strings.replace_all(s, "\\", "/")
	return out
}

// absolute_path returns the absolute form of `rel` against the
// current working directory. The result uses forward slashes.
absolute_path :: proc(rel: string) -> string {
	abs, err := filepath.abs(rel, context.allocator)
	if err != nil {
		return strings.clone(rel)
	}
	return to_forward_slash(abs)
}

// discover_shaders walks SHADER_SEARCH_ROOTS_REL (resolved against
// the CWD) and collects every shader file under
// `<root>/<name>/Shaders/`. The path stored on each Shader_Info is
// PROJECT-RELATIVE so glslangValidator can resolve its
// `#include "../../Includes/..."` directives.
//
// Implementation note: we use a fixed-size array of strings plus a
// parallel [dynamic]int index list rather than a [dynamic]Shader_Info
// because the latter has shown mysterious corruption under Odin
// when storing heap-cloned strings across array growth. Keeping the
// strings in a stable backing buffer eliminates the issue.
@(private)
DISCOVER_CAP :: 256

@(private="file")
Discover_Result :: struct {
	infos:  [DISCOVER_CAP]rcp.Shader_Info,
	count:  int,
}

discover_shaders :: proc() -> (result: Discover_Result, ok: bool) {
	root_ok := false
	for rel_root in SHADER_SEARCH_ROOTS_REL {
		if walk_root(rel_root, &result) {
			root_ok = true
		}
	}
	return result, root_ok
}

walk_root :: proc(rel_root: string, result: ^Discover_Result) -> bool {
	abs_root := absolute_path(rel_root)

	entries, err := rbs.read_dir_entries_fast(abs_root, context.allocator)
	defer {
		if entries != nil {
			for e in entries {
				os.file_info_delete(e, context.allocator)
			}
			delete(entries)
		}
	}
	if err != nil {
		return false
	}

	root_ok := false
	for entry in entries {
		if entry.type != .Directory do continue

		module_abs, mj_err := filepath.join({abs_root, entry.name}, context.allocator)
		if mj_err != nil do continue
		defer delete(module_abs)

		shader_abs, sj_err := filepath.join({module_abs, SHADER_DIR_NAME}, context.allocator)
		if sj_err != nil do continue
		defer delete(shader_abs)

		if !os.exists(shader_abs) do continue

		walk_shader_dir(shader_abs, rel_root, result)
		root_ok = true
	}

	return root_ok
}

walk_shader_dir :: proc(abs_dir: string, rel_root: string, result: ^Discover_Result) {
	files, err := rbs.read_dir_entries_fast(abs_dir, context.allocator)
	defer {
		if files != nil {
			for f in files {
				os.file_info_delete(f, context.allocator)
			}
			delete(files)
		}
	}
	if err != nil {
		fmt.eprintfln("  [warn] cannot read shader directory %s: %v", abs_dir, err)
		return
	}

	for f in files {
		abs_full, fj_err := filepath.join({abs_dir, f.name}, context.allocator)
		if fj_err != nil do continue
		defer delete(abs_full)

		abs_full_fwd := to_forward_slash(abs_full)

		if f.type == .Directory {
			walk_shader_dir(abs_full_fwd, rel_root, result)
			continue
		}
		if f.type != .Regular do continue

		if !rcp.is_shader_file(abs_full_fwd) do continue

		ext := filepath.ext(f.name)
		stage := rcp.stage_from_extension(ext)
		if stage == .Unknown {
			fmt.eprintfln("  [warn] unrecognised shader extension on %s", abs_full_fwd)
			continue
		}

		// Project-relative path (CWD is <repo>/Project/rbs).
		rel_path, rp_ok := make_relative_to_cwd(abs_full_fwd)
		if !rp_ok {
			fmt.eprintfln("  [warn] could not relativise shader path %s", abs_full_fwd)
			continue
		}
		defer delete(rel_path)

		if result.count >= DISCOVER_CAP {
			fmt.eprintfln("  [warn] shader discovery cap (%d) exceeded", DISCOVER_CAP)
			return
		}

		idx := result.count
		result.infos[idx] = rcp.Shader_Info{
			path   = strings.clone(rel_path),
			output = strings.clone(rcp.shader_output_path(rel_path)),
			type   = .Glsl,
			format = .SPIR_V,
			stage  = stage,
		}
		result.count += 1
	}
}

// run_shaders_only is the entry point for the `rune shaders` subcommand.
// It runs the same compile_shaders as the pre_build hook but with no
// surrounding build steps - useful for iterating on the shader
// pipeline when the rest of the build chain is broken upstream.
run_shaders_only :: proc(profile: rbs.Profile) {
	compile_shaders(profile)
}

// make_relative_to_cwd converts an absolute path under the same
// subtree as CWD to its PROJECT-RELATIVE form. For
//   abs_path = C:/.../Bifrost Engine/Engine/src/.../X.comp
//   cwd      = C:/.../Bifrost Engine/Project/rbs
// the result is "../../Engine/src/.../X.comp".
//
// The returned string is heap-allocated so the caller owns its
// lifetime and may `delete` it independently.
make_relative_to_cwd :: proc(abs_path: string) -> (string, bool) {
	cwd, _ := os.get_working_directory(context.allocator)
	defer delete(cwd)
	cwd_fwd := to_forward_slash(cwd)
	if len(cwd_fwd) > 1 && cwd_fwd[len(cwd_fwd)-1] == '/' {
		cwd_fwd = cwd_fwd[:len(cwd_fwd)-1]
	}

	cwd_parts := strings.split(cwd_fwd, "/")
	defer delete(cwd_parts)
	abs_parts := strings.split(abs_path, "/")
	defer delete(abs_parts)

	// Find longest common prefix component count.
	common := 0
	limit := min(len(cwd_parts), len(abs_parts))
	for i in 0 ..< limit {
		if cwd_parts[i] == abs_parts[i] {
			common = i + 1
		} else {
			break
		}
	}

	ups := len(cwd_parts) - common
	downs := len(abs_parts) - common

	buf: [dynamic]u8
	defer delete(buf)
	for _ in 0 ..< ups {
		append_elem_string(&buf, "../")
	}
	for i in 0 ..< downs {
		if i > 0 do append(&buf, '/')
		append_elem_string(&buf, abs_parts[i + common])
	}
	if len(buf) == 0 {
		append(&buf, '.')
	}
	return strings.clone(cast(string)buf[:]), true
}

@(private="file")
Glslang_Probe :: enum {
	Unknown,
	Available,
	Missing,
}
GLSLANG_PROBE_VALUE := Glslang_Probe.Unknown

// GLSLANG_EXECUTABLE holds the absolute path resolved by the probe so the
// compiler can be invoked directly. Using the resolved path also covers the
// case where glslangValidator lives in VULKAN_SDK/Bin but is not on PATH - the
// old code always invoked the bare name and would have failed there.
GLSLANG_EXECUTABLE: string

// glslang_validator_available probes VULKAN_SDK/VK_SDK_PATH first (one stat),
// then PATH, for the glslangValidator executable. Cached after the first probe.
glslang_validator_available :: proc() -> bool {
	if GLSLANG_PROBE_VALUE != .Unknown {
		return GLSLANG_PROBE_VALUE == .Available
	}

	// The SDK installs to a known root; checking it first avoids scanning every
	// PATH entry (each check is an antivirus-scanned stat on Windows).
	sdk_envs := []string{"VULKAN_SDK", "VK_SDK_PATH"}
	for env in sdk_envs {
		sdk, ok := os.lookup_env_alloc(env, context.allocator)
		if !ok || len(sdk) == 0 {
			delete(sdk)
			continue
		}

		candidate, _ := filepath.join({sdk, "Bin", "glslangValidator.exe"}, context.allocator)
		delete(sdk)
		if len(candidate) > 0 && os.exists(candidate) {
			GLSLANG_EXECUTABLE = candidate
			GLSLANG_PROBE_VALUE = .Available
			return true
		}
		delete(candidate)
	}

	candidates := []string{"glslangValidator", "glslangValidator.exe"}
	for c in candidates {
		probe_path, ok := os.lookup_env_alloc("PATH", context.allocator)
		if !ok || len(probe_path) == 0 {
			delete(probe_path)
			continue
		}

		sep_buf := [1]u8{u8(os.Path_List_Separator)}
		sep := string(sep_buf[:])
		parts := strings.split(probe_path, sep, context.allocator)
		for dir in parts {
			full, _ := filepath.join({dir, c}, context.allocator)
			if len(full) > 0 && os.exists(full) {
				delete(parts)
				delete(probe_path)
				GLSLANG_EXECUTABLE = full
				GLSLANG_PROBE_VALUE = .Available
				return true
			}
			delete(full)
		}
		delete(parts)
		delete(probe_path)
	}

	GLSLANG_PROBE_VALUE = .Missing
	return false
}

// glslang_executable returns the resolved compiler path, falling back to the
// bare name (resolved through PATH) if probing was skipped.
glslang_executable :: proc() -> string {
	if len(GLSLANG_EXECUTABLE) > 0 do return GLSLANG_EXECUTABLE
	return "glslangValidator"
}

// output_exists was retired: rcp.process_shader now returns an explicit
// Cached/Compiled/Failed status, so the driver no longer needs to infer what
// happened from the presence of the .spv.


// ============================================================================
// PARALLEL SHADER COMPILE
// ============================================================================
//
// Each glslangValidator invocation is independent, so shader compile is
// trivially parallelisable. Workers pull from a shared job list and call
// rcp.process_shader, which does its own content-cache probe and only invokes
// the compiler when the source/include digest changed. The returned status
// drives the counters, so "cached" vs "compiled" reflects what actually
// happened (the old driver inferred it from output existence, which labelled a
// recompiled shader as cached).
//
// The probe is read-only and the cache entry is written after a successful
// compile, so an interrupted build never poisons the cache.
//
// Workers default to the logical core count. Override with
// RUNE_SHADER_PARALLELISM=N (values above the core count can help hide I/O and
// tail latency).

Shader_Job :: struct {
	profile:  rbs.Profile,
	info:     rcp.Shader_Info,
	compiler: string,
}

Shader_Job_Context :: struct {
	jobs:     ^[dynamic]Shader_Job,
	next_idx: ^int,
	compiled: ^int,
	failed:   ^int,
}

shader_compile_worker :: proc(ctx: Shader_Job_Context) {
	for {
		// sync.atomic_add returns the PRIOR value, so first call
		// returns 0 (the first job), then 1, 2, ... Use the
		// return value directly as the index.
		idx := sync.atomic_add(ctx.next_idx, 1)
		if idx >= len(ctx.jobs^) do return
		job := &ctx.jobs^[idx]

		switch rcp.process_shader(job.profile, job.info, job.compiler) {
		case .Compiled:
			sync.atomic_add(ctx.compiled, 1)
		case .Failed:
			sync.atomic_add(ctx.failed, 1)
		case .Cached:
		}
	}
}

detect_shader_parallelism :: proc(compiler: string) -> int {
	// RUNE_SHADER_PARALLELISM wins.
	if v := os.get_env("RUNE_SHADER_PARALLELISM", context.allocator); len(v) > 0 {
		defer delete(v)
		if n, ok := strconv.parse_int(v); ok && n > 0 do return n
	}

	logical := 4
	if _, cores, ok := sysinfo.cpu_core_count(); ok && cores > 0 do logical = cores

	// In-process shaderc units are tiny (no per-shader process startup) and
	// shader compile costs vary a lot by shader size. Oversubscribing keeps
	// long shaders from forming a tail behind the short ones; 4x logical cores
	// measured ~1.5x faster than 1x on a 4-core machine.
	if rcp.shaderc_likely_available(compiler) {
		return min(logical * 4, 32)
	}

	// External glslangValidator spawns one process per shader; cap at the
	// logical core count to bound process/AV/I-O contention.
	return min(logical, 16)
}

run_shaders_parallel :: proc(discovered: ^Discover_Result, profile: rbs.Profile) {
	jobs := make([dynamic]Shader_Job, context.allocator)
	defer delete(jobs)
	compiler := glslang_executable()
	for i in 0 ..< discovered.count {
		append(&jobs, Shader_Job{profile, discovered.infos[i], compiler})
	}

	n := detect_shader_parallelism(compiler)
	if n < 1 do n = 1
	if n > len(jobs) do n = len(jobs)

	// Single-worker fast path: skip thread overhead.
	if n == 1 {
		compiled, failed: int
		for j in jobs {
			switch rcp.process_shader(j.profile, j.info, j.compiler) {
			case .Compiled: compiled += 1
			case .Failed:   failed += 1
			case .Cached:
			}
		}
		report_shader_result(len(jobs), compiled, failed)
		return
	}

	compiled, failed: int
	next_idx := new(int, context.allocator)
	defer free(next_idx, context.allocator)

	ctx := Shader_Job_Context{&jobs, next_idx, &compiled, &failed}

	threads: [dynamic]^thread.Thread
	defer delete(threads)
	for _ in 0 ..< n {
		append(&threads, thread.create_and_start_with_poly_data(ctx, shader_compile_worker))
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}

	report_shader_result(len(jobs), compiled, failed)
}

@(private="file")
report_shader_result :: proc(total, compiled, failed: int) {
	cached := total - compiled - failed
	if failed > 0 {
		fmt.eprintfln("  [shaders] %d compiled, %d cached, %d failed", compiled, cached, failed)
	} else if compiled > 0 {
		fmt.printfln("  [shaders] %d compiled, %d cached", compiled, cached)
	} else {
		fmt.printfln("  [shaders] %d up to date", total)
	}
}