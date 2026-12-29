package rcp

// Build-side adapter for the shared in-process shaderc compiler.
//
// The generic loader and C API bindings live in Shared/Shader_Compiler so the
// runtime shader path can reuse them. This file supplies the build pipeline's
// memoized include resolver and reads/writes the rcp cache outputs.

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"

import shader_compiler "../../../Shared/Shader_Compiler"

@(private="file")
RC_P_WARN_MUTEX: sync.Mutex
@(private="file")
RC_P_WARNED: bool

@(private="file")
warn_shaderc_unavailable_once :: proc() {
	sync.mutex_lock(&RC_P_WARN_MUTEX)
	defer sync.mutex_unlock(&RC_P_WARN_MUTEX)
	if RC_P_WARNED do return
	RC_P_WARNED = true
	fmt.eprintln("  [warn] shaderc_shared not available; falling back to glslangValidator")
}

@(private="file")
stage_to_shared :: proc(stage: Shader_Stage) -> (mapped: shader_compiler.Stage, ok: bool) {
	switch stage {
	case .Vert:  return .Vertex, true
	case .Frag:  return .Fragment, true
	case .Comp:  return .Compute, true
	case .Geom:  return .Geometry, true
	case .Tesc:  return .Tess_Control, true
	case .Tese:  return .Tess_Evaluation, true
	case .Task:  return .Task, true
	case .Mesh:  return .Mesh, true
	case .Rgen:  return .Raygen, true
	case .Rmiss: return .Miss, true
	case .Rchit: return .Closest_Hit, true
	case .Rint:  return .Intersection, true
	case .Rcall: return .Callable, true
	case .Unknown:
		return .Vertex, false
	}
	return .Vertex, false
}

@(private="file")
rcp_resolve_include :: proc(
	user_data: rawptr,
	including_file: string,
	include_name: string,
	allocator: runtime.Allocator,
) -> shader_compiler.Include_Entry {
	_ = user_data

	resolved := resolve_include_path(including_file, include_name)
	if len(resolved) == 0 do return {}

	data, exists := cached_file_content(resolved)
	if !exists {
		delete(resolved)
		return {}
	}

	path_copy := strings.clone(resolved, allocator)
	content_copy := make([]u8, len(data), allocator)
	copy(content_copy, data)
	delete(resolved)

	return shader_compiler.Include_Entry{
		path    = path_copy,
		content = content_copy,
		ok      = true,
	}
}

@(private="package")
shaderc_disabled_by_env :: proc() -> bool {
	v := os.get_env("RUNE_DISABLE_SHADERC", context.allocator)
	defer if len(v) > 0 do delete(v)
	return len(v) > 0
}

// shaderc_likely_available checks whether the in-process compiler is expected
// to be usable without loading the DLL. Used to pick a shader-worker count
// without paying DLL-load cost on all-cached builds.
shaderc_likely_available :: proc(compiler_path: string) -> bool {
	if shaderc_disabled_by_env() do return false
	return shader_compiler.likely_available(compiler_path)
}

// shaderc_compile_shader compiles one shader in-process and writes the SPIR-V
// to `output_abs`. Returns (ok, available); available=false means shaderc is
// unavailable and the caller should fall back to glslangValidator.
@(private="package")
shaderc_compile_shader :: proc(
	shader: Shader_Info,
	output_abs: string,
	compiler_path: string,
	generate_debug_info: bool,
) -> (ok: bool, available: bool) {
	if shaderc_disabled_by_env() {
		warn_shaderc_unavailable_once()
		return false, false
	}

	mapped_stage, stage_ok := stage_to_shared(shader.stage)
	if !stage_ok {
		fmt.eprintfln("Unknown shader stage for %s", shader.path)
		return false, true
	}

	source, source_exists := cached_file_content(shader.path)
	if !source_exists {
		fmt.eprintfln("Could not read shader source: %s", shader.path)
		return false, true
	}

	result := shader_compiler.compile_spirv(shader_compiler.Compile_Options{
		source             = source,
		input_file_name    = shader.path,
		stage              = mapped_stage,
		target             = shader_compiler.Target_Env{
			env_version = shader_compiler.ENV_VULKAN_1_3,
		},
		include_resolver   = shader_compiler.Include_Resolver{
			resolve = rcp_resolve_include,
		},
		compiler_hint_path  = compiler_path,
		generate_debug_info = generate_debug_info,
		allocator           = context.allocator,
	})

	switch result.status {
	case .Unavailable:
		warn_shaderc_unavailable_once()
		return false, false

	case .Error:
		if len(result.message) > 0 {
			fmt.eprintfln("Shader compile failed: %s\n%s", shader.path, result.message)
			delete(result.message)
		} else {
			fmt.eprintfln("Shader compile failed: %s", shader.path)
		}
		return false, true

	case .Success:
		defer delete(result.spirv)
		if write_err := os.write_entire_file(output_abs, result.spirv); write_err != nil {
			fmt.eprintfln("Could not write shader output %s: %v", output_abs, write_err)
			return false, true
		}
		return true, true
	}

	return false, true
}
