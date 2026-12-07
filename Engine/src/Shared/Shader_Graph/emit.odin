// Engine/src/Shared/Shader_Graph/emit.odin
//
// Emits a self-contained GLSL fragment for a material IR. The shader is
// content-addressable by `Variant_Key`; all differing values are uniforms so
// materials in the same bucket+feature set share one pipeline.
package shader_graph

import "core:fmt"
import "core:strings"

COMPONENTS :: [4]u8{'x', 'y', 'z', 'w'}

type_name :: proc(t: Value_Type) -> string {
	switch t {
	case .F32:  return "float"
	case .Vec2: return "vec2"
	case .Vec3: return "vec3"
	case .Vec4: return "vec4"
	}
	return "float"
}

@(private = "file")
coerce :: proc(s: string, from, to: Value_Type) -> string {
	if from == to || to == .F32 do return s
	if from == .F32 {
		switch to {
		case .Vec2: return fmt.tprintf("vec2(%s)", s)
		case .Vec3: return fmt.tprintf("vec3(%s)", s)
		case .Vec4: return fmt.tprintf("vec4(%s)", s)
		case .F32:
		}
	}
	return s
}

@(private = "file")
gen_impl :: proc(
	b: ^strings.Builder,
	e: ^Expr,
	samplers: []Sampler,
	bindless_arrays: bool,
) -> string {
	if e == nil do return "0.0"
	#partial switch e.op {
	case .F32:  return fmt.sbprintf(b, "%.6g", f64(e.f[0]))
	case .Vec2: return fmt.sbprintf(b, "vec2(%.6g, %.6g)", f64(e.f[0]), f64(e.f[1]))
	case .Vec3: return fmt.sbprintf(b, "vec3(%.6g, %.6g, %.6g)", f64(e.f[0]), f64(e.f[1]), f64(e.f[2]))
	case .Vec4: return fmt.sbprintf(b, "vec4(%.6g, %.6g, %.6g, %.6g)", f64(e.f[0]), f64(e.f[1]), f64(e.f[2]), f64(e.f[3]))
	case .UV:       return "v_uv"
	case .World_Pos: return "v_world"
	case .Normal:    return "v_normal"
	case .Time:      return "bf_time"
	case .Terrain_Height: return "v_world.y"
	case .Terrain_Slope:  return "(1.0 - v_normal.y)"
	case .Texture_Sample:
		uv := e.a != nil ? gen(b, e.a, samplers, bindless_arrays) : "v_uv"
		if bindless_arrays {
			// A resolved sampler packs the texture and sampler array indices
			// (GPU_Texture.bindless_index). Unresolved slots sample white so the
			// shader still links while the asset streams.
			index := u32(0)
			if int(e.sampler) < len(samplers) do index = samplers[e.sampler].bindless
			if index == 0 do return fmt.sbprintf(b, "vec4(1.0)")
			return fmt.sbprintf(b, "bf_texture(uint(%d), %s)", index, uv)
		}
		return fmt.sbprintf(b, "texture(bf_sampler%d, %s)", int(e.sampler), uv)
	case .Splat_Map:
		uv := e.a != nil ? gen(b, e.a, samplers, bindless_arrays) : "v_uv"
		return fmt.sbprintf(b, "texture(bf_splat, %s)", uv)
	case .One_Minus:
		a := gen(b, e.a, samplers, bindless_arrays)
		return fmt.sbprintf(b, "(1.0 - %s)", coerce(a, e.a != nil ? e.a.type : .F32, e.type))
	case .Sqrt:  return fmt.sbprintf(b, "sqrt(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Abs:   return fmt.sbprintf(b, "abs(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Sin:   return fmt.sbprintf(b, "sin(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Cos:   return fmt.sbprintf(b, "cos(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Fract: return fmt.sbprintf(b, "fract(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Floor: return fmt.sbprintf(b, "floor(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Normalize: return fmt.sbprintf(b, "normalize(%s)", gen(b, e.a, samplers, bindless_arrays))
	case .Split:
		a := gen(b, e.a, samplers, bindless_arrays)
		c := component_char(int(e.component))
		return fmt.sbprintf(b, "(%s).%c", a, c)
	case .Swizzle:
		a := gen(b, e.a, samplers, bindless_arrays)
		return fmt.sbprintf(b, "(%s).%s", a, e.text)
	case .Compose:
		if e.c != nil {
			return fmt.sbprintf(b, "vec3(%s, %s, %s)",
				gen(b, e.a, samplers, bindless_arrays),
				gen(b, e.b, samplers, bindless_arrays),
				gen(b, e.c, samplers, bindless_arrays))
		}
		if e.b != nil {
			return fmt.sbprintf(b, "vec2(%s, %s)",
				gen(b, e.a, samplers, bindless_arrays),
				gen(b, e.b, samplers, bindless_arrays))
		}
		return gen(b, e.a, samplers, bindless_arrays)
	case .Custom:
		return fmt.sbprintf(b, "(%s)", e.text)
	case .Add, .Sub, .Mul, .Div, .Min, .Max:
		t := e.type
		op := "+"
		#partial switch e.op {
		case .Sub: op = "-"
		case .Mul: op = "*"
		case .Div: op = "/"
		case .Min: op = "min"
		case .Max: op = "max"
		}
		left := coerce(gen(b, e.a, samplers, bindless_arrays), e.a != nil ? e.a.type : .F32, t)
		right := coerce(gen(b, e.b, samplers, bindless_arrays), e.b != nil ? e.b.type : .F32, t)
		if e.op == .Min || e.op == .Max {
			return fmt.sbprintf(b, "%s(%s, %s)", op, left, right)
		}
		return fmt.sbprintf(b, "(%s %s %s)", left, op, right)
	case .Pow:
		return fmt.sbprintf(b, "pow(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays),
			gen(b, e.b, samplers, bindless_arrays))
	case .Lerp:
		t := e.type
		a := coerce(gen(b, e.a, samplers, bindless_arrays), e.a != nil ? e.a.type : .F32, t)
		bb := coerce(gen(b, e.b, samplers, bindless_arrays), e.b != nil ? e.b.type : .F32, t)
		tt := gen(b, e.c, samplers, bindless_arrays)
		return fmt.sbprintf(b, "mix(%s, %s, %s)", a, bb, tt)
	case .Clamp:
		t := e.type
		a := coerce(gen(b, e.a, samplers, bindless_arrays), e.a != nil ? e.a.type : .F32, t)
		lo := gen(b, e.b, samplers, bindless_arrays)
		hi := gen(b, e.c, samplers, bindless_arrays)
		return fmt.sbprintf(b, "clamp(%s, %s, %s)", a, lo, hi)
	case .Smoothstep:
		t := e.type
		x := coerce(gen(b, e.c, samplers, bindless_arrays), e.c != nil ? e.c.type : .F32, t)
		return fmt.sbprintf(b, "smoothstep(%s, %s, %s)",
			gen(b, e.a, samplers, bindless_arrays),
			gen(b, e.b, samplers, bindless_arrays), x)
	case .Dot:
		return fmt.sbprintf(b, "dot(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays),
			gen(b, e.b, samplers, bindless_arrays))
	case .Cross:
		return fmt.sbprintf(b, "cross(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays),
			gen(b, e.b, samplers, bindless_arrays))
	}
	return "0.0"
}

// gen returns the GLSL for one expression. Each node gets its own builder:
// fmt.sbprintf returns the whole builder, so a shared builder would make a
// recursive call return text an earlier sibling already wrote.
@(private = "file")
gen :: proc(
	_: ^strings.Builder,
	e: ^Expr,
	samplers: []Sampler,
	bindless_arrays: bool,
) -> string {
	local := strings.builder_make(context.temp_allocator)
	// The builder starts empty, so gen_impl's return is exactly this node: a
	// written expression (sbprintf returns the whole fresh builder) or a literal
	// for the input ops that do not write.
	return gen_impl(&local, e, samplers, bindless_arrays)
}

// emit_expr returns standalone GLSL for one IR expression (no declarations).
// The caller owns the result; the graph editor's expression preview and the
// importer tests use it.
emit_expr :: proc(e: ^Expr, samplers: []Sampler, bindless_arrays := false) -> string {
	return strings.clone(gen(nil, e, samplers, bindless_arrays))
}

// vec3_of emits an expression as a vec3, widening scalars/vec2 and truncating a
// vec4 to rgb so a surface slot accepts any value type the graph provides.
@(private = "file")
vec3_of :: proc(e: ^Expr, expr: ^strings.Builder, samplers: []Sampler, bindless: bool) -> string {
	if e == nil do return "vec3(0.8)"
	value := gen(expr, e, samplers, bindless)
	switch e.type {
	case .F32:  return fmt.tprintf("vec3(%s)", value)
	case .Vec2: return fmt.tprintf("vec3(%s, 0.0)", value)
	case .Vec4: return fmt.tprintf("(%s).rgb", value)
	case .Vec3: return value
	}
	return value
}

@(private = "file")
float_of :: proc(
	e: ^Expr,
	expr: ^strings.Builder,
	samplers: []Sampler,
	bindless: bool,
	fallback: string,
) -> string {
	if e == nil do return fallback
	value := gen(expr, e, samplers, bindless)
	if e.type == .F32 do return value
	return fmt.tprintf("(%s).x", value)
}

// emit_fragment returns a self-contained GLSL fragment. `allocator` owns the
// result.
emit_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil

	fmt.sbprintln(&out, "#version 460")
	fmt.sbprintln(&out, "// Generated by Bifrost Shader_Graph; variant = bucket + feature bits.")
	fmt.sbprintln(&out, "layout(location = 0) in vec2 v_uv;")
	fmt.sbprintln(&out, "layout(location = 1) in vec3 v_world;")
	fmt.sbprintln(&out, "layout(location = 2) in vec3 v_normal;")
	fmt.sbprintln(&out, "layout(location = 0) out vec4 out_colour;")
	fmt.sbprintln(&out, "uniform float bf_time;")

	if m != nil {
		for _, i in m.samplers {
			fmt.sbprintf(&out, "uniform sampler2D bf_sampler%d;\n", i)
		}
		if .Splat in m.features || uses_op(m.surface, .Splat_Map) {
			fmt.sbprintln(&out, "uniform sampler2D bf_splat;")
		}
	}

	fmt.sbprintln(&out, "void main() {")
	base := "vec3(0.8)"
	alpha := "1.0"
	if m != nil {
		if m.surface.base_colour != nil {
			base = vec3_of(m.surface.base_colour, &expr, samplers, false)
		}
		if m.surface.opacity != nil {
			alpha = gen(&expr, m.surface.opacity, samplers, false)
		}
	}
	fmt.sbprintf(&out, "    vec3 bf_base = %s;\n", base)
	fmt.sbprintf(&out, "    float bf_alpha = %s;\n", alpha)
	fmt.sbprintln(&out, "    out_colour = vec4(bf_base, bf_alpha);")
	fmt.sbprintln(&out, "}")
	return strings.to_string(out)
}

// emit_terrain_fragment emits a surface fragment that links against the
// renderer's Terrain.vert. It consumes the graph's surface channels with a
// compact GGX term: base colour, metallic, roughness, AO, specular scale,
// tangent-space normal and emissive. Texture samples go through the renderer's
// bindless arrays (set 1). A connected POM/SPOM input marches the surface UV
// along the view vector; the opacity mask is lowered but not applied yet.
emit_terrain_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil

	needs_bindless := false
	if m != nil {
		for s in m.samplers do if s.bindless != 0 do needs_bindless = true
	}

	// POM/SPOM sample a height field and march the surface UV along the view
	// vector. The height function uses explicit-LOD sampling because it is called
	// inside a loop where derivatives are undefined.
	has_pom := m != nil && m.surface.pom != nil
	pom_body := "0.0"
	pom_depth := f32(0.04)
	if has_pom {
		pom_body = float_of(m.surface.pom, &expr, samplers, needs_bindless, "0.0")
		pom_body, _ = strings.replace_all(
			pom_body, "v_uv", "bf_pom_uv", context.temp_allocator,
		)
		if needs_bindless {
			pom_body, _ = strings.replace_all(
				pom_body, "bf_texture(", "bf_texture_lod(", context.temp_allocator,
			)
		}
		if m.pom_depth > 0 do pom_depth = m.pom_depth
	}

	fmt.sbprintln(&out, "#version 460")
	fmt.sbprintln(&out, "#extension GL_EXT_buffer_reference2 : require")
	if needs_bindless do fmt.sbprintln(&out, "#extension GL_EXT_nonuniform_qualifier : require")
	fmt.sbprintln(&out, "// Generated by Bifrost Shader_Graph for the Terrain bucket pipeline.")
	fmt.sbprintln(&out, "struct TerrainVertex { vec4 position; vec4 colour; };")
	fmt.sbprintln(&out, "layout(buffer_reference, std430) readonly restrict buffer TerrainVertexBuffer { TerrainVertex data[]; };")
	fmt.sbprintln(&out, "layout(push_constant) uniform PushConstants {")
	fmt.sbprintln(&out, "    TerrainVertexBuffer vertices;")
	fmt.sbprintln(&out, "    vec2 eye_xy;")
	fmt.sbprintln(&out, "    mat4 viewProj;")
	fmt.sbprintln(&out, "    uint vertexCount;")
	fmt.sbprintln(&out, "    float eye_z;")
	fmt.sbprintln(&out, "    uvec2 pad2;") // x = terrain debug view ordinal
	fmt.sbprintln(&out, "    vec4 material0;") // xyz base colour, w grid spacing
	fmt.sbprintln(&out, "    vec4 material1;") // x grid strength, yzw sun direction
	fmt.sbprintln(&out, "} pc;")

	if needs_bindless {
		fmt.sbprintln(&out, "layout(set = 1, binding = 3) uniform texture2D bfTextures[];")
		fmt.sbprintln(&out, "layout(set = 1, binding = 5) uniform texture2DArray bfTextureArrays[];")
		fmt.sbprintln(&out, "layout(set = 1, binding = 6) uniform sampler bfSamplers[];")
		fmt.sbprintln(&out, "vec4 bf_texture(uint packed, vec2 uv) {")
		fmt.sbprintln(&out, "    uint bf_ti = packed & 0x00FFFFFFu;")
		fmt.sbprintln(&out, "    uint bf_si = packed >> 24u;")
		// Bit 23 marks an atlas entry: bits 0..13 are the atlas slot and bits
		// 14..21 the layer, matching Material.glsl's packing.
		fmt.sbprintln(&out, "    if ((bf_ti & 0x00800000u) != 0u) {")
		fmt.sbprintln(&out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
		fmt.sbprintln(&out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
		fmt.sbprintln(&out, "        return texture(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)));")
		fmt.sbprintln(&out, "    }")
		fmt.sbprintln(&out, "    return texture(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv);")
		fmt.sbprintln(&out, "}")
		// Explicit-LOD variant for the POM height march.
		fmt.sbprintln(&out, "vec4 bf_texture_lod(uint packed, vec2 uv) {")
		fmt.sbprintln(&out, "    uint bf_ti = packed & 0x00FFFFFFu;")
		fmt.sbprintln(&out, "    uint bf_si = packed >> 24u;")
		fmt.sbprintln(&out, "    if ((bf_ti & 0x00800000u) != 0u) {")
		fmt.sbprintln(&out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
		fmt.sbprintln(&out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
		fmt.sbprintln(&out, "        return textureLod(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)), 0.0);")
		fmt.sbprintln(&out, "    }")
		fmt.sbprintln(&out, "    return textureLod(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv, 0.0);")
		fmt.sbprintln(&out, "}")
	}

	fmt.sbprintln(&out, "layout(location = 0) in vec2 v_uv;")
	fmt.sbprintln(&out, "layout(location = 1) in vec3 v_world;")
	fmt.sbprintln(&out, "layout(location = 2) in vec3 v_normal;")
	fmt.sbprintln(&out, "layout(location = 0) out vec4 out_colour;")

	if has_pom {
		fmt.sbprintln(&out, "float bf_height(vec2 bf_pom_uv) {")
		fmt.sbprintf(&out, "    float bf_h = %s;\n", pom_body)
		fmt.sbprintln(&out, "    return clamp(bf_h, 0.0, 1.0);")
		fmt.sbprintln(&out, "}")

		// 8-step linear march plus a 4-step secant refine for SPOM.
		fmt.sbprintln(&out, "vec2 bf_pom(vec2 bf_pom_start, vec3 bf_pom_eye, vec3 bf_pom_world) {")
		fmt.sbprintln(&out, "    vec3 bf_pom_n = normalize(v_normal);")
		fmt.sbprintln(&out, "    vec3 bf_pom_dp1 = dFdx(bf_pom_world);")
		fmt.sbprintln(&out, "    vec3 bf_pom_dp2 = dFdy(bf_pom_world);")
		fmt.sbprintln(&out, "    vec2 bf_pom_duv1 = dFdx(bf_pom_start);")
		fmt.sbprintln(&out, "    vec2 bf_pom_duv2 = dFdy(bf_pom_start);")
		fmt.sbprintln(&out, "    vec3 bf_pom_p2 = cross(bf_pom_dp2, bf_pom_n);")
		fmt.sbprintln(&out, "    vec3 bf_pom_p1 = cross(bf_pom_n, bf_pom_dp1);")
		fmt.sbprintln(&out, "    vec3 bf_pom_T = bf_pom_p2 * bf_pom_duv1.x + bf_pom_p1 * bf_pom_duv2.x;")
		fmt.sbprintln(&out, "    vec3 bf_pom_B = bf_pom_p2 * bf_pom_duv1.y + bf_pom_p1 * bf_pom_duv2.y;")
		fmt.sbprintln(&out, "    float bf_pom_inv = inversesqrt(max(max(dot(bf_pom_T, bf_pom_T), dot(bf_pom_B, bf_pom_B)), 1e-8));")
		fmt.sbprintln(&out, "    mat3 bf_pom_tbn = mat3(bf_pom_T * bf_pom_inv, bf_pom_B * bf_pom_inv, bf_pom_n);")
		fmt.sbprintln(&out, "    vec3 bf_pom_v = normalize(bf_pom_tbn * (bf_pom_eye - bf_pom_world));")
		fmt.sbprintf(&out, "    vec2 bf_pom_off = bf_pom_v.xy / max(abs(bf_pom_v.z), 0.05) * %.6g;\n", f64(pom_depth))
		fmt.sbprintln(&out, "    vec2 bf_pom_uv = bf_pom_start;")
		fmt.sbprintln(&out, "    float bf_pom_layer = 0.0;")
		fmt.sbprintln(&out, "    for (int bf_pom_i = 0; bf_pom_i < 8; ++bf_pom_i) {")
		fmt.sbprintln(&out, "        if (bf_height(bf_pom_uv) <= bf_pom_layer) break;")
		fmt.sbprintln(&out, "        bf_pom_layer += 0.125;")
		fmt.sbprintln(&out, "        bf_pom_uv = bf_pom_start - bf_pom_off * bf_pom_layer;")
		fmt.sbprintln(&out, "    }")
		fmt.sbprintln(&out, "    return bf_pom_uv;")
		fmt.sbprintln(&out, "}")
	}

	fmt.sbprintln(&out, "void main() {")
	if has_pom {
		fmt.sbprintln(&out, "    vec2 bf_uv = bf_pom(v_uv, vec3(pc.eye_xy, pc.eye_z), v_world);")
	} else {
		fmt.sbprintln(&out, "    vec2 bf_uv = v_uv;")
	}

	base := "vec3(0.8)"
	alpha := "1.0"
	emissive := "vec3(0.0)"
	metallic := "0.0"
	roughness := "0.8"
	ao := "1.0"
	specular := "0.5"
	normal_tangent := "vec3(0.0, 0.0, 1.0)"
	if m != nil {
		if m.surface.base_colour != nil {
			base = vec3_of(m.surface.base_colour, &expr, samplers, needs_bindless)
		}
		if m.surface.opacity != nil {
			alpha = float_of(m.surface.opacity, &expr, samplers, needs_bindless, "1.0")
		}
		if m.surface.emissive != nil {
			emissive = vec3_of(m.surface.emissive, &expr, samplers, needs_bindless)
		}
		metallic = float_of(m.surface.metallic, &expr, samplers, needs_bindless, "0.0")
		roughness = float_of(m.surface.roughness, &expr, samplers, needs_bindless, "0.8")
		ao = float_of(m.surface.ao, &expr, samplers, needs_bindless, "1.0")
		specular = float_of(m.surface.specular, &expr, samplers, needs_bindless, "0.5")
		if m.surface.normal_tangent != nil {
			normal_tangent = vec3_of(m.surface.normal_tangent, &expr, samplers, needs_bindless)
		}
	}

	if has_pom {
		// Surface samples read the marched UV, so rewrite the UV input each
		// channel expression emitted above.
		base, _ = strings.replace_all(base, "v_uv", "bf_uv", context.temp_allocator)
		alpha, _ = strings.replace_all(alpha, "v_uv", "bf_uv", context.temp_allocator)
		emissive, _ = strings.replace_all(emissive, "v_uv", "bf_uv", context.temp_allocator)
		metallic, _ = strings.replace_all(metallic, "v_uv", "bf_uv", context.temp_allocator)
		roughness, _ = strings.replace_all(roughness, "v_uv", "bf_uv", context.temp_allocator)
		ao, _ = strings.replace_all(ao, "v_uv", "bf_uv", context.temp_allocator)
		specular, _ = strings.replace_all(specular, "v_uv", "bf_uv", context.temp_allocator)
		normal_tangent, _ = strings.replace_all(
			normal_tangent, "v_uv", "bf_uv", context.temp_allocator,
		)
	}

	fmt.sbprintf(&out, "    vec3 bf_base = %s;\n", base)
	fmt.sbprintf(&out, "    float bf_alpha = %s;\n", alpha)
	fmt.sbprintf(&out, "    vec3 bf_emissive = %s;\n", emissive)
	fmt.sbprintf(&out, "    float bf_metallic = clamp(%s, 0.0, 1.0);\n", metallic)
	fmt.sbprintf(&out, "    float bf_roughness = clamp(%s, 0.04, 1.0);\n", roughness)
	fmt.sbprintf(&out, "    float bf_ao = clamp(%s, 0.0, 1.0);\n", ao)
	fmt.sbprintf(&out, "    float bf_specular = max(%s, 0.0);\n", specular)
	fmt.sbprintf(&out, "    vec3 bf_nt = %s;\n", normal_tangent)

	// World-aligned prototype grid, matching the static terrain surface.
	fmt.sbprintln(&out, "    float bf_spacing = max(pc.material0.a, 0.001);")
	fmt.sbprintln(&out, "    vec2 bf_coord = v_uv / bf_spacing;")
	fmt.sbprintln(&out, "    vec2 bf_grid = abs(fract(bf_coord - 0.5) - 0.5) / max(fwidth(bf_coord), vec2(1e-5));")
	fmt.sbprintln(&out, "    float bf_line = 1.0 - min(min(bf_grid.x, bf_grid.y), 1.0);")
	fmt.sbprintln(&out, "    bf_base = mix(bf_base, bf_base * 0.55, clamp(bf_line * pc.material1.x, 0.0, 1.0));")

	// Normal from the geometric normal plus a tangent-space contribution. The
	// TBN is derived from screen derivatives, so no vertex tangent is required.
	fmt.sbprintln(&out, "    vec3 bf_N0 = v_normal;")
	fmt.sbprintln(&out, "    float bf_n_len = length(bf_N0);")
	fmt.sbprintln(&out, "    bf_N0 = bf_n_len > 1e-5 ? bf_N0 / bf_n_len : vec3(0.0, 1.0, 0.0);")
	fmt.sbprintln(&out, "    vec3 bf_dp1 = dFdx(v_world);")
	fmt.sbprintln(&out, "    vec3 bf_dp2 = dFdy(v_world);")
	fmt.sbprintln(&out, "    vec2 bf_duv1 = dFdx(v_uv);")
	fmt.sbprintln(&out, "    vec2 bf_duv2 = dFdy(v_uv);")
	fmt.sbprintln(&out, "    vec3 bf_T = bf_dp1 * bf_duv2.y - bf_dp2 * bf_duv1.y;")
	fmt.sbprintln(&out, "    float bf_t_len = length(bf_T);")
	fmt.sbprintln(&out, "    vec3 bf_up = abs(bf_N0.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);")
	fmt.sbprintln(&out, "    bf_T = bf_t_len > 1e-6 ? bf_T / bf_t_len : normalize(cross(bf_up, bf_N0));")
	fmt.sbprintln(&out, "    vec3 bf_B = normalize(cross(bf_N0, bf_T));")
	fmt.sbprintln(&out, "    vec3 bf_N = normalize(bf_T * bf_nt.x + bf_B * bf_nt.y + bf_N0 * bf_nt.z);")

	// Geometry debug views for the editor viewport, matching the static
	// Terrain.frag branch so both surfaces respond the same way. Albedo (3) and
	// Unlit (17) keep the gridded base colour.
	fmt.sbprintln(&out, "    uint bf_dbg = pc.pad2.x;")
	fmt.sbprintln(&out, "    if (bf_dbg != 0u) {")
	fmt.sbprintln(&out, "        vec3 bf_dbg_col = bf_base;")
	fmt.sbprintln(&out, "        if (bf_dbg == 1u) bf_dbg_col = vec3(1.0);")
	fmt.sbprintln(&out, "        else if (bf_dbg == 2u) bf_dbg_col = bf_N * 0.5 + 0.5;")
	fmt.sbprintln(&out, "        else if (bf_dbg == 4u) bf_dbg_col = vec3(bf_metallic);")
	fmt.sbprintln(&out, "        else if (bf_dbg == 5u) bf_dbg_col = vec3(bf_roughness);")
	fmt.sbprintln(&out, "        out_colour = vec4(bf_dbg_col, 1.0);")
	fmt.sbprintln(&out, "        return;")
	fmt.sbprintln(&out, "    }")

	fmt.sbprintln(&out, "    vec3 bf_eye = vec3(pc.eye_xy, pc.eye_z);")
	fmt.sbprintln(&out, "    vec3 bf_L = pc.material1.yzw;")
	fmt.sbprintln(&out, "    float bf_L_len = length(bf_L);")
	fmt.sbprintln(&out, "    bf_L = bf_L_len > 1e-5 ? bf_L / bf_L_len : vec3(0.0, 1.0, 0.0);")
	fmt.sbprintln(&out, "    vec3 bf_V = normalize(bf_eye - v_world);")
	fmt.sbprintln(&out, "    vec3 bf_H = normalize(bf_L + bf_V);")
	fmt.sbprintln(&out, "    float bf_ndl = max(dot(bf_N, bf_L), 0.0);")
	fmt.sbprintln(&out, "    float bf_ndv = max(dot(bf_N, bf_V), 1e-4);")
	fmt.sbprintln(&out, "    float bf_ndh = max(dot(bf_N, bf_H), 0.0);")

	// Cook-Torrance specular with a Smith-Schlick visibility term.
	fmt.sbprintln(&out, "    float bf_a = bf_roughness * bf_roughness;")
	fmt.sbprintln(&out, "    float bf_a2 = bf_a * bf_a;")
	fmt.sbprintln(&out, "    float bf_d = bf_ndh * bf_ndh * (bf_a2 - 1.0) + 1.0;")
	fmt.sbprintln(&out, "    float bf_D = bf_a2 / (3.14159265 * bf_d * bf_d);")
	fmt.sbprintln(&out, "    float bf_k = (bf_roughness + 1.0);")
	fmt.sbprintln(&out, "    bf_k = bf_k * bf_k / 8.0;")
	fmt.sbprintln(&out, "    float bf_G = (bf_ndl / (bf_ndl * (1.0 - bf_k) + bf_k)) * (bf_ndv / (bf_ndv * (1.0 - bf_k) + bf_k));")
	fmt.sbprintln(&out, "    vec3 bf_F0 = mix(vec3(0.04), bf_base, bf_metallic);")
	fmt.sbprintln(&out, "    vec3 bf_F = bf_F0 + (1.0 - bf_F0) * pow(1.0 - max(dot(bf_H, bf_V), 0.0), 5.0);")
	fmt.sbprintln(&out, "    vec3 bf_spec = (bf_D * bf_G) * bf_F / (4.0 * bf_ndl * bf_ndv + 1e-4) * bf_ndl;")
	fmt.sbprintln(&out, "    bf_spec *= bf_specular * 2.0;")

	fmt.sbprintln(&out, "    vec3 bf_diffuse = bf_base * (1.0 - bf_metallic) * bf_ndl * bf_ao;")
	fmt.sbprintln(&out, "    vec3 bf_ambient = bf_base * bf_ao * 0.12;")
	fmt.sbprintln(&out, "    vec3 bf_colour = bf_diffuse + bf_spec + bf_ambient + bf_emissive;")
	fmt.sbprintln(&out, "    out_colour = vec4(bf_colour, bf_alpha);")
	fmt.sbprintln(&out, "}")
	return strings.to_string(out)
}

@(private = "file")
uses_op :: proc(s: Surface, op: Op) -> bool {
	return expr_has(s.base_colour, op) || expr_has(s.metallic, op) ||
		expr_has(s.ao, op) || expr_has(s.normal_tangent, op) ||
		expr_has(s.specular, op) || expr_has(s.roughness, op) ||
		expr_has(s.anisotropy, op) || expr_has(s.pom, op) ||
		expr_has(s.emissive, op) || expr_has(s.opacity, op) ||
		expr_has(s.opacity_mask, op)
}

@(private = "file")
expr_has :: proc(e: ^Expr, op: Op) -> bool {
	if e == nil do return false
	if e.op == op do return true
	return expr_has(e.a, op) || expr_has(e.b, op) || expr_has(e.c, op)
}
