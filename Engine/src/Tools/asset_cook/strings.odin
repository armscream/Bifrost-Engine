// Engine/src/Tools/asset_cook/strings.odin
//
// One NUL-terminated string buffer shared by the .bmesh and .bmodel writers.
// offset[i] is where string i begins; its length runs to the next offset (or
// the buffer end), minus the terminator.

package asset_cook

@(private)
String_Table :: struct {
	bytes:   [dynamic]u8,
	offsets: [dynamic]u32,
}

@(private)
string_table_init :: proc(st: ^String_Table, allocator := context.allocator) {
	st.bytes   = make([dynamic]u8, 0, 256, allocator)
	st.offsets = make([dynamic]u32, 0, 16, allocator)
	// Offset 0 is always the empty string.
	append(&st.bytes, 0)
	append(&st.offsets, 0)
}

@(private)
string_table_destroy :: proc(st: ^String_Table) {
	delete(st.bytes)
	delete(st.offsets)
}

// string_table_add returns the offset of `s`, adding it on first use.
@(private)
string_table_add :: proc(st: ^String_Table, s: string) -> u32 {
	for off, i in st.offsets {
		next := len(st.bytes)
		if i + 1 < len(st.offsets) do next = int(st.offsets[i + 1])
		if next - int(off) == len(s) {
			if string(st.bytes[off:next]) == s do return off
		}
	}
	off := u32(len(st.bytes))
	append(&st.bytes, s)
	append(&st.bytes, 0)
	append(&st.offsets, off)
	return off
}
