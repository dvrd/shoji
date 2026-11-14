package windowserver_payload

import gate "../../windowserver/gate"

order_plan: gate.Order_Plan
order_done: u32 // generation of the last plan carried out
order_result: i32
order_applied: u32

// Carry out the claimed plan with the server's own ordering routine, on the
// thread and with the connection of the trigger's order-in. The hooked entry
// is not re-entered: the table is told here instead.
apply_server_order :: proc "contextless" (connection: rawptr, flag: u32) {
	ids: [gate.ORDER_LIMIT]u32
	operations: [gate.ORDER_LIMIT]i32
	relative: [gate.ORDER_LIMIT]u32
	count := min(order_plan.count, gate.ORDER_LIMIT)
	status := i32(0)
	if connection == nil || observer_original == nil {status = 8}
	for index in 0 ..< count {
		item := order_plan.items[index]
		ids[index], operations[index], relative[index] = item.wid, item.operation, item.relative
		// A window the server no longer has would be an error for the whole list.
		if placement_lookup == nil || placement_lookup(item.wid) == nil {status = 8}
		if item.relative != 0 && placement_lookup != nil && placement_lookup(item.relative) == nil {status = 8}
	}
	applied := u32(0)
	if status == 0 {
		windows_order(&ids[0], &operations[0], &relative[0], count)
		status = observer_original(connection, &ids[0], &operations[0], &relative[0], count, flag)
		applied = count
		for index in 0 ..< count {windows_settle(ids[index])}
	}
	order_result, order_applied = status, applied
	order_done = order_plan.generation
	gate.order_finish(&order_plan)
}
