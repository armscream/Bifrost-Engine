// Cooked variation-set manifest output. Each bake records the baked asset(s)
// in a `.bvar` text manifest beside the model so PCG can expand the set into
// deterministic variants without opening `.bspecies`. Re-baking a variant
// replaces its record and keeps other previously baked variants.
package BF_Foliage

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"

import formats "../../Shared/Asset_Formats"

foliage_variants_manifest_path :: proc(model_path: string, allocator := context.allocator) -> string {
	if len(model_path) == 0 do return ""
	start := len(model_path)
	for start > 0 && model_path[start - 1] != '/' && model_path[start - 1] != '\\' do start -= 1
	dot := -1
	for i := len(model_path) - 1; i >= start; i -= 1 {
		if model_path[i] == '.' {
			dot = i
			break
		}
	}
	stem := dot >= 0 ? model_path[:dot] : model_path
	return fmt.aprintf("%s%s", stem, formats.FOLIAGE_VARIANTS_EXTENSION, allocator = allocator)
}

foliage_variants_manifest_merge :: proc(
	species: ^Foliage_Species,
	manifest_path: string,
	combined_source, trunk_source, branch_source: string,
	allocator: mem.Allocator,
) -> (ok: bool, message: string) {
	if species == nil || len(manifest_path) == 0 do return false, "manifest path is empty"
	if len(combined_source) == 0 && (len(trunk_source) == 0 || len(branch_source) == 0) {
		return false, "manifest needs a combined model or both split parts"
	}

	set: formats.Foliage_Variant_Set
	if data, read_err := os.read_entire_file(manifest_path, allocator);
	   read_err == nil && len(data) > 0 {
		parsed, parsed_ok := formats.foliage_variants_parse(string(data), allocator)
		delete(data, allocator)
		if parsed_ok {
			set = parsed
		} else {
			formats.foliage_variants_destroy(&parsed, allocator)
		}
	}
	defer formats.foliage_variants_destroy(&set, allocator)

	if len(set.name) > 0 do delete(set.name, allocator)
	label := len(species.output.name) > 0 ? species.output.name : species.name
	if len(label) > 0 do set.name = strings.clone(label, allocator)
	set.version = formats.FOLIAGE_VARIANTS_VERSION
	set.parameters_hash = foliage_species_parameters_hash(species)
	id := u128(species.id)
	set.source_species_lo = u64(id)
	set.source_species_hi = u64(id >> 64)

	variant_id := foliage_hash_combine(species.seed, set.parameters_hash)
	variant: formats.Foliage_Variant
	variant.id = variant_id
	variant.seed = species.seed
	variant.weight = 1
	if len(combined_source) > 0 {
		variant.combined_source = strings.clone(combined_source, allocator)
	} else {
		variant.tags = strings.clone("split", allocator)
		variant.trunk_source = strings.clone(trunk_source, allocator)
		variant.branch_source = strings.clone(branch_source, allocator)
	}

	replaced := false
	for &existing in set.variants {
		if existing.id != variant_id do continue
		if len(existing.tags) > 0 do delete(existing.tags, allocator)
		if len(existing.combined_source) > 0 do delete(existing.combined_source, allocator)
		if len(existing.trunk_source) > 0 do delete(existing.trunk_source, allocator)
		if len(existing.branch_source) > 0 do delete(existing.branch_source, allocator)
		existing = variant
		replaced = true
		break
	}
	if !replaced do append(&set.variants, variant)

	text := formats.foliage_variants_serialize(&set, allocator)
	defer delete(text, allocator)
	if err := os.write_entire_file(manifest_path, transmute([]byte)text); err != nil {
		return false, fmt.tprintf("could not write variation manifest: %v", err)
	}
	return true, ""
}
