package tests

import mac "../src"
import "core:testing"
import "core:time"

@(test)
opening_window_holds_full_refresh_for_a_bounded_time :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	mac.manager_init(&state.manager); defer mac.manager_destroy(&state.manager)
	state.event_user = &r
	state.structural_dirty, state.dirty = true, true
	state.opening_guards = make(map[u32]mac.Opening_Guard); defer delete(state.opening_guards)
	state.opening_guards[7] = {}
	last := time.now()
	mac.desktop_refresh_tick(&state, &last, time.time_add(last, 100 * time.Millisecond), resize_collect)
	testing.expect_value(t, r.calls, 0)
	testing.expect(t, state.structural_dirty)
	mac.desktop_refresh_tick(&state, &last, time.time_add(last, mac.OPENING_REFRESH_HOLD), resize_collect)
	testing.expect_value(t, r.calls, 1)
}

@(test)
finished_opening_runs_the_held_refresh :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	mac.manager_init(&state.manager); defer mac.manager_destroy(&state.manager)
	state.event_user = &r
	state.structural_dirty = true
	last := time.now()
	mac.desktop_refresh_tick(&state, &last, last, resize_collect)
	testing.expect_value(t, r.calls, 1)
}

@(test)
created_controls_do_not_rescan_the_desktop :: proc(t: ^testing.T) {
	testing.expect(t, !mac.created_role_relevant("AXCreated", "AXMenu"))
	testing.expect(t, !mac.created_role_relevant("AXCreated", "AXStaticText"))
	testing.expect(t, mac.created_role_relevant("AXCreated", "AXWindow"))
	testing.expect(t, mac.created_role_relevant("AXCreated", "AXSheet"))
	testing.expect(t, mac.created_role_relevant("AXCreated", ""))
	testing.expect(t, mac.created_role_relevant("AXWindowCreated", ""))
}

@(test)
background_scan_delivers_each_window_list_once :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	mac.manager_init(&state.manager); defer mac.manager_destroy(&state.manager)
	state.event_user = &r
	element := mac.cf_string("scan element"); defer mac.CFRelease(element)
	state.applications = make(map[i32]mac.Application); defer delete(state.applications)
	state.applications[42] = {element = element}
	mac.window_scan_start(&state.scan, proc(_: mac.Ref, name: string) -> (mac.Ref, i32) {
		return mac.cf_string(name), 0
	})
	defer mac.window_scan_stop(&state.scan)
	last := time.now(); now := time.time_add(last, time.Second)
	mac.desktop_refresh_tick(&state, &last, now, resize_collect)
	testing.expect_value(t, r.calls, 0)
	for _ in 0 ..< 2000 {
		mac.desktop_refresh_tick(&state, &last, now, resize_collect)
		if r.calls != 0 {break}
		time.sleep(time.Millisecond)
	}
	testing.expect_value(t, r.calls, 1)
	list, status, found := mac.window_scan_take(&state.scan, 42, element)
	testing.expect(t, found && list != nil && status == 0)
	mac.CFRelease(list)
	_, _, other := mac.window_scan_take(&state.scan, 43, element)
	testing.expect(t, !other)
}

@(test)
window_change_during_scan_discards_its_readings :: proc(t: ^testing.T) {
	state: mac.State
	element := mac.cf_string("scan element"); defer mac.CFRelease(element)
	state.applications = make(map[i32]mac.Application); defer delete(state.applications)
	state.applications[42] = {element = element}
	mac.window_scan_start(&state.scan, proc(_: mac.Ref, name: string) -> (mac.Ref, i32) {
		return mac.cf_string(name), 0
	})
	defer mac.window_scan_stop(&state.scan)
	now := time.now()
	testing.expect(t, !mac.window_scan_ready(&state, now))
	mac.mark_structural(&state)
	expired := time.time_add(now, mac.WINDOW_SCAN_LIMIT)
	ready := false
	for _ in 0 ..< 2000 {
		if ready = mac.window_scan_ready(&state, expired); ready {break}
		time.sleep(time.Millisecond)
	}
	testing.expect(t, ready)
	_, _, found := mac.window_scan_take(&state.scan, 42, element)
	testing.expect(t, !found)
}
