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
	if from == to do return s
	if from == .F32 {
		switch to {
		case .Vec2: return fmt.tprintf("vec2(%s)", s)
		case .Vec3: return fmt.tprintf("vec3(%s)", s)
		case .Vec4: return fmt.tprintf("vec4(%s)", s)
		case .F32:
		}
	}
	#partial switch from {
	case .Vec4:
		switch to {
		case .Vec3: return fmt.tprintf("(%s).xyz", s)
		case .Vec2: return fmt.tprintf("(%s).xy", s)
		case .F32: return fmt.tprintf("(%s).x", s)
		case .Vec4:
		}
	case .Vec3:
		switch to {
		case .Vec2: return fmt.tprintf("(%s).xy", s)
		case .F32: return fmt.tprintf("(%s).x", s)
		case .Vec4: return fmt.tprintf("vec4(%s, 1.0)", s)
		case .Vec3:
		}
	case .Vec2:
		switch to {
		case .F32: return fmt.tprintf("(%s).x", s)
		case .Vec3: return fmt.tprintf("vec3(%s, 0.0)", s)
		case .Vec4: return fmt.tprintf("vec4(%s, 0.0, 1.0)", s)
		case .Vec2:
		}
	case .F32:
	}
	return s
}

@(private = "file")
append_glsl :: proc(a: string, at: Value_Type, b: string, bt: Value_Type, result: Value_Type) -> string {
	na := value_components(at)
	nb := value_components(bt)
	total := min(na + nb, 4)
	parts: [4]string
	idx := 0
	for i in 0 ..< na {
		if idx >= total do break
		parts[idx] = at == .F32 ? a : fmt.tprintf("(%s).%c", a, component_char(i))
		idx += 1
	}
	for i in 0 ..< nb {
		if idx >= total do break
		parts[idx] = bt == .F32 ? b : fmt.tprintf("(%s).%c", b, component_char(i))
		idx += 1
	}
	out := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&out, "%s(", type_name(result))
	for i in 0 ..< idx {
		if i > 0 do strings.write_string(&out, ", ")
		strings.write_string(&out, parts[i])
	}
	strings.write_byte(&out, ')')
	return strings.to_string(out)
}

@(private = "file")
Emit_Ctx :: struct {
	cache:      map[^Expr]string,
	statements: strings.Builder,
	next_id:    int,
}

// materializable marks the expensive sample ops that are worth computing once.
// The lowering memoises a node output, so several wires reference the same Expr
// pointer and the second use reuses the local instead of re-sampling.
@(private = "file")
materializable :: proc(op: Op) -> bool {
	#partial switch op {
	case .Texture_Sample, .Splat_Map, .Splat_Layer, .Variation_Sample, .Variation_Normal,
	     .Noise_2D, .Vector_Noise, .Triplanar_Sample, .Triplanar_Normal:
		return true
	}
	return false
}

@(private = "file")
gen_impl :: proc(
	b: ^strings.Builder,
	e: ^Expr,
	samplers: []Sampler,
	bindless_arrays: bool,
	ec: ^Emit_Ctx,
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
	case .Wind:      return "bf_world_wind(v_world)"
	case .Terrain_Height: return "v_world.y"
	case .Terrain_Slope:  return "(1.0 - v_normal.y)"
	case .Texture_Sample:
		uv := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_uv"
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
		uv := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_uv"
		return fmt.sbprintf(b, "texture(bf_splat, %s)", uv)
	case .Splat_Layer:
		uv := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_world.xz"
		return fmt.sbprintf(b, "bf_splat_layer(%s, %d)", uv, int(e.component))
	case .Variation_Sample, .Variation_Normal:
		uv := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_uv"
		access: string
		if bindless_arrays {
			index := u32(0)
			if int(e.sampler) < len(samplers) do index = samplers[e.sampler].bindless
			if index == 0 {
				if e.op == .Variation_Normal do return "vec3(0.0, 0.0, 1.0)"
				return "vec4(1.0)"
			}
			access = fmt.tprintf("uint(%d)", index)
		} else {
			access = fmt.tprintf("bf_sampler%d", int(e.sampler))
		}
		fn := e.op == .Variation_Normal ? "bf_var_normal" : "bf_var_sample"
		return fmt.sbprintf(
			b, "%s(%s, %s, %.6g, %.6g, %.6g, %d, %d)",
			fn, access, uv, f64(e.f[0]), f64(e.f[1]), f64(e.f[2]),
			int(e.component), int(e.f[3]),
		)
	case .Noise_2D:
		pos := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_uv"
		if e.a != nil {
			#partial switch e.a.type {
			case .Vec3: pos = fmt.tprintf("(%s).xz", pos)
			case .Vec4: pos = fmt.tprintf("(%s).xy", pos)
			case .F32:  pos = fmt.tprintf("vec2(%s)", pos)
			case .Vec2:
			}
		}
		return fmt.sbprintf(
			b, "bf_noise_fbm((%s) * %.6g, %d, %.6g)",
			pos, f64(e.f[0]), int(e.component), f64(e.f[1]),
		)
	case .Triplanar_Sample, .Triplanar_Normal:
		world := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_world"
		normal := e.b != nil ? gen(b, e.b, samplers, bindless_arrays, ec) : "v_normal"
		access: string
		if bindless_arrays {
			index := u32(0)
			if int(e.sampler) < len(samplers) do index = samplers[e.sampler].bindless
			if index == 0 {
				if e.op == .Triplanar_Normal do return "vec3(0.0, 0.0, 1.0)"
				return "vec4(1.0)"
			}
			access = fmt.tprintf("uint(%d)", index)
		} else {
			access = fmt.tprintf("bf_sampler%d", int(e.sampler))
		}
		fn := e.op == .Triplanar_Normal ? "bf_triplanar_normal" : "bf_triplanar"
		scale := e.c != nil ? gen(b, e.c, samplers, bindless_arrays, ec) : fmt.tprintf("%.6g", f64(e.f[0]))
		return fmt.sbprintf(
			b, "%s(%s, %s, %s, %s)", fn, access, world, normal, scale,
		)
	case .View_Distance:
		world := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_world"
		return fmt.sbprintf(b, "bf_view_distance(%s)", world)
	case .Curvature:
		n := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_normal"
		return fmt.sbprintf(b, "bf_curvature(%s)", n)
	case .One_Minus:
		a := gen(b, e.a, samplers, bindless_arrays, ec)
		return fmt.sbprintf(b, "(1.0 - %s)", coerce(a, e.a != nil ? e.a.type : .F32, e.type))
	case .Sqrt:  return fmt.sbprintf(b, "sqrt(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Abs:   return fmt.sbprintf(b, "abs(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Sin:   return fmt.sbprintf(b, "sin(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Cos:   return fmt.sbprintf(b, "cos(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Fract: return fmt.sbprintf(b, "fract(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Floor: return fmt.sbprintf(b, "floor(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Normalize: return fmt.sbprintf(b, "normalize(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Split:
		a := gen(b, e.a, samplers, bindless_arrays, ec)
		c := component_char(int(e.component))
		return fmt.sbprintf(b, "(%s).%c", a, c)
	case .Swizzle:
		a := gen(b, e.a, samplers, bindless_arrays, ec)
		return fmt.sbprintf(b, "(%s).%s", a, e.text)
	case .Compose:
		if e.c != nil {
			return fmt.sbprintf(b, "vec3(%s, %s, %s)",
				gen(b, e.a, samplers, bindless_arrays, ec),
				gen(b, e.b, samplers, bindless_arrays, ec),
				gen(b, e.c, samplers, bindless_arrays, ec))
		}
		if e.b != nil {
			return fmt.sbprintf(b, "vec2(%s, %s)",
				gen(b, e.a, samplers, bindless_arrays, ec),
				gen(b, e.b, samplers, bindless_arrays, ec))
		}
		return gen(b, e.a, samplers, bindless_arrays, ec)
	case .Custom:
		return fmt.sbprintf(b, "(%s)", e.text)
	case .Ceil:
		return fmt.sbprintf(b, "ceil(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Mod:
		t := e.type
		left := coerce(gen(b, e.a, samplers, bindless_arrays, ec), e.a != nil ? e.a.type : .F32, t)
		right := coerce(gen(b, e.b, samplers, bindless_arrays, ec), e.b != nil ? e.b.type : .F32, t)
		return fmt.sbprintf(b, "mod(%s, %s)", left, right)
	case .If:
		t := e.type
		cond := gen(b, e.a, samplers, bindless_arrays, ec)
		if e.a != nil && e.a.type != .F32 do cond = fmt.tprintf("(%s).x", cond)
		tv := coerce(gen(b, e.b, samplers, bindless_arrays, ec), e.b != nil ? e.b.type : .F32, t)
		fv := coerce(gen(b, e.c, samplers, bindless_arrays, ec), e.c != nil ? e.c.type : .F32, t)
		return fmt.sbprintf(b, "(((%s) >= 0.5) ? (%s) : (%s))", cond, tv, fv)
	case .Splat:
		return fmt.sbprintf(b, "%s(%s)", type_name(e.type), gen(b, e.a, samplers, bindless_arrays, ec))
	case .Append:
		left := gen(b, e.a, samplers, bindless_arrays, ec)
		right := gen(b, e.b, samplers, bindless_arrays, ec)
		return append_glsl(
			left, e.a != nil ? e.a.type : .F32,
			right, e.b != nil ? e.b.type : .F32,
			e.type,
		)
	case .Distance:
		return fmt.sbprintf(b, "distance(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays, ec),
			gen(b, e.b, samplers, bindless_arrays, ec))
	case .Vector_Noise:
		pos := e.a != nil ? gen(b, e.a, samplers, bindless_arrays, ec) : "v_uv"
		if e.a != nil {
			#partial switch e.a.type {
			case .Vec3: pos = fmt.tprintf("(%s).xz", pos)
			case .Vec4: pos = fmt.tprintf("(%s).xy", pos)
			case .F32:  pos = fmt.tprintf("vec2(%s)", pos)
			case .Vec2:
			}
		}
		return fmt.sbprintf(
			b, "bf_noise_vec3((%s) * %.6g, %d, %.6g)",
			pos, f64(e.f[0]), int(e.component), f64(e.f[1]),
		)
	case .Fresnel:
		exp := coerce(gen(b, e.a, samplers, bindless_arrays, ec), e.a != nil ? e.a.type : .F32, .F32)
		ior := coerce(gen(b, e.b, samplers, bindless_arrays, ec), e.b != nil ? e.b.type : .F32, .F32)
		return fmt.sbprintf(b, "bf_fresnel(v_normal, %s, %s)", exp, ior)
	case .Black_Body:
		temp := coerce(gen(b, e.a, samplers, bindless_arrays, ec), e.a != nil ? e.a.type : .F32, .F32)
		return fmt.sbprintf(b, "bf_blackbody(%s)", temp)
	case .Rotate_Axis:
		return fmt.sbprintf(b, "bf_rotate_axis(%s, %s, %s)",
			gen(b, e.a, samplers, bindless_arrays, ec),
			gen(b, e.b, samplers, bindless_arrays, ec),
			gen(b, e.c, samplers, bindless_arrays, ec))
	case .Bump_Offset:
		uv := gen(b, e.a, samplers, bindless_arrays, ec)
		h := coerce(gen(b, e.b, samplers, bindless_arrays, ec), e.b != nil ? e.b.type : .F32, .F32)
		return fmt.sbprintf(b, "bf_bump_offset(%s, %s, %.6g, %.6g)", uv, h, f64(e.f[0]), f64(e.f[1]))
	case .Camera_Pos:
		return "bf_camera_pos()"
	case .DDX:
		return fmt.sbprintf(b, "dFdx(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .DDY:
		return fmt.sbprintf(b, "dFdy(%s)", gen(b, e.a, samplers, bindless_arrays, ec))
	case .Two_Sided_Sign:
		return "(gl_FrontFacing ? 1.0 : -1.0)"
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
		left := coerce(gen(b, e.a, samplers, bindless_arrays, ec), e.a != nil ? e.a.type : .F32, t)
		right := coerce(gen(b, e.b, samplers, bindless_arrays, ec), e.b != nil ? e.b.type : .F32, t)
		if e.op == .Min || e.op == .Max {
			return fmt.sbprintf(b, "%s(%s, %s)", op, left, right)
		}
		return fmt.sbprintf(b, "(%s %s %s)", left, op, right)
	case .Pow:
		return fmt.sbprintf(b, "pow(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays, ec),
			gen(b, e.b, samplers, bindless_arrays, ec))
	case .Lerp:
		t := e.type
		a := coerce(gen(b, e.a, samplers, bindless_arrays, ec), e.a != nil ? e.a.type : .F32, t)
		bb := coerce(gen(b, e.b, samplers, bindless_arrays, ec), e.b != nil ? e.b.type : .F32, t)
		tt := gen(b, e.c, samplers, bindless_arrays, ec)
		return fmt.sbprintf(b, "mix(%s, %s, %s)", a, bb, tt)
	case .Clamp:
		t := e.type
		a := coerce(gen(b, e.a, samplers, bindless_arrays, ec), e.a != nil ? e.a.type : .F32, t)
		lo := gen(b, e.b, samplers, bindless_arrays, ec)
		hi := gen(b, e.c, samplers, bindless_arrays, ec)
		return fmt.sbprintf(b, "clamp(%s, %s, %s)", a, lo, hi)
	case .Smoothstep:
		t := e.type
		x := coerce(gen(b, e.c, samplers, bindless_arrays, ec), e.c != nil ? e.c.type : .F32, t)
		return fmt.sbprintf(b, "smoothstep(%s, %s, %s)",
			gen(b, e.a, samplers, bindless_arrays, ec),
			gen(b, e.b, samplers, bindless_arrays, ec), x)
	case .Dot:
		return fmt.sbprintf(b, "dot(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays, ec),
			gen(b, e.b, samplers, bindless_arrays, ec))
	case .Cross:
		return fmt.sbprintf(b, "cross(%s, %s)",
			gen(b, e.a, samplers, bindless_arrays, ec),
			gen(b, e.b, samplers, bindless_arrays, ec))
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
	ec: ^Emit_Ctx,
) -> string {
	if e == nil do return "0.0"
	if ec != nil && materializable(e.op) {
		if cached, ok := ec.cache[e]; ok do return cached
	}
	local := strings.builder_make(context.temp_allocator)
	// The builder starts empty, so gen_impl's return is exactly this node: a
	// written expression (sbprintf returns the whole fresh builder) or a literal
	// for the input ops that do not write.
	s := gen_impl(&local, e, samplers, bindless_arrays, ec)
	if ec != nil && materializable(e.op) {
		name := strings.clone(fmt.tprintf("bf_t%d", ec.next_id), context.temp_allocator)
		ec.next_id += 1
		fmt.sbprintf(&ec.statements, "    %s %s = %s;\n", type_name(e.type), name, s)
		ec.cache[e] = name
		return name
	}
	return s
}

// emit_expr returns standalone GLSL for one IR expression (no declarations).
// The caller owns the result; the graph editor's expression preview and the
// importer tests use it.
emit_expr :: proc(e: ^Expr, samplers: []Sampler, bindless_arrays := false) -> string {
	return strings.clone(gen(nil, e, samplers, bindless_arrays, nil))
}

// vec3_of emits an expression as a vec3, widening scalars/vec2 and truncating a
// vec4 to rgb so a surface slot accepts any value type the graph provides.
@(private = "file")
vec3_of :: proc(
	e: ^Expr,
	expr: ^strings.Builder,
	samplers: []Sampler,
	bindless: bool,
	ec: ^Emit_Ctx,
) -> string {
	if e == nil do return "vec3(0.8)"
	value := gen(expr, e, samplers, bindless, ec)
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
	ec: ^Emit_Ctx,
) -> string {
	if e == nil do return fallback
	value := gen(expr, e, samplers, bindless, ec)
	if e.type == .F32 do return value
	return fmt.tprintf("(%s).x", value)
}

// VARIATION_HELPERS_SOURCE is the GLSL for the repetition-breaking samplers.
// @SIG@/@FETCH@/@FETCH_GRAD@ are substituted per backend (bindless or classic
// sampler2D). One node covers three algorithms on two lattices:
//   1 cells      - one sample per cell, blended across the lattice (deterministic)
//   2 stochastic - the cell taps carry a per-pixel rotation, accumulated in space
//                  and re-contrasted, so it does not need temporal AA
//   3 domain warp- smooth low-frequency UV displacement plus a rotated macro sample
// grid 0 = square bilinear lattice, 1 = triangular lattice of hex centres.
@(private = "file")
VARIATION_HELPERS_SOURCE :: `
vec2 bf_var_hash2(vec2 p) {
    p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
    return fract(sin(p) * 43758.5453);
}

vec2 bf_var_rot(vec2 v, float a) {
    float c = cos(a), s = sin(a);
    return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

vec4 bf_var_fetch(@SIG@, vec2 uv) { return @FETCH@; }
vec4 bf_var_fetch_grad(@SIG@, vec2 uv, vec2 dx, vec2 dy) { return @FETCH_GRAD@; }

vec3 bf_var_normal_fetch(@SIG@, vec2 uv, float ca, float sa) {
    vec3 n = bf_var_fetch(t, uv).xyz * 2.0 - 1.0;
    n.xy = mat2(ca, -sa, sa, ca) * n.xy;
    return n;
}

vec3 bf_var_normal_fetch_grad(@SIG@, vec2 uv, float ca, float sa, vec2 dx, vec2 dy) {
    vec3 n = bf_var_fetch_grad(t, uv, dx, dy).xyz * 2.0 - 1.0;
    n.xy = mat2(ca, -sa, sa, ca) * n.xy;
    return n;
}

// Smooth value noise: square lattice (grid 0) or the triangular lattice whose
// vertices are the hex centres (grid 1). 0..1.
float bf_var_noise(vec2 p, int grid) {
    if (grid == 1) {
        const float R3 = 1.7320508075688772;
        vec2 g = vec2(p.x - p.y / R3, 2.0 * p.y / R3);
        vec2 c = floor(g);
        vec2 f = g - c;
        vec2 v0, v1, v2;
        vec3 w;
        if (f.x + f.y <= 1.0) {
            v0 = c; v1 = c + vec2(1.0, 0.0); v2 = c + vec2(0.0, 1.0);
            w = vec3(1.0 - f.x - f.y, f.x, f.y);
        } else {
            v0 = c + vec2(1.0, 1.0); v1 = c + vec2(1.0, 0.0); v2 = c + vec2(0.0, 1.0);
            w = vec3(f.x + f.y - 1.0, 1.0 - f.x, 1.0 - f.y);
        }
        return w.x * bf_var_hash2(v0).x + w.y * bf_var_hash2(v1).x + w.z * bf_var_hash2(v2).x;
    }
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = bf_var_hash2(i).x;
    float b = bf_var_hash2(i + vec2(1.0, 0.0)).x;
    float c = bf_var_hash2(i + vec2(0.0, 1.0)).x;
    float d = bf_var_hash2(i + vec2(1.0, 1.0)).x;
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// One lattice tap: its barycentric (hex) or bilinear (square) weight, the uv to
// sample and the rotation applied. 'jit' adds a per-pixel random rotation so the
// stochastic variant decorrelates; it is 0 for the deterministic cell variant.
float bf_var_tap(vec2 uv, float n, float s, float seed, int grid, int i, float jit,
                 out vec2 suv, out float ang) {
    if (grid == 1) {
        const float R3 = 1.7320508075688772;
        const float H = 0.8660254037844386;
        vec2 p = uv * n;
        vec2 g = vec2(p.x - p.y / R3, 2.0 * p.y / R3);
        vec2 c = floor(g);
        vec2 f = g - c;
        vec2 v;
        float w;
        if (f.x + f.y <= 1.0) {
            if (i == 0)      { v = c;                  w = 1.0 - f.x - f.y; }
            else if (i == 1) { v = c + vec2(1.0, 0.0); w = f.x; }
            else             { v = c + vec2(0.0, 1.0); w = f.y; }
        } else {
            if (i == 0)      { v = c + vec2(1.0, 1.0); w = f.x + f.y - 1.0; }
            else if (i == 1) { v = c + vec2(1.0, 0.0); w = 1.0 - f.x; }
            else             { v = c + vec2(0.0, 1.0); w = 1.0 - f.y; }
        }
        vec2 r = bf_var_hash2(v + seed * 7.13);
        ang = r.x * 6.2831853 + jit * 6.2831853 * (r.y - 0.5);
        vec2 centre = vec2(v.x + 0.5 * v.y, H * v.y) / n;
        suv = bf_var_rot(uv - centre, ang) + centre + (r - 0.5) * s;
        return w;
    }
    vec2 p = uv * n;
    vec2 c = floor(p);
    vec2 f = fract(p);
    vec2 v = c + vec2(float(i & 1), float((i >> 1) & 1));
    float wx = (i & 1) == 0 ? 1.0 - f.x : f.x;
    float wy = (i >> 1) == 0 ? 1.0 - f.y : f.y;
    vec2 r = bf_var_hash2(v + seed * 7.13);
    ang = r.x * 6.2831853 + jit * 6.2831853 * (r.y - 0.5);
    vec2 centre = v / n;
    suv = bf_var_rot(uv - centre, ang) + centre + (r - 0.5) * s;
    return wx * wy;
}

vec4 bf_var_sample(@SIG@, vec2 uv, float cells, float strength, float seed, int mode, int grid) {
    if (mode <= 0) return bf_var_fetch(t, uv);
    float n = max(cells, 1.0);
    float s = clamp(strength, 0.0, 1.0);
    vec2 gdx = dFdx(uv);
    vec2 gdy = dFdy(uv);
    if (mode == 3) {
        vec2 q = uv * n + vec2(seed * 0.137, seed * 0.271);
        vec2 off = vec2(bf_var_noise(q, grid), bf_var_noise(q + vec2(19.3, 7.7), grid)) - 0.5;
        vec4 base = bf_var_fetch_grad(t, uv, gdx, gdy);
        vec4 warp = bf_var_fetch_grad(t, uv + off * s / n, gdx, gdy);
        vec2 uv2 = bf_var_rot(uv, 0.6) * 0.371 + vec2(seed * 0.137, seed * 0.271);
        vec4 macro = bf_var_fetch_grad(t, uv2, bf_var_rot(gdx, 0.6), bf_var_rot(gdy, 0.6));
        return mix(base, mix(warp, macro, 0.5), s);
    }
    int taps = grid == 1 ? 3 : 4;
    float jit = mode >= 2 ? s : 0.0;
    vec4 c[4];
    float w[4];
    for (int i = 0; i < 4; ++i) {
        if (i >= taps) { c[i] = vec4(0.0); w[i] = 0.0; continue; }
        vec2 suv; float ang;
        w[i] = bf_var_tap(uv, n, s, seed, grid, i, jit, suv, ang);
        c[i] = bf_var_fetch_grad(t, suv, bf_var_rot(gdx, ang), bf_var_rot(gdy, ang));
    }
    vec4 acc = vec4(0.0);
    float w2 = 0.0;
    for (int i = 0; i < 4; ++i) {
        acc += c[i] * w[i];
        w2 += w[i] * w[i];
    }
    if (mode == 1) return acc;
    // Variance-preserving re-contrast: a plain average of the taps drifts toward
    // the mean; scaling the deviation back up keeps the tile's contrast, which
    // is what lets the stochastic path run without temporal accumulation.
    vec4 mean = vec4(0.0);
    for (int i = 0; i < 4; ++i) if (i < taps) mean += c[i];
    mean /= float(taps);
    float k = inversesqrt(max(w2, 0.25));
    return clamp(mean + (acc - mean) * k, 0.0, 1.0);
}

vec3 bf_var_normal(@SIG@, vec2 uv, float cells, float strength, float seed, int mode, int grid) {
    if (mode <= 0) return bf_var_normal_fetch(t, uv, 1.0, 0.0);
    float n = max(cells, 1.0);
    float s = clamp(strength, 0.0, 1.0);
    vec2 gdx = dFdx(uv);
    vec2 gdy = dFdy(uv);
    if (mode == 3) {
        vec2 q = uv * n + vec2(seed * 0.137, seed * 0.271);
        vec2 off = vec2(bf_var_noise(q, grid), bf_var_noise(q + vec2(19.3, 7.7), grid)) - 0.5;
        vec3 n0 = bf_var_normal_fetch_grad(t, uv, 1.0, 0.0, gdx, gdy);
        vec3 nw = bf_var_normal_fetch_grad(t, uv + off * s / n, 1.0, 0.0, gdx, gdy);
        float ca = cos(0.6), sa = sin(0.6);
        vec2 uv2 = bf_var_rot(uv, 0.6) * 0.371 + vec2(seed * 0.137, seed * 0.271);
        vec3 nm = bf_var_normal_fetch_grad(t, uv2, ca, sa, bf_var_rot(gdx, 0.6), bf_var_rot(gdy, 0.6));
        return normalize(mix(n0, mix(nw, nm, 0.5), s) + vec3(0.0, 0.0, 1e-4));
    }
    int taps = grid == 1 ? 3 : 4;
    float jit = mode >= 2 ? s : 0.0;
    vec3 acc = vec3(0.0);
    for (int i = 0; i < 4; ++i) {
        if (i >= taps) break;
        vec2 suv; float ang;
        float w = bf_var_tap(uv, n, s, seed, grid, i, jit, suv, ang);
        acc += bf_var_normal_fetch_grad(t, suv, cos(ang), sin(ang),
                                        bf_var_rot(gdx, ang), bf_var_rot(gdy, ang)) * w;
    }
    return normalize(acc + vec3(0.0, 0.0, 1e-4));
}
`

@(private = "file")
emit_variation_helpers :: proc(out: ^strings.Builder, bindless: bool) {
	sig := bindless ? "uint t" : "sampler2D t"
	fetch := bindless ? "bf_texture(t, uv)" : "texture(t, uv)"
	fetch_grad := bindless ? "bf_texture_grad(t, uv, dx, dy)" : "textureGrad(t, uv, dx, dy)"

	src := VARIATION_HELPERS_SOURCE
	src, _ = strings.replace_all(src, "@FETCH_GRAD@", fetch_grad, context.temp_allocator)
	src, _ = strings.replace_all(src, "@FETCH@", fetch, context.temp_allocator)
	src, _ = strings.replace_all(src, "@SIG@", sig, context.temp_allocator)
	strings.write_string(out, src)
}

// emit_noise_helpers declares fractal value noise for macro variation and
// masks. It is sampler-independent.
@(private = "file")
emit_noise_helpers :: proc(out: ^strings.Builder) {
	fmt.sbprintln(out, "float bf_noise_hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }")
	fmt.sbprintln(out, "float bf_noise_value(vec2 p) {")
	fmt.sbprintln(out, "    vec2 i = floor(p), f = fract(p);")
	fmt.sbprintln(out, "    f = f * f * (3.0 - 2.0 * f);")
	fmt.sbprintln(out, "    float a = bf_noise_hash(i);")
	fmt.sbprintln(out, "    float b = bf_noise_hash(i + vec2(1.0, 0.0));")
	fmt.sbprintln(out, "    float c = bf_noise_hash(i + vec2(0.0, 1.0));")
	fmt.sbprintln(out, "    float d = bf_noise_hash(i + vec2(1.0, 1.0));")
	fmt.sbprintln(out, "    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "float bf_noise_fbm(vec2 p, int octaves, float seed) {")
	fmt.sbprintln(out, "    float sum = 0.0, amp = 0.5, freq = 1.0;")
	fmt.sbprintln(out, "    for (int i = 0; i < octaves; ++i) {")
	fmt.sbprintln(out, "        sum += amp * bf_noise_value(p * freq + seed);")
	fmt.sbprintln(out, "        freq *= 2.0;")
	fmt.sbprintln(out, "        amp *= 0.5;")
	fmt.sbprintln(out, "    }")
	fmt.sbprintln(out, "    return sum;")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec3 bf_noise_vec3(vec2 p, int octaves, float seed) {")
	fmt.sbprintln(out, "    return vec3(bf_noise_fbm(p, octaves, seed),")
	fmt.sbprintln(out, "                bf_noise_fbm(p, octaves, seed + 17.0),")
	fmt.sbprintln(out, "                bf_noise_fbm(p, octaves, seed + 43.0));")
	fmt.sbprintln(out, "}")
}

// emit_triplanar_helpers declares world-aligned projection for cliffs. The
// colour output is a standard abs(normal)^4 blend; the normal output remaps each
// projection's tangent normal into world space and blends it the same way
// (approximate, like most real-time triplanar normal blends).
@(private = "file")
emit_triplanar_helpers :: proc(out: ^strings.Builder, bindless: bool) {
	sig := bindless ? "uint t" : "sampler2D t"
	fetch := bindless ? "bf_texture(t, uv)" : "texture(t, uv)"
	fmt.sbprint(out, "vec4 bf_tri_fetch(", sig, ", vec2 uv) { return ", fetch, "; }\n", sep = "")
	fmt.sbprint(out, "vec4 bf_triplanar(", sig, ", vec3 world, vec3 normal, float scale) {\n", sep = "")
	fmt.sbprintln(out, "    vec3 w = pow(abs(normalize(normal)), vec3(4.0));")
	fmt.sbprintln(out, "    w /= max(w.x + w.y + w.z, 1e-4);")
	fmt.sbprintln(out, "    return bf_tri_fetch(t, world.yz * scale) * w.x")
	fmt.sbprintln(out, "         + bf_tri_fetch(t, world.xz * scale) * w.y")
	fmt.sbprintln(out, "         + bf_tri_fetch(t, world.xy * scale) * w.z;")
	fmt.sbprintln(out, "}")
	fmt.sbprint(out, "vec3 bf_triplanar_normal(", sig, ", vec3 world, vec3 normal, float scale) {\n", sep = "")
	fmt.sbprintln(out, "    vec3 w = pow(abs(normalize(normal)), vec3(4.0));")
	fmt.sbprintln(out, "    w /= max(w.x + w.y + w.z, 1e-4);")
	fmt.sbprintln(out, "    vec3 tx = bf_tri_fetch(t, world.zy * scale).xyz * 2.0 - 1.0;")
	fmt.sbprintln(out, "    vec3 ty = bf_tri_fetch(t, world.xz * scale).xyz * 2.0 - 1.0;")
	fmt.sbprintln(out, "    vec3 tz = bf_tri_fetch(t, world.xy * scale).xyz * 2.0 - 1.0;")
	fmt.sbprintln(out, "    vec3 nx = vec3(tx.z, tx.x, tx.y);")
	fmt.sbprintln(out, "    vec3 ny = vec3(ty.x, ty.z, ty.y);")
	fmt.sbprintln(out, "    vec3 nz = vec3(tz.x, tz.y, tz.z);")
	fmt.sbprintln(out, "    return normalize(nx * w.x + ny * w.y + nz * w.z + vec3(0.0, 0.0, 1e-4));")
	fmt.sbprintln(out, "}")
}

// emit_terrain_decal_helpers declares the micro-decal normal-depth sampler. It
// mirrors the static Terrain.frag so a graph material and the prototype surface
// apply footprints/tracks identically.
@(private = "file")
emit_terrain_decal_helpers :: proc(out: ^strings.Builder) {
	fmt.sbprintln(out, "uint bf_decal_texel(int x, int z, int res) {")
	fmt.sbprintln(out, "    int cx = clamp(x, 0, res - 1);")
	fmt.sbprintln(out, "    int cz = clamp(z, 0, res - 1);")
	fmt.sbprintln(out, "    return pc.terrain.decals.data[cz * res + cx];")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec4 bf_decal_sample(vec2 world_xz) {")
	fmt.sbprintln(out, "    float res_f = pc.terrain.decal.z;")
	fmt.sbprintln(out, "    if (res_f <= 0.0) return vec4(0.0);")
	fmt.sbprintln(out, "    float span = max(pc.terrain.decal.w, 1e-6);")
	fmt.sbprintln(out, "    vec2 uv = (world_xz - pc.terrain.decal.xy) / span;")
	fmt.sbprintln(out, "    if (uv.x < 0.0 || uv.x >= 1.0 || uv.y < 0.0 || uv.y >= 1.0) return vec4(0.0);")
	fmt.sbprintln(out, "    int res = int(res_f);")
	fmt.sbprintln(out, "    vec2 p = uv * res_f - 0.5;")
	fmt.sbprintln(out, "    ivec2 i0 = ivec2(floor(p));")
	fmt.sbprintln(out, "    vec2 f = fract(p);")
	fmt.sbprintln(out, "    vec4 c00 = unpackUnorm4x8(bf_decal_texel(i0.x,     i0.y,     res));")
	fmt.sbprintln(out, "    vec4 c10 = unpackUnorm4x8(bf_decal_texel(i0.x + 1, i0.y,     res));")
	fmt.sbprintln(out, "    vec4 c01 = unpackUnorm4x8(bf_decal_texel(i0.x,     i0.y + 1, res));")
	fmt.sbprintln(out, "    vec4 c11 = unpackUnorm4x8(bf_decal_texel(i0.x + 1, i0.y + 1, res));")
	fmt.sbprintln(out, "    return mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);")
	fmt.sbprintln(out, "}")
}

// emit_terrain_splat_helpers declares the greyscale layer-id sampler. The map
// stores one byte per texel; `bf_splat_layer` is what the Splat Map material node
// consumes, and `bf_splat_id` drives the editor's Splat Map overlay view.
@(private = "file")
emit_terrain_splat_helpers :: proc(out: ^strings.Builder) {
	fmt.sbprintln(out, "uint bf_splat_texel(ivec2 p) {")
	fmt.sbprintln(out, "    int w = max(int(pc.terrain.splat_info.z), 1);")
	fmt.sbprintln(out, "    int h = max(int(pc.terrain.splat_info.w), 1);")
	fmt.sbprintln(out, "    ivec2 c = clamp(p, ivec2(0), ivec2(w - 1, h - 1));")
	fmt.sbprintln(out, "    int idx = c.y * w + c.x;")
	fmt.sbprintln(out, "    uint word = pc.terrain.splat.data[idx >> 2];")
	fmt.sbprintln(out, "    return (word >> uint((idx & 3) * 8)) & 0xFFu;")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "float bf_splat_id(vec2 world_xz) {")
	fmt.sbprintln(out, "    if (pc.terrain.splat_info.z <= 0.0) return 0.0;")
	fmt.sbprintln(out, "    vec2 uv = (world_xz - pc.terrain.splat_info.xy) / max(pc.terrain.splat_params.x, 1e-6);")
	fmt.sbprintln(out, "    if (uv.x < 0.0 || uv.x >= 1.0 || uv.y < 0.0 || uv.y >= 1.0) return 0.0;")
	fmt.sbprintln(out, "    return float(bf_splat_texel(ivec2(uv * pc.terrain.splat_info.zw)));")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "float bf_splat_layer(vec2 world_xz, int layer) {")
	// Material layers start at 1 (0 is the reserved base). Without a published
	// splat map the first material layer still covers everything.
	fmt.sbprintln(out, "    if (pc.terrain.splat_info.z <= 0.0) return layer == 1 ? 1.0 : 0.0;")
	fmt.sbprintln(out, "    return bf_splat_id(world_xz) == float(layer) ? 1.0 : 0.0;")
	fmt.sbprintln(out, "}")
}

// emit_surface_helpers declares the curvature mask and the view-distance helper.
// The distance body differs per emitter: only the terrain fragment has the eye
// push constant, so the classic fragment degrades it to zero.
@(private = "file")
emit_surface_helpers :: proc(out: ^strings.Builder, has_eye: bool, eye_expr := "") {
	fmt.sbprintln(out, "float bf_curvature(vec3 n) {")
	fmt.sbprintln(out, "    vec3 nn = normalize(n);")
	fmt.sbprintln(out, "    return clamp(length(dFdx(nn)) + length(dFdy(nn)), 0.0, 1.0);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "float bf_view_distance(vec3 world) {")
	if has_eye {
		eye := len(eye_expr) > 0 ? eye_expr : "vec3(pc.params.eye_xy, pc.params.eye_z)"
		fmt.sbprintf(out, "    return length(world - %s);\n", eye)
	} else {
		fmt.sbprintln(out, "    return 0.0;")
	}
	fmt.sbprintln(out, "}")
	if has_eye {
		eye := len(eye_expr) > 0 ? eye_expr : "vec3(pc.params.eye_xy, pc.params.eye_z)"
		fmt.sbprint(out, "vec3 bf_camera_pos() { return ", eye, "; }\n", sep = "")
	} else {
		fmt.sbprintln(out, "vec3 bf_camera_pos() { return vec3(0.0); }")
	}
	fmt.sbprintln(out, "float bf_fresnel(vec3 n, float exponent, float ior) {")
	fmt.sbprintln(out, "    vec3 v = bf_camera_pos() - v_world;")
	fmt.sbprintln(out, "    float vl = length(v);")
	fmt.sbprintln(out, "    v = vl > 1e-5 ? v / vl : vec3(0.0, 0.0, 1.0);")
	fmt.sbprintln(out, "    float ndv = clamp(dot(normalize(n), v), 0.0, 1.0);")
	fmt.sbprintln(out, "    float ri = max(ior, 1.0);")
	fmt.sbprintln(out, "    float f0 = pow((ri - 1.0) / (ri + 1.0), 2.0);")
	fmt.sbprintln(out, "    return f0 + (1.0 - f0) * pow(1.0 - ndv, max(exponent, 1.0));")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec3 bf_blackbody(float kelvin) {")
	fmt.sbprintln(out, "    float t = clamp(kelvin, 1000.0, 40000.0) / 100.0;")
	fmt.sbprintln(out, "    float r = t <= 66.0 ? 255.0 : 329.698727446 * pow(t - 60.0, -0.1332047592);")
	fmt.sbprintln(out, "    float g = t <= 66.0 ? 99.4708025861 * log(t) - 161.1195681661")
	fmt.sbprintln(out, "                        : 288.1221695283 * pow(t - 60.0, -0.0755148492);")
	fmt.sbprintln(out, "    float b = t >= 66.0 ? 255.0 : (t <= 19.0 ? 0.0 : 138.5177312231 * log(t - 10.0) - 305.0447927307);")
	fmt.sbprintln(out, "    return clamp(vec3(r, g, b) / 255.0, 0.0, 1.0);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec3 bf_rotate_axis(vec3 p, vec3 axis, float angle) {")
	fmt.sbprintln(out, "    float al = length(axis);")
	fmt.sbprintln(out, "    vec3 k = al > 1e-5 ? axis / al : vec3(0.0, 1.0, 0.0);")
	fmt.sbprintln(out, "    float c = cos(angle), s = sin(angle);")
	fmt.sbprintln(out, "    return p * c + cross(k, p) * s + k * dot(k, p) * (1.0 - c);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec2 bf_bump_offset(vec2 uv, float height, float ratio, float ref_plane) {")
	fmt.sbprintln(out, "    vec3 v = bf_camera_pos() - v_world;")
	fmt.sbprintln(out, "    float vz = abs(v.y) > 0.05 ? v.y : (v.y >= 0.0 ? 0.05 : -0.05);")
	fmt.sbprintln(out, "    return uv + (v.xz / vz) * (height - ref_plane) * ratio * 0.1;")
	fmt.sbprintln(out, "}")
}

@(private = "file")
uses_surface_helpers :: proc(s: Surface) -> bool {
	return uses_op(s, .Curvature) || uses_op(s, .View_Distance) ||
		uses_op(s, .Fresnel) || uses_op(s, .Black_Body) ||
		uses_op(s, .Rotate_Axis) || uses_op(s, .Bump_Offset) ||
		uses_op(s, .Camera_Pos)
}

@(private = "file")
emit_ctx_make :: proc() -> Emit_Ctx {
	return Emit_Ctx {
		cache      = make(map[^Expr]string, 8, context.temp_allocator),
		statements = strings.builder_make(context.temp_allocator),
	}
}

// emit_fragment returns a self-contained GLSL fragment. `allocator` owns the
// result.
emit_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil
	ec := emit_ctx_make()

	fmt.sbprintln(&out, "#version 460")
	fmt.sbprintln(&out, "// Generated by Bifrost Shader_Graph; variant = bucket + feature bits.")
	fmt.sbprintln(&out, "layout(location = 0) in vec2 v_uv;")
	fmt.sbprintln(&out, "layout(location = 1) in vec3 v_world;")
	fmt.sbprintln(&out, "layout(location = 2) in vec3 v_normal;")
	fmt.sbprintln(&out, "layout(location = 0) out vec4 out_colour;")
	fmt.sbprintln(&out, "layout(location = 1) out vec4 out_temperature;")
	fmt.sbprintln(&out, "uniform float bf_time;")
	fmt.sbprintln(&out, "vec3 bf_world_wind(vec3 world) { return vec3(0.0); }")

	if m != nil {
		for _, i in m.samplers {
			fmt.sbprintf(&out, "uniform sampler2D bf_sampler%d;\n", i)
		}
		if .Splat in m.features || uses_op(m.surface, .Splat_Map) {
			fmt.sbprintln(&out, "uniform sampler2D bf_splat;")
		}
		if uses_op(m.surface, .Variation_Sample) || uses_op(m.surface, .Variation_Normal) {
			emit_variation_helpers(&out, false)
		}
		if uses_op(m.surface, .Noise_2D) || uses_op(m.surface, .Vector_Noise) {
			emit_noise_helpers(&out)
		}
		if uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal) {
			emit_triplanar_helpers(&out, false)
		}
		if uses_surface_helpers(m.surface) {
			emit_surface_helpers(&out, false)
		}
	}

	fmt.sbprintln(&out, "void main() {")
	base := "vec3(0.8)"
	alpha := "1.0"
	temperature := "0.34"
	if m != nil {
		if m.surface.base_colour != nil {
			base = vec3_of(m.surface.base_colour, &expr, samplers, false, &ec)
		}
		if .Unlit in m.features && m.surface.emissive != nil {
			base = vec3_of(m.surface.emissive, &expr, samplers, false, &ec)
		}
		if m.surface.opacity != nil {
			alpha = gen(&expr, m.surface.opacity, samplers, false, &ec)
		}
		if m.surface.temperature != nil {
			temperature = float_of(m.surface.temperature, &expr, samplers, false, "0.34", &ec)
		}
	}
	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 do strings.write_string(&out, stmts)
	fmt.sbprintf(&out, "    vec3 bf_base = %s;\n", base)
	fmt.sbprintf(&out, "    float bf_alpha = %s;\n", alpha)
	fmt.sbprintf(&out, "    float bf_temperature = clamp(%s, 0.0, 1.0);\n", temperature)
	fmt.sbprintln(&out, "    out_colour = vec4(bf_base, bf_alpha);")
	fmt.sbprintln(&out, "    out_temperature = vec4(vec3(bf_temperature), 1.0);")
	fmt.sbprintln(&out, "}")
	return strings.to_string(out)
}

// Terrain_Emit_Info is the shared state the terrain prologue computes.
Terrain_Emit_Info :: struct {
	needs_bindless: bool,
	has_pom:        bool,
}

// emit_terrain_prologue writes everything a terrain fragment shares: extensions,
// the Terrain.vert interface, the push-constant block, bindless fetches, the
// graph helper set and the POM march. `color_output` adds the surface output;
// the depth variant omits it. `normal_inputs` declares v_normal/v_macro_normal:
// only stages linked against Terrain.vert may read them (TerrainShadow.vert
// skips those outputs), so the depth fragment adds them on demand.
@(private = "file")
emit_terrain_prologue :: proc(
	out: ^strings.Builder,
	m: ^Material,
	color_output: bool,
	lighting: bool,
	normal_inputs: bool,
) -> Terrain_Emit_Info {
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil

	needs_bindless := false
	if m != nil {
		for s in m.samplers do if s.bindless != 0 do needs_bindless = true
		// Variation samples through the bindless fetch even before the asset is
		// resolved (an unresolved index emits a neutral literal), so the helper
		// and its bf_texture dependency must exist for the terrain fragment.
		if uses_op(m.surface, .Variation_Sample) || uses_op(m.surface, .Variation_Normal) ||
		   uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal) {
			needs_bindless = true
		}
	}
	// Textured terrain decals always need the bindless sampler set.
	needs_bindless = true

	// POM/SPOM sample a height field and march the surface UV along the view
	// vector. The height function uses explicit-LOD sampling because it is called
	// inside a loop where derivatives are undefined.
	has_pom := m != nil && m.surface.pom != nil
	pom_body := "0.0"
	pom_depth := f32(0.04)
	if has_pom {
		pom_body = float_of(m.surface.pom, &expr, samplers, needs_bindless, "0.0", nil)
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

	fmt.sbprintln(out, "#version 460")
	if lighting {
		// Core.glsl (pulled in by TerrainLighting) enables the required extensions.
		fmt.sbprintln(out, "#extension GL_GOOGLE_include_directive : require")
		fmt.sbprintln(out, "#include \"Includes/Common/TerrainLighting.glsl\"")
	} else {
		fmt.sbprintln(out, "#extension GL_GOOGLE_include_directive : require")
		fmt.sbprintln(out, "#extension GL_EXT_buffer_reference2 : require")
		if needs_bindless do fmt.sbprintln(out, "#extension GL_EXT_nonuniform_qualifier : require")
		fmt.sbprintln(out, "#include \"Includes/Common/Weather.glsl\"")
	}
	fmt.sbprintln(out, "// Generated by Bifrost Shader_Graph for the Terrain bucket pipeline.")
	// The first push-constant slot is the Terrain_Root buffer reference. Declare
	// its full layout so this fragment can sample the micro-decal normal-depth
	// layer exactly like the static Terrain.frag.
	fmt.sbprintln(out, "struct TerrainNode { vec4 gp; vec4 grid; vec4 morph; vec4 page; vec4 weld; };")
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly buffer TerrainHeightBuffer { float data[]; };")
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly buffer TerrainNodeBuffer { TerrainNode data[]; };")
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly buffer TerrainDecalBuffer { uint data[]; };")
	fmt.sbprintln(out, "struct TerrainDecalEntry { vec4 center_rot; vec4 normal_depth; vec4 params; };")
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly buffer TerrainDecalListBuffer { TerrainDecalEntry data[]; };")
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly buffer TerrainSplatBuffer { uint data[]; };")
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly restrict buffer TerrainRootBuffer {")
	fmt.sbprintln(out, "    TerrainHeightBuffer heights;")
	fmt.sbprintln(out, "    TerrainNodeBuffer nodes;")
	fmt.sbprintln(out, "    vec4 mesh;")
	fmt.sbprintln(out, "    TerrainDecalBuffer decals;")
	fmt.sbprintln(out, "    uvec2 pad;")
	fmt.sbprintln(out, "    vec4 decal;")
	fmt.sbprintln(out, "    vec4 bounds;")
	fmt.sbprintln(out, "    vec4 lod;")
	fmt.sbprintln(out, "    vec2 lod2;")
	fmt.sbprintln(out, "    TerrainSplatBuffer splat;")
	fmt.sbprintln(out, "    vec4 splat_info;") // origin.x, origin.z, width, height
	fmt.sbprintln(out, "    vec4 splat_params;") // span, active_layer, layer_count, unused
	fmt.sbprintln(out, "    TerrainDecalListBuffer decal_list;")
	fmt.sbprintln(out, "    uvec2 pad3;")
	fmt.sbprintln(out, "    vec4 decal_list_info;") // x = textured decal count
	fmt.sbprintln(out, "    vec4 lighting;")
	fmt.sbprintln(out, "    vec4 sky_ambient;")
	fmt.sbprintln(out, "    vec4 wind_time;")
	fmt.sbprintln(out, "    FrameContextBuffer frame_global_context_buffer_addr;")
	fmt.sbprintln(out, "    ShadowCascadeBuffer shadow_cascade_buffer_addr;")
	fmt.sbprintln(out, "    uint shadow_pcf_taps;")
	fmt.sbprintln(out, "    uint shadow_enabled;")
	fmt.sbprintln(out, "};")
	if lighting {
		// FrameContextBuffer / ShadowCascadeBuffer types come from TerrainLighting.
	}
	fmt.sbprintln(out, "layout(buffer_reference, std430) readonly restrict buffer TerrainParamsBuffer {")
	fmt.sbprintln(out, "    vec2 eye_xy;")
	fmt.sbprintln(out, "    float eye_z;")
	fmt.sbprintln(out, "    uint debug_view;")
	fmt.sbprintln(out, "    mat4 viewProj;")
	fmt.sbprintln(out, "    vec4 material0;")
	fmt.sbprintln(out, "    vec4 material1;")
	fmt.sbprintln(out, "};")
	fmt.sbprintln(out, "layout(push_constant) uniform PushConstants {")
	fmt.sbprintln(out, "    TerrainRootBuffer terrain;")
	fmt.sbprintln(out, "    TerrainParamsBuffer params;")
	fmt.sbprintln(out, "} pc;")
	// Wind/clock helpers must follow the push-constant declaration: GLSL requires
	// `pc` to be declared before any function body reads it.
	fmt.sbprintln(out, "vec3 bf_world_wind(vec3 world) {")
	fmt.sbprintln(out, "    vec2 w = pc.terrain.wind_time.xy;")
	fmt.sbprintln(out, "    if (dot(w, w) < 1e-8) return vec3(0.0);")
	fmt.sbprintln(out, "    vec2 cell = floor(world.xz / 128.0);")
	fmt.sbprintln(out, "    float h = fract(sin(cell.x * 12.9898 + cell.y * 78.233) * 43758.5453);")
	fmt.sbprintln(out, "    float h2 = fract(sin(cell.x * 39.3467 + cell.y * 11.135) * 24634.6345);")
	fmt.sbprintln(out, "    float ang = atan(w.y, w.x) + (h - 0.5) * 0.6;")
	fmt.sbprintln(out, "    float sp = length(w) * (0.75 + 0.5 * h2);")
	fmt.sbprintln(out, "    return vec3(cos(ang) * sp, 0.0, sin(ang) * sp);")
	fmt.sbprintln(out, "}")
	// Time node in terrain material graphs reads the per-frame animation clock
	// forwarded through the root header (there is no uniform buffer on this path).
	fmt.sbprintln(out, "#define bf_time (pc.terrain.wind_time.z)")
	emit_terrain_decal_helpers(out)
	emit_terrain_splat_helpers(out)

	if has_pom {
		// Declared before the POM sampler so the helper can read them; main sets
		// them from the un-marched world UV (see below).
		fmt.sbprintln(out, "vec2 bf_uv_dx;")
		fmt.sbprintln(out, "vec2 bf_uv_dy;")
	}

	if needs_bindless {
		if !lighting {
			fmt.sbprintln(out, "layout(set = 1, binding = 3) uniform texture2D bfTextures[];")
			fmt.sbprintln(out, "layout(set = 1, binding = 5) uniform texture2DArray bfTextureArrays[];")
			fmt.sbprintln(out, "layout(set = 1, binding = 6) uniform sampler bfSamplers[];")
		}
		fmt.sbprintln(out, "vec4 bf_texture(uint packed, vec2 uv) {")
		fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
		fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
		// Bit 23 marks an atlas entry: bits 0..13 are the atlas slot and bits
		// 14..21 the layer, matching Material.glsl's packing.
		fmt.sbprintln(out, "    if ((bf_ti & 0x00800000u) != 0u) {")
		fmt.sbprintln(out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
		fmt.sbprintln(out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
		fmt.sbprintln(out, "        return texture(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)));")
		fmt.sbprintln(out, "    }")
		fmt.sbprintln(out, "    return texture(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv);")
		fmt.sbprintln(out, "}")
		// Explicit-LOD variant for the POM height march.
		fmt.sbprintln(out, "vec4 bf_texture_lod(uint packed, vec2 uv) {")
		fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
		fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
		fmt.sbprintln(out, "    if ((bf_ti & 0x00800000u) != 0u) {")
		fmt.sbprintln(out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
		fmt.sbprintln(out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
		fmt.sbprintln(out, "        return textureLod(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)), 0.0);")
		fmt.sbprintln(out, "    }")
		fmt.sbprintln(out, "    return textureLod(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv, 0.0);")
		fmt.sbprintln(out, "}")
		// Explicit-gradient variant for the variation tiler: its per-cell UV wraps,
		// so implicit derivatives spike at cell borders and would pick a blurry mip.
		fmt.sbprintln(out, "vec4 bf_texture_grad(uint packed, vec2 uv, vec2 dx, vec2 dy) {")
		fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
		fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
		fmt.sbprintln(out, "    if ((bf_ti & 0x00800000u) != 0u) {")
		fmt.sbprintln(out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
		fmt.sbprintln(out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
		fmt.sbprintln(out, "        return textureGrad(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)), dx, dy);")
		fmt.sbprintln(out, "    }")
		fmt.sbprintln(out, "    return textureGrad(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv, dx, dy);")
		fmt.sbprintln(out, "}")
		if has_pom {
			// POM marches the sample UV per pixel, so implicit derivatives of the
			// marched UV spike where adjacent pixels take different march steps. The
			// hardware then picks a far-too-fine mip and the texture aliases into a
			// moire lattice. Sample surface channels with explicit gradients taken
			// from the un-marched world UV instead, so the mip tracks the real
			// footprint no matter how the march moved the sample.
			fmt.sbprintln(out, "vec4 bf_texture_pom(uint packed, vec2 uv) {")
			fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
			fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
			fmt.sbprintln(out, "    if ((bf_ti & 0x00800000u) != 0u) {")
			fmt.sbprintln(out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
			fmt.sbprintln(out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
			fmt.sbprintln(out, "        return textureGrad(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)), bf_uv_dx, bf_uv_dy);")
			fmt.sbprintln(out, "    }")
			fmt.sbprintln(out, "    return textureGrad(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv, bf_uv_dx, bf_uv_dy);")
			fmt.sbprintln(out, "}")
		}
	}

	if m != nil && (uses_op(m.surface, .Variation_Sample) || uses_op(m.surface, .Variation_Normal)) {
		emit_variation_helpers(out, true)
	}
	if m != nil && (uses_op(m.surface, .Noise_2D) || uses_op(m.surface, .Vector_Noise)) {
		emit_noise_helpers(out)
	}
	if m != nil && (uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal)) {
		emit_triplanar_helpers(out, true)
	}
	if m != nil && uses_surface_helpers(m.surface) {
		emit_surface_helpers(out, true)
	}

	fmt.sbprintln(out, "vec3 terrain_macro_normal(vec3 fine, vec3 macro) {")
	fmt.sbprintln(out, "    vec3 f = dot(fine, fine) > 1e-8 ? normalize(fine) : vec3(0.0, 1.0, 0.0);")
	fmt.sbprintln(out, "    vec3 m = dot(macro, macro) > 1e-8 ? normalize(macro) : f;")
	fmt.sbprintln(out, "    return normalize(mix(f, m, 0.5));")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "layout(location = 0) in vec2 v_uv;")
	fmt.sbprintln(out, "layout(location = 1) in vec3 v_world;")
	if normal_inputs {
		fmt.sbprintln(out, "layout(location = 2) in vec3 v_normal;")
		fmt.sbprintln(out, "layout(location = 4) in vec3 v_macro_normal;")
	}
	if color_output {
		fmt.sbprintln(out, "layout(location = 0) out vec4 out_colour;")
	}

	if has_pom {
		fmt.sbprintln(out, "float bf_height(vec2 bf_pom_uv) {")
		fmt.sbprintf(out, "    float bf_h = %s;\n", pom_body)
		fmt.sbprintln(out, "    return clamp(bf_h, 0.0, 1.0);")
		fmt.sbprintln(out, "}")

		// World-aligned heightfield march: the terrain UV is world XZ, so the
		// parallax offset is the view ray projected onto the ground plane, which keeps
		// the result continuous across chunk seams and LOD boundaries. POM is a
		// close-up effect, so fade it out with view distance: farther out the height
		// is minified, the march taps unrelated texels, and the offset aliases into
		// banding over the landscape. Distance is used instead of a screen-space
		// footprint because per-triangle derivatives step at every triangle edge and
		// that step itself shows up as a lattice.
		fmt.sbprintln(out, "vec2 bf_pom(vec2 bf_pom_start, vec3 bf_pom_eye, vec3 bf_pom_world) {")
		fmt.sbprintln(out, "    vec3 bf_pom_ray = bf_pom_eye - bf_pom_world;")
		fmt.sbprintln(out, "    float bf_pom_distance = length(bf_pom_ray);")
		fmt.sbprintln(out, "    float bf_pom_slope = length(bf_pom_ray.xz) / max(abs(bf_pom_ray.y), 1e-3);")
		fmt.sbprintln(out, "    float bf_pom_fade = (1.0 - smoothstep(24.0, 48.0, bf_pom_distance))")
		fmt.sbprintln(out, "                      * (1.0 - smoothstep(12.0, 40.0, bf_pom_slope));")
		fmt.sbprintln(out, "    if (bf_pom_fade <= 0.0) return bf_pom_start;")
		fmt.sbprintf(out, "    vec2 bf_pom_off = bf_pom_ray.xz / max(abs(bf_pom_ray.y), 0.05) * %.6g * bf_pom_fade;\n", f64(pom_depth))
		fmt.sbprintln(out, "    vec2 bf_pom_uv = bf_pom_start;")
		fmt.sbprintln(out, "    float bf_pom_layer = 0.0;")
		fmt.sbprintln(out, "    for (int bf_pom_i = 0; bf_pom_i < 8; ++bf_pom_i) {")
		fmt.sbprintln(out, "        if (bf_height(bf_pom_uv) <= bf_pom_layer) break;")
		fmt.sbprintln(out, "        bf_pom_layer += 0.125;")
		fmt.sbprintln(out, "        bf_pom_uv = bf_pom_start - bf_pom_off * bf_pom_layer;")
		fmt.sbprintln(out, "    }")
		fmt.sbprintln(out, "    return bf_pom_uv;")
		fmt.sbprintln(out, "}")
	}

	return Terrain_Emit_Info{needs_bindless = needs_bindless, has_pom = has_pom}
}

// pom_rewrite retargets one emitted expression at the POM-marched UV and routes
// its direct texture fetches through bf_texture_pom, which selects the mip with
// explicit gradients of the un-marched world UV instead of the marched UV.
@(private = "file")
pom_rewrite :: proc(s: string) -> string {
	if len(s) == 0 do return s
	out, _ := strings.replace_all(s, "v_uv", "bf_uv", context.temp_allocator)
	out, _ = strings.replace_all(out, "bf_texture(", "bf_texture_pom(", context.temp_allocator)
	return out
}

// emit_terrain_fragment emits a surface fragment that links against the
// renderer's Terrain.vert. It consumes the graph's surface channels with a
// compact GGX term: base colour, metallic, roughness, AO, specular scale,
// tangent-space (or world-space triplanar) normal, anisotropy and emissive.
// Texture samples go through the renderer's bindless arrays (set 1). A connected
// POM/SPOM input marches the surface UV along the view vector; a connected
// opacity mask alpha-tests against the material's cutoff.
emit_terrain_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil
	ec := emit_ctx_make()

	info := emit_terrain_prologue(&out, m, true, true, true)
	needs_bindless := info.needs_bindless
	has_pom := info.has_pom

	fmt.sbprintln(&out, "void main() {")
	// The quadtree tiles a padded square past the authored extent and samples
	// clamped edge heights; discard outside the authored rectangle so the surface
	// stops at the world edge like the static Terrain.frag.
	fmt.sbprintln(&out, "    vec4 bf_bounds = pc.terrain.bounds;")
	fmt.sbprintln(&out, "    if (v_world.x < bf_bounds.x || v_world.z < bf_bounds.y || v_world.x > bf_bounds.z || v_world.z > bf_bounds.w) discard;")
	if has_pom {
		fmt.sbprintln(&out, "    vec2 bf_uv = bf_pom(v_uv, vec3(pc.params.eye_xy, pc.params.eye_z), v_world);")
		// Gradients of the un-marched world UV: the textures are sampled at the
		// marched UV, but mip selection must follow the pixel footprint, not the
		// per-pixel march displacement (which spikes the implicit derivatives and
		// aliases the surface into a lattice at distance).
		fmt.sbprintln(&out, "    bf_uv_dx = dFdx(v_uv);")
		fmt.sbprintln(&out, "    bf_uv_dy = dFdy(v_uv);")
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
	anisotropy := "0.0"
	porosity := "0.0"
	opacity_mask := "1.0"
	if m != nil {
		if m.surface.base_colour != nil {
			base = vec3_of(m.surface.base_colour, &expr, samplers, needs_bindless, &ec)
		}
		if m.surface.opacity != nil {
			alpha = float_of(m.surface.opacity, &expr, samplers, needs_bindless, "1.0", &ec)
		}
		if m.surface.emissive != nil {
			emissive = vec3_of(m.surface.emissive, &expr, samplers, needs_bindless, &ec)
		}
		metallic = float_of(m.surface.metallic, &expr, samplers, needs_bindless, "0.0", &ec)
		roughness = float_of(m.surface.roughness, &expr, samplers, needs_bindless, "0.8", &ec)
		ao = float_of(m.surface.ao, &expr, samplers, needs_bindless, "1.0", &ec)
		specular = float_of(m.surface.specular, &expr, samplers, needs_bindless, "0.5", &ec)
		anisotropy = float_of(m.surface.anisotropy, &expr, samplers, needs_bindless, "0.0", &ec)
		if m.surface.porosity != nil {
			porosity = float_of(m.surface.porosity, &expr, samplers, needs_bindless, "0.0", &ec)
		}
		if m.surface.opacity_mask != nil {
			opacity_mask = float_of(m.surface.opacity_mask, &expr, samplers, needs_bindless, "1.0", &ec)
		}
		if m.surface.normal_tangent != nil {
			normal_tangent = vec3_of(m.surface.normal_tangent, &expr, samplers, needs_bindless, &ec)
		}
	}

	if has_pom {
		// Surface samples read the marched UV, so rewrite the UV input and route the
		// direct fetches through the explicit-gradient sampler. Each channel
		// expression emitted above is rewritten in place.
		base = pom_rewrite(base)
		alpha = pom_rewrite(alpha)
		emissive = pom_rewrite(emissive)
		metallic = pom_rewrite(metallic)
		roughness = pom_rewrite(roughness)
		ao = pom_rewrite(ao)
		specular = pom_rewrite(specular)
		anisotropy = pom_rewrite(anisotropy)
		porosity = pom_rewrite(porosity)
		opacity_mask = pom_rewrite(opacity_mask)
		normal_tangent = pom_rewrite(normal_tangent)
	}

	// Materialised samples go before the surface assignments, after bf_uv so the
	// POM rewrite below can retarget them at the marched UV.
	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 {
		if has_pom do stmts = pom_rewrite(stmts)
		strings.write_string(&out, stmts)
	}

	fmt.sbprintf(&out, "    vec3 bf_base = %s;\n", base)
	fmt.sbprintf(&out, "    float bf_alpha = %s;\n", alpha)
	fmt.sbprintf(&out, "    vec3 bf_emissive = %s;\n", emissive)
	fmt.sbprintf(&out, "    float bf_metallic = clamp(%s, 0.0, 1.0);\n", metallic)
	fmt.sbprintf(&out, "    float bf_roughness = clamp(%s, 0.04, 1.0);\n", roughness)
	fmt.sbprintf(&out, "    float bf_ao = clamp(%s, 0.0, 1.0);\n", ao)
	fmt.sbprintf(&out, "    float bf_specular = max(%s, 0.0);\n", specular)
	fmt.sbprintf(&out, "    float bf_anisotropy = clamp(%s, 0.0, 1.0);\n", anisotropy)
	if m != nil && m.surface.porosity != nil {
		fmt.sbprintf(&out, "    float bf_porosity = clamp(%s, 0.0, 1.0);\n", porosity)
	}
	fmt.sbprintf(&out, "    vec3 bf_nt = %s;\n", normal_tangent)
	if m != nil && .Alpha_Test in m.features {
		// Opacity Mask is a hard alpha test in the opaque terrain pass; the
		// threshold is the output node's Alpha Cutoff (0.5 by default).
		cutoff := m.alpha_cutoff > 0 ? m.alpha_cutoff : 0.5
		fmt.sbprintf(&out, "    if (%s < %.6g) discard;\n", opacity_mask, f64(cutoff))
	}

	// A graph material fully defines the surface, so the prototype world grid that
	// the static Terrain.frag draws is intentionally not emitted here: overlaying
	// it put an obvious lattice across the authored texture.

	unlit := m != nil && .Unlit in m.features
	if unlit {
		fmt.sbprintln(&out, "    vec3 bf_colour = bf_emissive;")
	} else {
	// Tangent frame from screen derivatives: it supplies both the tangent-space
	// normal basis and the direction anisotropic highlights stretch along. The
	// macro normal is applied automatically as part of the terrain base normal.
	fmt.sbprintln(&out, "    vec3 bf_N0 = terrain_macro_normal(v_normal, v_macro_normal);")
	fmt.sbprintln(&out, "    vec3 bf_dp1 = dFdx(v_world);")
	fmt.sbprintln(&out, "    vec3 bf_dp2 = dFdy(v_world);")
	fmt.sbprintln(&out, "    vec2 bf_duv1 = dFdx(v_uv);")
	fmt.sbprintln(&out, "    vec2 bf_duv2 = dFdy(v_uv);")
	fmt.sbprintln(&out, "    vec3 bf_T = bf_dp1 * bf_duv2.y - bf_dp2 * bf_duv1.y;")
	fmt.sbprintln(&out, "    float bf_t_len = length(bf_T);")
	fmt.sbprintln(&out, "    vec3 bf_up = abs(bf_N0.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);")
	fmt.sbprintln(&out, "    bf_T = bf_t_len > 1e-6 ? bf_T / bf_t_len : normalize(cross(bf_up, bf_N0));")
	fmt.sbprintln(&out, "    vec3 bf_B = normalize(cross(bf_N0, bf_T));")
	if m != nil && .Normal_World in m.features {
		// A triplanar normal is already world-space; the TBN would re-rotate it.
		fmt.sbprintln(&out, "    vec3 bf_N = normalize(bf_nt);")
	} else {
		fmt.sbprintln(&out, "    vec3 bf_N = normalize(bf_T * bf_nt.x + bf_B * bf_nt.y + bf_N0 * bf_nt.z);")
	}

	// Geometry debug views for the editor viewport, matching the static
	// Terrain.frag branch so both surfaces respond the same way. Albedo (3) and
	// Unlit (17) keep the gridded base colour.
	fmt.sbprintln(&out, "    uint bf_dbg = pc.params.debug_view;")
	fmt.sbprintln(&out, "    if (bf_dbg != 0u && bf_dbg != 19u) {")
	fmt.sbprintln(&out, "        vec3 bf_dbg_col = bf_base;")
	fmt.sbprintln(&out, "        if (bf_dbg == 1u) bf_dbg_col = vec3(1.0);")
	fmt.sbprintln(&out, "        else if (bf_dbg == 2u) bf_dbg_col = bf_N * 0.5 + 0.5;")
	fmt.sbprintln(&out, "        else if (bf_dbg == 4u) bf_dbg_col = vec3(bf_metallic);")
	fmt.sbprintln(&out, "        else if (bf_dbg == 5u) bf_dbg_col = vec3(bf_roughness);")
	fmt.sbprintln(&out, "        out_colour = vec4(bf_dbg_col, 1.0);")
	fmt.sbprintln(&out, "        return;")
	fmt.sbprintln(&out, "    }")

	// Micro-decal normal-depth layer: perturb shading only, matching the static
	// Terrain.frag. Heights and collision are never touched.
	fmt.sbprintln(&out, "    vec4 bf_decal = bf_decal_sample(v_world.xz);")
	fmt.sbprintln(&out, "    if (bf_decal.a > 0.001) {")
	fmt.sbprintln(&out, "        vec2 bf_dn = bf_decal.rg * 2.0 - 1.0;")
	fmt.sbprintln(&out, "        bf_N = normalize(bf_N + vec3(bf_dn.x, 0.0, bf_dn.y) * bf_decal.a);")
	fmt.sbprintln(&out, "        bf_base *= 1.0 - bf_decal.b * bf_decal.a * 0.25;")
	fmt.sbprintln(&out, "    }")
	// Textured-decals list, matching the prototype Terrain.frag.
	fmt.sbprintln(&out, "    uint bf_dl_count = uint(pc.terrain.decal_list_info.x + 0.5);")
	fmt.sbprintln(&out, "    for (uint bf_di = 0u; bf_di < bf_dl_count; ++bf_di) {")
	fmt.sbprintln(&out, "        TerrainDecalEntry bf_e = pc.terrain.decal_list.data[bf_di];")
	fmt.sbprintln(&out, "        vec2 bf_c = bf_e.center_rot.xy;")
	fmt.sbprintln(&out, "        float bf_r = max(bf_e.center_rot.z, 1e-6);")
	fmt.sbprintln(&out, "        float bf_rot = bf_e.center_rot.w;")
	fmt.sbprintln(&out, "        vec2 bf_d = v_world.xz - bf_c;")
	fmt.sbprintln(&out, "        float bf_cs = cos(bf_rot);")
	fmt.sbprintln(&out, "        float bf_sn = sin(bf_rot);")
	fmt.sbprintln(&out, "        vec2 bf_local = vec2(bf_d.x * bf_cs + bf_d.y * bf_sn, -bf_d.x * bf_sn + bf_d.y * bf_cs) / bf_r;")
	fmt.sbprintln(&out, "        float bf_d2 = dot(bf_local, bf_local);")
	fmt.sbprintln(&out, "        if (bf_d2 >= 1.0) continue;")
	fmt.sbprintln(&out, "        float bf_fall = 1.0 - bf_d2;")
	fmt.sbprintln(&out, "        float bf_sh = clamp(bf_e.params.x, 0.0, 1.0);")
	fmt.sbprintln(&out, "        if (bf_sh > 0.0) bf_fall = pow(bf_fall, 1.0 - 0.85 * bf_sh);")
	fmt.sbprintln(&out, "        bf_fall = bf_fall * bf_fall * (3.0 - 2.0 * bf_fall);")
	fmt.sbprintln(&out, "        float bf_w = clamp(bf_e.normal_depth.w, 0.0, 1.0) * bf_fall;")
	fmt.sbprintln(&out, "        if (bf_w <= 0.0) continue;")
	fmt.sbprintln(&out, "        uint bf_tex = floatBitsToUint(bf_e.params.y);")
	fmt.sbprintln(&out, "        vec4 bf_tx = vec4(1.0, 1.0, 1.0, 1.0);")
	fmt.sbprintln(&out, "        if (bf_tex != 0xFFFFFFFFu) bf_tx = bf_texture(bf_tex, bf_local * 0.5 + 0.5);")
	fmt.sbprintln(&out, "        bf_N = normalize(bf_N + vec3(bf_e.normal_depth.x, 0.0, bf_e.normal_depth.y) * bf_w);")
	fmt.sbprintln(&out, "        bf_base = mix(bf_base, bf_tx.rgb, clamp(bf_w * bf_tx.a, 0.0, 1.0));")
	fmt.sbprintln(&out, "        bf_base *= 1.0 - clamp(bf_e.normal_depth.z, 0.0, 1.0) * bf_w * 0.25;")
	fmt.sbprintln(&out, "    }")

	fmt.sbprintln(&out, "    vec3 bf_V = normalize(vec3(pc.params.eye_xy.x, pc.params.eye_xy.y, pc.params.eye_z) - v_world);")
	fmt.sbprintln(&out, "    float bf_ndv = max(dot(bf_N, bf_V), 1e-4);")
	fmt.sbprintln(&out, "    FrameContextBuffer bf_ctx = pc.terrain.frame_global_context_buffer_addr;")
	fmt.sbprintln(&out, "    float bf_water = bf_weather_surface_response(bf_ctx.data, v_world, bf_N, bf_base, bf_roughness, bf_metallic);")
	fmt.sbprintln(&out, "    vec3 bf_F0 = mix(vec3(0.04 * max(bf_specular, 0.0) * 2.0), bf_base, bf_metallic);")
	fmt.sbprintln(&out, "    ShadowCascadeBuffer bf_scb = pc.terrain.shadow_cascade_buffer_addr;")
	fmt.sbprintln(&out, "    vec3 bf_direct = bf_terrain_direct(bf_ctx, bf_scb, v_world, bf_N, bf_V, bf_ndv, bf_base, bf_F0, bf_metallic, bf_roughness, bf_roughness * bf_roughness, bf_anisotropy, bf_T, bf_B, int(pc.terrain.shadow_pcf_taps), pc.terrain.shadow_enabled != 0u);")
	fmt.sbprintln(&out, "    vec3 bf_ambient, bf_spec_amb;")
	fmt.sbprintln(&out, "    bf_terrain_ambient(bf_ctx, bf_N, bf_V, bf_ndv, bf_base * (1.0 - bf_metallic), bf_F0, bf_roughness, bf_ao, bf_water, bf_ambient, bf_spec_amb);")
	fmt.sbprintln(&out, "    vec3 bf_colour = bf_direct + bf_ambient + bf_spec_amb + bf_emissive;")
	fmt.sbprintln(&out, "    if (bf_dbg == 19u && pc.terrain.splat_info.z > 0.0) {")
	fmt.sbprintln(&out, "        float bf_sid = bf_splat_id(v_world.xz);")
	fmt.sbprintln(&out, "        uint bf_sid_id = uint(bf_sid + 0.5);")
	fmt.sbprintln(&out, "        if (bf_sid_id != 0u) {")
	fmt.sbprintln(&out, "            uint bf_active = uint(pc.terrain.splat_params.y + 0.5);")
	fmt.sbprintln(&out, "            float bf_layers = max(pc.terrain.splat_params.z, 1.0);")
	fmt.sbprintln(&out, "            vec3 bf_ov;")
	fmt.sbprintln(&out, "            if (bf_active > 0u && bf_sid_id == bf_active) {")
	fmt.sbprintln(&out, "                bf_ov = vec3(0.25, 0.85, 0.35);")
	fmt.sbprintln(&out, "            } else {")
	fmt.sbprintln(&out, "                float bf_shade = clamp(float(bf_sid_id - 1u) / max(bf_layers - 2.0, 1.0), 0.0, 1.0);")
	fmt.sbprintln(&out, "                bf_ov = vec3(0.24 + 0.62 * bf_shade);")
	fmt.sbprintln(&out, "            }")
	fmt.sbprintln(&out, "            bf_colour += bf_ov * 0.35;")
	fmt.sbprintln(&out, "        }")
	fmt.sbprintln(&out, "    }")
	}
	fmt.sbprintln(&out, "    out_colour = vec4(bf_colour, bf_alpha);")
	fmt.sbprintln(&out, "}")
	return strings.to_string(out)
}

// emit_terrain_thermal_fragment emits the temperature-only sibling of the
// terrain surface fragment. It shares the Terrain.vert interface and the same
// bounds/alpha-test clipping, but writes the authored Temperature channel to
// the R16 thermal G-buffer instead of shading the surface.
emit_terrain_thermal_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil
	ec := emit_ctx_make()

	info := emit_terrain_prologue(&out, m, true, false, true)
	needs_bindless := info.needs_bindless
	has_pom := info.has_pom

	fmt.sbprintln(&out, "void main() {")
	fmt.sbprintln(&out, "    vec4 bf_bounds = pc.terrain.bounds;")
	fmt.sbprintln(&out, "    if (v_world.x < bf_bounds.x || v_world.z < bf_bounds.y || v_world.x > bf_bounds.z || v_world.z > bf_bounds.w) discard;")
	if has_pom {
		fmt.sbprintln(&out, "    vec2 bf_uv = bf_pom(v_uv, vec3(pc.params.eye_xy, pc.params.eye_z), v_world);")
		fmt.sbprintln(&out, "    bf_uv_dx = dFdx(v_uv);")
		fmt.sbprintln(&out, "    bf_uv_dy = dFdy(v_uv);")
	} else {
		fmt.sbprintln(&out, "    vec2 bf_uv = v_uv;")
	}

	has_temperature := m != nil && m.surface.temperature != nil
	temperature := "0.34"
	if has_temperature {
		temperature = float_of(m.surface.temperature, &expr, samplers, needs_bindless, "0.34", &ec)
	}
	opacity_mask := "1.0"
	if m != nil && .Alpha_Test in m.features && m.surface.opacity_mask != nil {
		opacity_mask = float_of(m.surface.opacity_mask, &expr, samplers, needs_bindless, "1.0", &ec)
	}
	if has_pom {
		temperature = pom_rewrite(temperature)
		opacity_mask = pom_rewrite(opacity_mask)
	}
	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 {
		if has_pom do stmts = pom_rewrite(stmts)
		strings.write_string(&out, stmts)
	}
	if m != nil && .Alpha_Test in m.features {
		cutoff := m.alpha_cutoff > 0 ? m.alpha_cutoff : 0.5
		fmt.sbprintf(&out, "    if (%s < %.6g) discard;\n", opacity_mask, f64(cutoff))
	}
	if has_temperature {
		fmt.sbprintf(&out, "    float bf_temperature = clamp(%s, 0.0, 1.0);\n", temperature)
	} else {
		fmt.sbprintln(&out, "    FrameContextBuffer bf_ctx = pc.terrain.frame_global_context_buffer_addr;")
		fmt.sbprintln(&out, "    float bf_temperature = bf_weather_thermal_surface(")
		fmt.sbprintln(&out, "        bf_ctx.data, normalize(v_normal), 0.20, 0.85, 0.0, 1.0, 0.0);")
	}
	fmt.sbprintln(&out, "    out_colour = vec4(vec3(bf_temperature), 1.0);")
	fmt.sbprintln(&out, "}")
	return strings.to_string(out)
}

// emit_terrain_depth_fragment emits the depth-only sibling of the surface
// fragment. It shares the Terrain.vert interface and the opacity-mask test, but
// writes no colour and runs none of the lighting or normal code, so the Hi-Z
// prepass discards exactly the texels the shading pass discards. It declares
// only the inputs it reads so it also links against TerrainShadow.vert, which
// skips the normal/macro-normal outputs.
emit_terrain_depth_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	body := strings.builder_make(context.temp_allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil
	ec := emit_ctx_make()

	info := emit_terrain_prologue(&out, m, false, false, false)
	needs_bindless := info.needs_bindless
	has_pom := info.has_pom

	fmt.sbprintln(&body, "void main() {")
	fmt.sbprintln(&body, "    vec4 bf_bounds = pc.terrain.bounds;")
	fmt.sbprintln(&body, "    if (v_world.x < bf_bounds.x || v_world.z < bf_bounds.y || v_world.x > bf_bounds.z || v_world.z > bf_bounds.w) discard;")
	if has_pom {
		fmt.sbprintln(&body, "    vec2 bf_uv = bf_pom(v_uv, vec3(pc.params.eye_xy, pc.params.eye_z), v_world);")
		fmt.sbprintln(&body, "    bf_uv_dx = dFdx(v_uv);")
		fmt.sbprintln(&body, "    bf_uv_dy = dFdy(v_uv);")
	} else {
		fmt.sbprintln(&body, "    vec2 bf_uv = v_uv;")
	}

	opacity_mask := "1.0"
	if m != nil && m.surface.opacity_mask != nil {
		opacity_mask = float_of(m.surface.opacity_mask, &expr, samplers, needs_bindless, "1.0", &ec)
	}
	if has_pom {
		opacity_mask = pom_rewrite(opacity_mask)
	}
	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 {
		if has_pom do stmts = pom_rewrite(stmts)
		strings.write_string(&body, stmts)
	}
	if m != nil && .Alpha_Test in m.features {
		cutoff := m.alpha_cutoff > 0 ? m.alpha_cutoff : 0.5
		fmt.sbprintf(&body, "    if (%s < %.6g) discard;\n", opacity_mask, f64(cutoff))
	}
	fmt.sbprintln(&body, "}")
	// An opacity mask driven by surface normals still needs the fine normal input;
	// TerrainShadow.vert stays only for fragments that do not read it.
	body_text := strings.to_string(body)
	if strings.contains(body_text, "v_normal") {
		fmt.sbprintln(&out, "layout(location = 2) in vec3 v_normal;")
	}
	strings.write_string(&out, body_text)
	return strings.to_string(out)
}

@(private = "file")
uses_op :: proc(s: Surface, op: Op) -> bool {
	return expr_has(s.base_colour, op) || expr_has(s.metallic, op) ||
		expr_has(s.ao, op) || expr_has(s.normal_tangent, op) ||
		expr_has(s.specular, op) || expr_has(s.roughness, op) ||
		expr_has(s.porosity, op) ||
		expr_has(s.anisotropy, op) || expr_has(s.pom, op) ||
		expr_has(s.emissive, op) || expr_has(s.opacity, op) ||
		expr_has(s.opacity_mask, op) || expr_has(s.temperature, op) ||
		expr_has(s.subsurface, op)
}

@(private = "file")
expr_has :: proc(e: ^Expr, op: Op) -> bool {
	if e == nil do return false
	if e.op == op do return true
	return expr_has(e.a, op) || expr_has(e.b, op) || expr_has(e.c, op)
}

// ---------------------------------------------------------------------------
// Geometry bucket emission
// ---------------------------------------------------------------------------
//
// A material graph in the Geometry bucket shares the renderer's traditional
// geometry pass: Traditional.vert feeds the fragment and bf_shade_geometry
// (Common/GeometryLighting.glsl) applies the same BRDF, shadows, IBL and SSS as
// the standard Gpu_Material path. The generated fragment only evaluates the
// graph's surface channels.
//
// To keep pipeline count bounded, graphs that flatten to the standard material
// surface (including foliage with subsurface scattering) resolve to a
// precompiled standard variant instead of emitting GLSL; see
// geometry_variant_is_standard and geometry_standard_variant_id.

GEOMETRY_VARIANT_STANDARD :: u32(0)
GEOMETRY_VARIANT_STANDARD_FOLIAGE :: u32(1)

// geometry_variant_is_standard reports whether a lowered Geometry material can
// be drawn by the precompiled standard shader (Traditional.frag) with its
// values in the material buffer. POM/SPOM and triplanar change shader topology
// and need generated GLSL.
geometry_variant_is_standard :: proc(key: Variant_Key) -> bool {
	if key.bucket.domain != .Geometry do return false
	if .POM in key.features || .SPOM in key.features || .Triplanar in key.features {
		return false
	}
	return true
}

// geometry_standard_variant_id selects the precompiled variant id for a
// standard-resolved material. Leaves/subsurface map to the foliage standard
// variant; everything else uses the plain standard material shader.
geometry_standard_variant_id :: proc(key: Variant_Key) -> u32 {
	return (.Subsurface in key.features) ? GEOMETRY_VARIANT_STANDARD_FOLIAGE : GEOMETRY_VARIANT_STANDARD
}

@(private = "file")
emit_bindless_fetch_functions :: proc(out: ^strings.Builder) {
	fmt.sbprintln(out, "vec4 bf_texture(uint packed, vec2 uv) {")
	fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
	fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
	fmt.sbprintln(out, "    if ((bf_ti & 0x00800000u) != 0u) {")
	fmt.sbprintln(out, "        uint bf_atlas = bf_ti & 0x3FFFu;")
	fmt.sbprintln(out, "        uint bf_layer = (bf_ti >> 14u) & 0xFFu;")
	fmt.sbprintln(out, "        return texture(sampler2DArray(bfTextureArrays[nonuniformEXT(bf_atlas)], bfSamplers[nonuniformEXT(bf_si)]), vec3(uv, float(bf_layer)));")
	fmt.sbprintln(out, "    }")
	fmt.sbprintln(out, "    return texture(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec4 bf_texture_lod(uint packed, vec2 uv) {")
	fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
	fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
	fmt.sbprintln(out, "    return textureLod(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv, 0.0);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "vec4 bf_texture_grad(uint packed, vec2 uv, vec2 dx, vec2 dy) {")
	fmt.sbprintln(out, "    uint bf_ti = packed & 0x00FFFFFFu;")
	fmt.sbprintln(out, "    uint bf_si = packed >> 24u;")
	fmt.sbprintln(out, "    return textureGrad(sampler2D(bfTextures[nonuniformEXT(bf_ti)], bfSamplers[nonuniformEXT(bf_si)]), uv, dx, dy);")
	fmt.sbprintln(out, "}")
}

// emit_geometry_fragment emits a Geometry-bucket fragment paired with
// Traditional.vert. It discards identically to the traditional depth prepass
// (hidden / LOD fade / foliage fade / alpha test) and ends in
// bf_shade_geometry so shading matches the standard material path.
emit_geometry_fragment :: proc(m: ^Material, allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	expr := strings.builder_make(context.temp_allocator)
	samplers := m != nil ? m.samplers : nil
	ec := emit_ctx_make()

	needs_bindless := false
	if m != nil {
		for s in m.samplers do if s.bindless != 0 do needs_bindless = true
		if uses_op(m.surface, .Variation_Sample) || uses_op(m.surface, .Variation_Normal) ||
		   uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal) {
			needs_bindless = true
		}
	}
	bindless := needs_bindless

	fmt.sbprintln(&out, "#version 460")
	fmt.sbprintln(&out, "#extension GL_GOOGLE_include_directive : require")
	fmt.sbprintln(&out, "#include \"Includes/Core.glsl\"")
	fmt.sbprintln(&out, "#include \"Includes/Common/Visibility.glsl\"")
	fmt.sbprintln(&out, "#include \"Includes/Common/FrameGlobalContext.glsl\"")
	fmt.sbprintln(&out, "#include \"Includes/Utils/LodFade.glsl\"")
	fmt.sbprintln(&out, "#include \"Includes/Utils/FoliageEdge.glsl\"")
	// Declares the push constants (TraditionalMeshletPassPC), the set-2 static
	// samplers, BRDF/light loop/IBL/SSS and Geometry_Surface.
	fmt.sbprintln(&out, "#include \"Includes/Common/GeometryLighting.glsl\"")
	fmt.sbprintln(&out, "// Generated by Bifrost Shader_Graph for the Geometry bucket.")
	fmt.sbprintln(&out, "layout(location = 0) in vec3 inNormal;")
	fmt.sbprintln(&out, "layout(location = 1) in vec4 inTangent;")
	fmt.sbprintln(&out, "layout(location = 2) in vec2 inUV;")
	fmt.sbprintln(&out, "layout(location = 3) in flat uvec3 inId;")
	fmt.sbprintln(&out, "layout(location = 4) in vec3 inWorldPos;")
	fmt.sbprintln(&out, "layout(location = 5) in flat uint inLodFade;")
	fmt.sbprintln(&out, "layout(location = 6) in float inHidden;")
	fmt.sbprintln(&out, "layout(location = 7) in float inFoliageFade;")
	fmt.sbprintln(&out, "layout(location = 8) in float inFoliageInterior;")
	fmt.sbprintln(&out, "layout(location = 9) flat in uint inFoliageCard;")
	fmt.sbprintln(&out, "layout(location = 0) out vec4 outColor;")

	// Retarget the emitter's terrain-flavoured input names onto the traditional
	// vertex interface. bf_geo_world_normal is the mirrored vertex normal.
	fmt.sbprintln(&out, "#define v_uv inUV")
	fmt.sbprintln(&out, "#define v_world inWorldPos")
	fmt.sbprintln(&out, "vec3 bf_geo_world_normal;")
	fmt.sbprintln(&out, "#define v_normal bf_geo_world_normal")
	fmt.sbprintln(&out, "#define bf_time (pc.frameGlobalContextBufferAddr.data.weatherTime)")
	fmt.sbprintln(&out, "vec3 bf_world_wind(vec3 world) { return vec3(0.0); }")
	fmt.sbprintln(&out, "vec3 bf_geo_camera_pos() {")
	fmt.sbprintln(&out, "    FrameContextBuffer c = pc.frameGlobalContextBufferAddr;")
	fmt.sbprintln(&out, "    uint d = GET_SPARSE_INDEX(c.data.cameraSparseMapBufferAddr, c.data.activeCameraEntity);")
	fmt.sbprintln(&out, "    if (d == INVALID_INDEX) return vec3(0.0);")
	fmt.sbprintln(&out, "    return (c.data.cameraBufferAddr).data[d].eye.xyz;")
	fmt.sbprintln(&out, "}")
	if bindless do emit_bindless_fetch_functions(&out)
	if m != nil {
		if uses_op(m.surface, .Variation_Sample) || uses_op(m.surface, .Variation_Normal) {
			emit_variation_helpers(&out, true)
		}
		if uses_op(m.surface, .Noise_2D) || uses_op(m.surface, .Vector_Noise) {
			emit_noise_helpers(&out)
		}
		if uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal) {
			emit_triplanar_helpers(&out, true)
		}
		if uses_surface_helpers(m.surface) {
			emit_surface_helpers(&out, true, "bf_geo_camera_pos()")
		}
	}

	base := "vec3(0.8)"
	emissive := "vec3(0.0)"
	metallic := "0.0"
	roughness := "0.8"
	ao := "1.0"
	opacity := "1.0"
	porosity := "0.0"
	subsurface := "vec3(0.0)"
	normal_tangent := "vec3(0.0, 0.0, 1.0)"
	if m != nil {
		if m.surface.base_colour != nil {
			base = vec3_of(m.surface.base_colour, &expr, samplers, bindless, &ec)
		}
		if m.surface.emissive != nil {
			emissive = vec3_of(m.surface.emissive, &expr, samplers, bindless, &ec)
		}
		if m.surface.metallic != nil {
			metallic = float_of(m.surface.metallic, &expr, samplers, bindless, "0.0", &ec)
		}
		if m.surface.roughness != nil {
			roughness = float_of(m.surface.roughness, &expr, samplers, bindless, "0.8", &ec)
		}
		if m.surface.porosity != nil {
			porosity = float_of(m.surface.porosity, &expr, samplers, bindless, "0.0", &ec)
		}
		if m.surface.ao != nil {
			ao = float_of(m.surface.ao, &expr, samplers, bindless, "1.0", &ec)
		}
		if m.surface.opacity != nil {
			opacity = float_of(m.surface.opacity, &expr, samplers, bindless, "1.0", &ec)
		}
		if m.surface.subsurface != nil {
			subsurface = vec3_of(m.surface.subsurface, &expr, samplers, bindless, &ec)
		}
		if m.surface.normal_tangent != nil {
			normal_tangent = vec3_of(m.surface.normal_tangent, &expr, samplers, bindless, &ec)
		}
	}

	transparent := m != nil && m.bucket.material_class == .Transparent
	alpha_test := m != nil && .Alpha_Test in m.features
	normal_map := m != nil && .Normal_Map in m.features
	normal_world := m != nil && .Normal_World in m.features
	unlit := m != nil && .Unlit in m.features

	fmt.sbprintln(&out, "void main() {")
	fmt.sbprintln(&out, "    if (inHidden > 0.0) discard;")
	fmt.sbprintln(&out, "    if (bf_lod_fade_discard(inLodFade, gl_FragCoord.xy)) discard;")
	fmt.sbprintln(&out, "    float bf_foliage_fade = inFoliageFade;")
	fmt.sbprintln(&out, "    if (inFoliageCard != 0u) bf_foliage_fade *= bf_foliage_grazing_fade(inWorldPos, bf_geo_camera_pos());")
	fmt.sbprintln(&out, "    if (bf_foliage_fade_discard(bf_foliage_fade, inWorldPos)) discard;")
	if transparent {
		fmt.sbprintln(&out, "    if (pc.materialRenderType != 2u) discard;")
	} else {
		fmt.sbprintln(&out, "    if (pc.materialRenderType == 2u) discard;")
	}
	fmt.sbprintln(&out, "    bf_geo_world_normal = normalize(inNormal);")
	fmt.sbprintln(&out, "    if (gl_FrontFacing && inFoliageCard == 0u) bf_geo_world_normal = -bf_geo_world_normal;")
	fmt.sbprintln(&out, "    vec2 bf_uv = inUV;")

	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 do strings.write_string(&out, stmts)
	fmt.sbprintf(&out, "    vec3 bf_base = %s;\n", base)
	fmt.sbprintf(&out, "    vec3 bf_emissive = %s;\n", emissive)
	fmt.sbprintf(&out, "    float bf_alpha = %s;\n", opacity)
	fmt.sbprintf(&out, "    float bf_metallic = clamp(%s, 0.0, 1.0);\n", metallic)
	fmt.sbprintf(&out, "    float bf_roughness = clamp(%s, 0.045, 1.0);\n", roughness)
	fmt.sbprintf(&out, "    float bf_ao = clamp(%s, 0.0, 1.0);\n", ao)
	if m != nil && m.surface.porosity != nil {
		fmt.sbprintf(&out, "    float bf_porosity = clamp(%s, 0.0, 1.0);\n", porosity)
	}
	fmt.sbprintf(&out, "    vec3 bf_subsurface = %s;\n", subsurface)
	if alpha_test {
		cutoff := m.alpha_cutoff > 0 ? m.alpha_cutoff : 0.5
		fmt.sbprintln(&out, "    bool bf_a2c = (pc.shadingFlags & BF_SHADING_ALPHA_TO_COVERAGE) != 0u;")
		fmt.sbprintln(&out, "    if (bf_a2c) { if (bf_alpha <= 0.0) discard; } else {")
		fmt.sbprintf(&out, "        if (bf_alpha < %.6g) discard;\n", f64(cutoff))
		fmt.sbprintln(&out, "    }")
	} else {
		fmt.sbprintln(&out, "    bool bf_a2c = false;")
	}
	if normal_world {
		fmt.sbprintf(&out, "    vec3 bf_N = normalize(%s);\n", normal_tangent)
	} else if normal_map {
		fmt.sbprintf(&out, "    vec3 bf_nt = %s;\n", normal_tangent)
		fmt.sbprintln(&out, "    vec3 bf_T, bf_B;")
		fmt.sbprintln(&out, "    build_tbn(bf_geo_world_normal, inTangent, bf_T, bf_B);")
		fmt.sbprintln(&out, "    vec3 bf_N = normalize(bf_T * bf_nt.x + bf_B * bf_nt.y + bf_geo_world_normal * bf_nt.z);")
	} else {
		fmt.sbprintln(&out, "    vec3 bf_N = bf_geo_world_normal;")
	}
	if unlit {
		fmt.sbprintln(&out, "    vec3 bf_lit_base = vec3(0.0);")
		fmt.sbprintln(&out, "    vec3 bf_lit_emissive = bf_emissive + bf_base;")
	} else {
		fmt.sbprintln(&out, "    vec3 bf_lit_base = bf_base;")
		fmt.sbprintln(&out, "    vec3 bf_lit_emissive = bf_emissive;")
	}
	fmt.sbprintln(&out, "    Geometry_Surface bf_s;")
	fmt.sbprintln(&out, "    bf_s.base_colour = bf_lit_base;")
	fmt.sbprintln(&out, "    bf_s.normal = bf_N;")
	fmt.sbprintln(&out, "    bf_s.emissive = bf_lit_emissive;")
	fmt.sbprintln(&out, "    bf_s.subsurface = bf_subsurface;")
	fmt.sbprintln(&out, "    bf_s.metallic = bf_metallic;")
	fmt.sbprintln(&out, "    bf_s.roughness = bf_roughness;")
	fmt.sbprintln(&out, "    bf_s.ao = bf_ao;")
	fmt.sbprintln(&out, "    bf_s.opacity = bf_alpha;")
	if transparent {
		fmt.sbprintln(&out, "    bf_s.transparent = true;")
	} else {
		fmt.sbprintln(&out, "    bf_s.transparent = false;")
	}
	fmt.sbprintln(&out, "    bf_s.alpha_to_coverage = bf_a2c;")
	if normal_map {
		fmt.sbprintln(&out, "    bf_s.has_normal_map = true;")
	} else {
		fmt.sbprintln(&out, "    bf_s.has_normal_map = false;")
	}
	fmt.sbprintln(&out, "    bf_s.interior_shadow = clamp(inFoliageInterior, 0.0, 1.0);")
	fmt.sbprintln(&out, "    bf_s.lod = UNPACK_VISIBILITY_LOD(inId.z);")
	fmt.sbprintln(&out, "    outColor = bf_shade_geometry(inWorldPos, bf_s);")
	fmt.sbprintln(&out, "}")
	return strings.to_string(out)
}
