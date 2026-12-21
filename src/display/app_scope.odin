package display

foreign import libc "system:c"

@(default_calling_convention = "c")
foreign libc {
	csops :: proc(pid: i32, ops: u32, useraddr: rawptr, usersize: uintptr) -> i32 ---
}

CS_OPS_STATUS :: u32(0)
CS_RUNTIME :: u32(0x00010000)
CS_PLATFORM_BINARY :: u32(0x04000000)

App_Class :: enum u8 {
	Open,
	Hardened,
	Platform,
}

app_class_from_flags :: proc "contextless" (flags: u32) -> App_Class {
	if flags & CS_PLATFORM_BINARY != 0 {return .Platform}
	if flags & CS_RUNTIME != 0 {return .Hardened}
	return .Open
}

app_class_supported :: proc "contextless" (class: App_Class) -> bool {
	return class != .Platform
}

app_flags :: proc "contextless" (pid: u32) -> (flags: u32, ok: bool) {
	f: u32
	if csops(i32(pid), CS_OPS_STATUS, &f, size_of(f)) != 0 {return 0, false}
	return f, true
}

app_relay_supported :: proc "contextless" (pid: u32) -> bool {
	if pid == 0 {return false}
	flags, ok := app_flags(pid)
	if !ok {return false}
	return app_class_supported(app_class_from_flags(flags))
}

SCOPE_SLOTS :: 64
Scope_Cache :: struct {
	pids:      [SCOPE_SLOTS]u32,
	supported: [SCOPE_SLOTS]bool,
	known:     [SCOPE_SLOTS]bool,
}

scope_supported :: proc "contextless" (cache: ^Scope_Cache, pid: u32) -> bool {
	if pid == 0 {return false}
	slot := pid % SCOPE_SLOTS
	if cache.known[slot] && cache.pids[slot] == pid {return cache.supported[slot]}
	ok := app_relay_supported(pid)
	cache.pids[slot] = pid
	cache.supported[slot] = ok
	cache.known[slot] = true
	return ok
}
