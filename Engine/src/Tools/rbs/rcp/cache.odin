package rcp

import "core:fmt"
import "core:crypto/hash"
import "core:os"
import "core:path/filepath"
import "core:strings"

@(private="file")
CACHE_DIR :: ".rcp-cache"

// check_cache reports whether the compiled output for `path` is still
// up to date.
//
// The cache key covers the shader source AND every file it pulls in
// through `#include`. Hashing only the top-level source means a change
// to a shared include (Mesh.glsl, Core.glsl, ...) silently leaves the
// dependent shaders stale - the build reports them as cached and the
// runtime keeps executing the old SPIR-V.
check_cache :: proc(path: string, output: string) -> (is_cached: bool) {
    // create cache dir
    if !os.exists(CACHE_DIR) {
        assert(os.make_directory(CACHE_DIR) == nil, "Failed to create rcp cache directory")
    }

    // hash the path
    path_hash := hash.hash_string(.Insecure_MD5, path)
    defer delete(path_hash)
    s_hash := fmt.aprintf("%x", string(path_hash))
    defer delete(s_hash)

    full_hash_path, join_err := filepath.join({ CACHE_DIR, s_hash }, context.allocator)
    if join_err != nil {
        return false
    }
    defer delete(full_hash_path)

    file: ^os.File
    defer os.close(file)
    if !os.exists(full_hash_path) do file, _ = os.create(full_hash_path)
    else do file, _ = os.open(full_hash_path)

    cached_content, some_err := os.read_entire_file_from_file(file, context.allocator)
    defer delete(cached_content)
    assert(some_err == nil, "Failed to load cached content")

    path_content_hash := hash_source_with_includes(path)
    defer delete(path_content_hash)

    // Match either by direct hash (legacy format) or by hash-prefix.
    same_content := len(cached_content) == len(path_content_hash) &&
                     strings.compare(cast(string)cached_content, cast(string)path_content_hash) == 0

    if same_content && os.exists(output) {
        return true
    }

    write_err := os.write_entire_file(full_hash_path, path_content_hash)
    _ = write_err

    return false
}

// hash_source_with_includes hashes a shader source together with every
// file it includes, transitively.
//
// The include search roots are the ones the SPIR-V compiler is invoked
// with (see process_spirv): the module shader root and the extension
// shader root. A missing include simply contributes nothing; the
// compiler reports the real error.
@(private="package")
hash_source_with_includes :: proc(path: string) -> []byte {
    buffer: [dynamic]u8
    defer delete(buffer)

    visited: map[string]bool
    collect_source_with_includes(path, &buffer, &visited)

    return hash.hash_bytes(.Insecure_MD5, buffer[:])
}

@(private="file")
collect_source_with_includes :: proc(
    path: string,
    buffer: ^[dynamic]u8,
    visited: ^map[string]bool,
) {
    if path == "" do return
    if visited[path] do return
    visited[path] = true

    content, err := os.read_entire_file_from_path(path, context.allocator)
    if err != nil do return
    defer delete(content)

    // The file name is part of the digest so moving an include does not
    // silently keep a stale entry valid.
    append(buffer, path[:])
    append_elems(buffer, ..content[:])

    // Hash every included file after the including file's content so
    // the digest order is deterministic.
    for include_path in collect_includes(path, content) {
        collect_source_with_includes(include_path, buffer, visited)
    }
}

// collect_includes returns the resolved paths of the files a shader
// source includes.
@(private="file")
collect_includes :: proc(path: string, content: []u8) -> []string {
    out: [dynamic]string

    text := string(content)
    marker := "#include"
    search_from := 0

    for {
        idx := strings.index(text[search_from:], marker)
        if idx < 0 do break
        idx += search_from

        // Skip the rest of the directive line.
        line_end := strings.index(text[idx:], "\n")
        if line_end < 0 do break
        line_end += idx

        directive := text[idx:line_end]
        search_from = line_end + 1

        open_quote := strings.index(directive, "\"")
        if open_quote < 0 do continue
        close_quote := strings.index(directive[open_quote + 1:], "\"")
        if close_quote < 0 do continue
        include_name := directive[open_quote + 1:][:close_quote]
        if len(include_name) == 0 do continue

        resolved := resolve_include_path(path, include_name)
        if len(resolved) > 0 do append(&out, resolved)
    }

    return out[:]
}

// resolve_include_path resolves an `#include "..."` target relative to
// the including file, then against the known shader include roots.
@(private="file")
resolve_include_path :: proc(including_file, include_name: string) -> string {
    // 1. Relative to the including file's directory.
    dir := filepath.dir(including_file)
    candidate, err := filepath.join({dir, include_name}, context.allocator)
    if err == nil {
        if os.exists(candidate) do return candidate
        delete(candidate)
    }

    // 2. Relative to the shader include roots.
    for root in shader_include_roots() {
        candidate, err := filepath.join({root, include_name}, context.allocator)
        if err != nil do continue
        if os.exists(candidate) do return candidate
        delete(candidate)
    }

    return ""
}

// shader_include_roots returns the directories the SPIR-V compiler is
// given as `-I` search paths. They must match process_spirv.
@(private="file")
shader_include_roots :: proc() -> []string {
    roots: [dynamic]string
    rels := []string {
        "../../Engine/src/Modules/BF_GPU/Shaders",
        "../../Engine/src/Extensions/BF_GPU_Mesh/Shaders",
    }
    for rel in rels {
        abs, err := filepath.abs(rel, context.allocator)
        if err != nil {
            append(&roots, strings.clone(rel))
            continue
        }
        append(&roots, to_forward_slash(abs))
    }
    return roots[:]
}

@(private="package")
hash_file_content :: proc(path: string) -> []byte {
    content, err := os.read_entire_file_from_path(path, context.allocator)
    if err != nil do return {} // return err

    content_hash := hash.hash_bytes(.Insecure_MD5, content)
    return content_hash
}
