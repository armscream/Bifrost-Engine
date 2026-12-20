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
BSK_VERSION_MINOR :: u32(2)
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
// IMPORT_SOURCE is additive: it names the scene (glTF/GLB) this rig was cooked
// from, so the editor can reimport a skeleton asset.
BSK_SECTION_IMPORT_SOURCE :: u32(7)
// JOINT_ALIASES is additive: one string offset per joint holding the joint's
// pre-rename name. Socket lookups fall back to the alias so references that
// predate an armature rename keep resolving.
BSK_SECTION_JOINT_ALIASES :: u32(8)
// CONSTRAINTS is additive: one BSK_Constraint per joint describing stiffness,
// swing/twist limits, radial/length influence and breakability for procedural
// tree/skeletal rigs. Readers without it see no constraint metadata.
BSK_SECTION_CONSTRAINTS :: u32(9)
// SOCKETS is additive: authored named local transforms attached to a joint (or
// the mesh root). Sockets are editor data and never change `skeleton_id`.
BSK_SECTION_SOCKETS :: u32(10)

BSK_CONSTRAINT_STYLE_ABSOLUTE :: u32(0)
BSK_CONSTRAINT_STYLE_RELATIVE :: u32(1)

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

BSK_Import_Source :: struct #packed {
	source_offset: u32,
}

// BSK_Constraint is one joint's procedural constraint metadata. Limits are in
// degrees so tools and runtime can share the authored values directly.
BSK_Constraint :: struct #packed {
	stiffness:        f32,
	damping:          f32,
	bend_limit_deg:   f32,
	twist_limit_deg:  f32,
	radial_scalar:    f32,
	length_scalar:    f32,
	density:          f32,
	breakable_chance: f32,
	flags:            u32,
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
	joint_alias_offsets: []u32,
	constraints:          []BSK_Constraint,
	sockets:              []Asset_Socket,
	has_import_source:    bool,
	import_source_offset: u32,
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

	if import_bytes := container_section(&container, BSK_SECTION_IMPORT_SOURCE);
	   len(import_bytes) >= size_of(BSK_Import_Source) {
		import_record: BSK_Import_Source
		if read_struct_at(import_bytes, &import_record) {
			view.import_source_offset = import_record.source_offset
			view.has_import_source = true
		}
	}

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
	if alias_bytes := container_section(&container, BSK_SECTION_JOINT_ALIASES); len(alias_bytes) > 0 {
		if len(alias_bytes) % size_of(u32) != 0 {
			bsk_view_destroy(&view)
			return {}, false
		}
		count := len(alias_bytes) / size_of(u32)
		view.joint_alias_offsets = make([]u32, count, allocator)
		runtime.mem_copy(raw_data(view.joint_alias_offsets), raw_data(alias_bytes), len(alias_bytes))
	}
	if constraint_bytes := container_section(&container, BSK_SECTION_CONSTRAINTS); len(constraint_bytes) > 0 {
		if len(constraint_bytes) != joint_count * size_of(BSK_Constraint) {
			bsk_view_destroy(&view)
			return {}, false
		}
		view.constraints = make([]BSK_Constraint, joint_count, allocator)
		runtime.mem_copy(raw_data(view.constraints), raw_data(constraint_bytes), len(constraint_bytes))
	}
	if socket_bytes := container_section(&container, BSK_SECTION_SOCKETS); len(socket_bytes) > 0 {
		if len(socket_bytes) % size_of(Asset_Socket) != 0 {
			bsk_view_destroy(&view)
			return {}, false
		}
		count := len(socket_bytes) / size_of(Asset_Socket)
		view.sockets = make([]Asset_Socket, count, allocator)
		runtime.mem_copy(raw_data(view.sockets), raw_data(socket_bytes), len(socket_bytes))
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
	if view.joint_alias_offsets != nil do delete(view.joint_alias_offsets, view.allocator)
	if view.constraints != nil do delete(view.constraints, view.allocator)
	if view.sockets != nil do delete(view.sockets, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bsk_name :: #force_inline proc(view: ^Bsk_View) -> string {
	return string_at(view.strings, view.header.name_offset)
}

bsk_skeleton_id :: #force_inline proc(view: ^Bsk_View) -> u64 {
	return view.header.skeleton_id
}

// bsk_import_source returns the scene (glTF/GLB) this rig was cooked from, or
// "" when the file predates the IMPORT_SOURCE section.
bsk_import_source :: proc(view: ^Bsk_View) -> string {
	if view == nil || !view.has_import_source do return ""
	return string_at(view.strings, view.import_source_offset)
}

// bsk_joint_name returns a joint's source name (usually the glTF node name),
// or "" when the file predates the JOINT_NAMES section.
bsk_joint_name :: #force_inline proc(view: ^Bsk_View, joint: int) -> string {
	if view == nil || joint < 0 || joint >= len(view.joint_name_offsets) do return ""
	return string_at(view.strings, view.joint_name_offsets[joint])
}

// bsk_joint_alias returns a joint's pre-rename name when the rig was cooked
// with an armature, or "" when it has no alias.
bsk_joint_alias :: #force_inline proc(view: ^Bsk_View, joint: int) -> string {
	if view == nil || joint < 0 || joint >= len(view.joint_alias_offsets) do return ""
	return string_at(view.strings, view.joint_alias_offsets[joint])
}

// bsk_socket_name returns an authored socket's name, or "".
bsk_socket_name :: proc(view: ^Bsk_View, index: int) -> string {
	if view == nil || index < 0 || index >= len(view.sockets) do return ""
	return asset_socket_name(view.strings, view.sockets[index])
}

// bsk_find_socket returns the authored socket index whose name matches, or -1.
bsk_find_socket :: proc(view: ^Bsk_View, name: string) -> int {
	if view == nil || len(name) == 0 do return -1
	for socket, i in view.sockets {
		if asset_socket_name(view.strings, socket) == name do return i
	}
	return -1
}

// bsk_joint_constraint returns the joint's constraint record when the rig
// carries the additive CONSTRAINTS section.
bsk_joint_constraint :: proc(view: ^Bsk_View, joint: int) -> (constraint: BSK_Constraint, ok: bool) {
	if view == nil || joint < 0 || joint >= len(view.constraints) do return {}, false
	return view.constraints[joint], true
}

// bsk_find_joint returns the joint index whose name matches, or -1.
bsk_find_joint :: proc(view: ^Bsk_View, name: string) -> int {
	if view == nil || len(name) == 0 do return -1
	for _, joint in view.joint_name_offsets {
		if bsk_joint_name(view, joint) == name do return joint
	}
	return -1
}
