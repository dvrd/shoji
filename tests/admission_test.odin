package tests

import e "../src"
import "core:testing"
import layout "../src/layout"

@(test)
opening_stop_restores_a_staged_pending_window_without_a_guard :: proc(t: ^testing.T) {
	state: e.State
	r: Recorder
	e.manager_init(&state.manager, record, &r)
	defer e.manager_destroy(&state.manager)
	defer delete(r.actions)
	pending := e.add_window(&state.manager, e.Window{id = 7, layer = "below"})
	pending.opening.phase = .Pending
	pending.opening.staged = true
	pending.opening.original_layer = 1
	opening := e.add_window(&state.manager, e.Window{id = 8, layer = "below"})
	opening.opening.phase = .Opening
	opening.opening.staged = true
	opening.opening.original_layer = 0
	state.opening_windows = make(map[u32]bool)
	state.opening_windows[7] = true
	state.opening_windows[8] = true
	e.opening_stop(&state)
	testing.expect_value(t, len(r.actions), 1)
	testing.expect_value(t, r.actions[0].kind, e.Action_Kind.Layer)
	testing.expect_value(t, r.actions[0].window, u32(7))
	testing.expect_value(t, r.actions[0].value, f64(1))
}

@(test)
discovering_a_new_window_does_not_change_the_committed_layout :: proc(t: ^testing.T) {
	m: e.Manager; r: Recorder; fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	s := e.space_by_id(&m, 100)
	e.flush(&m, s);clear(&r.actions)
	a, b := m.windows[1].frame, m.windows[2].frame
	w := e.discover_window(&m, {id = 30, pid = 42, app = "Mail", role = "AXWindow", subrole = "AXStandardWindow", space = 100, display = 10, frame = {100, 100, 700, 600}})
	testing.expect_value(t, w.opening.phase, e.Opening_Phase.Pending)
	testing.expect(t, !w.floating)
	testing.expect(t, layout.find(s.view.root, w.id) == nil)
	e.reconcile_window_memberships(&m)
	e.flush(&m, s)
	testing.expect_value(t, len(r.actions), 0)
	testing.expect_value(t, m.windows[1].frame, a)
	testing.expect_value(t, m.windows[2].frame, b)
	testing.expect(t, e.discover_window(&m, w^) == w)
	testing.expect_value(t, w.opening.phase, e.Opening_Phase.Pending)
}

@(test)
late_completion_preserves_later_focus_and_closed_pending_windows_stay_gone :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	w := e.discover_window(&m, {id = 30, app = "Mail", role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {10, 10, 700, 600}})
	e.focus_window(&m, 2)
	e.remove_window(&m, 1)
	admitted, err := e.admit_window(&m, w)
	testing.expect(t, admitted);testing.expect_value(t, err, "")
	testing.expect(t, w.opening.focus_superseded)
	clear(&r.actions)
	testing.expect_value(t, e.finish_opening(&m, w), "")
	testing.expect_value(t, m.focused, u32(2))
	testing.expect_value(t, len(r.actions), 0)
	pending := e.discover_window(&m, {id = 31, app = "Ghostty", role = "AXWindow", subrole = "AXStandardWindow"})
	e.remove_window(&m, pending.id)
	e.reconcile_window_memberships(&m)
	testing.expect(t, m.windows[31] == nil)
	testing.expect(t, layout.find(e.space_by_id(&m, 100).view.root, 31) == nil)
}

@(test)
bsp_admission_respects_minimums_and_waits_for_room_without_reflow :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	e.remove_window(&m, 2)
	s := e.space_by_id(&m, 100);s.view.split = .Vertical
	m.windows[1].min_width = 400;e.flush(&m, s);clear(&r.actions)
	w := e.discover_window(&m, {id = 30, app = "Mail", role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {10, 10, 800, 600}, min_width = 700})
	admitted, err := e.admit_window(&m, w)
	testing.expect(t, !admitted);testing.expect_value(t, err, "")
	testing.expect_value(t, w.opening.wait, e.Opening_Wait.Space)
	testing.expect(t, !w.floating && layout.find(s.view.root, w.id) == nil)
	testing.expect_value(t, m.windows[1].frame, e.Rect{0, 0, 1000, 800})
	for a in r.actions {testing.expect(t, a.kind != .Frame)}
	m.windows[1].min_width = 300
	admitted, err = e.admit_window(&m, w)
	testing.expect(t, admitted);testing.expect_value(t, err, "")
	testing.expect_value(t, m.windows[1].frame, e.Rect{0, 0, 300, 800})
	testing.expect_value(t, w.frame, e.Rect{300, 0, 700, 800})
	testing.expect_value(t, s.view.root.split, layout.Split.Vertical)
	testing.expect_value(t, s.view.root.ratio, f64(0.5))
}

@(test)
ready_windows_are_admitted_once_without_waiting_for_earlier_discoveries :: proc(t: ^testing.T) {
	m: e.Manager; r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	s := e.space_by_id(&m, 100);e.flush(&m, s);clear(&r.actions)
	a := e.discover_window(&m, {id = 30, app = "Mail", role = "AXWindow", subrole = "AXStandardWindow", frame = {10, 10, 700, 600}})
	b := e.discover_window(&m, {id = 31, app = "Chrome", role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {10, 10, 700, 600}})
	admitted, err := e.admit_window(&m, b)
	testing.expect_value(t, err, "");testing.expect(t, admitted)
	testing.expect(t, layout.find(s.view.root, b.id) != nil && layout.find(s.view.root, a.id) == nil)
	testing.expect_value(t, a.opening.phase, e.Opening_Phase.Pending)
	testing.expect_value(t, b.opening.phase, e.Opening_Phase.Opening)
	clear(&r.actions)
	admitted, err = e.admit_window(&m, b)
	testing.expect(t, !admitted);testing.expect_value(t, err, "")
	testing.expect_value(t, len(r.actions), 0)
	a.space = 100
	admitted, err = e.admit_window(&m, a)
	testing.expect(t, admitted);testing.expect_value(t, err, "")
}

preparation_wait :: proc(m: ^e.Manager, w: ^e.Window, seed: e.Rect) -> (e.Rect, bool, string) {
	return seed, false, ""
}

preparation_native_edge_clamp :: proc(m: ^e.Manager, w: ^e.Window, seed: e.Rect) -> (e.Rect, bool, string) {
	s := e.space_by_id(m, w.space)
	accepted := seed
	r := s.view.scroll.viewport
	accepted.x = min(accepted.x, r.x + r.w - 40)
	return accepted, true, ""
}

@(test)
background_scroll_window_admits_when_native_position_is_parked_at_display_edge :: proc(t: ^testing.T) {
	m: e.Manager; r: Recorder; fixture(&m, &r)
	defer e.manager_destroy(&m); defer delete(r.actions)
	e.execute(&m, {"space", "--layout", "scroll"})
	e.execute(&m, {"window", "1", "--column-width", "abs:800"})
	e.execute(&m, {"window", "2", "--column-width", "abs:800"})
	e.execute(&m, {"window", "2", "--focus"})
	w := e.discover_window(&m, {id = 30, role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {100, 100, 440, 288}})
	admitted, err := e.admit_window(&m, w, {prepare = preparation_native_edge_clamp})
	testing.expect_value(t, err, "")
	testing.expect(t, admitted)
	testing.expect_value(t, w.opening.phase, e.Opening_Phase.Opening)
	testing.expect_value(t, m.focused, u32(2))
	s := e.space_by_id(&m, 100)
	testing.expect(t, layout.find(s.view.root, w.id) != nil)
	testing.expect(t, w.scroll_frame.from.x > s.view.scroll.viewport.w)
	testing.expect_value(t, e.finish_opening(&m, w), "")
	testing.expect(t, !e.execute(&m, {"window", "30", "--focus"}).failed)
	testing.expect_value(t, m.focused, u32(30))
}

@(test)
preparing_windows_stay_outside_layout_rebuilds :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	s := e.space_by_id(&m, 100);e.flush(&m, s)
	before := m.windows[1].frame
	w := e.discover_window(&m, {id = 30, role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {20, 20, 700, 600}})
	clear(&r.actions)
	admitted, err := e.admit_window(&m, w, {prepare = preparation_wait})
	testing.expect(t, !admitted);testing.expect_value(t, err, "")
	testing.expect_value(t, m.windows[1].frame, before)
	for a in r.actions {testing.expect(t, a.kind != .Frame)}
	e.set_layout(&m, s, .Scroll)
	testing.expect(t, layout.find(s.view.root, w.id) == nil)
	e.set_layout(&m, s, .BSP)
	testing.expect(t, layout.find(s.view.root, w.id) == nil)
	admitted, err = e.admit_window(&m, w)
	testing.expect(t, admitted);testing.expect_value(t, err, "")
	testing.expect(t, layout.find(s.view.root, w.id) != nil)
}

@(test)
scroll_admission_grows_from_prepared_geometry_without_redistributing_columns :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	s := e.space_by_id(&m, 100);e.set_layout(&m, s, .Scroll)
	m.scroll_animate = true;m.animation_duration = 0.5
	e.flush(&m, s)
	width := layout.find(s.view.root, 1).column_width
	w := e.discover_window(&m, {id = 30, role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {20, 20, 700, 600}})
	admitted, err := e.admit_window(&m, w)
	testing.expect(t, admitted);testing.expect_value(t, err, "")
	testing.expect_value(t, layout.find(s.view.root, 1).column_width, width)
	testing.expect(t, w.scroll_frame.current.w < w.scroll_frame.target.w)
	testing.expect_value(t, w.scroll_frame.current.w, w.opening.seed.w)
	testing.expect(t, s.view.scroll.geometry_active)
}

@(test)
returning_to_original_focus_is_deliberate_and_exclusion_restores_layer :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	w := e.discover_window(&m, {id = 30, role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {20, 20, 700, 600}, layer = "normal"})
	e.admit_window(&m, w, {prepare = preparation_wait})
	e.opening_note_focus(&m, m.focused, true)
	testing.expect(t, w.opening.focus_superseded)
	testing.expect_value(t, w.opening.focus_replacement, m.focused)
	w.floating = true
	clear(&r.actions)
	admitted, err := e.admit_window(&m, w)
	testing.expect(t, !admitted);testing.expect_value(t, err, "")
	testing.expect_value(t, w.opening.phase, e.Opening_Phase.Excluded)
	testing.expect_value(t, w.layer, "normal")
	testing.expect_value(t, len(r.actions), 1)
	testing.expect_value(t, r.actions[0].kind, e.Action_Kind.Layer)
	testing.expect_value(t, r.actions[0].value, f64(0))
}

@(test)
explicit_tiled_layout_adopts_existing_windows_without_admitting_pending_ones :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	s := e.space_by_id(&m, 100);e.set_layout(&m, s, .Float)
	w := e.discover_window(&m, {id = 30, role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {20, 20, 700, 600}})
	e.admit_window(&m, w)
	testing.expect_value(t, w.opening.phase, e.Opening_Phase.Excluded)
	pending := e.discover_window(&m, {id = 31, role = "AXWindow", subrole = "AXStandardWindow", space = 100, frame = {20, 20, 700, 600}})
	e.set_layout(&m, s, .BSP)
	testing.expect(t, layout.find(s.view.root, w.id) != nil)
	testing.expect(t, layout.find(s.view.root, pending.id) == nil)
}

@(private = "file", thread_local)
seeds: [4]e.Rect
@(private = "file", thread_local)
seed_count: int

@(private = "file")
preparation_accept_seed :: proc(m: ^e.Manager, w: ^e.Window, seed: e.Rect) -> (e.Rect, bool, string) {
	if seed_count < len(seeds) {seeds[seed_count] = seed}
	seed_count += 1
	return seed, true, ""
}

@(test)
live_open_joins_the_active_tab_unless_a_column_was_requested :: proc(t: ^testing.T) {
	for split in ([2]bool{false, true}) {
		state: e.State; r: Recorder
		m := &state.manager; tab_fixture(m, &r)
		defer e.manager_destroy(m); defer delete(r.actions); defer delete(state.opening_windows)
		state.opening_tracking = true
		state.opening_backend = {prepare = e.opening_apply_seed}
		if split {testing.expect(t, !e.execute(m, {"window", "--insert", "east"}).failed)}
		w := e.opening_observe(&state, {}, nil, {
			id = 30, pid = 70, app = "ChatGPT", role = "AXWindow", subrole = "AXStandardWindow",
			space = 100, display = 10, frame = {4, 50, 1720, 1059}, can_resize = true,
		})
		e.focus_window(m, w.id)
		testing.expect_value(t, e.finish_opening(m, w), "")
		v := &m.spaces[0].view
		opened := layout.find(v.root, w.id)
		original := layout.find(v.root, 1)
		if split {
			testing.expect(t, opened != nil && opened != original && opened.count == 1)
			continue
		}
		if !testing.expect(t, opened == original && opened.column_tabbed) {continue}
		testing.expect_value(t, opened.windows[1], w.id)
		testing.expect_value(t, opened.order[0], w.id)
		testing.expect(t, !e.execute(m, {"window", "--focus", "stack.prev"}).failed)
		testing.expect_value(t, m.focused, u32(1))
		testing.expect(t, !e.execute(m, {"window", "--focus", "stack.next"}).failed)
		testing.expect_value(t, m.focused, w.id)
	}
}

@(test)
new_tab_is_prepared_and_revealed_at_the_column_frame :: proc(t: ^testing.T) {
	m: e.Manager; r: Recorder; niri_fixture(&m, &r)
	defer e.manager_destroy(&m); defer delete(r.actions)
	seed_count = 0
	niri_open(&m, 2); niri_open(&m, 3)
	e.execute(&m, {"window", "2", "--stack", "3"})
	e.execute(&m, {"window", "2", "--column-display", "tabbed"})
	e.execute(&m, {"window", "2", "--focus"})
	e.execute(&m, {"window", "--insert", "stack"})
	s := e.space_by_id(&m, 100)
	tab := m.windows[2].frame
	w := e.discover_window(&m, {id = 30, pid = 70, role = "AXWindow", subrole = "AXStandardWindow", space = 100, display = 10, frame = {100, 100, 440, 288}})
	e.focus_window(&m, 30)
	admitted, err := e.admit_window(&m, w, {prepare = preparation_accept_seed})
	testing.expect_value(t, err, ""); testing.expect(t, admitted)
	n := layout.find(s.view.root, 30)
	testing.expect(t, n != nil && n.column_tabbed && n.count == 3)
	testing.expect_value(t, seed_count, 1)
	testing.expect_value(t, seeds[0].w, tab.w)
	testing.expect_value(t, seeds[0].h, tab.h)
	testing.expect_value(t, w.frame.w, tab.w)
}

@(test)
new_column_still_grows_in_from_half_width :: proc(t: ^testing.T) {
	m: e.Manager; r: Recorder; niri_fixture(&m, &r)
	defer e.manager_destroy(&m); defer delete(r.actions)
	seed_count = 0
	w := e.discover_window(&m, {id = 30, pid = 70, role = "AXWindow", subrole = "AXStandardWindow", space = 100, display = 10, frame = {100, 100, 440, 288}})
	admitted, _ := e.admit_window(&m, w, {prepare = preparation_accept_seed})
	testing.expect(t, admitted)
	n := layout.find(e.space_by_id(&m, 100).view.root, 30)
	target := layout.scroll_window_frame(&e.space_by_id(&m, 100).view, n, 30, false)
	testing.expect_value(t, seed_count, 1)
	testing.expect(t, seeds[0].w < target.w)
}
