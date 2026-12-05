// Engine/src/Shared/Asset_Formats/banim.odin
//
// .bANIM (Bifrost Animation) on-disk format + reader.
//
// A clip is cooked separately from the mesh and the model. It references a
// skeleton by content id (`BSK_Header.skeleton_id`), so one clip can drive any
// model bound to that skeleton. Clips are never embedded in `.bmodel`.
//
// The clip is resampled to a dense, uniform frame grid at `sample_rate` Hz.
// Each sample stores a quaternion TRS per joint in skeleton joint order:
//
//    FRAMES[f * joint_count + j] = joint j's local TRS at time f / sample_rate
//
// Rotations are quaternions (xyzw); the runtime interpolates between frames
// with shortest-arc slerp. Euler angles are never stored.
//
// Sections:
//   1 STRINGS  clip name + skeleton source
//   2 HEADER   BANIM_Header
//   3 FRAMES   BANIM_Joint_TRS[frame_count * joint_count]

package asset_formats

import "base:runtime"

BANIM_MAGIC :: [4]u8{'B', 'A', 'N', 'M'}

BANIM_VERSION_MAJOR :: u32(1)
BANIM_VERSION_MINOR :: u32(0)
BANIM_VERSION_PATCH :: u32(0)

BANIM_VERSION :: u32(
	(BANIM_VERSION_MAJOR << 24) |
	(BANIM_VERSION_MINOR << 16) |
	(BANIM_VERSION_PATCH << 0),
)

BANIM_FLAG_NONE          :: u32(0)
BANIM_FLAG_LITTLE_ENDIAN :: u32(1 << 0)

BANIM_SECTION_NONE   :: u32(0)
BANIM_SECTION_STRINGS :: u32(1)
BANIM_SECTION_HEADER :: u32(2)
BANIM_SECTION_FRAMES :: u32(3)

BANIM_File_Header    :: File_Header
BANIM_Section_Header :: Section_Header

BANIM_Header :: struct #packed {
	skeleton_id:            u64,
	skeleton_source_offset: u32,
	name_offset:            u32,
	joint_count:            u32,
	frame_count:            u32,
	sample_rate:            f32,
	duration:               f32,
	flags:                  u32,
	reserved:               u32,
}

// BANIM_Joint_TRS mirrors BSK_Transform so the runtime can consume skeleton
// rest pose and clip samples with the same code. `rotation` is xyzw.
BANIM_Joint_TRS :: struct #packed {
	position: [3]f32,
	rotation: [4]f32,
	scale:    [3]f32,
}

Banim_View :: struct {
	container: Container,
	header:    BANIM_Header,
	strings:   []u8,
	frames:    []BANIM_Joint_TRS,
	allocator: runtime.Allocator,
}

banim_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Banim_View, ok: bool) {
	container, parsed := container_parse(data, BANIM_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BANIM_VERSION_MAJOR {
		banim_view_destroy(&view)
		return {}, false
	}

	if !read_struct_at(container_section(&container, BANIM_SECTION_HEADER), &view.header) {
		banim_view_destroy(&view)
		return {}, false
	}

	sample_count := int(view.header.frame_count) * int(view.header.joint_count)
	bytes := container_section(&container, BANIM_SECTION_FRAMES)
	if sample_count < 0 {
		banim_view_destroy(&view)
		return {}, false
	}
	if sample_count > 0 {
		if len(bytes) != sample_count * size_of(BANIM_Joint_TRS) {
			banim_view_destroy(&view)
			return {}, false
		}
		view.frames = make([]BANIM_Joint_TRS, sample_count, allocator)
		runtime.mem_copy(raw_data(view.frames), raw_data(bytes), len(bytes))
	} else if len(bytes) != 0 {
		banim_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BANIM_SECTION_STRINGS)
	return view, true
}

banim_view_destroy :: proc(view: ^Banim_View) {
	if view == nil do return
	if view.frames != nil do delete(view.frames, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

banim_name :: #force_inline proc(view: ^Banim_View) -> string {
	return string_at(view.strings, view.header.name_offset)
}

banim_skeleton_source :: #force_inline proc(view: ^Banim_View) -> string {
	return string_at(view.strings, view.header.skeleton_source_offset)
}

// banim_frame_trs returns the local TRS of `joint` at `frame`, or the zero
// value when the indices are out of range.
banim_frame_trs :: #force_inline proc(
	view: ^Banim_View,
	frame: u32,
	joint: u32,
) -> BANIM_Joint_TRS {
	if view == nil || frame >= view.header.frame_count || joint >= view.header.joint_count {
		return {}
	}
	return view.frames[int(frame) * int(view.header.joint_count) + int(joint)]
}
