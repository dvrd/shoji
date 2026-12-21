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
