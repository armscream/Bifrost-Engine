// Engine/src/Shared/Editor_Graph/Parameters.odin
//
// Shared helpers for graph parameter definitions stored in `.bgraph` metadata
// (`parameter:<Name>` plus optional `.type`, `.min`, `.max`, `.description`)
// and for `$Name` config references.
package Editor_Graph

import "core:fmt"
import "core:strings"

import CGUI "../../Modules/BF_UI/facade"

Graph_Parameter_Field :: enum u8 {
	Value,
	Type,
	Min,
	Max,
	Description,
}

graph_parameter_meta_split :: proc(
	key: string,
) -> (name: string, field: Graph_Parameter_Field, ok: bool) {
	rest := ""
	prefix_len := 0
	if len(key) >= 10 && strings.equal_fold(key[:10], "parameter:") {
		prefix_len = 10
	} else if len(key) >= 6 && strings.equal_fold(key[:6], "param:") {
		prefix_len = 6
	} else {
		return "", .Value, false
	}
	rest = key[prefix_len:]
	name = rest
	field = .Value
	if head, found := strip_suffix_fold(rest, ".description"); found {
		name = head
		field = .Description
	} else if head, found := strip_suffix_fold(rest, ".type"); found {
		name = head
		field = .Type
	} else if head, found := strip_suffix_fold(rest, ".min"); found {
		name = head
		field = .Min
	} else if head, found := strip_suffix_fold(rest, ".max"); found {
		name = head
		field = .Max
	}
	name = strings.trim_space(name)
	if len(name) == 0 do return "", field, false
	return name, field, true
}

strip_suffix_fold :: proc(text, suffix: string) -> (head: string, found: bool) {
	if len(text) < len(suffix) do return text, false
	if !strings.equal_fold(text[len(text) - len(suffix):], suffix) do return text, false
	return text[:len(text) - len(suffix)], true
}

graph_parameter_name_valid :: proc(name: string, max_len: int) -> bool {
	clean := strings.trim_space(name)
	if len(clean) == 0 || len(clean) > max_len do return false
	for i in 0 ..< len(clean) {
		b := clean[i]
		if b < 32 || b == 127 do return false
		switch b {
		case '.', '$', '{', '}', '=', '"', '\\':
			return false
		}
	}
	return true
}

graph_parameter_exists :: proc(graph: ^CGUI.Node_Graph, name: string) -> bool {
	if graph == nil || graph.metadata == nil do return false
	clean := strings.trim_space(name)
	if len(clean) == 0 do return false
	for key in graph.metadata {
		parsed, _, ok := graph_parameter_meta_split(key)
		if ok && strings.equal_fold(parsed, clean) do return true
	}
	return false
}

graph_parameter_meta_delete_named :: proc(graph: ^CGUI.Node_Graph, name: string) -> bool {
	if graph == nil || graph.metadata == nil do return false
	clean := strings.trim_space(name)
	if len(clean) == 0 do return false
	keys := make([dynamic]string, 0, 4, context.temp_allocator)
	for key in graph.metadata {
		parsed, _, ok := graph_parameter_meta_split(key)
		if ok && strings.equal_fold(parsed, clean) do append(&keys, key)
	}
	removed := false
	for key in keys {
		value, found := graph.metadata[key]
		if !found do continue
		delete_key(&graph.metadata, key)
		if len(key) > 0 do delete(key)
		if len(value) > 0 do delete(value)
		removed = true
	}
	return removed
}

graph_parameter_ref_name :: proc(text: string) -> (name: string, ok: bool) {
	trimmed := strings.trim_space(text)
	if len(trimmed) == 0 || trimmed[0] != '$' do return "", false
	name = strings.trim_space(trimmed[1:])
	if len(name) >= 2 && name[0] == '{' && name[len(name) - 1] == '}' {
		name = strings.trim_space(name[1:len(name) - 1])
	}
	if len(name) == 0 do return "", false
	return name, true
}

graph_parameter_ref_text :: proc(name: string) -> string {
	for i in 0 ..< len(name) {
		b := name[i]
		if (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') ||
		   (b >= '0' && b <= '9') || b == '_' || b == '-' {
			continue
		}
		return strings.concatenate({"${", name, "}"}, context.temp_allocator)
	}
	return strings.concatenate({"$", name}, context.temp_allocator)
}

graph_parameter_rewrite_refs :: proc(
	graph: ^CGUI.Node_Graph,
	old_name, new_name: string,
) -> int {
	if graph == nil do return 0
	ref_text := graph_parameter_ref_text(new_name)
	count := 0
	for &node in graph.nodes {
		if !node.alive do continue
		for &entry in node.config {
			text, is_text := entry.value.(string)
			if !is_text do continue
			name, ok := graph_parameter_ref_name(text)
			if !ok || !strings.equal_fold(name, old_name) do continue
			CGUI.Graph_Set_Config_Value(graph, node.id, entry.key, CGUI.Graph_Value(ref_text))
			count += 1
		}
	}
	return count
}

graph_parameter_unique_name :: proc(
	graph: ^CGUI.Node_Graph,
	preferred: string,
	max_len: int,
	allocator := context.allocator,
) -> string {
	raw := strings.trim_space(preferred)
	if len(raw) == 0 do raw = "Parameter"
	sanitized := make([dynamic]u8, 0, len(raw), context.temp_allocator)
	for i in 0 ..< len(raw) {
		b := raw[i]
		bad := b < 32 || b == 127
		switch b {
		case '.', '$', '{', '}', '=', '"', '\\':
			bad = true
		}
		if bad {
			if len(sanitized) == 0 || sanitized[len(sanitized) - 1] != '_' {
				append(&sanitized, '_')
			}
		} else {
			append(&sanitized, b)
		}
	}
	stem := strings.trim_space(string(sanitized[:]))
	if len(stem) == 0 do stem = "Parameter"
	limit := max(max_len - 12, 1)
	if len(stem) > limit do stem = strings.trim_space(stem[:limit])
	candidate := strings.clone(stem, allocator)
	if !graph_parameter_exists(graph, candidate) do return candidate
	delete(candidate, allocator)
	for suffix := 2; ; suffix += 1 {
		candidate = fmt.aprintf("%s %d", stem, suffix, allocator = allocator)
		if !graph_parameter_exists(graph, candidate) do return candidate
		delete(candidate, allocator)
	}
	return strings.clone("", allocator)
}
