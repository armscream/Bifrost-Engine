// Project/rbs/texture_baker_build.odin
//
// Build pipeline for the texture_baker tool
// (Engine/src/Tools/texture_baker/).
//
// Responsibilities:
//   1. Invoke `odin build` for the texture_baker package, writing
//      the binary into <profile.output>/texture_baker.exe.
//
// The texture_baker is offline tooling; it does NOT touch any engine
// module's runtime. It statically links Core (for project settings)
// plus its own dependencies (zlib for PNG inflate, no GPU bindings).

package build

import "core:fmt"
import "core:path/filepath"
import "core:strings"

import "../../Engine/src/Tools/rbs"

TEXTURE_BAKER_PACKAGE :: "../../Engine/src/Tools/texture_baker"

// build_texture_baker produces <profile.output>/texture_baker.exe.
build_texture_baker :: proc(profile: rbs.Profile) {
	fmt.println("")
	fmt.println("--------------------------------------------------")
	fmt.println("Building texture_baker")
	fmt.println("--------------------------------------------------")

	out_path, _ := filepath.join({profile.output, "texture_baker.exe"}, context.allocator)
	defer delete(out_path)

	args := []string{
		"build",
		TEXTURE_BAKER_PACKAGE,
		strings.concatenate({"-out:", out_path}),
		"-vet",
		"-debug",
	}
	fmt.printfln("  odin %s", strings.join(args, " "))
	if !run_cmd(strings.concatenate({"odin ", strings.join(args, " ")})) {
		fmt.println("  [fail] texture_baker odin build returned non-zero")
	}
}