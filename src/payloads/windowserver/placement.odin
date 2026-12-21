package windowserver_payload

import "base:intrinsics"
import gate "../../windowserver/gate"

Placement_Rect :: struct {x, y, w, h: f64}
Placement_Lookup :: proc "c" (wid: u32) -> rawptr
Placement_Bounds :: proc "c" (window: rawptr) -> Placement_Rect
Placement_Move :: proc "c" (connection, window, options: rawptr, dx, dy: f64)
Placement_Owner :: proc "c" (window: rawptr) -> i32
Placement_Ordered :: proc "c" (window: rawptr) -> u32
Placement_Level :: proc "c" (window: rawptr) -> i32

placement_lookup: Placement_Lookup
placement_bounds: Placement_Bounds
placement_move: Placement_Move
placement_owner: Placement_Owner
placement_ordered: Placement_Ordered
placement_level: Placement_Level
placement_visible: Placement_Ordered
placement_parent: Placement_Ordered
placement_generation: u32
placement_x, placement_y: i32
placement_complete: u32
placement_result: i32
placement_actual: u64
placement_space_only: u32
SPACE_OP_MIN, SPACE_OP_MAX :: 0x18, 0x19
placement_auto: u32
present_only: u32
present_mask: u32
present_complete: u32
present_generation: u32

verify_placement_helpers :: proc(slide: u64) -> bool {
	helpers := gate_target.placement_helpers
	for helper in helpers {
		words := ([^]u32)(uintptr(helper.unslid + slide))
		for word in 0 ..< 4 {if words[word] != helper.signature[word] {return false}}
	}
	placement_lookup = transmute(Placement_Lookup)uintptr(helpers[0].unslid + slide)
	placement_bounds = transmute(Placement_Bounds)uintptr(helpers[1].unslid + slide)
	placement_move = transmute(Placement_Move)uintptr(helpers[2].unslid + slide)
	placement_owner = transmute(Placement_Owner)uintptr(helpers[3].unslid + slide)
	placement_ordered = transmute(Placement_Ordered)uintptr(helpers[4].unslid + slide)
	placement_level = transmute(Placement_Level)uintptr(helpers[5].unslid + slide)
	placement_visible = transmute(Placement_Ordered)uintptr(helpers[6].unslid + slide)
	placement_parent = transmute(Placement_Ordered)uintptr(helpers[7].unslid + slide)
	return true
}

finish_placement :: proc "contextless" (status: i32, actual: u64) {
	placement_result = status
	placement_actual = actual
	intrinsics.atomic_store_explicit(&placement_complete, 1, .Release)
}

apply_server_placement :: proc "contextless" (connection: rawptr, wid: u32) {
	window := placement_lookup(wid)
	if window == nil || connection == nil {finish_placement(8, 0); return}
	before := placement_bounds(window)
	if !(before.w > 0 && before.h > 0) {finish_placement(8, 0); return}
	placement_move(connection, window, nil, f64(placement_x) - before.x, f64(placement_y) - before.y)
	after := placement_bounds(window)
	if !(after.x >= -1_000_000 && after.x <= 1_000_000 && after.y >= -1_000_000 && after.y <= 1_000_000) {finish_placement(10, 0); return}
	status := i32(10)
	if after.x == f64(placement_x) && after.y == f64(placement_y) {status = 0}
	finish_placement(status, gate.placement_pack(i32(after.x), i32(after.y)))
}
