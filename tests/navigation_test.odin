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
	// A fresh transport must start with the full retry budget. Only the
	// handshake is sent, never the interrupted watch.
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
