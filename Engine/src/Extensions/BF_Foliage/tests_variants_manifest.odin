// Cooked variation-set manifest tests: combined and split bakes emit `.bvar`
// descriptors that merge variants and can be parsed by the shared format.
package BF_Foliage

import "core:os"
import "core:strings"
import "core:testing"

import formats "../../Shared/Asset_Formats"

@(test)
test_foliage_bake_emits_variation_manifest :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Static
	species.output.write_lods = false
	species.lod.count = 1
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_manifest.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_manifest.bmodel")
	manifest_path := foliage_variants_manifest_path(model_path, context.allocator)
	_ = os.remove(manifest_path)
	defer {
		_ = os.remove(mesh_path)
		_ = os.remove(model_path)
		_ = os.remove(manifest_path)
		delete(mesh_path, context.allocator)
		delete(model_path, context.allocator)
		delete(manifest_path, context.allocator)
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, "", "",
		"bf_foliage_manifest", "foliage/meshes/bf_foliage_manifest.bmesh", "", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expectf(t, result.ok, "combined bake succeeds: %s", result.message)
	if !result.ok do return
	testing.expect_value(t, result.variation_manifest_path, manifest_path)
	testing.expect(t, len(result.variation_manifest_path) > 0)

	data, read_err := os.read_entire_file(manifest_path, context.allocator)
	testing.expect(t, read_err == nil, "manifest file exists")
	if read_err != nil do return
	defer delete(data, context.allocator)
	parsed, parsed_ok := formats.foliage_variants_parse(string(data), context.allocator)
	defer formats.foliage_variants_destroy(&parsed, context.allocator)
	testing.expect(t, parsed_ok, "manifest parses")
	testing.expect_value(t, len(parsed.variants), 1)
	if len(parsed.variants) == 1 {
		testing.expect_value(t, parsed.variants[0].combined_source, model_path)
		testing.expect_value(t, parsed.variants[0].seed, species.seed)
	}

	// Re-baking after a seed change adds a second variant and keeps the first.
	species.seed = species.seed + 7
	second_generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&second_generation, context.allocator)
	testing.expect(t, second_generation.ok)
	second := foliage_cook_bake(
		&species, &second_generation, mesh_path, model_path, "", "",
		"bf_foliage_manifest", "foliage/meshes/bf_foliage_manifest.bmesh", "", context.allocator,
	)
	defer foliage_bake_result_free(&second, context.allocator)
	testing.expectf(t, second.ok, "second combined bake succeeds: %s", second.message)
	if !second.ok do return
	merged_data, merged_err := os.read_entire_file(manifest_path, context.allocator)
	testing.expect(t, merged_err == nil)
	if merged_err != nil do return
	defer delete(merged_data, context.allocator)
	merged, merged_ok := formats.foliage_variants_parse(string(merged_data), context.allocator)
	defer formats.foliage_variants_destroy(&merged, context.allocator)
	testing.expect(t, merged_ok)
	testing.expect_value(t, len(merged.variants), 2)
}

@(test)
test_foliage_split_bake_emits_split_variant_manifest :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Static
	species.output.write_lods = false
	species.lod.count = 1
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	trunk_mesh := foliage_test_temp_path(t, "bf_foliage_split_trunk.bmesh")
	trunk_model := foliage_test_temp_path(t, "bf_foliage_split_trunk.bmodel")
	branch_mesh := foliage_test_temp_path(t, "bf_foliage_split_branch.bmesh")
	branch_model := foliage_test_temp_path(t, "bf_foliage_split_branch.bmodel")
	manifest_path := foliage_variants_manifest_path(trunk_model, context.allocator)
	_ = os.remove(manifest_path)
	defer {
		for path in ([5]string{trunk_mesh, trunk_model, branch_mesh, branch_model, manifest_path}) {
			_ = os.remove(path)
			delete(path, context.allocator)
		}
	}
	result := foliage_cook_bake_split(
		&species, &generation, trunk_mesh, trunk_model, branch_mesh, branch_model,
		"", "", "bf_foliage_split", "foliage/meshes/trunk.bmesh", "foliage/meshes/branch.bmesh",
		"", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expectf(t, result.ok, "split bake succeeds: %s", result.message)
	if !result.ok do return
	testing.expect_value(t, result.variation_manifest_path, manifest_path)
	data, read_err := os.read_entire_file(manifest_path, context.allocator)
	testing.expect(t, read_err == nil)
	if read_err != nil do return
	defer delete(data, context.allocator)
	parsed, parsed_ok := formats.foliage_variants_parse(string(data), context.allocator)
	defer formats.foliage_variants_destroy(&parsed, context.allocator)
	testing.expect(t, parsed_ok)
	testing.expect_value(t, len(parsed.variants), 1)
	if len(parsed.variants) == 1 {
		variant := parsed.variants[0]
		testing.expect(t, strings.contains(variant.tags, "split"))
		testing.expect_value(t, variant.trunk_source, trunk_model)
		testing.expect_value(t, variant.branch_source, branch_model)
	}
}
