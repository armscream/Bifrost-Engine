// Generated-output provenance for cooked foliage assets. The resolved species
// parameters are fingerprinted and written alongside the generator/schema
// version, seed and source species id in the model's additive PROVENANCE
// section, so a baked asset can be traced without leaking the preset itself.
package BF_Foliage

import cook "../../Tools/asset_cook"

FOLIAGE_TOOL_NAME :: "BF_Foliage"
FOLIAGE_TOOL_VERSION :: "0.1.0"

@(private)
foliage_provenance_mix_bool :: proc(h: u64, value: bool) -> u64 {
	return foliage_hash_combine(h, value ? 1 : 0)
}

@(private)
foliage_provenance_mix_u32 :: proc(h: u64, value: u32) -> u64 {
	return foliage_hash_combine(h, u64(value))
}

@(private)
foliage_provenance_mix_f32 :: proc(h: u64, value: f32) -> u64 {
	return foliage_hash_combine(h, u64(transmute(u32)value))
}

@(private)
foliage_provenance_mix_string :: proc(h: u64, value: string) -> u64 {
	out := foliage_hash_combine(h, u64(len(value)))
	for i in 0 ..< len(value) {
		out = foliage_hash_combine(out, u64(value[i]) + u64(i & 0xFF) * 0x100)
	}
	return out
}

@(private)
foliage_provenance_mix_curve :: proc(h: u64, curve: ^Foliage_Curve) -> u64 {
	out := h
	for i in 0 ..< FOLIAGE_CURVE_POINTS do out = foliage_provenance_mix_f32(out, curve.points[i])
	return out
}

// foliage_species_parameters_hash fingerprints every generation parameter a
// species resolves to. Any change to a parameter that feeds geometry or output
// changes the hash; names, ids and unused material metadata do not.
foliage_species_parameters_hash :: proc(species: ^Foliage_Species) -> u64 {
	if species == nil do return 0
	h := u64(0x666F_6C69_6167_6531)
	h = foliage_provenance_mix_u32(h, u32(species.generator))
	h = foliage_provenance_mix_u32(h, species.generator_version)
	h = foliage_hash_combine(h, species.seed)

	h = foliage_provenance_mix_f32(h, species.trunk.height)
	h = foliage_provenance_mix_f32(h, species.trunk.radius)
	h = foliage_provenance_mix_f32(h, species.trunk.taper)
	h = foliage_provenance_mix_f32(h, species.trunk.lean[0])
	h = foliage_provenance_mix_f32(h, species.trunk.lean[1])
	h = foliage_provenance_mix_f32(h, species.trunk.curvature)
	h = foliage_provenance_mix_u32(h, species.trunk.segments)
	h = foliage_provenance_mix_u32(h, species.trunk.stem_count)
	h = foliage_provenance_mix_curve(h, &species.trunk.radius_curve)
	h = foliage_provenance_mix_f32(h, species.trunk.stem_height_variation)

	h = foliage_provenance_mix_bool(h, species.roots.enabled)
	h = foliage_provenance_mix_u32(h, species.roots.count)
	h = foliage_provenance_mix_f32(h, species.roots.length)
	h = foliage_provenance_mix_f32(h, species.roots.radius)
	h = foliage_provenance_mix_f32(h, species.roots.flare)
	h = foliage_provenance_mix_f32(h, species.roots.spread)
	h = foliage_provenance_mix_u32(h, species.roots.segments)
	h = foliage_provenance_mix_f32(h, species.roots.length_variation)
	h = foliage_provenance_mix_f32(h, species.roots.curl)
	h = foliage_provenance_mix_f32(h, species.roots.droop)

	h = foliage_provenance_mix_u32(h, species.branches.levels)
	h = foliage_provenance_mix_u32(h, species.branches.count)
	h = foliage_provenance_mix_f32(h, species.branches.whorl_spacing)
	h = foliage_provenance_mix_f32(h, species.branches.start_height)
	h = foliage_provenance_mix_f32(h, species.branches.angle_deg)
	h = foliage_provenance_mix_f32(h, species.branches.length_ratio)
	h = foliage_provenance_mix_f32(h, species.branches.taper)
	h = foliage_provenance_mix_f32(h, species.branches.curl)
	h = foliage_provenance_mix_f32(h, species.branches.length_variation)
	h = foliage_provenance_mix_f32(h, species.branches.angle_variation)
	h = foliage_provenance_mix_u32(h, species.branches.segments)
	h = foliage_provenance_mix_curve(h, &species.branches.length_curve)
	h = foliage_provenance_mix_curve(h, &species.branches.angle_curve)
	h = foliage_provenance_mix_curve(h, &species.branches.curl_curve)
	h = foliage_provenance_mix_curve(h, &species.branches.droop_curve)
	h = foliage_provenance_mix_curve(h, &species.branches.radius_curve)
	h = foliage_provenance_mix_f32(h, species.branches.droop)
	h = foliage_provenance_mix_f32(h, species.branches.gravity)
	h = foliage_provenance_mix_f32(h, species.branches.twist)
	h = foliage_provenance_mix_f32(h, species.branches.up_bias)
	h = foliage_provenance_mix_f32(h, species.branches.start_radius_ratio)
	h = foliage_provenance_mix_f32(h, species.branches.child_radius_ratio)
	h = foliage_provenance_mix_f32(h, species.branches.prune_interior)
	h = foliage_provenance_mix_f32(h, species.branches.split_probability)
	h = foliage_provenance_mix_f32(h, species.branches.min_separation)
	h = foliage_provenance_mix_f32(h, species.branches.collision_avoidance)
	h = foliage_provenance_mix_f32(h, species.branches.light_bias)

	h = foliage_provenance_mix_u32(h, u32(species.foliage.representation))
	h = foliage_provenance_mix_f32(h, species.foliage.density)
	h = foliage_provenance_mix_u32(h, species.foliage.cluster_size)
	h = foliage_provenance_mix_f32(h, species.foliage.leaf_size)
	h = foliage_provenance_mix_f32(h, species.foliage.card_size)
	h = foliage_provenance_mix_u32(h, species.foliage.cards_per_cluster)
	h = foliage_provenance_mix_u32(h, species.foliage.start_depth)
	h = foliage_provenance_mix_f32(h, species.foliage.droop)
	h = foliage_provenance_mix_f32(h, species.foliage.color[0])
	h = foliage_provenance_mix_f32(h, species.foliage.color[1])
	h = foliage_provenance_mix_f32(h, species.foliage.color[2])
	h = foliage_provenance_mix_curve(h, &species.foliage.droop_curve)
	h = foliage_provenance_mix_curve(h, &species.foliage.size_curve)
	h = foliage_provenance_mix_f32(h, species.foliage.leaf_width)
	h = foliage_provenance_mix_f32(h, species.foliage.leaf_size_variation)
	h = foliage_provenance_mix_f32(h, species.foliage.card_size_variation)
	h = foliage_provenance_mix_f32(h, species.foliage.card_aspect)
	h = foliage_provenance_mix_f32(h, species.foliage.card_tilt)
	h = foliage_provenance_mix_f32(h, species.foliage.rotation_jitter)
	h = foliage_provenance_mix_f32(h, species.foliage.terminal_density)

	h = foliage_provenance_mix_u32(h, u32(species.output.kind))
	h = foliage_provenance_mix_bool(h, species.output.write_lods)
	h = foliage_provenance_mix_bool(h, species.output.write_collision)
	h = foliage_provenance_mix_u32(h, species.lod.count)
	for lod in 0 ..< min(int(species.lod.count), FOLIAGE_MAX_LODS) {
		h = foliage_provenance_mix_f32(h, species.lod.distances[lod])
	}
	h = foliage_provenance_mix_bool(h, species.animation.enabled)
	h = foliage_provenance_mix_f32(h, species.animation.sway_amplitude)
	h = foliage_provenance_mix_f32(h, species.animation.sway_speed)
	h = foliage_provenance_mix_u32(h, species.animation.bone_limit)
	h = foliage_provenance_mix_u32(h, species.animation.clip_frames)
	h = foliage_provenance_mix_bool(h, species.constraints.enabled)
	h = foliage_provenance_mix_u32(h, u32(species.constraints.bone_style))
	h = foliage_provenance_mix_f32(h, species.constraints.stiffness)
	h = foliage_provenance_mix_f32(h, species.constraints.damping)
	h = foliage_provenance_mix_f32(h, species.constraints.bend_limit_deg)
	h = foliage_provenance_mix_f32(h, species.constraints.twist_limit_deg)
	h = foliage_provenance_mix_f32(h, species.constraints.radial_scalar)
	h = foliage_provenance_mix_f32(h, species.constraints.length_scalar)
	h = foliage_provenance_mix_f32(h, species.constraints.density)
	h = foliage_provenance_mix_f32(h, species.constraints.breakable_chance)
	h = foliage_provenance_mix_bool(h, species.collision.enabled)
	h = foliage_provenance_mix_f32(h, species.collision.capsule_radius)
	h = foliage_provenance_mix_f32(h, species.collision.capsule_height)

	h = foliage_provenance_mix_bool(h, species.parts.separate_trunk_branches)
	h = foliage_provenance_mix_u32(h, u32(len(species.modular.attachments)))
	for &att in species.modular.attachments {
		h = foliage_provenance_mix_bool(h, att.enabled)
		h = foliage_provenance_mix_u32(h, u32(att.socket_kind))
		h = foliage_provenance_mix_string(h, att.socket_name)
		h = foliage_provenance_mix_u32(h, u32(att.asset.kind))
		h = foliage_provenance_mix_string(h, att.asset.source)
		h = foliage_provenance_mix_bool(h, att.replace_procedural)
		h = foliage_provenance_mix_f32(h, att.scale)
	}
	h = foliage_provenance_mix_u32(h, species.limits.max_depth)
	h = foliage_provenance_mix_u32(h, species.limits.max_segments)
	h = foliage_provenance_mix_u32(h, species.limits.max_branches)
	h = foliage_provenance_mix_u32(h, species.limits.max_leaves)
	h = foliage_provenance_mix_u32(h, species.limits.max_vertices)
	h = foliage_provenance_mix_u32(h, species.limits.max_triangles)
	return h
}

// foliage_model_provenance builds the cook provenance record for one model
// output. `part` identifies combined/split outputs.
foliage_model_provenance :: proc(
	species: ^Foliage_Species,
	part: string,
) -> cook.Cook_Model_Provenance {
	prov := cook.Cook_Model_Provenance {
		tool           = FOLIAGE_TOOL_NAME,
		tool_version   = FOLIAGE_TOOL_VERSION,
		part           = part,
	}
	if species == nil do return prov
	id := u128(species.id)
	prov.generator_version = species.generator_version
	prov.schema_version = species.schema_version
	prov.seed = species.seed
	prov.parameters_hash = foliage_species_parameters_hash(species)
	prov.source_id_lo = u64(id)
	prov.source_id_hi = u64(id >> 64)
	return prov
}

