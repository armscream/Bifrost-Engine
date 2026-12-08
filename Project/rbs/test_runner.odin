// Project/rbs/test_runner.odin
//
// `rune test` — the CI hook. Runs `odin test` for every package that ships
// @(test) procedures and fails the command if any package fails. Kept separate
// from the module/DLL build pipeline: tests compile their packages directly and
// do not need the pre-build step.
package build

import "core:fmt"

import "../../Engine/src/Tools/rbs"

// Packages with @(test) procedures. Add new test packages here.
TEST_PACKAGES := []string {
	"../../Engine/src/Modules/BF_DAG",
	"../../Engine/src/Core",
	"../../Engine/src/Shared/Asset_Formats",
	"../../Engine/src/Extensions/BF_Editor_Level",
}

run_tests :: proc() -> bool {
	all_ok := true
	for pkg in TEST_PACKAGES {
		cmd := fmt.aprintf("odin test %s", pkg)
		fmt.printfln("\n[test] %s", cmd)

		if err := rbs.run_script(cmd); err != nil {
			fmt.eprintfln("\n[test] FAILED: %s", pkg)
			all_ok = false
		}

		delete(cmd)
	}

	if !all_ok {
		fmt.eprintln("\n[test] one or more test packages failed")
	}
	return all_ok
}
