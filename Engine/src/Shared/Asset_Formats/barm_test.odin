// Engine/src/Shared/Asset_Formats/barm_test.odin
//
// The armature file is written by the editor and read by the converter, so the
// rename table and prefix trimming are pinned with a round trip.
package asset_formats

import "core:os"
import "core:path/filepath"
import "core:testing"

@(test)
barm_round_trips_name_id_and_renames :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	path, join_err := filepath.join({dir, "bf_barm_roundtrip.barm"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}

	renames := []Barm_Rename_Spec {
		{source = "mixamorig1:Spine", target = "Spine"},
		{source = "mixamorig1:LeftArm", target = "LeftArm"},
	}
	ok := barm_write_file(path, Barm_Data {
		name        = "Ch36",
		skeleton_id = 0x1122334455667788,
		joint_count = 12,
		renames     = renames,
	})
	testing.expect(t, ok, "write should succeed")
	if !ok do return

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		testing.expect(t, false, "the written armature should be readable")
		return
	}
	defer delete(data, context.allocator)

	view, parsed := barm_view_parse(data)
	testing.expect(t, parsed, "the written armature should parse")
	if !parsed do return
	defer barm_view_destroy(&view)

	testing.expect_value(t, barm_name(&view), "Ch36")
	testing.expect_value(t, barm_skeleton_id(&view), u64(0x1122334455667788))
	testing.expect_value(t, view.header.joint_count, u32(12))
	testing.expect_value(t, len(view.renames), 2)
	testing.expect_value(t, barm_rename_source(&view, 0), "mixamorig1:Spine")
	testing.expect_value(t, barm_rename_target(&view, 0), "Spine")

	target, found := barm_rename_lookup(&view, "mixamorig1:LeftArm")
	testing.expect(t, found, "a known source name resolves")
	testing.expect_value(t, target, "LeftArm")
	_, missing := barm_rename_lookup(&view, "Root")
	testing.expect(t, !missing, "an unknown name has no rename")
}

@(test)
barm_write_rejects_duplicate_targets :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	path, join_err := filepath.join({dir, "bf_barm_duplicate.barm"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}

	ok := barm_write_file(path, Barm_Data {
		name        = "Rig",
		skeleton_id = 1,
		joint_count = 2,
		renames     = []Barm_Rename_Spec {
			{source = "a", target = "Same"},
			{source = "b", target = "Same"},
		},
	})
	testing.expect(t, !ok, "duplicate target bone names are refused")
	testing.expect(t, !os.exists(path), "a refused write leaves no file behind")
}

@(test)
barm_strip_prefix_trims_only_matching_names :: proc(t: ^testing.T) {
	testing.expect_value(t, barm_strip_prefix_name("mixamorig1:Hips", "mixamorig1:"), "Hips")
	testing.expect_value(t, barm_strip_prefix_name("Hips", "mixamorig1:"), "Hips")
	testing.expect_value(t, barm_strip_prefix_name("mixamorig1:", "mixamorig1:"), "mixamorig1:")
	testing.expect_value(t, barm_strip_prefix_name("mixamorig1:Hips", ""), "mixamorig1:Hips")
}

@(test)
barm_strip_suffix_and_affixes_trim_matching_names :: proc(t: ^testing.T) {
	testing.expect_value(t, barm_strip_suffix_name("Hips_bind", "_bind"), "Hips")
	testing.expect_value(t, barm_strip_suffix_name("Hips", "_bind"), "Hips")
	testing.expect_value(t, barm_strip_suffix_name("_bind", "_bind"), "_bind")
	testing.expect_value(t, barm_strip_suffix_name("Hips_bind", ""), "Hips_bind")
	testing.expect_value(t, barm_strip_affixes_name("mixamorig1:Hips_bind", "mixamorig1:", "_bind"), "Hips")
	testing.expect_value(t, barm_strip_affixes_name("Hips", "mixamorig1:", "_bind"), "Hips")
}
