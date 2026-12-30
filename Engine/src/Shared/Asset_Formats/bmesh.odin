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
BMESH_FLAG_SKIN_PACKED   :: u32(1 << 3)
BMESH_FLAG_MESHLETS      :: u32(1 << 4)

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
// Meshlet payload (only present with BMESH_FLAG_MESHLETS). Offsets inside
// MESHLET_DESCRIPTORS / MESHLET_DRAW_DESCRIPTORS are submesh-local; the loader
// rebases them into the model-global arrays it uploads.
BMESH_SECTION_MESHLET_SUBMESH     :: u32(14)
BMESH_SECTION_MESHLET_DESCRIPTORS :: u32(15)
BMESH_SECTION_MESHLET_VERTICES    :: u32(16)
BMESH_SECTION_MESHLET_TRIANGLES   :: u32(17)
BMESH_SECTION_MESHLET_DRAWS       :: u32(18)
BMESH_SECTION_MESHLET_COLLIDERS   :: u32(19)
// IMPORT_SOURCE is additive: it names the scene (glTF/GLB) this mesh was
// cooked from, so the editor can reimport a mesh asset without a manifest.
BMESH_SECTION_IMPORT_SOURCE       :: u32(20)
// SIMPLE_COLLISION is additive: cooked simple collision shapes, quantized hull
// points and complex-mesh indices (see mesh_collision.odin).
BMESH_SECTION_SIMPLE_COLLISION    :: u32(21)
// SOCKETS is additive: authored named local transforms relative to the mesh
// root. Static meshes resolve them from this table; skeletal meshes live on
// their skeleton instead.
BMESH_SECTION_SOCKETS             :: u32(22)
// MATERIAL_SOURCE is additive: the cooked .bmat container a standalone mesh
// (one without a referencing .bmodel) binds for its material lookups.
BMESH_SECTION_MATERIAL_SOURCE     :: u32(23)
// VERTEX_WIND is additive: per-vertex GPU wind data (pivot + packed
// branch/trunk/droop weights and phase). Only foliage-authored meshes carry it.
BMESH_SECTION_VERTEX_WIND         :: u32(24)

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

BMESH_Import_Source :: struct #packed {
	source_offset: u32,
}

BMESH_Material_Source :: struct #packed {
	source_offset: u32,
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

// Gpu_Vertex_Wind_V1 is the legacy 16-byte wind record (pivot + packed).
// Kept so pre-clump-shading meshes still load; Gpu_Vertex_Wind adds the extra
// word and pads to the 32-byte std430 stride.
Gpu_Vertex_Wind_V1 :: struct {
	pivot:  Vec3,
	packed: u32,
}

// Gpu_Vertex_Wind is the optional per-vertex foliage wind payload. `pivot` is
// the model-space limb base the vertex rotates around; `packed` holds four
// unorm8 values: branch weight, trunk sway weight, droop weight and phase.
// `extra` carries the clump interior shadow (unorm8 in bits 0..7, 255 = lit),
// the leaf-card flag (bit 8), the independent flutter phase (unorm8 in bits
// 9..16), the geodesic distance from the limb root in 2 mm units (14-bit unorm
// in bits 17..30) and a marker in bit 31 for payloads carrying the trailing
// local coefficient words. The three trailing pad words carry the per-branch
// hierarchy sway coefficients (pad[0]: primary C,S int16 /1024; pad[1]:
// leaf distal reach in metres f32 bits; pad[2]: secondary C,S int16 /1024).
// Meshes without the VERTEX_WIND section carry no wind payload.
Gpu_Vertex_Wind :: struct {
	pivot:  Vec3,
	packed: u32,
	extra:  u32,
	// Pad to the GLSL std430 array stride (vec3 aligns to 16, size rounds to
	// a 32-byte stride).
	pad:    [3]u32,
}

GPU_VERTEX_WIND_CARD_BIT :: u32(1 << 8)
GPU_VERTEX_WIND_FLUTTER_SHIFT :: u32(9)
GPU_VERTEX_WIND_DIST_SHIFT :: u32(17)
GPU_VERTEX_WIND_DIST_MAX_UNITS :: u32(0x3FFF)
GPU_VERTEX_WIND_DIST_SCALE :: f32(500.0)
GPU_VERTEX_WIND_NEW_BIT :: u32(1 << 31)
GPU_VERTEX_WIND_LOCAL_SCALE :: f32(1024.0)

@(private)
gpu_vertex_wind_quant_i16 :: #force_inline proc(v: f32) -> u32 {
	q := i32(clamp(v * GPU_VERTEX_WIND_LOCAL_SCALE, -32767.0, 32767.0))
	return u32(q & 0xFFFF)
}

// gpu_vertex_wind_distance_bits packs a limb geodesic distance (metres) into
// the shared extra-bit layout: 2 mm steps, up to 32.766 m.
gpu_vertex_wind_distance_bits :: #force_inline proc(distance: f32) -> u32 {
	units := u32(clamp(distance * GPU_VERTEX_WIND_DIST_SCALE, 0, f32(GPU_VERTEX_WIND_DIST_MAX_UNITS)) + 0.5)
	return units << GPU_VERTEX_WIND_DIST_SHIFT
}

gpu_vertex_wind_extra_flags :: #force_inline proc(
	leaf_card: bool,
	flutter_phase: f32,
) -> u32 {
	q := u32(clamp(flutter_phase, 0, 1) * 255.0 + 0.5)
	return (leaf_card ? GPU_VERTEX_WIND_CARD_BIT : 0) | (q << GPU_VERTEX_WIND_FLUTTER_SHIFT)
}

gpu_vertex_wind_pack :: #force_inline proc(
	pivot: [3]f32,
	branch, trunk, droop, phase: f32,
	interior_shadow: f32 = 1.0,
	leaf_card := false,
	flutter_phase: f32 = 0.0,
	wind_distance: f32 = 0.0,
	local_c: f32 = 0.0,
	local_s: f32 = 0.0,
	leaf_local: f32 = 0.0,
	local_c2: f32 = 0.0,
	local_s2: f32 = 0.0,
) -> Gpu_Vertex_Wind {
	quant :: proc(v: f32) -> u32 {
		return u32(clamp(v, 0, 1) * 255.0 + 0.5)
	}
	return Gpu_Vertex_Wind {
		pivot = Vec3{pivot[0], pivot[1], pivot[2]},
		packed = quant(branch) | (quant(trunk) << 8) | (quant(droop) << 16) | (quant(phase) << 24),
		extra = quant(interior_shadow) | (leaf_card ? GPU_VERTEX_WIND_CARD_BIT : 0) |
			(quant(flutter_phase) << GPU_VERTEX_WIND_FLUTTER_SHIFT) |
			gpu_vertex_wind_distance_bits(wind_distance) | GPU_VERTEX_WIND_NEW_BIT,
		pad = {
			gpu_vertex_wind_quant_i16(local_c) | (gpu_vertex_wind_quant_i16(local_s) << 16),
			transmute(u32)leaf_local,
			gpu_vertex_wind_quant_i16(local_c2) | (gpu_vertex_wind_quant_i16(local_s2) << 16),
		},
	}
}

gpu_vertex_wind_expand_v1 :: #force_inline proc(v1: Gpu_Vertex_Wind_V1) -> Gpu_Vertex_Wind {
	return Gpu_Vertex_Wind {
		pivot = v1.pivot,
		packed = v1.packed,
		extra = 255,
	}
}

gpu_vertex_wind_unpack :: proc(w: Gpu_Vertex_Wind) -> (pivot: [3]f32, branch, trunk, droop, phase: f32) {
	pivot = {w.pivot.x, w.pivot.y, w.pivot.z}
	branch = f32(w.packed & 0xFF) / 255.0
	trunk = f32((w.packed >> 8) & 0xFF) / 255.0
	droop = f32((w.packed >> 16) & 0xFF) / 255.0
	phase = f32((w.packed >> 24) & 0xFF) / 255.0
	return
}

gpu_vertex_wind_interior :: #force_inline proc(w: Gpu_Vertex_Wind) -> f32 {
	return f32(w.extra & 0xFF) / 255.0
}

gpu_vertex_wind_is_card :: #force_inline proc(w: Gpu_Vertex_Wind) -> bool {
	return (w.extra & GPU_VERTEX_WIND_CARD_BIT) != 0
}

gpu_vertex_wind_flutter_phase :: #force_inline proc(w: Gpu_Vertex_Wind) -> f32 {
	return f32((w.extra >> GPU_VERTEX_WIND_FLUTTER_SHIFT) & 0xFF) / 255.0
}

gpu_vertex_wind_distance :: #force_inline proc(w: Gpu_Vertex_Wind) -> f32 {
	units := (w.extra >> GPU_VERTEX_WIND_DIST_SHIFT) & GPU_VERTEX_WIND_DIST_MAX_UNITS
	return f32(units) / GPU_VERTEX_WIND_DIST_SCALE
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

// Meshlet payload mirrors BF_GPU.Gpu_Types and Mesh.glsl. One descriptor per
// cluster; offsets are element offsets into the concatenated vertex-index
// (u32) and triangle (u8, three per triangle) arrays.
Gpu_Meshlet_Descriptor :: struct #packed {
	vertex_indices_offset:   u32,
	vertex_count:            u32,
	triangle_indices_offset: u32,
	triangle_count:          u32,
}

// Gpu_Meshlet_Draw_Descriptor describes one (submesh, lod) cluster range. The
// file stores it submesh-local; the loader lays the GPU table out per
// mesh*4 + lod.
Gpu_Meshlet_Draw_Descriptor :: struct #packed {
	meshlet_offset: u32,
	meshlet_count:  u32,
	material_index: u32,
	padding:        u32,
}

// Gpu_Meshlet_Collider is the per-cluster culling data the task shader reads.
// The normal cone (apex / axis / cutoff) matches meshopt_computeMeshletBounds.
Gpu_Meshlet_Collider :: struct {
	center:   Vec3,
	radius:   f32,
	aabb_min: Vec3,
	padding0: f32,
	aabb_max: Vec3,
	padding1: f32,
	apex:     Vec3,
	cutoff:   f32,
	axis:     Vec3,
	padding2: f32,
}

// BMESH_Meshlet_Submesh records where one submesh's meshlet payload starts and
// how large it is. Ranges are submesh-local.
BMESH_Meshlet_Submesh :: struct #packed {
	vertex_index_offset:   u32,
	vertex_index_count:    u32,
	triangle_index_offset: u32,
	triangle_index_count:  u32,
	meshlet_offset:        u32,
	meshlet_count:         u32,
	draw_offset:           u32,
	draw_count:            u32,
}

// Per-vertex skin binding, one entry per vertex in the shared vertex order.
//
// The compact form packs four 8-bit joint indices into one u32 and four 8-bit
// normalized weights into a second u32 (8 bytes/vertex). BMESH_FLAG_SKIN_PACKED
// marks it; legacy files keep the wide form below and stay readable.
Skin_Joint_Indices :: struct #packed {
	indices: u32,
}

Skin_Weights :: struct #packed {
	weights: u32,
}

// Legacy wide skin records, read when BMESH_FLAG_SKIN_PACKED is absent.
Skin_Joint_Indices_Wide :: struct #packed {
	indices: [4]u32,
}

Skin_Weights_Wide :: struct #packed {
	weights: [4]f32,
}

// skin_pack_indices packs four byte joint indices, least significant first.
skin_pack_indices :: #force_inline proc(idx: [4]u8) -> u32 {
	return u32(idx[0]) | u32(idx[1]) << 8 | u32(idx[2]) << 16 | u32(idx[3]) << 24
}

skin_unpack_indices :: #force_inline proc(v: u32) -> [4]u8 {
	return {u8(v & 0xFF), u8((v >> 8) & 0xFF), u8((v >> 16) & 0xFF), u8((v >> 24) & 0xFF)}
}

// skin_pack_weights quantizes four weights to unorm8 (round to nearest).
skin_pack_weights :: proc(w: [4]f32) -> u32 {
	out: u32
	for i in 0 ..< 4 {
		c := w[i]
		if c < 0 do c = 0
		if c > 1 do c = 1
		out |= u32(c * 255.0 + 0.5) << uint(i * 8)
	}
	return out
}

// skin_unpack_weights decodes four unorm8 weights and renormalizes them so the
// skin blend stays affine after quantization.
skin_unpack_weights :: proc(v: u32) -> [4]f32 {
	w: [4]f32
	sum: f32
	for i in 0 ..< 4 {
		w[i] = f32((v >> uint(i * 8)) & 0xFF) / 255.0
		sum += w[i]
	}
	if sum > 1e-6 {
		inv := 1.0 / sum
		for i in 0 ..< 4 do w[i] *= inv
	}
	return w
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
	vertex_wind:    []u8,
	mesh_collider:  []u8,
	gpu_lods:       []u8,
	// Borrowed skin sections (empty unless BMESH_FLAG_HAS_SKIN is set).
	joint_indices:  []u8,
	skin_weights:   []u8,
	// Per-submesh metadata, indexed by BMESH_Submesh_Header order. The
	// concatenated GPU arrays carry one dequant / collider per submesh.
	dequants:       []Gpu_Mesh_Dequant,
	colliders:      []Gpu_Mesh_Collider,
	// Meshlet payload (empty unless BMESH_FLAG_MESHLETS is set).
	meshlet_submeshes:    []BMESH_Meshlet_Submesh,
	meshlet_descriptors:  []Gpu_Meshlet_Descriptor,
	meshlet_draws:        []Gpu_Meshlet_Draw_Descriptor,
	meshlet_vertices:     []u32,
	meshlet_triangles:    []u8,
	meshlet_colliders:    []Gpu_Meshlet_Collider,
	has_meshlets:   bool,
	// First submesh's dequant, kept for the common single-submesh file.
	dequant:        Gpu_Mesh_Dequant,
	has_dequant:    bool,
	submeshes:      []BMESH_Submesh_Header,
	lods:           []BMESH_LOD_Entry,
	// import_source_offset points into STRINGS when the file carries an
	// IMPORT_SOURCE section; has_import_source guards the empty case because
	// offset 0 is a valid string-table entry.
	has_import_source:    bool,
	import_source_offset: u32,
	// material_source_offset points into STRINGS when MATERIAL_SOURCE is present.
	has_material_source:    bool,
	material_source_offset: u32,
	// Cooked simple collision (empty unless BMESH_SECTION_SIMPLE_COLLISION is
	// present). Parsed on load without touching GPU state.
	collision_header:  BMESH_Simple_Collision_Header,
	collision_shapes:  []BMESH_Collision_Shape,
	collision_points:  [][3]i16,
	collision_indices: []u32,
	has_collision:     bool,
	sockets:           []Asset_Socket,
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
	if import_bytes := container_section(&container, BMESH_SECTION_IMPORT_SOURCE);
	   len(import_bytes) >= size_of(BMESH_Import_Source) {
		import_record: BMESH_Import_Source
		if read_struct_at(import_bytes, &import_record) {
			view.import_source_offset = import_record.source_offset
			view.has_import_source = true
		}
	}
	if material_bytes := container_section(&container, BMESH_SECTION_MATERIAL_SOURCE);
	   len(material_bytes) >= size_of(BMESH_Material_Source) {
		material_record: BMESH_Material_Source
		if read_struct_at(material_bytes, &material_record) {
			view.material_source_offset = material_record.source_offset
			view.has_material_source = true
		}
	}
	view.vertices = container_section(&container, BMESH_SECTION_VERTICES)
	view.indices = container_section(&container, BMESH_SECTION_INDICES)
	view.gpu_positions = container_section(&container, BMESH_SECTION_GPU_POSITIONS)
	view.gpu_attributes = container_section(&container, BMESH_SECTION_GPU_ATTRIBUTES)
	view.vertex_wind = container_section(&container, BMESH_SECTION_VERTEX_WIND)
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

	// Meshlet sections. A file without them (or with the flag cleared) simply
	// renders through the traditional pipeline.
	if (container.header.flags & BMESH_FLAG_MESHLETS) != 0 {
		if raw := container_section(&container, BMESH_SECTION_MESHLET_SUBMESH);
		   len(raw) > 0 && len(raw) % size_of(BMESH_Meshlet_Submesh) == 0 {
			count := len(raw) / size_of(BMESH_Meshlet_Submesh)
			view.meshlet_submeshes = make([]BMESH_Meshlet_Submesh, count, allocator)
			runtime.mem_copy(raw_data(view.meshlet_submeshes), raw_data(raw), count * size_of(BMESH_Meshlet_Submesh))
		}
		if raw := container_section(&container, BMESH_SECTION_MESHLET_DESCRIPTORS);
		   len(raw) > 0 && len(raw) % size_of(Gpu_Meshlet_Descriptor) == 0 {
			count := len(raw) / size_of(Gpu_Meshlet_Descriptor)
			view.meshlet_descriptors = make([]Gpu_Meshlet_Descriptor, count, allocator)
			runtime.mem_copy(raw_data(view.meshlet_descriptors), raw_data(raw), count * size_of(Gpu_Meshlet_Descriptor))
		}
		if raw := container_section(&container, BMESH_SECTION_MESHLET_DRAWS);
		   len(raw) > 0 && len(raw) % size_of(Gpu_Meshlet_Draw_Descriptor) == 0 {
			count := len(raw) / size_of(Gpu_Meshlet_Draw_Descriptor)
			view.meshlet_draws = make([]Gpu_Meshlet_Draw_Descriptor, count, allocator)
			runtime.mem_copy(raw_data(view.meshlet_draws), raw_data(raw), count * size_of(Gpu_Meshlet_Draw_Descriptor))
		}
		if raw := container_section(&container, BMESH_SECTION_MESHLET_VERTICES);
		   len(raw) > 0 && len(raw) % size_of(u32) == 0 {
			count := len(raw) / size_of(u32)
			view.meshlet_vertices = make([]u32, count, allocator)
			runtime.mem_copy(raw_data(view.meshlet_vertices), raw_data(raw), count * size_of(u32))
		}
		if raw := container_section(&container, BMESH_SECTION_MESHLET_TRIANGLES); len(raw) > 0 {
			view.meshlet_triangles = make([]u8, len(raw), allocator)
			runtime.mem_copy(raw_data(view.meshlet_triangles), raw_data(raw), len(raw))
		}
		if raw := container_section(&container, BMESH_SECTION_MESHLET_COLLIDERS);
		   len(raw) > 0 && len(raw) % size_of(Gpu_Meshlet_Collider) == 0 {
			count := len(raw) / size_of(Gpu_Meshlet_Collider)
			view.meshlet_colliders = make([]Gpu_Meshlet_Collider, count, allocator)
			runtime.mem_copy(raw_data(view.meshlet_colliders), raw_data(raw), count * size_of(Gpu_Meshlet_Collider))
		}
		view.has_meshlets = len(view.meshlet_submeshes) > 0 &&
			len(view.meshlet_descriptors) > 0 && len(view.meshlet_vertices) > 0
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

	if coll_bytes := container_section(&container, BMESH_SECTION_SIMPLE_COLLISION); len(coll_bytes) > 0 {
		if !bmesh_parse_collision(&view, coll_bytes) {
			bmesh_view_destroy(&view)
			return {}, false
		}
		view.has_collision = true
	}

	if socket_bytes := container_section(&container, BMESH_SECTION_SOCKETS); len(socket_bytes) > 0 {
		if len(socket_bytes) % size_of(Asset_Socket) != 0 {
			bmesh_view_destroy(&view)
			return {}, false
		}
		count := len(socket_bytes) / size_of(Asset_Socket)
		view.sockets = make([]Asset_Socket, count, allocator)
		runtime.mem_copy(raw_data(view.sockets), raw_data(socket_bytes), len(socket_bytes))
	}

	// A cooked runtime mesh MUST carry the GPU-ready arrays; fail loudly
	// instead of uploading garbage.
	if len(view.gpu_positions) == 0 || len(view.gpu_attributes) == 0 {
		bmesh_view_destroy(&view)
		return {}, false
	}
	return view, true
}

@(private)
bmesh_parse_collision :: proc(view: ^Bmesh_View, bytes: []u8) -> bool {
	header: BMESH_Simple_Collision_Header
	if !read_struct_at(bytes, &header) do return false

	shapes_start := size_of(BMESH_Simple_Collision_Header)
	shapes_end := shapes_start + int(header.shape_count) * size_of(BMESH_Collision_Shape)
	points_end := shapes_end + int(header.point_count) * size_of([3]i16)
	indices_end := points_end + int(header.index_count) * size_of(u32)
	if shapes_end < shapes_start || indices_end > len(bytes) do return false
	if indices_end != len(bytes) do return false

	view.collision_header = header
	if header.shape_count > 0 {
		view.collision_shapes = make([]BMESH_Collision_Shape, int(header.shape_count), view.allocator)
		runtime.mem_copy(raw_data(view.collision_shapes), raw_data(bytes[shapes_start:shapes_end]), shapes_end - shapes_start)
	}
	if header.point_count > 0 {
		view.collision_points = make([][3]i16, int(header.point_count), view.allocator)
		runtime.mem_copy(raw_data(view.collision_points), raw_data(bytes[shapes_end:points_end]), points_end - shapes_end)
	}
	if header.index_count > 0 {
		view.collision_indices = make([]u32, int(header.index_count), view.allocator)
		runtime.mem_copy(raw_data(view.collision_indices), raw_data(bytes[points_end:indices_end]), indices_end - points_end)
	}

	for shape in view.collision_shapes {
		if shape.point_count > 0 && int(shape.point_offset) + int(shape.point_count) > int(header.point_count) do return false
		if shape.index_count > 0 {
			if int(shape.index_offset) + int(shape.index_count) > int(header.index_count) do return false
			for i in 0 ..< int(shape.index_count) {
				if view.collision_indices[int(shape.index_offset) + i] >= shape.point_count do return false
			}
		}
	}
	return true
}

bmesh_view_destroy :: proc(view: ^Bmesh_View) {
	if view == nil do return
	if view.dequants != nil do delete(view.dequants, view.allocator)
	if view.colliders != nil do delete(view.colliders, view.allocator)
	if view.collision_shapes != nil do delete(view.collision_shapes, view.allocator)
	if view.collision_points != nil do delete(view.collision_points, view.allocator)
	if view.collision_indices != nil do delete(view.collision_indices, view.allocator)
	if view.meshlet_submeshes != nil do delete(view.meshlet_submeshes, view.allocator)
	if view.meshlet_descriptors != nil do delete(view.meshlet_descriptors, view.allocator)
	if view.meshlet_draws != nil do delete(view.meshlet_draws, view.allocator)
	if view.meshlet_vertices != nil do delete(view.meshlet_vertices, view.allocator)
	if view.meshlet_triangles != nil do delete(view.meshlet_triangles, view.allocator)
	if view.meshlet_colliders != nil do delete(view.meshlet_colliders, view.allocator)
	if view.submeshes != nil do delete(view.submeshes, view.allocator)
	if view.lods != nil do delete(view.lods, view.allocator)
	if view.sockets != nil do delete(view.sockets, view.allocator)
	container_destroy(&view.container, view.allocator)
	view^ = {}
}

bmesh_string :: #force_inline proc(view: ^Bmesh_View, offset: u32) -> string {
	return string_at(view.strings, offset)
}

// bmesh_import_source returns the scene (glTF/GLB) this mesh was cooked from,
// or "" when the file predates the IMPORT_SOURCE section.
bmesh_import_source :: proc(view: ^Bmesh_View) -> string {
	if view == nil || !view.has_import_source do return ""
	return string_at(view.strings, view.import_source_offset)
}

// bmesh_socket_name returns an authored static socket's name, or "".
bmesh_socket_name :: proc(view: ^Bmesh_View, index: int) -> string {
	if view == nil || index < 0 || index >= len(view.sockets) do return ""
	return asset_socket_name(view.strings, view.sockets[index])
}

// bmesh_material_source returns the cooked .bmat source assigned to a
// standalone mesh, or "" when none is set.
bmesh_material_source :: proc(view: ^Bmesh_View) -> string {
	if view == nil || !view.has_material_source do return ""
	return string_at(view.strings, view.material_source_offset)
}

bmesh_index_stride :: #force_inline proc(view: ^Bmesh_View) -> u32 {
	return view.info.index_format == 0 ? 2 : 4
}

bmesh_has_skin :: #force_inline proc(view: ^Bmesh_View) -> bool {
	return (view.container.header.flags & BMESH_FLAG_HAS_SKIN) != 0 &&
	       len(view.joint_indices) > 0 && len(view.skin_weights) > 0
}

bmesh_skin_is_packed :: #force_inline proc(view: ^Bmesh_View) -> bool {
	return (view.container.header.flags & BMESH_FLAG_SKIN_PACKED) != 0
}

bmesh_has_meshlets :: #force_inline proc(view: ^Bmesh_View) -> bool {
	return view.has_meshlets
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

bmesh_skin_indices_wide :: #force_inline proc(view: ^Bmesh_View) -> []Skin_Joint_Indices_Wide {
	if len(view.joint_indices) < size_of(Skin_Joint_Indices_Wide) do return nil
	count := len(view.joint_indices) / size_of(Skin_Joint_Indices_Wide)
	return ([^]Skin_Joint_Indices_Wide)(raw_data(view.joint_indices))[:count]
}

bmesh_skin_weights_wide :: #force_inline proc(view: ^Bmesh_View) -> []Skin_Weights_Wide {
	if len(view.skin_weights) < size_of(Skin_Weights_Wide) do return nil
	count := len(view.skin_weights) / size_of(Skin_Weights_Wide)
	return ([^]Skin_Weights_Wide)(raw_data(view.skin_weights))[:count]
}

bmesh_has_collision :: #force_inline proc(view: ^Bmesh_View) -> bool {
	return view != nil && view.has_collision
}

// bmesh_collision_point dequantizes one shared collision point.
bmesh_collision_point :: proc(view: ^Bmesh_View, index: int) -> [3]f32 {
	if view == nil || index < 0 || index >= len(view.collision_points) do return {}
	return collision_dequantize_point(
		view.collision_header.point_scale,
		view.collision_header.point_bias,
		view.collision_points[index],
	)
}

// bmesh_collision_shape_point dequantizes point `local_index` of a shape's
// point range (convex hull points or complex mesh vertices).
bmesh_collision_shape_point :: proc(view: ^Bmesh_View, shape: BMESH_Collision_Shape, local_index: int) -> [3]f32 {
	if local_index < 0 || local_index >= int(shape.point_count) do return {}
	return bmesh_collision_point(view, int(shape.point_offset) + local_index)
}
