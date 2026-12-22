// Engine/src/Tools/texture_baker/material_graphs.odin
//
// Emits one editable `.bgraph` per cooked material under
// `<output_dir>/graphs/materials/`. The graph mirrors the PBR factors and
// texture slots written to `materials.bmat`, so an imported mesh's materials
// open as node graphs in the editor instead of only flat material entries.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"

import formats "../../Shared/Asset_Formats"

// material_graph_owned_by reports whether an existing graph's metadata declares
// `name`. An unreadable or unlabelled file is treated as owned by another
// material so a collision never overwrites a hand-authored graph.
@(private)
material_graph_owned_by :: proc(path, name: string) -> bool {
	data, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil do return false
	meta := formats.material_graph_metadata_parse(string(data), context.temp_allocator)
	return len(meta.material_name) > 0 && meta.material_name == name
}

// material_graph_exists_for reports whether the output tree already has a graph
// owned by `name`. The editor seeds existing graphs before a merge cook, so a
// matching graph means the material was already imported and its `.bgraph` and
// baked `.bmat` entry are the authoritative edit surface.
material_graph_exists_for :: proc(out_dir, name: string) -> bool {
	preferred_rel := formats.material_graph_relative_path(name, context.temp_allocator)
	if preferred, join_err := filepath.join({out_dir, preferred_rel}, context.temp_allocator);
	   join_err == nil && os.exists(preferred) && material_graph_owned_by(preferred, name) {
		return true
	}
	hashed_rel := formats.material_graph_hashed_relative_path(name, context.temp_allocator)
	if hashed, join_err := filepath.join({out_dir, hashed_rel}, context.temp_allocator);
	   join_err == nil && os.exists(hashed) && material_graph_owned_by(hashed, name) {
		return true
	}
	return false
}

@(private)
material_graph_source_from_group :: proc(group: Material_Group) -> formats.Material_Graph_Source {
	source: formats.Material_Graph_Source
	source.name = group.name
	for slot in 0 ..< formats.BMAT_SLOT_COUNT {
		if slot < len(group.texture_paths) {
			source.texture_sources[slot] = group.texture_paths[slot]
		}
	}
	source.base_color_factor = group.base_color_factor
	source.emissive_factor = group.emissive_factor
	source.emissive_strength = group.emissive_strength
	source.metallic_factor = group.metallic_factor
	source.roughness_factor = group.roughness_factor
	source.occlusion_strength = group.occlusion_strength
	source.double_sided = group.double_sided
	source.transparent = group.alpha_mode == 2
	source.alpha_tested = group.alpha_mode == 1
	source.alpha_to_coverage = group.alpha_to_coverage
	return source
}

// emit_material_graphs writes one graph file per group. With `merge`, an
// existing graph is kept so edits saved in the editor survive a reimport of the
// material's source scene; delete the file to regenerate it from the source.
emit_material_graphs :: proc(
	groups: []Material_Group,
	out_dir: string,
	merge := false,
) -> (written, kept: int, ok: bool) {
	ok = true
	for group in groups {
		preferred_rel := formats.material_graph_relative_path(group.name, context.allocator)
		defer delete(preferred_rel, context.allocator)
		preferred_path, join_err := filepath.join({out_dir, preferred_rel}, context.allocator)
		if join_err != nil {
			fmt.eprintf("texture_baker: bad material graph path for %q: %v\n", group.name, join_err)
			ok = false
			continue
		}
		out_path := preferred_path
		if os.exists(out_path) && !material_graph_owned_by(out_path, group.name) {
			hashed_rel := formats.material_graph_hashed_relative_path(group.name, context.allocator)
			defer delete(hashed_rel, context.allocator)
			hashed_path, hashed_err := filepath.join({out_dir, hashed_rel}, context.allocator)
			if hashed_err != nil {
				fmt.eprintf(
					"texture_baker: bad material graph path for %q: %v\n", group.name, hashed_err,
				)
				delete(out_path, context.allocator)
				ok = false
				continue
			}
			delete(out_path, context.allocator)
			out_path = hashed_path
		}
		defer delete(out_path, context.allocator)

		if merge && os.exists(out_path) {
			kept += 1
			continue
		}

		if dir := filepath.dir(out_path); len(dir) > 0 {
			if mk_err := os.make_directory_all(dir); mk_err != nil {
				fmt.eprintf("texture_baker: cannot create %s: %v\n", dir, mk_err)
				ok = false
				continue
			}
		}

		source := material_graph_source_from_group(group)
		text := formats.material_graph_build_text(source, context.allocator)
		defer delete(text, context.allocator)
		if write_err := os.write_entire_file(out_path, transmute([]u8)text); write_err != nil {
			fmt.eprintf("texture_baker: write %s failed: %v\n", out_path, write_err)
			ok = false
			continue
		}
		written += 1
	}
	return
}
