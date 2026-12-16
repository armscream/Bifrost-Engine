// Engine/src/Shared/Asset_Formats/bcol.odin
//
// .bcol (Bifrost Collision) on-disk format + reader. Each entry is one convex
// hull stored as world-space vertices plus outward half-spaces
// (dot(normal, p) <= distance). The format uses the shared container envelope
// so runtime/build readers can skip future sections.
//
// Sections:
//   1 HULLS     BCOL_Hull[hull_count]
//   2 VERTICES  [3]f32[vertex_count]
//   3 PLANES    BCOL_Plane[plane_count]

package asset_formats

import "base:runtime"
import "core:os"

BCOL_MAGIC :: [4]u8{'B', 'C', 'O', 'L'}

BCOL_VERSION_MAJOR :: u32(1)
BCOL_VERSION :: u32(BCOL_VERSION_MAJOR << 24)

BCOL_SECTION_HULLS    :: u32(1)
BCOL_SECTION_VERTICES :: u32(2)
BCOL_SECTION_PLANES   :: u32(3)

BCOL_MAX_HULLS :: u32(1 << 16)

// BCOL_Hull indexes one convex hull in the VERTICES and PLANES sections.
BCOL_Hull :: struct #packed {
	vertex_offset: u32,
	vertex_count:  u32,
	plane_offset:  u32,
	plane_count:   u32,
}

BCOL_Plane :: struct #packed {
	normal:   [3]f32,
	distance: f32,
}

BCOL_File :: struct {
	allocator: runtime.Allocator,
	data:      []u8, // owned copy of the source bytes
	container: Container,
	hulls:     []BCOL_Hull,
	vertices:  [][3]f32,
	planes:    []BCOL_Plane,
}

// bcol_parse decodes a .bcol payload into an owned file view. The caller frees
// it with bcol_destroy.
bcol_parse :: proc(data: []u8, allocator := context.allocator) -> (file: BCOL_File, ok: bool) {
	if len(data) == 0 do return {}, false
	owned := make([]u8, len(data), allocator)
	copy(owned, data)
	container, parsed := container_parse(owned, BCOL_MAGIC, allocator)
	if !parsed {
		delete(owned, allocator)
		return {}, false
	}
	if container_version_major(container.header.version) != BCOL_VERSION_MAJOR {
		container_destroy(&container, allocator)
		delete(owned, allocator)
		return {}, false
	}
	file.allocator = allocator
	file.data = owned
	file.container = container
	success := false
	defer if !success do bcol_destroy(&file)

	hull_bytes := container_section(&file.container, BCOL_SECTION_HULLS)
	vertex_bytes := container_section(&file.container, BCOL_SECTION_VERTICES)
	plane_bytes := container_section(&file.container, BCOL_SECTION_PLANES)
	if hull_bytes == nil || vertex_bytes == nil || plane_bytes == nil do return {}, false
	if len(hull_bytes) % size_of(BCOL_Hull) != 0 do return {}, false
	if len(vertex_bytes) % size_of([3]f32) != 0 do return {}, false
	if len(plane_bytes) % size_of(BCOL_Plane) != 0 do return {}, false

	hull_count := len(hull_bytes) / size_of(BCOL_Hull)
	if hull_count > int(BCOL_MAX_HULLS) do return {}, false
	vertex_count := len(vertex_bytes) / size_of([3]f32)
	plane_count := len(plane_bytes) / size_of(BCOL_Plane)
	file.hulls = make([]BCOL_Hull, hull_count, allocator)
	file.vertices = make([][3]f32, vertex_count, allocator)
	file.planes = make([]BCOL_Plane, plane_count, allocator)
	if len(hull_bytes) > 0 do runtime.mem_copy(raw_data(file.hulls), raw_data(hull_bytes), len(hull_bytes))
	if len(vertex_bytes) > 0 do runtime.mem_copy(raw_data(file.vertices), raw_data(vertex_bytes), len(vertex_bytes))
	if len(plane_bytes) > 0 do runtime.mem_copy(raw_data(file.planes), raw_data(plane_bytes), len(plane_bytes))

	for hull in file.hulls {
		if hull.vertex_count < 4 || hull.plane_count < 4 do return {}, false
		if int(hull.vertex_offset) + int(hull.vertex_count) > vertex_count do return {}, false
		if int(hull.plane_offset) + int(hull.plane_count) > plane_count do return {}, false
	}
	success = true
	return file, true
}

bcol_read_file :: proc(path: string, allocator := context.allocator) -> (file: BCOL_File, ok: bool) {
	if len(path) == 0 do return {}, false
	data, read_error := os.read_entire_file(path, allocator)
	if read_error != nil do return {}, false
	defer delete(data, allocator)
	return bcol_parse(data, allocator)
}

bcol_destroy :: proc(file: ^BCOL_File) {
	if file == nil do return
	allocator := file.allocator
	if file.hulls != nil do delete(file.hulls, allocator)
	if file.vertices != nil do delete(file.vertices, allocator)
	if file.planes != nil do delete(file.planes, allocator)
	container_destroy(&file.container, allocator)
	if file.data != nil do delete(file.data, allocator)
	file^ = {}
}

bcol_hull_vertices :: proc(file: ^BCOL_File, hull: BCOL_Hull) -> [][3]f32 {
	if file == nil do return nil
	offset := int(hull.vertex_offset)
	count := int(hull.vertex_count)
	if offset < 0 || count <= 0 || offset + count > len(file.vertices) do return nil
	return file.vertices[offset:offset + count]
}

bcol_hull_planes :: proc(file: ^BCOL_File, hull: BCOL_Hull) -> []BCOL_Plane {
	if file == nil do return nil
	offset := int(hull.plane_offset)
	count := int(hull.plane_count)
	if offset < 0 || count <= 0 || offset + count > len(file.planes) do return nil
	return file.planes[offset:offset + count]
}
