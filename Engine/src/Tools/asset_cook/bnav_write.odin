// Engine/src/Tools/asset_cook/bnav_write.odin
//
// .bnav writer. The header and cell array go into the shared container
// envelope so the baked nav grid matches every other build output.

package asset_cook

import "core:mem"

import formats "../../Shared/Asset_Formats"

// Cook_Nav_Grid is the payload handed to cook_write_bnav.
Cook_Nav_Grid :: struct {
	header: formats.BNAV_Header,
	cells:  []formats.BNAV_Cell,
}

cook_write_bnav :: proc(output_path: string, grid: Cook_Nav_Grid) -> Write_Result {
	if len(output_path) == 0 do return {false, "nav output path is empty"}
	if len(grid.cells) == 0 do return {false, "no nav cells to write"}
	if u64(len(grid.cells)) > u64(formats.BNAV_MAX_CELLS) do return {false, "nav grid exceeds cell limit"}

	header := grid.header
	header.cell_count = u32(len(grid.cells))
	if u64(header.grid_width) * u64(header.grid_height) != u64(len(grid.cells)) {
		return {false, "nav cell count does not match the grid dimensions"}
	}
	if header.walkable_count > header.cell_count {
		return {false, "nav walkable count exceeds the cell count"}
	}

	header_array := [1]formats.BNAV_Header{header}
	sections := [?]formats.Container_Section_Data {
		{id = formats.BNAV_SECTION_HEADER, data = mem.slice_to_bytes(header_array[:])},
		{id = formats.BNAV_SECTION_CELLS, data = mem.slice_to_bytes(grid.cells)},
	}
	if !formats.container_write_file(
		output_path,
		formats.BNAV_MAGIC,
		formats.BNAV_VERSION,
		0,
		sections[:],
	) {
		return {false, "nav write failed"}
	}
	return {true, "ok"}
}
