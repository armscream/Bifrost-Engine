// Engine/src/Tools/asset_cook/bflight_test.odin
package asset_cook

import "core:os"
import "core:path/filepath"
import "core:testing"

import formats "../../Shared/Asset_Formats"

@(private = "file")
bflight_count_types :: proc(view: ^formats.Bflight_View) -> [8]int {
	counts: [8]int
	for source in view.sources {
		if int(source.type) < len(counts) do counts[int(source.type)] += 1
	}
	return counts
}

@(test)
bflight_all_classes_round_trip :: proc(t: ^testing.T) {
	classes := []formats.Flight_Class {
		.Fixed_Wing, .Helicopter, .VTOL, .Spacecraft, .Hybrid,
	}
	dir, dir_err := os.temp_directory(context.allocator)
	testing.expect(t, dir_err == nil)
	if dir_err != nil do return
	defer delete(dir)

	for class in classes {
		asset, ok := cook_generate_bflight_preset(class, context.allocator)
		testing.expect(t, ok, "preset generated")
		if !ok do continue
		path, join_err := filepath.join({dir, "bf_bflight_preset.bflight"}, context.allocator)
		testing.expect(t, join_err == nil)
		if join_err != nil {
			cook_flight_asset_destroy(&asset)
			continue
		}
		write := cook_write_bflight(path, &asset)
		testing.expect(t, write.ok, write.message)
		cook_flight_asset_destroy(&asset)
		if !write.ok {
			delete(path)
			continue
		}
		data, read_err := os.read_entire_file(path, context.allocator)
		testing.expect(t, read_err == nil)
		if read_err == nil {
			view, parsed := formats.bflight_view_parse(data, context.allocator)
			testing.expect(t, parsed, "preset parses")
			if parsed {
				testing.expect_value(t, formats.Flight_Class(view.header.flight_class), class)
				testing.expect(t, len(view.sources) > 0, "preset has sources")
				counts := bflight_count_types(&view)
				switch class {
				case .Fixed_Wing:
					testing.expect(t, counts[int(formats.Flight_Source_Type.Aero_Surface)] >= 2)
					testing.expect(t, counts[int(formats.Flight_Source_Type.Thruster)] >= 1)
					testing.expect(t, view.has_environment)
				case .Helicopter:
					testing.expect(t, counts[int(formats.Flight_Source_Type.Rotor)] >= 2)
				case .VTOL:
					testing.expect(t, counts[int(formats.Flight_Source_Type.Lift_Fan)] >= 4)
					testing.expect(t, counts[int(formats.Flight_Source_Type.Aero_Surface)] >= 1)
				case .Spacecraft:
					testing.expect(t, counts[int(formats.Flight_Source_Type.RCS_Nozzle)] >= 4)
					testing.expect(t, counts[int(formats.Flight_Source_Type.Reaction_Wheel)] >= 1)
					testing.expect(t, view.has_environment && view.environment.spaceflight != 0)
				case .Hybrid:
					testing.expect(t, counts[int(formats.Flight_Source_Type.Thruster)] >= 1)
					testing.expect(t, counts[int(formats.Flight_Source_Type.Aero_Surface)] >= 1)
					testing.expect(t, counts[int(formats.Flight_Source_Type.Lift_Fan)] >= 1)
				}
				formats.bflight_view_destroy(&view)
			}
			delete(data)
		}
		os.remove(path)
		delete(path)
	}
}

@(test)
bflight_cook_rejects_cap_overflow :: proc(t: ^testing.T) {
	sources := make([]Cook_Flight_Source, formats.BFLT_MAX_SOURCES + 1, context.allocator)
	asset := Cook_Flight_Asset{sources = sources}
	defer cook_flight_asset_destroy(&asset)
	write := cook_write_bflight("ignored.bflight", &asset)
	testing.expect(t, !write.ok)
}
