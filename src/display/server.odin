package display

import txn "../txn"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:sync"
import "core:thread"

// One receive right. Control messages update the scene. Every other message
// is rewritten and COPY_SEND-forwarded to the real WindowServer port. fed
// counts successful forwards: Shoji is on the path that feeds the display.
// Complex port and OOL descriptors are forwarded as the kernel copied them
// into this task. Immovable thread and task sends are stripped first:
// moving one is an EXC_GUARD that kills the server before fed can move.

Endpoint :: struct {
	port:               u32,
	reply:              u32,
	ws:                 u32,
	task:               u32,
	quit:               bool,
	fed:                u64,
	screen_lock_window: u32,
	scene:              Scene,
	wire_mu:            sync.Mutex,
	wire:               txn.Wire,
	interests_mu:       sync.Mutex,
	interests:          Interests,
	profile:            txn.Txn_Profile, // zero on a build with no profile: no transaction is read
	suppress:           bool, // hide the forwarded originals, so only the hosted copies show
	scope:              Scope_Cache, // which apps may be suppressed (I7)
}

listen :: proc(endpoint: ^Endpoint, name: cstring) -> bool {
	task := task_self()
	endpoint.task = task
	port: u32
	if port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &port) != 0 {return false}
	if port_insert(task, port, port, MACH_MSG_TYPE_MAKE_SEND) != 0 {
		port_destroy(task, port)
		return false
	}
	bp, bp_ok := bootstrap_port()
	if !bp_ok || bootstrap_register(bp, name, port) != 0 {
		port_destroy(task, port)
		return false
	}
	endpoint.port = port
	return true
}

load_args :: proc "contextless" (buf: []u8) -> (a0, a1, a2, a3: u64, ok: bool) {
	a0, ok = load_u64(buf, OFF_ARG0)
	if !ok {return}
	a1, ok = load_u64(buf, OFF_ARG1)
	if !ok {return}
	a2, ok = load_u64(buf, OFF_ARG2)
	if !ok {return}
	a3, ok = load_u64(buf, OFF_ARG3)
	return
}

send_reply :: proc(buf: []u8, command: u32, status: i32, a0, a1, a2, a3: u64) -> bool {
	reply, _, reply_ok := received_reply(buf)
	if !reply_ok || reply == 0 {return false}
	Align :: struct #align(16) {bytes: [MSG_SIZE]u8}
	out: Align
	n, packed := pack_reply(out.bytes[:], reply, command, status, a0, a1, a2, a3)
	if !packed {return false}
	return mach_msg(&out.bytes[0], MACH_SEND, u32(n), 0, 0, 0, 0) == 0
}

// Quit is allowed for a connection this pid owns, or when the scene is empty.
allow_quit :: proc "contextless" (scene: ^Scene, pid, connection: u32) -> i32 {
	if connection_count(scene) == 0 {return STATUS_OK}
	if connection == 0 {
		if owns_any(scene, pid) {return STATUS_OK}
		return STATUS_DENIED
	}
	if find_connection(scene, connection) < 0 {return STATUS_BAD_CONNECTION}
	if !owns(scene, connection, pid) {return STATUS_DENIED}
	return STATUS_OK
}

dispatch :: proc(endpoint: ^Endpoint, buf: []u8, command, pid: u32) {
	a0, a1, _, _, args_ok := load_args(buf)
	if !args_ok {
		send_reply(buf, command, STATUS_BAD_CONNECTION, 0, 0, 0, 0)
		return
	}
	scene := &endpoint.scene
	switch command {
	case u32(Command.Hello):
		id, status := open_connection(scene, pid)
		send_reply(buf, command, status, u64(id), u64(pid), 0, 0)
	case u32(Command.Hit):
		if !owns(scene, u32(a0), pid) {
			send_reply(buf, command, STATUS_DENIED, 0, 0, 0, 0)
			return
		}
		x, y := unpack_pair(a1)
		sync.mutex_lock(&endpoint.wire_mu)
		window := txn.wire_hit(&endpoint.wire, x, y)
		sync.mutex_unlock(&endpoint.wire_mu)
		send_reply(buf, command, STATUS_OK, u64(window), 0, 0, 0)
	case u32(Command.Status):
		if !owns(scene, u32(a0), pid) {
			send_reply(buf, command, STATUS_DENIED, 0, 0, 0, 0)
			return
		}
		sync.mutex_lock(&endpoint.wire_mu)
		transactions, shown := endpoint.wire.transactions, txn.wire_shown_count(&endpoint.wire)
		sync.mutex_unlock(&endpoint.wire_mu)
		send_reply(buf, command, STATUS_OK, endpoint.fed, transactions, u64(shown), 0)
	case u32(Command.Wire):
		if !owns(scene, u32(a0), pid) {
			send_reply(buf, command, STATUS_DENIED, 0, 0, 0, 0)
			return
		}
		window, flags, transactions, found := wire_window(endpoint, u32(a1))
		status := found ? STATUS_OK : STATUS_BAD_WINDOW
		send_reply(buf, command, status, pack_pair(window.x, window.y), pack_pair(window.w, window.h), flags, transactions)
	case u32(Command.Quit):
		status := allow_quit(scene, pid, u32(a0))
		send_reply(buf, command, status, 0, 0, 0, 0)
		if status == STATUS_OK {endpoint.quit = true}
	case:
		send_reply(buf, command, STATUS_BAD_CONNECTION, 0, 0, 0, 0)
	}
}

forward_fail_notes: int
forward_notes: int
transaction_notes: int

WIRE_PLACED :: u64(1)
WIRE_SHAPED :: u64(2)
WIRE_VISIBLE :: u64(4)
WIRE_ORDERED :: u64(8)

// One window as the app's transactions left it. The stack index, bottom
// first, is in the bits above the flags when the window is ordered in.
wire_window :: proc(endpoint: ^Endpoint, id: u32) -> (window: txn.Wire_Window, flags, transactions: u64, found: bool) {
	sync.mutex_lock(&endpoint.wire_mu)
	defer sync.mutex_unlock(&endpoint.wire_mu)
	transactions = endpoint.wire.transactions
	index := txn.wire_find(&endpoint.wire, id)
	if index < 0 {return}
	window = endpoint.wire.windows[index]
	window.x, window.y = txn.wire_origin(&endpoint.wire, window)
	if window.placed {flags |= WIRE_PLACED}
	if window.shaped {flags |= WIRE_SHAPED}
	if window.visible {flags |= WIRE_VISIBLE}
	if depth := txn.wire_stack_index(&endpoint.wire, id); depth >= 0 {
		flags |= WIRE_ORDERED | u64(depth) << 8
	}
	return window, flags, transactions, true
}

// Read the app's SLSTxn before the message is rewritten. An op this build
// does not decode is logged with its bytes so the table can grow from a run.
note_transaction :: proc(endpoint: ^Endpoint, buf: []u8, size: u32, pid: u32) {
	if int(size) > len(buf) {return}
	msg := buf[:size]
	sync.mutex_lock(&endpoint.wire_mu)
	parsed, complete, found := txn.wire_note(&endpoint.wire, endpoint.profile, msg, pid)
	total, incomplete, windows := endpoint.wire.transactions, endpoint.wire.incomplete, endpoint.wire.count
	sync.mutex_unlock(&endpoint.wire_mu)
	if !found {return}
	// One line each time the count doubles: how much of the wire was readable.
	if total & (total - 1) == 0 {
		line: [96]u8
		written := fmt.bprintf(line[:], "display wire: %d transactions, %d incomplete, %d windows\n", total, incomplete, windows)
		if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
	}
	if complete || transaction_notes >= 8 {return}
	transaction_notes += 1
	ops, _ := txn.transaction_ops(msg)
	rest := ops[parsed:]
	if len(rest) > 48 {rest = rest[:48]}
	line: [256]u8
	at := len(fmt.bprintf(line[:], "display transaction: stopped at %d of %d:", parsed, len(ops)))
	hex := "0123456789abcdef"
	for b in rest {
		line[at], line[at + 1], line[at + 2] = ' ', hex[b >> 4], hex[b & 15]
		at += 3
	}
	line[at] = '\n'
	written := string(line[:at + 1])
	if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
}

// TerminateWindow is the destroy. Simple, size 0x24, window id at 0x20.
note_terminate_window :: proc(endpoint: ^Endpoint, buf: []u8, size: u32) {
	if size != TERMINATE_WINDOW_REQUEST_SIZE || len(buf) < int(size) {return}
	bits, bits_ok := load_u32(buf, 0)
	id, id_ok := load_u32(buf, 20)
	window, window_ok := load_u32(buf, 0x20)
	if !bits_ok || !id_ok || !window_ok || id != TERMINATE_WINDOW {return}
	if bits & MACH_MSGH_BITS_COMPLEX != 0 {return}
	sync.mutex_lock(&endpoint.wire_mu)
	txn.wire_remove(&endpoint.wire, window)
	sync.mutex_unlock(&endpoint.wire_mu)
}

DESC_PORT :: u32(0)
DESC_OOL :: u32(1)
DESC_OOL_VOLATILE :: u32(3)
DESC_GUARDED :: u32(4)

// ipc_info_object_type_t values whose send rights are immovable.
immovable_kobject :: proc(kind: u32) -> bool {
	switch kind {
	case 1, 2, 44, 45, 46, 47, 54:
		return true
	}
	return false
}

kobject_kind :: proc(task, name: u32) -> (kind: u32, ok: bool) {
	if name == 0 {return}
	addr: u64
	if port_kobject(task, name, &kind, &addr) != 0 {return}
	return kind, true
}

desc_type_disp :: proc(buf: []u8, pos: int) -> (desc_type, disp: u32, ok: bool) {
	word, word_ok := load_u32(buf, pos + 8)
	if !word_ok {return}
	return (word >> 24) & 0xff, (word >> 16) & 0xff, true
}

desc_user_size :: proc(desc_type: u32) -> (size: int, ok: bool) {
	switch desc_type {
	case DESC_PORT:
		return 12, true
	case 1, 2, 3, DESC_GUARDED:
		return 16, true
	}
	return 0, false
}

store_port_desc :: proc(buf: []u8, pos: int, name, disp: u32) -> bool {
	if !store_u32(buf, pos, name) {return false}
	if !store_u32(buf, pos + 4, 0) {return false}
	return store_u32(buf, pos + 8, disp << 16)
}

// A shrink overlaps. Copy forward when the destination is lower so each
// source byte is read before it is overwritten. Copy backward when it is higher.
move_tail :: proc(buf: []u8, dst, src, n: int) {
	if n <= 0 || dst == src {return}
	if dst < src {
		for i in 0 ..< n {
			buf[dst + i] = buf[src + i]
		}
		return
	}
	for i := n - 1; i >= 0; i -= 1 {
		buf[dst + i] = buf[src + i]
	}
}

STRIPPED_LIMIT :: 1024

stripped_mu: sync.Mutex
stripped: [STRIPPED_LIMIT]u32
stripped_count: int

// Moving an immovable thread or task send into userspace WindowServer is
// EXC_GUARD. A normal send-once is legal and may be the connection right,
// so only a known immovable kobject is replaced with a null copy-send.
// The original right stays in this task while its app lives: deallocating a
// pinned send is fatal. sweep_stripped frees it once it is a dead name.
strip_port :: proc(task, name, disp: u32) -> (out_name, out_disp: u32, was_stripped: bool) {
	out_name = name
	out_disp = disp
	if name == 0 {return}
	kind, known := kobject_kind(task, name)
	if known && immovable_kobject(kind) {
		sync.mutex_lock(&stripped_mu)
		listed := false
		for held in stripped[:stripped_count] {
			if held == name {listed = true}
		}
		if !listed && stripped_count < len(stripped) {
			stripped[stripped_count] = name
			stripped_count += 1
		}
		sync.mutex_unlock(&stripped_mu)
		return 0, MACH_MSG_TYPE_COPY_SEND, true
	}
	return
}

// Free the kept rights whose app has ended. A dead name pins nothing.
sweep_stripped :: proc(task: u32) -> (freed: int) {
	sync.mutex_lock(&stripped_mu)
	defer sync.mutex_unlock(&stripped_mu)
	for index := stripped_count - 1; index >= 0; index -= 1 {
		refs: u32
		if port_get_refs(task, stripped[index], MACH_PORT_RIGHT_DEAD_NAME, &refs) != 0 || refs == 0 {continue}
		port_mod_refs(task, stripped[index], MACH_PORT_RIGHT_DEAD_NAME, -i32(refs))
		stripped_count -= 1
		stripped[index] = stripped[stripped_count]
		freed += 1
	}
	return
}

// Rewrite guarded descriptors down to plain port descriptors and strip
// immovable sends. msgh_size shrinks by 4 bytes per guarded descriptor.
prepare_forward :: proc(task: u32, buf: []u8, size: u32) -> (out_size: u32, nulled: int, ok: bool) {
	out_size = size
	bits, bits_ok := load_u32(buf, 0)
	if !bits_ok {return}
	if bits & MACH_MSGH_BITS_COMPLEX == 0 {return out_size, nulled, true}
	if int(size) < HEADER_SIZE + 4 {return}
	count, count_ok := load_u32(buf, HEADER_SIZE)
	if !count_ok || count > 1024 {return}
	read := HEADER_SIZE + 4
	write := read
	limit := int(size)
	for _ in 0 ..< int(count) {
		if read + 12 > limit {return}
		desc_type, disp, type_ok := desc_type_disp(buf, read)
		if !type_ok {return}
		step, step_ok := desc_user_size(desc_type)
		if !step_ok || read + step > limit {return}
		if desc_type == DESC_GUARDED {
			name, name_ok := load_u32(buf, read + 12)
			guard, guard_ok := load_u64(buf, read)
			if !name_ok || !guard_ok {return}
			out_name, out_disp, stripped := strip_port(task, name, disp)
			if !stripped && name != 0 && port_unguard(task, name, guard) != 0 {
				out_name = 0
				out_disp = MACH_MSG_TYPE_COPY_SEND
				stripped = true
			}
			if stripped {nulled += 1}
			if !store_port_desc(buf, write, out_name, out_disp) {return}
			write += 12
			read += step
			continue
		}
		if desc_type == DESC_PORT {
			name, name_ok := load_u32(buf, read)
			if !name_ok {return}
			out_name, out_disp, stripped := strip_port(task, name, disp)
			if stripped {nulled += 1}
			if write != read || stripped {
				if !store_port_desc(buf, write, out_name, out_disp) {return}
			}
			write += step
			read += step
			continue
		}
		// The kernel mapped out-of-line memory into this task on receive.
		// Hand the mapping on with the message, or every relayed commit leaks it.
		if desc_type == DESC_OOL || desc_type == DESC_OOL_VOLATILE {buf[read + 8] = 1}
		if write != read {move_tail(buf, write, read, step)}
		write += step
		read += step
	}
	move_tail(buf, write, read, limit - read)
	out_size = u32(write + (limit - read))
	if !store_u32(buf, 4, out_size) {return}
	return out_size, nulled, true
}

MPO_REPLY_PORT :: u32(0x1000)

Reply_Options :: struct {
	flags:    u32,
	qlimit:   u32,
	reserved: [2]u64,
}

ensure_reply_port :: proc(task: u32, reply: ^u32) -> bool {
	if reply^ != 0 {return true}
	options := Reply_Options {
		flags = MPO_REPLY_PORT,
	}
	name: u32
	code := port_construct(task, rawptr(&options), 0, &name)
	if code != 0 || name == 0 {
		line: [80]u8
		written := fmt.bprintf(line[:], "display reply: construct %d\n", code)
		if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
		return false
	}
	reply^ = name
	return true
}

// A connection Shoji handed the app. upstream is the WindowServer port from
// the reply. port is the receive right the app sends to instead. Shoji keeps
// no send right to port: the apps hold them all, so the kernel's no-senders
// notice says the last app holding the connection is gone.
Upstream :: struct {
	endpoint: ^Endpoint,
	port:     u32,
	upstream: u32,
	reply:    u32,
	held:     i32, // user references Shoji holds on upstream
	pending:  int, // replies that name port and have not been sent yet
	rearm:    bool, // a no-senders notice arrived while a reply was pending
	fixed:    bool, // registered under a service name: never closed
	pid:      u32, // the app that sends here; 0 before the first message
	shared:   bool, // more than one app sends here
}

PROXY_LIMIT :: 1024

proxy_mu: sync.Mutex
proxies: [PROXY_LIMIT]^Upstream
proxy_count: int
proxies_closed: u64
reply_port_notes: int

// mach_port_kobject reports 0 or 0xffffffff for a user receive right.
// Memory and IOKit objects report a real kernel type and must stay direct.
proxy_port :: proc(task, name: u32) -> bool {
	if name == 0 {return false}
	kind, known := kobject_kind(task, name)
	if !known {return true}
	return kind == 0 || kind == 0xffffffff
}

note_reply_port :: proc(action: string, name, kind, proxy: u32) {
	if reply_port_notes >= 24 {return}
	reply_port_notes += 1
	line: [120]u8
	written := fmt.bprintf(line[:], "display %s: port %d kind %d proxy %d\n", action, name, kind, proxy)
	if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
}

// The pid the kernel recorded for the sender. 0 when the trailer is missing.
sender_pid :: proc "contextless" (buf: []u8) -> u32 {
	token, ok := audit_token(buf)
	if !ok {return 0}
	return audit_pid(&token)
}

// Ask for one notice when no app holds a send right to the proxy.
watch_senders :: proc(link: ^Upstream) {
	previous: u32
	if port_request_notification(link.endpoint.task, link.port, MACH_NOTIFY_NO_SENDERS, 0, link.port, MACH_MSG_TYPE_MAKE_SEND_ONCE, &previous) != 0 {return}
	if previous != 0 {port_deallocate(link.endpoint.task, previous)}
}

// A kernel notice on a proxy port. ok is false for an app's message.
kernel_notice :: proc "contextless" (buf: []u8) -> (id: u32, ok: bool) {
	id, ok = load_u32(buf, 20)
	if !ok || id < MACH_NOTIFY_FIRST || id > MACH_NOTIFY_LAST {return 0, false}
	token, audit_ok := audit_token(buf)
	if !audit_ok || audit_pid(&token) != 0 {return 0, false}
	return id, true
}

// Give back held user references. The port is a dead name when its owner
// ended first, and a dead name is not freed by releasing send rights.
drop_sends :: proc(task, name: u32, held: i32) {
	if held <= 0 {return}
	if port_mod_refs(task, name, MACH_PORT_RIGHT_SEND, -held) == 0 {return}
	refs: u32
	if port_get_refs(task, name, MACH_PORT_RIGHT_DEAD_NAME, &refs) != 0 || refs == 0 {return}
	port_mod_refs(task, name, MACH_PORT_RIGHT_DEAD_NAME, -min(i32(refs), held))
}

// The last app send right is gone. Close the link unless a reply that names
// the port is still on its way, or a later reply already made a new right.
// Dropping upstream is what tells WindowServer the app's connection ended.
close_if_unused :: proc(link: ^Upstream) -> (closed: bool) {
	task := link.endpoint.task
	sync.mutex_lock(&proxy_mu)
	if link.fixed {
		sync.mutex_unlock(&proxy_mu)
		return false
	}
	if link.pending > 0 {
		link.rearm = true
		sync.mutex_unlock(&proxy_mu)
		return false
	}
	status: Port_Status
	count := u32(size_of(Port_Status) / 4)
	if port_get_attributes(task, link.port, MACH_PORT_RECEIVE_STATUS, &status, &count) == 0 && status.srights != 0 {
		watch_senders(link)
		sync.mutex_unlock(&proxy_mu)
		return false
	}
	for i in 0 ..< proxy_count {
		if proxies[i] != link {continue}
		proxy_count -= 1
		proxies[i] = proxies[proxy_count]
		proxies[proxy_count] = nil
		break
	}
	proxies_closed += 1
	closed_total, open := proxies_closed, proxy_count
	// The app is gone when no other connection of its own is left open.
	gone := link.pid != 0 && !link.shared
	for i in 0 ..< proxy_count {
		if !gone {break}
		gone = proxies[i].shared || proxies[i].pid != link.pid
	}
	sync.mutex_unlock(&proxy_mu)
	if gone {
		sync.mutex_lock(&link.endpoint.wire_mu)
		txn.wire_remove_owner(&link.endpoint.wire, link.pid)
		sync.mutex_unlock(&link.endpoint.wire_mu)
		sync.mutex_lock(&link.endpoint.interests_mu)
		interests_drop(&link.endpoint.interests, link.pid)
		sync.mutex_unlock(&link.endpoint.interests_mu)
		sweep_stripped(task)
	}
	// One line each time the count doubles: connections do end.
	if closed_total & (closed_total - 1) == 0 {
		line: [80]u8
		written := fmt.bprintf(line[:], "display proxy: %d closed, %d open\n", closed_total, open)
		if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
	}
	drop_sends(task, link.upstream, link.held)
	port_destroy(task, link.port)
	if link.reply != 0 {port_destroy(task, link.reply)}
	return true
}

// The reply that named the proxy has left, sent or not.
release_proxy :: proc(link: ^Upstream) {
	sync.mutex_lock(&proxy_mu)
	link.pending -= 1
	if link.pending == 0 && link.rearm {
		link.rearm = false
		watch_senders(link)
	}
	sync.mutex_unlock(&proxy_mu)
}

serve_upstream :: proc(data: rawptr) {
	link := cast(^Upstream)data
	raw, err := mem.alloc(1 << 20, 16)
	if err != nil {return}
	defer mem.free(raw)
	buf := mem.byte_slice(raw, 1 << 20)
	for !link.endpoint.quit {
		code := mach_msg(&buf[0], receive_options(false), 0, u32(len(buf)), link.port, 0, 0)
		if code != 0 {return}
		if id, notice := kernel_notice(buf); notice {
			if id == MACH_NOTIFY_NO_SENDERS && close_if_unused(link) {
				mem.free(link)
				return
			}
			continue
		}
		if _, control := is_control(buf); control {continue}
		pid := sender_pid(buf)
		if pid != link.pid && pid != 0 {
			sync.mutex_lock(&proxy_mu)
			if link.pid == 0 {link.pid = pid} else {link.shared = true}
			sync.mutex_unlock(&proxy_mu)
		}
		if forward(link.endpoint, link.upstream, &link.reply, buf, pid) {
			sync.atomic_add(&link.endpoint.fed, 1)
		}
	}
}

// One Shoji receive right per WindowServer connection port. Later replies
// that carry the same port reuse it, so the app does not keep a direct send.
// The caller owns one pending count and gives it back with release_proxy.
proxy_for :: proc(endpoint: ^Endpoint, upstream: u32, fixed := false) -> ^Upstream {
	sync.mutex_lock(&proxy_mu)
	defer sync.mutex_unlock(&proxy_mu)
	for i in 0 ..< proxy_count {
		if proxies[i].upstream == upstream {
			proxies[i].held += 1
			proxies[i].pending += 1
			return proxies[i]
		}
	}
	if proxy_count >= len(proxies) {return nil}
	port: u32
	if port_allocate(endpoint.task, MACH_PORT_RIGHT_RECEIVE, &port) != 0 {return nil}
	raw, err := mem.alloc(size_of(Upstream), align_of(Upstream))
	if err != nil {
		port_destroy(endpoint.task, port)
		return nil
	}
	link := cast(^Upstream)raw
	link^ = Upstream {
		endpoint = endpoint,
		port     = port,
		upstream = upstream,
		held     = 1,
		pending  = 1,
		rearm    = !fixed,
		fixed    = fixed,
	}
	proxies[proxy_count] = link
	proxy_count += 1
	thread.create_and_start_with_data(link, serve_upstream, nil, .Normal, true)
	return link
}

WRAP_LIMIT :: 64

// Replace connection send rights in a reply. The original right stays here
// and becomes the upstream of the proxy. MAKE_SEND gives the app the only
// kind of send right the proxy has. used lists the links the reply names.
wrap_reply_ports :: proc(endpoint: ^Endpoint, buf: []u8, size: u32, used: ^[WRAP_LIMIT]^Upstream) -> (used_count: int) {
	bits, bits_ok := load_u32(buf, 0)
	if !bits_ok || bits & MACH_MSGH_BITS_COMPLEX == 0 {return}
	if int(size) < HEADER_SIZE + 4 {return}
	count, count_ok := load_u32(buf, HEADER_SIZE)
	if !count_ok || count > 1024 {return}
	pos := HEADER_SIZE + 4
	limit := int(size)
	for _ in 0 ..< int(count) {
		if pos + 12 > limit {return}
		desc_type, disp, type_ok := desc_type_disp(buf, pos)
		if !type_ok {return}
		step, step_ok := desc_user_size(desc_type)
		if !step_ok || pos + step > limit {return}
		send := disp == MACH_MSG_TYPE_MOVE_SEND || disp == MACH_MSG_TYPE_COPY_SEND || disp == MACH_MSG_TYPE_MAKE_SEND
		if desc_type == DESC_PORT && send {
			name, name_ok := load_u32(buf, pos)
			kind, known := kobject_kind(endpoint.task, name)
			if name_ok && used_count < WRAP_LIMIT && proxy_port(endpoint.task, name) {
				link := proxy_for(endpoint, name)
				note_reply_port("proxy", name, kind, link != nil ? link.port : 0)
				if link != nil {
					used[used_count] = link
					used_count += 1
					store_port_desc(buf, pos, link.port, MACH_MSG_TYPE_MAKE_SEND)
				}
			} else if name_ok && name != 0 {
				note_reply_port("keep", name, known ? kind : 0, 0)
			}
		}
		pos += step
	}
	return
}

// WindowServer replies to our reply port. Hand that message to the client's
// send-once. Moving the client's reply as the destination is legal; moving it
// again as a local port is the ILLEGAL_MOVE that killed the server.
relay_reply :: proc(endpoint: ^Endpoint, reply_port, client_reply: u32, buf: []u8) -> bool {
	options := MACH_RECEIVE | MACH_RCV_TIMEOUT | MACH_RCV_GUARDED_DESC
	code := mach_msg(&buf[0], options, 0, u32(len(buf)), reply_port, 3000, 0)
	if code != 0 {
		line: [80]u8
		written := fmt.bprintf(line[:], "display relay: recv %d\n", code)
		if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
		return false
	}
	bits, bits_ok := load_u32(buf, 0)
	size, size_ok := load_u32(buf, 4)
	if !bits_ok || !size_ok || size < u32(HEADER_SIZE) || int(size) > len(buf) {return false}
	prepared, _, prepared_ok := prepare_forward(endpoint.task, buf, size)
	if !prepared_ok {return false}
	used: [WRAP_LIMIT]^Upstream
	used_count := wrap_reply_ports(endpoint, buf, prepared, &used)
	defer for link in used[:used_count] {release_proxy(link)}
	voucher, voucher_ok := load_u32(buf, 16)
	if !voucher_ok {return false}
	outgoing := MACH_MSG_TYPE_MOVE_SEND_ONCE | (bits & 0xffff0000)
	if voucher == 0 {outgoing &~= 0x00ff0000}
	if !store_u32(buf, 0, outgoing) {return false}
	if !store_u32(buf, 4, prepared) {return false}
	if !store_u32(buf, 8, client_reply) {return false}
	if !store_u32(buf, 12, 0) {return false}
	if voucher == 0 && !store_u32(buf, 16, 0) {return false}
	code = mach_msg(&buf[0], MACH_SEND, prepared, 0, 0, 0, 0)
	if code != 0 {
		line: [80]u8
		written := fmt.bprintf(line[:], "display relay: send %d\n", code)
		if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
		return false
	}
	return true
}

note_forward :: proc(msg_id, bits, size, reply: u32, nulled: int) {
	if forward_notes >= 8 {return}
	forward_notes += 1
	line: [160]u8
	name := session_message_name(msg_id)
	written: string
	if name != "" {
		written = fmt.bprintf(line[:], "display forward: %s id %d bits %x size %d reply %d nulled %d\n", name, msg_id, bits, size, reply, nulled)
	} else {
		written = fmt.bprintf(line[:], "display forward: id %d bits %x size %d reply %d nulled %d\n", msg_id, bits, size, reply, nulled)
	}
	if len(written) > 0 {
		_, _ = os.write(os.stderr, transmute([]u8)written)
	}
}

// Rewrite the received header and send msgh_size bytes (no trailer).
// Remote becomes a COPY_SEND of the WindowServer port. A non-zero client
// reply is not placed in the local slot: that send-once is immovable there.
// Shoji makes its own reply port, then moves the client's send-once only as
// the destination of WindowServer's answer.
// Zero the alpha of each forwarded window on the real WindowServer so only the
// hosted copies show. The wire table was already read, so the host still places
// each copy where the app asked. Partial: this hides only windows the app sets
// its own alpha on (0x03), and an alpha-0 window still takes clicks; the
// complete, input-passing hide (system alpha 0x0e plus an empty event shape
// 0x45) is the Dock conceal path folded in at I6.
suppress_transaction :: proc(endpoint: ^Endpoint, buf: []u8, size: u32, pid: u32) {
	if !endpoint.suppress || endpoint.profile.message == 0 || int(size) > len(buf) {return}
	// I7: leave an app Shoji cannot safely drive on the native path, unhidden.
	if !scope_supported(&endpoint.scope, pid) {return}
	msg := buf[:size]
	id, id_ok := load_u32(msg, 20)
	if !id_ok || id != endpoint.profile.message {return}
	ops, ops_ok := txn.transaction_ops(msg)
	if !ops_ok {return}
	// Hold the wire lock: transaction_hide_windows reads the wire's per-window
	// context to hide only windows Shoji can host.
	sync.mutex_lock(&endpoint.wire_mu)
	_ = txn.transaction_hide_windows(endpoint.profile, ops, &endpoint.wire)
	sync.mutex_unlock(&endpoint.wire_mu)
}

forward :: proc(endpoint: ^Endpoint, upstream: u32, reply_port: ^u32, buf: []u8, pid: u32) -> bool {
	if upstream == 0 || reply_port == nil || len(buf) < HEADER_SIZE {return false}
	bits, bits_ok := load_u32(buf, 0)
	size, size_ok := load_u32(buf, 4)
	if !bits_ok || !size_ok || size < u32(HEADER_SIZE) || int(size) > len(buf) {return false}
	// Read the app context before prepare_forward rewrites the message.
	note_window_layer_context(endpoint, buf, size, pid)
	note_transaction(endpoint, buf, size, pid)
	suppress_transaction(endpoint, buf, size, pid)
	note_terminate_window(endpoint, buf, size)
	sync.mutex_lock(&endpoint.interests_mu)
	size, _ = merge_process_interests(&endpoint.interests, buf, size, pid)
	sync.mutex_unlock(&endpoint.interests_mu)
	reply, _, reply_ok := received_reply(buf)
	if !reply_ok {return false}
	voucher, voucher_ok := load_u32(buf, 16)
	if !voucher_ok {return false}
	prepared, nulled, prepared_ok := prepare_forward(endpoint.task, buf, size)
	msg_id, _ := load_u32(buf, 20)
	note_forward(msg_id, bits, prepared, reply, nulled)
	if window, known := screen_lock_window(buf, size); known {
		endpoint.screen_lock_window = window
	}
	if !prepared_ok {return false}
	size = prepared
	// Bit 31 is the complex flag. Bits 16-30 are the voucher and the kernel flags.
	outgoing := MACH_MSG_TYPE_COPY_SEND | (bits & 0xffff0000)
	if voucher == 0 {outgoing &~= 0x00ff0000}
	local := u32(0)
	if reply != 0 {
		if !ensure_reply_port(endpoint.task, reply_port) {return false}
		outgoing |= MACH_MSG_TYPE_MAKE_SEND_ONCE << 8
		local = reply_port^
	}
	if !store_u32(buf, 0, outgoing) {return false}
	if !store_u32(buf, 8, upstream) {return false}
	if !store_u32(buf, 12, local) {return false}
	if voucher == 0 && !store_u32(buf, 16, 0) {return false}
	code := mach_msg(&buf[0], MACH_SEND, size, 0, 0, 0, 0)
	if code != 0 {
		if forward_fail_notes < 16 {
			forward_fail_notes += 1
			line: [96]u8
			written := fmt.bprintf(line[:], "display forward: mach_msg %d id %d upstream %d\n", code, msg_id, upstream)
			if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
		}
		// The request did not leave. Drop the app's send-once so its wait
		// ends with an error instead of blocking for an answer that cannot come.
		if reply != 0 {port_deallocate(endpoint.task, reply)}
		return false
	}
	if reply == 0 {return true}
	return relay_reply(endpoint, reply_port^, reply, buf)
}

serve :: proc(endpoint: ^Endpoint) {
	if endpoint.port == 0 {return}
	raw, err := mem.alloc(1 << 20, 16)
	if err != nil {return}
	defer mem.free(raw)
	buf := mem.byte_slice(raw, 1 << 20)
	for !endpoint.quit {
		code := mach_msg(&buf[0], receive_options(false), 0, u32(len(buf)), endpoint.port, 0, 0)
		if code != 0 {
			fmt.eprintf("display receive: %d\n", code)
			return
		}
		if command, control := is_control(buf); control {
			token, audit_ok := audit_token(buf)
			pid := audit_ok ? audit_pid(&token) : 0
			if !audit_ok || pid == 0 {
				send_reply(buf, command, STATUS_DENIED, 0, 0, 0, 0)
				continue
			}
			dispatch(endpoint, buf, command, pid)
			continue
		}
		if forward(endpoint, endpoint.ws, &endpoint.reply, buf, sender_pid(buf)) {sync.atomic_add(&endpoint.fed, 1)}
	}
}

server_thread :: proc(t: ^thread.Thread) {
	serve(cast(^Endpoint)t.data)
}

serve_data :: proc(data: rawptr) {
	serve(cast(^Endpoint)data)
}

serve_cli :: proc() -> int {
	ws, ws_ok := lookup_window_server()
	if !ws_ok {
		fmt.eprintln("display: no WindowServer port")
		return 1
	}
	endpoint: Endpoint
	endpoint.ws = ws
	endpoint.task = task_self()
	build_buf: [32]u8
	build := os_build(build_buf[:])
	if profile, known := txn.txn_profile(build); known {
		endpoint.profile = profile
	} else {
		fmt.eprintln("display: no transaction profile for build", build)
	}
	// The buffer must hold the key name (get_env_buf writes it in to call
	// getenv) and then the value, so it is sized past the longest of either.
	env_buf: [64]u8
	if os.get_env_buf(env_buf[:], "SHOJI_DISPLAY_SUPPRESS") != "" {
		endpoint.suppress = true
		fmt.eprintln("display: suppressing forwarded originals")
	}
	if !listen(&endpoint, SERVICE_NAME) {
		fmt.eprintln("display: could not register", SERVICE_NAME)
		port_deallocate(endpoint.task, ws)
		return 1
	}
	// AppKit sends geometry and order to the render server, not to the
	// session port, so Shoji stands behind that name as well.
	if render, render_ok := lookup_service(RENDER_SERVER_NAME); render_ok {
		link := proxy_for(&endpoint, render, true)
		bp, bp_ok := bootstrap_port()
		registered := link != nil && bp_ok && port_insert(endpoint.task, link.port, link.port, MACH_MSG_TYPE_MAKE_SEND) == 0
		if !registered || bootstrap_register(bp, RENDER_SERVICE_NAME, link.port) != 0 {
			fmt.eprintln("display: could not register", RENDER_SERVICE_NAME)
			port_destroy(endpoint.task, endpoint.port)
			port_deallocate(endpoint.task, ws)
			return 1
		}
	} else {
		fmt.eprintln("display: no render server port")
		port_destroy(endpoint.task, endpoint.port)
		port_deallocate(endpoint.task, ws)
		return 1
	}
	starting := "display: starting\n"
	_, _ = os.write(os.stderr, transmute([]u8)starting)
	thread.create_and_start_with_data(&endpoint, serve_data, nil, .Normal, true)
	if !open_host_window() {
		fmt.eprintln("display: no host window")
		port_destroy(endpoint.task, endpoint.port)
		port_deallocate(endpoint.task, ws)
		return 1
	}
	ready := "ready\n"
	_, _ = os.write(os.stdout, transmute([]u8)ready)
	host_until_quit(&endpoint)
	fmt.eprintln("display: serve returned")
	port_destroy(endpoint.task, endpoint.port)
	if endpoint.reply != 0 {port_destroy(endpoint.task, endpoint.reply)}
	port_deallocate(endpoint.task, ws)
	return 0
}
