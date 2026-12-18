package Core

import "core:math"
import "core:testing"

@(test)
test_physics_collision_profiles_presets_and_custom :: proc(t: ^testing.T) {
	engine_physics_collision_profile_clear_custom()
	defer engine_physics_collision_profile_clear_custom()

	testing.expect_value(t, engine_physics_collision_profile_count(), u32(6))
	testing.expect_value(
		t,
		engine_physics_collision_profile_find("NoCollision"),
		PHYSICS_COLLISION_PROFILE_NO_COLLISION,
	)
	testing.expect_value(
		t,
		engine_physics_collision_profile_find("BlockAllDynamic"),
		PHYSICS_COLLISION_PROFILE_BLOCK_ALL_DYNAMIC,
	)
	testing.expect_value(
		t,
		engine_physics_collision_profile_find("Trigger"),
		PHYSICS_COLLISION_PROFILE_TRIGGER,
	)

	no_collision: Collision_Profile
	testing.expect(t, engine_physics_collision_profile_get(PHYSICS_COLLISION_PROFILE_NO_COLLISION, &no_collision))
	testing.expect_value(t, collision_profile_name(&no_collision), "NoCollision")
	filter, filter_ok := engine_physics_collision_profile_filter(PHYSICS_COLLISION_PROFILE_NO_COLLISION)
	testing.expect(t, filter_ok)
	testing.expect_value(t, filter.category_bits, PHYSICS_COLLISION_CHANNEL_PHYSICS_BODY)
	testing.expect_value(t, filter.mask_bits, u64(0))

	all_filter, all_ok := engine_physics_collision_profile_filter(PHYSICS_COLLISION_PROFILE_BLOCK_ALL)
	testing.expect(t, all_ok)
	testing.expect_value(t, all_filter.mask_bits, ~u64(0))

	block_dynamic, dynamic_ok := engine_physics_collision_profile_filter(
		PHYSICS_COLLISION_PROFILE_BLOCK_ALL_DYNAMIC,
	)
	testing.expect(t, dynamic_ok)
	testing.expect(t, (block_dynamic.mask_bits & PHYSICS_COLLISION_CHANNEL_DYNAMIC) != 0)
	testing.expect(t, (block_dynamic.mask_bits & PHYSICS_COLLISION_CHANNEL_STATIC) == 0)

	custom := collision_profile_make(
		"PlayerOnly",
		PHYSICS_COLLISION_CHANNEL_PAWN,
		~u64(0),
		0,
	)
	id := engine_physics_collision_profile_register(custom)
	testing.expect(t, id != PHYSICS_COLLISION_PROFILE_INVALID)
	testing.expect_value(t, engine_physics_collision_profile_count(), u32(7))
	testing.expect_value(t, engine_physics_collision_profile_find("PlayerOnly"), id)
	testing.expect_value(t, engine_physics_collision_profile_register(custom), id)

	testing.expect(t, engine_physics_collision_profile_at(6, &custom))
	testing.expect_value(t, collision_profile_name(&custom), "PlayerOnly")
}

@(test)
test_physics_material_combine_values :: proc(t: ^testing.T) {
	testing.expect(t, math.abs(
		physics_material_combine_value(.Default, .Default, 0.4, 0.9, true) -
		f32(math.sqrt(f64(0.4 * 0.9))),
	) < 1e-5)
	testing.expect_value(
		t,
		physics_material_combine_value(.Default, .Default, 0.2, 0.7, false),
		f32(0.7),
	)
	testing.expect_value(
		t,
		physics_material_combine_value(.Average, .Default, 0.2, 0.8, true),
		f32(0.5),
	)
	testing.expect_value(
		t,
		physics_material_combine_value(.Default, .Minimum, 0.2, 0.8, true),
		f32(0.2),
	)
	testing.expect_value(
		t,
		physics_material_combine_value(.Maximum, .Minimum, 0.2, 0.8, true),
		f32(0.8),
	)
	testing.expect_value(
		t,
		physics_material_combine_value(.Multiply, .Multiply, 0.5, 0.4, true),
		f32(0.2),
	)
}
