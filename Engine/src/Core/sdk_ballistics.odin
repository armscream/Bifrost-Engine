// Engine/src/Core/sdk_ballistics.odin
//
// Core SDK surface for the optional BF_Ballistics plugin. Game code and other
// modules use these helpers; no vendor or plugin-private type crosses the
// boundary. The plugin resolves `.bballistic` profiles and `.barmor` materials
// through the engine asset database and performs all spatial queries through
// the physics service.

package Core

import mth "BF_Math"

BALLISTICS_SERVICE_NAME :: "BF_Ballistics.Service"
BALLISTICS_SERVICE_VERSION :: u32(1)

BALLISTICS_MAX_SPREAD_COUNT :: 64
BALLISTICS_MAX_PROJECTILES_PER_GROUP :: 64
BALLISTICS_DEFAULT_MAX_TRACES_PER_TICK :: 256
BALLISTICS_DEFAULT_MAX_ACTIVE :: 1024

Ballistics_Projectile_Handle :: distinct u64
Ballistics_Group_Handle :: distinct u64
BALLISTICS_PROJECTILE_HANDLE_INVALID :: Ballistics_Projectile_Handle(0)
BALLISTICS_GROUP_HANDLE_INVALID :: Ballistics_Group_Handle(0)

Ballistics_Curve_ID :: distinct u32
BALLISTICS_CURVE_NONE :: Ballistics_Curve_ID(0xFFFFFFFF)

Ballistics_Performance :: enum u8 {
	Hitscan,
	Cheap,
	Standard,
	Full,
	Custom,
}

Ballistics_Feature :: enum u8 {
	Gravity,
	Drag,
	Ballistic_Coefficient,
	Wind,
	Penetration,
	Ricochet,
	Speed_Degradation,
	Material_Penetration,
	Substep,
	Swept_Query,
	Deterministic_Spread,
}

Ballistics_Features :: bit_set[Ballistics_Feature; u16]

Ballistics_Spread_Pattern :: enum u8 {
	Single,
	Cone,
	Circular,
	Ring,
	Hemisphere,
	Sphere,
	Grid,
	Star,
	Custom,
}

Ballistics_Distribution :: enum u8 {
	Uniform,
	Random,
	Gaussian,
	Stratified,
}

Ballistics_Penetration_Model :: enum u8 {
	Approximate_RHA,
	Long_Rod,
	Chemical,
	Custom_Curve,
}

Ballistics_Drag_Model :: enum u8 {
	Sphere,
	Long_Rod,
	G1,
	G7,
	Custom,
}

Ballistics_Event_Kind :: enum u8 {
	Hit,
	Penetrated,
	Ricochet,
	Stopped,
	Explosion,
	Fragment_Spawned,
}

Ballistics_Limits :: struct {
	max_ricochets:    u8,
	max_penetrations: u8,
	max_distance:     f32,
	max_time:         f32,
	max_substeps:     u8,
	max_impacts:      u16,
}

Ballistics_Curve_Point :: struct {
	x, y: f32,
}

// Ballistics_Projectile_Profile is the POD mirror of a cooked `.bballistic`
// record. `name` is a fixed-size UTF-8 buffer so the record can cross the DLL
// boundary without owning memory. Curve references are plugin curve handles.
Ballistics_Projectile_Profile :: struct {
	name:                      [64]u8,
	name_len:                  u32,
	performance:               Ballistics_Performance,
	feature_override:          bool,
	features:                  Ballistics_Features,
	limits:                    Ballistics_Limits,
	mass:                      f32,
	caliber_mm:                f32,
	cross_section:             f32,
	ballistic_coefficient:     f32,
	drag_model:                Ballistics_Drag_Model,
	muzzle_velocity:           f32,
	gravity_scale:             f32,
	wind_response:             f32,
	collision_radius:          f32,
	penetration_model:         Ballistics_Penetration_Model,
	penetration_curve:         Ballistics_Curve_ID,
	speed_loss_per_mm_rha:     f32,
	ricochet_angle_curve:      Ballistics_Curve_ID,
	ricochet_energy_retention: f32,
	ricochet_scatter_deg:      f32,
	impact_effect:             Asset_ID,
	impact_decal:              Asset_ID,
	tracer_effect:             Asset_ID,
	damage_payload:            u32,
}

// Ballistics_Material mirrors a `.barmor` record. `material_id` is the id
// stored in a shape's user pointer (as an integer address) or supplied by the
// caller when resolving impact materials.
Ballistics_Material :: struct {
	name:                  [64]u8,
	name_len:              u32,
	material_id:           u32,
	flags:                 u32,
	rha_per_mm:            f32,
	hardness:              f32,
	density:               f32,
	softness:              f32,
	critical_angle_deg:    f32,
	energy_retention:      f32,
	scatter_deg:           f32,
	overmatch:             f32,
	normalization:         f32,
	spall:                 f32,
	exit_modifier:         f32,
	nominal_thickness_mm:  f32,
	ricochet_angle_curve:  Ballistics_Curve_ID,
	penetration_curve:     Ballistics_Curve_ID,
}

Ballistics_Spread_Desc :: struct {
	pattern:           Ballistics_Spread_Pattern,
	distribution:      Ballistics_Distribution,
	count:             u16,
	inner_angle_deg:   f32,
	outer_angle_deg:   f32,
	radius:            f32,
	axis:              mth.Vec3,
	roll_deg:          f32,
	jitter_deg:        f32,
	seed:              u64,
	custom_directions: [^]mth.Vec3,
	custom_count:      u16,
}

// Ballistics_Spawn_Desc spawns one projectile (count <= 1) or a spread group.
// `profile` is a `.bballistic` Asset_ID resolved against the engine asset DB.
Ballistics_Spawn_Desc :: struct {
	profile:            Asset_ID,
	origin:             mth.Vec3,
	direction:          mth.Vec3,
	speed:              f32,
	owner_entity:       Entity_Handle,
	group:              Ballistics_Group_Handle,
	spread:             Ballistics_Spread_Desc,
	inherited_velocity: mth.Vec3,
	seed:               u64,
}

// Ballistics_Explosion_Desc applies radial impulse and optional fragments.
// `damage_curve` is sampled at normalized distance (0 = centre, 1 = edge) and
// multiplies the impulse; BALLISTICS_CURVE_NONE uses linear falloff.
Ballistics_Explosion_Desc :: struct {
	origin:           mth.Vec3,
	radius:           f32,
	damage_curve:     Ballistics_Curve_ID,
	impulse:          f32,
	line_of_sight:    bool,
	fragment_profile: Asset_ID,
	fragment_count:   u16,
	fragment_spread:  Ballistics_Spread_Desc,
	owner_entity:     Entity_Handle,
	seed:             u64,
}

Ballistics_Event :: struct {
	kind:              Ballistics_Event_Kind,
	projectile:        Ballistics_Projectile_Handle,
	group:             Ballistics_Group_Handle,
	position:          mth.Vec3,
	normal:            mth.Vec3,
	direction:         mth.Vec3,
	body:              Physics_Body_Handle,
	shape:             Physics_Shape_Handle,
	owner:             Entity_Handle,
	material:          u32,
	speed:             f32,
	energy:            f32,
	thickness_mm:      f32,
	effective_rha_mm:  f32,
	radius:            f32,
	penetration_count: u8,
	ricochet_count:    u8,
	profile:           Asset_ID,
	seed:              u64,
	damage_payload:    u32,
}

Ballistics_Budget_Stats :: struct {
	active_projectiles:  u32,
	active_groups:       u32,
	traces_this_tick:    u32,
	max_traces_per_tick: u32,
	max_active:          u32,
	tick:                u64,
}

// Ballistics_Service_ABI mirrors the BF_Ballistics plugin vtable. Field order
// must stay in lockstep with the plugin's Ballistics_Service (the plugin
// asserts the layout).
Ballistics_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	service_version: proc() -> u32,

	trace: proc(
		desc: Ballistics_Spawn_Desc,
		out: [^]Ballistics_Event,
		capacity: u32,
	) -> u32,
	spawn: proc(
		desc: Ballistics_Spawn_Desc,
	) -> (Ballistics_Group_Handle, u32, Physics_Service_Result),
	cancel_group:      proc(group: Ballistics_Group_Handle),
	cancel_projectile: proc(projectile: Ballistics_Projectile_Handle),
	explode:           proc(desc: Ballistics_Explosion_Desc) -> Physics_Service_Result,
	set_wind:          proc(enabled: bool, wind: mth.Vec3),
	set_budget:        proc(max_traces_per_tick: u32, max_active: u32),
	poll_events:       proc(out: [^]Ballistics_Event, capacity: u32) -> u32,

	// Appended: explicit stepping for tests/editor ranges plus authoring
	// helpers. Existing offsets stay valid.
	step: proc(dt: f32),
	profile_load: proc(profile: Asset_ID) -> Physics_Service_Result,
	profile_get:  proc(profile: Asset_ID, out: ^Ballistics_Projectile_Profile) -> bool,
	material_load: proc(asset: Asset_ID) -> (u32, Physics_Service_Result),
	material_get:  proc(material_id: u32, out: ^Ballistics_Material) -> bool,
	curve_register: proc(
		points: [^]Ballistics_Curve_Point,
		count: u32,
	) -> Ballistics_Curve_ID,
	curve_sample: proc(curve: Ballistics_Curve_ID, x: f32) -> f32,
	budget_stats: proc(out: ^Ballistics_Budget_Stats),
	reset: proc(),
	spread_preview: proc(
		desc: Ballistics_Spread_Desc,
		direction: mth.Vec3,
		out: [^]mth.Vec3,
		capacity: u32,
	) -> u32,
}

@(private)
ballistics_service :: proc() -> ^Ballistics_Service_ABI {
	return service_abi(BALLISTICS_SERVICE_NAME, Ballistics_Service_ABI)
}

// engine_ballistics_version returns the plugin ABI version, 0 when the plugin
// is not loaded.
engine_ballistics_version :: proc() -> u32 {
	svc := ballistics_service()
	if svc == nil || svc.service_version == nil do return 0
	return svc.service_version()
}

// engine_ballistics_trace performs one immediate swept trace with no
// persistent projectile (hitscan and AI). Events are written to `out`.
engine_ballistics_trace :: proc(
	desc: Ballistics_Spawn_Desc,
	out: [^]Ballistics_Event = nil,
	capacity: u32 = 0,
) -> u32 {
	svc := ballistics_service()
	if svc == nil || svc.trace == nil do return 0
	return svc.trace(desc, out, capacity)
}

// engine_ballistics_spawn spawns a projectile or a spread group. `desc.group`
// of zero creates a new group; a valid handle appends to that group.
engine_ballistics_spawn :: proc(
	desc: Ballistics_Spawn_Desc,
) -> (Ballistics_Group_Handle, u32, Physics_Service_Result) {
	svc := ballistics_service()
	if svc == nil || svc.spawn == nil {
		return BALLISTICS_GROUP_HANDLE_INVALID, 0, Physics_Service_Result{error = .Service_Missing}
	}
	return svc.spawn(desc)
}

engine_ballistics_cancel_group :: proc(group: Ballistics_Group_Handle) {
	svc := ballistics_service()
	if svc == nil || svc.cancel_group == nil do return
	svc.cancel_group(group)
}

engine_ballistics_cancel_projectile :: proc(projectile: Ballistics_Projectile_Handle) {
	svc := ballistics_service()
	if svc == nil || svc.cancel_projectile == nil do return
	svc.cancel_projectile(projectile)
}

engine_ballistics_explode :: proc(desc: Ballistics_Explosion_Desc) -> Physics_Service_Result {
	svc := ballistics_service()
	if svc == nil || svc.explode == nil do return Physics_Service_Result{error = .Service_Missing}
	return svc.explode(desc)
}

engine_ballistics_set_wind :: proc(enabled: bool, wind: mth.Vec3) {
	svc := ballistics_service()
	if svc == nil || svc.set_wind == nil do return
	svc.set_wind(enabled, wind)
}

engine_ballistics_set_budget :: proc(max_traces_per_tick: u32, max_active: u32) {
	svc := ballistics_service()
	if svc == nil || svc.set_budget == nil do return
	svc.set_budget(max_traces_per_tick, max_active)
}

engine_ballistics_poll_events :: proc(out: [^]Ballistics_Event, capacity: u32) -> u32 {
	svc := ballistics_service()
	if svc == nil || svc.poll_events == nil do return 0
	return svc.poll_events(out, capacity)
}

// engine_ballistics_step advances active projectiles by dt. The plugin also
// registers a game-tick system; this entry point serves tests and editor ranges.
engine_ballistics_step :: proc(dt: f32) {
	svc := ballistics_service()
	if svc == nil || svc.step == nil do return
	svc.step(dt)
}

engine_ballistics_profile_load :: proc(profile: Asset_ID) -> Physics_Service_Result {
	svc := ballistics_service()
	if svc == nil || svc.profile_load == nil do return Physics_Service_Result{error = .Service_Missing}
	if profile == ASSET_INVALID do return Physics_Service_Result{error = .Invalid_Argument}
	return svc.profile_load(profile)
}

engine_ballistics_profile_get :: proc(
	profile: Asset_ID,
	out: ^Ballistics_Projectile_Profile,
) -> bool {
	if out == nil do return false
	out^ = {}
	svc := ballistics_service()
	if svc == nil || svc.profile_get == nil do return false
	return svc.profile_get(profile, out)
}

engine_ballistics_material_load :: proc(
	asset: Asset_ID,
) -> (u32, Physics_Service_Result) {
	svc := ballistics_service()
	if svc == nil || svc.material_load == nil {
		return 0, Physics_Service_Result{error = .Service_Missing}
	}
	if asset == ASSET_INVALID do return 0, Physics_Service_Result{error = .Invalid_Argument}
	return svc.material_load(asset)
}

engine_ballistics_material_get :: proc(
	material_id: u32,
	out: ^Ballistics_Material,
) -> bool {
	if out == nil do return false
	out^ = {}
	svc := ballistics_service()
	if svc == nil || svc.material_get == nil do return false
	return svc.material_get(material_id, out)
}

engine_ballistics_curve_register :: proc(
	points: []Ballistics_Curve_Point,
) -> Ballistics_Curve_ID {
	if len(points) == 0 do return BALLISTICS_CURVE_NONE
	svc := ballistics_service()
	if svc == nil || svc.curve_register == nil do return BALLISTICS_CURVE_NONE
	return svc.curve_register(raw_data(points), u32(len(points)))
}

engine_ballistics_curve_sample :: proc(
	curve: Ballistics_Curve_ID,
	x: f32,
	fallback: f32 = 0,
) -> f32 {
	if curve == BALLISTICS_CURVE_NONE do return fallback
	svc := ballistics_service()
	if svc == nil || svc.curve_sample == nil do return fallback
	return svc.curve_sample(curve, x)
}

engine_ballistics_budget_stats :: proc(out: ^Ballistics_Budget_Stats) -> bool {
	if out == nil do return false
	out^ = {}
	svc := ballistics_service()
	if svc == nil || svc.budget_stats == nil do return false
	svc.budget_stats(out)
	return true
}

// engine_ballistics_reset clears active projectiles, groups and queued events
// (editor test ranges and tests). Cached profile/material data is kept.
engine_ballistics_reset :: proc() {
	svc := ballistics_service()
	if svc == nil || svc.reset == nil do return
	svc.reset()
}

// engine_ballistics_spread_preview returns the deterministic directions a
// spread descriptor would generate, without spawning anything. Used by the
// editor spread preview and tests.
engine_ballistics_spread_preview :: proc(
	desc: Ballistics_Spread_Desc,
	direction: mth.Vec3,
	out: [^]mth.Vec3,
	capacity: u32,
) -> u32 {
	if out == nil || capacity == 0 do return 0
	svc := ballistics_service()
	if svc == nil || svc.spread_preview == nil do return 0
	return svc.spread_preview(desc, direction, out, capacity)
}

// engine_ballistics_material_id_from_user decodes the shape user pointer
// convention: user pointer == integer material id.
engine_ballistics_material_id_from_user :: proc(user: rawptr) -> u32 {
	return u32(uintptr(user))
}

// engine_ballistics_name_string returns the fixed-size name buffer as a string.
engine_ballistics_name_string :: proc(name: []u8) -> string {
	end := len(name)
	for i in 0 ..< len(name) {
		if name[i] == 0 {
			end = i
			break
		}
	}
	return string(name[:end])
}
