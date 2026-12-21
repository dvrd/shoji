package display

import txn "../txn"
import "base:intrinsics"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import objc "core:sys/darwin/Foundation"

@(objc_class = "NSApplication")
Host_Application :: struct {using _: objc.Object}

@(objc_class = "NSWindow")
Host_Window :: struct {using _: objc.Object}

@(objc_class = "NSColor")
Host_Color :: struct {using _: objc.Object}

@(objc_class = "CALayer")
Host_Layer :: struct {using _: objc.Object}

@(objc_class = "CALayerHost")
Host_Layer_Host :: struct {using _: objc.Object}

@(objc_class = "CATransaction")
Host_Transaction :: struct {using _: objc.Object}

@(objc_class = "NSAutoreleasePool")
Host_Pool :: struct {using _: objc.Object}

@(objc_class = "NSNumber")
Host_Number :: struct {using _: objc.Object}

@(objc_class = "NSString")
Host_String :: struct {using _: objc.Object}

Host_Rect :: struct {x, y, w, h: f64}
Host_Point :: struct {x, y: f64}

foreign import cocoa "system:Cocoa.framework"
foreign import quartz "system:QuartzCore.framework"
foreign import cg "system:CoreGraphics.framework"
foreign import cf "system:CoreFoundation.framework"

foreign cocoa {
	NSApplicationLoad :: proc "c" () -> bool ---
}

@(default_calling_convention = "c")
foreign quartz {
	CACurrentMediaTime :: proc() -> f64 ---
}

Display_Bounds :: struct {x, y, w, h: f64}

@(default_calling_convention = "c")
foreign cg {
	CGMainDisplayID :: proc() -> u32 ---
	CGDisplayBounds :: proc(display: u32) -> Display_Bounds ---
}

@(default_calling_convention = "c")
foreign cf {
	CFRunLoopRunInMode :: proc(mode: rawptr, seconds: f64, return_after_source: bool) -> i32 ---
}

HOST_RED :: 0.08
HOST_GREEN :: 0.12
HOST_BLUE :: 0.45

HOST_VIEW_W :: 960.0

HOST_FULL_DISPLAY :: true

host_scene_scale :: proc "contextless" () -> f64 {
	if HOST_FULL_DISPLAY {return 1.0}
	return HOST_VIEW_W / host_display.w
}

Host_Slot :: struct {
	place: txn.Wire_Layer,
	layer: ^objc.Object,
}

host_window_obj: ^objc.Object
host_frame_rect: Host_Rect
host_scene_obj: ^objc.Object
host_display: Display_Bounds
host_slots: [CAP]Host_Slot
host_slot_count: int

host_offset_x: f64
host_offset_y: f64
host_camera_x: f64
host_camera_y: f64
host_scale_cur: f64 = 1
host_content_width: f64
host_overview: bool
host_level: int = 3
HOST_CAMERA_DURATION :: 0.28
HOST_OVERVIEW_MARGIN :: 0.9

host_strip: bool
host_cols: [CAP]Host_Rect
host_col_count: int
host_focused_col: int = -1
HOST_STRIP_GAP :: 40.0

host_camera_path :: proc() -> string {
	return fmt.tprintf("/tmp/shoji-display-camera_%d", os.get_uid())
}

strip_layout :: proc(widths: []f64, gap: f64, xs: []f64) -> (content_width: f64) {
	running: f64 = 0
	for w, i in widths {
		if i < len(xs) {xs[i] = running}
		running += w + gap
	}
	if len(widths) > 0 {running -= gap}
	return running
}

focus_camera_x :: proc(col_x, col_w, display_w: f64) -> f64 {
	return display_w / 2 - (col_x + col_w / 2)
}

overview_scale :: proc(content_width, display_w: f64) -> f64 {
	if content_width <= 0 {return 1}
	return min(1, HOST_OVERVIEW_MARGIN * display_w / content_width)
}

overview_translate_x :: proc(content_width, scale, display_w: f64) -> f64 {
	return (display_w - scale * content_width) / 2
}
overview_translate_y :: proc(scale, display_h: f64) -> f64 {
	return (display_h / 2) * (1 - scale)
}

host_set_keypath :: proc(path: cstring, value: f64) {
	n := intrinsics.objc_send(^objc.Object, Host_Number, "numberWithDouble:", value)
	p := intrinsics.objc_send(^objc.Object, Host_String, "stringWithUTF8String:", path)
	if n != nil && p != nil {intrinsics.objc_send(nil, host_scene_obj, "setValue:forKeyPath:", n, p)}
}

host_view_apply :: proc(scale, tx, ty: f64, animate: bool, duration: f64) {
	if host_scene_obj == nil {return}
	intrinsics.objc_send(nil, Host_Transaction, "begin")
	intrinsics.objc_send(nil, Host_Transaction, "setDisableActions:", bool(!animate))
	if animate {
		intrinsics.objc_send(nil, Host_Transaction, "setAnimationDuration:", duration)
	}
	host_set_keypath("transform.scale", scale)
	host_set_keypath("transform.translation.x", tx)
	host_set_keypath("transform.translation.y", ty)
	intrinsics.objc_send(nil, Host_Transaction, "commit")
	host_scale_cur = scale
	host_camera_x = tx
	host_camera_y = ty
}

host_camera_apply :: proc(x, y: f64, animate: bool, duration: f64) {
	host_view_apply(host_scale_cur, x, y, animate, duration)
}

host_enter_overview :: proc() {
	if host_overview || host_content_width <= 0 {return}
	s := overview_scale(host_content_width, host_display.w)
	host_overview = true
	host_focused_col = -1
	host_view_apply(
		s,
		overview_translate_x(host_content_width, s, host_display.w),
		overview_translate_y(s, host_display.h),
		true,
		HOST_CAMERA_DURATION,
	)
}

host_focus_column :: proc(n: int) {
	if n < 0 || n >= host_col_count {return}
	if !host_overview && n == host_focused_col {return}
	c := host_cols[n]
	host_overview = false
	host_focused_col = n
	host_view_apply(1, focus_camera_x(c.x, c.w, host_display.w), 0, true, HOST_CAMERA_DURATION)
}

host_camera_parse :: proc(text: string) -> (x, y: f64, ok: bool) {
	fields := strings.fields(text, context.temp_allocator)
	if len(fields) < 2 {return 0, 0, false}
	px, okx := strconv.parse_f64(fields[0])
	py, oky := strconv.parse_f64(fields[1])
	if !okx || !oky {return 0, 0, false}
	return px, py, true
}

host_focus_parse :: proc(text: string) -> (n: int, ok: bool) {
	fields := strings.fields(text, context.temp_allocator)
	if len(fields) == 1 {return strconv.parse_int(fields[0])}
	if len(fields) == 2 && fields[0] == "col" {return strconv.parse_int(fields[1])}
	return 0, false
}

host_camera_poll :: proc() {
	buf: [128]u8
	fd, oerr := os.open(host_camera_path())
	if oerr != nil {return}
	defer os.close(fd)
	count, rerr := os.read(fd, buf[:])
	if rerr != nil || count <= 0 {return}
	text := string(buf[:count])
	if strings.trim_space(text) == "overview" {
		host_enter_overview()
		return
	}
	if n, ok := host_focus_parse(text); ok {
		host_focus_column(n)
		return
	}
	x, y, ok := host_camera_parse(text)
	if !ok {return}
	if x == host_camera_x && y == host_camera_y {return}
	host_focused_col = -1
	host_camera_apply(x, y, true, HOST_CAMERA_DURATION)
}

read_env_f64 :: proc(key: string) -> f64 {
	buf: [64]u8
	value := os.get_env_buf(buf[:], key)
	if value == "" {return 0}
	parsed, ok := strconv.parse_f64(value)
	if !ok {return 0}
	return parsed
}

read_env_int :: proc(key: string) -> (value: int, ok: bool) {
	buf: [64]u8
	s := os.get_env_buf(buf[:], key)
	if s == "" {return 0, false}
	return strconv.parse_int(s)
}

cg_color :: proc(red, green, blue: f64) -> rawptr {
	color := intrinsics.objc_send(
		^objc.Object,
		Host_Color,
		"colorWithCalibratedRed:green:blue:alpha:",
		red, green, blue, f64(1),
	)
	if color == nil {return nil}
	return intrinsics.objc_send(rawptr, color, "CGColor")
}

open_host_window :: proc() -> bool {
	_ = CACurrentMediaTime()
	if !NSApplicationLoad() {return false}
	host_offset_x = read_env_f64("SHOJI_DISPLAY_OFFSET_X")
	host_offset_y = read_env_f64("SHOJI_DISPLAY_OFFSET_Y")
	if lvl, ok := read_env_int("SHOJI_DISPLAY_LEVEL"); ok {host_level = lvl}
	strip_buf: [64]u8
	host_strip = os.get_env_buf(strip_buf[:], "SHOJI_DISPLAY_STRIP") != ""
	scroll_buf: [64]u8
	host_scroll = os.get_env_buf(scroll_buf[:], "SHOJI_DISPLAY_SCROLL") != ""
	host_display = CGDisplayBounds(CGMainDisplayID())
	if host_display.w <= 0 || host_display.h <= 0 {return false}
	app := intrinsics.objc_send(^objc.Object, Host_Application, "sharedApplication")
	if app == nil {return false}
	intrinsics.objc_send(bool, app, "setActivationPolicy:", int(0))
	intrinsics.objc_send(nil, app, "finishLaunching")

	style := uint(7)
	if HOST_FULL_DISPLAY {style = uint(0)}
	window := intrinsics.objc_send(^objc.Object, Host_Window, "alloc")
	window = intrinsics.objc_send(
		^objc.Object,
		window,
		"initWithContentRect:styleMask:backing:defer:",
		host_content(),
		style,
		uint(2),
		bool(false),
	)
	if window == nil {return false}
	if HOST_FULL_DISPLAY {
		intrinsics.objc_send(nil, window, "setCollectionBehavior:", uint(1 | 1 << 4 | 1 << 9))
		intrinsics.objc_send(nil, window, "setIgnoresMouseEvents:", bool(true))
	}
	host_frame_rect = intrinsics.objc_send(Host_Rect, window, "frameRectForContentRect:", host_content())
	intrinsics.objc_send(nil, window, "setReleasedWhenClosed:", bool(false))
	title := intrinsics.objc_send(^objc.Object, Host_String, "stringWithUTF8String:", cstring("shoji-host"))
	if title != nil {
		intrinsics.objc_send(nil, window, "setTitle:", title)
	}

	view := intrinsics.objc_send(^objc.Object, window, "contentView")
	if view == nil {return false}
	intrinsics.objc_send(nil, view, "setWantsLayer:", bool(true))
	backing := intrinsics.objc_send(^objc.Object, view, "layer")
	if backing == nil {return false}
	intrinsics.objc_send(nil, backing, "setBackgroundColor:", cg_color(HOST_RED, HOST_GREEN, HOST_BLUE))

	if HOST_FULL_DISPLAY {
		intrinsics.objc_send(nil, window, "setLevel:", host_level)
	}
	intrinsics.objc_send(nil, window, "setFrame:display:", host_frame_rect, bool(true))
	intrinsics.objc_send(nil, window, "orderFrontRegardless")
	intrinsics.objc_send(nil, app, "activateIgnoringOtherApps:", bool(true))
	intrinsics.objc_send(nil, window, "setFrame:display:", host_frame_rect, bool(true))

	host_window_obj = window
	scene := intrinsics.objc_send(^objc.Object, Host_Layer, "layer")
	path := intrinsics.objc_send(^objc.Object, Host_String, "stringWithUTF8String:", cstring("transform.scale"))
	scale := intrinsics.objc_send(^objc.Object, Host_Number, "numberWithDouble:", host_scene_scale())
	if scene == nil || path == nil || scale == nil {return false}
	intrinsics.objc_send(nil, scene, "setAnchorPoint:", Host_Point{0, 0})
	intrinsics.objc_send(nil, scene, "setBounds:", Host_Rect{0, 0, host_display.w, host_display.h})
	intrinsics.objc_send(nil, scene, "setPosition:", Host_Point{0, 0})
	intrinsics.objc_send(nil, scene, "setValue:forKeyPath:", scale, path)
	intrinsics.objc_send(nil, backing, "setMasksToBounds:", bool(true))
	intrinsics.objc_send(nil, backing, "addSublayer:", scene)
	host_scene_obj = scene
	host_scale_cur = host_scene_scale()
	host_camera_apply(host_offset_x, host_offset_y, false, 0)
	if host_scroll {host_scroll_start()}
	return true
}

write_line :: proc(text: string) {
	if len(text) == 0 {return}
	_, _ = os.write(os.stdout, transmute([]u8)text)
}

host_content :: proc() -> Host_Rect {
	if HOST_FULL_DISPLAY {
		return Host_Rect{host_display.x, host_display.y, host_display.w, host_display.h}
	}
	height := HOST_VIEW_W * host_display.h / host_display.w
	return Host_Rect{host_display.w - HOST_VIEW_W - 40, 200, HOST_VIEW_W, height}
}

new_layer_host :: proc() -> ^objc.Object {
	host := intrinsics.objc_send(^objc.Object, Host_Layer_Host, "layer")
	if host == nil {
		host = intrinsics.objc_send(^objc.Object, Host_Layer_Host, "alloc")
		host = intrinsics.objc_send(^objc.Object, host, "init")
	}
	return host
}

host_sync :: proc(endpoint: ^Endpoint) -> (changed: bool) {
	if host_scene_obj == nil {return}
	layers: [CAP]txn.Wire_Layer
	sync.mutex_lock(&endpoint.wire_mu)
	count := txn.wire_layers(
		&endpoint.wire, i32(host_display.x), i32(host_display.y), i32(host_display.h), layers[:],
	)
	sync.mutex_unlock(&endpoint.wire_mu)

	changed = count != host_slot_count
	for place, index in layers[:count] {
		if changed {break}
		changed = host_slots[index].place != place
	}
	if !changed {return}

	intrinsics.objc_send(nil, Host_Transaction, "begin")
	intrinsics.objc_send(nil, Host_Transaction, "setDisableActions:", bool(!host_strip))
	if host_strip {
		intrinsics.objc_send(nil, Host_Transaction, "setAnimationDuration:", f64(HOST_CAMERA_DURATION))
	}
	next: [CAP]Host_Slot
	kept := 0

	strip_x: [CAP]f64
	if host_strip {
		widths: [CAP]f64
		for place, index in layers[:count] {widths[index] = f64(place.w)}
		host_content_width = strip_layout(widths[:count], HOST_STRIP_GAP, strip_x[:count])
		host_col_count = count
	}

	for place, index in layers[:count] {
		slot := Host_Slot{place = place}
		bound: u32
		for &old in host_slots[:host_slot_count] {
			if old.layer == nil || old.place.window != place.window {continue}
			slot.layer, bound = old.layer, old.place.ctx
			old.layer = nil
		}
		is_new := false
		if slot.layer == nil {
			slot.layer = new_layer_host()
			if slot.layer == nil {continue}
			intrinsics.objc_send(nil, host_scene_obj, "addSublayer:", slot.layer)
			is_new = true
		}
		if bound != place.ctx {
			intrinsics.objc_send(nil, slot.layer, "setContextId:", place.ctx)
			write_line(fmt.tprintf("hosted_context: %d\n", place.ctx))
		}
		frame := Host_Rect{f64(place.x), f64(place.y), f64(place.w), f64(place.h)}
		if host_strip {
			frame.x = strip_x[index]
			frame.y = (host_display.h - f64(place.h)) / 2
			host_cols[index] = frame
		}
		if host_strip && is_new {
			intrinsics.objc_send(nil, Host_Transaction, "begin")
			intrinsics.objc_send(nil, Host_Transaction, "setDisableActions:", bool(true))
			intrinsics.objc_send(nil, slot.layer, "setFrame:", frame)
			intrinsics.objc_send(nil, slot.layer, "setOpacity:", f32(0))
			intrinsics.objc_send(nil, Host_Transaction, "commit")
			intrinsics.objc_send(nil, slot.layer, "setOpacity:", f32(1))
		} else {
			intrinsics.objc_send(nil, slot.layer, "setFrame:", frame)
		}
		intrinsics.objc_send(nil, slot.layer, "setZPosition:", f64(index))
		write_line(
			fmt.tprintf(
				"host_layer: window %d context %d at %d %d size %d %d z %d\n",
				place.window, place.ctx, place.x, place.y, place.w, place.h, index,
			),
		)
		next[kept] = slot
		kept += 1
	}
	for old in host_slots[:host_slot_count] {
		if old.layer == nil {continue}
		intrinsics.objc_send(nil, old.layer, "removeFromSuperlayer")
		write_line(fmt.tprintf("host_layer: window %d removed\n", old.place.window))
	}
	intrinsics.objc_send(nil, Host_Transaction, "commit")
	host_slots = next
	host_slot_count = kept
	free_all(context.temp_allocator)
	return true
}

host_run_loop_mode :: proc() -> rawptr {
	RTLD_DEFAULT :: ~uintptr(1)
	symbol := mach_dlsym(rawptr(RTLD_DEFAULT), "kCFRunLoopDefaultMode")
	if symbol == nil {return nil}
	return (^rawptr)(symbol)^
}

host_until_quit :: proc(endpoint: ^Endpoint) {
	mode := host_run_loop_mode()
	if mode == nil {return}
	described := false
	for !endpoint.quit {
		pool := intrinsics.objc_send(^Host_Pool, Host_Pool, "new")
		defer intrinsics.objc_send(nil, pool, "drain")
		CFRunLoopRunInMode(mode, 0.05, true)
		if host_window_obj == nil {continue}
		host_camera_poll()
		intrinsics.objc_send(nil, host_window_obj, "setFrame:display:", host_frame_rect, bool(true))
		if !host_sync(endpoint) || host_slot_count == 0 {continue}
		intrinsics.objc_send(nil, host_window_obj, "orderFrontRegardless")
		if described {continue}
		CFRunLoopRunInMode(mode, 0.05, true)
		number := u32(intrinsics.objc_send(int, host_window_obj, "windowNumber"))
		display := CGMainDisplayID()
		bounds := host_display
		write_line(fmt.tprintf("host_window: %d\n", number))
		write_line(fmt.tprintf("host_scale: %.4f\n", host_scene_scale()))
		write_line(fmt.tprintf("display_id: %d\n", display))
		write_line(fmt.tprintf("display_bounds: %v %v %v %v\n", bounds.x, bounds.y, bounds.w, bounds.h))
		write_line("path: CALayerHost.contextId = SetWindowLayerContext context at offset 0x24; [NSWindow orderFrontRegardless]\n")
		write_line("path: does not call beginExternalUpdate: or finishExternalUpdate:\n")
		described = true
	}
}
