// Project/rbs/foliage_bake_build.odin
//
// Build pipeline for the foliage_bake tool
// (Engine/src/Tools/foliage_bake/).
//
// Bakes .bspecies profiles into .bmodel/.bvar assets for the PCG foliage
// scatter nodes. Output lands alongside the other offline tools in
// ../bin/Tools.

package build

import "core:fmt"
import "core:path/filepath"
import "core:strings"

import "../../Engine/src/Tools/rbs"

FOLIAGE_BAKE_PACKAGE :: "../../Engine/src/Tools/foliage_bake"

// build_foliage_bake produces <profile.output>/foliage_bake.exe.
build_foliage_bake :: proc(profile: rbs.Profile) {
	fmt.println("")
	fmt.println("--------------------------------------------------")
	fmt.println("Building foliage_bake")
	fmt.println("--------------------------------------------------")

	out_path, _ := filepath.join({profile.output, "foliage_bake.exe"}, context.allocator)
	defer delete(out_path)

	args := []string{
		"build",
		FOLIAGE_BAKE_PACKAGE,
		strings.concatenate({"-out:", out_path}),
		"-vet",
		"-vet-packages:main",
		"-debug",
	}
	fmt.printfln("  odin %s", strings.join(args, " "))
	if !run_cmd(strings.concatenate({"odin ", strings.join(args, " ")})) {
		fmt.println("  [fail] foliage_bake odin build returned non-zero")
	}
}
