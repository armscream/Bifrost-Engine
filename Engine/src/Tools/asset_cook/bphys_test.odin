// Engine/src/Tools/asset_cook/bphys_test.odin
package asset_cook

import "core:os"
import "core:path/filepath"
import "core:testing"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"

@(private = "file")
bphys_test_skeleton :: proc() -> Cook_Skeleton {
	identity: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	joints := make([][4]Cook_Skeleton_Joint, 1, context.allocator)
	joints[0] = [4]Cook_Skeleton_Joint {
		{
			node_index = 0,
			parent     = formats.BSK_JOINT_ROOT,
			local      = mth.mat4_from_trs({0, 0, 0}, identity, {1, 1, 1}),
			name       = "root",
		},
		{
			node_index = 1,
			parent     = 0,
			local      = mth.mat4_from_trs({0, 1, 0}, identity, {1, 1, 1}),
			name       = "spine",
		},
		{
			node_index = 2,
			parent     = 1,
			local      = mth.mat4_from_trs({0.5, 0.5, 0}, identity, {1, 1, 1}),
			name       = "hand_r",
		},
		{
			node_index = 3,
			parent     = 1,
			local      = mth.mat4_from_trs({-0.5, 0.5, 0}, identity, {1, 1, 1}),
			name       = "hand_l",
		},
	}
	return Cook_Skeleton {
		name          = "Hero",
		id            = 0xCAFEBABE,
		joints        = joints[0][:],
		import_source = "hero.gltf",
	}
}

@(private = "file")
bphys_test_skeleton_destroy :: proc(skeleton: ^Cook_Skeleton) {
	if skeleton == nil || skeleton.joints == nil do return
	free(raw_data(skeleton.joints), context.allocator)
	skeleton.joints = nil
}

@(test)
bphys_generate_from_skeleton_and_round_trip :: proc(t: ^testing.T) {
	skeleton := bphys_test_skeleton()
	defer bphys_test_skeleton_destroy(&skeleton)
	asset, ok := cook_generate_bphys_from_skeleton(&skeleton)
	testing.expect(t, ok, "generation succeeds")
	if !ok do return
	defer cook_physics_asset_destroy(&asset)

	testing.expect_value(t, asset.skeleton_hash, u64(0xCAFEBABE))
	testing.expect_value(t, len(asset.bodies), 4)
	testing.expect_value(t, len(asset.constraints), 3)
	testing.expect(t, len(asset.shapes) > 4, "leaf bones add query-only hitboxes")

	// Leaves and any named bones are marked query-only hitboxes; the root and
	// spine keep only simulation capsules.
	for body, i in asset.bodies {
		shapes := asset.shapes[body.shape_offset:body.shape_offset + body.shape_count]
		has_hitbox := false
		has_sim := false
		for s in shapes {
			if (s.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0 do has_hitbox = true
			if (s.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) == 0 && s.type == formats.BPHYS_SHAPE_CAPSULE do has_sim = true
		}
		testing.expect(t, has_sim, "every body fits a capsule")
		if i >= 2 do testing.expect(t, has_hitbox, "leaf bones get a hitbox")
		if i < 2 do testing.expect(t, !has_hitbox, "non-leaf bones have no hitbox")
		testing.expect_value(t, body.bone_index, u32(i))
		testing.expect(t, body.mass > 0, "body has mass")
	}

	// Capsules fit between the joint and its parent.
	root_shapes := asset.shapes[asset.bodies[0].shape_offset:]
	if len(root_shapes) > 0 {
		testing.expect(t, root_shapes[0].params[1] >= root_shapes[0].params[0], "half height covers radius")
	}

	dir, dir_err := os.temp_directory(context.allocator)
	testing.expect(t, dir_err == nil)
	if dir_err != nil do return
	defer delete(dir)
	path, join_err := filepath.join({dir, "bf_bphys_roundtrip.bphys"}, context.allocator)
	testing.expect(t, join_err == nil)
	if join_err != nil do return
	defer delete(path)
	defer os.remove(path)

	write := cook_write_bphys(path, &asset)
	testing.expect(t, write.ok, write.message)

	data, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	if read_err != nil do return
	defer delete(data)

	view, parsed := formats.bphys_view_parse(data, context.allocator)
	testing.expect(t, parsed, "written bphys parses")
	if !parsed do return
	defer formats.bphys_view_destroy(&view)

	testing.expect_value(t, len(view.bodies), 4)
	testing.expect_value(t, len(view.constraints), 3)
	testing.expect_value(t, view.header.skeleton_hash, u64(0xCAFEBABE))
	testing.expect_value(t, formats.bphys_body_name(&view, 0), "root")
	testing.expect_value(t, formats.bphys_body_name(&view, 2), "hand_r")
	testing.expect_value(t, formats.bphys_import_source(&view), "hero.gltf")
	testing.expect(t, formats.bphys_has_hitboxes(&view))
	testing.expect(t, formats.bphys_skeleton_matches(&view, 0xCAFEBABE))
	testing.expect(t, !formats.bphys_skeleton_matches(&view, 1234))

	c := view.constraints[0]
	testing.expect_value(t, c.body_a, u32(0))
	testing.expect_value(t, c.body_b, u32(1))
	testing.expect(t, c.enable_limit != 0, "generated constraints carry limits")
	testing.expect(t, c.upper_limit > c.lower_limit)
}

@(test)
bphys_generate_hitbox_names :: proc(t: ^testing.T) {
	skeleton := bphys_test_skeleton()
	defer bphys_test_skeleton_destroy(&skeleton)
	opts := cook_physics_generate_default_options()
	opts.hitbox_names = []string{"SPINE"}
	asset, ok := cook_generate_bphys_from_skeleton(&skeleton, opts)
	testing.expect(t, ok)
	if !ok do return
	defer cook_physics_asset_destroy(&asset)

	spine := asset.bodies[1]
	spine_shapes := asset.shapes[spine.shape_offset:spine.shape_offset + spine.shape_count]
	testing.expect_value(t, len(spine_shapes), 2)
	hitbox_count := 0
	for s in spine_shapes {
		if (s.flags & formats.BPHYS_SHAPE_FLAG_QUERY_ONLY) != 0 do hitbox_count += 1
	}
	testing.expect_value(t, hitbox_count, 1)
}
