package main

import display "../../../../src/display"
import "base:intrinsics"
import "core:fmt"
import "core:os"
import objc "core:sys/darwin/Foundation"
import "core:sys/posix"

@(objc_class = "NSApplication")
Application :: struct {using _: objc.Object}

@(objc_class = "NSWindow")
Window :: struct {using _: objc.Object}

@(objc_class = "NSColor")
Color :: struct {using _: objc.Object}

@(objc_class = "CALayer")
Layer :: struct {using _: objc.Object}

@(objc_class = "NSScreen")
Screen :: struct {using _: objc.Object}

@(objc_class = "CAContext")
Context :: struct {using _: objc.Object}

Rect :: struct {x, y, w, h: f64}
Point :: struct {x, y: f64}

MOVE_X :: 40
MOVE_Y :: 30

// Move the window and return its frame the way the wire carries it:
// top-left origin in global display space.
move_window :: proc(window: ^objc.Object) -> (x, y, w, h: i32, ok: bool) {
	screens := intrinsics.objc_send(^objc.Object, Screen, "screens")
	if screens == nil || intrinsics.objc_send(int, screens, "count") == 0 {return}
	primary := intrinsics.objc_send(^objc.Object, screens, "objectAtIndex:", uint(0))
	screen := intrinsics.objc_send(Rect, primary, "frame")
	before := intrinsics.objc_send(Rect, window, "frame")
	intrinsics.objc_send(nil, window, "setFrameOrigin:", Point{before.x + MOVE_X, before.y + MOVE_Y})
	for _ in 0 ..< 20 {
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true)
	}
	frame := intrinsics.objc_send(Rect, window, "frame")
	if frame.x != before.x + MOVE_X || frame.y != before.y + MOVE_Y {return}
	return i32(frame.x), i32(screen.h - frame.y - frame.h), i32(frame.w), i32(frame.h), true
}

foreign import cocoa "system:Cocoa.framework"
foreign import quartz "system:QuartzCore.framework"
foreign import cf "system:CoreFoundation.framework"
foreign import system "system:System"

@(default_calling_convention = "c")
foreign quartz {
	CACurrentMediaTime :: proc() -> f64 ---
}

foreign cocoa {
	NSApplicationLoad :: proc "c" () -> bool ---
}

@(default_calling_convention = "c")
foreign system {
	@(link_name = "bootstrap_look_up2")
	bootstrap_look_up2 :: proc(bp: u32, name: cstring, sp: ^u32, pid: i32, flags: u64) -> i32 ---
}

@(default_calling_convention = "c")
foreign cf {
	CFRunLoopRunInMode :: proc(mode: rawptr, seconds: f64, return_after_source: bool) -> i32 ---
	kCFRunLoopDefaultMode: rawptr
}

CONTENT_X :: 220
CONTENT_Y :: 180
CONTENT_W :: 440
CONTENT_H :: 260

make_window :: proc() -> ^objc.Object {
	app := intrinsics.objc_send(^objc.Object, Application, "sharedApplication")
	intrinsics.objc_send(bool, app, "setActivationPolicy:", int(0))
	intrinsics.objc_send(nil, app, "finishLaunching")
	window := intrinsics.objc_send(^objc.Object, Window, "alloc")
	window = intrinsics.objc_send(
		^objc.Object,
		window,
		"initWithContentRect:styleMask:backing:defer:",
		Rect{CONTENT_X, CONTENT_Y, CONTENT_W, CONTENT_H},
		uint(15),
		uint(2),
		bool(false),
	)
	intrinsics.objc_send(nil, window, "setReleasedWhenClosed:", bool(false))
	paint_mark(window)
	intrinsics.objc_send(nil, window, "orderFrontRegardless")
	return window
}

// Green field and a black square. Shoji's host window paints blue only.
paint_mark :: proc(window: ^objc.Object) {
	view := intrinsics.objc_send(^objc.Object, window, "contentView")
	if view == nil {return}
	intrinsics.objc_send(nil, view, "setWantsLayer:", bool(true))
	layer := intrinsics.objc_send(^objc.Object, view, "layer")
	if layer == nil {return}
	green := intrinsics.objc_send(
		^objc.Object, Color, "colorWithCalibratedRed:green:blue:alpha:",
		f64(0.10), f64(0.78), f64(0.18), f64(1),
	)
	intrinsics.objc_send(nil, layer, "setBackgroundColor:", intrinsics.objc_send(rawptr, green, "CGColor"))
	mark := intrinsics.objc_send(^objc.Object, Layer, "layer")
	if mark == nil {return}
	black := intrinsics.objc_send(
		^objc.Object, Color, "colorWithCalibratedRed:green:blue:alpha:",
		f64(0), f64(0), f64(0), f64(1),
	)
	intrinsics.objc_send(nil, mark, "setBackgroundColor:", intrinsics.objc_send(rawptr, black, "CGColor"))
	intrinsics.objc_send(nil, mark, "setFrame:", Rect{30, 40, 120, 140})
	intrinsics.objc_send(nil, layer, "addSublayer:", mark)
}

context_ids :: proc(out: []u32) -> int {
	all := intrinsics.objc_send(^objc.Object, Context, "allContexts")
	if all == nil {return 0}
	count := intrinsics.objc_send(int, all, "count")
	n := 0
	for i in 0 ..< count {
		if n >= len(out) {break}
		item := intrinsics.objc_send(^objc.Object, all, "objectAtIndex:", uint(i))
		if item == nil {continue}
		id := intrinsics.objc_send(u32, item, "contextId")
		if id == 0 {continue}
		out[n] = id
		n += 1
	}
	return n
}

// The new context created for this window. The last new id is the one whose
// pixels the earlier host experiment showed.
app_context_id :: proc(before: []u32, after: []u32) -> u32 {
	found: u32
	for id in after {
		seen := false
		for old in before {
			if old == id {seen = true; break}
		}
		if !seen {found = id}
	}
	return found
}

hold_seconds :: proc() -> int {
	buf: [32]u8
	value, err := os.lookup_env_buf(buf[:], "SHOJI_DISPLAY_HOLD")
	if err != nil || len(value) == 0 {return 0}
	n := 0
	for ch in value {
		if ch < '0' || ch > '9' {break}
		n = n * 10 + int(ch - '0')
		if n > 30 {return 30}
	}
	return n
}

lookup_active :: proc() -> (port: u32, ok: bool) {
	// Same symbol and arguments SkyLight uses. The launch dylib interposes
	// this call. fed > 0 is SkyLight's own traffic, not this lookup.
	code := bootstrap_look_up2(0, "com.apple.windowserver.active", &port, 0, 8)
	return port, code == 0 && port != 0
}

main :: proc() {
	port, looked := lookup_active()
	connection, hello_pid, hello_ok := display.hello(port)
	// Hello before any NSWindow, on the Shoji send right.
	if !looked || !hello_ok || connection == 0 || hello_pid != u32(posix.getpid()) {
		fmt.eprintln("display guest: SkyLight name did not land on Shoji")
		os.exit(1)
	}

	NSApplicationLoad()
	_ = CACurrentMediaTime()
	before: [8]u32
	before_count := context_ids(before[:])
	window := make_window()
	if window == nil {
		fmt.eprintln("display guest: no window")
		os.exit(1)
	}
	defer intrinsics.objc_send(nil, window, "close")
	for _ in 0 ..< 40 {
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true)
	}
	after: [8]u32
	after_count := context_ids(after[:])
	app_context := app_context_id(before[:before_count], after[:after_count])
	line: [64]u8
	written := fmt.bprintf(line[:], "app_context: %d\n", app_context)
	if len(written) > 0 {
		_, _ = os.write(os.stdout, transmute([]u8)written)
	}
	ws_window := u32(intrinsics.objc_send(int, window, "windowNumber"))

	// The move goes to the render server as an SLSTxn. Shoji never gets a
	// control message for it, so a matching frame came off the wire.
	want_x, want_y, want_w, want_h, moved := move_window(window)
	wire_x, wire_y, wire_w, wire_h, wire_flags, transactions, wire_status, wire_ok := display.wire(
		port, connection, ws_window,
	)
	wire_want := display.WIRE_PLACED | display.WIRE_SHAPED | display.WIRE_VISIBLE | display.WIRE_ORDERED
	fmt.printf(
		"{{\"wire\":[%d,%d,%d,%d],\"appkit\":[%d,%d,%d,%d],\"wire_flags\":%d,\"transactions\":%d}}\n",
		wire_x, wire_y, wire_w, wire_h, want_x, want_y, want_w, want_h, wire_flags, transactions,
	)

	// Shoji answers a hit from that same table, by WindowServer window id.
	hit, hit_status, hit_ok := display.hit(port, connection, wire_x + wire_w / 2, wire_y + wire_h / 2)
	outside, outside_status, outside_ok := display.hit(port, connection, wire_x - 10, wire_y - 10)
	fed, _, shown, status_code, status_ok := display.server_status(port, connection)
	fmt.printf(
		"{{\"connection\":%d,\"hit\":%d,\"outside\":%d,\"fed\":%d,\"shown\":%d,\"ws_window\":%d}}\n",
		connection, hit, outside, fed, shown, ws_window,
	)

	passed :=
		ws_window != 0 &&
		moved && wire_ok && wire_status == 0 && transactions >= 1 &&
		wire_flags & wire_want == wire_want &&
		wire_x == want_x && wire_y == want_y && wire_w == want_w && wire_h == want_h &&
		hit_ok && hit_status == 0 && hit == ws_window &&
		outside_ok && outside_status == 0 && outside == 0 &&
		status_ok && status_code == 0 && fed > 0 && shown >= 1
	if !passed {
		fmt.eprintln(
			"display guest: wire", moved, wire_ok, wire_status,
			"hit", hit_ok, hit_status, "outside", outside_ok, outside_status,
			"status", status_ok, status_code,
		)
		os.exit(1)
	}
	hold := hold_seconds()
	for _ in 0 ..< hold * 50 {
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true)
	}
}
