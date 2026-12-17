// Modular foliage assets attached at the foliage socket catalog. Attachment
// references are asset-root-relative `.bmodel` sources; each minimal cooked
// `.bmesh` mesh is decoded and instanced at matching sockets, skinned through
// the socket's owner segment. A missing or invalid asset never fails a
// species: procedural geometry remains as the fallback.
package BF_Foliage

import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

import mth "../../Core/BF_Math"
import formats "../../Shared/Asset_Formats"

FOLIAGE_MAX_MODULAR_ASSETS :: 16

// Foliage_Modular_Attachment binds one modular model asset to sockets of a
// kind. An empty `socket_name` matches every socket of that kind. For leaf
// cluster sockets `replace_procedural` replaces procedural leaves when the
// asset resolves; otherwise procedural geometry always remains.
Foliage_Modular_Attachment :: struct {
	enabled:            bool,
	socket_kind:        Foliage_Socket_Kind,
	socket_name:        string, // owned, empty = every socket of the kind
	asset:              Foliage_Asset_Ref, // .bmodel, asset-root-relative
	replace_procedural: bool,
	scale:              f32,
}

Foliage_Modular :: struct {
	attachments: []Foliage_Modular_Attachment,
}

foliage_modular_attachment_default :: proc(
	kind: Foliage_Socket_Kind,
	source: string = "",
	allocator: mem.Allocator = context.allocator,
) -> Foliage_Modular_Attachment {
	out := Foliage_Modular_Attachment {
		enabled            = true,
		socket_kind        = kind,
		asset              = Foliage_Asset_Ref{kind = .Model},
		replace_procedural = kind == .Leaf_Cluster,
		scale              = 1,
	}
	if len(source) > 0 do out.asset.source = strings.clone(source, allocator)
	return out
}

foliage_modular_find_kind :: proc(species: ^Foliage_Species, kind: Foliage_Socket_Kind) -> int {
	if species == nil do return -1
	for &att, i in species.modular.attachments {
		if att.socket_kind == kind do return i
	}
	return -1
}

// foliage_modular_set_asset updates the first binding of a socket kind from an
// authored asset source. An empty source removes the binding.
foliage_modular_set_asset :: proc(
	species: ^Foliage_Species,
	kind: Foliage_Socket_Kind,
	source: string,
	replace_procedural: bool,
	allocator: mem.Allocator = context.allocator,
) -> bool {
	if species == nil do return false
	replace := replace_procedural && kind == .Leaf_Cluster
	attachments := species.modular.attachments
	index := foliage_modular_find_kind(species, kind)

	if len(source) == 0 {
		if index < 0 do return false
		att := attachments[index]
		if len(att.socket_name) > 0 do delete(att.socket_name, allocator)
		if len(att.asset.source) > 0 do delete(att.asset.source, allocator)
		if len(attachments) == 1 {
			delete(attachments, allocator)
			species.modular.attachments = nil
		} else {
			next := make([]Foliage_Modular_Attachment, len(attachments) - 1, allocator)
			if index > 0 do copy(next[:index], attachments[:index])
			if index + 1 < len(attachments) {
				copy(next[index:], attachments[index + 1:])
			}
			delete(attachments, allocator)
			species.modular.attachments = next
		}
		return true
	}

	if index >= 0 {
		att := &attachments[index]
		changed := att.asset.source != source ||
			att.asset.kind != .Model ||
			att.replace_procedural != replace ||
			!att.enabled
		if !changed do return false
		next_source := strings.clone(source, allocator)
		if len(att.asset.source) > 0 do delete(att.asset.source, allocator)
		att.asset.source = next_source
		att.asset.kind = .Model
		att.replace_procedural = replace
		att.enabled = true
		if !(att.scale > 0 && att.scale <= 1000) do att.scale = 1
		return true
	}

	if len(attachments) >= FOLIAGE_MAX_MODULAR_ASSETS do return false
	att := foliage_modular_attachment_default(kind, source, allocator)
	att.replace_procedural = replace
	next := make([]Foliage_Modular_Attachment, len(attachments) + 1, allocator)
	if len(attachments) > 0 do copy(next, attachments)
	next[len(attachments)] = att
	if attachments != nil do delete(attachments, allocator)
	species.modular.attachments = next
	return true
}

@(private)
foliage_modular_path :: proc(
	asset_root, source: string,
	allocator: mem.Allocator,
) -> string {
	if len(source) == 0 do return ""
	if len(asset_root) == 0 || filepath.is_abs(source) {
		return strings.clone(source, allocator)
	}
	joined, err := filepath.join({asset_root, source}, allocator)
	if err != nil do return ""
	return joined
}

Foliage_Modular_Vertex :: struct {
	position: [3]f32,
	normal:   [3]f32,
	tangent:  [4]f32,
	uv:       [2]f32,
}

@(private)
Foliage_Resolved_Modular :: struct {
	kind:               Foliage_Socket_Kind,
	socket_name:        string, // borrowed from the species snapshot
	replace_procedural: bool,
	scale:              f32,
	material:           Foliage_Material,
	vertices:           []Foliage_Modular_Vertex,
	indices:            []u32,
}

@(private)
foliage_modular_resolved_free :: proc(
	resolved: ^[dynamic]Foliage_Resolved_Modular,
	allocator: mem.Allocator,
) {
	if resolved == nil do return
	for &mesh in resolved^ {
		if mesh.vertices != nil do delete(mesh.vertices, allocator)
		if mesh.indices != nil do delete(mesh.indices, allocator)
	}
	if resolved^ != nil do delete(resolved^)
	resolved^ = nil
}

@(private)
foliage_modular_read_index :: proc(bytes: []u8, offset, stride: int) -> (u32, bool) {
	if offset < 0 || stride <= 0 || offset + stride > len(bytes) do return 0, false
	if stride == 2 {
		value: u16
		mem.copy(&value, raw_data(bytes[offset:]), size_of(u16))
		return u32(value), true
	}
	value: u32
	mem.copy(&value, raw_data(bytes[offset:]), size_of(u32))
	return value, true
}

@(private)
foliage_modular_decode_position :: proc(
	record: formats.Gpu_Vertex_Position,
	dq: formats.Gpu_Mesh_Dequant,
) -> [3]f32 {
	scale := f32(1.0 / 65535.0)
	return {
		f32(record.packed[0] >> 16) * scale * dq.position_scale.x + dq.position_bias.x,
		f32(record.packed[0] & 0xFFFF) * scale * dq.position_scale.y + dq.position_bias.y,
		f32(record.packed[1] >> 16) * scale * dq.position_scale.z + dq.position_bias.z,
	}
}

@(private)
foliage_modular_decode_attributes :: proc(
	record: formats.Gpu_Vertex_Attributes,
	dq: formats.Gpu_Mesh_Dequant,
) -> (
	normal: [3]f32,
	tangent: [4]f32,
	uv: [2]f32,
) {
	// Mirrors decodeGpuNormal / decodeGpuTangent / decodeGpuUV in Mesh.glsl.
	nx := f32(record.packed[0] & 0xFF) * (2.0 / 255.0) - 1.0
	ny := f32((record.packed[0] >> 8) & 0xFF) * (2.0 / 255.0) - 1.0
	n := [3]f32{nx, ny, 1.0 - abs(nx) - abs(ny)}
	n_len := foliage_vec_len(n)
	if n_len > 1e-6 {
		normal = {n[0] / n_len, n[1] / n_len, n[2] / n_len}
	} else {
		normal = {0, 0, 1}
	}

	tx := f32((record.packed[0] >> 16) & 0xFF) * (2.0 / 255.0) - 1.0
	ty := f32((record.packed[0] >> 24) & 0xFE) * (2.0 / 254.0) - 1.0
	t := [3]f32{tx, ty, 1.0 - abs(tx) - abs(ty)}
	t_len := foliage_vec_len(t)
	if t_len > 1e-6 {
		tangent[0] = t[0] / t_len
		tangent[1] = t[1] / t_len
		tangent[2] = t[2] / t_len
	} else {
		tangent[0] = 1
	}
	handedness := f32(-1)
	if ((record.packed[0] >> 24) & 1) != 0 do handedness = 1
	tangent[3] = handedness

	scale := f32(1.0 / 65535.0)
	uv = {
		f32(record.packed[1] & 0xFFFF) * scale * dq.uv_scale.x + dq.uv_bias.x,
		f32(record.packed[1] >> 16) * scale * dq.uv_scale.y + dq.uv_bias.y,
	}
	return
}

@(private)
foliage_modular_append_bmesh :: proc(
	view: ^formats.Bmesh_View,
	slot: int,
	vertices: ^[dynamic]Foliage_Modular_Vertex,
	indices: ^[dynamic]u32,
	allocator: mem.Allocator,
) -> bool {
	if view == nil || len(view.submeshes) == 0 || !view.has_dequant do return false
	sub_index := slot
	if sub_index < 0 || sub_index >= len(view.submeshes) do sub_index = 0
	sub := view.submeshes[sub_index]

	pos_count := len(view.gpu_positions) / size_of(formats.Gpu_Vertex_Position)
	attr_count := len(view.gpu_attributes) / size_of(formats.Gpu_Vertex_Attributes)
	base := int(sub.vertex_offset)
	count := int(sub.vertex_count)
	if count <= 0 || base < 0 || base + count > pos_count || base + count > attr_count {
		return false
	}
	stride := int(formats.bmesh_index_stride(view))
	index_offset := int(sub.index_offset)
	index_count := int(sub.index_count)
	if stride <= 0 || index_count < 3 || index_offset < 0 ||
	   index_offset + index_count * stride > len(view.indices) {
		return false
	}

	local_indices := make([dynamic]u32, 0, index_count, allocator)
	defer delete(local_indices)
	for tri in 0 ..< index_count / 3 {
		i0, ok0 := foliage_modular_read_index(view.indices, index_offset + (tri * 3 + 0) * stride, stride)
		i1, ok1 := foliage_modular_read_index(view.indices, index_offset + (tri * 3 + 1) * stride, stride)
		i2, ok2 := foliage_modular_read_index(view.indices, index_offset + (tri * 3 + 2) * stride, stride)
		if !ok0 || !ok1 || !ok2 do continue
		if int(i0) < base || int(i1) < base || int(i2) < base do continue
		if int(i0) >= base + count || int(i1) >= base + count || int(i2) >= base + count do continue
		append(&local_indices, i0 - u32(base), i1 - u32(base), i2 - u32(base))
	}
	if len(local_indices) == 0 do return false

	dq := view.dequant
	if len(view.dequants) > 0 {
		dq_index := sub_index
		if dq_index >= len(view.dequants) do dq_index = len(view.dequants) - 1
		dq = view.dequants[dq_index]
	}
	positions := cast([^]formats.Gpu_Vertex_Position)raw_data(view.gpu_positions)
	attributes := cast([^]formats.Gpu_Vertex_Attributes)raw_data(view.gpu_attributes)
	vertex_base := u32(len(vertices^))
	for i in 0 ..< count {
		global := base + i
		normal, tangent, uv := foliage_modular_decode_attributes(attributes[global], dq)
		append(vertices, Foliage_Modular_Vertex {
			position = foliage_modular_decode_position(positions[global], dq),
			normal   = normal,
			tangent  = tangent,
			uv       = uv,
		})
	}
	for index in local_indices do append(indices, index + vertex_base)
	return true
}

@(private)
foliage_modular_load_model :: proc(
	model_path, asset_root: string,
	vertices: ^[dynamic]Foliage_Modular_Vertex,
	indices: ^[dynamic]u32,
	allocator: mem.Allocator,
	cancel: ^b32,
) -> bool {
	data, read_err := os.read_entire_file(model_path, allocator)
	if read_err != nil do return false
	defer delete(data, allocator)
	view, parsed := formats.bmodel_view_parse(data, allocator)
	if !parsed do return false
	defer formats.bmodel_view_destroy(&view)

	for &mesh in view.meshes {
		if foliage_generation_cancelled(cancel) do return false
		bmesh_source := formats.bmodel_mesh_source(&view, mesh)
		if len(bmesh_source) == 0 do continue
		bmesh_path := foliage_modular_path(asset_root, bmesh_source, allocator)
		if len(bmesh_path) == 0 do continue
		bmesh_data, bmesh_err := os.read_entire_file(bmesh_path, allocator)
		delete(bmesh_path, allocator)
		if bmesh_err != nil do continue
		mesh_view, mesh_ok := formats.bmesh_view_parse(bmesh_data, allocator)
		if mesh_ok {
			_ = foliage_modular_append_bmesh(&mesh_view, int(mesh.slot), vertices, indices, allocator)
			formats.bmesh_view_destroy(&mesh_view)
		}
		delete(bmesh_data, allocator)
	}
	return len(vertices^) > 0 && len(indices^) >= 3
}

// foliage_modular_resolve loads every enabled attachment's model once. Missing
// or malformed assets are counted as fallbacks and left for procedural
// generation; they never fail the species.
@(private)
foliage_modular_resolve :: proc(
	species: ^Foliage_Species,
	asset_root: string,
	allocator: mem.Allocator,
	cancel: ^b32,
) -> (
	resolved: [dynamic]Foliage_Resolved_Modular,
	fallback_count: int,
) {
	if species == nil || len(species.modular.attachments) == 0 do return
	resolved = make([dynamic]Foliage_Resolved_Modular, 0, len(species.modular.attachments), allocator)
	for &att in species.modular.attachments {
		if foliage_generation_cancelled(cancel) do break
		if !att.enabled do continue
		if len(att.asset.source) == 0 || att.asset.kind != .Model {
			fallback_count += 1
			continue
		}
		model_path := foliage_modular_path(asset_root, att.asset.source, allocator)
		if len(model_path) == 0 {
			fallback_count += 1
			continue
		}
		vertices := make([dynamic]Foliage_Modular_Vertex, 0, 16, allocator)
		indices := make([dynamic]u32, 0, 16, allocator)
		ok := foliage_modular_load_model(model_path, asset_root, &vertices, &indices, allocator, cancel)
		delete(model_path, allocator)
		if foliage_generation_cancelled(cancel) {
			delete(vertices)
			delete(indices)
			break
		}
		if !ok {
			delete(vertices)
			delete(indices)
			fallback_count += 1
			continue
		}
		scale := att.scale
		if !(scale > 0) || math.is_nan(scale) || scale > 1000 do scale = 1
		material := Foliage_Material.Bark
		if att.socket_kind == .Leaf_Cluster do material = .Leaves
		append(&resolved, Foliage_Resolved_Modular {
			kind               = att.socket_kind,
			socket_name        = att.socket_name,
			replace_procedural = att.replace_procedural,
			scale              = scale,
			material           = material,
			vertices           = vertices[:],
			indices            = indices[:],
		})
	}
	if foliage_generation_cancelled(cancel) {
		foliage_modular_resolved_free(&resolved, allocator)
		return nil, fallback_count
	}
	return resolved, fallback_count
}

@(private)
foliage_modular_transform_direction :: proc(m: mth.Mat4, v: [3]f32) -> [3]f32 {
	out := [3]f32{
		m[0] * v[0] + m[4] * v[1] + m[8] * v[2],
		m[1] * v[0] + m[5] * v[1] + m[9] * v[2],
		m[2] * v[0] + m[6] * v[1] + m[10] * v[2],
	}
	return foliage_vec_norm(out)
}

@(private)
foliage_modular_vertex_color :: proc(
	species: ^Foliage_Species,
	mesh: ^Foliage_Resolved_Modular,
	socket: ^Foliage_Socket,
) -> [4]f32 {
	if mesh.material == .Leaves {
		anchor_id := socket.owner_anchor_id
		if anchor_id == 0 do anchor_id = socket.owner_segment_id
		return foliage_leaf_color(species, anchor_id)
	}
	base := FOLIAGE_BARK_COLOR
	if socket.kind == .Root_Tip do base = FOLIAGE_ROOT_COLOR
	shade := 0.88 + 0.24 * f32(socket.owner_segment_id & 0xFF) / 255.0
	return {base[0] * shade, base[1] * shade, base[2] * shade, 1}
}

@(private)
foliage_modular_attachment_matches_socket :: proc(
	mesh: ^Foliage_Resolved_Modular,
	socket: ^Foliage_Socket,
) -> bool {
	return foliage_socket_matches(socket, mesh.kind, mesh.socket_name)
}

@(private)
foliage_modular_append_mesh :: proc(
	b: ^Foliage_Builder,
	mesh: ^Foliage_Resolved_Modular,
	socket: ^Foliage_Socket,
) -> bool {
	if b == nil || mesh == nil || socket == nil do return false
	vert_count := len(mesh.vertices)
	tri_count := len(mesh.indices) / 3
	if vert_count == 0 || tri_count == 0 do return false
	if !foliage_builder_check(b, vert_count, tri_count) do return false
	submesh := &b.lod.submeshes[int(mesh.material)]

	scale := mesh.scale
	rot := quaternion(
		w = socket.rotation[3],
		x = socket.rotation[0],
		y = socket.rotation[1],
		z = socket.rotation[2],
	)
	rotate := mth.mat4_from_trs({}, rot, {scale, scale, scale})
	translate: [3]f32 = socket.position
	color := foliage_modular_vertex_color(b.species, mesh, socket)
	base := u32(len(submesh.vertices))

	for v in mesh.vertices {
		local_pos := mth.mat4_transform_point(rotate, v.position)
		position := [3]f32{
			local_pos[0] + translate[0],
			local_pos[1] + translate[1],
			local_pos[2] + translate[2],
		}
		normal := foliage_modular_transform_direction(rotate, v.normal)
		tangent_dir := foliage_modular_transform_direction(rotate, {v.tangent[0], v.tangent[1], v.tangent[2]})
		append(&submesh.vertices, Foliage_Vertex {
			position   = position,
			normal     = normal,
			tangent    = {tangent_dir[0], tangent_dir[1], tangent_dir[2], v.tangent[3]},
			uv         = v.uv,
			color      = color,
			segment_id = socket.owner_segment_id,
		})
	}
	for index in mesh.indices do append(&submesh.indices, index + base)
	b.vertices += vert_count
	b.triangles += tri_count
	return true
}

@(private)
foliage_modular_replace_anchor :: proc(
	resolved: []Foliage_Resolved_Modular,
	socket: ^Foliage_Socket,
) -> bool {
	if socket == nil || socket.kind != .Leaf_Cluster do return false
	for &mesh in resolved {
		if !mesh.replace_procedural do continue
		if foliage_modular_attachment_matches_socket(&mesh, socket) do return true
	}
	return false
}
