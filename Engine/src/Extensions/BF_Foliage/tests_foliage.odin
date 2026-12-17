// Headless tests for the foliage generator kernel: species presets, .bspecies
// persistence, determinism, limits, geometry/LOD shape and both static and
// skeletal cook output.
package BF_Foliage

import "base:runtime"
import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"
import cook "../../Tools/asset_cook"

@(private)
foliage_test_temp_path :: proc(t: ^testing.T, name: string) -> string {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do testing.fail_now(t, "no temp directory")
	path, join_err := filepath.join({dir, name}, context.allocator)
	if join_err != nil do testing.fail_now(t, "could not build temp path")
	delete(dir, context.allocator)
	_ = os.remove(path)
	return path
}

@(private)
foliage_test_bounds_ok :: proc(generation: ^Foliage_Generation) -> bool {
	if generation == nil do return false
	for axis in 0 ..< 3 {
		if !(generation.bounds_max[axis] > generation.bounds_min[axis]) do return false
	}
	return true
}

@(test)
test_foliage_panel_defs_are_distinct :: proc(t: ^testing.T) {
	testing.expect_value(t, len(FOLIAGE_PANEL_DEFS), FOLIAGE_PANEL_COUNT)
	seen := [FOLIAGE_PANEL_COUNT]bool{}
	for def, i in FOLIAGE_PANEL_DEFS {
		kind_index := int(def.kind)
		testing.expect(t, kind_index >= 0 && kind_index < FOLIAGE_PANEL_COUNT)
		if kind_index >= 0 && kind_index < FOLIAGE_PANEL_COUNT {
			testing.expect(t, !seen[kind_index], "panel kinds are unique")
			seen[kind_index] = true
		}
		testing.expect(t, len(def.key) > 0 && len(def.title) > 0 && len(def.menu) > 0)
		testing.expect(t, def.build != nil, "panel has a build callback")
		testing.expect(t, def.min_width > 0)
		for other in FOLIAGE_PANEL_DEFS[:i] {
			testing.expect(t, other.key != def.key, "panel keys are unique")
			testing.expect(t, other.title != def.title, "panel titles are unique")
		}
	}
	for present in seen do testing.expect(t, present, "every panel kind is registered")
}

@(test)
test_foliage_species_profiles_validate :: proc(t: ^testing.T) {
	for i in 0 ..< FOLIAGE_PROFILE_COUNT {
		profile := Foliage_Profile(i)
		species := foliage_species_default(profile, context.allocator)
		defer foliage_species_free(&species, context.allocator)
		species.id = CoreEditor.Level_Object_ID(17 + i)
		validation := foliage_species_validate(&species, context.allocator)
		defer foliage_validation_free(&validation, context.allocator)
		testing.expectf(t, validation.ok, "%s default validates", foliage_profile_name(profile))
		testing.expect(t, len(species.name) > 0)
		testing.expect(t, len(species.output.name) > 0)
	}
}

@(test)
test_foliage_validation_reports_errors :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.trunk.height = 0
	species.lod.count = 0
	validation := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&validation, context.allocator)
	testing.expect(t, !validation.ok)
	count := 0
	for diag in validation.diagnostics {
		if diag.severity == .Error do count += 1
	}
	testing.expect(t, count >= 2, "height and LOD count errors are reported")
}

@(test)
test_foliage_lod_distances_validate :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)

	valid := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&valid, context.allocator)
	testing.expect(t, valid.ok, "default transition distances validate")

	species.lod.distances = {0, 15, 15, 90}
	equal := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&equal, context.allocator)
	testing.expect(t, !equal.ok, "equal transition distances are rejected")

	species.lod.count = 3
	species.lod.distances = {0, 30, 20, 0}
	decreasing := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&decreasing, context.allocator)
	testing.expect(t, !decreasing.ok, "decreasing transition distances are rejected")

	// Inactive entries do not affect validation once LOD count shrinks.
	species.lod.count = 2
	species.lod.distances = {0, 12, 5, -3}
	inactive := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&inactive, context.allocator)
	testing.expect(t, inactive.ok, "inactive LOD distances are ignored")

	profile: Core.Asset_LOD_Settings
	foliage_lod_populate_profile(&species, &profile)
	testing.expect_value(t, profile.lod_override, Core.ASSET_LOD_AUTO)
	testing.expect_value(t, profile.lod_distance, [Core.LOD_DISTANCE_SLOTS]f32{12, 0, 0, 0})

	species.lod.count = 4
	species.lod.distances = {0, 15, 40, 90}
	profile = {}
	foliage_lod_populate_profile(&species, &profile)
	testing.expect_value(t, profile.lod_distance, [Core.LOD_DISTANCE_SLOTS]f32{15, 40, 90, 0})

	species.lod.distances[0] = -1
	negative := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&negative, context.allocator)
	testing.expect(t, !negative.ok, "negative LOD 0 distance is rejected")
}

@(test)
test_foliage_species_file_roundtrip :: proc(t: ^testing.T) {
	species := foliage_species_default(.Vine, context.allocator)
	species.id = CoreEditor.Level_Object_ID(0x0123_4567_89AB_CDEF_0011_2233_4455_6677)
	species.seed = 0xDEAD_BEEF_CAFE
	species.seed_policy = .Vary
	species.trunk.height = 7.25
	species.trunk.lean = {0.3, -0.2}
	species.branches.levels = 2
	species.foliage.representation = .Hybrid
	species.foliage.color = {0.1, 0.7, 0.2}
	species.output.kind = .Skeletal
	species.parts.separate_trunk_branches = true
	species.parts.trunk_reuse.kind = .Model
	species.parts.trunk_reuse.source = strings.clone("foliage/models/vine_trunk.bmodel", context.allocator)
	species.parts.branch_reuse.kind = .Model
	species.parts.branch_reuse.source = strings.clone("foliage/models/vine_branch.bmodel", context.allocator)
	delete(species.output.name, context.allocator)
	species.output.name = strings.clone("climbing_vine", context.allocator)
	species.materials = make([]Foliage_Asset_Ref, 1, context.allocator)
	species.materials[0] = Foliage_Asset_Ref{kind = .Material, source = strings.clone("materials/foliage.bmat", context.allocator)}
	defer foliage_species_free(&species, context.allocator)

	path := foliage_test_temp_path(t, "bf_foliage_roundtrip.bspecies")
	defer {
		_ = os.remove(path)
		delete(path, context.allocator)
	}
	testing.expect(t, foliage_species_save(path, &species, context.allocator))
	loaded, ok := foliage_species_load(path, context.allocator)
	testing.expect(t, ok, "species loads")
	if ok {
		defer foliage_species_free(&loaded, context.allocator)
		testing.expect_value(t, loaded.id, species.id)
		testing.expect_value(t, loaded.generator, species.generator)
		testing.expect_value(t, loaded.seed, species.seed)
		testing.expect_value(t, loaded.seed_policy, species.seed_policy)
		testing.expect_value(t, loaded.name, species.name)
		testing.expect_value(t, loaded.trunk.height, species.trunk.height)
		testing.expect_value(t, loaded.trunk.lean, species.trunk.lean)
		testing.expect_value(t, loaded.branches.levels, species.branches.levels)
		testing.expect_value(t, loaded.foliage.representation, species.foliage.representation)
		testing.expect_value(t, loaded.foliage.color, species.foliage.color)
		testing.expect_value(t, loaded.output.kind, species.output.kind)
		testing.expect_value(t, loaded.output.name, species.output.name)
		testing.expect_value(t, loaded.parts.separate_trunk_branches, species.parts.separate_trunk_branches)
		testing.expect_value(t, loaded.parts.trunk_reuse.kind, species.parts.trunk_reuse.kind)
		testing.expect_value(t, loaded.parts.trunk_reuse.source, species.parts.trunk_reuse.source)
		testing.expect_value(t, loaded.parts.branch_reuse.source, species.parts.branch_reuse.source)
		testing.expect_value(t, len(loaded.materials), 1)
		testing.expect_value(t, loaded.materials[0].source, species.materials[0].source)
	}

	// A truncated or alien file must fail cleanly.
	bad_path := foliage_test_temp_path(t, "bf_foliage_bad.bspecies")
	defer {
		_ = os.remove(bad_path)
		delete(bad_path, context.allocator)
	}
	write_err := os.write_entire_file(bad_path, []u8{'n', 'o', 't'})
	testing.expect(t, write_err == nil)
	_, bad_ok := foliage_species_load(bad_path, context.allocator)
	testing.expect(t, !bad_ok)
}

@(test)
test_foliage_variants_and_locks :: proc(t: ^testing.T) {
	base := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&base, context.allocator)
	base.variation.count = 4
	base.variation.spread = 0.6
	base.seed_policy = .Fixed
	base_height := base.trunk.height
	base_angle := base.branches.angle_deg

	v1 := foliage_variant_species(&base, 1, context.allocator)
	defer foliage_species_free(&v1, context.allocator)
	v1_again := foliage_variant_species(&base, 1, context.allocator)
	defer foliage_species_free(&v1_again, context.allocator)
	testing.expect_value(t, v1.trunk.height, v1_again.trunk.height)
	testing.expect_value(t, v1.trunk.radius, v1_again.trunk.radius)
	testing.expect_value(t, v1.branches.count, v1_again.branches.count)
	testing.expect_value(t, v1.branches.angle_deg, v1_again.branches.angle_deg)
	testing.expect_value(t, v1.foliage.density, v1_again.foliage.density)
	testing.expect_value(t, v1.foliage.color, v1_again.foliage.color)
	testing.expect_value(t, v1.seed, base.seed)
	testing.expect(
		t,
		v1.trunk.height != base_height || v1.trunk.radius != base.trunk.radius ||
		v1.foliage.density != base.foliage.density,
		"variant changes unlocked parameters",
	)
	testing.expect_value(t, base.trunk.height, base_height)
	testing.expect_value(t, base.branches.angle_deg, base_angle)

	v0 := foliage_variant_species(&base, 0, context.allocator)
	defer foliage_species_free(&v0, context.allocator)
	testing.expect_value(t, v0.trunk.height, base.trunk.height)
	testing.expect_value(t, v0.branches.angle_deg, base.branches.angle_deg)
	testing.expect_value(t, v0.seed, base.seed)

	v2 := foliage_variant_species(&base, 2, context.allocator)
	defer foliage_species_free(&v2, context.allocator)
	testing.expect(
		t,
		v2.trunk.height != v1.trunk.height || v2.foliage.density != v1.foliage.density,
		"different variant indexes resolve different streams",
	)

	locked := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&locked, context.allocator)
	raw := transmute(u64)locked.variation.locks
	raw |= u64(1) << u64(Foliage_Parameter.Trunk_Height)
	raw |= u64(1) << u64(Foliage_Parameter.Branch_Angle)
	locked.variation.locks = transmute(Foliage_Parameter_Locks)raw
	lv1 := foliage_variant_species(&locked, 1, context.allocator)
	defer foliage_species_free(&lv1, context.allocator)
	testing.expect_value(t, lv1.trunk.height, base.trunk.height)
	testing.expect_value(t, lv1.branches.angle_deg, base.branches.angle_deg)
	testing.expect_value(t, lv1.foliage.density, v1.foliage.density)
	testing.expect_value(t, lv1.branches.count, v1.branches.count)
	testing.expect_value(t, lv1.foliage.color, v1.foliage.color)

	varied := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&varied, context.allocator)
	varied.seed_policy = .Vary
	vv1 := foliage_variant_species(&varied, 1, context.allocator)
	defer foliage_species_free(&vv1, context.allocator)
	vv2 := foliage_variant_species(&varied, 2, context.allocator)
	defer foliage_species_free(&vv2, context.allocator)
	testing.expect(t, vv1.seed != varied.seed)
	testing.expect(t, vv2.seed != varied.seed)
	testing.expect(t, vv1.seed != vv2.seed)
	testing.expect(t, vv1.seed != v1.seed, "Vary policy derives a variant seed")
	testing.expect_value(t, vv1.trunk.height, v1.trunk.height)

	applied := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&applied, context.allocator)
	applied_id := CoreEditor.Level_Object_ID(0xABCDEF)
	applied.id = applied_id
	foliage_species_adopt_variant_parameters(&applied, &v1)
	testing.expect_value(t, applied.trunk.height, v1.trunk.height)
	testing.expect_value(t, applied.trunk.radius, v1.trunk.radius)
	testing.expect_value(t, applied.branches.count, v1.branches.count)
	testing.expect_value(t, applied.branches.angle_deg, v1.branches.angle_deg)
	testing.expect_value(t, applied.foliage.color, v1.foliage.color)
	testing.expect_value(t, applied.seed, v1.seed)
	testing.expect_value(t, applied.id, applied_id)
	testing.expect_value(t, applied.variation.count, base.variation.count)
	testing.expect_value(t, applied.variation.spread, base.variation.spread)
	testing.expect_value(t, applied.output.name, base.output.name)

	invalid_count := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&invalid_count, context.allocator)
	invalid_count.variation.count = 0
	validation := foliage_species_validate(&invalid_count, context.allocator)
	defer foliage_validation_free(&validation, context.allocator)
	testing.expect(t, !validation.ok, "zero variant count is rejected")
	invalid_count.variation.count = 2
	invalid_count.variation.spread = 1.5
	validation_spread := foliage_species_validate(&invalid_count, context.allocator)
	defer foliage_validation_free(&validation_spread, context.allocator)
	testing.expect(t, !validation_spread.ok, "out-of-range variation spread is rejected")
}

@(test)
test_foliage_variation_roundtrip_and_schema_migration :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.variation.count = 6
	species.variation.spread = 0.75
	raw := transmute(u64)species.variation.locks
	raw |= u64(1) << u64(Foliage_Parameter.Trunk_Height)
	raw |= u64(1) << u64(Foliage_Parameter.Leaf_Color)
	species.variation.locks = transmute(Foliage_Parameter_Locks)raw
	species.trunk.height = 7.5

	v2_path := foliage_test_temp_path(t, "bf_foliage_variation_v2.bspecies")
	defer {
		_ = os.remove(v2_path)
		delete(v2_path, context.allocator)
	}
	testing.expect(t, foliage_species_save(v2_path, &species, context.allocator))
	loaded, ok := foliage_species_load(v2_path, context.allocator)
	testing.expect(t, ok, "variation roundtrips")
	if ok {
		defer foliage_species_free(&loaded, context.allocator)
		testing.expect_value(t, loaded.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
		testing.expect_value(t, loaded.variation.count, 6)
		testing.expect_value(t, loaded.variation.spread, 0.75)
		testing.expect_value(t, loaded.variation.locks, species.variation.locks)
		testing.expect_value(t, loaded.trunk.height, 7.5)
	}

	// Rewrite the same preset as schema v1 without the additive variation section
	// and verify the loader migrates it to the current schema with defaults.
	saved_data, read_err := os.read_entire_file(v2_path, context.allocator)
	testing.expect(t, read_err == nil)
	if read_err != nil do return
	defer delete(saved_data, context.allocator)
	container, parsed := formats.container_parse(saved_data, FOLIAGE_FILE_MAGIC, context.allocator)
	testing.expect(t, parsed)
	if !parsed do return
	defer formats.container_destroy(&container, context.allocator)

	doc := formats.container_section(&container, FOLIAGE_SECTION_DOC)
	testing.expect(t, len(doc) >= 4)
	if len(doc) < 4 do return
	doc_v1 := make([]u8, len(doc), context.allocator)
	defer delete(doc_v1, context.allocator)
	copy(doc_v1, doc)
	doc_v1[0] = 1
	doc_v1[1] = 0
	doc_v1[2] = 0
	doc_v1[3] = 0

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	for section in container.sections {
		if section.id == FOLIAGE_SECTION_VARIATION do continue
		if section.id == FOLIAGE_SECTION_DOC {
			append(&sections, formats.Container_Section_Data{id = section.id, data = doc_v1})
		} else {
			append(&sections, formats.Container_Section_Data{id = section.id, data = section.data})
		}
	}
	v1_path := foliage_test_temp_path(t, "bf_foliage_variation_v1.bspecies")
	defer {
		_ = os.remove(v1_path)
		delete(v1_path, context.allocator)
	}
	testing.expect(t, formats.container_write_file(
		v1_path, FOLIAGE_FILE_MAGIC, FOLIAGE_FILE_VERSION, 0, sections[:], context.allocator,
	))

	migrated, migrated_ok := foliage_species_load(v1_path, context.allocator)
	testing.expect(t, migrated_ok, "schema v1 preset loads")
	if migrated_ok {
		defer foliage_species_free(&migrated, context.allocator)
		testing.expect_value(t, migrated.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
		defaults := foliage_default_variation()
		testing.expect_value(t, migrated.variation, defaults)
		testing.expect_value(t, migrated.trunk.height, 7.5)
		testing.expect_value(t, migrated.output.name, species.output.name)
	}
}

@(test)
test_foliage_skeleton_is_deterministic :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)

	first := foliage_build_skeleton(&species, context.allocator)
	defer foliage_skeleton_free(&first, context.allocator)
	second := foliage_build_skeleton(&species, context.allocator)
	defer foliage_skeleton_free(&second, context.allocator)

	testing.expect(t, len(first.segments) > 0)
	testing.expect_value(t, len(first.segments), len(second.segments))
	testing.expect_value(t, len(first.anchors), len(second.anchors))
	for i in 0 ..< min(len(first.segments), len(second.segments)) {
		testing.expect_value(t, first.segments[i].id, second.segments[i].id)
		testing.expect_value(t, first.segments[i].start, second.segments[i].start)
		testing.expect_value(t, first.segments[i].end, second.segments[i].end)
	}
	for i in 0 ..< min(len(first.anchors), len(second.anchors)) {
		testing.expect_value(t, first.anchors[i].id, second.anchors[i].id)
		testing.expect_value(t, first.anchors[i].position, second.anchors[i].position)
	}

	// An unrelated leaf-density change must not reshuffle skeleton IDs.
	species.foliage.density *= 0.5
	third := foliage_build_skeleton(&species, context.allocator)
	defer foliage_skeleton_free(&third, context.allocator)
	testing.expect_value(t, len(third.segments), len(first.segments))
	for i in 0 ..< len(first.segments) {
		testing.expect_value(t, third.segments[i].id, first.segments[i].id)
	}

	// A different seed changes the stream.
	species.seed += 1
	fourth := foliage_build_skeleton(&species, context.allocator)
	defer foliage_skeleton_free(&fourth, context.allocator)
	if len(fourth.segments) == len(first.segments) && len(fourth.segments) > 0 {
		testing.expect(t, fourth.segments[0].id != first.segments[0].id, "seed changes IDs")
		testing.expect(t, fourth.segments[0].end != first.segments[0].end, "seed changes growth")
	}
}

@(test)
test_foliage_generation_cancellation :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	cancel: b32 = true
	generation := foliage_generate(&species, context.allocator, &cancel)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.cancelled)
	testing.expect(t, !generation.ok)
	testing.expect_value(t, len(generation.skeleton.segments), 0)
	testing.expect_value(t, len(generation.lods), 0)
}

@(test)
test_foliage_generation_stats_and_budget :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	start := time.tick_now()
	generation := foliage_generate(&species, context.allocator)
	elapsed_ms := time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)
	testing.expect(t, generation.stats.memory_bytes > 0)
	testing.expect_value(t, generation.stats.memory_bytes, foliage_generation_memory_bytes(&generation))
	testing.expect(t, generation.stats.generation_ns >= 0)
	testing.expect(t, elapsed_ms < 5000, "default tree generation stays within the benchmark budget")

	single_lod := species
	single_lod.lod.count = 1
	generation_single := foliage_generate(&single_lod, context.allocator)
	defer foliage_generation_free(&generation_single, context.allocator)
	testing.expect(t, generation_single.ok)
	testing.expect(
		t, generation_single.stats.memory_bytes < generation.stats.memory_bytes,
		"fewer LODs allocate less geometry memory",
	)
}

@(test)
test_foliage_job_snapshot_generate_and_cancel :: proc(t: ^testing.T) {
	heap := runtime.heap_allocator()
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)

	job: Foliage_Job
	job.kind = .Generate
	job.species = foliage_species_clone(&species, heap)
	job.editor.cancel = false
	foliage_job_execute(&job)
	testing.expect(t, job.have_generation)
	testing.expect(t, job.generation.ok)
	testing.expect(t, job.elapsed_ms >= 0)
	foliage_job_reset(&job)
	testing.expect_value(t, len(job.species.name), 0)
	testing.expect_value(t, len(job.generation.lods), 0)

	cancelled_bake: Foliage_Job
	cancelled_bake.kind = .Bake
	cancelled_bake.species = foliage_species_clone(&species, heap)
	cancelled_bake.editor.cancel = true
	foliage_job_execute(&cancelled_bake)
	testing.expect(t, cancelled_bake.cancelled)
	testing.expect(t, !cancelled_bake.have_bake)
	foliage_job_reset(&cancelled_bake)
}

@(test)
test_foliage_job_bake_context_and_execute :: proc(t: ^testing.T) {
	heap := runtime.heap_allocator()
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.lod.count = 2
	delete(species.output.name, context.allocator)
	species.output.name = strings.clone("bf_foliage_job_bake", context.allocator)

	temp_dir, temp_err := os.temp_directory(context.allocator)
	if temp_err != nil do testing.fail_now(t, "no temp directory")
	defer delete(temp_dir, context.allocator)
	asset_root, join_err := filepath.join({temp_dir, "bf_foliage_job_bake"}, context.allocator)
	if join_err != nil do testing.fail_now(t, "could not build temp asset root")
	defer delete(asset_root, context.allocator)
	defer _ = os.remove_all(asset_root)

	job: Foliage_Job
	job.kind = .Bake
	job.species = foliage_species_clone(&species, heap)
	testing.expect(
		t, foliage_bake_context_init(&job.bake, &job.species, asset_root, heap),
		"bake context resolves paths",
	)
	job.editor.cancel = false
	foliage_job_execute(&job)
	testing.expect(t, !job.cancelled)
	testing.expect(t, job.have_bake)
	testing.expect(t, job.bake_result.ok)
	testing.expect(t, os.exists(job.bake.mesh_path), "job bake writes the mesh")
	testing.expect(t, os.exists(job.bake.model_path), "job bake writes the model")
	foliage_job_reset(&job)
}

@(test)
test_foliage_limits_truncate_safely :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.limits.max_segments = 8
	species.limits.max_branches = 3
	species.limits.max_leaves = 4
	species.trunk.segments = 6
	species.trunk.stem_count = 4

	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok, "limited generation still produces geometry")
	testing.expect(t, len(generation.skeleton.segments) <= 8)
	testing.expect(t, generation.truncated_segments || generation.truncated_branches || generation.truncated_leaves)
	testing.expect(t, len(generation.skeleton.anchors) <= 4)
	testing.expect(t, generation.truncated_leaves || len(generation.skeleton.anchors) <= 4)
	testing.expect(t, generation.stats.lod_vertices[0] > 0)
}

@(test)
test_foliage_geometry_and_lods :: proc(t: ^testing.T) {
	for rep in ([]Foliage_Leaf_Rep{.Full, .Cards, .Hybrid}) {
		species := foliage_species_default(.Tree, context.allocator)
		defer foliage_species_free(&species, context.allocator)
		species.foliage.representation = rep
		species.foliage.density = 3
		species.lod.count = 4
		generation := foliage_generate(&species, context.allocator)
		defer foliage_generation_free(&generation, context.allocator)
		testing.expectf(t, generation.ok, "generation ok for rep %v", rep)
		testing.expect_value(t, len(generation.lods), 4)
		testing.expect(t, foliage_test_bounds_ok(&generation))
		testing.expect(t, generation.bounds_max.y > 5.0, "tree rises above its trunk base")
		testing.expect(t, generation.stats.lod_vertices[0] > 0)
		testing.expect(t, generation.stats.lod_triangles[0] > 0)
		testing.expect(t, generation.stats.lod_vertices[0] >= generation.stats.lod_vertices[3])

		for &lod in generation.lods {
			for &submesh, material in lod.submeshes {
				for index in submesh.indices {
					testing.expect(t, int(index) < len(submesh.vertices), "indices stay in range")
				}
				for vertex in submesh.vertices {
					testing.expect(t, !math.is_nan(vertex.position.x))
					testing.expect(t, !math.is_nan(vertex.uv.x))
					normal_len := foliage_vec_len(vertex.normal)
					testing.expectf(t, abs(normal_len - 1) < 0.05, "normals are unit length")
				}
				if material == int(Foliage_Material.Leaves) {
					for vertex in submesh.vertices {
						testing.expect(t, vertex.segment_id != 0)
					}
				}
			}
		}
	}
}

@(test)
test_foliage_rig_lifetime :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	rig := foliage_build_rig(&species, &generation.skeleton, context.allocator)
	testing.expect(t, rig.joint_count > 0)
	testing.expect_value(t, len(rig.joint_names), rig.joint_count)
	for name in rig.joint_names do testing.expect(t, len(name) > 0)
	foliage_rig_destroy(&rig, context.allocator)
}

@(test)
test_foliage_static_bake :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Static
	species.output.write_lods = true
	species.lod.count = 3
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_static.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_static.bmodel")
	defer {
		_ = os.remove(mesh_path)
		_ = os.remove(model_path)
		delete(mesh_path, context.allocator)
		delete(model_path, context.allocator)
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, "", "",
		"bf_foliage_static", "foliage/meshes/bf_foliage_static.bmesh", "", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "static bake succeeds")
	if !result.ok do return
	testing.expect(t, result.material_count >= 1)
	testing.expect(t, result.vertex_count > 0)
	testing.expect(t, result.triangle_count > 0)
	testing.expect_value(t, result.lod_count, 3)
	testing.expect_value(t, result.joint_count, 0)
	verify := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&verify, context.allocator)
	testing.expectf(t, verify.ok, "static bake output verifies: %s", verify.message)

	mesh_data, mesh_err := os.read_entire_file(mesh_path, context.allocator)
	testing.expect(t, mesh_err == nil, "mesh file exists")
	if mesh_err == nil {
		defer delete(mesh_data, context.allocator)
		view, ok := formats.bmesh_view_parse(mesh_data, context.allocator)
		testing.expect(t, ok, "bmesh parses")
		if ok {
			defer formats.bmesh_view_destroy(&view)
			testing.expect(t, !formats.bmesh_has_skin(&view), "static mesh has no skin")
			testing.expect_value(t, len(view.submeshes), result.material_count)
			testing.expect(t, view.info.vertex_count == u32(result.vertex_count))
			testing.expect(t, view.info.triangle_count == u32(result.triangle_count))
			testing.expect(t, int(view.info.num_lods) >= 1)
			for submesh in view.submeshes {
				testing.expect(t, submesh.lod_count >= 1)
				testing.expect(t, submesh.vertex_count > 0)
			}
		}
	}

	model_data, model_err := os.read_entire_file(model_path, context.allocator)
	testing.expect(t, model_err == nil, "model file exists")
	if model_err == nil {
		defer delete(model_data, context.allocator)
		view, ok := formats.bmodel_view_parse(model_data, context.allocator)
		testing.expect(t, ok, "bmodel parses")
		if ok {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.models), 1)
			testing.expect_value(t, len(view.meshes), result.material_count)
			testing.expect_value(t, formats.bmodel_name(&view, view.models[0]), "bf_foliage_static")
			testing.expect_value(t, formats.bmodel_skeleton_source(&view, 0), "")
			testing.expect(t, (view.models[0].flags & formats.BMODEL_FLAG_STATIC) != 0)
			testing.expect_value(t, formats.bmodel_mesh_source(&view, view.meshes[0]), "foliage/meshes/bf_foliage_static.bmesh")
			testing.expect(t, view.has_provenance, "static model carries provenance")
			testing.expect_value(t, formats.bmodel_provenance_tool(&view), FOLIAGE_TOOL_NAME)
			testing.expect_value(t, formats.bmodel_provenance_part(&view), "combined")
			prov, prov_ok := formats.bmodel_provenance(&view)
			testing.expect(t, prov_ok)
			testing.expect_value(t, prov.generator_version, species.generator_version)
			testing.expect_value(t, prov.schema_version, species.schema_version)
			testing.expect_value(t, prov.seed, species.seed)
			testing.expect_value(t, prov.parameters_hash, foliage_species_parameters_hash(&species))
		}
	}
}

@(test)
test_foliage_split_parts_geometry_and_seed_streams :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.parts.separate_trunk_branches = true

	combined := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&combined, context.allocator)
	trunk := foliage_generate_part(&species, .Trunk, context.allocator)
	defer foliage_generation_free(&trunk, context.allocator)
	branch := foliage_generate_part(&species, .Branch, context.allocator)
	defer foliage_generation_free(&branch, context.allocator)
	testing.expect(t, combined.ok && trunk.ok && branch.ok)
	testing.expect(t, len(combined.lods) > 0 && len(trunk.lods) > 0 && len(branch.lods) > 0)
	for material in 0 ..< FOLIAGE_MATERIAL_COUNT {
		testing.expect_value(
			t,
			len(trunk.lods[0].submeshes[material].vertices) +
				len(branch.lods[0].submeshes[material].vertices),
			len(combined.lods[0].submeshes[material].vertices),
		)
	}
	testing.expect(t, len(trunk.lods[0].submeshes[int(Foliage_Material.Leaves)].vertices) == 0)
	testing.expect(t, len(branch.lods[0].submeshes[int(Foliage_Material.Bark)].vertices) > 0)
	testing.expect(t, len(branch.lods[0].submeshes[int(Foliage_Material.Leaves)].vertices) > 0)

	// Branch parameters use a separate seed stream; changing them must not
	// reshuffle trunk segment IDs or trunk geometry.
	trunk_seg_count := 0
	trunk_ids: [dynamic]u64
	defer delete(trunk_ids)
	trunk_starts: [dynamic][3]f32
	defer delete(trunk_starts)
	for &seg in combined.skeleton.segments {
		if seg.kind == .Branch do continue
		append(&trunk_ids, seg.id)
		append(&trunk_starts, seg.start)
		trunk_seg_count += 1
	}
	species.branches.count += 4
	species.branches.levels = 1
	species.branches.whorl_spacing *= 0.5
	changed := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&changed, context.allocator)
	testing.expect(t, changed.ok)
	changed_trunk_count := 0
	for &seg in changed.skeleton.segments {
		if seg.kind == .Branch do continue
		if changed_trunk_count < len(trunk_ids) {
			testing.expect_value(t, seg.id, trunk_ids[changed_trunk_count])
			testing.expect_value(t, seg.start, trunk_starts[changed_trunk_count])
		}
		changed_trunk_count += 1
	}
	testing.expect_value(t, changed_trunk_count, trunk_seg_count)
}

@(test)
test_foliage_split_bake_and_reuse :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.parts.separate_trunk_branches = true
	species.output.kind = .Static
	species.lod.count = 2
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	trunk_mesh := foliage_test_temp_path(t, "bf_foliage_split_trunk.bmesh")
	trunk_model := foliage_test_temp_path(t, "bf_foliage_split_trunk.bmodel")
	branch_mesh := foliage_test_temp_path(t, "bf_foliage_split_branch.bmesh")
	branch_model := foliage_test_temp_path(t, "bf_foliage_split_branch.bmodel")
	defer {
		for path in ([]string{trunk_mesh, trunk_model, branch_mesh, branch_model, ""}) {
			if len(path) == 0 do continue
			_ = os.remove(path)
			delete(path, context.allocator)
		}
	}

	result := foliage_cook_bake_split(
		&species, &generation,
		trunk_mesh, trunk_model, branch_mesh, branch_model,
		"", "",
		"bf_foliage_split",
		"foliage/meshes/bf_foliage_split_trunk.bmesh",
		"foliage/meshes/bf_foliage_split_branch.bmesh",
		"",
		context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "split bake succeeds")
	if !result.ok do return
	testing.expect(t, !result.trunk_reused && !result.branch_reused)
	testing.expect(t, len(result.trunk_model_path) > 0 && len(result.branch_model_path) > 0)
	testing.expect(t, os.exists(trunk_mesh) && os.exists(trunk_model))
	testing.expect(t, os.exists(branch_mesh) && os.exists(branch_model))
	verify_split := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&verify_split, context.allocator)
	testing.expectf(t, verify_split.ok, "split bake output verifies: %s", verify_split.message)

	if data, err := os.read_entire_file(trunk_model, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, ok := formats.bmodel_view_parse(data, context.allocator); ok {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.models), 1)
			testing.expect_value(t, formats.bmodel_name(&view, view.models[0]), "bf_foliage_split_trunk")
			testing.expect_value(t, formats.bmodel_mesh_source(&view, view.meshes[0]), "foliage/meshes/bf_foliage_split_trunk.bmesh")
			testing.expect_value(t, formats.bmodel_provenance_part(&view), "trunk")
		}
	}
	if data, err := os.read_entire_file(branch_model, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, ok := formats.bmodel_view_parse(data, context.allocator); ok {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.models), 1)
			testing.expect_value(t, formats.bmodel_name(&view, view.models[0]), "bf_foliage_split_branch")
			testing.expect_value(t, formats.bmodel_mesh_source(&view, view.meshes[0]), "foliage/meshes/bf_foliage_split_branch.bmesh")
			testing.expect_value(t, formats.bmodel_provenance_part(&view), "branch")
		}
	}

	// Reusing the trunk skips the trunk asset and regenerates only branches.
	_ = os.remove(trunk_mesh)
	_ = os.remove(trunk_model)
	_ = os.remove(branch_mesh)
	_ = os.remove(branch_model)
	species.parts.trunk_reuse.source = strings.clone("foliage/models/bf_foliage_split_trunk.bmodel", context.allocator)
	result_reuse := foliage_cook_bake_split(
		&species, &generation,
		trunk_mesh, trunk_model, branch_mesh, branch_model,
		"", "",
		"bf_foliage_split",
		"foliage/meshes/bf_foliage_split_trunk.bmesh",
		"foliage/meshes/bf_foliage_split_branch.bmesh",
		"",
		context.allocator,
	)
	defer foliage_bake_result_free(&result_reuse, context.allocator)
	testing.expect(t, result_reuse.ok, "reuse-trunk split bake succeeds")
	if result_reuse.ok {
		testing.expect(t, result_reuse.trunk_reused)
		testing.expect(t, !result_reuse.branch_reused)
		testing.expect_value(t, result_reuse.trunk_reuse_source, "foliage/models/bf_foliage_split_trunk.bmodel")
		testing.expect(t, !os.exists(trunk_mesh) && !os.exists(trunk_model), "reused trunk is not rewritten")
		testing.expect(t, os.exists(branch_mesh) && os.exists(branch_model), "branch asset is rewritten")
		verify_reuse := foliage_verify_bake_outputs(&species, &result_reuse, context.allocator)
		defer foliage_output_verification_free(&verify_reuse, context.allocator)
		testing.expectf(t, verify_reuse.ok, "reuse split bake output verifies: %s", verify_reuse.message)
	}
}

@(private)
foliage_test_read_index :: proc(bytes: []u8, offset: int, stride: u32) -> u32 {
	if stride == 2 {
		value: u16
		mem.copy(&value, raw_data(bytes[offset:]), size_of(u16))
		return u32(value)
	}
	value: u32
	mem.copy(&value, raw_data(bytes[offset:]), size_of(u32))
	return value
}

@(private)
foliage_test_lod_unique_joints :: proc(
	view: ^formats.Bmesh_View,
	lod_index: int,
	used: ^[256]bool,
) -> (count, vertices: int, ok: bool) {
	if !formats.bmesh_has_skin(view) do return 0, 0, false
	skin := formats.bmesh_skin_indices(view)
	stride := formats.bmesh_index_stride(view)
	if len(view.indices) == 0 || len(skin) == 0 do return 0, 0, false
	for &sub in view.submeshes {
		if lod_index >= int(sub.lod_count) do continue
		entry_index := int(sub.lod_offset) + lod_index
		if entry_index >= len(view.lods) do return 0, 0, false
		entry := view.lods[entry_index]
		for i in 0 ..< int(entry.index_count) {
			byte_offset := int(entry.index_offset) + i * int(stride)
			if byte_offset + int(stride) > len(view.indices) do return 0, 0, false
			vertex_index := int(foliage_test_read_index(view.indices, byte_offset, stride))
			if vertex_index >= len(skin) do return 0, 0, false
			joint := formats.skin_unpack_indices(skin[vertex_index].indices)[0]
			vertices += 1
			if !used[joint] {
				used[joint] = true
				count += 1
			}
		}
	}
	return count, vertices, true
}

@(test)
test_foliage_skeletal_lods_reduce_bones :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Skeletal
	species.animation.enabled = true
	species.animation.bone_limit = 64
	species.lod.count = 3
	species.output.write_lods = true
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_skel_lod.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_skel_lod.bmodel")
	skel_path := foliage_test_temp_path(t, "bf_foliage_skel_lod.bSK")
	anim_path := foliage_test_temp_path(t, "bf_foliage_skel_lod.bANIM")
	defer {
		for path in ([]string{mesh_path, model_path, skel_path, anim_path}) {
			_ = os.remove(path)
			delete(path, context.allocator)
		}
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, skel_path, anim_path,
		"bf_foliage_skel_lod", "foliage/meshes/bf_foliage_skel_lod.bmesh",
		"foliage/skeletons/bf_foliage_skel_lod.bSK", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "skeletal LOD bake succeeds")
	if !result.ok do return

	mesh_data, mesh_err := os.read_entire_file(mesh_path, context.allocator)
	testing.expect(t, mesh_err == nil)
	if mesh_err != nil do return
	defer delete(mesh_data, context.allocator)
	view, ok := formats.bmesh_view_parse(mesh_data, context.allocator)
	testing.expect(t, ok)
	if !ok do return
	defer formats.bmesh_view_destroy(&view)

	used_lod0: [256]bool
	used_lod2: [256]bool
	count0, vertices0, ok0 := foliage_test_lod_unique_joints(&view, 0, &used_lod0)
	count2, vertices2, ok2 := foliage_test_lod_unique_joints(&view, 2, &used_lod2)
	testing.expect(t, ok0 && ok2, "LOD skin ranges parse")
	testing.expect(t, vertices0 > 0 && vertices2 > 0)
	testing.expect(t, count0 > 0 && count2 > 0)
	testing.expect(t, count2 < count0, "higher LOD remaps to fewer bones")
	for joint in 0 ..< 256 {
		if used_lod0[joint] || used_lod2[joint] {
			testing.expect(t, joint < result.joint_count, "LOD joints stay in skeleton range")
		}
	}
}

@(test)
test_foliage_skeletal_bake :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Skeletal
	species.animation.enabled = true
	species.animation.bone_limit = 32
	species.lod.count = 2
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_skel.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_skel.bmodel")
	skel_path := foliage_test_temp_path(t, "bf_foliage_skel.bSK")
	anim_path := foliage_test_temp_path(t, "bf_foliage_skel.bANIM")
	defer {
		_ = os.remove(mesh_path)
		_ = os.remove(model_path)
		_ = os.remove(skel_path)
		_ = os.remove(anim_path)
		delete(mesh_path, context.allocator)
		delete(model_path, context.allocator)
		delete(skel_path, context.allocator)
		delete(anim_path, context.allocator)
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, skel_path, anim_path,
		"bf_foliage_skel", "foliage/meshes/bf_foliage_skel.bmesh",
		"foliage/skeletons/bf_foliage_skel.bSK", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "skeletal bake succeeds")
	if !result.ok do return
	testing.expect(t, result.joint_count > 0)
	testing.expect(t, result.joint_count <= 32)
	verify_skel := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&verify_skel, context.allocator)
	testing.expectf(t, verify_skel.ok, "skeletal bake output verifies: %s", verify_skel.message)

	mesh_data, mesh_err := os.read_entire_file(mesh_path, context.allocator)
	testing.expect(t, mesh_err == nil)
	if mesh_err == nil {
		defer delete(mesh_data, context.allocator)
		view, ok := formats.bmesh_view_parse(mesh_data, context.allocator)
		testing.expect(t, ok)
		if ok {
			defer formats.bmesh_view_destroy(&view)
			testing.expect(t, formats.bmesh_has_skin(&view), "skeletal mesh carries skin")
			indices := formats.bmesh_skin_indices(&view)
			weights := formats.bmesh_skin_weights(&view)
			testing.expect_value(t, len(indices), int(view.info.vertex_count))
			testing.expect_value(t, len(weights), int(view.info.vertex_count))
		}
	}

	model_data, model_err := os.read_entire_file(model_path, context.allocator)
	testing.expect(t, model_err == nil)
	if model_err == nil {
		defer delete(model_data, context.allocator)
		view, ok := formats.bmodel_view_parse(model_data, context.allocator)
		testing.expect(t, ok)
		if ok {
			defer formats.bmodel_view_destroy(&view)
			testing.expect(t, len(view.skeletons) == 1)
			testing.expect_value(t, formats.bmodel_skeleton_source(&view, 0), "foliage/skeletons/bf_foliage_skel.bSK")
			testing.expect(t, (view.models[0].flags & formats.BMODEL_FLAG_SKINNED) != 0)
			testing.expect(t, view.meshes[0].skin_flag == 1)
		}
	}

	skel_data, skel_err := os.read_entire_file(skel_path, context.allocator)
	testing.expect(t, skel_err == nil)
	skeleton_id: u64
	if skel_err == nil {
		defer delete(skel_data, context.allocator)
		view, ok := formats.bsk_view_parse(skel_data, context.allocator)
		testing.expect(t, ok, "bsk parses")
		if ok {
			defer formats.bsk_view_destroy(&view)
			skeleton_id = view.header.skeleton_id
			testing.expect_value(t, int(view.header.joint_count), result.joint_count)
			testing.expect_value(t, len(view.joints), result.joint_count)
			testing.expect_value(t, len(view.local), result.joint_count)
			testing.expect_value(t, len(view.inverse_bind), result.joint_count)
			for joint, index in view.joints {
				if joint.parent != formats.BSK_JOINT_ROOT {
					testing.expect(t, int(joint.parent) < index, "parents precede children")
				}
			}
		}
	}

	anim_data, anim_err := os.read_entire_file(anim_path, context.allocator)
	testing.expect(t, anim_err == nil)
	if anim_err == nil {
		defer delete(anim_data, context.allocator)
		view, ok := formats.banim_view_parse(anim_data, context.allocator)
		testing.expect(t, ok, "banim parses")
		if ok {
			defer formats.banim_view_destroy(&view)
			testing.expect_value(t, int(view.header.joint_count), result.joint_count)
			testing.expect(t, view.header.frame_count >= 2)
			testing.expect_value(t, view.header.skeleton_id, skeleton_id)
			testing.expect_value(t, len(view.frames), int(view.header.frame_count) * result.joint_count)
			testing.expect_value(
				t, formats.banim_skeleton_source(&view), "foliage/skeletons/bf_foliage_skel.bSK",
			)
		}
	}
}

@(test)
test_foliage_parameters_hash_tracks_resolved_parameters :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	base_hash := foliage_species_parameters_hash(&species)
	testing.expect(t, base_hash != 0)

	// Unrelated preset metadata does not change the generation fingerprint.
	delete(species.name, context.allocator)
	species.name = strings.clone("renamed", context.allocator)
	testing.expect_value(t, foliage_species_parameters_hash(&species), base_hash)

	species.trunk.height += 0.25
	changed := foliage_species_parameters_hash(&species)
	testing.expect(t, changed != base_hash, "resolved parameter changes alter the hash")
	species.trunk.height -= 0.25
	testing.expect_value(t, foliage_species_parameters_hash(&species), base_hash)
}

@(test)
test_foliage_bake_verification_rejects_stale_species :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.lod.count = 2
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_verify.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_verify.bmodel")
	defer {
		_ = os.remove(mesh_path)
		_ = os.remove(model_path)
		delete(mesh_path, context.allocator)
		delete(model_path, context.allocator)
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, "", "",
		"bf_foliage_verify", "foliage/meshes/bf_foliage_verify.bmesh", "", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok)
	if !result.ok do return

	ok_verify := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&ok_verify, context.allocator)
	testing.expectf(t, ok_verify.ok, "matching species verifies: %s", ok_verify.message)

	stale := foliage_species_clone(&species, context.allocator)
	defer foliage_species_free(&stale, context.allocator)
	stale.trunk.height += 1
	stale_verify := foliage_verify_bake_outputs(&stale, &result, context.allocator)
	defer foliage_output_verification_free(&stale_verify, context.allocator)
	testing.expect(t, !stale_verify.ok, "changed species parameters fail verification")
}

@(test)
test_foliage_runtime_animation_limits :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Skeletal
	species.animation.enabled = true
	species.animation.bone_limit = 0
	invalid_low := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&invalid_low, context.allocator)
	testing.expect(t, !invalid_low.ok, "zero skeletal bone limit is rejected")

	species.animation.bone_limit = FOLIAGE_RUNTIME_MAX_JOINTS + 1
	invalid_high := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&invalid_high, context.allocator)
	testing.expect(t, !invalid_high.ok, "bone limit above the 8-bit skin range is rejected")

	species.animation.bone_limit = 999
	species.animation.clip_frames = 1
	species.lod.count = 2
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_runtime.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_runtime.bmodel")
	skel_path := foliage_test_temp_path(t, "bf_foliage_runtime.bSK")
	anim_path := foliage_test_temp_path(t, "bf_foliage_runtime.bANIM")
	defer {
		for path in ([]string{mesh_path, model_path, skel_path, anim_path}) {
			_ = os.remove(path)
			delete(path, context.allocator)
		}
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, skel_path, anim_path,
		"bf_foliage_runtime", "foliage/meshes/bf_foliage_runtime.bmesh",
		"foliage/skeletons/bf_foliage_runtime.bSK", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "bake clamps out-of-range skeletal settings")
	if !result.ok do return
	testing.expect(t, result.joint_count > 0 && result.joint_count <= FOLIAGE_RUNTIME_MAX_JOINTS)
	verify := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&verify, context.allocator)
	testing.expectf(t, verify.ok, "clamped skeletal output stays runtime compatible: %s", verify.message)

	if data, err := os.read_entire_file(anim_path, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, ok := formats.banim_view_parse(data, context.allocator); ok {
			defer formats.banim_view_destroy(&view)
			testing.expect_value(t, int(view.header.frame_count), FOLIAGE_CLIP_FRAMES_MIN)
			testing.expect(t, view.header.joint_count == u32(result.joint_count))
		}
	}
}

@(private)
foliage_test_silhouette_edge :: proc(a, b, p: [2]f32) -> f32 {
	return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
}

@(private)
foliage_test_silhouette_project :: proc(
	position: [3]f32,
	bounds_min, bounds_max: [3]f32,
	axis, w, h: int,
) -> [2]f32 {
	span_x := max(bounds_max[axis] - bounds_min[axis], f32(1e-4))
	span_y := max(bounds_max.y - bounds_min.y, f32(1e-4))
	return {
		(position[axis] - bounds_min[axis]) / span_x * f32(w),
		(position.y - bounds_min.y) / span_y * f32(h),
	}
}

@(private)
foliage_test_silhouette_view :: proc(
	generation: ^Foliage_Generation,
	lod_index, axis: int,
) -> (
	hash: u64,
	covered: int,
) {
	SIZE :: 64
	bitmap: [SIZE * SIZE]bool
	if generation == nil || !generation.ok do return
	if lod_index < 0 || lod_index >= len(generation.lods) do return
	lod := &generation.lods[lod_index]
	for &submesh in lod.submeshes {
		if len(submesh.indices) < 3 || len(submesh.vertices) == 0 do continue
		triangle_count := len(submesh.indices) / 3
		for tri in 0 ..< triangle_count {
			i0 := submesh.indices[tri * 3]
			i1 := submesh.indices[tri * 3 + 1]
			i2 := submesh.indices[tri * 3 + 2]
			if int(i0) >= len(submesh.vertices) || int(i1) >= len(submesh.vertices) ||
			   int(i2) >= len(submesh.vertices) {
				continue
			}
			p0 := foliage_test_silhouette_project(
				submesh.vertices[i0].position, generation.bounds_min, generation.bounds_max, axis, SIZE, SIZE,
			)
			p1 := foliage_test_silhouette_project(
				submesh.vertices[i1].position, generation.bounds_min, generation.bounds_max, axis, SIZE, SIZE,
			)
			p2 := foliage_test_silhouette_project(
				submesh.vertices[i2].position, generation.bounds_min, generation.bounds_max, axis, SIZE, SIZE,
			)
			area := foliage_test_silhouette_edge(p0, p1, p2)
			if abs(area) < 1e-6 do continue
			min_x := max(int(math.floor(min(p0.x, min(p1.x, p2.x)))), 0)
			max_x := min(int(math.ceil(max(p0.x, max(p1.x, p2.x)))), SIZE - 1)
			min_y := max(int(math.floor(min(p0.y, min(p1.y, p2.y)))), 0)
			max_y := min(int(math.ceil(max(p0.y, max(p1.y, p2.y)))), SIZE - 1)
			if min_x > max_x || min_y > max_y do continue
			for y in min_y ..= max_y {
				for x in min_x ..= max_x {
					p := [2]f32{f32(x) + 0.5, f32(y) + 0.5}
					w0 := foliage_test_silhouette_edge(p1, p2, p)
					w1 := foliage_test_silhouette_edge(p2, p0, p)
					w2 := foliage_test_silhouette_edge(p0, p1, p)
					inside: bool
					if area > 0 {
						inside = w0 >= 0 && w1 >= 0 && w2 >= 0
					} else {
						inside = w0 <= 0 && w1 <= 0 && w2 <= 0
					}
					index := y * SIZE + x
					if inside && !bitmap[index] {
						bitmap[index] = true
						covered += 1
					}
				}
			}
		}
	}
	hash = u64(0x7669_7375_616C_0001)
	for y in 0 ..< SIZE {
		mask: u64
		for x in 0 ..< SIZE {
			if bitmap[y * SIZE + x] do mask |= u64(1) << u64(x)
		}
		hash = foliage_hash_combine(hash, mask)
	}
	return hash, covered
}

@(private)
foliage_test_silhouette :: proc(
	generation: ^Foliage_Generation,
	lod_index: int,
) -> (
	hash: u64,
	covered: int,
) {
	front_hash, front_covered := foliage_test_silhouette_view(generation, lod_index, 0)
	side_hash, side_covered := foliage_test_silhouette_view(generation, lod_index, 2)
	return foliage_hash_combine(front_hash, side_hash), front_covered + side_covered
}

Foliage_Silhouette_Golden :: struct {
	profile: Foliage_Profile,
	rep:     Foliage_Leaf_Rep,
	lod:     int,
	hash:    u64,
	covered: int,
}

// Silhouette goldens cover the default profiles, leaf representations and LOD
// chain. Update these only when an intentional geometry/preview change lands.
@(private)
FOLIAGE_SILHOUETTE_GOLDENS := [?]Foliage_Silhouette_Golden {
	{.Tree, .Cards, 0, 11653694283679410694, 1026},
	{.Tree, .Cards, 1, 3983453732314180750, 984},
	{.Tree, .Cards, 2, 17161157283634762423, 625},
	{.Tree, .Cards, 3, 17979425328856825676, 639},
	{.Tree, .Full, 0, 14815957205659944601, 1077},
	{.Tree, .Hybrid, 0, 11653694283679410694, 1026},
	{.Shrub, .Cards, 0, 18286820619635365054, 1596},
	{.Grass, .Full, 0, 13753636155557233306, 556},
	{.Fern, .Cards, 0, 2892705770970693933, 996},
	{.Vine, .Cards, 0, 6284279563253891119, 571},
}

@(test)
test_foliage_silhouette_goldens :: proc(t: ^testing.T) {
	for golden in FOLIAGE_SILHOUETTE_GOLDENS {
		species := foliage_species_default(golden.profile, context.allocator)
		defer foliage_species_free(&species, context.allocator)
		species.foliage.representation = golden.rep
		generation := foliage_generate(&species, context.allocator)
		defer foliage_generation_free(&generation, context.allocator)
		testing.expect(t, generation.ok)
		if !generation.ok do continue
		hash, covered := foliage_test_silhouette(&generation, golden.lod)
		testing.expectf(
			t, hash == golden.hash && covered == golden.covered,
			"%s/%s LOD%d silhouette golden got hash=%v covered=%d (expected hash=%v covered=%d)",
			foliage_profile_name(golden.profile), FOLIAGE_LEAF_REP_NAMES[int(golden.rep)],
			golden.lod, hash, covered, golden.hash, golden.covered,
		)
	}
}

@(test)
test_foliage_silhouette_invariants :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	first := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&first, context.allocator)
	second := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&second, context.allocator)
	first_hash, first_covered := foliage_test_silhouette(&first, 0)
	second_hash, second_covered := foliage_test_silhouette(&second, 0)
	testing.expect(t, first_hash != 0 && first_covered > 0)
	testing.expect_value(t, first_hash, second_hash)
	testing.expect_value(t, first_covered, second_covered)

	low_hash, low_covered := foliage_test_silhouette(&first, len(first.lods) - 1)
	_ = low_hash
	testing.expect(t, low_covered > 0)
	testing.expect(t, first_covered >= low_covered, "LOD0 silhouette covers at least the coarsest LOD")

	full_species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&full_species, context.allocator)
	full_species.foliage.representation = .Full
	full_gen := foliage_generate(&full_species, context.allocator)
	defer foliage_generation_free(&full_gen, context.allocator)
	full_hash, _ := foliage_test_silhouette(&full_gen, 0)
	testing.expect(t, full_hash != first_hash, "leaf representations produce distinct silhouettes")
}

@(private)
foliage_test_preview_vertex_hash :: proc(vertices: []Core.Overlay_Line_Vertex) -> u64 {
	h := u64(0x7072_6576_6965_7701)
	h = foliage_hash_combine(h, u64(len(vertices)))
	for vertex in vertices {
		for axis in 0 ..< 3 {
			h = foliage_hash_combine(h, u64(transmute(u32)vertex.position[axis]))
		}
		for channel in 0 ..< 4 {
			h = foliage_hash_combine(h, u64(transmute(u32)vertex.color[channel]))
		}
	}
	return h
}

FOLIAGE_PREVIEW_MESH_HASH :: u64(15974137834212890332)
FOLIAGE_PREVIEW_LINE_HASH :: u64(5168504778627931861)

@(test)
test_foliage_preview_buffers_regression :: proc(t: ^testing.T) {
	saved := FOLIAGE_EDITOR
	defer {
		foliage_generation_free(&FOLIAGE_EDITOR.generation, context.allocator)
		foliage_species_free(&FOLIAGE_EDITOR.species, context.allocator)
		delete(FOLIAGE_EDITOR.preview_mesh_verts)
		delete(FOLIAGE_EDITOR.preview_line_verts)
		FOLIAGE_EDITOR = saved
	}
	FOLIAGE_EDITOR = {}
	FOLIAGE_EDITOR.species = foliage_species_default(.Tree, context.allocator)
	FOLIAGE_EDITOR.species.lod.count = 3
	FOLIAGE_EDITOR.generation = foliage_generate(&FOLIAGE_EDITOR.species, context.allocator)
	testing.expect(t, FOLIAGE_EDITOR.generation.ok)
	if !FOLIAGE_EDITOR.generation.ok do return
	FOLIAGE_EDITOR.preview_mesh_verts = make([dynamic]Core.Overlay_Line_Vertex, 0, 1024)
	FOLIAGE_EDITOR.preview_line_verts = make([dynamic]Core.Overlay_Line_Vertex, 0, 256)
	FOLIAGE_EDITOR.buffers_dirty = true
	FOLIAGE_EDITOR.show_skeleton = true
	FOLIAGE_EDITOR.preview_lod = 0
	foliage_rebuild_preview_buffers()
	testing.expect(t, len(FOLIAGE_EDITOR.preview_mesh_verts) > 600, "ground plane plus LOD0 mesh")
	testing.expect(t, len(FOLIAGE_EDITOR.preview_line_verts) > 0, "skeleton overlay lines")
	mesh_hash := foliage_test_preview_vertex_hash(FOLIAGE_EDITOR.preview_mesh_verts[:])
	line_hash := foliage_test_preview_vertex_hash(FOLIAGE_EDITOR.preview_line_verts[:])
	testing.expectf(
		t, mesh_hash == FOLIAGE_PREVIEW_MESH_HASH,
		"preview mesh buffer golden got %v (%d verts)",
		mesh_hash, len(FOLIAGE_EDITOR.preview_mesh_verts),
	)
	testing.expectf(
		t, line_hash == FOLIAGE_PREVIEW_LINE_HASH,
		"preview skeleton line buffer golden got %v (%d verts)",
		line_hash, len(FOLIAGE_EDITOR.preview_line_verts),
	)
}

@(private)
foliage_test_segment_kind :: proc(
	skeleton: ^Foliage_Skeleton,
	id: u64,
) -> (Foliage_Segment_Kind, bool) {
	for &seg in skeleton.segments {
		if seg.id == id do return seg.kind, true
	}
	return .Trunk, false
}

@(test)
test_foliage_socket_catalog_is_deterministic :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	first := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&first, context.allocator)
	second := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&second, context.allocator)
	testing.expect(t, first.ok && second.ok)
	if !first.ok || !second.ok do return
	testing.expect(t, len(first.sockets) > 0)
	testing.expect(t, len(first.sockets) <= FOLIAGE_MAX_SOCKETS)
	testing.expect_value(t, first.stats.sockets, len(first.sockets))
	testing.expect_value(t, len(second.sockets), len(first.sockets))

	seen: [FOLIAGE_SOCKET_KIND_COUNT]bool
	names := make(map[string]bool, len(first.sockets), context.allocator)
	defer delete(names)
	ids := make(map[u64]bool, len(first.sockets), context.allocator)
	defer delete(ids)
	leaf_sockets := 0
	for &socket, index in first.sockets {
		testing.expect(t, int(socket.kind) >= 0 && int(socket.kind) < FOLIAGE_SOCKET_KIND_COUNT)
		seen[int(socket.kind)] = true
		testing.expect(t, len(socket.name) > 0)
		testing.expect(t, !names[socket.name], "socket names are unique")
		names[socket.name] = true
		testing.expect(t, socket.id != 0 && !ids[socket.id], "socket IDs are unique")
		ids[socket.id] = true
		testing.expect(t, socket.owner_segment_id != 0)
		if socket.kind == .Leaf_Cluster {
			leaf_sockets += 1
			testing.expect(t, socket.owner_anchor_id != 0)
		}
		for axis in 0 ..< 3 {
			testing.expect(t, !math.is_nan(socket.position[axis]))
			testing.expect(t, socket.scale[axis] > 0)
		}
		rot_len := math.sqrt(
			socket.rotation[0] * socket.rotation[0] + socket.rotation[1] * socket.rotation[1] +
			socket.rotation[2] * socket.rotation[2] + socket.rotation[3] * socket.rotation[3],
		)
		testing.expectf(t, abs(rot_len - 1) < 0.02, "socket rotation is a unit quaternion")
		if index < len(second.sockets) {
			other := second.sockets[index]
			testing.expect_value(t, other.kind, socket.kind)
			testing.expect_value(t, other.name, socket.name)
			testing.expect_value(t, other.id, socket.id)
			testing.expect_value(t, other.position, socket.position)
			testing.expect_value(t, other.rotation, socket.rotation)
			testing.expect_value(t, other.scale, socket.scale)
		}
	}
	for kind in 0 ..< FOLIAGE_SOCKET_KIND_COUNT {
		testing.expectf(t, seen[kind], "socket kind %s is generated", FOLIAGE_SOCKET_KIND_NAMES[kind])
	}
	testing.expect_value(t, leaf_sockets, len(first.skeleton.anchors))

	// Structural socket frames align +Y with the owner segment's direction and
	// sit at the segment end for terminal sockets.
	checked_frame := false
	for &socket in first.sockets {
		if socket.kind != .Trunk_Top && socket.kind != .Branch_Tip do continue
		owner: Foliage_Segment
		found := false
		for &seg in first.skeleton.segments {
			if seg.id == socket.owner_segment_id {
				owner = seg
				found = true
				break
			}
		}
		testing.expect(t, found)
		if !found do continue
		_, _, forward_axis, _ := foliage_socket_basis(&socket)
		testing.expect(t, abs(foliage_vec_dot(forward_axis, owner.direction)) > 0.98)
		for axis in 0 ..< 3 {
			testing.expect(t, abs(socket.position[axis] - owner.end[axis]) < 1e-4)
		}
		checked_frame = true
		break
	}
	testing.expect(t, checked_frame, "found a structural terminal socket")
}

@(test)
test_foliage_modular_roundtrip_and_schema_migration :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.variation.count = 5
	species.variation.spread = 0.5
	species.modular.attachments = make([]Foliage_Modular_Attachment, 2, context.allocator)
	species.modular.attachments[0] = foliage_modular_attachment_default(
		.Leaf_Cluster, "foliage/models/leaf_module.bmodel", context.allocator,
	)
	species.modular.attachments[0].socket_name = strings.clone("leaf_cluster_42", context.allocator)
	species.modular.attachments[1] = foliage_modular_attachment_default(
		.Trunk_Top, "foliage/models/crown.bmodel", context.allocator,
	)
	species.modular.attachments[1].replace_procedural = false
	species.modular.attachments[1].scale = 1.5

	path := foliage_test_temp_path(t, "bf_foliage_modular.bspecies")
	defer {
		_ = os.remove(path)
		delete(path, context.allocator)
	}
	testing.expect(t, foliage_species_save(path, &species, context.allocator))
	loaded, ok := foliage_species_load(path, context.allocator)
	testing.expect(t, ok)
	if ok {
		defer foliage_species_free(&loaded, context.allocator)
		testing.expect_value(t, loaded.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
		testing.expect_value(t, len(loaded.modular.attachments), 2)
		if len(loaded.modular.attachments) == 2 {
			leaf := loaded.modular.attachments[0]
			testing.expect_value(t, leaf.socket_kind, Foliage_Socket_Kind.Leaf_Cluster)
			testing.expect_value(t, leaf.socket_name, "leaf_cluster_42")
			testing.expect_value(t, leaf.asset.kind, Foliage_Asset_Kind.Model)
			testing.expect_value(t, leaf.asset.source, "foliage/models/leaf_module.bmodel")
			testing.expect_value(t, leaf.replace_procedural, true)
			testing.expect_value(t, leaf.enabled, true)
			crown := loaded.modular.attachments[1]
			testing.expect_value(t, crown.socket_kind, Foliage_Socket_Kind.Trunk_Top)
			testing.expect_value(t, crown.replace_procedural, false)
			testing.expect_value(t, crown.scale, 1.5)
		}
	}

	// Rewrite the saved schema v3 preset as schema v2 without the modular
	// section; the loader migrates it to the current schema with no bindings.
	saved_data, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	if read_err == nil {
		defer delete(saved_data, context.allocator)
		container, parsed := formats.container_parse(saved_data, FOLIAGE_FILE_MAGIC, context.allocator)
		testing.expect(t, parsed)
		if parsed {
			defer formats.container_destroy(&container, context.allocator)
			doc := formats.container_section(&container, FOLIAGE_SECTION_DOC)
			testing.expect(t, len(doc) >= 4)
			if len(doc) >= 4 {
				doc_v2 := make([]u8, len(doc), context.allocator)
				defer delete(doc_v2, context.allocator)
				copy(doc_v2, doc)
				doc_v2[0] = 2
				doc_v2[1] = 0
				doc_v2[2] = 0
				doc_v2[3] = 0
				sections: [dynamic]formats.Container_Section_Data
				defer delete(sections)
				for section in container.sections {
					if section.id == FOLIAGE_SECTION_MODULAR do continue
					if section.id == FOLIAGE_SECTION_DOC {
						append(&sections, formats.Container_Section_Data{id = section.id, data = doc_v2})
					} else {
						append(&sections, formats.Container_Section_Data{id = section.id, data = section.data})
					}
				}
				v2_path := foliage_test_temp_path(t, "bf_foliage_modular_v2.bspecies")
				defer {
					_ = os.remove(v2_path)
					delete(v2_path, context.allocator)
				}
				testing.expect(t, formats.container_write_file(
					v2_path, FOLIAGE_FILE_MAGIC, FOLIAGE_FILE_VERSION, 0, sections[:], context.allocator,
				))
				migrated, migrated_ok := foliage_species_load(v2_path, context.allocator)
				testing.expect(t, migrated_ok, "schema v2 preset loads")
				if migrated_ok {
					defer foliage_species_free(&migrated, context.allocator)
					testing.expect_value(t, migrated.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
					testing.expect_value(t, len(migrated.modular.attachments), 0)
					testing.expect_value(t, migrated.variation.count, 5)
					testing.expect_value(t, migrated.trunk.height, species.trunk.height)
				}
			}
		}
	}

	// Empty modular sources are warnings, not errors, because generation always
	// keeps a procedural fallback.
	warn_species := foliage_species_clone(&species, context.allocator)
	defer foliage_species_free(&warn_species, context.allocator)
	old := warn_species.modular.attachments
	next := make([]Foliage_Modular_Attachment, len(old) + 1, context.allocator)
	if len(old) > 0 do copy(next, old)
	if old != nil do delete(old, context.allocator)
	next[len(old)] = foliage_modular_attachment_default(.Root_Tip, "", context.allocator)
	warn_species.modular.attachments = next
	validation := foliage_species_validate(&warn_species, context.allocator)
	defer foliage_validation_free(&validation, context.allocator)
	testing.expect(t, validation.ok, "missing modular asset remains a warning")
	found_warning := false
	for &diag in validation.diagnostics {
		if diag.severity == .Warning && strings.contains(diag.text, "no asset source") {
			found_warning = true
		}
	}
	testing.expect(t, found_warning, "empty modular source is reported as a warning")

	ui_species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&ui_species, context.allocator)
	testing.expect(t, foliage_modular_set_asset(
		&ui_species, .Leaf_Cluster, "a.bmodel", true, context.allocator,
	))
	testing.expect_value(t, len(ui_species.modular.attachments), 1)
	index := foliage_modular_find_kind(&ui_species, .Leaf_Cluster)
	testing.expect(t, index == 0)
	if index == 0 {
		testing.expect_value(t, ui_species.modular.attachments[0].asset.source, "a.bmodel")
		testing.expect_value(t, ui_species.modular.attachments[0].replace_procedural, true)
	}
	testing.expect(t, foliage_modular_set_asset(
		&ui_species, .Leaf_Cluster, "b.bmodel", false, context.allocator,
	))
	testing.expect_value(t, len(ui_species.modular.attachments), 1)
	if len(ui_species.modular.attachments) == 1 {
		testing.expect_value(t, ui_species.modular.attachments[0].asset.source, "b.bmodel")
		testing.expect_value(t, ui_species.modular.attachments[0].replace_procedural, false)
	}
	testing.expect(t, foliage_modular_set_asset(
		&ui_species, .Leaf_Cluster, "", false, context.allocator,
	))
	testing.expect_value(t, len(ui_species.modular.attachments), 0)
}

@(private)
foliage_test_write_modular_leaf :: proc(root: string, allocator: mem.Allocator) -> bool {
	mesh_path, mesh_err := filepath.join({root, "leaf_module.bmesh"}, allocator)
	if mesh_err != nil do return false
	defer delete(mesh_path, allocator)
	model_path, model_err := filepath.join({root, "leaf_module.bmodel"}, allocator)
	if model_err != nil do return false
	defer delete(model_path, allocator)

	records := make([]cook.Vertex_Record, 4, allocator)
	defer delete(records, allocator)
	records[0] = cook.Vertex_Record{position = {-0.5, 0, 0}, normal = {0, 0, 1}, uv = {0, 1}, tangent = {1, 0, 0, 1}}
	records[1] = cook.Vertex_Record{position = {0.5, 0, 0}, normal = {0, 0, 1}, uv = {1, 1}, tangent = {1, 0, 0, 1}}
	records[2] = cook.Vertex_Record{position = {0.5, 1, 0}, normal = {0, 0, 1}, uv = {1, 0}, tangent = {1, 0, 0, 1}}
	records[3] = cook.Vertex_Record{position = {-0.5, 1, 0}, normal = {0, 0, 1}, uv = {0, 0}, tangent = {1, 0, 0, 1}}
	index_data := [6]u32{0, 1, 2, 0, 2, 3}
	lod_indices := make([][]u32, 1, allocator)
	defer delete(lod_indices, allocator)
	lod_indices[0] = index_data[:]
	lod_errors := make([]f32, 1, allocator)
	defer delete(lod_errors, allocator)
	bounds := cook.compute_mesh_bounds_records(records)
	submeshes := make([]cook.Cook_Submesh, 1, allocator)
	defer delete(submeshes, allocator)
	submeshes[0] = cook.Cook_Submesh {
		indices       = index_data[:],
		records       = records,
		lod_indices   = lod_indices,
		lod_errors    = lod_errors,
		bounds        = bounds,
		material_name = "leaves",
	}
	ap := Core.DEFAULT_ASSET_PIPELINE_SETTINGS
	write := cook.cook_write_bmesh(mesh_path, submeshes, &ap, false)
	if !write.ok do return false
	meshes := make([]cook.Cook_Model_Mesh, 1, allocator)
	defer delete(meshes, allocator)
	meshes[0] = cook.Cook_Model_Mesh {
		bmesh_source    = "leaf_module.bmesh",
		material_source = "",
		slot            = 0,
		lod_count       = 1,
		bounds_min      = bounds.pos_min,
		bounds_max      = bounds.pos_max,
		skin            = false,
		material_index  = cook.MATERIAL_INDEX_INVALID,
	}
	model_ok, _ := cook.cook_write_bmodel(
		model_path, "leaf_module", bounds.pos_min, bounds.pos_max, meshes, "", "", nil, nil,
	)
	return model_ok
}

@(test)
test_foliage_modular_generation_and_procedural_fallback :: proc(t: ^testing.T) {
	root := foliage_test_temp_path(t, "bf_foliage_modular_root")
	defer {
		_ = os.remove_all(root)
		delete(root, context.allocator)
	}
	if err := os.make_directory_all(root); err != nil {
		testing.fail_now(t, "could not create modular asset root")
	}
	testing.expect(t, foliage_test_write_modular_leaf(root, context.allocator))

	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	baseline := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&baseline, context.allocator)
	testing.expect(t, baseline.ok)
	if !baseline.ok do return
	leaves := int(Foliage_Material.Leaves)
	base_verts := len(baseline.lods[0].submeshes[leaves].vertices)
	base_tris := len(baseline.lods[0].submeshes[leaves].indices) / 3
	testing.expect(t, base_verts > 0 && base_tris > 0)

	testing.expect(t, foliage_modular_set_asset(
		&species, .Leaf_Cluster, "leaf_module.bmodel", true, context.allocator,
	))
	gen := foliage_generate_with_root(&species, root, context.allocator)
	defer foliage_generation_free(&gen, context.allocator)
	testing.expect(t, gen.ok)
	if !gen.ok do return
	leaf_sockets := 0
	for &socket in gen.sockets {
		if socket.kind == .Leaf_Cluster do leaf_sockets += 1
	}
	testing.expect(t, leaf_sockets > 0)
	expected_verts := leaf_sockets * 4
	expected_tris := leaf_sockets * 2
	testing.expect_value(t, gen.stats.modular_attached, leaf_sockets)
	testing.expect_value(t, gen.stats.modular_fallback, 0)
	testing.expect_value(t, len(gen.lods[0].submeshes[leaves].vertices), expected_verts)
	testing.expect_value(t, len(gen.lods[0].submeshes[leaves].indices) / 3, expected_tris)
	for &vertex in gen.lods[0].submeshes[leaves].vertices {
		testing.expect(t, vertex.segment_id != 0)
		testing.expect(t, abs(foliage_vec_len(vertex.normal) - 1) < 0.05)
		testing.expect(t, !math.is_nan(vertex.position.x))
	}

	gen_again := foliage_generate_with_root(&species, root, context.allocator)
	defer foliage_generation_free(&gen_again, context.allocator)
	testing.expect(t, gen_again.ok)
	if gen_again.ok {
		testing.expect_value(t, gen_again.stats.modular_attached, gen.stats.modular_attached)
		testing.expect_value(
			t, len(gen_again.lods[0].submeshes[leaves].vertices), expected_verts,
		)
		if expected_verts > 0 && len(gen_again.lods[0].submeshes[leaves].vertices) > 0 {
			testing.expect_value(
				t, gen_again.lods[0].submeshes[leaves].vertices[0].position,
				gen.lods[0].submeshes[leaves].vertices[0].position,
			)
		}
	}

	// A missing modular asset falls back to the procedural leaves and never fails.
	testing.expect(t, foliage_modular_set_asset(
		&species, .Leaf_Cluster, "missing_leaf.bmodel", true, context.allocator,
	))
	missing_gen := foliage_generate_with_root(&species, root, context.allocator)
	defer foliage_generation_free(&missing_gen, context.allocator)
	testing.expect(t, missing_gen.ok)
	testing.expect_value(t, missing_gen.stats.modular_attached, 0)
	testing.expect_value(t, missing_gen.stats.modular_fallback, 1)
	testing.expect_value(t, len(missing_gen.lods[0].submeshes[leaves].vertices), base_verts)
	testing.expect_value(t, len(missing_gen.lods[0].submeshes[leaves].indices) / 3, base_tris)

	// Additive modular geometry keeps the procedural leaves when replacement is off.
	testing.expect(t, foliage_modular_set_asset(
		&species, .Leaf_Cluster, "leaf_module.bmodel", false, context.allocator,
	))
	additive := foliage_generate_with_root(&species, root, context.allocator)
	defer foliage_generation_free(&additive, context.allocator)
	testing.expect(t, additive.ok)
	testing.expect_value(t, additive.stats.modular_attached, leaf_sockets)
	testing.expect_value(t, additive.stats.modular_fallback, 0)
	testing.expect_value(t, len(additive.lods[0].submeshes[leaves].vertices), base_verts + expected_verts)
	testing.expect_value(
		t, len(additive.lods[0].submeshes[leaves].indices) / 3, base_tris + expected_tris,
	)

	// Disabled bindings are ignored entirely.
	if index := foliage_modular_find_kind(&species, .Leaf_Cluster); index >= 0 {
		species.modular.attachments[index].enabled = false
	}
	disabled := foliage_generate_with_root(&species, root, context.allocator)
	defer foliage_generation_free(&disabled, context.allocator)
	testing.expect(t, disabled.ok)
	testing.expect_value(t, disabled.stats.modular_attached, 0)
	testing.expect_value(t, disabled.stats.modular_fallback, 0)
	testing.expect_value(t, len(disabled.lods[0].submeshes[leaves].vertices), base_verts)

	// Modular geometry is skinned to the socket's owner segment and verifies
	// through the skeletal bake path.
	testing.expect(t, foliage_modular_set_asset(
		&species, .Leaf_Cluster, "leaf_module.bmodel", true, context.allocator,
	))
	species.output.kind = .Skeletal
	species.animation.enabled = false
	species.lod.count = 1
	skel_gen := foliage_generate_with_root(&species, root, context.allocator)
	defer foliage_generation_free(&skel_gen, context.allocator)
	testing.expect(t, skel_gen.ok)
	if skel_gen.ok {
		mesh_path := foliage_test_temp_path(t, "bf_foliage_modular_skel.bmesh")
		model_path := foliage_test_temp_path(t, "bf_foliage_modular_skel.bmodel")
		skel_path := foliage_test_temp_path(t, "bf_foliage_modular_skel.bSK")
		defer {
			_ = os.remove(mesh_path)
			_ = os.remove(model_path)
			_ = os.remove(skel_path)
			delete(mesh_path, context.allocator)
			delete(model_path, context.allocator)
			delete(skel_path, context.allocator)
		}
		result := foliage_cook_bake(
			&species, &skel_gen, mesh_path, model_path, skel_path, "",
			"modular_skel", "foliage/meshes/modular_skel.bmesh",
			"foliage/skeletons/modular_skel.bSK", context.allocator,
		)
		defer foliage_bake_result_free(&result, context.allocator)
		testing.expect(t, result.ok, "skeletal modular bake succeeds")
		if result.ok {
			testing.expect(t, result.joint_count > 0)
			testing.expect_value(t, result.socket_count, len(skel_gen.sockets))
			verify := foliage_verify_bake_outputs(&species, &result, context.allocator)
			defer foliage_output_verification_free(&verify, context.allocator)
			testing.expectf(t, verify.ok, "skeletal modular output verifies: %s", verify.message)
		}
	}
}

@(test)
test_foliage_cook_writes_socket_nodes :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.lod.count = 2
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)
	if !generation.ok do return
	testing.expect(t, len(generation.sockets) > 0)

	mesh_path := foliage_test_temp_path(t, "bf_foliage_nodes.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_nodes.bmodel")
	defer {
		_ = os.remove(mesh_path)
		_ = os.remove(model_path)
		delete(mesh_path, context.allocator)
		delete(model_path, context.allocator)
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, "", "",
		"bf_foliage_nodes", "foliage/meshes/bf_foliage_nodes.bmesh", "", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "combined bake succeeds")
	if !result.ok do return
	testing.expect_value(t, result.socket_count, len(generation.sockets))
	verify := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&verify, context.allocator)
	testing.expectf(t, verify.ok, "model socket nodes verify: %s", verify.message)

	if data, err := os.read_entire_file(model_path, context.allocator); err == nil {
		defer delete(data, context.allocator)
		view, parsed := formats.bmodel_view_parse(data, context.allocator)
		testing.expect(t, parsed, "model parses")
		if parsed {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.nodes), len(generation.sockets))
			for node, node_index in view.nodes {
				if node_index >= len(generation.sockets) do break
				socket := generation.sockets[node_index]
				testing.expect_value(t, formats.bmodel_node_name(&view, node_index), socket.name)
				testing.expect_value(t, node.parent, formats.BMODEL_NODE_ROOT)
				testing.expect_value(t, node.position, socket.position)
				testing.expect_value(t, node.rotation, socket.rotation)
				testing.expect_value(t, node.scale, socket.scale)
				testing.expect_value(t, formats.bmodel_find_node(&view, socket.name), node_index)
			}
		}
	}

	species.parts.separate_trunk_branches = true
	generation_split := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation_split, context.allocator)
	testing.expect(t, generation_split.ok)
	if !generation_split.ok do return
	trunk_mesh := foliage_test_temp_path(t, "bf_foliage_nodes_trunk.bmesh")
	trunk_model := foliage_test_temp_path(t, "bf_foliage_nodes_trunk.bmodel")
	branch_mesh := foliage_test_temp_path(t, "bf_foliage_nodes_branch.bmesh")
	branch_model := foliage_test_temp_path(t, "bf_foliage_nodes_branch.bmodel")
	defer {
		for path in ([]string{trunk_mesh, trunk_model, branch_mesh, branch_model}) {
			_ = os.remove(path)
			delete(path, context.allocator)
		}
	}
	split_result := foliage_cook_bake_split(
		&species, &generation_split,
		trunk_mesh, trunk_model, branch_mesh, branch_model,
		"", "", "bf_foliage_nodes_split",
		"foliage/meshes/bf_foliage_nodes_trunk.bmesh",
		"foliage/meshes/bf_foliage_nodes_branch.bmesh",
		"", context.allocator,
	)
	defer foliage_bake_result_free(&split_result, context.allocator)
	testing.expect(t, split_result.ok, "split bake succeeds")
	if !split_result.ok do return
	testing.expect_value(t, split_result.socket_count, len(generation_split.sockets))
	verify_split := foliage_verify_bake_outputs(&species, &split_result, context.allocator)
	defer foliage_output_verification_free(&verify_split, context.allocator)
	testing.expectf(t, verify_split.ok, "split socket nodes verify: %s", verify_split.message)

	expected_trunk := 0
	expected_branch := 0
	for &socket in generation_split.sockets {
		kind, found := foliage_test_segment_kind(&generation_split.skeleton, socket.owner_segment_id)
		testing.expect(t, found)
		if found && kind == .Branch {
			expected_branch += 1
		} else {
			expected_trunk += 1
		}
	}
	testing.expect_value(t, expected_trunk + expected_branch, len(generation_split.sockets))
	if data, err := os.read_entire_file(trunk_model, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, parsed := formats.bmodel_view_parse(data, context.allocator); parsed {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.nodes), expected_trunk)
		}
	}
	if data, err := os.read_entire_file(branch_model, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, parsed := formats.bmodel_view_parse(data, context.allocator); parsed {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.nodes), expected_branch)
		}
	}
}

@(test)
test_foliage_schema_v4_generation_roundtrip :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.trunk.radius_curve.points[4] = 0.65
	species.trunk.stem_height_variation = 0.42
	species.roots.length_variation = 0.55
	species.roots.curl = 0.35
	species.roots.droop = 0.75
	species.branches.length_curve.points[6] = 0.4
	species.branches.angle_curve.points[2] = 1.3
	species.branches.droop = 0.5
	species.branches.gravity = 0.8
	species.branches.twist = 0.25
	species.branches.up_bias = -0.2
	species.branches.start_radius_ratio = 0.7
	species.branches.child_radius_ratio = 0.4
	species.branches.prune_interior = 0.3
	species.foliage.droop_curve.points[7] = 0.2
	species.foliage.size_curve.points[1] = 1.4
	species.foliage.leaf_width = 0.5
	species.foliage.leaf_size_variation = 0.4
	species.foliage.card_size_variation = 0.3
	species.foliage.card_aspect = 1.5
	species.foliage.card_tilt = 0.2
	species.foliage.rotation_jitter = 0.9
	species.constraints.stiffness = 0.42
	species.constraints.damping = 0.17
	species.constraints.bend_limit_deg = 72
	species.constraints.twist_limit_deg = 33
	species.constraints.radial_scalar = 1.7
	species.constraints.length_scalar = 0.8
	species.constraints.density = 2.2
	species.constraints.breakable_chance = 0.15
	species.constraints.bone_style = .Absolute

	path := foliage_test_temp_path(t, "bf_foliage_v4.bspecies")
	defer {
		_ = os.remove(path)
		delete(path, context.allocator)
	}
	testing.expect(t, foliage_species_save(path, &species, context.allocator))
	loaded, ok := foliage_species_load(path, context.allocator)
	testing.expect(t, ok)
	if !ok do return
	defer foliage_species_free(&loaded, context.allocator)
	testing.expect_value(t, loaded.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
	testing.expect_value(t, loaded.trunk.radius_curve, species.trunk.radius_curve)
	testing.expect_value(t, loaded.trunk.stem_height_variation, species.trunk.stem_height_variation)
	testing.expect_value(t, loaded.roots.length_variation, species.roots.length_variation)
	testing.expect_value(t, loaded.roots.curl, species.roots.curl)
	testing.expect_value(t, loaded.roots.droop, species.roots.droop)
	testing.expect_value(t, loaded.branches.length_curve, species.branches.length_curve)
	testing.expect_value(t, loaded.branches.angle_curve, species.branches.angle_curve)
	testing.expect_value(t, loaded.branches.droop, species.branches.droop)
	testing.expect_value(t, loaded.branches.gravity, species.branches.gravity)
	testing.expect_value(t, loaded.branches.twist, species.branches.twist)
	testing.expect_value(t, loaded.branches.up_bias, species.branches.up_bias)
	testing.expect_value(t, loaded.branches.start_radius_ratio, species.branches.start_radius_ratio)
	testing.expect_value(t, loaded.branches.child_radius_ratio, species.branches.child_radius_ratio)
	testing.expect_value(t, loaded.branches.prune_interior, species.branches.prune_interior)
	testing.expect_value(t, loaded.foliage.droop_curve, species.foliage.droop_curve)
	testing.expect_value(t, loaded.foliage.size_curve, species.foliage.size_curve)
	testing.expect_value(t, loaded.foliage.leaf_width, species.foliage.leaf_width)
	testing.expect_value(t, loaded.foliage.leaf_size_variation, species.foliage.leaf_size_variation)
	testing.expect_value(t, loaded.foliage.card_size_variation, species.foliage.card_size_variation)
	testing.expect_value(t, loaded.foliage.card_aspect, species.foliage.card_aspect)
	testing.expect_value(t, loaded.foliage.card_tilt, species.foliage.card_tilt)
	testing.expect_value(t, loaded.foliage.rotation_jitter, species.foliage.rotation_jitter)
	testing.expect_value(t, loaded.constraints, species.constraints)
}

@(test)
test_foliage_curve_controls_change_geometry :: proc(t: ^testing.T) {
	identity := foliage_curve_default()
	testing.expect_value(t, foliage_curve_sample(&identity, 0), f32(1))
	testing.expect_value(t, foliage_curve_sample(&identity, 0.5), f32(1))
	testing.expect_value(t, foliage_curve_sample(&identity, 1), f32(1))

	base_species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&base_species, context.allocator)
	base_gen := foliage_generate(&base_species, context.allocator)
	defer foliage_generation_free(&base_gen, context.allocator)
	testing.expect(t, base_gen.ok)
	if !base_gen.ok do return
	base_hash, _ := foliage_test_silhouette(&base_gen, 0)

	variant := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&variant, context.allocator)
	variant.branches.length_curve = foliage_curve_flat(0.5)
	variant.branches.droop = 0.6
	variant.branches.gravity = 0.8
	variant.foliage.droop_curve = foliage_curve_flat(0.1)
	variant_gen := foliage_generate(&variant, context.allocator)
	defer foliage_generation_free(&variant_gen, context.allocator)
	testing.expect(t, variant_gen.ok)
	if !variant_gen.ok do return
	variant_hash, _ := foliage_test_silhouette(&variant_gen, 0)
	testing.expect(t, variant_hash != base_hash, "branch/leaf curves and droop change the silhouette")
	testing.expect(t, len(variant_gen.skeleton.segments) == len(base_gen.skeleton.segments))
	testing.expect(t, !foliage_test_segment_lists_equal(&variant_gen.skeleton, &base_gen.skeleton))
}

@(private)
foliage_test_segment_lists_equal :: proc(a, b: ^Foliage_Skeleton) -> bool {
	if len(a.segments) != len(b.segments) do return false
	for seg, i in a.segments {
		other := b.segments[i]
		if seg.id != other.id do return false
		for axis in 0 ..< 3 {
			if seg.start[axis] != other.start[axis] || seg.end[axis] != other.end[axis] {
				return false
			}
		}
	}
	return true
}

@(test)
test_foliage_skeletal_bake_writes_joint_constraints :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.output.kind = .Skeletal
	species.animation.enabled = true
	species.animation.bone_limit = 32
	species.lod.count = 2
	species.constraints.enabled = true
	species.constraints.bone_style = .Relative
	species.constraints.stiffness = 0.4
	species.constraints.damping = 0.15
	species.constraints.bend_limit_deg = 50
	species.constraints.twist_limit_deg = 25
	species.constraints.radial_scalar = 1.5
	species.constraints.length_scalar = 0.75
	species.constraints.density = 2.0
	species.constraints.breakable_chance = 0.2
	generation := foliage_generate(&species, context.allocator)
	defer foliage_generation_free(&generation, context.allocator)
	testing.expect(t, generation.ok)
	if !generation.ok do return

	mesh_path := foliage_test_temp_path(t, "bf_foliage_constraints.bmesh")
	model_path := foliage_test_temp_path(t, "bf_foliage_constraints.bmodel")
	skel_path := foliage_test_temp_path(t, "bf_foliage_constraints.bSK")
	defer {
		for path in ([]string{mesh_path, model_path, skel_path}) {
			_ = os.remove(path)
			delete(path, context.allocator)
		}
	}
	result := foliage_cook_bake(
		&species, &generation, mesh_path, model_path, skel_path, "",
		"bf_foliage_constraints", "foliage/meshes/bf_foliage_constraints.bmesh",
		"foliage/skeletons/bf_foliage_constraints.bSK", context.allocator,
	)
	defer foliage_bake_result_free(&result, context.allocator)
	testing.expect(t, result.ok, "skeletal constraints bake succeeds")
	if !result.ok do return
	verify := foliage_verify_bake_outputs(&species, &result, context.allocator)
	defer foliage_output_verification_free(&verify, context.allocator)
	testing.expectf(t, verify.ok, "constraint bake verifies: %s", verify.message)

	if data, err := os.read_entire_file(skel_path, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, parsed := formats.bsk_view_parse(data, context.allocator); parsed {
			defer formats.bsk_view_destroy(&view)
			testing.expect_value(t, len(view.constraints), result.joint_count)
			for constraint, index in view.constraints {
				testing.expectf(t, abs(constraint.stiffness - 0.4) < 1e-5, "constraint %d stiffness", index)
				testing.expectf(t, abs(constraint.damping - 0.15) < 1e-5, "constraint %d damping", index)
				testing.expectf(t, abs(constraint.bend_limit_deg - 50) < 1e-5, "constraint %d bend limit", index)
				testing.expectf(t, abs(constraint.twist_limit_deg - 25) < 1e-5, "constraint %d twist limit", index)
				testing.expectf(t, abs(constraint.radial_scalar - 1.5) < 1e-5, "constraint %d radial scalar", index)
				testing.expectf(t, abs(constraint.length_scalar - 0.75) < 1e-5, "constraint %d length scalar", index)
				testing.expectf(t, abs(constraint.density - 2.0) < 1e-5, "constraint %d density", index)
				testing.expectf(t, abs(constraint.breakable_chance - 0.2) < 1e-5, "constraint %d breakable", index)
				testing.expect_value(t, constraint.flags, formats.BSK_CONSTRAINT_STYLE_RELATIVE)
				_, found := formats.bsk_joint_constraint(&view, index)
				testing.expect(t, found)
			}
		}
	}
}

@(test)
test_foliage_schema_v5_growth_controls_roundtrip :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.branches.split_probability = 0.42
	species.branches.min_separation = 0.65
	species.branches.collision_avoidance = 0.55
	species.branches.light_bias = 0.75
	species.foliage.terminal_density = 1.8

	path := foliage_test_temp_path(t, "bf_foliage_v5.bspecies")
	defer {
		_ = os.remove(path)
		delete(path, context.allocator)
	}
	testing.expect(t, foliage_species_save(path, &species, context.allocator))
	loaded, ok := foliage_species_load(path, context.allocator)
	testing.expect(t, ok, "v5 species loads")
	if !ok do return
	defer foliage_species_free(&loaded, context.allocator)
	testing.expect_value(t, loaded.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
	testing.expect_value(t, loaded.branches.split_probability, species.branches.split_probability)
	testing.expect_value(t, loaded.branches.min_separation, species.branches.min_separation)
	testing.expect_value(t, loaded.branches.collision_avoidance, species.branches.collision_avoidance)
	testing.expect_value(t, loaded.branches.light_bias, species.branches.light_bias)
	testing.expect_value(t, loaded.foliage.terminal_density, species.foliage.terminal_density)

	// Rewrite the v5 file as schema v4 and confirm the loader migrates the new
	// controls to neutral defaults without disturbing v4 fields.
	saved_data, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	if read_err != nil do return
	defer delete(saved_data, context.allocator)
	container, parsed := formats.container_parse(saved_data, FOLIAGE_FILE_MAGIC, context.allocator)
	testing.expect(t, parsed)
	if !parsed do return
	defer formats.container_destroy(&container, context.allocator)

	doc := formats.container_section(&container, FOLIAGE_SECTION_DOC)
	testing.expect(t, len(doc) >= 4)
	if len(doc) < 4 do return
	doc_v4 := make([]u8, len(doc), context.allocator)
	defer delete(doc_v4, context.allocator)
	copy(doc_v4, doc)
	doc_v4[0] = 4
	doc_v4[1] = 0
	doc_v4[2] = 0
	doc_v4[3] = 0

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	for section in container.sections {
		if section.id == FOLIAGE_SECTION_DOC {
			append(&sections, formats.Container_Section_Data{id = section.id, data = doc_v4})
		} else {
			append(&sections, formats.Container_Section_Data{id = section.id, data = section.data})
		}
	}
	v4_path := foliage_test_temp_path(t, "bf_foliage_migrate_v4.bspecies")
	defer {
		_ = os.remove(v4_path)
		delete(v4_path, context.allocator)
	}
	written := formats.container_write_file(
		v4_path, FOLIAGE_FILE_MAGIC, FOLIAGE_FILE_VERSION, 0, sections[:], context.allocator,
	)
	testing.expect(t, written)
	if !written do return
	migrated, migrated_ok := foliage_species_load(v4_path, context.allocator)
	testing.expect(t, migrated_ok, "v4 species migrates")
	if !migrated_ok do return
	defer foliage_species_free(&migrated, context.allocator)
	testing.expect_value(t, migrated.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION)
	testing.expect_value(t, migrated.branches.split_probability, f32(1))
	testing.expect_value(t, migrated.branches.min_separation, f32(0))
	testing.expect_value(t, migrated.branches.collision_avoidance, f32(0))
	testing.expect_value(t, migrated.branches.light_bias, f32(0))
	testing.expect_value(t, migrated.foliage.terminal_density, f32(1))
	testing.expect_value(t, migrated.branches.droop, species.branches.droop)
}

@(test)
test_foliage_growth_controls_change_generation :: proc(t: ^testing.T) {
	base := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&base, context.allocator)
	base_gen := foliage_generate(&base, context.allocator)
	defer foliage_generation_free(&base_gen, context.allocator)
	testing.expect(t, base_gen.ok)
	if !base_gen.ok do return
	base_hash, _ := foliage_test_silhouette(&base_gen, 0)

	has_split := false
	for seg in base_gen.skeleton.segments {
		if seg.split {
			has_split = true
			break
		}
	}
	testing.expect(t, has_split, "attachment segments carry the split flag")

	no_split := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&no_split, context.allocator)
	no_split.branches.split_probability = 0
	no_split_gen := foliage_generate(&no_split, context.allocator)
	defer foliage_generation_free(&no_split_gen, context.allocator)
	testing.expect(t, no_split_gen.ok)
	if no_split_gen.ok {
		testing.expect(
			t, no_split_gen.skeleton.branch_count < base_gen.skeleton.branch_count,
			"split probability 0 suppresses child branches",
		)
		max_depth := u32(0)
		for seg in no_split_gen.skeleton.segments {
			if seg.kind == .Branch do max_depth = max(max_depth, seg.depth)
		}
		testing.expect_value(t, max_depth, u32(1))
	}

	separated := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&separated, context.allocator)
	separated.branches.min_separation = 2.0
	separated_gen := foliage_generate(&separated, context.allocator)
	defer foliage_generation_free(&separated_gen, context.allocator)
	testing.expect(t, separated_gen.ok)
	if separated_gen.ok {
		testing.expect(
			t, separated_gen.skeleton.branch_count < base_gen.skeleton.branch_count,
			"minimum separation removes close same-depth branch bases",
		)
	}

	collision := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&collision, context.allocator)
	collision.branches.collision_avoidance = 1
	collision_gen := foliage_generate(&collision, context.allocator)
	defer foliage_generation_free(&collision_gen, context.allocator)
	testing.expect(t, collision_gen.ok)
	if collision_gen.ok {
		collision_hash, _ := foliage_test_silhouette(&collision_gen, 0)
		testing.expect(t, collision_hash != base_hash, "collision avoidance steers branch geometry")
		testing.expect(t, !foliage_test_segment_lists_equal(&collision_gen.skeleton, &base_gen.skeleton))
	}

	lit := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&lit, context.allocator)
	lit.branches.light_bias = 1.5
	lit_gen := foliage_generate(&lit, context.allocator)
	defer foliage_generation_free(&lit_gen, context.allocator)
	testing.expect(t, lit_gen.ok)
	if lit_gen.ok {
		base_y := f32(0)
		base_count := 0
		for seg in base_gen.skeleton.segments {
			if seg.kind == .Branch do base_y += seg.end[1]; base_count += 1
		}
		lit_y := f32(0)
		lit_count := 0
		for seg in lit_gen.skeleton.segments {
			if seg.kind == .Branch do lit_y += seg.end[1]; lit_count += 1
		}
		testing.expect(
			t, base_count > 0 && lit_count > 0 && lit_y / f32(lit_count) > base_y / f32(base_count) + 0.01,
			"positive light bias lifts branch tips",
		)
	}

	sparse := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&sparse, context.allocator)
	sparse.foliage.terminal_density = 0
	sparse_gen := foliage_generate(&sparse, context.allocator)
	defer foliage_generation_free(&sparse_gen, context.allocator)
	testing.expect(t, sparse_gen.ok)
	if sparse_gen.ok {
		testing.expect(
			t, len(sparse_gen.skeleton.anchors) < len(base_gen.skeleton.anchors),
			"terminal density 0 removes terminal leaves",
		)
	}

	dense := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&dense, context.allocator)
	dense.foliage.terminal_density = 2.0
	dense_gen := foliage_generate(&dense, context.allocator)
	defer foliage_generation_free(&dense_gen, context.allocator)
	testing.expect(t, dense_gen.ok)
	if dense_gen.ok {
		testing.expect(
			t, len(dense_gen.skeleton.anchors) > len(base_gen.skeleton.anchors),
			"terminal density above 1 adds terminal leaves",
		)
	}
}

@(test)
test_foliage_growth_controls_vary_and_lock :: proc(t: ^testing.T) {
	base := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&base, context.allocator)
	base.variation.spread = 0.8
	base.branches.split_probability = 0.5
	base.branches.min_separation = 0.5
	base.branches.collision_avoidance = 0.3
	base.branches.light_bias = 0.2
	base.foliage.terminal_density = 1.2
	v1 := foliage_variant_species(&base, 1, context.allocator)
	defer foliage_species_free(&v1, context.allocator)
	testing.expect(t, v1.branches.split_probability != base.branches.split_probability)
	testing.expect(t, v1.branches.min_separation != base.branches.min_separation)
	testing.expect(t, v1.branches.collision_avoidance != base.branches.collision_avoidance)
	testing.expect(t, v1.branches.light_bias != base.branches.light_bias)
	testing.expect(t, v1.foliage.terminal_density != base.foliage.terminal_density)

	locked := foliage_species_clone(&base, context.allocator)
	defer foliage_species_free(&locked, context.allocator)
	raw := transmute(u64)locked.variation.locks
	for param in ([5]Foliage_Parameter{
		.Branch_Split, .Branch_Separation, .Branch_Collision, .Branch_Light, .Leaf_Terminal_Density,
	}) {
		raw |= u64(1) << u64(param)
	}
	locked.variation.locks = transmute(Foliage_Parameter_Locks)raw
	lv1 := foliage_variant_species(&locked, 1, context.allocator)
	defer foliage_species_free(&lv1, context.allocator)
	testing.expect_value(t, lv1.branches.split_probability, base.branches.split_probability)
	testing.expect_value(t, lv1.branches.min_separation, base.branches.min_separation)
	testing.expect_value(t, lv1.branches.collision_avoidance, base.branches.collision_avoidance)
	testing.expect_value(t, lv1.branches.light_bias, base.branches.light_bias)
	testing.expect_value(t, lv1.foliage.terminal_density, base.foliage.terminal_density)
}

@(test)
test_foliage_growth_controls_validate_ranges :: proc(t: ^testing.T) {
	species := foliage_species_default(.Tree, context.allocator)
	defer foliage_species_free(&species, context.allocator)
	species.branches.split_probability = 1.5
	species.branches.min_separation = -1
	species.branches.collision_avoidance = 2
	species.branches.light_bias = 3
	species.foliage.terminal_density = -1
	validation := foliage_species_validate(&species, context.allocator)
	defer foliage_validation_free(&validation, context.allocator)
	warnings := 0
	for diag in validation.diagnostics {
		if diag.severity == .Warning do warnings += 1
	}
	testing.expect(t, validation.ok, "clampable growth controls remain warnings")
	testing.expect(t, warnings >= 5, "out-of-range growth controls are reported")
}
