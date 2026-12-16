// Engine/src/Tools/asset_converter/armature.odin
//
// Assigns a `.barm` armature to a source rig: validates the skeleton identity
// and renames joints before the `.bSK` is written. The skeleton hash excludes
// joint names, so clips and skin indices stay bound after renaming.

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

	defer if !res.ok {
		for name in res.owned do delete(name, context.allocator)
		delete(res.owned)
		res.owned = nil
	}

	seen := make(map[string]bool, len(skel.joints), context.allocator)
	defer delete(seen)
	for &joint in skel.joints {
		name := joint.name
		if target, has := formats.barm_rename_lookup(&view, name); has {
			if len(target) == 0 {
				res.message = fmt.tprintf("armature %q contains an empty bone name", path)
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
				res.message = fmt.tprintf("armature %q produces duplicate bone name %q", path, name)
				return
			}
			seen[name] = true
		}
	}

	if name := formats.barm_name(&view); len(name) > 0 {
		owned := strings.clone(name, context.allocator)
		append(&res.owned, owned)
		res.skeleton_name = owned
		skel.name = owned
	} else {
		res.skeleton_name = skel.name
	}
	res.ok = true
	return
}
