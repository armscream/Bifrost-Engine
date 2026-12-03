#+test
// Engine/src/Core/scheduler_headless_test.odin
//
// The headless filter is a pure predicate; exercise the editor/game/headless
// combinations directly instead of building a headless executable.
package Core

import "core:testing"

@(test)
test_gpu_systems_are_skipped_only_in_headless :: proc(t: ^testing.T) {
	gpu := System_Info{stage = .Update, flags = {.GPU}}
	plain := System_Info{stage = .Update}

	// Headless drops GPU systems regardless of domain.
	testing.expect(t, !system_runs_in_build_ex(gpu, false, true), "gpu skipped in headless game")
	testing.expect(t, !system_runs_in_build_ex(gpu, true, true), "gpu skipped in headless editor")
	testing.expect(t, system_runs_in_build_ex(plain, false, true), "non-gpu runs in headless")
	testing.expect(t, system_runs_in_build_ex(plain, true, true), "non-gpu runs in headless editor")

	// Non-headless builds keep the GPU system.
	testing.expect(t, system_runs_in_build_ex(gpu, false, false), "gpu runs in normal game build")
	testing.expect(t, system_runs_in_build_ex(gpu, true, false), "gpu runs in normal editor build")
}

@(test)
test_system_domain_filter_is_unchanged :: proc(t: ^testing.T) {
	any_sys := System_Info{stage = .Update, domain = .Any}
	editor_sys := System_Info{stage = .Update, domain = .Editor}
	game_sys := System_Info{stage = .Update, domain = .Game}

	testing.expect(t, system_runs_in_build_ex(any_sys, false, false), "any runs in game")
	testing.expect(t, system_runs_in_build_ex(any_sys, true, false), "any runs in editor")
	testing.expect(t, !system_runs_in_build_ex(editor_sys, false, false), "editor excluded from game")
	testing.expect(t, system_runs_in_build_ex(editor_sys, true, false), "editor included in editor")
	testing.expect(t, system_runs_in_build_ex(game_sys, false, false), "game included in game")
	testing.expect(t, !system_runs_in_build_ex(game_sys, true, false), "game excluded from editor")
}
