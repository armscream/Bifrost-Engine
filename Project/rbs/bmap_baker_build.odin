// Project/rbs/bmap_baker_build.odin
//
// Build pipeline for the bmap_baker tool
// (Engine/src/Tools/bmap_baker/).
//
// Responsibilities:
//   1. Invoke `odin build` for the bmap_baker package, writing
//      the binary into <profile.output>/bmap_baker.exe
//
// The bmap_baker is offline tooling; it does NOT touch any engine
// module's runtime. It statically links Core + BF_MapDB because
// BF_MapDB's `mapdb_bake_gltf_to_file` proc is reachable from
// outside the Service_Registry in static-link builds.

package build

import "core:fmt"
import "core:path/filepath"
import "core:strings"

import "../../Engine/src/Tools/rbs"

BMAP_BAKER_PACKAGE :: "../../Engine/src/Tools/bmap_baker"

// build_bmap_baker produces <profile.output>/bmap_baker.exe.
build_bmap_baker :: proc(profile: rbs.Profile) {
	fmt.println("")
	fmt.println("--------------------------------------------------")
	fmt.println("Building bmap_baker")
	fmt.println("--------------------------------------------------")

	out_path, _ := filepath.join({profile.output, "bmap_baker.exe"}, context.allocator)
	defer delete(out_path)

	args := []string{
		"build",
		BMAP_BAKER_PACKAGE,
		strings.concatenate({"-out:", out_path}),
		"-vet",
		"-vet-packages:main",
		"-debug",
	}
	fmt.printfln("  odin %s", strings.join(args, " "))
	if !run_cmd(strings.concatenate({"odin ", strings.join(args, " ")})) {
		fmt.println("  [fail] bmap_baker odin build returned non-zero")
	}
}
