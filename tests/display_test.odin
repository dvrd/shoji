package tests

import display "../src/display"
import txn "../src/txn"
import "core:strings"
import "core:testing"
import "core:thread"
import "core:sys/posix"

@(test)
display_pack_keeps_negative_coordinates :: proc(t: ^testing.T) {
	packed := display.pack_pair(-10, -20)
	x, y := display.unpack_pair(packed)
	testing.expect_value(t, x, i32(-10))
	testing.expect_value(t, y, i32(-20))
}

display_show :: proc(wire: ^txn.Wire, id: u32, x, y, w, h: i32) {
	txn.wire_apply(wire, {kind = .Move, window = id, x = x, y = y})
	txn.wire_apply(wire, {kind = .Shape, window = id, w = w, h = h})
	txn.wire_apply(wire, {kind = .Tags, window = id, low = txn.TAG_VISIBLE})
	txn.wire_apply(wire, {kind = .Front, window = id})
}

@(test)
display_hit_returns_the_top_window_the_app_placed :: proc(t: ^testing.T) {
	wire: txn.Wire
	display_show(&wire, 11, 0, 0, 100, 100)
	display_show(&wire, 12, 50, 50, 100, 100)
	testing.expect_value(t, txn.wire_hit(&wire, 60, 60), u32(12))
	testing.expect_value(t, txn.wire_hit(&wire, 10, 10), u32(11))
	testing.expect_value(t, txn.wire_hit(&wire, 200, 200), u32(0))
	// Half-open, and negative origins work.
	display_show(&wire, 13, -20, -20, 10, 10)
	testing.expect_value(t, txn.wire_hit(&wire, -15, -15), u32(13))
	testing.expect_value(t, txn.wire_hit(&wire, -10, -10), u32(0))
	// Hidden and ordered-out windows are not hit; the one below is.
	txn.wire_apply(&wire, {kind = .Tags, window = 12, low = txn.TAG_VISIBLE, clear = true})
	testing.expect_value(t, txn.wire_hit(&wire, 60, 60), u32(11))
	txn.wire_apply(&wire, {kind = .Order, window = 11, order = 0})
	testing.expect_value(t, txn.wire_hit(&wire, 60, 60), u32(0))
	// A miniaturized window is neither hit nor shown until it comes back.
	txn.wire_apply(&wire, {kind = .Tags, window = 13, high = txn.TAG_HIGH_MINIATURIZED})
	testing.expect_value(t, txn.wire_hit(&wire, -15, -15), u32(0))
	txn.wire_apply(&wire, {kind = .Tags, window = 13, high = txn.TAG_HIGH_MINIATURIZED, clear = true})
	testing.expect_value(t, txn.wire_hit(&wire, -15, -15), u32(13))
	// Shown needs a context as well.
	testing.expect_value(t, txn.wire_shown_count(&wire), 0)
	testing.expect(t, txn.wire_bind(&wire, 13, 130))
	testing.expect_value(t, txn.wire_shown_count(&wire), 1)
}

@(test)
display_connections_belong_to_the_pid_that_opened_them :: proc(t: ^testing.T) {
	scene: display.Scene
	connection, status := display.open_connection(&scene, 4)
	testing.expect_value(t, status, display.STATUS_OK)
	testing.expect(t, display.owns(&scene, connection, 4))
	testing.expect(t, !display.owns(&scene, connection, 9))
	testing.expect(t, !display.owns(&scene, 0, 4))
	_, denied := display.open_connection(&scene, 0)
	testing.expect_value(t, denied, display.STATUS_DENIED)
	testing.expect_value(t, display.connection_count(&scene), 1)
}

display_test_name :: proc(buf: []u8, pid: int, stamp: u64) -> (cstring, bool) {
	n := 0
	prefix := "com.shoji.display."
	for ch in prefix {
		if n >= len(buf) - 1 {return nil, false}
		buf[n] = u8(ch)
		n += 1
	}
	write_dec :: proc(dst: []u8, at: int, value: u64) -> (int, bool) {
		if value == 0 {
			if at >= len(dst) {return at, false}
			dst[at] = '0'
			return at + 1, true
		}
		tmp: [20]u8
		count := 0
		rest := value
		for rest > 0 {
			tmp[count] = u8('0' + rest % 10)
			rest /= 10
			count += 1
		}
		if at + count >= len(dst) {return at, false}
		for index := count - 1; index >= 0; index -= 1 {
			dst[at + (count - 1 - index)] = tmp[index]
		}
		return at + count, true
	}
	next, ok := write_dec(buf, n, u64(pid))
	if !ok || next >= len(buf) - 1 {return nil, false}
	n = next
	buf[n] = '.'
	n += 1
	next, ok = write_dec(buf, n, stamp)
	if !ok || next >= len(buf) {return nil, false}
	n = next
	buf[n] = 0
	return cstring(&buf[0]), true
}

@(test)
display_screen_lock_window_needs_the_full_request :: proc(t: ^testing.T) {
	testing.expect_value(t, display.session_message_name(display.GET_SESSION_PORT), "GetSessionPort")
	testing.expect_value(t, display.session_message_name(display.COPY_SESSION_CLIENT_DICTIONARY), "CopySessionClientDictionary")
	testing.expect_value(t, display.session_message_name(display.SET_SESSION_SCREEN_LOCK_WINDOW), "SetSessionScreenLockWindow")
	testing.expect_value(t, display.session_message_name(display.GET_DISPLAY_SYSTEM_STATE), "GetDisplaySystemState")
	testing.expect_value(t, display.session_message_name(display.GET_DISPLAY_SHMEM), "GetDisplayShmem")
	testing.expect_value(t, display.session_message_name(99), "")

	full: [40]u8
	testing.expect(t, display.store_u32(full[:], 4, display.SCREEN_LOCK_REQUEST_SIZE))
	testing.expect(t, display.store_u32(full[:], 20, display.SET_SESSION_SCREEN_LOCK_WINDOW))
	testing.expect(t, display.store_u32(full[:], 32, 7))
	testing.expect(t, display.store_u32(full[:], display.SCREEN_LOCK_WINDOW_OFFSET, 6268))
	window, ok := display.screen_lock_window(full[:], 40)
	testing.expect(t, ok)
	testing.expect_value(t, window, u32(6268))

	short, short_ok := display.screen_lock_window(full[:], 24)
	testing.expect(t, !short_ok)
	testing.expect_value(t, short, u32(0))

	testing.expect(t, display.store_u32(full[:], 0, display.MACH_MSGH_BITS_COMPLEX))
	_, complex_ok := display.screen_lock_window(full[:], 40)
	testing.expect(t, !complex_ok)

	testing.expect(t, display.store_u32(full[:], 0, 0))
	testing.expect(t, display.store_u32(full[:], 20, display.GET_SESSION_PORT))
	_, other_ok := display.screen_lock_window(full[:], 40)
	testing.expect(t, !other_ok)
}

@(test)
display_layer_context_from_the_app_message_binds_the_window :: proc(t: ^testing.T) {
	endpoint: display.Endpoint
	buf: [40]u8
	testing.expect(t, display.store_u32(buf[:], 4, display.LAYER_CONTEXT_REQUEST_SIZE))
	testing.expect(t, display.store_u32(buf[:], 20, display.SET_WINDOW_LAYER_CONTEXT))
	testing.expect(t, display.store_u32(buf[:], display.LAYER_CONTEXT_WINDOW_OFFSET, 0x1e4c))
	testing.expect(t, display.store_u32(buf[:], display.LAYER_CONTEXT_ID_OFFSET, 0x2d3011d1))
	testing.expect(t, display.note_window_layer_context(&endpoint, buf[:], display.LAYER_CONTEXT_REQUEST_SIZE))
	index := txn.wire_find(&endpoint.wire, 0x1e4c)
	testing.expect(t, index >= 0)
	if index < 0 {return}
	testing.expect_value(t, endpoint.wire.windows[index].ctx, u32(0x2d3011d1))

	// A complex message, another id, a short one, and a zero context bind nothing.
	other: display.Endpoint
	testing.expect(t, display.store_u32(buf[:], 0, display.MACH_MSGH_BITS_COMPLEX))
	testing.expect(t, !display.note_window_layer_context(&other, buf[:], display.LAYER_CONTEXT_REQUEST_SIZE))
	testing.expect(t, display.store_u32(buf[:], 0, 0))
	testing.expect(t, display.store_u32(buf[:], 20, display.GET_SESSION_PORT))
	testing.expect(t, !display.note_window_layer_context(&other, buf[:], display.LAYER_CONTEXT_REQUEST_SIZE))
	testing.expect(t, display.store_u32(buf[:], 20, display.SET_WINDOW_LAYER_CONTEXT))
	testing.expect(t, !display.note_window_layer_context(&other, buf[:], 0x24))
	testing.expect(t, display.store_u32(buf[:], display.LAYER_CONTEXT_ID_OFFSET, 0))
	testing.expect(t, !display.note_window_layer_context(&other, buf[:], display.LAYER_CONTEXT_REQUEST_SIZE))
	testing.expect_value(t, other.wire.count, 0)
}

@(test)
display_wire_layers_place_each_shown_window_in_the_host_view :: proc(t: ^testing.T) {
	wire: txn.Wire
	display_show(&wire, 7, 300, 200, 400, 300)
	display_show(&wire, 8, 250, 260, 200, 100)
	display_show(&wire, 9, 0, 0, 50, 50)
	layers: [4]txn.Wire_Layer
	// No context yet: nothing to host.
	testing.expect_value(t, txn.wire_layers(&wire, 0, 0, 640, layers[:]), 0)

	testing.expect(t, txn.wire_bind(&wire, 8, 80))
	testing.expect(t, txn.wire_bind(&wire, 7, 70))

	// Bottom of the stack first. y is measured up from the view's bottom edge.
	count := txn.wire_layers(&wire, 234, 184, 640, layers[:])
	testing.expect_value(t, count, 2)
	testing.expect_value(t, layers[0], txn.Wire_Layer{7, 70, 66, 324, 400, 300})
	testing.expect_value(t, layers[1], txn.Wire_Layer{8, 80, 16, 464, 200, 100})

	// Hidden, ordered out, and destroyed windows leave the view.
	txn.wire_apply(&wire, {kind = .Tags, window = 8, low = txn.TAG_VISIBLE, clear = true})
	testing.expect_value(t, txn.wire_layers(&wire, 234, 184, 640, layers[:]), 1)
	txn.wire_apply(&wire, {kind = .Order, window = 7, order = 0})
	testing.expect_value(t, txn.wire_layers(&wire, 234, 184, 640, layers[:]), 0)
	txn.wire_remove(&wire, 8)
	testing.expect(t, txn.wire_find(&wire, 8) < 0)
}

@(test)
display_prepare_forward_keeps_the_body_after_a_guarded_descriptor :: proc(t: ^testing.T) {
	// One type-4 descriptor (name 0) at byte 28, then body 10..17 at byte 44.
	// Compacting 16 bytes to 12 must leave that body at byte 40 and size 48.
	buf: [64]u8
	testing.expect(t, display.store_u32(buf[:], 0, display.MACH_MSGH_BITS_COMPLEX))
	testing.expect(t, display.store_u32(buf[:], 4, 52))
	testing.expect(t, display.store_u32(buf[:], display.HEADER_SIZE, 1))
	desc := display.HEADER_SIZE + 4
	guard_word := (u32(4) << 24) | (display.MACH_MSG_TYPE_COPY_SEND << 16)
	testing.expect(t, display.store_u32(buf[:], desc + 8, guard_word))
	body := [8]u8{10, 11, 12, 13, 14, 15, 16, 17}
	for b, i in body {
		buf[desc + 16 + i] = b
	}
	out_size, nulled, ok := display.prepare_forward(0, buf[:], 52)
	testing.expect(t, ok)
	testing.expect_value(t, nulled, 0)
	testing.expect_value(t, out_size, u32(48))
	stored, stored_ok := display.load_u32(buf[:], 4)
	testing.expect(t, stored_ok)
	testing.expect_value(t, stored, u32(48))
	for b, i in body {
		testing.expect_value(t, buf[40 + i], b)
	}
}

@(test)
display_forwards_non_control_and_serves_one_window :: proc(t: ^testing.T) {
	task := display.task_self()
	testing.expect(t, task != 0)
	fake: u32
	if code := display.port_allocate(task, display.MACH_PORT_RIGHT_RECEIVE, &fake); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	defer display.port_destroy(task, fake)
	if code := display.port_insert(task, fake, fake, display.MACH_MSG_TYPE_MAKE_SEND); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}

	name_buf: [128]u8
	stamp := u64(uintptr(&name_buf[0]))
	service_name, name_ok := display_test_name(name_buf[:], int(posix.getpid()), stamp)
	testing.expect(t, name_ok)
	if !name_ok {return}

	endpoint: display.Endpoint
	endpoint.ws = fake
	endpoint.task = task
	if !display.listen(&endpoint, service_name) {
		testing.expect(t, false)
		return
	}

	// One window as an app would have placed it, before the server runs.
	display_show(&endpoint.wire, 5, 10, 20, 30, 40)
	testing.expect(t, txn.wire_bind(&endpoint.wire, 5, 50))
	worker := thread.create(display.server_thread)
	testing.expect(t, worker != nil)
	if worker == nil {
		display.port_destroy(task, endpoint.port)
		return
	}
	worker.data = &endpoint
	thread.start(worker)
	defer thread.destroy(worker)
	defer display.port_destroy(task, endpoint.port)

	bp, bp_ok := display.bootstrap_port()
	testing.expect(t, bp_ok)
	if !bp_ok {return}
	client: u32
	if code := display.bootstrap_look_up(bp, service_name, &client); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	defer display.port_deallocate(task, client)

	connection, pid, hello_ok := display.hello(client)
	testing.expect(t, hello_ok)
	testing.expect(t, connection != 0)
	testing.expect_value(t, pid, u32(posix.getpid()))
	if !hello_ok {return}

	hit, hit_status, hit_ok := display.hit(client, connection, 25, 40)
	testing.expect(t, hit_ok)
	testing.expect_value(t, hit_status, display.STATUS_OK)
	testing.expect_value(t, hit, u32(5))
	outside, _, outside_ok := display.hit(client, connection, -10, -10)
	testing.expect(t, outside_ok)
	testing.expect_value(t, outside, u32(0))

	before, _, before_shown, before_code, before_ok := display.server_status(client, connection)
	testing.expect(t, before_ok)
	testing.expect_value(t, before_code, display.STATUS_OK)
	testing.expect_value(t, before, u64(0))
	testing.expect_value(t, before_shown, u64(1))

	Align :: struct #align(16) {bytes: [32]u8}
	probe: Align
	testing.expect(t, display.store_u32(probe.bytes[:], 0, display.MACH_MSG_TYPE_COPY_SEND))
	testing.expect(t, display.store_u32(probe.bytes[:], 4, 24))
	testing.expect(t, display.store_u32(probe.bytes[:], 8, client))
	testing.expect(t, display.store_u32(probe.bytes[:], 20, 99))
	if code := display.mach_msg(&probe.bytes[0], display.MACH_SEND, 24, 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	got: Align
	if code := display.mach_msg(
		&got.bytes[0],
		display.MACH_RECEIVE | display.MACH_RCV_TIMEOUT,
		0, 32, fake, 1000, 0,
	); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	msg_id, id_ok := display.load_u32(got.bytes[:], 20)
	testing.expect(t, id_ok)
	testing.expect_value(t, msg_id, u32(99))

	// Live 29010 is GetSessionPort, 24 bytes, and has no window word.
	short: Align
	testing.expect(t, display.store_u32(short.bytes[:], 0, display.MACH_MSG_TYPE_COPY_SEND))
	testing.expect(t, display.store_u32(short.bytes[:], 4, 24))
	testing.expect(t, display.store_u32(short.bytes[:], 8, client))
	testing.expect(t, display.store_u32(short.bytes[:], 20, display.GET_SESSION_PORT))
	if code := display.mach_msg(&short.bytes[0], display.MACH_SEND, 24, 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	short_got: Align
	if code := display.mach_msg(
		&short_got.bytes[0],
		display.MACH_RECEIVE | display.MACH_RCV_TIMEOUT,
		0, 32, fake, 1000, 0,
	); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	testing.expect_value(t, endpoint.screen_lock_window, u32(0))

	Lock :: struct #align(16) {bytes: [64]u8}
	lock: Lock
	testing.expect(t, display.store_u32(lock.bytes[:], 0, display.MACH_MSG_TYPE_COPY_SEND))
	testing.expect(t, display.store_u32(lock.bytes[:], 4, display.SCREEN_LOCK_REQUEST_SIZE))
	testing.expect(t, display.store_u32(lock.bytes[:], 8, client))
	testing.expect(t, display.store_u32(lock.bytes[:], 20, display.SET_SESSION_SCREEN_LOCK_WINDOW))
	testing.expect(t, display.store_u32(lock.bytes[:], 32, 7))
	testing.expect(t, display.store_u32(lock.bytes[:], display.SCREEN_LOCK_WINDOW_OFFSET, 6268))
	if code := display.mach_msg(&lock.bytes[0], display.MACH_SEND, display.SCREEN_LOCK_REQUEST_SIZE, 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	lock_got: Lock
	if code := display.mach_msg(
		&lock_got.bytes[0],
		display.MACH_RECEIVE | display.MACH_RCV_TIMEOUT,
		0, 64, fake, 1000, 0,
	); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	lock_id, lock_id_ok := display.load_u32(lock_got.bytes[:], 20)
	testing.expect(t, lock_id_ok)
	testing.expect_value(t, lock_id, display.SET_SESSION_SCREEN_LOCK_WINDOW)
	testing.expect_value(t, endpoint.screen_lock_window, u32(6268))

	fed, _, shown, status_code, status_ok := display.server_status(client, connection)
	testing.expect(t, status_ok)
	testing.expect_value(t, status_code, display.STATUS_OK)
	testing.expect(t, fed >= 1)
	testing.expect_value(t, shown, u64(1))

	quit_status, quit_ok := display.quit(client, connection)
	testing.expect(t, quit_ok)
	testing.expect_value(t, quit_status, display.STATUS_OK)
}

// SLSTxn op streams captured from an AppKit guest on 26B123. Window 7831 is
// 0x1e97, window 7832 is 0x1e98, on a 1728x1117 screen.

TXN_CREATE := [?]u8{
	0x76, 0x20, 0x1e, 0x97, 0x30, 0x08, 0x00, 0x01, 0x20, 0x20, 0x00, 0x00,
	0x76, 0x20, 0x1e, 0x97, 0x30, 0x44, 0x48, 0x02, 0x30, 0x10, 0x00, 0x40, 0x01,
	0x42, 0x20, 0x1e, 0x97, 0x10, 0x65, 0x20, 0x01, 0xf9, 0x10, 0x0d,
	0x07, 0x20, 0x1e, 0x97, 0x10, 0x24,
	0x00, 0x00, 0x00, 0x80, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x33, 0x01, 0x00, 0x00, 0x99, 0x01, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
	0xff, 0xff, 0xff, 0x7f,
	0x4b, 0x20, 0x1e, 0x97, 0x10, 0x0c, 0x00, 0x00, 0x00, 0x80, 0x02, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0x7f,
	0x8d, 0x20, 0x1e, 0x97, 0x10, 0x0c, 0x00, 0x00, 0x00, 0x80, 0x02, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0x7f,
	0x0a, 0x20, 0x1e, 0x97, 0x10, 0x02,
	0x0b, 0x20, 0x1e, 0x97, 0x10, 0x24,
	0x00, 0x00, 0x00, 0x80, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x33, 0x01, 0x00, 0x00, 0x99, 0x01, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
	0xff, 0xff, 0xff, 0x7f,
}

// orderFront: tags, shadow properties, front. The first shadow entry is the
// captured one. The bool and the f32 entries are the other two value forms
// the encoder writes, under short keys.
TXN_ORDER_FRONT := [?]u8{
	0x76, 0x20, 0x1e, 0x97, 0x20, 0x20, 0x00, 0x00, 0x00,
	0x48, 0x20, 0x1e, 0x97, 0x10, 0x03,
	0x02, 0x1c, 0x00, 0x00, 0x00,
	'c', 'o', 'm', '.', 'a', 'p', 'p', 'l', 'e', '.', 'W', 'i', 'n', 'd', 'o', 'w',
	'S', 'h', 'a', 'd', 'o', 'w', 'R', 'a', 'd', 'i', 'u', 's',
	0x01, 0x00,
	0x02, 0x01, 0x00, 0x00, 0x00, 'h',
	0x00, 0x00,
	0x02, 0x01, 0x00, 0x00, 0x00, 'f',
	0x01, 0x48, 0x00, 0x00, 0x20, 0x41,
	0x5d, 0x20, 0x1e, 0x97, 0x00, 0x00, 0x30, 0xad, 0x3a, 0xd3,
}

TXN_MOVE := [?]u8{0x42, 0x20, 0x1e, 0x97, 0x10, 0x97, 0x20, 0x01, 0xc7, 0x10, 0x0d, 0x0a, 0x20, 0x1e, 0x97, 0x10, 0x02}
TXN_ORDER_BACK := [?]u8{0x76, 0x20, 0x1e, 0x97, 0x20, 0x20, 0x00, 0x00, 0x00, 0x02, 0x20, 0x1e, 0x97, 0xff, 0x00}
TXN_ORDER_OUT := [?]u8{0x76, 0x20, 0x1e, 0x97, 0x20, 0x20, 0x00, 0x00, 0x01, 0x02, 0x20, 0x1e, 0x97, 0x00, 0x00}
TXN_FRONT_V := [?]u8{0x5d, 0x20, 0x1e, 0x98, 0x00, 0x00, 0x30, 0xad, 0x3a, 0xd3}
TXN_ABOVE_V := [?]u8{0x76, 0x20, 0x1e, 0x97, 0x20, 0x20, 0x00, 0x00, 0x00, 0x02, 0x20, 0x1e, 0x97, 0x01, 0x20, 0x1e, 0x98}
TXN_BELOW_V := [?]u8{0x76, 0x20, 0x1e, 0x97, 0x20, 0x20, 0x00, 0x00, 0x00, 0x02, 0x20, 0x1e, 0x97, 0xff, 0x20, 0x1e, 0x98}

// 26B123 is where the borderless streams were captured, 26A434 the titled one.
display_profile :: proc(build: string) -> txn.Txn_Profile {
	profile, _ := txn.txn_profile(build)
	return profile
}

display_apply_ops :: proc(t: ^testing.T, wire: ^txn.Wire, ops: []u8, build := "26B123") {
	profile := display_profile(build)
	testing.expect(t, profile.message != 0)
	events: [64]txn.Txn_Event
	count, parsed, complete := txn.transaction_events(profile, ops, events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(ops))
	for event in events[:count] {
		txn.wire_apply(wire, event)
	}
}

@(test)
display_packed_int_sign_is_the_low_nibble :: proc(t: ^testing.T) {
	Case :: struct {
		bytes: []u8,
		value: i64,
	}
	cases := [?]Case{
		{{0x00}, 0},
		{{0x10, 0x97}, 151},
		{{0x20, 0x01, 0xc7}, 455},
		{{0x30, 0x08, 0x00, 0x01}, 0x080001},
		{{0x01}, -1},
		{{0x11, 0xf6}, -10},
		{{0x21, 0xfe, 0xd4}, -300},
		{{0x10, 0x80}, 128},
	}
	for c in cases {
		value, next, ok := txn.packed_int(c.bytes, 0)
		testing.expect(t, ok)
		testing.expect_value(t, value, c.value)
		testing.expect_value(t, next, len(c.bytes))
	}
	_, _, short := txn.packed_int([]u8{0x20, 0x01}, 0)
	testing.expect(t, !short)
	_, _, tag := txn.packed_int([]u8{0x48, 0, 0, 0, 0}, 0)
	testing.expect(t, !tag)
}

@(test)
display_transaction_creation_gives_the_frame :: proc(t: ^testing.T) {
	wire: txn.Wire
	ops := TXN_CREATE
	display_apply_ops(t, &wire, ops[:])
	index := txn.wire_find(&wire, 7831)
	testing.expect(t, index >= 0)
	if index < 0 {return}
	window := wire.windows[index]
	testing.expect(t, window.placed && window.shaped)
	testing.expect(t, !window.visible)
	// Content rect 101,203 307x409, bottom-left: 1117 - 203 - 409 = 505.
	testing.expect_value(t, window.x, i32(101))
	testing.expect_value(t, window.y, i32(505))
	testing.expect_value(t, window.w, i32(307))
	testing.expect_value(t, window.h, i32(409))
	testing.expect_value(t, wire.stack_count, 0)
}

@(test)
display_transaction_orders_follow_appkit :: proc(t: ^testing.T) {
	wire: txn.Wire
	front, move, back, out := TXN_ORDER_FRONT, TXN_MOVE, TXN_ORDER_BACK, TXN_ORDER_OUT
	front_v, above, below := TXN_FRONT_V, TXN_ABOVE_V, TXN_BELOW_V

	display_apply_ops(t, &wire, front[:])
	w := txn.wire_find(&wire, 7831)
	testing.expect(t, w >= 0)
	if w < 0 {return}
	testing.expect(t, wire.windows[w].visible)
	testing.expect_value(t, txn.wire_stack_index(&wire, 7831), 0)

	display_apply_ops(t, &wire, move[:])
	testing.expect_value(t, wire.windows[w].x, i32(151))
	testing.expect_value(t, wire.windows[w].y, i32(455))

	display_apply_ops(t, &wire, front_v[:])
	testing.expect_value(t, txn.wire_stack_index(&wire, 7832), 1)
	display_apply_ops(t, &wire, above[:])
	testing.expect_value(t, txn.wire_stack_index(&wire, 7831), 1)
	testing.expect_value(t, txn.wire_stack_index(&wire, 7832), 0)
	display_apply_ops(t, &wire, below[:])
	testing.expect_value(t, txn.wire_stack_index(&wire, 7831), 0)
	display_apply_ops(t, &wire, above[:])
	display_apply_ops(t, &wire, back[:])
	testing.expect_value(t, txn.wire_stack_index(&wire, 7831), 0)

	display_apply_ops(t, &wire, out[:])
	testing.expect(t, !wire.windows[w].visible)
	testing.expect_value(t, txn.wire_stack_index(&wire, 7831), -1)
	testing.expect_value(t, wire.stack_count, 1)

	txn.wire_remove(&wire, 7832)
	testing.expect_value(t, wire.stack_count, 0)
	testing.expect_value(t, txn.wire_find(&wire, 7832), -1)
	testing.expect(t, txn.wire_find(&wire, 7831) >= 0)
}

@(test)
display_transaction_stops_at_an_unknown_op :: proc(t: ^testing.T) {
	// A move, then op 0x58, which has no handler.
	ops := [?]u8{0x42, 0x20, 0x1e, 0x97, 0x10, 0x97, 0x20, 0x01, 0xc7, 0x10, 0x0d, 0x58, 0x20, 0x1e, 0x97}
	events: [4]txn.Txn_Event
	count, parsed, complete := txn.transaction_events(display_profile("26B123"), ops[:], events[:])
	testing.expect(t, !complete)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, parsed, 11)
	testing.expect_value(t, events[0].kind, txn.Txn_Kind.Move)

	// A shape whose byte count runs past the stream.
	cut := [?]u8{0x0b, 0x20, 0x1e, 0x97, 0x10, 0x24, 0x00, 0x00, 0x00, 0x80}
	count, parsed, complete = txn.transaction_events(display_profile("26B123"), cut[:], events[:])
	testing.expect(t, !complete)
	testing.expect_value(t, count, 0)
	testing.expect_value(t, parsed, 0)
}

@(test)
display_app_scope_gates_suppression_to_open_apps :: proc(t: ^testing.T) {
	// No flags: an ad-hoc or development-signed app, hosted and suppressed.
	testing.expect_value(t, display.app_class_from_flags(0), display.App_Class.Open)
	// Hardened runtime, third party: untested against the port-array rule (I-c).
	testing.expect_value(
		t,
		display.app_class_from_flags(display.CS_RUNTIME),
		display.App_Class.Hardened,
	)
	// Apple platform binary: killed by the rule, left native.
	testing.expect_value(
		t,
		display.app_class_from_flags(display.CS_PLATFORM_BINARY),
		display.App_Class.Platform,
	)
	// Platform wins when both bits are set.
	testing.expect_value(
		t,
		display.app_class_from_flags(display.CS_PLATFORM_BINARY | display.CS_RUNTIME),
		display.App_Class.Platform,
	)
	testing.expect(t, display.app_class_supported(.Open))
	testing.expect(t, display.app_class_supported(.Hardened)) // survives the relay (I-c, live)
	testing.expect(t, !display.app_class_supported(.Platform))
	// Fail-open: pid 0 is never supported and never cached.
	testing.expect(t, !display.app_relay_supported(0))
	cache: display.Scope_Cache
	testing.expect(t, !display.scope_supported(&cache, 0))
	testing.expect(t, !cache.known[0])
}

@(test)
display_suppress_zeroes_the_forwarded_alpha :: proc(t: ^testing.T) {
	profile := display_profile("26B123")
	// SetWindowAlpha (0x03, shape "iff"): window 7831, then two f32 alphas. The
	// first is 1.0 (0x48 tag + big-endian f32 bits), the second a packed int 1.
	ops := [?]u8{0x03, 0x20, 0x1e, 0x97, 0x48, 0x3f, 0x80, 0x00, 0x00, 0x10, 0x01}
	// A window with no known context is not hostable, so its alpha is left alone.
	wire: txn.Wire
	txn.wire_apply(&wire, {kind = .Move, window = 7831, x = 10, y = 10})
	testing.expect_value(t, txn.transaction_hide_windows(profile, ops[:], &wire), 0)
	testing.expect_value(t, ops[4], u8(0x48))
	testing.expect_value(t, ops[5], u8(0x3f)) // alpha float still 1.0
	// Give the window a Core Animation context: now Shoji can host it, so hide it.
	index := txn.wire_find(&wire, 7831)
	testing.expect(t, index >= 0)
	wire.windows[index].ctx = 0x1234
	testing.expect_value(t, txn.transaction_hide_windows(profile, ops[:], &wire), 1)
	// The f32 value bytes are zeroed, the 0x48 tag kept, so the length is intact.
	testing.expect_value(t, ops[4], u8(0x48))
	for i in 5 ..= 8 {testing.expect_value(t, ops[i], u8(0))}
	// The packed-int 1 becomes a packed-int 0: tag byte sign cleared, value 0.
	testing.expect_value(t, ops[9], u8(0x10))
	testing.expect_value(t, ops[10], u8(0))
	// The op still decodes as a SetWindowAlpha of the same window (emits nothing).
	events: [4]txn.Txn_Event
	_, parsed, complete := txn.transaction_events(profile, ops[:], events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(ops))
}

@(test)
display_wire_note_reads_the_transaction_out_of_the_render_message :: proc(t: ^testing.T) {
	// Header, one port descriptor, bytes that are not decoded, the SLSTxn key
	// record, its byte count, the ops, and trailing bytes.
	msg: [128]u8
	move := TXN_MOVE
	key := txn.TXN_KEY
	at := 0x4c
	for b, i in key {msg[at + i] = b}
	at += len(key)
	testing.expect(t, display.store_u64(msg[:], at, u64(len(move))))
	at += 8
	for b, i in move {msg[at + i] = b}
	size := at + len(move) + 3
	testing.expect(t, display.store_u32(msg[:], 0, display.MACH_MSGH_BITS_COMPLEX))
	testing.expect(t, display.store_u32(msg[:], 4, u32(size)))
	testing.expect(t, display.store_u32(msg[:], 20, display_profile("26B123").message))

	wire: txn.Wire
	parsed, complete, found := txn.wire_note(&wire, display_profile("26B123"), msg[:size])
	testing.expect(t, found && complete)
	testing.expect_value(t, parsed, len(move))
	testing.expect_value(t, wire.transactions, u64(1))
	index := txn.wire_find(&wire, 7831)
	testing.expect(t, index >= 0)
	if index >= 0 {testing.expect_value(t, wire.windows[index].y, i32(455))}

	// The wire commit id is 40002 on both 26A434 and 26B123 (live 26B123
	// guest, 2026-11-17): builds differ by op shape table, not message id, so
	// a sibling build's id no longer distinguishes. The id gate still holds: a
	// profile whose message id does not match the wire id, or an empty profile,
	// is not a transaction.
	wrong := display_profile("26B123")
	wrong.message += 1
	_, _, other := txn.wire_note(&wire, wrong, msg[:size])
	testing.expect(t, !other)
	_, _, unknown := txn.wire_note(&wire, txn.Txn_Profile{}, msg[:size])
	testing.expect(t, !unknown)
	// A byte count larger than the message is refused.
	testing.expect(t, display.store_u64(msg[:], 0x4c + len(key), 4096))
	_, _, long := txn.wire_note(&wire, display_profile("26B123"), msg[:size])
	testing.expect(t, !long)
	testing.expect_value(t, wire.transactions, u64(1))
}

// A titled window on 26A434 (window 476 is 0x1dc), from the live guest run.
// The tail of its creation: bounds path, corner mask, corner radii, shape
// 440x292, and the order above everything that orderFrontRegardless sends.
TXN_TITLED_TAIL := [?]u8{
	0x7b, 0x20, 0x01, 0xdc, 0x00,
	0x4a, 0x20, 0x01, 0xdc, 0x00, 0x00, 0x00, 0x00,
	0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf0, 0x7f,
	0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf0, 0x7f,
	0x00, 0x00,
	0x6f, 0x20, 0x01, 0xdc,
	0x69, 0x20, 0x01, 0xdc, 0x10, 0x10,
	0x6d, 0x20, 0x01, 0xdc, 0x10, 0x0f,
	0x0b, 0x20, 0x01, 0xdc, 0x10, 0x24,
	0x00, 0x00, 0x00, 0x80, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0xb8, 0x01, 0x00, 0x00, 0x24, 0x01, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
	0xff, 0xff, 0xff, 0x7f,
	0x8c, 0x20, 0x01, 0xdc, 0x10, 0x0c, 0x00, 0x00, 0x00, 0x80, 0x02, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0x7f,
	0x02, 0x20, 0x01, 0xdc, 0x01, 0x00,
}

// Transform (identity), warp, alpha 1, blur radius 0.
TXN_TITLED_SHOW := [?]u8{
	0x0f, 0x20, 0x01, 0xdc, 0x40, 0x08, 0x00, 0x00, 0x00, 0x00, 0x10, 0x01, 0x00, 0x00, 0x10, 0x01, 0x00, 0x00,
	0x11, 0x20, 0x01, 0xdc, 0x00, 0x00,
	0x03, 0x20, 0x01, 0xdc, 0x10, 0x01, 0x00,
	0x86, 0x20, 0x01, 0xdc, 0x00,
}

@(test)
display_transaction_titled_window_reaches_its_shape_and_order :: proc(t: ^testing.T) {
	wire: txn.Wire
	tail, show := TXN_TITLED_TAIL, TXN_TITLED_SHOW
	display_apply_ops(t, &wire, tail[:], "26A434")
	display_apply_ops(t, &wire, show[:], "26A434")
	index := txn.wire_find(&wire, 476)
	testing.expect(t, index >= 0)
	if index < 0 {return}
	testing.expect_value(t, wire.windows[index].w, i32(440))
	testing.expect_value(t, wire.windows[index].h, i32(292))
	testing.expect_value(t, txn.wire_stack_index(&wire, 476), 0)

	// A corner mask whose byte count is below 1 has no bytes: -1 here.
	events: [8]txn.Txn_Event
	masked := [?]u8{0x4a, 0x20, 0x01, 0xdc, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00}
	_, parsed, complete := txn.transaction_events(display_profile("26A434"), masked[:], events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(masked))

	// A 2x2 warp mesh with none of its sixteen numbers.
	warped := [?]u8{0x11, 0x20, 0x01, 0xdc, 0x10, 0x02, 0x10, 0x02}
	_, parsed, complete = txn.transaction_events(display_profile("26A434"), warped[:], events[:])
	testing.expect(t, !complete)
	testing.expect_value(t, parsed, 0)
}

@(test)
display_region_bounds_spans_every_band :: proc(t: ^testing.T) {
	// The titled window's opaque shape: rounded corners, three bands.
	ints := [?]i32{min(i32), 2, 0, 4, 16, 424, 16, 4, 0, 440, 276, 4, 16, 424, 292, 2, max(i32)}
	region: [len(ints) * 4]u8
	for value, i in ints {
		testing.expect(t, display.store_i32(region[:], i * 4, value))
	}
	x, y, w, h, ok := txn.region_bounds(region[:])
	testing.expect(t, ok)
	testing.expect_value(t, x, i32(0))
	testing.expect_value(t, y, i32(0))
	testing.expect_value(t, w, i32(440))
	testing.expect_value(t, h, i32(292))

	empty := [?]u8{0, 0, 0, 0x80, 2, 0, 0, 0, 0xff, 0xff, 0xff, 0x7f}
	_, _, w, h, ok = txn.region_bounds(empty[:])
	testing.expect(t, ok)
	testing.expect_value(t, w, i32(0))
	testing.expect_value(t, h, i32(0))

	// No terminator.
	_, _, _, _, ok = txn.region_bounds(region[:len(region) - 4])
	testing.expect(t, !ok)
}

// Whole op streams from one live run on the 26A434 guest: a titled window
// (476) created at content rect 220,180 440x260 on a 2240x1260 display,
// shown, then moved by (40, 30). Every op has to be stepped over for the
// shape at the end of the creation stream to be reached.
TITLED_CREATE :: #load("fixtures/display/titled-create-26A434.txn")
TITLED_SHOW :: #load("fixtures/display/titled-show-26A434.txn")
TITLED_MOVE :: #load("fixtures/display/titled-move-26A434.txn")

// A regular app with a menu bar and two windows, from launch: 90 ops, among
// them SetWindowWarp, shadow properties and SetMenuBars. Then SetMenuBars alone.
REGULAR_LAUNCH :: #load("fixtures/display/regular-app-launch-26A434.txn")
MENU_BARS :: #load("fixtures/display/menu-bars-26A434.txn")

@(test)
display_transaction_walks_a_live_menu_bar_app_to_the_end :: proc(t: ^testing.T) {
	wire: txn.Wire
	display_apply_ops(t, &wire, REGULAR_LAUNCH, "26A434")
	testing.expect(t, wire.count >= 2)
	// One menu bar entry of 60 bytes between the header and the end.
	testing.expect_value(t, MENU_BARS[0], u8(0x62))
	display_apply_ops(t, &wire, MENU_BARS, "26A434")
	_, next, ok := txn.txn_args(MENU_BARS, 1, "ibbbbi")
	testing.expect(t, ok)
	testing.expect_value(t, next, 8)
}

@(test)
display_transaction_walks_a_live_titled_window_to_the_end :: proc(t: ^testing.T) {
	wire: txn.Wire
	display_apply_ops(t, &wire, TITLED_CREATE, "26A434")
	index := txn.wire_find(&wire, 476)
	testing.expect(t, index >= 0)
	if index < 0 {return}
	window := wire.windows[index]
	testing.expect(t, window.placed && window.shaped && window.visible)
	testing.expect_value(t, window.x, i32(220))
	testing.expect_value(t, window.y, i32(788))
	testing.expect_value(t, window.w, i32(440))
	testing.expect_value(t, window.h, i32(292))
	testing.expect_value(t, txn.wire_stack_index(&wire, 476), 0)

	display_apply_ops(t, &wire, TITLED_SHOW, "26A434")
	display_apply_ops(t, &wire, TITLED_MOVE, "26A434")
	testing.expect_value(t, wire.windows[index].x, i32(260))
	testing.expect_value(t, wire.windows[index].y, i32(758))
}

@(test)
display_numbers_floor_and_strings_skip :: proc(t: ^testing.T) {
	// 0x88 and an f64: 150.5 and -0.5. 0x48 and an f32: 0.1.
	half := [?]u8{0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd0, 0x62, 0x40}
	value, next, ok := txn.packed_number(half[:], 0, true)
	testing.expect(t, ok)
	testing.expect_value(t, value, i64(150))
	testing.expect_value(t, next, 9)
	below := [?]u8{0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xe0, 0xbf}
	value, _, ok = txn.packed_number(below[:], 0, true)
	testing.expect(t, ok)
	testing.expect_value(t, value, i64(-1))
	tenth := [?]u8{0x48, 0xcd, 0xcc, 0xcc, 0x3d}
	value, next, ok = txn.packed_number(tenth[:], 0, false)
	testing.expect(t, ok)
	testing.expect_value(t, value, i64(0))
	testing.expect_value(t, next, 5)
	// An op that carries an f32 does not accept the f64 tag.
	_, _, ok = txn.packed_number(half[:], 0, false)
	testing.expect(t, !ok)
	// +inf saturates, so a coordinate range check refuses it.
	inf := [?]u8{0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf0, 0x7f}
	value, _, ok = txn.packed_number(inf[:], 0, true)
	testing.expect(t, ok)
	testing.expect_value(t, value, max(i64))

	// No string, 8-bit, 16-bit, and a count past the end.
	none := [?]u8{0x00, 0xff}
	next, ok = txn.skip_string(none[:], 0)
	testing.expect(t, ok)
	testing.expect_value(t, next, 1)
	narrow := [?]u8{0x02, 0x02, 0x00, 0x00, 0x00, 'h', 'i', 0xff}
	next, ok = txn.skip_string(narrow[:], 0)
	testing.expect(t, ok)
	testing.expect_value(t, next, 7)
	wide := [?]u8{0x01, 0x02, 0x00, 0x00, 0x00, 'h', 0, 'i', 0}
	next, ok = txn.skip_string(wide[:], 0)
	testing.expect(t, ok)
	testing.expect_value(t, next, 9)
	_, ok = txn.skip_string(wide[:8], 0)
	testing.expect(t, !ok)
}

@(test)
display_transaction_groups_repeat_by_the_int_before_them :: proc(t: ^testing.T) {
	// Two ints, then none.
	list := [?]u8{0x10, 0x02, 0x10, 0x05, 0x10, 0x06, 0xff}
	_, next, ok := txn.txn_args(list[:], 0, "i(i)")
	testing.expect(t, ok)
	testing.expect_value(t, next, 6)
	empty := [?]u8{0x00, 0xff}
	_, next, ok = txn.txn_args(empty[:], 0, "i(i)b")
	testing.expect(t, ok)
	testing.expect_value(t, next, 2)

	// Two entries: a byte and an inner list of one f32, then of none.
	nested := [?]u8{0x10, 0x02, 0x07, 0x10, 0x01, 0x48, 0x00, 0x00, 0x80, 0x3f, 0x08, 0x00, 0xff}
	args: txn.Txn_Args
	args, next, ok = txn.txn_args(nested[:], 0, "i(bi(f))")
	testing.expect(t, ok)
	testing.expect_value(t, next, 12)
	testing.expect_value(t, args.byte, u8(0x08))

	// A count the stream cannot hold, and a group no int counts.
	long := [?]u8{0x10, 0x09, 0x10, 0x01}
	_, _, ok = txn.txn_args(long[:], 0, "i(i)")
	testing.expect(t, !ok)
	_, _, ok = txn.txn_args(list[:], 0, "ib(i)")
	testing.expect(t, !ok)
	_, _, ok = txn.txn_args(list[:], 0, "i(i")
	testing.expect(t, !ok)
}

@(test)
display_transaction_steps_over_space_and_property_ops :: proc(t: ^testing.T) {
	profile := display_profile("26A434")
	events: [4]txn.Txn_Event
	// 0x85 MoveManagedSpaceToDisplayAfterSpace: a space, a display UUID, a space.
	// 0x23 WillSwitchSpaces: two space ids. 0x66: a window list of one.
	spaces := [?]u8 {
		0x85, 0x10, 0x03, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 0x10, 0x04,
		0x23, 0x10, 0x02, 0x10, 0x03, 0x10, 0x04,
		0x66, 0x10, 0x01, 0x20, 0x1e, 0x97,
		0x5d, 0x20, 0x1e, 0x97, 0x00, 0x00, 0x00,
	}
	count, parsed, complete := txn.transaction_events(profile, spaces[:], events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(spaces))
	testing.expect_value(t, count, 1)
	testing.expect_value(t, events[0].kind, txn.Txn_Kind.Front)

	// 0x08 SetWindowProperty: window, key "k", then each kind of value.
	property := [?]u8 {
		0x08, 0x10, 0x01, 0x02, 0x01, 0x00, 0x00, 0x00, 'k', 0x00,
		0x08, 0x10, 0x01, 0x02, 0x01, 0x00, 0x00, 0x00, 'k', 0x01, 0x02, 0x01, 0x00, 0x00, 0x00, 'v',
		0x08, 0x10, 0x01, 0x02, 0x01, 0x00, 0x00, 0x00, 'k', 0x02, 0x01,
		0x08, 0x10, 0x01, 0x02, 0x01, 0x00, 0x00, 0x00, 'k', 0x03, 0x10, 0x02, 0xaa, 0xbb,
	}
	_, parsed, complete = txn.transaction_events(profile, property[:], events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(property))
	unknown := [?]u8{0x08, 0x10, 0x01, 0x00, 0x04}
	_, parsed, complete = txn.transaction_events(profile, unknown[:], events[:])
	testing.expect(t, !complete)
	testing.expect_value(t, parsed, 0)

	// 0x4a SetWindowCornerMask: the second int counts the bytes after the
	// numbers. Three bytes, then none.
	mask := [?]u8 {
		0x4a, 0x10, 0x01, 0x10, 0x03, 0x10, 0x02, 0x10, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xaa, 0xbb, 0xcc,
		0x4a, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	}
	_, parsed, complete = txn.transaction_events(profile, mask[:], events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(mask))
	_, parsed, complete = txn.transaction_events(profile, mask[:16], events[:])
	testing.expect(t, !complete)

	// 0x11 SetWindowWarp: a 1x2 mesh is eight numbers, f32 or packed. Then no mesh.
	warp := [?]u8 {
		0x11, 0x10, 0x01, 0x10, 0x01, 0x10, 0x02,
		0x48, 0, 0, 0x80, 0x3f, 0x48, 0, 0, 0x80, 0x3f, 0x48, 0, 0, 0x80, 0x3f, 0x48, 0, 0, 0x80, 0x3f,
		0x48, 0, 0, 0x80, 0x3f, 0x48, 0, 0, 0x80, 0x3f, 0x48, 0, 0, 0x80, 0x3f, 0x00,
		0x11, 0x10, 0x01, 0x00, 0x00,
	}
	_, parsed, complete = txn.transaction_events(profile, warp[:], events[:])
	testing.expect(t, complete)
	testing.expect_value(t, parsed, len(warp))
	_, parsed, complete = txn.transaction_events(profile, warp[:20], events[:])
	testing.expect(t, !complete)
	testing.expect_value(t, parsed, 0)
}

// A SetProcessNotifyInterests request as SkyLight sends it: the mode, then
// the app's whole sorted list.
display_interests_request :: proc(buf: []u8, mode: u32, types: []u32) -> u32 {
	size := u32(display.INTERESTS_TYPES_OFFSET + len(types) * 4)
	display.store_u32(buf, 0, 0x1513)
	display.store_u32(buf, 4, size)
	display.store_u32(buf, 20, display.SET_PROCESS_NOTIFY_INTERESTS)
	display.store_u32(buf, display.INTERESTS_MODE_OFFSET, mode)
	display.store_u32(buf, display.INTERESTS_COUNT_OFFSET, u32(len(types)))
	for kind, index in types {
		display.store_u32(buf, display.INTERESTS_TYPES_OFFSET + index * 4, kind)
	}
	return size
}

display_interests_sent :: proc(t: ^testing.T, buf: []u8, size: u32, want: []u32) {
	testing.expect_value(t, size, u32(display.INTERESTS_TYPES_OFFSET + len(want) * 4))
	stored, _ := display.load_u32(buf, 4)
	testing.expect_value(t, stored, size)
	mode, _ := display.load_u32(buf, display.INTERESTS_MODE_OFFSET)
	testing.expect_value(t, mode, display.INTERESTS_MODE_SET)
	count, _ := display.load_u32(buf, display.INTERESTS_COUNT_OFFSET)
	testing.expect_value(t, int(count), len(want))
	for kind, index in want {
		got, _ := display.load_u32(buf, display.INTERESTS_TYPES_OFFSET + index * 4)
		testing.expect_value(t, got, kind)
	}
}

@(test)
display_interests_of_two_apps_reach_window_server_as_one_list :: proc(t: ^testing.T) {
	table := new(display.Interests)
	defer free(table)
	buf: [256]u8

	// The first app adds one type to its empty list: mode 2.
	size := display_interests_request(buf[:], 2, {100})
	out, merged := display.merge_process_interests(table, buf[:], size, 41)
	testing.expect(t, merged)
	display_interests_sent(t, buf[:], out, {100})

	// The second app does the same. Alone it would break the first app's list.
	size = display_interests_request(buf[:], 2, {110})
	out, merged = display.merge_process_interests(table, buf[:], size, 42)
	testing.expect(t, merged)
	display_interests_sent(t, buf[:], out, {100, 110})

	size = display_interests_request(buf[:], 2, {100, 115})
	out, merged = display.merge_process_interests(table, buf[:], size, 41)
	testing.expect(t, merged)
	display_interests_sent(t, buf[:], out, {100, 110, 115})

	// Mode 3 removes one type from the app's list. The other app still has 110.
	size = display_interests_request(buf[:], 3, {115})
	out, merged = display.merge_process_interests(table, buf[:], size, 41)
	testing.expect(t, merged)
	display_interests_sent(t, buf[:], out, {110, 115})

	// An app that ended no longer adds to the list.
	display.interests_drop(table, 42)
	size = display_interests_request(buf[:], 1, {115})
	out, merged = display.merge_process_interests(table, buf[:], size, 41)
	testing.expect(t, merged)
	display_interests_sent(t, buf[:], out, {115})
}

@(test)
display_interests_leave_other_messages_alone :: proc(t: ^testing.T) {
	table := new(display.Interests)
	defer free(table)
	buf: [256]u8
	size := display_interests_request(buf[:], 2, {100})

	// Another id.
	display.store_u32(buf[:], 20, display.SET_PROCESS_NOTIFY_INTERESTS + 1)
	out, merged := display.merge_process_interests(table, buf[:], size, 41)
	testing.expect(t, !merged)
	testing.expect_value(t, out, size)

	// A count the size does not hold.
	display.store_u32(buf[:], 20, display.SET_PROCESS_NOTIFY_INTERESTS)
	display.store_u32(buf[:], display.INTERESTS_COUNT_OFFSET, 3)
	out, merged = display.merge_process_interests(table, buf[:], size, 41)
	testing.expect(t, !merged)
	testing.expect_value(t, out, size)

	// No sender.
	display.store_u32(buf[:], display.INTERESTS_COUNT_OFFSET, 1)
	out, merged = display.merge_process_interests(table, buf[:], size, 0)
	testing.expect(t, !merged)
	mode, _ := display.load_u32(buf[:], display.INTERESTS_MODE_OFFSET)
	testing.expect_value(t, mode, u32(2))
	testing.expect_value(t, table.count, 0)
}

@(test)
display_wire_drops_the_windows_of_an_app_that_ended :: proc(t: ^testing.T) {
	wire := new(txn.Wire)
	defer free(wire)
	txn.wire_apply(wire, {kind = .Move, window = 5, x = 10, y = 10}, 41)
	txn.wire_apply(wire, {kind = .Front, window = 5}, 41)
	testing.expect(t, txn.wire_bind(wire, 6, 60, 42))
	txn.wire_apply(wire, {kind = .Front, window = 6}, 42)
	// A later message from another app does not take the window over.
	txn.wire_apply(wire, {kind = .Shape, window = 5, w = 100, h = 100}, 42)
	txn.wire_apply(wire, {kind = .Front, window = 7})

	testing.expect_value(t, txn.wire_remove_owner(wire, 41), 1)
	testing.expect_value(t, txn.wire_find(wire, 5), -1)
	testing.expect_value(t, txn.wire_stack_index(wire, 5), -1)
	testing.expect(t, txn.wire_find(wire, 6) >= 0)
	// A window with no known owner is never swept.
	testing.expect_value(t, txn.wire_remove_owner(wire, 0), 0)
	testing.expect(t, txn.wire_find(wire, 7) >= 0)
	testing.expect_value(t, wire.count, 2)
}

@(test)
display_wire_places_a_follower_against_its_parent :: proc(t: ^testing.T) {
	wire := new(txn.Wire)
	defer free(wire)
	display_show(wire, 481, 5, 365, 971, 712)
	// The ids and the offset are Chess's on 26A434: the board window sits 32
	// points under the top of its parent. The bytes are written by hand.
	ops := [?]u8{0x20, 0x01, 0xe1, 0x20, 0x01, 0xe4, 0x00, 0x10, 0x20, 0x00}
	args, next, ok := txn.txn_args(ops[:], 0, "iiddb")
	testing.expect(t, ok)
	testing.expect_value(t, next, len(ops))
	event, emit, event_ok := txn.txn_event(txn.TXN_MOVE_RELATIVE, args)
	testing.expect(t, emit && event_ok)
	testing.expect_value(t, event.kind, txn.Txn_Kind.Attach)
	testing.expect_value(t, event.window, u32(484))
	testing.expect_value(t, event.relative, u32(481))
	txn.wire_apply(wire, event)
	txn.wire_apply(wire, {kind = .Shape, window = 484, w = 971, h = 680})
	txn.wire_apply(wire, {kind = .Tags, window = 484, low = txn.TAG_VISIBLE})
	txn.wire_apply(wire, {kind = .Front, window = 484})

	window := wire.windows[txn.wire_find(wire, 484)]
	x, y := txn.wire_origin(wire, window)
	testing.expect_value(t, x, i32(5))
	testing.expect_value(t, y, i32(397))
	testing.expect_value(t, txn.wire_hit(wire, 6, 398), u32(484))

	// The parent moves; the follower gets no op and moves with it.
	txn.wire_apply(wire, {kind = .Move, window = 481, x = 105, y = 465})
	x, y = txn.wire_origin(wire, window)
	testing.expect_value(t, x, i32(105))
	testing.expect_value(t, y, i32(497))

	// A move of its own makes it absolute again.
	txn.wire_apply(wire, {kind = .Move, window = 484, x = 10, y = 20})
	x, y = txn.wire_origin(wire, wire.windows[txn.wire_find(wire, 484)])
	testing.expect_value(t, x, i32(10))
	testing.expect_value(t, y, i32(20))
}

// E2 camera: the control-file target parser. "x y" in display points; anything
// without two numbers is ignored, so a half-written file never moves the camera.
@(test)
display_camera_parse_reads_two_points :: proc(t: ^testing.T) {
	x, y, ok := display.host_camera_parse("600 -120")
	testing.expect(t, ok)
	testing.expect_value(t, x, f64(600))
	testing.expect_value(t, y, f64(-120))

	_, _, ws := display.host_camera_parse("  42\t7\n")
	testing.expect(t, ws)

	_, _, one := display.host_camera_parse("600")
	testing.expect(t, !one)
	_, _, empty := display.host_camera_parse("")
	testing.expect(t, !empty)
	_, _, junk := display.host_camera_parse("left right")
	testing.expect(t, !junk)
}

// The camera control file is per-uid, like the other display sockets, so two
// users' relays never read each other's target.
@(test)
display_camera_path_is_per_uid :: proc(t: ^testing.T) {
	p := display.host_camera_path()
	testing.expect(t, len(p) > 0)
	testing.expect(t, strings.has_prefix(p, "/tmp/shoji-display-camera_"))
}

// E2 strip: columns are laid left to right separated by the gap, no trailing
// gap, and content width is the span from the first left edge to the last right.
@(test)
display_strip_layout_places_columns :: proc(t: ^testing.T) {
	widths := []f64{480, 360, 300}
	xs: [3]f64
	content := display.strip_layout(widths, 40, xs[:])
	testing.expect_value(t, xs[0], f64(0))
	testing.expect_value(t, xs[1], f64(520)) // 480 + 40
	testing.expect_value(t, xs[2], f64(920)) // 520 + 360 + 40
	testing.expect_value(t, content, f64(1220)) // 920 + 300, no trailing gap
}

// Focusing a column lands its centre at the display centre: for a 480-wide
// column at x=0 on a 2240 display, the camera is 1120 - 240 = 880.
@(test)
display_focus_centres_a_column :: proc(t: ^testing.T) {
	testing.expect_value(t, display.focus_camera_x(0, 480, 2240), f64(880))
	// a column whose centre is already at the display centre needs camera 0
	testing.expect_value(t, display.focus_camera_x(1000, 240, 2240), f64(0))
}

// The control file distinguishes a column focus from a raw camera target:
// "col N" or a lone integer is a column; "x y" is raw and falls through.
@(test)
display_focus_parse_reads_columns :: proc(t: ^testing.T) {
	n, ok := display.host_focus_parse("col 2")
	testing.expect(t, ok); testing.expect_value(t, n, 2)
	n1, ok1 := display.host_focus_parse("3")
	testing.expect(t, ok1); testing.expect_value(t, n1, 3)
	_, two := display.host_focus_parse("600 0") // raw camera, not a column
	testing.expect(t, !two)
	_, junk := display.host_focus_parse("row 2")
	testing.expect(t, !junk)
}

// E2 overview: the scale fits the strip into HOST_OVERVIEW_MARGIN (0.9) of the
// display width, never magnifying past 1; the translation centres the scaled
// strip both ways.
@(test)
display_overview_fits_and_centres :: proc(t: ^testing.T) {
	// a strip wider than the display shrinks to fit 90% of it
	s := display.overview_scale(4000, 2240)
	testing.expect(t, s > 0.49 && s < 0.51) // 0.9*2240/4000 = 0.504
	// a strip narrower than the display is not magnified
	testing.expect_value(t, display.overview_scale(800, 2240), f64(1))
	testing.expect_value(t, display.overview_scale(0, 2240), f64(1))

	// centring: scaled content width is s*W; left margin is half the slack
	tx := display.overview_translate_x(4000, 0.5, 2240)
	testing.expect_value(t, tx, f64((2240 - 2000) / 2)) // (2240 - 0.5*4000)/2 = 120
	// vertical: columns share world centre display_h/2, so Ty = (h/2)(1-scale)
	testing.expect_value(t, display.overview_translate_y(0.5, 1260), f64(315))
	testing.expect_value(t, display.overview_translate_y(1, 1260), f64(0))
}

// E2 scroll input: a scroll delta maps to a horizontal camera delta. A
// horizontal wheel wins when present; otherwise the vertical wheel drives the
// strip sideways. Sign and factor are preserved.
@(test)
display_scroll_to_camera :: proc(t: ^testing.T) {
	// vertical-only wheel drives the strip, scaled by the factor
	testing.expect_value(t, display.scroll_to_camera_delta(0, 10, 2), f64(20))
	// a horizontal wheel takes precedence over the vertical
	testing.expect_value(t, display.scroll_to_camera_delta(-5, 10, 2), f64(-10))
	// no scroll, no movement
	testing.expect_value(t, display.scroll_to_camera_delta(0, 0, 2), f64(0))
}

// E2 scroll input: the camera clamps to the strip's bounds. When the content
// fits the display there is nothing to scroll (camera home); otherwise the
// camera is held between the left end (0) and the right end
// (display_w - content_width), so the strip never flies off screen.
@(test)
display_scroll_clamps_to_bounds :: proc(t: ^testing.T) {
	// content fits the display: no scroll, camera stays home
	testing.expect_value(t, display.scroll_clamp_x(-500, 800, 2240), f64(0))
	// content wider than display: left end is 0 (cannot scroll past it right)
	testing.expect_value(t, display.scroll_clamp_x(300, 3000, 2240), f64(0))
	// right end is display_w - content_width
	testing.expect_value(t, display.scroll_clamp_x(-9999, 3000, 2240), f64(2240 - 3000))
	// a value within range is kept as-is
	testing.expect_value(t, display.scroll_clamp_x(-400, 3000, 2240), f64(-400))
}
