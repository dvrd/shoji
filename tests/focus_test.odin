package tests

import mac "../src"
import "base:runtime"
import "core:testing"
import "core:time"

focus_state :: proc(state: ^mac.State, r: ^Recorder, apply: mac.Focus_Apply) {
	fixture(&state.manager, r)
	mac.focus_window(&state.manager, 1)
	mac.focus_worker_start(&state.focus_worker, apply)
}

focus_wait :: proc(w: ^mac.Focus_Worker) {
	for _ in 0 ..< 2000 {
		if w.completed == w.generation {return}
		time.sleep(time.Millisecond)
	}
}

@(test)
tab_focus_holds_the_model_until_the_application_is_frontmost :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	focus_state(&state, &r, proc(_: i32, _: mac.Ref) -> bool {return true})
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer mac.focus_worker_stop(&state.focus_worker)
	element := mac.cf_string("window"); defer mac.CFRelease(element)
	now := time.now()
	mac.focus_worker_submit(&state.focus_worker, 1, 42, element, now)
	focus_wait(&state.focus_worker)
	other := proc() -> i32 {return 7}
	target := proc() -> i32 {return 42}
	mac.focus_worker_tick(&state, now, other)
	testing.expect_value(t, state.focus_worker.window, u32(1))
	testing.expect(t, !state.focus_dirty)
	mac.focus_worker_tick(&state, now, target)
	testing.expect_value(t, state.focus_worker.window, u32(1))
	mac.focus_worker_tick(&state, time.time_add(now, mac.FOCUS_SETTLE), target)
	testing.expect_value(t, state.focus_worker.window, u32(0))
	testing.expect(t, state.focus_dirty)
}

@(test)
refused_or_overdue_tab_focus_returns_to_native_focus :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	focus_state(&state, &r, proc(pid: i32, _: mac.Ref) -> bool {return pid != 42})
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer mac.focus_worker_stop(&state.focus_worker)
	element := mac.cf_string("window"); defer mac.CFRelease(element)
	other := proc() -> i32 {return 7}
	now := time.now()
	mac.focus_worker_submit(&state.focus_worker, 1, 42, element, now)
	focus_wait(&state.focus_worker)
	mac.focus_worker_tick(&state, now, other)
	testing.expect_value(t, state.focus_worker.window, u32(0))
	testing.expect(t, state.focus_dirty)
	state.focus_dirty = false
	mac.focus_worker_submit(&state.focus_worker, 1, 43, element, now)
	focus_wait(&state.focus_worker)
	mac.focus_worker_tick(&state, time.time_add(now, mac.FOCUS_HOLD_LIMIT), other)
	testing.expect_value(t, state.focus_worker.window, u32(0))
	testing.expect(t, state.focus_dirty)
}

@(test)
presented_batch_does_not_enable_updates_twice :: proc(t: ^testing.T) {
	state: mac.State; calls: [dynamic]bool; defer delete(calls)
	state.frame_updates.user = &calls
	state.frame_updates.set_enabled = proc(user: rawptr, _: i32, enabled: bool) -> i32 {
		append((^[dynamic]bool)(user), enabled); return 0
	}
	testing.expect_value(t, mac.frame_updates_present(&state), "")
	testing.expect_value(t, len(calls), 0)
	mac.frame_updates_begin(&state)
	mac.frame_updates_present(&state)
	mac.frame_updates_present(&state)
	mac.frame_updates_end(&state)
	testing.expect_value(t, len(calls), 2)
	testing.expect(t, !calls[0] && calls[1])
	mac.frame_updates_begin(&state); mac.frame_updates_end(&state)
	testing.expect_value(t, len(calls), 4)
}

@(test)
held_tab_focus_ignores_an_earlier_job :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	focus_state(&state, &r, proc(_: i32, _: mac.Ref) -> bool {time.sleep(20 * time.Millisecond); return false})
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer mac.focus_worker_stop(&state.focus_worker)
	element := mac.cf_string("window"); defer mac.CFRelease(element)
	now := time.now()
	mac.focus_worker_submit(&state.focus_worker, 1, 7, element, now)
	mac.focus_worker_hold(&state.focus_worker, 1, 42, now)
	time.sleep(60 * time.Millisecond)
	mac.focus_worker_tick(&state, now, proc() -> i32 {return 7})
	testing.expect_value(t, state.focus_worker.window, u32(1))
	testing.expect(t, !state.focus_dirty)
}

@(test)
key_window_record_names_the_window_and_phase :: proc(t: ^testing.T) {
	record := mac.key_window_record(0x01020304, 2)
	testing.expect_value(t, len(record), 0xf8)
	testing.expect_value(t, record[0x04], u8(0xf8))
	testing.expect_value(t, record[0x08], u8(2))
	testing.expect_value(t, record[0x3a], u8(0x10))
	testing.expect_value(t, record[0x3c], u8(4))
	testing.expect_value(t, record[0x3f], u8(1))
	testing.expect_value(t, record[0x2f], u8(0xff))
	testing.expect_value(t, record[0x30], u8(0))
}

@(test)
only_windows_of_the_same_application_are_siblings :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	w := m.windows[1]
	for id, other in m.windows {other.pid = 100 + i32(id)}
	testing.expect(t, !mac.application_has_sibling_window(&m, w))
	m.windows[2].pid = w.pid
	testing.expect(t, mac.application_has_sibling_window(&m, w))
}

@(test)
already_activated_application_is_not_activated_again :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	focus_state(&state, &r, proc(pid: i32, _: mac.Ref) -> bool {return pid == 0})
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer mac.focus_worker_stop(&state.focus_worker)
	element := mac.cf_string("window"); defer mac.CFRelease(element)
	mac.focus_worker_submit(&state.focus_worker, 1, 42, element, time.now(), false)
	focus_wait(&state.focus_worker)
	testing.expect(t, state.focus_worker.succeeded)
	testing.expect_value(t, state.focus_worker.pid, i32(42))
}

@(test)
confirmed_tab_focus_soon_yields_to_another_application :: proc(t: ^testing.T) {
	state: mac.State; r: Recorder
	focus_state(&state, &r, proc(_: i32, _: mac.Ref) -> bool {return true})
	defer mac.manager_destroy(&state.manager); defer delete(r.actions)
	defer mac.focus_worker_stop(&state.focus_worker)
	now := time.now()
	other := proc() -> i32 {return 7}
	mac.focus_worker_hold(&state.focus_worker, 1, 42, now)
	mac.focus_worker_tick(&state, now, proc() -> i32 {return 42})
	mac.focus_worker_tick(&state, time.time_add(now, 100 * time.Millisecond), other)
	testing.expect_value(t, state.focus_worker.window, u32(1))
	mac.focus_worker_tick(&state, time.time_add(now, mac.FOCUS_CONFIRMED_LIMIT), other)
	testing.expect_value(t, state.focus_worker.window, u32(0))
	testing.expect(t, state.focus_dirty)
}

@(test)
application_activation_rereads_native_focus :: proc(t: ^testing.T) {
	state: mac.State; defer mac.manager_destroy(&state.manager)
	mac.workspace_record(&state, "NSWorkspaceDidActivateApplicationNotification")
	mac.workspace_tick(&state, false)
	testing.expect(t, state.focus_dirty)
	state.focus_dirty = false
	mac.workspace_tick(&state, false)
	testing.expect(t, !state.focus_dirty)
}

temp_bytes_used :: proc() -> uint {
	return (^runtime.Default_Temp_Allocator)(context.temp_allocator.data).arena.total_used
}

@(test)
focus_worker_frees_temporary_memory_between_jobs :: proc(t: ^testing.T) {
	@(static) used_before, used_after: [2]uint
	@(static) runs: int
	runs = 0
	w: mac.Focus_Worker
	mac.focus_worker_start(&w, proc(_: i32, _: mac.Ref) -> bool {
		used_before[runs] = temp_bytes_used()
		mac.CFRelease(mac.cf_string("AXRaise"))
		used_after[runs] = temp_bytes_used()
		runs += 1
		return true
	})
	defer mac.focus_worker_stop(&w)
	element := mac.cf_string("window"); defer mac.CFRelease(element)
	for _ in 0 ..< 2 {
		mac.focus_worker_submit(&w, 1, 42, element, time.now())
		focus_wait(&w)
	}
	testing.expect_value(t, runs, 2)
	testing.expect(t, used_after[0] > 0)
	testing.expect_value(t, used_before[1], 0)
}
