package shoji

// I6: the daemon supervises the display compositor as a child process, so the
// compositor starts and stops with the service and its health shows in
// `shoji service status`. The relay (`shoji display`) runs in its own process,
// which keeps its interception of the WindowServer service name isolated from
// the daemon's own connection. It is opt-in — the daemon starts it only when
// SHOJI_COMPOSITOR is set in the environment — because the relay is still
// experimental and must not change the default daemon.

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import posix "core:sys/posix"
import health "health"

// After a crash the relay is respawned, but not faster than this, so a relay
// that fails immediately does not spin.
COMPOSITOR_RESTART_BACKOFF :: 2 * time.Second
// A freshly spawned relay is only reported "serving" once it has survived this
// long, so a crash-on-launch is seen as a failure, not a healthy start.
COMPOSITOR_READY_GRACE :: 1 * time.Second
// Consecutive crashes before "serving" before the state is reported failed.
// Respawns continue with backoff; only the reported state escalates.
COMPOSITOR_FAILURE_ESCALATION :: 3

Compositor_State :: enum u8 {
	Off, // not enabled
	Starting, // spawned, not yet past the readiness grace
	Serving, // running and past the grace
	Restarting, // crashed, waiting out the backoff before respawning
	Failed, // crashed repeatedly without staying up
}

Compositor_Run :: struct {
	enabled:     bool,
	binary:      string, // the daemon executable, re-run with the `display` verb
	pid:         i32,
	output_fd:   i32,
	output_open: bool,
	state:       Compositor_State,
	failures:    u32, // consecutive crashes before reaching Serving
	tail:        health.Output_Tail, // the relay's recent stderr, for the cause
	cause:       health.Bounded_Text(health.HEALTH_TEXT_BYTES),
	started_at:  time.Time, // when the current child was spawned
	restart_at:  time.Time, // earliest next spawn after a crash
	// I-motion: the last scroll camera written to the relay's control file, so a
	// tick only rewrites it when the visible space's scroll moves.
	camera:      f64,
	camera_set:  bool,
	// Strip mode (SHOJI_DISPLAY_STRIP): the relay lays its own column strip, so
	// the daemon drives the camera by focused-column index ("col N") instead of
	// the scroll offset, whose coordinate system the relay's strip does not share.
	strip:       bool,
	col:         int,
	col_set:     bool,
}

// The opt-in gate: the compositor runs only when SHOJI_COMPOSITOR holds a
// non-empty, non-"0" value. Pure, so it is unit tested without the environment.
compositor_gate_enabled :: proc "contextless" (value: string) -> bool {
	return value != "" && value != "0"
}

// Reads the opt-in gate and records the executable to re-run.
compositor_configure :: proc(run: ^Compositor_Run, binary: string) {
	run.enabled = compositor_gate_enabled(os.get_env("SHOJI_COMPOSITOR", context.temp_allocator))
	// Matches the relay's own non-empty gate on SHOJI_DISPLAY_STRIP (host.odin).
	run.strip = os.get_env("SHOJI_DISPLAY_STRIP", context.temp_allocator) != ""
	run.binary = strings.clone(binary)
	run.state = .Off
}

// I-motion: the visible scrolling space's live camera offset — the animated
// position while momentum runs, else the settled offset — so the relay strip
// tracks what the daemon's own scroll is doing. ok is false when no visible
// space is in scroll layout. Pure, so it is unit tested.
compositor_visible_offset :: proc(m: ^Manager) -> (offset: f64, ok: bool) {
	for s in m.spaces {
		if !s.visible || s.view.layout != .Scroll {continue}
		if m.scroll_animate && s.view.scroll.motion.active {
			return s.view.scroll.motion.position, true
		}
		return s.view.scroll.offset, true
	}
	return 0, false
}

// The control-file line the relay parses as a raw "x y" camera target (y is
// unused; the strip pans horizontally). Pure, so it is unit tested.
compositor_camera_text :: proc(offset: f64) -> string {
	return fmt.tprintf("%f 0", offset)
}

// Each daemon frame: when the compositor is running, mirror the visible space's
// scroll camera into the relay's control file, but only when it moved, so the
// relay pans its hosted strip in step with the daemon's own scroll.
compositor_camera_tick :: proc(run: ^Compositor_Run, m: ^Manager) {
	if !run.enabled {return}
	if run.strip {
		// The relay owns the strip's geometry; centre the focused column in its
		// coordinates by index, which stays correct across the whole strip where
		// sharing the daemon's scroll offset would scroll the copies off-screen.
		col, ok := compositor_focus_column(m)
		if !ok {return}
		if run.col_set && run.col == col {return}
		run.col, run.col_set = col, true
		compositor_camera_write_column(col)
		return
	}
	offset, ok := compositor_visible_offset(m)
	if !ok {return}
	if run.camera_set && run.camera == offset {return}
	run.camera, run.camera_set = offset, true
	compositor_camera_write(offset)
}

// Write the camera line atomically (temp + rename) so the relay, which polls the
// file each of its own ticks, never reads a half-written line.
compositor_camera_write :: proc(offset: f64) {
	uid := os.get_uid()
	path := fmt.tprintf("/tmp/shoji-display-camera_%d", uid)
	tmp := fmt.tprintf("/tmp/shoji-display-camera_%d.tmp", uid)
	if os.write_entire_file(tmp, transmute([]u8)compositor_camera_text(offset)) != nil {return}
	os.rename(tmp, path)
}

// Strip mode: write a "col N" focus line atomically, so the relay glides to
// centre that strip column in its own coordinates. See compositor_camera_write.
compositor_camera_write_column :: proc(col: int) {
	uid := os.get_uid()
	path := fmt.tprintf("/tmp/shoji-display-camera_%d", uid)
	tmp := fmt.tprintf("/tmp/shoji-display-camera_%d.tmp", uid)
	if os.write_entire_file(tmp, transmute([]u8)fmt.tprintf("col %d", col)) != nil {return}
	os.rename(tmp, path)
}

// Spawns `binary display` with its stderr on a nonblocking pipe. The relay
// inherits the environment, so SHOJI_DISPLAY_* options pass through.
compositor_spawn :: proc(run: ^Compositor_Run, now: time.Time) {
	assert(run.pid == 0 && !run.output_open)
	argv := [3]cstring {
		strings.clone_to_cstring(run.binary, context.temp_allocator),
		"display",
		nil,
	}
	pid, output_fd, err := spawn_with_stderr_pipe(argv[:])
	if err != "" {
		run.failures += 1
		run.state = run.failures >= COMPOSITOR_FAILURE_ESCALATION ? .Failed : .Restarting
		run.restart_at = time.time_add(now, COMPOSITOR_RESTART_BACKOFF)
		health.bounded_set(&run.cause, err)
		return
	}
	run.pid = pid
	run.output_fd = output_fd
	run.output_open = output_fd >= 0
	run.started_at = now
	run.state = .Starting
	run.tail = {}
}

// Moves whatever the relay has written into the tail, for the reported cause.
compositor_run_drain :: proc(run: ^Compositor_Run) {
	if !run.output_open {
		return
	}
	for _ in 0 ..< 64 {
		if !health.output_tail_drain(&run.tail, run.output_fd) {
			posix.close(posix.FD(run.output_fd))
			run.output_open = false
			break
		}
		// output_tail_drain reads what is available now and returns; one pass
		// per tick is enough, the loop bound only guards a misbehaving pipe.
		break
	}
}

// Advances the lifecycle: promote a survivor to Serving, and respawn a crashed
// relay once its backoff elapses. Call every tick after draining.
compositor_supervise :: proc(run: ^Compositor_Run, now: time.Time) {
	if !run.enabled {
		return
	}
	switch run.state {
	case .Off:
		compositor_spawn(run, now)
	case .Starting:
		if run.pid != 0 && time.diff(run.started_at, now) >= COMPOSITOR_READY_GRACE {
			run.state = .Serving
			run.failures = 0
			health.bounded_set(&run.cause, "")
		}
	case .Serving:
	// Steady state; a crash is handled in compositor_finished.
	case .Restarting, .Failed:
		if run.pid == 0 && time.diff(run.restart_at, now) >= 0 {
			compositor_spawn(run, now)
		}
	}
}

// Routes a reaped child. Returns false when the pid is not the relay. On the
// relay's exit the cause is taken from its output and its exit status, the
// failure count grows, and a respawn is scheduled after the backoff.
compositor_finished :: proc(
	run: ^Compositor_Run,
	child, status: i32,
	now: time.Time,
) -> bool {
	if child == 0 || child != run.pid {
		return false
	}
	compositor_run_drain(run)
	if run.output_open {
		posix.close(posix.FD(run.output_fd))
		run.output_open = false
	}
	run.pid = 0
	exit := health.child_exit_from_status(status)
	line := health.output_tail_last_line(&run.tail)
	cause := line == "" \
		? fmt.tprintf("compositor %s", health.child_exit_text(exit)) \
		: fmt.tprintf("%s (%s)", line, health.child_exit_text(exit))
	health.bounded_set(&run.cause, cause)
	run.failures += 1
	run.state = run.failures >= COMPOSITOR_FAILURE_ESCALATION ? .Failed : .Restarting
	run.restart_at = time.time_add(now, COMPOSITOR_RESTART_BACKOFF)
	return true
}

// Terminates the relay when the daemon stops, so the compositor never outlives
// the service. SIGTERM lets the relay tear down its hosted surface; the daemon
// reaps it in its normal wait loop as it shuts down.
compositor_stop :: proc(run: ^Compositor_Run) {
	run.enabled = false
	if run.pid != 0 {
		posix.kill(posix.pid_t(run.pid), .SIGTERM)
	}
	if run.output_open {
		posix.close(posix.FD(run.output_fd))
		run.output_open = false
	}
}

compositor_state_name :: proc(state: Compositor_State) -> string {
	switch state {
	case .Off:
		return "off"
	case .Starting:
		return "starting"
	case .Serving:
		return "serving"
	case .Restarting:
		return "restarting"
	case .Failed:
		return "failed"
	}
	return "unknown"
}
