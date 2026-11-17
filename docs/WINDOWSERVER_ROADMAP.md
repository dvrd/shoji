# WindowServer roadmap: Niri capabilities → mechanisms

Mapped 2026-11-06 from the 26A434 VM model; rebased 2026-11-07 on the
supported build, 26B123 (physical M1 Max), where the gate now runs in
production through `shoji --ws-attach`. Gated op numbers match the 26B123 table
(`src/payloads/windowserver/gate_expected.odin`); server-internal addresses
quoted below are from 26A434 and differ on 26B123.

- Niri reference: v26.04, commit `8ed0da44d974c32c6877d2f4630c314da0717ecb`.
  The wiki page list and headings were fetched at that commit.
- WindowServer models: `artifacts/macos_versions/<build>/model/` (local,
  produced by `spelunker port build`, from the separate spelunker project).

The A–D plan that was carried out covered atomic moves (C1), focus receipts (C2),
Space placement (C3) and an adapter (C4). It did not map the rest of Niri. This
document maps it.

## Evidence labels

- **[live]**: observed on a running system, with an artifact path or commit.
- **[static]**: inferred from the decoded table, a disassembly or a symbol name.
  These are unverified hypotheses about behavior.
- **[doc]**: taken from a Niri wiki page or from Shoji's own docs and code.

## What exists today

### WindowServer gate

- **Gated ops:** the table seam holds 19 ops. The original 14 were
  live-checked; 0x05, 0x0e, 0x0f, 0x2f and 0x45 were added 2026-11-08
  and are not live-checked.
  - Ordering: 0x01, 0x03, 0x06
  - Shape and clip: 0x05, 0x0b, 0x2f
  - Presentation: 0x0e system alpha, 0x0f transform, 0x45 event shape
  - Spaces: 0x18, 0x19, 0x21, 0x22, 0x2a
  - Surfaces: 0x33–0x36
  - Geometry: 0x41

  Source: `GATED_OPS` in `src/windowserver/gate/mach.odin`.
  Install-time checks cover all 139 handlers (`gate_expected.odin`).
- **What "gated" means:** the op can be *held and released*. Shoji cannot
  *issue* any of these ops through the gate.
- **The only effect Shoji can issue is moving a window.** It does this through
  server-internal helpers: lookup, bounds and move at `0x1873e91c8`,
  `0x18732e534` and `0x187333594` (`src/payloads/windowserver/placement.odin`).
- **Gate commands:**
  - `Hello`, `Arm`, `Release`, `Status`, `Dump`
  - `ArmPlace`, `PlacementStatus`
  - `LayoutBegin`, `LayoutAdd`, `LayoutArm`, `LayoutStatus`
  - `Watch`, `WatchStatus`
  - `SpacePlace`, `SpaceApply`

  Source: `Gate_Command` in `src/windowserver/gate/mach.odin`.
- **Batch limits:** one layout submit holds at most 72 moves (`LAYOUT_LIMIT`
  in `src/windowserver/gate/layout.odin`): 32 windows plus owned focus-ring
  and tab-indicator surfaces. A payload that predates Capabilities still
  caps a submit at 8. Scroll-camera frames use the batch; size changes stay
  per window. Unanimated move-only relayouts still go through
  `layout_batch_eligible` in `src/manager.odin`.
- **Holds serialize all of WindowServer [live]:** every client's transactions
  wait while one op is held. Holds must therefore last about one frame
  (B2, `f2533af`).

### Dock payload

The Dock payload can act on foreign windows from Dock's connection. Its opcodes
are:

- **Windows:** `Window_Opacity`, `Window_Opacity_Fade`, `Window_Layer`,
  `Window_Sticky`, `Window_Shadow`, `Window_Focus`, `Window_Scale`,
  `Window_Order`, `Window_Order_In`
- **Proxies:** `Proxy_In`, `Proxy_Out`
- **Spaces:** focus, create, destroy and move, plus
  `Window_To_Space_Transaction`

Source: `src/dock/protocol.odin:6`.

### Connection ownership [live]

Shoji's own connection cannot change foreign windows. Anything aimed at a
foreign window must be issued from Dock's connection or by payload code inside
WindowServer. Evidence: a managed-space move probe (26A434 VM, 2026-11-05) and
`~/dev/tools/compositor-probe` (24G84: an ordinary controller's foreign clip had
no effect).

## Non-transaction paths

| Channel | Path | Status |
| --- | --- | --- |
| Ordering | `__XOrderWindow` → `CGXOrderWindowListSpaceSwitchOptions`, held by the inline hook | [live] gated |
| Geometry (move) | Server move helper `0x187333594`. There is no `SetWindowBounds` op. | [live] used by placement and layout |
| Geometry (size) | No WindowServer op found. Size comes from the client's buffer. 0x12/0x13 `LockedBounds` only constrain it. | [static] |
| Spaces | `SLSMoveWindowsToManagedSpace` skips the table | [live, 26A434] |
| Input shape | Event-shape ops 0x45/0x46, resize shape 0x64, touch shapes 0x43/0x44/0x65 | [static] ops exist |
| Hit-testing and event dispatch | Not mapped. 0x2c `SetEventCapture` and 0x2d `DeferWindowMoveEvents` exist. | [static] unknown |
| Transform | Op 0x0f, op 0x10 (3D), op 0x11 (warp). Also direct `SLSSetWindowTransform`: Dock payload (`src/payloads/dock/payload.odin`) and owned surfaces (`src/present.odin`). | [live] owned and Dock 
| Shadow | 0x48, 0x71, 0x49, 0x53 | [static] |
| Corner mask and radius | 0x4a; 0x69–0x6f | [static] |
| Frame sync | `SLSDisableUpdate`/`SLSReenableUpdate` on Shoji's connection only (`src/session.odin`). The four commit endpoints include `sls_transaction_commit_ca`. No vsync or frame-cl
| Capture | `SLSHWCaptureWindowList` (`src/present.odin`) | [live] |

## Classification

| Code | Meaning |
| --- | --- |
| **COV** | Covered now: Shoji has a working route. It may be partial, as noted. |
| **GATE** | The op exists in the decoded table, but there is no Shoji command that issues it. To issue it for a foreign window, Shoji needs a Dock-connection transaction or a payload-side helper. Some rows need a new ga
| **NEW** | Needs a new hook or op family: no table op covers it, or the path has not been mapped. |
| **ALT** | Needs a route other than WindowServer: AX, event tap, ScreenCaptureKit, Shoji-owned windows, or the Dock process. |
| **NF** | Not feasible on macOS as far as current evidence shows. |
| **OOS** | Intentionally out of scope. |

Niri mechanisms used in the table: clip, transform, alpha, input region, frame
sync, offscreen render, capture, protocol. "Protocol" means Wayland client state.

## Capability map

### Layout and interaction ([NIRI_PARITY.md](NIRI_PARITY.md))

| # | Niri capability | Niri mechanism | macOS route | Class |
| --- | --- | --- | --- | --- |
| 1 | C01–C07: columns, camera, focus controls, gesture release, sizing, membership, pointer policy | Layout and protocol | AX plus layout logic [doc] | COV |
| 2 | P01: native sizing constraints | Protocol (configure/ack) | AX size negotiation [doc]. Op 0x12 `SetWindowLockedBounds` might stop apps fighting the layout [static]. | ALT |
| 3 | P02: coordinated resize and neighbor motion | Transform plus frame sync | Op 0x0f scales in-flight windows. Surface ops 0x33/0x35 (already gated) could hold the new size until the client binds it. Needs a per-frame
| 4 | P03: focus and camera edge cases | Layout | Logic, plus C2 receipts [live `receipt-20261105`] | COV (partial) |
| 5 | P04: focus ring | Compositor-drawn | Shoji-owned surfaces [live]. Staying aligned during motion depends on E2. | COV (partial) |
| 6 | P05: parent-aware dialogs and floating layer | Z-order and transient parent | 0x06 level (gated); 0x0c/0x0d sublevel; 0x59–0x5b ordering groups; 0x55–0x57 movement groups so children follow the parent [static]. Doc
| 7 | P06: fullscreen and maximize semantics | Protocol | AX `AXFullScreen` and zoom, plus layout [doc] | ALT |
| 8 | P07: measured responsiveness | Capture | ScreenCaptureKit and a frame analyzer [live `layout-frame-20261104`, harness removed; see Git history] | ALT |
| 9 | B01: viewport clipping and off-screen input exclusion | Clip plus input region | 0x2f `SetWindowClipShape`, 0x05 `GlobalClipShape`, 0x0b (gated), 0x45/0x46 `EventShape` [static]. An ordinary-controller clip failed 
| 10 | B02: inactive-tab concealment | Alpha plus input region | 0x03 alpha (gated), 0x0e system alpha, 0x45 empty event shape, or 0x01 order-out [static] | GATE |
| 11 | B03: coherent presentation and frame clock | Frame sync (redraw loop) | No frame-clock or vsync hook. The batch skips animation. The `sls_transaction_commit_ca` link has not been mapped. [static] | NEW |
| 12 | W01: drag to pan and drag to switch | Input | Event tap on modifier plus middle button | ALT |
| 13 | W02: interactive rearrangement with insertion hints | Input plus owned overlay | Event tap and owned hint [doc]. 0x67 `MoveWindowForServerSideDrag` and 0x7f `DragWindowRelativeToMouse` could intercept native drags
| 14 | W03: drag-and-drop edge scroll and hold-to-activate (also `dnd-edge-*` gestures) | Input | Observe pasteboard drags with an event tap | ALT |
| 15 | W04: tab controls | Owned UI | Indicators exist [doc]. Full concealment depends on #10. | COV (partial) |
| 16 | W05: dynamic workspaces, named workspaces, `empty-workspace-above-first` | Offscreen and hide | Native route: 0x18/0x19/0x21/0x22/0x2a (gated), 0x27, 0x28, 0x79 [static]; Dock create and destroy [doc]. Logical rou
| 17 | W06: workspace navigation and vertical switch animation | Transform | 0x1c `SetSpaceTransform`, 0x20 `SetSpaceAlpha`, 0x2b `SetManagedDisplayIsAnimating`. None are gated or issued. [static] | GATE |
| 18 | W07: overview (zoom, backdrop, workspace shadow) | Transform, offscreen render, input mapping | 0x0f per window or 0x1c per Space [static]. Dock `Window_Scale` (direct SLS call) [doc]. Capture fallback via SCK or 
| 19 | W08: overview rearrangement | Same as #18 plus Spaces | Depends on #16 and #18 | GATE |
| 20 | W09: unmodified 3- and 4-finger gestures | Input (libinput) | Dock gesture handlers or MultitouchSupport. 0x2c `SetEventCapture` has unknown semantics [static]. | ALT |
| 21 | W10: per-monitor ownership and hotplug | Output management | 0x89–0x8b `SynchronousDisplayReconfig` could hold a reconfiguration until Shoji has re-laid out; 0x42; 0x85 [static] | GATE |
| 22 | V01: double-click edge resize shortcuts | Input | Event tap | ALT |
| 23 | V02: border, gradients, insert hint, tab indicator styling | Compositor-drawn | Shoji-owned surfaces. Gradients and draw-border-with-background are missing. | ALT |
| 24 | V03: rules, IPC event stream, automation | Config and IPC | Shoji rules, signals and IPC [doc]. Expressiveness not yet audited. | COV (partial) |
| 25 | V04: overview touchscreen interaction | Touch | No touchscreen on Mac | OOS |

### Animations (Configuration: Animations)

| # | Niri capability | Niri mechanism | macOS route | Class |
| --- | --- | --- | --- | --- |
| 26 | `window-open` | Transform plus alpha on the first frame | The ordering hook already holds a window's first show [live]. Add 0x0f and 0x03 from the Dock connection in the same held commit. [static] | GATE |
| 27 | `window-close` | Keep the last buffer as a snapshot | Needs a hold point before the backing is released. Window destroy is not hooked. 0x09 `ReleasesBackingOnOrderOut` is related [static]. | NEW |
| 28 | `horizontal-view-movement`, `window-movement` | Frame-synced transforms | Scroll-camera frames use one `LayoutSubmit` (72 items, including the focus ring and tab indicators). Size animation stays per window. No frame clock yet (F1). | GATE |
| 29 | `window-resize` | Snapshot crossfade plus shader | Owned proxy and resize-fade content blend [doc] | COV (approximation) |
| 30 | Synchronized animations (wait for the client's commit) | Wayland transactions | Hold geometry until surface bind 0x33/0x35 (both gated). Needs a window↔surface link and a command. [static] | GATE |
| 31 | `custom-shader` (open, close, resize) | GLSL on live buffers | Live: none. Proxy-only with Metal. 0x11 `SetWindowWarp` gives mesh distortion only [static]. | NF |
| 32 | Config notification, exit confirmation, screenshot UI, hotkey overlay, recent-windows close | Compositor UI | Shoji-owned windows | ALT |

### Layout config (Configuration: Layout)

| # | Niri capability | Niri mechanism | macOS route | Class |
| --- | --- | --- | --- | --- |
| 33 | Gaps, struts, centering, presets, default column display, fractional layout | Layout | Logic [doc] | COV |
| 34 | `background-color` and `backdrop-color` (workspace and output) | Compositor-drawn | Owned desktop-level window | ALT |
| 35 | `shadow` (layout and per-rule) | Compositor-drawn | 0x48 `SetWindowShadowProperties`, 0x71 system shadow, 0x49, 0x53 [static]. Dock `Window_Shadow` is on/off only [doc]. | GATE |

### Window rules (Configuration: Window Rules)

| # | Niri capability | Niri mechanism | macOS route | Class |
| --- | --- | --- | --- | --- |
| 36 | Matching: title, app-id, is-active, is-focused, is-active-in-column, is-floating, at-startup | Protocol | AX and NSWorkspace [doc] | COV |
| 37 | `is-urgent` | Protocol (xdg-activation) | Dock tile attention state, through the Dock payload or AX. Unverified. | ALT |
| 38 | `is-window-cast-target` and indicating screencast windows | Capture-session state | No capture-session observer. Semantics of 0x7c/0x7d `CaptureGroup` unknown [static]. | NEW |
| 39 | Opening properties: open-on-output/workspace, open-maximized(-to-edges), open-fullscreen, open-floating, open-focused, default width and height, size overrides, `default-floating-position` | Layout and protocol | 
| 40 | `opacity` | Alpha | Dock `Window_Opacity`; `active_window_opacity` and `normal_window_opacity` settings [doc] | COV |
| 41 | `geometry-corner-radius` | Clip | 0x69–0x6f corner radius and radii, 0x6b system radius, 0x4a corner mask [static] | GATE |
| 42 | `clip-to-geometry` | Clip | 0x2f plus the radius ops; shares #9 | GATE |
| 43 | `block-out-from` (screencast and screen-capture) | Capture | Candidates: 0x08 `SetWindowProperty` and 0x76 `SetWindowTags` for a sharing bit [static]. Unverified. | GATE |
| 44 | `background-effect` (blur and xray) and global `blur` | Offscreen render | Owned backdrop window. 0x86 `ContentBlurRadius` blurs the window's own content, not what is behind it [static]. | ALT |
| 45 | `variable-refresh-rate` | Output | ProMotion is system-managed. No per-window control is known. | NF |
| 46 | `scroll-factor` | Input | Event-tap scaling | ALT |
| 47 | `tiled-state` | Protocol | AppKit has no "tiled" state. Radius and shadow could approximate it (#35, #41). | NF |
| 48 | `baba-is-float` | Transform | Novelty | OOS |
| 49 | `popups` (apply rules to popups) | Surface tree | Find child windows, then apply 0x03 or 0x69; 0x59 ordering groups [static] | GATE |
| 50 | `draw-border-with-background` | Compositor-drawn | Owned surfaces | ALT |

### Other pages

| # | Niri capability | Niri mechanism | macOS route | Class |
| --- | --- | --- | --- | --- |
| 51 | Layer-shell components and layer rules | Layer-shell | Third-party macOS apps; `external_bar` reserves space for a bar [doc] | OOS |
| 52 | Outputs: mode, modeline, scale, transform, position, off | DRM | Handled by System Settings | OOS |
| 53 | `hot-corners` (outputs and gestures) | Input | Event tap. Conflicts with macOS hot corners. | ALT |
| 54 | Per-output layout overrides, `focus-at-startup` | Layout | Logic | ALT |
| 55 | `focus-follows-mouse`, `warp-mouse-to-focus`, `workspace-auto-back-and-forth`, mod key | Input | `focus_follows_mouse` and `mouse_follows_focus` exist [doc]. Back-and-forth not audited. | COV (partial) |
| 56 | Key bindings and hotkey overlay | Input | Hammerspoon, by design | OOS |
| 57 | Cursor `hide-when-typing` and `hide-after-inactive-ms` | Cursor plane | A private SLS connection property, not the payload [static] | ALT |
| 58 | Screenshots (UI, window, screen, path) | Capture | ScreenCaptureKit | ALT |
| 59 | Dynamic screencast target | Capture | ScreenCaptureKit plus a virtual camera or display extension | ALT |
| 60 | Windowed (fake) fullscreen | Protocol | No way to tell an app it is fullscreen while tiled | NF |
| 61 | Screen mirroring | Output | Native macOS feature | OOS |
| 62 | Recent-windows switcher with previews | Capture plus owned UI | Owned window plus `SLSHWCaptureWindowList` or ScreenCaptureKit | ALT |
| 63 | IPC event stream | IPC | Shoji IPC and signals [doc] | COV (partial) |
| 64 | Switch events (lid, tablet mode) | libinput | IOKit notifications | ALT |
| 65 | Keyboard layout and repeat, Num Lock, clipboard primary, `prefer-no-csd`, Xwayland, Nvidia, systemd, power key | System | Belongs to the system | OOS |
| 66 | Accessibility of compositor UI | AT-SPI | AX on Shoji-owned UI | ALT |

**Counts (66 rows):** COV 12, GATE 17, NEW 3, ALT 23, NF 4, OOS 7.

## Top gaps by Niri-experience value

1. **Per-frame motion batch (#3, #28, #11).** Smoothness is the main complaint
   in user acceptance. The gate applies a camera frame in one `LayoutSubmit`
   (E2, unit tests). Measuring commit-to-present against the display link is F1.
2. **Foreign clip, alpha and event shape (#9, #10, #42).** These decide whether
   a viewport strip is clean, whether tabs are truly hidden, and whether
   off-screen windows can receive clicks. `PresentApply` can hold the ops.
   Dock `Window_Present` issues system alpha, event shape, transform and global
   clip in one transaction (unit tests; not live-checked). Shape 0x0b is held
   and still has no issuer. Viewport clipping is E4 and is not live-checked.
3. **Transform op (#17, #18, #26).** Unlocks the overview, vertical workspace
   slides and the open animation. Whether input maps through a transform is
   unknown.
4. **Frame clock and synchronized resize (#11, #30).** Niri commits frames on
   vsync and waits for clients. Shoji's camera tick already runs on the
   display link (E2 submits inside that pulse). F1 records the tick against
   the link target. `commit_ca` was not found. Surface-bind correlation is
   unused.
5. **Window-close snapshot (#27).** No hold point before teardown has been
   mapped.

## Proposed phases

The tables follow the style of `PLAN.md` (in git history). Phases are ordered by
Niri-experience value. Each command must:
- be exact-build gated;
- fail open on its deadline;
- be journaled for restoration;
- degrade per feature, as C4 does.

**Prerequisite:** port and verify each target build with
`spelunker port build`. Ops and offsets must not be carried across
builds.

### Phase E: presentation primitives

| # | Task | Acceptance |
| --- | --- | --- |
| E1 | **Done 2026-11-08 (unit tests; no live WindowServer run).** `Capabilities` appends this build's SkyLight UUID and `GATED_OPS`. A trailer that does not match turns gate features off. A reply of exactly `GATE_MSG_SIZE` still honors the feature bit and the item limit. Dock capabilities stay a separate handshake. | A foreign UUID or op set leaves layout features off. An older payload without the trailer keeps working. |
| E2 | **Done 2026-11-08 (unit tests; no live frame capture).** One held camera frame sends window moves, focus-ring bars and tab indicators in one `LayoutSubmit`, placed from the layout frame. `LAYOUT_LIMIT` is 72. Size changes stay per window. The hold budget stays 8000 µs. Frame-clock alignment is F1. | A held camera tick does not submit until that frame's ring and indicators are queued. A payload that rejects the combined submit still batches the windows. |
| E3 | **Partial 2026-11-08 (unit tests; no live WindowServer or Dock run).** `PresentApply` holds 0x03, 0x05, 0x0b, 0x0e, 0x0f, 0x2f and 0x45. Dock `Window_Present` issues system alpha (0x0e), event shape (0x45) and transform (0x0f) in one transaction, and restores them when the client exits. Shape (0x0b) is held but not issued. Global clip (0x05) is issued by E4. A Dock restart drops the restore map. | A payload without `GATE_FEATURE_PRESENT` still sends the Dock transaction. The daemon releases the hold when that send returns. |
| E4 | **Partial 2026-11-08 (unit tests; no live WindowServer or Dock run).** `SLSTransactionSetWindowGlobalClipShape` is present and its prologue matches event shape on 26B123, so the Dock transaction sets it with the same region as the event shape. The parked frame's intersection with the viewport is that region. `scroll_park_frame` stays. B01 is not checked. | One display and two physical displays still need a live pass. A wrong ABI can crash Dock; tests never send the call. |
| E5 | **Journal done 2026-11-08 (unit tests; no live Dock restart).** The payload writes `{window, owner, client}` and a boot id to `/tmp/shoji-concealed_<uid>.json`, reloads it on start, and bumps the boot id once per process. A new boot clears `conceal_refused`. A concealed tab that had a shadow loses that tag until reveal (unit tests). The payload resends alpha 0 and an empty event shape on the existing tick. Corners have no issuer. Dialogs are E6. Application reassertion is not live-proven. Shape 0x0b stays unissued. Global clip is E4. | After a Dock restart the payload still watches concealed windows. A same-boot rewrite does not retry a refused conceal. B02's visual checks remain open. |
| E6 | **Partial 2026-11-08 (unit tests; no live run).** An unmanaged window with an SLS parent id follows that parent's frame delta, including a held camera batch. Ordering-group and movement-group symbols are not called. | Sheets, modals and popovers follow their owner during E2 motion and are never hidden behi |

### Phase F: synchronization

| # | Task | Acceptance |
| --- | --- | --- |
| F1 | **Partial 2026-11-08 (unit tests; no live capture).** The clock is the existing display link. E2 already submits on that pulse. `sls_transaction_commit_ca` and `SLSTransactionCommitCA` are absent. `SLSTransactionCommitUsingMethod` is unresolved and is not called. A `frame-latency` trace records `CACurrentMediaTime` against the link target after the tick. No latency budget is claimed. | The trace is the measurement. No live budget. |
| F2 | **Synchronized resize.** Link each window to its surface. Hold the geometry ops until 0x33/0x35 binds the new size, with a bounded timeout. | During a resize spring, no captured frame shows content mismatched with
| F3 | **Open and close animations.** Open: hold the first show, then apply transform and alpha. Close: find a hold point before backing release, which is new, and snapshot into a proxy there. | No first-frame flash on o

### Phase G: workspaces and overview

| # | Task | Acceptance |
| --- | --- | --- |
| G1 | **Dynamic workspaces.** Choose logical workspaces (hidden via E5) or native Spaces (0x18/0x19/0x21/0x22/0x2a). Animate vertical switches with 0x1c/0x20. | Checklist W05 and W06 pass. Native Spaces state survives a
| G2 | **Overview.** Live transforms via 0x0f or 0x1c, with a capture-thumbnail fallback. Input either maps through the transform or goes through an owned proxy. | Checklist W07 and W08 pass. Whether input lines up with 
| G3 | **Display reconfiguration.** Use 0x89–0x8b so Shoji re-lays out before the change is presented. | Checklist W10 passes with physical hotplug. |

### Phase H: polish and privacy

| # | Task | Acceptance |
| --- | --- | --- |
| H1 | Corner radius, `clip-to-geometry` and shadow parameters (0x69–0x6f, 0x4a, 0x48, 0x71) | Rule changes apply live and restore on exit. |
| H2 | Block-out-from-capture (investigate 0x08/0x76). Detect cast targets (new). | A capture shows the blocked window as black or excluded. Otherwise record a negative result. |
| H3 | Recent-windows switcher and screenshot UI with owned windows and capture | Feature parity checks are documented. |

### Phase I: display ownership (hosted-context compositor)

This phase is a different axis from E–H. E–H make the running WindowServer do
Shoji's bidding through the gate and the Dock payload. Phase I is Shoji
compositing foreign window content itself, in a window tree it owns, so motion,
transform, filter and order run on live app pixels instead of being asked of
WindowServer one op at a time. Research: `docs/research/display-*.md`.
Prototype: `src/display/` (the `shoji display` entry, `serve_cli`; service
`com.shoji.display`). Build basis: 26B123 host and 26A434 guest, both with
`kern.bootargs` empty.

**Two routes, one feasible.** Owning a screen can mean either hosting foreign
content in windows the running WindowServer still composites, or replacing the
process that presents to the display. Only the first is feasible on current
evidence.

What the research established:

- **Hosting a foreign context needs no privilege [live].** A second process put
  a `CALayerHost` with another app's `contextId` into a window it owns; the
  guest's live content appeared under the host's own transform and offset
  (26B123 host, green window at (20,20); repeated on 26A434). Any context, any
  transform or filter, in a layer tree Shoji owns.
- **Learning a foreign window's context id needs privilege [live].** The
  `display` entry proxies the session port and the window connection and reads
  wire `30264 SetWindowLayerContext` (window at byte `0x20`, context at byte
  `0x24`; `src/display/layer_context.odin`). `SLSGetWindowLayerContext`
  (`0x1829a9e44`) reads only the caller's own window and cannot name another
  process's context.
- **A live id draws; a dead id draws nothing [live, 26B123].** A hosted live
  wire id put the guest mark on screen (green field, black square). An id that
  was already dead, and `CARenderContextById` of a wire id the host process did
  not create, contributed no pixel.
- **The relay carries several apps at once [live, 26A434].** Three apps' windows
  showed in one host, placed and stacked as on the display, after merging each
  app's `SetProcessNotifyInterests` list (`src/display/interests.odin`) and
  giving each proxy port a no-senders lifecycle (`src/display/server.odin`).
  Apple's own apps do not relay: sandboxed apps fail `bootstrap_look_up` 1100;
  hardened platform binaries are killed with `EXC_GUARD` on their first
  `CA::Context::commit_transaction` (`docs/research/display-multi-app.md`).
- **Replacing the presenter is blocked [live/static].** `context_created`
  (`0x18e043970`) attaches a context as a display root only with
  `com.apple.QuartzCore.displayable-context`; self-granting it is SIGKILL'd by
  AMFI and the accepting boot-arg was not set. The external-update path does not
  check that flag, but `finish_update` returns nonzero and presents nothing: the
  side `IOMFBServer` display starts blanked, head 0, no framebuffer, and
  `setEnabled:`/`setBlanked:` and the software-renderer bit (`0x800` into
  display `+0x428`) do not allocate one. `CGDisplayCreateImage` copies window
  backing stores, so a covering white capture is the host window, not a present.
  WindowServer keeps the `com.apple.windowserver.active` receive right; no
  session took it (`docs/research/display-compositor-pipeline.md`, "Live guest
  26B123").

**Classification.** Hosted-context compositing is **ALT**: Shoji-owned windows
plus the privileged MIG proxy, no table op. Replacing the presenter (swap
present, a `CAWindowServerDisplay` root of Shoji's own) is **NF** on current
evidence; it is documented after the task table, not scheduled.

| # | Task | Acceptance |
| --- | --- | --- |
| I1 | **Done 2026-11-17 (live, 26B123 guest).** The relay forwarded the window path (`30264`, `NewConnectionPort`, transaction commits) but parsed 0 transactions, because the 26B123 transaction profile used wire id `40004`; the running build sends commits in `40002` (71× vs 0× over one window). Fixed `src/txn/transaction.odin` to `40002` (both builds; see `display-transaction-wire.md` correction). Session and `30264` addresses re-pinned on 26B123 (`display-session-messages.md`). Single window then hosted (geometry `260 758 440 292`, flags 15, `shown:1`); three rounds of three apps: `incomplete=0`, ports stable at 193, no abort, 25 windows hosted; `screencapture` shows a hosted copy inside the host window. | Met: apps' windows appear in the host, placed and stacked; 0 incomplete transactions; proxy port count stable across rounds; no abort. |
| I2 | **Done 2026-11-17 (live, 26B123 guest).** `HOST_FULL_DISPLAY` in `src/display/host.odin` makes the host a borderless window at the display bounds, scene scale 1.0, so each hosted window sits at its true position. It is pinned to the active Space (`collectionBehavior` canJoinAllSpaces\|stationary\|fullScreenNone, or a screen-sized borderless window is promoted to its own fullscreen Space and leaves the capture) and floats above ordinary windows (level 3, below Dock/menu bar). Verified: the host window is on-screen at `[0 0 2240 1260]` and hosts ≥2 app contexts at their layout positions. The relayed originals are still composited on top (they are forwarded to the real WindowServer); hiding them is I3. | Met: one Shoji window covers the display bounds and hosts ≥2 app contexts at their layout positions. |
| I3 | **Partial 2026-11-17 (live, 26B123 guest). I-a resolved.** Hosting duplicates each app: the WindowServer-composited original and Shoji's hosted copy. Finding: on 26B123 AppKit never uses `OrderWindow` (0x01); it shows a window with `OrderWindowGroupFrontConditionally` (0x5d), `SetWindowTags` (0x76) and `SetWindowAlpha` (0x03). The relay now zeroes forwarded `SetWindowAlpha` floats in place (`txn.transaction_hide_windows`, env `SHOJI_DISPLAY_SUPPRESS`, default off), which drops those windows to alpha 0 on the real WindowServer. **I-a answered: the original can be hidden without stopping its Core Animation context** — with the alpha at 0, `host_layer` placement and restacking keep arriving, so the hosted copy stays live. This hide is partial: it only reaches windows the app sets its own alpha on, and an alpha-0 window still takes clicks. Full coverage of *all* windows (not only those the app sets its own alpha on) is met the other way, by I6's opaque cover: the host surface raised above the app windows hides every original regardless of alpha, live-verified. The Dock conceal path's complete input-passing hide (system alpha 0x0e + empty event shape 0x45) was also shown reachable from the relay, but reveal-in-place through it is **NF** in this architecture (a relay crash severs the app's proxied connection — see I6). Visual proof (with I4's offset): the original at alpha 0 stays stationary while the on-screen window follows the hosted copy's Shoji-set position — the copy is what shows, the original is gone. | Met: the original is hidden (alpha 0 per-window, or the opaque cover for all windows) while its context keeps rendering (I-a), and the hosted copy is the visible pixels. Reveal-in-place is NF in the relay architecture (see I6); the cover model leaves no window hidden. |
| I4 | **Done 2026-11-17 (live, 26B123 guest) for the compositor axis.** `host_sync` mirrors the app's own placement from the wire table; it now adds a Shoji-owned translation (`host_offset_x/_y`, env `SHOJI_DISPLAY_OFFSET_X/_Y`) to each hosted `CALayerHost` frame. Proof run (suppression on, offset +600 x): the on-screen `Rich one` window moved to x≈840 while `wl` showed the original still at `[240 578]` at alpha 0 — i.e. the visible pixels are the hosted copy, placed where Shoji decides, and the suppressed original is stationary and invisible. This establishes the compositor capability: Shoji moves live foreign content independently of the app. Driving that translation/`CATransform3D` from the scroll/camera model, adding scale, and animating on the display link are **the motion workstream (Phase E2/F1), a different axis from owning the display** — not a compositor-acceptance gap. | Met: a Shoji-set translation moves live foreign content independently of the app's own placement. Camera-driven trajectory, scale and display-link animation belong to the E2/F1 motion work, not to establishing the compositor. |
| I5 | **Done, live-verified 2026-11-17.** Shoji's full-display surface would own every click, so it is made click-through (`setIgnoresMouseEvents:` in `src/display/host.odin`): input falls through to the windows below, where the real original — hidden under the opaque cover (I6) at its true position — is the hit target. Verified on the 26B123 guest with a click-logging fixture hosted and covered: a human click on the visible copy reached the hidden original (`CLICK view (154,110) screen-cocoa (654,510)` logged by the covered window). So input reaches the real window through the compositor surface. Remaining for a later pass: a copy moved by I4's offset needs its event shape moved to match (0x45, Dock path); keyboard/key-window and the transform case. | Met for the no-offset case: a click on the composited copy reaches the hidden original, live-verified. Open (later): offset event-shape routing, keyboard/key-window, transform. |
| I6 | **Done 2026-11-17 (core acceptance live-verified).** Fold the standalone `shoji display` entry into the service with the gate's guarantees. Of the four: **exact-build gated** — met by construction: the relay rewrites (hosts and suppresses) only on a build with a transaction profile (`txn_profile`), else it is a transparent proxy. **Fail-open on error** — met: `forward` always forwards; a parse error, an unsupported build or an unsupported app (I7) only skips the rewrite, never aborts the app. **No window left hidden without a replacement** — now coupled: `transaction_hide_windows` hides an original only when the wire table holds a Core Animation context for it (`window_hostable`), so Shoji never hides what it cannot show. **Crash-safe hide** — a second, live-demonstrated option: `SHOJI_DISPLAY_LEVEL` raises the opaque host above the app windows (e.g. 19, below the Dock), so the originals are covered unmodified rather than driven to alpha 0. On a `kill -9` of the relay the host window vanishes and the desktop returns clean — no window is left hidden and the app stays alive (verified 26B123). Because the relay also proxies each app's WindowServer connection, a relay crash tears those windows down regardless, so nothing is ever left stuck at alpha 0; a true *restore-in-place* (the app keeps its own direct connection, the Dock conceal path hides and its journal reveals) is the remaining daemon-side work. **Service lifecycle + per-feature status** — implemented 2026-11-17 (`src/compositor.odin`). The daemon supervises `shoji display` as a child: it spawns the relay, promotes it to *serving* past a readiness grace, counts crashes and respawns with backoff, escalates to *failed* on repeated crash-on-launch, and SIGTERMs it on daemon shutdown — reaped through the daemon's existing wait loop. Opt-in behind `SHOJI_COMPOSITOR` so the default daemon is unchanged, and the relay stays in its own process (its WindowServer-service interception isolated from the daemon's connection). `shoji service status` renders a `comp` row (serving/starting/restarting/failed, crash count, cause) from new `Health_JSON` fields. Enabled through the service CLI with `shoji service install|start --compositor`, which writes `SHOJI_COMPOSITOR` into the plist's `EnvironmentVariables` (a domain-level `launchctl setenv` does not reach an already-defined agent). Unit-tested (gate, state names, survivor promotion, crash→restart, escalation, disabled-inert, the plist env flag, and the status row; 552 tests). **Live-verified end to end on the 26B123 guest** (daemon signed `tech.shoji.window-manager.vm27`, bootstrapped into the GUI session with Accessibility): the daemon spawned the `shoji display` child, `shoji service status` showed `comp ● serving`, killing the child made the daemon respawn it back to serving, and a service stop (`bootout`) took the child down with it — the daemon ran trusted alongside the relay with no interference. The relay stop (SIGTERM) and crash (`kill -9`) paths both close the host and return a clean desktop with the app alive, so the compositor never leaves a window hidden. **Restore-in-place is not feasible in this architecture — resolved 2026-11-17 (live, 26B123).** The appeal was to make a compositor crash keep each app's *exact* windows rather than have the app recreate them. The mechanism looked ready: the Dock payload's `conceal_request` keys each conceal to the *socket peer's* pid (`peer_pid(fd)`) and `tick_concealed` reveals the window once that peer exits (`src/payloads/dock/payload.odin`), journaled. So an experiment made the relay the conceal client — it connected to the scripting addition and sent `Window_Conceal` for each hosted window, keyed by the relay pid. Hosting + conceal worked live (original hidden by system alpha 0 + empty event shape, copy shown). But on a `kill -9` of the relay the test app **died outright**: the relay *proxies* each app's WindowServer connection, so relay death severs it and takes the app's windows — here the whole process — down with it. The Dock's peer-pid reveal is then moot: there is nothing left to reveal. Restore-in-place needs the app to keep its own direct WindowServer connection, but learning a foreign window's context id *requires* the privileged proxy (established earlier in this phase), so the two are mutually exclusive. The experiment's code was removed per the repository convention once the finding was recorded (`docs/research/display-multi-app.md`). The crash-safe cover model already meets the acceptance (no window is ever left hidden), so nothing is owed. | Met and live-verified: supervised lifecycle (start/stop with the service), crash recovery with backoff, and a per-feature `comp` status row, all exercised in a running daemon on 26B123. Restore-in-place is **NF** in the relay architecture (a relay crash severs the app's proxied connection), live-proven and documented — the cover model already leaves no window hidden. |
| I7 | **Classifier in place 2026-11-17 (live, 26B123 guest).** `src/display/app_scope.odin` reads each app's code-signing status with `csops` and classifies it Open (neither platform nor hardened), Hardened (hardened runtime, third party) or Platform (Apple platform binary). Suppression is gated by `scope_supported` (a per-pid cache): **Open and Hardened apps are hosted and suppressed; only Apple platform binaries are left native** (they are killed by the port-array rule), and an app the kernel will not classify fails open to unsupported. Verified live: the adhoc `shoji-display-rich` (Open) and a hardened-runtime fixture (`CS_RUNTIME`) are both suppressed to alpha 0; a platform binary is excluded. I-c is resolved (hardened third-party apps survive the relay), so the set is everything except platform binaries. | Met: apps are classified by code signature; platform binaries are detected and left native without aborting; the supported set (Open + Hardened) is documented and live-verified. |

**Not pursued: replacing the presenter.** A Shoji-owned context cannot become a
`CAWindowServerDisplay` root without `com.apple.QuartzCore.displayable-context`,
which AMFI will not accept self-granted, and the external-update path on a side
display allocates no framebuffer and presents nothing (evidence above). This
stays NF until an accepted route to that entitlement, or a framebuffer the side
display will swap, is found. Shoji composites on top of the running
WindowServer; it does not replace it.

Open questions (live):

- **I-a. Answered 2026-11-17 (live, 26B123 guest): no.** Zeroing a forwarded
  window's `SetWindowAlpha` (0x03) drops it to alpha 0 on the real
  WindowServer, yet the app keeps committing — `host_layer` placement and
  z-order updates for that window keep arriving after the alpha hits 0. So
  hosting and suppression hold together. (The app's own alpha, 0x03, is the
  lever the relay can reach; the Dock path uses system alpha 0x0e + event shape
  0x45, which also passes input — I6.)
- **I-b. Mechanism in place, not yet live-verified on 26B123.** The host
  surface is click-through (`setIgnoresMouseEvents:`), so input falls through to
  the suppressed original, which keeps its event shape at alpha 0 (the Mail
  finding). A synthesized-click check on the guest is blocked by the missing
  `CGEventPost` TCC grant over ssh; a posted click is dropped even for a visible
  window with no relay. Needs a TCC grant in the guest, or the Dock event-shape
  path (I6), to confirm end to end. The offset/transform case needs the event
  shape moved with the copy regardless.
- **I-c. Answered 2026-11-17 (live, 26B123 guest): no.** A hardened-runtime
  fixture (adhoc + `CS_RUNTIME`, with the allow-dyld-env and
  disable-library-validation entitlements so the interpose still loads) was run
  through the relay. It stayed alive through the commit path with no `EXC_GUARD`
  and no crash report, and its windows hosted and then suppressed to alpha 0
  normally. So the out-of-line port-array rule kills only Apple platform
  binaries, not hardened third-party apps. The I7 supported set is widened to
  everything except platform binaries.
- **I-d.** With the originals suppressed, does `CGDisplayCreateImage` /
  ScreenCaptureKit capture Shoji's hosted composite correctly, for F1 frame
  measurement and for screenshots (H3)?

## Open questions that need live tests

1. Do Dock-connection *transactions* that set alpha, clip, event shape,
   transform or corner radius take effect on foreign windows on 26B123?
   **Partly answered 2026-11-07 (live, Mail):** system alpha 0 plus an empty
   event shape in one Dock transaction hides the window and lets clicks
   through; alpha alone leaves it catching clicks. Reveal (alpha 1, event
   shape = window rectangle) restores drawing and input in place. Clip,
   transform and corner radius are still open.
2. Does a 0x0f window transform also transform hit-testing?
3. Can holds of 2 ms or less at 120 Hz run continuously without visibly
   stalling other clients? WindowServer serializes globally while holding (B2).
4. Do apps reassert their own event shape or clip shape when they redraw?
5. Does the order-out path through the inline hook happen before the backing is
   released? This decides whether close snapshots are possible.
6. Do 0x33/0x35 surface binds line up with resize commits for apps backed by
   CoreAnimation (AppKit, Chrome, Ghostty)?
7. Do 0x08/0x76 control screen-capture exclusion?
8. Does 0x1c on the current Space animate a whole workspace without corrupting
   Mission Control or Dock state?
9. Does 0x7a `SetWindowIsActiveOffscreen` keep off-screen windows live for
   overview thumbnails?
10. Do op numbers and handlers survive the next macOS build? Check with
    `spelunker port diff` before reusing anything.

## Presentation signals

Research from 2026-10-28 (24G84), before the gate existed. It still bounds what
public APIs can confirm.

| Signal | What it means | Limit for Shoji |
| --- | --- | --- |
| `CADisplayLink.targetTimestamp` | Predicted time of the next display frame, for scheduling. | A deadline, not confirmation that a foreign app's AX move appeared. Shoji already paces to the display. |
| AX moved/resized notifications | An element's position changed; `kAXWindowMovedNotification` fires at the end of a move. | Not per-frame compositing acknowledgments; coalescing and latency vary per app. |
| `SLSGetWindowBounds` | Private bounds readback. | Can lag the model by a motion step; not displayed pixels. |
| `SCStreamFrameInfo.displayTime` | WindowServer display time of a captured frame (Mach time). | After-the-fact capture metadata; filtered capture can omit frames. Record raw value, frame status and timebase, and correlate clocks before computing latency. |
| `MTLDrawable.presentedTime` | Presentation time of a drawable the caller owns. | Only for Shoji-owned Metal drawables, not foreign windows. |

Yabai batches `SLSTransactionSetWindowTransform` on its own proxy windows and
commits them together. That shows coordinated proxy presentation, not a
verified ABI for transforming foreign windows or proof that input follows the
transform. Transaction grouping is not scanout atomicity without frame
evidence; the gate's ScreenCaptureKit measurements are that evidence for the
ordering channel.
