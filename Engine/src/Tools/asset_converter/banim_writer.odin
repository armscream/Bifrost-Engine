// Engine/src/Tools/asset_converter/banim_writer.odin
//
// Cooks each glTF animation into a shared `Cook_Animation`: dense
// quaternion-TRS samples in skeleton joint order. `asset_cook` writes the
// `.bANIM` clip, which references the skeleton by content id.

package asset_converter

import "core:fmt"
import "core:math"

import formats "../../Shared/Asset_Formats"
import gltf "../../dependencies/gltf"

@(private)
ANIM_SAMPLE_RATE :: f32(30)

// build_animation_inputs resamples every glTF animation into a dense clip.
// The caller owns the returned inputs' `frames`.
@(private)
build_animation_inputs :: proc(
	doc: ^gltf.GLTF_Document,
	skel: ^Skeleton_Input,
	skeleton_source: string,
	fallback_stem: string,
) -> [dynamic]Animation_Input {
	if doc == nil || skel == nil || len(doc.animations) == 0 || len(skel.joints) == 0 {
		return nil
	}

	joint_count := len(skel.joints)
	node_to_joint := make(map[int]u32, joint_count, context.allocator)
	defer delete(node_to_joint)
	for joint, joint_index in skel.joints {
		node_to_joint[int(joint.node_index)] = u32(joint_index)
	}

	results := make([dynamic]Animation_Input, 0, len(doc.animations), context.allocator)

	for anim, anim_index in doc.animations {
		duration: f32 = 0
		for channel in anim.channels {
			if channel.sampler_index < 0 || channel.sampler_index >= len(anim.samplers) do continue
			sampler := anim.samplers[channel.sampler_index]
			times, ok := read_accessor_f32_scalar(doc, sampler.input_accessor)
			if !ok || len(times) == 0 {
				delete(times)
				continue
			}
			if last := times[len(times) - 1]; last > duration do duration = last
			delete(times)
		}
		if duration <= 0 do duration = 1.0 / ANIM_SAMPLE_RATE
		frame_count := int(math.ceil(duration * ANIM_SAMPLE_RATE)) + 1
		if frame_count < 1 do frame_count = 1

		frames := make([]formats.BANIM_Joint_TRS, frame_count * joint_count, context.allocator)

		// Start every joint at its rest pose; channels override what they touch.
		for _, joint_index in skel.joints {
			pos, rot, scale := mat4_decompose(skel.joints[joint_index].local)
			rest := formats.BANIM_Joint_TRS {
				position = {pos[0], pos[1], pos[2]},
				rotation = {rot[0], rot[1], rot[2], rot[3]},
				scale    = {scale[0], scale[1], scale[2]},
			}
			for frame in 0 ..< frame_count {
				frames[frame * joint_count + joint_index] = rest
			}
		}

		for channel in anim.channels {
			joint_index, has_joint := node_to_joint[channel.target_node]
			if !has_joint do continue
			if channel.sampler_index < 0 || channel.sampler_index >= len(anim.samplers) do continue
			sampler := anim.samplers[channel.sampler_index]
			step := sampler.interpolation == .Step
			cubic := sampler.interpolation == .Cubic_Spline

			times, times_ok := read_accessor_f32_scalar(doc, sampler.input_accessor)
			defer delete(times)
			if !times_ok || len(times) == 0 do continue

			switch channel.target_path {
			case .Translation:
				values, ok := read_accessor_f32_vec3(doc, sampler.output_accessor)
				defer delete(values)
				if !ok do continue
				compacted: []f32
				if cubic do compacted = compact_cubic(times[:], values[:], 3)
				defer { if cubic && compacted != nil do delete(compacted) }
				sampling := values[:]
				if cubic do sampling = compacted
				for frame in 0 ..< frame_count {
					t := clamp(f32(frame) / ANIM_SAMPLE_RATE, 0, duration)
					v := sample_vec3(times[:], sampling, 3, t, step)
					frames[frame * joint_count + int(joint_index)].position = {v[0], v[1], v[2]}
				}
			case .Rotation:
				values, ok := read_accessor_f32_vec4(doc, sampler.output_accessor)
				defer delete(values)
				if !ok do continue
				compacted: []f32
				if cubic do compacted = compact_cubic(times[:], values[:], 4)
				defer { if cubic && compacted != nil do delete(compacted) }
				sampling := values[:]
				if cubic do sampling = compacted
				for frame in 0 ..< frame_count {
					t := clamp(f32(frame) / ANIM_SAMPLE_RATE, 0, duration)
					q := sample_quat(times[:], sampling, 4, t, step)
					frames[frame * joint_count + int(joint_index)].rotation = q
				}
			case .Scale:
				values, ok := read_accessor_f32_vec3(doc, sampler.output_accessor)
				defer delete(values)
				if !ok do continue
				compacted: []f32
				if cubic do compacted = compact_cubic(times[:], values[:], 3)
				defer { if cubic && compacted != nil do delete(compacted) }
				sampling := values[:]
				if cubic do sampling = compacted
				for frame in 0 ..< frame_count {
					t := clamp(f32(frame) / ANIM_SAMPLE_RATE, 0, duration)
					v := sample_vec3(times[:], sampling, 3, t, step)
					frames[frame * joint_count + int(joint_index)].scale = {v[0], v[1], v[2]}
				}
			case .Weights:
				// Morph targets are not cooked yet.
			}
		}

		name := ""
		if len(anim.name) > 0 {
			name = sanitize_asset_name(anim.name)
		} else {
			name = fmt.tprintf("%s_anim%d", fallback_stem, anim_index)
		}
		append(&results, Animation_Input {
			name            = name,
			skeleton_source = skeleton_source,
			skeleton_id     = skel.id,
			sample_rate     = ANIM_SAMPLE_RATE,
			duration        = duration,
			frame_count     = u32(frame_count),
			joint_count     = u32(joint_count),
			frames          = frames,
		})
	}

	return results
}

@(private)
mat4_decompose :: proc(m: [16]f32) -> (position: [3]f32, rotation: [4]f32, scale: [3]f32) {
	position = {m[12], m[13], m[14]}
	rotation = {0, 0, 0, 1}
	scale = {1, 1, 1}
	sx := math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2])
	sy := math.sqrt(m[4] * m[4] + m[5] * m[5] + m[6] * m[6])
	sz := math.sqrt(m[8] * m[8] + m[9] * m[9] + m[10] * m[10])
	if sx <= 1.0e-8 || sy <= 1.0e-8 || sz <= 1.0e-8 do return
	scale = {sx, sy, sz}
	r00 := m[0] / sx; r01 := m[4] / sy; r02 := m[8] / sz
	r10 := m[1] / sx; r11 := m[5] / sy; r12 := m[9] / sz
	r20 := m[2] / sx; r21 := m[6] / sy; r22 := m[10] / sz
	trace := r00 + r11 + r22
	w, x, y, z: f32
	switch {
	case trace > 0:
		s := math.sqrt(trace + 1.0) * 2
		w = 0.25 * s
		x = (r21 - r12) / s
		y = (r02 - r20) / s
		z = (r10 - r01) / s
	case r00 > r11 && r00 > r22:
		s := math.sqrt(1.0 + r00 - r11 - r22) * 2
		w = (r21 - r12) / s
		x = 0.25 * s
		y = (r01 + r10) / s
		z = (r02 + r20) / s
	case r11 > r22:
		s := math.sqrt(1.0 + r11 - r00 - r22) * 2
		w = (r02 - r20) / s
		x = (r01 + r10) / s
		y = 0.25 * s
		z = (r12 + r21) / s
	case:
		s := math.sqrt(1.0 + r22 - r00 - r11) * 2
		w = (r10 - r01) / s
		x = (r02 + r20) / s
		y = (r12 + r21) / s
		z = 0.25 * s
	}
	rotation = normalize_quat({x, y, z, w})
	return
}

@(private)
normalize_quat :: proc(q: [4]f32) -> [4]f32 {
	l := math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
	if l <= 1.0e-8 do return {0, 0, 0, 1}
	return {q[0] / l, q[1] / l, q[2] / l, q[3] / l}
}

// compact_cubic collapses glTF cubic-spline output (in-tangent, value,
// out-tangent per key) to the value keys. Cubic tangents are not honoured at
// runtime; the dense resample plus slerp is close enough for v1.
@(private)
compact_cubic :: proc(times: []f32, values: []f32, comps: int) -> []f32 {
	key_count := len(times)
	if key_count == 0 || len(values) < key_count * comps * 3 do return nil
	out := make([]f32, key_count * comps, context.allocator)
	for key in 0 ..< key_count {
		for c in 0 ..< comps {
			out[key * comps + c] = values[(key * 3 + 1) * comps + c]
		}
	}
	return out
}

@(private)
sample_vec3 :: proc(times, values: []f32, comps: int, t: f32, step: bool) -> [3]f32 {
	key := sample_key_index(times, t)
	if key < 0 || (key + 1) * comps > len(values) do return {0, 0, 0}
	base := key * comps
	if step || key + 1 >= len(times) {
		return {values[base], values[base + 1], values[base + 2]}
	}
	t0 := times[key]
	t1 := times[key + 1]
	u: f32 = 0
	if t1 > t0 do u = clamp((t - t0) / (t1 - t0), 0, 1)
	next := (key + 1) * comps
	return {
		values[base] + (values[next] - values[base]) * u,
		values[base + 1] + (values[next + 1] - values[base + 1]) * u,
		values[base + 2] + (values[next + 2] - values[base + 2]) * u,
	}
}

@(private)
sample_quat :: proc(times, values: []f32, comps: int, t: f32, step: bool) -> [4]f32 {
	key := sample_key_index(times, t)
	if key < 0 || (key + 1) * comps > len(values) do return {0, 0, 0, 1}
	base := key * comps
	q0 := [4]f32{values[base], values[base + 1], values[base + 2], values[base + 3]}
	if step || key + 1 >= len(times) do return normalize_quat(q0)
	next := (key + 1) * comps
	q1 := [4]f32{values[next], values[next + 1], values[next + 2], values[next + 3]}
	t0 := times[key]
	t1 := times[key + 1]
	u: f32 = 0
	if t1 > t0 do u = clamp((t - t0) / (t1 - t0), 0, 1)
	dot := q0[0] * q1[0] + q0[1] * q1[1] + q0[2] * q1[2] + q0[3] * q1[3]
	if dot < 0 do q1 = {-q1[0], -q1[1], -q1[2], -q1[3]}
	return normalize_quat({
		q0[0] + (q1[0] - q0[0]) * u,
		q0[1] + (q1[1] - q0[1]) * u,
		q0[2] + (q1[2] - q0[2]) * u,
		q0[3] + (q1[3] - q0[3]) * u,
	})
}

@(private)
sample_key_index :: proc(times: []f32, t: f32) -> int {
	if len(times) == 0 do return -1
	key := 0
	for key + 1 < len(times) && times[key + 1] < t do key += 1
	return key
}

@(private)
read_accessor_f32_scalar :: proc(doc: ^gltf.GLTF_Document, accessor_index: int) -> ([dynamic]f32, bool) {
	if accessor_index < 0 || accessor_index >= len(doc.accessors) do return nil, false
	acc := &doc.accessors[accessor_index]
	raw := gltf.gltf_accessor_bytes(doc, accessor_index)
	if len(raw) == 0 || acc.component_type != .FLOAT do return nil, false
	count := int(acc.count)
	if count * 4 > len(raw) do count = len(raw) / 4
	out := make([dynamic]f32, count, context.allocator)
	if count > 0 {
		src := cast([^]f32)raw_data(raw)
		copy(out[:], src[:count])
	}
	return out, true
}
