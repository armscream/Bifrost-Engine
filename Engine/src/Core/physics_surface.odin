// Engine/src/Core/physics_surface.odin
//
// Runtime surface-material query shared by vehicles, character movers and the
// terrain system. A provider (BF_Editor_Level in authoring, the runtime map or
// a test) answers with the material response at a world XZ position. With no
// provider or no hit the surface is hard dry ground.
package Core

Physics_Surface_Sample :: struct {
	friction_scale:     f32,
	rolling_resistance: f32,
	sinkage:            f32,
	drag:               f32,
	softness:           f32,
	material_id:        u32,
}

Physics_Surface_Query_Proc :: proc "c" (user: rawptr, x, z: f32, out: ^Physics_Surface_Sample) -> bool

@(private)
PHYSICS_SURFACE_PROVIDER :: struct {
	user:  rawptr,
	query: Physics_Surface_Query_Proc,
}

@(private)
PHYSICS_SURFACE_PROVIDER_VALUE: PHYSICS_SURFACE_PROVIDER

physics_surface_sample_default :: proc() -> Physics_Surface_Sample {
	return Physics_Surface_Sample {
		friction_scale     = 1.0,
		rolling_resistance = 0.0,
		sinkage            = 0.0,
		drag               = 0.0,
		softness           = 0.0,
		material_id        = 0,
	}
}

// engine_physics_surface_set_provider installs the runtime surface provider.
// Query returns false to fall back to the hard-surface default.
engine_physics_surface_set_provider :: proc(
	user: rawptr,
	query: Physics_Surface_Query_Proc,
) {
	PHYSICS_SURFACE_PROVIDER_VALUE = PHYSICS_SURFACE_PROVIDER{user = user, query = query}
}

engine_physics_surface_clear_provider :: proc() {
	PHYSICS_SURFACE_PROVIDER_VALUE = {}
}

engine_physics_surface_sample :: proc(x, z: f32) -> Physics_Surface_Sample {
	sample := physics_surface_sample_default()
	query := PHYSICS_SURFACE_PROVIDER_VALUE.query
	if query != nil {
		out: Physics_Surface_Sample
		if query(PHYSICS_SURFACE_PROVIDER_VALUE.user, x, z, &out) {
			return out
		}
	}
	return sample
}
