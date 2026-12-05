// Engine/src/Tools/asset_converter/bsk_writer.odin
//
// Writes the `.bSK` skeleton cooked from a glTF skin: the joint hierarchy,
// rest-pose local transforms and inverse bind matrices, stored separately from
// the skinned mesh (`.bSKM`). See Shared/Asset_Formats/bsk.odin.

package asset_converter

import "core:fmt"
import "core:mem"
import "core:os"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"
import gltf "../../dependencies/gltf"

@(private)
Skeleton_Joint :: struct {
	node_index:   u32,
	parent:       u32,
	local:        mth.Mat4,
	inverse_bind: mth.Mat4,
}

@(private)
Skeleton_Input :: struct {
	name:   string,
	id:     u64,
	joints: []Skeleton_Joint, // owned by build_skeleton_input's caller
}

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

// write_bsk emits one `.bSK` file. The caller owns `input.joints`.
@(private)
write_bsk :: proc(output_path: string, input: Skeleton_Input) -> Write_Result {
	if len(input.joints) == 0 do return {false, "skeleton has no joints"}

	string_bytes: [dynamic]u8
	defer delete(string_bytes)
	append(&string_bytes, 0) // offset 0 is the empty string
	name_offset: u32 = 0
	if len(input.name) > 0 {
		name_offset = u32(len(string_bytes))
		append(&string_bytes, input.name)
		append(&string_bytes, 0)
	}

	joints := make([]formats.BSK_Joint, len(input.joints), context.allocator)
	defer delete(joints)
	locals := make([]formats.BSK_Transform, len(input.joints), context.allocator)
	defer delete(locals)
	binds := make([]formats.BSK_Mat4, len(input.joints), context.allocator)
	defer delete(binds)
	for j, i in input.joints {
		pos, rot, scale := mth.mat4_decompose_trs(j.local)
		joints[i] = formats.BSK_Joint{node_index = j.node_index, parent = j.parent}
		locals[i] = formats.BSK_Transform {
			position = {pos.x, pos.y, pos.z},
			rotation = {rot.x, rot.y, rot.z, rot.w},
			scale    = {scale.x, scale.y, scale.z},
		}
		binds[i] = formats.BSK_Mat4{m = j.inverse_bind}
	}

	header := formats.BSK_Header {
		skeleton_id = input.id,
		name_offset = name_offset,
		joint_count = u32(len(input.joints)),
		flags       = formats.BSK_FLAG_LITTLE_ENDIAN,
	}

	section_headers := [5]formats.BSK_Section_Header {
		{id = formats.BSK_SECTION_STRINGS,      length = u32(len(string_bytes))},
		{id = formats.BSK_SECTION_HEADER,       length = u32(size_of(formats.BSK_Header))},
		{id = formats.BSK_SECTION_JOINTS,       length = u32(len(joints) * size_of(formats.BSK_Joint))},
		{id = formats.BSK_SECTION_LOCAL,        length = u32(len(locals) * size_of(formats.BSK_Transform))},
		{id = formats.BSK_SECTION_INVERSE_BIND, length = u32(len(binds) * size_of(formats.BSK_Mat4))},
	}

	file_header := formats.BSK_File_Header {
		magic         = formats.BSK_MAGIC,
		version       = formats.BSK_VERSION,
		flags         = formats.BSK_FLAG_LITTLE_ENDIAN,
		section_count = u16(len(section_headers)),
	}

	out, open_err := os.open(output_path, {.Write, .Create, .Trunc})
	if open_err != nil do return {false, fmt.tprintf("open(%q): %v", output_path, open_err)}
	defer os.close(out)

	if err := write_struct(out, &file_header); err != nil do return {false, fmt.tprintf("write header: %v", err)}
	for &sh in section_headers {
		if err := write_struct(out, &sh); err != nil do return {false, fmt.tprintf("write section table: %v", err)}
	}
	if err := write_bytes(out, string_bytes[:]); err != nil do return {false, fmt.tprintf("write STRINGS: %v", err)}
	if err := write_struct(out, &header); err != nil do return {false, fmt.tprintf("write HEADER: %v", err)}
	if err := write_struct_array(out, joints); err != nil do return {false, fmt.tprintf("write JOINTS: %v", err)}
	if err := write_struct_array(out, locals); err != nil do return {false, fmt.tprintf("write LOCAL: %v", err)}
	if err := write_struct_array(out, binds); err != nil do return {false, fmt.tprintf("write INVERSE_BIND: %v", err)}

	return {true, "ok"}
}

// build_skeleton_input converts the document's first skin into the writer's
// joint list, resolving each joint's nearest joint ancestor for `parent`.
@(private)
build_skeleton_input :: proc(doc: ^gltf.GLTF_Document) -> (input: Skeleton_Input, ok: bool) {
	if doc == nil || len(doc.skins) == 0 do return {}, false
	skin := &doc.skins[0]
	joint_count := len(skin.joints)
	if joint_count == 0 do return {}, false

	joint_of_node := make(map[int]u32, joint_count, context.allocator)
	defer delete(joint_of_node)
	for node_index, joint_index in skin.joints {
		if node_index >= 0 do joint_of_node[node_index] = u32(joint_index)
	}

	// glTF nodes have no parent pointer in the wrapper; invert the children.
	parent_of_node := make([]int, len(doc.nodes), context.allocator)
	defer delete(parent_of_node)
	for &p in parent_of_node do p = -1
	for node, node_index in doc.nodes {
		for child in node.children {
			if child >= 0 && child < len(doc.nodes) do parent_of_node[child] = node_index
		}
	}

	binds, _ := read_inverse_bind(doc, skin.inverse_bind_matrices, joint_count)
	defer delete(binds)

	joints := make([]Skeleton_Joint, joint_count, context.allocator)
	for node_index, joint_index in skin.joints {
		parent := formats.BSK_JOINT_ROOT
		local := mth.MAT4_IDENTITY
		if node_index >= 0 && node_index < len(doc.nodes) {
			local = node_local_matrix(&doc.nodes[node_index])
			ancestor := parent_of_node[node_index]
			for ancestor >= 0 {
				if joint_parent, has := joint_of_node[ancestor]; has {
					parent = joint_parent
					break
				}
				ancestor = parent_of_node[ancestor]
			}
		}
		joints[joint_index] = Skeleton_Joint {
			node_index   = u32(max(node_index, 0)),
			parent       = parent,
			local        = local,
			inverse_bind = binds[joint_index],
		}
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
