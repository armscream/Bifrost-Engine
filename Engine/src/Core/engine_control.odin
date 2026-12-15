package Core

import "core:log"
import "core:path/filepath"

RUN_EDITOR: bool = false
ENGINE_RUNNING: bool = false
RUN_HEADLESS :: #config(BF_HEADLESS, false)

Quit_Request_Provider :: struct {
	name:    string,
	request: Quit_Request_Proc,
}

@(private)
GLOBAL_QUIT_PROVIDERS: [dynamic]Quit_Request_Provider

engine_quit_providers_init :: proc() {
	GLOBAL_QUIT_PROVIDERS = make([dynamic]Quit_Request_Provider, context.allocator)
}

engine_quit_providers_destroy :: proc() {
	delete(GLOBAL_QUIT_PROVIDERS)
	GLOBAL_QUIT_PROVIDERS = nil
}

engine_register_quit_provider :: proc(name: string, request: Quit_Request_Proc) -> bool {
	if request == nil do return false
	if len(name) == 0 do return false
	for p in GLOBAL_QUIT_PROVIDERS {
		if p.name == name {
			log.warnf("[Engine] quit provider '%s' already registered", name)
			return false
		}
	}
	append(&GLOBAL_QUIT_PROVIDERS, Quit_Request_Provider{name = name, request = request})
	return true
}

engine_unregister_quit_provider :: proc(name: string) -> bool {
	for p, i in GLOBAL_QUIT_PROVIDERS {
		if p.name == name {
			ordered_remove(&GLOBAL_QUIT_PROVIDERS, i)
			return true
		}
	}
	return false
}

engine_poll_quit :: proc() -> bool {
	for p in GLOBAL_QUIT_PROVIDERS {
		if p.request != nil && p.request() do return true
	}
	return false
}

Engine_App_Interface :: struct {
	on_init:     proc(),
	on_pre_tick: proc(dt: f32, frame_index: u64),
	on_present:  proc(dt: f32, frame_index: u64),
	on_shutdown: proc(),
}

engine_current_map_name :: proc() -> string {
	path := engine_current_bmap_path()
	if len(path) == 0 do return ""
	return filepath.stem(filepath.base(path))
}
