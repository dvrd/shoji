package tests

import health "../../../src/health"
import service "../../../src/service"
import support "../../../src/support"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
update_retains_the_launch_agent_and_recovers_failed_startup :: proc(t: ^testing.T) {
	arena: mem.Dynamic_Arena
	mem.dynamic_arena_init(&arena)
	defer mem.dynamic_arena_destroy(&arena)
	context.allocator = mem.dynamic_arena_allocator(&arena)
	context.temp_allocator = context.allocator
	root, _ := support.temp("shoji-update")
	defer os.remove_all(root)
	r: Tool_Recorder
	c := tool_context(root, &r)
	m := service.Service_Manager{root, 501, c.executor}
	old := support.join(root, "old & shoji")
	config := support.join(root, "custom shojirc")
	_ = support.write(old, "fixture")
	_ = os.chmod(old, {.Read_User, .Write_User, .Execute_User})
	_ = support.write(config, "")
	testing.expect_value(t, service.install(m, old, config, true, true), "")
	path := service.plist_path(m)
	xml, _ := support.read(path)
	original, _ := strings.replace_all(
		xml,
		"<string>--sa</string>",
		"<string>--sa</string><string>/old/payload</string>",
	)
	_ = support.write(path, original)
	current := support.real(old)
	next := support.join(root, "candidate & shoji")
	_, mismatch := service.update_plist(m, original, "/not-running", next)
	testing.expect(t, mismatch != "")
	revised, err := service.update_plist(m, original, current, next)
	if !testing.expect_value(t, err, "") {
		return
	}
	testing.expect(t, strings.contains(revised, "SHOJI_COMPOSITOR"))
	testing.expect(t, !strings.contains(revised, "/old/payload"))
	testing.expect(t, !strings.contains(revised, "old &amp; shoji"))
	testing.expect(t, strings.contains(revised, "candidate &amp; shoji"))
	testing.expect(t, strings.contains(revised, "custom shojirc"))
	testing.expect(t, strings.contains(revised, "--sa"))
	testing.expect(t, !r.loaded)
	plan := service.Update_Plan {
		candidate = next,
	}
	r.loaded = true
	fail :: proc(_: service.Service_Manager, _: service.Update_Plan) -> string {
		return "health failed"
	}
	success :: proc(_: service.Service_Manager, _: service.Update_Plan) -> string {return ""}
	testing.expect(t, service.update_agent(m, plan, original, revised, fail) != "")
	after, _ := support.read(path)
	testing.expect_value(t, after, original)
	testing.expect(t, r.loaded)
	// launchctl bootout can return before the job disappears from print.
	// A terminating job must not satisfy service_start's loaded check.
	r.unloading_checks = 1
	testing.expect_value(t, service.update_agent(m, plan, original, revised, success), "")
	after, _ = support.read(path)
	testing.expect_value(t, after, revised)
	testing.expect(t, r.loaded)
	calls := len(r.calls)
	testing.expect(t, service.update_agent(m, plan, original, revised, success) != "")
	testing.expect_value(t, len(r.calls), calls)
	for call in r.calls {
		if call.args[0] == "/bin/launchctl" {
			testing.expect(t, call.args[1] != "kickstart")
			testing.expect(t, strings.contains(call.args[len(call.args) - 1], service.LABEL))
		} else {
			testing.expect(t, call.args[0] == "/usr/bin/plutil")
		}
	}
}

@(test)
update_requires_a_new_healthy_daemon_and_preserves_working_features :: proc(t: ^testing.T) {
	plan := service.Update_Plan {
		old_pid = "12",
		candidate = "/v2/shoji",
		before = {gate = "failed", payload_enabled = true},
	}
	l := service.Launchd_Status {
		state   = "running",
		pid     = "13",
		program = plan.candidate,
	}
	h := health.Health_JSON {
		gate            = "failed",
		payload         = "ready",
		config_finished = true,
		config_exit     = "exit status 0",
	}
	ready, err := service.update_ready(plan, l, h)
	testing.expect(t, ready && err == "")
	l.pid = "12"
	ready, _ = service.update_ready(plan, l, h)
	testing.expect(t, !ready)
	l.pid = "13"
	plan.before.gate = "serving"
	ready, err = service.update_ready(plan, l, h)
	testing.expect(t, !ready && err != "")
	h.gate = "attaching"
	ready, err = service.update_ready(plan, l, h)
	testing.expect(t, !ready && err == "")
	h.gate = "serving"
	ready, err = service.update_ready(plan, l, h)
	testing.expect(t, ready && err == "")
	h.config_exit = "exit status 1"
	ready, err = service.update_ready(plan, l, h)
	testing.expect(t, !ready && err != "")
}
