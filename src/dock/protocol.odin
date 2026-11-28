package dock

import "core:math"
import "core:strings"
VERSION :: "shoji-sa-2"
MAX_PACKET :: 4096
Opcode :: enum u8 {
	Handshake = 1,
	Space_Focus,
	Space_Create,
	Space_Destroy,
	Space_Move,
	Window_Move,
	Window_Opacity,
	Window_Opacity_Fade,
	Window_Layer,
	Window_Sticky,
	Window_Shadow,
	Window_Focus,
	Window_Scale,
	Proxy_In,
	Proxy_Out,
	Window_Order,
	Window_Order_In,
	Window_List_To_Space,
	Window_To_Space,
	Space_Create_Tracked,
	// Target Space, window, source Space. Uses the transaction table (ops
	// 0x18/0x19) so the experimental WindowServer gate can stage placement;
	// SLSMoveWindowsToManagedSpace bypasses that table (managed-move-20261105).
	Window_To_Space_Transaction,
	// Window, u8 conceal. One transaction sets system alpha and the event
	// shape, so a concealed window is neither drawn nor hit-tested. Alpha
	// alone leaves the window catching clicks (live, 26B123).
	Window_Conceal,
	// One Dock transaction: system alpha, event shape, transform, global clip,
	// any subset. Clip reuses the event rect. Fixed 82-byte body.
	Window_Present,
}
// Window_Present mask bits. Clip and event share x,y,w,h.
PRESENT_ALPHA :: u8(1)
PRESENT_EVENT :: u8(2)
PRESENT_TRANSFORM :: u8(4)
PRESENT_CLIP :: u8(8)
PRESENT_SIZE :: 82
Capability :: enum u32 {
	Dock_Spaces,
	Desktop_Pictures,
	Add_Space,
	Remove_Space,
	Move_Space,
	Focus_Window,
	Animation_Patch,
	Transaction_Diagnostics,
	Tracked_Space_Create,
	Window_Layer_Keys,
	Space_Transaction,
	Window_Conceal,
	Window_Present,
}
Capabilities :: bit_set[Capability;u32]
Status :: enum u8 {
	OK,
	Invalid_Message,
	Unsupported,
	Operation_Failed,
	Version_Mismatch,
	Native_Error,
}
Native_Stage :: enum u8 {
	None,
	Transaction_Create,
	Proxy_Order,
	System_Alpha,
	Transaction_Commit,
}
Native_Failure :: struct {
	stage: Native_Stage,
	code:  i32,
}
note_native_failure :: proc(failure: ^Native_Failure, stage: Native_Stage, code: i32) {
	if failure != nil && failure.stage == .None && code != 0 {
		failure^ = {stage, code}
	}
}
Packet :: struct {
	data:  [MAX_PACKET]u8,
	count: int,
	valid: bool,
}
Reader :: struct {
	data:   []u8,
	offset: int,
	valid:  bool,
}
begin :: proc(op: Opcode) -> Packet {
	p := Packet {
		count = 3,
		valid = true,
	}; p.data[2] = u8(op); return p
}
pack :: proc(p: ^Packet, value: $T) {
	if !p.valid || p.count + size_of(T) > MAX_PACKET {
		p.valid = false; return
	}
	value := value
	copy(p.data[p.count:], (([^]u8)(&value))[:size_of(T)])
	p.count += size_of(T)
}
finish :: proc(p: ^Packet) -> []u8 {
	if !p.valid {
		return nil
	}
	n := p.count - 2; p.data[0] = u8(n); p.data[1] = u8(n >> 8)
	return p.data[:p.count]
}
reader :: proc(bytes: []u8) -> Reader {return {data = bytes, valid = true}}
unpack :: proc(r: ^Reader, $T: typeid) -> (value: T) {
	if !r.valid || r.offset + size_of(T) > len(r.data) {
		r.valid = false; return
	}
	copy(((^[size_of(T)]u8)(&value))[:], r.data[r.offset:r.offset + size_of(T)])
	r.offset += size_of(T); return
}
complete :: proc(r: Reader) -> bool {return r.valid && r.offset == len(r.data)}
expected_size :: proc(op: Opcode) -> int {
	switch op {
	case .Handshake:
		return 0
	case .Space_Focus, .Space_Create, .Space_Destroy, .Space_Create_Tracked:
		return 8
	case .Space_Move:
		return 25
	case .Window_Move, .Window_Opacity_Fade, .Window_To_Space, .Window_Order:
		return 12
	case .Window_Opacity, .Window_Layer:
		return 8
	case .Window_Sticky, .Window_Shadow, .Window_Conceal:
		return 5
	case .Window_Present:
		return PRESENT_SIZE
	case .Window_Focus:
		return 4
	case .Window_Scale, .Window_To_Space_Transaction:
		return 20
	case .Proxy_In, .Proxy_Out, .Window_Order_In, .Window_List_To_Space:
		return -1
	}
	return -2
}
validate :: proc(op: Opcode, data: []u8) -> bool {
	if u8(op) < 1 || u8(op) > u8(Opcode.Window_Present) {
		return false
	}
	expected := expected_size(op)
	if expected >= 0 {
		return len(data) == expected
	}
	r := reader(data)
	if op == .Window_List_To_Space {
		unpack(&r, u64)
	}
	count := unpack(&r, i32)
	if !r.valid || count < 0 || count > MAX_PACKET / 4 {
		return false
	}
	for _ in 0 ..< count {
		id := unpack(&r, u32)
		if (op == .Proxy_In || op == .Proxy_Out) && id != 0 {
			unpack(&r, u32)
		}
	}
	return complete(r)
}
Present_Request :: struct {
	window:             u32,
	mask:               u8,
	event_kind:         u8, // 0 empty, 1 rectangle
	alpha:              f32,
	x, y, w, h:         i32,
	p0, p1:             i32,
	a, b, c, d, tx, ty: f64,
}

present_read :: proc(data: []u8) -> (req: Present_Request, ok: bool) {
	if len(data) != PRESENT_SIZE {
		return
	}
	r := reader(data)
	req.window = unpack(&r, u32)
	req.mask = unpack(&r, u8)
	req.event_kind = unpack(&r, u8)
	req.alpha = unpack(&r, f32)
	req.x = unpack(&r, i32)
	req.y = unpack(&r, i32)
	req.w = unpack(&r, i32)
	req.h = unpack(&r, i32)
	req.p0 = unpack(&r, i32)
	req.p1 = unpack(&r, i32)
	req.a = unpack(&r, f64)
	req.b = unpack(&r, f64)
	req.c = unpack(&r, f64)
	req.d = unpack(&r, f64)
	req.tx = unpack(&r, f64)
	req.ty = unpack(&r, f64)
	ok = complete(r) && present_valid(req)
	return
}

present_finite :: proc(value: f64) -> bool {
	return !math.is_nan(value) && !math.is_inf(value)
}

present_valid :: proc(req: Present_Request) -> bool {
	known := PRESENT_ALPHA | PRESENT_EVENT | PRESENT_TRANSFORM | PRESENT_CLIP
	if req.window == 0 || req.mask == 0 || req.mask & known != req.mask {
		return false
	}
	if req.mask & PRESENT_ALPHA != 0 {
		if math.is_nan(req.alpha) || req.alpha < 0 || req.alpha > 1 {
			return false
		}
	}
	// Event and clip share one rect. Kind 0 is an empty region. Kind 1 needs
	// a positive size; a zero rect is not sent.
	if req.mask & (PRESENT_EVENT | PRESENT_CLIP) != 0 {
		if req.event_kind > 1 {
			return false
		}
		if req.event_kind == 1 && (req.w <= 0 || req.h <= 0) {
			return false
		}
	}
	if req.mask & PRESENT_TRANSFORM != 0 {
		if !present_finite(req.a) ||
		   !present_finite(req.b) ||
		   !present_finite(req.c) ||
		   !present_finite(req.d) ||
		   !present_finite(req.tx) ||
		   !present_finite(req.ty) {
			return false
		}
	}
	return true
}

handshake :: proc(data: []u8) -> (caps: Capabilities, ok: bool) {
	at := strings.index_byte(string(data), 0)
	if at < 0 || string(data[:at]) != VERSION || len(data) != at + 5 {
		return
	}
	r := reader(data[at + 1:]); caps = unpack(&r, Capabilities); ok = complete(r); return
}

// These are CGWindowLevelKey values, not native sublevels. MinimumWindow (1)
// wraps to a positive sublevel on macOS 15; BackstopMenu (3) is the below level.
window_layer_key :: proc(value: f64, caps: Capabilities) -> i32 {
	if value < 0 {
		return .Window_Layer_Keys in caps ? 3 : 4
	}
	if value > 0 {
		return .Window_Layer_Keys in caps ? 5 : 6
	}
	return 4
}

// Preserve old clients while correcting the formerly emitted below/above keys.
normalize_window_layer_key :: proc(key: i32) -> (i32, bool) {
	switch key {
	case 1, 3:
		return 3, true
	case 4:
		return 4, true
	case 5, 6:
		return 5, true
	case:
		return 0, false
	}
}
