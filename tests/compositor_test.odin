package tests

// I6: the daemon's supervision of the display compositor. The state machine is
// pure — these tests drive it without spawning the relay by setting the run's
// fields directly and never calling supervise in a state that would spawn.

import mac "../src"
import "core:testing"
import "core:time"

@(test)
compositor_gate_is_opt_in :: proc(t: ^testing.T) {
	testing.expect(t, mac.compositor_gate_enabled("1"))
	testing.expect(t, mac.compositor_gate_enabled("yes"))
	testing.expect(t, !mac.compositor_gate_enabled(""))
	testing.expect(t, !mac.compositor_gate_enabled("0"))
}

@(test)
compositor_state_names_are_stable :: proc(t: ^testing.T) {
	testing.expect_value(t, mac.compositor_state_name(.Off), "off")
	testing.expect_value(t, mac.compositor_state_name(.Starting), "starting")
	testing.expect_value(t, mac.compositor_state_name(.Serving), "serving")
	testing.expect_value(t, mac.compositor_state_name(.Restarting), "restarting")
	testing.expect_value(t, mac.compositor_state_name(.Failed), "failed")
}

// A survivor past the readiness grace is promoted to Serving and its failure
// count is cleared; before the grace it stays Starting.
@(test)
compositor_promotes_survivor_to_serving :: proc(t: ^testing.T) {
	now := time.now()
	run := mac.Compositor_Run {
		enabled    = true,
		pid        = 4242,
		state      = .Starting,
		failures   = 2,
		started_at = now,
	}
	mac.compositor_supervise(&run, time.time_add(now, mac.COMPOSITOR_READY_GRACE / 2))
	testing.expect_value(t, run.state, mac.Compositor_State.Starting)
	mac.compositor_supervise(&run, time.time_add(now, mac.COMPOSITOR_READY_GRACE))
	testing.expect_value(t, run.state, mac.Compositor_State.Serving)
	testing.expect_value(t, run.failures, u32(0))
}

// A crash of the supervised child moves it to Restarting, counts the failure,
// and schedules a respawn after the backoff. A non-matching pid is ignored.
@(test)
compositor_crash_schedules_restart :: proc(t: ^testing.T) {
	now := time.now()
	run := mac.Compositor_Run{enabled = true, pid = 777, state = .Serving}
	testing.expect(t, !mac.compositor_finished(&run, 778, 0, now)) // other child
	testing.expect_value(t, run.state, mac.Compositor_State.Serving)

	testing.expect(t, mac.compositor_finished(&run, 777, 256, now)) // exit status 1
	testing.expect_value(t, run.state, mac.Compositor_State.Restarting)
	testing.expect_value(t, run.failures, u32(1))
	testing.expect_value(t, run.pid, i32(0))
	// Still inside the backoff: supervise must not respawn.
	mac.compositor_supervise(&run, now)
	testing.expect_value(t, run.state, mac.Compositor_State.Restarting)
	testing.expect_value(t, run.pid, i32(0))
}

// Repeated crashes before the relay ever stays up escalate the reported state
// to Failed once the threshold is reached.
@(test)
compositor_repeated_crashes_escalate_to_failed :: proc(t: ^testing.T) {
	now := time.now()
	run := mac.Compositor_Run{enabled = true, state = .Off}
	for i in 0 ..< mac.COMPOSITOR_FAILURE_ESCALATION {
		run.pid = 900 + i32(i)
		run.state = .Starting
		mac.compositor_finished(&run, run.pid, 256, now)
	}
	testing.expect_value(t, run.state, mac.Compositor_State.Failed)
	testing.expect(t, run.failures >= u32(mac.COMPOSITOR_FAILURE_ESCALATION))
}

// A disabled compositor is inert: supervise never spawns or changes state.
@(test)
compositor_disabled_stays_off :: proc(t: ^testing.T) {
	run := mac.Compositor_Run{enabled = false, state = .Off}
	mac.compositor_supervise(&run, time.now())
	testing.expect_value(t, run.state, mac.Compositor_State.Off)
	testing.expect_value(t, run.pid, i32(0))
}
