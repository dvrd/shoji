package tests

import dock "../src/dock"
import "core:testing"
import "core:time"

@(test)
payload_tick_interval_follows_pending_work :: proc(t: ^testing.T) {
	testing.expect_value(t, dock.tick_interval(0, 0), time.Duration(0))
	testing.expect_value(t, dock.tick_interval(0, 3), dock.WATCH_TICK_INTERVAL)
	testing.expect_value(t, dock.tick_interval(1, 0), dock.FADE_TICK_INTERVAL)
	testing.expect_value(t, dock.tick_interval(1, 3), dock.FADE_TICK_INTERVAL)
}

@(test)
payload_without_pending_work_waits_for_a_request :: proc(t: ^testing.T) {
	now := time.tick_now()
	s := dock.Tick_Schedule{armed = true, due = now}
	testing.expect(t, dock.tick_schedule_due(s, now))
	testing.expect_value(t, dock.tick_schedule_timeout(s, now), i32(0))
	dock.tick_schedule_restart(&s, now, 0)
	later := time.tick_add(now, time.Hour)
	testing.expect(t, !dock.tick_schedule_due(s, later))
	testing.expect_value(t, dock.tick_schedule_timeout(s, later), i32(-1))
}

@(test)
payload_fade_request_shortens_the_pending_wait :: proc(t: ^testing.T) {
	now := time.tick_now()
	s: dock.Tick_Schedule
	dock.tick_schedule_shorten(&s, now, dock.WATCH_TICK_INTERVAL)
	testing.expect_value(t, dock.tick_schedule_timeout(s, now), i32(250))
	dock.tick_schedule_shorten(&s, now, dock.FADE_TICK_INTERVAL)
	testing.expect_value(t, dock.tick_schedule_timeout(s, now), i32(8))
	dock.tick_schedule_shorten(&s, now, 0)
	testing.expect_value(t, dock.tick_schedule_timeout(s, now), i32(-1))
}

@(test)
payload_steady_requests_do_not_postpone_a_tick :: proc(t: ^testing.T) {
	start := time.tick_now()
	s: dock.Tick_Schedule
	dock.tick_schedule_restart(&s, start, dock.WATCH_TICK_INTERVAL)
	now := start
	for _ in 0 ..< 249 {
		now = time.tick_add(now, time.Millisecond)
		dock.tick_schedule_shorten(&s, now, dock.WATCH_TICK_INTERVAL)
		testing.expect(t, !dock.tick_schedule_due(s, now))
	}
	testing.expect(t, dock.tick_schedule_due(s, time.tick_add(now, time.Millisecond)))
}

@(test)
payload_wait_rounds_up_to_reach_the_deadline :: proc(t: ^testing.T) {
	now := time.tick_now()
	s: dock.Tick_Schedule
	dock.tick_schedule_restart(&s, now, dock.FADE_TICK_INTERVAL)
	almost := time.tick_add(now, dock.FADE_TICK_INTERVAL - time.Microsecond)
	testing.expect_value(t, dock.tick_schedule_timeout(s, almost), i32(1))
	testing.expect_value(t, dock.tick_schedule_timeout(s, time.tick_add(now, time.Second)), i32(0))
}
