# Display relay with more than one app (26A434)

Live runs in the guest with several apps behind one `shoji display` server. Each finding below came from a failing run.

## WindowServer files every relayed app as one process

A connection's pid is the pid of the task that asked for it. Shoji forwards `NewConnectionPort`, so every relayed connection carries Shoji's pid (`CGXConnection + 0x268`).

`__XSetProcessNotifyInterests` (`0x187540a80`, wire 30378) keeps one sorted list of notification types per process. It walks every connection with the caller's pid and checks the request against that list:

| mode (`0x20`) | check | then |
| --- | --- | --- |
| 0 | none | `sync_process_notify_interests` stores the list |
| 1 | same length, no difference | nothing |
| 2 | one longer, one type added | stores the list |
| 3 | one shorter, one type removed | stores the list |

A failed check answers 1010. `ProcessNotifier::add_callback` calls `abort` on 1010. Four apps started together aborted in `-[NSApplication init]`; one app at a time passed because the lists happened to agree.

The request is not complex: mode at `0x20`, count at `0x24`, the app's whole list from `0x28`, size `0x28 + 4 × count`, at most `0x400` types. Shoji keeps the list per sender pid and rewrites each request to mode 0 with the types of all apps, ascending, each once (`src/display/interests.odin`). An app receives notices for types only another app asked for; none of the test apps failed on one.

Other per-process state in WindowServer has not been looked for.

## A connection ends when its last app right is gone

Before this, the server kept every proxy port, its thread, and the WindowServer right behind it for the life of the server, and stopped proxying after 64.

- Shoji holds no send right to a proxy port. A reply hands the app a `MAKE_SEND` of it.
- Each proxy asks for `MACH_NOTIFY_NO_SENDERS` on itself. The notice is honoured only from the kernel (audit pid 0), only when no reply naming the port is still unsent, and only when `mach_port_get_attributes` reports no send rights.
- Closing a proxy gives back the held references on the upstream port, as send rights or, when WindowServer ended it first, as a dead name. Missing the dead-name case leaked four names per app run.
- Each proxy records the pid that sends to it. When the last proxy of a pid closes, that app's windows leave the wire table, its notify list is dropped, and the task rights kept by `strip_port` are freed if they are dead names. A proxy that more than one pid sends to (the session's connection port) is not counted.
- A forward that fails drops the app's reply right. The app then gets an error instead of waiting for an answer that cannot come. Before this, an app hung in `_CGSSetProcessNotifyInterests`.

`40002` and `40203` to a render-server port that has already ended (`MACH_SEND_INVALID_DEST`) are normal at app exit.

## Results

One server, clean build, `Txn_Profile` 26A434:

| run | result |
| --- | --- |
| fixture, two-window client, step client, each alone | exit 0, 0 incomplete transactions |
| step client, fixture started 4 s into it, fixture after both | both fixtures read their window and hit it; last reports `shown` 1 |
| 3 rounds of 4 apps started together | no abort, 0 incomplete, server ports 197 after each round |
| lone fixture after those rounds | exit 0, `shown` 1 |
| 14 fixtures in a row | 14 pass, ports 198 throughout, 8 threads, resident size +80 KB |

The fixture exits 1 when another app's window is under its outside point: its check assumes it is alone. The host window showed the windows of three apps at once, placed and stacked as on the display.

The host loop now drains an autorelease pool and frees its temporary log strings on each pass.

## Apple's own apps cannot be relayed

Measured with an arm64e build of the interposer kept in scratch.

- **Sandboxed apps** (TextEdit, Chess, Font Book): `bootstrap_look_up` of Shoji's service name fails with 1100. Left as is.
- **Hardened platform apps** (Terminal, Activity Monitor, Console, Script Editor, Disk Utility, System Settings): the session and connection messages relay (185 forwarded for Terminal), then the kernel kills the app on its first `CA::Context::commit_transaction` with `EXC_GUARD`, `GUARD_TYPE_MACH_PORT`, `DESCRIPTOR_VIOLATION` (flavor 67), subcode `0x0300000000000001`. In the published xnu this flavor is raised in `ipc_validate_kmsg_header_from_user` when an enhanced-security binary sends an out-of-line port array to a port that was not made to receive one; the guest kernel is newer than the published source, so the exact rule here is not confirmed. A plain receive right, which is what a proxy is, does not qualify. Left as is: making a qualifying port needs an Apple-only entitlement.

So the relay carries apps that are not sandboxed and not hardened platform binaries. Every live result above is from Shoji's own test apps.

## Restore-in-place is not feasible with the relay [live, 26B123, 2026-11-17]

A compositor crash should ideally leave each hosted app's own windows intact.
The Dock conceal path looked like the way to get there: `conceal_request` keys
each conceal to the *socket peer's* pid (`peer_pid(fd)`) and `tick_concealed`
reveals the window the moment that peer exits (`src/payloads/dock/payload.odin`),
journaled across a Dock restart. An experiment made the relay the conceal
client — it connected to `/tmp/shoji-sa_<uid>.socket` and sent `Window_Conceal`
for each hosted window, keyed by the relay pid. Hosting plus conceal worked: the
original went to system alpha 0 with an empty event shape (invisible, not
hit-tested) while its context fed the hosted copy.

But `kill -9` of the relay killed the **app itself** (the test app's process
exited), because the relay *proxies* each app's WindowServer connection. Relay
death severs that connection and takes the app's windows — here the whole
process — down with it, so the Dock's peer-pid reveal has nothing left to
reveal. Restore-in-place would need the app to keep its own direct WindowServer
connection, but learning a foreign window's context id *requires* the privileged
proxy (see above). The two are mutually exclusive: **restore-in-place is NF in
the hosted-context relay architecture.** The crash-safe cover model
(`SHOJI_DISPLAY_LEVEL`) already guarantees no window is left hidden on a crash,
which is what the compositor needs. The experiment's code was removed once this
was recorded, per the repository convention.

Note the input trade-off that also rules the conceal out as the everyday hide:
a concealed window has an empty event shape, so it passes clicks through — which
collides with I5's click-through host (both pass input, the click reaches
neither). Conceal would only fit a future model where the host receives input
and forwards it, not the current click-through model.

## Column width-resize needs the real window, not the copy [26B123, 2026-11-18]

The E2 strip (`src/display/host.odin`, `SHOJI_DISPLAY_STRIP`) lays the hosted
copies out as columns. A Niri-style per-column width (⅓/½/⅔/full) was tried in
the relay alone: pin a column to a fraction of the display, keyed by window id,
and scale its `CALayerHost` frame to fill. It works mechanically but not
visually — a `CALayerHost` renders a *frozen* remote context, so scaling the
frame either stretches the content (distorted) or, keeping aspect, makes a wide
column very tall. The app does not reflow to the new width, because the relay
cannot make it re-render at a new size.

So true column width-resize belongs with the daemon, not the relay: the daemon
resizes the *real* window through Accessibility, the app reflows and re-renders,
and the hosted copy follows because it mirrors the app's own live content at its
new size. The relay-only attempt was removed; width-resize is deferred to the
daemon integration. The relay's own working motion primitives are the camera
(pan), the scene scale (overview zoom) and the strip layout — all of which move
or scale the copies without needing the app to re-render.

## Unknown

- Whether WindowServer keeps other per-process state that two relayed apps can break.

## Scroll input: a relay CGEventTap pans the camera [live, 26B123, 2026-11-18]

The standalone relay can own its own navigation input. A CoreGraphics event
tap (`src/display/scroll_input.odin`, `SHOJI_DISPLAY_SCROLL`) on
`kCGEventScrollWheel`, added to the main run loop in step with the host loop,
turns scroll gestures into camera pans — scroll-between-columns, Niri-style.

Findings from the live bring-up:

- The tap needs **Input Monitoring** (or Accessibility) granted to the relay
  binary; without it `CGEventTapCreate` returns nil. For the grant to survive
  rebuilds, sign the relay with a stable identity (`tech.shoji.display.vm27`,
  the "Shoji Local Development" cert) — the grant is keyed by cdhash, so the
  same signed binary keeps it. Ad-hoc signing loses it every build.
- Read **both** delta kinds: trackpads populate the point-delta fields (96/97),
  mice only the line-delta fields (11/12). Reading point only made a mouse do
  nothing; reading line only made a trackpad do nothing.
- **Clamp** the camera to the strip's content bounds (`[display_w -
  content_width, 0]`). Unbounded accumulation flew the whole strip off screen
  in a few hundred events. When the strip fits the display there is nothing to
  scroll, so the camera stays home — correct Niri behaviour.
- The verification fixture must be **long-lived**: `rich.m` animates and calls
  `[app terminate]` at 8 s, so its windows vanish mid-test. A plain hold
  fixture (`bin/scratch/hold/hold.m`: open N titled windows, `[app run]`
  forever) gives a stable, wide, labelled strip to scroll.
- Synthesised scroll is blocked headless, so this needs a real gesture at the
  VM GUI to verify — the same constraint as the I5 click-through test.

When the full daemon drives the compositor it already owns a scroll event tap
and scroll model (`src/input.odin`); that feeds the camera instead and this
relay tap is disabled.

## Production path is app-position hosting + the daemon's scroll layout [26B123, 2026-11-18]

The relay has two placement modes in `host_sync` (`src/display/host.odin`):

- **app-position** (default, what I5 click-through uses): each hosted copy sits
  at the app's true frame (`place.x/y/w/h` from the wire layers, which are the
  window positions the daemon/WindowServer hold). When the daemon's layout moves
  a window, the wire frame moves and the copy follows. Instant (no CA animation).
- **strip** (`SHOJI_DISPLAY_STRIP`, the E2 demo): the relay lays out its *own*
  columns (`strip_layout`) and pans them with the scene-translation camera.

For a production Niri/Hyprland compositor the single source of truth must be the
**daemon's scroll layout**, so the production path is **app-position**: the
daemon owns columns, widths and scroll; it moves the real (suppressed) windows;
the relay mirrors their frames. The relay's own strip layout + camera is a
standalone approximation in a *different* coordinate space and is not the
production path — it was useful to prove the motion feel, not to ship.

Consequences for the remaining work:

- The daemon→relay camera control-file (commit 4c0ee4e) drives the *strip*
  camera. In the app-position path the camera is not needed — scroll is the
  window frames moving. Keep it for the standalone strip; the integrated path
  does not use it.
- Smoothness: the daemon animates scroll at its loop rate and moves windows each
  frame; the relay samples frames at its own host-loop rate (0.05 s ≈ 20 fps in
  `host_until_quit`). To make the integrated scroll smooth, raise the relay loop
  to display rate, or CA-animate each copy's frame change (mind I5 hit-testing,
  which wants the copy at the true position).
- The daemon's scroll layout stacks each added window into the *focused column*
  (`windows.odin`: `vertical := v.layout == .Scroll …`); a column holds a
  vertical stack. Separate columns come from the open/focus path (the niri unit
  tests get N columns by add+focus per window) or `scroll_move_column`
  (west/east, exposed as a window op in `windows.odin:200`). Switching an
  existing space to scroll collapses its windows into one column. Live column
  bring-up needs the space in scroll layout *before* windows open, and the
  compositor hosting verified separately from column creation.

## Integrated compositor: daemon move → hosted copy follows [live, 26B123, 2026-11-18]

The production seam, verified end-to-end. Setup: the daemon at the granted path
runs with the WindowServer gate on and `SHOJI_COMPOSITOR=1` + `SHOJI_DISPLAY_LEVEL=19`
(so the relay host surface sits above the desktop); it supervises the relay
(`shoji display`) as its child. A test app (`shoji-display-hold`) launched
**through the interpose dylib** (`DYLD_INSERT_LIBRARIES=…/libshoji-display-interpose.dylib`)
has its WindowServer connection proxied by the relay, so its windows are hosted:
the blue host surface showed Z1/Z2/Z3 as live copies (`host_layer` /
`hosted_context` in the daemon log).

Then `shoji -m window <id> --move abs:1500:250` on one window moved **that
window's hosted copy** to the new position while the others stayed — the daemon
moved the window (through WindowServer; see below) and the app-position relay
mirrored the new frame onto the copy. **Scroll is this applied to many windows
at once**, so the integrated Niri scroll follows from the same mechanism the
daemon's scroll layout already drives (unit-tested in `niri_behavior` /
`scroll_motion`).

Operational findings that make this repeatable:

- **Hosted windows are invisible to Accessibility** ("Accessibility lists no
  window for it" in the daemon log). The daemon positions them *through
  WindowServer* ("holding window N through WindowServer at x y w h"), and
  `--move` on a hosted window works that way. So layout ops on hosted windows go
  through the WS adapter, not AX — the same will be true of width-resize (b).
- **Fixtures must be launched through the interpose** to be hosted. An app
  launched normally after the gate attaches is suppressed but not hosted (blue
  host surface shows nothing), because it does not connect through the relay.
- **The recurring screen lock is defeated with `caffeinate -dimsu`** in the GUI
  session (held via `launchctl asuser`). The lock engages within ~30 s of idle
  and blanked every earlier hosting capture; caffeinate kept the session
  unlocked through setup. Combined with a reboot to clear an existing lock, this
  finally makes live compositor verification repeatable.

## Open gap: hosted windows won't split into scroll columns [26B123, 2026-11-18]

With the stable harness (caffeinate holding the session), nine hosted windows
(three interpose-launched fixtures) land tiled but all in **one column**
(`columns {0: 9}`), and `--expel` on that stacked column does not split any out —
the column count stays 1, and with everything in one column the content fits the
viewport so the scroll offset stays 0 (the daemon writes no camera line). So the
daemon's column primitives (`--expel`, and by extension `--move-column`,
`--consume`) do not rearrange *hosted/held* windows the way they do ordinary
tiled windows in the unit tests.

This is the real remaining blocker for a production multi-column Niri scroll of
hosted apps: held-through-WindowServer windows (AX cannot list them) appear to
have a placement path that the scroll-tree column operations do not fully drive.
Resolving it is daemon work — make held windows first-class in the scroll layout
tree so expel/consume/column-move and therefore horizontal scroll apply to them
— and belongs in a focused daemon-layout session, not the relay. The relay side
(mirror the daemon's frames; a move of one window moves its copy) is proven.

## Hosted windows and the scroll tree: fixed, and the live blockers [26B123, 2026-11-20]

Earlier this gap was recorded as "hosted windows won't split into scroll
columns". The root cause is now understood, with a code fix landed and the
remaining blockers precisely located.

**Why they would not tile.** The column ops (`--expel`/`--consume`/
`--move-column`) and horizontal scroll only touch windows that are in the scroll
column tree. A window reaches the tree through `sync_window_membership`, gated on
`layout_admitted` = `managed()` && opening phase ∈ {Admitted, Opening}. A
*server-held* window — one WindowServer's table lists but Accessibility does not
(a gate-hosted app's window) — failed `managed()` twice: it carries
WindowServer's generic `AXUnknown` subrole (not `AXStandardWindow`), and
`add_window` floats out anything reporting `can_resize=false`, which a server-held
window does (WindowServer places it, never resizes it). So it was never adopted,
and every column/scroll op returned "operation requires a scrolling column".

**Fix (committed).** `managed()` now treats a server-held window as managed, and
`add_window` no longer floats one for `can_resize=false`. The column honours its
native width (WindowServer positions it; the layout does not resize it). Unit
tests cover managed-and-not-floated, adoption into the tree on a switch to
scroll, and an ordinary fixed-size window still floating. `task test` green (567).

**Two live blockers remain, both outside that fix:**

1. **Admitting AX-visible hosted windows needs the Dock scripting addition, which
   needs a SIP/debugging config this VM lacks.** When the gate hosts an app whose
   windows Accessibility *can* see (the interpose test app, subrole
   `AXStandardWindow`), they are not server-held; they go through the normal
   opening path, and `stage_opening` fails with "Dock scripting addition is not
   loaded; use --load-sa". `shoji --load-sa` then fails: "cannot obtain Dock task
   port (5); injection requires the documented SIP/debugging configuration". So
   these windows never reach Admitted and never tile — an environment blocker,
   not a code one. Loading the SA (configuring SIP/debugging on the test VM) is
   the key to live-verifying tiled scroll of hosted apps.

2. **A server-held window in the tree would still be fought by frame
   re-adoption.** `ws_client.odin` (~L1092): when the gate reports a server-held
   window PLACED/SHAPED, the daemon sets `held.frame` to the *app's own* frame.
   That overrides a tiled position the scroll layout computed. For the server-held
   path to scroll, the tiled position must win while the daemon owns the window
   (adopt the app frame only when the window is floating, not tiled). Not yet
   changed — it cannot be live-verified until a server-held window can be produced
   on demand and blocker 1 or an equivalent hosting path is available.

The relay/mirror side is already proven (a daemon `--move` moves the hosted
copy); what is left is getting hosted windows *tiled* so scroll drives many at
once, which is now one code change plus the SIP/Dock-SA environment.

## Live: real app windows scroll as a Niri column strip [26B123, 2026-11-20]

With the server-held tiling fix in and the Dock scripting addition loaded, the
daemon tiles and horizontally scrolls real app windows as a Niri strip —
demonstrated live, on screen.

The earlier `--load-sa` failure ("cannot obtain Dock task port (5)") was not a
SIP problem (SIP is disabled on the VM); it was privilege. `task_for_pid` on
Dock needs root. Run as root — `sudo <granted-path>/shoji --load-sa` under the
NOPASSWD rule — it injects, "Dock loaded the payload", and
`/tmp/shoji-sa_<uid>.socket` appears. An earlier run that ran `--load-sa` as the
desktop user failed for exactly this reason.

With the SA loaded, admission (`stage_opening`) succeeds, so hosted-intent
windows reach Admitted and `sync_window_membership` adopts them. Nine fixture
windows tiled into **nine columns** (`col dist {2..10: 1}`); focusing across them
drove the daemon's scroll camera `740 → 4100 → 8580`, and each focused column's
frame sat on screen (x 0 / 1120) while the rest scrolled off. Set to fixed
`--column-width abs:520` and run without the compositor host surface, the real
windows are directly visible as a side-by-side column strip, and the strip pans
as focus moves west/east — Niri's scrollable tiling, on real macOS windows.

Caveats / still open:
- The **copy-hosting compositor layer** (suppress real windows, composite copies
  on the relay's host surface) did **not** fire in the integrated scroll run
  (`host_layer: 0`): the interpose fixtures connected to the real WindowServer
  (AX-visible, not server-held), so the relay hosted nothing and its opaque
  level-19 surface merely covered the real strip. The move→copy hosting was
  proven earlier for server-held windows; wiring it into the scroll run (ensuring
  the relay claims the service before the apps look it up) is the remaining
  compositor plumbing.
- Scroll here was driven by focus changes, not continuous scroll-wheel input
  (the input tap exists but was not exercised), and animation smoothness, width
  policy for hosted copies, and click-to-focus-column are still open.

## Unified: hosted copies that tile and scroll together (2026-11-20)

The caveat above — hosting that did not fire in the scroll run — is closed. With
the compositor supervised (`SHOJI_COMPOSITOR=1`, host surface at level 19) and
the interpose fixtures connected to the relay, nine hosted windows launched into
a scroll space now **auto-tile into nine columns** on the relay's host surface
(`host_layer` active, `distinct cols: 9`), and focusing across them drives the
scroll camera (0 → 360) — hosted copies, tiled, scrolling, with no manual layout
toggle. App-position hosting and the daemon's Niri scroll finally coincide.

What was blocking it was ownership, in two places, both resolved behind a new
`Manager.compositor_hosting` flag (set when the daemon supervises the relay):

1. **Open-conceal took ownership the relay already held.** `opening_conceal`
   verifies the window's surface owner PID equals the app's PID before taking the
   window over to animate the open. A hosted window's surface is owned by the
   relay, so the check returned "opening window ownership is unavailable" and
   `stage_opening` deferred the window forever — it never entered the tree. When
   `compositor_hosting`, the daemon skips its conceal (the relay composites the
   window); the reveal path no-ops cleanly because no guard was created.

2. **Native prepare waited on a guard that would never exist.** With the conceal
   skipped there is no `Opening_Guard`, so `opening_native_prepare` returned
   not-ready on every tick and discovery never admitted the window. Only a
   float→scroll toggle, which re-adopts settled managed windows through
   `set_layout`, tiled them. When `compositor_hosting` and no guard, prepare
   accepts the window's seed at once and places it at its final frame (the
   half-size grow-in is skipped, as for a window joining a tab stack), so
   discovery admits and tiles it directly.

A third change keeps a tiled server-held window from fighting its own layout:
in the gate PLACED/SHAPED handler the daemon now takes only the app's *size*
from the report and keeps the laid-out x/y, because the scroll layout owns a
tiled window's position; a floating window (or one in a float space) still takes
the whole frame.

Still open (polish, not architecture): hosted-copy width policy, continuous
scroll-wheel input and click-to-focus-column (the daemon code exists and needs
live exercise rather than new design), and a multi-space / real-application soak.

## Full-range strip scroll: the camera follows the focused column (2026-11-20)

The strip-scroll proof above held only near the origin. Panning the hosted strip
any real distance blanked the display: the daemon wrote the camera control file
as a raw `x y` scroll offset from its own scroll model, but in strip mode the
relay lays its own column strip in its own coordinates, so a non-zero offset
translated every copy off-screen. At offset zero the two systems coincided, which
is why the first screenshots looked right and `col 4` / `col 8` came back empty.

The relay's control protocol already understood `col N` — centre strip column N
in the relay's coordinates (`host_focus_column` → `focus_camera_x`). The fix is
to drive the camera that way in strip mode: `compositor_focus_column` returns the
0-based index of the focused window's column on the visible scroll space (the
order the relay strips in), and `compositor_camera_tick` writes `col N` instead
of the offset when `SHOJI_DISPLAY_STRIP` is set. App-position (1:1) mode keeps the
raw offset, correct there because copy coordinates equal window coordinates.

Live (nine hosted fixtures): focusing column 0, 4 and 8 now centres each column
with its neighbours on either side, the whole way across the strip — no blanking.
This is the scrollable-strip Niri model end to end: windows auto-tile on launch,
the relay composites copies, and the camera tracks the focused column across the
full strip. Column width here is the daemon's default (~half width); narrower
Niri-style columns are `scroll_default_column_width` / per-column width, config
not code.

Remaining for the full experience:
- **Continuous touchpad/wheel scroll** uses the same `scroll_gesture_pan` → camera
  path, through an active `kCGSessionEventTap`. It is wired and enabled with
  `scroll_gestures on`, but posting synthetic HID events to prove it needs the
  injector to hold Accessibility, which an unsigned test binary on the VM does
  not — so it is proven by the focus-driven camera, not yet by injected input.
- **App-position (1:1) mode** blanks a hosted copy once the daemon scrolls its
  real window off-screen, because WindowServer stops rendering an off-screen
  window's surface. Keeping those windows rendering is a private-WindowServer-API
  question that belongs in spelunker, not here; strip mode sidesteps it by never
  depending on the real window's on-screen position.
