package display

import txn "../txn"
import "core:sync"

// __XSetWindowLayerContext (26B123 0x182b437f4). Simple request, msgh_size
// 0x28, rejected when msgh_bits bit 31 is set. ldp w8, w20, [msg, #0x20]
// passes w8 to window_by_id and w20 as x1 of WSWindowBindRemoteCAClientContext.
// That second word is the app's context id. SLSGetWindowLayerContext cannot
// name another process's context, so this message is the id Shoji can host.

SET_WINDOW_LAYER_CONTEXT :: u32(30264)
LAYER_CONTEXT_REQUEST_SIZE :: u32(0x28)
LAYER_CONTEXT_WINDOW_OFFSET :: 0x20
LAYER_CONTEXT_ID_OFFSET :: 0x24

window_layer_context :: proc "contextless" (buf: []u8, size: u32) -> (window, ctx: u32, ok: bool) {
	if size != LAYER_CONTEXT_REQUEST_SIZE || len(buf) < int(size) {return}
	bits, bits_ok := load_u32(buf, 0)
	id, id_ok := load_u32(buf, 20)
	if !bits_ok || !id_ok || id != SET_WINDOW_LAYER_CONTEXT {return}
	if bits & MACH_MSGH_BITS_COMPLEX != 0 {return}
	wid, wid_ok := load_u32(buf, LAYER_CONTEXT_WINDOW_OFFSET)
	cid, cid_ok := load_u32(buf, LAYER_CONTEXT_ID_OFFSET)
	if !wid_ok || !cid_ok || wid == 0 || cid == 0 {return}
	return wid, cid, true
}

// Record the context one app message binds to its window. A message that is
// not SetWindowLayerContext changes nothing.
note_window_layer_context :: proc(endpoint: ^Endpoint, buf: []u8, size: u32, pid: u32 = 0) -> bool {
	window, ctx, ok := window_layer_context(buf, size)
	if !ok || endpoint == nil {return false}
	sync.mutex_lock(&endpoint.wire_mu)
	bound := txn.wire_bind(&endpoint.wire, window, ctx, pid)
	sync.mutex_unlock(&endpoint.wire_mu)
	return bound
}
