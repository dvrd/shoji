package dock

import "core:time"

FADE_TICK_INTERVAL :: 8 * time.Millisecond
WATCH_TICK_INTERVAL :: 250 * time.Millisecond

Tick_Schedule :: struct {
	armed: bool,
	due:   time.Tick,
}

tick_interval :: proc(fades, watched: int) -> time.Duration {
	if fades > 0 {return FADE_TICK_INTERVAL}
	if watched > 0 {return WATCH_TICK_INTERVAL}
	return 0
}

tick_schedule_restart :: proc(s: ^Tick_Schedule, now: time.Tick, interval: time.Duration) {
	s.armed = interval > 0
	s.due = time.tick_add(now, interval)
}

tick_schedule_shorten :: proc(s: ^Tick_Schedule, now: time.Tick, interval: time.Duration) {
	if interval <= 0 {
		s.armed = false
		return
	}
	if !s.armed || time.tick_diff(time.tick_add(now, interval), s.due) > 0 {
		tick_schedule_restart(s, now, interval)
	}
}

tick_schedule_due :: proc(s: Tick_Schedule, now: time.Tick) -> bool {
	return s.armed && time.tick_diff(now, s.due) <= 0
}

tick_schedule_timeout :: proc(s: Tick_Schedule, now: time.Tick) -> i32 {
	if !s.armed {return -1}
	remaining := clamp(time.tick_diff(now, s.due), 0, WATCH_TICK_INTERVAL)
	return i32((remaining + time.Millisecond - 1) / time.Millisecond)
}
