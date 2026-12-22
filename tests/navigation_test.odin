package tests

import mac "../src"
import "core:testing"
import "core:time"

@(test)
gate_transport_loss_leaves_serving_and_schedules_recovery :: proc(t: ^testing.T) {
	g: Fake_Gate
	fake_push(&g, 0)
	g.fail_at = 2
	a := fake_adapter(&g)
	m: mac.Manager
	mac.manager_init(&m)
	defer mac.manager_destroy(&m)
	r: mac.Ws_Attach_Runtime
	mac.ws_attach_runtime_start(&r, &a, &m)
	defer mac.ws_attach_runtime_stop(&r)
	r.state = .Serving
	m.layout_batch = mac.ws_layout_batch
	_, handled := mac.ws_watch(&a, 42)
	testing.expect(t, !handled)
	now := time.now()
	mac.ws_attach_tick(&r, now)
	testing.expect_value(t, r.state, mac.Ws_Attach_State.Waiting)
	testing.expect(t, m.layout_batch == nil && time.diff(now, r.next_attempt) > 0)
	testing.expect_value(t, mac.ws_attach_control(&r, "").text, "waiting")
	next: Fake_Gate
	fake_push(&next, 0)
	a = fake_adapter(&next)
	r.attempts = mac.WS_ATTACH_ATTEMPTS - 1
	mac.ws_attach_tick(&r, r.next_attempt)
	testing.expect_value(t, r.state, mac.Ws_Attach_State.Serving)
	testing.expect(t, m.layout_batch == mac.ws_layout_batch && r.attempts == 0)
	testing.expect(t, r.retry_delay == 0 && r.cause.count == 0)
	testing.expect_value(t, next.calls, 1)
}

@(test)
tab_switch_orders_before_focus_and_skips_repeated_clicks :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	resize(&r.actions, 0)
	testing.expect(t, !mac.execute(&m, {"window", "--focus", "stack.next"}).failed)
	if testing.expect(t, len(r.actions) >= 2) {
		testing.expect_value(t, r.actions[0].kind, mac.Action_Kind.Order)
		testing.expect_value(t, r.actions[1].kind, mac.Action_Kind.Focus)
	}
	resize(&r.actions, 0)
	testing.expect(t, !mac.execute(&m, {"window", "2", "--focus"}).failed)
	testing.expect_value(t, len(r.actions), 0)
}

@(test)
pending_window_cannot_take_away_tab_navigation :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	mac.config(&m, {"tab_indicator_position", "top"})
	w := mac.discover_window(&m, {
		id = 90, pid = 300, role = "AXWindow", subrole = "AXStandardWindow",
		space = 100, display = 10, frame = m.windows[1].frame,
	})
	mac.focus_window(&m, w.id)
	testing.expect(t, mac.touch_focus_tabbed(&m, m.spaces[0]))
	testing.expect(t, !mac.execute(&m, {"window", "--focus", "east"}).failed)
	testing.expect_value(t, m.focused, u32(2))
	testing.expect(t, w.opening.focus_superseded)
	testing.expect(t, !mac.execute(&m, {"window", "--focus", "west"}).failed)
	testing.expect_value(t, m.focused, u32(1))
	testing.expect_value(t, w.opening.phase, mac.Opening_Phase.Pending)
}

@(test)
floating_focus_keeps_tabs_clickable_and_navigable :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	mac.config(&m, {"tab_indicator_position", "top"})
	video := mac.add_window(
		&m,
		{
			id = 8,
			app = "VLC",
			role = "AXWindow",
			floating = true,
			space = 100,
			display = 10,
			frame = {500, 300, 450, 250},
		},
	)
	mac.focus_window(&m, video.id)
	mac.flush(&m, m.spaces[0])
	_, count := mac.tab_indicators(&m, video.frame)
	testing.expect_value(t, count, 3)
	testing.expect(t, mac.touch_focus_tabbed(&m, m.spaces[0]))
	m.spaces[0].view.scroll.focused = 0
	_, count = mac.tab_indicators(&m, video.frame)
	testing.expect_value(t, count, 3)
	m.spaces[0].view.scroll.focused = 1
	testing.expect(t, !mac.execute(&m, {"window", "--focus", "east"}).failed)
	testing.expect_value(t, m.focused, 2)
}

@(test)
horizontal_swipe_with_left_tabs_and_floating_focus :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	m := &state.manager; tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	mac.config(m, {"tab_indicator_position", "left"})
	video := mac.add_window(
		m,
		{id = 8, role = "AXWindow", floating = true, space = 100, display = 10},
	)
	mac.focus_window(m, video.id)
	for target in ([3]u32{2, 3, 4}) {
		state.stack_touch = {
			horizontal_space  = 100,
			horizontal_layout = .Scroll,
			horizontal_tabs   = mac.touch_focus_tabbed(m, m.spaces[0]),
		}
		mac.stack_touch_horizontal(&state, -.1, 0, false)
		mac.stack_touch_horizontal(&state, -.1, 0, true)
		testing.expect_value(t, m.focused, target)
	}
	mac.focus_window(m, video.id)
	video.frame = m.displays[0].frame
	state.stack_touch = {
		horizontal_space  = 100,
		horizontal_layout = .Scroll,
	}
	mac.stack_touch_horizontal(&state, -.1, 0, false)
	testing.expect(t, !state.stack_touch.horizontal_active && !m.spaces[0].view.scroll.dragging)
}

@(test)
borderless_fullscreen_video_suppresses_decorations :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	video := mac.add_window(
		&m,
		{
			id = 8,
			app = "VLC",
			role = "AXWindow",
			floating = true,
			space = 100,
			display = 10,
			frame = m.displays[0].frame,
		},
	)
	mac.focus_window(&m, video.id)
	_, ring := mac.focus_ring_plans(&m, video.frame)
	testing.expect(t, !ring)
	_, count := mac.tab_indicators(&m, video.frame)
	testing.expect_value(t, count, 0)
	video.frame.h -= 40
	_, ring = mac.focus_ring_plans(&m, video.frame)
	testing.expect(t, ring)
	m.spaces[0].fullscreen = true
	_, ring = mac.focus_ring_plans(&m, video.frame)
	testing.expect(t, !ring)
}

@(test)
gate_loss_while_child_exits_preserves_retry_and_honors_off :: proc(t: ^testing.T) {
	a := mac.Ws_Adapter {
		state  = .Lost,
		status = mac.WS_STATUS_NOT_OWNER,
	}
	m: mac.Manager
	mac.manager_init(&m)
	defer mac.manager_destroy(&m)
	r: mac.Ws_Attach_Runtime
	mac.ws_attach_runtime_start(&r, &a, &m)
	now := time.now()
	r.state, r.child, r.child_start = .Serving, 7, now
	mac.ws_attach_tick(&r, now)
	testing.expect(t, mac.ws_attach_child_finished(&r, 7, 0, now))
	testing.expect_value(t, r.state, mac.Ws_Attach_State.Waiting)
	testing.expect_value(t, r.retry_delay, mac.WS_ATTACH_RETRY_FIRST)
	mac.ws_attach_control(&r, "off")
	mac.ws_attach_tick(&r, r.next_attempt)
	testing.expect_value(t, r.state, mac.Ws_Attach_State.Off)
	testing.expect_value(t, r.child, 0)
	mac.ws_attach_runtime_stop(&r)
}

@(test)
switching_tabs_reuses_indicator_windows :: proc(t: ^testing.T) {
	state: mac.State
	r: Recorder
	counters: Animation_Recorder
	m := &state.manager
	tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	state.event_user = &counters
	state.feedback_backend = {
		create = feedback_create,
		destroy = feedback_destroy,
		update = feedback_update,
		repaint = proc(
			state: ^mac.State,
			surface: mac.Owned_Surface,
			plan: mac.Feedback_Plan,
		) -> string {
			return feedback_update(state, surface, plan.frame)
		},
	}
	defer mac.feedback_stop(&state)
	mac.tab_indicator_tick(&state, m.windows[1].frame, 1)
	for i in 0 ..< 100 {
		next := i % 2 == 0 ? "2" : "1"
		testing.expect(t, !mac.execute(m, {"window", next, "--focus"}).failed)
		mac.tab_indicator_tick(&state, m.windows[m.focused].frame, m.focused)
	}
	testing.expect_value(t, counters.created, 3)
	testing.expect_value(t, counters.destroyed, 0)
	testing.expect_value(t, counters.updates, 200)
}

@(test)
tab_focus_refusal_restores_history_even_from_floating_app :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	mac.add_window(&m, {id = 8, role = "AXWindow", floating = true, space = 100, display = 10})
	mac.focus_window(&m, 8)
	r.fail_at = r.calls + 2
	testing.expect(t, mac.execute(&m, {"window", "3", "--focus"}).failed)
	testing.expect_value(t, m.focused, 8)
	testing.expect_value(t, m.last_focused, 1)
	testing.expect_value(t, mac.select_window(&m, "stack.recent", 1).id, 2)
	testing.expect_value(t, r.actions[len(r.actions) - 1].window, 1)
	r.fail_at = r.calls + 1
	testing.expect(t, !mac.execute(&m, {"window", "2", "--focus"}).failed)
	testing.expect_value(t, m.focused, 2)
}

@(test)
floating_video_controls_take_precedence_over_overlapping_tabs :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; counters: Animation_Recorder
	m := &state.manager; tab_fixture(m, &r)
	defer mac.manager_destroy(m); defer delete(r.actions)
	state.event_user = &counters
	state.feedback_backend = {
		create  = feedback_create,
		destroy = feedback_destroy,
		update  = feedback_update,
	}
	defer mac.feedback_stop(&state)
	mac.config(m, {"tab_indicator_position", "top"})
	video := mac.add_window(
		m,
		{
			id = 8,
			role = "AXWindow",
			floating = true,
			space = 100,
			display = 10,
			frame = {50, 0, 550, 300},
		},
	)
	mac.focus_window(m, video.id)
	mac.focus_ring_tick(&state)
	if !testing.expect_value(t, state.tab_indicator.count, 3) {
		return
	}
	tab := state.tab_indicator.tabs[1]
	point := mac.Mouse_Point{tab.frame.x + 2, tab.frame.y + 2}
	testing.expect_value(t, state.tab_indicator.bars[1].plan.window, 1)
	state.mouse.hit_test = proc(_: ^mac.State, _: mac.Mouse_Point) -> u32 {return 8}
	testing.expect_value(t, mac.tab_indicator_hit(&state, point).window, 0)
	state.mouse.hit_test = proc(_: ^mac.State, _: mac.Mouse_Point) -> u32 {return 0}
	testing.expect_value(t, mac.tab_indicator_hit(&state, point, video.id).window, 0)
	point.y += tab.frame.h
	testing.expect_value(t, mac.tab_indicator_hit(&state, point).window, 2)
	testing.expect(t, mac.execute(m, {"window", "--close", "east"}).failed)
	state.mouse.tab_pending, state.mouse.tab_pending_generation = tab.window, tab.generation
	mac.mouse_tick(&state, false)
	testing.expect_value(t, m.focused, 2)
	testing.expect_value(t, state.mouse.last_focused, 2)
	mac.focus_window(m, video.id)
	video.frame = m.displays[0].frame
	mac.focus_ring_tick(&state)
	testing.expect_value(t, state.tab_indicator.count, 0)
	testing.expect_value(t, state.focus_ring.owner, 0)
	testing.expect(t, !mac.touch_focus_tabbed(m, m.spaces[0]))
}

@(test)
tracked_tab_activity_does_not_schedule_desktop_sweeps :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder; tab_fixture(&state.manager, &r)
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer mac.callback_scratch_destroy(&state.callback_scratch)
	state.windows = make(map[u32]mac.Ref)
	defer delete(state.windows)
	element := mac.cf_string("tracked tab")
	defer mac.CFRelease(element)
	state.windows[2] = element
	for name in ([]string {
			"AXFocusedWindowChanged",
			"AXApplicationActivated",
			"AXTitleChanged",
			"AXMoved",
			"AXResized",
		}) {
		notification := mac.cf_string(name)
		mac.observer_callback(nil, element, notification, &state)
		mac.CFRelease(notification)
		testing.expectf(t, !state.dirty, "%s triggered a full scan", name)
		state.dirty = false
	}
	testing.expect(t, state.focus_dirty)
	unknown := mac.cf_string("other")
	defer mac.CFRelease(unknown)
	notice := mac.cf_string("AXMoved")
	defer mac.CFRelease(notice)
	mac.observer_callback(nil, unknown, notice, &state)
	testing.expect(t, state.dirty)
}

@(test)
tab_bar_is_presented_before_the_window_is_raised :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	resize(&r.actions, 0)
	Presented :: struct {
		manager: ^mac.Manager,
		focused: u32,
		actions: int,
		calls:   int,
	}
	@(static) seen: Presented
	seen = {manager = &m, actions = -1}
	m.tabs_presented = proc(user: rawptr) {
		seen.focused, seen.actions = seen.manager.focused, len((^Recorder)(user).actions)
		seen.calls += 1
	}
	testing.expect(t, !mac.execute(&m, {"window", "--focus", "stack.next"}).failed)
	testing.expect_value(t, seen.calls, 1)
	testing.expect_value(t, seen.focused, u32(2))
	testing.expect_value(t, seen.actions, 0)
}
