// Engine/src/Shared/Shader_Graph/parse.odin
//
// Best-effort GLSL -> material-graph IR. It parses the common expression subset
// used by material surface functions (arithmetic, mix/clamp/smoothstep, dot,
// normalize, constructors, swizzles, texture()) and maps it onto `Op`. Anything
// it cannot decompose is preserved as a `Custom` node carrying the source, so a
// real shader is imported losslessly enough to display; a diagnostic explains
// what stayed custom.
package shader_graph

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

Tok_Kind :: enum u8 {
	Eof,
	Number,
	Ident,
	Punct,
}

Token :: struct {
	kind:   Tok_Kind,
	text:   string,
	num:    f32,
	offset: int,
}

@(private = "file")
tokenize :: proc(src: string, allocator := context.temp_allocator) -> []Token {
	tokens := make([dynamic]Token, 0, 32, allocator)
	i := 0
	for i < len(src) {
		c := src[i]
		switch {
		case c == ' ' || c == '\t' || c == '\r' || c == '\n':
			i += 1
		case c == '/' && i + 1 < len(src) && src[i + 1] == '/':
			for i < len(src) && src[i] != '\n' do i += 1
		case c == '/' && i + 1 < len(src) && src[i + 1] == '*':
			i += 2
			for i + 1 < len(src) && !(src[i] == '*' && src[i + 1] == '/') do i += 1
			if i + 1 < len(src) do i += 2
		case c >= '0' && c <= '9' || (c == '.' && i + 1 < len(src) && src[i + 1] >= '0' && src[i + 1] <= '9'):
			start := i
			for i < len(src) && (src[i] >= '0' && src[i] <= '9' || src[i] == '.') do i += 1
			if i < len(src) && (src[i] == 'e' || src[i] == 'E') {
				i += 1
				if i < len(src) && (src[i] == '+' || src[i] == '-') do i += 1
				for i < len(src) && src[i] >= '0' && src[i] <= '9' do i += 1
			}
			if i < len(src) && (src[i] == 'f' || src[i] == 'F') do i += 1
			text := src[start:i]
			mantissa := text
			if len(mantissa) > 0 && (mantissa[len(mantissa) - 1] == 'f' || mantissa[len(mantissa) - 1] == 'F') {
				mantissa = mantissa[:len(mantissa) - 1]
			}
			v, _ := strconv.parse_f32(mantissa)
			append(&tokens, Token{kind = .Number, text = text, num = v, offset = start})
		case c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_':
			start := i
			for i < len(src) && (src[i] >= 'a' && src[i] <= 'z' || src[i] >= 'A' && src[i] <= 'Z' || src[i] >= '0' && src[i] <= '9' || src[i] == '_') do i += 1
			append(&tokens, Token{kind = .Ident, text = src[start:i], offset = start})
		case:
			append(&tokens, Token{kind = .Punct, text = src[i:i + 1], offset = i})
			i += 1
		}
	}
	append(&tokens, Token{kind = .Eof, offset = len(src)})
	return tokens[:]
}

Parser :: struct {
	tokens:   []Token,
	pos:      int,
	b:        ^Builder,
	samplers: ^[dynamic]Sampler,
	failed:   bool,
	// src is the complete source the tokens came from (which may be a larger
	// shader than the expression), and base_offset is where the token stream
	// starts inside it. Diagnostics report line:column in src.
	src:         string,
	base_offset: int,
}

@(private = "file")
p_peek :: proc(p: ^Parser) -> Token {
	if p.pos >= len(p.tokens) do return Token{kind = .Eof}
	return p.tokens[p.pos]
}

@(private = "file")
p_next :: proc(p: ^Parser) -> Token {
	t := p_peek(p)
	if p.pos < len(p.tokens) do p.pos += 1
	return t
}

@(private = "file")
p_is_punct :: proc(p: ^Parser, s: string) -> bool {
	t := p_peek(p)
	return t.kind == .Punct && t.text == s
}

@(private = "file")
p_accept :: proc(p: ^Parser, s: string) -> bool {
	if p_is_punct(p, s) {
		p.pos += 1
		return true
	}
	return false
}

@(private = "file")
source_line_col :: proc(src: string, offset: int) -> (line, col: int) {
	line, col = 1, 1
	for i in 0 ..< min(offset, len(src)) {
		if src[i] == '\n' {
			line += 1
			col = 1
		} else {
			col += 1
		}
	}
	return
}

@(private = "file")
p_fail :: proc(p: ^Parser, message: string) {
	p_fail_token(p, p_peek(p), message)
}

@(private = "file")
p_fail_token :: proc(p: ^Parser, tok: Token, message: string) {
	if !p.failed {
		line, col := source_line_col(p.src, p.base_offset + tok.offset)
		builder_error(p.b, fmt.tprintf("%s at line %d:%d", message, line, col))
	}
	p.failed = true
}

// parse_expr_tokens parses one GLSL expression. `full_src` and `base_offset`
// locate the expression inside a larger shader so diagnostics report the real
// line and column; they default to the expression itself.
parse_expr_tokens :: proc(
	src: string,
	b: ^Builder,
	samplers: ^[dynamic]Sampler,
	full_src := "",
	base_offset := 0,
) -> ^Expr {
	tokens := tokenize(src)
	p := Parser {
		tokens      = tokens,
		b           = b,
		samplers    = samplers,
		src         = len(full_src) > 0 ? full_src : src,
		base_offset = base_offset,
	}
	e := p_add(&p)
	if !p.failed && p_peek(&p).kind != .Eof {
		p_fail(&p, fmt.tprintf("unparsed input at %q", p_peek(&p).text))
	}
	if p.failed {
		return custom(b, strings.trim_space(src), .Vec4)
	}
	return e
}

@(private = "file")
p_add :: proc(p: ^Parser) -> ^Expr {
	left := p_mul(p)
	for {
		if p_accept(p, "+") {
			right := p_mul(p)
			left = binary(p.b, .Add, left, right)
		} else if p_accept(p, "-") {
			right := p_mul(p)
			left = binary(p.b, .Sub, left, right)
		} else {
			break
		}
	}
	return left
}

@(private = "file")
p_mul :: proc(p: ^Parser) -> ^Expr {
	left := p_unary(p)
	for {
		if p_accept(p, "*") {
			right := p_unary(p)
			left = binary(p.b, .Mul, left, right)
		} else if p_accept(p, "/") {
			right := p_unary(p)
			left = binary(p.b, .Div, left, right)
		} else {
			break
		}
	}
	return left
}

@(private = "file")
p_unary :: proc(p: ^Parser) -> ^Expr {
	if p_accept(p, "-") {
		return binary(p.b, .Sub, f32_expr(p.b, 0), p_unary(p))
	}
	if p_accept(p, "+") {
		return p_unary(p)
	}
	return p_postfix(p)
}

@(private = "file")
p_postfix :: proc(p: ^Parser) -> ^Expr {
	e := p_primary(p)
	for p_accept(p, ".") {
		t := p_next(p)
		if t.kind != .Ident {
			p_fail_token(p, t, "expected a swizzle after '.'")
			return e
		}
		s := normalize_swizzle(t.text)
		if len(s) == 1 {
			e = split(p.b, e, u8(index_of_component(s[0])))
		} else {
			e = swizzle(p.b, e, s)
		}
	}
	return e
}

@(private = "file")
p_primary :: proc(p: ^Parser) -> ^Expr {
	t := p_next(p)
	switch t.kind {
	case .Number:
		return f32_expr(p.b, t.num)
	case .Ident:
		if p_accept(p, "(") {
			return p_call(p, t.text)
		}
		return ident_expr(p, t.text)
	case .Punct:
		if t.text == "(" {
			e := p_add(p)
			if !p_accept(p, ")") do p_fail(p, "missing ')'")
			return e
		}
	case .Eof:
	}
	p_fail_token(p, t, fmt.tprintf("unexpected token %q", t.text))
	return f32_expr(p.b, 0)
}

@(private = "file")
p_call :: proc(p: ^Parser, name: string) -> ^Expr {
	b := p.b

	// texture(sampler, uv) needs its sampler as a bare name.
	if name == "texture" || name == "texture2D" {
		st := p_next(p)
		if st.kind != .Ident {
			p_fail_token(p, st, "expected a sampler name in texture()")
			return custom(b, "texture()", .Vec4)
		}
		_ = p_accept(p, ",")
		uv := p_add(p)
		if !p_accept(p, ")") do p_fail(p, "missing ')' after texture()")
		idx := intern_sampler(p.samplers, st.text, b)
		return texture_sample(b, idx, uv)
	}
	if name == "splat" || name == "splat_map" || name == "SplatMap" {
		uv := p_add(p)
		if !p_accept(p, ")") do p_fail(p, "missing ')' after splat()")
		return splat_sample(b, uv)
	}
	if name == "splat_layer" {
		uv := p_add(p)
		if !p_accept(p, ",") do p_fail(p, "splat_layer needs a layer id")
		layer_expr := p_add(p)
		if !p_accept(p, ")") do p_fail(p, "missing ')' after splat_layer()")
		layer := u8(0)
		if layer_expr != nil && layer_expr.op == .F32 {
			layer = u8(clamp(int(math.round(f64(layer_expr.f[0]))), 0, 255))
		}
		return splat_layer(b, uv, layer)
	}

	// Generic call: parse every argument.
	args := make([dynamic]^Expr, 0, 4, b.alloc)
	for !p.failed && !p_is_punct(p, ")") {
		append(&args, p_add(p))
		if !p_accept(p, ",") do break
	}
	if !p_accept(p, ")") do p_fail(p, "missing ')' in call")

	switch name {
	case "vec2", "vec3", "vec4":
		return make_vector(p, name, args[:])
	case "mix", "lerp":
		if len(args) >= 3 do return ternary(b, .Lerp, args[0], args[1], args[2])
	case "clamp":
		if len(args) >= 3 do return ternary(b, .Clamp, args[0], args[1], args[2])
	case "smoothstep":
		if len(args) >= 3 do return ternary(b, .Smoothstep, args[0], args[1], args[2])
	case "pow":
		if len(args) >= 2 do return binary(b, .Pow, args[0], args[1])
	case "min":
		if len(args) >= 2 do return binary(b, .Min, args[0], args[1])
	case "max":
		if len(args) >= 2 do return binary(b, .Max, args[0], args[1])
	case "dot":
		if len(args) >= 2 do return binary(b, .Dot, args[0], args[1])
	case "cross":
		if len(args) >= 2 do return binary(b, .Cross, args[0], args[1])
	case "normalize":
		if len(args) >= 1 do return unary(b, .Normalize, args[0])
	case "sqrt":
		if len(args) >= 1 do return unary(b, .Sqrt, args[0])
	case "abs":
		if len(args) >= 1 do return unary(b, .Abs, args[0])
	case "sin":
		if len(args) >= 1 do return unary(b, .Sin, args[0])
	case "cos":
		if len(args) >= 1 do return unary(b, .Cos, args[0])
	case "fract":
		if len(args) >= 1 do return unary(b, .Fract, args[0])
	case "floor":
		if len(args) >= 1 do return unary(b, .Floor, args[0])
	}
	// Unknown call: keep the source verbatim so nothing is lost.
	builder_error(b, fmt.tprintf("kept %s(...) as Custom", name))
	text := fmt.tprintf("%s(%s)", name, join_exprs(args[:]))
	return custom(b, text, .Vec4)
}

@(private = "file")
join_exprs :: proc(args: []^Expr) -> string {
	b := strings.builder_make(context.temp_allocator)
	for a, i in args {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, expr_source(a))
	}
	return strings.to_string(b)
}

// expr_source is a compact human-readable rendering used only for Custom text.
expr_source :: proc(e: ^Expr) -> string {
	if e == nil do return "0"
	#partial switch e.op {
	case .F32: return fmt.tprintf("%g", f64(e.f[0]))
	case .UV: return "uv"
	case .World_Pos: return "world"
	case .Normal: return "normal"
	case .Time: return "time"
	case .Wind: return "wind()"
	case .Terrain_Height: return "terrain_height"
	case .Terrain_Slope: return "terrain_slope"
	case .Texture_Sample: return "texture()"
	case .Splat_Map: return "splat()"
	case .Splat_Layer: return fmt.tprintf("splat_layer(%s, %d)", expr_source(e.a), int(e.component))
	case .Split: return fmt.tprintf("(%s).%c", expr_source(e.a), component_char(int(e.component)))
	case .Swizzle: return fmt.tprintf("(%s).%s", expr_source(e.a), e.text)
	case .Custom: return e.text
	case .Add: return fmt.tprintf("(%s + %s)", expr_source(e.a), expr_source(e.b))
	case .Sub: return fmt.tprintf("(%s - %s)", expr_source(e.a), expr_source(e.b))
	case .Mul: return fmt.tprintf("(%s * %s)", expr_source(e.a), expr_source(e.b))
	case .Div: return fmt.tprintf("(%s / %s)", expr_source(e.a), expr_source(e.b))
	}
	return "expr"
}

@(private = "file")
make_vector :: proc(p: ^Parser, name: string, args: []^Expr) -> ^Expr {
	b := p.b
	if all_literal(args) {
		f: [4]f32
		for a, i in args {
			if i < 4 do f[i] = a.f[0]
		}
		switch name {
		case "vec2": return val(b, .Vec2, f)
		case "vec3": return val(b, .Vec3, f)
		case "vec4": return val(b, .Vec4, f)
		}
	}
	switch name {
	case "vec2":
		if len(args) == 2 do return compose(b, args[0], args[1], nil)
	case "vec3":
		if len(args) == 3 do return compose(b, args[0], args[1], args[2])
	case "vec4":
		if len(args) == 4 {
			// Compose only carries three operands; keep the call as Custom.
			builder_error(b, "kept vec4(...) as Custom")
			return custom(b, fmt.tprintf("vec4(%s)", join_exprs(args)), .Vec4)
		}
	}
	builder_error(b, fmt.tprintf("kept %s(...) as Custom", name))
	return custom(b, fmt.tprintf("%s(%s)", name, join_exprs(args)), .Vec4)
}

@(private = "file")
all_literal :: proc(args: []^Expr) -> bool {
	for a in args {
		if a == nil || a.op != .F32 do return false
	}
	return len(args) > 0
}

@(private = "file")
ident_expr :: proc(p: ^Parser, name: string) -> ^Expr {
	b := p.b
	switch name {
	case "uv", "v_uv", "texcoord", "texcoord0", "uv0", "UV":
		return input(b, .UV)
	case "world", "v_world", "world_pos", "worldpos", "position", "pos":
		return input(b, .World_Pos)
	case "normal", "v_normal", "n":
		return input(b, .Normal)
	case "time", "bf_time", "_time", "t":
		return input(b, .Time)
	case "wind", "world_wind", "bf_wind", "bf_world_wind":
		return input(b, .Wind)
	case "terrain_height", "height":
		return input(b, .Terrain_Height)
	case "terrain_slope", "slope":
		return input(b, .Terrain_Slope)
	}
	builder_error(b, fmt.tprintf("kept identifier %q as Custom", name))
	return custom(b, name, .F32)
}

@(private = "file")
index_of_component :: proc(c: u8) -> int {
	switch c {
	case 'x', 'r': return 0
	case 'y', 'g': return 1
	case 'z', 'b': return 2
	case 'w', 'a': return 3
	}
	return 0
}

@(private = "file")
normalize_swizzle :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for c in s {
		switch c {
		case 'r': strings.write_byte(&b, 'x')
		case 'g': strings.write_byte(&b, 'y')
		case 'b': strings.write_byte(&b, 'z')
		case 'a': strings.write_byte(&b, 'w')
		case: strings.write_byte(&b, u8(c))
		}
	}
	return strings.to_string(b)
}

@(private = "file")
intern_sampler :: proc(samplers: ^[dynamic]Sampler, name: string, b: ^Builder) -> u16 {
	for s, i in samplers {
		if s.path == name do return u16(i)
	}
	append(samplers, Sampler{path = name, linear = true, repeat = true})
	return u16(len(samplers) - 1)
}

// find_surface_expr returns the expression text of the first `return <expr>;`
// or `out_colour = <expr>;` style assignment, plus its byte offset in `src` so a
// parse diagnostic can report the shader's line and column. It is intentionally
// forgiving.
@(private = "file")
leading_space :: proc(s: string) -> int {
	i := 0
	for i < len(s) && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n') do i += 1
	return i
}

find_surface_expr :: proc(src: string) -> (expr: string, offset: int, ok: bool) {
	lower := strings.to_lower(src, context.temp_allocator)
	if idx := strings.index(lower, "return "); idx >= 0 {
		start := idx + len("return ")
		if end := strings.index_byte(src[start:], ';'); end >= 0 {
			raw := src[start:start + end]
			lead := leading_space(raw)
			return raw[lead:], start + lead, true
		}
	}
	keys := [7]string{"out_colour", "out_color", "outcolor", "outcolour", "fragcolor", "frag_colour", "frag_color"}
	for key in keys {
		if idx := strings.index(lower, key); idx >= 0 {
			rest := lower[idx + len(key):]
			if eq := strings.index_byte(rest, '='); eq >= 0 {
				start := idx + len(key) + eq + 1
				if end := strings.index_byte(src[start:], ';'); end >= 0 {
					raw := src[start:start + end]
					lead := leading_space(raw)
					return raw[lead:], start + lead, true
				}
			}
		}
	}
	return "", 0, false
}

// import_fragment maps a GLSL source to a Material. It never fails: a source it
// cannot decompose becomes a single Custom base-colour node plus diagnostics.
import_fragment :: proc(src: string, b: ^Builder, samplers: ^[dynamic]Sampler) -> Material {
	m: Material
	m.bucket = Bucket{domain = .Custom, material_class = .Opaque, cull = .Back}
	expr_text, expr_offset, found := find_surface_expr(src)
	if !found {
		builder_error(b, "no return/output expression found; imported whole source as Custom")
		m.surface.base_colour = custom(b, strings.trim_space(src), .Vec4)
		return m
	}
	m.surface.base_colour = parse_expr_tokens(expr_text, b, samplers, src, expr_offset)
	return m
}
