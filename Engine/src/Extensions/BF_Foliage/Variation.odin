// Deterministic species variants for seed/variant comparison. Every parameter
// draws from its own stream keyed by the base seed, generator version, variant
// index and parameter id, so locking or changing another parameter never
// reshuffles this parameter's variation.
package BF_Foliage

import "core:mem"

FOLIAGE_VARIANT_STREAM :: u64(0x9100)

@(private)
foliage_variant_rng :: proc(base: ^Foliage_Species, index: u32, param: Foliage_Parameter) -> Foliage_RNG {
	return foliage_rng_init(
		base.seed,
		base.generator_version,
		FOLIAGE_VARIANT_STREAM + u64(param),
		u64(index),
	)
}

@(private)
foliage_variant_signed :: proc(base: ^Foliage_Species, index: u32, param: Foliage_Parameter) -> f32 {
	rng := foliage_variant_rng(base, index, param)
	return foliage_rng_signed(&rng)
}

@(private)
foliage_variant_scaled :: proc(value: f32, signed, spread, strength, min_value: f32) -> f32 {
	return max(value * (1.0 + signed * spread * strength), min_value)
}

@(private)
foliage_variant_add :: proc(value: f32, signed, spread, amount, lo, hi: f32) -> f32 {
	return clamp(value + signed * spread * amount, lo, hi)
}

// foliage_variant_species resolves one deterministic variant against a base
// species. Index 0 is the base preset itself. Locked parameters are copied
// verbatim; Random seed policy derives a new seed per variant index.
foliage_variant_species :: proc(
	base: ^Foliage_Species,
	index: u32,
	allocator: mem.Allocator = context.allocator,
) -> Foliage_Species {
	out := foliage_species_clone(base, allocator)
	if base == nil || index == 0 do return out

	spread := clamp(base.variation.spread, 0, 1)
	if base.seed_policy == .Vary {
		seed := foliage_hash_combine(base.seed, u64(0x5641_5249_414E_5400) ~ u64(index))
		if seed == 0 do seed = 1
		out.seed = seed
	}
	if spread <= 0 do return out

	locks := base.variation.locks

	if .Trunk_Height not_in locks {
		out.trunk.height = foliage_variant_scaled(
			out.trunk.height, foliage_variant_signed(base, index, .Trunk_Height), spread, 0.25, 0.1,
		)
	}
	if .Trunk_Radius not_in locks {
		out.trunk.radius = foliage_variant_scaled(
			out.trunk.radius, foliage_variant_signed(base, index, .Trunk_Radius), spread, 0.25, 0.005,
		)
	}
	if .Trunk_Taper not_in locks {
		out.trunk.taper = foliage_variant_add(
			out.trunk.taper, foliage_variant_signed(base, index, .Trunk_Taper), spread, 0.15, 0, 0.98,
		)
	}
	if .Trunk_Curvature not_in locks {
		out.trunk.curvature = foliage_variant_add(
			out.trunk.curvature, foliage_variant_signed(base, index, .Trunk_Curvature), spread, 0.35, 0, 2,
		)
	}
	if .Trunk_Lean not_in locks {
		lean_signed := foliage_variant_signed(base, index, .Trunk_Lean)
		out.trunk.lean[0] = foliage_variant_add(
			out.trunk.lean[0], lean_signed, spread, 0.35, -2, 2,
		)
		out.trunk.lean[1] = foliage_variant_add(
			out.trunk.lean[1], -lean_signed, spread, 0.35, -2, 2,
		)
	}
	if out.roots.count > 0 {
		if .Roots_Count not_in locks {
			adjusted := f32(out.roots.count) *
				(1.0 + foliage_variant_signed(base, index, .Roots_Count) * spread * 0.4)
			out.roots.count = u32(clamp(adjusted + 0.5, 1, 32))
		}
		if .Roots_Length not_in locks {
			out.roots.length = foliage_variant_scaled(
				out.roots.length, foliage_variant_signed(base, index, .Roots_Length), spread, 0.3, 0.05,
			)
		}
	}
	if out.branches.count > 0 {
		if .Branch_Count not_in locks {
			adjusted := f32(out.branches.count) *
				(1.0 + foliage_variant_signed(base, index, .Branch_Count) * spread * 0.4)
			out.branches.count = u32(clamp(adjusted + 0.5, 1, 64))
		}
	}
	if .Branch_Spacing not_in locks {
		out.branches.whorl_spacing = foliage_variant_scaled(
			out.branches.whorl_spacing, foliage_variant_signed(base, index, .Branch_Spacing), spread, 0.3, 0.05,
		)
	}
	if .Branch_Start_Height not_in locks {
		out.branches.start_height = foliage_variant_add(
			out.branches.start_height, foliage_variant_signed(base, index, .Branch_Start_Height), spread, 0.12, 0, 0.85,
		)
	}
	if .Branch_Angle not_in locks {
		out.branches.angle_deg = foliage_variant_add(
			out.branches.angle_deg, foliage_variant_signed(base, index, .Branch_Angle), spread, 15, 5, 88,
		)
	}
	if .Branch_Length not_in locks {
		out.branches.length_ratio = foliage_variant_scaled(
			out.branches.length_ratio, foliage_variant_signed(base, index, .Branch_Length), spread, 0.3, 0.02,
		)
	}
	if .Branch_Taper not_in locks {
		out.branches.taper = foliage_variant_add(
			out.branches.taper, foliage_variant_signed(base, index, .Branch_Taper), spread, 0.12, 0, 0.95,
		)
	}
	if .Branch_Curl not_in locks {
		out.branches.curl = foliage_variant_add(
			out.branches.curl, foliage_variant_signed(base, index, .Branch_Curl), spread, 0.3, 0, 1.5,
		)
	}
	if .Branch_Variation not_in locks {
		variation_signed := foliage_variant_signed(base, index, .Branch_Variation)
		out.branches.length_variation = foliage_variant_add(
			out.branches.length_variation, variation_signed, spread, 0.15, 0, 0.9,
		)
		out.branches.angle_variation = foliage_variant_add(
			out.branches.angle_variation, variation_signed, spread, 0.15, 0, 0.9,
		)
	}
	if .Leaf_Density not_in locks {
		out.foliage.density = foliage_variant_scaled(
			out.foliage.density, foliage_variant_signed(base, index, .Leaf_Density), spread, 0.35, 0,
		)
	}
	if out.foliage.cluster_size > 0 && .Leaf_Cluster_Size not_in locks {
		adjusted := f32(out.foliage.cluster_size) *
			(1.0 + foliage_variant_signed(base, index, .Leaf_Cluster_Size) * spread * 0.5)
		out.foliage.cluster_size = u32(clamp(adjusted + 0.5, 1, 16))
	}
	if .Leaf_Size not_in locks {
		out.foliage.leaf_size = foliage_variant_scaled(
			out.foliage.leaf_size, foliage_variant_signed(base, index, .Leaf_Size), spread, 0.3, 0.005,
		)
	}
	if .Card_Size not_in locks {
		out.foliage.card_size = foliage_variant_scaled(
			out.foliage.card_size, foliage_variant_signed(base, index, .Card_Size), spread, 0.3, 0.02,
		)
	}
	if .Leaf_Droop not_in locks {
		out.foliage.droop = foliage_variant_add(
			out.foliage.droop, foliage_variant_signed(base, index, .Leaf_Droop), spread, 0.2, 0, 1,
		)
	}
	if .Leaf_Color not_in locks {
		rng := foliage_variant_rng(base, index, .Leaf_Color)
		for channel in 0 ..< 3 {
			delta := foliage_rng_signed(&rng) * spread * 0.08
			out.foliage.color[channel] = clamp(out.foliage.color[channel] + delta, 0, 1)
		}
	}
	if .Branch_Droop not_in locks {
		out.branches.droop = foliage_variant_add(
			out.branches.droop, foliage_variant_signed(base, index, .Branch_Droop), spread, 0.12, 0, 1,
		)
	}
	if .Branch_Gravity not_in locks {
		out.branches.gravity = foliage_variant_add(
			out.branches.gravity, foliage_variant_signed(base, index, .Branch_Gravity), spread, 0.25, 0, 2,
		)
	}
	if .Leaf_Width not_in locks {
		out.foliage.leaf_width = foliage_variant_add(
			out.foliage.leaf_width, foliage_variant_signed(base, index, .Leaf_Width), spread, 0.1, 0.05, 0.95,
		)
	}
	if .Leaf_Variation not_in locks {
		out.foliage.leaf_size_variation = foliage_variant_add(
			out.foliage.leaf_size_variation, foliage_variant_signed(base, index, .Leaf_Variation), spread, 0.15, 0, 0.8,
		)
	}
	if .Constraint_Stiffness not_in locks {
		out.constraints.stiffness = foliage_variant_add(
			out.constraints.stiffness, foliage_variant_signed(base, index, .Constraint_Stiffness), spread, 0.3, 0, 1,
		)
	}
	if .Branch_Split not_in locks {
		out.branches.split_probability = foliage_variant_add(
			out.branches.split_probability, foliage_variant_signed(base, index, .Branch_Split), spread, 0.3, 0, 1,
		)
	}
	if .Branch_Separation not_in locks {
		out.branches.min_separation = foliage_variant_add(
			out.branches.min_separation, foliage_variant_signed(base, index, .Branch_Separation), spread, 0.5, 0, 4,
		)
	}
	if .Branch_Collision not_in locks {
		out.branches.collision_avoidance = foliage_variant_add(
			out.branches.collision_avoidance, foliage_variant_signed(base, index, .Branch_Collision), spread, 0.25, 0, 1,
		)
	}
	if .Branch_Light not_in locks {
		out.branches.light_bias = foliage_variant_add(
			out.branches.light_bias, foliage_variant_signed(base, index, .Branch_Light), spread, 0.35, -2, 2,
		)
	}
	if .Leaf_Terminal_Density not_in locks {
		out.foliage.terminal_density = foliage_variant_add(
			out.foliage.terminal_density, foliage_variant_signed(base, index, .Leaf_Terminal_Density), spread, 0.3, 0, 4,
		)
	}
	return out
}

// foliage_species_adopt_variant_parameters commits a resolved variant's growth
// parameters and seed into the authored preset while preserving its identity,
// output policy and variation settings.
foliage_species_adopt_variant_parameters :: proc(base, variant: ^Foliage_Species) {
	if base == nil || variant == nil do return
	base.generator = variant.generator
	base.seed = variant.seed
	base.trunk = variant.trunk
	base.roots = variant.roots
	base.branches = variant.branches
	base.foliage = variant.foliage
	base.constraints = variant.constraints
}
