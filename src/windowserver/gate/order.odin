package gate

import "base:intrinsics"

// Orders the daemon asks WindowServer to carry out on windows of any app:
// in front (1), behind (-1) or out (0), against `relative` or the whole stack
// when it is 0. The plan is staged over the gate and runs on the server's own
// ordering thread when the trigger window is next ordered in.
ORDER_LIMIT :: 16
Order_Item :: struct {wid: u32, operation: i32, relative: u32}
Order_State :: enum u32 {Idle, Armed, Running}
Order_Plan :: struct {
	items:      [ORDER_LIMIT]Order_Item,
	count:      u32,
	trigger:    u32,
	generation: u32,
	state:      u32, // Order_State; the gate thread and the server thread meet here
}

order_pack :: proc "contextless" (operation: i32, relative: u32) -> u64 {
	return u64(transmute(u32)operation) | u64(relative) << 32
}

order_unpack :: proc "contextless" (value: u64) -> (operation: i32, relative: u32) {
	return transmute(i32)u32(value), u32(value >> 32)
}

// Forget the plan. False while the server thread is carrying it out.
order_clear :: proc "contextless" (plan: ^Order_Plan) -> bool {
	if intrinsics.atomic_load_explicit(&plan.state, .Acquire) == u32(Order_State.Running) {return false}
	intrinsics.atomic_store_explicit(&plan.state, u32(Order_State.Idle), .Release)
	plan.count, plan.trigger = 0, 0
	return true
}

order_add :: proc "contextless" (plan: ^Order_Plan, wid: u64, operation: i32, relative: u32) -> bool {
	if intrinsics.atomic_load_explicit(&plan.state, .Acquire) != u32(Order_State.Idle) {return false}
	if wid == 0 || wid > u64(max(u32)) || plan.count >= ORDER_LIMIT {return false}
	if operation < -1 || operation > 1 || relative == u32(wid) {return false}
	for index in 0 ..< plan.count {if plan.items[index].wid == u32(wid) {return false}}
	plan.items[plan.count] = {u32(wid), operation, relative}
	plan.count += 1
	return true
}

// The trigger is a window of the daemon and not one of the items: its own
// order-in is what the plan waits for.
order_arm :: proc "contextless" (plan: ^Order_Plan, trigger: u64) -> bool {
	if intrinsics.atomic_load_explicit(&plan.state, .Acquire) != u32(Order_State.Idle) {return false}
	if plan.count == 0 || trigger == 0 || trigger > u64(max(u32)) {return false}
	for index in 0 ..< plan.count {
		if plan.items[index].wid == u32(trigger) || plan.items[index].relative == u32(trigger) {return false}
	}
	plan.trigger = u32(trigger)
	plan.generation += 1
	if plan.generation == 0 {plan.generation = 1}
	intrinsics.atomic_store_explicit(&plan.state, u32(Order_State.Armed), .Release)
	return true
}

// Server thread: take the armed plan when `wid` is its trigger.
order_claim :: proc "contextless" (plan: ^Order_Plan, wid: u32) -> bool {
	if wid == 0 || intrinsics.atomic_load_explicit(&plan.state, .Acquire) != u32(Order_State.Armed) || plan.trigger != wid {return false}
	_, ok := intrinsics.atomic_compare_exchange_strong_explicit(
		&plan.state, u32(Order_State.Armed), u32(Order_State.Running), .Acquire, .Relaxed)
	return ok
}

order_finish :: proc "contextless" (plan: ^Order_Plan) {
	intrinsics.atomic_store_explicit(&plan.state, u32(Order_State.Idle), .Release)
}
