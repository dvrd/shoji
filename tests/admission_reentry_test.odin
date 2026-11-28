package tests
import mac "../src"
import layout "../src/layout"
import "core:testing"

@(test)
previously_hidden_newcomer_is_admitted_when_it_becomes_visible :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer delete(state.opening_windows)
	state.opening_tracking = true
	state.opening_backend = {
		prepare = mac.opening_apply_seed,
	}
	mac.execute(&state.manager, {"config", "tab_indicator_position", "top"})
	mac.execute(&state.manager, {"window", "1", "--column-display", "tabbed"})
	value := mac.Window {
		id      = 30,
		pid     = 42,
		app     = "Chrome",
		role    = "AXWindow",
		subrole = "AXStandardWindow",
		space   = 100,
		hidden  = true,
		frame   = {10, 10, 700, 600},
	}
	w := mac.opening_observe(&state, {}, nil, value)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Excluded)
	testing.expect(t, layout.find(state.manager.spaces[0].view.root, w.id) == nil)
	value.hidden = false
	mac.opening_observe(&state, {}, nil, value)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Opening)
	node := layout.find(state.manager.spaces[0].view.root, w.id)
	testing.expect(t, node != nil && node.column_tabbed)
	target := mac.select_window(&state.manager, "east")
	testing.expect(t, target != nil && target.id == w.id)
}

@(test)
excluded_newcomer_recovers_after_minimization_or_native_fullscreen :: proc(t: ^testing.T) {
	for fullscreen in ([2]bool{false, true}) {
		state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
		defer mac.manager_destroy(&state.manager); defer delete(r.actions)
		defer delete(state.opening_windows)
		state.opening_tracking = true
		state.opening_backend = {
			prepare = mac.opening_apply_seed,
		}
		value := mac.Window {
			id         = 30,
			pid        = 42,
			role       = "AXWindow",
			subrole    = "AXStandardWindow",
			space      = 100,
			minimized  = !fullscreen,
			fullscreen = fullscreen,
			frame      = {10, 10, 700, 600},
		}
		w := mac.opening_observe(&state, {}, nil, value)
		testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Excluded)
		value.minimized, value.fullscreen = false, false
		mac.opening_observe(&state, {}, nil, value)
		testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Opening)
		testing.expect(t, layout.find(state.manager.spaces[0].view.root, w.id) != nil)
	}
}

@(test)
newcomer_excluded_for_a_provisional_subrole_is_admitted_once_standard :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer delete(state.opening_windows)
	state.opening_tracking = true
	state.opening_backend = {
		prepare = mac.opening_apply_seed,
	}
	value := mac.Window {
		id      = 30,
		pid     = 42,
		role    = "AXWindow",
		subrole = "AXDialog",
		space   = 100,
		frame   = {10, 10, 700, 600},
	}
	w := mac.opening_observe(&state, {}, nil, value)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Excluded)
	// A refresh that skipped the role read leaves the dialog excluded.
	value.role, value.subrole = "", ""
	mac.opening_observe(&state, {}, nil, value)
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Excluded)
	testing.expect_value(t, w.subrole, "AXDialog")
	value.role, value.subrole = "AXWindow", "AXStandardWindow"
	mac.opening_observe(&state, {}, nil, value)
	testing.expect_value(t, w.subrole, "AXStandardWindow")
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Opening)
	testing.expect(t, layout.find(state.manager.spaces[0].view.root, w.id) != nil)
	// Once admitted the role is settled; a later differing read is ignored.
	value.subrole = "AXDialog"
	mac.opening_observe(&state, {}, nil, value)
	testing.expect_value(t, w.subrole, "AXStandardWindow")
}

@(test)
excluded_windows_keep_float_and_management_rules :: proc(t: ^testing.T) {
	for mode in 0 ..< 3 {
		state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
		defer mac.manager_destroy(&state.manager); defer delete(r.actions)
		defer delete(state.opening_windows)
		state.opening_tracking = true
		state.opening_backend = {
			prepare = mac.opening_apply_seed,
		}
		s := state.manager.spaces[0]
		if mode == 2 {
			mac.set_layout(&state.manager, s, .Float)
		}
		value := mac.Window {
			id      = 30,
			pid     = 42,
			role    = "AXWindow",
			subrole = "AXStandardWindow",
			space   = 100,
			frame   = {10, 10, 700, 600},
		}
		if mode == 0 {
			value.floating = true
		}
		if mode == 1 {
			value.manage_override = false
		}
		w := mac.opening_observe(&state, {}, nil, value)
		testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Excluded)
		clear(&r.actions)
		mac.opening_observe(&state, {}, nil, value)
		testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Excluded)
		testing.expect_value(t, mac.window_json(&state.manager, w).opening_state, "excluded")
		testing.expect_value(t, len(r.actions), 0)
		testing.expect(t, layout.find(s.view.root, w.id) == nil)
	}
}
