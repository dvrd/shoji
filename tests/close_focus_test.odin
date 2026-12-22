package tests

import mac "../src"
import "core:testing"
import "core:time"
import layout "../src/layout"

observe_minimize :: proc(state: ^mac.State, id: u32) {
	value := state.manager.windows[id]^
	value.minimized, value.ordered_in = true, false
	mac.opening_observe(state, {}, nil, value)
}

@(test)
minimizing_active_tab_focuses_the_previous_tab :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	m := &state.manager; tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	mac.execute(m, {"window", "3", "--focus"})
	mac.execute(m, {"window", "1", "--focus"})
	clear(&r.actions)
	observe_minimize(&state, 1)
	testing.expect_value(t, mac.reconcile_window_memberships(m), "")
	testing.expect(t, mac.prefer_minimized_stack(&state))
	testing.expect_value(t, m.spaces[0].view.scroll.focused, u32(3))
	mac.flush_visible(m)
	mac.close_focus_tick(&state, time.time_add(time.now(), 200 * time.Millisecond))
	testing.expect_value(t, m.focused, u32(3))
	testing.expect(t, m.windows[3].focused && !m.windows[1].focused && m.windows[1].minimized)
	testing.expect_value(t, m.spaces[0].view.scroll.focused, u32(3))
	testing.expect_value(t, layout.find(m.spaces[0].view.root, 3).order[0], u32(3))
	focus_count := 0
	for a in r.actions {
		if a.kind == .Focus {
			testing.expect_value(t, a.window, u32(3))
			focus_count += 1
		}
	}
	testing.expect_value(t, focus_count, 1)
	testing.expect(t, !mac.execute(m, {"window", "--focus", "stack.recent"}).failed)
	testing.expect_value(t, m.focused, u32(2))
}

@(test)
minimizing_tab_ignores_stale_native_focus_and_skips_unavailable_tabs :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	m := &state.manager; tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	mac.config(m, {"tab_conceal", "on"})
	testing.expect(t, m.windows[3].concealed)
	m.windows[1].ordered_in = false
	testing.expect_value(t, mac.reconcile_window_memberships(m), "")
	observe_minimize(&state, 1)
	observe_minimize(&state, 2)
	testing.expect_value(t, mac.reconcile_window_memberships(m), "")
	mac.refresh_set_focus(&state, 1)
	mac.flush_visible(m)
	mac.close_focus_tick(&state)
	testing.expect(t, m.windows[3].focused && !m.windows[3].concealed)
	mac.refresh_set_focus(&state, 1)
	testing.expect_value(t, m.focused, u32(3))
}

@(test)
minimizing_tab_respects_intervening_focus_and_space_changes :: proc(t: ^testing.T) {
	Scenario :: enum {Background, Changed_Focus, Changed_Space, Restored, No_Survivors}
	for scenario in Scenario {
		state: mac.State; r: Recorder
		m := &state.manager; tab_fixture(m, &r)
		defer mac.manager_destroy(m); defer delete(r.actions)
		observe_minimize(&state, scenario == .Background ? 2 : 1)
		testing.expect_value(t, mac.reconcile_window_memberships(m), "")
		mac.flush_visible(m)
		switch scenario {
		case .Background: testing.expect_value(t, m.focused, u32(1))
		case .Changed_Focus: mac.focus_window(m, 4)
		case .Changed_Space: m.active_space = 200
		case .Restored: m.windows[1].minimized = false
		case .No_Survivors: mac.remove_window(m, 2); mac.remove_window(m, 3)
		}
		testing.expect(t, !mac.prefer_minimized_stack(&state))
		before := m.focused
		clear(&r.actions)
		mac.close_focus_tick(&state)
		testing.expect_value(t, m.focused, before)
		testing.expect_value(t, state.close_focus.space, u64(0))
		for a in r.actions {testing.expect(t, a.kind != .Focus)}
	}
}

@(test)
minimizing_tab_retries_focus_without_overriding_a_later_choice :: proc(t: ^testing.T) {
	for switched in ([2]bool{true, false}) {
		state: mac.State; r: Recorder
		m := &state.manager; tab_fixture(m, &r)
		defer mac.manager_destroy(m); defer delete(r.actions)
		observe_minimize(&state, 1)
		testing.expect_value(t, mac.reconcile_window_memberships(m), "")
		mac.flush_visible(m)
		now := time.now()
		r.fail = true
		mac.close_focus_tick(&state, now)
		testing.expect_value(t, m.focused, u32(0))
		testing.expect(t, !mac.prefer_minimized_stack(&state))
		r.fail = false
		if switched {mac.refresh_set_focus(&state, 4)}
		mac.close_focus_tick(&state, time.time_add(now, 200 * time.Millisecond))
		testing.expect_value(t, m.focused, switched ? u32(4) : u32(2))
	}
}

@(test)
closing_focused_scroll_window_focuses_the_surviving_visible_window :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	m := &state.manager
	defer mac.manager_destroy(m); defer delete(r.actions)
	niri_open(m, 2); niri_open(m, 3)
	mac.remove_observed_window(&state, 3)
	mac.flush(m, m.spaces[0]); clear(&r.actions)
	mac.close_focus_tick(&state, time.time_add(time.now(), 200 * time.Millisecond))
	testing.expect_value(t, m.focused, u32(2))
	focused := false
	for action in r.actions { if action.kind == .Focus && action.window == 2 { focused = true } }
	testing.expect(t, focused)
}

@(test)
closing_multiple_windows_recovers_to_a_window_that_still_exists :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	m := &state.manager
	defer mac.manager_destroy(m); defer delete(r.actions)
	niri_open(m, 2); niri_open(m, 3)
	mac.remove_observed_window(&state, 3); mac.remove_observed_window(&state, 2)
	mac.flush(m, m.spaces[0])
	mac.close_focus_tick(&state, time.time_add(time.now(), 200 * time.Millisecond))
	testing.expect_value(t, m.focused, u32(1))
}

@(test)
close_focus_preserves_intervening_focus_and_space_changes :: proc(t: ^testing.T) {
	for switch_space in ([2]bool{false, true}) {
		state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
		m := &state.manager
		niri_open(m, 2); niri_open(m, 3)
		mac.remove_observed_window(&state, 3); mac.flush(m, m.spaces[0])
		clear(&r.actions)
		if switch_space { m.active_space = 200 } else { mac.focus_window(m, 1) }
		mac.close_focus_tick(&state, time.time_add(time.now(), 200 * time.Millisecond))
		testing.expect_value(t, m.focused, switch_space ? u32(0) : u32(1))
		for action in r.actions { testing.expect(t, action.kind != .Focus) }
		testing.expect_value(t, state.close_focus.space, u64(0))
		mac.manager_destroy(m); delete(r.actions)
	}
}

@(test)
close_focus_retries_transient_backend_failure_and_has_a_deadline :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	m := &state.manager
	defer mac.manager_destroy(m); defer delete(r.actions)
	niri_open(m, 2)
	mac.remove_observed_window(&state, 2); mac.flush(m, m.spaces[0])
	now := time.now(); r.fail = true
	mac.close_focus_tick(&state, time.time_add(now, 200 * time.Millisecond))
	testing.expect_value(t, m.focused, u32(0))
	r.fail = false
	mac.close_focus_tick(&state, time.time_add(now, 400 * time.Millisecond))
	testing.expect_value(t, m.focused, u32(1))
	niri_open(m, 2)
	mac.remove_observed_window(&state, 2); mac.flush(m, m.spaces[0])
	clear(&r.actions)
	mac.close_focus_tick(&state, time.time_add(time.now(), 3 * time.Second))
	testing.expect_value(t, m.focused, u32(0))
	testing.expect_value(t, state.close_focus.space, u64(0))
	for action in r.actions { testing.expect(t, action.kind != .Focus) }
}

@(test)
close_focus_ignores_offscreen_columns_and_unfocused_window_closes :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	m := &state.manager
	defer mac.manager_destroy(m); defer delete(r.actions)
	niri_open(m, 2); niri_open(m, 3)
	s := m.spaces[0]
	s.view.scroll.anchor = 0; s.view.scroll.offset = -16
	layout.scroll_update(&s.view)
	candidate := mac.close_focus_candidate(m, s)
	testing.expect(t, candidate == 1 || candidate == 2)
	mac.remove_observed_window(&state, 2)
	testing.expect_value(t, state.close_focus.space, u64(0))
}

@(test)
closing_a_launcher_keeps_the_application_it_opened :: proc(t: ^testing.T) {
	for unmanaged in ([]bool{true, false}) {
		state: mac.State; r: Recorder
		m := &state.manager; tab_fixture(m, &r)
		defer mac.manager_destroy(m); defer delete(r.actions)
		mac.execute(m, {"window", "3", "--focus"})
		launcher := mac.discover_window(m, {
			id = 90, pid = 300, role = "AXWindow", subrole = "AXDialog", floating = true,
			space = 100, display = 10, frame = {0, 0, 400, 300},
		})
		launcher.floating = unmanaged
		mac.refresh_set_focus(&state, 90)
		testing.expect_value(t, m.focused, u32(90))
		mac.remove_observed_window(&state, 90)
		clear(&r.actions)
		mac.close_focus_tick(
			&state,
			time.time_add(time.now(), 200 * time.Millisecond),
			proc(_: ^mac.State) -> u32 {return 2},
		)
		testing.expect_value(t, m.focused, unmanaged ? u32(2) : u32(3))
		testing.expect_value(t, state.close_focus.space, u64(0))
		if unmanaged {
			testing.expect_value(t, layout.find(m.spaces[0].view.root, 2).order[0], u32(2))
			for a in r.actions {testing.expect(t, a.kind != .Focus)}
		}
	}
}

@(test)
closing_a_launcher_without_native_focus_recovers_the_visible_tab :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	m := &state.manager; tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	mac.execute(m, {"window", "3", "--focus"})
	mac.discover_window(m, {
		id = 90, pid = 300, role = "AXWindow", subrole = "AXDialog", floating = true,
		space = 100, display = 10, frame = {0, 0, 400, 300},
	})
	mac.refresh_set_focus(&state, 90)
	mac.remove_observed_window(&state, 90)
	missing := proc(_: ^mac.State) -> u32 {return 0}
	now := time.now()
	mac.close_focus_tick(&state, time.time_add(now, 200 * time.Millisecond), missing)
	testing.expect_value(t, m.focused, u32(0))
	mac.close_focus_tick(&state, time.time_add(now, 2 * mac.CLOSE_FOCUS_NATIVE_WAIT), missing)
	testing.expect_value(t, m.focused, u32(3))
}
