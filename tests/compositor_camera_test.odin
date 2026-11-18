package tests

// I-motion: the daemon mirrors the visible scroll space's camera into the
// relay's control file, so the hosted strip pans in step with the daemon's own
// scroll. These cover the pure selection and formatting; the file write and the
// per-frame tick are exercised live.

import mac "../src"
import "core:strconv"
import "core:strings"
import "core:testing"

@(test)
compositor_visible_offset_reads_the_scroll_space :: proc(t: ^testing.T) {
	m: mac.Manager;r: Recorder;niri_fixture(&m, &r)
	defer mac.manager_destroy(&m);defer delete(r.actions)
	m.spaces[0].visible = true
	m.spaces[0].view.scroll.offset = 123.5
	off, ok := mac.compositor_visible_offset(&m)
	testing.expect(t, ok)
	testing.expect_value(t, off, f64(123.5))
}

// While momentum runs the live animated position wins over the settled offset,
// so the relay tracks the daemon's windows instead of snapping to the target.
@(test)
compositor_visible_offset_tracks_momentum :: proc(t: ^testing.T) {
	m: mac.Manager;r: Recorder;niri_fixture(&m, &r)
	defer mac.manager_destroy(&m);defer delete(r.actions)
	m.spaces[0].visible = true
	m.scroll_animate = true
	m.spaces[0].view.scroll.offset = 100
	m.spaces[0].view.scroll.motion.active = true
	m.spaces[0].view.scroll.motion.position = 250
	off, ok := mac.compositor_visible_offset(&m)
	testing.expect(t, ok)
	testing.expect_value(t, off, f64(250))
}

@(test)
compositor_visible_offset_needs_a_visible_scroll_space :: proc(t: ^testing.T) {
	m: mac.Manager;r: Recorder;niri_fixture(&m, &r)
	defer mac.manager_destroy(&m);defer delete(r.actions)
	m.spaces[0].visible = false
	_, ok := mac.compositor_visible_offset(&m)
	testing.expect(t, !ok)
}

// The camera line must parse exactly the way the relay parses it
// (strings.fields + parse_f64 of the first field), whatever %f prints.
@(test)
compositor_camera_text_round_trips :: proc(t: ^testing.T) {
	for v in ([]f64{0, 123.5, -1860, 42.25}) {
		text := mac.compositor_camera_text(v)
		fields := strings.fields(text, context.temp_allocator)
		testing.expect(t, len(fields) == 2)
		parsed, ok := strconv.parse_f64(fields[0])
		testing.expect(t, ok)
		testing.expect_value(t, parsed, v)
		testing.expect_value(t, fields[1], "0")
	}
}
