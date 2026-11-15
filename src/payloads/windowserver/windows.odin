package windowserver_payload

// The window table read inside WindowServer. Every app's transaction commits
// here, sandboxed or not, so the table covers all of them. The ops are read
// from the commit's own argument stream before the original handler consumes
// it; nothing is held and nothing is changed.
import "base:intrinsics"
import gate "../../windowserver/gate"
import txn "../../txn"

windows_profile: txn.Txn_Profile
windows_lock: u32
windows_table: txn.Wire
windows_read: u32 // ops applied to the table
windows_unread: u32 // watched ops whose arguments did not read to the end
windows_probe: int // next table slot checked against WindowServer
windows_newest: u32 // highest window id an op or an order has named
windows_seed: u32 // ids up to here were checked for windows older than the payload

windows_seed_end: u32 // fixed at the first op: the ids worth checking
windows_sweep: u32 // set over the gate: check every slot at the next op or order
windows_sweeps: u32 // sweeps carried out
windows_changes: u32 // times a window came on or went off screen, or ended
windows_pending: int // next slot checked for a window still waiting to turn visible

WINDOWS_PENDING_SLOTS :: 64
WINDOWS_PENDING_CHECKS :: 8

WINDOWS_SEED_STEP :: 32
// Windows older than the payload can also have ids above the first one an op
// names. Ids are handed out in order, so the walk stops this far past it.
WINDOWS_SEED_AHEAD :: 1024

// Commits run on more than one WindowServer thread. The table is touched for
// a few hundred nanoseconds at a time, so the waiters spin.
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

// Read one op's arguments at the commit's cursor (context + 0x10, with the
// bytes left at + 0x18) and apply them. Called on the committing thread,
// before the handler moves the cursor. window is the op's window when the
// op changed the table.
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

// Take one window's frame from WindowServer itself. Windows are also moved
// with no transaction op: by direct calls, by a drag, and by Shoji's own
// placement. A window WindowServer no longer has leaves the table: no op
// says a window ended. The caller holds the table and runs on a server
// thread, where the lookup and the bounds helper are safe.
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
	// The owner is asked of the server, not taken from the commit: the Dock
	// and the WindowManager also send ops for windows of other apps.
	if placement_owner != nil {
		if pid := placement_owner(server); pid > 0 {windows_table.windows[index].owner = u32(pid)}
	}
	// No op carries these for a window older than the payload, and tags do
	// not say whether a window is in the stack.
	if placement_ordered != nil {windows_table.windows[index].ordered_in = placement_ordered(server) & 1 != 0}
	if placement_level != nil {windows_table.windows[index].level = placement_level(server)}
	// The server's own answer replaces the one read from the tags op.
	if placement_visible != nil {windows_table.windows[index].visible = placement_visible(server) & 1 != 0}
	if placement_parent != nil {windows_table.windows[index].attached = placement_parent(server)}
	bounds := placement_bounds(server)
	LIMIT :: 1_000_000
	if !(bounds.w > 0 && bounds.w < LIMIT && bounds.h > 0 && bounds.h < LIMIT) {return}
	if !(bounds.x > -LIMIT && bounds.x < LIMIT && bounds.y > -LIMIT && bounds.y < LIMIT) {return}
	window := &windows_table.windows[index]
	window.w, window.h = i32(bounds.w), i32(bounds.h)
	window.shaped = true
	// A follower keeps its offset: its parent's next move carries it.
	if window.parent != 0 {return}
	window.x, window.y = i32(bounds.x), i32(bounds.y)
	window.placed = true
}

// A window made before the payload attached is in no op until its app next
// touches it. Walk the ids around the first one named, a few per op, and take
// from WindowServer each window it still has. Its place in the stack stays
// unknown until an order names it. The caller holds the table.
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

// After the handler ran: bring the op's window, and one other table slot in
// turn, in line with WindowServer.
windows_settle :: proc "contextless" (window: u32) {
	if windows_profile.message == 0 || placement_lookup == nil || placement_bounds == nil {return}
	windows_acquire()
	if window != 0 {windows_refresh(window)}
	// A window turns visible with no op of its own, so one slot per op leaves
	// the rest stale on a quiet server. The daemon asks for a full pass and
	// orders its marker to get one on this thread.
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
	// A new window is ordered in first and turns visible later, with no op of
	// its own. Keep asking about the ones in between, a few per op.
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

// The ordering hook sees every order WindowServer carries out, whichever way
// it was asked for. Called before the order runs.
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

// Entry for the watch-only stubs: read, run the original handler, settle.
windows_shim_impl :: proc "c" (ctx: rawptr, op: u64) -> u64 {
	window := windows_observe(ctx, op)
	if op > TABLE_OP_MAX || gate_originals[op] == 0 {return 0}
	result := gate_call_handler(gate_originals[op], ctx)
	windows_settle(window)
	return result
}

// Answer one Windows request from the table as it stands.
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
		// The index-th window that is on screen as an app window, with its slot.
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
