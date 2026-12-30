// Material graph assets (`.bgraph`) authored from imported PBR materials.
//
// The editor edits these files through the CalcUI node graph catalog in
// BF_Editor_Level. Imported meshes get one graph per cooked material, built from
// the PBR factors and texture slots recorded in `materials.bmat`, so every
// material is an editable graph rather than only a flat `.bmat` entry.
//
// The text writer emits the same `graph version=1` format CalcUI saves, with one
// `PBR Material Output` sink. Node types and kinds come from the editor catalog;
// the generated file only carries the nodes, their ports/config and the wires.
package asset_formats

import "core:fmt"
import "core:mem"
import "core:strconv"
import "core:strings"

MATERIAL_GRAPH_KIND :: "Material"
MATERIAL_GRAPH_OUTPUT_TYPE :: "PBR Material Output"
TERRAIN_MATERIAL_GRAPH_KIND :: "Terrain Material"
TERRAIN_MATERIAL_GRAPH_OUTPUT_TYPE :: "Terrain Material Output"
MATERIAL_GRAPH_DIR :: "graphs/materials"
MATERIAL_GRAPH_EXTENSION :: ".bgraph"

// Material_Graph_Source is the imported material data a generated graph
// represents. Texture sources are asset-root-relative cooked `.btex` paths.
Material_Graph_Source :: struct {
	name:               string,
	texture_sources:    [BMAT_SLOT_COUNT]string,
	base_color_factor:  [4]f32,
	emissive_factor:    [3]f32,
	emissive_strength:  f32,
	metallic_factor:    f32,
	roughness_factor:   f32,
	occlusion_strength: f32,
	subsurface_colour:  [3]f32,
	double_sided:       bool,
	transparent:        bool,
	alpha_tested:       bool,
	alpha_to_coverage:  bool,
}

Material_Graph_Metadata :: struct {
	is_material:   bool,
	material_name: string, // owned
	// container is the optional .bmat container the material belongs to. An
	// empty value means the shared materials/materials.bmat container.
	container:     string, // owned
}

material_graph_metadata_destroy :: proc(
	meta: ^Material_Graph_Metadata,
	allocator := context.allocator,
) {
	if meta == nil do return
	if len(meta.material_name) > 0 do delete(meta.material_name, allocator)
	if len(meta.container) > 0 do delete(meta.container, allocator)
	meta^ = {}
}

// material_graph_metadata_parse reads the header kind and `material` metadata
// from a `.bgraph` text without building the graph.
material_graph_metadata_parse :: proc(
	text: string,
	allocator := context.allocator,
) -> Material_Graph_Metadata {
	meta: Material_Graph_Metadata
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
				   strings.equal_fold(kind, MATERIAL_GRAPH_KIND) {
					meta.is_material = true
				}
			}
			continue
		}
		if !strings.has_prefix(line, "meta ") do continue
		key, key_ok := pcg_graph_line_attr(line, "key")
		value, value_ok := pcg_graph_line_attr(line, "value")
		if !key_ok || !value_ok do continue
		if strings.equal_fold(key, "material") {
			if len(meta.material_name) > 0 do delete(meta.material_name, allocator)
			meta.material_name = pcg_graph_clone_unescaped(value, allocator)
		} else if strings.equal_fold(key, "container") {
			if len(meta.container) > 0 do delete(meta.container, allocator)
			meta.container = pcg_graph_clone_unescaped(value, allocator)
		}
	}
	return meta
}

// material_graph_text_is_material reports whether a `.bgraph` declares the
// generic material kind.
material_graph_text_is_material :: proc(text: string) -> bool {
	meta := material_graph_metadata_parse(text, context.temp_allocator)
	return meta.is_material
}

@(private)
material_graph_safe_stem :: proc(name: string, allocator := context.allocator) -> string {
	safe := strings.builder_make(allocator)
	i := 0
	last_sep := false
	for i < len(name) {
		c := name[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
			(c >= '0' && c <= '9') || c == '-' || c == '_'
		if ok {
			strings.write_byte(&safe, c)
			last_sep = c == '-' || c == '_'
		} else if !last_sep {
			strings.write_byte(&safe, '_')
			last_sep = true
		}
		i += 1
	}
	stem := strings.trim(strings.to_string(safe), "_")
	if len(stem) == 0 do stem = "material"
	result := strings.clone(stem, allocator)
	strings.builder_destroy(&safe)
	return result
}

// material_graph_file_name is the preferred human-readable file name for one
// imported material's graph. The caller falls back to the hashed name when a
// different material already owns the path.
material_graph_file_name :: proc(name: string, allocator := context.allocator) -> string {
	stem := material_graph_safe_stem(name, allocator)
	defer delete(stem, allocator)
	return fmt.aprintf("%s%s", stem, MATERIAL_GRAPH_EXTENSION, allocator = allocator)
}

// material_graph_hashed_file_name is the deterministic collision fallback. The
// short hash separates names that sanitize alike (or differ only by case).
material_graph_hashed_file_name :: proc(name: string, allocator := context.allocator) -> string {
	stem := material_graph_safe_stem(name, allocator)
	defer delete(stem, allocator)
	hash := u32(0x811C_9DC5)
	for k in 0 ..< len(name) {
		hash ~= u32(name[k])
		hash *= 0x0100_0193
	}
	return fmt.aprintf("%s-%08x%s", stem, hash, MATERIAL_GRAPH_EXTENSION, allocator = allocator)
}

// material_graph_relative_path returns the preferred asset-root-relative path
// for one imported material's graph.
material_graph_relative_path :: proc(name: string, allocator := context.allocator) -> string {
	file := material_graph_file_name(name, allocator)
	defer delete(file, allocator)
	return fmt.aprintf("%s/%s", MATERIAL_GRAPH_DIR, file, allocator = allocator)
}

// material_graph_hashed_relative_path is the collision fallback path.
material_graph_hashed_relative_path :: proc(name: string, allocator := context.allocator) -> string {
	file := material_graph_hashed_file_name(name, allocator)
	defer delete(file, allocator)
	return fmt.aprintf("%s/%s", MATERIAL_GRAPH_DIR, file, allocator = allocator)
}

// ---------------------------------------------------------------------------
// Writer
// ---------------------------------------------------------------------------

@(private)
MG_Wire :: struct {
	from_node: u32,
	from_port: u32,
	to_node:   u32,
	to_port:   u32,
}

@(private)
MG_Writer :: struct {
	b:         strings.Builder,
	allocator: mem.Allocator,
	next_node: u32,
	next_wire: u32,
	port_next: u32,
	wires:     [dynamic]MG_Wire,
}

@(private)
mg_writer_init :: proc(w: ^MG_Writer, allocator: mem.Allocator) {
	w.b = strings.builder_make(allocator)
	w.allocator = allocator
	w.next_node = 1
	w.next_wire = 1
	w.port_next = 1
	w.wires = make([dynamic]MG_Wire, 0, 32, allocator)
}

// mg_writer_finish returns the graph text and frees the wire scratch list. The
// returned string owns the builder buffer, so the builder is not destroyed.
@(private)
mg_writer_finish :: proc(w: ^MG_Writer) -> string {
	delete(w.wires)
	w.wires = nil
	return strings.to_string(w.b)
}

@(private)
mg_write_quoted :: proc(b: ^strings.Builder, text: string) {
	strings.write_byte(b, '"')
	for i in 0 ..< len(text) {
		c := text[i]
		switch c {
		case '\\': strings.write_string(b, "\\\\")
		case '"':  strings.write_string(b, "\\\"")
		case '\n': strings.write_string(b, "\\n")
		case '\t': strings.write_string(b, "\\t")
		case '\r': strings.write_string(b, "\\r")
		case:      strings.write_byte(b, c)
		}
	}
	strings.write_byte(b, '"')
}

@(private)
mg_write_float :: proc(b: ^strings.Builder, value: f32) {
	buf: [64]u8
	text := strconv.write_float(buf[:], f64(value), 'g', -1, 32)
	if len(text) > 0 && text[0] == '+' do text = text[1:]
	strings.write_string(b, text)
}

@(private)
mg_write_vec2 :: proc(b: ^strings.Builder, x, y: f32) {
	mg_write_float(b, x)
	strings.write_byte(b, ',')
	mg_write_float(b, y)
}

@(private)
mg_write_vec3 :: proc(b: ^strings.Builder, x, y, z: f32) {
	mg_write_float(b, x)
	strings.write_byte(b, ',')
	mg_write_float(b, y)
	strings.write_byte(b, ',')
	mg_write_float(b, z)
}

@(private)
mg_write_colour :: proc(b: ^strings.Builder, r, g, bl, a: f32) {
	mg_write_float(b, r)
	strings.write_byte(b, ',')
	mg_write_float(b, g)
	strings.write_byte(b, ',')
	mg_write_float(b, bl)
	strings.write_byte(b, ',')
	mg_write_float(b, a)
}

@(private)
mg_write_default :: proc(b: ^strings.Builder, kind: string, f: [4]f32) {
	switch kind {
	case "Vec2":   mg_write_vec2(b, f[0], f[1])
	case "Vec3":   mg_write_vec3(b, f[0], f[1], f[2])
	case "Colour": mg_write_colour(b, f[0], f[1], f[2], f[3])
	case:          mg_write_float(b, f[0])
	}
}

@(private)
MG_CHANNEL_COLOURS := [4][4]f32{
	{0.90, 0.25, 0.25, 1},
	{0.30, 0.80, 0.30, 1},
	{0.30, 0.50, 0.95, 1},
	{0.60, 0.60, 0.60, 1},
}
@(private)
MG_NORMAL_COLOUR := [4]f32{0.22, 0.30, 0.62, 1}
@(private)
MG_SPECULAR_COLOUR := [4]f32{0.88, 0.80, 0.20, 1}
@(private)
MG_ROUGHNESS_COLOUR := [4]f32{0.88, 0.88, 0.88, 1}

@(private)
mg_begin_node :: proc(w: ^MG_Writer, type_name: string, x, y: f32) -> u32 {
	id := w.next_node
	w.next_node += 1
	w.port_next = 1
	fmt.sbprintf(&w.b, "node id=%d type=", id)
	mg_write_quoted(&w.b, type_name)
	strings.write_string(&w.b, " kind=normal input_type=\"\" output_type=\"\" title=")
	mg_write_quoted(&w.b, type_name)
	strings.write_string(&w.b, " short=")
	mg_write_quoted(&w.b, type_name)
	strings.write_string(&w.b, " pos=")
	mg_write_vec2(&w.b, x, y)
	strings.write_string(&w.b, " size=0,0 collapsed=0\n")
	return id
}

@(private)
mg_write_port :: proc(
	w: ^MG_Writer,
	node: u32,
	name: string,
	direction: string,
	type: string,
	capacity: i32,
	component_of: u32,
	component: i32,
	default_kind: string,
	default_f: [4]f32,
	colour: [4]f32,
	has_colour: bool,
) -> u32 {
	id := w.port_next
	w.port_next += 1
	fmt.sbprintf(&w.b, "port node=%d id=%d name=", node, id)
	mg_write_quoted(&w.b, name)
	fmt.sbprintf(&w.b, " direction=%s port_kind=data type=", direction)
	mg_write_quoted(&w.b, type)
	fmt.sbprintf(&w.b, " capacity=%d", capacity)
	if component_of != 0 {
		fmt.sbprintf(&w.b, " component_of=%d component=%d", component_of, component)
	}
	if has_colour {
		strings.write_string(&w.b, " colour=")
		mg_write_colour(&w.b, colour[0], colour[1], colour[2], colour[3])
	}
	strings.write_string(&w.b, " visible=1 tooltip=\"\"")
	if len(default_kind) > 0 {
		strings.write_string(&w.b, " default_kind=")
		strings.write_string(&w.b, default_kind)
		strings.write_string(&w.b, " default=")
		mg_write_default(&w.b, default_kind, default_f)
	}
	strings.write_byte(&w.b, '\n')
	return id
}

@(private)
mg_input_float :: proc(w: ^MG_Writer, node: u32, name: string, value: f32) -> u32 {
	return mg_write_port(w, node, name, "Input", "float", 1, 0, 0, "Float", {value, 0, 0, 0}, {}, false)
}

@(private)
mg_input_vec2 :: proc(w: ^MG_Writer, node: u32, name: string, x, y: f32) -> u32 {
	id := mg_write_port(w, node, name, "Input", "vec2", 1, 0, 0, "Vec2", {x, y, 0, 0}, {}, false)
	mg_write_port(w, node, "X", "Input", "float", 1, id, 0, "", {}, {}, false)
	mg_write_port(w, node, "Y", "Input", "float", 1, id, 1, "", {}, {}, false)
	return id
}

@(private)
mg_input_vec3 :: proc(w: ^MG_Writer, node: u32, name: string, x, y, z: f32) -> u32 {
	id := mg_write_port(w, node, name, "Input", "vec3", 1, 0, 0, "Vec3", {x, y, z, 0}, {}, false)
	mg_write_port(w, node, "X", "Input", "float", 1, id, 0, "", {}, {}, false)
	mg_write_port(w, node, "Y", "Input", "float", 1, id, 1, "", {}, {}, false)
	mg_write_port(w, node, "Z", "Input", "float", 1, id, 2, "", {}, {}, false)
	return id
}

@(private)
mg_input_vec4 :: proc(w: ^MG_Writer, node: u32, name: string, r, g, bl, a: f32) -> u32 {
	id := mg_write_port(w, node, name, "Input", "vec4", 1, 0, 0, "Colour", {r, g, bl, a}, {}, false)
	names := [4]string{"R", "G", "B", "A"}
	for ch in 0 ..< 4 {
		mg_write_port(w, node, names[ch], "Input", "float", 1, id, i32(ch), "", {}, MG_CHANNEL_COLOURS[ch], true)
	}
	return id
}

@(private)
mg_output_float :: proc(
	w: ^MG_Writer,
	node: u32,
	name: string,
	colour := [4]f32{},
	has_colour := false,
) -> u32 {
	return mg_write_port(w, node, name, "Output", "float", -1, 0, 0, "", {}, colour, has_colour)
}

@(private)
mg_output_vec2 :: proc(w: ^MG_Writer, node: u32, name: string) -> u32 {
	id := mg_write_port(w, node, name, "Output", "vec2", -1, 0, 0, "", {}, {}, false)
	mg_write_port(w, node, "X", "Output", "float", 1, id, 0, "", {}, {}, false)
	mg_write_port(w, node, "Y", "Output", "float", 1, id, 1, "", {}, {}, false)
	return id
}

@(private)
mg_output_vec3 :: proc(
	w: ^MG_Writer,
	node: u32,
	name: string,
	colour := [4]f32{},
	has_colour := false,
) -> u32 {
	id := mg_write_port(w, node, name, "Output", "vec3", -1, 0, 0, "", {}, colour, has_colour)
	mg_write_port(w, node, "X", "Output", "float", 1, id, 0, "", {}, {}, false)
	mg_write_port(w, node, "Y", "Output", "float", 1, id, 1, "", {}, {}, false)
	mg_write_port(w, node, "Z", "Output", "float", 1, id, 2, "", {}, {}, false)
	return id
}

@(private)
mg_output_vec4 :: proc(w: ^MG_Writer, node: u32, name: string) -> u32 {
	id := mg_write_port(w, node, name, "Output", "vec4", -1, 0, 0, "", {}, {}, false)
	names := [4]string{"R", "G", "B", "A"}
	for ch in 0 ..< 4 {
		mg_write_port(w, node, names[ch], "Output", "float", 1, id, i32(ch), "", {}, MG_CHANNEL_COLOURS[ch], true)
	}
	return id
}

@(private)
mg_config_float :: proc(w: ^MG_Writer, node: u32, key: string, value: f32) {
	strings.write_string(&w.b, "config node=")
	fmt.sbprintf(&w.b, "%d key=", node)
	mg_write_quoted(&w.b, key)
	strings.write_string(&w.b, " kind=Float value=")
	mg_write_float(&w.b, value)
	strings.write_string(&w.b, " read_only=0\n")
}

@(private)
mg_config_bool :: proc(w: ^MG_Writer, node: u32, key: string, value: bool) {
	strings.write_string(&w.b, "config node=")
	fmt.sbprintf(&w.b, "%d key=", node)
	mg_write_quoted(&w.b, key)
	fmt.sbprintf(&w.b, " kind=Bool value=%d read_only=0\n", value ? 1 : 0)
}

@(private)
mg_config_colour :: proc(w: ^MG_Writer, node: u32, key: string, r, g, bl, a: f32) {
	strings.write_string(&w.b, "config node=")
	fmt.sbprintf(&w.b, "%d key=", node)
	mg_write_quoted(&w.b, key)
	strings.write_string(&w.b, " kind=Colour value=")
	mg_write_colour(&w.b, r, g, bl, a)
	strings.write_string(&w.b, " read_only=0\n")
}

@(private)
mg_config_string :: proc(w: ^MG_Writer, node: u32, key: string, value: string) {
	strings.write_string(&w.b, "config node=")
	fmt.sbprintf(&w.b, "%d key=", node)
	mg_write_quoted(&w.b, key)
	strings.write_string(&w.b, " kind=String value=")
	mg_write_quoted(&w.b, value)
	strings.write_string(&w.b, " read_only=0\n")
}

@(private)
mg_wire :: proc(w: ^MG_Writer, from_node, from_port, to_node, to_port: u32) {
	append(&w.wires, MG_Wire{from_node, from_port, to_node, to_port})
}

// ---------------------------------------------------------------------------
// Node builders
// ---------------------------------------------------------------------------

@(private)
MG_UV_Node :: struct { node, uv: u32 }

@(private)
MG_Constant_Node :: struct { node, value: u32 }

@(private)
MG_Colour_Node :: struct { node, colour: u32 }

@(private)
MG_Sampler_Node :: struct { node, uv, scale, rgba, rgb, alpha: u32 }

@(private)
MG_Normal_Map_Node :: struct { node, rgba, normal: u32 }

@(private)
MG_Split_Node :: struct { node, rgba, r, g, b, a: u32 }

@(private)
MG_Multiply_Colour_Node :: struct { node, a, b, colour: u32 }

@(private)
MG_Multiply_Node :: struct { node, a, b, result: u32 }

@(private)
MG_PBR_Output :: struct {
	node, base_colour, metallic, ao, normal, specular, roughness, porosity: u32,
	anisotropy, pom, emissive, opacity, opacity_mask, temperature: u32,
	subsurface: u32,
}

@(private)
mg_add_uv :: proc(w: ^MG_Writer, x, y: f32) -> MG_UV_Node {
	node := mg_begin_node(w, "Texture Coordinates", x, y)
	uv := mg_output_vec2(w, node, "UV")
	mg_config_float(w, node, "uv_scale", 1)
	return MG_UV_Node{node, uv}
}

@(private)
mg_add_constant :: proc(w: ^MG_Writer, x, y, value: f32) -> MG_Constant_Node {
	node := mg_begin_node(w, "Constant", x, y)
	out := mg_output_float(w, node, "Value")
	mg_config_float(w, node, "value", value)
	return MG_Constant_Node{node, out}
}

@(private)
mg_add_colour :: proc(w: ^MG_Writer, x, y, r, g, bl, a: f32) -> MG_Colour_Node {
	node := mg_begin_node(w, "Colour", x, y)
	out := mg_output_vec3(w, node, "Colour")
	mg_config_colour(w, node, "value", r, g, bl, a)
	return MG_Colour_Node{node, out}
}

@(private)
mg_clean_texture_path :: proc(path: string, allocator: mem.Allocator) -> string {
	if !strings.contains_rune(path, '\\') do return path
	cleaned, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
	return strings.clone(cleaned, allocator)
}

@(private)
mg_add_texture_sampler :: proc(w: ^MG_Writer, x, y: f32, texture: string) -> MG_Sampler_Node {
	node := mg_begin_node(w, "Texture Sampler", x, y)
	uv := mg_input_vec2(w, node, "UV", 0, 0)
	scale := mg_input_float(w, node, "Scale", 1)
	rgba := mg_output_vec4(w, node, "RGBA")
	rgb := mg_output_vec3(w, node, "RGB")
	alpha := mg_output_float(w, node, "A", MG_CHANNEL_COLOURS[3], true)
	path := mg_clean_texture_path(texture, w.allocator)
	if path != texture {
		defer delete(path, w.allocator)
		mg_config_string(w, node, "Texture", path)
	} else {
		mg_config_string(w, node, "Texture", path)
	}
	mg_config_bool(w, node, "virtual", false)
	return MG_Sampler_Node{node, uv, scale, rgba, rgb, alpha}
}

@(private)
mg_add_normal_map :: proc(w: ^MG_Writer, x, y: f32) -> MG_Normal_Map_Node {
	node := mg_begin_node(w, "Normal Map", x, y)
	rgba := mg_input_vec4(w, node, "RGBA", 0, 0, 0, 0)
	normal := mg_output_vec3(w, node, "Normal", MG_NORMAL_COLOUR, true)
	return MG_Normal_Map_Node{node, rgba, normal}
}

@(private)
mg_add_split_rgba :: proc(w: ^MG_Writer, x, y: f32) -> MG_Split_Node {
	node := mg_begin_node(w, "Split RGBA", x, y)
	rgba := mg_input_vec4(w, node, "RGBA", 0, 0, 0, 0)
	r := mg_output_float(w, node, "R", MG_CHANNEL_COLOURS[0], true)
	g := mg_output_float(w, node, "G", MG_CHANNEL_COLOURS[1], true)
	b := mg_output_float(w, node, "B", MG_CHANNEL_COLOURS[2], true)
	a := mg_output_float(w, node, "A", MG_CHANNEL_COLOURS[3], true)
	return MG_Split_Node{node, rgba, r, g, b, a}
}

@(private)
mg_add_multiply_colour :: proc(w: ^MG_Writer, x, y: f32) -> MG_Multiply_Colour_Node {
	node := mg_begin_node(w, "Multiply Colour", x, y)
	a := mg_input_vec3(w, node, "A", 1, 1, 1)
	b := mg_input_vec3(w, node, "B", 1, 1, 1)
	out := mg_output_vec3(w, node, "Colour")
	return MG_Multiply_Colour_Node{node, a, b, out}
}

@(private)
mg_add_multiply :: proc(w: ^MG_Writer, x, y: f32) -> MG_Multiply_Node {
	node := mg_begin_node(w, "Multiply", x, y)
	a := mg_input_float(w, node, "A", 1)
	b := mg_input_float(w, node, "B", 1)
	out := mg_output_float(w, node, "Result")
	return MG_Multiply_Node{node, a, b, out}
}

@(private)
mg_add_pbr_output :: proc(
	w: ^MG_Writer,
	x, y: f32,
	double_sided, transparent: bool,
) -> MG_PBR_Output {
	node := mg_begin_node(w, MATERIAL_GRAPH_OUTPUT_TYPE, x, y)
	base_colour := mg_input_vec3(w, node, "Base Colour", 0.8, 0.8, 0.8)
	metallic := mg_input_float(w, node, "Metallic", 0)
	ao := mg_input_float(w, node, "AO", 1)
	normal := mg_write_port(
		w, node, "Normal Tangent", "Input", "vec3", 1, 0, 0, "Vec3", {0, 0, 1, 0},
		MG_NORMAL_COLOUR, true,
	)
	mg_write_port(w, node, "X", "Input", "float", 1, normal, 0, "", {}, {}, false)
	mg_write_port(w, node, "Y", "Input", "float", 1, normal, 1, "", {}, {}, false)
	mg_write_port(w, node, "Z", "Input", "float", 1, normal, 2, "", {}, {}, false)
	specular := mg_write_port(
		w, node, "Specular", "Input", "float", 1, 0, 0, "Float", {0.5, 0, 0, 0},
		MG_SPECULAR_COLOUR, true,
	)
	roughness := mg_write_port(
		w, node, "Roughness", "Input", "float", 1, 0, 0, "Float", {0.8, 0, 0, 0},
		MG_ROUGHNESS_COLOUR, true,
	)
	porosity := mg_input_float(w, node, "Porosity", 0)
	anisotropy := mg_input_float(w, node, "Anisotropy", 0)
	pom := mg_input_float(w, node, "POM/SPOM", 0)
	emissive := mg_input_vec3(w, node, "Emissive Colour", 0, 0, 0)
	opacity := mg_input_float(w, node, "Opacity", 1)
	opacity_mask := mg_input_float(w, node, "Opacity Mask", 1)
	temperature := mg_input_float(w, node, "Temperature", 0.34)
	subsurface := mg_input_vec3(w, node, "Subsurface Colour", 0, 0, 0)
	mg_config_bool(w, node, "spom", false)
	mg_config_float(w, node, "POM Depth", 0.04)
	mg_config_bool(w, node, "Triplanar", false)
	mg_config_float(w, node, "Alpha Cutoff", 0.5)
	mg_config_bool(w, node, "Double Sided", double_sided)
	mg_config_bool(w, node, "Transparent", transparent)
	return MG_PBR_Output{
		node = node,
		base_colour = base_colour,
		metallic = metallic,
		ao = ao,
		normal = normal,
		specular = specular,
		roughness = roughness,
		porosity = porosity,
		anisotropy = anisotropy,
		pom = pom,
		emissive = emissive,
		opacity = opacity,
		opacity_mask = opacity_mask,
		temperature = temperature,
		subsurface = subsurface,
	}
}

// The generated file declares the node types it uses so CalcUI loads it
// without "type missing" warnings even into an empty catalog, while matching the
// editor catalog's metadata so merging it back updates nothing.
@(private)
MG_TYPE_DECLS := [?]struct {
	name, category, description: string,
}{
	{"Texture Coordinates", "Input", "The terrain UVs, scaled"},
	{"Colour", "Input", "A constant linear colour"},
	{"Constant", "Input", "A constant scalar"},
	{"Texture Sampler", "Texture", "Samples one texture and outputs RGBA, RGB and A"},
	{"Split RGBA", "Texture", "Extracts the four channels of an RGBA sample"},
	{"Normal Map", "Texture", "Decodes an RGBA normal map to a tangent-space normal"},
	{"Multiply", "Math", "A * B"},
	{"Multiply Colour", "Math", "Colour A * Colour B"},
	{MATERIAL_GRAPH_OUTPUT_TYPE, "Output", "A regular PBR material output"},
}

// material_graph_build_text renders one imported material as `.bgraph` text.
material_graph_build_text :: proc(
	src: Material_Graph_Source,
	allocator := context.allocator,
) -> string {
	w: MG_Writer
	mg_writer_init(&w, allocator)

	fmt.sbprintf(&w.b, "graph version=1 kind=")
	mg_write_quoted(&w.b, MATERIAL_GRAPH_KIND)
	strings.write_byte(&w.b, '\n')
	strings.write_string(&w.b, "meta key=\"material\" value=")
	mg_write_quoted(&w.b, src.name)
	strings.write_byte(&w.b, '\n')
	strings.write_string(&w.b, "meta key=\"alpha_mode\" value=")
	mg_write_quoted(&w.b, src.alpha_tested ? "MASK" : (src.transparent ? "BLEND" : "OPAQUE"))
	strings.write_byte(&w.b, '\n')
	strings.write_string(&w.b, "meta key=\"alpha_to_coverage\" value=")
	mg_write_quoted(&w.b, src.alpha_to_coverage ? "1" : "0")
	strings.write_byte(&w.b, '\n')
	strings.write_string(&w.b, "kind name=\"Material\" description=\"PBR material dataflow\" execution=0 allowed=\"\"\n")
	for decl in MG_TYPE_DECLS {
		strings.write_string(&w.b, "type name=")
		mg_write_quoted(&w.b, decl.name)
		strings.write_string(&w.b, " category=")
		mg_write_quoted(&w.b, decl.category)
		strings.write_string(&w.b, " description=")
		mg_write_quoted(&w.b, decl.description)
		strings.write_string(
			&w.b,
			" default_size=0,0 min_size=96,40 max_size=1200,1200 resizable=0 collapsible=0 add_inputs=0 add_outputs=0 max_inputs=0 max_outputs=0 input_type=\"\" output_type=\"\" input_prefix=\"\" output_prefix=\"\"\n",
		)
	}

	base_tex := src.texture_sources[BMAT_SLOT_BASE_COLOR]
	normal_tex := src.texture_sources[BMAT_SLOT_NORMAL]
	mr_tex := src.texture_sources[BMAT_SLOT_METALLIC_ROUGHNESS]
	metallic_tex := src.texture_sources[BMAT_SLOT_METALLIC]
	roughness_tex := src.texture_sources[BMAT_SLOT_ROUGHNESS]
	emissive_tex := src.texture_sources[BMAT_SLOT_EMISSIVE]
	occlusion_tex := src.texture_sources[BMAT_SLOT_OCCLUSION]

	has_any_texture := len(base_tex) > 0 || len(normal_tex) > 0 || len(mr_tex) > 0 ||
		len(metallic_tex) > 0 || len(roughness_tex) > 0 ||
		len(emissive_tex) > 0 || len(occlusion_tex) > 0

	uv: MG_UV_Node
	has_uv := false
	if has_any_texture {
		uv = mg_add_uv(&w, 40, 80)
		has_uv = true
	}

	out := mg_add_pbr_output(&w, 1120, 120, src.double_sided, src.transparent)

	// Base colour: texture RGB * factor, or just the factor.
	base_r := src.base_color_factor[0]
	base_g := src.base_color_factor[1]
	base_b := src.base_color_factor[2]
	base_a := src.base_color_factor[3]
	base_sampler: MG_Sampler_Node
	has_base_sampler := len(base_tex) > 0
	if has_base_sampler {
		base_sampler = mg_add_texture_sampler(&w, 240, 20, base_tex)
		if has_uv do mg_wire(&w, uv.node, uv.uv, base_sampler.node, base_sampler.uv)
	}
	base_factor := mg_add_colour(&w, 520, 20, base_r, base_g, base_b, base_a)
	if has_base_sampler {
		mul := mg_add_multiply_colour(&w, 800, 20)
		mg_wire(&w, base_sampler.node, base_sampler.rgb, mul.node, mul.a)
		mg_wire(&w, base_factor.node, base_factor.colour, mul.node, mul.b)
		mg_wire(&w, mul.node, mul.colour, out.node, out.base_colour)
	} else {
		mg_wire(&w, base_factor.node, base_factor.colour, out.node, out.base_colour)
	}

	// Alpha: MASK uses the opacity-mask threshold, BLEND uses opacity.
	if src.alpha_tested || src.transparent {
		alpha_src_node: u32
		alpha_src_port: u32
		have_alpha := false
		if has_base_sampler {
			alpha_src_node = base_sampler.node
			alpha_src_port = base_sampler.alpha
			have_alpha = true
		} else {
			c := mg_add_constant(&w, 520, 280, base_a)
			alpha_src_node = c.node
			alpha_src_port = c.value
			have_alpha = true
		}
		if have_alpha {
			target_node := out.node
			target_port := src.alpha_tested ? out.opacity_mask : out.opacity
			if has_base_sampler && abs(base_a - 1) > 1e-6 {
				factor := mg_add_constant(&w, 800, 260, base_a)
				mul := mg_add_multiply(&w, 940, 240)
				mg_wire(&w, alpha_src_node, alpha_src_port, mul.node, mul.a)
				mg_wire(&w, factor.node, factor.value, mul.node, mul.b)
				alpha_src_node = mul.node
				alpha_src_port = mul.result
			}
			mg_wire(&w, alpha_src_node, alpha_src_port, target_node, target_port)
		}
	}

	// Normal map.
	if len(normal_tex) > 0 {
		sampler := mg_add_texture_sampler(&w, 240, 300, normal_tex)
		if has_uv do mg_wire(&w, uv.node, uv.uv, sampler.node, sampler.uv)
		normal := mg_add_normal_map(&w, 520, 300)
		mg_wire(&w, sampler.node, sampler.rgba, normal.node, normal.rgba)
		mg_wire(&w, normal.node, normal.normal, out.node, out.normal)
	}

	// Metallic (B) and roughness (G) from a packed glTF map, separate maps, or constants.
	if len(mr_tex) > 0 {
		sampler := mg_add_texture_sampler(&w, 240, 560, mr_tex)
		if has_uv do mg_wire(&w, uv.node, uv.uv, sampler.node, sampler.uv)
		split := mg_add_split_rgba(&w, 520, 560)
		mg_wire(&w, sampler.node, sampler.rgba, split.node, split.rgba)
		if abs(src.metallic_factor - 1) > 1e-6 {
			factor := mg_add_constant(&w, 760, 660, src.metallic_factor)
			mul := mg_add_multiply(&w, 920, 650)
			mg_wire(&w, split.node, split.b, mul.node, mul.a)
			mg_wire(&w, factor.node, factor.value, mul.node, mul.b)
			mg_wire(&w, mul.node, mul.result, out.node, out.metallic)
		} else {
			mg_wire(&w, split.node, split.b, out.node, out.metallic)
		}
		if abs(src.roughness_factor - 1) > 1e-6 {
			factor := mg_add_constant(&w, 760, 760, src.roughness_factor)
			mul := mg_add_multiply(&w, 920, 750)
			mg_wire(&w, split.node, split.g, mul.node, mul.a)
			mg_wire(&w, factor.node, factor.value, mul.node, mul.b)
			mg_wire(&w, mul.node, mul.result, out.node, out.roughness)
		} else {
			mg_wire(&w, split.node, split.g, out.node, out.roughness)
		}
	} else {
		if len(metallic_tex) > 0 {
			sampler := mg_add_texture_sampler(&w, 240, 560, metallic_tex)
			if has_uv do mg_wire(&w, uv.node, uv.uv, sampler.node, sampler.uv)
			split := mg_add_split_rgba(&w, 520, 560)
			mg_wire(&w, sampler.node, sampler.rgba, split.node, split.rgba)
			if abs(src.metallic_factor - 1) > 1e-6 {
				factor := mg_add_constant(&w, 760, 660, src.metallic_factor)
				mul := mg_add_multiply(&w, 920, 650)
				mg_wire(&w, split.node, split.b, mul.node, mul.a)
				mg_wire(&w, factor.node, factor.value, mul.node, mul.b)
				mg_wire(&w, mul.node, mul.result, out.node, out.metallic)
			} else {
				mg_wire(&w, split.node, split.b, out.node, out.metallic)
			}
		} else {
			metallic := mg_add_constant(&w, 520, 500, src.metallic_factor)
			mg_wire(&w, metallic.node, metallic.value, out.node, out.metallic)
		}
		if len(roughness_tex) > 0 {
			sampler := mg_add_texture_sampler(&w, 240, 680, roughness_tex)
			if has_uv do mg_wire(&w, uv.node, uv.uv, sampler.node, sampler.uv)
			split := mg_add_split_rgba(&w, 520, 680)
			mg_wire(&w, sampler.node, sampler.rgba, split.node, split.rgba)
			if abs(src.roughness_factor - 1) > 1e-6 {
				factor := mg_add_constant(&w, 760, 780, src.roughness_factor)
				mul := mg_add_multiply(&w, 920, 770)
				mg_wire(&w, split.node, split.g, mul.node, mul.a)
				mg_wire(&w, factor.node, factor.value, mul.node, mul.b)
				mg_wire(&w, mul.node, mul.result, out.node, out.roughness)
			} else {
				mg_wire(&w, split.node, split.g, out.node, out.roughness)
			}
		} else {
			roughness := mg_add_constant(&w, 520, 600, src.roughness_factor)
			mg_wire(&w, roughness.node, roughness.value, out.node, out.roughness)
		}
	}

	// Occlusion: glTF's occlusion map red channel scaled by occlusion strength.
	if len(occlusion_tex) > 0 {
		sampler := mg_add_texture_sampler(&w, 240, 860, occlusion_tex)
		if has_uv do mg_wire(&w, uv.node, uv.uv, sampler.node, sampler.uv)
		split := mg_add_split_rgba(&w, 520, 860)
		mg_wire(&w, sampler.node, sampler.rgba, split.node, split.rgba)
		if abs(src.occlusion_strength - 1) > 1e-6 {
			factor := mg_add_constant(&w, 760, 920, src.occlusion_strength)
			mul := mg_add_multiply(&w, 920, 910)
			mg_wire(&w, split.node, split.r, mul.node, mul.a)
			mg_wire(&w, factor.node, factor.value, mul.node, mul.b)
			mg_wire(&w, mul.node, mul.result, out.node, out.ao)
		} else {
			mg_wire(&w, split.node, split.r, out.node, out.ao)
		}
	}

	// Emissive: texture RGB * factor * strength, or a constant colour.
	emissive_r := src.emissive_factor[0] * src.emissive_strength
	emissive_g := src.emissive_factor[1] * src.emissive_strength
	emissive_b := src.emissive_factor[2] * src.emissive_strength
	has_emissive_factor := abs(emissive_r) > 1e-6 || abs(emissive_g) > 1e-6 || abs(emissive_b) > 1e-6
	if len(emissive_tex) > 0 {
		sampler := mg_add_texture_sampler(&w, 240, 1120, emissive_tex)
		if has_uv do mg_wire(&w, uv.node, uv.uv, sampler.node, sampler.uv)
		factor := mg_add_colour(&w, 520, 1180, emissive_r, emissive_g, emissive_b, 1)
		mul := mg_add_multiply_colour(&w, 800, 1120)
		mg_wire(&w, sampler.node, sampler.rgb, mul.node, mul.a)
		mg_wire(&w, factor.node, factor.colour, mul.node, mul.b)
		mg_wire(&w, mul.node, mul.colour, out.node, out.emissive)
	} else if has_emissive_factor {
		emissive := mg_add_colour(&w, 520, 1240, emissive_r, emissive_g, emissive_b, 1)
		mg_wire(&w, emissive.node, emissive.colour, out.node, out.emissive)
	}

	// Subsurface: a constant thin-surface transmission tint (0 = off).
	if abs(src.subsurface_colour[0]) > 1e-6 || abs(src.subsurface_colour[1]) > 1e-6 ||
	   abs(src.subsurface_colour[2]) > 1e-6 {
		sss := mg_add_colour(
			&w, 520, 1360,
			src.subsurface_colour[0], src.subsurface_colour[1], src.subsurface_colour[2], 1,
		)
		mg_wire(&w, sss.node, sss.colour, out.node, out.subsurface)
	}

	for wire in w.wires {
		fmt.sbprintf(
			&w.b, "wire id=%d from_node=%d from_port=%d to_node=%d to_port=%d\n",
			w.next_wire, wire.from_node, wire.from_port, wire.to_node, wire.to_port,
		)
		w.next_wire += 1
	}
	return mg_writer_finish(&w)
}
