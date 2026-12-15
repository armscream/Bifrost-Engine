// Engine/src/Core/debug_view.odin
//
// Game-build debug-view controls. The renderer owns the selection
// (engine_renderer_set/get_debug_view); the engine binds F1/F2/F3 and cycles it
// in DEBUG builds so every project gets the same controls. The editor build has
// its own viewport picker and never registers this.

package Core

@(private)
DEBUG_KEY_NEXT_HELD: bool
@(private)
DEBUG_KEY_PREV_HELD: bool
@(private)
DEBUG_KEY_OFF_HELD: bool
@(private)
DEBUG_KEYS_BOUND: bool

// engine_debug_view_set selects a debug visualization.
engine_debug_view_set :: proc(view: Debug_View) {
	engine_renderer_set_debug_view(view)
}

// engine_debug_view_cycle steps through the available views (wrapping).
engine_debug_view_cycle :: proc(delta: int) {
	count := int(Debug_View.Custom) + 1
	if count <= 0 do return
	current := int(engine_renderer_get_debug_view())
	next := (current + delta % count + count) % count
	engine_debug_view_set(Debug_View(next))
}

// engine_debug_view_bind_keys binds Debug.Next / Debug.Prev / Debug.Off to
// F1 / F2 / F3. Idempotent; retried until the input service is live.
engine_debug_view_bind_keys :: proc() -> bool {
	if DEBUG_KEYS_BOUND do return true
	ctx := engine_input_context_ensure("Engine.DebugView", 0, 0)
	if ctx == INPUT_CONTEXT_HANDLE_INVALID do return false
	ok := true
	ok = engine_input_action_rebind(ctx, "Debug.Next", u32(Input_Key.F1)) && ok
	ok = engine_input_action_rebind(ctx, "Debug.Prev", u32(Input_Key.F2)) && ok
	ok = engine_input_action_rebind(ctx, "Debug.Off", u32(Input_Key.F3)) && ok
	DEBUG_KEYS_BOUND = ok
	return ok
}

when ODIN_DEBUG {
	@(private)
	debug_view_system_step :: proc(raw_ctx: rawptr) {
		_ = raw_ctx
		if !engine_debug_view_bind_keys() do return
		next := engine_input_bool("Debug.Next")
		prev := engine_input_bool("Debug.Prev")
		off := engine_input_bool("Debug.Off")
		if next && !DEBUG_KEY_NEXT_HELD do engine_debug_view_cycle(1)
		if prev && !DEBUG_KEY_PREV_HELD do engine_debug_view_cycle(-1)
		if off && !DEBUG_KEY_OFF_HELD do engine_debug_view_set(.Off)
		DEBUG_KEY_NEXT_HELD = next
		DEBUG_KEY_PREV_HELD = prev
		DEBUG_KEY_OFF_HELD = off
	}
}

// debug_view_subsystem_init registers the engine debug-view system in DEBUG game
// builds.
@(private)
debug_view_subsystem_init :: proc() {
	when ODIN_DEBUG {
		when !RUN_HEADLESS {
			if !RUN_EDITOR {
				_ = engine_register_system(
					"Engine.DebugView",
					debug_view_system_step,
					System_Info{stage = .Update, domain = .Game},
				)
			}
		}
	}
}
