// Engine/src/Tools/asset_converter/bsk_writer.odin
//
// Cooks the glTF skin into the shared `Cook_Skeleton`: the joint hierarchy,
// rest-pose local transforms and inverse bind matrices. `asset_cook` writes the
// `.bSK` file. See Shared/Asset_Formats/bsk.odin.

package asset_converter

import "core:mem"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"
import gltf "../../dependencies/gltf"

// skeleton_hash is a content hash of the hierarchy and rest pose. Clips store
// it so they stay bound to the same rig regardless of file names.
@(private)
skeleton_hash :: proc(joints: []Skeleton_Joint) -> u64 {
	h: u64 = 0xcbf29ce484222325
	for j in joints {
		h = (h ~ u64(j.parent)) * 0x100000001b3
		for v in j.local {
			h = (h ~ u64(transmute(u32)v)) * 0x100000001b3
		}
	}
	return h
}

// build_skeleton_input converts the document's first skin into the shared
// cooked skeleton, resolving each joint's nearest joint ancestor for `parent`.
// Non-joint ancestor nodes (for example a scaled/rotated Armature above the
// root joint) are appended as joints so the rest pose and clips keep their
// source hierarchy transform; glTF skin vertex indices stay unchanged.
@(private)
build_skeleton_input :: proc(doc: ^gltf.GLTF_Document) -> (input: Skeleton_Input, ok: bool) {
	if doc == nil || len(doc.skins) == 0 do return {}, false
	skin := &doc.skins[0]
	joint_count := len(skin.joints)
	if joint_count == 0 do return {}, false

	// glTF nodes have no parent pointer in the wrapper; invert the children.
	parent_of_node := make([]int, len(doc.nodes), context.allocator)
	defer delete(parent_of_node)
	for &p in parent_of_node do p = -1
	for node, node_index in doc.nodes {
		for child in node.children {
			if child >= 0 && child < len(doc.nodes) do parent_of_node[child] = node_index
		}
	}

	joint_of_node := make(map[int]u32, joint_count, context.allocator)
	defer delete(joint_of_node)
	for node_index, joint_index in skin.joints {
		if node_index >= 0 do joint_of_node[node_index] = u32(joint_index)
	}

	// Collect every non-joint ancestor of the skin joints. Skin joints keep
	// their original indices so vertex JOINTS_0 accessors remain valid; the
	// ancestor nodes are appended after them.
	extra_nodes := make([dynamic]int, 0, 8, context.allocator)
	defer delete(extra_nodes)
	seen_extra := make(map[int]bool, context.allocator)
	defer delete(seen_extra)
	for node_index in skin.joints {
		if node_index < 0 || node_index >= len(doc.nodes) do continue
		ancestor := parent_of_node[node_index]
		for ancestor >= 0 && ancestor < len(doc.nodes) {
			if _, is_joint := joint_of_node[ancestor]; is_joint do break
			if !seen_extra[ancestor] {
				seen_extra[ancestor] = true
				append(&extra_nodes, ancestor)
			}
			ancestor = parent_of_node[ancestor]
		}
	}

	total_joints := joint_count + len(extra_nodes)
	node_joint := make(map[int]u32, total_joints, context.allocator)
	defer delete(node_joint)
	for node_index, joint_index in skin.joints {
		if node_index >= 0 do node_joint[node_index] = u32(joint_index)
	}
	for node_index, extra_index in extra_nodes {
		node_joint[node_index] = u32(joint_count + extra_index)
	}

	binds, _ := read_inverse_bind(doc, skin.inverse_bind_matrices, joint_count)
	defer delete(binds)

	joints := make([]Skeleton_Joint, total_joints, context.allocator)
	for &joint in joints {
		joint.parent = formats.BSK_JOINT_ROOT
		joint.local = mth.MAT4_IDENTITY
		joint.inverse_bind = mth.MAT4_IDENTITY
	}

	fill_joint :: proc(
		joints: []Skeleton_Joint,
		doc: ^gltf.GLTF_Document,
		node_index, joint_index: int,
		parent_of_node: []int,
		node_joint: map[int]u32,
	) {
		joint := &joints[joint_index]
		joint.node_index = u32(max(node_index, 0))
		joint.name = node_index >= 0 && node_index < len(doc.nodes) ? doc.nodes[node_index].name : ""
		local := node_local_matrix(&doc.nodes[node_index])
		parent := formats.BSK_JOINT_ROOT
		cur := parent_of_node[node_index]
		for cur >= 0 && cur < len(doc.nodes) {
			if parent_joint, has := node_joint[cur]; has {
				parent = parent_joint
				break
			}
			local = mth.mat4_mul(node_local_matrix(&doc.nodes[cur]), local)
			cur = parent_of_node[cur]
		}
		joint.parent = parent
		joint.local = local
	}

	for node_index, joint_index in skin.joints {
		if node_index >= 0 && node_index < len(doc.nodes) {
			fill_joint(joints, doc, node_index, joint_index, parent_of_node, node_joint)
		} else {
			joints[joint_index].node_index = 0
		}
		joints[joint_index].inverse_bind = binds[joint_index]
	}
	for node_index, extra_index in extra_nodes {
		fill_joint(joints, doc, node_index, joint_count + extra_index, parent_of_node, node_joint)
	}

	return Skeleton_Input{name = skin.name, id = skeleton_hash(joints), joints = joints}, true
}

// read_inverse_bind copies the skin's MAT4 FLOAT accessor. Missing or short
// accessors fall back to identity, matching the glTF default.
@(private)
read_inverse_bind :: proc(
	doc: ^gltf.GLTF_Document,
	accessor_index: int,
	joint_count: int,
) -> ([]mth.Mat4, bool) {
	out := make([]mth.Mat4, joint_count, context.allocator)
	for &m in out do m = mth.MAT4_IDENTITY
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return out, true

	count := min(doc.accessors[accessor_index].count, joint_count)
	bytes := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(bytes) < count * 16 * size_of(f32) do return out, true
	for i in 0 ..< count {
		copy(mem.slice_to_bytes(out[i][:]), bytes[i * 64:][:64])
	}
	return out, true
}
