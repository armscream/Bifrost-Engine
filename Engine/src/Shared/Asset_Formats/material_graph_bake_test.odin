// Engine/src/Shared/Asset_Formats/material_graph_bake_test.odin
package asset_formats

import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

@(private)
mg_bake_test_near :: proc(t: ^testing.T, got, want: f32, label: string) {
	testing.expectf(t, abs(got - want) < 1e-4, "%s: got %v, want %v", label, got, want)
}

@(private)
mg_bake_test_source :: proc() -> Material_Graph_Source {
	src := Material_Graph_Source {
		name               = "Brick Wall.001",
		base_color_factor  = {0.8, 0.7, 0.6, 0.5},
		emissive_factor    = {0.2, 0.1, 0.05},
		emissive_strength  = 2,
		metallic_factor    = 0.5,
		roughness_factor   = 0.75,
		occlusion_strength = 0.8,
		subsurface_colour  = {0.3, 0.6, 0.1},
		double_sided       = true,
		transparent        = true,
		alpha_to_coverage  = true,
	}
	src.texture_sources[BMAT_SLOT_BASE_COLOR] = "textures/brick_base.btex"
	src.texture_sources[BMAT_SLOT_NORMAL] = "textures/brick_normal.btex"
	src.texture_sources[BMAT_SLOT_METALLIC_ROUGHNESS] = "textures/brick_mr.btex"
	src.texture_sources[BMAT_SLOT_EMISSIVE] = "textures/brick_emissive.btex"
	src.texture_sources[BMAT_SLOT_OCCLUSION] = "textures/brick_occ.btex"
	return src
}

@(test)
material_graph_bake_round_trips_generated_material :: proc(t: ^testing.T) {
	src := mg_bake_test_source()
	text := material_graph_build_text(src, context.allocator)
	defer delete(text, context.allocator)

	bake := material_graph_bake_text(text, "", context.allocator)
	defer material_graph_bake_destroy(&bake, context.allocator)
	testing.expect(t, bake.ok, bake.message)
	if !bake.ok do return

	testing.expect_value(t, bake.source.name, src.name)
	for slot in 0 ..< BMAT_SLOT_COUNT {
		testing.expect_value(t, bake.source.texture_sources[slot], src.texture_sources[slot])
	}
	mg_bake_test_near(t, bake.source.base_color_factor[0], 0.8, "base r")
	mg_bake_test_near(t, bake.source.base_color_factor[1], 0.7, "base g")
	mg_bake_test_near(t, bake.source.base_color_factor[2], 0.6, "base b")
	mg_bake_test_near(t, bake.source.base_color_factor[3], 0.5, "base alpha")
	mg_bake_test_near(t, bake.source.metallic_factor, 0.5, "metallic")
	mg_bake_test_near(t, bake.source.roughness_factor, 0.75, "roughness")
	mg_bake_test_near(t, bake.source.occlusion_strength, 0.8, "occlusion")
	mg_bake_test_near(t, bake.source.emissive_factor[0], 0.4, "emissive r")
	mg_bake_test_near(t, bake.source.emissive_factor[1], 0.2, "emissive g")
	mg_bake_test_near(t, bake.source.emissive_factor[2], 0.1, "emissive b")
	mg_bake_test_near(t, bake.source.emissive_strength, 1, "emissive strength")
	mg_bake_test_near(t, bake.source.subsurface_colour[0], 0.3, "subsurface r")
	mg_bake_test_near(t, bake.source.subsurface_colour[1], 0.6, "subsurface g")
	mg_bake_test_near(t, bake.source.subsurface_colour[2], 0.1, "subsurface b")
	testing.expect(t, bake.source.double_sided, "double sided flag")
	testing.expect(t, bake.source.transparent, "transparent flag")
	testing.expect(t, !bake.source.alpha_tested, "blend is not alpha tested")
	testing.expect(t, bake.source.alpha_to_coverage, "alpha to coverage metadata")
}

@(test)
material_graph_bake_untextured_preserves_factors_and_mask :: proc(t: ^testing.T) {
	src := Material_Graph_Source {
		name              = "Cutout Plastic",
		base_color_factor = {0.2, 0.4, 0.6, 0.3},
		emissive_factor   = {0, 0, 0},
		emissive_strength = 1,
		metallic_factor   = 0,
		roughness_factor  = 0.4,
		alpha_tested      = true,
	}
	text := material_graph_build_text(src, context.allocator)
	defer delete(text, context.allocator)

	bake := material_graph_bake_text(text, "", context.allocator)
	defer material_graph_bake_destroy(&bake, context.allocator)
	testing.expect(t, bake.ok, bake.message)
	if !bake.ok do return

	for slot in 0 ..< BMAT_SLOT_COUNT {
		testing.expect_value(t, bake.source.texture_sources[slot], "")
	}
	mg_bake_test_near(t, bake.source.base_color_factor[0], 0.2, "base r")
	mg_bake_test_near(t, bake.source.base_color_factor[1], 0.4, "base g")
	mg_bake_test_near(t, bake.source.base_color_factor[2], 0.6, "base b")
	mg_bake_test_near(t, bake.source.base_color_factor[3], 0.3, "base alpha")
	mg_bake_test_near(t, bake.source.metallic_factor, 0, "metallic")
	mg_bake_test_near(t, bake.source.roughness_factor, 0.4, "roughness")
	testing.expect(t, bake.source.alpha_tested, "alpha tested flag")
	testing.expect(t, !bake.source.transparent, "mask is not a blend")
	testing.expect(t, !bake.source.double_sided, "default single sided")
}

@(test)
material_graph_bake_reflects_edited_graph_values :: proc(t: ^testing.T) {
	src := Material_Graph_Source {
		name              = "Edited Bricks",
		base_color_factor = {0.8, 0.7, 0.6, 1},
		emissive_factor   = {0, 0, 0},
		emissive_strength = 1,
		metallic_factor   = 0.25,
		roughness_factor  = 0.5,
	}
	src.texture_sources[BMAT_SLOT_BASE_COLOR] = "textures/brick_base.btex"
	text := material_graph_build_text(src, context.allocator)
	defer delete(text, context.allocator)

	edited_colour, colour_changed := strings.replace_all(
		text, "0.8,0.7,0.6,1", "0.25,0.5,0.75,1", context.allocator,
	)
	defer if colour_changed do delete(edited_colour, context.allocator)
	edited_flags, flags_changed := strings.replace_all(
		edited_colour, "key=\"Transparent\" kind=Bool value=0", "key=\"Transparent\" kind=Bool value=1",
		context.allocator,
	)
	defer if flags_changed do delete(edited_flags, context.allocator)
	bake_text := flags_changed ? edited_flags : edited_colour

	bake := material_graph_bake_text(bake_text, "", context.allocator)
	defer material_graph_bake_destroy(&bake, context.allocator)
	testing.expect(t, bake.ok, bake.message)
	if !bake.ok do return
	mg_bake_test_near(t, bake.source.base_color_factor[0], 0.25, "edited base r")
	mg_bake_test_near(t, bake.source.base_color_factor[1], 0.5, "edited base g")
	mg_bake_test_near(t, bake.source.base_color_factor[2], 0.75, "edited base b")
	testing.expect_value(t, bake.source.texture_sources[BMAT_SLOT_BASE_COLOR], "textures/brick_base.btex")
	mg_bake_test_near(t, bake.source.metallic_factor, 0.25, "edited metallic")
	mg_bake_test_near(t, bake.source.roughness_factor, 0.5, "edited roughness")
	testing.expect(t, bake.source.transparent, "edited transparent switch")
}

@(test)
material_graph_bake_preview_accepts_terrain_graphs :: proc(t: ^testing.T) {
	src := Material_Graph_Source {
		name              = "Terrain Preview",
		base_color_factor = {0.8, 0.7, 0.6, 1},
		emissive_factor   = {0, 0, 0},
		emissive_strength = 1,
		metallic_factor   = 0.25,
		roughness_factor  = 0.5,
	}
	src.texture_sources[BMAT_SLOT_BASE_COLOR] = "textures/terrain_base.btex"
	text := material_graph_build_text(src, context.allocator)
	defer delete(text, context.allocator)

	terrain_kind, kind_changed := strings.replace_all(
		text, "kind=\"Material\"", "kind=\"Terrain Material\"", context.allocator,
	)
	defer if kind_changed do delete(terrain_kind, context.allocator)
	terrain_out, out_changed := strings.replace_all(
		terrain_kind, "PBR Material Output", "Terrain Material Output", context.allocator,
	)
	defer if out_changed do delete(terrain_out, context.allocator)
	// Swap the colour multiply for a scene-varying terrain input; the preview
	// bake approximates it as a constant instead of failing.
	terrain_node, node_changed := strings.replace_all(
		terrain_out, "Multiply Colour", "Terrain Slope", context.allocator,
	)
	defer if node_changed do delete(terrain_node, context.allocator)
	bake_text := node_changed ? terrain_node : terrain_out

	strict := material_graph_bake_text(bake_text, "", context.allocator)
	defer material_graph_bake_destroy(&strict, context.allocator)
	testing.expect(t, !strict.ok, "the strict bake still rejects terrain graphs")

	preview := material_graph_bake_text(bake_text, "", context.allocator, preview = true)
	defer material_graph_bake_destroy(&preview, context.allocator)
	testing.expect(t, preview.ok, preview.message)
	if !preview.ok do return
	mg_bake_test_near(t, preview.source.base_color_factor[0], 0.5, "preview base r")
	mg_bake_test_near(t, preview.source.metallic_factor, 0.25, "preview metallic")
	mg_bake_test_near(t, preview.source.roughness_factor, 0.5, "preview roughness")
}

@(test)
material_graph_bake_accepts_independent_metallic_and_roughness :: proc(t: ^testing.T) {
	rough_only := Material_Graph_Source {
		name              = "Rough Only",
		base_color_factor = {1, 1, 1, 1},
		emissive_strength = 1,
		metallic_factor   = 0.25,
		roughness_factor  = 1,
	}
	rough_only.texture_sources[BMAT_SLOT_ROUGHNESS] = "textures/rough.btex"
	text := material_graph_build_text(rough_only, context.allocator)
	defer delete(text, context.allocator)

	bake := material_graph_bake_text(text, "", context.allocator)
	defer material_graph_bake_destroy(&bake, context.allocator)
	testing.expect(t, bake.ok, bake.message)
	if bake.ok {
		mg_bake_test_near(t, bake.source.metallic_factor, 0.25, "metallic constant")
		mg_bake_test_near(t, bake.source.roughness_factor, 1, "roughness factor")
		testing.expect_value(
			t, bake.source.texture_sources[BMAT_SLOT_ROUGHNESS], "textures/rough.btex",
		)
		testing.expect_value(t, bake.source.texture_sources[BMAT_SLOT_METALLIC], "")
		testing.expect_value(t, bake.source.texture_sources[BMAT_SLOT_METALLIC_ROUGHNESS], "")
	}

	separate := Material_Graph_Source {
		name              = "Separate Maps",
		base_color_factor = {1, 1, 1, 1},
		emissive_strength = 1,
		metallic_factor   = 1,
		roughness_factor  = 1,
	}
	separate.texture_sources[BMAT_SLOT_METALLIC] = "textures/metal.btex"
	separate.texture_sources[BMAT_SLOT_ROUGHNESS] = "textures/rough.btex"
	separate_text := material_graph_build_text(separate, context.allocator)
	defer delete(separate_text, context.allocator)

	separate_bake := material_graph_bake_text(separate_text, "", context.allocator)
	defer material_graph_bake_destroy(&separate_bake, context.allocator)
	testing.expect(t, separate_bake.ok, separate_bake.message)
	if separate_bake.ok {
		testing.expect_value(
			t, separate_bake.source.texture_sources[BMAT_SLOT_METALLIC], "textures/metal.btex",
		)
		testing.expect_value(
			t, separate_bake.source.texture_sources[BMAT_SLOT_ROUGHNESS], "textures/rough.btex",
		)
		testing.expect_value(
			t, separate_bake.source.texture_sources[BMAT_SLOT_METALLIC_ROUGHNESS], "",
		)
	}
}

@(test)
bmat_parse_expands_pre_separate_metallic_roughness_records :: proc(t: ^testing.T) {
	table: Asset_String_Table
	asset_string_table_init(&table, nil, context.allocator)
	defer asset_string_table_destroy(&table)

	name_offset := asset_string_table_add(&table, "Legacy")
	tex_offset := asset_string_table_add(&table, "textures/legacy.btex")
	record: BMAT_Material_V3
	record.name_offset = name_offset
	record.texture_sources[BMAT_SLOT_BASE_COLOR] = tex_offset
	record.metallic_factor = 0.3
	record.roughness_factor = 0.7
	records := [1]BMAT_Material_V3{record}
	header := BMAT_Header_Info {
		material_count = 1,
	}
	sections := [3]Container_Section_Data {
		{id = BMAT_SECTION_STRINGS, data = table.bytes[:]},
		{id = BMAT_SECTION_HEADER, data = mem.ptr_to_bytes(&header)},
		{id = BMAT_SECTION_MATERIALS, data = mem.slice_to_bytes(records[:])},
	}
	data, encoded := container_encode(
		BMAT_MAGIC, BMAT_VERSION, BMAT_FLAG_LITTLE_ENDIAN, sections[:], context.allocator,
	)
	if !testing.expect(t, encoded, "legacy container encodes") do return
	defer delete(data, context.allocator)

	view, parsed := bmat_view_parse(data, context.allocator)
	defer bmat_view_destroy(&view)
	if !testing.expect(t, parsed, "legacy container parses") do return
	if !testing.expect_value(t, len(view.materials), 1) do return
	material := view.materials[0]
	testing.expect_value(t, bmat_texture_source(&view, &material, BMAT_SLOT_BASE_COLOR), "textures/legacy.btex")
	testing.expect_value(t, bmat_texture_source(&view, &material, BMAT_SLOT_METALLIC), "")
	testing.expect_value(t, bmat_texture_source(&view, &material, BMAT_SLOT_ROUGHNESS), "")
	mg_bake_test_near(t, material.metallic_factor, 0.3, "legacy metallic")
	mg_bake_test_near(t, material.roughness_factor, 0.7, "legacy roughness")
}

@(test)
material_graph_bake_rejects_unsupported_node_with_diagnostic :: proc(t: ^testing.T) {
	src := mg_bake_test_source()
	text := material_graph_build_text(src, context.allocator)
	defer delete(text, context.allocator)

	edited, changed := strings.replace_all(text, "Multiply Colour", "Mystery Node", context.allocator)
	defer if changed do delete(edited, context.allocator)
	bake := material_graph_bake_text(changed ? edited : text, "", context.allocator)
	defer material_graph_bake_destroy(&bake, context.allocator)
	testing.expect(t, !bake.ok, "an unsupported node fails the bake")
	testing.expect(t, strings.contains(bake.message, "Mystery Node"), "the diagnostic names the node")
}

@(test)
bmat_upsert_material_preserves_other_entries :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)
	path, join_err := filepath.join({dir, "bf_material_bake_upsert.bmat"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}
	_ = os.remove(path)

	first := BMAT_MATERIAL_INPUT_DEFAULT
	first.name = "First"
	first.base_color_factor = {0.1, 0.2, 0.3, 1}
	first.texture_sources[BMAT_SLOT_BASE_COLOR] = "textures/first.btex"
	testing.expect(t, bmat_file_upsert_material(path, first, context.allocator), "first material writes")

	second := BMAT_MATERIAL_INPUT_DEFAULT
	second.name = "Second"
	second.base_color_factor = {0.4, 0.5, 0.6, 1}
	second.double_sided = true
	testing.expect(t, bmat_file_upsert_material(path, second, context.allocator), "second material appends")

	updated := first
	updated.base_color_factor = {0.9, 0.8, 0.7, 0.6}
	updated.roughness_factor = 0.33
	testing.expect(t, bmat_file_upsert_material(path, updated, context.allocator), "first material replaces in place")

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		testing.expect(t, false, "the upserted container should be readable")
		return
	}
	defer delete(data, context.allocator)
	view, parsed := bmat_view_parse(data, context.allocator)
	if !parsed {
		testing.expect(t, false, "the upserted container should parse")
		return
	}
	defer bmat_view_destroy(&view)
	testing.expect_value(t, len(view.materials), 2)
	if len(view.materials) != 2 do return
	testing.expect_value(t, bmat_material_name(&view, &view.materials[0]), "First")
	testing.expect_value(t, bmat_material_name(&view, &view.materials[1]), "Second")
	mg_bake_test_near(t, view.materials[0].base_color_factor[0], 0.9, "first updated r")
	mg_bake_test_near(t, view.materials[0].roughness_factor, 0.33, "first updated roughness")
	testing.expect_value(t, bmat_texture_source(&view, &view.materials[0], BMAT_SLOT_BASE_COLOR), "textures/first.btex")
	mg_bake_test_near(t, view.materials[1].base_color_factor[0], 0.4, "second preserved r")
	testing.expect(t, view.materials[1].double_sided != 0, "second preserved double sided")
}
