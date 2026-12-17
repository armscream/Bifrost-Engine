// Engine/src/Tools/asset_cook/bsk_write.odin
//
// Writes the `.bSK` skeleton: the joint hierarchy, rest-pose local transforms
// and inverse bind matrices, stored separately from the skinned mesh. See
// Shared/Asset_Formats/bsk.odin.

package asset_cook

import "core:fmt"
import "core:mem"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"

// cook_write_bsk emits one `.bSK` file. The caller owns `skeleton.joints`.
cook_write_bsk :: proc(output_path: string, skeleton: Cook_Skeleton) -> Write_Result {
	if len(skeleton.joints) == 0 do return {false, "skeleton has no joints"}

	string_bytes: [dynamic]u8
	defer delete(string_bytes)
	append(&string_bytes, 0) // offset 0 is the empty string
	name_offset: u32 = 0
	if len(skeleton.name) > 0 {
		name_offset = u32(len(string_bytes))
		append(&string_bytes, skeleton.name)
		append(&string_bytes, 0)
	}

	joints := make([]formats.BSK_Joint, len(skeleton.joints), context.allocator)
	defer delete(joints)
	locals := make([]formats.BSK_Transform, len(skeleton.joints), context.allocator)
	defer delete(locals)
	binds := make([]formats.BSK_Mat4, len(skeleton.joints), context.allocator)
	defer delete(binds)
	name_offsets := make([]u32, len(skeleton.joints), context.allocator)
	defer delete(name_offsets)
	alias_offsets := make([]u32, len(skeleton.joints), context.allocator)
	defer delete(alias_offsets)
	has_aliases := false
	for joint, i in skeleton.joints {
		pos, rot, scale := mth.mat4_decompose_trs(joint.local)
		joints[i] = formats.BSK_Joint{node_index = joint.node_index, parent = joint.parent}
		locals[i] = formats.BSK_Transform {
			position = {pos.x, pos.y, pos.z},
			rotation = {rot.x, rot.y, rot.z, rot.w},
			scale    = {scale.x, scale.y, scale.z},
		}
		binds[i] = formats.BSK_Mat4{m = joint.inverse_bind}
		if len(joint.name) > 0 {
			name_offsets[i] = u32(len(string_bytes))
			append(&string_bytes, joint.name)
			append(&string_bytes, 0)
		}
		if len(joint.alias_name) > 0 && joint.alias_name != joint.name {
			alias_offsets[i] = u32(len(string_bytes))
			append(&string_bytes, joint.alias_name)
			append(&string_bytes, 0)
			has_aliases = true
		}
	}

	header := formats.BSK_Header {
		skeleton_id = skeleton.id,
		name_offset = name_offset,
		joint_count = u32(len(skeleton.joints)),
		flags       = formats.BSK_FLAG_LITTLE_ENDIAN,
	}

	import_record: formats.BSK_Import_Source
	has_import_source := len(skeleton.import_source) > 0
	if has_import_source {
		import_record.source_offset = u32(len(string_bytes))
		append(&string_bytes, skeleton.import_source)
		append(&string_bytes, 0)
	}

	sections: [dynamic]formats.Container_Section_Data
	defer delete(sections)
	append(&sections,
		formats.Container_Section_Data{id = formats.BSK_SECTION_STRINGS,      data = string_bytes[:]},
		formats.Container_Section_Data{id = formats.BSK_SECTION_HEADER,       data = mem.ptr_to_bytes(&header)},
		formats.Container_Section_Data{id = formats.BSK_SECTION_JOINTS,       data = mem.slice_to_bytes(joints)},
		formats.Container_Section_Data{id = formats.BSK_SECTION_LOCAL,        data = mem.slice_to_bytes(locals)},
		formats.Container_Section_Data{id = formats.BSK_SECTION_INVERSE_BIND, data = mem.slice_to_bytes(binds)},
		formats.Container_Section_Data{id = formats.BSK_SECTION_JOINT_NAMES,  data = mem.slice_to_bytes(name_offsets)},
	)
	if has_import_source {
		append(&sections, formats.Container_Section_Data{
			id = formats.BSK_SECTION_IMPORT_SOURCE,
			data = mem.ptr_to_bytes(&import_record),
		})
	}
	if has_aliases {
		append(&sections, formats.Container_Section_Data{
			id = formats.BSK_SECTION_JOINT_ALIASES,
			data = mem.slice_to_bytes(alias_offsets),
		})
	}
	constraints: [dynamic]formats.BSK_Constraint
	defer delete(constraints)
	if len(skeleton.constraints) > 0 {
		if len(skeleton.constraints) != len(skeleton.joints) {
			return {false, fmt.tprintf("skeleton has %d constraints for %d joints", len(skeleton.constraints), len(skeleton.joints))}
		}
		for constraint in skeleton.constraints {
			append(&constraints, formats.BSK_Constraint {
				stiffness        = constraint.stiffness,
				damping          = constraint.damping,
				bend_limit_deg   = constraint.bend_limit_deg,
				twist_limit_deg  = constraint.twist_limit_deg,
				radial_scalar    = constraint.radial_scalar,
				length_scalar    = constraint.length_scalar,
				density          = constraint.density,
				breakable_chance = constraint.breakable_chance,
				flags            = constraint.style == 0 ? formats.BSK_CONSTRAINT_STYLE_ABSOLUTE : formats.BSK_CONSTRAINT_STYLE_RELATIVE,
			})
		}
		append(&sections, formats.Container_Section_Data{
			id = formats.BSK_SECTION_CONSTRAINTS,
			data = mem.slice_to_bytes(constraints[:]),
		})
	}

	if !formats.container_write_file(
		output_path,
		formats.BSK_MAGIC,
		formats.BSK_VERSION,
		formats.BSK_FLAG_LITTLE_ENDIAN,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}

	return {true, "ok"}
}
