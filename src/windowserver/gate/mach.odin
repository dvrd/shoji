package gate

foreign import system "system:System"

GATE_SERVICE_NAME :: "com.shoji.windowserver.gate"
GATE_MAGIC :: 0x53484f4a
GATE_REPLY_MAGIC :: 0x53484f4b
GATE_VERSION :: 1

Gate_Command :: enum u32 {
	Hello   = 1,
	Arm     = 2,
	Release = 3,
	Status  = 4,
	Dump    = 5,
	ArmPlace = 6,
	PlacementStatus = 7,
	LayoutBegin = 8,
	LayoutAdd = 9,
	LayoutArm = 10,
	LayoutStatus = 11,
	Watch   = 12,
	WatchStatus = 13,
	SpacePlace = 14,
	SpaceApply = 15,
	Capabilities = 16,
	LayoutSubmit = 17,
	PresentApply = 18,
	Windows = 19,
	OrderAdd = 20,
	OrderArm = 21,
	OrderStatus = 22,
}

GATE_FEATURE_LAYOUT_SUBMIT :: u64(1)
GATE_FEATURE_PRESENT :: u64(2)
GATE_FEATURE_WINDOWS :: u64(4)
GATE_FEATURE_ORDER :: u64(8)
GATE_WINDOW_PLACED :: u32(1)
GATE_WINDOW_SHAPED :: u32(2)
GATE_WINDOW_VISIBLE :: u32(4)
GATE_WINDOW_ORDERED :: u32(8)
GATE_WINDOW_MINIATURIZED :: u32(16)
GATE_WINDOW_ORDERED_IN :: u32(32)
GATE_WINDOW_LEVEL_ZERO :: u32(64)
GATE_WINDOW_ATTACHED :: u32(128)
GATE_WINDOW_STACK_SHIFT :: 8
GATE_LEGACY_LAYOUT_LIMIT :: 8
GATED_OPS :: [19]u16{0x01, 0x03, 0x05, 0x06, 0x0b, 0x0e, 0x0f, 0x18, 0x19, 0x21, 0x22, 0x2a, 0x2f, 0x33, 0x34, 0x35, 0x36, 0x41, 0x45}
PRESENT_OPS :: [7]u16{0x03, 0x05, 0x0b, 0x0e, 0x0f, 0x2f, 0x45}
#assert(len(PRESENT_OPS) == 7)
PRESENT_MASK :: u32(0x7f)
WATCH_OPS :: [4]u16{0x02, 0x42, 0x5d, 0x76}
GATE_STUB_SIZE :: 32
GATE_OP_REPORT_MAX :: 32
#assert(len(GATED_OPS) <= GATE_OP_REPORT_MAX)

GATE_HEADER_SIZE :: 24
GATE_BODY_SIZE :: 32
GATE_MSG_SIZE :: GATE_HEADER_SIZE + GATE_BODY_SIZE

GATE_ITEMS_HEADER_OFF :: GATE_MSG_SIZE
GATE_ITEMS_OFF :: GATE_MSG_SIZE + 8
GATE_ITEM_SIZE :: 12
GATE_SUBMIT_MAX_SIZE :: GATE_ITEMS_OFF + LAYOUT_LIMIT * GATE_ITEM_SIZE
GATE_CAP_UUID_OFF :: GATE_MSG_SIZE
GATE_CAP_COUNT_OFF :: GATE_MSG_SIZE + 16
GATE_CAP_OPS_OFF :: GATE_MSG_SIZE + 20
GATE_RECEIVE_BUFFER_SIZE :: 1024
#assert(GATE_SUBMIT_MAX_SIZE + GATE_AUDIT_TRAILER_SIZE <= GATE_RECEIVE_BUFFER_SIZE)
#assert(GATE_CAP_OPS_OFF + GATE_OP_REPORT_MAX * 4 + GATE_AUDIT_TRAILER_SIZE <= GATE_RECEIVE_BUFFER_SIZE)

GATE_OFF_MAGIC :: 24
GATE_OFF_VERSION :: 28
GATE_OFF_COMMAND :: 32
GATE_OFF_ARG0 :: 40
GATE_OFF_ARG1 :: 48

MACH_MSG_SEND :: 1
MACH_MSG_RECEIVE :: 2
MACH_MSG_TYPE_COPY_SEND :: 19
MACH_MSG_TYPE_MAKE_SEND_ONCE :: 21
MACH_MSG_TYPE_MOVE_SEND_ONCE :: 18
MACH_PORT_RIGHT_RECEIVE :: 1
MACH_PORT_RIGHT_SEND_ONCE :: 4
MACH_RCV_TIMED_OUT :: 0x10004003
MACH_SEND_TIMEOUT :: 0x10
MACH_RCV_TIMEOUT :: 0x100
MACH_MSG_TRAILER_FORMAT_0 :: 0
MACH_RCV_TRAILER_AUDIT :: 3
MACH_MSGH_BITS_COMPLEX :: 0x80000000
MACH_MSG_TYPE_MAKE_SEND :: 20
MACH_MSG_PORT_DESCRIPTOR :: 0
MACH_PORT_TYPE_SEND :: 0x00010000

Gate_Port_Descriptor :: struct #packed {
	name:        u32,
	pad1:        u32,
	pad2:        u16,
	disposition: u8,
	type:        u8,
}

GATE_HANDSHAKE_SIZE :: GATE_HEADER_SIZE + 4 + size_of(Gate_Port_Descriptor)
GATE_DESC_COUNT_OFF :: GATE_HEADER_SIZE
GATE_DESC_OFF :: GATE_HEADER_SIZE + 4

GATE_TRAILER_AUDIT_OFF :: 20
GATE_AUDIT_TRAILER_SIZE :: 52
GATE_RECV_SIZE :: GATE_MSG_SIZE + GATE_AUDIT_TRAILER_SIZE

GATE_RENDEZVOUS_NAME :: "com.shoji.gate.rendezvous"

@(default_calling_convention = "c")
foreign system {
	@(link_name = "mach_msg") gate_mach_msg :: proc "c" (header: rawptr, option: u32, send_size: u32, rcv_size: u32, rcv_name: u32, timeout: u32, notify: u32) -> i32 ---
	@(link_name = "mach_port_allocate") gate_mach_port_allocate :: proc "c" (task: u32, right: u32, name: ^u32) -> i32 ---
	@(link_name = "mach_port_insert_right") gate_mach_port_insert_right :: proc "c" (task: u32, name: u32, right: u32, type: u32) -> i32 ---
	@(link_name = "mach_port_deallocate") gate_mach_port_deallocate :: proc "c" (task: u32, name: u32) -> i32 ---
	@(link_name = "bootstrap_register") gate_bootstrap_register :: proc "c" (bp: u32, name: cstring, sp: u32) -> i32 ---
	@(link_name = "bootstrap_look_up") gate_bootstrap_look_up :: proc "c" (bp: u32, name: cstring, sp: ^u32) -> i32 ---
	@(link_name = "mach_port_destroy") gate_mach_port_destroy :: proc "c" (task: u32, name: u32) -> i32 ---
	@(link_name = "mach_port_type") gate_mach_port_type :: proc "c" (task: u32, name: u32, type: ^u32) -> i32 ---
	@(link_name = "mach_task_self") gate_mach_task_self :: proc "c" () -> u32 ---
	@(link_name = "dlopen") gate_dlopen :: proc "c" (path: cstring, mode: i32) -> rawptr ---
	@(link_name = "dlsym") gate_dlsym :: proc "c" (handle: rawptr, symbol: cstring) -> rawptr ---
}

Audit_Token :: struct {
	val: [8]u32,
}

gate_audit_pid :: proc "contextless" (token: ^Audit_Token) -> u32 {
	return token.val[5]
}

gate_audit_pidversion :: proc "contextless" (token: ^Audit_Token) -> u32 {
	return token.val[7]
}

gate_receive_audit_options :: proc "contextless" () -> u32 {
	return MACH_MSG_RECEIVE | MACH_RCV_TIMEOUT | (MACH_MSG_TRAILER_FORMAT_0 << 28) | (MACH_RCV_TRAILER_AUDIT << 24)
}

gate_store_u32 :: proc "contextless" (buf: []u8, off: int, value: u32) -> bool {
	if off < 0 || len(buf) < off + 4 {return false}
	buf[off] = u8(value)
	buf[off + 1] = u8(value >> 8)
	buf[off + 2] = u8(value >> 16)
	buf[off + 3] = u8(value >> 24)
	return true
}

gate_load_u32 :: proc "contextless" (buf: []u8, off: int) -> (value: u32, ok: bool) {
	if off < 0 || len(buf) < off + 4 {return}
	value = u32(buf[off]) | u32(buf[off + 1]) << 8 | u32(buf[off + 2]) << 16 | u32(buf[off + 3]) << 24
	return value, true
}

gate_store_u64 :: proc "contextless" (buf: []u8, off: int, value: u64) -> bool {
	return gate_store_u32(buf, off, u32(value)) && gate_store_u32(buf, off + 4, u32(value >> 32))
}

gate_load_u64 :: proc "contextless" (buf: []u8, off: int) -> (value: u64, ok: bool) {
	low, low_ok := gate_load_u32(buf, off)
	high, high_ok := gate_load_u32(buf, off + 4)
	if !low_ok || !high_ok {return}
	return u64(low) | u64(high) << 32, true
}

gate_store_i32 :: proc "contextless" (buf: []u8, off: int, value: i32) -> bool {
	return gate_store_u32(buf, off, transmute(u32)value)
}

gate_load_i32 :: proc "contextless" (buf: []u8, off: int) -> (value: i32, ok: bool) {
	raw, raw_ok := gate_load_u32(buf, off)
	if !raw_ok {return}
	return transmute(i32)raw, true
}

gate_pack_handshake :: proc "contextless" (buf: []u8, remote, send_right: u32) -> (n: int, ok: bool) {
	if len(buf) < GATE_HANDSHAKE_SIZE || remote == 0 || send_right == 0 {return}
	for i in 0 ..< GATE_HANDSHAKE_SIZE {buf[i] = 0}
	if !gate_store_u32(buf, 0, MACH_MSGH_BITS_COMPLEX | MACH_MSG_TYPE_COPY_SEND) {return}
	if !gate_store_u32(buf, 4, u32(GATE_HANDSHAKE_SIZE)) {return}
	if !gate_store_u32(buf, 8, remote) {return}
	if !gate_store_u32(buf, 20, 7) {return}
	if !gate_store_u32(buf, GATE_DESC_COUNT_OFF, 1) {return}
	if !gate_store_u32(buf, GATE_DESC_OFF, send_right) {return}
	buf[GATE_DESC_OFF + 10] = u8(MACH_MSG_TYPE_COPY_SEND)
	buf[GATE_DESC_OFF + 11] = u8(MACH_MSG_PORT_DESCRIPTOR)
	return GATE_HANDSHAKE_SIZE, true
}

gate_handshake_send_right :: proc "contextless" (buf: []u8) -> (port: u32, ok: bool) {
	count, count_ok := gate_load_u32(buf, GATE_DESC_COUNT_OFF)
	if !count_ok || count != 1 || len(buf) < GATE_HANDSHAKE_SIZE {return}
	if buf[GATE_DESC_OFF + 11] != u8(MACH_MSG_PORT_DESCRIPTOR) {return}
	port, ok = gate_load_u32(buf, GATE_DESC_OFF)
	if port == 0 {ok = false}
	return
}

Gate_Request :: struct {
	magic, version, command: u32,
	arg0, arg1:              u64,
}

gate_pack_request :: proc "contextless" (
	buf: []u8,
	remote, reply: u32,
	command: Gate_Command,
	arg0, arg1: u64,
	items: []Layout_Item = nil,
) -> (n: int, ok: bool) {
	size := len(items) == 0 ? GATE_MSG_SIZE : GATE_ITEMS_OFF + len(items) * GATE_ITEM_SIZE
	if len(items) > LAYOUT_LIMIT || len(buf) < size || remote == 0 || reply == 0 {return}
	for i in 0 ..< size {buf[i] = 0}
	bits := u32(MACH_MSG_TYPE_COPY_SEND) | u32(MACH_MSG_TYPE_MAKE_SEND_ONCE) << 8
	if !gate_store_u32(buf, 0, bits) {return}
	if !gate_store_u32(buf, 4, u32(size)) {return}
	if !gate_store_u32(buf, 8, remote) {return}
	if !gate_store_u32(buf, 12, reply) {return}
	if !gate_store_u32(buf, 20, 1) {return}
	if !gate_store_u32(buf, GATE_OFF_MAGIC, GATE_MAGIC) {return}
	if !gate_store_u32(buf, GATE_OFF_VERSION, GATE_VERSION) {return}
	if !gate_store_u32(buf, GATE_OFF_COMMAND, u32(command)) {return}
	if !gate_store_u64(buf, GATE_OFF_ARG0, arg0) {return}
	if !gate_store_u64(buf, GATE_OFF_ARG1, arg1) {return}
	if len(items) == 0 {return GATE_MSG_SIZE, true}
	if !gate_store_u32(buf, GATE_ITEMS_HEADER_OFF, u32(len(items))) {return}
	for item, index in items {
		off := GATE_ITEMS_OFF + index * GATE_ITEM_SIZE
		if !gate_store_u32(buf, off, item.wid) {return}
		if !gate_store_i32(buf, off + 4, item.x) {return}
		if !gate_store_i32(buf, off + 8, item.y) {return}
	}
	return size, true
}

gate_unpack_items :: proc "contextless" (buf: []u8) -> (items: [LAYOUT_LIMIT]Layout_Item, count: int, ok: bool) {
	size, size_ok := gate_load_u32(buf, 4)
	declared, declared_ok := gate_load_u32(buf, GATE_ITEMS_HEADER_OFF)
	if !size_ok || !declared_ok || declared == 0 || declared > LAYOUT_LIMIT {return}
	if u64(size) != u64(GATE_ITEMS_OFF) + u64(declared) * GATE_ITEM_SIZE || int(size) > len(buf) {return}
	count = int(declared)
	for index in 0 ..< count {
		off := GATE_ITEMS_OFF + index * GATE_ITEM_SIZE
		wid, wid_ok := gate_load_u32(buf, off)
		x, x_ok := gate_load_i32(buf, off + 4)
		y, y_ok := gate_load_i32(buf, off + 8)
		if !wid_ok || !x_ok || !y_ok {return}
		items[index] = {wid, x, y}
	}
	return items, count, true
}

gate_unpack_request :: proc "contextless" (buf: []u8) -> (request: Gate_Request, ok: bool) {
	request.magic, ok = gate_load_u32(buf, GATE_OFF_MAGIC)
	if !ok {return}
	request.version, ok = gate_load_u32(buf, GATE_OFF_VERSION)
	if !ok {return}
	request.command, ok = gate_load_u32(buf, GATE_OFF_COMMAND)
	if !ok {return}
	request.arg0, ok = gate_load_u64(buf, GATE_OFF_ARG0)
	if !ok {return}
	request.arg1, ok = gate_load_u64(buf, GATE_OFF_ARG1)
	return
}

gate_received_reply_right :: proc "contextless" (buf: []u8) -> (port: u32, ok: bool) {
	bits, bits_ok := gate_load_u32(buf, 0)
	if !bits_ok || (bits & 0x1f) != MACH_MSG_TYPE_MOVE_SEND_ONCE {return}
	port, ok = gate_load_u32(buf, 8)
	if port == 0 {ok = false}
	return
}

gate_pack_reply :: proc "contextless" (buf: []u8, reply_right, command: u32, status: i32, data0, data1: u64) -> (n: int, ok: bool) {
	if len(buf) < GATE_MSG_SIZE || reply_right == 0 {return}
	for i in 0 ..< GATE_MSG_SIZE {buf[i] = 0}
	if !gate_store_u32(buf, 0, MACH_MSG_TYPE_MOVE_SEND_ONCE) {return}
	if !gate_store_u32(buf, 4, u32(GATE_MSG_SIZE)) {return}
	if !gate_store_u32(buf, 8, reply_right) {return}
	if !gate_store_u32(buf, GATE_OFF_MAGIC, GATE_REPLY_MAGIC) {return}
	if !gate_store_u32(buf, GATE_OFF_VERSION, GATE_VERSION) {return}
	if !gate_store_u32(buf, GATE_OFF_COMMAND, command) {return}
	if !gate_store_i32(buf, GATE_OFF_COMMAND + 4, status) {return}
	if !gate_store_u64(buf, GATE_OFF_ARG0, data0) {return}
	if !gate_store_u64(buf, GATE_OFF_ARG1, data1) {return}
	return GATE_MSG_SIZE, true
}

gate_pack_capabilities :: proc "contextless" (
	buf: []u8,
	reply_right, command: u32,
	status: i32,
	features, limit: u64,
	uuid: [16]u8,
	ops: []u16,
) -> (n: int, ok: bool) {
	if len(ops) > GATE_OP_REPORT_MAX {return}
	n, ok = gate_pack_reply(buf, reply_right, command, status, features, limit)
	if !ok {return}
	size := GATE_CAP_OPS_OFF + len(ops) * 4
	if len(buf) < size {return 0, false}
	for i in GATE_MSG_SIZE ..< size {buf[i] = 0}
	if !gate_store_u32(buf, 4, u32(size)) {return 0, false}
	for b, i in uuid {buf[GATE_CAP_UUID_OFF + i] = b}
	if !gate_store_u32(buf, GATE_CAP_COUNT_OFF, u32(len(ops))) {return 0, false}
	for op, i in ops {
		if !gate_store_u32(buf, GATE_CAP_OPS_OFF + i * 4, u32(op)) {return 0, false}
	}
	return size, true
}

present_claims :: proc "contextless" (op: u16, mask: u32) -> bool {
	if mask == 0 || mask & ~PRESENT_MASK != 0 {return false}
	for known, index in PRESENT_OPS {
		if known == op {return mask & (u32(1) << u32(index)) != 0}
	}
	return false
}

present_stage_mask :: proc(alpha, event, transform, clip: bool) -> u32 {
	mask: u32
	for op, index in PRESENT_OPS {
		if (alpha && op == 0x0e) || (event && op == 0x45) || (transform && op == 0x0f) ||
		   (clip && (op == 0x05 || op == 0x2f)) {
			mask |= u32(1) << u32(index)
		}
	}
	return mask
}

gated_ops_match :: proc(ops: []u32) -> bool {
	if len(ops) != len(GATED_OPS) {return false}
	for expected in GATED_OPS {
		found := false
		for op in ops {
			if op == u32(expected) {found = true; break}
		}
		if !found {return false}
	}
	return true
}

Gate_Reply :: struct {
	magic, version, command: u32,
	status:                  i32,
	data0, data1:            u64,
	uuid:      [16]u8,
	ops:       [GATE_OP_REPORT_MAX]u32,
	op_count:  u32,
	identity:  bool,
	rejected:  bool,
}

gate_unpack_reply :: proc "contextless" (buf: []u8) -> (reply: Gate_Reply, ok: bool) {
	reply.magic, ok = gate_load_u32(buf, GATE_OFF_MAGIC)
	if !ok {return}
	reply.version, ok = gate_load_u32(buf, GATE_OFF_VERSION)
	if !ok {return}
	reply.command, ok = gate_load_u32(buf, GATE_OFF_COMMAND)
	if !ok {return}
	reply.status, ok = gate_load_i32(buf, GATE_OFF_COMMAND + 4)
	if !ok {return}
	reply.data0, ok = gate_load_u64(buf, GATE_OFF_ARG0)
	if !ok {return}
	reply.data1, ok = gate_load_u64(buf, GATE_OFF_ARG1)
	if !ok {return}
	size, size_ok := gate_load_u32(buf, 4)
	if !size_ok || size < u32(GATE_MSG_SIZE) {return {}, false}
	if reply.command != u32(Gate_Command.Capabilities) || size == u32(GATE_MSG_SIZE) {
		return reply, true
	}
	count, count_ok := gate_load_u32(buf, GATE_CAP_COUNT_OFF)
	expect := u32(GATE_CAP_OPS_OFF) + count * 4
	if !count_ok || count > GATE_OP_REPORT_MAX || size != expect || int(size) > len(buf) {
		reply.rejected = true
		return reply, true
	}
	if GATE_CAP_UUID_OFF + 16 > len(buf) {reply.rejected = true; return reply, true}
	for i in 0 ..< 16 {reply.uuid[i] = buf[GATE_CAP_UUID_OFF + i]}
	for i in 0 ..< count {
		op, op_ok := gate_load_u32(buf, GATE_CAP_OPS_OFF + int(i) * 4)
		if !op_ok {reply.rejected = true; return reply, true}
		reply.ops[i] = op
	}
	reply.op_count = count
	reply.identity = true
	return reply, true
}

gate_audit_token :: proc "contextless" (buf: []u8) -> (token: Audit_Token, ok: bool) {
	size, size_ok := gate_load_u32(buf, 4)
	if !size_ok || size < u32(GATE_HEADER_SIZE) {return}
	anchor := (u64(size) + 3) & ~u64(3)
	if anchor + GATE_AUDIT_TRAILER_SIZE > u64(len(buf)) {return}
	trailer_type, type_ok := gate_load_u32(buf, int(anchor))
	trailer_size, trailer_ok := gate_load_u32(buf, int(anchor) + 4)
	if !type_ok || !trailer_ok || trailer_type != MACH_MSG_TRAILER_FORMAT_0 ||
	   trailer_size < GATE_AUDIT_TRAILER_SIZE || anchor + u64(trailer_size) > u64(len(buf)) {return}
	off := int(anchor) + GATE_TRAILER_AUDIT_OFF
	for i in 0 ..< 8 {
		word, word_ok := gate_load_u32(buf, off + i * 4)
		if !word_ok {return}
		token.val[i] = word
	}
	return token, true
}

gate_should_reclaim :: proc "contextless" (owner_pid, owner_pidversion, hello_pid, hello_pidversion: u32, owner_alive: bool) -> bool {
	if owner_pid == 0 {return false}
	if owner_alive {return false}
	if owner_pid == hello_pid && owner_pidversion == hello_pidversion {return false}
	return true
}

gate_decide :: proc "contextless" (owner_pid, owner_pidversion: ^u32, audit_ok: bool, pid, pidversion, version, command: u32) -> i32 {
	if !audit_ok || pid == 0 {return 4}
	if version != GATE_VERSION || command < 1 || command > u32(Gate_Command.OrderStatus) {return 1}
	if command == u32(Gate_Command.Hello) {
		if owner_pid^ == 0 {
			owner_pid^ = pid
			owner_pidversion^ = pidversion
		}
		if owner_pid^ != pid || owner_pidversion^ != pidversion {return 3}
		return 0
	}
	if owner_pid^ == 0 || pid != owner_pid^ || pidversion != owner_pidversion^ {return 4}
	return 0
}

gate_process_bootstrap_port :: proc() -> (port: u32, ok: bool) {
	kernel := gate_dlopen("/usr/lib/system/libsystem_kernel.dylib", 2)
	if kernel == nil {return}
	symbol := gate_dlsym(kernel, "bootstrap_port")
	if symbol == nil {return}
	port = (^u32)(symbol)^
	return port, port != 0
}
