package Engine

import "core:log"

import Core ".."

@(private)
component_context_add_service :: proc(
	lib_ctx: ^Core.Lib_Context,
	registration: Core.Service_Registration,
) -> bool {
	ctx, ok := registration_component_ctx(lib_ctx)
	if !ok do return false
	return component_add_service(ctx, registration)
}

@(private)
component_context_add_system :: proc(
	lib_ctx: ^Core.Lib_Context,
	registration: Core.System_Registration,
) -> bool {
	ctx, ok := registration_component_ctx(lib_ctx)
	if !ok do return false
	return component_add_system(ctx, registration)
}

@(private)
component_context_add_resource :: proc(
	lib_ctx: ^Core.Lib_Context,
	registration: Core.Resource_Registration,
) -> bool {
	ctx, ok := registration_component_ctx(lib_ctx)
	if !ok do return false
	return component_add_resource(ctx, registration)
}

@(private)
component_context_add_event :: proc(
	lib_ctx: ^Core.Lib_Context,
	registration: Core.Event_Registration,
) -> bool {
	ctx, ok := registration_component_ctx(lib_ctx)
	if !ok do return false
	return component_add_event(ctx, registration)
}

@(private)
component_context_add_target :: proc(
	lib_ctx: ^Core.Lib_Context,
	target: Core.Extension_Target,
) -> bool {
	ctx, ok := registration_component_ctx(lib_ctx)
	if !ok do return false
	if ctx.kind != .Extension {
		log.errorf("[Core] add_target called from non-extension component (kind=%s).", component_kind_name(ctx.kind))
		return false
	}
	append(&ctx.registration.targets, target)
	return true
}

@(private)
registration_component_ctx :: proc(lib_ctx: ^Core.Lib_Context) -> (^Core.Component_Context, bool) {
	if lib_ctx == nil do return nil, false
	core_ctx := cast(^Core_Lib_Context)lib_ctx.user_data
	if core_ctx == nil || core_ctx.component_context == nil do return nil, false
	return core_ctx.component_context, true
}

@(private)
GLOBAL_COMPONENT_REGISTRATION_API: Core.Component_Registration_API = {
	add_service  = component_context_add_service,
	add_system   = component_context_add_system,
	add_resource = component_context_add_resource,
	add_event    = component_context_add_event,
	add_target   = component_context_add_target,
}

component_add_service :: proc(
	ctx: ^Core.Component_Context,
	registration: Core.Service_Registration,
) -> bool {
	if ctx == nil do return false
	if len(registration.name) == 0 {
		log.errorf("[%s] cannot register service: empty name.", component_kind_name(ctx.kind))
		return false
	}
	if registration.instance == nil {
		log.errorf("[%s] cannot register service '%s': instance is nil.", component_kind_name(ctx.kind), registration.name)
		return false
	}
	append(&ctx.registration.services, registration)
	return true
}

component_add_system :: proc(
	ctx: ^Core.Component_Context,
	registration: Core.System_Registration,
) -> bool {
	if ctx == nil do return false
	if len(registration.name) == 0 {
		log.errorf("[%s] cannot register system: empty name.", component_kind_name(ctx.kind))
		return false
	}
	if registration.execute == nil {
		log.errorf("[%s] cannot register system '%s': execute callback is nil.", component_kind_name(ctx.kind), registration.name)
		return false
	}
	append(&ctx.registration.systems, registration)
	return true
}

component_add_resource :: proc(
	ctx: ^Core.Component_Context,
	registration: Core.Resource_Registration,
) -> bool {
	if ctx == nil do return false
	if len(registration.name) == 0 {
		log.errorf("[%s] cannot register resource: empty name.", component_kind_name(ctx.kind))
		return false
	}
	if registration.instance == nil {
		log.errorf("[%s] cannot register resource '%s': instance is nil.", component_kind_name(ctx.kind), registration.name)
		return false
	}
	append(&ctx.registration.resources, registration)
	return true
}

component_add_event :: proc(
	ctx: ^Core.Component_Context,
	registration: Core.Event_Registration,
) -> bool {
	if ctx == nil do return false
	if len(registration.name) == 0 {
		log.errorf("[%s] cannot register event: empty name.", component_kind_name(ctx.kind))
		return false
	}
	if registration.size == 0 {
		log.errorf("[%s] cannot register event '%s' with size 0.", component_kind_name(ctx.kind), registration.name)
		return false
	}
	append(&ctx.registration.events, registration)
	return true
}
