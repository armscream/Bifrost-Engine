// Engine/src/Tools/asset_converter/armature.odin
//
// Assigns or creates a `.barm` armature for a source rig: validates the skeleton
// identity, renames joints before the `.bSK` is written, and keeps the skeleton
// hash name-independent so clips and skin indices stay bound after renaming.

package asset_converter

import "core:fmt"
import "core:os"
import "core:strings"

import formats "../../Shared/Asset_Formats"

Armature_Apply_Result :: struct {
	ok:            bool,
	message:       string,
	skeleton_name: string, // one of `owned` when non-empty, else borrowed from skel
	owned:         [dynamic]string,
}

// apply_armature_to_skeleton reads `path`, rejects a rig whose skeleton id or
// joint count differs, and applies the stored renames in place. The caller owns
// res.owned and must delete every string and the dynamic array.
apply_armature_to_skeleton :: proc(
	skel: ^Skeleton_Input,
	path: string,
) -> (res: Armature_Apply_Result) {
	if skel == nil do return

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		res.message = fmt.tprintf("could not read armature %q", path)
		return
	}
	defer delete(data, context.allocator)

	view, parsed := formats.barm_view_parse(data, context.allocator)
	if !parsed {
		res.message = fmt.tprintf("armature %q is not a valid .barm file", path)
		return
	}
	defer formats.barm_view_destroy(&view)

	if formats.barm_skeleton_id(&view) != skel.id ||
	   int(view.header.joint_count) != len(skel.joints) {
		res.message = fmt.tprintf(
			"armature %q does not match the source skeleton (id or joint count mismatch)", path,
		)
		return
	}

	renames := make([]formats.Barm_Rename_Spec, len(view.renames), context.allocator)
	defer delete(renames)
	for i in 0 ..< len(view.renames) {
		renames[i] = formats.Barm_Rename_Spec {
			source = formats.barm_rename_source(&view, i),
			target = formats.barm_rename_target(&view, i),
		}
	}
	return apply_rename_specs_to_skeleton(skel, renames, formats.barm_name(&view), path)
}

// create_armature_from_skeleton writes a `.barm` from the source skeleton and
// applies the same stripped bone names to it. The rename map strips `prefix`
// then `suffix` from each joint name.
create_armature_from_skeleton :: proc(
	skel: ^Skeleton_Input,
	output_path, name, prefix, suffix: string,
) -> (res: Armature_Apply_Result) {
	if skel == nil do return
	if len(name) == 0 {
		res.message = "armature name is empty"
		return
	}
	if strings.index_byte(name, '/') >= 0 || strings.index_byte(name, '\\') >= 0 {
		res.message = "armature name cannot contain a path"
		return
	}

	renames := make([dynamic]formats.Barm_Rename_Spec, 0, len(skel.joints), context.allocator)
	defer delete(renames)
	for joint in skel.joints {
		source := joint.name
		if len(source) == 0 do continue
		target := formats.barm_strip_affixes_name(source, prefix, suffix)
		if len(target) == 0 || target == source do continue
		append(&renames, formats.Barm_Rename_Spec{source = source, target = target})
	}

	if !formats.barm_write_file(output_path, formats.Barm_Data {
		name        = name,
		skeleton_id = skel.id,
		joint_count = u32(len(skel.joints)),
		renames     = renames[:],
	}) {
		res.message = fmt.tprintf(
			"could not write armature %q (invalid or duplicate bone names)", output_path,
		)
		return
	}

	applied := apply_rename_specs_to_skeleton(skel, renames[:], name, output_path)
	if !applied.ok do _ = os.remove(output_path)
	return applied
}

@(private)
rename_list_lookup :: proc(
	renames: []formats.Barm_Rename_Spec,
	source: string,
) -> (target: string, found: bool) {
	if len(source) == 0 do return "", false
	for entry in renames {
		if entry.source == source do return entry.target, true
	}
	return "", false
}

@(private)
apply_rename_specs_to_skeleton :: proc(
	skel: ^Skeleton_Input,
	renames: []formats.Barm_Rename_Spec,
	skeleton_name, label: string,
) -> (res: Armature_Apply_Result) {
	if skel == nil do return

	defer if !res.ok {
		for name in res.owned do delete(name, context.allocator)
		delete(res.owned)
		res.owned = nil
	}

	seen := make(map[string]bool, len(skel.joints), context.allocator)
	defer delete(seen)
	for &joint in skel.joints {
		name := joint.name
		if target, has := rename_list_lookup(renames, name); has {
			if len(target) == 0 {
				res.message = fmt.tprintf("armature %q contains an empty bone name", label)
				return
			}
			owned := strings.clone(target, context.allocator)
			append(&res.owned, owned)
			name = owned
			joint.alias_name = joint.name
			joint.name = owned
		}
		if len(name) > 0 {
			if seen[name] {
				res.message = fmt.tprintf("armature %q produces duplicate bone name %q", label, name)
				return
			}
			seen[name] = true
		}
	}

	if len(skeleton_name) > 0 {
		owned := strings.clone(skeleton_name, context.allocator)
		append(&res.owned, owned)
		res.skeleton_name = owned
		skel.name = owned
	} else {
		res.skeleton_name = skel.name
	}
	res.ok = true
	return
}
