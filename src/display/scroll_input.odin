package display

// E2 scroll input: a relay-side CoreGraphics event tap turns real scroll
// gestures into camera pans across the strip — the Niri/Hyprland "scroll to move
// between columns" navigation, driven by actual input rather than the control
// file. Opt-in via SHOJI_DISPLAY_SCROLL. The tap needs Input Monitoring (or
// Accessibility) granted to the relay binary; without it CGEventTapCreate
// returns nil and scrolling simply does nothing.
//
// This is the standalone relay's own input. When the full daemon drives the
// compositor it already owns a scroll event tap and scroll model (src/input.odin),
// which would feed the camera instead; this tap is disabled then.

import "base:runtime"

foreign import scroll_cg "system:CoreGraphics.framework"
foreign import scroll_cf "system:CoreFoundation.framework"

Scroll_Tap_Callback :: proc "c" (proxy: rawptr, type: u32, event: rawptr, user: rawptr) -> rawptr

foreign scroll_cg {
	CGEventTapCreate :: proc(location, placement, options: u32, mask: u64, callback: Scroll_Tap_Callback, user: rawptr) -> rawptr ---
	CGEventTapEnable :: proc(tap: rawptr, enabled: bool) ---
	CGEventGetIntegerValueField :: proc(event: rawptr, field: u32) -> i64 ---
}
foreign scroll_cf {
	CFMachPortCreateRunLoopSource :: proc(allocator, port: rawptr, order: int) -> rawptr ---
	CFRunLoopAddSource :: proc(rl, source, mode: rawptr) ---
	CFRunLoopGetMain :: proc() -> rawptr ---
}

CG_EVENT_SCROLL_WHEEL :: 22 // kCGEventScrollWheel
CG_SCROLL_LINE_DELTA_AXIS1 :: 11 // vertical, integer lines (mouse wheel)
CG_SCROLL_LINE_DELTA_AXIS2 :: 12 // horizontal, integer lines
CG_SCROLL_POINT_DELTA_AXIS1 :: 96 // vertical, pixel-precise (trackpad)
CG_SCROLL_POINT_DELTA_AXIS2 :: 97 // horizontal, pixel-precise
HOST_SCROLL_FACTOR :: 1.0 // display points of camera per scroll point (trackpad)
HOST_SCROLL_LINE_FACTOR :: 40.0 // display points per wheel line (mouse)

host_scroll: bool
host_scroll_tap: rawptr
host_scroll_source: rawptr

// Map a scroll event's deltas to a horizontal camera delta. A horizontal wheel
// wins when present, else the vertical wheel drives the strip sideways; the sign
// follows the scroll direction. Pure, so it is unit-tested.
scroll_to_camera_delta :: proc(dx, dy, factor: f64) -> f64 {
	d := dx != 0 ? dx : dy
	return d * factor
}

// Combine the pixel-precise (trackpad) and line (mouse wheel) deltas into one
// camera delta: trackpads populate the point fields, mice only the line fields,
// so take whichever is non-zero, scaled to feel the same. Pure.
scroll_combine :: proc(point_x, point_y, line_x, line_y: f64) -> f64 {
	if point_x != 0 || point_y != 0 {
		return scroll_to_camera_delta(point_x, point_y, HOST_SCROLL_FACTOR)
	}
	return scroll_to_camera_delta(line_x, line_y, HOST_SCROLL_LINE_FACTOR)
}

// Keep the camera within the strip's bounds: the scene maps screen_x =
// world_x + camera_x, so the left end shows at camera_x = 0 and the right end at
// camera_x = display_w - content_width. When the whole strip fits the display
// there is nothing to scroll, so the camera stays home. Pure, so it is
// unit-tested.
scroll_clamp_x :: proc(x, content_width, display_w: f64) -> f64 {
	if content_width <= display_w {return 0}
	lo := display_w - content_width // negative: shows the right end
	return clamp(x, lo, 0)
}

// The tap callback (runs on the main run loop, in step with the host loop, so it
// shares the camera with host_sync without locking). It pans immediately — no
// animation — so the strip tracks the gesture, and consumes the event so the
// navigation owns the scroll.
host_scroll_callback :: proc "c" (proxy: rawptr, type: u32, event: rawptr, user: rawptr) -> rawptr {
	context = runtime.default_context()
	py := f64(CGEventGetIntegerValueField(event, CG_SCROLL_POINT_DELTA_AXIS1))
	px := f64(CGEventGetIntegerValueField(event, CG_SCROLL_POINT_DELTA_AXIS2))
	ly := f64(CGEventGetIntegerValueField(event, CG_SCROLL_LINE_DELTA_AXIS1))
	lx := f64(CGEventGetIntegerValueField(event, CG_SCROLL_LINE_DELTA_AXIS2))
	delta := scroll_combine(px, py, lx, ly)
	x := scroll_clamp_x(host_camera_x + delta, host_content_width, host_display.w)
	host_camera_apply(x, host_camera_y, false, 0)
	return nil
}

// Create the scroll tap and add it to the main run loop (the host loop). Returns
// false and logs when the tap is unavailable (no Input Monitoring grant).
host_scroll_start :: proc() -> bool {
	mask := u64(1) << u64(CG_EVENT_SCROLL_WHEEL)
	host_scroll_tap = CGEventTapCreate(1, 0, 0, mask, host_scroll_callback, nil)
	if host_scroll_tap == nil {
		write_line("display: scroll tap unavailable (grant Input Monitoring to the relay)\n")
		return false
	}
	host_scroll_source = CFMachPortCreateRunLoopSource(nil, host_scroll_tap, 0)
	if host_scroll_source == nil {return false}
	CFRunLoopAddSource(CFRunLoopGetMain(), host_scroll_source, host_run_loop_mode())
	CGEventTapEnable(host_scroll_tap, true)
	write_line("display: scroll tap active\n")
	return true
}
