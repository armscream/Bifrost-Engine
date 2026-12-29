// Project/rbs/stress_map_gen_build.odin
//
// Build pipeline for the stress_map_gen tool
// (Engine/src/Tools/stress_map_gen/).
//
// Generates the StressField stress-test map and its editable PCG graphs.
// Output lands alongside the other offline tools in ../bin/Tools.

package build

import "core:fmt"
import "core:path/filepath"
import "core:strings"

import "../../Engine/src/Tools/rbs"

STRESS_MAP_GEN_PACKAGE :: "../../Engine/src/Tools/stress_map_gen"

// build_stress_map_gen produces <profile.output>/stress_map_gen.exe.
build_stress_map_gen :: proc(profile: rbs.Profile) {
	fmt.println("")
	fmt.println("--------------------------------------------------")
	fmt.println("Building stress_map_gen")
	fmt.println("--------------------------------------------------")

	out_path, _ := filepath.join({profile.output, "stress_map_gen.exe"}, context.allocator)
	defer delete(out_path)

	args := []string{
		"build",
		STRESS_MAP_GEN_PACKAGE,
		strings.concatenate({"-out:", out_path}),
		"-vet",
		"-vet-packages:main",
		"-debug",
	}
	fmt.printfln("  odin %s", strings.join(args, " "))
	if !run_cmd(strings.concatenate({"odin ", strings.join(args, " ")})) {
		fmt.println("  [fail] stress_map_gen odin build returned non-zero")
	}
}
