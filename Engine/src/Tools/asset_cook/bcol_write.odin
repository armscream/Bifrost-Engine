// Engine/src/Tools/asset_cook/bcol_write.odin
//
// .bcol writer. Convex collision hulls are flattened into section arrays; the
// envelope comes from the shared container writer so .bcol matches every other
// cooked asset format.

package asset_cook

import "core:fmt"
import "core:mem"

import formats "../../Shared/Asset_Formats"

cook_write_bcol :: proc(output_path: string, hulls: []Cook_Convex_Hull) -> Write_Result {
	if len(hulls) == 0 do return {false, "no convex hulls to write"}

	total_vertices := 0
	total_planes := 0
	for hull in hulls {
		if len(hull.vertices) < 4 do return {false, "convex hull has too few vertices"}
		if len(hull.planes) < 4 do return {false, "convex hull has too few planes"}
		total_vertices += len(hull.vertices)
		total_planes += len(hull.planes)
	}

	records := make([]formats.BCOL_Hull, len(hulls), context.allocator)
	defer delete(records, context.allocator)
	vertices := make([][3]f32, total_vertices, context.allocator)
	defer delete(vertices, context.allocator)
	planes := make([]formats.BCOL_Plane, total_planes, context.allocator)
	defer delete(planes, context.allocator)

	vertex_cursor := 0
	plane_cursor := 0
	for hull, i in hulls {
		records[i] = formats.BCOL_Hull {
			vertex_offset = u32(vertex_cursor),
			vertex_count  = u32(len(hull.vertices)),
			plane_offset  = u32(plane_cursor),
			plane_count   = u32(len(hull.planes)),
		}
		copy(vertices[vertex_cursor:], hull.vertices)
		copy(planes[plane_cursor:], hull.planes)
		vertex_cursor += len(hull.vertices)
		plane_cursor += len(hull.planes)
	}

	sections := [?]formats.Container_Section_Data {
		{id = formats.BCOL_SECTION_HULLS, data = mem.slice_to_bytes(records)},
		{id = formats.BCOL_SECTION_VERTICES, data = mem.slice_to_bytes(vertices)},
		{id = formats.BCOL_SECTION_PLANES, data = mem.slice_to_bytes(planes)},
	}
	if !formats.container_write_file(
		output_path,
		formats.BCOL_MAGIC,
		formats.BCOL_VERSION,
		0,
		sections[:],
	) {
		return {false, fmt.tprintf("write(%q) failed", output_path)}
	}
	return {true, "ok"}
}
