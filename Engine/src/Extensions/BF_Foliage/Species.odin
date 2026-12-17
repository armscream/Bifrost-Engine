// Tool-local foliage species presets. Species never enter the level document,
// the asset database or PCG; only cooked models leave this extension.
package BF_Foliage

import "core:fmt"
import "core:mem"
import "core:strings"

import Core "../../Core"
import CoreEditor "../../Core/Editor"

FOLIAGE_SPECIES_SCHEMA_VERSION :: u32(5)
FOLIAGE_GENERATOR_VERSION :: u32(1)
FOLIAGE_CURVE_POINTS :: 8
FOLIAGE_MAX_VARIANTS :: 8

FOLIAGE_MAX_STEMS :: 64
FOLIAGE_MAX_TRUNK_SEGMENTS :: 64
FOLIAGE_MAX_BRANCH_SEGMENTS :: 32
FOLIAGE_MAX_LODS :: 4
FOLIAGE_MAX_MATERIALS :: 64
FOLIAGE_RUNTIME_MAX_JOINTS :: 255 // packed 8-bit skin joint indices
FOLIAGE_CLIP_FRAMES_MIN :: 2
FOLIAGE_CLIP_FRAMES_MAX :: 64

Foliage_Profile :: enum u8 {
	Tree,
	Shrub,
	Grass,
	Flower,
	Fern,
	Vine,
	Reed,
	Fallen_Log,
	Generic,
}

FOLIAGE_PROFILE_COUNT :: 9
FOLIAGE_PROFILE_NAMES := [FOLIAGE_PROFILE_COUNT]string {
	"Tree",
	"Shrub",
	"Grass",
	"Flower",
	"Fern",
	"Vine",
	"Reed",
	"Fallen Log",
	"Generic",
}

FOLIAGE_PROFILE_STEMS := [FOLIAGE_PROFILE_COUNT]string {
	"tree",
	"shrub",
	"grass",
	"flower",
	"fern",
	"vine",
	"reed",
	"fallen_log",
	"generic_plant",
}

Foliage_Seed_Policy :: enum u8 {
	Fixed,
	Vary,
}

Foliage_Leaf_Rep :: enum u8 {
	Full,
	Cards,
	Hybrid,
}

FOLIAGE_LEAF_REP_NAMES := [3]string{"Full Geometry", "Cards", "Hybrid"}

Foliage_Output_Kind :: enum u8 {
	Static,
	Skeletal,
}

FOLIAGE_OUTPUT_KIND_NAMES := [2]string{"Static", "Skeletal"}

Foliage_Asset_Kind :: enum u8 {
	Material,
	Model,
	Texture,
}

// Foliage_Curve is a normalized 8-point profile sampled 0..1 along a stem,
// branch or anchor. The identity profile is flat 1.0 so untouched curves leave
// generated geometry unchanged.
Foliage_Curve :: struct {
	points: [FOLIAGE_CURVE_POINTS]f32,
}

foliage_curve_flat :: proc(value: f32) -> Foliage_Curve {
	curve: Foliage_Curve
	for i in 0 ..< FOLIAGE_CURVE_POINTS do curve.points[i] = value
	return curve
}

foliage_curve_default :: proc() -> Foliage_Curve {
	return foliage_curve_flat(1)
}

foliage_curve_sample :: proc(curve: ^Foliage_Curve, t: f32) -> f32 {
	if curve == nil do return 1
	tt := clamp(t, 0, 1)
	if tt >= 1 do return curve.points[FOLIAGE_CURVE_POINTS - 1]
	f := tt * f32(FOLIAGE_CURVE_POINTS - 1)
	i := int(f)
	if i < 0 do return curve.points[0]
	if i >= FOLIAGE_CURVE_POINTS - 1 do return curve.points[FOLIAGE_CURVE_POINTS - 1]
	a := curve.points[i]
	b := curve.points[i + 1]
	return a + (b - a) * (f - f32(i))
}

Foliage_Trunk :: struct {
	height:     f32,
	radius:     f32,
	taper:      f32, // fraction of radius removed at the tip (0..1)
	lean:       [2]f32,
	curvature:  f32,
	segments:   u32,
	stem_count: u32,
	radius_curve:          Foliage_Curve,
	stem_height_variation: f32,
}

Foliage_Roots :: struct {
	enabled: bool,
	count:   u32,
	length:  f32,
	radius:  f32,
	flare:   f32,
	spread:  f32,
	segments: u32,
	length_variation: f32,
	curl:   f32,
	droop:  f32,
}

Foliage_Branches :: struct {
	levels:             u32,
	count:              u32,
	whorl_spacing:      f32,
	start_height:       f32, // fraction of the trunk
	angle_deg:          f32,
	length_ratio:       f32,
	taper:              f32,
	curl:               f32,
	length_variation:   f32,
	angle_variation:    f32,
	segments:           u32,
	length_curve:       Foliage_Curve,
	angle_curve:        Foliage_Curve,
	curl_curve:         Foliage_Curve,
	droop_curve:        Foliage_Curve,
	radius_curve:       Foliage_Curve,
	droop:              f32,
	gravity:            f32,
	twist:              f32,
	up_bias:            f32,
	start_radius_ratio: f32,
	child_radius_ratio: f32,
	prune_interior:     f32,
	split_probability:   f32, // chance a branch spawns children (0..1)
	min_separation:      f32, // minimum distance between same-depth branch bases in metres
	collision_avoidance: f32, // 0..1 steering strength away from nearby segments
	light_bias:          f32, // upward light-seeking bend along branch length
}

Foliage_Leaves :: struct {
	representation:   Foliage_Leaf_Rep,
	density:          f32, // clusters per metre of branch
	cluster_size:     u32, // full-geometry leaves per cluster
	leaf_size:        f32,
	card_size:        f32,
	cards_per_cluster: u32,
	start_depth:      u32,
	droop:            f32,
	color:            [3]f32,
	droop_curve:     Foliage_Curve,
	size_curve:      Foliage_Curve,
	leaf_width:      f32,
	leaf_size_variation: f32,
	card_size_variation: f32,
	card_aspect:     f32,
	card_tilt:       f32,
	rotation_jitter: f32,
	terminal_density: f32, // density multiplier on terminal segments
}

Foliage_Asset_Ref :: struct {
	kind:   Foliage_Asset_Kind,
	source: string, // owned, relative to the asset root
}

Foliage_Parts :: struct {
	separate_trunk_branches: bool,
	trunk_reuse:             Foliage_Asset_Ref, // baked trunk asset used instead of regenerating
	branch_reuse:            Foliage_Asset_Ref, // baked branch asset used instead of regenerating
}

Foliage_Parameter :: enum u8 {
	Trunk_Height,
	Trunk_Radius,
	Trunk_Taper,
	Trunk_Curvature,
	Trunk_Lean,
	Roots_Count,
	Roots_Length,
	Branch_Count,
	Branch_Spacing,
	Branch_Start_Height,
	Branch_Angle,
	Branch_Length,
	Branch_Taper,
	Branch_Curl,
	Branch_Variation,
	Leaf_Density,
	Leaf_Cluster_Size,
	Leaf_Size,
	Card_Size,
	Leaf_Droop,
	Leaf_Color,
	Branch_Droop,
	Branch_Gravity,
	Leaf_Width,
	Leaf_Variation,
	Constraint_Stiffness,
	Branch_Split,
	Branch_Separation,
	Branch_Collision,
	Branch_Light,
	Leaf_Terminal_Density,
}

FOLIAGE_PARAMETER_COUNT :: 31
FOLIAGE_PARAMETER_NAMES := [FOLIAGE_PARAMETER_COUNT]string {
	"Trunk height",
	"Trunk radius",
	"Trunk taper",
	"Trunk curvature",
	"Trunk lean",
	"Root count",
	"Root length",
	"Branch count",
	"Branch spacing",
	"Branch start height",
	"Branch angle",
	"Branch length",
	"Branch taper",
	"Branch curl",
	"Branch variation",
	"Leaf density",
	"Leaf cluster size",
	"Leaf size",
	"Card size",
	"Leaf droop",
	"Leaf colour",
	"Branch droop",
	"Branch gravity",
	"Leaf width",
	"Leaf variation",
	"Constraint stiffness",
	"Branch split probability",
	"Branch minimum separation",
	"Branch collision avoidance",
	"Branch light bias",
	"Terminal density",
}

Foliage_Parameter_Locks :: bit_set[Foliage_Parameter; u64]

Foliage_Variation :: struct {
	count:  u32, // total compared variants including the base
	spread: f32, // 0..1 variation strength
	locks:  Foliage_Parameter_Locks,
}

foliage_default_variation :: proc() -> Foliage_Variation {
	return Foliage_Variation{count = 4, spread = 0.35}
}

foliage_species_migrate :: proc(species: ^Foliage_Species, from_version: u32) -> bool {
	if species == nil do return false
	if from_version == 0 || from_version > FOLIAGE_SPECIES_SCHEMA_VERSION do return false
	if from_version < 2 {
		species.variation = foliage_default_variation()
	}
	if from_version < 3 {
		species.modular = {}
	}
	if from_version < 4 {
		species.constraints = foliage_default_constraints()
		species.trunk.radius_curve = foliage_curve_default()
		species.trunk.stem_height_variation = 0.25
		species.roots.length_variation = 0.3
		species.roots.curl = 0.2
		species.roots.droop = 0.4
		species.branches.length_curve = foliage_curve_default()
		species.branches.angle_curve = foliage_curve_default()
		species.branches.curl_curve = foliage_curve_default()
		species.branches.droop_curve = foliage_curve_default()
		species.branches.radius_curve = foliage_curve_default()
		species.branches.droop = 0.15
		species.branches.gravity = 0
		species.branches.twist = 0
		species.branches.up_bias = 0
		species.branches.start_radius_ratio = 0.55
		species.branches.child_radius_ratio = 0.5
		species.branches.prune_interior = 0
		species.foliage.droop_curve = foliage_curve_default()
		species.foliage.size_curve = foliage_curve_default()
		species.foliage.leaf_width = 0.32
		species.foliage.leaf_size_variation = 0.25
		species.foliage.card_size_variation = 0.2
		species.foliage.card_aspect = 1
		species.foliage.card_tilt = 0
		species.foliage.rotation_jitter = 0.5
	}
	if from_version < 5 {
		species.branches.split_probability = 1
		species.branches.min_separation = 0
		species.branches.collision_avoidance = 0
		species.branches.light_bias = 0
		species.foliage.terminal_density = 1
	}
	species.schema_version = FOLIAGE_SPECIES_SCHEMA_VERSION
	return true
}

Foliage_Output :: struct {
	kind:            Foliage_Output_Kind,
	name:            string, // owned model stem
	material_source: string, // owned optional .bmat source
	write_lods:      bool,
	write_collision: bool,
}

Foliage_LOD :: struct {
	count:     u32,
	distances: [FOLIAGE_MAX_LODS]f32, // start distance per LOD; entry 0 is the LOD0 origin
}

// foliage_lod_populate_profile maps the species' LOD start distances onto the
// renderer's per-model max-distance table. A zero trailing entry keeps the last
// LOD unbounded and a leading zero disables the distance selector.
foliage_lod_populate_profile :: proc(
	species: ^Foliage_Species,
	settings: ^Core.Asset_LOD_Settings,
) {
	if species == nil || settings == nil do return
	settings.lod_override = Core.ASSET_LOD_AUTO
	for slot in 0 ..< Core.LOD_DISTANCE_SLOTS {
		next := slot + 1
		if next < int(species.lod.count) && next < FOLIAGE_MAX_LODS {
			settings.lod_distance[slot] = species.lod.distances[next]
		} else {
			settings.lod_distance[slot] = 0
		}
	}
}

Foliage_Animation :: struct {
	enabled:        bool,
	sway_amplitude: f32,
	sway_speed:     f32,
	bone_limit:     u32,
	clip_frames:    u32,
}

Foliage_Bone_Style :: enum u8 {
	Absolute,
	Relative,
}

// Foliage_Constraints drives the per-bone constraint metadata written into
// skeletal tree rigs (the `.bSK` CONSTRAINTS section).
Foliage_Constraints :: struct {
	enabled:           bool,
	bone_style:        Foliage_Bone_Style,
	stiffness:         f32, // 0..1
	damping:           f32, // 0..1
	bend_limit_deg:    f32,
	twist_limit_deg:   f32,
	radial_scalar:     f32,
	length_scalar:     f32,
	density:           f32,
	breakable_chance:  f32, // 0..1
}

foliage_default_constraints :: proc() -> Foliage_Constraints {
	return Foliage_Constraints {
		enabled          = true,
		bone_style       = .Relative,
		stiffness        = 0.65,
		damping          = 0.25,
		bend_limit_deg   = 35,
		twist_limit_deg  = 20,
		radial_scalar    = 1.0,
		length_scalar    = 1.0,
		density          = 0.5,
		breakable_chance = 0,
	}
}

Foliage_Collision :: struct {
	enabled:         bool,
	capsule_radius:  f32,
	capsule_height:  f32,
}

Foliage_Limits :: struct {
	max_depth:    u32,
	max_segments: u32,
	max_branches: u32,
	max_leaves:   u32,
	max_vertices: u32,
	max_triangles: u32,
}

Foliage_Species :: struct {
	id:                CoreEditor.Level_Object_ID,
	schema_version:    u32,
	name:              string, // owned
	generator:         Foliage_Profile,
	generator_version: u32,
	seed:              u64,
	seed_policy:       Foliage_Seed_Policy,
	trunk:             Foliage_Trunk,
	roots:             Foliage_Roots,
	branches:          Foliage_Branches,
	foliage:           Foliage_Leaves,
	parts:             Foliage_Parts,
	modular:           Foliage_Modular,
	variation:         Foliage_Variation,
	materials:         []Foliage_Asset_Ref,
	output:            Foliage_Output,
	lod:               Foliage_LOD,
	animation:         Foliage_Animation,
	constraints:       Foliage_Constraints,
	collision:         Foliage_Collision,
	limits:            Foliage_Limits,
}

Foliage_Diagnostic_Severity :: enum u8 {
	Info,
	Warning,
	Error,
}

Foliage_Diagnostic :: struct {
	severity: Foliage_Diagnostic_Severity,
	text:     string, // owned
}

Foliage_Validation :: struct {
	ok:          bool,
	diagnostics: [dynamic]Foliage_Diagnostic,
}

foliage_profile_name :: proc(profile: Foliage_Profile) -> string {
	index := int(profile)
	if index < 0 || index >= FOLIAGE_PROFILE_COUNT do return "Tree"
	return FOLIAGE_PROFILE_NAMES[index]
}

foliage_profile_from_index :: proc(index: i32) -> Foliage_Profile {
	if index < 0 || int(index) >= FOLIAGE_PROFILE_COUNT do return .Tree
	return Foliage_Profile(index)
}

foliage_profile_stem_name :: proc(profile: Foliage_Profile) -> string {
	index := int(profile)
	if index < 0 || index >= FOLIAGE_PROFILE_COUNT do return "tree"
	return FOLIAGE_PROFILE_STEMS[index]
}

foliage_default_output :: proc(profile: Foliage_Profile, allocator: mem.Allocator) -> Foliage_Output {
	return Foliage_Output {
		kind            = .Static,
		name            = strings.clone(foliage_profile_stem_name(profile), allocator),
		write_lods      = true,
		write_collision = true,
	}
}

foliage_species_default :: proc(
	profile: Foliage_Profile = .Tree,
	allocator: mem.Allocator = context.allocator,
) -> Foliage_Species {
	species := Foliage_Species {
		id                = CoreEditor.LEVEL_OBJECT_ID_INVALID,
		schema_version    = FOLIAGE_SPECIES_SCHEMA_VERSION,
		name              = strings.clone(foliage_profile_name(profile), allocator),
		generator         = profile,
		generator_version = FOLIAGE_GENERATOR_VERSION,
		seed              = 1337,
		seed_policy       = .Fixed,
		trunk = Foliage_Trunk {
			height     = 6.0,
			radius     = 0.22,
			taper      = 0.78,
			curvature  = 0.12,
			segments   = 6,
			stem_count = 1,
			radius_curve = foliage_curve_default(),
			stem_height_variation = 0.25,
		},
		roots = Foliage_Roots {
			enabled  = true,
			count    = 5,
			length   = 1.2,
			radius   = 0.08,
			flare    = 0.35,
			spread   = 1.0,
			segments = 3,
			length_variation = 0.3,
			curl  = 0.2,
			droop = 0.4,
		},
		branches = Foliage_Branches {
			levels           = 2,
			count            = 7,
			whorl_spacing    = 0.8,
			start_height     = 0.35,
			angle_deg        = 48,
			length_ratio     = 0.55,
			taper            = 0.6,
			curl             = 0.35,
			length_variation = 0.3,
			angle_variation  = 0.25,
			segments         = 3,
			length_curve = foliage_curve_default(),
			angle_curve  = foliage_curve_default(),
			curl_curve   = foliage_curve_default(),
			droop_curve  = foliage_curve_default(),
			radius_curve = foliage_curve_default(),
			droop              = 0.15,
			gravity            = 0,
			twist              = 0,
			up_bias            = 0,
			start_radius_ratio = 0.55,
			child_radius_ratio = 0.5,
			prune_interior     = 0,
			split_probability   = 1,
			min_separation      = 0,
			collision_avoidance = 0,
			light_bias          = 0,
		},
		foliage = Foliage_Leaves {
			representation    = .Cards,
			density           = 2.5,
			cluster_size      = 3,
			leaf_size         = 0.22,
			card_size         = 0.55,
			cards_per_cluster = 2,
			start_depth       = 1,
			droop             = 0.25,
			color             = {0.24, 0.42, 0.16},
			droop_curve      = foliage_curve_default(),
			size_curve       = foliage_curve_default(),
			leaf_width       = 0.32,
			leaf_size_variation = 0.25,
			card_size_variation = 0.2,
			card_aspect      = 1.0,
			card_tilt        = 0,
			rotation_jitter  = 0.5,
			terminal_density = 1.0,
		},
		parts = Foliage_Parts {
			separate_trunk_branches = false,
			trunk_reuse = Foliage_Asset_Ref{kind = .Model},
			branch_reuse = Foliage_Asset_Ref{kind = .Model},
		},
		variation = foliage_default_variation(),
		output = foliage_default_output(profile, allocator),
		lod = Foliage_LOD {
			count     = 4,
			distances = {0, 15, 40, 90},
		},
		animation = Foliage_Animation {
			enabled        = true,
			sway_amplitude = 0.08,
			sway_speed     = 1.5,
			bone_limit     = 64,
			clip_frames    = 8,
		},
		constraints = foliage_default_constraints(),
		collision = Foliage_Collision {
			enabled        = true,
			capsule_radius = 0.35,
			capsule_height = 1.5,
		},
		limits = Foliage_Limits {
			max_depth     = 4,
			max_segments  = 512,
			max_branches  = 128,
			max_leaves    = 2048,
			max_vertices  = 65536,
			max_triangles = 131072,
		},
	}

	switch profile {
	case .Tree:
		// defaults above
	case .Shrub:
		species.trunk.height = 1.4
		species.trunk.radius = 0.06
		species.trunk.taper = 0.85
		species.trunk.curvature = 0.22
		species.trunk.segments = 4
		species.trunk.stem_count = 5
		species.roots = {}
		species.branches.levels = 1
		species.branches.count = 4
		species.branches.start_height = 0.2
		species.branches.angle_deg = 55
		species.branches.length_ratio = 0.45
		species.branches.segments = 2
		species.foliage.density = 4
		species.foliage.cluster_size = 4
		species.foliage.leaf_size = 0.12
		species.foliage.card_size = 0.35
		species.foliage.start_depth = 0
		species.foliage.color = {0.28, 0.46, 0.18}
	case .Grass:
		species.trunk.height = 0.8
		species.trunk.radius = 0.015
		species.trunk.taper = 0.9
		species.trunk.curvature = 0.3
		species.trunk.segments = 3
		species.trunk.stem_count = 10
		species.roots = {}
		species.branches.levels = 0
		species.branches.count = 0
		species.foliage.representation = .Full
		species.foliage.density = 6
		species.foliage.cluster_size = 2
		species.foliage.leaf_size = 0.06
		species.foliage.start_depth = 0
		species.foliage.color = {0.3, 0.5, 0.18}
	case .Flower:
		species.trunk.height = 0.9
		species.trunk.radius = 0.025
		species.trunk.taper = 0.9
		species.trunk.curvature = 0.15
		species.trunk.segments = 4
		species.roots = {}
		species.branches.levels = 0
		species.branches.count = 0
		species.foliage.representation = .Full
		species.foliage.density = 3
		species.foliage.cluster_size = 2
		species.foliage.leaf_size = 0.1
		species.foliage.start_depth = 0
		species.foliage.color = {0.32, 0.48, 0.2}
	case .Fern:
		species.trunk.height = 0.7
		species.trunk.radius = 0.03
		species.trunk.taper = 0.95
		species.trunk.curvature = 0.5
		species.trunk.segments = 4
		species.trunk.stem_count = 6
		species.roots = {}
		species.branches.levels = 1
		species.branches.count = 6
		species.branches.start_height = 0.15
		species.branches.angle_deg = 65
		species.branches.length_ratio = 0.7
		species.branches.segments = 2
		species.foliage.density = 5
		species.foliage.cluster_size = 2
		species.foliage.leaf_size = 0.12
		species.foliage.card_size = 0.3
		species.foliage.start_depth = 0
		species.foliage.color = {0.22, 0.48, 0.16}
	case .Vine:
		species.trunk.height = 5
		species.trunk.radius = 0.05
		species.trunk.taper = 0.85
		species.trunk.curvature = 0.6
		species.trunk.segments = 8
		species.trunk.stem_count = 2
		species.roots = {}
		species.branches.levels = 1
		species.branches.count = 5
		species.branches.start_height = 0.2
		species.branches.angle_deg = 60
		species.branches.length_ratio = 0.35
		species.branches.segments = 2
		species.foliage.density = 3
		species.foliage.cluster_size = 3
		species.foliage.leaf_size = 0.16
		species.foliage.card_size = 0.4
		species.foliage.start_depth = 0
		species.foliage.color = {0.2, 0.44, 0.17}
	case .Reed:
		species.trunk.height = 1.8
		species.trunk.radius = 0.02
		species.trunk.taper = 0.9
		species.trunk.curvature = 0.15
		species.trunk.segments = 4
		species.trunk.stem_count = 12
		species.roots = {}
		species.branches.levels = 0
		species.branches.count = 0
		species.foliage.representation = .Full
		species.foliage.density = 3
		species.foliage.cluster_size = 1
		species.foliage.leaf_size = 0.35
		species.foliage.card_size = 0.45
		species.foliage.start_depth = 0
		species.foliage.color = {0.36, 0.5, 0.2}
	case .Fallen_Log:
		species.trunk.height = 4
		species.trunk.radius = 0.3
		species.trunk.taper = 0.55
		species.trunk.curvature = 0.05
		species.trunk.segments = 5
		species.roots = {}
		species.branches.levels = 1
		species.branches.count = 4
		species.branches.start_height = 0.25
		species.branches.angle_deg = 80
		species.branches.length_ratio = 0.35
		species.foliage.start_depth = 0
		species.foliage.color = {0.26, 0.42, 0.15}
	case .Generic:
		species.trunk.height = 2.5
		species.trunk.radius = 0.08
		species.trunk.stem_count = 3
		species.branches.levels = 1
		species.branches.count = 5
		species.foliage.start_depth = 0
	}
	return species
}

foliage_species_free :: proc(species: ^Foliage_Species, allocator: mem.Allocator = context.allocator) {
	if species == nil do return
	if len(species.name) > 0 do delete(species.name, allocator)
	if len(species.output.name) > 0 do delete(species.output.name, allocator)
	if len(species.output.material_source) > 0 do delete(species.output.material_source, allocator)
	if len(species.parts.trunk_reuse.source) > 0 do delete(species.parts.trunk_reuse.source, allocator)
	if len(species.parts.branch_reuse.source) > 0 do delete(species.parts.branch_reuse.source, allocator)
	for &att in species.modular.attachments {
		if len(att.socket_name) > 0 do delete(att.socket_name, allocator)
		if len(att.asset.source) > 0 do delete(att.asset.source, allocator)
	}
	if species.modular.attachments != nil do delete(species.modular.attachments, allocator)
	for &ref in species.materials {
		if len(ref.source) > 0 do delete(ref.source, allocator)
	}
	if species.materials != nil do delete(species.materials, allocator)
	species^ = {}
}

foliage_species_clone :: proc(
	src: ^Foliage_Species,
	allocator: mem.Allocator = context.allocator,
) -> Foliage_Species {
	out: Foliage_Species
	if src == nil do return out
	out = src^
	out.name = ""
	out.output.name = ""
	out.output.material_source = ""
	out.parts.trunk_reuse.source = ""
	out.parts.branch_reuse.source = ""
	out.modular.attachments = nil
	out.materials = nil
	if len(src.name) > 0 do out.name = strings.clone(src.name, allocator)
	if len(src.output.name) > 0 do out.output.name = strings.clone(src.output.name, allocator)
	if len(src.output.material_source) > 0 {
		out.output.material_source = strings.clone(src.output.material_source, allocator)
	}
	if len(src.parts.trunk_reuse.source) > 0 {
		out.parts.trunk_reuse.source = strings.clone(src.parts.trunk_reuse.source, allocator)
	}
	if len(src.parts.branch_reuse.source) > 0 {
		out.parts.branch_reuse.source = strings.clone(src.parts.branch_reuse.source, allocator)
	}
	if len(src.modular.attachments) > 0 {
		attachments := make([]Foliage_Modular_Attachment, len(src.modular.attachments), allocator)
		for att, i in src.modular.attachments {
			attachments[i] = att
			if len(att.socket_name) > 0 {
				attachments[i].socket_name = strings.clone(att.socket_name, allocator)
			}
			if len(att.asset.source) > 0 {
				attachments[i].asset.source = strings.clone(att.asset.source, allocator)
			}
		}
		out.modular.attachments = attachments
	}
	if len(src.materials) > 0 {
		refs := make([]Foliage_Asset_Ref, len(src.materials), allocator)
		for ref, i in src.materials {
			refs[i] = ref
			if len(ref.source) > 0 do refs[i].source = strings.clone(ref.source, allocator)
		}
		out.materials = refs
	}
	return out
}

foliage_validation_add :: proc(
	validation: ^Foliage_Validation,
	severity: Foliage_Diagnostic_Severity,
	text: string,
	allocator: mem.Allocator = context.allocator,
) {
	append(&validation.diagnostics, Foliage_Diagnostic {
		severity = severity,
		text     = strings.clone(text, allocator),
	})
	if severity == .Error do validation.ok = false
}

foliage_validation_free :: proc(
	validation: ^Foliage_Validation,
	allocator: mem.Allocator = context.allocator,
) {
	if validation == nil do return
	for &diag in validation.diagnostics {
		if len(diag.text) > 0 do delete(diag.text, allocator)
	}
	delete(validation.diagnostics)
	validation^ = {}
}

foliage_species_validate :: proc(
	species: ^Foliage_Species,
	allocator: mem.Allocator = context.allocator,
) -> Foliage_Validation {
	validation := Foliage_Validation{ok = true}
	if species == nil {
		foliage_validation_add(&validation, .Error, "species is null", allocator)
		return validation
	}
	if species.schema_version > FOLIAGE_SPECIES_SCHEMA_VERSION {
		foliage_validation_add(
			&validation, .Error,
			fmt.tprintf(
				"species schema %d is newer than supported schema %d",
				species.schema_version, FOLIAGE_SPECIES_SCHEMA_VERSION,
			),
			allocator,
		)
	}
	if int(species.generator) >= FOLIAGE_PROFILE_COUNT {
		foliage_validation_add(&validation, .Error, "unknown foliage profile", allocator)
	}
	if !(species.trunk.height > 0.01) {
		foliage_validation_add(&validation, .Error, "trunk height must be positive", allocator)
	}
	if !(species.trunk.radius > 0.0005) {
		foliage_validation_add(&validation, .Error, "trunk radius must be positive", allocator)
	}
	if species.trunk.segments == 0 {
		foliage_validation_add(&validation, .Error, "trunk needs at least one segment", allocator)
	}
	if species.trunk.stem_count == 0 {
		foliage_validation_add(&validation, .Error, "species needs at least one stem", allocator)
	}
	if species.trunk.taper < 0 || species.trunk.taper > 1 {
		foliage_validation_add(&validation, .Error, "trunk taper must be between 0 and 1", allocator)
	}
	if species.branches.levels > species.limits.max_depth {
		foliage_validation_add(
			&validation, .Warning,
			"branch levels exceed the depth limit and will be clamped", allocator,
		)
	}
	if species.branches.start_height < 0 || species.branches.start_height > 1 {
		foliage_validation_add(
			&validation, .Error, "branch start height must be between 0 and 1", allocator,
		)
	}
	if !(species.branches.split_probability >= 0 && species.branches.split_probability <= 1) {
		foliage_validation_add(
			&validation, .Warning, "branch split probability will be clamped to 0..1", allocator,
		)
	}
	if species.branches.min_separation < 0 {
		foliage_validation_add(
			&validation, .Warning, "branch minimum separation cannot be negative and will be clamped to 0", allocator,
		)
	}
	if !(species.branches.collision_avoidance >= 0 && species.branches.collision_avoidance <= 1) {
		foliage_validation_add(
			&validation, .Warning, "branch collision avoidance will be clamped to 0..1", allocator,
		)
	}
	if !(species.branches.light_bias >= -2 && species.branches.light_bias <= 2) {
		foliage_validation_add(
			&validation, .Warning, "branch light bias will be clamped to -2..2", allocator,
		)
	}
	if species.foliage.terminal_density < 0 {
		foliage_validation_add(
			&validation, .Warning, "terminal density cannot be negative and will be clamped to 0", allocator,
		)
	}
	if species.foliage.density < 0 {
		foliage_validation_add(&validation, .Error, "foliage density cannot be negative", allocator)
	}
	if species.foliage.density > 0 {
		switch species.foliage.representation {
		case .Full:
			if !(species.foliage.leaf_size > 0) {
				foliage_validation_add(&validation, .Error, "leaf size must be positive", allocator)
			}
			if species.foliage.cluster_size == 0 {
				foliage_validation_add(&validation, .Error, "full leaves need a cluster size above zero", allocator)
			}
		case .Cards, .Hybrid:
			if !(species.foliage.card_size > 0) {
				foliage_validation_add(&validation, .Error, "card size must be positive", allocator)
			}
			if species.foliage.cards_per_cluster == 0 {
				foliage_validation_add(&validation, .Error, "cards need at least one card per cluster", allocator)
			}
		}
	}
	if species.lod.count == 0 || species.lod.count > FOLIAGE_MAX_LODS {
		foliage_validation_add(
			&validation, .Error,
			fmt.tprintf("LOD count must be between 1 and %d", FOLIAGE_MAX_LODS), allocator,
		)
	} else {
		previous := f32(0)
		for lod in 0 ..< species.lod.count {
			distance := species.lod.distances[lod]
			valid := distance >= 0 && distance <= 1e9
			if lod > 0 do valid = valid && distance > previous
			if !valid {
				if lod == 0 {
					foliage_validation_add(
						&validation, .Error,
						"LOD 0 transition distance must be finite and non-negative",
						allocator,
					)
				} else {
					foliage_validation_add(
						&validation, .Error,
						fmt.tprintf(
							"LOD %d transition distance must be finite and greater than LOD %d",
							lod, lod - 1,
						),
						allocator,
					)
				}
			}
			previous = distance
		}
	}
	if species.limits.max_depth == 0 ||
	   species.limits.max_segments == 0 ||
	   species.limits.max_branches == 0 ||
	   species.limits.max_leaves == 0 ||
	   species.limits.max_vertices == 0 ||
	   species.limits.max_triangles == 0 {
		foliage_validation_add(&validation, .Error, "generation limits must be non-zero", allocator)
	}
	if len(species.name) == 0 {
		foliage_validation_add(&validation, .Warning, "species has no name; a default name is used", allocator)
	}
	if len(species.output.name) == 0 {
		foliage_validation_add(&validation, .Warning, "output has no model name; a default name is used", allocator)
	}
	if species.output.kind == .Skeletal &&
	   (species.animation.bone_limit == 0 || species.animation.bone_limit > FOLIAGE_RUNTIME_MAX_JOINTS) {
		foliage_validation_add(
			&validation, .Error,
			fmt.tprintf(
				"skeletal bone limit must be between 1 and %d", FOLIAGE_RUNTIME_MAX_JOINTS,
			),
			allocator,
		)
	}
	if species.constraints.enabled {
		if !(species.constraints.stiffness >= 0 && species.constraints.stiffness <= 1) {
			foliage_validation_add(&validation, .Error, "constraint stiffness must be between 0 and 1", allocator)
		}
		if !(species.constraints.damping >= 0 && species.constraints.damping <= 1) {
			foliage_validation_add(&validation, .Error, "constraint damping must be between 0 and 1", allocator)
		}
		if !(species.constraints.bend_limit_deg >= 0 && species.constraints.bend_limit_deg <= 180) {
			foliage_validation_add(&validation, .Error, "constraint bend limit must be between 0 and 180 degrees", allocator)
		}
		if !(species.constraints.twist_limit_deg >= 0 && species.constraints.twist_limit_deg <= 180) {
			foliage_validation_add(&validation, .Error, "constraint twist limit must be between 0 and 180 degrees", allocator)
		}
		if !(species.constraints.radial_scalar >= 0) {
			foliage_validation_add(&validation, .Error, "constraint radial scalar cannot be negative", allocator)
		}
		if !(species.constraints.length_scalar >= 0) {
			foliage_validation_add(&validation, .Error, "constraint length scalar cannot be negative", allocator)
		}
		if !(species.constraints.density >= 0) {
			foliage_validation_add(&validation, .Error, "constraint density cannot be negative", allocator)
		}
		if !(species.constraints.breakable_chance >= 0 && species.constraints.breakable_chance <= 1) {
			foliage_validation_add(&validation, .Warning, "constraint breakable chance will be clamped to 0..1", allocator)
		}
	}
	if species.animation.enabled {
		if species.animation.clip_frames < FOLIAGE_CLIP_FRAMES_MIN ||
		   species.animation.clip_frames > FOLIAGE_CLIP_FRAMES_MAX {
			foliage_validation_add(
				&validation, .Warning,
				fmt.tprintf(
					"animation clip frames will be clamped to %d..%d",
					FOLIAGE_CLIP_FRAMES_MIN, FOLIAGE_CLIP_FRAMES_MAX,
				),
				allocator,
			)
		}
		if !(species.animation.sway_amplitude >= 0 && species.animation.sway_amplitude <= 1) {
			foliage_validation_add(
				&validation, .Warning, "animation sway amplitude will be clamped to 0..1", allocator,
			)
		}
	}
	if species.variation.count == 0 || species.variation.count > FOLIAGE_MAX_VARIANTS {
		foliage_validation_add(
			&validation, .Error,
			fmt.tprintf("variant count must be between 1 and %d", FOLIAGE_MAX_VARIANTS), allocator,
		)
	}
	if !(species.variation.spread >= 0 && species.variation.spread <= 1) {
		foliage_validation_add(&validation, .Error, "variation spread must be between 0 and 1", allocator)
	}
	if len(species.materials) > FOLIAGE_MAX_MATERIALS {
		foliage_validation_add(&validation, .Error, "too many material references", allocator)
	}
	for &ref, i in species.materials {
		if len(ref.source) == 0 {
			foliage_validation_add(
				&validation, .Warning,
				fmt.tprintf("material reference %d has an empty source", i), allocator,
			)
		}
	}
	has_part_reuse := len(species.parts.trunk_reuse.source) > 0 || len(species.parts.branch_reuse.source) > 0
	if !species.parts.separate_trunk_branches && has_part_reuse {
		foliage_validation_add(
			&validation, .Warning,
			"trunk/branch reuse is ignored unless separate trunk/branch meshes is enabled", allocator,
		)
	}
	if species.parts.separate_trunk_branches && species.output.kind == .Skeletal && has_part_reuse {
		foliage_validation_add(
			&validation, .Warning,
			"reused split parts must share the species skeleton; regenerate the part if the rig changed",
			allocator,
		)
	}
	if len(species.parts.trunk_reuse.source) > 0 && species.parts.trunk_reuse.kind != .Model {
		foliage_validation_add(&validation, .Warning, "trunk reuse should reference a model asset", allocator)
	}
	if len(species.parts.branch_reuse.source) > 0 && species.parts.branch_reuse.kind != .Model {
		foliage_validation_add(&validation, .Warning, "branch reuse should reference a model asset", allocator)
	}
	if len(species.modular.attachments) > FOLIAGE_MAX_MODULAR_ASSETS {
		foliage_validation_add(
			&validation, .Error,
			fmt.tprintf("too many modular attachments (max %d)", FOLIAGE_MAX_MODULAR_ASSETS), allocator,
		)
	}
	for &att, i in species.modular.attachments {
		if int(att.socket_kind) >= FOLIAGE_SOCKET_KIND_COUNT {
			foliage_validation_add(
				&validation, .Error, fmt.tprintf("modular attachment %d has an unknown socket kind", i), allocator,
			)
		}
		if len(att.asset.source) == 0 {
			foliage_validation_add(
				&validation, .Warning,
				fmt.tprintf("modular attachment %d has no asset source; procedural fallback is used", i),
				allocator,
			)
		} else if att.asset.kind != .Model {
			foliage_validation_add(
				&validation, .Warning, fmt.tprintf("modular attachment %d should reference a model asset", i), allocator,
			)
		}
		if !(att.scale > 0 && att.scale <= 1000) {
			foliage_validation_add(
				&validation, .Warning, fmt.tprintf("modular attachment %d scale will be clamped to 1", i), allocator,
			)
		}
	}
	return validation
}
