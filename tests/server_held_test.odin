package tests

import e "../src"
import layout "../src/layout"
import "core:testing"

@(test)
server_held_window_is_managed_not_floated :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	w := e.discover_window(
		&m,
		{
			id = 30,
			pid = 7,
			app = "held",
			role = "AXWindow",
			subrole = "AXUnknown",
			space = 100,
			frame = {20, 20, 420, 332},
			ordered_in = true,
			root_window = true,
			can_move = true,
			can_resize = false,
			server_held = true,
		},
	)
	testing.expect(t, w != nil)
	testing.expect(t, !w.floating)
	testing.expect(t, e.managed(w))
}

@(test)
ordinary_fixed_size_window_still_floats :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	w := e.discover_window(
		&m,
		{
			id = 31,
			pid = 8,
			app = "panel",
			role = "AXWindow",
			subrole = "AXStandardWindow",
			space = 100,
			frame = {20, 20, 420, 332},
			ordered_in = true,
			root_window = true,
			can_resize = false,
		},
	)
	testing.expect(t, w.floating)
	testing.expect(t, !e.managed(w))
}

@(test)
scroll_layout_adopts_a_server_held_window :: proc(t: ^testing.T) {
	m: e.Manager;r: Recorder;fixture(&m, &r)
	defer e.manager_destroy(&m);defer delete(r.actions)
	s := e.space_by_id(&m, 100)
	w := e.discover_window(
		&m,
		{
			id = 30,
			pid = 7,
			app = "held",
			role = "AXWindow",
			subrole = "AXUnknown",
			space = 100,
			frame = {20, 20, 420, 332},
			ordered_in = true,
			root_window = true,
			can_move = true,
			can_resize = false,
			server_held = true,
		},
	)
	e.admit_window(&m, w)
	e.set_layout(&m, s, .Scroll)
	testing.expect(t, layout.find(s.view.root, w.id) != nil)
}
