package BF_Editor_Anim

import "core:strings"
import "core:testing"

import BG "../../Modules/BF_Graph"

@(test)
test_editor_clip_stable_id_is_deterministic :: proc(t: ^testing.T) {
	first := anim_clip_stable_id(1234, "Idle")
	second := anim_clip_stable_id(1234, "Idle")
	other_clip := anim_clip_stable_id(1234, "Run")
	other_skeleton := anim_clip_stable_id(4321, "Idle")
	testing.expect(t, first != 0, "stable clip id is nonzero")
	testing.expect_value(t, first, second)
	testing.expect(t, first != other_clip, "clip name changes the id")
	testing.expect(t, first != other_skeleton, "skeleton id changes the id")
}

@(test)
test_editor_resolver_lookup_is_case_insensitive :: proc(t: ^testing.T) {
	old_allocator := EXT.allocator
	old_root := EXT.asset_root
	old_db := EXT.asset_db
	defer {
		EXT.allocator = old_allocator
		EXT.asset_root = old_root
		EXT.asset_db = old_db
	}
	EXT.allocator = context.allocator
	EXT.asset_root = ""
	EXT.asset_db = nil

	res: ANIM_EDITOR_RIG_RESOLVER
	defer anim_resolver_destroy(&res)
	append(&res.bones, strings.clone("Head", context.allocator))
	append(&res.clips, ANIM_CLIP_REF{
		name = strings.clone("Idle", context.allocator),
		id   = 77,
	})

	id, found := anim_editor_resolve_clip(&res, "idle")
	testing.expect(t, found, "clip resolves case-insensitively")
	testing.expect_value(t, id, u64(77))
	_, found = anim_editor_resolve_clip(&res, "Missing")
	testing.expect(t, !found, "unknown clip is rejected")
	_, found = anim_editor_resolve_clip(&res, "")
	testing.expect(t, !found, "empty clip name is rejected")
	_, found = anim_editor_resolve_clip(nil, "Idle")
	testing.expect(t, !found, "nil resolver is rejected")

	testing.expect(t, anim_editor_resolve_bone(&res, "head"), "bone resolves case-insensitively")
	testing.expect(t, !anim_editor_resolve_bone(&res, "Missing"), "unknown bone is rejected")
	testing.expect(t, !anim_editor_resolve_bone(&res, ""), "empty bone name is rejected")
	testing.expect(t, !anim_editor_resolve_bone(nil, "Head"), "nil resolver is rejected")

	// Preparing assets without an asset root is a no-op; destroying twice is safe.
	anim_resolver_prepare_assets(&res, nil)
	anim_resolver_destroy(&res)
	anim_resolver_destroy(&res)
}

@(test)
test_editor_graph_metadata_round_trip :: proc(t: ^testing.T) {
	graph: BG.Graph
	defer BG.Graph_Free(&graph)
	BG.Graph_Set_Metadata(&graph, "skeleton", "skeletons/Ch36_nonPBR.bSK")
	value, found := BG.Graph_Get_Metadata(&graph, "skeleton")
	testing.expect(t, found, "skeleton metadata is stored")
	testing.expect_value(t, value, "skeletons/Ch36_nonPBR.bSK")
	_, found = BG.Graph_Get_Metadata(&graph, "missing")
	testing.expect(t, !found, "unknown metadata key is absent")
}
