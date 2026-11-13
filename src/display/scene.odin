package display

import txn "../txn"

// The control connections. Mutated only on the server thread. What the
// windows are and where comes from the app's own messages (Wire), not from a
// control message.

CAP :: txn.CAP

Connection :: struct {
	id:   u32,
	pid:  u32,
	live: bool,
}

Scene :: struct {
	connections:     [CAP]Connection,
	next_connection: u32,
}

find_connection :: proc "contextless" (scene: ^Scene, id: u32) -> int {
	if id == 0 {return -1}
	for connection, index in scene.connections {
		if connection.live && connection.id == id {return index}
	}
	return -1
}

owns :: proc "contextless" (scene: ^Scene, id, pid: u32) -> bool {
	index := find_connection(scene, id)
	return index >= 0 && scene.connections[index].pid == pid && pid != 0
}

open_connection :: proc "contextless" (scene: ^Scene, pid: u32) -> (id: u32, status: i32) {
	if pid == 0 {return 0, STATUS_DENIED}
	slot := -1
	for connection, index in scene.connections {
		if !connection.live {slot = index; break}
	}
	if slot < 0 {return 0, STATUS_BAD_CONNECTION}
	scene.next_connection += 1
	if scene.next_connection == 0 {scene.next_connection = 1}
	scene.connections[slot] = {id = scene.next_connection, pid = pid, live = true}
	return scene.next_connection, STATUS_OK
}

connection_count :: proc "contextless" (scene: ^Scene) -> int {
	count := 0
	for connection in scene.connections {
		if connection.live {count += 1}
	}
	return count
}

owns_any :: proc "contextless" (scene: ^Scene, pid: u32) -> bool {
	if pid == 0 {return false}
	for connection in scene.connections {
		if connection.live && connection.pid == pid {return true}
	}
	return false
}
