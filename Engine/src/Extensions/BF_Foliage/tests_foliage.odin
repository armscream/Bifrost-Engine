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

	if data, err := os.read_entire_file(trunk_model, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, ok := formats.bmodel_view_parse(data, context.allocator); ok {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.models), 1)
			testing.expect_value(t, formats.bmodel_name(&view, view.models[0]), "bf_foliage_split_trunk")
			testing.expect_value(t, formats.bmodel_mesh_source(&view, view.meshes[0]), "foliage/meshes/bf_foliage_split_trunk.bmesh")
		}
	}
	if data, err := os.read_entire_file(branch_model, context.allocator); err == nil {
		defer delete(data, context.allocator)
		if view, ok := formats.bmodel_view_parse(data, context.allocator); ok {
			defer formats.bmodel_view_destroy(&view)
			testing.expect_value(t, len(view.models), 1)
			testing.expect_value(t, formats.bmodel_name(&view, view.models[0]), "bf_foliage_split_branch")
			testing.expect_value(t, formats.bmodel_mesh_source(&view, view.meshes[0]), "foliage/meshes/bf_foliage_split_branch.bmesh")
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
