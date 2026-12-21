package shoji

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import posix "core:sys/posix"
import health "health"

COMPOSITOR_RESTART_BACKOFF :: 2 * time.Second
COMPOSITOR_READY_GRACE :: 1 * time.Second
COMPOSITOR_FAILURE_ESCALATION :: 3

Compositor_State :: enum u8 {
	Off,
	Starting,
	Serving,
	Restarting,
	Failed,
}

Compositor_Run :: struct {
	enabled:     bool,
	binary:      string,
	pid:         i32,
	output_fd:   i32,
	output_open: bool,
	state:       Compositor_State,
	failures:    u32,
	tail:        health.Output_Tail,
	cause:       health.Bounded_Text(health.HEALTH_TEXT_BYTES),
	started_at:  time.Time,
	restart_at:  time.Time,
	camera:      f64,
	camera_set:  bool,
	strip:       bool,
	col:         int,
	col_set:     bool,
}

compositor_gate_enabled :: proc "contextless" (value: string) -> bool {
	return value != "" && value != "0"
}

compositor_configure :: proc(run: ^Compositor_Run, binary: string) {
	run.enabled = compositor_gate_enabled(os.get_env("SHOJI_COMPOSITOR", context.temp_allocator))
	run.strip = os.get_env("SHOJI_DISPLAY_STRIP", context.temp_allocator) != ""
	run.binary = strings.clone(binary)
	run.state = .Off
}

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

compositor_camera_text :: proc(offset: f64) -> string {
	return fmt.tprintf("%f 0", offset)
}

compositor_camera_tick :: proc(run: ^Compositor_Run, m: ^Manager) {
	if !run.enabled {return}
	if run.strip {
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

compositor_camera_write :: proc(offset: f64) {
	uid := os.get_uid()
	path := fmt.tprintf("/tmp/shoji-display-camera_%d", uid)
	tmp := fmt.tprintf("/tmp/shoji-display-camera_%d.tmp", uid)
	if os.write_entire_file(tmp, transmute([]u8)compositor_camera_text(offset)) != nil {return}
	os.rename(tmp, path)
}

compositor_camera_write_column :: proc(col: int) {
	uid := os.get_uid()
	path := fmt.tprintf("/tmp/shoji-display-camera_%d", uid)
	tmp := fmt.tprintf("/tmp/shoji-display-camera_%d.tmp", uid)
	if os.write_entire_file(tmp, transmute([]u8)fmt.tprintf("col %d", col)) != nil {return}
	os.rename(tmp, path)
}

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
		break
	}
}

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
	case .Restarting, .Failed:
		if run.pid == 0 && time.diff(run.restart_at, now) >= 0 {
			compositor_spawn(run, now)
		}
	}
}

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
