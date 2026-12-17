#+test
// Engine/src/Core/tests_socket.odin
//
// The attach registry is pure bookkeeping (no renderer needed), so exercise the
// lifecycle directly: attach, replace, detach, and reject invalid requests.
package Core

import "core:testing"

@(test)
socket_attachment_lifecycle :: proc(t: ^testing.T) {
	socket_registry_init()
	defer engine_socket_subsystem_destroy()

	child := Entity_Handle(1)
	target := Entity_Handle(2)

	testing.expect(t, !engine_socket_is_attached(child), "nothing attached yet")

	testing.expect(t, engine_entity_attach_to_socket(child, target, "Hand"), "attach")
	testing.expect(t, engine_socket_is_attached(child), "attached after attach")
	testing.expect_value(t, len(GLOBAL_SOCKETS), 1)

	// Re-attaching replaces the socket instead of adding a second entry.
	testing.expect(t, engine_entity_attach_to_socket(child, target, "Head"), "re-attach")
	testing.expect_value(t, len(GLOBAL_SOCKETS), 1)
	testing.expect_value(t, GLOBAL_SOCKETS[0].socket, "Head")

	testing.expect(t, engine_entity_detach_from_socket(child), "detach")
	testing.expect(t, !engine_socket_is_attached(child), "detached")
	testing.expect(t, !engine_entity_detach_from_socket(child), "second detach is a no-op")

	// Invalid requests are rejected.
	testing.expect(t, !engine_entity_attach_to_socket(ENTITY_HANDLE_INVALID, target, "Hand"))
	testing.expect(t, !engine_entity_attach_to_socket(child, ENTITY_HANDLE_INVALID, "Hand"))
	testing.expect(t, !engine_entity_attach_to_socket(child, target, ""))
}
