// Engine/src/Shared/Asset_Formats/bmesh.odin
//
// .bmesh (Bifrost Mesh) on-disk format + runtime reader.
//
// Sections 1..8 are the original quantized payload; sections 9..12 are the
// GPU-ready arrays the renderer consumes directly:
//
//   9  GPU_VERTEX_POSITIONS   Gpu_Vertex_Position[vertex_count]
//  10  GPU_VERTEX_ATTRIBUTES  Gpu_Vertex_Attributes[vertex_count]
//  11  MESH_COLLIDER          one Gpu_Mesh_Collider
//  12  LOD_DESCRIPTORS        Gpu_LOD_Descriptor[num_lods]
//
// A cooked file without sections 9..12 is stale and must be re-cooked.

package asset_formats

import "base:runtime"

BMESH_MAGIC :: [4]u8{'B', 'M', 'S', 'H'}

BMESH_VERSION_MAJOR :: u32(1)
BMESH_VERSION_MINOR :: u32(2)
BMESH_VERSION_PATCH :: u32(0)

BMESH_VERSION :: u32(
	(BMESH_VERSION_MAJOR << 24) |
	(BMESH_VERSION_MINOR << 16) |
	(BMESH_VERSION_PATCH << 0),
)

BMESH_FLAG_NONE          :: u32(0)
BMESH_FLAG_LITTLE_ENDIAN :: u32(1 << 0)
BMESH_FLAG_OCT_NORMALS   :: u32(1 << 1)
BMESH_FLAG_HAS_SKIN      :: u32(1 << 2)

BMESH_SECTION_NONE          :: u32(0)
BMESH_SECTION_STRINGS       :: u32(1)
BMESH_SECTION_HEADER_INFO   :: u32(2)
BMESH_SECTION_SUBMESHES     :: u32(3)
BMESH_SECTION_LOD_CHAIN     :: u32(4)
BMESH_SECTION_VERTICES      :: u32(5)
BMESH_SECTION_INDICES       :: u32(6)
BMESH_SECTION_JOINT_INDICES :: u32(7)
BMESH_SECTION_WEIGHTS       :: u32(8)
BMESH_SECTION_GPU_POSITIONS :: u32(9)
BMESH_SECTION_GPU_ATTRIBUTES :: u32(10)
BMESH_SECTION_MESH_COLLIDER :: u32(11)
BMESH_SECTION_LOD_DESCRIPTORS :: u32(12)

BMESH_File_Header :: File_Header
BMESH_Section_Header :: Section_Header

BMESH_Header_Info :: struct #packed {
	position_quant: u8,
	normal_quant:   u8,
	uv_quant:       u8,
	tangent_quant:  u8,
	index_format:   u8,
	num_lods:       u16,
	num_submeshes:  u16,
	vertex_count:   u32,
	triangle_count: u32,
	vertex_stride:  u16,
	reserved:       u16,
}

BMESH_LOD_Entry :: struct #packed {
	index_offset: u32,
	index_count:  u32,
	target_error: f32,
}

BMESH_Submesh_Header :: struct #packed {
	material_name_offset: u32,
	index_offset:         u32,
	index_count:          u32,
}

// GPU-ready payload mirrors. Layouts match the GLSL structs in
// Shaders/Includes/Common/Mesh.glsl and BF_GPU.Gpu_Types exactly.
Gpu_Vertex_Position :: struct {
	position:     Vec3,
	packed_index: u32,
}

Gpu_Vertex_Attributes :: struct {
	normal:  Vec3,
	uv_x:    f32,
	tangent: Vec3,
	uv_y:    f32,
}

Gpu_Mesh_Collider :: struct {
	center:   Vec3,
	radius:   f32,
	aabb_min: Vec3,
	padding0: f32,
	aabb_max: Vec3,
	padding1: f32,
}

Gpu_LOD_Descriptor :: struct {
	index_offset:   u32,
	index_count:    u32,
	vertex_offset:  i32,
	target_error:   f32,
}

// Bmesh_View is a borrowed, read-only view of a parsed .bmesh file.
// Element slices point into `container` payloads; submeshes / lods are
// copied into allocated arrays so callers can index them without
// alignment concerns. Free with bmesh_view_destroy.
Bmesh_View :: struct {
	container:      Container,
	info:           BMESH_Header_Info,
	strings:        []u8,
	vertices:       []u8,
	indices:        []u8,
	gpu_positions:  []u8,
	gpu_attributes: []u8,
	mesh_collider:  []u8,
	gpu_lods:       []u8,
	submeshes:      []BMESH_Submesh_Header,
	lods:           []BMESH_LOD_Entry,
	allocator:      runtime.Allocator,
}

bmesh_view_parse :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (view: Bmesh_View, ok: bool) {
	container, parsed := container_parse(data, BMESH_MAGIC, allocator)
	if !parsed do return {}, false

	view.container = container
	view.allocator = allocator
	if container_version_major(container.header.version) != BMESH_VERSION_MAJOR {
		bmesh_view_destroy(&view)
		return {}, false
	}

	info_bytes := container_section(&container, BMESH_SECTION_HEADER_INFO)
	if !read_struct_at(info_bytes, &view.info) {
		bmesh_view_destroy(&view)
		return {}, false
	}

	view.strings = container_section(&container, BMESH_SECTION_STRINGS)
	view.vertices = container_section(&container, BMESH_SECTION_VERTICES)
	view.indices = container_section(&container, BMESH_SECTION_INDICES)
	view.gpu_positions = container_section(&container, BMESH_SECTION_GPU_POSITIONS)
	view.gpu_attributes = container_section(&container, BMESH_SECTION_GPU_ATTRIBUTES)
	view.mesh_collider = container_section(&container, BMESH_SECTION_MESH_COLLIDER)
	view.gpu_lods = container_section(&container, BMESH_SECTION_LOD_DESCRIPTORS)

	if sub := container_section(&container, BMESH_SECTION_SUBMESHES); len(sub) > 0 {
		if len(sub) % size_of(BMESH_Submesh_Header) != 0 {
			bmesh_view_destroy(&view)
			return {}, false
		}
		count := len(sub) / size_of(BMESH_Submesh_Header)
		view.submeshes = make([]BMESH_Submesh_Header, count, allocator)
		runtime.mem_copy(raw_data(view.submeshes), raw_data(sub), len(sub))
	}

	if lod_bytes := container_section(&container, BMESH_SECTION_LOD_CHAIN); len(lod_bytes) > 0 {
		if len(lod_bytes) % size_of(BMESH_LOD_Entry) != 0 {
			bmesh_view_destroy(&view)
			return {}, false
		}
		count := len(lod_bytes) / size_of(BMESH_LOD_Entry)
		view.lods = make([]BMESH_LOD_Entry, count, allocator)
		runtime.mem_copy(raw_data(view.lods), raw_data(lod_bytes), len(lod_bytes))
	}

	// A cooked runtime mesh MUST carry the GPU-ready arrays; fail loudly
	// instead of uploading garbage.
	if len(view.gpu_positions) == 0 || len(view.gpu_attributes) == 0 {
		bmesh_view_destroy(&view)
		return {}, false
	}
	return view, true
}

bmesh_view_destroy :: proc(view: ^Bmesh_View) {
	if view == nil do return
	if view.submeshes != nil do delete(view.submeshes, view.allocator)
	if view.lods != nil do delete(view.lods, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bmesh_string :: #force_inline proc(view: ^Bmesh_View, offset: u32) -> string {
	return string_at(view.strings, offset)
}

bmesh_index_stride :: #force_inline proc(view: ^Bmesh_View) -> u32 {
	return view.info.index_format == 0 ? 2 : 4
}
