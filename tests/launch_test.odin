package tests

import mac "../src"
import "core:testing"
import "core:time"

@(test)
launched_application_is_retried_until_adopted_or_expired :: proc(t: ^testing.T) {
	state: mac.State; attempts: int
	state.event_user = &attempts
	defer delete(state.launches)
	adopt := proc(state: ^mac.State, pid: i32) -> bool {
		n := (^int)(state.event_user); n^ += 1
		return pid == 42 && n^ == 2
	}
	now := time.now()
	mac.launch_record(&state, 42); mac.launch_record(&state, 42)
	mac.launch_tick(&state, now, adopt)
	mac.launch_tick(&state, now, adopt)
	testing.expect_value(t, attempts, 1)
	testing.expect_value(t, len(state.launches), 1)
	mac.launch_tick(&state, time.time_add(now, mac.LAUNCH_RETRY), adopt)
	testing.expect_value(t, attempts, 2)
	testing.expect_value(t, len(state.launches), 0)
	mac.launch_record(&state, 43)
	mac.launch_tick(&state, now, adopt)
	testing.expect_value(t, len(state.launches), 1)
	mac.launch_tick(&state, time.time_add(now, mac.LAUNCH_LIMIT), adopt)
	testing.expect_value(t, len(state.launches), 0)
}
