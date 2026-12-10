package rbs

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import sysinfo "core:sys/info"

@(private="package")
install_dependencies :: proc(ctx: Context, profile: Profile) -> Error {
    for dep in ctx.dependencies {
        if !os.exists(dep) { return .Dependency_Does_Not_Exist }

        relative_path := strings.join({ profile.output, filepath.base(dep) }, "/")
        defer delete(relative_path)
        
        install_path, _ := filepath.abs(filepath.dir(relative_path), context.allocator)
        defer delete(install_path)

        full_path := fmt.aprintf("%s/%s", install_path, filepath.base(relative_path))
        defer delete(full_path)

        dep_path, _ := filepath.abs(dep, context.allocator)
        defer delete(dep_path)

        if err := os.copy_file(full_path, dep_path); err != nil {
            fmt.eprintfln("Failed to copy %s, %s", dep, err)
            return err
        }
    }

    return nil
}

copy :: proc(p: Profile, from: string, to: string, overwrite: bool = false) -> Error {
    output_copy_dir, err := filepath.join({p.output, to}, context.allocator)
    if err != nil do return err
    defer delete(output_copy_dir)

    return process_copy(from, from, output_copy_dir, overwrite)
}

@(private="file")
process_copy :: proc(original_from: string, from: string, to: string, overwrite: bool) -> Error {
    if os.is_dir(from) {
        extra := strings.trim_prefix(from, original_from)
        new_dir, _ := strings.concatenate({to, extra})
        defer delete(new_dir)

        if !os.exists(new_dir) {
            err := os.make_directory(new_dir)
            if err != nil {
                fmt.eprintf("Failed to create directory %s: %s", new_dir, err)
                return err
            }
        }

        dir, err := os.open(from)
        if err != nil {
            fmt.eprintfln("Failed to open directory %s: %s", from, err)
            return err
        }

        defer os.close(dir)

        files: []os.File_Info
        files, err = os.read_dir(dir, -1, context.allocator)
        if err != nil {
            fmt.eprintfln("Failed to read files from %s: %s", from, err)
            return err
        }
        defer delete(files)

        for file in files {
            defer os.file_info_delete(file, context.allocator)
            // Build the child path from the directory we opened rather than
            // file.fullpath: some platforms report an absolute fullpath, which
            // breaks the trim_prefix-based original_from mapping below.
            child_path, join_err := filepath.join({from, file.name}, context.allocator)
            if join_err != nil {
                fmt.eprintfln("Failed to join %s / %s: %s", from, file.name, join_err)
                return join_err
            }
            defer delete(child_path)

            // Normalize separators so trim_prefix against original_from
            // (which uses forward slashes) sees a matching prefix.
            child_norm, _ := strings.replace(child_path, "\\", "/", -1)
            defer delete(child_norm)

            copy_err := process_copy(original_from, child_norm, to, overwrite)
            if copy_err != nil { return copy_err }
        }

        return nil
    }

    extra := strings.trim_prefix(from, original_from)
    real_to := strings.concatenate({to, extra})
    defer delete(real_to)

    // Never copy baked runtime caches. The environment bake cache is generated
    // at runtime next to the source HDR and keyed on that HDR's mtime; copying
    // a stale source-tree cache over it forces a full re-bake every launch.
    if strings.has_suffix(from, ".envcache") do return nil

    // Skip files that are already identical. Copying ../import and ../assets
    // on every build otherwise rewrites the HDRs and every cooked asset,
    // which costs real I/O on a 70 MB EXR.
    //
    // `overwrite` bypasses the check for small files whose content can change
    // without changing size or mtime enough to be noticed here - the project
    // configuration in particular. A stale config next to the executable
    // silently overrides every setting the user just edited (it caused a
    // missing environment HDR for exactly this reason).
    from_info, from_err := os.stat(from, context.allocator)
    if from_err == nil {
        defer os.file_info_delete(from_info, context.allocator)
        if !overwrite {
            if to_info, to_err := os.stat(real_to, context.allocator); to_err == nil {
                same := to_info.size == from_info.size &&
                    to_info.modification_time == from_info.modification_time
                os.file_info_delete(to_info, context.allocator)
                if same do return nil
            }
        }
    }

    // Copy to a sibling temp file and rename it into place. A live watcher writes
    // these files while the engine reads them, so a direct overwrite could expose
    // a half-written payload. Renames within one directory are atomic.
    tmp := strings.concatenate({real_to, ".copy.tmp"})
    defer delete(tmp)

    if copy_err := os.copy_file(tmp, from); copy_err != nil {
        fmt.eprintfln("Failed to copy: %s (from=%s to=%s)", copy_err, from, tmp)
        _ = os.remove(tmp)
        return copy_err
    }

    // Preserve the source mtime. Downstream caches key on file times (BF_GPU
    // invalidates its environment bake when the HDR's mtime changes), so a
    // plain copy would force a full re-bake on the next launch.
    if from_err == nil {
        _ = os.chtimes(tmp, from_info.modification_time, from_info.modification_time)
    }

    if rename_err := os.rename(tmp, real_to); rename_err != nil {
        // Windows rename does not replace an existing destination.
        _ = os.remove(real_to)
        if retry_err := os.rename(tmp, real_to); retry_err != nil {
            fallback_err := os.copy_file(real_to, tmp)
            _ = os.remove(tmp)
            if fallback_err != nil {
                fmt.eprintfln("Failed to copy: %s (from=%s to=%s)", fallback_err, from, real_to)
                return fallback_err
            }
        }
    }

    return nil
}

// ============================================================================
// PARALLEL TREE COPY
// ============================================================================
//
// The cooked asset tree is multi-gigabyte and thousands of files. Mirroring it
// one file at a time leaves the disk idle between syscalls, so a first copy or
// a large re-cook is needlessly slow. The walk (directory creation + the
// size/mtime "already identical" check) stays serial because it is metadata
// work; only the payload copies fan out across workers.

@(private)
Copy_Item :: struct {
	from:  string,
	to:    string,
	mtime: time.Time,
}

@(private)
Copy_Item_Set :: struct {
	items: [dynamic]Copy_Item,
	// keep is the set of destination-relative paths (normalized, forward
	// slashes) that exist in the source, so the prune pass can remove anything
	// else. Only populated when pruning is requested.
	keep:      map[string]bool,
	keep_keys: [dynamic]string, // owned copies of the keep keys, freed at cleanup
}

// normalize_copy_path returns a forward-slash form of `path` (allocated).
@(private)
normalize_copy_path :: proc(path: string) -> string {
	out, _ := strings.replace(path, "\\", "/", -1)
	return out
}

// copy_is_reserved_name reports whether a file's base name is a Windows device
// name (CON, PRN, AUX, NUL, COM1-9, LPT1-9). Such entries cannot be opened as
// ordinary files: os.stat returns INVALID_FUNCTION, which used to abort the
// whole asset mirror. A synced tree can contain one (a stray `nul`), so the
// copier skips them instead of failing.
@(private)
copy_is_reserved_name :: proc(name: string) -> bool {
	base := name
	if dot := strings.index_byte(base, '.'); dot >= 0 do base = base[:dot]
	base = strings.trim_right(base, " ")
	if len(base) == 0 do return false
	if strings.equal_fold(base, "con") || strings.equal_fold(base, "prn") ||
	   strings.equal_fold(base, "aux") || strings.equal_fold(base, "nul") {
		return true
	}
	if len(base) == 4 {
		head := base[:3]
		c := base[3]
		if (strings.equal_fold(head, "com") || strings.equal_fold(head, "lpt")) &&
		   c >= '1' && c <= '9' {
			return true
		}
	}
	return false
}

@(private)
copy_collect :: proc(original_from, from, to: string, set: ^Copy_Item_Set, record_keep: bool) -> Error {
	if os.is_dir(from) {
		extra := strings.trim_prefix(from, original_from)
		new_dir := strings.concatenate({to, extra})
		defer delete(new_dir)

		if !os.exists(new_dir) {
			if mk_err := os.make_directory_all(new_dir); mk_err != nil {
				fmt.eprintf("Failed to create directory %s: %s", new_dir, mk_err)
				return mk_err
			}
		}

		dir, open_err := os.open(from)
		if open_err != nil {
			fmt.eprintfln("Failed to open directory %s: %s", from, open_err)
			return open_err
		}
		defer os.close(dir)

		files, read_err := os.read_dir(dir, -1, context.allocator)
		if read_err != nil {
			fmt.eprintfln("Failed to read files from %s: %s", from, read_err)
			return read_err
		}
		defer delete(files)

		for file in files {
			defer os.file_info_delete(file, context.allocator)
			if copy_is_reserved_name(file.name) {
				fmt.eprintfln("  [skip] reserved device name in asset tree: %s", file.name)
				continue
			}
			child_path, join_err := filepath.join({from, file.name}, context.allocator)
			if join_err != nil do return join_err
			child_norm, _ := strings.replace(child_path, "\\", "/", -1)
			collect_err := copy_collect(original_from, child_norm, to, set, record_keep)
			delete(child_path)
			delete(child_norm)
			if collect_err != nil do return collect_err
		}
		return nil
	}

	// Never copy baked runtime caches; see process_copy for the reason.
	if strings.has_suffix(from, ".envcache") do return nil

	extra := strings.trim_prefix(from, original_from)
	real_to := strings.concatenate({to, extra})
	defer delete(real_to)

	// Record the destination-relative path of every source file (changed or not)
	// so the prune pass knows what is allowed to remain in the destination.
	if record_keep {
		if set.keep == nil do set.keep = make(map[string]bool)
		key := strings.clone(extra)
		set.keep[key] = true
		append(&set.keep_keys, key)
	}

	from_info, from_err := os.stat(from, context.allocator)
	if from_err != nil do return from_err
	defer os.file_info_delete(from_info, context.allocator)

	if to_info, to_err := os.stat(real_to, context.allocator); to_err == nil {
		same := to_info.size == from_info.size &&
			to_info.modification_time == from_info.modification_time
		os.file_info_delete(to_info, context.allocator)
		if same do return nil
	}

	append(&set.items, Copy_Item{
		from  = strings.clone(from),
		to    = strings.clone(real_to),
		mtime = from_info.modification_time,
	})
	return nil
}

@(private)
copy_one_item :: proc(item: Copy_Item) -> Error {
	// Copy to a sibling temp file and rename into place: a live watcher writes
	// these files while the engine reads them, so a direct overwrite could
	// expose a half-written payload. Renames within one directory are atomic.
	tmp := strings.concatenate({item.to, ".copy.tmp"})
	defer delete(tmp)

	if err := os.copy_file(tmp, item.from); err != nil {
		fmt.eprintfln("Failed to copy: %s (from=%s to=%s)", err, item.from, tmp)
		_ = os.remove(tmp)
		return err
	}

	// Preserve the source mtime so the next sync sees the file as unchanged and
	// downstream caches keyed on file times stay valid.
	_ = os.chtimes(tmp, item.mtime, item.mtime)

	if rename_err := os.rename(tmp, item.to); rename_err != nil {
		// Windows rename does not replace an existing destination.
		_ = os.remove(item.to)
		if retry_err := os.rename(tmp, item.to); retry_err != nil {
			fallback_err := os.copy_file(item.to, tmp)
			_ = os.remove(tmp)
			if fallback_err != nil {
				fmt.eprintfln("Failed to copy: %s (from=%s to=%s)", fallback_err, item.from, item.to)
				return fallback_err
			}
		}
	}
	return nil
}

@(private)
Copy_Job_Context :: struct {
	items:  ^[dynamic]Copy_Item,
	next:   ^int,
	failed: ^int,
}

@(private)
copy_worker :: proc(ctx: Copy_Job_Context) {
	for {
		idx := sync.atomic_add(ctx.next, 1)
		if idx >= len(ctx.items^) do return
		if copy_one_item(ctx.items^[idx]) != nil {
			sync.atomic_add(ctx.failed, 1)
		}
	}
}

// ============================================================================
// STALE FILE PRUNING
// ============================================================================
//
// The mirror only ever adds/updates files, so a source file deleted between
// builds would otherwise linger in the destination forever (a removed level or
// a re-cooked mesh keeps being served by the runtime). Pruning walks the
// destination and removes files that are not present in the source mirror.
//
// Runtime bake caches (`.envcache`, written next to the source HDR) are kept as
// long as the HDR they belong to still exists, and dropped with it otherwise.

@(private)
prune_stale_files :: proc(root: string, keep: ^map[string]bool, removed: ^int) {
	root_norm := normalize_copy_path(root)
	defer delete(root_norm)
	prune_stale_dir(root, root_norm, keep, removed)
}

@(private)
prune_stale_dir :: proc(dir, root_norm: string, keep: ^map[string]bool, removed: ^int) {
	entries, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil do return // a missing destination root is fine
	defer delete(entries)

	for e in entries {
		full, join_err := filepath.join({dir, e.name}, context.allocator)
		if join_err != nil {
			os.file_info_delete(e, context.allocator)
			continue
		}

		if e.type == .Directory {
			prune_stale_dir(full, root_norm, keep, removed)
			delete(full)
		} else if e.type == .Regular {
			full_norm := normalize_copy_path(full)
			rel := full_norm
			if strings.has_prefix(full_norm, root_norm) {
				rel = full_norm[len(root_norm):]
			}

			stale := true
			if rel in keep^ {
				stale = false
			} else if strings.has_suffix(rel, ".envcache") {
				// Keep the bake cache only while the HDR it is keyed on still exists.
				base := rel[:len(rel) - len(".envcache")]
				stale = !(base in keep^)
			}

			if stale && os.remove(full) == nil {
				removed^ += 1
			}

			delete(full_norm)
			delete(full)
		} else {
			delete(full)
		}
		os.file_info_delete(e, context.allocator)
	}
}

// copy_parallel mirrors `from` into `<p.output>/<to>`, copying only files whose
// size or mtime differs and spreading the payload copies across a worker pool.
// `workers <= 0` selects the logical core count (capped at 8). When `prune` is
// set, files in the destination that no longer exist in the source are removed.
copy_parallel :: proc(p: Profile, from, to: string, workers := 0, prune := false) -> Error {
	output_copy_dir, join_err := filepath.join({p.output, to}, context.allocator)
	if join_err != nil do return join_err
	defer delete(output_copy_dir)

	set: Copy_Item_Set
	defer {
		for item in set.items {
			delete(item.from)
			delete(item.to)
		}
		delete(set.items)
		delete(set.keep)
		for key in set.keep_keys do delete(key)
		delete(set.keep_keys)
	}

	if collect_err := copy_collect(from, from, output_copy_dir, &set, prune); collect_err != nil {
		return collect_err
	}

	failed := 0
	if len(set.items) > 0 {
		n := workers
		if n <= 0 {
			if _, logical, ok := sysinfo.cpu_core_count(); ok && logical > 0 {
				n = min(logical, 8)
			} else {
				n = 4
			}
		}
		if n > len(set.items) do n = len(set.items)
		if n < 1 do n = 1

		if n == 1 {
			for item in set.items {
				if copy_one_item(item) != nil do failed += 1
			}
		} else {
			fmt.printfln("  [copy] %d changed file(s) -> %s (%d workers)", len(set.items), output_copy_dir, n)

			next, thread_failed: int
			ctx := Copy_Job_Context{&set.items, &next, &thread_failed}

			threads: [dynamic]^thread.Thread
			defer delete(threads)
			for _ in 0 ..< n {
				append(&threads, thread.create_and_start_with_poly_data(ctx, copy_worker))
			}
			for t in threads {
				thread.join(t)
				thread.destroy(t)
			}
			failed = thread_failed
		}
	}

	if prune {
		removed := 0
		prune_stale_files(output_copy_dir, &set.keep, &removed)
		if removed > 0 {
			fmt.printfln("  [prune] removed %d stale file(s) from %s", removed, output_copy_dir)
		}
	}

	if failed > 0 {
		fmt.eprintfln("  [warn] %d file(s) failed to copy", failed)
		return RBS_Error.Script_Error
	}
	return nil
}