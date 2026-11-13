# WindowServer compositor pipeline

Host 26B123 (static symbols, live hosting test) and the VM guest 26A434 (live
`sample` of WindowServer while a window animated). Experiments ran from the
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
(`0x18de0c07c`) calls slot `+0x1d0` and returns whether the result is nonzero.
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
