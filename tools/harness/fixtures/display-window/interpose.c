// Redirect the WindowServer and CARenderServer bootstrap lookups to Shoji.
// dyld only honors __interpose in a dylib, and dlsym from that dylib re-enters
// dyld until the stack overflows. The real lookup is the function pointer dyld
// already bound in the interpose tuple. Each caller gets the send right
// launchd returned; that right is not copyable with mach_port_mod_refs.

#include <mach/mach.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

typedef kern_return_t (*look_up_f)(mach_port_t, const char *, mach_port_t *);
typedef kern_return_t (*look_up2_f)(mach_port_t, const char *, mach_port_t *, pid_t, uint64_t);

typedef struct {
	void *replacement;
	void *replacee;
} shoji_tuple;

extern shoji_tuple shoji_land_interpose[2];
extern kern_return_t shoji_bootstrap_look_up_land(mach_port_t, const char *, mach_port_t *);
extern kern_return_t shoji_bootstrap_look_up2_land(mach_port_t, const char *, mach_port_t *, pid_t, uint64_t);

static int name_eq(const char *name, const char *want) {
	size_t i = 0;
	if (name == 0) {return 0;}
	for (; i < 128; i++) {
		if (name[i] != want[i]) {return 0;}
		if (name[i] == 0) {return 1;}
	}
	return 0;
}

static int wants_window_server(const char *name) {
	return name_eq(name, "com.apple.windowserver.active")
		|| name_eq(name, "com.apple.windowserver");
}

// AppKit sends window moves and orders to the render server.
static const char *shoji_name(const char *name) {
	if (wants_window_server(name)) {return "com.shoji.display";}
	if (name_eq(name, "com.apple.CARenderServer")) {return "com.shoji.display.render";}
	return 0;
}

static void note(const char *msg) {
	size_t n = 0;
	while (msg[n] != 0) {n++;}
	if (n != 0) {(void)write(2, msg, n);}
}

static int handout(const char *service, mach_port_t *sp) {
	mach_port_t bp = MACH_PORT_NULL;
	look_up_f real;
	mach_port_t out = MACH_PORT_NULL;
	if (sp == 0) {return 0;}
	if (task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &bp) != KERN_SUCCESS || bp == MACH_PORT_NULL) {
		note("shoji interpose: no bootstrap port\n");
		return 0;
	}
	real = (look_up_f)shoji_land_interpose[0].replacee;
	if (real == 0 || real == shoji_bootstrap_look_up_land) {
		note("shoji interpose: look_up tuple is not the real function\n");
		return 0;
	}
	kern_return_t kr = real(bp, service, &out);
	if (kr != KERN_SUCCESS || out == MACH_PORT_NULL) {
		char buf[96];
		int n = snprintf(buf, sizeof buf, "shoji interpose: look_up kr=%d port=%u\n", kr, out);
		if (n > 0) {(void)write(2, buf, (size_t)n);}
		return 0;
	}
	*sp = out;
	return 1;
}

kern_return_t shoji_bootstrap_look_up_land(mach_port_t bp, const char *name, mach_port_t *sp) {
	look_up_f real;
	const char *service = shoji_name(name);
	if (service != 0 && handout(service, sp)) {return KERN_SUCCESS;}
	real = (look_up_f)shoji_land_interpose[0].replacee;
	if (real == 0 || real == shoji_bootstrap_look_up_land) {return KERN_FAILURE;}
	return real(bp, name, sp);
}

kern_return_t shoji_bootstrap_look_up2_land(
	mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, uint64_t flags
) {
	look_up2_f real;
	const char *service = shoji_name(name);
	if (service != 0 && handout(service, sp)) {return KERN_SUCCESS;}
	real = (look_up2_f)shoji_land_interpose[1].replacee;
	if (real == 0 || real == shoji_bootstrap_look_up2_land) {return KERN_FAILURE;}
	return real(bp, name, sp, pid, flags);
}

__attribute__((constructor))
static void shoji_interpose_keep(void) {
	volatile void *kept = shoji_land_interpose[0].replacement;
	(void)kept;
}
