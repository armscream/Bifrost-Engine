package shader_compiler

// In-process GLSL -> SPIR-V compilation through the Vulkan SDK's
// shaderc_shared library.
//
// Both the offline build tool (rcp) and the runtime shader loader/hot-reload
// path use this package. When the shared library cannot be loaded callers get
// Compile_Status.Unavailable and are expected to fall back to the existing
// glslangValidator subprocess path.

import "base:runtime"
import "core:c"
import "core:dynlib"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"

Stage :: enum u8 {
	Vertex,
	Fragment,
	Compute,
	Geometry,
	Tess_Control,
	Tess_Evaluation,
	Task,
	Mesh,
	Raygen,
	Miss,
	Closest_Hit,
	Intersection,
	Callable,
}

// shaderc_env_version values from shaderc/env.h.
ENV_VULKAN_1_0 :: u32(1 << 22)
ENV_VULKAN_1_3 :: u32((1 << 22) | (3 << 12))

// shaderc_spirv_version values from shaderc/env.h.
SPIRV_1_0 :: u32(0x010000)
SPIRV_1_5 :: u32(0x010500)
SPIRV_1_6 :: u32(0x010600)

Target_Env :: struct {
	env_version:   u32, // 0 defaults to ENV_VULKAN_1_3
	spirv_version: u32, // 0 lets shaderc pick the target-env default
}

Include_Entry :: struct {
	// Both path and content are owned by the caller and allocated with the
	// allocator passed to the resolver. The compiler copies path as needed and
	// frees both after the compile finishes.
	path:    string,
	content: []u8,
	ok:      bool,
}

Include_Resolver :: struct {
	user_data: rawptr,
	resolve:   proc(
		user_data: rawptr,
		including_file: string,
		include_name: string,
		allocator: runtime.Allocator,
	) -> Include_Entry,
}

Compile_Options :: struct {
	source:            []u8,
	input_file_name:   string,
	stage:             Stage,
	defines:           string,
	target:            Target_Env,
	include_roots:     []string,
	include_resolver:  Include_Resolver,
	compiler_hint_path: string,
	generate_debug_info: bool,
	allocator:          runtime.Allocator,
}

Compile_Status :: enum {
	Success,
	Error,
	Unavailable,
}

Compile_Result :: struct {
	status:  Compile_Status,
	spirv:   []u8,
	message: string,
}

@(private)
C_Include_Result :: struct {
	source_name:        cstring,
	source_name_length: c.size_t,
	content:            cstring,
	content_length:     c.size_t,
	user_data:          rawptr,
}

// `result` must remain the first field: shaderc holds a pointer to it and the
// release callback casts that pointer back to this struct.
@(private)
Include_Storage :: struct {
	result:      C_Include_Result,
	path_buf:    []u8,
	content_buf: []u8,
	allocator:   runtime.Allocator,
}

@(private)
Include_Call_Context :: struct {
	resolver:      Include_Resolver,
	include_roots: []string,
	allocator:     runtime.Allocator,
}

@(private)
API :: struct {
	compiler_initialize:        proc "c" () -> rawptr,
	compiler_release:           proc "c" (rawptr),
	compile_options_initialize: proc "c" () -> rawptr,
	compile_options_release:    proc "c" (rawptr),
	set_target_env:             proc "c" (rawptr, c.int, u32),
	set_target_spirv:           proc "c" (rawptr, u32),
	add_macro_definition:       proc "c" (rawptr, rawptr, c.size_t, rawptr, c.size_t),
	set_include_callbacks:      proc "c" (rawptr, rawptr, rawptr, rawptr),
	set_generate_debug_info:    proc "c" (rawptr),
	compile_into_spv:           proc "c" (rawptr, cstring, c.size_t, c.int, cstring, cstring, rawptr) -> rawptr,
	result_release:             proc "c" (rawptr),
	result_get_status:          proc "c" (rawptr) -> c.int,
	result_get_length:          proc "c" (rawptr) -> c.size_t,
	result_get_bytes:           proc "c" (rawptr) -> rawptr,
	result_get_error_message:   proc "c" (rawptr) -> cstring,
}

@(private)
State :: enum {
	Unknown,
	Available,
	Unavailable,
}

@(private)
LOCK: sync.Mutex
@(private)
STATE := State.Unknown
@(private)
API_VALUE: API
@(private)
LIBRARY: dynlib.Library
@(private)
COMPILER_HANDLE: rawptr

when ODIN_OS == .Windows {
	@(private="file")
	LIBRARY_NAMES := [?]string{"shaderc_shared.dll"}
} else when ODIN_OS == .Darwin {
	@(private="file")
	LIBRARY_NAMES := [?]string{"libshaderc_shared.dylib", "shaderc_shared.dylib"}
} else {
	@(private="file")
	LIBRARY_NAMES := [?]string{"libshaderc_shared.so", "shaderc_shared.so"}
}

@(private="file")
library_names :: proc() -> []string {
	return LIBRARY_NAMES[:]
}

@(private="file")
kind_for_stage :: proc(stage: Stage) -> c.int {
	switch stage {
	case .Vertex:          return 0
	case .Fragment:        return 1
	case .Compute:         return 2
	case .Geometry:        return 3
	case .Tess_Control:    return 4
	case .Tess_Evaluation: return 5
	case .Raygen:          return 14
	case .Miss:            return 17
	case .Closest_Hit:     return 16
	case .Intersection:    return 18
	case .Callable:        return 19
	case .Task:            return 26
	case .Mesh:            return 27
	}
	return -1
}

@(private="file")
load_api :: proc(lib: dynlib.Library, api: ^API) -> bool {
	entries := [?]struct {
		dst:    rawptr,
		symbol: string,
	}{
		{&api.compiler_initialize, "shaderc_compiler_initialize"},
		{&api.compiler_release, "shaderc_compiler_release"},
		{&api.compile_options_initialize, "shaderc_compile_options_initialize"},
		{&api.compile_options_release, "shaderc_compile_options_release"},
		{&api.set_target_env, "shaderc_compile_options_set_target_env"},
		{&api.set_target_spirv, "shaderc_compile_options_set_target_spirv"},
		{&api.add_macro_definition, "shaderc_compile_options_add_macro_definition"},
		{&api.set_include_callbacks, "shaderc_compile_options_set_include_callbacks"},
		{&api.compile_into_spv, "shaderc_compile_into_spv"},
		{&api.result_release, "shaderc_result_release"},
		{&api.result_get_status, "shaderc_result_get_compilation_status"},
		{&api.result_get_length, "shaderc_result_get_length"},
		{&api.result_get_bytes, "shaderc_result_get_bytes"},
		{&api.result_get_error_message, "shaderc_result_get_error_message"},
	}
	for e in entries {
		addr, found := dynlib.symbol_address(lib, e.symbol)
		if !found || addr == nil do return false
		(^rawptr)(e.dst)^ = addr
	}
	// Optional: older shaderc builds lack debug-info support.
	if addr, found := dynlib.symbol_address(lib, "shaderc_compile_options_set_generate_debug_info"); found && addr != nil {
		(^rawptr)(&api.set_generate_debug_info)^ = addr
	}
	return true
}

@(private="file")
try_load_from :: proc(path: string, api: ^API) -> (dynlib.Library, bool) {
	lib, loaded := dynlib.load_library(path)
	if !loaded do return nil, false
	if !load_api(lib, api) {
		_ = dynlib.unload_library(lib)
		return nil, false
	}
	return lib, true
}

@(private="file")
find_and_load :: proc(compiler_hint_path: string) -> (lib: dynlib.Library, api: API, ok: bool) {
	names := library_names()

	// 1. Next to the resolved glslangValidator binary (same SDK bin dir).
	if len(compiler_hint_path) > 0 {
		dir := filepath.dir(compiler_hint_path)
		if len(dir) > 0 && dir != "." {
			for name in names {
				candidate, join_err := filepath.join({dir, name}, context.allocator)
				if join_err != nil do continue
				loaded, loaded_ok := try_load_from(candidate, &api)
				delete(candidate)
				if loaded_ok do return loaded, api, true
			}
		}
	}

	// 2. VULKAN_SDK / VK_SDK_PATH.
	env_names := []string{"VULKAN_SDK", "VK_SDK_PATH"}
	for env in env_names {
		sdk, found := os.lookup_env_alloc(env, context.temp_allocator)
		if !found || len(sdk) == 0 do continue
		subdirs := []string{"Bin", "Lib", "lib"}
		for sub in subdirs {
			for name in names {
				candidate, join_err := filepath.join({sdk, sub, name}, context.temp_allocator)
				if join_err != nil do continue
				loaded, loaded_ok := try_load_from(candidate, &api)
				if loaded_ok do return loaded, api, true
			}
		}
	}

	// 3. Bare name: let the OS loader search PATH / LD_LIBRARY_PATH.
	for name in names {
		loaded, loaded_ok := try_load_from(name, &api)
		if loaded_ok do return loaded, api, true
	}

	return nil, api, false
}

// likely_available reports whether the shaderc shared library can be found at
// one of the known locations without loading it. Used by the build tool to pick
// a worker count without paying DLL-load cost on all-cached builds.
likely_available :: proc(compiler_hint_path: string) -> bool {
	names := library_names()

	if len(compiler_hint_path) > 0 {
		dir := filepath.dir(compiler_hint_path)
		if len(dir) > 0 && dir != "." {
			for name in names {
				candidate, join_err := filepath.join({dir, name}, context.temp_allocator)
				if join_err == nil && os.exists(candidate) do return true
			}
		}
	}

	env_names := []string{"VULKAN_SDK", "VK_SDK_PATH"}
	for env in env_names {
		sdk, found := os.lookup_env_alloc(env, context.temp_allocator)
		if !found || len(sdk) == 0 do continue
		subdirs := []string{"Bin", "Lib", "lib"}
		for sub in subdirs {
			for name in names {
				candidate, join_err := filepath.join({sdk, sub, name}, context.temp_allocator)
				if join_err == nil && os.exists(candidate) do return true
			}
		}
	}

	return false
}

@(private="file")
ensure_initialized :: proc(compiler_hint_path: string) -> bool {
	sync.mutex_lock(&LOCK)
	defer sync.mutex_unlock(&LOCK)

	if STATE != .Unknown {
		return STATE == .Available
	}

	lib, api, loaded := find_and_load(compiler_hint_path)
	if !loaded {
		STATE = .Unavailable
		return false
	}

	compiler := api.compiler_initialize()
	if compiler == nil {
		_ = dynlib.unload_library(lib)
		STATE = .Unavailable
		return false
	}

	API_VALUE = api
	LIBRARY = lib
	COMPILER_HANDLE = compiler
	STATE = .Available
	return true
}

@(private="file")
include_resolve_cb :: proc "c" (
	user_data: rawptr,
	requested_source: cstring,
	include_type: c.int,
	requesting_source: cstring,
	include_depth: c.size_t,
) -> ^C_Include_Result {
	context = runtime.default_context()
	ctx := cast(^Include_Call_Context)user_data
	alloc := ctx.allocator
	req := string(requested_source)
	reqr := string(requesting_source)
	_ = include_type
	_ = include_depth

	storage := new(Include_Storage, alloc)
	storage.allocator = alloc

	entry: Include_Entry
	if ctx.resolver.resolve != nil {
		entry = ctx.resolver.resolve(ctx.resolver.user_data, reqr, req, alloc)
	} else {
		entry = default_resolve_include(reqr, req, ctx.include_roots, alloc)
	}

	if !entry.ok || len(entry.path) == 0 {
		if len(entry.path) > 0 do delete(entry.path, alloc)
		if len(entry.content) > 0 do delete(entry.content, alloc)

		prefix := "could not resolve include "
		suffix := " from "
		msg_len := len(prefix) + len(req) + len(suffix) + len(reqr)
		buf := make([]u8, msg_len + 1, alloc)
		offset := 0
		copy(buf[offset:], prefix)
		offset += len(prefix)
		copy(buf[offset:], req)
		offset += len(req)
		copy(buf[offset:], suffix)
		offset += len(suffix)
		copy(buf[offset:], reqr)
		buf[msg_len] = 0
		storage.content_buf = buf
		storage.result = C_Include_Result{
			source_name        = cstring(""),
			source_name_length = 0,
			content            = cstring(raw_data(buf)),
			content_length     = c.size_t(msg_len),
			user_data          = nil,
		}
		return &storage.result
	}

	path_len := len(entry.path)
	name_buf := make([]u8, path_len + 1, alloc)
	copy(name_buf, entry.path)
	name_buf[path_len] = 0
	delete(entry.path, alloc)

	storage.path_buf = name_buf
	storage.content_buf = entry.content
	storage.result = C_Include_Result{
		source_name        = cstring(raw_data(name_buf)),
		source_name_length = c.size_t(path_len),
		content            = cstring(raw_data(entry.content)),
		content_length     = c.size_t(len(entry.content)),
		user_data          = nil,
	}
	return &storage.result
}

@(private="file")
include_release_cb :: proc "c" (user_data: rawptr, include_result: ^C_Include_Result) {
	context = runtime.default_context()
	_ = user_data
	if include_result == nil do return

	storage := cast(^Include_Storage)include_result
	alloc := storage.allocator
	if len(storage.path_buf) > 0 do delete(storage.path_buf, alloc)
	if len(storage.content_buf) > 0 do delete(storage.content_buf, alloc)
	free(storage, alloc)
}

@(private="file")
default_resolve_include :: proc(
	including_file: string,
	include_name: string,
	roots: []string,
	alloc: runtime.Allocator,
) -> Include_Entry {
	if len(include_name) == 0 do return {}

	if filepath.is_abs(include_name) {
		if entry, ok := read_include_file(include_name, alloc); ok do return entry
		return {}
	}

	if len(including_file) > 0 {
		dir := filepath.dir(including_file)
		candidate, join_err := filepath.join({dir, include_name}, alloc)
		if join_err == nil {
			cleaned, clean_err := filepath.clean(candidate, alloc)
			delete(candidate, alloc)
			if clean_err == nil {
				if entry, ok := read_include_file(cleaned, alloc); ok {
					delete(cleaned, alloc)
					return entry
				}
				delete(cleaned, alloc)
			}
		}
	}

	for root in roots {
		candidate, join_err := filepath.join({root, include_name}, alloc)
		if join_err != nil do continue
		cleaned, clean_err := filepath.clean(candidate, alloc)
		delete(candidate, alloc)
		if clean_err != nil do continue
		if entry, ok := read_include_file(cleaned, alloc); ok {
			delete(cleaned, alloc)
			return entry
		}
		delete(cleaned, alloc)
	}

	return {}
}

@(private="file")
read_include_file :: proc(path: string, alloc: runtime.Allocator) -> (Include_Entry, bool) {
	if !os.exists(path) || os.is_directory(path) do return {}, false
	data, err := os.read_entire_file_from_path(path, alloc)
	if err != nil do return {}, false
	path_copy := strings.clone(path, alloc)
	return Include_Entry{path = path_copy, content = data, ok = true}, true
}

@(private="file")
is_define_space :: proc(b: u8) -> bool {
	return b == ' ' || b == '\t' || b == '\r' || b == '\n'
}

@(private="file")
add_defines :: proc(options: rawptr, defines: string) {
	index := 0
	for index < len(defines) {
		for index < len(defines) && is_define_space(defines[index]) do index += 1
		start := index
		for index < len(defines) && !is_define_space(defines[index]) do index += 1
		if start == index do break

		token := defines[start:index]
		name := token
		value: string
		has_value := false
		for i in 0 ..< len(token) {
			if token[i] == '=' {
				name = token[:i]
				value = token[i + 1:]
				has_value = true
				break
			}
		}
		if len(name) == 0 do continue

		value_ptr: rawptr
		value_len: c.size_t
		if has_value {
			value_ptr = rawptr(raw_data(value))
			value_len = c.size_t(len(value))
		}
		API_VALUE.add_macro_definition(
			options,
			rawptr(raw_data(name)),
			c.size_t(len(name)),
			value_ptr,
			value_len,
		)
	}
}

// compile_spirv compiles `opts.source` in-process and returns the SPIR-V bytes
// allocated with `opts.allocator`. The caller owns `result.spirv` and
// `result.message` on success/error respectively.
compile_spirv :: proc(opts: Compile_Options) -> Compile_Result {
	alloc := opts.allocator
	if alloc.procedure == nil do alloc = context.allocator

	if !ensure_initialized(opts.compiler_hint_path) {
		return Compile_Result{status = .Unavailable}
	}

	kind := kind_for_stage(opts.stage)
	if kind < 0 {
		return Compile_Result{
			status  = .Error,
			message = strings.clone("unknown shader stage", alloc),
		}
	}

	options := API_VALUE.compile_options_initialize()
	if options == nil {
		return Compile_Result{
			status  = .Error,
			message = strings.clone("shaderc failed to create compile options", alloc),
		}
	}
	defer API_VALUE.compile_options_release(options)

	env_version := opts.target.env_version
	if env_version == 0 do env_version = ENV_VULKAN_1_3
	API_VALUE.set_target_env(options, 0, env_version)
	if opts.target.spirv_version != 0 {
		API_VALUE.set_target_spirv(options, opts.target.spirv_version)
	}
	if opts.generate_debug_info && API_VALUE.set_generate_debug_info != nil {
		API_VALUE.set_generate_debug_info(options)
	}

	add_defines(options, opts.defines)

	call_ctx := Include_Call_Context{
		resolver      = opts.include_resolver,
		include_roots = opts.include_roots,
		allocator     = alloc,
	}
	API_VALUE.set_include_callbacks(
		options,
		cast(rawptr)include_resolve_cb,
		cast(rawptr)include_release_cb,
		&call_ctx,
	)

	path_cstr := strings.clone_to_cstring(opts.input_file_name, alloc)
	defer delete(path_cstr, alloc)

	result := API_VALUE.compile_into_spv(
		COMPILER_HANDLE,
		cstring(raw_data(opts.source)),
		c.size_t(len(opts.source)),
		kind,
		path_cstr,
		cstring("main"),
		options,
	)
	if result == nil {
		return Compile_Result{
			status  = .Error,
			message = strings.clone("shaderc returned null result", alloc),
		}
	}
	defer API_VALUE.result_release(result)

	status := API_VALUE.result_get_status(result)
	if status != 0 {
		msg_ptr := API_VALUE.result_get_error_message(result)
		message := ""
		if msg_ptr != nil do message = strings.clone(string(msg_ptr), alloc)
		if len(message) == 0 do message = strings.clone("shader compilation failed", alloc)
		return Compile_Result{status = .Error, message = message}
	}

	length := int(API_VALUE.result_get_length(result))
	if length <= 0 || length % 4 != 0 {
		return Compile_Result{
			status  = .Error,
			message = strings.clone("shaderc produced an invalid SPIR-V blob", alloc),
		}
	}

	bytes_ptr := API_VALUE.result_get_bytes(result)
	if bytes_ptr == nil {
		return Compile_Result{
			status  = .Error,
			message = strings.clone("shaderc produced no SPIR-V data", alloc),
		}
	}

	spirv := make([]u8, length, alloc)
	bytes := cast([^]u8)bytes_ptr
	copy(spirv, bytes[:length])
	return Compile_Result{status = .Success, spirv = spirv}
}
