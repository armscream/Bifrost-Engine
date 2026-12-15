// BF_ENet/Service.odin
//
// Module service registration. The vtable is intentionally minimal and
// C-compatible; gameplay/replication code usually imports BF_ENet directly or
// creates transports through the module API.

package BF_ENet

import "core:log"
import Core "../../Core"

ENET_SERVICE_NAME :: "BF_ENet.Service"

ENet_Service :: struct {
	instance:         rawptr,
	destroy:          proc(instance: rawptr),
	protocol_version: proc() -> u32,
	backend_available: proc(backend: Net_Backend_Kind) -> bool,
}

@(private = "file")
ENET_SERVICE: ^ENet_Service

enet_service_destroy :: proc(instance: rawptr) {
	if instance == nil do return
	service := cast(^ENet_Service)instance
	ENET_SERVICE = nil
	free(service)
}

enet_protocol_version :: proc() -> u32 {
	return u32(NET_PROTOCOL_VERSION)
}

enet_backend_available :: proc(backend: Net_Backend_Kind) -> bool {
	switch backend {
	case .Loopback:
		return true
	case .GNS:
		// GNS is loaded dynamically at transport init; availability depends on
		// the shared library being present for the process.
		return false
	}
	return false
}

enet_register_service :: proc(ctx: ^Core.Lib_Context) -> bool {
	raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_COMPONENT_REGISTRATION,
		Core.COMPONENT_REGISTRATION_API_VERSION,
	)
	if raw == nil do return false
	api := cast(^Core.Component_Registration_API)raw

	service := new(ENet_Service, context.allocator)
	service^ = ENet_Service{
		destroy           = enet_service_destroy,
		protocol_version  = enet_protocol_version,
		backend_available = enet_backend_available,
	}
	sreg := Core.Service_Registration{
		name     = ENET_SERVICE_NAME,
		instance = cast(rawptr)service,
		destroy  = enet_service_destroy,
	}
	if !api.add_service(ctx, sreg) {
		free(service)
		log.error("[ENet] failed to register BF_ENet.Service")
		return false
	}
	ENET_SERVICE = service
	log.info("[ENet] service registered (BF_ENet.Service)")
	return true
}
