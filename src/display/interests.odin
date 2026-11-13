package display

// WindowServer takes the pid of a connection from the task that asked for
// it. Every relayed connection is asked for by Shoji, so WindowServer files
// all the apps as one process.
//
// __XSetProcessNotifyInterests (26A434 0x187540a80) keeps one sorted list of
// notification types per process and checks each request against it: mode 2
// must add one type to the list, mode 3 must remove one, mode 1 must match
// it. Two apps at once fail that check with 1010, and SkyLight aborts the
// app on 1010 (ProcessNotifier::add_callback).
//
// Every request carries the app's whole list, so Shoji keeps a list per app
// and sends WindowServer mode 0, which stores the list it is given, with the
// types of all apps together.

SET_PROCESS_NOTIFY_INTERESTS :: u32(30378)
INTERESTS_MODE_OFFSET :: 0x20
INTERESTS_COUNT_OFFSET :: 0x24
INTERESTS_TYPES_OFFSET :: 0x28
INTERESTS_MODE_SET :: u32(0)
INTERESTS_WIRE_LIMIT :: 0x400 // the handler rejects a longer list
INTERESTS_APP_LIMIT :: 256 // types one app may ask for
INTERESTS_APPS :: 32

Interest_App :: struct {
	pid:   u32,
	count: int,
	types: [INTERESTS_APP_LIMIT]u32,
}

Interests :: struct {
	apps:  [INTERESTS_APPS]Interest_App,
	count: int,
}

interests_find :: proc "contextless" (table: ^Interests, pid: u32) -> int {
	for index in 0 ..< table.count {
		if table.apps[index].pid == pid {return index}
	}
	return -1
}

// Replace one app's list. False when the table or the app's list is full.
interests_set :: proc "contextless" (table: ^Interests, pid: u32, types: []u32) -> bool {
	if pid == 0 || len(types) > INTERESTS_APP_LIMIT {return false}
	index := interests_find(table, pid)
	if index < 0 {
		if table.count >= len(table.apps) {return false}
		index = table.count
		table.count += 1
		table.apps[index].pid = pid
	}
	app := &table.apps[index]
	app.count = len(types)
	copy(app.types[:], types)
	return true
}

interests_drop :: proc "contextless" (table: ^Interests, pid: u32) {
	index := interests_find(table, pid)
	if index < 0 {return}
	table.count -= 1
	table.apps[index] = table.apps[table.count]
	table.apps[table.count] = {}
}

// Every app's types, ascending, each once. False when out is too short.
interests_union :: proc "contextless" (table: ^Interests, out: []u32) -> (count: int, ok: bool) {
	for &app in table.apps[:table.count] {
		for kind in app.types[:app.count] {
			at := 0
			for at < count && out[at] < kind {
				at += 1
			}
			if at < count && out[at] == kind {continue}
			if count >= len(out) {return 0, false}
			for move := count; move > at; move -= 1 {
				out[move] = out[move - 1]
			}
			out[at] = kind
			count += 1
		}
	}
	return count, true
}

// The app's list in a SetProcessNotifyInterests request. ok is false for any
// other message and for one the handler would reject for its size.
process_interests :: proc "contextless" (buf: []u8, size: u32) -> (count: int, ok: bool) {
	if int(size) > len(buf) || size < u32(INTERESTS_TYPES_OFFSET) {return}
	bits, bits_ok := load_u32(buf, 0)
	id, id_ok := load_u32(buf, 20)
	if !bits_ok || !id_ok || id != SET_PROCESS_NOTIFY_INTERESTS {return}
	if bits & MACH_MSGH_BITS_COMPLEX != 0 {return}
	n, n_ok := load_u32(buf, INTERESTS_COUNT_OFFSET)
	if !n_ok || n > INTERESTS_WIRE_LIMIT || size != u32(INTERESTS_TYPES_OFFSET) + n * 4 {return}
	return int(n), true
}

// Record the app's list and rewrite the request to set the list of all apps.
// The message is left as it came when it is another message, when a table is
// full, or when the buffer cannot hold the longer list.
merge_process_interests :: proc "contextless" (table: ^Interests, buf: []u8, size, pid: u32) -> (out_size: u32, merged: bool) {
	out_size = size
	count, ok := process_interests(buf, size)
	if !ok {return}
	types: [INTERESTS_APP_LIMIT]u32
	if count > len(types) {return}
	for index in 0 ..< count {
		types[index], _ = load_u32(buf, INTERESTS_TYPES_OFFSET + index * 4)
	}
	if !interests_set(table, pid, types[:count]) {return}
	all: [INTERESTS_WIRE_LIMIT]u32
	total, fits := interests_union(table, all[:])
	out_size = u32(INTERESTS_TYPES_OFFSET + total * 4)
	if !fits || int(out_size) > len(buf) {return size, false}
	store_u32(buf, 4, out_size)
	store_u32(buf, INTERESTS_MODE_OFFSET, INTERESTS_MODE_SET)
	store_u32(buf, INTERESTS_COUNT_OFFSET, u32(total))
	for kind, index in all[:total] {
		store_u32(buf, INTERESTS_TYPES_OFFSET + index * 4, kind)
	}
	return out_size, true
}
