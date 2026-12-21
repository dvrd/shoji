package tests

import mac "../src"
import layout "../src/layout"
import "core:testing"
import "core:time"

@(test)
timed_out_app_pauses_frame_polling_until_its_window_list_recovers :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	m := &state.manager; tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	state.applications = make(map[i32]mac.Application)
	state.opening_windows = make(map[u32]bool)
	defer delete(state.applications); defer delete(state.opening_windows)
	state.opening_backend = {prepare = mac.opening_apply_seed}
	w := mac.discover_window(m, {
		id = 90, pid = 300, role = "AXWindow", subrole = "AXStandardWindow",
		space = 100, display = 10, frame = m.windows[1].frame,
	})
	state.opening_windows[w.id] = true
	attempts := 0
	state.applications[w.pid] = {element = &attempts}
	app := &state.applications[w.pid]
	read := proc(element: mac.Ref, name: string) -> (mac.Ref, i32) {
		n := (^int)(element)
		n^ += 1
		if n^ == 1 {return nil, mac.AX_CANNOT_COMPLETE}
		return element, 0
	}
	now := time.now()
	testing.expect(t, mac.application_windows(app, now, read) == nil)
	retry := app.ax_retry_at
	testing.expect(t, time.diff(now, retry) > 0)
	for _ in 0 ..< 3 {
		testing.expect(t, mac.application_windows(app, now, read) == nil)
		mac.opening_tick(&state)
	}
	testing.expect_value(t, attempts, 1)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Pending)
	testing.expect(t, !mac.execute(m, {"window", "--focus", "stack.next"}).failed)
	testing.expect_value(t, m.focused, u32(2))
	testing.expect(t, mac.application_windows(app, retry, read) == app.element)
	testing.expect_value(t, attempts, 2)
	testing.expect_value(t, app.ax_retry_at, time.Time{})
	// A missing window frame after the app responds must not pause its
	// other windows or allow the previous frame to complete admission.
	mac.reconcile_window_model(m, {id = w.id, pid = w.pid, frame_valid = false})
	mac.opening_tick(&state)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Pending)
	mac.reconcile_window_model(m, {id = w.id, pid = w.pid, frame = m.windows[1].frame})
	mac.opening_tick(&state)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Opening)
	testing.expect_value(t, m.focused, u32(2))
	stack := layout.find(m.spaces[0].view.root, w.id)
	testing.expect(t, stack != nil && stack.order[0] == m.focused)
}

@(test)
accessory_polling_requires_an_on_screen_window_or_frontmost_application :: proc(t: ^testing.T) {
	owners := make(map[i32]bool)
	defer delete(owners)
	owners[42] = true
	testing.expect(t, mac.poll_application_windows(42, 1, 43, owners, true))
	testing.expect(t, mac.poll_application_windows(43, 1, 43, owners, true))
	testing.expect(t, !mac.poll_application_windows(44, 1, 43, owners, true))
	// Regular apps retain background window/tab reconciliation.
	testing.expect(t, mac.poll_application_windows(44, 0, 43, owners, true))
	testing.expect(t, !mac.poll_application_windows(42, 2, 43, owners, true))
	// Failed WindowServer discovery must not suppress accessory discovery.
	testing.expect(t, mac.poll_application_windows(44, 1, 43, owners, false))
}
