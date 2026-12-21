package windowserver_payload

import "base:intrinsics"
import gate "../../windowserver/gate"
import txn "../../txn"

windows_profile: txn.Txn_Profile
windows_lock: u32
windows_table: txn.Wire
windows_read: u32
windows_unread: u32
windows_probe: int
windows_newest: u32
windows_seed: u32

windows_seed_end: u32
windows_sweep: u32
windows_sweeps: u32
windows_changes: u32
windows_pending: int

WINDOWS_PENDING_SLOTS :: 64
WINDOWS_PENDING_CHECKS :: 8

WINDOWS_SEED_STEP :: 32
WINDOWS_SEED_AHEAD :: 1024

windows_acquire :: proc "contextless" () {
	for {
		if _, ok := intrinsics.atomic_compare_exchange_strong_explicit(&windows_lock, 0, 1, .Acquire, .Relaxed); ok {return}
		intrinsics.cpu_relax()
	}
}

windows_release :: proc "contextless" () {
	intrinsics.atomic_store_explicit(&windows_lock, 0, .Release)
}

windows_watched :: proc "contextless" (op: u64) -> bool {
	switch u8(op) {
	case txn.TXN_ORDER_WINDOW, txn.TXN_ORDER_GROUP, txn.TXN_SET_SHAPE, txn.TXN_MOVE_RELATIVE, txn.TXN_MOVE_WINDOW, txn.TXN_ORDER_FRONT, txn.TXN_SET_TAGS:
		return op <= 0xff
	}
	return false
}

windows_observe :: proc "contextless" (ctx: rawptr, op: u64) -> (window: u32) {
	if ctx == nil || windows_profile.message == 0 || !windows_watched(op) {return}
	base := uintptr(ctx)
	cursor := (^u64)(base + 0x10)^
	remaining := (^u64)(base + 0x18)^
	if cursor == 0 || remaining == 0 || remaining > 1 << 24 {return}
	fields, known := txn.txn_fields(windows_profile, u8(op))
	if !known {return}
	ops := ([^]u8)(uintptr(cursor))[:int(remaining)]
	args, _, read := txn.txn_args(ops, 0, fields)
	event: txn.Txn_Event
	emit: bool
	if read {event, emit, read = txn.txn_event(u8(op), args)}
	if !read {
		intrinsics.atomic_add_explicit(&windows_unread, 1, .Relaxed)
		return
	}
	if !emit {return}
	windows_acquire()
	txn.wire_apply(&windows_table, event)
	windows_newest = max(windows_newest, event.window)
	windows_read += 1
	windows_release()
	return event.window
}

windows_refresh :: proc "contextless" (id: u32) {
	index := txn.wire_find(&windows_table, id)
	if index < 0 {return}
	server := placement_lookup(id)
	if server == nil {
		txn.wire_remove(&windows_table, id)
		windows_changes += 1
		return
	}
	was := windows_table.windows[index]
	defer {
		now := windows_table.windows[index]
		if now.id == was.id &&
		   (now.ordered_in != was.ordered_in || now.visible != was.visible || now.level != was.level || now.attached != was.attached) {
			windows_changes += 1
		}
	}
	if placement_owner != nil {
		if pid := placement_owner(server); pid > 0 {windows_table.windows[index].owner = u32(pid)}
	}
	if placement_ordered != nil {windows_table.windows[index].ordered_in = placement_ordered(server) & 1 != 0}
	if placement_level != nil {windows_table.windows[index].level = placement_level(server)}
	if placement_visible != nil {windows_table.windows[index].visible = placement_visible(server) & 1 != 0}
	if placement_parent != nil {windows_table.windows[index].attached = placement_parent(server)}
	bounds := placement_bounds(server)
	LIMIT :: 1_000_000
	if !(bounds.w > 0 && bounds.w < LIMIT && bounds.h > 0 && bounds.h < LIMIT) {return}
	if !(bounds.x > -LIMIT && bounds.x < LIMIT && bounds.y > -LIMIT && bounds.y < LIMIT) {return}
	window := &windows_table.windows[index]
	window.w, window.h = i32(bounds.w), i32(bounds.h)
	window.shaped = true
	if window.parent != 0 {return}
	window.x, window.y = i32(bounds.x), i32(bounds.y)
	window.placed = true
}

windows_seed_step :: proc "contextless" () {
	if windows_seed_end == 0 {
		if windows_newest == 0 {return}
		windows_seed_end = windows_newest + WINDOWS_SEED_AHEAD
	}
	for _ in 0 ..< WINDOWS_SEED_STEP {
		if windows_seed >= windows_seed_end || windows_table.count >= txn.CAP {return}
		windows_seed += 1
		if txn.wire_find(&windows_table, windows_seed) >= 0 {continue}
		if placement_lookup(windows_seed) == nil {continue}
		windows_table.windows[windows_table.count] = {id = windows_seed}
		windows_table.count += 1
		windows_refresh(windows_seed)
	}
}

windows_settle :: proc "contextless" (window: u32) {
	if windows_profile.message == 0 || placement_lookup == nil || placement_bounds == nil {return}
	windows_acquire()
	if window != 0 {windows_refresh(window)}
	if intrinsics.atomic_exchange_explicit(&windows_sweep, 0, .Acq_Rel) != 0 {
		for index := windows_table.count - 1; index >= 0; index -= 1 {
			windows_refresh(windows_table.windows[index].id)
		}
		windows_sweeps += 1
	}
	if windows_table.count > 0 {
		windows_probe = (windows_probe + 1) % windows_table.count
		windows_refresh(windows_table.windows[windows_probe].id)
	}
	checks := 0
	for _ in 0 ..< min(WINDOWS_PENDING_SLOTS, windows_table.count) {
		windows_pending = (windows_pending + 1) % windows_table.count
		waiting := windows_table.windows[windows_pending]
		if !waiting.ordered_in || waiting.visible {continue}
		windows_refresh(waiting.id)
		if windows_table.count == 0 {break}
		checks += 1
		if checks >= WINDOWS_PENDING_CHECKS {break}
	}
	windows_seed_step()
	windows_release()
}

windows_order :: proc "contextless" (ids: [^]u32, operations: [^]i32, relative: [^]u32, count: u32) {
	if windows_profile.message == 0 || ids == nil || operations == nil {return}
	windows_acquire()
	for index in 0 ..< min(count, 64) {
		order := operations[index]
		if ids[index] == 0 || order < -1 || order > 1 {continue}
		anchor := relative == nil ? 0 : relative[index]
		txn.wire_apply(&windows_table, {kind = .Order, window = ids[index], order = i8(order), relative = anchor})
		windows_newest = max(windows_newest, ids[index])
		windows_read += 1
	}
	windows_release()
}

windows_shim_impl :: proc "c" (ctx: rawptr, op: u64) -> u64 {
	window := windows_observe(ctx, op)
	if op > TABLE_OP_MAX || gate_originals[op] == 0 {return 0}
	result := gate_call_handler(gate_originals[op], ctx)
	windows_settle(window)
	return result
}

windows_answer :: proc "contextless" (index, part: u64) -> (status: i32, data0, data1: u64) {
	windows_acquire()
	defer windows_release()
	if part == 10 {return 0, u64(windows_changes), u64(windows_sweeps)}
	if part == 6 || part == 7 {
		if part == 6 {intrinsics.atomic_store_explicit(&windows_sweep, 1, .Release)}
		return 0, u64(windows_table.count), u64(windows_sweeps)
	}
	if part == 0 {
		return 0, u64(windows_table.count), u64(windows_read) << 32 | u64(windows_unread)
	}
	if part == 9 {
		left := index
		for window, slot in windows_table.windows[:windows_table.count] {
			if !window.ordered_in || !window.visible || window.level != 0 || window.miniaturized {continue}
			if !window.placed || !window.shaped || window.attached != 0 || window.parent != 0 {continue}
			if left > 0 {left -= 1; continue}
			flags := gate.GATE_WINDOW_PLACED | gate.GATE_WINDOW_SHAPED | gate.GATE_WINDOW_VISIBLE | gate.GATE_WINDOW_ORDERED_IN | gate.GATE_WINDOW_LEVEL_ZERO
			if depth := txn.wire_stack_index(&windows_table, window.id); depth >= 0 {
				flags |= gate.GATE_WINDOW_ORDERED | u32(depth) << gate.GATE_WINDOW_STACK_SHIFT
			}
			return 0, u64(window.id) | u64(flags) << 32, u64(slot)
		}
		return 1, 0, 0
	}
	if part > 8 || index >= u64(windows_table.count) {return 1, 0, 0}
	window := windows_table.windows[index]
	flags: u32
	if window.placed {flags |= gate.GATE_WINDOW_PLACED}
	if window.shaped {flags |= gate.GATE_WINDOW_SHAPED}
	if window.visible {flags |= gate.GATE_WINDOW_VISIBLE}
	if window.miniaturized {flags |= gate.GATE_WINDOW_MINIATURIZED}
	if window.ordered_in {flags |= gate.GATE_WINDOW_ORDERED_IN}
	if window.level == 0 {flags |= gate.GATE_WINDOW_LEVEL_ZERO}
	if window.attached != 0 {flags |= gate.GATE_WINDOW_ATTACHED}
	if depth := txn.wire_stack_index(&windows_table, window.id); depth >= 0 {
		flags |= gate.GATE_WINDOW_ORDERED | u32(depth) << gate.GATE_WINDOW_STACK_SHIFT
	}
	data0 = u64(window.id) | u64(flags) << 32
	if part == 1 {
		x, y := txn.wire_origin(&windows_table, window)
		return 0, data0, gate.placement_pack(x, y)
	}
	if part == 3 {return 0, data0, u64(window.parent)}
	if part == 4 {return 0, data0, u64(window.owner)}
	if part == 5 {return 0, data0, u64(transmute(u32)window.level)}
	if part == 8 {return 0, data0, u64(window.attached)}
	return 0, data0, gate.placement_pack(window.w, window.h)
}
