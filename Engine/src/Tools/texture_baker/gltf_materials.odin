// Engine/src/Tools/texture_baker/gltf_materials.odin
//
// Builds the .bmat material list from the scene's glTF material block.
//
// The PNG-suffix grouping alone cannot express what the source asset actually
// says: double-sidedness, alpha modes, metallic/roughness/emissive factors,
// emissive strength, and materials that carry no textures at all. Every one
// of those lives in the glTF `materials` array, so the baker reads it and
// names the resulting groups after the glTF materials. The asset converter
// resolves the same names (texture stem -> material name), so the runtime
// lookup stays consistent.

package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import gltf "../../dependencies/gltf"

// find_scene_file returns the first .gltf (preferred) or .glb in `dir`.
find_scene_file :: proc(dir: string) -> (string, bool) {
	entries, err := os.read_directory_by_path(dir, -1, context.allocator)
	if err != nil do return "", false
	defer {
		for e in entries do os.file_info_delete(e, context.allocator)
		delete(entries, context.allocator)
	}

	glb := ""
	for e in entries {
		if e.type != .Regular do continue
		switch strings.to_lower(filepath.ext(e.name)) {
		case ".gltf":
			if path, join_err := filepath.join({dir, e.name}, context.allocator); join_err == nil {
				return path, true
			}
		case ".glb":
			if len(glb) == 0 {
				glb, _ = filepath.join({dir, e.name}, context.allocator)
			}
		}
	}
	if len(glb) > 0 do return glb, true
	return "", false
}

// texture_stem maps a glTF texture index to the backing PNG file stem.
@(private)
texture_stem :: proc(doc: ^gltf.GLTF_Document, texture_index: int) -> string {
	if texture_index < 0 || texture_index >= len(doc.textures) do return ""
	tex := &doc.textures[texture_index]
	if tex.source < 0 || tex.source >= len(doc.images) do return ""
	uri := doc.images[tex.source].uri
	if len(uri) == 0 do return ""

	base := filepath.base(uri)
	ext := filepath.ext(base)
	return len(ext) > 0 ? base[:len(base) - len(ext)] : base
}

// texture_btex_name maps a glTF texture index to the cooked .btex name the
// texture baker writes for the backing PNG image.
@(private)
texture_btex_name :: proc(doc: ^gltf.GLTF_Document, texture_index: int) -> string {
	stem := texture_stem(doc, texture_index)
	if len(stem) == 0 do return ""
	return fmt.tprintf("textures/%s.btex", stem)
}

// strip_slot_suffix removes a known slot suffix from a texture stem.
@(private)
strip_slot_suffix :: proc(stem: string) -> string {
	lower := strings.to_lower(stem)
	for slot in Texture_Slot {
		suffix := SLOT_FILE_SUFFIX[slot]
		if strings.has_suffix(lower, strings.to_lower(suffix)) {
			return stem[:len(stem) - len(suffix)]
		}
	}
	return stem
}

// groups_from_gltf parses `scene_path` and returns one Material_Group per
// glTF material plus the intended Texture_Slot for every referenced PNG stem.
// Returns ok=false when the file cannot be parsed, letting the caller fall
// back to PNG-suffix grouping.
groups_from_gltf :: proc(
	scene_path: string,
) -> (groups: []Material_Group, slots: map[string]int, ok: bool) {
	doc: gltf.GLTF_Document
	res := gltf.gltf_parse_file(scene_path, &doc, context.allocator)
	if res.error != .None || len(doc.materials) == 0 {
		if res.error != .None {
			fmt.eprintf("texture_baker: %s: %v\n", scene_path, res.message)
		}
		gltf.gltf_document_destroy(&doc)
		return nil, nil, false
	}
	defer gltf.gltf_document_destroy(&doc)

	out := make([dynamic]Material_Group, 0, len(doc.materials), context.allocator)
	slots = make(map[string]int, context.allocator)
	for &mat, material_index in doc.materials {
		name := mat.name
		if len(name) == 0 {
			name = strip_slot_suffix(
				strings.trim_suffix(filepath.base(
					texture_btex_name(&doc, mat.pbr.base_color_texture),
				), ".btex"),
			)
		}
		if len(name) == 0 do name = fmt.tprintf("material_%d", material_index)

		group := material_group_default(strings.clone(name, context.allocator))
		group.texture_paths[int(Texture_Slot.Base_Color)] =
			texture_btex_name(&doc, mat.pbr.base_color_texture)
		group.texture_paths[int(Texture_Slot.Normal)] =
			texture_btex_name(&doc, mat.normal_texture)
		group.texture_paths[int(Texture_Slot.Metallic_Roughness)] =
			texture_btex_name(&doc, mat.pbr.metallic_roughness_texture)
		group.texture_paths[int(Texture_Slot.Emissive)] =
			texture_btex_name(&doc, mat.emissive_texture)
		group.texture_paths[int(Texture_Slot.Occlusion)] =
			texture_btex_name(&doc, mat.occlusion_texture)

		group.base_color_factor  = mat.pbr.base_color_factor
		group.emissive_factor    = mat.emissive_factor
		group.emissive_strength  = mat.emissive_strength
		group.metallic_factor    = mat.pbr.metallic_factor
		group.roughness_factor   = mat.pbr.roughness_factor
		// Only authored occlusion maps feed the shader's AO term. A glTF
		// metallic-roughness texture keeps an unused (often zero) red channel;
		// treating that as occlusion blacked out all HDR ambient lighting.
		group.occlusion_strength = len(group.texture_paths[int(Texture_Slot.Occlusion)]) > 0 ? 1.0 : 0.0
		group.double_sided       = mat.double_sided
		group.alpha_mode         = mat.alpha_mode
		// Alpha-tested (MASK) materials opt in to per-sample coverage AA; the
		// stored per-material flag lets a specific material override it.
		group.alpha_to_coverage  = mat.alpha_mode == 1

		// The glTF block is authoritative for a texture's semantic slot. The
		// filename-suffix convention cannot express numbered variants
		// (`Foo_normal1`) or packed maps (`Foo_occlusionRoughnessMetallic`).
		// An image referenced by several slots keeps the first classification
		// (metallicRoughness before occlusion), which matches how the runtime
		// samples the shared map.
		refs := [?]struct {
			index: int,
			slot:  Texture_Slot,
		}{
			{mat.pbr.base_color_texture, .Base_Color},
			{mat.normal_texture, .Normal},
			{mat.pbr.metallic_roughness_texture, .Metallic_Roughness},
			{mat.emissive_texture, .Emissive},
			{mat.occlusion_texture, .Occlusion},
		}
		for ref in refs {
			stem := texture_stem(&doc, ref.index)
			if len(stem) == 0 do continue
			if stem in slots do continue
			slots[strings.clone(stem, context.allocator)] = int(ref.slot)
		}

		append(&out, group)
	}

	fmt.printfln(
		"[ok] %d material(s), %d texture slot(s) read from %s",
		len(out), len(slots), filepath.base(scene_path),
	)
	return out[:], slots, true
}
