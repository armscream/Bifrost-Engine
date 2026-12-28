package Engine

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

import hm "core:container/handle_map"

import Core ".."


Loaded_Component :: struct {
	handle:       Core.ComponentHandle,
	lib:          Loaded_Lib,
	descriptor:   Core.Lib_Descriptor,
	id_name:      string,
	ctx:          Core.Component_Context,
	state:        Core.Component_State,
	registration: Core.Component_Registration,
	core_context: ^Core_Lib_Context,
}


Lib_Visit_State :: enum {
	Unvisited, // component has not been examined.
	Visiting,  // currently somewhere in the DFS stack.
	Visited,   // completely resolved.
}

Component_Registry :: struct {
	allocator:        mem.Allocator,
	slots:            hm.Dynamic_Handle_Map(Loaded_Component, Core.ComponentHandle),
	by_name:          map[string]Core.ComponentHandle,
	dependency_order: [dynamic]Core.ComponentHandle,
	visit_state:      [dynamic]Lib_Visit_State,
	by_type:          [Core.Lib_Type][dynamic]Core.ComponentHandle,
	initialized:      bool,
	kind:             Core.Component_Kind,
}

Component_Manager :: struct {
	allocator:   mem.Allocator,
	registry:    Component_Registry,
	initialized: bool,
}


@(private)
component_registry_init :: proc(
	registry: ^Component_Registry,
	allocator: mem.Allocator,
	kind: Core.Component_Kind,
) -> bool {
	if registry == nil do return false
	if registry.initialized {
		log.warn("Component registry already initialized.")
		return false
	}

	registry.allocator = allocator
	registry.kind = kind

	hm.dynamic_init(&registry.slots, allocator)
	registry.by_name = make(map[string]Core.ComponentHandle, allocator)
	registry.dependency_order = make([dynamic]Core.ComponentHandle, 0, allocator)
	registry.visit_state = make([dynamic]Lib_Visit_State, 0, allocator)

	for lib_type in Core.Lib_Type {
		registry.by_type[lib_type] = make([dynamic]Core.ComponentHandle, 0, allocator)
	}

	registry.initialized = true
	log.infof("%s registry initialized.", component_kind_name(kind))
	return true
}

@(private)
component_registry_destroy :: proc(registry: ^Component_Registry) {
	if registry == nil || !registry.initialized do return

	it := hm.dynamic_iterator_make(&registry.slots)
	for comp, _ in hm.iterate(&it) {
		if comp.state != .Unloaded && comp.state != .Failed {
			delete(comp.registration.services)
			delete(comp.registration.systems)
			delete(comp.registration.resources)
			delete(comp.registration.events)
			delete(comp.registration.targets)
			comp.registration = {}
		}

		if len(comp.id_name) > 0 {
			delete(comp.id_name, registry.allocator)
			comp.id_name = ""
		}
	}

	delete(registry.by_name)
	delete(registry.dependency_order)
	delete(registry.visit_state)
	for lib_type in Core.Lib_Type {
		delete(registry.by_type[lib_type])
	}
	hm.dynamic_destroy(&registry.slots)

	registry.allocator = {}
	registry.initialized = false
}


component_registry_get :: proc(
	registry: ^Component_Registry,
	handle: Core.ComponentHandle,
) -> (^Loaded_Component, bool) {
	if registry == nil || !registry.initialized do return nil, false
	if handle == Core.INVALID_COMPONENT_HANDLE do return nil, false
	return hm.get(&registry.slots, handle)
}

component_is_valid :: proc(registry: ^Component_Registry, handle: Core.ComponentHandle) -> bool {
	_, ok := component_registry_get(registry, handle)
	return ok
}

component_is_loaded :: proc(registry: ^Component_Registry, handle: Core.ComponentHandle) -> bool {
	comp, ok := component_registry_get(registry, handle)
	if !ok do return false
	switch comp.state {
	case .Loaded, .Registered, .Active: return true
	case .Unloaded, .Failed:           return false
	}
	return false
}

component_is_active :: proc(registry: ^Component_Registry, handle: Core.ComponentHandle) -> bool {
	comp, ok := component_registry_get(registry, handle)
	if !ok do return false
	return comp.state == .Active
}

@(private)
component_lookup_by_name :: proc(
	registry: ^Component_Registry,
	name: string,
) -> (Core.ComponentHandle, bool) {
	if registry == nil || !registry.initialized do return Core.INVALID_COMPONENT_HANDLE, false
	if len(name) == 0 do return Core.INVALID_COMPONENT_HANDLE, false
	handle, found := registry.by_name[name]
	if !found do return Core.INVALID_COMPONENT_HANDLE, false
	if !component_is_valid(registry, handle) {
		delete_key(&registry.by_name, name)
		return Core.INVALID_COMPONENT_HANDLE, false
	}
	return handle, true
}


component_manager_init :: proc(
	manager: ^Component_Manager,
	allocator: mem.Allocator,
	kind: Core.Component_Kind,
) -> bool {
	if manager == nil do return false
	if manager.initialized {
		log.warnf("%s manager already initialized.", component_kind_name(kind))
		return false
	}
	manager.allocator = allocator
	if !component_registry_init(&manager.registry, allocator, kind) {
		log.warnf("Failed to initialize %s registry.", component_kind_name(kind))
		return false
	}
	manager.initialized = true
	log.infof("%s manager initialized.", component_kind_name(kind))
	return true
}

component_manager_destroy :: proc(manager: ^Component_Manager) {
	if manager == nil || !manager.initialized do return
	component_manager_unload_all(manager)
	component_registry_destroy(&manager.registry)
	manager.allocator = {}
	manager.initialized = false
}


@(private)
component_build_scope_allows :: proc(flags: Core.Lib_Flags) -> bool {
	if Core.RUN_EDITOR do return .Game_Only not_in flags
	return .Editor_Only not_in flags
}

component_load_one :: proc(
	manager: ^Component_Manager,
	path: string,
	skipped: ^bool = nil,
) -> (Core.ComponentHandle, bool) {
	if skipped != nil do skipped^ = false
	if manager == nil || !manager.initialized do return Core.INVALID_COMPONENT_HANDLE, false
	registry := &manager.registry

	comp := Loaded_Component{}
	comp.state = .Loaded

	component_registration_init(&comp.registration, manager.allocator)

	comp.ctx = Core.Component_Context{
		kind              = registry.kind,
		registry          = rawptr(registry),
		handle            = Core.INVALID_COMPONENT_HANDLE,
		registration      = &comp.registration,
		service_registry  = &Core.GLOBAL_SERVICE_REGISTRY,
		resource_registry = &Core.GLOBAL_RESOURCE_REGISTRY,
		event_registry    = &Core.GLOBAL_EVENT_REGISTRY,
	}

	core_context := new(Core_Lib_Context, manager.allocator)
	core_context.manager          = rawptr(manager)
	core_context.project_settings = &Core.GLOBAL_PROJECT_SETTINGS
	core_context.component_context = &comp.ctx
	core_context.engine_state      = engine_state_get()
	core_context.asset_db          = &Core.GLOBAL_ASSET_DB
	comp.core_context = core_context

	lib_context := Core.Lib_Context {
		api       = &CORE_LIB_CONTEXT_API,
		user_data = rawptr(core_context),
	}

	if !loaded_lib_load(&comp.lib, &lib_context, path) {
		log.errorf("[%s] Failed to load library: %s", component_kind_name(registry.kind), path)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	descriptor := loaded_lib_get_descriptor(&comp.lib)
	if descriptor == nil {
		log.errorf("[%s] Library has no descriptor: %s", component_kind_name(registry.kind), path)
		loaded_lib_shutdown(&comp.lib, &lib_context)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	if descriptor.component_kind != registry.kind {
		log.errorf(
			"[%s] Library '%s' declares component_kind=%s, expected %s.",
			component_kind_name(registry.kind),
			path,
			component_kind_name(descriptor.component_kind),
			component_kind_name(registry.kind),
		)
		loaded_lib_shutdown(&comp.lib, &lib_context)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	if !component_build_scope_allows(descriptor.flags) {
		rejecting := Core.RUN_EDITOR ? "Game_Only" : "Editor_Only"
		log.infof(
			"[%s] Skipping %s component in the %s build: %s",
			component_kind_name(registry.kind),
			rejecting,
			build_domain_label(),
			path,
		)
		if skipped != nil do skipped^ = true
		loaded_lib_shutdown(&comp.lib, &lib_context)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	comp.descriptor = descriptor^

	if descriptor.name != nil {
		comp.id_name = strings.clone(string(descriptor.name), manager.allocator)
	}

	if !loaded_lib_register(&comp.lib, &lib_context) {
		log.errorf("[%s] Library register() failed: %s", component_kind_name(registry.kind), comp.id_name)
		loaded_lib_shutdown(&comp.lib, &lib_context)
		delete(comp.id_name, manager.allocator)
		component_registration_destroy(&comp.registration)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}
	comp.state = .Registered

	component_populate_extension_targets(&comp)

	if !component_kind_post_register(registry, &comp) {
		log.errorf("[%s] post-register validation failed: %s", component_kind_name(registry.kind), comp.id_name)
		loaded_lib_shutdown(&comp.lib, &lib_context)
		delete(comp.id_name, manager.allocator)
		component_registration_destroy(&comp.registration)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	if existing, found := registry.by_name[comp.id_name]; found {
		if component_is_valid(registry, existing) {
			log.errorf(
				"[%s] A component named '%s' is already loaded.",
				component_kind_name(registry.kind),
				comp.id_name,
			)
			loaded_lib_shutdown(&comp.lib, &lib_context)
			delete(comp.id_name, manager.allocator)
			component_registration_destroy(&comp.registration)
			free(core_context, manager.allocator)
			return Core.INVALID_COMPONENT_HANDLE, false
		}
		delete_key(&registry.by_name, comp.id_name)
	}

	comp.ctx.registration = nil
	core_context.component_context = nil

	handle, alloc_err := hm.add(&registry.slots, comp)
	if alloc_err != nil {
		log.errorf(
			"[%s] Failed to allocate slot for '%s': %v",
			component_kind_name(registry.kind),
			comp.id_name,
			alloc_err,
		)
		loaded_lib_shutdown(&comp.lib, &lib_context)
		delete(comp.id_name, manager.allocator)
		component_registration_destroy(&comp.registration)
		free(core_context, manager.allocator)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	resident, found := hm.get(&registry.slots, handle)
	if !found {
		log.errorf("[%s] Slot vanished after add for '%s'.", component_kind_name(registry.kind), comp.id_name)
		return Core.INVALID_COMPONENT_HANDLE, false
	}
	resident.handle = handle
	resident.handle.kind = registry.kind
	handle = resident.handle
	resident.ctx.handle = handle
	resident.ctx.registration = &resident.registration
	resident.lib.state = .Registered
	core_context.component_context = &resident.ctx
	registry.by_name[resident.id_name] = handle

	if registry.kind != .Extension {
		lib_type := descriptor.type
		append(&registry.by_type[lib_type], handle)
	}

	if !component_promote_registrations(
		&manager.registry,
		handle,
		&Core.GLOBAL_SERVICE_REGISTRY,
		&Core.GLOBAL_RESOURCE_REGISTRY,
		&Core.GLOBAL_EVENT_REGISTRY,
	) {
		log.errorf(
			"[%s] Failed to promote registrations for '%s'.",
			component_kind_name(registry.kind),
			resident.id_name,
		)
		component_unpromote_registrations(
			&manager.registry,
			handle,
			&Core.GLOBAL_SERVICE_REGISTRY,
			&Core.GLOBAL_RESOURCE_REGISTRY,
			&Core.GLOBAL_EVENT_REGISTRY,
		)
		loaded_lib_shutdown(&resident.lib, &lib_context)
		delete(resident.id_name, manager.allocator)
		component_registration_destroy(&resident.registration)
		free(core_context, manager.allocator)
		_, _ = hm.remove(&registry.slots, handle)
		return Core.INVALID_COMPONENT_HANDLE, false
	}

	log.infof(
		"[%s] Loaded '%s' [%d:%d].",
		component_kind_name(registry.kind),
		resident.id_name,
		handle.idx,
		handle.gen,
	)

	return handle, true
}

@(private)
component_refresh_context :: proc(comp: ^Loaded_Component) {
	if comp == nil || comp.core_context == nil do return
	comp.ctx.registration = &comp.registration
	comp.core_context.component_context = &comp.ctx
}


when ODIN_OS == .Windows {
	SHARED_LIBRARY_EXTENSION :: ".dll"
} else when ODIN_OS == .Darwin {
	SHARED_LIBRARY_EXTENSION :: ".dylib"
} else {
	SHARED_LIBRARY_EXTENSION :: ".so"
}

component_manager_load_project :: proc(manager: ^Component_Manager, entries: [dynamic]Core.Component_Project_Entry) -> bool {
	if manager == nil || !manager.initialized do return false

	bin_dir, derr := os.get_executable_directory(context.allocator)
	if derr != nil {
		log.errorf("[%s] Failed to get executable directory: %v", component_kind_name(manager.registry.kind), derr)
		return false
	}
	defer delete(bin_dir)

	loaded_count := 0
	loaded_failed_required := false
	for entry in entries {
		if !entry.enabled do continue

		dll_name := fmt.tprintf("%s%s", entry.name, SHARED_LIBRARY_EXTENSION)
		rel_path, jerr := filepath.join({bin_dir, dll_name}, context.allocator)
		if jerr != nil {
			log.errorf("[%s] Failed to join DLL path for '%s': %v", component_kind_name(manager.registry.kind), entry.name, jerr)
			if entry.required do loaded_failed_required = true
			continue
		}

		if !os.exists(rel_path) {
			if entry.required {
				log.errorf(
					"[%s] Required DLL not found: %s (path=%s)",
					component_kind_name(manager.registry.kind),
					entry.name,
					rel_path,
				)
				loaded_failed_required = true
			}
			// Optional components may be absent for this profile (e.g.
			// Editor_Only extensions in a game build). Skipping them is the
			// expected outcome, so don't warn.
			delete(rel_path)
			continue
		}

		skipped := false
		handle, ok := component_load_one(manager, rel_path, &skipped)
		delete(rel_path)
		if skipped do continue
		if !ok {
			log.errorf("[%s] Failed to load: %s", component_kind_name(manager.registry.kind), entry.name)
			if entry.required do loaded_failed_required = true
			continue
		}
		loaded_count += 1
		_ = handle
	}

	if loaded_failed_required {
		component_manager_unload_all(manager)
		return false
	}
	log.infof("[%s] Loaded %d DLLs.", component_kind_name(manager.registry.kind), loaded_count)
	return true
}


component_manager_resolve :: proc(
	manager: ^Component_Manager,
	extra_module_lookup: proc(name: string) -> (Core.ComponentHandle, bool) = nil,
) -> bool {
	if manager == nil || !manager.initialized do return false
	registry := &manager.registry

	resize(&registry.dependency_order, 0)

	required_state_count := registry.slots.items.len
	if len(registry.visit_state) != required_state_count {
		resize(&registry.visit_state, required_state_count)
	}
	for i in 0 ..< len(registry.visit_state) {
		registry.visit_state[i] = .Unvisited
	}

	it := hm.dynamic_iterator_make(&registry.slots)
	for comp, handle in hm.iterate(&it) {
		if comp.state == .Unloaded || comp.state == .Failed do continue
		if !component_resolve_visit(registry, handle, extra_module_lookup) {
			resize(&registry.dependency_order, 0)
			log.errorf("%s dependency resolution failed.", component_kind_name(registry.kind))
			return false
		}
	}

	log.infof(
		"%s dependency resolution complete. %d components in load order.",
		component_kind_name(registry.kind),
		len(registry.dependency_order),
	)
	return true
}

@(private)
component_resolve_visit :: proc(
	registry: ^Component_Registry,
	handle: Core.ComponentHandle,
	extra_module_lookup: proc(name: string) -> (Core.ComponentHandle, bool),
) -> bool {
	if registry == nil do return false
	comp, ok := component_registry_get(registry, handle)
	if !ok do return false

	if int(handle.idx) >= len(registry.visit_state) {
		log.errorf("%s handle [%d:%d] index out of range for visit state.", component_kind_name(registry.kind), handle.idx, handle.gen)
		return false
	}

	switch registry.visit_state[handle.idx] {
	case .Visited:
		return true
	case .Visiting:
		log.errorf("Cyclic %s dependency detected at '%s'.", component_kind_name(registry.kind), comp.id_name)
		return false
	case .Unvisited:
	}

	registry.visit_state[handle.idx] = .Visiting

	dep_count := comp.descriptor.dependency_count
	if dep_count > 0 && comp.descriptor.dependencies == nil {
		log.errorf(
			"%s '%s' reports %d dependencies but has a null dependency array.",
			component_kind_name(registry.kind),
			comp.id_name,
			dep_count,
		)
		registry.visit_state[handle.idx] = .Unvisited
		return false
	}

	for i: u32 = 0; i < dep_count; i += 1 {
		dep := comp.descriptor.dependencies[i]
		dep_name := string(dep.name)

		if dep_handle, found := component_lookup_by_name(registry, dep_name); found {
			dep_comp, valid := component_registry_get(registry, dep_handle)
			if !valid {
				log.errorf("%s '%s': dependency '%s' has an invalid handle.", component_kind_name(registry.kind), comp.id_name, dep_name)
				registry.visit_state[handle.idx] = .Unvisited
				return false
			}
			if !version_satisfies(dep_comp.descriptor.version, dep) {
				if dep.optional {
					log.warnf("%s '%s': optional dependency '%s' version mismatch.", component_kind_name(registry.kind), comp.id_name, dep_name)
					continue
				}
				log.errorf("%s '%s': dependency '%s' version mismatch.", component_kind_name(registry.kind), comp.id_name, dep_name)
				registry.visit_state[handle.idx] = .Unvisited
				return false
			}
			if !component_resolve_visit(registry, dep_handle, extra_module_lookup) {
				registry.visit_state[handle.idx] = .Unvisited
				return false
			}
			continue
		}

		mod_registry := &GLOBAL_MODULE_MANAGER.registry
		mod_handle, mod_found := Core.ComponentHandle{}, false
		if extra_module_lookup != nil {
			mod_handle, mod_found = extra_module_lookup(dep_name)
		} else {
			mod_handle, mod_found = component_lookup_by_name(mod_registry, dep_name)
		}
		if mod_found {
			mod_comp, valid := component_registry_get(mod_registry, mod_handle)
			if !valid || !version_satisfies(mod_comp.descriptor.version, dep) {
				if dep.optional {
					log.warnf("%s '%s': optional module dependency '%s' unsatisfied.", component_kind_name(registry.kind), comp.id_name, dep_name)
					continue
				}
				log.errorf("%s '%s': module dependency '%s' unsatisfied.", component_kind_name(registry.kind), comp.id_name, dep_name)
				registry.visit_state[handle.idx] = .Unvisited
				return false
			}
			continue
		}

		if registry.kind == .Extension {
			plugin_registry := &GLOBAL_PLUGIN_MANAGER.registry
			if plugin_handle, plugin_found := component_lookup_by_name(plugin_registry, dep_name); plugin_found {
				plugin_comp, valid := component_registry_get(plugin_registry, plugin_handle)
				if !valid || !version_satisfies(plugin_comp.descriptor.version, dep) {
					if dep.optional {
						log.warnf("%s '%s': optional plugin dependency '%s' unsatisfied.", component_kind_name(registry.kind), comp.id_name, dep_name)
						continue
					}
					log.errorf("%s '%s': plugin dependency '%s' unsatisfied.", component_kind_name(registry.kind), comp.id_name, dep_name)
					registry.visit_state[handle.idx] = .Unvisited
					return false
				}
				continue
			}
		}

		if dep.optional {
			log.warnf("%s '%s': optional dependency '%s' not loaded.", component_kind_name(registry.kind), comp.id_name, dep_name)
			continue
		}
		log.errorf("%s '%s' requires dependency '%s' (not found).", component_kind_name(registry.kind), comp.id_name, dep_name)
		registry.visit_state[handle.idx] = .Unvisited
		return false
	}

	registry.visit_state[handle.idx] = .Visited
	append(&registry.dependency_order, handle)
	return true
}


component_manager_activate_all :: proc(manager: ^Component_Manager) -> bool {
	if manager == nil || !manager.initialized do return false
	registry := &manager.registry

	order := registry.dependency_order[:]
	for handle in order {
		comp, ok := component_registry_get(registry, handle)
		if !ok do continue
		if comp.state != .Registered do continue

		component_refresh_context(comp)

		log.infof("Activating %s: %s", component_kind_name(registry.kind), comp.id_name)

		lib_ctx := Core.Lib_Context {
			api       = &CORE_LIB_CONTEXT_API,
			user_data = rawptr(comp.core_context),
		}
		if !loaded_lib_activate(&comp.lib, &lib_ctx) {
			log.errorf("Failed to activate %s '%s'.", component_kind_name(registry.kind), comp.id_name)
			component_manager_deactivate_all(manager)
			return false
		}
		comp.state = .Active
	}
	return true
}

component_manager_deactivate_all :: proc(manager: ^Component_Manager) {
	if manager == nil || !manager.initialized do return
	registry := &manager.registry

	order := registry.dependency_order[:]
	for i := len(order) - 1; i >= 0; i -= 1 {
		handle := order[i]
		comp, ok := component_registry_get(registry, handle)
		if !ok do continue
		if comp.state != .Active do continue

		component_refresh_context(comp)

		log.infof("Deactivating %s: %s", component_kind_name(registry.kind), comp.id_name)
		lib_ctx := Core.Lib_Context {
			api       = &CORE_LIB_CONTEXT_API,
			user_data = rawptr(comp.core_context),
		}
		loaded_lib_deactivate(&comp.lib, &lib_ctx)
		comp.state = .Registered
	}
}

component_manager_unload_all :: proc(manager: ^Component_Manager) {
	if manager == nil || !manager.initialized do return
	registry := &manager.registry

	component_manager_deactivate_all(manager)

	order := registry.dependency_order[:]
	for i := len(order) - 1; i >= 0; i -= 1 {
		handle := order[i]
		comp, ok := component_registry_get(registry, handle)
		if !ok do continue

		component_refresh_context(comp)

		component_unpromote_registrations(
			registry,
			handle,
			&Core.GLOBAL_SERVICE_REGISTRY,
			&Core.GLOBAL_RESOURCE_REGISTRY,
			&Core.GLOBAL_EVENT_REGISTRY,
		)

		lib_ctx := Core.Lib_Context {
			api       = &CORE_LIB_CONTEXT_API,
			user_data = rawptr(comp.core_context),
		}
		if comp.state == .Registered || comp.state == .Loaded {
			log.infof("Unloading %s: %s", component_kind_name(registry.kind), comp.id_name)
			loaded_lib_shutdown(&comp.lib, &lib_ctx)
			comp.state = .Unloaded
		}

		if registry.kind != .Extension {
			lib_type := comp.descriptor.type
			handles := &registry.by_type[lib_type]
			for j := 0; j < len(handles^); j += 1 {
				if handles[j] == handle {
					unordered_remove(handles, j)
					break
				}
			}
		}

		if existing, found := registry.by_name[comp.id_name]; found {
			if existing == handle {
				delete_key(&registry.by_name, comp.id_name)
			}
		}

		component_registration_destroy(&comp.registration)

		if comp.core_context != nil {
			free(comp.core_context, manager.allocator)
			comp.core_context = nil
		}

		if len(comp.id_name) > 0 {
			delete(comp.id_name, manager.allocator)
			comp.id_name = ""
		}

		_, _ = hm.remove(&registry.slots, handle)
	}
	resize(&registry.dependency_order, 0)
}


@(private)
component_registration_init :: proc(reg: ^Core.Component_Registration, allocator: mem.Allocator) {
	if reg == nil do return
	reg.services  = make([dynamic]Core.Service_Registration, 0, allocator)
	reg.systems   = make([dynamic]Core.System_Registration, 0, allocator)
	reg.resources = make([dynamic]Core.Resource_Registration, 0, allocator)
	reg.events    = make([dynamic]Core.Event_Registration, 0, allocator)
	reg.targets   = make([dynamic]Core.Extension_Target, 0, allocator)
}

@(private)
component_registration_destroy :: proc(reg: ^Core.Component_Registration) {
	if reg == nil do return
	delete(reg.services)
	delete(reg.systems)
	delete(reg.resources)
	delete(reg.events)
	delete(reg.targets)
	reg^ = {}
}

@(private)
component_promote_registrations :: proc(
	registry: ^Component_Registry,
	handle: Core.ComponentHandle,
	service_registry: ^Core.Service_Registry,
	resource_registry: ^Core.Resource_Registry,
	event_registry: ^Core.Event_Registry,
) -> bool {
	if registry == nil || !registry.initialized do return false
	comp, ok := component_registry_get(registry, handle)
	if !ok do return false

	for &s in comp.registration.services {
		s_handle, s_ok := Core.service_register(service_registry, handle, s)
		if !s_ok do return false
		_ = s_handle
	}
	for &r in comp.registration.resources {
		r_handle, r_ok := Core.resource_register(resource_registry, handle, r)
		if !r_ok do return false
		_ = r_handle
	}
	for &e in comp.registration.events {
		e_handle, e_ok := Core.event_register(event_registry, handle, e)
		if !e_ok do return false
		_ = e_handle
	}
	return true
}

@(private)
component_unpromote_registrations :: proc(
	registry: ^Component_Registry,
	handle: Core.ComponentHandle,
	service_registry: ^Core.Service_Registry,
	resource_registry: ^Core.Resource_Registry,
	event_registry: ^Core.Event_Registry,
) -> int {
	if registry == nil || !registry.initialized do return 0
	comp, ok := component_registry_get(registry, handle)
	if !ok do return 0

	count := 0
	if service_registry != nil {
		count += Core.service_unregister_all_owned(service_registry, handle)
	}
	if resource_registry != nil {
		count += Core.resource_unregister_all_owned(resource_registry, handle)
	}
	if event_registry != nil {
		count += Core.event_unregister_all_owned(event_registry, handle)
	}

	clear(&comp.registration.services)
	clear(&comp.registration.resources)
	clear(&comp.registration.events)
	return count
}


@(private)
component_populate_extension_targets :: proc(comp: ^Loaded_Component) {
	if comp == nil do return
	if comp.descriptor.component_kind != .Extension do return
	if len(comp.registration.targets) > 0 do return

	registry := &GLOBAL_MODULE_MANAGER.registry
	for dependency in comp.descriptor.dependencies {
		name := string(dependency.name)
		if len(name) == 0 do continue
		handle, found := component_lookup_by_name(registry, name)
		if !found {
			continue
		}
		min_version := dependency.min_version
		if !dependency.has_min_version do min_version = {}
		max_version := dependency.max_version
		if !dependency.has_max_version do max_version = Core.Version{9, 9, 9}
		append(
			&comp.registration.targets,
			Core.Extension_Target {
				module = handle,
				min_version = min_version,
				max_version = max_version,
			},
		)
	}
}

@(private)
component_kind_post_register :: proc(
	registry: ^Component_Registry,
	comp: ^Loaded_Component,
) -> bool {
	if registry == nil || comp == nil do return false

	switch registry.kind {
	case .Extension:
		if len(comp.registration.targets) == 0 {
			log.errorf("Extension '%s' has no target modules.", comp.id_name)
			return false
		}
		for target in comp.registration.targets {
			mod, found := component_registry_get(&GLOBAL_MODULE_MANAGER.registry, target.module)
			if !found {
				log.errorf("Extension '%s' targets an invalid module handle.", comp.id_name)
				return false
			}
			actual := mod.descriptor.version
			if !version_in_range(actual, target.min_version, target.max_version) {
				log.errorf(
					"Extension '%s' target module '%s' has incompatible version %d.%d.%d.",
					comp.id_name,
					mod.descriptor.name,
					actual.major, actual.minor, actual.patch,
				)
				return false
			}
		}
	case .Module, .Plugin:
	}
	return true
}


component_collect_by_type :: proc(
	registry: ^Component_Registry,
	lib_type: Core.Lib_Type,
	allocator: mem.Allocator,
) -> [dynamic]Core.ComponentHandle {
	result := make([dynamic]Core.ComponentHandle, 0, allocator)
	if registry == nil || !registry.initialized do return result
	for handle in registry.by_type[lib_type] {
		if component_is_valid(registry, handle) {
			append(&result, handle)
		}
	}
	return result
}

component_kind_name :: proc(kind: Core.Component_Kind) -> string {
	switch kind {
	case .Module:    return "Module"
	case .Extension: return "Extension"
	case .Plugin:    return "Plugin"
	}
	return "Component"
}
