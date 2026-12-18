// Engine/src/Shared/Shader_Graph/ir.odin
//
// A renderer-independent material-graph IR shared by the editor (graph -> GLSL)
// and the importer (GLSL -> graph). It is a small typed expression tree plus the
// bucket/feature key that selects the shader variant.
//
// Design goals:
//   - One source of truth for both directions (emit and import agree on `Expr`).
//   - Values are data (constants/samplers); only topology/features choose a
//     shader variant, so materials in the same bucket+feature set share a
//     pipeline.
//   - `Custom` carries source the importer could not decompose, so a real
//     shader is never rejected outright.
package shader_graph

import "base:runtime"
import "core:mem/virtual"
import "core:strings"

Value_Type :: enum u8 {
	F32,
	Vec2,
	Vec3,
	Vec4,
}

// Domain/Material_Class/Cull mirror the renderer's Render_Bucket_Key axes that a
// material graph may choose. The variant key is (bucket, features); material
// values are not part of it.
Domain :: enum u8 {
	Terrain,
	Geometry,
	Water,
	Custom,
}

Material_Class :: enum u8 {
	Opaque,
	Transparent,
}

Cull :: enum u8 {
	Back,
	None,
}

Bucket :: struct {
	domain:         Domain,
	material_class: Material_Class,
	cull:           Cull,
}

// Feature bits change shader *topology*. Everything else is a value.
// New bits are appended so existing pipeline keys keep their indices.
Feature :: enum u8 {
	Normal_Map,
	Emissive,
	Alpha_Test,
	Alpha_Blend,
	POM,
	SPOM,
	Splat,
	Atlas,
	Virtual_Texture,
	Triplanar,
	Normal_World,
}

Features :: bit_set[Feature]

// Op is the closed set the emitter and parser share.
Op :: enum u8 {
	// Literals: value in `f`.
	F32,
	Vec2,
	Vec3,
	Vec4,

	// Surface inputs.
	UV,
	World_Pos,
	Time,
	Normal,
	Terrain_Height,
	Terrain_Slope,

	// Textures. `sampler` indexes the material's sampler list.
	Texture_Sample,
	Splat_Map,
	// Splat layer mask. `a` is the world XZ sample, `component` the layer id.
	Splat_Layer,

	// Texture variation. One variant samples the texture through a repetition-
	// breaking algorithm and returns the blended sample; the other returns the
	// tangent normal with each tap's rotation undone, so a normal map tiles with
	// the colour. `component` is the algorithm (0 off, 1 cells, 2 stochastic,
	// 3 domain warp); `f` carries {cells, strength, seed, grid}, grid 0 = square,
	// 1 = triangular hex lattice.
	Variation_Sample,
	Variation_Normal,

	// Procedural value noise (fBm). `a` is the position, `f[0]` the frequency,
	// `f[1]` the seed, `component` the octave count. Returns 0..1.
	Noise_2D,

	// Triplanar projection for steep surfaces. `a` is the world position, `b` the
	// world normal, `sampler` the texture and `f[0]` the scale. The normal variant
	// blends the three tangent-space normals into world space.
	Triplanar_Sample,
	Triplanar_Normal,

	// Surface measurements. Both return 0..1.
	View_Distance, // `a` = world position; metres from the terrain eye
	Curvature,     // `a` = world normal; screen-space cavity approximation

	// Arithmetic.
	Add,
	Sub,
	Mul,
	Div,
	Lerp,
	Clamp,
	Smoothstep,
	One_Minus,
	Pow,
	Sqrt,
	Abs,
	Min,
	Max,
	Dot,
	Cross,
	Normalize,
	Sin,
	Cos,
	Fract,
	Floor,

	// Vector shaping.
	Split,   // `component` selects one channel of `a`
	Swizzle, // `text` is the swizzle suffix (.xyz etc.)
	Compose, // vecN from scalars a,b,c

	// Fallback for source the importer could not decompose.
	Custom, // `text` is a GLSL expression
}

Expr :: struct {
	op:        Op,
	type:      Value_Type,
	a, b, c:   ^Expr,
	f:         [4]f32,
	component: u8,
	sampler:   u16,
	text:      string,
}

Surface :: struct {
	base_colour:    ^Expr,
	metallic:       ^Expr,
	ao:             ^Expr,
	normal_tangent: ^Expr,
	specular:       ^Expr,
	roughness:      ^Expr,
	anisotropy:     ^Expr,
	pom:            ^Expr,
	emissive:       ^Expr,
	opacity:        ^Expr,
	opacity_mask:   ^Expr,
	// Authored thermal signature, normalised 0..1 (0 = ambient/cold, 1 = hot).
	temperature:    ^Expr,
}

// Sampler is one texture slot a generated shader binds.
Sampler :: struct {
	path:   string, // cooked .btex path, borrowed
	linear: bool,
	repeat: bool,
	// bindless packs the texture-array index in the low 24 bits and the
	// sampler-array index in the high byte (GPU_Texture.bindless_index). Zero
	// means the caller has not resolved the asset yet.
	bindless: u32,
}

Material :: struct {
	bucket:   Bucket,
	features: Features,
	surface:  Surface,
	samplers: []Sampler,
	// pom_depth is the parallax depth in surface units (metres for terrain).
	// Zero uses the emitter default; the graph's POM input supplies the height.
	pom_depth: f32,
	// alpha_cutoff is the opacity-mask discard threshold. Zero uses the emitter
	// default (0.5); only materials with the Alpha_Test feature use it.
	alpha_cutoff: f32,
}

// Variant_Key is the pipeline-sharing key: materials with equal keys share one
// compiled shader; their differing values live in the material buffer.
Variant_Key :: struct {
	bucket:   Bucket,
	features: Features,
}

variant_key :: proc(m: ^Material) -> Variant_Key {
	if m == nil do return {}
	return Variant_Key{bucket = m.bucket, features = m.features}
}

// Builder allocates the IR tree and its strings from one arena.
Builder :: struct {
	arena:  virtual.Arena,
	alloc:  runtime.Allocator,
	errors: [dynamic]string,
}

builder_init :: proc(b: ^Builder) {
	_ = virtual.arena_init_growing(&b.arena)
	b.alloc = virtual.arena_allocator(&b.arena)
	b.errors = make([dynamic]string, 0, 4, b.alloc)
}

builder_destroy :: proc(b: ^Builder) {
	if b == nil do return
	delete(b.errors)
	virtual.arena_destroy(&b.arena)
	b^ = {}
}

builder_own :: proc(b: ^Builder, s: string) -> string {
	return strings.clone(s, b.alloc)
}

builder_error :: proc(b: ^Builder, message: string) {
	append(&b.errors, builder_own(b, message))
}

@(private = "file")
bnode :: proc(b: ^Builder, e: Expr) -> ^Expr {
	p := new(Expr, b.alloc)
	p^ = e
	return p
}

val :: proc(b: ^Builder, type: Value_Type, v: [4]f32) -> ^Expr {
	op := Op.F32
	switch type {
	case .F32:  op = .F32
	case .Vec2: op = .Vec2
	case .Vec3: op = .Vec3
	case .Vec4: op = .Vec4
	}
	return bnode(b, Expr{op = op, type = type, f = v})
}

f32_expr :: proc(b: ^Builder, v: f32) -> ^Expr {
	return val(b, .F32, {v, 0, 0, 0})
}

vec3_expr :: proc(b: ^Builder, x, y, z: f32) -> ^Expr {
	return val(b, .Vec3, {x, y, z, 0})
}

input :: proc(b: ^Builder, op: Op) -> ^Expr {
	return bnode(b, Expr{op = op, type = op_result_type(op, nil, nil, nil)})
}

unary :: proc(b: ^Builder, op: Op, a: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = op, type = op_result_type(op, a, nil, nil), a = a})
}

binary :: proc(b: ^Builder, op: Op, a, rhs: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = op, type = op_result_type(op, a, rhs, nil), a = a, b = rhs})
}

ternary :: proc(b: ^Builder, op: Op, a, b2, c: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = op, type = op_result_type(op, a, b2, c), a = a, b = b2, c = c})
}

split :: proc(b: ^Builder, a: ^Expr, component: u8) -> ^Expr {
	return bnode(b, Expr{op = .Split, type = .F32, a = a, component = component})
}

swizzle :: proc(b: ^Builder, a: ^Expr, text: string) -> ^Expr {
	n := u8(len(text))
	t := Value_Type.F32
	switch n {
	case 2: t = .Vec2
	case 3: t = .Vec3
	case 4: t = .Vec4
	}
	return bnode(b, Expr{op = .Swizzle, type = t, a = a, text = builder_own(b, text)})
}

texture_sample :: proc(b: ^Builder, sampler: u16, uv: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = .Texture_Sample, type = .Vec4, a = uv, sampler = sampler})
}

// variation_sample samples `sampler` at `uv` with the repetition-breaking
// algorithm `algorithm` (see Variation_Algorithm).
variation_sample :: proc(
	b: ^Builder,
	sampler: u16,
	uv: ^Expr,
	algorithm: u8,
	cells, strength, seed: f32,
	grid: u8 = 0,
) -> ^Expr {
	return bnode(b, Expr{
		op = .Variation_Sample, type = .Vec4, a = uv, sampler = sampler,
		component = algorithm, f = {cells, strength, seed, f32(grid)},
	})
}

// variation_normal is variation_sample for a tangent-space normal map: every tap
// rotates its sampled normal back by that tap's UV rotation so the blended
// normal matches the blended colour.
variation_normal :: proc(
	b: ^Builder,
	sampler: u16,
	uv: ^Expr,
	algorithm: u8,
	cells, strength, seed: f32,
	grid: u8 = 0,
) -> ^Expr {
	return bnode(b, Expr{
		op = .Variation_Normal, type = .Vec3, a = uv, sampler = sampler,
		component = algorithm, f = {cells, strength, seed, f32(grid)},
	})
}

// noise_2d is fractal value noise in 0..1 for macro variation and masks.
noise_2d :: proc(b: ^Builder, position: ^Expr, frequency, seed: f32, octaves: u8 = 1) -> ^Expr {
	o := octaves
	if o == 0 do o = 1
	return bnode(b, Expr{
		op = .Noise_2D, type = .F32, a = position, component = o,
		f = {frequency, seed, 0, 0},
	})
}

// triplanar_sample projects one texture along the world axes and blends by the
// normal, so cliffs and steep slopes do not stretch. World space drives the UVs;
// `scale` (world units) is an expression so a sampler's Scale pin can feed it.
triplanar_sample :: proc(b: ^Builder, sampler: u16, world, normal, scale: ^Expr) -> ^Expr {
	return bnode(b, Expr{
		op = .Triplanar_Sample, type = .Vec4, a = world, b = normal, c = scale, sampler = sampler,
	})
}

triplanar_normal :: proc(b: ^Builder, sampler: u16, world, normal, scale: ^Expr) -> ^Expr {
	return bnode(b, Expr{
		op = .Triplanar_Normal, type = .Vec3, a = world, b = normal, c = scale, sampler = sampler,
	})
}

view_distance :: proc(b: ^Builder, world: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = .View_Distance, type = .F32, a = world})
}

curvature :: proc(b: ^Builder, normal: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = .Curvature, type = .F32, a = normal})
}

splat_sample :: proc(b: ^Builder, uv: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = .Splat_Map, type = .Vec4, a = uv})
}

splat_layer :: proc(b: ^Builder, uv: ^Expr, layer: u8) -> ^Expr {
	return bnode(b, Expr{op = .Splat_Layer, type = .F32, a = uv, component = layer})
}

compose :: proc(b: ^Builder, a, b2, c: ^Expr) -> ^Expr {
	return bnode(b, Expr{op = .Compose, type = op_result_type(.Compose, a, b2, c), a = a, b = b2, c = c})
}

custom :: proc(b: ^Builder, text: string, type: Value_Type = .F32) -> ^Expr {
	return bnode(b, Expr{op = .Custom, type = type, text = builder_own(b, text)})
}

component_char :: proc(i: int) -> u8 {
	switch i {
	case 0: return 'x'
	case 1: return 'y'
	case 2: return 'z'
	case 3: return 'w'
	}
	return 'x'
}

// op_result_type validates a graph before emission and lets the importer infer
// types bottom-up.
op_result_type :: proc(op: Op, a, b2, c: ^Expr) -> Value_Type {
	switch op {
	case .F32, .Terrain_Height, .Terrain_Slope, .Time, .Dot, .Split, .Noise_2D, .View_Distance, .Curvature, .Splat_Layer:
		return .F32
	case .Vec2:
		return .Vec2
	case .Vec3:
		return .Vec3
	case .Vec4:
		return .Vec4
	case .UV:
		return .Vec2
	case .World_Pos, .Normal, .Normalize, .Cross, .Variation_Normal, .Triplanar_Normal:
		return .Vec3
	case .Texture_Sample, .Splat_Map, .Custom, .Variation_Sample, .Triplanar_Sample:
		return .Vec4
	case .Swizzle:
		n := 0
		if a != nil do n = len(a.text)
		switch n {
		case 2: return .Vec2
		case 3: return .Vec3
		case 4: return .Vec4
		}
		return .F32
	case .Compose:
		if c != nil do return .Vec3
		if b2 != nil do return .Vec2
		return .F32
	case .Add, .Sub, .Mul, .Div, .Lerp, .Clamp, .Smoothstep, .One_Minus,
	     .Pow, .Sqrt, .Abs, .Min, .Max, .Sin, .Cos, .Fract, .Floor:
		if a != nil && a.type != .F32 do return a.type
		if b2 != nil && b2.type != .F32 do return b2.type
		return .F32
	}
	return .F32
}
