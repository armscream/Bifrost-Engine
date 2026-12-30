// Cooked foliage variation-set manifest (`.bvar`). BF_Foliage writes the
// manifest beside baked assets and PCG expands it into model variants without
// ever reading a `.bspecies` preset. The format is plain text so it can be
// diffed, hashed and parsed without opening cooked geometry.
package asset_formats

import "core:mem"
import "core:strconv"
import "core:strings"

FOLIAGE_VARIANTS_FORMAT :: "bvar"
FOLIAGE_VARIANTS_VERSION :: u32(2)
FOLIAGE_VARIANTS_MIN_VERSION :: u32(1)
FOLIAGE_VARIANTS_EXTENSION :: ".bvar"

Foliage_Variant_Part :: enum u8 {
	Combined,
	Trunk,
	Branch,
}

foliage_variant_part_name :: proc(part: Foliage_Variant_Part) -> string {
	switch part {
	case .Combined: return "combined"
	case .Trunk:    return "trunk"
	case .Branch:   return "branch"
	}
	return "combined"
}

foliage_variant_part_parse :: proc(text: string) -> (part: Foliage_Variant_Part, ok: bool) {
	switch {
	case strings.equal_fold(text, "combined"): return .Combined, true
	case strings.equal_fold(text, "trunk"):    return .Trunk, true
	case strings.equal_fold(text, "branch"):   return .Branch, true
	}
	return .Combined, false
}

Foliage_Variant :: struct {
	id:              u64,
	seed:            u64,
	weight:          f32,
	tags:            string, // owned
	sockets:         string, // owned; present socket kind/count summary
	combined_source: string, // owned; empty when only split parts are available
	trunk_source:    string, // owned
	branch_source:   string, // owned
}

Foliage_Variant_Set :: struct {
	version:           u32,
	name:              string, // owned
	parameters_hash:   u64,
	source_species_lo: u64,
	source_species_hi: u64,
	has_wind:          bool,
	wind:              BMODEL_Wind_Input,
	variants:          [dynamic]Foliage_Variant, // owned
}

foliage_variants_destroy :: proc(set: ^Foliage_Variant_Set, allocator := context.allocator) {
	if set == nil do return
	if len(set.name) > 0 do delete(set.name, allocator)
	for &variant in set.variants {
		if len(variant.tags) > 0 do delete(variant.tags, allocator)
		if len(variant.sockets) > 0 do delete(variant.sockets, allocator)
		if len(variant.combined_source) > 0 do delete(variant.combined_source, allocator)
		if len(variant.trunk_source) > 0 do delete(variant.trunk_source, allocator)
		if len(variant.branch_source) > 0 do delete(variant.branch_source, allocator)
	}
	if set.variants != nil do delete(set.variants)
	set^ = {}
}

// foliage_variants_tokens splits a manifest line into whitespace-separated
// tokens. Double-quoted values keep embedded spaces and backslash escapes one
// character.
@(private)
foliage_variants_tokens :: proc(line: string, allocator: mem.Allocator) -> ([dynamic]string, bool) {
	tokens := make([dynamic]string, 0, 8, allocator)
	index := 0
	for index < len(line) {
		for index < len(line) && (line[index] == ' ' || line[index] == '\t' || line[index] == '\r') do index += 1
		if index >= len(line) do break
		builder := strings.builder_make(allocator)
		for index < len(line) && line[index] != ' ' && line[index] != '\t' && line[index] != '\r' {
			c := line[index]
			if c == '"' {
				index += 1
				closed := false
				for index < len(line) {
					q := line[index]
					index += 1
					if q == '\\' && index < len(line) {
						strings.write_byte(&builder, line[index])
						index += 1
						continue
					}
					if q == '"' {
						closed = true
						break
					}
					strings.write_byte(&builder, q)
				}
				if !closed {
					strings.builder_destroy(&builder)
					for token in tokens do delete(token, allocator)
					delete(tokens)
					return nil, false
				}
				continue
			}
			strings.write_byte(&builder, c)
			index += 1
		}
		append(&tokens, strings.to_string(builder))
	}
	return tokens, true
}

@(private)
foliage_variants_write_escaped :: proc(builder: ^strings.Builder, value: string) {
	if len(value) == 0 do return
	needs_quotes := false
	for i in 0 ..< len(value) {
		c := value[i]
		if c == ' ' || c == '\t' || c == '"' || c == '\\' {
			needs_quotes = true
			break
		}
	}
	if !needs_quotes {
		strings.write_string(builder, value)
		return
	}
	strings.write_byte(builder, '"')
	for i in 0 ..< len(value) {
		c := value[i]
		if c == '"' || c == '\\' do strings.write_byte(builder, '\\')
		strings.write_byte(builder, c)
	}
	strings.write_byte(builder, '"')
}

// foliage_variants_serialize writes the canonical text form. Values with
// whitespace, quotes or backslashes are quoted.
foliage_variants_serialize :: proc(
	set: ^Foliage_Variant_Set,
	allocator := context.allocator,
) -> string {
	if set == nil do return ""
	builder := strings.builder_make(allocator)
	strings.write_string(&builder, FOLIAGE_VARIANTS_FORMAT)
	strings.write_string(&builder, " version=")
	version := set.version == 0 ? FOLIAGE_VARIANTS_VERSION : set.version
	strings.write_u64(&builder, u64(version))
	strings.write_string(&builder, " name=")
	foliage_variants_write_escaped(&builder, set.name)
	strings.write_string(&builder, " parameters_hash=")
	strings.write_u64(&builder, set.parameters_hash)
	strings.write_string(&builder, " source_lo=")
	strings.write_u64(&builder, set.source_species_lo)
	strings.write_string(&builder, " source_hi=")
	strings.write_u64(&builder, set.source_species_hi)
	if set.has_wind {
		strings.write_string(&builder, " wind_flags=")
		strings.write_u64(&builder, u64(set.wind.flags))
		strings.write_string(&builder, " wind_x=")
		strings.write_float(&builder, f64(set.wind.direction[0]), 'g', 6, 32)
		strings.write_string(&builder, " wind_y=")
		strings.write_float(&builder, f64(set.wind.direction[1]), 'g', 6, 32)
		strings.write_string(&builder, " wind_z=")
		strings.write_float(&builder, f64(set.wind.direction[2]), 'g', 6, 32)
		strings.write_string(&builder, " wind_strength=")
		strings.write_float(&builder, f64(set.wind.strength), 'g', 6, 32)
		strings.write_string(&builder, " wind_speed=")
		strings.write_float(&builder, f64(set.wind.speed), 'g', 6, 32)
		strings.write_string(&builder, " wind_rolling=")
		strings.write_float(&builder, f64(set.wind.rolling), 'g', 6, 32)
		strings.write_string(&builder, " wind_amplitude=")
		strings.write_float(&builder, f64(set.wind.amplitude), 'g', 6, 32)
		strings.write_string(&builder, " wind_phase=")
		strings.write_float(&builder, f64(set.wind.phase), 'g', 6, 32)
		strings.write_string(&builder, " wind_stiffness=")
		strings.write_float(&builder, f64(set.wind.stiffness), 'g', 6, 32)
	}
	strings.write_byte(&builder, '\n')
	for &variant in set.variants {
		strings.write_string(&builder, "variant id=")
		strings.write_u64(&builder, variant.id)
		strings.write_string(&builder, " seed=")
		strings.write_u64(&builder, variant.seed)
		strings.write_string(&builder, " weight=")
		strings.write_float(&builder, f64(variant.weight), 'g', 6, 32)
		if len(variant.tags) > 0 {
			strings.write_string(&builder, " tags=")
			foliage_variants_write_escaped(&builder, variant.tags)
		}
		if len(variant.sockets) > 0 {
			strings.write_string(&builder, " sockets=")
			foliage_variants_write_escaped(&builder, variant.sockets)
		}
		if len(variant.combined_source) > 0 {
			strings.write_string(&builder, " combined=")
			foliage_variants_write_escaped(&builder, variant.combined_source)
		}
		if len(variant.trunk_source) > 0 {
			strings.write_string(&builder, " trunk=")
			foliage_variants_write_escaped(&builder, variant.trunk_source)
		}
		if len(variant.branch_source) > 0 {
			strings.write_string(&builder, " branch=")
			foliage_variants_write_escaped(&builder, variant.branch_source)
		}
		strings.write_byte(&builder, '\n')
	}
	return strings.to_string(builder)
}

// foliage_variants_parse reads a `.bvar` manifest. Unknown keys are ignored so
// additive metadata does not break older readers; malformed headers, bad
// numbers and missing model sources fail the parse.
foliage_variants_parse :: proc(
	text: string,
	allocator := context.allocator,
) -> (set: Foliage_Variant_Set, ok: bool) {
	set.version = FOLIAGE_VARIANTS_VERSION
	defer if !ok do foliage_variants_destroy(&set, allocator)
	seen_header := false
	remaining := text
	for raw_line in strings.split_lines_iterator(&remaining) {
		line := strings.trim_space(raw_line)
		if len(line) == 0 || line[0] == '#' do continue
		tokens, tokens_ok := foliage_variants_tokens(line, allocator)
		if !tokens_ok do return set, false
		defer {
			for token in tokens do delete(token, allocator)
			delete(tokens)
		}
		if len(tokens) == 0 do continue
		if !seen_header {
			if tokens[0] != FOLIAGE_VARIANTS_FORMAT do return set, false
			seen_header = true
			saw_wind := false
			for i in 1 ..< len(tokens) {
				key, value := foliage_variants_key_value(tokens[i])
				switch key {
				case "version":
					parsed, parsed_ok := strconv.parse_u64(value)
					if !parsed_ok || parsed < u64(FOLIAGE_VARIANTS_MIN_VERSION) || parsed > u64(FOLIAGE_VARIANTS_VERSION) do return set, false
					set.version = u32(parsed)
				case "name":
					if len(set.name) > 0 do delete(set.name, allocator)
					if len(value) > 0 do set.name = strings.clone(value, allocator)
				case "parameters_hash":
					parsed, parsed_ok := strconv.parse_u64(value)
					if !parsed_ok do return set, false
					set.parameters_hash = parsed
				case "source_lo":
					parsed, parsed_ok := strconv.parse_u64(value)
					if !parsed_ok do return set, false
					set.source_species_lo = parsed
				case "source_hi":
					parsed, parsed_ok := strconv.parse_u64(value)
					if !parsed_ok do return set, false
					set.source_species_hi = parsed
				case "wind_flags":
					parsed, parsed_ok := strconv.parse_u64(value)
					if !parsed_ok do return set, false
					set.wind.flags = u32(parsed)
					saw_wind = true
				case "wind_x":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.direction[0] = parsed
					saw_wind = true
				case "wind_y":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.direction[1] = parsed
					saw_wind = true
				case "wind_z":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.direction[2] = parsed
					saw_wind = true
				case "wind_strength":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.strength = parsed
					saw_wind = true
				case "wind_speed":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.speed = parsed
					saw_wind = true
				case "wind_rolling":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.rolling = parsed
					saw_wind = true
				case "wind_amplitude":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.amplitude = parsed
					saw_wind = true
				case "wind_phase":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.phase = parsed
					saw_wind = true
				case "wind_stiffness":
					parsed, parsed_ok := strconv.parse_f32(value)
					if !parsed_ok do return set, false
					set.wind.stiffness = parsed
					saw_wind = true
				}
			}
			if saw_wind do set.has_wind = true
			continue
		}
		if tokens[0] != "variant" do continue
		variant: Foliage_Variant
		variant.weight = 1
		for i in 1 ..< len(tokens) {
			key, value := foliage_variants_key_value(tokens[i])
			switch key {
			case "id":
				parsed, parsed_ok := strconv.parse_u64(value)
				if !parsed_ok do return set, false
				variant.id = parsed
			case "seed":
				parsed, parsed_ok := strconv.parse_u64(value)
				if !parsed_ok do return set, false
				variant.seed = parsed
			case "weight":
				parsed, parsed_ok := strconv.parse_f32(value)
				if !parsed_ok || parsed < 0 do return set, false
				variant.weight = parsed
			case "tags":
				if len(value) > 0 do variant.tags = strings.clone(value, allocator)
			case "sockets":
				if len(value) > 0 do variant.sockets = strings.clone(value, allocator)
			case "combined":
				if len(value) > 0 do variant.combined_source = strings.clone(value, allocator)
			case "trunk":
				if len(value) > 0 do variant.trunk_source = strings.clone(value, allocator)
			case "branch":
				if len(value) > 0 do variant.branch_source = strings.clone(value, allocator)
			}
		}
		variant_ok := len(variant.combined_source) > 0 ||
			(len(variant.trunk_source) > 0 && len(variant.branch_source) > 0)
		if !variant_ok {
			if len(variant.tags) > 0 do delete(variant.tags, allocator)
			if len(variant.sockets) > 0 do delete(variant.sockets, allocator)
			if len(variant.combined_source) > 0 do delete(variant.combined_source, allocator)
			if len(variant.trunk_source) > 0 do delete(variant.trunk_source, allocator)
			if len(variant.branch_source) > 0 do delete(variant.branch_source, allocator)
			return set, false
		}
		append(&set.variants, variant)
	}
	if !seen_header || len(set.variants) == 0 do return set, false
	return set, true
}

@(private)
foliage_variants_key_value :: proc(token: string) -> (key, value: string) {
	for i in 0 ..< len(token) {
		if token[i] == '=' {
			return token[:i], token[i + 1:]
		}
	}
	return token, ""
}
