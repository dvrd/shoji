package display

// Mach wrappers for the display server. Duplicated from the gate on purpose:
// this package must not import the WindowServer hook.

foreign import system "system:System"

MACH_SEND :: u32(1)
MACH_RECEIVE :: u32(2)
MACH_MSG_TYPE_MOVE_SEND :: u32(17)
MACH_MSG_TYPE_MOVE_SEND_ONCE :: u32(18)
MACH_MSG_TYPE_COPY_SEND :: u32(19)
MACH_MSG_TYPE_MAKE_SEND :: u32(20)
MACH_MSG_TYPE_MAKE_SEND_ONCE :: u32(21)
MACH_PORT_RIGHT_SEND :: u32(0)
MACH_PORT_RIGHT_RECEIVE :: u32(1)
MACH_PORT_RIGHT_DEAD_NAME :: u32(4)
MACH_PORT_RECEIVE_STATUS :: i32(2)
MACH_NOTIFY_FIRST :: u32(64)
MACH_NOTIFY_NO_SENDERS :: u32(70)
MACH_NOTIFY_LAST :: u32(77)
MACH_RCV_TIMEOUT :: u32(0x100)
MACH_RCV_GUARDED_DESC :: u32(0x1000)
MACH_RCV_TIMED_OUT :: i32(0x10004003)
MACH_MSG_TRAILER_FORMAT_0 :: u32(0)
MACH_RCV_TRAILER_AUDIT :: u32(3)
MACH_MSGH_BITS_COMPLEX :: u32(0x80000000)
TRAILER_AUDIT_OFF :: 20
AUDIT_TRAILER_SIZE :: 52

@(default_calling_convention = "c")
foreign system {
	@(link_name = "mach_msg")
	mach_msg :: proc "c" (header: rawptr, option, send_size, rcv_size, rcv_name, timeout, notify: u32) -> i32 ---
	@(link_name = "mach_port_allocate")
	port_allocate :: proc "c" (task, right: u32, name: ^u32) -> i32 ---
	@(link_name = "mach_port_insert_right")
	port_insert :: proc "c" (task, name, right, kind: u32) -> i32 ---
	@(link_name = "mach_port_deallocate")
	port_deallocate :: proc "c" (task, name: u32) -> i32 ---
	@(link_name = "mach_port_destroy")
	port_destroy :: proc "c" (task, name: u32) -> i32 ---
	@(link_name = "mach_port_mod_refs")
	port_mod_refs :: proc "c" (task, name, right: u32, delta: i32) -> i32 ---
	@(link_name = "mach_port_request_notification")
	port_request_notification :: proc "c" (task, name, id, sync, notify, notify_kind: u32, previous: ^u32) -> i32 ---
	@(link_name = "mach_port_get_attributes")
	port_get_attributes :: proc "c" (task, name: u32, flavor: i32, info: ^Port_Status, count: ^u32) -> i32 ---
	@(link_name = "mach_port_get_refs")
	port_get_refs :: proc "c" (task, name, right: u32, refs: ^u32) -> i32 ---
	@(link_name = "mach_task_self")
	task_self :: proc "c" () -> u32 ---
	@(link_name = "mach_port_kobject")
	port_kobject :: proc "c" (task, name: u32, object_type: ^u32, object_addr: ^u64) -> i32 ---
	@(link_name = "mach_port_unguard")
	port_unguard :: proc "c" (task, name: u32, guard: u64) -> i32 ---
	@(link_name = "mach_port_construct")
	port_construct :: proc "c" (task: u32, options: rawptr, ctx: u64, name: ^u32) -> i32 ---
	@(link_name = "bootstrap_register")
	bootstrap_register :: proc "c" (bp: u32, name: cstring, sp: u32) -> i32 ---
	@(link_name = "bootstrap_look_up")
	bootstrap_look_up :: proc "c" (bp: u32, name: cstring, sp: ^u32) -> i32 ---
	@(link_name = "sysctlbyname")
	sysctlbyname :: proc "c" (name: cstring, old: rawptr, old_len: ^uint, new: rawptr, new_len: uint) -> i32 ---
	@(link_name = "dlopen")
	mach_dlopen :: proc "c" (path: cstring, mode: i32) -> rawptr ---
	@(link_name = "dlsym")
	mach_dlsym :: proc "c" (handle: rawptr, symbol: cstring) -> rawptr ---
}

// mach_port_status_t.
Port_Status :: struct {
	pset, seqno, mscount, qlimit, msgcount, sorights, srights, pdrequest, nsrequest, flags: u32,
}

Audit_Token :: struct {
	val: [8]u32,
}

audit_pid :: proc "contextless" (token: ^Audit_Token) -> u32 {
	return token.val[5]
}

// Audit trailer requested. Omit MACH_RCV_TIMEOUT when the server should block.
receive_options :: proc "contextless" (timed: bool) -> u32 {
	options := MACH_RECEIVE | MACH_RCV_GUARDED_DESC | (MACH_MSG_TRAILER_FORMAT_0 << 28) | (MACH_RCV_TRAILER_AUDIT << 24)
	if timed {options |= MACH_RCV_TIMEOUT}
	return options
}

// Kernel rounds msgh_size up to a Mach word, then appends the trailer.
audit_token :: proc "contextless" (buf: []u8) -> (token: Audit_Token, ok: bool) {
	size, size_ok := load_u32(buf, 4)
	if !size_ok || size < u32(HEADER_SIZE) {return}
	anchor := (u64(size) + 3) & ~u64(3)
	if anchor + AUDIT_TRAILER_SIZE > u64(len(buf)) {return}
	trailer_type, type_ok := load_u32(buf, int(anchor))
	trailer_size, trailer_ok := load_u32(buf, int(anchor) + 4)
	if !type_ok || !trailer_ok || trailer_type != MACH_MSG_TRAILER_FORMAT_0 ||
	   trailer_size < AUDIT_TRAILER_SIZE || anchor + u64(trailer_size) > u64(len(buf)) {return}
	off := int(anchor) + TRAILER_AUDIT_OFF
	for i in 0 ..< 8 {
		word, word_ok := load_u32(buf, off + i * 4)
		if !word_ok {return}
		token.val[i] = word
	}
	return token, true
}

// After receive, offset 8 holds the sender's reply right. Low 8 bits are its
// disposition. Send-only messages arrive with a zero reply.
received_reply :: proc "contextless" (buf: []u8) -> (port: u32, disposition: u32, ok: bool) {
	bits, bits_ok := load_u32(buf, 0)
	if !bits_ok {return}
	disposition = bits & 0xff
	port, ok = load_u32(buf, 8)
	if !ok {return}
	if port == 0 {
		return 0, disposition, true
	}
	if disposition != MACH_MSG_TYPE_MOVE_SEND_ONCE && disposition != MACH_MSG_TYPE_MOVE_SEND {
		return 0, disposition, false
	}
	return port, disposition, true
}

// Session bootstrap port. A data symbol, not a function.
bootstrap_port :: proc() -> (port: u32, ok: bool) {
	kernel := mach_dlopen("/usr/lib/system/libsystem_kernel.dylib", 2)
	if kernel == nil {return}
	symbol := mach_dlsym(kernel, "bootstrap_port")
	if symbol == nil {return}
	port = (^u32)(symbol)^
	return port, port != 0
}

// Real WindowServer port, looked up by this process with no interpose.
lookup_window_server :: proc() -> (port: u32, ok: bool) {
	if port, found := lookup_service("com.apple.windowserver.active"); found {
		return port, true
	}
	return lookup_service("com.apple.windowserver")
}

lookup_service :: proc(name: cstring) -> (port: u32, ok: bool) {
	bp, bp_ok := bootstrap_port()
	if !bp_ok {return}
	out: u32
	if bootstrap_look_up(bp, name, &out) == 0 && out != 0 {
		return out, true
	}
	return
}

// The macOS build, such as 26B123. Empty when the kernel does not report one.
os_build :: proc(buf: []u8) -> string {
	size := uint(len(buf))
	if size == 0 || sysctlbyname("kern.osversion", raw_data(buf), &size, nil, 0) != 0 {return ""}
	for size > 0 && buf[size - 1] == 0 {
		size -= 1
	}
	return string(buf[:size])
}
