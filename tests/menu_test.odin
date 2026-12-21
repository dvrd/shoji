package tests

import mac "../src"
import layout "../src/layout"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import objc "core:sys/darwin/Foundation"
import "core:testing"
import "core:unicode/utf8"

@(test)
menu_centers_on_the_selected_display_and_clamps_oversized_lists :: proc(t: ^testing.T) {
	screen := objc.Rect{{-1600, 200}, {1400, 800}}
	testing.expect_value(t, mac.menu_origin(screen, {320, 100}), objc.Point{-1060, 650})
	testing.expect_value(t, mac.menu_origin(screen, {2000, 1200}), objc.Point{-1600, 1000})
}

@(test)
menu_sorts_unsorted_daemon_rows_by_app_then_window_title :: proc(t: ^testing.T) {
	rows, err := mac.menu_rows(proc(_: []string) -> mac.Response {
		return mac.success(
			`[
			{"id":10,"app":"Zebra"},
			{"id":30,"app":"editor","title":"document 10"},
			{"id":21,"app":"Editor","title":"Document 2"},
			{"id":40,"app":"  apple  "},
			{"id":20,"app":"Editor","title":"Document 2"},
			{"id":50,"app":"  ","title":"Untitled"}
		]`,
		)
	})
	if !testing.expect(t, err == "" && len(rows) == 6) {
		return
	}
	want := [6]u32{40, 20, 21, 30, 50, 10}
	for id, i in want {testing.expect_value(t, rows[i].id, id)}
}

@(test)
minimized_query_includes_floats_and_excludes_live_tabs_and_helpers :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	empty := mac.execute(&m, {"query", "--minimized"})
	testing.expect(t, !empty.failed && strings.trim_space(empty.text) == "[]")
	for id in u32(10) ..< 17 {
		w := mac.add_window(
			&m,
			{
				id = id,
				pid = 123,
				app = id == 11 ? "Browser" : "VLC",
				title = id == 11 ? "雨" : "Trailer",
				role = "AXWindow",
				space = 100,
				display = 10,
				minimized = true,
				ordered_in = false,
				floating = id != 11,
			},
		)
		switch id {
		case 12:
			w.scratchpad_hidden = true
		case 13:
			w.root_window = false
		case 14:
			w.server_held = true
		case 15:
			w.minimized = false; w.hidden = true
		}
	}
	out := mac.execute(&m, {"query", "--minimized"})
	rows: []mac.Minimized_Window
	err := json.unmarshal(transmute([]u8)out.text, &rows, allocator = context.temp_allocator)
	if !testing.expect(t, !out.failed && err == nil && len(rows) == 3) {
		return
	}
	testing.expect_value(t, rows[0].id, 11)
	testing.expect_value(t, mac.menu_label(rows[0]), "Browser — 雨")
	testing.expect_value(t, rows[1].id, 10)
	testing.expect_value(t, rows[2].id, 16)
	testing.expect_value(t, rows[1].generation, m.windows[10].generation)
	testing.expect_value(t, mac.menu_label({app = "VLC", title = "   "}), "VLC")
	long := strings.repeat("映画", 50, context.temp_allocator)
	short := mac.menu_short_label(fmt.tprintf("VLC\n%s", long))
	testing.expect(
		t,
		utf8.valid_string(short) &&
		strings.has_suffix(short, "…") &&
		!strings.contains(short, "\n"),
	)
}

@(test)
menu_restores_a_window_first_discovered_minimized_into_the_active_tabs :: proc(t: ^testing.T) {
	for startup in ([2]bool{true, false}) {
		state: mac.State; r: Recorder
		m := &state.manager; tab_fixture(m, &r)
		defer mac.manager_destroy(m); defer delete(r.actions); defer delete(state.opening_windows)
		state.opening_backend = {prepare = mac.opening_apply_seed}
		state.opening_tracking = !startup
		value := mac.Window {
			id = 30, pid = 70, app = "ChatGPT", role = "AXWindow", subrole = "AXStandardWindow",
			space = 100, display = 10, frame = {4, 50, 1720, 1059},
			minimized = true, ordered_in = false, can_resize = true,
		}
		w := mac.opening_observe(&state, {}, nil, value)
		state.opening_tracking = true
		rows := mac.minimized_windows(m)
		if !testing.expect_value(t, len(rows), 1) {continue}
		testing.expect_value(t, rows[0].id, w.id)
		testing.expect(t, !mac.execute(m, {"window", "30", "--restore", fmt.tprintf("%d", w.generation)}).failed)
		value.minimized = false
		mac.opening_observe(&state, {}, nil, value)
		value.ordered_in = true
		mac.opening_observe(&state, {}, nil, value)
		testing.expect_value(t, mac.reconcile_window_memberships(m), "")
		testing.expect_value(t, mac.finish_opening(m, w), "")
		n := layout.find(m.spaces[0].view.root, 1)
		testing.expect(t, layout.find(m.spaces[0].view.root, w.id) == n && n.order[0] == w.id)
		testing.expect_value(t, len(mac.minimized_windows(m)), 0)
	}
}

@(test)
menu_restore_distinguishes_an_actual_dialog_from_a_minimized_standard_window :: proc(t: ^testing.T) {
	for remains_dialog in ([2]bool{false, true}) {
		state: mac.State; r: Recorder
		m := &state.manager; tab_fixture(m, &r)
		defer mac.manager_destroy(m); defer delete(r.actions); defer delete(state.opening_windows)
		state.opening_backend = {prepare = mac.opening_apply_seed}
		state.opening_tracking = true
		value := mac.Window {
			id = 30, pid = 70, role = "AXWindow", subrole = "AXDialog",
			space = 100, display = 10, frame = {10, 40, 620, 360},
			minimized = true, ordered_in = false, can_resize = true,
		}
		w := mac.opening_observe(&state, {}, nil, value)
		testing.expect(t, !mac.execute(m, {"window", "30", "--restore", fmt.tprintf("%d", w.generation)}).failed)
		value.minimized = false
		mac.opening_observe(&state, {}, nil, value)
		value.ordered_in = true
		if !remains_dialog {value.subrole = "AXStandardWindow"}
		mac.opening_observe(&state, {}, nil, value)
		testing.expect_value(t, mac.reconcile_window_memberships(m), "")
		testing.expect_value(t, mac.finish_opening(m, w), "")
		testing.expect_value(t, w.subrole, value.subrole)
		column := layout.find(m.spaces[0].view.root, w.id)
		if remains_dialog {
			testing.expect(t, column == nil)
		} else {
			testing.expect(t, column == layout.find(m.spaces[0].view.root, 1))
		}
	}
}

@(test)
menu_restore_revalidates_window_and_restores_its_tab :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; tab_fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	w := m.windows[2]
	w.minimized, w.ordered_in = true, false
	testing.expect_value(t, mac.reconcile_window_memberships(&m), "")
	rows := mac.minimized_windows(&m)
	if !testing.expect_value(t, len(rows), 1) {
		return
	}
	command := []string{"window", "2", "--restore", fmt.tprintf("%d", rows[0].generation)}
	resize(&r.actions, 0)
	r.fail = true
	testing.expect(t, mac.execute(&m, command).failed)
	testing.expect_value(t, m.focused, 1)
	r.fail = false
	testing.expect(t, !mac.execute(&m, command).failed)
	if !testing.expect_value(t, len(r.actions), 2) {
		return
	}
	testing.expect_value(t, r.actions[0].kind, mac.Action_Kind.Deminimize)
	testing.expect_value(t, r.actions[1].kind, mac.Action_Kind.Focus)
	testing.expect_value(t, m.focused, 2)
	// AX confirms the restore after the Dock animation.
	w.minimized, w.ordered_in = false, true
	testing.expect_value(t, mac.reconcile_window_memberships(&m), "")
	n := layout.find(m.spaces[0].view.root, 2)
	testing.expect(t, n != nil && n.column_tabbed && n.order[0] == 2 && n.count == 3)
	calls := r.calls
	testing.expect(t, mac.execute(&m, command).failed)
	mac.remove_window(&m, 2)
	mac.add_window(&m, {id = 2, role = "AXWindow", minimized = true, space = 100, display = 10})
	testing.expect(t, mac.execute(&m, command).failed)
	testing.expect_value(t, r.calls, calls)
}

@(private = "file")
menu_manager: ^mac.Manager

@(test)
menu_uses_legacy_daemon_only_after_an_unknown_query_and_checks_identity :: proc(t: ^testing.T) {
	m: mac.Manager; r: Recorder; fixture(&m, &r)
	defer mac.manager_destroy(&m); defer delete(r.actions)
	menu_manager = &m
	defer menu_manager = nil
	m.windows[1].minimized = true
	request :: proc(args: []string) -> mac.Response {
		if args[0] == "query" && args[1] == "--minimized" {
			return mac.failure("unknown query '--minimized'")
		}
		return mac.execute(menu_manager, args)
	}
	rows, err := mac.menu_rows(request)
	if !testing.expect(t, err == "" && len(rows) == 1) {
		return
	}
	testing.expect_value(t, rows[0].id, 1)
	testing.expect_value(t, rows[0].generation, 0)
	m.windows[1].pid += 1
	calls := r.calls
	testing.expect(t, mac.menu_restore(rows[0], request).failed)
	testing.expect_value(t, r.calls, calls)
	m.windows[1].pid -= 1
	testing.expect(t, !mac.menu_restore(rows[0], request).failed)
	if testing.expect(t, len(r.actions) >= 2) {
		testing.expect_value(t, r.actions[0].kind, mac.Action_Kind.Deminimize)
		testing.expect_value(t, r.actions[0].window, 1)
		testing.expect_value(t, r.actions[1].kind, mac.Action_Kind.Focus)
		testing.expect_value(t, r.actions[1].window, 1)
	}
	_, denied := mac.menu_rows(proc(_: []string) -> mac.Response {return mac.failure("refused")})
	testing.expect_value(t, denied, "refused")
}
