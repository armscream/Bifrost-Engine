// Engine/src/Tools/texture_baker/bmat_writer.odin
//
// .bmat on-disk writer. Mirrors bmesh_writer's section-table layout:
//
//   STRINGS    - shared string table (material names + texture sources)
//   HEADER     - material_count + file-level async_load default
//   MATERIALS  - array of BMAT_Material records
//
// `texture_sources[i]` for a material is the relative .btex path
// the runtime streamer will look up through Map_DB_Asset_Entry.source.
// Empty source = "no texture in this slot".

package main

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"

// BMAT_Material_Input is the baker-side material record: scalar
// params plus human-readable texture sources. The writer converts
// each input record into a BMAT_Material (string offsets + flags)
// before serialization.
BMAT_Material_Input :: struct {
	name:               string,
	texture_sources:    [BMAT_SLOT_COUNT]string, // relative .btex paths; "" = none
	import_source:      string,                  // scene path this material was baked from
	base_color_factor:  [4]f32,                  // default {1,1,1,1}
	emissive_factor:    [3]f32,                  // default {0,0,0}
	emissive_strength:  f32,
	metallic_factor:    f32,
	roughness_factor:   f32,
	occlusion_strength: f32,
	subsurface_colour:  [3]f32,
	double_sided:       bool,
	transparent:        bool,
	alpha_tested:       bool,
	alpha_to_coverage:  bool,
	async_load:         bool,
}

// BMAT_Material_Input_DEFAULT is the default PBR material used when
// the source GLTF has no PBR scalars.
BMAT_Material_Input_DEFAULT :: BMAT_Material_Input {
	name               = "",
	texture_sources    = [BMAT_SLOT_COUNT]string{"", "", "", "", "", "", "", ""},
	base_color_factor  = [4]f32{1, 1, 1, 1},
	emissive_factor    = [3]f32{0, 0, 0},
	emissive_strength  = 1.0,
	metallic_factor    = 1.0,
	roughness_factor   = 1.0,
	occlusion_strength = 1.0,
	subsurface_colour  = [3]f32{0, 0, 0},
	double_sided       = false,
	transparent        = false,
	alpha_tested       = false,
	alpha_to_coverage  = false,
	async_load         = false,
}

@(private)
BMAT_Write_Result :: struct {
	ok:      bool,
	message: string,
}

@(private)
BMAT_Writer :: struct {
	out:           ^os.File,
	section_table: [dynamic]BMAT_Section_Header,
	strings:       String_Table,
}

// bmat_write_to_file writes one or more materials to `path`. Each
// material's `texture_sources[i]` is the relative source path
// (typically "textures/<name>.btex"); "" means "no texture".
bmat_write_to_file :: proc(
	path: string,
	materials: []BMAT_Material_Input,
	file_async_load: bool,
) -> BMAT_Result {
	result: BMAT_Result

	out, open_err := os.open(path, {.Write, .Create, .Trunc})
	if open_err != nil {
		result.error   = .IO_Error
		result.message = fmt.tprintf("open(%q): %v", path, open_err)
		return result
	}
	defer os.close(out)

	w: BMAT_Writer
	w.out = out
	string_table_init(&w.strings, context.allocator)
	defer string_table_destroy(&w.strings)

	// Pre-populate the string table so material records can reference
	// offsets deterministically.
	name_offsets := make([dynamic]u32, len(materials), context.allocator)
	defer delete(name_offsets)
	tex_offsets  := make([dynamic][BMAT_SLOT_COUNT]u32, len(materials), context.allocator)
	defer delete(tex_offsets)
	source_offsets := make([dynamic]u32, len(materials), context.allocator)
	defer delete(source_offsets)

	has_sources := false
	for mat, i in materials {
		name_offsets[i] = string_table_add(&w.strings, mat.name)
		for s in 0..<BMAT_SLOT_COUNT {
			src := mat.texture_sources[s]
			if len(src) == 0 {
				tex_offsets[i][s] = 0
			} else {
				tex_offsets[i][s] = string_table_add(&w.strings, src)
			}
		}
		if len(mat.import_source) > 0 {
			source_offsets[i] = string_table_add(&w.strings, mat.import_source)
			has_sources = true
		}
	}

	flags := BMAT_FLAG_LITTLE_ENDIAN

	file_hdr := BMAT_File_Header {
		magic         = BMAT_MAGIC,
		version       = BMAT_VERSION,
		flags         = flags,
		section_count = 0,
		reserved      = 0,
	}

	section_count: u16 = has_sources ? 4 : 3 // STRINGS, HEADER, MATERIALS, [MATERIAL_SOURCES]

	file_hdr.section_count = section_count
	if w_err := bmat_write_struct(out, &file_hdr); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write header: %v", w_err); return result
	}

	table_start := bmat_file_offset(out)
	w.section_table = make([dynamic]BMAT_Section_Header, section_count, context.allocator)
	defer delete(w.section_table)
	for _ in 0..<section_count {
		zero := BMAT_Section_Header{}
		if w_err := bmat_write_struct(out, &zero); w_err != nil {
			result.error = .IO_Error; result.message = fmt.tprintf("write section slot: %v", w_err); return result
		}
	}

	slot: int = 0

	// 1. STRINGS
	w.section_table[slot].id = BMAT_SECTION_STRINGS
	if w_err := bmat_write_bytes(out, w.strings.bytes[:]); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write STRINGS: %v", w_err); return result
	}
	w.section_table[slot].length = u32(len(w.strings.bytes))
	slot += 1

	// 2. HEADER
	w.section_table[slot].id = BMAT_SECTION_HEADER
	hinfo := BMAT_Header_Info {
		material_count = u32(len(materials)),
		async_load     = file_async_load ? 1 : 0,
		reserved       = 0,
	}
	if w_err := bmat_write_struct(out, &hinfo); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write HEADER: %v", w_err); return result
	}
	w.section_table[slot].length = u32(size_of(BMAT_Header_Info))
	slot += 1

	// 3. MATERIALS - emit one record per material with string-table
	//    offsets filled in.
	w.section_table[slot].id = BMAT_SECTION_MATERIALS
	for mat, i in materials {
		rec := bmat_input_to_record(mat, name_offsets[i], tex_offsets[i][:])
		if w_err := bmat_write_struct(out, &rec); w_err != nil {
			result.error = .IO_Error; result.message = fmt.tprintf("write MATERIAL[%d]: %v", i, w_err); return result
		}
	}
	w.section_table[slot].length = u32(len(materials)) * u32(size_of(BMAT_Material))
	slot += 1

	// 4. MATERIAL_SOURCES - one string offset per material naming the scene it
	//    was baked from, so the editor can reimport without a picker.
	if has_sources {
		w.section_table[slot].id = BMAT_SECTION_MATERIAL_SOURCES
		if w_err := bmat_write_bytes(out, mem.slice_to_bytes(source_offsets[:])); w_err != nil {
			result.error = .IO_Error; result.message = fmt.tprintf("write MATERIAL_SOURCES: %v", w_err); return result
		}
		w.section_table[slot].length = u32(len(materials)) * u32(size_of(u32))
		slot += 1
	}

	// -- patch section headers --
	os.seek(out, i64(table_start), .Start)
	for &sh in w.section_table {
		if w_err := bmat_write_struct(out, &sh); w_err != nil {
			result.error = .IO_Error; result.message = fmt.tprintf("patch section header: %v", w_err); return result
		}
	}

	os.seek(out, 0, .End)
	log.infof(
		"[texture_baker] wrote %q (%d bytes, %d material(s), async_load=%v)",
		path, bmat_file_offset(out), len(materials), file_async_load,
	)
	return result
}

// bmat_input_to_record converts a baker-side input record into the
// on-disk BMAT_Material (string offsets + packed flags).
bmat_input_to_record :: proc(input: BMAT_Material_Input, name_off: u32, tex_offs: []u32) -> BMAT_Material {
	rec: BMAT_Material
	rec.name_offset        = name_off
	for s in 0..<BMAT_SLOT_COUNT {
		rec.texture_sources[s] = s < len(tex_offs) ? tex_offs[s] : 0
	}
	rec.base_color_factor  = input.base_color_factor
	rec.emissive_factor    = input.emissive_factor
	rec.emissive_strength  = input.emissive_strength
	rec.metallic_factor    = input.metallic_factor
	rec.roughness_factor   = input.roughness_factor
	rec.occlusion_strength = input.occlusion_strength
	rec.subsurface_colour  = input.subsurface_colour
	rec.double_sided       = input.double_sided       ? 1 : 0
	rec.transparent        = input.transparent        ? 1 : 0
	rec.alpha_tested       = input.alpha_tested       ? 1 : 0
	rec.async_load         = input.async_load         ? 1 : 0
	rec.alpha_to_coverage  = input.alpha_to_coverage  ? 1 : 0
	return rec
}

// ============================================================================
// Low-level helpers (mirror btex_writer)
// ============================================================================

@(private)
bmat_write_struct :: proc(h: ^os.File, s: ^$T) -> os.Error {
	// Copy the struct into a heap buffer before handing it to
	// WriteFile. Windows rejects single-shot writes whose buffer
	// spans an invalid region; copying into a fresh allocation
	// guarantees the buffer is contiguous + page-aligned.
	buf := make([dynamic]u8, size_of(T), context.allocator)
	defer delete(buf)
	copy(buf[:], mem.ptr_to_bytes(s))
	_, err := os.write(h, buf[:])
	return err
}

@(private)
bmat_write_bytes :: proc(h: ^os.File, b: []u8) -> os.Error {
	if len(b) == 0 do return nil
	_, err := os.write(h, b)
	return err
}

@(private)
bmat_file_offset :: proc(h: ^os.File) -> int {
	pos, err := os.seek(h, 0, .Current)
	if err != nil do return -1
	return int(pos)
}