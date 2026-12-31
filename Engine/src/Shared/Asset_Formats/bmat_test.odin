// Engine/src/Shared/Asset_Formats/bmat_test.odin
//
// `.bmat` material-source section round-trip and merge preservation.

package asset_formats

import "core:os"
import "core:path/filepath"
import "core:testing"

@(test)
bmat_material_sources_round_trip :: proc(t: ^testing.T) {
	inputs := [2]Bmat_Material_Input{BMAT_MATERIAL_INPUT_DEFAULT, BMAT_MATERIAL_INPUT_DEFAULT}
	inputs[0].name = "Bark"
	inputs[0].import_source = "import/scenes/Tree/Tree.gltf"
	inputs[1].name = "Leaf"

	data, ok := bmat_encode_materials(inputs[:], false, context.allocator)
	if !testing.expect(t, ok) do return
	defer delete(data, context.allocator)

	view, parsed := bmat_view_parse(data, context.allocator)
	if !testing.expect(t, parsed) do return
	defer bmat_view_destroy(&view)

	testing.expect_value(t, bmat_material_import_source(&view, 0), "import/scenes/Tree/Tree.gltf")
	testing.expect_value(t, bmat_material_import_source(&view, 1), "")
}

@(test)
bmat_upsert_preserves_material_sources :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "bf_bmat_sources_*", context.allocator)
	if !testing.expect(t, dir_err == nil) do return
	defer {
		_ = os.remove_all(dir)
		delete(dir, context.allocator)
	}
	path, join_err := filepath.join({dir, "materials.bmat"}, context.allocator)
	if !testing.expect(t, join_err == nil) do return
	defer delete(path, context.allocator)

	seed := [2]Bmat_Material_Input{BMAT_MATERIAL_INPUT_DEFAULT, BMAT_MATERIAL_INPUT_DEFAULT}
	seed[0].name = "Bark"
	seed[0].import_source = "import/scenes/Tree/Tree.gltf"
	seed[1].name = "Leaf"
	seed[1].import_source = "import/scenes/Tree/Tree.gltf"
	if !testing.expect(t, bmat_write_materials_file(path, seed[:], false, context.allocator)) do return

	// A graph bake of an existing material replaces its data but not its source.
	replacement := BMAT_MATERIAL_INPUT_DEFAULT
	replacement.name = "Bark"
	replacement.base_color_factor = {0.2, 0.3, 0.4, 1}
	if !testing.expect(t, bmat_file_upsert_material(path, replacement, context.allocator)) do return

	data, read_err := os.read_entire_file(path, context.allocator)
	if !testing.expect(t, read_err == nil) do return
	defer delete(data, context.allocator)
	view, parsed := bmat_view_parse(data, context.allocator)
	if !testing.expect(t, parsed) do return
	defer bmat_view_destroy(&view)

	if !testing.expect_value(t, len(view.materials), 2) do return
	testing.expect_value(t, bmat_material_import_source(&view, 0), "import/scenes/Tree/Tree.gltf")
	testing.expect_value(t, bmat_material_import_source(&view, 1), "import/scenes/Tree/Tree.gltf")
	testing.expect_value(t, view.materials[0].base_color_factor, [4]f32{0.2, 0.3, 0.4, 1})
}
