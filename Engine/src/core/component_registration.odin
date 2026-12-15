package Core

Service_Registration :: struct {
	name:     string,
	instance: rawptr,
	destroy:  proc(instance: rawptr),
}

System_Registration :: struct {
	name:    string,
	execute: proc(rawptr),
	info:    System_Info,
}

Resource_Registration :: struct {
	name:     string,
	instance: rawptr,
	destroy:  proc(instance: rawptr),
}

Event_Registration :: struct {
	name:       string,
	size:       u32,
	allignment: u32,
}

Component_Registration_API :: struct {
	add_service:  proc(lib_ctx: ^Lib_Context, registration: Service_Registration) -> bool,
	add_system:   proc(lib_ctx: ^Lib_Context, registration: System_Registration) -> bool,
	add_resource: proc(lib_ctx: ^Lib_Context, registration: Resource_Registration) -> bool,
	add_event:    proc(lib_ctx: ^Lib_Context, registration: Event_Registration) -> bool,
	add_target:   proc(lib_ctx: ^Lib_Context, target: Extension_Target) -> bool,
}
