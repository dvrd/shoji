package shoji

import "base:intrinsics"
import objc "core:sys/darwin/Foundation"
import "core:sync"
import "core:time"

LAUNCH_LIMIT :: 10 * time.Second
LAUNCH_RETRY :: 30 * time.Millisecond
LAUNCH_AX_TIMEOUT :: f32(0.01)

Launch :: struct {
	pid:               i32,
	deadline, attempt: time.Time,
}

launch_record :: proc(state: ^State, pid: i32) {
	if pid <= 0 {return}
	w := &state.workspace_events
	sync.mutex_lock(&w.mutex); defer sync.mutex_unlock(&w.mutex)
	if w.launched_count < len(w.launched) {
		w.launched[w.launched_count] = pid
		w.launched_count += 1
	}
}

notification_pid :: proc(notification: ^objc.Object) -> i32 {
	info := intrinsics.objc_send(^objc.Object, notification, "userInfo")
	if info == nil {return 0}
	key := cf_string("NSWorkspaceApplicationKey")
	defer CFRelease(key)
	app := intrinsics.objc_send(^objc.Object, info, "objectForKey:", (^objc.Object)(key))
	return app == nil ? 0 : intrinsics.objc_send(i32, app, "processIdentifier")
}

launch_tick :: proc(state: ^State, now: time.Time, adopt: proc(state: ^State, pid: i32) -> bool = application_adopt) {
	w := &state.workspace_events
	sync.mutex_lock(&w.mutex)
	launched, count := w.launched, w.launched_count
	w.launched_count = 0
	sync.mutex_unlock(&w.mutex)
	arrivals: for pid in launched[:count] {
		for launch in state.launches {if launch.pid == pid {continue arrivals}}
		append(&state.launches, Launch{pid = pid, deadline = time.time_add(now, LAUNCH_LIMIT)})
	}
	if state.manager.suspended || state.manager.gesture_active {return}
	for i := 0; i < len(state.launches); {
		launch := &state.launches[i]
		if time.diff(now, launch.attempt) > 0 {
			i += 1
			continue
		}
		launch.attempt = time.time_add(now, LAUNCH_RETRY)
		if adopt(state, launch.pid) || time.diff(now, launch.deadline) <= 0 {
			unordered_remove(&state.launches, i)
			continue
		}
		i += 1
	}
}

application_adopt :: proc(state: ^State, pid: i32) -> bool {
	if known, exists := state.applications[pid]; exists && known.observer != nil {return true}
	running := intrinsics.objc_send(
		^objc.Object,
		Running_Application,
		"runningApplicationWithProcessIdentifier:",
		pid,
	)
	if running == nil {return false}
	policy := intrinsics.objc_send(int, running, "activationPolicy")
	if policy != 0 || !observe_application(state, pid, policy) {return false}
	app, exists := state.applications[pid]
	if !exists {app = application_create(running, pid, policy)}
	AXUIElementSetMessagingTimeout(app.element, LAUNCH_AX_TIMEOUT)
	list, status := read_attribute(app.element, "AXWindows")
	if status == 0 {application_observe(state, pid, &app)}
	AXUIElementSetMessagingTimeout(app.element, AX_TIMEOUT)
	if app.observer == nil {
		if list != nil {CFRelease(list)}
		if !exists {application_destroy(app)}
		return false
	}
	app.ax_retry_at = {}
	app.policy, app.hidden = policy, intrinsics.objc_send(bool, running, "isHidden")
	state.applications[pid] = app
	state.scan.revision += 1
	if list == nil {return true}
	defer CFRelease(list)
	for i in 0 ..< CFArrayGetCount(list) {
		element := CFArrayGetValueAtIndex(list, i)
		id: u32
		if _AXUIElementGetWindow(element, &id) != 0 || id == 0 {continue}
		opening_observe(
			state,
			app,
			element,
			collect_window(state, app, element, id, pid, policy, app.hidden),
		)
	}
	return true
}
