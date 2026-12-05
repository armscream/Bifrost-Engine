// Engine/src/Shared/Asset_Formats/bmesh.odin
//
// .bmesh (Bifrost Mesh) on-disk format + runtime reader.
//
// Sections 1..8 are the original quantized payload; sections 9..13 are the
// GPU-ready arrays the renderer consumes directly:
//
//   9  GPU_VERTEX_POSITIONS   Gpu_Vertex_Position[vertex_count]
//  10  GPU_VERTEX_ATTRIBUTES  Gpu_Vertex_Attributes[vertex_count]
//  11  MESH_COLLIDER          one Gpu_Mesh_Collider
//  12  LOD_DESCRIPTORS        Gpu_LOD_Descriptor[num_lods]
//  13  DEQUANT                one Gpu_Mesh_Dequant
//
// Section 13 is the marker for the COMPACT vertex layout: when it is
// present, sections 9 and 10 hold the quantized 8-byte-per-attribute
// records described below. A file without it carries the legacy
// full-float records and must be re-cooked before the current shader can
// draw it.
//
// VERTEX LAYOUT (compact)
//
// The compact records use 32-bit words ONLY. 16-bit and 8-bit storage
// buffers are optional Vulkan features (storageBuffer16BitAccess /
// storageBuffer8BitAccess) that the renderer does not enable, so a
// layout built from u8/u16 members would not be portable.
//
//   Gpu_Vertex_Position (8 bytes)
//     packed.x = (x_u16 << 16) | y_u16
//     packed.y = (z_u16 << 16) | packed_index_u16
//
//   Gpu_Vertex_Attributes (8 bytes)
//     packed.x = normal_oct_x | normal_oct_y << 8
//              | tangent_oct_x << 16 | tangent_oct_y << 24
//     packed.y = uv_x_u16 | uv_y_u16 << 16
//
// The u16 fields are unorm values: 0 maps to the mesh's minimum and
// 65535 to its maximum. The per-mesh scale / bias that turns them back
// into model space lives in the DEQUANT section.
//
// The tangent octahedral Y byte carries the handedness in bit 0.

package asset_formats

import "base:runtime"

BMESH_MAGIC :: [4]u8{'B', 'M', 'S', 'H'}

BMESH_VERSION_MAJOR :: u32(2)
BMESH_VERSION_MINOR :: u32(0)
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

BMESH_SECTION_NONE           :: u32(0)
BMESH_SECTION_STRINGS        :: u32(1)
BMESH_SECTION_HEADER_INFO    :: u32(2)
BMESH_SECTION_SUBMESHES      :: u32(3)
BMESH_SECTION_LOD_CHAIN      :: u32(4)
BMESH_SECTION_VERTICES       :: u32(5)
BMESH_SECTION_INDICES        :: u32(6)
BMESH_SECTION_JOINT_INDICES  :: u32(7)
BMESH_SECTION_WEIGHTS        :: u32(8)
BMESH_SECTION_GPU_POSITIONS  :: u32(9)
BMESH_SECTION_GPU_ATTRIBUTES :: u32(10)
BMESH_SECTION_MESH_COLLIDER  :: u32(11)
BMESH_SECTION_LOD_DESCRIPTORS :: u32(12)
BMESH_SECTION_DEQUANT         :: u32(13)

BMESH_File_Header            :: File_Header
BMESH_Section_Header         :: Section_Header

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

// BMESH_Submesh_Header describes one primitive inside the shared vertex /
// index arrays. `index_offset` / `index_count` are the LOD0 range (bytes into
// the INDICES section); `lod_offset` / `lod_count` select the submesh's entries
// in the shared LOD_CHAIN section.
BMESH_Submesh_Header :: struct #packed {
	material_name_offset: u32,
	index_offset:         u32,
	index_count:          u32,
	vertex_offset:        u32,
	vertex_count:         u32,
	lod_offset:           u32,
	lod_count:            u32,
}

// GPU-ready payload mirrors. Layouts match the GLSL structs in
// Shaders/Includes/Common/Mesh.glsl and BF_GPU.Gpu_Types exactly.

// Gpu_Vertex_Position is the compact quantized position record.
//
//	packed.x = (x_u16 << 16) | y_u16
//	packed.y = (z_u16 << 16) | packed_index_u16
//
// `packed_index` carries the mesh slot in its low 16 bits. Static meshes
// use node index 0, so the node half of the legacy
// (node_index << 16) | mesh_slot convention is not stored.
Gpu_Vertex_Position :: struct {
	packed: [2]u32,
}

// Gpu_Vertex_Attributes is the compact quantized attribute record.
//
//	packed.x = normal_oct_x | normal_oct_y << 8
//	         | tangent_oct_x << 16 | tangent_oct_y << 24
//	packed.y = uv_x_u16 | uv_y_u16 << 16
//
// The tangent octahedral Y byte carries the handedness in bit 0.
Gpu_Vertex_Attributes :: struct {
	packed: [2]u32,
}

// Gpu_Mesh_Dequant carries the per-mesh scale / bias that turns the
// quantized vertex fields back into model space.
//
//	position_scale: (max - min) / 65535 per axis
//	position_bias:  min per axis
//	uv_scale:       (uv_max - uv_min) / 65535 per axis
//	uv_bias:        uv_min per axis
//
// The layout is four vec4-equivalents so it matches std430 exactly
// (GLSL `vec4` members) without any padding guesswork.
Gpu_Mesh_Dequant :: struct {
	position_scale: Vec4,
	position_bias:  Vec4,
	uv_scale:       Vec4,
	uv_bias:        Vec4,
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

// Per-vertex skin binding, one entry per vertex in the shared vertex order.
// These match the GPU skin struct the vertex shader reads.
Skin_Joint_Indices :: struct #packed {
	indices: [4]u32,
}

Skin_Weights :: struct #packed {
	weights: [4]f32,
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
	// Borrowed skin sections (empty unless BMESH_FLAG_HAS_SKIN is set).
	joint_indices:  []u8,
	skin_weights:   []u8,
	// Per-submesh metadata, indexed by BMESH_Submesh_Header order. The
	// concatenated GPU arrays carry one dequant / collider per submesh.
	dequants:       []Gpu_Mesh_Dequant,
	colliders:      []Gpu_Mesh_Collider,
	// First submesh's dequant, kept for the common single-submesh file.
	dequant:        Gpu_Mesh_Dequant,
	has_dequant:    bool,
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
	view.joint_indices = container_section(&container, BMESH_SECTION_JOINT_INDICES)
	view.skin_weights = container_section(&container, BMESH_SECTION_WEIGHTS)

	// The DEQUANT section marks the compact vertex layout. Its absence
	// means the file carries the legacy full-float GPU records. A file may
	// carry one entry per submesh.
	dequant_bytes := container_section(&container, BMESH_SECTION_DEQUANT)
	if len(dequant_bytes) >= size_of(Gpu_Mesh_Dequant) {
		count := len(dequant_bytes) / size_of(Gpu_Mesh_Dequant)
		view.dequants = make([]Gpu_Mesh_Dequant, count, allocator)
		runtime.mem_copy(raw_data(view.dequants), raw_data(dequant_bytes), count * size_of(Gpu_Mesh_Dequant))
		view.dequant = view.dequants[0]
		view.has_dequant = true
	}

	if collider_bytes := container_section(&container, BMESH_SECTION_MESH_COLLIDER);
	   len(collider_bytes) >= size_of(Gpu_Mesh_Collider) {
		count := len(collider_bytes) / size_of(Gpu_Mesh_Collider)
		view.colliders = make([]Gpu_Mesh_Collider, count, allocator)
		runtime.mem_copy(raw_data(view.colliders), raw_data(collider_bytes), count * size_of(Gpu_Mesh_Collider))
	}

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
	if view.dequants != nil do delete(view.dequants, view.allocator)
	if view.colliders != nil do delete(view.colliders, view.allocator)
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

bmesh_has_skin :: #force_inline proc(view: ^Bmesh_View) -> bool {
	return (view.container.header.flags & BMESH_FLAG_HAS_SKIN) != 0 &&
	       len(view.joint_indices) > 0 && len(view.skin_weights) > 0
}

bmesh_skin_indices :: #force_inline proc(view: ^Bmesh_View) -> []Skin_Joint_Indices {
	if len(view.joint_indices) < size_of(Skin_Joint_Indices) do return nil
	count := len(view.joint_indices) / size_of(Skin_Joint_Indices)
	return ([^]Skin_Joint_Indices)(raw_data(view.joint_indices))[:count]
}

bmesh_skin_weights :: #force_inline proc(view: ^Bmesh_View) -> []Skin_Weights {
	if len(view.skin_weights) < size_of(Skin_Weights) do return nil
	count := len(view.skin_weights) / size_of(Skin_Weights)
	return ([^]Skin_Weights)(raw_data(view.skin_weights))[:count]
}
