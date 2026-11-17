package display

// I7: which apps Shoji may host and suppress. The relay proxies every app that
// looks up the WindowServer, but it must only rewrite the traffic of apps it
// can safely drive. A platform binary is killed by the out-of-line port-array
// rule when its commit passes through the relay (open question I-c); a hardened
// third-party app is untested against that rule. So suppression is gated to
// apps that are neither, and every other app is left on the native path
// unchanged. Fail-open: an app the kernel will not classify is treated as
// unsupported and left untouched.

foreign import libc "system:c"

@(default_calling_convention = "c")
foreign libc {
	// csops(pid, ops, useraddr, usersize): ops 0 (CS_OPS_STATUS) fills a u32
	// of the process's code-signing status flags. Returns 0 on success.
	csops :: proc(pid: i32, ops: u32, useraddr: rawptr, usersize: uintptr) -> i32 ---
}

CS_OPS_STATUS :: u32(0)
CS_RUNTIME :: u32(0x00010000) // hardened runtime
CS_PLATFORM_BINARY :: u32(0x04000000) // an Apple platform binary

App_Class :: enum u8 {
	Open, // neither platform nor hardened: safe to host and suppress
	Hardened, // hardened runtime, third party: survives the relay (I-c, live)
	Platform, // Apple platform binary: killed by the port-array rule (I-c)
}

// Classify an app from its code-signing status flags. Pure, so it is unit
// tested without a live process.
app_class_from_flags :: proc "contextless" (flags: u32) -> App_Class {
	if flags & CS_PLATFORM_BINARY != 0 {return .Platform}
	if flags & CS_RUNTIME != 0 {return .Hardened}
	return .Open
}

// Open and Hardened apps are hosted and suppressed. Only an Apple platform
// binary stays on the native path: it is killed by the out-of-line port-array
// rule on commit through the relay. A hardened third-party app was shown live
// (26B123) to survive that path and host normally, so it is supported (I-c).
app_class_supported :: proc "contextless" (class: App_Class) -> bool {
	return class != .Platform
}

app_flags :: proc "contextless" (pid: u32) -> (flags: u32, ok: bool) {
	f: u32
	if csops(i32(pid), CS_OPS_STATUS, &f, size_of(f)) != 0 {return 0, false}
	return f, true
}

// Whether the relay may rewrite this app's windows. Unknown pid (pid 0, or a
// process the kernel will not classify) fails open to unsupported.
app_relay_supported :: proc "contextless" (pid: u32) -> bool {
	if pid == 0 {return false}
	flags, ok := app_flags(pid)
	if !ok {return false}
	return app_class_supported(app_class_from_flags(flags))
}

// A direct-mapped cache, so the csops call is made once per app rather than per
// transaction. A slot collision just recomputes; correctness does not depend on
// the cache. pid 0 is never cached.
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
