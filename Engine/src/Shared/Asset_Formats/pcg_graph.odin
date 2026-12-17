// PCG graph asset metadata parsed from the CalcUI `.bgraph` text format. The
// parser is shared by the Asset Browser (kind detection/thumbnail metadata) and
// the level extension (asset DB registration, source hashing and subgraph
// dependency tracking). It is deliberately small and never executes a graph.
package asset_formats

import "core:strconv"
import "core:strings"

PCG_GRAPH_KIND :: "PCG"

PCG_Graph_Metadata :: struct {
	is_pcg:      bool,
	version:     u32,
	display_name: string, // owned
	description:  string, // owned
	source_hash:  u64,
	node_count:   int,
	subgraphs:    [dynamic]string, // owned `.bgraph` references
	dependencies: [dynamic]string, // owned referenced asset sources
}

// pcg_graph_hash_bytes returns a stable FNV-1a 64-bit hash of graph text.
pcg_graph_hash_bytes :: proc(data: []u8) -> u64 {
	h := u64(0xCBF2_9CE4_8422_2325)
	for b in data {
		h ~= u64(b)
		h *= 0x0000_0100_0000_01B3
	}
	return h
}

pcg_graph_metadata_destroy :: proc(
	meta: ^PCG_Graph_Metadata,
	allocator := context.allocator,
) {
	if meta == nil do return
	if len(meta.display_name) > 0 do delete(meta.display_name, allocator)
	if len(meta.description) > 0 do delete(meta.description, allocator)
	for value in meta.subgraphs do delete(value, allocator)
	if meta.subgraphs != nil do delete(meta.subgraphs)
	for value in meta.dependencies do delete(value, allocator)
	if meta.dependencies != nil do delete(meta.dependencies)
	meta^ = {}
}

@(private)
pcg_graph_line_attr :: proc(line, key: string) -> (value: string, ok: bool) {
	if len(line) == 0 || len(key) == 0 do return "", false
	for i := 0; i + len(key) + 1 < len(line); i += 1 {
		if i > 0 && line[i - 1] != ' ' && line[i - 1] != '\t' do continue
		if !strings.has_prefix(line[i:], key) do continue
		if line[i + len(key)] != '=' do continue
		p := i + len(key) + 1
		if p < len(line) && line[p] == '"' {
			p += 1
			start := p
			for p < len(line) {
				if line[p] == '\\' && p + 1 < len(line) {
					p += 2
					continue
				}
				if line[p] == '"' do return line[start:p], true
				p += 1
			}
			return "", false
		}
		start := p
		for p < len(line) && line[p] != ' ' && line[p] != '\t' do p += 1
		return line[start:p], true
	}
	return "", false
}

@(private)
pcg_graph_clone_unescaped :: proc(
	value: string,
	allocator := context.allocator,
) -> string {
	if !strings.contains_rune(value, '\\') do return strings.clone(value, allocator)
	out := make([dynamic]u8, 0, len(value), allocator)
	defer delete(out)
	for i := 0; i < len(value); i += 1 {
		if value[i] != '\\' || i + 1 >= len(value) {
			append(&out, value[i])
			continue
		}
		i += 1
		switch value[i] {
		case 'n': append(&out, '\n')
		case 'r': append(&out, '\r')
		case 't': append(&out, '\t')
		case: append(&out, value[i])
		}
	}
	return strings.clone(string(out[:]), allocator)
}

@(private)
pcg_graph_push_unique :: proc(list: ^[dynamic]string, value: string, allocator := context.allocator) {
	if len(value) == 0 do return
	clean := pcg_graph_clone_unescaped(value, context.temp_allocator)
	for existing in list^ {
		if strings.equal_fold(existing, clean) do return
	}
	if list^ == nil do list^ = make([dynamic]string, 0, 2, allocator)
	append(list, strings.clone(clean, allocator))
}

@(private)
pcg_graph_parse_ref_list :: proc(
	text: string,
	target: ^[dynamic]string,
	allocator := context.allocator,
) {
	start := 0
	for i := 0; i <= len(text); i += 1 {
		if i != len(text) && text[i] != ',' && text[i] != ';' do continue
		item := strings.trim_space(text[start:i])
		pcg_graph_push_unique(target, item, allocator)
		start = i + 1
	}
}

@(private)
pcg_graph_is_graph_ref :: proc(value: string) -> bool {
	return strings.has_suffix(value, ".bgraph")
}

@(private)
pcg_graph_suffix_fold :: proc(value, suffix: string) -> bool {
	if len(value) < len(suffix) do return false
	return strings.equal_fold(value[len(value) - len(suffix):], suffix)
}

@(private)
pcg_graph_is_asset_ref :: proc(value: string) -> bool {
	for suffix in ([]string{
		".bmodel", ".bmesh", ".btex", ".bmat", ".bcol", ".bspecies", ".slayer",
		".bprefab", ".banim", ".bsk", ".bskm", ".barm", ".bmap",
	}) {
		if pcg_graph_suffix_fold(value, suffix) do return true
	}
	return false
}

// pcg_graph_metadata_parse reads the header and meta/config lines of a
// `.bgraph` text. `is_pcg` is true only when the header declares kind="PCG".
pcg_graph_metadata_parse :: proc(
	text: string,
	allocator := context.allocator,
) -> PCG_Graph_Metadata {
	meta: PCG_Graph_Metadata
	meta.source_hash = pcg_graph_hash_bytes(transmute([]u8)text)
	i := 0
	first_line := true
	for i < len(text) {
		j := i
		for j < len(text) && text[j] != '\n' do j += 1
		line := strings.trim_space(text[i:j])
		i = j + 1
		if len(line) == 0 || line[0] == '#' do continue
		if first_line {
			first_line = false
			if strings.has_prefix(line, "graph ") || strings.has_prefix(line, "graph\t") {
				if kind, ok := pcg_graph_line_attr(line, "kind"); ok &&
				   strings.equal_fold(kind, PCG_GRAPH_KIND) {
					meta.is_pcg = true
				}
				if version, ok := pcg_graph_line_attr(line, "version"); ok {
					if parsed, parsed_ok := strconv.parse_int(version); parsed_ok && parsed >= 0 {
						meta.version = u32(parsed)
					}
				}
			}
		}
		if strings.has_prefix(line, "meta ") {
			key, key_ok := pcg_graph_line_attr(line, "key")
			value, value_ok := pcg_graph_line_attr(line, "value")
			if !key_ok || !value_ok do continue
			switch {
			case strings.equal_fold(key, "description"):
				if len(meta.description) > 0 do delete(meta.description, allocator)
				meta.description = pcg_graph_clone_unescaped(value, allocator)
			case strings.equal_fold(key, "display_name") ||
			     strings.equal_fold(key, "title") || strings.equal_fold(key, "name"):
				if len(meta.display_name) > 0 do delete(meta.display_name, allocator)
				meta.display_name = pcg_graph_clone_unescaped(value, allocator)
			case strings.equal_fold(key, "version"):
				if parsed, parsed_ok := strconv.parse_int(value); parsed_ok && parsed >= 0 {
					meta.version = u32(parsed)
				}
			case strings.equal_fold(key, "subgraph") || strings.equal_fold(key, "subgraphs"):
				pcg_graph_parse_ref_list(value, &meta.subgraphs, allocator)
			case strings.equal_fold(key, "dependency") ||
			     strings.equal_fold(key, "dependencies") || strings.equal_fold(key, "depends"):
				pcg_graph_parse_ref_list(value, &meta.dependencies, allocator)
			}
			continue
		}
		if strings.has_prefix(line, "node ") {
			meta.node_count += 1
			continue
		}
		if strings.has_prefix(line, "config ") {
			key, key_ok := pcg_graph_line_attr(line, "key")
			value, value_ok := pcg_graph_line_attr(line, "value")
			if key_ok && value_ok && len(value) > 0 {
				if pcg_graph_is_graph_ref(value) ||
				   strings.equal_fold(key, "Subgraph") ||
				   strings.equal_fold(key, "Subgraph Asset") ||
				   strings.equal_fold(key, "Graph Asset") {
					pcg_graph_push_unique(&meta.subgraphs, value, allocator)
				} else if pcg_graph_is_asset_ref(value) {
					pcg_graph_push_unique(&meta.dependencies, value, allocator)
				}
			}
			continue
		}
	}
	return meta
}

// pcg_graph_text_is_pcg checks the header kind without keeping metadata.
pcg_graph_text_is_pcg :: proc(text: string) -> bool {
	scratch := pcg_graph_metadata_parse(text, context.temp_allocator)
	return scratch.is_pcg
}
