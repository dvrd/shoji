package tests
import mac "../src"
import "core:testing"

edge_swipe :: proc(state: ^mac.State, s: ^mac.Space, delta: f64) {
	state.stack_touch.horizontal_space = s.id
	state.stack_touch.horizontal_layout = s.view.layout
	state.stack_touch.horizontal_travel = 0
	state.stack_touch.horizontal_switched = false
	state.stack_touch.horizontal_tabs = mac.touch_focus_tabbed(&state.manager, s)
	for _ in 0 ..< 4 {mac.stack_touch_horizontal(state, delta, 0, false)}
	mac.stack_touch_horizontal(state, 0, 0, true)
}

space_focus_actions :: proc(r: ^Recorder) -> (count: int, target: u64) {
	for action in r.actions {
		if action.kind == .Space_Focus {
			count += 1; target = action.space
		}
	}
	return
}

@(test)
three_finger_tab_edge_switches_spaces_after_the_last_tab :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	m := &state.manager; s := m.spaces[0]
	mac.add_space(m, 200, s.display, s.index + 1, s.view.frame)
	mac.add_space(m, 300, s.display, s.index + 2, s.view.frame)
	niri_open(m, 2)
	mac.execute(m, {"window", "1", "--stack", "2"})
	mac.execute(m, {"window", "1", "--column-display", "tabbed"})
	mac.execute(m, {"config", "tab_indicator_position", "top"})
	mac.execute(m, {"window", "1", "--focus"})
	resize(&r.actions, 0)
	edge_swipe(&state, s, -.1)
	testing.expect_value(t, m.focused, u32(2))
	count, target := space_focus_actions(&r)
	testing.expect_value(t, count, 0)
	edge_swipe(&state, s, -.1)
	count, target = space_focus_actions(&r)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, target, u64(200))
	testing.expect(t, !s.view.scroll.dragging)
	resize(&r.actions, 0)
	mac.focus_window(m, 1)
	edge_swipe(&state, s, .1)
	count, target = space_focus_actions(&r)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, target, u64(300))
}

@(test)
three_finger_column_edges_switch_once_and_end_any_partial_pan :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	m := &state.manager; s := m.spaces[0]
	mac.add_space(m, 200, s.display, s.index + 1, s.view.frame)
	mac.add_space(m, 300, s.display, s.index + 2, s.view.frame)
	niri_open(m, 2)
	for delta, i in ([2]f64{-.03, .03}) {
		mac.execute(m, {"window", i == 0 ? "2" : "1", "--focus"})
		resize(&r.actions, 0)
		edge_swipe(&state, s, delta)
		count, target := space_focus_actions(&r)
		testing.expect_value(t, count, 1)
		testing.expect_value(t, target, i == 0 ? u64(200) : u64(300))
		testing.expect(t, !s.view.scroll.dragging && !state.stack_touch.horizontal_active)
	}
}

@(test)
three_finger_edge_short_swipes_and_unavailable_spaces_do_not_switch :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	s := state.manager.spaces[0]
	mac.add_space(&state.manager, 200, s.display, s.index + 1, s.view.frame)
	resize(&r.actions, 0)
	edge_swipe(&state, s, -.01)
	count, _ := space_focus_actions(&r)
	testing.expect_value(t, count, 0)
	s.visible = false
	edge_swipe(&state, s, -.1)
	count, _ = space_focus_actions(&r)
	testing.expect_value(t, count, 0)
	s.visible = true
	state.manager.suspended = true
	edge_swipe(&state, s, -.1)
	count, _ = space_focus_actions(&r)
	testing.expect_value(t, count, 0)
}

@(test)
three_finger_empty_scroll_space_can_switch_spaces :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	s := state.manager.spaces[0]
	mac.add_space(&state.manager, 200, s.display, s.index + 1, s.view.frame)
	mac.remove_window(&state.manager, 1)
	resize(&r.actions, 0)
	edge_swipe(&state, s, -.1)
	count, target := space_focus_actions(&r)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, target, u64(200))
	testing.expect(t, !s.view.scroll.dragging)
}

@(test)
three_finger_column_navigation_precedes_space_switching :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	m := &state.manager; s := m.spaces[0]
	mac.add_space(m, 200, s.display, s.index + 1, s.view.frame)
	niri_open(m, 2)
	mac.execute(m, {"window", "1", "--focus"})
	resize(&r.actions, 0)
	edge_swipe(&state, s, -.1)
	count, target := space_focus_actions(&r)
	testing.expect_value(t, count, 0)
	testing.expect_value(t, m.focused, u32(2))
	testing.expect(t, !s.view.scroll.dragging)
	edge_swipe(&state, s, -.1)
	count, target = space_focus_actions(&r)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, target, u64(200))
}

@(test)
three_finger_scroll_edge_stays_on_its_display_and_latches_failed_switches :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	m := &state.manager; s := m.spaces[0]
	mac.add_space(m, 200, 20, 2, s.view.frame)
	resize(&r.actions, 0)
	edge_swipe(&state, s, -.1)
	count, _ := space_focus_actions(&r)
	testing.expect_value(t, count, 0)
	mac.add_space(m, 300, s.display, 3, s.view.frame)
	r.fail = true; r.calls = 0
	edge_swipe(&state, s, -.1)
	testing.expect_value(t, r.calls, 1)
	testing.expect(t, state.stack_touch.horizontal_switched)
	testing.expect(t, !s.view.scroll.dragging && !state.stack_touch.horizontal_active)
}

@(test)
three_finger_swipe_leaves_a_native_fullscreen_space :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	m := &state.manager; desktop := m.spaces[0]
	niri_open(m, 2)
	full := mac.add_space(m, 200, desktop.display, desktop.index + 1, desktop.view.frame)
	full.view.layout = desktop.view.layout
	full.fullscreen = true
	video := mac.add_window(m, {
		id = 50, role = "AXWindow", subrole = "AXStandardWindow",
		space = full.id, display = desktop.display, fullscreen = true, frame = m.displays[0].frame,
	})
	desktop.visible, full.visible = false, true
	m.displays[0].active_space, m.active_space = full.id, full.id
	mac.focus_window(m, video.id)
	for delta in ([2]f64{-.1, .1}) {
		resize(&r.actions, 0)
		edge_swipe(&state, full, delta)
		count, target := space_focus_actions(&r)
		testing.expect_value(t, count, 1)
		testing.expect_value(t, target, desktop.id)
		testing.expect(t, !full.view.scroll.dragging && !state.stack_touch.horizontal_active)
	}
}

@(test)
three_finger_swipe_over_a_borderless_video_switches_spaces :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; niri_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	m := &state.manager; s := m.spaces[0]
	mac.add_space(m, 200, s.display, s.index + 1, s.view.frame)
	niri_open(m, 2)
	video := mac.add_window(m, {
		id = 50, role = "AXWindow", floating = true,
		space = s.id, display = s.display, frame = m.displays[0].frame,
	})
	mac.focus_window(m, video.id)
	resize(&r.actions, 0)
	edge_swipe(&state, s, -.1)
	count, target := space_focus_actions(&r)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, target, u64(200))
	testing.expect(t, !s.view.scroll.dragging && !state.stack_touch.horizontal_active)
}
