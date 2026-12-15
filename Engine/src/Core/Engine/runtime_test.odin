#+test
// Engine/src/Core/Engine/runtime_test.odin
package Engine

import "core:testing"
import Core ".."

@(private)
runtime_test_step :: proc(raw_ctx: rawptr) {
	_ = raw_ctx
}

@(test)
test_runtime_dynamic_system_registration :: proc(t: ^testing.T) {
	initialized_registry := false
	if !Core.GLOBAL_SERVICE_REGISTRY.initialized {
		testing.expect(t, Core.service_registry_init(&Core.GLOBAL_SERVICE_REGISTRY, context.allocator))
		initialized_registry = true
	}
	defer if initialized_registry {
		Core.service_registry_destroy(&Core.GLOBAL_SERVICE_REGISTRY)
	}

	testing.expect(t, engine_runtime_init(context.allocator))
	defer engine_runtime_shutdown()
	testing.expect(t, engine_runtime_register())
	testing.expect(t, Core.engine_runtime_abi() != nil, "Engine.Runtime service resolves")

	testing.expect(t, Core.engine_runtime_add_system(Core.System_Registration{
		name    = "Test.RuntimeDynamic",
		execute = runtime_test_step,
		info    = Core.System_Info{stage = .PostUpdate, domain = .Any},
	}))
	testing.expect(t, !Core.engine_runtime_add_system(Core.System_Registration{
		name    = "Test.RuntimeDynamic",
		execute = runtime_test_step,
	}), "duplicate dynamic system rejected")

	snapshot := engine_runtime_dynamic_systems(context.allocator)
	testing.expect_value(t, len(snapshot), 1)
	if len(snapshot) == 1 {
		testing.expect_value(t, snapshot[0].name, "Test.RuntimeDynamic")
		testing.expect_value(t, snapshot[0].execute, runtime_test_step)
	}
	delete(snapshot, context.allocator)

	testing.expect(t, Core.engine_runtime_remove_system("Test.RuntimeDynamic"))
	testing.expect(t, !Core.engine_runtime_remove_system("Test.RuntimeDynamic"))
	empty := engine_runtime_dynamic_systems(context.allocator)
	testing.expect_value(t, len(empty), 0)
	if empty != nil do delete(empty, context.allocator)
}
