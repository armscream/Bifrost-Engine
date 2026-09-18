// Engine/src/Tools/bmap_baker/main.odin
//
// Offline .bmap baking tool: consumes a GLTF / GLB source and
// produces a versioned .bmap for BF_MapDB to stream at runtime.
//
// Usage:
//   bmap_baker <gltf_path> <bmap_path> [--name=<map_name>]
//
// chunk_size + cell_size come from the project's
// Project_Settings (Project/config/project.toml ->
// [spatial_settings]). The tool does NOT call Engine.init; it
// parses the TOML itself and calls into BF_MapDB through the
// public package proc `mapdb_bake_gltf_to_file`.
//
// Built by `./rune build BMAP_BAKER` and run by
// `./rune run BMAP_BAKER` (or directly).

package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core "../../Core"
import MapDB "../../Modules/BF_MapDB"

// ---------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------

Baker_CLI :: struct {
	gltf_path: string,
	bmap_path: string,
	map_name:  string,
}

parse_cli :: proc(args: []string) -> (Baker_CLI, bool) {
	cli: Baker_CLI
	if len(args) < 2 {
		fmt.eprintln("usage: bmap_baker <gltf_path> <bmap_path> [--name=<map_name>]")
		return cli, false
	}
	cli.gltf_path = args[0]
	cli.bmap_path = args[1]
	for a in args[2:] {
		if len(a) > 7 && a[:7] == "--name=" {
			cli.map_name = a[7:]
		}
	}
	return cli, true
}

// ---------------------------------------------------------------------------
// Minimal project.toml parser
// ---------------------------------------------------------------------------
//
// We avoid linking core's TOML parser into a one-shot tool by
// reading the two values we need (spatial_settings.chunk_size,
// spatial_settings.cell_size) with simple string scans. The TOML
// section shape is fixed by `Core/spatial_settings_inline_into` so
// this is safe as long as the schema there is stable.

Project_Spatial :: struct {
	chunk_size: u32, // cells per chunk axis
	cell_size:  f32, // world meters per cell
}

DEFAULT_PROJECT_SPATIAL :: Project_Spatial {
	chunk_size = 16,
	cell_size  = 4.0,
}

find_project_toml :: proc() -> (string, bool) {
	// Walk up from the executable's directory looking for the
	// canonical config/project.toml. The baker normally runs out
	// of <project_root>/bin/Tools/ so the candidates are
	// <exe_dir>/config/project.toml, ../config, ../../config.
	exe_dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return "", false
	}
	defer delete(exe_dir)

	rel_paths := [][]string {
		{"config", "project.toml"},
		{"..", "config", "project.toml"},
		{"..", "..", "config", "project.toml"},
		{"..", "..", "..", "config", "project.toml"},
	}

	for parts in rel_paths {
		joined, jerr := filepath.join(parts, context.allocator)
		if jerr != nil do continue
		if os.exists(joined) do return joined, true
		delete(joined)
	}
	return "", false
}

parse_spatial_from_toml :: proc(path: string) -> Project_Spatial {
	out := DEFAULT_PROJECT_SPATIAL
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintf("warn: could not read %s: %v\n", path, err)
		return out
	}
	defer delete(data)

	// Project_Settings stores spatial_settings as an INLINE table
	// at the top level (e.g. `spatial_settings = { chunk_size = 16, ... }`).
	// slice_section_with_inline finds the inline key and returns
	// the {...} body, with a fallback to a [spatial_settings] section
	// header for projects that still use that form.
	body := slice_section_with_inline(string(data), "spatial_settings")
	if body == "" {
		fmt.eprintln("warn: no [spatial_settings] section / inline table; using defaults")
		return out
	}

	if v, ok := scan_u32(body, "chunk_size"); ok do out.chunk_size = v
	if v, ok := scan_f32(body, "cell_size");  ok do out.cell_size  = v
	return out
}

// slice_section_with_inline returns the substring covering a TOML
// section. Tries `[<name>]` first; falls back to inline-table form
// `<name> = { ... }`. Returns "" when neither form is found.
slice_section_with_inline :: proc(data, name: string) -> string {
	// 1. Section header form: [name]
	header := fmt.tprintf("[%s]", name)
	if strings.contains(data, header) {
		return slice_section(data, header)
	}
	// 2. Inline-table form: name = { ... }
	idx := strings.index(data, name)
	if idx < 0 do return ""
	rest := data[idx + len(name):]
	eq := strings.index(rest, "=")
	if eq < 0 do return ""
	after_eq := strings.trim_space(rest[eq+1:])
	if len(after_eq) == 0 || after_eq[0] != '{' do return ""
	// Walk forward, counting braces. Stop after the matching close
	// brace at depth 0.
	depth := 0
	end := 0
	for end < len(after_eq) {
		c := after_eq[end]
		if c == '{' {
			depth += 1
		} else if c == '}' {
			depth -= 1
			if depth == 0 do break
		}
		end += 1
	}
	return after_eq[:end+1]
}

// slice_section returns the substring of `data` from `header`
// (typically "[section]") up to (but excluding) the next `[` that
// starts a new section header. Returns "" when `header` is missing.
slice_section :: proc(data, header: string) -> string {
	start := strings.index(data, header)
	if start < 0 do return ""
	rest  := data[start + len(header):]
	end   := strings.index_byte(rest, '[')
	if end < 0 do return rest
	return rest[:end]
}

scan_u32 :: proc(body, key: string) -> (u32, bool) {
	i := strings.index(body, key)
	if i < 0 do return 0, false
	after := body[i + len(key):]
	eq := strings.index(after, "=")
	if eq < 0 do return 0, false
	val := strings.trim_space(after[eq+1:])
	end := 0
	for end < len(val) {
		c := val[end]
		if c < '0' || c > '9' do break
		end += 1
	}
	if end == 0 do return 0, false
	return parse_u_digit(val[:end])
}

scan_f32 :: proc(body, key: string) -> (f32, bool) {
	i := strings.index(body, key)
	if i < 0 do return 0, false
	after := body[i + len(key):]
	eq := strings.index(after, "=")
	if eq < 0 do return 0, false
	val := strings.trim_space(after[eq+1:])
	end := 0
	for end < len(val) {
		c := val[end]
		ok_char := c == '-' || c == '+' || c == '.' || (c >= '0' && c <= '9') || c == 'e' || c == 'E'
		if !ok_char do break
		end += 1
	}
	if end == 0 do return 0, false
	return parse_f_digit(val[:end])
}

// Tiny in-package integer / float parsers. We don't pull in
// core:strconv because the baker intentionally keeps its import
// graph minimal.
parse_u_digit :: proc(s: string) -> (u32, bool) {
	if len(s) == 0 do return 0, false
	v: u32 = 0
	for c in s {
		if c < '0' || c > '9' do return 0, false
		v = v * 10 + u32(c - '0')
	}
	return v, true
}

parse_f_digit :: proc(s: string) -> (f32, bool) {
	if len(s) == 0 do return 0, false

	// Very small atof: handles "123", "1.5", "-3.14", "1e3",
	// "1.5E-2". Doesn't handle inf / nan; the bake tool only reads
	// values the engine wrote itself.
	sign: f32 = 1
	idx := 0
	if s[idx] == '-' || s[idx] == '+' {
		if s[idx] == '-' do sign = -1
		idx += 1
	}

	integer: f32 = 0
	had_digit := false
	for idx < len(s) {
		c := s[idx]
		if c >= '0' && c <= '9' {
			integer = integer * 10 + f32(c - '0')
			had_digit = true
			idx += 1
		} else do break
	}

	frac: f32 = 0
	if idx < len(s) && s[idx] == '.' {
		idx += 1
		div: f32 = 10
		for idx < len(s) {
			c := s[idx]
			if c >= '0' && c <= '9' {
				frac += f32(c - '0') / div
				div *= 10
				had_digit = true
				idx += 1
			} else do break
		}
	}

	if !had_digit do return 0, false

	out: f32 = (integer + frac) * sign

	if idx < len(s) && (s[idx] == 'e' || s[idx] == 'E') {
		idx += 1
		esign: f32 = 1
		if idx < len(s) && (s[idx] == '-' || s[idx] == '+') {
			if s[idx] == '-' do esign = -1
			idx += 1
		}
		exp: u32 = 0
		had_exp_digit := false
		for idx < len(s) {
			c := s[idx]
			if c >= '0' && c <= '9' {
				exp = exp * 10 + u32(c - '0')
				had_exp_digit = true
				idx += 1
			} else do break
		}
		if !had_exp_digit do return 0, false
		mul: f32 = 1
		for i in 0 ..< exp {
			mul *= 10
		}
		if esign < 0 do mul = 1.0 / mul
		out *= mul
	}

	return out, true
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

main :: proc() {
	cli, ok := parse_cli(os.args[1:])
	if !ok {
		os.exit(2)
	}

	toml_path, toml_ok := find_project_toml()
	if !toml_ok {
		fmt.eprintln("warn: no project.toml found; using default spatial settings")
	}

	spatial := parse_spatial_from_toml(toml_path) if toml_ok else DEFAULT_PROJECT_SPATIAL
	chunk_world := f32(spatial.chunk_size) * spatial.cell_size

	fmt.println("=================================================")
	fmt.println(" BIFROST BMAP BAKER")
	fmt.println("=================================================")
	fmt.printfln("  gltf      : %s", cli.gltf_path)
	fmt.printfln("  out       : %s", cli.bmap_path)
	fmt.printfln("  name      : %s", cli.map_name)
	fmt.printfln("  project.toml: %s", toml_path if toml_ok else "<none>")
	fmt.printfln("  chunk_size: %d cells * %.2f m = %.2f m",
		spatial.chunk_size, spatial.cell_size, chunk_world)
	fmt.println("=================================================")

	// Initialise Core's project settings so BF_MapDB's
	// project_chunk_size_get() pulls the right values. The baker
	// is a static-link consumer; Engine.init is never called.
	Core.inject_default_project_settings()

	if toml_ok {
		ps := Core.project_settings_get()
		if ps != nil {
			ps.spatial_settings.chunk_size = spatial.chunk_size
			ps.spatial_settings.cell_size  = spatial.cell_size
		}
	}

	if dir := filepath.dir(cli.bmap_path); len(dir) > 0 && dir != "." && dir != ".." {
		if mk_err := os.make_directory_all(dir); mk_err != nil {
			fmt.eprintf("error: could not create %s: %v\n", dir, mk_err)
			os.exit(3)
		}
	}

	res := MapDB.mapdb_bake_gltf_to_file(cli.gltf_path, cli.bmap_path, cli.map_name)
	if res.error != .None {
		fmt.eprintf("error: bake failed: %v (%s)\n", res.error, res.message)
		os.exit(1)
	}

	fmt.println("[ok] baked .bmap")
}
