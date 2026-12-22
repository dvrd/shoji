package shoji

import "base:intrinsics"
import "core:sync"
import objc "core:sys/darwin/Foundation"
import "core:thread"
import "core:time"

WINDOW_SCAN_LIMIT :: 300 * time.Millisecond

Window_Reading :: struct {
	pid:     i32,
	element: Ref,
	list:    Ref,
	status:  i32,
}

Application_Reading :: struct {
	running: ^objc.Object,
	pid:     i32,
	policy:  int,
	hidden:  bool,
}

Window_Scan :: struct {
	enabled, running:  bool,
	revision, started: u64,
	deadline:          time.Time,
	readings:          [dynamic]Window_Reading,
	applications:      [dynamic]Application_Reading,
	read:              proc(_: Ref, _: string) -> (Ref, i32),
	wake:              sync.Sema,
	finished, stop:    bool,
	worker:            ^thread.Thread,
}

window_scan_start :: proc(scan: ^Window_Scan, read := read_attribute) {
	scan.read = read
	scan.worker = thread.create_and_start_with_data(scan, window_scan_worker)
	scan.enabled = scan.worker != nil
}

window_scan_stop :: proc(scan: ^Window_Scan) {
	if scan.worker != nil {
		sync.atomic_store(&scan.stop, true)
		sync.sema_post(&scan.wake)
		thread.join(scan.worker)
		thread.destroy(scan.worker)
	}
	window_scan_release(scan)
	delete(scan.readings)
	delete(scan.applications)
	scan^ = {}
}

window_scan_worker :: proc(data: rawptr) {
	scan := (^Window_Scan)(data)
	for {
		defer free_all(context.temp_allocator)
		sync.sema_wait(&scan.wake)
		if sync.atomic_load(&scan.stop) {return}
		pool := pool_push()
		applications_read(&scan.applications)
		for &reading in scan.readings {
			if sync.atomic_load(&scan.stop) {break}
			reading.list, reading.status = scan.read(reading.element, "AXWindows")
		}
		pool_pop(pool)
		sync.atomic_store(&scan.finished, true)
	}
}

window_scan_release :: proc(scan: ^Window_Scan) {
	for reading in scan.readings {
		if reading.list != nil {CFRelease(reading.list)}
		CFRelease(reading.element)
	}
	clear(&scan.readings)
	for application in scan.applications {intrinsics.objc_send(nil, application.running, "release")}
	clear(&scan.applications)
}

applications_read :: proc(applications: ^[dynamic]Application_Reading) {
	apps := intrinsics.objc_send(^objc.Object, workspace(), "runningApplications")
	for i in 0 ..< intrinsics.objc_send(uint, apps, "count") {
		running := intrinsics.objc_send(^objc.Object, apps, "objectAtIndex:", i)
		append(
			applications,
			Application_Reading {
				running = intrinsics.objc_send(^objc.Object, running, "retain"),
				pid = intrinsics.objc_send(i32, running, "processIdentifier"),
				policy = intrinsics.objc_send(int, running, "activationPolicy"),
				hidden = intrinsics.objc_send(bool, running, "isHidden"),
			},
		)
	}
}

window_scan_begin :: proc(state: ^State, now: time.Time) {
	scan := &state.scan
	for pid, app in state.applications {
		if app.ax_retry_at != (time.Time{}) && time.diff(now, app.ax_retry_at) > 0 {continue}
		append(&scan.readings, Window_Reading{pid = pid, element = CFRetain(app.element)})
	}
	scan.running, scan.started = true, scan.revision
	sync.atomic_store(&scan.finished, false)
	sync.sema_post(&scan.wake)
}

window_scan_ready :: proc(state: ^State, now: time.Time) -> bool {
	scan := &state.scan
	if !scan.enabled {return true}
	if !scan.running {
		scan.deadline = time.time_add(now, WINDOW_SCAN_LIMIT)
		window_scan_begin(state, now)
		return false
	}
	if !sync.atomic_load(&scan.finished) {return false}
	scan.running = false
	if scan.revision == scan.started {return true}
	window_scan_release(scan)
	if time.diff(now, scan.deadline) <= 0 {return true}
	window_scan_begin(state, now)
	return false
}

window_scan_take :: proc(scan: ^Window_Scan, pid: i32, element: Ref) -> (list: Ref, status: i32, found: bool) {
	if scan.running {return}
	for &reading in scan.readings {
		if reading.pid != pid || reading.element != element {continue}
		list, status, found = reading.list, reading.status, true
		reading.list = nil
		return
	}
	return
}
