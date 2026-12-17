// Tool-local `.bspecies` species preset serialization. Species files use the
// shared asset container envelope so future additive sections stay readable by
// older builds; they are never read by the runtime, the level or PCG.
package BF_Foliage

import "core:mem"
import "core:os"
import "core:strings"

import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"

FOLIAGE_FILE_MAGIC :: [4]u8{'B', 'S', 'P', 'C'}
FOLIAGE_FILE_VERSION_MAJOR :: u32(1)
FOLIAGE_FILE_VERSION :: u32(FOLIAGE_FILE_VERSION_MAJOR << 24)

FOLIAGE_SECTION_DOC       :: u32(1)
FOLIAGE_SECTION_TRUNK     :: u32(2)
FOLIAGE_SECTION_ROOTS     :: u32(3)
FOLIAGE_SECTION_BRANCHES  :: u32(4)
FOLIAGE_SECTION_FOLIAGE   :: u32(5)
FOLIAGE_SECTION_OUTPUT    :: u32(6)
FOLIAGE_SECTION_LOD       :: u32(7)
FOLIAGE_SECTION_ANIMATION :: u32(8)
FOLIAGE_SECTION_COLLISION :: u32(9)
FOLIAGE_SECTION_LIMITS    :: u32(10)
FOLIAGE_SECTION_MATERIALS :: u32(11)
FOLIAGE_SECTION_PARTS     :: u32(12)
FOLIAGE_SECTION_VARIATION :: u32(13)
FOLIAGE_SECTION_MODULAR   :: u32(14)
FOLIAGE_SECTION_CONSTRAINTS :: u32(15)

FOLIAGE_FILE_MAX_STRING :: u32(1 << 20)
FOLIAGE_FILE_MAX_LODS :: u32(4)

@(private)
FOLIAGE_SECTION_BUFFER :: struct {
	id:   u32,
	data: [dynamic]u8,
}

@(private)
FOLIAGE_WRITER :: struct {
	buf: [dynamic]u8,
	allocator: mem.Allocator,
}

@(private)
foliage_writer_u8 :: proc(w: ^FOLIAGE_WRITER, value: u8) {
	append(&w.buf, value)
}

@(private)
foliage_writer_bool :: proc(w: ^FOLIAGE_WRITER, value: bool) {
	foliage_writer_u8(w, value ? 1 : 0)
}

@(private)
foliage_writer_u32 :: proc(w: ^FOLIAGE_WRITER, value: u32) {
	for shift in 0 ..< 4 do append(&w.buf, u8(value >> u32(shift * 8)))
}

@(private)
foliage_writer_u64 :: proc(w: ^FOLIAGE_WRITER, value: u64) {
	for shift in 0 ..< 8 do append(&w.buf, u8(value >> u32(shift * 8)))
}

@(private)
foliage_writer_f32 :: proc(w: ^FOLIAGE_WRITER, value: f32) {
	foliage_writer_u32(w, transmute(u32)value)
}

@(private)
foliage_writer_string :: proc(w: ^FOLIAGE_WRITER, value: string) {
	foliage_writer_u32(w, u32(len(value)))
	for i in 0 ..< len(value) do append(&w.buf, value[i])
}

@(private)
foliage_writer_curve :: proc(w: ^FOLIAGE_WRITER, curve: ^Foliage_Curve) {
	for i in 0 ..< FOLIAGE_CURVE_POINTS do foliage_writer_f32(w, curve.points[i])
}

@(private)
FOLIAGE_READER :: struct {
	data:   []u8,
	offset: int,
	ok:     bool,
}

@(private)
foliage_reader_u8 :: proc(r: ^FOLIAGE_READER) -> u8 {
	if !r.ok || r.offset >= len(r.data) {
		r.ok = false
		return 0
	}
	value := r.data[r.offset]
	r.offset += 1
	return value
}

@(private)
foliage_reader_bool :: proc(r: ^FOLIAGE_READER) -> bool {
	return foliage_reader_u8(r) != 0
}

@(private)
foliage_reader_u32 :: proc(r: ^FOLIAGE_READER) -> u32 {
	if !r.ok || r.offset + 4 > len(r.data) {
		r.ok = false
		return 0
	}
	value: u32
	for i in 0 ..< 4 do value |= u32(r.data[r.offset + i]) << u32(i * 8)
	r.offset += 4
	return value
}

@(private)
foliage_reader_u64 :: proc(r: ^FOLIAGE_READER) -> u64 {
	if !r.ok || r.offset + 8 > len(r.data) {
		r.ok = false
		return 0
	}
	value: u64
	for i in 0 ..< 8 do value |= u64(r.data[r.offset + i]) << u64(i * 8)
	r.offset += 8
	return value
}

@(private)
foliage_reader_f32 :: proc(r: ^FOLIAGE_READER) -> f32 {
	return transmute(f32)foliage_reader_u32(r)
}

@(private)
foliage_reader_string :: proc(r: ^FOLIAGE_READER, allocator: mem.Allocator) -> string {
	length := foliage_reader_u32(r)
	if !r.ok || length > FOLIAGE_FILE_MAX_STRING || r.offset + int(length) > len(r.data) {
		r.ok = false
		return ""
	}
	out := strings.clone(string(r.data[r.offset:r.offset + int(length)]), allocator)
	r.offset += int(length)
	return out
}

@(private)
foliage_reader_curve :: proc(r: ^FOLIAGE_READER) -> Foliage_Curve {
	curve: Foliage_Curve
	for i in 0 ..< FOLIAGE_CURVE_POINTS do curve.points[i] = foliage_reader_f32(r)
	return curve
}

@(private)
foliage_writer_section :: proc(
	sections: ^[dynamic]FOLIAGE_SECTION_BUFFER,
	id: u32,
	writer: ^FOLIAGE_WRITER,
) {
	append(sections, FOLIAGE_SECTION_BUFFER{id = id, data = writer.buf})
	writer.buf = nil
}

@(private)
foliage_reader_section :: proc(container: ^formats.Container, id: u32) -> FOLIAGE_READER {
	data := formats.container_section(container, id)
	if data == nil do return FOLIAGE_READER{data = nil, ok = false}
	return FOLIAGE_READER{data = data, ok = true}
}

foliage_species_save :: proc(
	path: string,
	species: ^Foliage_Species,
	allocator: mem.Allocator = context.allocator,
) -> bool {
	if len(path) == 0 || species == nil do return false
	if species.schema_version == 0 || species.schema_version > FOLIAGE_SPECIES_SCHEMA_VERSION do return false

	sections: [dynamic]FOLIAGE_SECTION_BUFFER
	defer {
		for &section in sections do delete(section.data)
		delete(sections)
	}

	{
		w: FOLIAGE_WRITER
		id := u128(species.id)
		foliage_writer_u32(&w, FOLIAGE_SPECIES_SCHEMA_VERSION)
		foliage_writer_u64(&w, u64(id))
		foliage_writer_u64(&w, u64(id >> 64))
		foliage_writer_u8(&w, u8(species.generator))
		foliage_writer_u32(&w, species.generator_version)
		foliage_writer_u64(&w, species.seed)
		foliage_writer_u8(&w, u8(species.seed_policy))
		foliage_writer_string(&w, species.name)
		foliage_writer_section(&sections, FOLIAGE_SECTION_DOC, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_f32(&w, species.trunk.height)
		foliage_writer_f32(&w, species.trunk.radius)
		foliage_writer_f32(&w, species.trunk.taper)
		foliage_writer_f32(&w, species.trunk.lean[0])
		foliage_writer_f32(&w, species.trunk.lean[1])
		foliage_writer_f32(&w, species.trunk.curvature)
		foliage_writer_u32(&w, species.trunk.segments)
		foliage_writer_u32(&w, species.trunk.stem_count)
		foliage_writer_curve(&w, &species.trunk.radius_curve)
		foliage_writer_f32(&w, species.trunk.stem_height_variation)
		foliage_writer_section(&sections, FOLIAGE_SECTION_TRUNK, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_bool(&w, species.roots.enabled)
		foliage_writer_u32(&w, species.roots.count)
		foliage_writer_f32(&w, species.roots.length)
		foliage_writer_f32(&w, species.roots.radius)
		foliage_writer_f32(&w, species.roots.flare)
		foliage_writer_f32(&w, species.roots.spread)
		foliage_writer_u32(&w, species.roots.segments)
		foliage_writer_f32(&w, species.roots.length_variation)
		foliage_writer_f32(&w, species.roots.curl)
		foliage_writer_f32(&w, species.roots.droop)
		foliage_writer_section(&sections, FOLIAGE_SECTION_ROOTS, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u32(&w, species.branches.levels)
		foliage_writer_u32(&w, species.branches.count)
		foliage_writer_f32(&w, species.branches.whorl_spacing)
		foliage_writer_f32(&w, species.branches.start_height)
		foliage_writer_f32(&w, species.branches.angle_deg)
		foliage_writer_f32(&w, species.branches.length_ratio)
		foliage_writer_f32(&w, species.branches.taper)
		foliage_writer_f32(&w, species.branches.curl)
		foliage_writer_f32(&w, species.branches.length_variation)
		foliage_writer_f32(&w, species.branches.angle_variation)
		foliage_writer_u32(&w, species.branches.segments)
		foliage_writer_curve(&w, &species.branches.length_curve)
		foliage_writer_curve(&w, &species.branches.angle_curve)
		foliage_writer_curve(&w, &species.branches.curl_curve)
		foliage_writer_curve(&w, &species.branches.droop_curve)
		foliage_writer_curve(&w, &species.branches.radius_curve)
		foliage_writer_f32(&w, species.branches.droop)
		foliage_writer_f32(&w, species.branches.gravity)
		foliage_writer_f32(&w, species.branches.twist)
		foliage_writer_f32(&w, species.branches.up_bias)
		foliage_writer_f32(&w, species.branches.start_radius_ratio)
		foliage_writer_f32(&w, species.branches.child_radius_ratio)
		foliage_writer_f32(&w, species.branches.prune_interior)
		foliage_writer_f32(&w, species.branches.split_probability)
		foliage_writer_f32(&w, species.branches.min_separation)
		foliage_writer_f32(&w, species.branches.collision_avoidance)
		foliage_writer_f32(&w, species.branches.light_bias)
		foliage_writer_section(&sections, FOLIAGE_SECTION_BRANCHES, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u8(&w, u8(species.foliage.representation))
		foliage_writer_f32(&w, species.foliage.density)
		foliage_writer_u32(&w, species.foliage.cluster_size)
		foliage_writer_f32(&w, species.foliage.leaf_size)
		foliage_writer_f32(&w, species.foliage.card_size)
		foliage_writer_u32(&w, species.foliage.cards_per_cluster)
		foliage_writer_u32(&w, species.foliage.start_depth)
		foliage_writer_f32(&w, species.foliage.droop)
		foliage_writer_f32(&w, species.foliage.color[0])
		foliage_writer_f32(&w, species.foliage.color[1])
		foliage_writer_f32(&w, species.foliage.color[2])
		foliage_writer_curve(&w, &species.foliage.droop_curve)
		foliage_writer_curve(&w, &species.foliage.size_curve)
		foliage_writer_f32(&w, species.foliage.leaf_width)
		foliage_writer_f32(&w, species.foliage.leaf_size_variation)
		foliage_writer_f32(&w, species.foliage.card_size_variation)
		foliage_writer_f32(&w, species.foliage.card_aspect)
		foliage_writer_f32(&w, species.foliage.card_tilt)
		foliage_writer_f32(&w, species.foliage.rotation_jitter)
		foliage_writer_f32(&w, species.foliage.terminal_density)
		foliage_writer_section(&sections, FOLIAGE_SECTION_FOLIAGE, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u8(&w, u8(species.output.kind))
		foliage_writer_string(&w, species.output.name)
		foliage_writer_string(&w, species.output.material_source)
		foliage_writer_bool(&w, species.output.write_lods)
		foliage_writer_bool(&w, species.output.write_collision)
		foliage_writer_section(&sections, FOLIAGE_SECTION_OUTPUT, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u32(&w, species.lod.count)
		for i in 0 ..< FOLIAGE_MAX_LODS {
			foliage_writer_f32(&w, species.lod.distances[i])
		}
		foliage_writer_section(&sections, FOLIAGE_SECTION_LOD, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_bool(&w, species.animation.enabled)
		foliage_writer_f32(&w, species.animation.sway_amplitude)
		foliage_writer_f32(&w, species.animation.sway_speed)
		foliage_writer_u32(&w, species.animation.bone_limit)
		foliage_writer_u32(&w, species.animation.clip_frames)
		foliage_writer_section(&sections, FOLIAGE_SECTION_ANIMATION, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_bool(&w, species.constraints.enabled)
		foliage_writer_u8(&w, u8(species.constraints.bone_style))
		foliage_writer_f32(&w, species.constraints.stiffness)
		foliage_writer_f32(&w, species.constraints.damping)
		foliage_writer_f32(&w, species.constraints.bend_limit_deg)
		foliage_writer_f32(&w, species.constraints.twist_limit_deg)
		foliage_writer_f32(&w, species.constraints.radial_scalar)
		foliage_writer_f32(&w, species.constraints.length_scalar)
		foliage_writer_f32(&w, species.constraints.density)
		foliage_writer_f32(&w, species.constraints.breakable_chance)
		foliage_writer_section(&sections, FOLIAGE_SECTION_CONSTRAINTS, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_bool(&w, species.parts.separate_trunk_branches)
		foliage_writer_u8(&w, u8(species.parts.trunk_reuse.kind))
		foliage_writer_string(&w, species.parts.trunk_reuse.source)
		foliage_writer_u8(&w, u8(species.parts.branch_reuse.kind))
		foliage_writer_string(&w, species.parts.branch_reuse.source)
		foliage_writer_section(&sections, FOLIAGE_SECTION_PARTS, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_bool(&w, species.collision.enabled)
		foliage_writer_f32(&w, species.collision.capsule_radius)
		foliage_writer_f32(&w, species.collision.capsule_height)
		foliage_writer_section(&sections, FOLIAGE_SECTION_COLLISION, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u32(&w, species.limits.max_depth)
		foliage_writer_u32(&w, species.limits.max_segments)
		foliage_writer_u32(&w, species.limits.max_branches)
		foliage_writer_u32(&w, species.limits.max_leaves)
		foliage_writer_u32(&w, species.limits.max_vertices)
		foliage_writer_u32(&w, species.limits.max_triangles)
		foliage_writer_section(&sections, FOLIAGE_SECTION_LIMITS, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u32(&w, u32(len(species.materials)))
		for &ref in species.materials {
			foliage_writer_u8(&w, u8(ref.kind))
			foliage_writer_string(&w, ref.source)
		}
		foliage_writer_section(&sections, FOLIAGE_SECTION_MATERIALS, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u32(&w, species.variation.count)
		foliage_writer_f32(&w, species.variation.spread)
		foliage_writer_u64(&w, transmute(u64)species.variation.locks)
		foliage_writer_section(&sections, FOLIAGE_SECTION_VARIATION, &w)
	}
	{
		w: FOLIAGE_WRITER
		foliage_writer_u32(&w, u32(len(species.modular.attachments)))
		for &att in species.modular.attachments {
			foliage_writer_bool(&w, att.enabled)
			foliage_writer_u8(&w, u8(att.socket_kind))
			foliage_writer_string(&w, att.socket_name)
			foliage_writer_u8(&w, u8(att.asset.kind))
			foliage_writer_string(&w, att.asset.source)
			foliage_writer_bool(&w, att.replace_procedural)
			foliage_writer_f32(&w, att.scale)
		}
		foliage_writer_section(&sections, FOLIAGE_SECTION_MODULAR, &w)
	}

	container_sections := make([]formats.Container_Section_Data, len(sections), allocator)
	defer delete(container_sections, allocator)
	for section, index in sections {
		container_sections[index] = {id = section.id, data = section.data[:]}
	}
	return formats.container_write_file(
		path,
		FOLIAGE_FILE_MAGIC,
		FOLIAGE_FILE_VERSION,
		0,
		container_sections,
		allocator,
	)
}

foliage_species_load :: proc(
	path: string,
	allocator: mem.Allocator = context.allocator,
) -> (species: Foliage_Species, ok: bool) {
	if len(path) == 0 do return {}, false
	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil do return {}, false
	defer delete(data, allocator)

	container, parsed := formats.container_parse(data, FOLIAGE_FILE_MAGIC, allocator)
	if !parsed do return {}, false
	defer formats.container_destroy(&container, allocator)
	if formats.container_version_major(container.header.version) != FOLIAGE_FILE_VERSION_MAJOR {
		return {}, false
	}

	doc := foliage_reader_section(&container, FOLIAGE_SECTION_DOC)
	if !doc.ok do return {}, false
	schema_version := foliage_reader_u32(&doc)
	if !doc.ok || schema_version == 0 || schema_version > FOLIAGE_SPECIES_SCHEMA_VERSION {
		return {}, false
	}
	id_lo := foliage_reader_u64(&doc)
	id_hi := foliage_reader_u64(&doc)
	profile_index := foliage_reader_u8(&doc)
	generator_version := foliage_reader_u32(&doc)
	seed := foliage_reader_u64(&doc)
	seed_policy_u8 := foliage_reader_u8(&doc)
	name := foliage_reader_string(&doc, allocator)
	if !doc.ok || int(profile_index) >= FOLIAGE_PROFILE_COUNT || seed_policy_u8 > u8(Foliage_Seed_Policy.Vary) {
		if len(name) > 0 do delete(name, allocator)
		return {}, false
	}

	species = foliage_species_default(Foliage_Profile(profile_index), allocator)
	if len(species.name) > 0 do delete(species.name, allocator)
	species.name = name
	species.id = CoreEditor.Level_Object_ID((u128(id_hi) << 64) | u128(id_lo))
	species.schema_version = schema_version
	species.generator = Foliage_Profile(profile_index)
	species.generator_version = generator_version
	species.seed = seed
	species.seed_policy = Foliage_Seed_Policy(seed_policy_u8)

	parse_failed := false

	if r := foliage_reader_section(&container, FOLIAGE_SECTION_TRUNK); r.ok {
		species.trunk.height = foliage_reader_f32(&r)
		species.trunk.radius = foliage_reader_f32(&r)
		species.trunk.taper = foliage_reader_f32(&r)
		species.trunk.lean[0] = foliage_reader_f32(&r)
		species.trunk.lean[1] = foliage_reader_f32(&r)
		species.trunk.curvature = foliage_reader_f32(&r)
		species.trunk.segments = foliage_reader_u32(&r)
		species.trunk.stem_count = foliage_reader_u32(&r)
		if !r.ok do parse_failed = true
		if !parse_failed && schema_version >= 4 {
			species.trunk.radius_curve = foliage_reader_curve(&r)
			species.trunk.stem_height_variation = foliage_reader_f32(&r)
			if !r.ok do parse_failed = true
		}
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_ROOTS); r.ok {
		species.roots.enabled = foliage_reader_bool(&r)
		species.roots.count = foliage_reader_u32(&r)
		species.roots.length = foliage_reader_f32(&r)
		species.roots.radius = foliage_reader_f32(&r)
		species.roots.flare = foliage_reader_f32(&r)
		species.roots.spread = foliage_reader_f32(&r)
		species.roots.segments = foliage_reader_u32(&r)
		if !r.ok do parse_failed = true
		if !parse_failed && schema_version >= 4 {
			species.roots.length_variation = foliage_reader_f32(&r)
			species.roots.curl = foliage_reader_f32(&r)
			species.roots.droop = foliage_reader_f32(&r)
			if !r.ok do parse_failed = true
		}
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_BRANCHES); r.ok {
		species.branches.levels = foliage_reader_u32(&r)
		species.branches.count = foliage_reader_u32(&r)
		species.branches.whorl_spacing = foliage_reader_f32(&r)
		species.branches.start_height = foliage_reader_f32(&r)
		species.branches.angle_deg = foliage_reader_f32(&r)
		species.branches.length_ratio = foliage_reader_f32(&r)
		species.branches.taper = foliage_reader_f32(&r)
		species.branches.curl = foliage_reader_f32(&r)
		species.branches.length_variation = foliage_reader_f32(&r)
		species.branches.angle_variation = foliage_reader_f32(&r)
		species.branches.segments = foliage_reader_u32(&r)
		if !r.ok do parse_failed = true
		if !parse_failed && schema_version >= 4 {
			species.branches.length_curve = foliage_reader_curve(&r)
			species.branches.angle_curve = foliage_reader_curve(&r)
			species.branches.curl_curve = foliage_reader_curve(&r)
			species.branches.droop_curve = foliage_reader_curve(&r)
			species.branches.radius_curve = foliage_reader_curve(&r)
			species.branches.droop = foliage_reader_f32(&r)
			species.branches.gravity = foliage_reader_f32(&r)
			species.branches.twist = foliage_reader_f32(&r)
			species.branches.up_bias = foliage_reader_f32(&r)
			species.branches.start_radius_ratio = foliage_reader_f32(&r)
			species.branches.child_radius_ratio = foliage_reader_f32(&r)
			species.branches.prune_interior = foliage_reader_f32(&r)
			if !r.ok do parse_failed = true
		}
		if !parse_failed && schema_version >= 5 {
			species.branches.split_probability = foliage_reader_f32(&r)
			species.branches.min_separation = foliage_reader_f32(&r)
			species.branches.collision_avoidance = foliage_reader_f32(&r)
			species.branches.light_bias = foliage_reader_f32(&r)
			if !r.ok do parse_failed = true
		}
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_FOLIAGE); r.ok {
		rep := foliage_reader_u8(&r)
		if rep > u8(Foliage_Leaf_Rep.Hybrid) do parse_failed = true
		species.foliage.representation = Foliage_Leaf_Rep(rep)
		species.foliage.density = foliage_reader_f32(&r)
		species.foliage.cluster_size = foliage_reader_u32(&r)
		species.foliage.leaf_size = foliage_reader_f32(&r)
		species.foliage.card_size = foliage_reader_f32(&r)
		species.foliage.cards_per_cluster = foliage_reader_u32(&r)
		species.foliage.start_depth = foliage_reader_u32(&r)
		species.foliage.droop = foliage_reader_f32(&r)
		species.foliage.color[0] = foliage_reader_f32(&r)
		species.foliage.color[1] = foliage_reader_f32(&r)
		species.foliage.color[2] = foliage_reader_f32(&r)
		if !r.ok do parse_failed = true
		if !parse_failed && schema_version >= 4 {
			species.foliage.droop_curve = foliage_reader_curve(&r)
			species.foliage.size_curve = foliage_reader_curve(&r)
			species.foliage.leaf_width = foliage_reader_f32(&r)
			species.foliage.leaf_size_variation = foliage_reader_f32(&r)
			species.foliage.card_size_variation = foliage_reader_f32(&r)
			species.foliage.card_aspect = foliage_reader_f32(&r)
			species.foliage.card_tilt = foliage_reader_f32(&r)
			species.foliage.rotation_jitter = foliage_reader_f32(&r)
			if !r.ok do parse_failed = true
		}
		if !parse_failed && schema_version >= 5 {
			species.foliage.terminal_density = foliage_reader_f32(&r)
			if !r.ok do parse_failed = true
		}
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_OUTPUT); r.ok {
		kind := foliage_reader_u8(&r)
		if kind > u8(Foliage_Output_Kind.Skeletal) do parse_failed = true
		species.output.kind = Foliage_Output_Kind(kind)
		out_name := foliage_reader_string(&r, allocator)
		out_material := foliage_reader_string(&r, allocator)
		if len(species.output.name) > 0 do delete(species.output.name, allocator)
		if len(species.output.material_source) > 0 do delete(species.output.material_source, allocator)
		species.output.name = out_name
		species.output.material_source = out_material
		species.output.write_lods = foliage_reader_bool(&r)
		species.output.write_collision = foliage_reader_bool(&r)
		if !r.ok do parse_failed = true
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_LOD); r.ok {
		count := foliage_reader_u32(&r)
		if count > FOLIAGE_FILE_MAX_LODS do parse_failed = true
		species.lod.count = count
		for i in 0 ..< FOLIAGE_MAX_LODS {
			species.lod.distances[i] = foliage_reader_f32(&r)
		}
		if !r.ok do parse_failed = true
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_ANIMATION); r.ok {
		species.animation.enabled = foliage_reader_bool(&r)
		species.animation.sway_amplitude = foliage_reader_f32(&r)
		species.animation.sway_speed = foliage_reader_f32(&r)
		species.animation.bone_limit = foliage_reader_u32(&r)
		species.animation.clip_frames = foliage_reader_u32(&r)
		if !r.ok do parse_failed = true
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_COLLISION); r.ok {
		species.collision.enabled = foliage_reader_bool(&r)
		species.collision.capsule_radius = foliage_reader_f32(&r)
		species.collision.capsule_height = foliage_reader_f32(&r)
		if !r.ok do parse_failed = true
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_LIMITS); r.ok {
		species.limits.max_depth = foliage_reader_u32(&r)
		species.limits.max_segments = foliage_reader_u32(&r)
		species.limits.max_branches = foliage_reader_u32(&r)
		species.limits.max_leaves = foliage_reader_u32(&r)
		species.limits.max_vertices = foliage_reader_u32(&r)
		species.limits.max_triangles = foliage_reader_u32(&r)
		if !r.ok do parse_failed = true
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_PARTS); r.ok {
		species.parts.separate_trunk_branches = foliage_reader_bool(&r)
		trunk_kind := foliage_reader_u8(&r)
		trunk_source := foliage_reader_string(&r, allocator)
		branch_kind := foliage_reader_u8(&r)
		branch_source := foliage_reader_string(&r, allocator)
		if trunk_kind > u8(Foliage_Asset_Kind.Texture) ||
		   branch_kind > u8(Foliage_Asset_Kind.Texture) {
			if len(trunk_source) > 0 do delete(trunk_source, allocator)
			if len(branch_source) > 0 do delete(branch_source, allocator)
			parse_failed = true
		} else {
			species.parts.trunk_reuse = Foliage_Asset_Ref {
				kind = Foliage_Asset_Kind(trunk_kind), source = trunk_source,
			}
			species.parts.branch_reuse = Foliage_Asset_Ref {
				kind = Foliage_Asset_Kind(branch_kind), source = branch_source,
			}
		}
		if !r.ok do parse_failed = true
	}
	if r := foliage_reader_section(&container, FOLIAGE_SECTION_MATERIALS); r.ok {
		count := foliage_reader_u32(&r)
		if count > FOLIAGE_MAX_MATERIALS do parse_failed = true
		if !parse_failed && count > 0 {
			refs := make([]Foliage_Asset_Ref, count, allocator)
			for i in 0 ..< count {
				kind := foliage_reader_u8(&r)
				source := foliage_reader_string(&r, allocator)
				refs[i] = Foliage_Asset_Ref{kind = Foliage_Asset_Kind(kind), source = source}
				if !r.ok {
					parse_failed = true
					break
				}
			}
			if parse_failed {
				for &ref in refs {
					if len(ref.source) > 0 do delete(ref.source, allocator)
				}
				delete(refs, allocator)
			} else {
				species.materials = refs
			}
		}
	}
	if schema_version >= 2 {
		if r := foliage_reader_section(&container, FOLIAGE_SECTION_VARIATION); r.ok {
			count := foliage_reader_u32(&r)
			spread := foliage_reader_f32(&r)
			locks_raw := foliage_reader_u64(&r)
			if !r.ok || count == 0 || count > FOLIAGE_MAX_VARIANTS ||
			   !(spread >= 0 && spread <= 1) {
				parse_failed = true
			} else {
				species.variation = Foliage_Variation {
					count  = count,
					spread = spread,
					locks  = transmute(Foliage_Parameter_Locks)locks_raw,
				}
			}
		}
	}
	if schema_version >= 4 {
		if r := foliage_reader_section(&container, FOLIAGE_SECTION_CONSTRAINTS); r.ok {
			enabled := foliage_reader_bool(&r)
			style := foliage_reader_u8(&r)
			if style > u8(Foliage_Bone_Style.Relative) do parse_failed = true
			species.constraints = Foliage_Constraints {
				enabled          = enabled,
				bone_style       = Foliage_Bone_Style(style),
				stiffness        = foliage_reader_f32(&r),
				damping          = foliage_reader_f32(&r),
				bend_limit_deg   = foliage_reader_f32(&r),
				twist_limit_deg  = foliage_reader_f32(&r),
				radial_scalar    = foliage_reader_f32(&r),
				length_scalar    = foliage_reader_f32(&r),
				density          = foliage_reader_f32(&r),
				breakable_chance = foliage_reader_f32(&r),
			}
			if !r.ok do parse_failed = true
		}
	}
	if schema_version >= 3 {
		if r := foliage_reader_section(&container, FOLIAGE_SECTION_MODULAR); r.ok {
			count := foliage_reader_u32(&r)
			if count > FOLIAGE_MAX_MODULAR_ASSETS do parse_failed = true
			if !parse_failed && count > 0 {
				attachments := make([]Foliage_Modular_Attachment, count, allocator)
				attachments_ok := true
				for i in 0 ..< count {
					enabled := foliage_reader_bool(&r)
					kind := foliage_reader_u8(&r)
					socket_name := foliage_reader_string(&r, allocator)
					asset_kind := foliage_reader_u8(&r)
					source := foliage_reader_string(&r, allocator)
					replace := foliage_reader_bool(&r)
					scale := foliage_reader_f32(&r)
					if kind > u8(Foliage_Socket_Kind.Leaf_Cluster) ||
					   asset_kind > u8(Foliage_Asset_Kind.Texture) || !r.ok {
						if len(socket_name) > 0 do delete(socket_name, allocator)
						if len(source) > 0 do delete(source, allocator)
						attachments_ok = false
						break
					}
					attachments[i] = Foliage_Modular_Attachment {
						enabled            = enabled,
						socket_kind        = Foliage_Socket_Kind(kind),
						socket_name        = socket_name,
						asset              = Foliage_Asset_Ref {
							kind = Foliage_Asset_Kind(asset_kind), source = source,
						},
						replace_procedural = replace,
						scale              = scale,
					}
				}
				if !attachments_ok {
					for &att in attachments {
						if len(att.socket_name) > 0 do delete(att.socket_name, allocator)
						if len(att.asset.source) > 0 do delete(att.asset.source, allocator)
					}
					delete(attachments, allocator)
					parse_failed = true
				} else {
					species.modular.attachments = attachments
				}
			}
			if !r.ok do parse_failed = true
		}
	}
	if !parse_failed && schema_version < FOLIAGE_SPECIES_SCHEMA_VERSION {
		if !foliage_species_migrate(&species, schema_version) do parse_failed = true
	}

	if parse_failed {
		foliage_species_free(&species, allocator)
		return {}, false
	}
	return species, true
}
