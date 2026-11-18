package display

import txn "../txn"
import "base:intrinsics"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import objc "core:sys/darwin/Foundation"

// The host window is an ordinary NSWindow. WindowServer draws it. Each app
// window's pixels arrive by setting a CALayerHost's contextId to the id from
// that window's SetWindowLayerContext. Where the layer sits, and above which
// others, is what the app's transactions said. This file does not call
// beginExternalUpdate: or finishExternalUpdate:.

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

// Four f64s, same layout as CGRect. The guest log quotes this rect.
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

// Shoji's own paint. The guest mark is a green field with a black square,
// so a capture of only this blue is not the guest.
HOST_RED :: 0.08
HOST_GREEN :: 0.12
HOST_BLUE :: 0.45

// The host view is the whole main display, scaled down to this width. The
// scene layer inside it is the display's size in points, so a layer's frame
// is the window's frame.
HOST_VIEW_W :: 960.0

// I2: when true, the host is a borderless window covering the whole display at
// 1:1, so each hosted window sits at its true position and size. When false,
// the host is the small scaled preview used for the first relay bring-up.
HOST_FULL_DISPLAY :: true

// The scene's transform.scale: 1.0 at full display, else the preview shrink.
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

// E2 camera: the whole hosted world scrolls as one. Every copy is a sublayer of
// the scene container, so the camera is the scene's own translation — one value
// CoreAnimation interpolates on the display link, so panning is GPU-smooth and
// independent of how often the host loop ticks. The copies keep their absolute
// positions; moving the camera moves all of them together, Niri/Hyprland-style.
//
// SHOJI_DISPLAY_OFFSET_X / _Y seed the camera's starting position (the old I4
// static offset). At runtime the target is read from a control file
// (host_camera_path) each loop tick, so a scroll can be scripted or, later,
// driven by the daemon's scroll model.
host_offset_x: f64
host_offset_y: f64
host_camera_x: f64 // the camera position (scene translation) last committed
host_camera_y: f64
host_scale_cur: f64 = 1 // the scene scale last committed; see E2 overview
host_content_width: f64 // the strip's total content width, from the last sync
host_overview: bool // true while zoomed out to show the whole strip
host_level: int = 3 // window level of the host surface; see SHOJI_DISPLAY_LEVEL
HOST_CAMERA_DURATION :: 0.28 // seconds for a camera move to settle
HOST_OVERVIEW_MARGIN :: 0.9 // overview fits the strip into this fraction of width

// E2 strip layout (SHOJI_DISPLAY_STRIP): instead of mirroring each app's own
// position, the compositor lays the copies out side by side as a horizontal
// strip of columns, vertically centred, and the camera scrolls across them —
// the Niri/Hyprland scrollable-strip model. host_cols holds each column's laid
// rect (in scene points) so a focus can centre it. Gated: the default still
// mirrors app positions, which is what I5's click-through input routing needs.
host_strip: bool
host_cols: [CAP]Host_Rect
host_col_count: int
host_focused_col: int = -1 // last column focused, so a steady file does not re-glide
HOST_STRIP_GAP :: 40.0

host_camera_path :: proc() -> string {
	return fmt.tprintf("/tmp/shoji-display-camera_%d", os.get_uid())
}

// Lay `widths` left to right separated by `gap`, writing each column's left
// edge into xs; return the strip's total content width (no trailing gap). Pure.
strip_layout :: proc(widths: []f64, gap: f64, xs: []f64) -> (content_width: f64) {
	running: f64 = 0
	for w, i in widths {
		if i < len(xs) {xs[i] = running}
		running += w + gap
	}
	if len(widths) > 0 {running -= gap}
	return running
}

// The camera x that centres a column (left `col_x`, width `col_w`) on a display
// of width `display_w` at scale 1. The scene maps world->screen by scale*world +
// translation, so at scale 1 the centring translation is display_w/2 - centre.
// Pure.
focus_camera_x :: proc(col_x, col_w, display_w: f64) -> f64 {
	return display_w / 2 - (col_x + col_w / 2)
}

// The scene scale that fits a strip of `content_width` into `display_w` (never
// magnifying past 1), leaving a HOST_OVERVIEW_MARGIN border. Pure.
overview_scale :: proc(content_width, display_w: f64) -> f64 {
	if content_width <= 0 {return 1}
	return min(1, HOST_OVERVIEW_MARGIN * display_w / content_width)
}

// The scene translation that centres a strip of `content_width`, scaled by
// `scale`, on a display of `display_w` x `display_h`. The strip spans world x
// [0, content_width] and every column shares world vertical centre display_h/2,
// so centring is a pure function of the geometry. Pure.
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

// Apply a whole view — scale and translation — to the scene in one
// CATransaction. With animation on, CA interpolates every component from its
// current presentation value over `duration`, so a zoom and a pan glide
// together. KVC on transform.scale / transform.translation.x/.y sets just those
// components of the scene's transform; the rest is identity here.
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

// Pan the camera, keeping the current scale. A thin wrapper over host_view_apply.
host_camera_apply :: proc(x, y: f64, animate: bool, duration: f64) {
	host_view_apply(host_scale_cur, x, y, animate, duration)
}

// Zoom out to show the whole strip, centred. Idempotent while already in
// overview, so a steady control file does not re-glide.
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

// Glide to centre column n of the strip at scale 1 — a pan when already at
// scale 1, a zoom-in when leaving overview. Out-of-range is ignored; repeating
// the current column (when not in overview) does not re-glide.
host_focus_column :: proc(n: int) {
	if n < 0 || n >= host_col_count {return}
	if !host_overview && n == host_focused_col {return}
	c := host_cols[n]
	host_overview = false
	host_focused_col = n
	host_view_apply(1, focus_camera_x(c.x, c.w, host_display.w), 0, true, HOST_CAMERA_DURATION)
}

// Parse "x y" (display points, whitespace-separated) from text. ok is false
// unless both numbers are present. Pure, so it is unit-tested.
host_camera_parse :: proc(text: string) -> (x, y: f64, ok: bool) {
	fields := strings.fields(text, context.temp_allocator)
	if len(fields) < 2 {return 0, 0, false}
	px, okx := strconv.parse_f64(fields[0])
	py, oky := strconv.parse_f64(fields[1])
	if !okx || !oky {return 0, 0, false}
	return px, py, true
}

// Parse a column focus: a lone integer ("2") or "col 2". ok is false otherwise,
// so a raw "x y" camera target falls through to host_camera_parse. Pure.
host_focus_parse :: proc(text: string) -> (n: int, ok: bool) {
	fields := strings.fields(text, context.temp_allocator)
	if len(fields) == 1 {return strconv.parse_int(fields[0])}
	if len(fields) == 2 && fields[0] == "col" {return strconv.parse_int(fields[1])}
	return 0, false
}

// Read the control file each loop tick. "col N" or a lone "N" focuses a strip
// column; "x y" sets the raw camera. A missing or malformed file is ignored.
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
	// get_env_buf writes the key name into buf, so it must hold the key (not just
	// the value); the key here is 19 bytes.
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

	// styleMask 7 (titled) for the preview; 0 (borderless) for the full-display
	// surface, so the content rect is the whole display with no title bar.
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
	// A borderless window exactly the size of the display is otherwise promoted
	// to its own fullscreen Space, where it is off the active Space and not in a
	// desktop capture. Keep it on every Space, stationary, and never fullscreen.
	if HOST_FULL_DISPLAY {
		// canJoinAllSpaces(1<<0) | stationary(1<<4) | fullScreenNone(1<<9), so a
		// screen-sized window is not promoted to its own fullscreen Space.
		intrinsics.objc_send(nil, window, "setCollectionBehavior:", uint(1 | 1 << 4 | 1 << 9))
		// I5: the surface shows the copies but must not eat input. Let clicks
		// pass through to the windows below, where the suppressed original (I3),
		// still at its true position when unoffset, catches them for the app.
		// A transform (I4) that moves the copy still needs the event shape moved
		// to match (Dock path, I6); plain hosting is click-through here.
		intrinsics.objc_send(nil, window, "setIgnoresMouseEvents:", bool(true))
	}
	// The frame adds the title bar to the content rect the layers are placed in.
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
		// Float above the relayed originals so the composited copies are what
		// shows. Default level 3 (just above normal windows, below Dock 20 and
		// menu bar 24). SHOJI_DISPLAY_LEVEL raises it to a covering level so the
		// opaque surface hides the originals outright — a crash-safe hide: a
		// dead host closes its window and reveals the untouched originals.
		intrinsics.objc_send(nil, window, "setLevel:", host_level)
	}
	intrinsics.objc_send(nil, window, "setFrame:display:", host_frame_rect, bool(true))
	intrinsics.objc_send(nil, window, "orderFrontRegardless")
	intrinsics.objc_send(nil, app, "activateIgnoringOtherApps:", bool(true))
	intrinsics.objc_send(nil, window, "setFrame:display:", host_frame_rect, bool(true))

	host_window_obj = window
	// The scene: display points, y up, scaled about its bottom-left corner.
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
	// Seed the view: the scene's open scale, at the SHOJI_DISPLAY_OFFSET start
	// position, no animation.
	host_scale_cur = host_scene_scale()
	host_camera_apply(host_offset_x, host_offset_y, false, 0)
	if host_scroll {host_scroll_start()}
	return true
}

write_line :: proc(text: string) {
	if len(text) == 0 {return}
	_, _ = os.write(os.stdout, transmute([]u8)text)
}

// Fixed size. A resizable standard window is tiled over the whole display,
// which puts the guest's own window inside the capture.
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

// Make the host's layers match the wire table: one CALayerHost per shown
// window, framed where the app put the window and stacked in the app's order.
// changed is false when the table shows what the host already has.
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

	// In strip mode the layout animates: columns glide to their new positions
	// when the set changes and new columns fade in, the Niri/Hyprland feel. The
	// default (app-position) path stays instant, so I5 input routing is unchanged.
	intrinsics.objc_send(nil, Host_Transaction, "begin")
	intrinsics.objc_send(nil, Host_Transaction, "setDisableActions:", bool(!host_strip))
	if host_strip {
		intrinsics.objc_send(nil, Host_Transaction, "setAnimationDuration:", f64(HOST_CAMERA_DURATION))
	}
	next: [CAP]Host_Slot
	kept := 0

	// In strip mode, lay the columns out left to right before placing them, so
	// each copy's frame comes from the strip geometry rather than the app.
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
		// Default: copies sit at the app's absolute positions, and the camera
		// (the scene's translation, E2) moves them on screen. Strip mode instead
		// places each copy in its laid-out column, vertically centred, and
		// records the column rect so a focus can centre it.
		frame := Host_Rect{f64(place.x), f64(place.y), f64(place.w), f64(place.h)}
		if host_strip {
			frame.x = strip_x[index]
			frame.y = (host_display.h - f64(place.h)) / 2
			host_cols[index] = frame
		}
		if host_strip && is_new {
			// Place a new column at its spot instantly (so it does not slide in
			// from the origin), transparent, then fade it in on the outer
			// animated transaction.
			intrinsics.objc_send(nil, Host_Transaction, "begin")
			intrinsics.objc_send(nil, Host_Transaction, "setDisableActions:", bool(true))
			intrinsics.objc_send(nil, slot.layer, "setFrame:", frame)
			intrinsics.objc_send(nil, slot.layer, "setOpacity:", f32(0))
			intrinsics.objc_send(nil, Host_Transaction, "commit")
			intrinsics.objc_send(nil, slot.layer, "setOpacity:", f32(1))
		} else {
			// Existing column: the frame change glides on the outer transaction.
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
	// The log lines above are the only temporary allocations of the host loop.
	free_all(context.temp_allocator)
	return true
}

// kCFRunLoopDefaultMode. The main package declares that symbol too, and a
// second foreign declaration of one symbol does not link, so it is looked up.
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
		// The loop never returns to AppKit, so nothing else drains its objects.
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
