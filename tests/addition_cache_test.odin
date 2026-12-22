package tests

import mac "../src"
import dock "../src/dock"
import "core:testing"
import "core:time"

addition_cache_seed :: proc() {
	mac.addition_cached_valid = true
	mac.addition_cached_caps = {.Window_Present}
}

addition_cache_reply :: proc(t: ^testing.T, reply: []u8) -> string {
	fds: [2]i32
	if !testing.expect_value(t, socketpair(1, 1, 0, &fds), i32(0)) {return ""}
	defer mac.close(fds[0])
	defer mac.close(fds[1])
	testing.expect(t, mac.write_all(fds[1], reply))
	mac.shutdown(fds[1], 1)
	packet := dock.begin(.Window_Focus)
	dock.pack(&packet, u32(1))
	addition_cache_seed()
	_, err := mac.addition_exchange_on(fds[0], &packet)
	return err
}

@(test)
addition_cache_survives_an_answered_rejection :: proc(t: ^testing.T) {
	defer mac.addition_cached_valid = false
	testing.expect_value(t, addition_cache_reply(t, {u8(dock.Status.OK)}), "")
	testing.expect(t, mac.addition_cached_valid)
	testing.expect(t, addition_cache_reply(t, {u8(dock.Status.Operation_Failed)}) != "")
	testing.expect(t, mac.addition_cached_valid)
	testing.expect(t, addition_cache_reply(t, {u8(dock.Status.Native_Error), 1, 0, 0, 0, 0}) != "")
	testing.expect(t, mac.addition_cached_valid)
}

@(test)
addition_cache_drops_on_a_broken_exchange :: proc(t: ^testing.T) {
	defer mac.addition_cached_valid = false
	testing.expect(t, addition_cache_reply(t, {}) != "")
	testing.expect(t, !mac.addition_cached_valid)
	testing.expect(t, addition_cache_reply(t, {u8(dock.Status.Native_Error), 1}) != "")
	testing.expect(t, !mac.addition_cached_valid)
}

@(test)
addition_cache_drops_when_the_dock_changes :: proc(t: ^testing.T) {
	defer mac.addition_cached_valid = false
	state: mac.State
	mac.workspace_set_dock_pid(&state, 42)
	addition_cache_seed()
	mac.workspace_set_dock_pid(&state, 42)
	testing.expect(t, mac.addition_cached_valid)
	mac.workspace_set_dock_pid(&state, 43)
	testing.expect(t, !mac.addition_cached_valid)
}

@(test)
addition_cache_drops_when_the_payload_loads :: proc(t: ^testing.T) {
	defer mac.addition_cached_valid = false
	r: mac.Addition_Reload;rec: Reload_Recorder
	reload_fixture(&r, &rec);defer delete(rec.phases)
	now := time.now()
	mac.addition_reload_tick(&r, 42, now)
	mac.addition_reload_finished(&r, r.child, reload_failed, now)
	mac.addition_reload_tick(&r, 42, now)
	testing.expect_value(t, r.phase, mac.Addition_Reload_Phase.Load)
	addition_cache_seed()
	mac.addition_reload_finished(&r, r.child, reload_ok, now)
	testing.expect(t, !mac.addition_cached_valid)
}
