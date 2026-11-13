package txn

// The transaction reader and the window table it fills. This package has no
// system imports: the display relay and the WindowServer payload both read
// the same op stream with it.

CAP :: 256 // windows one table holds
HEADER_SIZE :: 24 // mach_msg_header_t

load_u32 :: proc "contextless" (buf: []u8, off: int) -> (value: u32, ok: bool) {
	if off < 0 || len(buf) < off + 4 {return}
	value = u32(buf[off]) | u32(buf[off + 1]) << 8 | u32(buf[off + 2]) << 16 | u32(buf[off + 3]) << 24
	return value, true
}

load_u64 :: proc "contextless" (buf: []u8, off: int) -> (value: u64, ok: bool) {
	low, low_ok := load_u32(buf, off)
	high, high_ok := load_u32(buf, off + 4)
	if !low_ok || !high_ok {return}
	return u64(low) | u64(high) << 32, true
}

load_i32 :: proc "contextless" (buf: []u8, off: int) -> (value: i32, ok: bool) {
	raw, raw_ok := load_u32(buf, off)
	return transmute(i32)raw, raw_ok
}
