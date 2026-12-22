package shoji

import n "native"
import "base:intrinsics"
import "core:fmt"
import objc "core:sys/darwin/Foundation"
import "core:sync"
import "core:thread"
import "core:time"

FOCUS_HOLD_LIMIT :: 600 * time.Millisecond
FOCUS_CONFIRMED_LIMIT :: 200 * time.Millisecond
FOCUS_SETTLE :: 80 * time.Millisecond

foreign import focus_sls "system:SkyLight.framework"

Process_Serial :: struct {
	high, low: u32,
}

@(default_calling_convention = "c")
foreign focus_sls {
	@(link_name = "SLSGetWindowOwner")
	focus_window_owner :: proc(connection: i32, window: u32, owner: ^i32) -> i32 ---
	@(link_name = "SLSGetConnectionPSN")
	focus_connection_process :: proc(connection: i32, process: ^Process_Serial) -> i32 ---
	_SLPSSetFrontProcessWithOptions :: proc(process: ^Process_Serial, window, options: u32) -> i32 ---
	SLPSPostEventRecordTo :: proc(process: ^Process_Serial, record: rawptr) -> i32 ---
}

FRONT_PROCESS_USER_GENERATED :: 0x200
KEY_WINDOW_RECORD_SIZE :: 0xf8

key_window_record :: proc(window: u32, phase: u8) -> (record: [KEY_WINDOW_RECORD_SIZE]u8) {
	record[0x04] = KEY_WINDOW_RECORD_SIZE
	record[0x08] = phase
	record[0x3a] = 0x10
	for i in 0x20 ..< 0x30 {record[i] = 0xff}
	id := transmute([4]u8)window
	copy(record[0x3c:0x40], id[:])
	return
}

server_window_focus :: proc(connection: i32, window: u32) -> bool {
	owner: i32
	process: Process_Serial
	if connection == 0 ||
	   focus_window_owner(connection, window, &owner) != 0 ||
	   focus_connection_process(owner, &process) != 0 ||
	   _SLPSSetFrontProcessWithOptions(&process, window, FRONT_PROCESS_USER_GENERATED) != 0 {
		return false
	}
	for phase in ([2]u8{1, 2}) {
		record := key_window_record(window, phase)
		if SLPSPostEventRecordTo(&process, &record) != 0 {return false}
	}
	return true
}

Focus_Apply :: proc(pid: i32, element: Ref) -> bool

Focus_Job :: struct {
	generation: u64,
	pid:        i32,
	element:    Ref,
}

Focus_Worker :: struct {
	enabled, stop:         bool,
	thread:                ^thread.Thread,
	wake:                  sync.Sema,
	mutex:                 sync.Mutex,
	pending:               Focus_Job,
	completed:             u64,
	succeeded:             bool,
	apply:                 Focus_Apply,
	generation:            u64,
	window:                u32,
	pid:                   i32,
	deadline, settle_from: time.Time,
	confirmed:             bool,
}

focus_worker_start :: proc(w: ^Focus_Worker, apply: Focus_Apply = native_tab_focus) {
	w.apply = apply
	w.thread = thread.create_and_start_with_data(w, focus_worker_run)
	w.enabled = w.thread != nil
}

focus_worker_stop :: proc(w: ^Focus_Worker) {
	if w.thread != nil {
		sync.atomic_store(&w.stop, true)
		sync.sema_post(&w.wake)
		thread.join(w.thread)
		thread.destroy(w.thread)
	}
	if w.pending.element != nil {CFRelease(w.pending.element)}
	w^ = {}
}

focus_worker_run :: proc(data: rawptr) {
	w := (^Focus_Worker)(data)
	for {
		defer free_all(context.temp_allocator)
		sync.sema_wait(&w.wake)
		if sync.atomic_load(&w.stop) {return}
		sync.mutex_lock(&w.mutex)
		job := w.pending
		w.pending = {}
		sync.mutex_unlock(&w.mutex)
		if job.element == nil {continue}
		pool := pool_push()
		succeeded := w.apply(job.pid, job.element)
		pool_pop(pool)
		CFRelease(job.element)
		sync.mutex_lock(&w.mutex)
		if job.generation > w.completed {w.completed, w.succeeded = job.generation, succeeded}
		sync.mutex_unlock(&w.mutex)
	}
}

native_tab_focus :: proc(pid: i32, element: Ref) -> bool {
	if pid != 0 {
		app := intrinsics.objc_send(
			^objc.Object,
			Running_Application,
			"runningApplicationWithProcessIdentifier:",
			pid,
		)
		if app == nil {return false}
		intrinsics.objc_send(bool, app, "activateWithOptions:", uint(2))
	}
	main_set := set_attribute(element, "AXMain", n.kCFBooleanTrue) == 0
	if main_set && set_attribute(element, "AXFocused", n.kCFBooleanTrue) == 0 {return true}
	raise := cf_string("AXRaise")
	defer CFRelease(raise)
	return AXUIElementPerformAction(element, raise) == 0
}

focus_worker_expect :: proc(w: ^Focus_Worker, window: u32, pid: i32, now: time.Time) {
	w.generation += 1
	w.window, w.pid = window, pid
	w.deadline, w.settle_from = time.time_add(now, FOCUS_HOLD_LIMIT), {}
	w.confirmed = false
}

focus_worker_hold :: proc(w: ^Focus_Worker, window: u32, pid: i32, now: time.Time) {
	focus_worker_cancel(w)
	focus_worker_expect(w, window, pid, now)
	sync.mutex_lock(&w.mutex)
	w.completed, w.succeeded = w.generation, true
	sync.mutex_unlock(&w.mutex)
}

application_has_sibling_window :: proc(m: ^Manager, w: ^Window) -> bool {
	for id, other in m.windows {if id != w.id && other.pid == w.pid {return true}}
	return false
}

focus_worker_submit :: proc(
	w: ^Focus_Worker,
	window: u32,
	pid: i32,
	element: Ref,
	now: time.Time,
	activate := true,
) {
	focus_worker_expect(w, window, pid, now)
	sync.mutex_lock(&w.mutex)
	if w.pending.element != nil {CFRelease(w.pending.element)}
	w.pending = {w.generation, activate ? pid : 0, CFRetain(element)}
	sync.mutex_unlock(&w.mutex)
	sync.sema_post(&w.wake)
}

focus_worker_cancel :: proc(w: ^Focus_Worker) {
	sync.mutex_lock(&w.mutex)
	if w.pending.element != nil {CFRelease(w.pending.element)}
	w.pending = {}
	sync.mutex_unlock(&w.mutex)
	w.window = 0
}

focus_worker_tick :: proc(state: ^State, now: time.Time, frontmost: proc() -> i32 = native_frontmost_pid) {
	w := &state.focus_worker
	if w.window == 0 {return}
	sync.mutex_lock(&w.mutex)
	finished, succeeded := w.completed == w.generation, w.succeeded
	sync.mutex_unlock(&w.mutex)
	if finished && !succeeded {
		fmt.eprintln("shoji: tab focus: application did not accept focus for window", w.window)
	} else if time.diff(now, w.deadline) > 0 {
		if !finished || frontmost() != w.pid {
			w.settle_from = {}
			return
		}
		if !w.confirmed {
			w.confirmed = true
			limit := time.time_add(now, FOCUS_CONFIRMED_LIMIT)
			if time.diff(limit, w.deadline) > 0 {w.deadline = limit}
		}
		if w.settle_from == (time.Time{}) {w.settle_from = now}
		if time.diff(w.settle_from, now) < FOCUS_SETTLE {return}
	}
	w.window = 0
	state.focus_dirty = true
}
