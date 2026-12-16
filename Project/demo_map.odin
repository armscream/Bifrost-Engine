// Project/demo_map.odin
//
// Map-change event subscription and async travel helpers for the demo.
// Map-scoped gameplay/UI observes these flags rather than polling the travel
// worker directly.
package Project

import Core "../Engine/src/Core"

Demo_Map_State :: struct {
	subscription:     Core.Map_Subscription_Handle,
	travel_in_flight: bool,
	map_swapped:      bool,
}

PROJECT_DEMO_MAP := Demo_Map_State{
	subscription = Core.MAP_SUBSCRIPTION_INVALID,
}

@(private = "file")
project_demo_map_event :: proc "c" (event: Core.Map_Change_Event, user_data: rawptr) {
	_ = user_data
	st := &PROJECT_DEMO_MAP
	switch event.phase {
	case .Travel_Started, .Travel_Ready:
		st.travel_in_flight = true
	case .Map_Swapped:
		st.travel_in_flight = false
		st.map_swapped = true
		project_main_menu_on_map_swapped()
	case .Travel_Failed:
		st.travel_in_flight = false
		project_main_menu_on_travel_failed()
	}
}

project_demo_map_init :: proc() {
	st := &PROJECT_DEMO_MAP
	if st.subscription != Core.MAP_SUBSCRIPTION_INVALID do return
	st.travel_in_flight = false
	st.map_swapped = false
	st.subscription = Core.engine_map_subscribe(project_demo_map_event)
}

project_demo_map_shutdown :: proc() {
	st := &PROJECT_DEMO_MAP
	if st.subscription != Core.MAP_SUBSCRIPTION_INVALID {
		_ = Core.engine_map_unsubscribe(st.subscription)
	}
	st^ = Demo_Map_State{subscription = Core.MAP_SUBSCRIPTION_INVALID}
}

project_demo_map_travel :: proc(target: string) -> bool {
	if len(target) == 0 do return false
	info := Core.engine_map_travel_status()
	if info.status == .Loading || info.status == .Ready || info.status == .Swapping {
		return false
	}
	return Core.engine_map_travel(target)
}
