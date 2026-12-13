// Engine/src/Shared/Asset_Formats/bsk.odin
//
// .bSK (Bifrost Skeleton) on-disk format + reader.
//
// A skeleton is the bone hierarchy, its rest-pose local transforms and the
// inverse bind matrices. It is cooked separately from the skinned mesh
// (`.bSKM`) so several meshes can share one rig, mirroring the Unreal
// USkeleton / USkeletalMesh split.
//
// Sections:
//   1 STRINGS      skeleton name
//   2 HEADER       BSK_Header
//   3 JOINTS       BSK_Joint[joint_count], in skin order
//   4 LOCAL        BSK_Transform[joint_count], rest-pose local TRS (quaternion rotation)
//   5 INVERSE_BIND BSK_Mat4[joint_count], inverse bind matrix
//   6 JOINT_NAMES  u32[joint_count] string offsets (optional; sockets by bone name)
//
// Rotations are quaternions (xyzw) everywhere: the rest pose and every clip
// sample. Euler angles are never stored or interpolated.
//
// Joint order is the source skin's joint array order. `parent` indexes the
// same array (`BSK_JOINT_ROOT` for a root) so the runtime can compose the
// hierarchy without walking the glTF node tree.

package asset_formats

import "base:runtime"

BSK_MAGIC :: [4]u8{'B', 'S', 'K', 'E'}

BSK_VERSION_MAJOR :: u32(1)
BSK_VERSION_MINOR :: u32(1)
BSK_VERSION_PATCH :: u32(0)

BSK_VERSION :: u32(
	(BSK_VERSION_MAJOR << 24) |
	(BSK_VERSION_MINOR << 16) |
	(BSK_VERSION_PATCH << 0),
)

BSK_FLAG_NONE          :: u32(0)
BSK_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BSK_SECTION_NONE         :: u32(0)
BSK_SECTION_STRINGS      :: u32(1)
BSK_SECTION_HEADER       :: u32(2)
BSK_SECTION_JOINTS       :: u32(3)
BSK_SECTION_LOCAL        :: u32(4)
BSK_SECTION_INVERSE_BIND :: u32(5)
// JOINT_NAMES is additive: one string offset per joint so the runtime can
// resolve a named socket to a joint index. Readers without it can still load
// the rig; every joint name is simply empty.
BSK_SECTION_JOINT_NAMES :: u32(6)

BSK_JOINT_ROOT :: u32(0xFFFFFFFF)

BSK_File_Header :: File_Header
BSK_Section_Header :: Section_Header

BSK_Header :: struct #packed {
	// skeleton_id is a content hash of the joint hierarchy and rest pose. Clips
	// reference it, so an animation stays valid for any mesh bound to the same
	// skeleton regardless of file names.
	skeleton_id: u64,
	name_offset: u32,
	joint_count: u32,
	flags:       u32,
	reserved:    u32,
}

BSK_Joint :: struct #packed {
	node_index: u32,
	parent:     u32,
	flags:      u32,
	reserved:   u32,
}

BSK_Mat4 :: struct #packed {
	m: [16]f32,
}

// BSK_Transform is one joint's local TRS. `rotation` is a quaternion in
// (x, y, z, w) order, matching glTF and the GPU animation layout.
BSK_Transform :: struct #packed {
	position: [3]f32,
	rotation: [4]f32,
	scale:    [3]f32,
}

Bsk_View :: struct {
	container:          Container,
	header:             BSK_Header,
	strings:            []u8,
	joints:             []BSK_Joint,
	local:              []BSK_Transform,
	inverse_bind:       []BSK_Mat4,
	joint_name_offsets: []u32,
	allocator:          runtime.Allocator,
}

bsk_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bsk_View, ok: bool) {
	container, parsed := container_parse(data, BSK_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BSK_VERSION_MAJOR {
		bsk_view_destroy(&view)
		return {}, false
	}

	if !read_struct_at(container_section(&container, BSK_SECTION_HEADER), &view.header) {
		bsk_view_destroy(&view)
		return {}, false
	}

	joint_count := int(view.header.joint_count)
	if !bsk_copy_section(&container, BSK_SECTION_JOINTS, joint_count, &view.joints, allocator) ||
	   !bsk_copy_section(&container, BSK_SECTION_LOCAL, joint_count, &view.local, allocator) ||
	   !bsk_copy_section(&container, BSK_SECTION_INVERSE_BIND, joint_count, &view.inverse_bind, allocator) {
		bsk_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BSK_SECTION_STRINGS)

	// Optional socket names. A missing section leaves every name empty.
	if name_bytes := container_section(&container, BSK_SECTION_JOINT_NAMES); len(name_bytes) > 0 {
		if len(name_bytes) % size_of(u32) != 0 {
			bsk_view_destroy(&view)
			return {}, false
		}
		count := len(name_bytes) / size_of(u32)
		view.joint_name_offsets = make([]u32, count, allocator)
		runtime.mem_copy(raw_data(view.joint_name_offsets), raw_data(name_bytes), len(name_bytes))
	}
	return view, true
}

@(private)
bsk_copy_section :: proc(
	container: ^Container,
	id: u32,
	count: int,
	out: ^[]$T,
	allocator: runtime.Allocator,
) -> bool {
	bytes := container_section(container, id)
	if count == 0 {
		if len(bytes) != 0 do return false
		out^ = nil
		return true
	}
	if len(bytes) != count * size_of(T) do return false
	out^ = make([]T, count, allocator)
	runtime.mem_copy(raw_data(out^), raw_data(bytes), len(bytes))
	return true
}

bsk_view_destroy :: proc(view: ^Bsk_View) {
	if view == nil do return
	if view.joints != nil do delete(view.joints, view.allocator)
	if view.local != nil do delete(view.local, view.allocator)
	if view.inverse_bind != nil do delete(view.inverse_bind, view.allocator)
	if view.joint_name_offsets != nil do delete(view.joint_name_offsets, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bsk_name :: #force_inline proc(view: ^Bsk_View) -> string {
	return string_at(view.strings, view.header.name_offset)
}

bsk_skeleton_id :: #force_inline proc(view: ^Bsk_View) -> u64 {
	return view.header.skeleton_id
}

// bsk_joint_name returns a joint's source name (usually the glTF node name),
// or "" when the file predates the JOINT_NAMES section.
bsk_joint_name :: #force_inline proc(view: ^Bsk_View, joint: int) -> string {
	if view == nil || joint < 0 || joint >= len(view.joint_name_offsets) do return ""
	return string_at(view.strings, view.joint_name_offsets[joint])
}

// bsk_find_joint returns the joint index whose name matches, or -1.
bsk_find_joint :: proc(view: ^Bsk_View, name: string) -> int {
	if view == nil || len(name) == 0 do return -1
	for _, joint in view.joint_name_offsets {
		if bsk_joint_name(view, joint) == name do return joint
	}
	return -1
}
