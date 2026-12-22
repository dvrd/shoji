package tests

import mac "../src"
import gate "../src/windowserver/gate"
import "core:strings"
import "core:testing"
import "core:time"
import health "../src/health"
import service "../src/service"
import attach "../src/windowserver/attach"
import "core:mem"
import "core:os"
import "core:sys/posix"
import support "../src/support"

@(private = "file")
status_bytes :: proc(status: gate.Tgate_Status) -> []u8 {
	data := make([]u8, size_of(gate.Tgate_Status), context.temp_allocator)
	copied := status
	copy(data, (cast([^]u8)&copied)[:size_of(gate.Tgate_Status)])
	return data
}

@(test)
tgate_status_decode_requires_current_status_for_live_windowserver :: proc(t: ^testing.T) {
	good := gate.Tgate_Status {
		magic            = gate.TGATE_MAGIC,
		version          = gate.TGATE_VERSION,
		mach_port        = 0x1303,
		windowserver_pid = 400,
	}
	data := status_bytes(good)
	status, ok := gate.tgate_status_decode(data, gate.UID, 400)
	testing.expect(t, ok)
	testing.expect_value(t, status.mach_port, 0x1303)
	_, ok = gate.tgate_status_decode(data, gate.UID, 401)
	testing.expect(t, !ok)
	_, ok = gate.tgate_status_decode(data, 501, 400)
	testing.expect(t, !ok)
	_, ok = gate.tgate_status_decode(data[:len(data) - 1], gate.UID, 400)
	testing.expect(t, !ok)
	old := good
	old.version = gate.TGATE_VERSION - 1
	_, ok = gate.tgate_status_decode(status_bytes(old), gate.UID, 400)
	testing.expect(t, !ok)
	foreign_magic := good
	foreign_magic.magic[0] = 'X'
	_, ok = gate.tgate_status_decode(status_bytes(foreign_magic), gate.UID, 400)
	testing.expect(t, !ok)
}

@(test)
ws_attach_payload_safe_requires_root_owned_unwritable_file_and_dir :: proc(t: ^testing.T) {
	file :: u32(0o100644)
	dir :: u32(0o040755)
	testing.expect(t, attach.ws_attach_payload_safe(0, file, 0, dir))
	testing.expect(t, !attach.ws_attach_payload_safe(501, file, 0, dir))
	testing.expect(t, !attach.ws_attach_payload_safe(0, file, 501, dir))
	testing.expect(t, !attach.ws_attach_payload_safe(0, 0o100664, 0, dir))
	testing.expect(t, !attach.ws_attach_payload_safe(0, 0o100646, 0, dir))
	testing.expect(t, !attach.ws_attach_payload_safe(0, file, 0, 0o040775))
	testing.expect(t, !attach.ws_attach_payload_safe(0, 0o120755, 0, dir))
	testing.expect(t, !attach.ws_attach_payload_safe(0, file, 0, 0o120755))
}

@(test)
ws_attach_clients_merge_keeps_recent_wellformed_entries :: proc(t: ^testing.T) {
	a := strings.repeat("a", 40, context.temp_allocator)
	b := strings.repeat("b", 40, context.temp_allocator)
	c := strings.repeat("c", 40, context.temp_allocator)
	self := strings.repeat("1", 40, context.temp_allocator)
	merged := attach.ws_attach_clients_merge("", self, 3)
	testing.expect_value(t, merged, strings.concatenate({self, "\n"}, context.temp_allocator))
	existing := strings.concatenate({a, ",", self, " bogus\n", b, "\n", c}, context.temp_allocator)
	merged = attach.ws_attach_clients_merge(existing, self, 3)
	expected := strings.concatenate({b, "\n", c, "\n", self, "\n"}, context.temp_allocator)
	testing.expect_value(t, merged, expected)
	testing.expect_value(t, attach.ws_attach_clients_merge(expected, self, 3), expected)
	upper := strings.repeat("A", 40, context.temp_allocator)
	merged = attach.ws_attach_clients_merge(upper, self, 3)
	testing.expect(t, !strings.contains(merged, upper))
}

@(test)
ws_attach_rejects_arguments :: proc(t: ^testing.T) {
	testing.expect_value(t, attach.ws_attach_cli({"--payload", "/tmp/x.dylib"}), 2)
}

@(test)
ws_attach_retries_transient_failures_and_stops_on_refusal :: proc(t: ^testing.T) {
	failed := health.Child_Exit{.Exited, 1}
	refused := health.Child_Exit{.Exited, attach.WS_ATTACH_EXIT_REFUSED}
	Outcome :: mac.Ws_Attach_Outcome
	testing.expect_value(t, mac.ws_attach_exit_outcome(failed, true, 1), Outcome.Connected)
	testing.expect_value(t, mac.ws_attach_exit_outcome(failed, false, 1), Outcome.Retry)
	testing.expect_value(t, mac.ws_attach_exit_outcome(refused, false, 1), Outcome.Give_Up)
	last := u32(mac.WS_ATTACH_ATTEMPTS)
	testing.expect_value(t, mac.ws_attach_exit_outcome(failed, false, last), Outcome.Give_Up)
	busy := health.Child_Exit{.Exited, attach.WS_ATTACH_EXIT_BUSY}
	testing.expect_value(t, mac.ws_attach_exit_outcome(busy, false, last), Outcome.Retry)
	busy_last := u32(mac.WS_ATTACH_BUSY_ATTEMPTS)
	testing.expect_value(t, mac.ws_attach_exit_outcome(busy, false, busy_last), Outcome.Give_Up)
}

@(test)
ws_attach_waits_longer_only_while_windowserver_is_busy :: proc(t: ^testing.T) {
	Busy_Runtime :: mac.Ws_Attach_Runtime
	now := time.now()
	for code in ([]int{attach.WS_ATTACH_EXIT_BUSY, 1, attach.WS_ATTACH_EXIT_REFUSED}) {
		adapter: mac.Ws_Adapter
		r := Busy_Runtime{ws = &adapter, state = .Attaching, child = 7, output_fd = -1}
		r.attempts = mac.WS_ATTACH_ATTEMPTS
		testing.expect(t, mac.ws_attach_child_finished(&r, 7, i32(code << 8), now))
		expected: mac.Ws_Attach_State = code == attach.WS_ATTACH_EXIT_BUSY ? .Waiting : .Failed
		testing.expect_value(t, r.state, expected)
	}
}

@(test)
ws_attach_restarts_a_resident_payload_only_after_a_busy_install :: proc(t: ^testing.T) {
	testing.expect(t, attach.ws_attach_restartable(gate.INSTALL_STATUS_BUSY, true))
	testing.expect(t, !attach.ws_attach_restartable(gate.INSTALL_STATUS_BUSY, false))
	for status in ([]u64{0, 1, 4, 6, 7, 8, 9, 10, 25}) {
		testing.expect(t, !attach.ws_attach_restartable(status, true))
	}
}

@(test)
windowserver_gate_setting_requires_the_daemon :: proc(t: ^testing.T) {
	m: mac.Manager
	mac.manager_init(&m)
	defer mac.manager_destroy(&m)
	response := mac.execute(&m, {"config", "windowserver_gate", "on"})
	testing.expect(t, response.failed)
}

@(test)
service_status_shows_gate_failure_cause :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	h := health.Health_JSON{gate = "failed", gate_cause = "payload not installed"}
	service.status_render_health(&b, {color = false, home = "/Users/u"}, h)
	text := strings.to_string(b)
	testing.expect(t, strings.contains(text, "● failed"))
	testing.expect(t, strings.contains(text, "payload not installed"))
}

@(test)
dock_payload_resolves_beside_the_executable :: proc(t: ^testing.T) {
	root, root_err := os.make_directory_temp("", "shoji-payload-*", context.temp_allocator)
	if !testing.expect(t, root_err == nil) {return}
	defer os.remove_all(root)
	binary := strings.concatenate({root, "/shoji"}, context.temp_allocator)
	payload := strings.concatenate({root, "/shoji-sa.dylib"}, context.temp_allocator)
	_, missing := mac.addition_payload_beside(binary)
	testing.expect(t, strings.contains(missing, "not found beside"))
	testing.expect(t, os.write_entire_file(payload, "payload") == nil)
	path, err := mac.addition_payload_beside(binary)
	testing.expect_value(t, err, "")
	testing.expect_value(t, path, payload)
}

@(test)
ws_images_scan_reads_this_process_without_a_payload :: proc(t: ^testing.T) {
	scan := attach.ws_images_scan(gate.gate_mach_task_self())
	testing.expect_value(t, scan, attach.Ws_Images_Scan.Clean)
	testing.expect(t, attach.ws_image_path_is_shoji_payload(attach.WS_PAYLOAD_PREFIX))
	testing.expect(t, !attach.ws_image_path_is_shoji_payload("/System/Library/Frameworks/"))
}

@(test)
barrier_parks_suspended_threads_that_are_off_core :: proc(t: ^testing.T) {
	testing.expect(t, gate.barrier_run_state_parked(gate.TH_STATE_STOPPED, 1))
	testing.expect(t, gate.barrier_run_state_parked(gate.TH_STATE_WAITING, 1))
	testing.expect(t, gate.barrier_run_state_parked(gate.TH_STATE_UNINTERRUPTIBLE, 1))
	testing.expect(t, gate.barrier_run_state_parked(gate.TH_STATE_HALTED, 1))
	testing.expect(t, !gate.barrier_run_state_parked(gate.TH_STATE_RUNNING, 1))
	testing.expect(t, !gate.barrier_run_state_parked(gate.TH_STATE_WAITING, 0))
}

@(test)
privileged_commands_accept_only_root_only_paths :: proc(t: ^testing.T) {
	arena: mem.Dynamic_Arena; mem.dynamic_arena_init(&arena)
	defer mem.dynamic_arena_destroy(&arena)
	context.allocator = mem.dynamic_arena_allocator(&arena)
	context.temp_allocator = context.allocator
	testing.expect(t, support.root_only(0, 0o100755))
	testing.expect(t, support.root_only(0, 0o040755))
	testing.expect(t, !support.root_only(501, 0o100755))
	testing.expect(t, !support.root_only(0, 0o100775))
	testing.expect(t, !support.root_only(0, 0o100757))
	testing.expect(t, !support.root_only(0, 0o040775))

	testing.expect_value(t, support.root_only_path_error("/usr/bin/true"), "")
	testing.expect(t, support.root_only_path_error("/nonexistent/shoji") != "")
	stage, stage_error := support.temp("shoji-privilege-test")
	testing.expect_value(t, stage_error, "")
	defer os.remove_all(stage)
	binary := support.join(stage, "shoji")
	testing.expect_value(t, support.write(binary, "x"), "")
	refusal := support.root_only_path_error(binary)
	testing.expect(t, strings.contains(refusal, "can be changed without root"), refusal)

	if posix.geteuid() != 0 {
		testing.expect_value(t, support.privileged_paths_error(binary), "")
	}
}

@(test)
gate_control_wait_ends_at_the_next_status_check :: proc(t: ^testing.T) {
	testing.expect_value(t, gate.tgate_wait_ms(1_000, 1_000, 125, 3), u32(0))
	testing.expect_value(t, gate.tgate_wait_ms(1_001, 1_000, 125, 3), u32(0))
	testing.expect_value(t, gate.tgate_wait_ms(0, 1, 125, 3), u32(1))
	testing.expect_value(t, gate.tgate_wait_ms(0, 72_000_000, 125, 3), u32(3_000))
	testing.expect_value(t, gate.tgate_wait_ms(69_600_000, 72_000_000, 125, 3), u32(101))
	testing.expect_value(t, gate.tgate_wait_ms(0, 100_000_000, 1, 1), u32(101))
	testing.expect_value(t, gate.tgate_wait_ms(0, 2_400_000, 0, 0), u32(101))
	testing.expect_value(t, gate.tgate_wait_ms(0, max(u64), 125, 3), u32(3_000))
}

@(test)
gate_status_republished_only_if_missing_for_same_process :: proc(t: ^testing.T) {
	file, err := os.create_temp_file("", "shoji-gate-status-*")
	if !testing.expect(t, err == nil) {return}
	path := strings.clone_to_cstring(os.name(file), context.temp_allocator)
	os.close(file)
	defer os.remove(string(path))
	pid := i32(posix.getpid())
	status := gate.Tgate_Status{
		magic = gate.TGATE_MAGIC,
		version = gate.TGATE_VERSION,
		windowserver_pid = u64(pid),
	}
	testing.expect(t, !gate.tgate_publish_status(path, &status, false))
	status.mach_port = 42
	testing.expect(t, gate.tgate_publish_status(path, &status, false))
	status.mach_port = 43
	testing.expect(t, !gate.tgate_publish_status(path, &status, true))
	for expected in ([2]u64{42, 43}) {
		if expected == 43 {
			testing.expect(t, os.remove(string(path)) == nil)
			status.windowserver_pid += 1
			testing.expect(t, !gate.tgate_publish_status(path, &status, true))
			status.windowserver_pid -= 1
			testing.expect(t, gate.tgate_publish_status(path, &status, true))
		}
		data, read_err := os.read_entire_file(string(path), context.temp_allocator)
		decoded, valid := gate.tgate_status_decode(data, gate.UID, pid)
		testing.expect(t, read_err == nil && valid && decoded.mach_port == expected)
	}
}
