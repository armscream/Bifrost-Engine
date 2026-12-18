// Engine/src/Core/physics_material.odin
//
// Physics surface material asset values and friction/restitution combine rules.
// Shapes reference a `.bphysmat` asset through `Physics_Shape_Desc.material_asset`;
// non-zero per-shape surface values override the material values.
package Core

import "core:math"

PHYSICS_MATERIAL_NAME_MAX :: 64

Physics_Material_Combine :: enum u8 {
	Default  = 0,
	Average  = 1,
	Minimum  = 2,
	Maximum  = 3,
	Multiply = 4,
}

Physics_Material :: struct {
	name:                [PHYSICS_MATERIAL_NAME_MAX]u8,
	name_len:            u32,
	surface:             Physics_Surface,
	friction_combine:    Physics_Material_Combine,
	restitution_combine: Physics_Material_Combine,
}

physics_material_name :: proc(material: ^Physics_Material) -> string {
	if material == nil do return ""
	n := int(min(material.name_len, u32(len(material.name))))
	return string(material.name[:n])
}

// physics_material_combine_value applies a combine rule. `Default` preserves
// Box3D's own mixing (geometric mean for friction, maximum for restitution).
// When two non-default rules meet, the stronger rule wins.
physics_material_combine_value :: proc "contextless" (
	rule_a, rule_b: Physics_Material_Combine,
	a, b: f32,
	is_friction: bool,
) -> f32 {
	rule := rule_a
	if rule == .Default {
		rule = rule_b
	} else if rule_b != .Default && rule_b > rule {
		rule = rule_b
	}
	switch rule {
	case .Default:
		if is_friction do return math.sqrt(max(a * b, f32(0)))
		return max(a, b)
	case .Average:
		return (a + b) * 0.5
	case .Minimum:
		return min(a, b)
	case .Maximum:
		return max(a, b)
	case .Multiply:
		return a * b
	}
	return is_friction ? math.sqrt(max(a * b, f32(0))) : max(a, b)
}
