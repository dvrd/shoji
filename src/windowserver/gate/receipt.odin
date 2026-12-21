package gate

import "base:intrinsics"

Receipt_State :: enum u32 {
	Idle,
	Armed,
	Fired,
}

Receipt_Slot :: struct {
	state:      u32,
	target:     u64,
	generation: u32,
	result:     i32,
	ticks:      u64,
}

receipt_arm :: proc "contextless" (slot: ^Receipt_Slot, wid: u64) -> (generation: u32, ok: bool) {
	if intrinsics.atomic_load_explicit(&slot.state, .Acquire) == u32(Receipt_State.Armed) {
		return slot.generation, false
	}
	slot.target = wid
	slot.result = 0
	slot.ticks = 0
	generation = intrinsics.atomic_add_explicit(&slot.generation, 1, .Acq_Rel) + 1
	intrinsics.atomic_store_explicit(&slot.state, u32(Receipt_State.Armed), .Release)
	return generation, true
}

receipt_fire :: proc "contextless" (slot: ^Receipt_Slot, wid: u64, result: i32, ticks: u64) -> bool {
	if intrinsics.atomic_load_explicit(&slot.state, .Acquire) != u32(Receipt_State.Armed) {return false}
	if wid != slot.target {return false}
	slot.result = result
	slot.ticks = ticks
	intrinsics.atomic_store_explicit(&slot.state, u32(Receipt_State.Fired), .Release)
	return true
}

receipt_cancel :: proc "contextless" (slot: ^Receipt_Slot) {
	intrinsics.atomic_store_explicit(&slot.state, u32(Receipt_State.Idle), .Release)
}

receipt_take :: proc "contextless" (slot: ^Receipt_Slot, generation: u32) -> (status: i32, result: i32, ticks: u64) {
	state := intrinsics.atomic_load_explicit(&slot.state, .Acquire)
	if state == u32(Receipt_State.Idle) {return 8, 0, 0}
	if generation != 0 && generation != slot.generation {return 7, 0, 0}
	if state == u32(Receipt_State.Armed) {return 6, 0, 0}
	result = slot.result
	ticks = slot.ticks
	intrinsics.atomic_store_explicit(&slot.state, u32(Receipt_State.Idle), .Release)
	return 0, result, ticks
}
