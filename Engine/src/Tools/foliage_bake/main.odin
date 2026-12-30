// Engine/src/Tools/foliage_bake/main.odin
//
// Offline BF_Foliage preset/bake helper used to author the undergrowth species
// (fern, grass, bush) and bake missing tree presets (spruce) for the stress map.
// Runs the same deterministic generator and split-part cook path as the editor.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

import ProjectIO "../../Core/Project_IO"
import Foliage "../../Extensions/BF_Foliage"
import formats "../../Shared/Asset_Formats"

main :: proc() {
	if len(os.args) < 2 {
		usage()
		os.exit(2)
	}
	_ = ProjectIO.load_project_settings("Project/config/project.toml")
	switch os.args[1] {
	case "list":
		if len(os.args) < 3 {
			usage()
			os.exit(2)
		}
		cmd_list(os.args[2])
	case "make":
		if len(os.args) < 3 {
			usage()
			os.exit(2)
		}
		cmd_make(os.args[2])
	case "bake":
		if len(os.args) < 3 {
			usage()
			os.exit(2)
		}
		asset_root := os.args[2]
		for path in os.args[3:] do cmd_bake(asset_root, path, false)
	case "bake-combined":
		if len(os.args) < 3 {
			usage()
			os.exit(2)
		}
		asset_root := os.args[2]
		for path in os.args[3:] do cmd_bake(asset_root, path, true)
	case:
		usage()
		os.exit(2)
	}
}

usage :: proc() {
	fmt.eprintln("usage: foliage_bake list <species_dir>")
	fmt.eprintln("       foliage_bake make <species_dir>")
	fmt.eprintln("       foliage_bake bake <asset_root> <species_path>...")
	fmt.eprintln("       foliage_bake bake-combined <asset_root> <species_path>...")
}

cmd_list :: proc(dir: string) {
	entries, err := os.read_directory_by_path(dir, -1, context.allocator)
	if err != nil {
		fmt.eprintfln("list: %v", err)
		return
	}
	for entry in entries {
		if !strings.has_suffix(entry.name, ".bspecies") do continue
		path, _ := filepath.join({dir, entry.name}, context.allocator)
		species, ok := Foliage.foliage_species_load(path, context.allocator)
		if !ok {
			fmt.printfln("%s: load failed", entry.name)
			continue
		}
		fmt.printfln(
			"%s name=%s profile=%s genv=%d seed=%d variants=%d spread=%.2f scale=%.2f..%.2f split=%v wind=%v height=%.2f stems=%d leaves=%.2f",
			entry.name, species.name, Foliage.foliage_profile_name(species.generator),
			species.generator_version, species.seed, species.variation.count,
			species.variation.spread, species.variation.scale_min, species.variation.scale_max,
			species.parts.separate_trunk_branches, species.wind.enabled, species.trunk.height,
			species.trunk.stem_count, species.foliage.density,
		)
		Foliage.foliage_species_free(&species, context.allocator)
		delete(path, context.allocator)
	}
}

cmd_make :: proc(dir: string) {
	profiles := [?]Foliage.Foliage_Profile{Foliage.Foliage_Profile.Fern, Foliage.Foliage_Profile.Grass, Foliage.Foliage_Profile.Shrub}
	names := [?]string{"fern", "grass", "bush"}
	display_names := [?]string{"Fern", "Grass", "Bush"}
	for profile, i in profiles {
		species := Foliage.foliage_species_default(profile, context.allocator)
		defer Foliage.foliage_species_free(&species, context.allocator)
		stem := names[i]
		delete(species.name)
		species.name = strings.clone(display_names[i], context.allocator)
		delete(species.output.name)
		species.output.name = strings.clone(stem, context.allocator)
		species.seed = u64(2001 + i)
		#partial switch profile {
		case .Shrub:
			species.variation.scale_min = 0.7
			species.variation.scale_max = 1.35
		case .Grass:
			species.variation.scale_min = 0.75
			species.variation.scale_max = 1.35
			// Grass has no branches: bake one combined animated model.
			species.parts.separate_trunk_branches = false
			delete(species.parts.trunk_reuse.source)
			species.parts.trunk_reuse.source = ""
			delete(species.parts.branch_reuse.source)
			species.parts.branch_reuse.source = ""
		case .Fern:
			species.variation.scale_min = 0.7
			species.variation.scale_max = 1.35
		case:
		}
		path, err := filepath.join({dir, fmt.tprintf("%s.bspecies", stem)}, context.allocator)
		if err != nil {
			fmt.eprintfln("make: join failed: %v", err)
			continue
		}
		if !Foliage.foliage_species_save(path, &species, context.allocator) {
			fmt.eprintfln("make: could not save %s", path)
		} else {
			fmt.printfln("saved %s", path)
		}
		delete(path, context.allocator)
	}
}

// foliage_bake_write_materials emits the species palette as a .bmat
// container and points every foliage material slot at it. Without this the
// cooked mesh slots carry only names that no material container can resolve.
foliage_bake_write_materials :: proc(
	asset_root, stem: string,
	species: ^Foliage.Foliage_Species,
	allocator: mem.Allocator,
) -> bool {
	rel := fmt.tprintf("foliage/materials/%s.bmat", stem)
	path, join_err := filepath.join({asset_root, rel}, allocator)
	if join_err != nil do return false
	defer delete(path, allocator)

	materials := [4]Foliage.Foliage_Material{.Roots, .Bark, .Branches, .Leaves}
	colors := [4][3]f32 {
		species.bark.root_color,
		species.bark.color,
		species.bark.color,
		species.foliage.color,
	}
	// A slot hooked to a different .bmat is a user-chosen material: keep its ref
	// and do not overwrite it with the tint fallback. Slots that are empty or
	// already point at this generated container get regenerated.
	generated: [4]bool
	all_hooked := true
	for material, i in materials {
		source := species.materials[int(material)].source
		generated[i] = len(source) == 0 || source == rel
		if generated[i] do all_hooked = false
	}
	if all_hooked do return true

	inputs: [4]formats.Bmat_Material_Input
	for material, i in materials {
		inputs[i] = formats.BMAT_MATERIAL_INPUT_DEFAULT
		inputs[i].name = Foliage.foliage_material_name(material)
		inputs[i].base_color_factor = {colors[i][0], colors[i][1], colors[i][2], 1}
		inputs[i].metallic_factor = 0
		inputs[i].roughness_factor = 0.85
		// Leaf cards and thin branches need both faces visible.
		inputs[i].double_sided = material == .Leaves || material == .Branches
		// Thin-surface transmission so back-lit leaves glow instead of going black.
		if material == .Leaves && species.foliage.subsurface_scattering {
			inputs[i].subsurface_colour = colors[i]
		}
	}
	if !formats.bmat_write_materials_file(path, inputs[:], false, allocator) do return false

	for material in materials {
		i := int(material)
		if !generated[i] do continue
		ref := &species.materials[i]
		if len(ref.source) > 0 do delete(ref.source, allocator)
		ref.kind = .Material
		ref.source = strings.clone(rel, allocator)
	}
	return true
}

cmd_bake :: proc(asset_root, species_path: string, combined: bool) {
	allocator := context.allocator
	species, ok := Foliage.foliage_species_load(species_path, allocator)
	if !ok {
		fmt.eprintfln("bake: could not load %s", species_path)
		return
	}
	defer Foliage.foliage_species_free(&species, allocator)
	stem := filepath.stem(filepath.base(species_path))
	if !foliage_bake_write_materials(asset_root, stem, &species, allocator) {
		fmt.eprintfln("bake %s: material container write failed", species.name)
		return
	}
	// Persist the material refs so editor bakes and previews resolve the same
	// palette. Save before the combined override below mutates the split flag.
	if !Foliage.foliage_species_save(species_path, &species, allocator) {
		fmt.eprintfln("bake %s: could not save species", species.name)
		return
	}
	if combined {
		// Combined bakes emit one animated model per species so PCG places a
		// whole tree/plant as a single entity.
		species.parts.separate_trunk_branches = false
	}
	ctx: Foliage.Foliage_Bake_Context
	if !Foliage.foliage_bake_context_init(&ctx, &species, asset_root, allocator) {
		fmt.eprintfln("bake %s: bake context init failed", species.name)
		return
	}
	defer Foliage.foliage_bake_context_free(&ctx, allocator)

	// Force a fresh bake.
	if ctx.split {
		_ = os.remove(ctx.trunk_mesh_path)
		_ = os.remove(ctx.trunk_model_path)
		_ = os.remove(ctx.branch_mesh_path)
		_ = os.remove(ctx.branch_model_path)
	} else {
		_ = os.remove(ctx.mesh_path)
		_ = os.remove(ctx.model_path)
	}

	generation := Foliage.foliage_generate_with_root(&species, asset_root, allocator)
	defer Foliage.foliage_generation_free(&generation, allocator)
	if !generation.ok {
		fmt.eprintfln("bake %s: generation failed", species.name)
		return
	}
	fmt.printfln(
		"generating %s: segments=%d branches=%d leaves=%d sockets=%d verts=%d tris=%d",
		species.name, generation.stats.segments, generation.stats.branches,
		generation.stats.anchors, len(generation.sockets),
		generation.stats.lod_vertices[0], generation.stats.lod_triangles[0],
	)
	result: Foliage.Foliage_Bake_Result
	if ctx.split {
		result = Foliage.foliage_cook_bake_split(
			&species, &generation,
			ctx.trunk_mesh_path, ctx.trunk_model_path,
			ctx.branch_mesh_path, ctx.branch_model_path,
			ctx.stem,
			ctx.trunk_mesh_source, ctx.branch_mesh_source,
			allocator, nil, asset_root,
			ctx.trunk_model_source, ctx.branch_model_source,
		)
	} else {
		result = Foliage.foliage_cook_bake(
			&species, &generation,
			ctx.mesh_path, ctx.model_path,
			ctx.stem, ctx.mesh_source,
			allocator, nil, ctx.model_source,
		)
	}
	defer Foliage.foliage_bake_result_free(&result, allocator)
	if !result.ok {
		fmt.eprintfln("bake %s failed: %s", species.name, result.message)
		return
	}
	verify := Foliage.foliage_verify_bake_outputs(&species, &result, allocator)
	defer Foliage.foliage_output_verification_free(&verify, allocator)
	fmt.printfln(
		"bake %s ok: trunk=%s branch=%s combined=%s verts=%d tris=%d sockets=%d verify=%v (%s)",
		species.name, ctx.trunk_model_source, ctx.branch_model_source, ctx.model_source,
		result.vertex_count, result.triangle_count, result.socket_count,
		verify.ok, verify.message,
	)
	if !combined {
		obj, mtl, export_ok := Foliage.foliage_export_obj(&species, asset_root, allocator)
		if export_ok {
			delete(obj, allocator)
			delete(mtl, allocator)
		}
	}
}
