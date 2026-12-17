// Foliage-facing socket catalog generated from the growth skeleton. Sockets
// have deterministic stable IDs/names and frames; they are the anchor points
// for modular asset attachments and are written as named `.bmodel` nodes so
// runtime sockets can resolve them on the baked asset.
package BF_Foliage

import "core:fmt"
import "core:mem"

import mth "../../Core/BF_Math"

Foliage_Socket_Kind :: enum u8 {
	Trunk_Top,
	Branch_Base,
	Branch_Tip,
	Root_Tip,
	Leaf_Cluster,
}

FOLIAGE_SOCKET_KIND_COUNT :: 5
FOLIAGE_MAX_SOCKETS :: 1024

FOLIAGE_SOCKET_KIND_NAMES := [FOLIAGE_SOCKET_KIND_COUNT]string {
	"trunk_top",
	"branch_base",
	"branch_tip",
	"root_tip",
	"leaf_cluster",
}

// Foliage_Socket is one named attachment frame. `rotation` is a unit
// quaternion in xyzw order mapping local +Y to the socket forward axis, +X to
// its side axis and +Z to its face normal.
Foliage_Socket :: struct {
	id:               u64,
	kind:             Foliage_Socket_Kind,
	owner_segment_id: u64,
	owner_anchor_id:  u64, // non-zero only for leaf cluster sockets
	position:         [3]f32,
	rotation:         [4]f32,
	scale:            [3]f32,
	name:             string, // owned
}

foliage_socket_kind_name :: proc(kind: Foliage_Socket_Kind) -> string {
	index := int(kind)
	if index < 0 || index >= FOLIAGE_SOCKET_KIND_COUNT do return "socket"
	return FOLIAGE_SOCKET_KIND_NAMES[index]
}

@(private)
foliage_socket_frame :: proc(
	position, forward, normal_hint: [3]f32,
	scale: f32,
) -> (
	rotation: [4]f32,
	scale3: [3]f32,
) {
	f := foliage_vec_norm(forward)
	n := normal_hint
	if foliage_vec_len(n) <= 1e-5 do n = foliage_vec_perp(f)
	side := foliage_vec_cross(f, n)
	if foliage_vec_len(side) <= 1e-5 {
		side = foliage_vec_perp(f)
		n = foliage_vec_cross(side, f)
	} else {
		side = foliage_vec_norm(side)
		n = foliage_vec_cross(side, f)
	}
	n = foliage_vec_norm(n)
	q := mth.quat_from_basis(
		side[0], f[0], n[0],
		side[1], f[1], n[1],
		side[2], f[2], n[2],
	)
	_ = position
	s := scale
	if !(s > 0) || s > 1000 do s = 1
	return {q.x, q.y, q.z, q.w}, {s, s, s}
}

@(private)
foliage_socket_push :: proc(
	sockets: ^[dynamic]Foliage_Socket,
	kind: Foliage_Socket_Kind,
	owner_segment_id, owner_anchor_id: u64,
	position, forward, normal_hint: [3]f32,
	scale: f32,
	allocator: mem.Allocator,
) -> (truncated: bool) {
	if len(sockets^) >= FOLIAGE_MAX_SOCKETS do return true
	owner_id := owner_segment_id
	if owner_anchor_id != 0 do owner_id = owner_anchor_id
	if owner_id == 0 do return false
	rotation, scale3 := foliage_socket_frame(position, forward, normal_hint, scale)
	id := foliage_hash_combine(owner_id, u64(0x5300) + u64(kind))
	if id == 0 do id = 1
	name := fmt.aprintf(
		"%s_%v", foliage_socket_kind_name(kind), owner_id, allocator = allocator,
	)
	append(sockets, Foliage_Socket {
		id               = id,
		kind             = kind,
		owner_segment_id = owner_segment_id,
		owner_anchor_id  = owner_anchor_id,
		position         = position,
		rotation         = rotation,
		scale            = scale3,
		name             = name,
	})
	return false
}

// foliage_sockets_build derives the deterministic socket catalog from a
// generated skeleton. Structural sockets come first in skeleton order, then
// leaf cluster sockets in anchor order, capped at FOLIAGE_MAX_SOCKETS.
foliage_sockets_build :: proc(
	species: ^Foliage_Species,
	skeleton: ^Foliage_Skeleton,
	allocator: mem.Allocator = context.allocator,
	cancel: ^b32 = nil,
) -> (
	sockets: [dynamic]Foliage_Socket,
	truncated: bool,
) {
	if species == nil || skeleton == nil do return
	sockets = make([dynamic]Foliage_Socket, 0, min(len(skeleton.segments) + len(skeleton.anchors), FOLIAGE_MAX_SOCKETS), allocator)
	if len(skeleton.segments) > 0 {
		kinds := make(map[u64]Foliage_Segment_Kind, len(skeleton.segments), allocator)
		defer delete(kinds)
		for &seg in skeleton.segments do kinds[seg.id] = seg.kind

		for &seg in skeleton.segments {
			if foliage_generation_cancelled(cancel) do break
			if !seg.terminal do continue
			kind: Foliage_Socket_Kind
			switch seg.kind {
			case .Trunk:  kind = .Trunk_Top
			case .Branch: kind = .Branch_Tip
			case .Root:   kind = .Root_Tip
			}
			if foliage_socket_push(
				&sockets, kind, seg.id, 0, seg.end, seg.direction, seg.normal, 1, allocator,
			) {
				truncated = true
				break
			}
		}
		if !truncated && !foliage_generation_cancelled(cancel) {
			for &seg in skeleton.segments {
				if foliage_generation_cancelled(cancel) do break
				if seg.kind != .Branch do continue
				parent_kind, parent_found := kinds[seg.parent_id]
				if parent_found && parent_kind == .Branch do continue
				if foliage_socket_push(
					&sockets, .Branch_Base, seg.id, 0,
					seg.start, seg.direction, seg.normal, 1, allocator,
				) {
					truncated = true
					break
				}
			}
		}
	}
	if !truncated && !foliage_generation_cancelled(cancel) {
		for &anchor in skeleton.anchors {
			if foliage_generation_cancelled(cancel) do break
			if foliage_socket_push(
				&sockets, .Leaf_Cluster, anchor.segment_id, anchor.id,
				anchor.position, anchor.direction, anchor.normal, anchor.size_scale, allocator,
			) {
				truncated = true
				break
			}
		}
	}
	if foliage_generation_cancelled(cancel) {
		foliage_sockets_free(&sockets, allocator)
		return nil, truncated
	}
	return sockets, truncated
}

foliage_sockets_free :: proc(
	sockets: ^[dynamic]Foliage_Socket,
	allocator: mem.Allocator = context.allocator,
) {
	if sockets == nil do return
	for &socket in sockets^ {
		if len(socket.name) > 0 do delete(socket.name, allocator)
	}
	if sockets^ != nil do delete(sockets^)
	sockets^ = nil
}

foliage_socket_matches :: proc(
	socket: ^Foliage_Socket,
	kind: Foliage_Socket_Kind,
	name_filter: string,
) -> bool {
	if socket == nil || socket.kind != kind do return false
	if len(name_filter) > 0 && socket.name != name_filter do return false
	return true
}

// foliage_socket_basis returns the socket origin and orthonormal axes. The
// local +Y axis is the socket forward/growth direction.
foliage_socket_basis :: proc(socket: ^Foliage_Socket) -> (origin, x, y, z: [3]f32) {
	if socket == nil do return
	origin = socket.position
	rot := quaternion(
		w = socket.rotation[3],
		x = socket.rotation[0],
		y = socket.rotation[1],
		z = socket.rotation[2],
	)
	m := mth.mat4_from_trs(socket.position, rot, {1, 1, 1})
	x = foliage_vec_norm({m[0], m[1], m[2]})
	y = foliage_vec_norm({m[4], m[5], m[6]})
	z = foliage_vec_norm({m[8], m[9], m[10]})
	return
}
