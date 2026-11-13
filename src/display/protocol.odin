package display

// Shoji display protocol. Little-endian, explicit offsets. A control message
// is accepted only when msgh_id is ID_BASE+command AND the body magic matches,
// so a SkyLight MIG message is forwarded instead of consumed.

HEADER_SIZE :: 24
MSG_SIZE :: 72

OFF_MAGIC :: 24
OFF_VERSION :: 28
OFF_COMMAND :: 32
OFF_STATUS :: 36
OFF_ARG0 :: 40
OFF_ARG1 :: 48
OFF_ARG2 :: 56
OFF_ARG3 :: 64

MAGIC :: u32(0x53484450) // 'SHDP'
REPLY_MAGIC :: u32(0x53484451) // 'SHDQ'
VERSION :: u32(1)
ID_BASE :: u32(0x53484400)

SERVICE_NAME :: "com.shoji.display"
RENDER_SERVICE_NAME :: "com.shoji.display.render"
RENDER_SERVER_NAME :: "com.apple.CARenderServer"

STATUS_OK :: i32(0)
STATUS_BAD_CONNECTION :: i32(1)
STATUS_BAD_WINDOW :: i32(2)
STATUS_DENIED :: i32(4)

Command :: enum u32 {
	Hello  = 1,
	Hit    = 2,
	Status = 3,
	Quit   = 4,
	Wire   = 5,
}

COMMAND_LAST :: u32(Command.Wire)

store_u32 :: proc "contextless" (buf: []u8, off: int, value: u32) -> bool {
	if off < 0 || len(buf) < off + 4 {return false}
	buf[off] = u8(value)
	buf[off + 1] = u8(value >> 8)
	buf[off + 2] = u8(value >> 16)
	buf[off + 3] = u8(value >> 24)
	return true
}

load_u32 :: proc "contextless" (buf: []u8, off: int) -> (value: u32, ok: bool) {
	if off < 0 || len(buf) < off + 4 {return}
	value = u32(buf[off]) | u32(buf[off + 1]) << 8 | u32(buf[off + 2]) << 16 | u32(buf[off + 3]) << 24
	return value, true
}

store_u64 :: proc "contextless" (buf: []u8, off: int, value: u64) -> bool {
	return store_u32(buf, off, u32(value)) && store_u32(buf, off + 4, u32(value >> 32))
}

load_u64 :: proc "contextless" (buf: []u8, off: int) -> (value: u64, ok: bool) {
	low, low_ok := load_u32(buf, off)
	high, high_ok := load_u32(buf, off + 4)
	if !low_ok || !high_ok {return}
	return u64(low) | u64(high) << 32, true
}

store_i32 :: proc "contextless" (buf: []u8, off: int, value: i32) -> bool {
	return store_u32(buf, off, transmute(u32)value)
}

load_i32 :: proc "contextless" (buf: []u8, off: int) -> (value: i32, ok: bool) {
	raw, raw_ok := load_u32(buf, off)
	if !raw_ok {return}
	return transmute(i32)raw, true
}

// Low i32 in the low 32 bits so a negative coordinate survives the round trip.
pack_pair :: proc "contextless" (a, b: i32) -> u64 {
	return u64(transmute(u32)a) | u64(transmute(u32)b) << 32
}

unpack_pair :: proc "contextless" (value: u64) -> (a, b: i32) {
	return transmute(i32)u32(value), transmute(i32)u32(value >> 32)
}

// True when this received message is one of our commands. Size is msgh_size,
// which excludes the audit trailer.
is_control :: proc "contextless" (buf: []u8) -> (command: u32, ok: bool) {
	size, size_ok := load_u32(buf, 4)
	if !size_ok || size < u32(MSG_SIZE) || int(size) > len(buf) {return}
	id, id_ok := load_u32(buf, 20)
	magic, magic_ok := load_u32(buf, OFF_MAGIC)
	version, version_ok := load_u32(buf, OFF_VERSION)
	cmd, command_ok := load_u32(buf, OFF_COMMAND)
	if !id_ok || !magic_ok || !version_ok || !command_ok {return}
	if magic != MAGIC || version != VERSION {return}
	if cmd < u32(Command.Hello) || cmd > COMMAND_LAST {return}
	if id != ID_BASE + cmd {return}
	return cmd, true
}

pack_request :: proc "contextless" (
	buf: []u8,
	remote, reply, command: u32,
	arg0, arg1, arg2, arg3: u64,
) -> (n: int, ok: bool) {
	if len(buf) < MSG_SIZE || remote == 0 || reply == 0 {return}
	if command < u32(Command.Hello) || command > COMMAND_LAST {return}
	for i in 0 ..< MSG_SIZE {buf[i] = 0}
	bits := u32(MACH_MSG_TYPE_COPY_SEND) | u32(MACH_MSG_TYPE_MAKE_SEND_ONCE) << 8
	if !store_u32(buf, 0, bits) {return}
	if !store_u32(buf, 4, u32(MSG_SIZE)) {return}
	if !store_u32(buf, 8, remote) {return}
	if !store_u32(buf, 12, reply) {return}
	if !store_u32(buf, 20, ID_BASE + command) {return}
	if !store_u32(buf, OFF_MAGIC, MAGIC) {return}
	if !store_u32(buf, OFF_VERSION, VERSION) {return}
	if !store_u32(buf, OFF_COMMAND, command) {return}
	if !store_u64(buf, OFF_ARG0, arg0) {return}
	if !store_u64(buf, OFF_ARG1, arg1) {return}
	if !store_u64(buf, OFF_ARG2, arg2) {return}
	if !store_u64(buf, OFF_ARG3, arg3) {return}
	return MSG_SIZE, true
}

pack_reply :: proc "contextless" (
	buf: []u8,
	reply_right, command: u32,
	status: i32,
	arg0, arg1, arg2, arg3: u64,
) -> (n: int, ok: bool) {
	if len(buf) < MSG_SIZE || reply_right == 0 {return}
	for i in 0 ..< MSG_SIZE {buf[i] = 0}
	if !store_u32(buf, 0, MACH_MSG_TYPE_MOVE_SEND_ONCE) {return}
	if !store_u32(buf, 4, u32(MSG_SIZE)) {return}
	if !store_u32(buf, 8, reply_right) {return}
	if !store_u32(buf, 20, ID_BASE + command) {return}
	if !store_u32(buf, OFF_MAGIC, REPLY_MAGIC) {return}
	if !store_u32(buf, OFF_VERSION, VERSION) {return}
	if !store_u32(buf, OFF_COMMAND, command) {return}
	if !store_i32(buf, OFF_STATUS, status) {return}
	if !store_u64(buf, OFF_ARG0, arg0) {return}
	if !store_u64(buf, OFF_ARG1, arg1) {return}
	if !store_u64(buf, OFF_ARG2, arg2) {return}
	if !store_u64(buf, OFF_ARG3, arg3) {return}
	return MSG_SIZE, true
}

Reply :: struct {
	command:          u32,
	status:           i32,
	arg0, arg1, arg2, arg3: u64,
}

unpack_reply :: proc "contextless" (buf: []u8) -> (reply: Reply, ok: bool) {
	size, size_ok := load_u32(buf, 4)
	if !size_ok || size < u32(MSG_SIZE) || int(size) > len(buf) {return}
	magic, magic_ok := load_u32(buf, OFF_MAGIC)
	version, version_ok := load_u32(buf, OFF_VERSION)
	reply.command, ok = load_u32(buf, OFF_COMMAND)
	if !magic_ok || !version_ok || !ok || magic != REPLY_MAGIC || version != VERSION {return {}, false}
	reply.status, ok = load_i32(buf, OFF_STATUS)
	if !ok {return}
	reply.arg0, ok = load_u64(buf, OFF_ARG0)
	if !ok {return}
	reply.arg1, ok = load_u64(buf, OFF_ARG1)
	if !ok {return}
	reply.arg2, ok = load_u64(buf, OFF_ARG2)
	if !ok {return}
	reply.arg3, ok = load_u64(buf, OFF_ARG3)
	return
}
