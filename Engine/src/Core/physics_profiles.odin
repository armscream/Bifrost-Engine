// Engine/src/Core/physics_profiles.odin
//
// Collision profile presets and project-defined profiles. A profile carries an
// object category and channel response masks; the runtime resolves it to the
// Box3D filter (category bits + mask bits) on shapes without an explicit filter.
package Core

PHYSICS_COLLISION_PROFILE_MAX :: 32
PHYSICS_COLLISION_PROFILE_NAME_MAX :: 64

Physics_Collision_Profile_Id :: distinct u32
PHYSICS_COLLISION_PROFILE_INVALID :: Physics_Collision_Profile_Id(0)

PHYSICS_COLLISION_PROFILE_NO_COLLISION :: Physics_Collision_Profile_Id(1)
PHYSICS_COLLISION_PROFILE_BLOCK_ALL :: Physics_Collision_Profile_Id(2)
PHYSICS_COLLISION_PROFILE_BLOCK_ALL_DYNAMIC :: Physics_Collision_Profile_Id(3)
PHYSICS_COLLISION_PROFILE_OVERLAP_ALL :: Physics_Collision_Profile_Id(4)
PHYSICS_COLLISION_PROFILE_PHYSICS_ACTOR :: Physics_Collision_Profile_Id(5)
PHYSICS_COLLISION_PROFILE_TRIGGER :: Physics_Collision_Profile_Id(6)

PHYSICS_COLLISION_CHANNEL_STATIC :: u64(1 << 0)
PHYSICS_COLLISION_CHANNEL_DYNAMIC :: u64(1 << 1)
PHYSICS_COLLISION_CHANNEL_PAWN :: u64(1 << 2)
PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY :: u64(1 << 3)
PHYSICS_COLLISION_CHANNEL_VEHICLE :: u64(1 << 4)
PHYSICS_COLLISION_CHANNEL_TRIGGER :: u64(1 << 5)
PHYSICS_COLLISION_CHANNEL_QUERY :: u64(1 << 6)

@(private)
PHYSICS_COLLISION_DYNAMIC_CHANNELS :: u64(
	PHYSICS_COLLISION_CHANNEL_DYNAMIC |
	PHYSICS_COLLISION_CHANNEL_PAWN |
	PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY |
	PHYSICS_COLLISION_CHANNEL_VEHICLE
)

// Collision_Profile mirrors the `.bphys` profile record. `collides` and
// `blocks` are channel bit sets; Box3D has one filter mask, so the runtime mask
// is the union of both and sensors stay a per-shape flag.
Collision_Profile :: struct {
	name:     [PHYSICS_COLLISION_PROFILE_NAME_MAX]u8,
	name_len: u32,
	category: u64,
	collides: u64,
	blocks:   u64,
}

collision_profile_make :: proc(name: string, category, collides, blocks: u64) -> Collision_Profile {
	profile := Collision_Profile {
		category = category,
		collides = collides,
		blocks   = blocks,
	}
	n := min(len(name), len(profile.name))
	copy(profile.name[:n], transmute([]u8)name[:n])
	profile.name_len = u32(n)
	return profile
}

collision_profile_name :: proc(profile: ^Collision_Profile) -> string {
	if profile == nil do return ""
	n := int(min(profile.name_len, u32(len(profile.name))))
	return string(profile.name[:n])
}

@(private)
COLLISION_PROFILES: [PHYSICS_COLLISION_PROFILE_MAX]Collision_Profile

@(private)
COLLISION_PROFILE_COUNT: u32

@(private)
COLLISION_PROFILES_INITIALIZED: bool

@(private)
collision_profiles_ensure_init :: proc() {
	if COLLISION_PROFILES_INITIALIZED do return
	COLLISION_PROFILES_INITIALIZED = true
	presets := [6]Collision_Profile {
		collision_profile_make(
			"NoCollision",
			PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY, 0, 0,
		),
		collision_profile_make(
			"BlockAll",
			PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY, ~u64(0), ~u64(0),
		),
		collision_profile_make(
			"BlockAllDynamic",
			PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY,
			PHYSICS_COLLISION_DYNAMIC_CHANNELS,
			PHYSICS_COLLISION_DYNAMIC_CHANNELS,
		),
		collision_profile_make(
			"OverlapAll",
			PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY, ~u64(0), 0,
		),
		collision_profile_make(
			"PhysicsActor",
			PHYSICS_COLLISION_CHANNEL_PAWN, ~u64(0), ~u64(0),
		),
		collision_profile_make(
			"Trigger",
			PHYSICS_COLLISION_CHANNEL_TRIGGER, ~u64(0), 0,
		),
	}
	for preset, i in presets do COLLISION_PROFILES[i] = preset
	COLLISION_PROFILE_COUNT = u32(len(presets))
}

engine_physics_collision_profile_count :: proc() -> u32 {
	collision_profiles_ensure_init()
	return COLLISION_PROFILE_COUNT
}

engine_physics_collision_profile_at :: proc(index: u32, out: ^Collision_Profile) -> bool {
	collision_profiles_ensure_init()
	if index >= COLLISION_PROFILE_COUNT || out == nil do return false
	out^ = COLLISION_PROFILES[index]
	return true
}

engine_physics_collision_profile_get :: proc(
	id: Physics_Collision_Profile_Id,
	out: ^Collision_Profile,
) -> bool {
	collision_profiles_ensure_init()
	index := u32(id)
	if index == 0 || index > COLLISION_PROFILE_COUNT || out == nil do return false
	out^ = COLLISION_PROFILES[index - 1]
	return true
}

engine_physics_collision_profile_find :: proc(name: string) -> Physics_Collision_Profile_Id {
	collision_profiles_ensure_init()
	if len(name) == 0 do return PHYSICS_COLLISION_PROFILE_INVALID
	for i in 0 ..< int(COLLISION_PROFILE_COUNT) {
		profile := &COLLISION_PROFILES[i]
		if collision_profile_name(profile) == name {
			return Physics_Collision_Profile_Id(i + 1)
		}
	}
	return PHYSICS_COLLISION_PROFILE_INVALID
}

engine_physics_collision_profile_register :: proc(
	profile: Collision_Profile,
) -> Physics_Collision_Profile_Id {
	collision_profiles_ensure_init()
	profile_copy := profile
	name := collision_profile_name(&profile_copy)
	if len(name) == 0 do return PHYSICS_COLLISION_PROFILE_INVALID
	if existing := engine_physics_collision_profile_find(name); existing != PHYSICS_COLLISION_PROFILE_INVALID {
		return existing
	}
	if COLLISION_PROFILE_COUNT >= PHYSICS_COLLISION_PROFILE_MAX {
		return PHYSICS_COLLISION_PROFILE_INVALID
	}
	COLLISION_PROFILES[COLLISION_PROFILE_COUNT] = profile_copy
	COLLISION_PROFILE_COUNT += 1
	return Physics_Collision_Profile_Id(COLLISION_PROFILE_COUNT)
}

engine_physics_collision_profile_clear_custom :: proc() {
	collision_profiles_ensure_init()
	COLLISION_PROFILE_COUNT = 6
}

engine_physics_collision_profile_filter :: proc(
	id: Physics_Collision_Profile_Id,
) -> (filter: Physics_Collision_Filter, ok: bool) {
	profile: Collision_Profile
	if !engine_physics_collision_profile_get(id, &profile) do return {}, false
	filter = Physics_Collision_Filter {
		category_bits = profile.category,
		mask_bits     = profile.collides | profile.blocks,
	}
	return filter, true
}
