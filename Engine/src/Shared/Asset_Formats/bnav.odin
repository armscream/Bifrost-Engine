// Engine/src/Shared/Asset_Formats/bnav.odin
//
// .bnav (Bifrost Navigation) build artifact: a baked walkable grid over the
// active terrain heightfield with static brush obstacles applied. The runtime
// nav module builds its own grid; this format is the deterministic output the
// level build writes and tools can inspect.
//
// Sections:
//   1 HEADER  BNAV_Header
//   2 CELLS   BNAV_Cell[grid_width * grid_height]

package asset_formats

import "base:runtime"
import "core:os"

BNAV_MAGIC :: [4]u8{'B', 'N', 'A', 'V'}

BNAV_VERSION_MAJOR :: u32(1)
BNAV_VERSION :: u32(BNAV_VERSION_MAJOR << 24)

BNAV_SECTION_HEADER :: u32(1)
BNAV_SECTION_CELLS  :: u32(2)

BNAV_MAX_CELLS :: u32(1 << 24)

BNAV_CELL_FLAG_WALKABLE :: u32(1)

BNAV_Header :: struct #packed {
	origin:            [3]f32,
	terrain_cells:     u32,
	terrain_cell_size: f32,
	cell_size:         f32,
	grid_width:        u32,
	grid_height:       u32,
	agent_radius:      f32,
	agent_height:      f32,
	walkable_slope:    f32,
	step_height:       f32,
	walkable_count:    u32,
	cell_count:        u32,
}

BNAV_Cell :: struct #packed {
	height: f32,
	flags:  u32,
}

BNAV_File :: struct {
	allocator: runtime.Allocator,
	data:      []u8, // owned copy of the source bytes
	container: Container,
	header:    BNAV_Header,
	cells:     []BNAV_Cell,
}

bnav_cell_walkable :: proc(cell: BNAV_Cell) -> bool {
	return cell.flags & BNAV_CELL_FLAG_WALKABLE != 0
}

// bnav_parse decodes a .bnav payload into an owned file view. The caller frees
// it with bnav_destroy.
bnav_parse :: proc(data: []u8, allocator := context.allocator) -> (file: BNAV_File, ok: bool) {
	if len(data) == 0 do return {}, false
	owned := make([]u8, len(data), allocator)
	copy(owned, data)
	container, parsed := container_parse(owned, BNAV_MAGIC, allocator)
	if !parsed {
		delete(owned, allocator)
		return {}, false
	}
	if container_version_major(container.header.version) != BNAV_VERSION_MAJOR {
		container_destroy(&container, allocator)
		delete(owned, allocator)
		return {}, false
	}
	file.allocator = allocator
	file.data = owned
	file.container = container
	success := false
	defer if !success do bnav_destroy(&file)

	header_bytes := container_section(&file.container, BNAV_SECTION_HEADER)
	cell_bytes := container_section(&file.container, BNAV_SECTION_CELLS)
	if len(header_bytes) != size_of(BNAV_Header) || cell_bytes == nil do return {}, false
	if len(cell_bytes) % size_of(BNAV_Cell) != 0 do return {}, false
	if !read_struct_at(header_bytes, &file.header) do return {}, false
	cell_count := len(cell_bytes) / size_of(BNAV_Cell)
	if cell_count == 0 || cell_count > int(BNAV_MAX_CELLS) do return {}, false
	if int(file.header.cell_count) != cell_count do return {}, false
	if u64(file.header.grid_width) * u64(file.header.grid_height) != u64(cell_count) do return {}, false
	if file.header.walkable_count > file.header.cell_count do return {}, false

	file.cells = make([]BNAV_Cell, cell_count, allocator)
	runtime.mem_copy(raw_data(file.cells), raw_data(cell_bytes), len(cell_bytes))
	success = true
	return file, true
}

bnav_read_file :: proc(path: string, allocator := context.allocator) -> (file: BNAV_File, ok: bool) {
	if len(path) == 0 do return {}, false
	data, read_error := os.read_entire_file(path, allocator)
	if read_error != nil do return {}, false
	defer delete(data, allocator)
	return bnav_parse(data, allocator)
}

bnav_destroy :: proc(file: ^BNAV_File) {
	if file == nil do return
	allocator := file.allocator
	if file.cells != nil do delete(file.cells, allocator)
	container_destroy(&file.container, allocator)
	if file.data != nil do delete(file.data, allocator)
	file^ = {}
}
