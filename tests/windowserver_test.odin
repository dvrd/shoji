package tests

import dock "../src/dock"
import gate "../src/windowserver/gate"
import "base:intrinsics"
import "core:os"
import "core:sys/posix"
import "core:testing"
import "core:thread"
import inject "../src/inject"

@(test)
windowserver_client_identity_refuses_unconfigured_mismatched_and_failed_queries :: proc(t: ^testing.T) {
	hash: [20]u8
	hash[0], hash[1] = 0xab, 0xcd
	pin := "abcd000000000000000000000000000000000000"
	testing.expect(t, gate.gate_identity_matches(pin, hash[:], 0))
	testing.expect(t, !gate.gate_identity_matches("", hash[:], 0))
	testing.expect(t, !gate.gate_identity_matches(pin, hash[:], -1))
	testing.expect(t, !gate.gate_identity_matches(pin, hash[:19], 0))
	testing.expect(t, !gate.gate_identity_matches("xbcd000000000000000000000000000000000000", hash[:], 0))
	hash[19] = 1
	testing.expect(t, !gate.gate_identity_matches(pin, hash[:], 0))
}

@(test)
windowserver_target_requires_the_exact_system_executable :: proc(
	t: ^testing.T,
) {
	testing.expect(t, gate.valid_path(gate.PATH))
	testing.expect(t, gate.valid_path(gate.CANONICAL_PATH))
	testing.expect(t, !gate.valid_path(gate.CANONICAL_PATH + ".copy"))
	testing.expect(t, !gate.valid_path("/usr/local/bin/WindowServer"))
	testing.expect(t, !gate.valid_path(gate.PATH + ".copy"))
	testing.expect_value(t, gate.validate_target(123, gate.PATH), "")
	testing.expect_value(
		t,
		gate.validate_target(0, gate.PATH),
		"WindowServer injection requires a positive process ID",
	)
	testing.expect_value(
		t,
		gate.validate_target(123, "/tmp/WindowServer"),
		"target process is not the system WindowServer",
	)
	executable, path_error := os.get_executable_path(context.temp_allocator)
	testing.expect_value(t, path_error, nil)
	testing.expect_value(
		t,
		inject.inject_windowserver(executable, i32(posix.getpid())),
		"target process is not the system WindowServer",
	)
}

@(test)
windowserver_ordering_target_requires_exact_identity_range_and_signature :: proc(t: ^testing.T) {
	targets := gate.BUILD_TARGETS
	for target in targets {
		ordering_target_checks(t, target)
	}
}

ordering_target_checks :: proc(t: ^testing.T, target: gate.Build_Target) {
	location := gate.Ordering_Location {
		uuid = target.ordering_image_uuid,
		slide = 0x46d8000,
		text_start = 0x46d8000 + target.ordering_unslid_entry - 0x463260,
		text_size = 0x1000000,
		candidate = 0x46d8000 + target.ordering_unslid_entry,
	}
	testing.expect(t, gate.valid_ordering_location(location))
	signature := gate.ORDERING_ENTRY_SIGNATURE
	testing.expect(t, gate.matches_ordering_entry(location, signature[:]))
	changed := location
	changed.uuid[0] ~= 1
	testing.expect(t, !gate.valid_ordering_location(changed))
	changed = location
	changed.candidate += 4
	testing.expect(t, !gate.valid_ordering_location(changed))
	changed = location
	changed.text_size = u64(location.candidate - location.text_start) + 15
	testing.expect(t, !gate.valid_ordering_location(changed))
	changed = location
	changed.text_start = max(u64) - 7
	changed.text_size = max(u64)
	testing.expect(t, !gate.valid_ordering_location(changed))
	testing.expect(t, !gate.matches_ordering_entry(location, signature[:15]))
	signature[15] ~= 1
	testing.expect(t, !gate.matches_ordering_entry(location, signature[:]))
}

@(test)
windowserver_build_targets_are_distinct_and_complete :: proc(t: ^testing.T) {
	targets := gate.BUILD_TARGETS
	for target, i in targets {
		found, ok := gate.target_by_build(target.build)
		testing.expect(t, ok && found.ordering_image_uuid == target.ordering_image_uuid)
		by_uuid, uuid_ok := gate.target_by_uuid(target.ordering_image_uuid)
		testing.expect(t, uuid_ok && by_uuid.build == target.build)
		testing.expect(t, target.dispatch_op_limit >= 0x8c)
		for other in targets[i + 1:] {
			testing.expect(t, other.build != target.build)
			testing.expect(t, other.ordering_image_uuid != target.ordering_image_uuid)
		}
	}
	_, unknown := gate.target_by_build("26Z999")
	testing.expect(t, !unknown)
}

@(test)
windowserver_protocol_has_an_independent_versioned_handshake :: proc(
	t: ^testing.T,
) {
	expected := gate.Capabilities{.Load_Probe}
	p: gate.Packet
	gate.encode_handshake(&p, expected)
	caps, ok := gate.decode_handshake(p.data[:p.count])
	testing.expect(t, ok)
	testing.expect_value(t, caps, expected)

	p.data[0] = 'X'
	_, ok = gate.decode_handshake(p.data[:p.count])
	testing.expect(t, !ok)
	gate.encode_handshake(&p, expected)
	_, ok = gate.decode_handshake(p.data[:p.count - 1])
	testing.expect(t, !ok)
}

@(test)
windowserver_protocol_rejects_unknown_and_trailing_requests :: proc(
	t: ^testing.T,
) {
	p := gate.begin(.Handshake)
	data := gate.finish(&p)
	testing.expect_value(t, len(data), 3)
	testing.expect_value(t, data[0], u8(1))
	testing.expect_value(t, data[1], u8(0))
	testing.expect(t, gate.validate(.Handshake, data[3:]))
	testing.expect(t, !gate.validate(.Handshake, []u8{0}))
	testing.expect(t, !gate.validate(gate.Opcode(255), nil))
}

@(test)
windowserver_gate_handshake_includes_the_descriptor_count :: proc(t: ^testing.T) {
	buf: [128]u8
	n, ok := gate.gate_pack_handshake(buf[:], 11, 22)
	testing.expect(t, ok)
	testing.expect_value(t, n, gate.GATE_HANDSHAKE_SIZE)
	count, count_ok := gate.gate_load_u32(buf[:], gate.GATE_DESC_COUNT_OFF)
	testing.expect(t, count_ok)
	testing.expect_value(t, count, u32(1))
	port, port_ok := gate.gate_handshake_send_right(buf[:])
	testing.expect(t, port_ok)
	testing.expect_value(t, port, u32(22))
	buf[gate.GATE_DESC_COUNT_OFF] = 0
	_, missing := gate.gate_handshake_send_right(buf[:])
	testing.expect(t, !missing)
}

@(test)
windowserver_gate_audit_token_starts_after_the_trailer_prefix :: proc(t: ^testing.T) {
	buf: [128]u8
	testing.expect(t, gate.gate_store_u32(buf[:], 4, u32(gate.GATE_MSG_SIZE)))
	testing.expect(t, gate.gate_store_u32(buf[:], gate.GATE_MSG_SIZE + 4, gate.GATE_AUDIT_TRAILER_SIZE))
	off := gate.GATE_MSG_SIZE + gate.GATE_TRAILER_AUDIT_OFF
	testing.expect(t, gate.gate_store_u32(buf[:], off + 5 * 4, 4242))
	testing.expect(t, gate.gate_store_u32(buf[:], off + 7 * 4, 9))
	token, ok := gate.gate_audit_token(buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, gate.gate_audit_pid(&token), u32(4242))
	testing.expect_value(t, gate.gate_audit_pidversion(&token), u32(9))
	testing.expect(t, gate.gate_store_u32(buf[:], 4, 4))
	_, too_small := gate.gate_audit_token(buf[:])
	testing.expect(t, !too_small)
	_, short := gate.gate_audit_token(buf[:8])
	testing.expect(t, !short)
}

@(test)
windowserver_gate_refuses_missing_and_truncated_audit_trailers :: proc(t: ^testing.T) {
	buf: [128]u8
	gate.gate_store_u32(buf[:], 4, gate.GATE_MSG_SIZE)
	gate.gate_store_u32(buf[:], gate.GATE_MSG_SIZE + gate.GATE_TRAILER_AUDIT_OFF + 20, 42)
	_, missing := gate.gate_audit_token(buf[:])
	testing.expect(t, !missing)
	gate.gate_store_u32(buf[:], gate.GATE_MSG_SIZE + 4, gate.GATE_AUDIT_TRAILER_SIZE)
	_, truncated := gate.gate_audit_token(buf[:gate.GATE_MSG_SIZE + gate.GATE_AUDIT_TRAILER_SIZE - 1])
	testing.expect(t, !truncated)
	gate.gate_store_u32(buf[:], gate.GATE_MSG_SIZE, 1)
	_, wrong_type := gate.gate_audit_token(buf[:])
	testing.expect(t, !wrong_type)
	gate.gate_store_u32(buf[:], gate.GATE_MSG_SIZE, 0)
	gate.gate_store_u32(buf[:], gate.GATE_MSG_SIZE + 4, 129)
	_, oversized := gate.gate_audit_token(buf[:])
	testing.expect(t, !oversized)
}

@(test)
windowserver_gate_owner_is_the_first_hello :: proc(t: ^testing.T) {
	pid, version: u32
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Arm)), i32(4))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Hello)), i32(0))
	testing.expect_value(t, pid, u32(10))
	testing.expect_value(t, version, u32(3))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Arm)), i32(0))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 11, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Hello)), i32(3))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 4, gate.GATE_VERSION, u32(gate.Gate_Command.Release)), i32(4))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, 99, u32(gate.Gate_Command.Status)), i32(1))
	testing.expect_value(t, gate.gate_decide(&pid, &version, false, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Dump)), i32(4))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, 99), i32(1))
}

gate_test_append_dec :: proc(dst: []u8, n: int, value: u64) -> (out: int, ok: bool) {
	digits: [20]u8
	count := 0
	rest := value
	if rest == 0 {
		digits[0] = '0'
		count = 1
	} else {
		for rest > 0 && count < len(digits) {
			digits[count] = u8('0' + rest % 10)
			count += 1
			rest /= 10
		}
	}
	if n + count + 1 > len(dst) {return n, false}
	pos := n
	for i := count - 1; i >= 0; i -= 1 {
		dst[pos] = digits[i]
		pos += 1
	}
	return pos, true
}

gate_test_name :: proc(dst: []u8, pid: int, stamp: u64) -> (name: cstring, ok: bool) {
	prefix := "com.shoji.gate.test."
	n := 0
	for ch in prefix {
		if n >= len(dst) - 1 {return}
		dst[n] = u8(ch)
		n += 1
	}
	n, ok = gate_test_append_dec(dst, n, u64(pid))
	if !ok || n >= len(dst) - 1 {return}
	dst[n] = '.'
	n += 1
	n, ok = gate_test_append_dec(dst, n, stamp)
	if !ok || n >= len(dst) {return}
	dst[n] = 0
	return cstring(&dst[0]), true
}

@(test)
windowserver_gate_mach_round_trip_reports_this_process :: proc(t: ^testing.T) {
	task := gate.gate_mach_task_self()
	testing.expect(t, task != 0)
	bp, bp_ok := gate.gate_process_bootstrap_port()
	testing.expect(t, bp_ok)
	if task == 0 || !bp_ok {return}

	service: u32
	if code := gate.gate_mach_port_allocate(task, gate.MACH_PORT_RIGHT_RECEIVE, &service); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	defer gate.gate_mach_port_destroy(task, service)
	if code := gate.gate_mach_port_insert_right(task, service, service, gate.MACH_MSG_TYPE_MAKE_SEND); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	rendezvous: u32
	if code := gate.gate_mach_port_allocate(task, gate.MACH_PORT_RIGHT_RECEIVE, &rendezvous); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	defer gate.gate_mach_port_destroy(task, rendezvous)

	name_buf: [96]u8
	stamp := u64(uintptr(&name_buf[0]))
	service_name, name_ok := gate_test_name(name_buf[:], int(posix.getpid()), stamp)
	testing.expect(t, name_ok)
	if !name_ok {return}
	if code := gate.gate_bootstrap_register(bp, service_name, rendezvous); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	client: u32
	if code := gate.gate_bootstrap_look_up(bp, service_name, &client); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	defer gate.gate_mach_port_deallocate(task, client)

	Align :: struct #align(16) {bytes: [128]u8}
	handshake: Align
	n, packed := gate.gate_pack_handshake(handshake.bytes[:], client, service)
	testing.expect(t, packed)
	if !packed {return}
	if code := gate.gate_mach_msg(&handshake.bytes[0], gate.MACH_MSG_SEND, u32(n), 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	received: Align
	if code := gate.gate_mach_msg(&received.bytes[0], gate.MACH_MSG_RECEIVE | gate.MACH_RCV_TIMEOUT, 0, len(received.bytes), rendezvous, 1000, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	got, got_ok := gate.gate_handshake_send_right(received.bytes[:])
	testing.expect(t, got_ok)
	if !got_ok {return}
	defer gate.gate_mach_port_deallocate(task, got)

	reply_port: u32
	if code := gate.gate_mach_port_allocate(task, gate.MACH_PORT_RIGHT_RECEIVE, &reply_port); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	defer gate.gate_mach_port_destroy(task, reply_port)
	request: Align
	rn, request_ok := gate.gate_pack_request(request.bytes[:], got, reply_port, .Hello, 0x53484f4a, 0)
	testing.expect(t, request_ok)
	if !request_ok {return}
	if code := gate.gate_mach_msg(&request.bytes[0], gate.MACH_MSG_SEND, u32(rn), 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	incoming: Align
	if code := gate.gate_mach_msg(&incoming.bytes[0], gate.gate_receive_audit_options(), 0, len(incoming.bytes), service, 1000, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	token, token_ok := gate.gate_audit_token(incoming.bytes[:])
	testing.expect(t, token_ok)
	if !token_ok {return}
	testing.expect_value(t, gate.gate_audit_pid(&token), u32(posix.getpid()))
	testing.expect(t, gate.gate_audit_pidversion(&token) != 0)
	when ODIN_ARCH != .arm64 {return}
	identity_hash: [20]u8
	identity_status := gate.csops_audittoken(i32(posix.getpid()), 5, &identity_hash, len(identity_hash), &token)
	testing.expect_value(t, identity_status, i32(0))
	identity_hex: [40]u8
	hex_digits := "0123456789abcdef"
	for byte, i in identity_hash {
		identity_hex[i*2] = hex_digits[byte >> 4]
		identity_hex[i*2+1] = hex_digits[byte & 15]
	}
	testing.expect(t, gate.gate_client_identity(&token, string(identity_hex[:])))
	stale_token := token
	stale_token.val[7] += 1
	testing.expect(t, !gate.gate_client_identity(&stale_token, string(identity_hex[:])))

	reply_right, right_ok := gate.gate_received_reply_right(incoming.bytes[:])
	testing.expect(t, right_ok)
	if !right_ok {return}
	owner_pid := gate.gate_audit_pid(&token)
	owner_version := gate.gate_audit_pidversion(&token)
	status := gate.gate_decide(&owner_pid, &owner_version, true, owner_pid, owner_version, gate.GATE_VERSION, u32(gate.Gate_Command.Hello))
	reply: Align
	reply_n, reply_ok := gate.gate_pack_reply(reply.bytes[:], reply_right, u32(gate.Gate_Command.Hello), status, u64(owner_pid), 0x53484f4a)
	testing.expect(t, reply_ok)
	if !reply_ok {return}
	if code := gate.gate_mach_msg(&reply.bytes[0], gate.MACH_MSG_SEND, u32(reply_n), 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	final: Align
	if code := gate.gate_mach_msg(&final.bytes[0], gate.MACH_MSG_RECEIVE | gate.MACH_RCV_TIMEOUT, 0, len(final.bytes), reply_port, 1000, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	parsed, parsed_ok := gate.gate_unpack_reply(final.bytes[:])
	testing.expect(t, parsed_ok)
	if !parsed_ok {return}
	testing.expect_value(t, parsed.magic, gate.GATE_REPLY_MAGIC)
	testing.expect_value(t, parsed.status, i32(0))
	testing.expect_value(t, parsed.data0, u64(posix.getpid()))

	status_req: Align
	sn, status_ok := gate.gate_pack_request(status_req.bytes[:], got, reply_port, .Status, 0, 0)
	testing.expect(t, status_ok)
	if !status_ok {return}
	if code := gate.gate_mach_msg(&status_req.bytes[0], gate.MACH_MSG_SEND, u32(sn), 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	status_in: Align
	if code := gate.gate_mach_msg(&status_in.bytes[0], gate.gate_receive_audit_options(), 0, len(status_in.bytes), service, 1000, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	status_right, status_right_ok := gate.gate_received_reply_right(status_in.bytes[:])
	testing.expect(t, status_right_ok)
	if !status_right_ok {return}
	status_reply: Align
	srn, status_reply_ok := gate.gate_pack_reply(status_reply.bytes[:], status_right, u32(gate.Gate_Command.Status), 0, 1, 2)
	testing.expect(t, status_reply_ok)
	if !status_reply_ok {return}
	if code := gate.gate_mach_msg(&status_reply.bytes[0], gate.MACH_MSG_SEND, u32(srn), 0, 0, 0, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	status_final: Align
	if code := gate.gate_mach_msg(&status_final.bytes[0], gate.MACH_MSG_RECEIVE|gate.MACH_RCV_TIMEOUT, 0, len(status_final.bytes), reply_port, 1000, 0); code != 0 {
		testing.expect_value(t, code, i32(0))
		return
	}
	status_parsed, status_parsed_ok := gate.gate_unpack_reply(status_final.bytes[:])
	testing.expect(t, status_parsed_ok)
	if !status_parsed_ok {return}
	testing.expect_value(t, status_parsed.command, u32(gate.Gate_Command.Status))
	testing.expect_value(t, status_parsed.status, i32(0))
	testing.expect_value(t, status_parsed.data0, u64(1))
	testing.expect_value(t, status_parsed.data1, u64(2))
}

@(test)
windowserver_order_plan_is_validated_and_runs_once :: proc(t: ^testing.T) {
	plan: gate.Order_Plan
	testing.expect(t, !gate.order_arm(&plan, 99))
	testing.expect(t, !gate.order_add(&plan, 0, 1, 0))
	testing.expect(t, !gate.order_add(&plan, 42, 2, 0))
	testing.expect(t, !gate.order_add(&plan, 42, -2, 0))
	testing.expect(t, !gate.order_add(&plan, 42, 1, 42))
	testing.expect(t, gate.order_add(&plan, 42, 1, 0))
	testing.expect(t, !gate.order_add(&plan, 42, 0, 0))
	testing.expect(t, gate.order_add(&plan, 43, -1, 42))
	testing.expect(t, !gate.order_arm(&plan, 0))
	testing.expect(t, !gate.order_arm(&plan, 42))
	testing.expect(t, !gate.order_claim(&plan, 99))
	testing.expect(t, gate.order_arm(&plan, 99))
	testing.expect_value(t, plan.generation, u32(1))
	testing.expect(t, !gate.order_add(&plan, 44, 0, 0))
	testing.expect(t, !gate.order_claim(&plan, 42))
	testing.expect(t, gate.order_claim(&plan, 99))
	testing.expect(t, !gate.order_claim(&plan, 99))
	testing.expect(t, !gate.order_clear(&plan))
	gate.order_finish(&plan)
	testing.expect(t, !gate.order_claim(&plan, 99))
	testing.expect(t, gate.order_clear(&plan))
	testing.expect_value(t, plan.count, u32(0))
	for index in 0 ..< gate.ORDER_LIMIT {testing.expect(t, gate.order_add(&plan, u64(100 + index), 0, 0))}
	testing.expect(t, !gate.order_add(&plan, 200, 0, 0))
	testing.expect(t, gate.order_arm(&plan, 99))
	testing.expect(t, gate.order_clear(&plan))
	testing.expect(t, !gate.order_claim(&plan, 99))
	operation, relative := gate.order_unpack(gate.order_pack(-1, 77))
	testing.expect_value(t, operation, i32(-1))
	testing.expect_value(t, relative, u32(77))
}

@(test)
windowserver_order_clear_never_resets_a_claimed_plan :: proc(t: ^testing.T) {
	plan: gate.Order_Plan
	testing.expect(t, gate.order_add(&plan, 42, 1, 0))
	testing.expect(t, gate.order_add(&plan, 43, -1, 42))
	testing.expect(t, gate.order_arm(&plan, 99))
	testing.expect(t, gate.order_claim(&plan, 99))
	testing.expect(t, !gate.order_clear(&plan))
	testing.expect_value(t, plan.state, u32(gate.Order_State.Running))
	testing.expect_value(t, plan.count, u32(2))
	testing.expect_value(t, plan.trigger, u32(99))
	testing.expect_value(t, plan.items[1].wid, u32(43))
	gate.order_finish(&plan)
	testing.expect(t, gate.order_clear(&plan))
	testing.expect_value(t, plan.count, u32(0))
}

Order_Race :: struct {
	plan:    gate.Order_Plan,
	ready:   u32,
	done:    u32,
	torn:    int,
}

order_race_claim :: proc(race: ^Order_Race) {
	intrinsics.atomic_store(&race.ready, 1)
	for intrinsics.atomic_load(&race.done) == 0 {
		if !gate.order_claim(&race.plan, 99) {continue}
		for _ in 0 ..< 64 {
			if intrinsics.volatile_load(&race.plan.count) != 2 || intrinsics.volatile_load(&race.plan.trigger) != 99 {
				race.torn += 1
				break
			}
		}
		gate.order_finish(&race.plan)
	}
}

@(test)
windowserver_order_clear_races_a_claim_without_tearing_the_plan :: proc(t: ^testing.T) {
	race: Order_Race
	worker := thread.create_and_start_with_poly_data(&race, order_race_claim)
	if !testing.expect(t, worker != nil) {return}
	for intrinsics.atomic_load(&race.ready) == 0 {thread.yield()}
	refused := 0
	for _ in 0 ..< 20_000 {
		for !gate.order_clear(&race.plan) {intrinsics.cpu_relax()}
		if !gate.order_add(&race.plan, 42, 1, 0) || !gate.order_add(&race.plan, 43, -1, 42) || !gate.order_arm(&race.plan, 99) {
			refused += 1
		}
	}
	intrinsics.atomic_store(&race.done, 1)
	thread.destroy(worker)
	testing.expect_value(t, refused, 0)
	testing.expect_value(t, race.torn, 0)
}

@(test)
windowserver_same_owner_reconnect_frees_every_staged_slot :: proc(t: ^testing.T) {
	pid, version: u32
	hello := u32(gate.Gate_Command.Hello)
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, hello), i32(0))
	hold: gate.Hold_Slot
	watch: gate.Receipt_Slot
	plan: gate.Order_Plan
	_, armed := gate.hold_arm(&hold, 99, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, armed)
	_, armed = gate.receipt_arm(&watch, 42)
	testing.expect(t, armed)
	testing.expect(t, gate.order_add(&plan, 42, 1, 0))
	testing.expect(t, gate.order_arm(&plan, 99))
	testing.expect(t, !gate.gate_should_reclaim(pid, version, 10, 3, true))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 11, 1, gate.GATE_VERSION, hello), i32(3))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, hello), i32(0))
	_, released := gate.hold_release(&hold, 0)
	testing.expect_value(t, released, i32(0))
	gate.receipt_cancel(&watch)
	testing.expect(t, gate.order_clear(&plan))
	testing.expect(t, !gate.hold_try_claim(&hold, 99, true))
	testing.expect(t, !gate.receipt_fire(&watch, 42, 0, 1))
	testing.expect(t, !gate.order_claim(&plan, 99))
	_, armed = gate.hold_arm(&hold, 100, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, armed)
	_, armed = gate.receipt_arm(&watch, 43)
	testing.expect(t, armed)
	testing.expect(t, gate.order_add(&plan, 42, 1, 0))
	testing.expect(t, gate.order_arm(&plan, 100))
}

@(test)
windowserver_layout_plan_is_bounded_sealed_and_validated :: proc(t: ^testing.T) {
	plan: gate.Layout_Plan
	testing.expect(t, !gate.layout_add(&plan, 42, 100, 450))
	gate.layout_begin(&plan)
	testing.expect(t, !gate.layout_seal(&plan, 99, 8000))
	testing.expect(t, !gate.layout_add(&plan, 0, 100, 450))
	testing.expect(t, !gate.layout_add(&plan, 42, 1_000_001, 450))
	testing.expect(t, gate.layout_add(&plan, 42, -100, 450))
	testing.expect(t, !gate.layout_add(&plan, 42, 100, 450))
	testing.expect(t, !gate.layout_seal(&plan, 42, 8000))
	testing.expect(t, !gate.layout_seal(&plan, 99, 8001))
	for index in 1 ..< gate.LAYOUT_LIMIT {testing.expect(t, gate.layout_add(&plan, u64(42 + index), 400, 450))}
	testing.expect(t, !gate.layout_add(&plan, 88, 400, 450))
	testing.expect(t, gate.layout_seal(&plan, 1, 8000))
	testing.expect(t, !gate.layout_add(&plan, 88, 400, 450))
	testing.expect(t, !gate.layout_seal(&plan, 1, 8000))
	testing.expect_value(t, plan.count, u32(gate.LAYOUT_LIMIT))
	pid, version := u32(10), u32(3)
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 11, 3, gate.GATE_VERSION, u32(gate.Gate_Command.LayoutArm)), i32(4))
}

@(test)
windowserver_placement_validates_coordinates_and_requires_owner :: proc(t: ^testing.T) {
	packed := gate.placement_pack(-600, 400)
	x, y := gate.placement_unpack(packed)
	testing.expect_value(t, x, i32(-600))
	testing.expect_value(t, y, i32(400))
	testing.expect(t, gate.placement_coordinates_valid(42, i64(x), i64(y)))
	testing.expect(t, !gate.placement_coordinates_valid(0, 600, 400))
	testing.expect(t, !gate.placement_coordinates_valid(u64(max(u32)) + 1, 600, 400))
	testing.expect(t, !gate.placement_coordinates_valid(42, 1_000_001, 400))
	pid, version := u32(10), u32(3)
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 11, 3, gate.GATE_VERSION, u32(gate.Gate_Command.ArmPlace)), i32(4))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.ArmPlace)), i32(0))
}

@(test)
windowserver_claimed_release_stays_busy_until_forward_finishes :: proc(t: ^testing.T) {
	slot: gate.Hold_Slot
	generation, armed := gate.hold_arm(&slot, 42, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, armed)
	testing.expect(t, gate.hold_try_claim(&slot, 42, true))
	gate.hold_release(&slot, generation)
	testing.expect(t, gate.hold_released(&slot, true))
	_, rearmed := gate.hold_arm(&slot, 77, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, !rearmed)
	gate.hold_finish(&slot)
	_, rearmed_after_forward := gate.hold_arm(&slot, 77, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, rearmed_after_forward)
}

@(test)
windowserver_receipt_is_once_only_and_generation_bound :: proc(t: ^testing.T) {
	slot: gate.Receipt_Slot
	take_status :: proc(slot: ^gate.Receipt_Slot, generation: u32) -> i32 {
		status, _, _ := gate.receipt_take(slot, generation)
		return status
	}
	testing.expect_value(t, take_status(&slot, 0), i32(8))
	gen, ok := gate.receipt_arm(&slot, 42)
	testing.expect(t, ok)
	testing.expect_value(t, gen, u32(1))
	testing.expect_value(t, take_status(&slot, 1), i32(6))
	gen2, ok2 := gate.receipt_arm(&slot, 77)
	testing.expect(t, !ok2)
	testing.expect_value(t, gen2, u32(1))
	testing.expect_value(t, slot.target, u64(42))
	testing.expect(t, !gate.receipt_fire(&slot, 43, 0, 100))
	testing.expect_value(t, take_status(&slot, 1), i32(6))
	testing.expect(t, gate.receipt_fire(&slot, 42, -17, 12345))
	testing.expect(t, !gate.receipt_fire(&slot, 42, 0, 12346))
	testing.expect_value(t, take_status(&slot, 99), i32(7))
	status, result, ticks := gate.receipt_take(&slot, 1)
	testing.expect_value(t, status, i32(0))
	testing.expect_value(t, result, i32(-17))
	testing.expect_value(t, ticks, u64(12345))
	testing.expect_value(t, take_status(&slot, 1), i32(8))
	_, ok3 := gate.receipt_arm(&slot, 55)
	testing.expect(t, ok3)
	gate.receipt_cancel(&slot)
	testing.expect_value(t, take_status(&slot, 2), i32(8))
	gen4, ok4 := gate.receipt_arm(&slot, 55)
	testing.expect(t, ok4)
	testing.expect_value(t, gen4, u32(3))
}

@(test)
windowserver_gate_accepts_watch_commands :: proc(t: ^testing.T) {
	pid, version: u32
	testing.expect_value(
		t,
		gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Watch)),
		i32(4),
	)
	testing.expect_value(
		t,
		gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.WatchStatus)),
		i32(4),
	)
}
@(test)
windowserver_hold_slot_transitions_are_bounded_and_generation_checked :: proc(t: ^testing.T) {
	slot: gate.Hold_Slot
	gen, ok := gate.hold_arm(&slot, 42, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, ok)
	testing.expect_value(t, gen, u32(1))
	_, _, busy := gate.hold_busy(&slot)
	testing.expect(t, busy)
	gen2, ok2 := gate.hold_arm(&slot, 77, gate.HOLD_SCOPE_TABLE)
	testing.expect(t, !ok2)
	testing.expect_value(t, gen2, u32(1))
	testing.expect_value(t, slot.target, u64(42))
	testing.expect(t, !gate.hold_try_claim(&slot, 42, false))
	testing.expect(t, !gate.hold_try_claim(&slot, 43, true))
	testing.expect(t, gate.hold_try_claim(&slot, 42, true))
	testing.expect(t, !gate.hold_try_claim(&slot, 42, true))
	gate.hold_finish(&slot)
	_, _, busy2 := gate.hold_busy(&slot)
	testing.expect(t, !busy2)
	gen3, ok3 := gate.hold_arm(&slot, 42, gate.HOLD_SCOPE_INLINE)
	testing.expect(t, ok3)
	testing.expect_value(t, gen3, u32(2))
	target7, status7 := gate.hold_release(&slot, 99)
	testing.expect_value(t, status7, i32(7))
	testing.expect_value(t, target7, u64(42))
	_, _, busy3 := gate.hold_busy(&slot)
	testing.expect(t, busy3)
	target0, status0 := gate.hold_release(&slot, 2)
	testing.expect_value(t, status0, i32(0))
	testing.expect_value(t, target0, u64(42))
	target_again, status_again := gate.hold_release(&slot, 2)
	testing.expect_value(t, status_again, i32(0))
	testing.expect_value(t, target_again, u64(0))
	gen4, ok4 := gate.hold_arm(&slot, 55, gate.HOLD_SCOPE_INLINE | gate.HOLD_SCOPE_TABLE)
	testing.expect(t, ok4)
	testing.expect_value(t, gen4, u32(3))
	gate.hold_release(&slot, 0)
	testing.expect(t, !gate.hold_try_claim(&slot, 55, true))
	testing.expect(t, !gate.hold_try_claim(&slot, 55, false))
	_, ok5 := gate.hold_arm(&slot, 66, gate.HOLD_SCOPE_TABLE)
	testing.expect(t, ok5)
	testing.expect(t, !gate.hold_try_claim(&slot, 66, true))
	testing.expect(t, gate.hold_try_claim(&slot, 66, false))
	testing.expect(t, !gate.hold_released(&slot, false))
	gate.hold_release(&slot, 4)
	testing.expect(t, gate.hold_released(&slot, false))
	testing.expect(t, gate.hold_released(&slot, true))
}

@(test)
gate_space_apply_is_owner_only_and_bounds_the_command_set :: proc(t: ^testing.T) {
	pid, version: u32
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.Hello)), i32(0))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.SpaceApply)), i32(0))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 11, 3, gate.GATE_VERSION, u32(gate.Gate_Command.SpaceApply)), i32(4))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.PresentApply)), i32(0))
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.OrderStatus) + 1), i32(1))
}

@(test)
gate_reclaim_only_from_a_confirmed_dead_owner :: proc(t: ^testing.T) {
	testing.expect(t, !gate.gate_should_reclaim(0, 0, 20, 1, false))
	testing.expect(t, !gate.gate_should_reclaim(10, 3, 20, 1, true))
	testing.expect(t, !gate.gate_should_reclaim(10, 3, 10, 3, false))
	testing.expect(t, gate.gate_should_reclaim(10, 3, 20, 1, false))
	testing.expect(t, gate.gate_should_reclaim(10, 3, 10, 4, false))
	pid, version := u32(0), u32(0)
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 20, 1, gate.GATE_VERSION, u32(gate.Gate_Command.Hello)), i32(0))
	testing.expect_value(t, pid, 20)
}

@(test)
dock_space_transaction_opcode_is_fixed_size :: proc(t: ^testing.T) {
	data: [20]u8
	testing.expect(t, dock.validate(.Window_To_Space_Transaction, data[:]))
	testing.expect(t, !dock.validate(.Window_To_Space_Transaction, data[:12]))
}

@(test)
dock_conceal_opcode_is_window_and_flag :: proc(t: ^testing.T) {
	data: [5]u8
	testing.expect(t, dock.validate(.Window_Conceal, data[:]))
	testing.expect(t, !dock.validate(.Window_Conceal, data[:4]))
	testing.expect(t, !dock.validate(dock.Opcode(u8(dock.Opcode.Window_Conceal) + 1), data[:]))
}

@(test)
gate_allowlist_accepts_newline_and_comma_lists :: proc(t: ^testing.T) {
	a :: "0123456789abcdef0123456789abcdef01234567"
	b :: "89abcdef89abcdef89abcdef89abcdef89abcdef"
	pattern := [4]u8{0x89, 0xab, 0xcd, 0xef}
	hash: [20]u8
	for i in 0 ..< 20 {hash[i] = pattern[i % 4]}
	testing.expect(t, gate.gate_identity_matches_any(b, hash[:], 0))
	for list in ([]string{a + "\n" + b + "\n", a + "," + b, "\n\n" + b, a + "\r\n" + b + "\r\n"}) {
		testing.expect(t, gate.gate_identity_matches_any(list, hash[:], 0))
	}
	for list in ([]string{a, "", "\n", b[:39], b + "x", "89ABCDEF89ABCDEF89ABCDEF89ABCDEF89ABCDEF"}) {
		testing.expect(t, !gate.gate_identity_matches_any(list, hash[:], 0))
	}
	testing.expect(t, !gate.gate_identity_matches_any(b, hash[:], 1))
}

@(test)
gate_allowlist_file_trusted_only_when_root_owned_and_unwritable :: proc(t: ^testing.T) {
	file, dir := u32(0o100644), u32(0o040755)
	testing.expect(t, gate.gate_allowlist_trusted(0, file, 41, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(501, file, 41, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, 0o100664, 41, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, 0o100646, 41, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, 0o120644, 41, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, file, 0, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, file, gate.GATE_CLIENTS_LIMIT + 1, 0, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, file, 41, 501, dir))
	testing.expect(t, !gate.gate_allowlist_trusted(0, file, 41, 0, 0o040777))
	testing.expect(t, !gate.gate_allowlist_trusted(0, file, 41, 0, 0o120755))
}

@(test)
dispatch_redirect_encoder_reproduces_skylight_instructions :: proc(t: ^testing.T) {
	cases := [2]struct {
		pc, table: u64,
		words: [2]u32,
	}{
		{0x182a57f04, 0x1e22470a8, {0x902fbf98, 0x9102a318}},
		{0x187451678, 0x1e873d430, {0x90309778, 0x9110c318}},
	}
	for c in cases {
		words, ok := gate.encode_adrp_add(c.pc, c.table, 24)
		testing.expect(t, ok)
		testing.expect_value(t, words, c.words)
	}
	backward, back_ok := gate.encode_adrp_add(0x199ee7f04, 0x11d9b4000, 24)
	testing.expect(t, back_ok)
	testing.expect_value(t, backward[1], u32(0x91000318))
	_, far_ok := gate.encode_adrp_add(0x199ee7f04, 0x299ee8000, 24)
	testing.expect(t, !far_ok)
	_, register_ok := gate.encode_adrp_add(0x1000, 0x2000, 31)
	testing.expect(t, !register_ok)
}

@(test)
gate_layout_submit_round_trips_items_and_rejects_bad_sizes :: proc(t: ^testing.T) {
	buffer: [gate.GATE_RECEIVE_BUFFER_SIZE]u8
	items := []gate.Layout_Item{{10, -1200, 25}, {11, 0, 0}, {12, 3000, 900}}
	n, ok := gate.gate_pack_request(buffer[:], 1, 2, .LayoutSubmit, 99, 8000, items)
	testing.expect(t, ok)
	testing.expect_value(t, n, gate.GATE_ITEMS_OFF + 3 * gate.GATE_ITEM_SIZE)
	request, request_ok := gate.gate_unpack_request(buffer[:])
	testing.expect(t, request_ok)
	testing.expect_value(t, request.command, u32(gate.Gate_Command.LayoutSubmit))
	testing.expect_value(t, request.arg0, u64(99))
	decoded, count, decoded_ok := gate.gate_unpack_items(buffer[:])
	testing.expect(t, decoded_ok)
	testing.expect_value(t, count, 3)
	for item, index in items {testing.expect_value(t, decoded[index], item)}
	gate.gate_store_u32(buffer[:], gate.GATE_ITEMS_HEADER_OFF, 4)
	_, _, mismatch_ok := gate.gate_unpack_items(buffer[:])
	testing.expect(t, !mismatch_ok)
	plain, plain_ok := gate.gate_pack_request(buffer[:], 1, 2, .Status, 0, 0)
	testing.expect(t, plain_ok)
	testing.expect_value(t, plain, gate.GATE_MSG_SIZE)
	_, _, empty_ok := gate.gate_unpack_items(buffer[:])
	testing.expect(t, !empty_ok)
	too_many: [gate.LAYOUT_LIMIT + 1]gate.Layout_Item
	_, over_ok := gate.gate_pack_request(buffer[:], 1, 2, .LayoutSubmit, 99, 8000, too_many[:])
	testing.expect(t, !over_ok)
}

@(test)
gate_capabilities_trailer_round_trips_and_a_short_reply_stays_bare :: proc(t: ^testing.T) {
	buffer: [gate.GATE_RECEIVE_BUFFER_SIZE]u8
	ops := gate.GATED_OPS
	n, ok := gate.gate_pack_capabilities(buffer[:], 7, u32(gate.Gate_Command.Capabilities), 0, gate.GATE_FEATURE_LAYOUT_SUBMIT, u64(gate.LAYOUT_LIMIT), test_ordering_uuid(), ops[:])
	testing.expect(t, ok)
	testing.expect(t, n > gate.GATE_MSG_SIZE)
	reply, reply_ok := gate.gate_unpack_reply(buffer[:])
	testing.expect(t, reply_ok)
	testing.expect(t, reply.identity && !reply.rejected)
	testing.expect_value(t, reply.uuid, test_ordering_uuid())
	testing.expect_value(t, reply.op_count, u32(len(gate.GATED_OPS)))
	testing.expect(t, gate.gated_ops_match(reply.ops[:reply.op_count]))
	testing.expect_value(t, reply.data0, gate.GATE_FEATURE_LAYOUT_SUBMIT)
	testing.expect_value(t, reply.data1, u64(gate.LAYOUT_LIMIT))

	short, short_ok := gate.gate_pack_reply(buffer[:], 7, u32(gate.Gate_Command.Capabilities), 0, 1, 8)
	testing.expect(t, short_ok)
	bare, bare_ok := gate.gate_unpack_reply(buffer[:short])
	testing.expect(t, bare_ok)
	testing.expect(t, !bare.identity && !bare.rejected)
	testing.expect_value(t, bare.data0, u64(1))
	testing.expect_value(t, bare.data1, u64(8))

	gate.gate_store_u32(buffer[:], 4, u32(gate.GATE_MSG_SIZE + 4))
	bad, bad_ok := gate.gate_unpack_reply(buffer[:])
	testing.expect(t, bad_ok)
	testing.expect(t, bad.rejected && !bad.identity)
}

@(test)
gate_accepts_capabilities_and_submit_from_the_owner :: proc(t: ^testing.T) {
	pid, version: u32 = 10, 3
	for command in ([2]gate.Gate_Command{.Capabilities, .LayoutSubmit}) {
		testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(command)), i32(0))
		testing.expect_value(t, gate.gate_decide(&pid, &version, true, 11, 3, gate.GATE_VERSION, u32(command)), i32(4))
	}
	testing.expect_value(t, gate.gate_decide(&pid, &version, true, 10, 3, gate.GATE_VERSION, u32(gate.Gate_Command.OrderStatus) + 1), i32(1))
}

@(test)
gate_present_mask_selects_only_issued_ops :: proc(t: ^testing.T) {
	for op in gate.PRESENT_OPS {
		found := false
		for gated in gate.GATED_OPS {if gated == op {found = true}}
		testing.expect(t, found)
	}
	mask := gate.present_stage_mask(true, true, false, false)
	testing.expect(t, gate.present_claims(0x0e, mask))
	testing.expect(t, gate.present_claims(0x45, mask))
	testing.expect(t, !gate.present_claims(0x0f, mask))
	testing.expect(t, !gate.present_claims(0x2f, mask))
	testing.expect(t, !gate.present_claims(0x05, mask))
	testing.expect(t, !gate.present_claims(0x41, mask))
	clipped := gate.present_stage_mask(false, false, false, true)
	testing.expect(t, gate.present_claims(0x05, clipped))
	testing.expect(t, gate.present_claims(0x2f, clipped))
	testing.expect(t, !gate.present_claims(0x0b, clipped))
	testing.expect(t, !gate.present_claims(0x0e, 0))
	testing.expect(t, !gate.present_claims(0x0e, gate.PRESENT_MASK + 1))
}

test_ordering_uuid :: proc() -> [16]u8 {
	targets := gate.BUILD_TARGETS
	return targets[0].ordering_image_uuid
}
