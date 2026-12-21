package shoji

import "core:math"
import "core:time"

foreign import exposure_sls "system:SkyLight.framework"

@(default_calling_convention = "c")
foreign exposure_sls {
	SLSWindowIteratorGetBounds :: proc(iterator: Ref) -> Rect ---
	SLSWindowIteratorGetScreenRect :: proc(iterator: Ref) -> Rect ---
}

EXPOSURE_POLL :: 100 * time.Millisecond
EXPOSURE_OVERLAY_LAYER :: 19

Exposure_Probe :: proc(state: ^State, window: u32) -> bool

exposure_scaled :: proc(logical, presented: Rect) -> bool {
	if logical.w <= 0 || logical.h <= 0 || presented.w <= 0 || presented.h <= 0 {return false}
	return math.abs(presented.w / logical.w - 1) > .01 || math.abs(presented.h / logical.h - 1) > .01
}

exposure_window_scaled :: proc(cid: i32, window: u32) -> bool {
	id := window
	number := CFNumberCreate(nil, 3, &id)
	defer CFRelease(number)
	array := CFArrayCreate(nil, &number, 1, nil)
	defer CFRelease(array)
	query := SLSWindowQueryWindows(cid, array, 1)
	if query == nil {return false}
	defer CFRelease(query)
	iterator := SLSWindowQueryResultCopyWindows(query)
	if iterator == nil {return false}
	defer CFRelease(iterator)
	if SLSWindowIteratorGetCount(iterator) != 1 || !SLSWindowIteratorAdvance(iterator) {return false}
	return exposure_scaled(SLSWindowIteratorGetBounds(iterator), SLSWindowIteratorGetScreenRect(iterator))
}

exposure_overlay_present :: proc() -> bool {
	list := CGWindowListCopyWindowInfo(1, 0)
	if list == nil {return false}
	defer CFRelease(list)
	for i in 0 ..< CFArrayGetCount(list) {
		entry := CFArrayGetValueAtIndex(list, i)
		if number(dictionary(entry, "kCGWindowLayer")) != EXPOSURE_OVERLAY_LAYER {continue}
		owner := dictionary(entry, "kCGWindowOwnerName")
		if owner != nil && text(owner) == "WindowManager" {return true}
	}
	return false
}

native_exposure_probe :: proc(state: ^State, window: u32) -> bool {
	return exposure_window_scaled(state.connection, window) && exposure_overlay_present()
}

exposure_tick :: proc(state: ^State, now: time.Time, probe: Exposure_Probe = native_exposure_probe) {
	w := &state.workspace_events
	if state.read_only || time.diff(w.exposure_checked, now) < EXPOSURE_POLL {return}
	if w.exposure_window == 0 {
		if w.mission_active || motion_active(state) || state.manager.windows[state.manager.focused] == nil {return}
		w.exposure_checked = now
		if probe(state, state.manager.focused) {
			w.exposure_window = state.manager.focused
			workspace_record(state, "AXExposeShowFrontWindows")
		}
		return
	}
	w.exposure_checked = now
	if state.manager.windows[w.exposure_window] == nil || !probe(state, w.exposure_window) {
		w.exposure_window = 0
		workspace_record(state, "AXExposeExit")
	}
}
