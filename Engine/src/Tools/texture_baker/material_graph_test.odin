// Engine/src/Tools/texture_baker/material_graph_test.odin
//
// The baker's material-graph pass: every cooked material gets a `.bgraph`,
// re-cooking with --merge keeps an existing (possibly user-edited) graph, and
// two material names that sanitize to the same stem get distinct files.
package main

import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

import formats "../../Shared/Asset_Formats"

@(private)
test_material_group :: proc(name: string) -> Material_Group {
	g := material_group_default(name)
	g.base_color_factor = {0.8, 0.6, 0.4, 1}
	g.metallic_factor = 0.25
	g.roughness_factor = 0.75
	return g
}

@(test)
test_emit_material_graphs_merge_preserves_existing :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bf_material_graph_*", context.allocator)
	if !testing.expect(t, err == nil, "could not create temp directory") do return
	defer {
		_ = os.remove_all(dir)
		delete(dir, context.allocator)
	}

	groups := [?]Material_Group{test_material_group("Brick Wall.001")}
	written, kept, ok := emit_material_graphs(groups[:], dir, false)
	testing.expect(t, ok, "the first emission succeeds")
	testing.expect_value(t, written, 1)
	testing.expect_value(t, kept, 0)

	rel := formats.material_graph_relative_path("Brick Wall.001", context.allocator)
	defer delete(rel, context.allocator)
	path, join_err := filepath.join({dir, rel}, context.allocator)
	if !testing.expect(t, join_err == nil) do return
	defer delete(path, context.allocator)
	testing.expect(t, os.exists(path), "the graph file was written")

	// Simulate a user edit saved in the editor; a merge reimport must keep it.
	sentinel := "graph version=1 kind=\"Material\"\nmeta key=\"material\" value=\"Brick Wall.001\"\n# edited\n"
	if write_err := os.write_entire_file(path, transmute([]u8)sentinel); write_err != nil {
		testing.fail_now(t, "could not write the sentinel graph")
	}
	written, kept, ok = emit_material_graphs(groups[:], dir, true)
	testing.expect(t, ok)
	testing.expect_value(t, written, 0)
	testing.expect_value(t, kept, 1)
	data, read_err := os.read_entire_file(path, context.allocator)
	if testing.expect(t, read_err == nil) {
		defer delete(data, context.allocator)
		testing.expect(t, strings.contains(string(data), "# edited"), "existing graph was preserved")
	}

	// Without merge the bake rewrites it from the source material.
	written, kept, ok = emit_material_graphs(groups[:], dir, false)
	testing.expect(t, ok)
	testing.expect_value(t, written, 1)
	testing.expect_value(t, kept, 0)
	data2, read_err2 := os.read_entire_file(path, context.allocator)
	if testing.expect(t, read_err2 == nil) {
		defer delete(data2, context.allocator)
		testing.expect(t, !strings.contains(string(data2), "# edited"), "non-merge rewrote the graph")
	}
}

@(test)
test_emit_material_graphs_distinct_colliding_names :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bf_material_graph_collide_*", context.allocator)
	if !testing.expect(t, err == nil, "could not create temp directory") do return
	defer {
		_ = os.remove_all(dir)
		delete(dir, context.allocator)
	}

	groups := [?]Material_Group{
		test_material_group("Brick Wall"),
		test_material_group("Brick_Wall"),
	}
	written, kept, ok := emit_material_graphs(groups[:], dir, false)
	testing.expect(t, ok)
	testing.expect_value(t, written, 2)
	testing.expect_value(t, kept, 0)

	preferred_rel := formats.material_graph_relative_path("Brick Wall", context.allocator)
	defer delete(preferred_rel, context.allocator)
	preferred, join_err := filepath.join({dir, preferred_rel}, context.allocator)
	if !testing.expect(t, join_err == nil) do return
	defer delete(preferred, context.allocator)

	hashed_rel := formats.material_graph_hashed_relative_path("Brick_Wall", context.allocator)
	defer delete(hashed_rel, context.allocator)
	hashed, hashed_err := filepath.join({dir, hashed_rel}, context.allocator)
	if !testing.expect(t, hashed_err == nil) do return
	defer delete(hashed, context.allocator)

	testing.expect(t, os.exists(preferred), "the first material keeps the readable name")
	testing.expect(t, os.exists(hashed), "the colliding material gets the hashed fallback")
	testing.expect(t, !strings.equal_fold(preferred, hashed))

	// Both are preserved on a merge reimport, including the hashed fallback.
	written, kept, ok = emit_material_graphs(groups[:], dir, true)
	testing.expect(t, ok)
	testing.expect_value(t, written, 0)
	testing.expect_value(t, kept, 2)
}

@(test)
test_emit_bmat_merge_keeps_material_with_editable_graph :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "bf_material_bmat_merge_*", context.allocator)
	if !testing.expect(t, err == nil, "could not create temp directory") do return
	defer {
		_ = os.remove_all(dir)
		delete(dir, context.allocator)
	}

	groups := [?]Material_Group{test_material_group("Brick Wall.001")}
	testing.expect(t, emit_bmat(groups[:], dir, nil, false), "the initial material cook writes")
	testing.expect(t, emit_bmat(groups[:], dir, nil, true), "a merge cook writes")

	bmat_path, join_err := filepath.join({dir, "materials", "materials.bmat"}, context.allocator)
	if !testing.expect(t, join_err == nil) do return
	defer delete(bmat_path, context.allocator)

	// Simulate a graph Save baking edited values into the material container.
	edited := formats.BMAT_MATERIAL_INPUT_DEFAULT
	edited.name = "Brick Wall.001"
	edited.base_color_factor = {0.1, 0.2, 0.3, 1}
	edited.metallic_factor = 0.9
	testing.expect(t, formats.bmat_file_upsert_material(bmat_path, edited, context.allocator))

	// No graph yet: a merge cook still refreshes the entry from the source scene.
	testing.expect(t, emit_bmat(groups[:], dir, nil, true), "merge without a graph writes")
	unowned_data, unowned_read := os.read_entire_file(bmat_path, context.allocator)
	if testing.expect(t, unowned_read == nil) {
		defer delete(unowned_data, context.allocator)
		unowned_view, unowned_parsed := formats.bmat_view_parse(unowned_data, context.allocator)
		if testing.expect(t, unowned_parsed) {
			defer formats.bmat_view_destroy(&unowned_view)
			if testing.expect_value(t, len(unowned_view.materials), 1) {
				if math.abs(unowned_view.materials[0].base_color_factor[0] - 0.8) > f32(1e-4) {
					testing.expect(t, false, "without a graph the merge refreshes from the source")
				}
			}
		}
	}

	// Create the editable graph, then merge again: the baked values must survive.
	graph_written, graph_kept, graph_ok := emit_material_graphs(groups[:], dir, false)
	testing.expect(t, graph_ok)
	testing.expect_value(t, graph_written, 1)
	testing.expect_value(t, graph_kept, 0)
	testing.expect(t, formats.bmat_file_upsert_material(bmat_path, edited, context.allocator))
	testing.expect(t, emit_bmat(groups[:], dir, nil, true), "merge with an owned graph writes")

	data, read_err := os.read_entire_file(bmat_path, context.allocator)
	if !testing.expect(t, read_err == nil) do return
	defer delete(data, context.allocator)
	view, parsed := formats.bmat_view_parse(data, context.allocator)
	if !testing.expect(t, parsed) do return
	defer formats.bmat_view_destroy(&view)
	if !testing.expect_value(t, len(view.materials), 1) do return
	material := view.materials[0]
	if math.abs(material.base_color_factor[0] - 0.1) > f32(1e-4) {
		testing.expect(t, false, "the graph-owned material keeps its baked base colour")
	}
	if math.abs(material.metallic_factor - 0.9) > f32(1e-4) {
		testing.expect(t, false, "the graph-owned material keeps its baked metallic")
	}
}
