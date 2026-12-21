package display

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

screen_lock_window :: proc "contextless" (buf: []u8, size: u32) -> (window: u32, ok: bool) {
	if size != SCREEN_LOCK_REQUEST_SIZE || len(buf) < int(size) {return}
	bits, bits_ok := load_u32(buf, 0)
	id, id_ok := load_u32(buf, 20)
	if !bits_ok || !id_ok || id != SET_SESSION_SCREEN_LOCK_WINDOW {return}
	if bits & MACH_MSGH_BITS_COMPLEX != 0 {return}
	return load_u32(buf, SCREEN_LOCK_WINDOW_OFFSET)
}
