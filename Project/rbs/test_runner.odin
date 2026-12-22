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
	"../../Engine/src/Core/Engine",
	"../../Engine/src/Core/Schema",
	"../../Engine/src/Core/Editor_Job",
	"../../Engine/src/Shared/Asset_Formats",
	"../../Engine/src/Extensions/BF_Editor_Level",
	"../../Engine/src/Extensions/BF_Editor_Anim",
	"../../Engine/src/Extensions/BF_GUI_Editor",
	"../../Engine/src/Extensions/BF_Editor_Physics",
	"../../Engine/src/Extensions/BF_Editor_Ballistics",
	"../../Engine/src/Extensions/BF_Foliage",
	"../../Engine/src/Modules/BF_ENet",
	"../../Engine/src/Modules/BF_ECS",
	"../../Engine/src/Modules/BF_Graph",
	"../../Engine/src/Modules/BF_Agent",
	"../../Engine/src/Modules/BF_MapDB",
	"../../Engine/src/Modules/BF_Box3D_Physics",
	"../../Engine/src/Modules/BF_GPU",
	"../../Engine/src/Modules/BF_REP",
	"../../Engine/src/Modules/BF_UI",
	"../../Engine/src/Modules/BF_Editor",
	"../../Engine/src/Plugins/BF_Ballistics",
	"../demo",
}

run_tests :: proc() -> bool {
	all_ok := true
	for pkg in TEST_PACKAGES {
		cmd := fmt.aprintf("odin test %s -define:ODIN_TEST_THREADS=1", pkg)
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
