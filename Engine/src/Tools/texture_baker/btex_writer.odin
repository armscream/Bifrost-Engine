// Engine/src/Tools/texture_baker/btex_writer.odin
//
// .btex on-disk writer. Mirrors bmesh_writer's section-table layout
// (file header + section table + payloads). Section payloads:
//
//   STRINGS     - shared string table (texture name, optional debug tag)
//   HEADER_INFO - dimensions + format + flags
//   SAMPLER     - Sampler_Description mirror
//   MIP_CHAIN   - tightly packed mip chain (level 0 first)
//
// The mip chain can be supplied either as one packed RGBA8 buffer
// (the writer + mipgen.odin build it from a single source image)
// or pre-compressed per-level BC blocks. See bake_texture_to_btex
// in main.odin for the orchestration.

package main

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"

@(private)
BTEX_Writer :: struct {
	out:           ^os.File,
	section_table: [dynamic]BTEX_Section_Header,
	strings:       String_Table,
}

@(private)
BTEX_Write_Result :: struct {
	ok:      bool,
	message: string,
}

// btex_write_to_file writes the cooked .btex to `path`. `mip_chain`
// is the tightly-packed byte payload for the MIP_CHAIN section
// (RGBA8 bytes or BC blocks). `mip_entries` describes each level's
// dimensions / offset / size inside `mip_chain`.
btex_write_to_file :: proc(
	path: string,
	hdr_info: BTEX_Header_Info,
	sampler: BTEX_Sampler,
	name: string,
	mip_chain: []u8,
	mip_entries: []BTEX_Mip_Entry,
	srgb: bool = false,
	virtual_texture: bool = false,
) -> BTEX_Result {
	result: BTEX_Result

	out, open_err := os.open(path, {.Write, .Create, .Trunc})
	if open_err != nil {
		result.error   = .IO_Error
		result.message = fmt.tprintf("open(%q): %v", path, open_err)
		return result
	}
	defer os.close(out)

	w: BTEX_Writer
	w.out = out
	string_table_init(&w.strings, context.allocator)
	defer string_table_destroy(&w.strings)

	name_off := string_table_add(&w.strings, name)

	flags := BTEX_FLAG_LITTLE_ENDIAN
	if hdr_info.mip_count > 1 do flags |= BTEX_FLAG_HAS_MIPS
	if srgb do flags |= BTEX_FLAG_SRGB
	if virtual_texture do flags |= BTEX_FLAG_VIRTUAL_TEXTURE

	// -- file header (placeholder; we patch section_count) --
	file_hdr := BTEX_File_Header {
		magic         = BTEX_MAGIC,
		version       = BTEX_VERSION,
		flags         = flags,
		section_count = 0,
		reserved      = 0,
	}

	section_count: u16 = 4 // STRINGS, HEADER, SAMPLER, MIP_CHAIN

	file_hdr.section_count = section_count
	if w_err := btex_write_struct(out, &file_hdr); w_err != nil {
		result.error   = .IO_Error
		result.message = fmt.tprintf("write header: %v", w_err)
		return result
	}

	// -- reserve section table slots --
	table_start := btex_file_offset(out)
	w.section_table = make([dynamic]BTEX_Section_Header, section_count, context.allocator)
	defer delete(w.section_table)
	for _ in 0..<section_count {
		zero := BTEX_Section_Header{}
		if w_err := btex_write_struct(out, &zero); w_err != nil {
			result.error   = .IO_Error
			result.message = fmt.tprintf("write section slot: %v", w_err)
			return result
		}
	}

	// -- write sections in order, recording payloads --
	slot: int = 0

	// 1. STRINGS
	w.section_table[slot].id = BTEX_SECTION_STRINGS
	if w_err := btex_write_bytes(out, w.strings.bytes[:]); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write STRINGS: %v", w_err); return result
	}
	w.section_table[slot].length = u32(len(w.strings.bytes))
	slot += 1

	// 2. HEADER
	w.section_table[slot].id = BTEX_SECTION_HEADER
	header_payload := btex_build_header_payload(hdr_info, name_off, mip_entries)
	if w_err := btex_write_bytes(out, header_payload); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write HEADER: %v", w_err); return result
	}
	delete(header_payload)
	w.section_table[slot].length = u32(size_of(BTEX_Header_Info)) + u32(len(mip_entries)) * u32(size_of(BTEX_Mip_Entry))
	slot += 1

	// 3. SAMPLER
	w.section_table[slot].id = BTEX_SECTION_SAMPLER
	sampler_copy := sampler
	if w_err := btex_write_struct(out, &sampler_copy); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write SAMPLER: %v", w_err); return result
	}
	w.section_table[slot].length = u32(size_of(BTEX_Sampler))
	slot += 1

	// 4. MIP_CHAIN
	w.section_table[slot].id = BTEX_SECTION_MIP_CHAIN
	if w_err := btex_write_bytes(out, mip_chain); w_err != nil {
		result.error = .IO_Error; result.message = fmt.tprintf("write MIP_CHAIN: %v", w_err); return result
	}
	w.section_table[slot].length = u32(len(mip_chain))
	slot += 1

	// -- patch section headers --
	os.seek(out, i64(table_start), .Start)
	for &sh in w.section_table {
		if w_err := btex_write_struct(out, &sh); w_err != nil {
			result.error = .IO_Error; result.message = fmt.tprintf("patch section header: %v", w_err); return result
		}
	}

	log.infof(
		"[texture_baker] wrote %q (%d bytes, %dx%d, %d mip(s), format=%d)",
		path, btex_file_offset(out),
		hdr_info.width, hdr_info.height, hdr_info.mip_count, hdr_info.format,
	)
	return result
}

// btex_build_header_payload assembles the HEADER section payload:
// BTEX_Header_Info followed by one BTEX_Mip_Entry per level.
@(private)
btex_build_header_payload :: proc(hdr: BTEX_Header_Info, _name_off: u32, mips: []BTEX_Mip_Entry, allocator := context.allocator) -> []u8 {
	out := make([dynamic]u8, size_of(BTEX_Header_Info) + len(mips) * size_of(BTEX_Mip_Entry), allocator)
	h := cast(^BTEX_Header_Info)raw_data(out)
	h^ = hdr
	off := size_of(BTEX_Header_Info)
	for m, i in mips {
		e := cast(^BTEX_Mip_Entry)raw_data(out[off:])
		e^ = m
		off += size_of(BTEX_Mip_Entry)
		_ = i
	}
	return out[:]
}

// ============================================================================
// String table helpers (mirror bmesh_writer.odin)
// ============================================================================

@(private)
String_Table :: struct {
	bytes:   [dynamic]u8,
	offsets: [dynamic]u32,
}

@(private)
string_table_init :: proc(st: ^String_Table, allocator := context.allocator) {
	st.bytes   = make([dynamic]u8, 0, 256, allocator)
	st.offsets = make([dynamic]u32, 0, 16, allocator)
	append(&st.bytes, 0) // NUL for empty / offset-0 string
	append(&st.offsets, 0)
}

@(private)
string_table_destroy :: proc(st: ^String_Table) {
	delete(st.bytes)
	delete(st.offsets)
}

@(private)
string_table_add :: proc(st: ^String_Table, s: string) -> u32 {
	for off, i in st.offsets {
		// `next` points to the byte AFTER the string's NUL
		// terminator (either the start of the next string or the
		// end of the buffer). Subtract 1 to exclude the NUL itself
		// from str_len.
		next := len(st.bytes)
		if i + 1 < len(st.offsets) do next = int(st.offsets[i+1])
		str_len := (next - 1) - int(off)
		if str_len == len(s) {
			existing := string(st.bytes[off:next - 1])
			if existing == s do return off
		}
	}
	off := u32(len(st.bytes))
	append(&st.bytes, s)
	append(&st.bytes, 0)
	append(&st.offsets, off)
	return off
}

// ============================================================================
// Low-level helpers
// ============================================================================

@(private)
btex_write_struct :: proc(h: ^os.File, s: ^$T) -> os.Error {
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
btex_write_bytes :: proc(h: ^os.File, b: []u8) -> os.Error {
	if len(b) == 0 do return nil
	_, err := os.write(h, b)
	return err
}

@(private)
btex_file_offset :: proc(h: ^os.File) -> int {
	pos, err := os.seek(h, 0, .Current)
	if err != nil do return -1
	return int(pos)
}