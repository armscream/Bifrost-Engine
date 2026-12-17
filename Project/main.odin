// Project/main.odin
//
// Character-controller demo bootstrap. The demo package owns all project code;
// this entry point only wires it into the engine app callbacks.
package Project

import Core "../Engine/src/Core"
import Engine "../Engine/src/Core/Engine"
import demo "demo"

RUN_EDITOR :: #config(RUN_EDITOR, false)

APP: Core.Engine_App_Interface = Core.Engine_App_Interface {
	on_init     = demo.on_init,
	on_pre_tick = demo.on_pre_tick,
	on_present  = demo.on_present,
	on_shutdown = demo.on_shutdown,
}

main :: proc() {
	if !Engine.init(&APP, RUN_EDITOR) do return
	Engine.run()
	_ = Engine.destroy()
}
