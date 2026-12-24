// Engine/src/Core/animation_events.odin
//
// Animation event signal bus. The animation provider and editor timeline emit
// animation events here; gameplay systems subscribe to listen for named events
// such as footsteps without polling every entity.
package Core

import "core:mem"
import "core:strings"

ANIMATION_EVENT_STATE_SERVICE_NAME :: "Core.AnimationEvents"

Animation_Event_Subscription :: distinct u64
ANIMATION_EVENT_SUBSCRIPTION_INVALID :: Animation_Event_Subscription(0)

Animation_Event_Signal :: struct {
	entity: Entity_Handle,
	event:  Animation_Event,
}

Animation_Event_Listener :: proc "c" (signal: Animation_Event_Signal, user_data: rawptr)

@(private)
Animation_Event_Subscription_Entry :: struct {
	handle:    Animation_Event_Subscription,
	listener:  Animation_Event_Listener,
	user_data: rawptr,
	name:      string,
}

@(private)
Animation_Event_State :: struct {
	allocator:         mem.Allocator,
	initialized:       bool,
	subscriptions:     [dynamic]Animation_Event_Subscription_Entry,
	next_subscription: u64,
}

@(private)
GLOBAL_ANIMATION_EVENT_STATE: Animation_Event_State

@(private)
animation_event_state_ensure :: proc() -> ^Animation_Event_State {
	st := &GLOBAL_ANIMATION_EVENT_STATE
	if st.initialized do return st
	st.allocator = context.allocator
	st.subscriptions = make([dynamic]Animation_Event_Subscription_Entry, 0, 8, st.allocator)
	st.initialized = true
	return st
}

@(private)
animation_event_state :: proc() -> ^Animation_Event_State {
	if svc := service_abi(ANIMATION_EVENT_STATE_SERVICE_NAME, Animation_Event_State); svc != nil {
		if svc.initialized do return svc
	}
	return &GLOBAL_ANIMATION_EVENT_STATE
}

// engine_anim_event_state_register publishes the host-owned event bus through
// the service registry so modules and extensions share one listener table.
// engine_anim_event_state_destroy releases host-owned subscriptions at engine
// shutdown or in isolated tests.
engine_anim_event_state_destroy :: proc() {
	st := &GLOBAL_ANIMATION_EVENT_STATE
	if !st.initialized do return
	for sub in st.subscriptions {
		if len(sub.name) > 0 do delete(sub.name, st.allocator)
	}
	delete(st.subscriptions)
	st^ = {}
}

engine_anim_event_state_register :: proc(registry: ^Service_Registry) -> bool {
	if registry == nil do return false
	st := animation_event_state_ensure()
	if _, found := service_find(registry, ANIMATION_EVENT_STATE_SERVICE_NAME); found do return true
	_, ok := service_register(registry, {}, Service_Registration {
		name     = ANIMATION_EVENT_STATE_SERVICE_NAME,
		instance = rawptr(st),
	})
	return ok
}

// engine_anim_event_subscribe registers a listener for animation events. An
// empty event_name receives every event; otherwise only matching names are
// delivered. Listeners receive events synchronously and may unsubscribe.
engine_anim_event_subscribe :: proc(
	listener: Animation_Event_Listener,
	user_data: rawptr = nil,
	event_name: string = "",
) -> Animation_Event_Subscription {
	if listener == nil do return ANIMATION_EVENT_SUBSCRIPTION_INVALID
	st := animation_event_state()
	if !st.initialized do st = animation_event_state_ensure()
	st.next_subscription += 1
	handle := Animation_Event_Subscription(st.next_subscription)
	owned_name := ""
	if len(event_name) > 0 do owned_name = strings.clone(event_name, st.allocator)
	append(&st.subscriptions, Animation_Event_Subscription_Entry {
		handle    = handle,
		listener  = listener,
		user_data = user_data,
		name      = owned_name,
	})
	return handle
}

engine_anim_event_unsubscribe :: proc(handle: Animation_Event_Subscription) -> bool {
	if handle == ANIMATION_EVENT_SUBSCRIPTION_INVALID do return false
	st := animation_event_state()
	if !st.initialized do return false
	for sub, i in st.subscriptions {
		if sub.handle != handle do continue
		if len(sub.name) > 0 do delete(sub.name, st.allocator)
		ordered_remove(&st.subscriptions, i)
		return true
	}
	return false
}

// engine_anim_event_emit raises one animation event for every matching
// listener. Strings in the signal stay valid for the duration of the callback.
engine_anim_event_emit :: proc(entity: Entity_Handle, event: Animation_Event) {
	st := animation_event_state()
	if !st.initialized || len(st.subscriptions) == 0 do return

	name_owned := event.name
	if len(name_owned) > 0 do name_owned = strings.clone(name_owned, st.allocator)
	defer if len(name_owned) > 0 do delete(name_owned, st.allocator)
	text_owned := event.text
	if len(text_owned) > 0 do text_owned = strings.clone(text_owned, st.allocator)
	defer if len(text_owned) > 0 do delete(text_owned, st.allocator)

	signal := Animation_Event_Signal {
		entity = entity,
		event  = event,
	}
	signal.event.name = name_owned
	signal.event.text = text_owned

	handles := make([]Animation_Event_Subscription, len(st.subscriptions), st.allocator)
	defer delete(handles, st.allocator)
	for sub, i in st.subscriptions do handles[i] = sub.handle

	for handle in handles {
		for sub in st.subscriptions {
			if sub.handle != handle do continue
			if len(sub.name) == 0 || sub.name == signal.event.name {
				if sub.listener != nil do sub.listener(signal, sub.user_data)
			}
			break
		}
	}
}
