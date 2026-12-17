// Engine/src/Tools/asset_converter/tests_armature.odin
//
// The armature branch is the one place a `.barm` can reject or rename a rig, so
// pin both the validation failure and the rename success.
package asset_converter

import "core:os"
import "core:path/filepath"
import "core:testing"

import "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"
import cook "../asset_cook"

@(test)
test_parse_cli_accepts_reimport_flags :: proc(t: ^testing.T) {
	args, ok := parse_cli_args([]string {
		"scene.gltf", "out.bmesh",
		"--project", "project.toml",
		"--merge-by-material",
		"--no-cell-split",
		"--lod-count", "3",
		"--lod-simplification", "0.5",
		"--generate-tangents", "off",
		"--armature", "rig.barm",
	})
	testing.expect(t, ok, "all reimport flags should parse")
	if !ok do return
	testing.expect_value(t, args.source, "scene.gltf")
	testing.expect_value(t, args.output, "out.bmesh")
	testing.expect(t, args.merge && args.merge_by_material, "merge-by-material implies merge")
	testing.expect(t, !args.split_cells, "no-cell-split clears the default")
	testing.expect_value(t, args.lod_count, u32(3))
	testing.expect(t, abs(args.lod_simplification - 0.5) < 1e-5)
	testing.expect_value(t, args.generate_tangents, i8(0))
	testing.expect_value(t, args.armature, "rig.barm")

	_, bad_ok := parse_cli_args([]string {"scene.gltf", "out.bmesh", "--generate-tangents", "maybe"})
	testing.expect(t, !bad_ok, "an invalid tangent value is rejected")
}

@(test)
test_parse_cli_accepts_create_armature_flags :: proc(t: ^testing.T) {
	args, ok := parse_cli_args([]string {
		"scene.gltf", "out.bmesh",
		"--create-armature", "Hero",
		"--armature-strip-prefix", "mixamorig1:",
		"--armature-strip-suffix", "_bind",
	})
	testing.expect(t, ok, "create-armature flags should parse")
	if !ok do return
	testing.expect_value(t, args.create_armature, "Hero")
	testing.expect_value(t, args.armature_prefix, "mixamorig1:")
	testing.expect_value(t, args.armature_suffix, "_bind")

	_, both_ok := parse_cli_args([]string {
		"scene.gltf", "out.bmesh", "--armature", "rig.barm", "--create-armature", "Hero",
	})
	testing.expect(t, !both_ok, "assigning and creating an armature are mutually exclusive")
}

@(test)
test_create_armature_strips_prefix_and_suffix :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	path, join_err := filepath.join({dir, "bf_asset_converter_create.barm"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}

	joints := make([]Skeleton_Joint, 3, context.allocator)
	defer delete(joints)
	joints[0] = Skeleton_Joint{name = "mixamorig1:Hips_bind"}
	joints[1] = Skeleton_Joint{name = "mixamorig1:Spine_bind"}
	joints[2] = Skeleton_Joint{name = "Root"}
	skel := Skeleton_Input{name = "Source", id = 77, joints = joints}

	res := create_armature_from_skeleton(&skel, path, "Hero", "mixamorig1:", "_bind")
	testing.expect(t, res.ok, "armature creation should succeed")
	if !res.ok do return
	defer {
		for name in res.owned do delete(name, context.allocator)
		delete(res.owned)
	}
	testing.expect_value(t, joints[0].name, "Hips")
	testing.expect_value(t, joints[0].alias_name, "mixamorig1:Hips_bind")
	testing.expect_value(t, joints[1].name, "Spine")
	testing.expect_value(t, joints[1].alias_name, "mixamorig1:Spine_bind")
	testing.expect_value(t, joints[2].name, "Root")
	testing.expect_value(t, joints[2].alias_name, "")
	testing.expect_value(t, skel.name, "Hero")

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return
	defer delete(data, context.allocator)
	view, parsed := Asset_Formats.barm_view_parse(data)
	testing.expect(t, parsed, "the created armature should parse")
	if !parsed do return
	defer Asset_Formats.barm_view_destroy(&view)
	testing.expect_value(t, Asset_Formats.barm_name(&view), "Hero")
	testing.expect_value(t, Asset_Formats.barm_skeleton_id(&view), u64(77))
	testing.expect_value(t, view.header.joint_count, u32(3))
	testing.expect_value(t, len(view.renames), 2)
	target, found := Asset_Formats.barm_rename_lookup(&view, "mixamorig1:Hips_bind")
	testing.expect(t, found)
	testing.expect_value(t, target, "Hips")
}

@(test)
test_apply_armature_renames_matching_skeleton :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	path, join_err := filepath.join({dir, "bf_asset_converter_apply.barm"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}

	written := Asset_Formats.barm_write_file(path, Asset_Formats.Barm_Data {
		name        = "HeroRig",
		skeleton_id = 42,
		joint_count = 2,
		renames     = []Asset_Formats.Barm_Rename_Spec {
			{source = "mixamorig1:Hips", target = "Hips"},
		},
	})
	testing.expect(t, written, "armature write should succeed")
	if !written do return

	joints := make([]Skeleton_Joint, 2, context.allocator)
	defer delete(joints)
	joints[0] = Skeleton_Joint{name = "mixamorig1:Hips"}
	joints[1] = Skeleton_Joint{name = "Root"}
	skel := Skeleton_Input {
		name   = "Armature",
		id     = 42,
		joints = joints,
	}

	res := apply_armature_to_skeleton(&skel, path)
	testing.expect(t, res.ok, "a matching skeleton id should apply")
	if !res.ok {
		if len(res.message) > 0 do delete(res.message, context.allocator)
		return
	}
	defer {
		for name in res.owned do delete(name, context.allocator)
		delete(res.owned)
	}
	testing.expect_value(t, joints[0].name, "Hips")
	testing.expect_value(t, joints[0].alias_name, "mixamorig1:Hips")
	testing.expect_value(t, joints[1].name, "Root")
	testing.expect_value(t, joints[1].alias_name, "")
	testing.expect_value(t, skel.name, "HeroRig")
}

@(test)
test_cook_writes_joint_aliases :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	path, join_err := filepath.join({dir, "bf_asset_converter_alias.bSK"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}

	joints := []cook.Cook_Skeleton_Joint {
		{
			parent       = Asset_Formats.BSK_JOINT_ROOT,
			local        = mth.MAT4_IDENTITY,
			inverse_bind = mth.MAT4_IDENTITY,
			name         = "Hips",
			alias_name   = "mixamorig1:Hips",
		},
	}
	res := cook.cook_write_bsk(path, cook.Cook_Skeleton{name = "Hero", id = 7, joints = joints})
	testing.expect(t, res.ok, "skeleton with an alias should write")
	if !res.ok do return

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return
	defer delete(data, context.allocator)
	view, parsed := Asset_Formats.bsk_view_parse(data)
	testing.expect(t, parsed, "the cooked skeleton should parse")
	if !parsed do return
	defer Asset_Formats.bsk_view_destroy(&view)
	testing.expect_value(t, Asset_Formats.bsk_joint_name(&view, 0), "Hips")
	testing.expect_value(t, Asset_Formats.bsk_joint_alias(&view, 0), "mixamorig1:Hips")
}

@(test)
test_apply_armature_rejects_mismatched_skeleton :: proc(t: ^testing.T) {
	dir, dir_err := os.temp_directory(context.allocator)
	if dir_err != nil do return
	defer delete(dir, context.allocator)

	path, join_err := filepath.join({dir, "bf_asset_converter_mismatch.barm"}, context.allocator)
	if join_err != nil do return
	defer {
		delete(path, context.allocator)
		_ = os.remove(path)
	}

	written := Asset_Formats.barm_write_file(path, Asset_Formats.Barm_Data {
		name        = "OtherRig",
		skeleton_id = 99,
		joint_count = 1,
	})
	testing.expect(t, written)
	if !written do return

	joints := make([]Skeleton_Joint, 1, context.allocator)
	defer delete(joints)
	skel := Skeleton_Input{name = "Armature", id = 42, joints = joints}

	res := apply_armature_to_skeleton(&skel, path)
	testing.expect(t, !res.ok, "a mismatched skeleton id is rejected")
}
