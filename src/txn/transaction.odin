package txn

// AppKit window geometry and order. They do not arrive as SkyLight window
// routines. They arrive as an SLSTxn op stream inside one QuartzCore message,
// sent to the first port of the CARenderServer RegisterClient reply.
// Layouts are in docs/research/display-transaction-wire.md.
//
// The stream has no per-op length. An op whose argument shape is not listed
// here ends the parse: every later byte would be a guess.

// What differs between macOS builds. The message id is QuartzCore's. The op
// byte is the PKGTransaction dispatch index: 26B123 inserted an op at 0x8c,
// so each build has its own shape table.
Txn_Profile :: struct {
	build:   string,
	message: u32,
	shapes:  []string,
}

txn_profile :: proc(build: string) -> (profile: Txn_Profile, ok: bool) {
	switch build {
	case "26A434":
		return {build, 40002, TXN_SHAPES_26A434[:]}, true
	case "26B123":
		return {build, 40002, TXN_SHAPES_26B123[:]}, true
	}
	return
}

// Key record "SLSTxn" and the 0x05 that precedes the u64 byte count.
TXN_KEY := [?]u8{0x02, 0x01, 0x07, 0, 0, 0, 0, 0, 0, 0, 'S', 'L', 'S', 'T', 'x', 'n', 0, 0x05}

// The ops an event is built from. These indexes are below 0x8c, where the
// two builds' tables name the same handlers.
TXN_ORDER_WINDOW :: u8(0x01)
TXN_ORDER_GROUP :: u8(0x02)
TXN_SET_ALPHA :: u8(0x03)
TXN_SET_PROPERTY :: u8(0x08)
TXN_SET_SHAPE :: u8(0x0b)
TXN_SET_WARP :: u8(0x11)
TXN_MOVE_RELATIVE :: u8(0x41)
TXN_MOVE_WINDOW :: u8(0x42)
TXN_SET_CORNER_MASK :: u8(0x4a)
TXN_ORDER_FRONT :: u8(0x5d)
TXN_SET_TAGS :: u8(0x76)

// kCGSKitVisibleTagBit, in the low tag word.
TAG_VISIBLE :: u32(0x2000)

// Bit 60, in the high tag word. AppKit sets it in miniaturize: and clears it
// in deminiaturize:, one SetWindowTags each and nothing else on the wire. The
// name is from that behaviour, not from a symbol.
TAG_HIGH_MINIATURIZED :: u32(0x1000_0000)

Txn_Kind :: enum u8 {
	Move, // x, y: top-left global
	Attach, // x, y: top-left measured from the top-left of window `relative`
	Shape, // x, y, w, h: region bounds, window-relative
	Order, // order: 1 above relative, -1 below, 0 out. relative 0 is the whole stack
	Front,
	Tags, // low, high tag words. clear is true when the bits are removed
}

Txn_Event :: struct {
	kind:       Txn_Kind,
	window:     u32,
	x, y, w, h: i32,
	order:      i8,
	relative:   u32,
	low, high:  u32,
	clear:      bool,
}

// One letter per argument, in stream order:
//   i  packed int
//   f  number: 0x48 and an f32, else a packed int
//   d  number: 0x88 and an f64, else a packed int
//   b  raw byte      u  16 raw bytes (a UUID)
//   k  inline bytes, counted by the i right before it
//   s  string        p  shadow property list        a  space id array
//   (  the fields up to the matching ) repeat; the i before ( is the count
//   v  property value        w  warp mesh        m  corner mask bytes
//      (hand-read forms only)
txn_fields :: proc "contextless" (profile: Txn_Profile, op: u8) -> (fields: string, ok: bool) {
	// The two handlers the derivation gives no shape, and the one whose byte
	// count is not the int before the bytes, read by hand. They are the same
	// code in 26A434 and 26B123.
	switch op {
	case TXN_SET_CORNER_MASK:
		return "iiiiiddddm", true
	case TXN_SET_PROPERTY:
		return "isv", true
	case TXN_SET_WARP:
		return "iiiw", true
	}
	if int(op) >= len(profile.shapes) {return}
	fields = profile.shapes[op]
	return fields, fields != "?"
}

// _SLSTransactionEncode_packed64 (26B123 0x18273a224). The tag's high nibble
// is the count of big-endian bytes that follow. The low nibble is the sign:
// leading bytes equal to the sign fill were dropped by the encoder.
packed_int :: proc "contextless" (buf: []u8, pos: int) -> (value: i64, next: int, ok: bool) {
	if pos < 0 || pos >= len(buf) {return}
	tag := buf[pos]
	count := int(tag >> 4)
	sign := tag & 0x0f
	if count > 8 || sign > 1 || pos + 1 + count > len(buf) {return}
	raw: u64 = sign == 1 ? ~u64(0) : 0
	for i in 0 ..< count {
		raw = raw << 8 | u64(buf[pos + 1 + i])
	}
	return transmute(i64)raw, pos + 1 + count, true
}

// Floor to an integer. Out of range, infinite, and NaN saturate, so a
// caller's range check refuses them.
floor_i64 :: proc "contextless" (value: f64) -> i64 {
	if !(value > -9.0e18) {return min(i64)}
	if !(value < 9.0e18) {return max(i64)}
	whole := i64(value)
	if f64(whole) > value {whole -= 1}
	return whole
}

// A number is a packed int when the value is integral. Otherwise it is a tag
// and the raw little-endian float. wide selects which float the op carries:
// 0x88 and an f64, or 0x48 and an f32. The value is floored.
packed_number :: proc "contextless" (buf: []u8, pos: int, wide: bool) -> (value: i64, next: int, ok: bool) {
	if pos < 0 || pos >= len(buf) {return}
	if wide && buf[pos] == 0x88 {
		bits := load_u64(buf, pos + 1) or_return
		return floor_i64(transmute(f64)bits), pos + 9, true
	}
	if !wide && buf[pos] == 0x48 {
		bits := load_u32(buf, pos + 1) or_return
		return floor_i64(f64(transmute(f32)bits)), pos + 5, true
	}
	return packed_int(buf, pos)
}

// Serialized CGRegion: little-endian i32 runs. Each band is y, n, then n-2
// span edges. n counts the whole band. INT32_MAX ends the region. A band's
// spans cover from its y to the next band's y.
region_bounds :: proc "contextless" (region: []u8) -> (x, y, w, h: i32, ok: bool) {
	pos := 0
	min_x, max_x := max(i32), min(i32)
	min_y, max_y := max(i32), min(i32)
	open := false
	for {
		band_y, y_ok := load_i32(region, pos)
		if !y_ok {return}
		if open {
			max_y = band_y
			open = false
		}
		if band_y == max(i32) {
			if pos + 4 != len(region) {return}
			break
		}
		n, n_ok := load_i32(region, pos + 4)
		if !n_ok || n < 2 || n % 2 != 0 {return}
		for i in 0 ..< int(n) - 2 {
			edge, edge_ok := load_i32(region, pos + 8 + i * 4)
			if !edge_ok {return}
			min_x = min(min_x, edge)
			max_x = max(max_x, edge)
		}
		if n > 2 {
			min_y = min(min_y, band_y)
			open = true
		}
		pos += int(n) * 4
	}
	if min_x > max_x || min_y > max_y {return 0, 0, 0, 0, true}
	width := i64(max_x) - i64(min_x)
	height := i64(max_y) - i64(min_y)
	if width > i64(max(i32)) || height > i64(max(i32)) {return}
	return min_x, min_y, i32(width), i32(height), true
}

// _SLSTransactionDecode_CFString (26B123 0x18273a698). One kind byte: 0 is no
// string. Otherwise a u32 unit count and the units: kind 1 is 16-bit, kind 2
// is 8-bit. There is no terminator.
skip_string :: proc "contextless" (buf: []u8, pos: int) -> (next: int, ok: bool) {
	if pos < 0 || pos >= len(buf) {return}
	kind := buf[pos]
	if kind == 0 {return pos + 1, true}
	if kind > 2 {return}
	count := load_u32(buf, pos + 1) or_return
	size := u64(count) << (kind == 1 ? 1 : 0)
	if size > u64(len(buf) - pos - 5) {return}
	return pos + 5 + int(size), true
}

// _SLSTransactionEncode_ShadowProperties block (26B123 0x18273fa48). A packed
// entry count, then per entry a key string and either 0x00 and one bool
// byte, or 0x01 and an f32 number.
skip_shadow :: proc "contextless" (buf: []u8, pos: int) -> (next: int, ok: bool) {
	count, at, count_ok := packed_int(buf, pos)
	if !count_ok || count < 0 || count > 64 {return}
	for _ in 0 ..< count {
		at = skip_string(buf, at) or_return
		if at + 2 > len(buf) {return}
		kind := buf[at]
		at += 1
		switch kind {
		case 0:
			at += 1
		case 1:
			_, at = packed_number(buf, at, false) or_return
		case:
			return
		}
	}
	return at, true
}

// The op stream of the SLSTxn record in one message.
transaction_ops :: proc "contextless" (msg: []u8) -> (ops: []u8, ok: bool) {
	key := TXN_KEY
	last := len(msg) - len(key) - 8
	for start := HEADER_SIZE; start <= last; start += 1 {
		if msg[start] != key[0] {continue}
		matched := true
		for b, i in key {
			if msg[start + i] != b {matched = false; break}
		}
		if !matched {continue}
		body := start + len(key) + 8
		count, count_ok := load_u64(msg, start + len(key))
		if !count_ok || count > u64(len(msg) - body) {return}
		return msg[body:body + int(count)], true
	}
	return
}

// _SLSTransactionDecode_CGSSpaceIDArray (26B123 0x182a57b00): a packed count,
// then that many packed space ids.
skip_space_ids :: proc "contextless" (buf: []u8, pos: int) -> (next: int, ok: bool) {
	count, at := packed_int(buf, pos) or_return
	if count < 0 || count > i64(len(buf) - at) {return}
	for _ in 0 ..< count {
		_, at = packed_int(buf, at) or_return
	}
	return at, true
}

// The value PKGTransactionSetWindowProperty (26B123 0x182a58d24) reads after
// the key. One kind byte: 0 is no value, 1 a string, 2 one bool byte, 3 a
// packed byte count and the bytes.
skip_property :: proc "contextless" (buf: []u8, pos: int) -> (next: int, ok: bool) {
	if pos < 0 || pos >= len(buf) {return}
	at := pos + 1
	switch buf[pos] {
	case 0:
		return at, true
	case 1:
		return skip_string(buf, at)
	case 2:
		return at + 1, at < len(buf)
	case 3:
		size: i64
		size, at = packed_int(buf, at) or_return
		if size < 0 || size > i64(len(buf) - at) {return}
		return at + int(size), true
	}
	return
}

// The index of the ) that closes the group opened at fields[open].
group_end :: proc "contextless" (fields: string, open: int) -> (end: int, ok: bool) {
	depth := 0
	for index in open ..< len(fields) {
		switch fields[index] {
		case '(':
			depth += 1
		case ')':
			depth -= 1
			if depth == 0 {return index, true}
		}
	}
	return
}

// The arguments of one op that an event is built from. ints holds the first
// four i, f, and d values in order.
Txn_Args :: struct {
	ints:      [4]i64,
	int_count: int,
	byte:      u8,
	region:    []u8,
}

Txn_Reader :: struct {
	ops:      []u8,
	at:       int,
	args:     Txn_Args,
	last_int: i64,
}

// Read fields[from:] up to its end, or to the ) of the group it starts in.
// next is the index after what was read.
txn_read :: proc "contextless" (r: ^Txn_Reader, fields: string, from: int) -> (next: int, ok: bool) {
	ops := r.ops
	previous: u8
	index := from
	for index < len(fields) {
		field := fields[index]
		index += 1
		switch field {
		case 'i', 'f', 'd':
			value: i64
			if field == 'i' {
				value, r.at = packed_int(ops, r.at) or_return
				r.last_int = value
			} else {
				value, r.at = packed_number(ops, r.at, field == 'd') or_return
			}
			if r.args.int_count < len(r.args.ints) {
				r.args.ints[r.args.int_count] = value
				r.args.int_count += 1
			}
		case 'b':
			if r.at >= len(ops) {return}
			r.args.byte = ops[r.at]
			r.at += 1
		case 'u':
			if len(ops) - r.at < 16 {return}
			r.at += 16
		case 'k':
			if previous != 'i' {return}
			size := r.last_int
			if size < 0 || size > i64(len(ops) - r.at) {return}
			r.args.region = ops[r.at:r.at + int(size)]
			r.at += int(size)
		case 's':
			r.at = skip_string(ops, r.at) or_return
		case 'p':
			r.at = skip_shadow(ops, r.at) or_return
		case 'a':
			r.at = skip_space_ids(ops, r.at) or_return
		case 'v':
			r.at = skip_property(ops, r.at) or_return
		case 'm':
			// PKGTransactionSetWindowCornerMask (26B123 0x182a5df68): the window,
			// the mask's byte count, then its other ints and numbers. The bytes
			// are read only when the count is at least 1.
			if r.args.int_count < 2 {return}
			size := max(r.args.ints[1], 0)
			if size > i64(len(ops) - r.at) {return}
			r.at += int(size)
		case 'w':
			// PKGTransactionSetWindowWarp (26B123 0x182a5a048): the window, the
			// mesh's two sizes, then four f32 numbers per mesh point.
			if r.args.int_count < 3 {return}
			across, down := r.args.ints[1], r.args.ints[2]
			left := i64(len(ops) - r.at)
			if across < 0 || down < 0 || (down != 0 && across > left / down) {return}
			for _ in 0 ..< across * down * 4 {
				_, r.at = packed_number(ops, r.at, false) or_return
			}
		case '(':
			// Every pass reads at least one byte, so the count is bounded.
			if previous != 'i' || r.last_int < 0 || r.last_int > i64(len(ops) - r.at) {return}
			close := group_end(fields, index - 1) or_return
			count := r.last_int
			for _ in 0 ..< count {
				_ = txn_read(r, fields, index) or_return
			}
			index = close + 1
			field = ')'
		case ')':
			return index, true
		case:
			return
		}
		previous = field
	}
	return index, true
}

txn_args :: proc "contextless" (ops: []u8, pos: int, fields: string) -> (args: Txn_Args, next: int, ok: bool) {
	reader := Txn_Reader{ops = ops, at = pos}
	txn_read(&reader, fields, 0) or_return
	return reader.args, reader.at, true
}

fits_u32 :: proc "contextless" (value: i64) -> bool {
	return value >= 0 && value <= i64(max(u32))
}

fits_i32 :: proc "contextless" (value: i64) -> bool {
	return value >= i64(min(i32)) && value <= i64(max(i32))
}

// The event one op stands for. emit is false for an op that only has to be
// stepped over. ok is false when an argument is out of range.
txn_event :: proc "contextless" (op: u8, args: Txn_Args) -> (event: Txn_Event, emit, ok: bool) {
	ints := args.ints
	switch op {
	case TXN_MOVE_WINDOW:
		if !fits_i32(ints[1]) || !fits_i32(ints[2]) {return}
		event.kind = .Move
		event.x, event.y = i32(ints[1]), i32(ints[2])
	case TXN_MOVE_RELATIVE:
		// The window it is measured from comes first, then the window placed.
		// Live, Chess 26A434: read the other way round, the board's parent
		// landed 32 points too low.
		if !fits_u32(ints[0]) || !fits_u32(ints[1]) || !fits_i32(ints[2]) || !fits_i32(ints[3]) {return}
		event.kind = .Attach
		event.relative = u32(ints[0])
		event.window = u32(ints[1])
		event.x, event.y = i32(ints[2]), i32(ints[3])
		return event, true, true
	case TXN_SET_SHAPE:
		event.kind = .Shape
		event.x, event.y, event.w, event.h = region_bounds(args.region) or_return
	case TXN_ORDER_WINDOW, TXN_ORDER_GROUP:
		order := transmute(i8)args.byte
		if order < -1 || order > 1 || !fits_u32(ints[1]) {return}
		event.kind = .Order
		event.order = order
		event.relative = u32(ints[1])
	case TXN_ORDER_FRONT:
		event.kind = .Front
	case TXN_SET_TAGS:
		if !fits_u32(ints[1]) || !fits_u32(ints[2]) || args.byte > 1 {return}
		event.kind = .Tags
		event.low, event.high = u32(ints[1]), u32(ints[2])
		event.clear = args.byte == 1
	case:
		return event, false, true
	}
	if !fits_u32(ints[0]) {return}
	event.window = u32(ints[0])
	return event, true, true
}

// Decode ops into out. parsed is the offset of the first byte not decoded.
// complete is false when an unknown op, a malformed argument, or a full out
// stopped the parse; events before that point are still valid.
transaction_events :: proc "contextless" (
	profile: Txn_Profile,
	ops: []u8,
	out: []Txn_Event,
) -> (count, parsed: int, complete: bool) {
	pos := 0
	for pos < len(ops) {
		op := ops[pos]
		fields, known := txn_fields(profile, op)
		if !known {return count, pos, false}
		args, next, args_ok := txn_args(ops, pos + 1, fields)
		if !args_ok {return count, pos, false}
		event, emit, event_ok := txn_event(op, args)
		if !event_ok {return count, pos, false}
		if emit {
			if count >= len(out) {return count, pos, false}
			out[count] = event
			count += 1
		}
		pos = next
	}
	return count, pos, true
}

// Windows as AppKit placed them, keyed by the WindowServer window id. This is
// what the app asked for, read off the wire, not a WindowServer query.
Wire_Window :: struct {
	id:           u32,
	x, y, w, h:   i32,
	placed:       bool,
	shaped:       bool,
	visible:      bool,
	miniaturized: bool,
	parent:       u32, // when set, x and y are measured from this window's top-left
	ctx:          u32, // the CA context that draws it, from SetWindowLayerContext
	owner:        u32, // pid of the app whose message first named it; 0 when unknown
	// Asked of WindowServer by its payload; the relay cannot know either.
	ordered_in:   bool,
	level:        i32,
	attached:     u32, // the server's parent: a sheet's or a panel's window; frames stay global
}

Wire :: struct {
	windows:      [CAP]Wire_Window,
	count:        int,
	stack:        [CAP]u32, // bottom to top
	stack_count:  int,
	transactions: u64,
	incomplete:   u64,
}

wire_find :: proc "contextless" (wire: ^Wire, id: u32) -> int {
	for index in 0 ..< wire.count {
		if wire.windows[index].id == id {return index}
	}
	return -1
}

wire_stack_index :: proc "contextless" (wire: ^Wire, id: u32) -> int {
	for index in 0 ..< wire.stack_count {
		if wire.stack[index] == id {return index}
	}
	return -1
}

wire_unstack :: proc "contextless" (wire: ^Wire, id: u32) {
	kept := 0
	for index in 0 ..< wire.stack_count {
		if wire.stack[index] == id {continue}
		wire.stack[kept] = wire.stack[index]
		kept += 1
	}
	wire.stack_count = kept
}

wire_stack_insert :: proc "contextless" (wire: ^Wire, id: u32, at: int) {
	if wire.stack_count >= CAP {return}
	slot := clamp(at, 0, wire.stack_count)
	for index := wire.stack_count; index > slot; index -= 1 {
		wire.stack[index] = wire.stack[index - 1]
	}
	wire.stack[slot] = id
	wire.stack_count += 1
}

wire_remove :: proc "contextless" (wire: ^Wire, id: u32) {
	wire_unstack(wire, id)
	index := wire_find(wire, id)
	if index < 0 {return}
	wire.count -= 1
	wire.windows[index] = wire.windows[wire.count]
	wire.windows[wire.count] = {}
}

// An app that ends without TerminateWindow leaves its windows behind.
wire_remove_owner :: proc "contextless" (wire: ^Wire, owner: u32) -> (removed: int) {
	if owner == 0 {return}
	for index := wire.count - 1; index >= 0; index -= 1 {
		if wire.windows[index].owner != owner {continue}
		wire_remove(wire, wire.windows[index].id)
		removed += 1
	}
	return
}

// SetWindowLayerContext can come before the window's first transaction.
wire_bind :: proc "contextless" (wire: ^Wire, id, ctx: u32, owner: u32 = 0) -> bool {
	if id == 0 || ctx == 0 {return false}
	index := wire_find(wire, id)
	if index < 0 {
		if wire.count >= CAP {return false}
		index = wire.count
		wire.windows[index] = {id = id, owner = owner}
		wire.count += 1
	}
	wire.windows[index].ctx = ctx
	return true
}

// One window's context at its place in a host view. x and y are the
// bottom-left corner, y up, as a layer frame takes them.
Wire_Layer :: struct {
	window, ctx: u32,
	x, y, w, h:  i32,
}

// A window a host can show: on screen, and its context is known. Callers
// walk the stack, so it is ordered in as well.
wire_shown :: proc "contextless" (wire: ^Wire, id: u32) -> (window: Wire_Window, ok: bool) {
	index := wire_find(wire, id)
	if index < 0 {return}
	window = wire.windows[index]
	return window, wire_on_screen(window) && window.ctx != 0
}

// A window with a frame that the app has made visible and not miniaturized.
// Being ordered in is the stack's business, not this predicate's.
wire_on_screen :: proc "contextless" (window: Wire_Window) -> bool {
	return window.placed && window.shaped && window.visible && !window.miniaturized
}

WIRE_PARENT_DEPTH :: 8

// A window's global top-left. A window placed against another one follows
// it: the server moves the pair and sends no op for the follower. A parent
// that is not in the table, or a chain longer than any real one, leaves the
// offsets as they are.
wire_origin :: proc "contextless" (wire: ^Wire, window: Wire_Window) -> (x, y: i32) {
	left, top := i64(window.x), i64(window.y)
	parent := window.parent
	for _ in 0 ..< WIRE_PARENT_DEPTH {
		if parent == 0 {break}
		index := wire_find(wire, parent)
		if index < 0 {break}
		left += i64(wire.windows[index].x)
		top += i64(wire.windows[index].y)
		parent = wire.windows[index].parent
	}
	if !fits_i32(left) || !fits_i32(top) {return window.x, window.y}
	return i32(left), i32(top)
}

// The topmost window under a global top-left point, 0 for none. A window is
// its shape's bounding box, half-open, once it is on screen and ordered in.
wire_hit :: proc "contextless" (wire: ^Wire, px, py: i32) -> u32 {
	for at := wire.stack_count - 1; at >= 0; at -= 1 {
		index := wire_find(wire, wire.stack[at])
		if index < 0 {continue}
		window := wire.windows[index]
		if !wire_on_screen(window) {continue}
		x, y := wire_origin(wire, window)
		dx, dy := i64(px) - i64(x), i64(py) - i64(y)
		if dx >= 0 && dx < i64(window.w) && dy >= 0 && dy < i64(window.h) {return window.id}
	}
	return 0
}

// How many windows a host can show.
wire_shown_count :: proc "contextless" (wire: ^Wire) -> (count: int) {
	for id in wire.stack[:wire.stack_count] {
		_ = wire_shown(wire, id) or_continue
		count += 1
	}
	return
}

// The shown windows, bottom of the stack first, in a view `height` tall whose
// top-left corner is the global point (origin_x, origin_y).
wire_layers :: proc "contextless" (wire: ^Wire, origin_x, origin_y, height: i32, out: []Wire_Layer) -> (count: int) {
	for id in wire.stack[:wire.stack_count] {
		if count >= len(out) {break}
		window := wire_shown(wire, id) or_continue
		left, top := wire_origin(wire, window)
		x := i64(left) - i64(origin_x)
		y := i64(height) - (i64(top) - i64(origin_y)) - i64(window.h)
		if !fits_i32(x) || !fits_i32(y) {continue}
		out[count] = {window.id, window.ctx, i32(x), i32(y), window.w, window.h}
		count += 1
	}
	return
}

wire_order :: proc "contextless" (wire: ^Wire, id: u32, order: i8, relative: u32) {
	wire_unstack(wire, id)
	if order == 0 {return}
	anchor := relative == 0 ? -1 : wire_stack_index(wire, relative)
	at := order > 0 ? wire.stack_count : 0
	if anchor >= 0 {at = order > 0 ? anchor + 1 : anchor}
	wire_stack_insert(wire, id, at)
}

wire_apply :: proc "contextless" (wire: ^Wire, event: Txn_Event, owner: u32 = 0) {
	if event.window == 0 {return}
	index := wire_find(wire, event.window)
	if index < 0 {
		if wire.count >= CAP {return}
		index = wire.count
		wire.windows[index] = {id = event.window, owner = owner}
		wire.count += 1
	}
	window := &wire.windows[index]
	switch event.kind {
	case .Move:
		window.x, window.y = event.x, event.y
		window.parent = 0
		window.placed = true
	case .Attach:
		window.x, window.y = event.x, event.y
		window.parent = event.relative == window.id ? 0 : event.relative
		window.placed = true
	case .Shape:
		window.w, window.h = event.w, event.h
		window.shaped = true
	case .Order:
		wire_order(wire, event.window, event.order, event.relative)
	case .Front:
		wire_order(wire, event.window, 1, 0)
	case .Tags:
		if event.low & TAG_VISIBLE != 0 {window.visible = !event.clear}
		if event.high & TAG_HIGH_MINIATURIZED != 0 {window.miniaturized = !event.clear}
	}
}

// Zero the value bytes of one packed number in place, keeping its encoding
// length so the SLSTxn framing is unchanged. 0x48 is an f32 tag and four bytes;
// 0x88 an f64 tag and eight; otherwise it is a packed int whose tag's high
// nibble counts the big-endian value bytes that follow.
zero_number_in_place :: proc "contextless" (buf: []u8, pos: int) -> (next: int, ok: bool) {
	if pos < 0 || pos >= len(buf) {return}
	switch buf[pos] {
	case 0x48:
		if pos + 5 > len(buf) {return}
		for i in 1 ..= 4 {buf[pos + i] = 0}
		return pos + 5, true
	case 0x88:
		if pos + 9 > len(buf) {return}
		for i in 1 ..= 8 {buf[pos + i] = 0}
		return pos + 9, true
	case:
		count := int(buf[pos] >> 4)
		if count > 8 || pos + 1 + count > len(buf) {return}
		for i in 1 ..= count {buf[pos + i] = 0}
		// The low nibble is the sign fill; clearing it makes the value exactly 0.
		buf[pos] &= 0xf0
		return pos + 1 + count, true
	}
}

// Rewrite every SetWindowAlpha op in an op stream to alpha 0, in place, so the
// real WindowServer stops drawing the window while the app's Core Animation
// context keeps rendering into the hosted copy. Only the value bytes of the
// two floats are zeroed, so the length and structure stay valid. The caller
// reads the wire table before this runs.
//
// A window is hidden only when the wire table already knows a Core Animation
// context for it (`ctx != 0`), i.e. one Shoji can host: an original is never
// hidden unless there is a copy to show in its place. Returns the ops changed.
transaction_hide_windows :: proc "contextless" (
	profile: Txn_Profile,
	ops: []u8,
	wire: ^Wire,
) -> (hidden: int) {
	pos := 0
	for pos < len(ops) {
		op := ops[pos]
		fields, known := txn_fields(profile, op)
		if !known {return}
		if op == TXN_SET_ALPHA {
			// Shape "iff": the window id, then the two alpha floats.
			if window, at, ok := packed_int(ops, pos + 1); ok && window_hostable(wire, window) {
				if at2, ok2 := zero_number_in_place(ops, at); ok2 {
					if _, ok3 := zero_number_in_place(ops, at2); ok3 {hidden += 1}
				}
			}
		}
		_, next, ok := txn_args(ops, pos + 1, fields)
		if !ok {return}
		pos = next
	}
	return
}

// Whether the wire table holds a Core Animation context for this window, so a
// hosted copy can stand in for the hidden original. A nil wire hosts nothing.
window_hostable :: proc "contextless" (wire: ^Wire, window: i64) -> bool {
	if wire == nil || window < 0 || window > i64(max(u32)) {return false}
	index := wire_find(wire, u32(window))
	return index >= 0 && wire.windows[index].ctx != 0
}

// Apply the SLSTxn of one message. found is false when the message carries none.
wire_note :: proc "contextless" (
	wire: ^Wire,
	profile: Txn_Profile,
	msg: []u8,
	owner: u32 = 0,
) -> (parsed: int, complete, found: bool) {
	id, id_ok := load_u32(msg, 20)
	if !id_ok || profile.message == 0 || id != profile.message {return}
	ops, ops_ok := transaction_ops(msg)
	if !ops_ok {return}
	events: [64]Txn_Event
	count: int
	count, parsed, complete = transaction_events(profile, ops, events[:])
	for event in events[:count] {
		wire_apply(wire, event, owner)
	}
	wire.transactions += 1
	if !complete {wire.incomplete += 1}
	return parsed, complete, true
}
