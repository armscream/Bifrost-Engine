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
	case .Texture_Sample, .Splat_Map, .Variation_Sample, .Variation_Normal,
	     .Noise_2D, .Triplanar_Sample, .Triplanar_Normal:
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
			b, "%s(%s, %s, %.6g, %.6g, %.6g, %d)",
			fn, access, uv, f64(e.f[0]), f64(e.f[1]), f64(e.f[2]), int(e.component),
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
		return fmt.sbprintf(
			b, "%s(%s, %s, %s, %.6g)", fn, access, world, normal, f64(e.f[0]),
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

// emit_variation_helpers declares the texture-variation sampling functions.
// The bindless flavour fetches through bf_texture(uint, uv); the classic
// flavour takes a sampler2D. Both expose bf_var_sample/bf_var_normal, so the
// expression emitter is backend-agnostic.
@(private = "file")
emit_variation_helpers :: proc(out: ^strings.Builder, bindless: bool) {
	sig := bindless ? "uint t" : "sampler2D t"
	fetch := bindless ? "bf_texture(t, uv)" : "texture(t, uv)"
	fmt.sbprintln(out, "vec2 bf_var_hash2(vec2 p) {")
	fmt.sbprintln(out, "    p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));")
	fmt.sbprintln(out, "    return fract(sin(p) * 43758.5453);")
	fmt.sbprintln(out, "}")
	fmt.sbprint(out, "vec4 bf_var_fetch(", sig, ", vec2 uv) { return ", fetch, "; }\n", sep = "")
	fmt.sbprint(out, "vec3 bf_var_normal_fetch(", sig, ", vec2 uv, float ca, float sa) {\n", sep = "")
	fmt.sbprintln(out, "    vec3 n = bf_var_fetch(t, uv).xyz * 2.0 - 1.0;")
	fmt.sbprintln(out, "    n.xy = mat2(ca, -sa, sa, ca) * n.xy;")
	fmt.sbprintln(out, "    return n;")
	fmt.sbprintln(out, "}")

	// mode: 0 off, 1 bombing (offset), 2 stochastic (offset + rotate), 3 macro.
	fmt.sbprint(
		out, "vec4 bf_var_sample(", sig,
		", vec2 uv, float cells, float strength, float seed, int mode) {\n",
		sep = "",
	)
	fmt.sbprintln(out, "    if (mode <= 0) return bf_var_fetch(t, uv);")
	fmt.sbprintln(out, "    float n = max(cells, 1.0);")
	fmt.sbprintln(out, "    float s = clamp(strength, 0.0, 1.0);")
	fmt.sbprintln(out, "    if (mode == 3) {")
	fmt.sbprintln(out, "        float a = 0.6, ca = cos(a), sa = sin(a);")
	fmt.sbprintln(out, "        vec2 uv2 = mat2(ca, sa, -sa, ca) * uv * 0.371 + vec2(seed * 0.137, seed * 0.271);")
	fmt.sbprintln(out, "        return mix(bf_var_fetch(t, uv), bf_var_fetch(t, uv2), s * 0.5);")
	fmt.sbprintln(out, "    }")
	fmt.sbprintln(out, "    vec2 p = uv * n;")
	fmt.sbprintln(out, "    vec2 base = floor(p);")
	fmt.sbprintln(out, "    vec2 f = fract(p);")
	fmt.sbprintln(out, "    vec4 acc = vec4(0.0);")
	fmt.sbprintln(out, "    float wsum = 0.0;")
	fmt.sbprintln(out, "    for (int y = 0; y < 2; ++y) {")
	fmt.sbprintln(out, "        for (int x = 0; x < 2; ++x) {")
	fmt.sbprintln(out, "            vec2 corner = vec2(float(x), float(y));")
	fmt.sbprintln(out, "            vec2 r = bf_var_hash2(base + corner + seed * 7.13);")
	fmt.sbprintln(out, "            float w = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);")
	fmt.sbprintln(out, "            w = max(w, 1e-4);")
	fmt.sbprintln(out, "            vec2 local = f - corner + (r - 0.5) * s;")
	fmt.sbprintln(out, "            if (mode >= 2) {")
	fmt.sbprintln(out, "                float ang = r.x * 6.2831853;")
	fmt.sbprintln(out, "                float ca = cos(ang), sa = sin(ang);")
	fmt.sbprintln(out, "                local = mat2(ca, sa, -sa, ca) * local;")
	fmt.sbprintln(out, "            }")
	fmt.sbprintln(out, "            vec2 suv = (base + corner + local) / n;")
	fmt.sbprintln(out, "            acc += bf_var_fetch(t, suv) * w;")
	fmt.sbprintln(out, "            wsum += w;")
	fmt.sbprintln(out, "        }")
	fmt.sbprintln(out, "    }")
	fmt.sbprintln(out, "    return acc / max(wsum, 1e-5);")
	fmt.sbprintln(out, "}")

	fmt.sbprint(
		out, "vec3 bf_var_normal(", sig,
		", vec2 uv, float cells, float strength, float seed, int mode) {\n",
		sep = "",
	)
	fmt.sbprintln(out, "    if (mode <= 0) return bf_var_normal_fetch(t, uv, 1.0, 0.0);")
	fmt.sbprintln(out, "    float n = max(cells, 1.0);")
	fmt.sbprintln(out, "    float s = clamp(strength, 0.0, 1.0);")
	fmt.sbprintln(out, "    if (mode == 3) {")
	fmt.sbprintln(out, "        float a = 0.6, ca = cos(a), sa = sin(a);")
	fmt.sbprintln(out, "        vec2 uv2 = mat2(ca, sa, -sa, ca) * uv * 0.371 + vec2(seed * 0.137, seed * 0.271);")
	fmt.sbprintln(out, "        vec3 n0 = bf_var_normal_fetch(t, uv, 1.0, 0.0);")
	fmt.sbprintln(out, "        vec3 n1 = bf_var_normal_fetch(t, uv2, ca, sa);")
	fmt.sbprintln(out, "        return normalize(mix(n0, n1, s * 0.5) + vec3(0.0, 0.0, 1e-4));")
	fmt.sbprintln(out, "    }")
	fmt.sbprintln(out, "    vec2 p = uv * n;")
	fmt.sbprintln(out, "    vec2 base = floor(p);")
	fmt.sbprintln(out, "    vec2 f = fract(p);")
	fmt.sbprintln(out, "    vec3 acc = vec3(0.0);")
	fmt.sbprintln(out, "    float wsum = 0.0;")
	fmt.sbprintln(out, "    for (int y = 0; y < 2; ++y) {")
	fmt.sbprintln(out, "        for (int x = 0; x < 2; ++x) {")
	fmt.sbprintln(out, "            vec2 corner = vec2(float(x), float(y));")
	fmt.sbprintln(out, "            vec2 r = bf_var_hash2(base + corner + seed * 7.13);")
	fmt.sbprintln(out, "            float w = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);")
	fmt.sbprintln(out, "            w = max(w, 1e-4);")
	fmt.sbprintln(out, "            vec2 local = f - corner + (r - 0.5) * s;")
	fmt.sbprintln(out, "            float ca = 1.0, sa = 0.0;")
	fmt.sbprintln(out, "            if (mode >= 2) {")
	fmt.sbprintln(out, "                float ang = r.x * 6.2831853;")
	fmt.sbprintln(out, "                ca = cos(ang); sa = sin(ang);")
	fmt.sbprintln(out, "                local = mat2(ca, sa, -sa, ca) * local;")
	fmt.sbprintln(out, "            }")
	fmt.sbprintln(out, "            vec2 suv = (base + corner + local) / n;")
	fmt.sbprintln(out, "            acc += bf_var_normal_fetch(t, suv, ca, sa) * w;")
	fmt.sbprintln(out, "            wsum += w;")
	fmt.sbprintln(out, "        }")
	fmt.sbprintln(out, "    }")
	fmt.sbprintln(out, "    return normalize(acc / max(wsum, 1e-5) + vec3(0.0, 0.0, 1e-4));")
	fmt.sbprintln(out, "}")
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

// emit_surface_helpers declares the curvature mask and the view-distance helper.
// The distance body differs per emitter: only the terrain fragment has the eye
// push constant, so the classic fragment degrades it to zero.
@(private = "file")
emit_surface_helpers :: proc(out: ^strings.Builder, has_eye: bool) {
	fmt.sbprintln(out, "float bf_curvature(vec3 n) {")
	fmt.sbprintln(out, "    vec3 nn = normalize(n);")
	fmt.sbprintln(out, "    return clamp(length(dFdx(nn)) + length(dFdy(nn)), 0.0, 1.0);")
	fmt.sbprintln(out, "}")
	fmt.sbprintln(out, "float bf_view_distance(vec3 world) {")
	if has_eye {
		fmt.sbprintln(out, "    return length(world - vec3(pc.eye_xy, pc.eye_z));")
	} else {
		fmt.sbprintln(out, "    return 0.0;")
	}
	fmt.sbprintln(out, "}")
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
	fmt.sbprintln(&out, "uniform float bf_time;")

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
		if uses_op(m.surface, .Noise_2D) {
			emit_noise_helpers(&out)
		}
		if uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal) {
			emit_triplanar_helpers(&out, false)
		}
		if uses_op(m.surface, .Curvature) || uses_op(m.surface, .View_Distance) {
			emit_surface_helpers(&out, false)
		}
	}

	fmt.sbprintln(&out, "void main() {")
	base := "vec3(0.8)"
	alpha := "1.0"
	if m != nil {
		if m.surface.base_colour != nil {
			base = vec3_of(m.surface.base_colour, &expr, samplers, false, &ec)
		}
		if m.surface.opacity != nil {
			alpha = gen(&expr, m.surface.opacity, samplers, false, &ec)
		}
	}
	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 do strings.write_string(&out, stmts)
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
	ec := emit_ctx_make()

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

	fmt.sbprintln(&out, "#version 460")
	fmt.sbprintln(&out, "#extension GL_EXT_buffer_reference2 : require")
	if needs_bindless do fmt.sbprintln(&out, "#extension GL_EXT_nonuniform_qualifier : require")
	fmt.sbprintln(&out, "// Generated by Bifrost Shader_Graph for the Terrain bucket pipeline.")
	// The first push-constant slot is the Terrain_Root buffer reference. Declare
	// its full layout so this fragment can sample the micro-decal normal-depth
	// layer exactly like the static Terrain.frag.
	fmt.sbprintln(&out, "struct TerrainNode { vec4 gp; vec4 grid; vec4 morph; vec4 page; };")
	fmt.sbprintln(&out, "layout(buffer_reference, std430) readonly buffer TerrainHeightBuffer { float data[]; };")
	fmt.sbprintln(&out, "layout(buffer_reference, std430) readonly buffer TerrainNodeBuffer { TerrainNode data[]; };")
	fmt.sbprintln(&out, "layout(buffer_reference, std430) readonly buffer TerrainDecalBuffer { uint data[]; };")
	fmt.sbprintln(&out, "layout(buffer_reference, std430) readonly restrict buffer TerrainRootBuffer {")
	fmt.sbprintln(&out, "    TerrainHeightBuffer heights;")
	fmt.sbprintln(&out, "    TerrainNodeBuffer nodes;")
	fmt.sbprintln(&out, "    vec4 mesh;")
	fmt.sbprintln(&out, "    TerrainDecalBuffer decals;")
	fmt.sbprintln(&out, "    uvec2 pad;")
	fmt.sbprintln(&out, "    vec4 decal;")
	fmt.sbprintln(&out, "    vec4 bounds;")
	fmt.sbprintln(&out, "};")
	fmt.sbprintln(&out, "layout(push_constant) uniform PushConstants {")
	fmt.sbprintln(&out, "    TerrainRootBuffer terrain;")
	fmt.sbprintln(&out, "    vec2 eye_xy;")
	fmt.sbprintln(&out, "    mat4 viewProj;")
	fmt.sbprintln(&out, "    uint vertexCount;")
	fmt.sbprintln(&out, "    float eye_z;")
	fmt.sbprintln(&out, "    uvec2 pad2;") // x = terrain debug view ordinal
	fmt.sbprintln(&out, "    vec4 material0;") // xyz base colour, w grid spacing
	fmt.sbprintln(&out, "    vec4 material1;") // x grid strength, yzw sun direction
	fmt.sbprintln(&out, "} pc;")
	emit_terrain_decal_helpers(&out)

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

	if m != nil && (uses_op(m.surface, .Variation_Sample) || uses_op(m.surface, .Variation_Normal)) {
		emit_variation_helpers(&out, true)
	}
	if m != nil && uses_op(m.surface, .Noise_2D) {
		emit_noise_helpers(&out)
	}
	if m != nil && (uses_op(m.surface, .Triplanar_Sample) || uses_op(m.surface, .Triplanar_Normal)) {
		emit_triplanar_helpers(&out, true)
	}
	if m != nil && (uses_op(m.surface, .Curvature) || uses_op(m.surface, .View_Distance)) {
		emit_surface_helpers(&out, true)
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

		// World-aligned heightfield march: the terrain UV is world XZ, so the
		// parallax offset is the view ray projected onto the ground plane. Using
		// world position alone (no screen-space derivatives) keeps the result
		// continuous across chunk seams and LOD boundaries.
		fmt.sbprintln(&out, "vec2 bf_pom(vec2 bf_pom_start, vec3 bf_pom_eye, vec3 bf_pom_world) {")
		fmt.sbprintln(&out, "    vec3 bf_pom_ray = bf_pom_eye - bf_pom_world;")
		fmt.sbprintf(&out, "    vec2 bf_pom_off = bf_pom_ray.xz / max(abs(bf_pom_ray.y), 0.05) * %.6g;\n", f64(pom_depth))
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
	// Clip the clipmap surface to the authored world rectangle, matching the
	// static Terrain.frag so generated materials stop at the authored extent too.
	fmt.sbprintln(&out, "    vec4 bf_bounds = pc.terrain.bounds;")
	fmt.sbprintln(&out, "    if (v_world.x < bf_bounds.x || v_world.z < bf_bounds.y ||")
	fmt.sbprintln(&out, "        v_world.x > bf_bounds.z || v_world.z > bf_bounds.w) discard;")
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
		if m.surface.normal_tangent != nil {
			normal_tangent = vec3_of(m.surface.normal_tangent, &expr, samplers, needs_bindless, &ec)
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

	// Materialised samples go before the surface assignments, after bf_uv so the
	// POM rewrite below can retarget them at the marched UV.
	stmts := strings.to_string(ec.statements)
	if len(stmts) > 0 {
		if has_pom do stmts, _ = strings.replace_all(stmts, "v_uv", "bf_uv", context.temp_allocator)
		strings.write_string(&out, stmts)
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

	// Micro-decal normal-depth layer: perturb shading only, matching the static
	// Terrain.frag. Heights and collision are never touched.
	fmt.sbprintln(&out, "    vec4 bf_decal = bf_decal_sample(v_world.xz);")
	fmt.sbprintln(&out, "    if (bf_decal.a > 0.001) {")
	fmt.sbprintln(&out, "        vec2 bf_dn = bf_decal.rg * 2.0 - 1.0;")
	fmt.sbprintln(&out, "        bf_N = normalize(bf_N + vec3(bf_dn.x, 0.0, bf_dn.y) * bf_decal.a);")
	fmt.sbprintln(&out, "        bf_base *= 1.0 - bf_decal.b * bf_decal.a * 0.25;")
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
