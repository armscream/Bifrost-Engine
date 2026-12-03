//Engine/src/Core/Platform_Linux.odin
#+build linux
package Core

import "core:strings"
import "core:sys/posix"

// dlopen/dlsym/dlerror come from core:sys/posix, which links the correct
// system libraries per Unix. Declaring them locally collides with that
// package's foreign block.

dynamic_library_open :: proc(path: string) -> (Dynamic_Library, bool) {
	c_path := strings.clone_to_cstring(path)
	defer delete(c_path)

	handle := posix.dlopen(c_path, posix.RTLD_Flags{.LAZY})
	if handle == nil do return Dynamic_Library{}, false

	return Dynamic_Library{handle = rawptr(handle), path = path, loaded = true}, true
}

dynamic_library_close :: proc(library: ^Dynamic_Library) {
	if library == nil do return
	if !library.loaded do return
	if library.handle != nil do posix.dlclose(posix.Symbol_Table(library.handle))
	library.handle = nil
	library.path = ""
	library.loaded = false
}

dynamic_library_symbol :: proc(library: ^Dynamic_Library, name: string) -> rawptr {
	if library == nil || !library.loaded do return nil
	if library.handle == nil do return nil

	c_name := strings.clone_to_cstring(name)
	defer delete(c_name)

	return posix.dlsym(posix.Symbol_Table(library.handle), c_name)
}
