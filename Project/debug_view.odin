#+vet !unused-imports
// Project/debug_view.odin
//
// Debug-view cycling for the game build (F1 next, F2 previous, F3 off).
// The editor build owns its own copy in BF_Editor/camera.odin; this one runs
// only through the game-only "Game.Input" system.
package Project

import "core:fmt"
import Engine "../Engine/src/Core"

// Debug-view key edge state (F1 next, F2 previous, F3 off). Only used in
// DEBUG builds; RELEASE compiles the whole binding out.
DEBUG_KEY_NEXT_HELD: bool
DEBUG_KEY_PREV_HELD: bool
DEBUG_KEY_OFF_HELD:  bool

when ODIN_DEBUG {
	cycle_debug_view :: proc(delta: int) {
		count := int(Engine.Debug_View.Custom) + 1
		current := int(Engine.engine_renderer_get_debug_view())
		next := (current + delta % count + count) % count
		set_debug_view(Engine.Debug_View(next))
	}

	set_debug_view :: proc(view: Engine.Debug_View) {
		Engine.engine_renderer_set_debug_view(view)
		fmt.printfln("[App] debug view = %d (%v)", int(view), view)
	}
}
