package tests

import e "../src"
import layout "../src/layout"
import "core:testing"

// A server-held window — one WindowServer's table lists but Accessibility does
// not, as a gate-hosted app's window is — is positioned through WindowServer and
// composited by the relay. It must still be first-class in a tiled layout:
// managed despite the generic AXUnknown subrole, and not floated out by its
// can_resize=false (WindowServer places it, never resizes it). Only then do the
// column ops and horizontal scroll reach the hosted copies.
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
	testing.expect(t, !w.floating) // can_resize=false must not float a held window
	testing.expect(t, e.managed(w)) // managed despite the AXUnknown subrole
}

// Regression guard: an ordinary non-resizable window (not server-held) still
// floats and stays unmanaged, so the carve-out stays scoped to hosted windows.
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

// Switching the space to scroll adopts a settled server-held window into the
// column tree, so --expel/--consume/--move-column and horizontal scroll reach it.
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
