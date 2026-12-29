package rcp

import "core:bytes"
import "core:crypto/hash"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"

@(private="file")
CACHE_DIR :: ".rcp-cache"

// CACHE_KEY_VERSION is mixed into every cache key. Bump it whenever the
// compile command line, target format, or digest algorithm changes so entries
// from a different pipeline are ignored rather than trusted as current.
@(private="file")
CACHE_KEY_VERSION :: "3"

// shader_cache_check reports whether the compiled output for (path, output) is
// current and, when it is not, returns the digest of the source + include graph
// so the caller can store it after a successful compile without hashing twice.
//
// The key covers BOTH the source (transitively, through `#include`) and the
// output path: every profile compiles the same source to a different .spv, so
// keying by source alone would let one profile's hit hide the other profile's
// stale artifact.
//
// This probe is read-only. The entry is only written by shader_cache_store
// after a compile actually succeeds, so a failed or interrupted build cannot
// leave a "current" entry pointing at a missing .spv.
//
// The digest is the sole rebuild signal. We intentionally do NOT also compare
// modification times: a content-identical file that was merely touched (git
// checkout, Syncthing sync, backup restore) must not trigger a recompile.
// Output existence covers a deleted or never-written artifact.
shader_cache_check :: proc(path, output: string, variant := "") -> (digest: []byte, is_current: bool) {
	digest = hash_source_with_includes(path)
	if len(digest) == 0 do return digest, false
	if !os.exists(output) do return digest, false

	entry, ok := cache_entry_path(path, output, variant)
	if !ok do return digest, false
	defer delete(entry)

	cached, read_err := os.read_entire_file_from_path(entry, context.allocator)
	if read_err != nil do return digest, false
	defer delete(cached)

	return digest, bytes.equal(cached, digest)
}

// shader_cache_store records `digest` as the current content signature for
// (path, output). Call only after the compile succeeded and the .spv exists.
shader_cache_store :: proc(path, output: string, digest: []byte, variant := "") {
	if len(digest) == 0 do return

	// Several workers may race to create the directory; an existing one is
	// fine, so the error is deliberately ignored.
	if !os.exists(CACHE_DIR) {
		_ = os.make_directory(CACHE_DIR)
	}

	entry, ok := cache_entry_path(path, output, variant)
	if !ok do return
	defer delete(entry)

	_ = os.write_entire_file(entry, digest)
}

// ============================================================================
// SHARED SPIR-V BLOB CACHE
// ============================================================================
//
// Every profile compiles the same source to the same SPIR-V, but the per-output
// digest entry above is keyed by the output path so switching Debug <-> Editor
// normally recompiles all shaders. The blob cache stores the compiled bytes by
// content digest alone, so a profile whose output directory is missing or stale
// can restore the artifact instead of invoking the compiler again.

@(private="file")
CACHE_DIR_MUTEX: sync.Mutex

@(private="file")
digest_to_hex :: proc(digest: []byte, allocator := context.allocator) -> string {
	buf := make([]u8, len(digest) * 2, allocator)
	digits := "0123456789abcdef"
	for b, i in digest {
		buf[i * 2] = digits[b >> 4]
		buf[i * 2 + 1] = digits[b & 0x0f]
	}
	return string(buf)
}

@(private="file")
cache_blob_path :: proc(digest: []byte, variant := "") -> (string, bool) {
	hex := digest_to_hex(digest)
	defer delete(hex)
	if variant == "" {
		path, err := filepath.join({CACHE_DIR, "spv", CACHE_KEY_VERSION, hex}, context.allocator)
		if err != nil do return "", false
		return path, true
	}
	path, err := filepath.join({CACHE_DIR, "spv", CACHE_KEY_VERSION, variant, hex}, context.allocator)
	if err != nil do return "", false
	return path, true
}

@(private="file")
ensure_parent_directory :: proc(path: string) -> bool {
	dir := filepath.dir(path)
	if len(dir) == 0 || os.exists(dir) do return true

	sync.mutex_lock(&CACHE_DIR_MUTEX)
	defer sync.mutex_unlock(&CACHE_DIR_MUTEX)
	if os.exists(dir) do return true
	return os.make_directory_all(dir) == nil
}

// shader_cache_store_blob copies an existing .spv into the shared blob cache.
// Failures are ignored: the blob cache is an optimisation, not correctness.
shader_cache_store_blob :: proc(output: string, digest: []byte, variant := "") {
	if len(digest) == 0 do return

	blob, ok := cache_blob_path(digest, variant)
	if !ok do return
	defer delete(blob)

	data, read_err := os.read_entire_file_from_path(output, context.allocator)
	if read_err != nil do return
	defer delete(data)

	if !ensure_parent_directory(blob) do return
	_ = os.write_entire_file(blob, data)
}

// shader_cache_restore copies a cached SPIR-V blob to `output` when one exists
// for `digest`. Returns true when the output was restored and the per-output
// entry was updated.
shader_cache_restore :: proc(path, output: string, digest: []byte, variant := "") -> bool {
	if len(digest) == 0 do return false

	blob, ok := cache_blob_path(digest, variant)
	if !ok do return false
	defer delete(blob)

	data, read_err := os.read_entire_file_from_path(blob, context.allocator)
	if read_err != nil do return false
	defer delete(data)

	if !ensure_parent_directory(output) do return false
	if os.write_entire_file(output, data) != nil do return false

	shader_cache_store(path, output, digest, variant)
	return true
}

// cache_entry_path maps (source, output) to its cache file.
@(private="file")
cache_entry_path :: proc(path, output: string, variant := "") -> (string, bool) {
	key := variant == "" ? fmt.aprintf("%s|%s|%s", path, output, CACHE_KEY_VERSION) : fmt.aprintf("%s|%s|%s|%s", path, output, CACHE_KEY_VERSION, variant)
	defer delete(key)
	key_hash := hash.hash_string(.Insecure_MD5, key)
	defer delete(key_hash)
	name := fmt.aprintf("%x", string(key_hash))
	defer delete(name)

	entry, join_err := filepath.join({CACHE_DIR, name}, context.allocator)
	if join_err != nil do return "", false
	return entry, true
}

// ============================================================================
// FILE CONTENT MEMO
// ============================================================================
//
// A build hashes every shader AND its transitive `#include` graph. Shaders
// share most of their includes, so without a memo the same Core.glsl is read
// from disk dozens of times per build. That is pure I/O latency (magnified by
// real-time AV scanning) and dominates a cache-hit build.
//
// The memo is process-global: one rbs invocation compiles shaders once, so the
// files cannot meaningfully change under it. Reads happen outside the lock so
// workers still overlap their I/O; a duplicate read from a race is freed.

@(private)
Cached_File :: struct {
	data:   []u8,
	digest: []u8,
	exists: bool,
}

@(private)
FILE_MEMO_MUTEX: sync.Mutex

@(private)
FILE_MEMO: map[string]Cached_File

// cached_file_content returns the bytes of `path`. `exists` is false when the
// file is missing or unreadable (a zero-byte file still reports exists=true).
// The returned slice is owned by the memo and must not be modified or freed.
@(private)
cached_file_content :: proc(path: string) -> (data: []u8, exists: bool) {
	sync.mutex_lock(&FILE_MEMO_MUTEX)
	if entry, ok := FILE_MEMO[path]; ok {
		sync.mutex_unlock(&FILE_MEMO_MUTEX)
		return entry.data, entry.exists
	}
	sync.mutex_unlock(&FILE_MEMO_MUTEX)

	fresh, read_err := os.read_entire_file_from_path(path, context.allocator)

	sync.mutex_lock(&FILE_MEMO_MUTEX)
	defer sync.mutex_unlock(&FILE_MEMO_MUTEX)
	// Another worker may have populated the entry while we read.
	if entry, ok := FILE_MEMO[path]; ok {
		if read_err == nil do delete(fresh)
		return entry.data, entry.exists
	}

	if FILE_MEMO == nil do FILE_MEMO = make(map[string]Cached_File)

	if read_err != nil {
		FILE_MEMO[strings.clone(path)] = Cached_File{exists = false}
		return nil, false
	}
	digest := hash.hash_bytes(.Insecure_MD5, fresh)
	FILE_MEMO[strings.clone(path)] = Cached_File{data = fresh, digest = digest, exists = true}
	return fresh, true
}

@(private="file")
cached_file_digest :: proc(path: string) -> (digest: []u8, exists: bool) {
	_, content_exists := cached_file_content(path)
	if !content_exists do return nil, false

	sync.mutex_lock(&FILE_MEMO_MUTEX)
	defer sync.mutex_unlock(&FILE_MEMO_MUTEX)
	entry, found := FILE_MEMO[path]
	if !found do return nil, false
	return entry.digest, true
}

// hash_source_with_includes hashes a shader source together with every
// file it includes, transitively.
//
// Each unique file's content is MD5-hashed once and memoized; the per-shader
// digest then combines the include-walk order with (path, file digest) pairs.
// That avoids re-hashing large shared headers (Core.glsl, Atmosphere.glsl, ...)
// for every shader that includes them while keeping path/order sensitivity.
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
	defer delete(visited)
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

	content, exists := cached_file_content(path)
	if !exists do return
	digest, digest_ok := cached_file_digest(path)

	// The file name is part of the digest so moving an include does not
	// silently keep a stale entry valid.
	append(buffer, path[:])
	if digest_ok do append_elems(buffer, ..digest[:])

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

		if resolved := resolve_include_path(path, include_name); len(resolved) > 0 {
			append(&out, resolved)
		}
	}

	return out[:]
}

// resolve_include_path resolves an `#include "..."` target relative to
// the including file, then against the known shader include roots.
//
// Existence is checked through cached_file_content rather than os.exists: the
// winning candidate's content is needed for hashing anyway, so this turns a
// stat + read into a single memoized read.
@(private="package")
resolve_include_path :: proc(including_file, include_name: string) -> string {
	// 1. Relative to the including file's directory.
	// NOTE: os.dir returns a substring of its input, so it must NOT be deleted.
	dir := filepath.dir(including_file)
	candidate, err := filepath.join({dir, include_name}, context.allocator)
	if err == nil {
		if _, exists := cached_file_content(candidate); exists do return candidate
		delete(candidate)
	}

	// 2. Relative to the shader include roots.
	for root in shader_include_roots() {
		candidate, err := filepath.join({root, include_name}, context.allocator)
		if err != nil do continue
		if _, exists := cached_file_content(candidate); exists do return candidate
		delete(candidate)
	}

	return ""
}

@(private)
SHADER_INCLUDE_ROOTS_MUTEX: sync.Mutex
@(private)
SHADER_INCLUDE_ROOTS: []string

// shader_include_roots returns the directories the SPIR-V compiler is
// given as `-I` search paths. They must match process_spirv. The absolute
// paths are resolved once per process because every include lookup consults
// them.
@(private="file")
shader_include_roots :: proc() -> []string {
	sync.mutex_lock(&SHADER_INCLUDE_ROOTS_MUTEX)
	defer sync.mutex_unlock(&SHADER_INCLUDE_ROOTS_MUTEX)

	if SHADER_INCLUDE_ROOTS != nil do return SHADER_INCLUDE_ROOTS

	roots: [dynamic]string
	rels := []string {
		"../../Engine/src/Modules/BF_GPU/Shaders",
		"../../Engine/src/Extensions/BF_GPU_Mesh/Shaders",
		"../../Engine/src/Extensions/BF_GPU_Optics/Shaders",
	}
	for rel in rels {
		abs, err := filepath.abs(rel, context.allocator)
		if err != nil {
			append(&roots, strings.clone(rel))
			continue
		}
		append(&roots, to_forward_slash(abs))
	}
	SHADER_INCLUDE_ROOTS = roots[:]
	return SHADER_INCLUDE_ROOTS
}

@(private="package")
hash_file_content :: proc(path: string) -> []byte {
	content, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil do return {} // return err

	content_hash := hash.hash_bytes(.Insecure_MD5, content)
	return content_hash
}
