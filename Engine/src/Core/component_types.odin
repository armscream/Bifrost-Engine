package Core

ComponentHandle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_COMPONENT_HANDLE :: ComponentHandle{}

Component_Context :: struct {
	kind:              Component_Kind,
	registry:          rawptr,
	handle:            ComponentHandle,
	registration:      ^Component_Registration,
	service_registry:  ^Service_Registry,
	resource_registry: ^Resource_Registry,
	event_registry:    ^Event_Registry,
	scheduler:         rawptr,
}

Component_Registration :: struct {
	services:  [dynamic]Service_Registration,
	systems:   [dynamic]System_Registration,
	resources: [dynamic]Resource_Registration,
	events:    [dynamic]Event_Registration,
	targets:   [dynamic]Extension_Target,
}

Extension_Target :: struct {
	module:      ComponentHandle,
	min_version: Version,
	max_version: Version,
}

Component_Project_Entry :: struct {
	name:     string,
	version:  Version,
	enabled:  bool,
	required: bool,
}
