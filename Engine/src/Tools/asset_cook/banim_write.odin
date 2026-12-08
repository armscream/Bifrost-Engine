// Engine/src/Tools/asset_cook/banim_write.odin
//
// Writes a `.bANIM` clip. A clip references the skeleton by content id and
// stores dense quaternion-TRS samples in skeleton joint order, so it can be
// shared by any model bound to that rig.

package asset_cook

import "core:fmt"
import "core:mem"

import formats "../../Shared/Asset_Formats"

// cook_write_banim emits one `.bANIM` file. The caller owns `animation.frames`.
cook_write_banim :: proc(output_path: string, animation: Cook_Animation) -> Write_Result {
	if animation.frame_count == 0 || animation.joint_count == 0 do return {false, "clip has no samples"}

	string_bytes: [dynamic]u8
	defer delete(string_bytes)
	append(&string_bytes, 0)
	name_offset: u32 = 0
	if len(animation.name) > 0 {
		name_offset = u32(len(string_bytes))
		append(&string_bytes, animation.name)
		append(&string_bytes, 0)
	}
	skel_offset: u32 = 0
	if len(animation.skeleton_source) > 0 {
		skel_offset = u32(len(string_bytes))
		append(&string_bytes, animation.skeleton_source)
		append(&string_bytes, 0)
	}

	header := formats.BANIM_Header {
		skeleton_id            = animation.skeleton_id,
		skeleton_source_offset = skel_offset,
		name_offset            = name_offset,
		joint_count            = animation.joint_count,
		frame_count            = animation.frame_count,
		sample_rate            = animation.sample_rate,
		duration               = animation.duration,
		flags                  = formats.BANIM_FLAG_LITTLE_ENDIAN,
	}

	sections := [3]formats.Container_Section_Data {
		{id = formats.BANIM_SECTION_STRINGS, data = string_bytes[:]},
		{id = formats.BANIM_SECTION_HEADER,  data = mem.ptr_to_bytes(&header)},
		{id = formats.BANIM_SECTION_FRAMES,  data = mem.slice_to_bytes(animation.frames)},
	}

	if !formats.container_write_file(
		output_path,
		formats.BANIM_MAGIC,
		formats.BANIM_VERSION,
		formats.BANIM_FLAG_LITTLE_ENDIAN,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}

	return {true, "ok"}
}
