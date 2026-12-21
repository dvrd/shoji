package display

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

CG_EVENT_SCROLL_WHEEL :: 22
CG_SCROLL_LINE_DELTA_AXIS1 :: 11
CG_SCROLL_LINE_DELTA_AXIS2 :: 12
CG_SCROLL_POINT_DELTA_AXIS1 :: 96
CG_SCROLL_POINT_DELTA_AXIS2 :: 97
HOST_SCROLL_FACTOR :: 1.0
HOST_SCROLL_LINE_FACTOR :: 40.0

host_scroll: bool
host_scroll_tap: rawptr
host_scroll_source: rawptr

scroll_to_camera_delta :: proc(dx, dy, factor: f64) -> f64 {
	d := dx != 0 ? dx : dy
	return d * factor
}

scroll_combine :: proc(point_x, point_y, line_x, line_y: f64) -> f64 {
	if point_x != 0 || point_y != 0 {
		return scroll_to_camera_delta(point_x, point_y, HOST_SCROLL_FACTOR)
	}
	return scroll_to_camera_delta(line_x, line_y, HOST_SCROLL_LINE_FACTOR)
}

scroll_clamp_x :: proc(x, content_width, display_w: f64) -> f64 {
	if content_width <= display_w {return 0}
	lo := display_w - content_width
	return clamp(x, lo, 0)
}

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
