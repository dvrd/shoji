package service

import "../health"
import "../support"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:time"

// A service update changes only the executable and the obsolete --sa path.
// Preserve custom config, environment, log paths and launchd settings. Replace
// the array as a whole because plutil inserts at an array index on macOS.
update_plist :: proc(
	m: Service_Manager,
	original, current, candidate: string,
) -> (
	string,
	string,
) {
	raw, err := support.checked(
		m.executor,
		{"/usr/bin/plutil", "-extract", "ProgramArguments", "json", "-o", "-", "-"},
		input = original,
	)
	if err != "" {
		return "", err
	}
	args: []string
	if json.unmarshal_string(raw, &args, allocator = context.temp_allocator) != nil ||
	   len(args) == 0 ||
	   args[0] != current {
		return "", "the loaded service and its plist disagree on the executable"
	}
	for key in ([]string{"Program", "BundleProgram"}) {
		if r := support.process_run(
			m.executor,
			{"/usr/bin/plutil", "-extract", key, "xml1", "-o", "-", "-"},
			input = original,
		); r.code == 0 {
			return "", "cannot update a custom launchd Program or BundleProgram"
		}
	}
	args[0] = candidate
	for i := 1; i < len(args); i += 1 {
		if args[i] == "--sa" && i + 1 < len(args) && !strings.has_prefix(args[i + 1], "-") {
			copy(args[i + 1:], args[i + 2:])
			args = args[:len(args) - 1]
			break
		}
	}
	bytes, encode_err := json.marshal(args, allocator = context.temp_allocator)
	if encode_err != nil {
		return "", "cannot encode the service arguments"
	}
	return support.checked(
		m.executor,
		{
			"/usr/bin/plutil",
			"-replace",
			"ProgramArguments",
			"-json",
			string(bytes),
			"-o",
			"-",
			"-",
		},
		input = original,
	)
}

Update_Plan :: struct {
	old_pid, candidate: string,
	before:             health.Health_JSON,
}

// An already degraded gate must never prevent a native update. A previously
// working gate, Dock or compositor must come back before we declare success.
update_ready :: proc(
	plan: Update_Plan,
	launchd: Launchd_Status,
	h: health.Health_JSON,
) -> (
	bool,
	string,
) {
	if launchd.pid == "" ||
	   launchd.pid == plan.old_pid ||
	   launchd.state != "running" ||
	   launchd.program != plan.candidate ||
	   !h.config_finished {
		return false, ""
	}
	if h.config_exit != "exit status 0" ||
	   len(h.config_failures) + h.config_failures_dropped != 0 {
		return false, "new daemon failed to load shojirc"
	}
	if plan.before.payload_enabled && h.payload != "ready" {
		if h.payload == "failed" {
			return false, "Dock payload failed to reconnect"
		}
		return false, ""
	}
	if plan.before.gate == "serving" && h.gate != "serving" {
		if h.gate == "failed" {
			return false, "WindowServer gate failed to reconnect"
		}
		return false, ""
	}
	if plan.before.compositor == "serving" && h.compositor != "serving" {
		return false, ""
	}
	return true, ""
}

update_wait :: proc(m: Service_Manager, plan: Update_Plan) -> string {
	start := time.tick_now()
	for time.tick_since(start) < 30 * time.Second {
		if support.interrupted() {
			return "interrupted"
		}
		time.sleep(200 * time.Millisecond)
		result := launch(m, "print", target(m))
		if result.code != 0 {
			continue
		}
		l := launchd_status_parse(result.out)
		if l.pid == "" || l.pid == plan.old_pid || l.program != plan.candidate {
			continue
		}
		h, err := read_health()
		if err != "" {
			continue
		}
		ready, failure := update_ready(plan, l, h)
		if failure != "" {
			return failure
		}
		if ready {
			fmt.printf(
				"Shoji is running with pid %s. Dock %s, WindowServer gate %s.\n",
				l.pid,
				h.payload,
				h.gate,
			)
			if h.gate_cause != "" {
				fmt.println(h.gate_cause)
			}
			return ""
		}
	}
	return "timed out waiting for the replacement daemon and its previously working services"
}

// bootout allows Shoji to save the final layout and release its resources.
// Never kickstart the Dock, WindowServer or any other job.
update_agent :: proc(
	m: Service_Manager,
	plan: Update_Plan,
	original, revised: string,
	wait: proc(_: Service_Manager, _: Update_Plan) -> string = update_wait,
) -> string {
	path := plist_path(m)
	if current, err := support.read(path); err != "" || current != original {
		return "service plist changed during preflight"
	}
	if err := stop(m); err != "" {
		return err
	}
	err := support.atomic_write(path, revised)
	if err == "" {
		err = service_start(m)
	}
	if err == "" {
		err = wait(m, plan)
	}
	if err == "" {
		return ""
	}
	support.begin_cleanup()
	defer support.end_cleanup()
	rollback := stop(m)
	if rollback == "" {
		rollback = support.atomic_write(path, original)
	}
	if rollback == "" {
		rollback = service_start(m)
	}
	if rollback != "" {
		return fmt.tprintf("%s. Could not restore service: %s", err, rollback)
	}
	return fmt.tprintf("%s. Restored the original LaunchAgent configuration.", err)
}

update :: proc(m: Service_Manager, candidate: string, dry_run: bool) -> string {
	if err := ownership(m, true); err != "" {
		return err
	}
	result := launch(m, "print", target(m))
	l := launchd_status_parse(result.out)
	if result.code != 0 || l.state != "running" || l.pid == "" || l.program == "" {
		return "the Shoji service must be running to update it"
	}
	original, err := support.read(plist_path(m))
	if err != "" {
		return err
	}
	revised, failure := update_plist(m, original, l.program, candidate)
	if failure != "" {
		return failure
	}
	before, health_err := read_health()
	if health_err != "" {
		return health_err
	}
	fmt.println("Running daemon", l.program)
	fmt.println("Update target ", candidate)
	if l.config != "" {
		fmt.println("Keep config   ", l.config)
	}
	if before.payload_enabled {
		if _, reason := support.checked(m.executor, {candidate, "--check-sa"}); reason != "" {
			return support.cat(
				"Dock compatibility check failed. Keeping the current service. ",
				reason,
			)
		}
		fmt.println("Dock is compatible. Its current payload stays active until Dock next starts.")
	}
	fmt.println("WindowServer gate", before.gate)
	if before.gate_cause != "" {
		fmt.println(before.gate_cause)
	}
	if before.gate == "serving" {
		fmt.println("Reconnect to the existing gate without replacing its loaded code.")
	} else if before.gate == "failed" {
		fmt.println("Native window management remains available while the gate is down.")
	}
	if before.gate != "off" || before.payload_enabled {
		if reason := support.root_only_path_error(candidate); reason != "" {
			if support.root_only_path_error(l.program) == "" {
				return(
					"keeping the protected service path. Use task install and run shoji service update from the installed copy" \
				)
			}
			fmt.println(
				"Development path. Privileged loads require a protected installation or an existing development authorization.",
			)
		}
	}
	if _, reason := support.checked(
		m.executor,
		{"/usr/bin/codesign", "--verify", "--strict", candidate},
	); reason != "" {
		return reason
	}
	if !AXIsProcessTrusted() {
		fmt.println("The new executable needs Accessibility permission.")
		if !dry_run {
			return "the service is unchanged"
		}
	}
	if dry_run {
		return ""
	}
	return update_agent(m, {l.pid, candidate, before}, original, revised)
}
