package display

import "core:fmt"

CALL_TIMEOUT_MS :: u32(3000)

call :: proc(port, command: u32, arg0, arg1, arg2, arg3: u64) -> (reply: Reply, ok: bool) {
	if port == 0 {return}
	task := task_self()
	reply_port: u32
	if port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &reply_port) != 0 {return}
	defer port_destroy(task, reply_port)
	Align :: struct #align(16) {bytes: [256]u8}
	request: Align
	n, packed := pack_request(request.bytes[:], port, reply_port, command, arg0, arg1, arg2, arg3)
	if !packed {return}
	if code := mach_msg(&request.bytes[0], MACH_SEND, u32(n), 0, 0, 0, 0); code != 0 {
		fmt.eprintf("display call: send %d port %d\n", code, port)
		return
	}
	incoming: Align
	code := mach_msg(
		&incoming.bytes[0],
		MACH_RECEIVE | MACH_RCV_TIMEOUT,
		0,
		u32(len(incoming.bytes)),
		reply_port,
		CALL_TIMEOUT_MS,
		0,
	)
	if code != 0 {
		fmt.eprintf("display call: recv %d port %d\n", code, port)
		return
	}
	reply, ok = unpack_reply(incoming.bytes[:])
	if !ok || reply.command != command {return {}, false}
	return reply, true
}

hello :: proc(port: u32) -> (id, pid: u32, ok: bool) {
	reply, call_ok := call(port, u32(Command.Hello), 0, 0, 0, 0)
	if !call_ok || reply.status != STATUS_OK || reply.arg0 == 0 {return}
	return u32(reply.arg0), u32(reply.arg1), true
}

// The topmost window under a global top-left point: its WindowServer id, 0
// for none.
hit :: proc(port, connection: u32, x, y: i32) -> (window: u32, status: i32, ok: bool) {
	reply, call_ok := call(port, u32(Command.Hit), u64(connection), pack_pair(x, y), 0, 0)
	if !call_ok {return 0, 0, false}
	return u32(reply.arg0), reply.status, true
}

// fed counts forwarded messages, shown the windows a host can show.
server_status :: proc(port, connection: u32) -> (fed, transactions, shown: u64, code: i32, ok: bool) {
	reply, call_ok := call(port, u32(Command.Status), u64(connection), 0, 0, 0)
	if !call_ok {return 0, 0, 0, 0, false}
	return reply.arg0, reply.arg1, reply.arg2, reply.status, true
}

quit :: proc(port, connection: u32) -> (status: i32, ok: bool) {
	reply, call_ok := call(port, u32(Command.Quit), u64(connection), 0, 0, 0)
	if !call_ok {return 0, false}
	return reply.status, true
}

// One window as the app's own transactions placed it. id is the WindowServer
// window id. x, y are top-left global. flags are the WIRE_ bits.
wire :: proc(port, connection, id: u32) -> (x, y, w, h: i32, flags, transactions: u64, status: i32, ok: bool) {
	reply, call_ok := call(port, u32(Command.Wire), u64(connection), u64(id), 0, 0)
	if !call_ok {return}
	x, y = unpack_pair(reply.arg0)
	w, h = unpack_pair(reply.arg1)
	return x, y, w, h, reply.arg2, reply.arg3, reply.status, true
}
