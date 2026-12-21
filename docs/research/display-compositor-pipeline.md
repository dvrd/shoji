# WindowServer compositor pipeline

Host 26B123 (static symbols, live hosting test) and the VM guest 26A434 (live
`sample` of WindowServer while a window animated). A later live guest on this
host is build 26B123, ProductVersion 27.2, `kern.bootargs` empty. That session
is the section "Live guest 26B123" at the end. Experiments ran from the
session scratchpad and are not kept in this repository.

## Who does what

WindowServer is one process with three layers:

| layer | code | job |
| --- | --- | --- |
| SkyLight server | `WS::Updater`, `WS::Displays::SLCADisplay`, `CompositorMetal` | decides what is on screen, drives each frame |
| Core Animation renderer | QuartzCore `CA::OGL::Renderer`, `CA::OGL::MetalContext` | renders each app's layer tree with Metal |
| Core Animation display server | QuartzCore `CAWindowServer`, `CAWindowServerDisplay`, `CA::WindowServer::IOMFBServer` | owns the displays and swaps finished frames |

Apps commit layer trees to the Core Animation render server
(`com.apple.CARenderServer`, see `display-transaction-wire.md`). SkyLight hosts
that server: its image imports `_CARenderServerStart`, `_CARenderServerRegister`,
`_CARenderServerSetRootQueue`, and `_CARenderServerGetPort`.

## One frame (guest 26A434, live)

`ws_main_thread` → `server_loop` → `run_timer_pass` →
`update_display_callback(void*, double)` → `CGXUpdateDisplay` →
`WS::Updater::UpdateDisplays`, which then:

1. **Collect windows.** `WS::Updater::prepare_coreanimation` →
   `defenestrator3::ca_prepare_begin_window_update(CGXWindow*, …)` →
   `CARenderUpdateAddContext2` → `CA::Render::Update::add_context(Context*, Layer*, Transform const*)`.
   Each window's Core Animation context joins the frame's `CA::Render::Update`.
2. **Composite.** `WS::Displays::SLCADisplay::render_update(Update&, Compositor*, unsigned, WSCompositeSourceLayer*)` →
   `CompositorMetal::CompositeLayersToDestination(WSCompositeSourceLayer*, WSCompositeDestination*, …)` →
   `CompositorMetal::composite` → `MetalCompositeLayers` → `MetalCompositeLayer` →
   `CARenderOGLRenderDisplayWithOptions` → `CA::OGL::render` →
   `CA::OGL::Renderer::render(CA::Render::Update const*, …)` → `render_layers` →
   `CA::OGL::MetalContext::draw*`. Then `MetalContext::EndUpdate` → `MetalContext::Flush` →
   `-[_MTLCommandQueue submitCommandBuffer:]`.
3. **Present.** `SLCADisplay::present_update` → `SLCADisplay::finish_external_update` →
   `-[CAWindowServerDisplay finishExternalUpdate:withFlags:debugInfo:]` →
   `CA::WindowServer::IOMFBServer::finish_skylight_update` →
   `IOMFBDisplay::finish_update` → `CA::IOMobileFramebuffer::swap_end` →
   `kern_SwapEnd` (`IOConnectCallStructMethod`).

SkyLight uses Core Animation's display server in "external update" mode. It does
not use `CA::WindowServer::Display::render_display`; that path is Core
Animation compositing on its own.

`CARenderUpdateAddContext2(update, context)` passes a null transform to
`Update::add_context` (26B123 `0x18dee519c`).

## Window placement is layer hosting

SkyLight imports `CAContext`, `CALayerHost`, `CAWindowLayer`, `CAWindowServer`,
`CAWindowServerDisplay`, and `CAWindowServerVirtualDisplay`. Its strings include
`WSWindowGetCAClientContextID` and `WSWindowHostsContextID`. A window is
connected to its app's Core Animation context by context id. The app sends that
id in `30264 SetWindowLayerContext` (live: window `0x1e4c`, context
`0x2d3011d1`).

`SLSGetWindowLayerContext` (`0x1829a9e44`) reads only the caller's own mapped
window (`+0x48` of the local window object). It cannot name another process's
context.

### Live: an unprivileged process can host another app's window

On the host (26B123, SIP as configured for Shoji, no injection, ad-hoc signed):

- A guest app showed a borderless green window and printed
  `+[CAContext allContexts]` ids (two ids).
- A second process put a `CALayerHost` with `contextId` set to the second id
  into its own window at offset (20, 20), over a blue background.
- `screencapture -l` of the second window showed the guest's green content,
  live, at that offset. The first id showed nothing.

So the compositing primitive (show any context, anywhere, under any transform
or filter, in a layer tree you own) needs no privilege. What needs privilege is
learning a foreign window's context id.

The shipped `display` entry learns that id without asking SkyLight for it.
It proxies the session port and the window connection, reads wire `30264`
(window at byte `0x20`, context at byte `0x24`), and assigns that context to
`CALayerHost` inside an `NSWindow` the running WindowServer is already drawing.
The host calls are `CALayerHost.contextId` and `orderFrontRegardless`. They do
not include `beginExternalUpdate:` or `finishExternalUpdate:`.

On this Mac the host window has to stay fixed-size. A resizable standard window
was tiled over the whole display, and the guest's own window then sat inside
the capture. With the host held at its own frame, away from the guest, two
clean runs showed the guest's green field and black square inside the host.
Each run's app context id matched the hosted id, and WindowServer's pid was
the same before and after.

## The display path in the VM

Guest 26A434: SIP disabled, `vm.cs_library_validation` 0. The GPU is
`AppleParavirtGPU`. There is no `IOMobileFramebuffer` class in `ioreg`, yet
WindowServer's threads are `CA::WindowServer::IOMFBServer::thread_body`,
`frame_info_thread_body`, and `cursor_thread_body`, and frames end in
`CA::IOMobileFramebuffer::swap_end`. The paravirtual display is driven through
the same IOMFB path as hardware.

A separate root process in the guest, with WindowServer still running:

- `+[CAWindowServer serverIfRunning]` → nil.
- `+[CAWindowServer server]` → a server object (log line `Didn't find ADM service`).
- `-displays` → one display: id 1, name `External`, bounds 4480x2520.
- The real WindowServer kept running (same pid, elapsed time continuous).

Bringing up the display server object does not need WindowServer to stop.
The attempt to present one frame from that object, with WindowServer still
running, is in the section "One screen on guest 26A434" below.

## When a context reaches a display (26B123, static)

`CA::WindowServer::Server::context_created` (`0x18e043970`) attaches a new
context to a display only if:

- context flags (`+0xc`) `& 0x4200 == 0x4000`: displayable, not yet attached
  (`0x200` is set on attach), and
- the context options match the display: `displayId` as a CFNumber equal to the
  display id, or `displayName` equal to its name.

`CA::Render::Context::Context(CFDictionary const*, u32 client_flags, u32, int)`
(`0x18de8bdc8`) sets `0x4000` only when option `displayable` is true **and**
`client_flags` bit 0 is set. Option keys are literal CFStrings: `displayable`,
`displayId`, `displayName`, `secure`, `allowsOcclusionDetectionOverride`,
`definesDisplayBounds`, `backdropNamespace`, `coordinateOrigin`,
`ignoresHitTest`.

Callers of the constructor:

| caller | `client_flags` |
| --- | --- |
| `CACFContextCreate`, `CARenderContextNew` (in-process contexts) | 0 |
| `CA::WindowServer::Server::create_blank_context` | 0 |
| `CASRegisterClient` (render-server MIG, remote clients) | `(entitlement bits >> 1) & 3` |

`CASRegisterClient` gets the entitlement bits from
`CA::Render::Server::audit_token_cache_lookup`, which reads 17 boolean
entitlements from the client's audit token. Bit `i` is table entry `i`
(`entitlements_for_audit_token::str`, `0x1e080ddf8`):

| bit | entitlement |
| --- | --- |
| 0 | `com.apple.QuartzCore.global-capture` |
| 1 | `com.apple.QuartzCore.displayable-context` |
| 2 | `com.apple.QuartzCore.secure-mode` |
| 3 | `com.apple.QuartzCore.secure-capture` |
| 4 | `com.apple.QuartzCore.get-info` |
| 5 | `com.apple.QuartzCore.get-client-port` |
| 6 | `com.apple.QuartzCore.flipbook` |
| 7 | `com.apple.QuartzCore.webkit-end-points` |
| 8 | `com.apple.QuartzCore.debug` |
| 9 | `com.apple.QuartzCore.cache-asynchronous` |
| 10 | `com.apple.QuartzCore.webkit-limited-types` |
| 11 | `com.apple.QuartzCore.occlusion-override` |
| 12 | `com.apple.QuartzCore.system-layers` |
| 13 | `com.apple.QuartzCore.no-contexts` |
| 14 | `com.apple.QuartzCore.presets` |

So `context_created` attaches a context to a `CAWindowServer` display only when
the context was registered through the render server by a client that has
`com.apple.QuartzCore.displayable-context`. A context made in-process, or by a
client without that entitlement, does not get flag `0x4000` and is not attached
by that function. The `displayable` option alone does nothing.

An ad-hoc-signed render-server client carrying
`com.apple.QuartzCore.displayable-context` was reported SIGKILL'd by AMFI
(`Taskgated Invalid Signature`). SIP off did not change that. The crash log is
not in this repository. The boot-arg that would accept the entitlement was not
set.

## What this means for a Shoji compositor

| need | what macOS already provides |
| --- | --- |
| receive app layer trees | `CARenderServerStart` / `CARenderServerRegister` (QuartzCore) |
| render a window | `CALayerHost.contextId` inside a context Shoji owns |
| render a frame | `CARenderUpdateBegin2` / `CARenderUpdateAddContext2` / `CARenderOGLRenderDisplayWithOptions` |
| put it on a display | `CAWindowServer` → `CAWindowServerDisplay` (`beginExternalUpdate:` / `finishExternalUpdate:`) |
| window ids, geometry, order | SkyLight MIG + `SLSTxn` (`display-transaction-wire.md`) |

The rendering protocol does not have to be reimplemented. A replacement server
is the SkyLight server half: session and window MIG routines, the
window→context map from `30264`, and a frame loop over QuartzCore.

The frame calls do not consult `com.apple.QuartzCore.displayable-context`.
`context_created` still does, before a context is attached to a display.

## External update does not test that flag (26B123)

`context_created` is the attach gate. The functions that build and present a
frame were disassembled. None of them compare context flags `& 0x4200` with
`0x4000`.

`-[CAWindowServerDisplay beginExternalUpdate:usingSoftwareRenderer:]`
(`0x18e02d948`) returns when the update is null or `self+0x8` is null.
Otherwise it loads the C++ object at `[self+0x8]+0x40`, calls vtable slot
`+0x68` with the software-renderer argument, and tail-calls vtable slot `+0x10`
with the update. `finishExternalUpdate:withFlags:debugInfo:` (`0x18e02d9f4`)
returns 0 on the same null checks, then calls vtable slot `+0x18`. Those three
slots authenticate with diversity `0xf51c`.

`_initWithCADisplayServer:` (`0x18e023ac0`) stores that object.
`str x0, [x19, #0x8]` at `0x18e023b40` saves the impl, and
`str x20, [x8, #0x40]` at `0x18e023b50` saves the method argument. The next
call is `Server::supports_throttle` (`0x18e023b58`). The argument is a
`CA::WindowServer::Server`. `Server::Server` signs its vtable with diversity
`0xf51c` (`pacda` at `0x18e0432a8`, vtable symbol `0x1e2d021a8`).
`VirtualServer` (`0x1e2cf6858`), `AccelServer` (`0x1e2cf6bb8`), and
`IOMFBServer` (`0x1e2d02640`) sign the same diversity. Each slot qword is an
arm64e auth-rebase at `vtable_symbol + 0x10 + slot`. The target is the cache
base `0x180000000` plus the low 32 bits. Every target below is the first
instruction of that symbol.

| slot | `Server` `0x1e2d021a8`, same qword in `VirtualServer` `0x1e2cf6858` | `IOMFBServer` `0x1e2d02640`, same qword in `AccelServer` `0x1e2cf6bb8` |
| --- | --- | --- |
| `+0x68` | qword `0x80175c140de0c1d8` → `__ZN2CA12WindowServer6Server27set_creates_cached_surfacesEb` `0x18de0c1d8` (`ret`) | qword `0x80175c140e05bc5c` → `__ZN2CA12WindowServer11IOMFBServer27set_creates_cached_surfacesEb` `0x18e05bc5c` |
| `+0x10` | qword `0x801541300de0c054` → `__ZN2CA12WindowServer6Server21begin_skylight_updateEPNS_6Render6UpdateE` `0x18de0c054` | qword `0x801541300e05baa0` → `__ZN2CA12WindowServer11IOMFBServer21begin_skylight_updateEPNS_6Render6UpdateE` `0x18e05baa0` |
| `+0x18` | qword `0x8014ee180de0c07c` → `__ZN2CA12WindowServer6Server22finish_skylight_updateEPNS_6Render6UpdateEjy` `0x18de0c07c` | qword `0x8014ee180e05bb28` → `__ZN2CA12WindowServer11IOMFBServer22finish_skylight_updateEPNS_6Render6UpdateEjy` `0x18e05bb28` |

`Server::begin_skylight_update` (`0x18de0c054`) loads the display at `+0x58`
and tail-calls vtable slot `+0x1c8`. `Server::finish_skylight_update`
(`0x18de0c07c`) calls slot `+0x1d0`. The ObjC BOOL from
`finishExternalUpdate:` is 1 only when `finish_update` returns 0. A printed
result of 0 means `finish_update` returned a nonzero value. On the 26B123
guest the live finish slot is `+0x1d0`. Add slide `0xa5e0000` to the unslid
addresses in this note for that boot.
`Display::begin_skylight_update` (`0x18ddc5f00`) and
`Display::finish_skylight_update` (`0x18ddc5f24`) do the same on `this`.
`IOMFBServer::begin_skylight_update` (`0x18e05baa0`) may call
`set_vsync_enabled` when `[display+0x2c0]` is nonzero and
`Display::is_enabled_for_vsync_render` is true, then takes the same `+0x1c8`
tail call. `IOMFBServer::finish_skylight_update` (`0x18e05bb28`) calls
`+0x1d0` and returns the same bool. Diversity on these slots is `0x27e3`.

The slot qwords live in `__AUTH_CONST` as arm64e auth-rebase pointers. The
address is the cache base `0x180000000` plus the low 32 bits. The object's
vtable pointer is the vtable symbol plus `0x10`, so the qword sits at
`symbol + 0x10 + slot`.

| vtable | `+0x1c8` `begin_update` | `+0x1d0` `finish_update` |
| --- | --- | --- |
| `IOMFBDisplay` `0x1e2d05b88`, same qwords in `AppleDisplay` | `IOMFBDisplay::begin_update` `0x18e0a77a4` | `IOMFBDisplay::finish_update` `0x18e0b1820` |
| `Display` `0x1e2cf8610` | `ret` at `0x18de9de78` | `mov x0, #0; ret` at `0x18de9de7c` |
| `VirtualDisplay` `0x1e2cf5788` | `VirtualDisplay::begin_update` `0x18dde923c` | `VirtualDisplay::finish_update` `0x18dde953c` |

`IOMFBDisplay::finish_update` calls `CA::IOMobileFramebuffer::swap_end`
(`0x18e0acac8`). `Display`'s base implementations return without presenting.
`VirtualDisplay::finish_update` calls `VirtualDisplay::finish_update_`
(`0x18dde9470`) and returns `0` or `0x80000`. The disassembly of each leaf
contains no `#0x4000` or `#0x4200` immediate. Inside `IOMFBDisplay::finish_update`
the immediates that contain those digits are `mov x8, #0x40000000000` and
`cmp x9, #0x400, lsl #12`.

`_CARenderUpdateAddContext2` (`0x18dee519c`) calls `Update::add_context` with a
null transform (`mov x3, #0` at `0x18dee51dc`). Across `add_context`
(`0x18dd71ef0` through `0x18dd756d0`) the one `#0x4000` immediate is
`orr x9, x9, #0x4000` at `0x18dd74c74`. It sets bit 14 of the update word at
`+0x118` when bits 50–52 of a different word are set (`ands x8, x8, #0x3800000000000`).
`tbz w9, #0xe` at `0x18dd74e10` tests bit 14 of the halfword at context
`+0x2d0`. The same function then clears that bit (`and w8, w8, #0xffffbfff`,
`strh` back to `+0x2d0`). Loads of the flags word at context `+0xc` merge in
the high 24 bits of another object's word (`and w8, w8, #0xffffff00`). They do
not test bit 14. The prologue `ldrb [context, #0xe]; tbz #7` is bit 23 of that
flags word.

`_CARenderOGLRenderDisplayWithOptions` (`0x18defc4b0`) sets update bit
`0x800000000` at `+0x578`. When option bit 1 (argument x4) is clear it calls
`CA::OGL::render` (`0x18de06e38`). Its disassembly has no `#0x4000` immediate.

A context added to an update is not sent back through `context_created`. The
flag `0x4000` is still required for `context_created` to attach a newly
registered context to a display. An in-process context still never gets that
flag. The self-grant of `com.apple.QuartzCore.displayable-context` remains the
AMFI SIGKILL reported above. The boot-arg that would accept the entitlement was
not set.

That gate does not apply when a window WindowServer already composites hosts
the context. On the 26A434 guest, `kern.bootargs` was empty. An ad-hoc-signed
process with no `com.apple.QuartzCore.displayable-context` entitlement created
a Shoji-owned context and put it on a display with these calls:
`+[CAContext remoteContextWithOptions:nil]`, `context.layer = CALayer`,
`CALayerHost.contextId = context.contextId`, `[NSWindow orderFrontRegardless]`.
The options did not include `displayable`. The calls do not enter
`CA::WindowServer::Server::context_created`. The on-screen window list included
window 55 on display 1, bounds 0,0 2240x1260. The context id was 1102926218
(`0x41bd518a`). WindowServer's pid was 168 before the window was ordered front
and 168 after. The window-id screencapture status recorded for that window was
256. This is not an attach of the context as a `CAWindowServerDisplay` root.

## One screen on guest 26A434

Owning one screen is three jobs. This section is one live session on the
guest, build 26A434, `kern.bootargs` empty, SIP disabled. WindowServer was
already running as pid 168
(`/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer -daemon`).
It was still pid 168 after the present. Nothing in this session stopped
WindowServer or set a boot argument.

The screen is display id 1. The shipped display entry printed
`display_id: 1` and `display_bounds: 0 0 2240 1260`. The display object from
`-[CAWindowServer displays]` printed
`display index 0 id 1 name External bounds 0.000000 0.000000 4480.000000 2520.000000`.
The second rect is the first multiplied by two, the pixel size of a 2x
display. The frame below was built from that display-object rect.

These lines are the guest session, unchanged:

```
app_context: 3890184675
wire_30264: 3890184675
hosted_context: 3890184675
display_id: 1
display_bounds: 0 0 2240 1260
pid_before 168
pid_after 168
pid_final 168
cg_display 1 bounds 0.000000 0.000000 2240.000000 1260.000000
display index 0 id 1 name External bounds 0.000000 0.000000 4480.000000 2520.000000
Didn't find ADM service
CARenderUpdateBegin2 arena null size 0 stamp null w3 0 w4 0 w6 0
update 0x102f72010
CARenderContextById 3890184675 0x0
contextWithId 0x0 renderContext 0x0
localContext 0x102f6b340 localRender 0x785ccfc000 add2 0x1a8d4b614
CARenderUpdateAddContext2 local
server_slot +18 raw 0x1a8ebc404 symbol _ZN2CA12WindowServer11IOMFBServer22finish_skylight_updateEPNS_6Render6UpdateEjy
disp_slot +1c8 raw 0x1a8f11974 symbol _ZN2CA12WindowServer12IOMFBDisplay13finish_updateEPNS_6Render6UpdateEjy
beginExternalUpdate called update 0x102f72010 software 0
finishExternalUpdate result 0 flags 0 debug 0
guest_gate_74c7 0 guest_mark_6758 00000000
guest_gate_74c7_after 0 guest_mark_6758_after 00000000
watch_changed_count 0 of 6
screencapture -x: could not create image from display
capture_exit 1
```

WindowServer's pid is 168 before the present, 168 after it, and 168 at the
end of the run. No image was taken. `screencapture -x` printed
`could not create image from display` and exited 1. The capture does not
show a presented frame covering the display bounds.

### 1. Collect each window's context

Call used: wire `30264` (`SetWindowLayerContext`), context id at byte `0x24`.
The shipped display entry was the lookup target for `com.apple.windowserver.active`
for one ordinary test window. The app printed `app_context: 3890184675`.
The display entry printed `wire_30264: 3890184675` and
`hosted_context: 3890184675`. Those two ids are the same value, and it is not
zero. The presenting process did not create that id: `CARenderContextById`
and `+[CAContext contextWithId:]` on it both returned null. The id arrived
from the app's window, through the message.

This session collected that one window. The server log has a single
`wire_30264` line.

### 2. Build one frame for that display

Call used: `CARenderUpdateBegin2`. On this guest its first instructions match
the shape already read on the host: it keeps arguments x2, w3, w4, and w6,
and a null arena is legal. The call was:

`CARenderUpdateBegin2` with a null arena, size 0, a null timestamp, the three
integer arguments 0, and the display bounds above.

It returned update `0x102f72010`.

The app's pixels were not added. `CARenderContextById(3890184675)` returned
`0x0`. `+[CAContext contextWithId:]` returned `0x0`, so `-renderContext` was
not available for the wire id. A context id is a number in the message. The
frame call wants a `CA::Render::Context*` that lives in the process doing the
render, and this process does not have one for that id.

The same run did call `CARenderUpdateAddContext2`. The context it added was
`+[CAContext localContext]` (`0x102f6b340`), whose `-renderContext` was
`0x785ccfc000`. That object belongs to the presenting process. It is not the
app window's context.

### 3. Present that frame

Calls used, on the display object from `+[CAWindowServer server]` /
`-displays`, while WindowServer was still pid 168:

- `-[CAWindowServerDisplay beginExternalUpdate:usingSoftwareRenderer:]`
  encoding `v28@0:8^v16B24`, called with update `0x102f72010` and software
  renderer 0. The method returns void.
- `-[CAWindowServerDisplay finishExternalUpdate:withFlags:debugInfo:]`
  encoding `B36@0:8^v16I24Q28`, called with that update, flags 0, debug info 0.
  Result: `0`.

Before either call, creating the server logged `Didn't find ADM service`.
`+[CAWindowServer server]` still returned an object and `-displays` still
returned the one External display.

On this guest the ObjC finish method reaches
`CA::WindowServer::IOMFBServer::finish_skylight_update`. That function's
prologue loads display vtable slot `+0x1c8` (`mov x17, #0x1c8`, then
`add` and `blraa`). Slot `+0x1c8` is
`CA::WindowServer::IOMFBDisplay::finish_update`. Slot `+0x1d0` on this
guest is `CA::WindowServer::Display::begin_skylight_update`. The host
26B123 image has `finish_update` at `+0x1d0`. The guest caller and the
guest vtable agree with each other: finish calls `finish_update`.

`finish_update` on this guest builds a base at `display+0x63c0` (`mov w8,
#0x63c0; add x27, x0, x8`). The first return in the function is at `+0x25c0`.
The earliest branch that lands on that return is a `cbnz` at `+0x1e64`.
Six stores through `x27` in the first `0x1200` bytes of the function were
read before and after finish. None changed (`watch_changed_count 0 of 6`).
The byte at `display+0x74c7` (the guest analog of the host gate at
`display+0x7557`, base `0x74a9` plus `0x1e`) was 0 before and after. The
word at `display+0x6758` (`0x63c0+0x398`) was 0 before and after.

The qword at `display+0x6480` was already non-null (`0x785d01d400`). The
first qword of that object was `0x100000203f5e4f9`, and the qword at
`+0x18` inside it was 0. The present did not replace that field.

`screencapture -x` of that run printed `could not create image from display`
and exited 1. No image was written. The capture does not show a presented
frame covering the display bounds.

### What still blocks owning the whole screen

Each item is from this guest session.

- `finishExternalUpdate:withFlags:debugInfo:` returned 0. The call reached
  `IOMFBDisplay::finish_update`, and the six `x27` stores recorded in that
  run did not change. The same run logged `Didn't find ADM service`.
  WindowServer's pid stayed 168, so WindowServer was still the process
  driving the screen.
- The frame did not contain the app window. `CARenderContextById` of wire id
  `3890184675` returned null, and `+[CAContext contextWithId:]` returned nil.
  `CARenderUpdateAddContext2` was called with `+[CAContext localContext]`,
  which is a context the presenting process created for itself.
- The qword at `display+0x6480` was already set, and the object it points at
  does not hold a second copy of that pointer at `+0x18`. The present did
  not show `swap_end` running.
- Only the one interposed test window was collected. One `wire_30264` line was
  recorded. The other windows on display 1 were not in the update.
- No capture shows the frame on the display. `screencapture -x` exited 1 with
  `could not create image from display`.

## Live guest 26B123

This section is a later boot than the pid-168 session above. The guest build
is 26B123 (ProductVersion 27.2). `kern.bootargs` is empty. SIP was already
off. WindowServer was already running as pid 169
(`/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer -daemon`).
It was still pid 169 after the covering capture. loginwindow stayed pid 172.
The shipped display entry stayed pid 1583. Nothing in this session stopped
WindowServer, took `com.apple.windowserver.active`, or set a boot argument.

The screen is display id 1. The display entry printed `display_id: 1` and
`display_bounds: 0 0 2240 1260`. The pixel size of that rect at scale 2 is
4480×2520.

Owning the screen is still three jobs. The calls below are the ones this
boot actually used for the capture that covers.

### 1. Collect each window's context

Call used: wire `30264` (`SetWindowLayerContext`), context id at byte `0x24`.
The display entry was the lookup target for `com.apple.windowserver.active`
for one ordinary test window. The app printed `app_context: 2701257973`.
The display entry printed `wire_30264: 2701257973` and
`hosted_context: 2701257973`. The three ids are the same value, and it is not
zero. WindowServer's pid was 169 before that quote and 169 after it.

### 2. Build one frame for that display

The frame calls are `CARenderUpdateBegin2`, `CARenderUpdateAddContext2`, and
`CARenderOGLRenderDisplayWithOptions`. The covering run did not call them.

The frame that reached the display was the backing store of window 148. That
window was a borderless white window, level 0, frame `0 0 2240 1260` points,
owned by the probing process (pid 18666, euid 501). The white fill is the
mark. It is the same size as the quoted display bounds.

### 3. Present that frame

`beginExternalUpdate:` and `finishExternalUpdate:` were not called.
`present_calls none`.

The calls that put window 148 on the display, while WindowServer stayed pid
169, were:

- `SLSSpaceCreate(cid, 1, NULL)` returned space id 22. Connection id was
  300355. The third argument is the same NULL plist
  `-[LUIUnmanagedSpace _setupSpace]` passes.
- `SLSSpaceSetAbsoluteLevel(cid, 22, 400)` returned 0. Absolute level 400
  stacks above the login shield space. That shield is an
  `LUIUnmanagedSpace` at absolute level 300
  (`kSLSSpaceAbsoluteLevelScreenLock`), space id 13, shown, and its visible
  window is loginwindow window 142 (layer 2004, bounds `0 0 2240 1260`).
- `SLSAddWindowsToSpaces` placed window 148 on space 22.
- `SLSShowSpaces` showed space 22.

After the show, the front window was window 148. loginwindow window 142 was
behind it. `CGDisplayCreateImage` of the main display (MIG 30258,
`_XHWCaptureDesktop`, which copies window backing stores) then returned:

`cg_shot white 44240 black 0 gray 0 of 44240 4480x2520 center 255 255 255 255`

That is 44240 white samples, 0 black, 0 gray, size 4480×2520, center
255 255 255 255. The image is a solid white field. It covers the quoted
display bounds. WindowServer's pid was 169 at the start of the run and 169
after it. The display entry was 1583 before and after. loginwindow was 172
before and after.

`SLSHideSpaces` of space 22 ran after the capture. The login shield moved
back toward the front of the window list. Space 22 was not destroyed.
Spaces 1, 4, and 13 were not hidden.

### Same boot, begin/finish, no cover

On this same boot, `beginExternalUpdate:` and `finishExternalUpdate:` did run
from a second `+[CAWindowServer server]`, once with finish flags 0 and once
with finish flags 8. Each time the display head at `+0x68a8` became nonzero
and `finishExternalUpdate:` printed 0. That printed 0 means `finish_update`
returned nonzero. `CGDisplayCreateImage` stayed on the login shield. One of
those shots was center 80 52 43, 4480×2520, and it did not cover. The capture
reads the window list. A side `finish_update` / `swap_end` does not replace
that list. The chain those calls do enter is
`finishExternalUpdate:` → `finish_skylight_update` → `finish_update` (slot
`+0x1d0`) → `swap_end` → `kern_SwapEnd` (`IOConnectCallStructMethod`,
selector 5).

### What still blocks a swap present

The white capture does not clear this list. The pixels came from window 148
on space 22.

- The covering run did not call `beginExternalUpdate:` or
  `finishExternalUpdate:`, so it has no result from either call.
- When those two calls did run on this boot, the capture stayed the login
  shield. `CGDisplayCreateImage` copies window backing stores.
- A new Shoji-owned context is still not a display root.
  `CA::WindowServer::Server::context_created` still requires flag `0x4000`
  (`com.apple.QuartzCore.displayable-context`). The frame calls do not repeat
  that check. The covering window did not go through `context_created`.
- WindowServer pid 169 still holds the `com.apple.windowserver.active`
  receive right. This session did not take it.

The capture that covers the display bounds is the white window composite.
It is not a `swap_end` present.

A second run on this same boot put a `CALayerHost` in that kind of window
and set `contextId` to `2701257973`, then showed a new space at absolute
level 400 (space id 23). The front window was that probe's window. The
capture was again `4480x2520`, center 255 255 255 255, every sampled pixel
white. The hosted id did not contribute a visible pixel. The white is the
window's own fill. WindowServer stayed pid 169. Space 23 was hidden after
the capture and was not destroyed. `beginExternalUpdate:` and
`finishExternalUpdate:` were not called.

The display entry's own window is still window 51, owner pid 1583, bounds
`900 468 472 292` points. A capture of that window alone shows the host
chrome titled `shoji-host` and the host's blue fill. The guest mark is a
green field with a black square, and that mark is not in the image. The
quoted context is not currently drawn. In the desktop composite this window
sits behind the login shield. WindowServer was still pid 169.

### Live quote, then begin/finish on a covered display

A later run on this same boot launched the shipped guest fixture against the
still-running display entry, pid 1583. The fixture's lookup of
`com.apple.windowserver.active` is redirected by the interpose library to
`com.shoji.display`, which that entry already registered. The entry was not
restarted, and the bootstrap receive right stayed with WindowServer pid 169.

One of those connections printed:

```
app_context: 1763270117
wire_30264: 1763270117
hosted_context: 1763270117
display_id: 1
display_bounds: 0 0 2240 1260
```

The three ids are the same nonzero value. The probing process did not create
it. `CARenderContextById` of that id returned null. WindowServer was pid 169
before and after. The display entry stayed pid 1583. loginwindow stayed pid 172.

Hosting that live id in a fullscreen white window with `CALayerHost`, on a
new space at absolute level 400, put the guest mark on screen: a green
window with a black square, at the fixture's own position, on a white field.
The sampled capture was 4480×2520, center 255 255 255 255, 42211 white,
1543 green, 270 black, out of 44240. The white field covers the display
bounds. The mark does not. The white is the window fill. The green and the
black are the hosted context. The earlier id `2701257973` was already dead
and drew nothing. A live id does draw.

`CARenderUpdateBegin2` for the display-object bounds `0 0 4480 2520` returned
an update (`0x100135590` on that run). `-renderContext` was then sent to
`+[CAContext localContext]`. That send faulted inside `objc_msgSend`, 20
bytes into the function, before `NSApplication` existed and again after the
window was up. The object's first word was readable (`0x1640001f7f0574d` on
the early object). The update had no context added.
`beginExternalUpdate:usingSoftwareRenderer:` was still called with that
update and software renderer 0. `finishExternalUpdate:withFlags:debugInfo:`
was called with flags 0 and debug info 0. The BOOL result was 0, which means
`finish_update` returned nonzero. The capture after those two calls matched
the capture before them: same white field, same green count, same black
count, same center. The calls did not change the pixels
`CGDisplayCreateImage` reads.

Calling those two methods before the level-400 space was shown left the
login shield up, and the later show did not raise the new space. Showing
the space first still raises it. An empty external update does not replace
the window composite either way.

### A context was added, and the capture stayed the window

`-[CAContext renderContext]` is three instructions. It loads the ivar
`_impl` at offset 8, then the qword at `impl+0x80`, and returns that qword.
Sending the selector goes through `objc_msgSend` and faults 20 bytes into
that function, including when `setLayer:` has already run. Reading the two
words directly does not. `setLayer:` itself returns.

On a later connection in this same boot the three ids matched:

```
app_context: 306538165
wire_30264: 306538165
hosted_context: 306538165
display_id: 1
display_bounds: 0 0 2240 1260
```

The id is the fixture window's id. The probing process did not create it.
WindowServer was pid 169 before and after. The display entry stayed pid 1583.
loginwindow stayed pid 172.

A borderless white window on a new space at absolute level 400 was shown
before `+[CAWindowServer server]`. The capture then was 4480×2520, center
255 255 255 255, 44240 white of 44240. `+[CAContext localContext]` was given
a full-bounds red layer. `_impl` was `0x7884c74300`. The qword at `impl+0x80`
was `0x7885350000`. `CARenderUpdateBegin2` returned update `0x7884d8c600`.
`CARenderUpdateAddContext2` was called with `0x7885350000`.
`beginExternalUpdate:usingSoftwareRenderer:` was called with that update and
software renderer 0. `finishExternalUpdate:withFlags:debugInfo:` was called
with flags 0 and debug info 0. The BOOL result was 0, so `finish_update`
returned nonzero. The capture after those calls was 4480×2520, center
255 255 255 255, 44239 white, 0 red, of 44240. The red layer is not in the
image. The white field is the window fill. The calls did not change the
pixels `CGDisplayCreateImage` reads.

A repeat of that present, with a new quote `4207518061`, read the side
display object before and after the two calls. Mode stayed
`1680078002761180`. Head stayed 0. The qword at display `+0x6ab8` stayed 0.
The six state bytes stayed `00 00 00 00 00 00`. `finish_update` returned
nonzero again, and the capture stayed the white window. Adding the render
pointer does not allocate a framebuffer on this fresh side server.

That side display starts blanked, not enabled, with compositing allowed and
no display manager. One `willUnblank` cleared the mode qword to 0 and set
only state byte 5. Blanked stayed 1. Head stayed 0. That call is not a
present, and it is not repeated. `enableOutOfProcessDisplayObservation`
left the same display object in place: manager null, mode unchanged, state
bytes still zero, blanked still 1. It is not repeated.

`setEnabled:` with YES, then `setBlanked:` with NO, ran once on a fresh side
display in this same boot. WindowServer stayed pid 169. The quote was a new
fixture window, equal on all three lines:

```
app_context: 1342446069
wire_30264: 1342446069
hosted_context: 1342446069
display_id: 1
display_bounds: 0 0 2240 1260
```

Before either setter the mode qword was `1680078002761180`, head was 0, the
qword at `+0x6ab8` was 0, the halfword at `+0x2d0` was `0x500`, and the six
state bytes were zero. `displayedSurface` was null. `enabled` was 0.
`isBlanked` was 1. The capture under the level-400 window was 4480×2520,
44240 white of 44240, center 255 255 255 255.

`setEnabled:` YES is the call that moved the object. After it, and still
before `setBlanked:`, mode was 0, head was still 0, `+0x6ab8` was still 0,
the halfword was still `0x500`, and the state bytes were
`01 01 00 00 00 01`. `displayedSurface` was still null. `enabled` was 1 and
`isBlanked` was already 0. `setBlanked:` NO then returned without changing
mode, head, the surface, the state bytes, enabled, or blanked.

The capture after both setters, and before the present, was still the white
window: 44239 white, 0 red, of 44240, center 255 255 255 255. A full-bounds
red layer was attached only to `+[CAContext localContext]`. `_impl` was
`0x757cc8c300`. The qword at `impl+0x80` was `0x757d39c000`.
`CARenderUpdateBegin2` returned update `0x102335640`.
`CARenderUpdateAddContext2` took that pointer.
`beginExternalUpdate:usingSoftwareRenderer:` was called with that update and
software renderer 0. `finishExternalUpdate:withFlags:debugInfo:` was called
with flags 0 and debug info 0. The BOOL result was 0, so `finish_update`
returned nonzero. Head stayed 0. The surface stayed null. The state bytes
stayed `01 01 00 00 00 01`. The capture after the present was the same white
field: 44239 white, 0 red, of 44240, center 255 255 255 255. Enabling and
unblanking this side display does not allocate a framebuffer, and the quoted
present still does not replace the window composite.

A later present on a fresh side display passed software renderer 1 and did
not call `setEnabled:` or `setBlanked:`. WindowServer stayed pid 169. The
quote was a new fixture window, equal on all three lines:

```
app_context: 4006145086
wire_30264: 4006145086
hosted_context: 4006145086
display_id: 1
display_bounds: 0 0 2240 1260
```

The side server's vtable was `IOMFBServer`. Before the present the mode qword
was `1680078002761180`, head was 0, the halfword at `+0x2d0` was `0x500`, the
halfword at `+0x428` was `0x500`, and the six state bytes were zero.
`displayedSurface` was null. `enabled` was 0. `isBlanked` was 1. The capture
under the level-400 window was the white field, 44239 white, 0 red.

`+[CAContext localContext]` received the full-bounds red layer.
`CARenderUpdateBegin2` and `CARenderUpdateAddContext2` ran with that local
render pointer. `beginExternalUpdate:usingSoftwareRenderer:` was called with
software renderer 1. That BOOL is `w1` of vtable slot `+0x68`.
`IOMFBServer::set_creates_cached_surfaces` (`0x18e05bc5c`) ORs `0x800` into
the halfword at display `+0x428` when the BOOL is nonzero. After the present
that halfword was `0xd00`. Mode stayed `1680078002761180`. Head stayed 0.
The state bytes stayed zero. `displayedSurface` stayed null. `enabled` stayed
0. `isBlanked` stayed 1. `finishExternalUpdate:withFlags:debugInfo:` with
flags 0 and debug info 0 returned BOOL 0, so `finish_update` returned
nonzero. The capture after was 4480×2520, 44240 white, 0 red, center
255 255 255 255. The red layer was not in the image. Bit 11 of `+0x428` does
not allocate a framebuffer.

`IOMFBDisplay::begin_update` (`0x18e0a77a4`) loads that halfword and
`tbz`-tests bit 9 (`0x200`), not bit 11. Its two direct calls to
`allocate_buffer` (`0x18e0a72e0`) are at `0x18e0a7dbc` and `0x18e0a7ef0`.

### What still blocks a swap present

- The run that quotes a live wire id, adds the local render pointer, and
  calls `beginExternalUpdate:` and `finishExternalUpdate:` still does not put
  that update into the capture. That remains true after `setEnabled:` YES and
  `setBlanked:` NO, and it remains true when software renderer 1 has set bit
  11 of display `+0x428` while the mode qword stays nonzero and the six state
  bytes stay zero. `finish_update` returns nonzero. The image stays the
  white window. Head stays 0. `displayedSurface` stays null.
- `CGDisplayCreateImage` copies window backing stores. A side
  `finish_update` does not replace that list.
- A new Shoji-owned context is still not a display root.
  `context_created` still requires `com.apple.QuartzCore.displayable-context`.
- WindowServer pid 169 still holds the `com.apple.windowserver.active`
  receive right. This session did not take it.
