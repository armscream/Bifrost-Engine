// Engine/src/Tools/asset_cook/bvehicle_test.odin
package asset_cook

import "core:os"
import "core:path/filepath"
import "core:testing"

import formats "../../Shared/Asset_Formats"

@(test)
bvehicle_default_round_trip :: proc(t: ^testing.T) {
	asset := cook_generate_default_vehicle()
	defer cook_vehicle_asset_destroy(&asset)

	dir, dir_err := os.temp_directory(context.allocator)
	testing.expect(t, dir_err == nil)
	if dir_err != nil do return
	defer delete(dir)
	path, join_err := filepath.join({dir, "bf_bvehicle_roundtrip.bvehicle"}, context.allocator)
	testing.expect(t, join_err == nil)
	if join_err != nil do return
	defer delete(path)
	defer os.remove(path)

	write := cook_write_bvehicle(path, &asset)
	testing.expect(t, write.ok, write.message)
	data, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	if read_err != nil do return
	defer delete(data)

	view, parsed := formats.bvehicle_view_parse(data, context.allocator)
	testing.expect(t, parsed, "cooked bvehicle parses")
	if !parsed do return
	defer formats.bvehicle_view_destroy(&view)

	testing.expect_value(t, view.header.mass, f32(1200))
	testing.expect_value(t, view.header.weight_front, f32(0.52))
	testing.expect_value(t, len(view.chassis), 1)
	testing.expect_value(t, len(view.wheels), 4)
	testing.expect_value(t, len(view.surfaces), 4)
	testing.expect_value(t, len(view.curves), 1)
	testing.expect_value(t, formats.bvehicle_wheel_name(&view, 0), "front_left")
	testing.expect(t, formats.bvehicle_wheel_steers(view.wheels[0]))
	testing.expect(t, formats.bvehicle_wheel_drives(view.wheels[2]))
	testing.expect_value(t, formats.bvehicle_surface_name(&view, 2), "Mud")
	testing.expect_value(t, formats.bvehicle_import_source(&view), "vehicle_default")
	testing.expect(t, abs(formats.bvehicle_curve_sample(&view, 0, 5000) - 320) < 1e-4)
}

@(test)
bvehicle_cook_rejects_cap_overflow :: proc(t: ^testing.T) {
	wheels := make([]Cook_Vehicle_Wheel, formats.BVEH_MAX_WHEELS + 1, context.allocator)
	asset := Cook_Vehicle_Asset{wheels = wheels}
	defer cook_vehicle_asset_destroy(&asset)
	write := cook_write_bvehicle("ignored.bvehicle", &asset)
	testing.expect(t, !write.ok)
}
