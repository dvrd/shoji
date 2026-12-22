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

@(test)
background_scan_frees_temporary_memory_between_scans :: proc(t: ^testing.T) {
	@(static) used_before, used_after: [2]uint
	@(static) runs: int
	runs = 0
	state: mac.State
	element := mac.cf_string("scan element"); defer mac.CFRelease(element)
	state.applications = make(map[i32]mac.Application); defer delete(state.applications)
	state.applications[42] = {element = element}
	mac.window_scan_start(&state.scan, proc(_: mac.Ref, name: string) -> (mac.Ref, i32) {
		used_before[runs] = temp_bytes_used()
		list := mac.cf_string(name)
		used_after[runs] = temp_bytes_used()
		runs += 1
		return list, 0
	})
	defer mac.window_scan_stop(&state.scan)
	for _ in 0 ..< 2 {
		now := time.now()
		testing.expect(t, !mac.window_scan_ready(&state, now))
		ready := false
		for _ in 0 ..< 2000 {
			if ready = mac.window_scan_ready(&state, now); ready {break}
			time.sleep(time.Millisecond)
		}
		testing.expect(t, ready)
		mac.window_scan_release(&state.scan)
	}
	testing.expect_value(t, runs, 2)
	testing.expect(t, used_after[0] > 0)
	testing.expect_value(t, used_before[1], 0)
}

@(test)
exposure_suspends_decorations_until_the_window_returns :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	mac.focus_window(&state.manager, 1)
	exposed := proc(_: ^mac.State, _: u32) -> bool {return true}
	normal := proc(_: ^mac.State, _: u32) -> bool {return false}
	now := time.now()
	mac.exposure_tick(&state, now, normal); mac.workspace_tick(&state, detect_dock = false)
	testing.expect(t, !state.manager.suspended)
	now = time.time_add(now, mac.EXPOSURE_POLL)
	mac.exposure_tick(&state, now, exposed); mac.workspace_tick(&state, detect_dock = false)
	testing.expect(t, state.manager.suspended)
	mac.focus_window(&state.manager, 0)
	now = time.time_add(now, mac.EXPOSURE_POLL)
	mac.exposure_tick(&state, now, exposed); mac.workspace_tick(&state, detect_dock = false)
	testing.expect(t, state.manager.suspended)
	now = time.time_add(now, mac.EXPOSURE_POLL)
	mac.exposure_tick(&state, now, normal); mac.workspace_tick(&state, detect_dock = false)
	testing.expect(t, !state.manager.suspended)
}

@(test)
exposure_compares_presented_size_with_logical_size :: proc(t: ^testing.T) {
	testing.expect(t, mac.exposure_scaled({8, 50, 1712, 1059}, {1114, 352, 519, 321}))
	testing.expect(t, !mac.exposure_scaled({8, 50, 1712, 1059}, {8, 50, 1712, 1059}))
	testing.expect(t, !mac.exposure_scaled({8, 50, 1712, 1059}, {-900, 50, 1712, 1059}))
	testing.expect(t, !mac.exposure_scaled({}, {}))
}

@(test)
idle_loop_slows_only_after_quiet_time :: proc(t: ^testing.T) {
	now := time.now()
	testing.expect_value(t, mac.loop_interval(now, now), f64(mac.LOOP_ACTIVE))
	testing.expect_value(t, mac.loop_interval(now, time.time_add(now, mac.LOOP_QUIET_AFTER)), f64(mac.LOOP_IDLE))
	state: mac.State
	testing.expect(t, !mac.loop_busy(&state))
	state.window_dirty = true
	testing.expect(t, mac.loop_busy(&state))
}
