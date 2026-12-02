package rbs

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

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

    copy_err := os.copy_file(real_to, from)
    if copy_err != nil {
        fmt.eprintfln("Failed to copy: %s (from=%s to=%s)", copy_err, from, real_to)
        return copy_err
    }

    // Preserve the source mtime. Downstream caches key on file times (BF_GPU
    // invalidates its environment bake when the HDR's mtime changes), so a
    // plain copy would force a full re-bake on the next launch.
    if from_err == nil {
        _ = os.chtimes(real_to, from_info.modification_time, from_info.modification_time)
    }

    return nil
}