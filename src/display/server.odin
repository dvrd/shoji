package display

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
	wire:               Wire,
	profile:            Txn_Profile, // zero on a build with no profile: no transaction is read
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
		window := wire_hit(&endpoint.wire, x, y)
		sync.mutex_unlock(&endpoint.wire_mu)
		send_reply(buf, command, STATUS_OK, u64(window), 0, 0, 0)
	case u32(Command.Status):
		if !owns(scene, u32(a0), pid) {
			send_reply(buf, command, STATUS_DENIED, 0, 0, 0, 0)
			return
		}
		sync.mutex_lock(&endpoint.wire_mu)
		transactions, shown := endpoint.wire.transactions, wire_shown_count(&endpoint.wire)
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

forward_fail_noted: bool
forward_notes: int
transaction_notes: int

WIRE_PLACED :: u64(1)
WIRE_SHAPED :: u64(2)
WIRE_VISIBLE :: u64(4)
WIRE_ORDERED :: u64(8)

// One window as the app's transactions left it. The stack index, bottom
// first, is in the bits above the flags when the window is ordered in.
wire_window :: proc(endpoint: ^Endpoint, id: u32) -> (window: Wire_Window, flags, transactions: u64, found: bool) {
	sync.mutex_lock(&endpoint.wire_mu)
	defer sync.mutex_unlock(&endpoint.wire_mu)
	transactions = endpoint.wire.transactions
	index := wire_find(&endpoint.wire, id)
	if index < 0 {return}
	window = endpoint.wire.windows[index]
	if window.placed {flags |= WIRE_PLACED}
	if window.shaped {flags |= WIRE_SHAPED}
	if window.visible {flags |= WIRE_VISIBLE}
	if depth := wire_stack_index(&endpoint.wire, id); depth >= 0 {
		flags |= WIRE_ORDERED | u64(depth) << 8
	}
	return window, flags, transactions, true
}

// Read the app's SLSTxn before the message is rewritten. An op this build
// does not decode is logged with its bytes so the table can grow from a run.
note_transaction :: proc(endpoint: ^Endpoint, buf: []u8, size: u32) {
	if int(size) > len(buf) {return}
	msg := buf[:size]
	sync.mutex_lock(&endpoint.wire_mu)
	parsed, complete, found := wire_note(&endpoint.wire, endpoint.profile, msg)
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
	ops, _ := transaction_ops(msg)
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
	wire_remove(&endpoint.wire, window)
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

// Moving an immovable thread or task send into userspace WindowServer is
// EXC_GUARD. A normal send-once is legal and may be the connection right,
// so only a known immovable kobject is replaced with a null copy-send.
// The original right stays in this task: deallocating a pinned send is fatal.
strip_port :: proc(task, name, disp: u32) -> (out_name, out_disp: u32, stripped: bool) {
	out_name = name
	out_disp = disp
	if name == 0 {return}
	kind, known := kobject_kind(task, name)
	if known && immovable_kobject(kind) {
		return 0, MACH_MSG_TYPE_COPY_SEND, true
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
// the reply. port is the receive right the app sends to instead.
Upstream :: struct {
	endpoint: ^Endpoint,
	port:     u32,
	upstream: u32,
	reply:    u32,
}

proxy_mu: sync.Mutex
proxies: [64]^Upstream
proxy_count: int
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

serve_upstream :: proc(data: rawptr) {
	link := cast(^Upstream)data
	raw, err := mem.alloc(1 << 20, 16)
	if err != nil {return}
	defer mem.free(raw)
	buf := mem.byte_slice(raw, 1 << 20)
	for !link.endpoint.quit {
		code := mach_msg(&buf[0], receive_options(false), 0, u32(len(buf)), link.port, 0, 0)
		if code != 0 {return}
		if _, control := is_control(buf); control {continue}
		if forward(link.endpoint, link.upstream, &link.reply, buf) {
			link.endpoint.fed += 1
		}
	}
}

// One Shoji receive right per WindowServer connection port. Later replies
// that carry the same port reuse it, so the app does not keep a direct send.
proxy_for :: proc(endpoint: ^Endpoint, upstream: u32) -> u32 {
	sync.mutex_lock(&proxy_mu)
	for i in 0 ..< proxy_count {
		if proxies[i].upstream == upstream {
			port := proxies[i].port
			sync.mutex_unlock(&proxy_mu)
			return port
		}
	}
	if proxy_count >= len(proxies) {
		sync.mutex_unlock(&proxy_mu)
		return 0
	}
	port: u32
	if port_allocate(endpoint.task, MACH_PORT_RIGHT_RECEIVE, &port) != 0 {
		sync.mutex_unlock(&proxy_mu)
		return 0
	}
	if port_insert(endpoint.task, port, port, MACH_MSG_TYPE_MAKE_SEND) != 0 {
		port_destroy(endpoint.task, port)
		sync.mutex_unlock(&proxy_mu)
		return 0
	}
	raw, err := mem.alloc(size_of(Upstream), align_of(Upstream))
	if err != nil {
		port_destroy(endpoint.task, port)
		sync.mutex_unlock(&proxy_mu)
		return 0
	}
	link := cast(^Upstream)raw
	link^ = Upstream {
		endpoint = endpoint,
		port = port,
		upstream = upstream,
	}
	proxies[proxy_count] = link
	proxy_count += 1
	sync.mutex_unlock(&proxy_mu)
	thread.create_and_start_with_data(link, serve_upstream, nil, .Normal, true)
	return port
}

// Replace connection send rights in a reply. The original right stays here
// and becomes the upstream of the proxy. COPY_SEND leaves that proxy usable
// for the next reply that names the same port.
wrap_reply_ports :: proc(endpoint: ^Endpoint, buf: []u8, size: u32) {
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
			if name_ok && proxy_port(endpoint.task, name) {
				proxy := proxy_for(endpoint, name)
				note_reply_port("proxy", name, kind, proxy)
				if proxy != 0 {
					store_port_desc(buf, pos, proxy, MACH_MSG_TYPE_COPY_SEND)
				}
			} else if name_ok && name != 0 {
				note_reply_port("keep", name, known ? kind : 0, 0)
			}
		}
		pos += step
	}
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
	wrap_reply_ports(endpoint, buf, prepared)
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
forward :: proc(endpoint: ^Endpoint, upstream: u32, reply_port: ^u32, buf: []u8) -> bool {
	if upstream == 0 || reply_port == nil || len(buf) < HEADER_SIZE {return false}
	bits, bits_ok := load_u32(buf, 0)
	size, size_ok := load_u32(buf, 4)
	if !bits_ok || !size_ok || size < u32(HEADER_SIZE) || int(size) > len(buf) {return false}
	// Read the app context before prepare_forward rewrites the message.
	note_window_layer_context(endpoint, buf, size)
	note_transaction(endpoint, buf, size)
	note_terminate_window(endpoint, buf, size)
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
		if !forward_fail_noted {
			forward_fail_noted = true
			line: [80]u8
			written := fmt.bprintf(line[:], "display forward: mach_msg %d\n", code)
			if len(written) > 0 {_, _ = os.write(os.stderr, transmute([]u8)written)}
		}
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
		if forward(endpoint, endpoint.ws, &endpoint.reply, buf) {endpoint.fed += 1}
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
	if profile, known := txn_profile(build); known {
		endpoint.profile = profile
	} else {
		fmt.eprintln("display: no transaction profile for build", build)
	}
	if !listen(&endpoint, SERVICE_NAME) {
		fmt.eprintln("display: could not register", SERVICE_NAME)
		port_deallocate(endpoint.task, ws)
		return 1
	}
	// AppKit sends geometry and order to the render server, not to the
	// session port, so Shoji stands behind that name as well.
	if render, render_ok := lookup_service(RENDER_SERVER_NAME); render_ok {
		proxy := proxy_for(&endpoint, render)
		bp, bp_ok := bootstrap_port()
		if proxy == 0 || !bp_ok || bootstrap_register(bp, RENDER_SERVICE_NAME, proxy) != 0 {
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
