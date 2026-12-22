// Engine/src/Shared/Shader_Graph/bindless.odin
//
// Portable bindless tokens for generated shaders saved into a map. The editor
// emits with placeholder indices, stores the source and sampler paths in the
// .bmap, and the runtime substitutes the process-local bindless indices when
// the textures are resident.
package shader_graph

import "core:fmt"
import "core:strings"

BINDLESS_PLACEHOLDER_BASE :: u32(0xF0000000)

// bindless_placeholder returns the packed-bindless value emitted for sampler
// slot `slot`. Values outside the low 16 bits are never real GPU_Texture
// indices, so substitution cannot collide with a resolved texture.
bindless_placeholder :: proc(slot: int) -> u32 {
	return BINDLESS_PLACEHOLDER_BASE | u32(slot)
}

// resolve_bindless_placeholders replaces every emitted `uint(placeholder)`
// token with the resolved packed bindless index for its sampler slot. Returns
// false when any slot has no resolved index yet (0), leaving no allocation.
resolve_bindless_placeholders :: proc(
	source: string,
	indices: []u32,
	allocator := context.allocator,
) -> (out: string, ok: bool) {
	if len(source) == 0 do return "", false
	for index in indices {
		if index == 0 do return "", false
	}
	out = strings.clone(source, allocator)
	for index, slot in indices {
		token := fmt.tprintf("uint(%d)", bindless_placeholder(slot))
		replacement := fmt.tprintf("uint(%d)", index)
		next, allocated := strings.replace_all(out, token, replacement, allocator)
		if allocated {
			delete(out, allocator)
			out = next
		}
	}
	return out, true
}
