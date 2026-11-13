package display

// SkyLight wire ids on macOS 26B123. The 0x200000 cstring table stores
// msgh_id - 1, so a name looked up there is the next routine. The demux at
// 0x182b1de18 uses index = msgh_id - 29000.
//
// 29010 GetSessionPort is the 24-byte session request. Its reply carries the
// connection send right. 29016 CopySessionClientDictionary is the 44-byte one.
// Neither carries a window.
//
// 29011 SetSessionScreenLockWindow accepts a non-complex request of size 0x28
// and loads two u32s at offset 0x20. The second is the argument to
// window_by_id. The guest's session port did not send 29011.

GET_SESSION_PORT :: u32(29010)
COPY_SESSION_CLIENT_DICTIONARY :: u32(29016)
SET_SESSION_SCREEN_LOCK_WINDOW :: u32(29011)
GET_DISPLAY_SYSTEM_STATE :: u32(34003)
GET_DISPLAY_SHMEM :: u32(34006)
TERMINATE_WINDOW :: u32(30005)
TERMINATE_WINDOW_REQUEST_SIZE :: u32(0x24)
SCREEN_LOCK_REQUEST_SIZE :: u32(0x28)
SCREEN_LOCK_WINDOW_OFFSET :: 36

session_message_name :: proc "contextless" (id: u32) -> string {
	switch id {
	case GET_SESSION_PORT:
		return "GetSessionPort"
	case COPY_SESSION_CLIENT_DICTIONARY:
		return "CopySessionClientDictionary"
	case SET_SESSION_SCREEN_LOCK_WINDOW:
		return "SetSessionScreenLockWindow"
	case GET_DISPLAY_SYSTEM_STATE:
		return "GetDisplaySystemState"
	case GET_DISPLAY_SHMEM:
		return "GetDisplayShmem"
	case SET_WINDOW_LAYER_CONTEXT:
		return "SetWindowLayerContext"
	}
	return ""
}

// Window id carried by a full SetSessionScreenLockWindow request.
// ok is false when the message is a different id, complex, or not size 0x28.
screen_lock_window :: proc "contextless" (buf: []u8, size: u32) -> (window: u32, ok: bool) {
	if size != SCREEN_LOCK_REQUEST_SIZE || len(buf) < int(size) {return}
	bits, bits_ok := load_u32(buf, 0)
	id, id_ok := load_u32(buf, 20)
	if !bits_ok || !id_ok || id != SET_SESSION_SCREEN_LOCK_WINDOW {return}
	if bits & MACH_MSGH_BITS_COMPLEX != 0 {return}
	return load_u32(buf, SCREEN_LOCK_WINDOW_OFFSET)
}
