// Engine/src/Shared/Shader_Graph/tests.odin
package shader_graph

import "core:strings"
import "core:testing"

@(test)
test_emit_produces_a_valid_fragment_shape :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	uv := input(&b, .UV)
	uvo := split(&b, uv, 0)
	a := vec3_expr(&b, 0.1, 0.2, 0.3)
	bb := vec3_expr(&b, 1, 1, 1)
	base := ternary(&b, .Lerp, a, bb, uvo)

	m := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .Back},
		features = {.Splat},
		surface  = {base_colour = base, opacity = f32_expr(&b, 1)},
	}
	glsl := emit_fragment(&m)
	defer delete(glsl)

	testing.expect(t, strings.contains(glsl, "#version 460"))
	testing.expect(t, strings.contains(glsl, "void main()"))
	testing.expect(t, strings.contains(glsl, "mix("))
	testing.expect(t, strings.contains(glsl, "bf_splat"))
}

// The terrain fragment must link against the renderer's Terrain.vert: same
// push-constant block and the v_uv/v_world/v_normal -> out_colour interface.
@(test)
test_emit_terrain_fragment_matches_pipeline_interface :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := Material {
		bucket  = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface = {base_colour = vec3_expr(&b, 0.9, 0.85, 0.6)},
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expect(t, strings.contains(glsl, "#version 460"))
	testing.expect(t, strings.contains(glsl, "layout(push_constant)"))
	testing.expect(t, strings.contains(glsl, "layout(location = 0) in vec2 v_uv"))
	testing.expect(t, strings.contains(glsl, "layout(location = 2) in vec3 v_normal"))
	testing.expect(t, strings.contains(glsl, "layout(location = 4) in vec3 v_macro_normal"))
	testing.expect(t, strings.contains(glsl, "terrain_macro_normal(v_normal, v_macro_normal)"))
	testing.expect(t, strings.contains(glsl, "layout(location = 0) out vec4 out_colour"))
	testing.expect(t, strings.contains(glsl, "vec3(0.9"))
	// A value-only material needs no descriptor set.
	testing.expect(t, !strings.contains(glsl, "uniform sampler2D"))
}

// Generated terrain surfaces share the renderer's resolved key light, sky
// ambient and macro wind field (plus the animation clock) through the root
// header rather than a per-frame uniform buffer.
@(test)
test_emit_terrain_fragment_lighting_and_wind :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := Material {
		bucket  = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface = {base_colour = input(&b, .Wind)},
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expect(t, strings.contains(glsl, "vec3 bf_world_wind(vec3 world)"))
	testing.expect(t, strings.contains(glsl, "bf_world_wind(v_world)"))
	testing.expect(t, strings.contains(glsl, "bf_terrain_direct(bf_ctx, bf_scb, v_world"))
	testing.expect(t, strings.contains(glsl, "bf_terrain_ambient(bf_ctx"))
	testing.expect(t, strings.contains(glsl, "#include \"Includes/Common/TerrainLighting.glsl\""))
	testing.expect(t, strings.contains(glsl, "#define bf_time (pc.terrain.wind_time.z)"))
	// Emitted helpers read `pc`, so the push constant block must precede them.
	pc_at := strings.index(glsl, "layout(push_constant) uniform PushConstants {")
	wind_at := strings.index(glsl, "vec3 bf_world_wind(vec3 world)")
	time_at := strings.index(glsl, "#define bf_time (pc.terrain.wind_time.z)")
	testing.expect(t, pc_at >= 0 && wind_at > pc_at, "bf_world_wind must follow the push-constant block")
	testing.expect(t, time_at > pc_at, "bf_time must follow the push-constant block")
	// Ground snow/wetness response must run before lighting so it tunes albedo
	// and roughness for both the graph material and the prototype surface.
	weather_at := strings.index(glsl, "float bf_water = bf_weather_surface_response(bf_ctx.data, v_world, bf_N, bf_base, bf_roughness, bf_metallic)")
	direct_at := strings.index(glsl, "bf_terrain_direct(bf_ctx")
	testing.expect(t, weather_at > pc_at, "bf_weather_surface_response must follow the push-constant block")
	testing.expect(t, weather_at >= 0 && direct_at > weather_at, "weather response must precede direct lighting")
}


// A graph terrain material must sample the same micro-decal normal-depth layer as
// the static surface, so footprints/tracks show with either pipeline.
@(test)
test_emit_terrain_fragment_samples_micro_decals :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := Material {
		bucket  = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface = {base_colour = vec3_expr(&b, 0.7, 0.7, 0.6)},
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expect(t, strings.contains(glsl, "TerrainRootBuffer terrain;"))
	testing.expect(t, !strings.contains(glsl, "TerrainVertexBuffer vertices;"))
	testing.expect(t, strings.contains(glsl, "pc.terrain.decals.data"))
	testing.expect(t, strings.contains(glsl, "bf_decal = bf_decal_sample(v_world.xz)"))
	testing.expect(t, strings.contains(glsl, "bf_N = normalize(bf_N + vec3(bf_dn.x, 0.0, bf_dn.y)"))
}

@(test)
test_emit_terrain_fragment_applies_emissive_and_guards_normals :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := Material {
		bucket  = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface = {
			base_colour = vec3_expr(&b, 0.4, 0.5, 0.6),
			emissive    = vec3_expr(&b, 0.1, 0.2, 0.3),
		},
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expectf(t, strings.contains(glsl, "bf_emissive = vec3(0.1"), "glsl:\n%s", glsl)
	testing.expect(t, strings.contains(glsl, "vec3 bf_N"))
	testing.expect(t, strings.contains(glsl, "bf_terrain_direct(bf_ctx"))
	testing.expect(t, strings.contains(glsl, "bf_V = normalize"))
}

// A resolved sampler packs texture/sampler indices and samples the bindless
// arrays; the generated shader must not fall back to a loose sampler uniform.
@(test)
test_emit_terrain_fragment_uses_bindless_samplers :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 1, b.alloc)
	append(&samplers, Sampler {
		path     = builder_own(&b, "import/textures/grass.btex"),
		linear   = true,
		repeat   = true,
		bindless = (2 << 24) | 7,
	})
	m := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface  = {base_colour = texture_sample(&b, 0, input(&b, .UV))},
		samplers = samplers[:],
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expectf(t, strings.contains(glsl, "bf_texture(uint("), "glsl:\n%s", glsl)
	testing.expect(t, strings.contains(glsl, "#include \"Includes/Common/TerrainLighting.glsl\""))
	testing.expect(t, !strings.contains(glsl, "uniform sampler2D bf_sampler"))
}

// Texture variation re-samples a bindless texture through the emitted helper and
// carries a matching rotated-normal variant, so colour and normal maps stay
// aligned. The helpers must be emitted before main() or the shader will not
// compile.
build_variation_material :: proc(b: ^Builder) -> Material {
	samplers := make([dynamic]Sampler, 0, 1, b.alloc)
	append(&samplers, Sampler {
		path     = builder_own(b, "import/textures/rock.btex"),
		linear   = true,
		repeat   = true,
		bindless = (1 << 24) | 3,
	})
	uv := input(b, .UV)
	return Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface  = {
			base_colour    = variation_sample(b, 0, uv, 1, 8, 0.5, 0),
			normal_tangent = variation_normal(b, 0, uv, 2, 8, 0.5, 0),
			roughness      = noise_2d(b, uv, 0.05, 0, 3),
		},
		samplers = samplers[:],
	}
}

@(test)
test_emit_variation_and_noise_helpers :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := build_variation_material(&b)
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expectf(t, strings.contains(glsl, "vec4 bf_var_sample(uint t,"), "glsl:\n%s", glsl)
	testing.expect(t, strings.contains(glsl, "vec3 bf_var_normal(uint t,"))
	testing.expect(t, strings.contains(glsl, "bf_var_sample(uint("))
	testing.expect(t, strings.contains(glsl, "bf_var_normal(uint("))
	testing.expect(t, strings.contains(glsl, "bf_var_hash2"))
	testing.expect(t, strings.contains(glsl, "bf_noise_fbm("))
	testing.expect(t, strings.contains(glsl, "float bf_noise_value"))
	// Helpers are declared ahead of main(), which is where they are called.
	help := strings.index(glsl, "vec4 bf_var_sample(uint t,")
	main := strings.index(glsl, "void main()")
	testing.expect(t, help >= 0 && main > help, "helpers must precede main")
}

// The hex topology must reach the emitted call and reuse the same helper set, so
// a graph author can switch lattices without a second node type.
@(test)
test_emit_variation_hex_lattice :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 1, b.alloc)
	append(&samplers, Sampler {
		path     = builder_own(&b, "import/textures/rock.btex"),
		linear   = true,
		repeat   = true,
		bindless = (1 << 24) | 3,
	})
	uv := input(&b, .UV)
	m := Material {
		bucket  = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface = {
			base_colour    = variation_sample(&b, 0, uv, 2, 8, 0.5, 0, 1),
			normal_tangent = variation_normal(&b, 0, uv, 2, 8, 0.5, 0, 1),
		},
		samplers = samplers[:],
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expectf(t, strings.contains(glsl, "bf_var_sample(uint("), "glsl:\n%s", glsl)
	testing.expect(t, strings.contains(glsl, "bf_var_normal(uint("))
	// The lattice id is the last argument; hex is 1.
	testing.expectf(t, strings.contains(glsl, "8, 0.5, 0, 2, 1)"), "glsl:\n%s", glsl)
	// Both lattices share one helper set.
	testing.expect(t, strings.contains(glsl, "float bf_var_tap("))
	testing.expect(t, strings.contains(glsl, "float bf_var_noise("))
}

// The depth-only sibling must keep the Terrain.vert interface and the
// opacity-mask discard, but declare no colour output and no inputs it does not
// read (TerrainShadow.vert does not write v_normal/v_macro_normal).
@(test)
test_emit_terrain_depth_fragment_matches_alpha_test :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 1, b.alloc)
	append(&samplers, Sampler {
		path     = builder_own(&b, "import/textures/rock.btex"),
		linear   = true,
		repeat   = true,
		bindless = (1 << 24) | 3,
	})
	sample := texture_sample(&b, 0, input(&b, .UV))
	m := Material {
		bucket       = {domain = .Terrain, material_class = .Opaque, cull = .None},
		features     = {.Alpha_Test},
		alpha_cutoff = 0.3,
		surface      = {
			base_colour  = swizzle(&b, sample, "xyz"),
			opacity_mask = split(&b, sample, 3),
		},
		samplers = samplers[:],
	}
	glsl := emit_terrain_depth_fragment(&m, context.allocator)
	defer delete(glsl, context.allocator)

	testing.expect(t, strings.contains(glsl, "layout(location = 0) in vec2 v_uv"))
	testing.expect(t, !strings.contains(glsl, "v_normal"))
	testing.expect(t, !strings.contains(glsl, "v_macro_normal"))
	testing.expect(t, !strings.contains(glsl, "out vec4 out_colour"))
	testing.expect(t, strings.contains(glsl, "discard;"))
	testing.expect(t, strings.contains(glsl, "0.3"))
	testing.expect(t, strings.contains(glsl, "bf_texture(uint("))
}

// A depth fragment whose opacity mask reads the surface normal declares that
// input; the shadow pipeline then keeps the full Terrain.vert stage.
@(test)
test_emit_terrain_depth_fragment_declares_normal_when_mask_reads_it :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := Material {
		bucket       = {domain = .Terrain, material_class = .Opaque, cull = .None},
		features     = {.Alpha_Test},
		alpha_cutoff = 0.3,
		surface      = {opacity_mask = swizzle(&b, input(&b, .Normal), "y")},
	}
	glsl := emit_terrain_depth_fragment(&m, context.allocator)
	defer delete(glsl, context.allocator)

	testing.expect(t, strings.contains(glsl, "layout(location = 2) in vec3 v_normal"))
	testing.expect(t, !strings.contains(glsl, "v_macro_normal"))
	testing.expect(t, strings.contains(glsl, "discard;"))
}

// POM treats the POM/SPOM input as a height field: it must emit a height
// function sampled at the marched UV with explicit LOD, then re-sample the
// surface at that offset. The march is world-aligned, so it uses no screen-space
// derivatives and stays continuous across terrain chunk seams.
@(test)
test_emit_terrain_fragment_marches_pom_height :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 1, b.alloc)
	append(&samplers, Sampler {
		path     = builder_own(&b, "import/textures/height.btex"),
		linear   = true,
		repeat   = true,
		bindless = (1 << 24) | 9,
	})
	height := split(&b, texture_sample(&b, 0, input(&b, .UV)), 0)
	m := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface  = {base_colour = vec3_expr(&b, 0.5, 0.5, 0.5), pom = height},
		samplers = samplers[:],
		pom_depth = 0.05,
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expectf(t, strings.contains(glsl, "float bf_height(vec2 bf_pom_uv)"), "glsl:\n%s", glsl)
	testing.expect(t, strings.contains(glsl, "vec2 bf_pom("))
	testing.expect(t, strings.contains(glsl, "vec2 bf_uv = bf_pom("))
	testing.expect(t, strings.contains(glsl, "bf_texture_lod("))
	testing.expect(t, strings.contains(glsl, "bf_pom_uv"))
	testing.expect(t, strings.contains(glsl, "bf_pom_ray.xz"))
	// POM samples height at mip 0, so it fades out with view distance instead of
	// aliasing over distant terrain. The fade must not use screen derivatives:
	// they are constant per triangle and the step at each edge shows as a lattice.
	testing.expect(t, strings.contains(glsl, "bf_pom_distance"))
	testing.expect(t, strings.contains(glsl, "bf_pom_fade"))
	testing.expect(t, strings.contains(glsl, "smoothstep(24.0, 48.0, bf_pom_distance)"))
	testing.expect(t, !strings.contains(glsl, "bf_pom_footprint"))
	testing.expect(t, !strings.contains(glsl, "bf_pom_tbn"))
}

// Surface textures sampled at the marched POM UV must select their mip from the
// un-marched world UV; the marched UV's implicit derivatives spike per pixel and
// alias distant terrain into a lattice.
@(test)
test_emit_terrain_fragment_pom_uses_explicit_gradients :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 1, b.alloc)
	append(&samplers, Sampler {
		path     = builder_own(&b, "import/textures/soil.btex"),
		linear   = true,
		repeat   = true,
		bindless = (1 << 24) | 9,
	})
	sample := texture_sample(&b, 0, input(&b, .UV))
	height := split(&b, sample, 0)
	m := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface  = {
			base_colour = vec3_expr(&b, 0.5, 0.5, 0.5),
			pom         = height,
			roughness   = split(&b, sample, 0),
		},
		samplers = samplers[:],
		pom_depth = 0.05,
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)

	testing.expect(t, strings.contains(glsl, "vec4 bf_texture_pom(uint"))
	testing.expect(t, strings.contains(glsl, "bf_uv_dx = dFdx(v_uv)"))
	testing.expect(t, strings.contains(glsl, "bf_uv_dy = dFdy(v_uv)"))
	// A direct surface fetch is routed through the explicit-gradient variant (the
	// materialized sample assignment, not just the helper definition).
	testing.expectf(t, strings.contains(glsl, "= bf_texture_pom(uint("), "glsl:\n%s", glsl)
}

@(test)
test_parse_arithmetic_and_swizzle :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 2, b.alloc)
	e := parse_expr_tokens("uv.x * 0.5 + 0.2", &b, &samplers)
	testing.expect(t, len(b.errors) == 0)
	testing.expect_value(t, e.op, Op.Add)
	testing.expect_value(t, e.a.op, Op.Mul)
	testing.expect_value(t, e.a.a.op, Op.Split)
	testing.expect_value(t, e.a.a.a.op, Op.UV)
}

@(test)
test_parse_texture_and_mix :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 2, b.alloc)
	e := parse_expr_tokens("mix(vec3(1.0), texture(baseColor, uv).rgb, 0.5)", &b, &samplers)
	testing.expect(t, len(b.errors) == 0)
	testing.expect_value(t, e.op, Op.Lerp)
	testing.expect_value(t, e.b.op, Op.Swizzle)
	testing.expect_value(t, e.b.a.op, Op.Texture_Sample)
	testing.expect_value(t, len(samplers), 1)
	testing.expect_value(t, samplers[0].path, "baseColor")
}

@(test)
test_import_fragment_finds_return :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 2, b.alloc)
	src := `
vec3 material_base_colour(vec2 uv) {
    return uv.x * 0.5 + 0.2;
}
`
	m := import_fragment(src, &b, &samplers)
	testing.expect(t, len(b.errors) == 0)
	testing.expect(t, m.surface.base_colour != nil)
	testing.expect_value(t, m.surface.base_colour.op, Op.Add)
	testing.expect_value(t, m.surface.base_colour.a.op, Op.Mul)
}

@(test)
test_unknown_call_kept_as_custom :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	samplers := make([dynamic]Sampler, 0, 2, b.alloc)
	e := parse_expr_tokens("emergency(uv)", &b, &samplers)
	testing.expect_value(t, e.op, Op.Custom)
	testing.expect(t, len(b.errors) > 0)
}

@(test)
test_variant_key_groups_by_bucket_and_features :: proc(t: ^testing.T) {
	m1 := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .Back},
		features = {.POM},
	}
	m2 := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .Back},
		features = {.POM},
	}
	m3 := Material {
		bucket   = {domain = .Terrain, material_class = .Opaque, cull = .Back},
		features = {.SPOM},
	}
	testing.expect(t, variant_key(&m1) == variant_key(&m2))
	testing.expect(t, variant_key(&m1) != variant_key(&m3))
}

// expr_shape_equal compares the parts a round trip must preserve: the op tree,
// literal values, swizzle text and sampler slots. Types are inferred on parse,
// so they are not compared.
@(private = "file")
expr_shape_equal :: proc(a, b: ^Expr) -> bool {
	if a == nil || b == nil do return a == nil && b == nil
	if a.op != b.op do return false
	#partial switch a.op {
	case .F32, .Vec2, .Vec3, .Vec4:
		for i in 0 ..< 4 do if abs(a.f[i] - b.f[i]) > 1e-4 do return false
	case .Swizzle, .Custom:
		if a.text != b.text do return false
	case .Split:
		if a.component != b.component do return false
	case .Texture_Sample:
		if a.sampler != b.sampler do return false
	}
	return expr_shape_equal(a.a, b.a) && expr_shape_equal(a.b, b.b) && expr_shape_equal(a.c, b.c)
}

// The importer and emitter share one Op set, so emitting a parsed expression and
// parsing it again must reproduce the same tree. This is the guard that keeps
// "generate GLSL, then pull GLSL back into a graph" honest.
@(test)
test_expression_round_trips_through_emit_and_parse :: proc(t: ^testing.T) {
	cases := [?]string{
		"mix(vec3(0.1, 0.2, 0.3), texture(baseColor, uv).rgb, uv.x * 0.5 + 0.2)",
		"clamp(dot(normalize(vec3(0.1, 0.2, 0.3)), normal) * 0.5 + 0.5, 0.0, 1.0)",
		"smoothstep(0.1, 0.9, uv.y) * (1.0 - uv.x)",
	}
	for src in cases {
		b1: Builder
		builder_init(&b1)
		defer builder_destroy(&b1)
		s1 := make([dynamic]Sampler, 0, 4, b1.alloc)
		e1 := parse_expr_tokens(src, &b1, &s1)
		testing.expectf(t, len(b1.errors) == 0, "%q should parse: %v", src, b1.errors)

		glsl := emit_expr(e1, s1[:])
		defer delete(glsl)

		b2: Builder
		builder_init(&b2)
		defer builder_destroy(&b2)
		s2 := make([dynamic]Sampler, 0, 4, b2.alloc)
		e2 := parse_expr_tokens(glsl, &b2, &s2)
		testing.expectf(t, len(b2.errors) == 0, "emitted %q should parse: %v", glsl, b2.errors)
		testing.expectf(t, expr_shape_equal(e1, e2), "round trip changed shape\nsrc: %s\nglsl: %s", src, glsl)
	}
}

// Source the importer cannot decompose is preserved as Custom, and an emitted
// Custom node survives the trip back.
@(test)
test_custom_expression_round_trips :: proc(t: ^testing.T) {
	b1: Builder
	builder_init(&b1)
	defer builder_destroy(&b1)
	s1 := make([dynamic]Sampler, 0, 2, b1.alloc)
	e1 := parse_expr_tokens("emergency(uv)", &b1, &s1)
	testing.expect_value(t, e1.op, Op.Custom)

	glsl := emit_expr(e1, s1[:])
	defer delete(glsl)

	b2: Builder
	builder_init(&b2)
	defer builder_destroy(&b2)
	s2 := make([dynamic]Sampler, 0, 2, b2.alloc)
	e2 := parse_expr_tokens(glsl, &b2, &s2)
	testing.expect_value(t, e2.op, Op.Custom)
	testing.expect_value(t, e2.text, "emergency(uv)")
}

// A rejected expression reports the source line and column of the offending
// token, not just an opaque message.
@(test)
test_parse_reports_line_and_column :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)
	s := make([dynamic]Sampler, 0, 2, b.alloc)

	_ = parse_expr_tokens("uv.x + )", &b, &s)
	if !testing.expectf(t, len(b.errors) == 1, "expected one diagnostic, got %v", b.errors) {
		return
	}
	testing.expectf(
		t,
		strings.contains(b.errors[0], "line 1:8"),
		"diagnostic should name the ')' at 1:8, got %q",
		b.errors[0],
	)
}

// import_fragment locates the error in the whole shader, so the reported line is
// the shader's line, not the expression's.
@(test)
test_import_fragment_reports_shader_location :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)
	s := make([dynamic]Sampler, 0, 2, b.alloc)

	src := "vec3 f(vec2 uv) {\n    float k = 1.0;\n    return uv.x + );\n}\n"
	m := import_fragment(src, &b, &s)
	testing.expect(t, m.surface.base_colour != nil)
	if len(b.errors) == 0 {
		testing.fail_now(t, "the bad expression should produce a diagnostic")
	}
	testing.expectf(
		t,
		strings.contains(b.errors[0], "line 3:"),
		"diagnostic should name line 3, got %q",
		b.errors[0],
	)
}

// Only bucket and features select a variant. Surface values and sampler slots are
// uniforms, so they must not multiply pipelines.
@(test)
test_emit_extended_math_and_utility_ops :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	appended := append_expr(&b, vec3_expr(&b, 1, 2, 3), f32_expr(&b, 4))
	appended_glsl := emit_expr(appended, nil)
	defer delete(appended_glsl)
	testing.expect_value(t, appended.type, Value_Type.Vec4)
	testing.expectf(t, strings.contains(appended_glsl, "vec4("), "append should construct a vec4: %s", appended_glsl)

	conditional := if_expr(&b, f32_expr(&b, 1), vec3_expr(&b, 1, 0, 0), vec3_expr(&b, 0, 1, 0))
	conditional_glsl := emit_expr(conditional, nil)
	defer delete(conditional_glsl)
	testing.expect_value(t, conditional.type, Value_Type.Vec3)
	testing.expectf(t, strings.contains(conditional_glsl, "?"), "if should emit a ternary: %s", conditional_glsl)

	ceiled := emit_expr(unary(&b, .Ceil, f32_expr(&b, 1.2)), nil)
	defer delete(ceiled)
	testing.expect(t, strings.contains(ceiled, "ceil("))
	modded := emit_expr(binary(&b, .Mod, f32_expr(&b, 3), f32_expr(&b, 2)), nil)
	defer delete(modded)
	testing.expect(t, strings.contains(modded, "mod("))

	m := Material {
		bucket = {domain = .Terrain, material_class = .Opaque, cull = .None},
		surface = {
			base_colour = vec3_expr(&b, 0.5, 0.5, 0.5),
			roughness   = fresnel(&b, f32_expr(&b, 5), f32_expr(&b, 1.5)),
			emissive    = unary(&b, .Black_Body, f32_expr(&b, 6500)),
			specular    = vector_noise_2d(&b, input(&b, .UV), 0.05, 0, 2),
		},
	}
	glsl := emit_terrain_fragment(&m)
	defer delete(glsl)
	testing.expectf(t, strings.contains(glsl, "bf_fresnel(v_normal,"), "glsl:\n%s", glsl)
	testing.expect(t, strings.contains(glsl, "bf_blackbody("))
	testing.expect(t, strings.contains(glsl, "vec3 bf_camera_pos()"))
	testing.expect(t, strings.contains(glsl, "bf_noise_vec3("))
}

@(test)
test_variant_key_ignores_material_values :: proc(t: ^testing.T) {
	base := Bucket{domain = .Terrain, material_class = .Opaque, cull = .None}
	m1 := Material{bucket = base, features = {}}
	m2 := Material{bucket = base, features = {}}
	m3 := Material{bucket = base, features = {.Normal_Map}}
	testing.expect(t, variant_key(&m1) == variant_key(&m2))
	testing.expect(t, variant_key(&m1) != variant_key(&m3))
	testing.expect(t, variant_key(&m1).features == Features{})
}

// The geometry emitter pairs with Traditional.vert and links the shared
// GeometryLighting header so graph materials shade exactly like the standard
// material path.
@(test)
test_emit_geometry_fragment_matches_traditional_interface :: proc(t: ^testing.T) {
	b: Builder
	builder_init(&b)
	defer builder_destroy(&b)

	m := Material {
		bucket  = {domain = .Geometry, material_class = .Opaque, cull = .None},
		features = {.Subsurface, .Alpha_Test},
		surface = {
			base_colour    = vec3_expr(&b, 0.3, 0.6, 0.2),
			subsurface     = vec3_expr(&b, 0.4, 0.7, 0.2),
			opacity_mask   = f32_expr(&b, 0.8),
			normal_tangent = vec3_expr(&b, 0, 0, 1),
		},
	}
	m.alpha_cutoff = 0.5
	glsl := emit_geometry_fragment(&m)
	defer delete(glsl)

	testing.expect(t, strings.contains(glsl, "#version 460"))
	testing.expect(t, strings.contains(glsl, "#include \"Includes/Common/GeometryLighting.glsl\""))
	testing.expect(t, strings.contains(glsl, "layout(location = 0) in vec3 inNormal"))
	testing.expect(t, strings.contains(glsl, "layout(location = 4) in vec3 inWorldPos"))
	testing.expect(t, strings.contains(glsl, "layout(location = 7) in float inFoliageFade"))
	testing.expect(t, strings.contains(glsl, "layout(location = 0) out vec4 outColor"))
	testing.expect(t, strings.contains(glsl, "bf_lod_fade_discard(inLodFade"))
	testing.expect(t, strings.contains(glsl, "float bf_foliage_fade = inFoliageFade;"))
	testing.expect(t, strings.contains(glsl, "bf_foliage_grazing_fade(inWorldPos, bf_geo_camera_pos())"))
	testing.expect(t, strings.contains(glsl, "bf_foliage_fade_discard(bf_foliage_fade"))
	testing.expect(t, strings.contains(glsl, "bf_s.interior_shadow = clamp(inFoliageInterior, 0.0, 1.0)"))
	testing.expect(t, strings.contains(glsl, "bf_shade_geometry(inWorldPos, bf_s)"))
	testing.expect(t, strings.contains(glsl, "bf_s.subsurface = bf_subsurface"))
	testing.expect(t, strings.contains(glsl, "if (bf_alpha < 0.5) discard"))
}

// Geometry graphs that lower to the standard surface (leaves included) use the
// precompiled standard variant instead of emitting a new shader, which keeps the
// pipeline count bounded.
@(test)
test_geometry_standard_variant_mapping :: proc(t: ^testing.T) {
	leaf := Variant_Key {
		bucket   = {domain = .Geometry, material_class = .Opaque, cull = .None},
		features = {.Subsurface, .Alpha_Test},
	}
	testing.expect(t, geometry_variant_is_standard(leaf))
	testing.expect_value(t, geometry_standard_variant_id(leaf), GEOMETRY_VARIANT_STANDARD_FOLIAGE)

	plain := Variant_Key {
		bucket = {domain = .Geometry, material_class = .Opaque, cull = .Back},
	}
	testing.expect(t, geometry_variant_is_standard(plain))
	testing.expect_value(t, geometry_standard_variant_id(plain), GEOMETRY_VARIANT_STANDARD)

	pom := Variant_Key {
		bucket   = {domain = .Geometry, material_class = .Opaque, cull = .Back},
		features = {.POM},
	}
	testing.expect(t, !geometry_variant_is_standard(pom))
	testing.expect(t, !geometry_variant_is_standard(Variant_Key{bucket = {domain = .Terrain}}))
}
