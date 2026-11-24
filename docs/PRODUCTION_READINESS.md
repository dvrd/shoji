# Production readiness

This checklist tracks the work needed before Shoji can be recommended for
reliable daily use by other people. A production release needs a defined set of
supported macOS versions, hardware, and features; it does not mean every Niri or
other window manager feature must be implemented. Items remain open until the
specified evidence exists. Historical test results are not a substitute for
revalidating the release candidate.

The daily-use target is macOS 27.2 (26B123) on Apple Silicon.
Some owned-window and Space checks have passed there; they do not establish
complete production readiness. See [Niri parity](NIRI_PARITY.md) for feature
status. Some historical notes contain stale paths or point to local, untracked
evidence; verify claims against the current source and preserve shareable release
evidence before closing an item.

## Status on 2026-11-24

The intended configuration is SIP disabled with both payloads loaded; it is
the primary acceptance target. Accessibility-only operation is the fallback
and has to degrade cleanly. Nothing below closes a checklist item: each run
was a single pass on one guest (VirtualBuddy, macOS 27.2 26B123, Apple
Silicon, SIP disabled), and the evidence is local under
`artifacts/acceptance/2026-11-24/`.

Passed on that guest, with the build under test deployed beside a prebuilt
fixture and run in the login session:

- `harness live windowserver --move-space`: gate attach, C1 swap, C2 focus and
  C4 Space move agree with WindowServer.
- Cold start: after a guest restart the payload injects into a fresh
  WindowServer and the Dock payload loads; WindowServer and Dock kept their
  process IDs through both.
- Kill switch: with `DISABLED` present on a fresh WindowServer,
  `--ws-attach` exits 3, nothing is injected, and the daemon keeps tiling
  through Accessibility with the cause in its log.
- `harness live desktop` and `harness live spaces --load-payload`.
- `harness live animation --reload-payload --dock-restart`: the payload
  restores a hidden window when its proxy is killed, a fresh process replays
  the journal, and the journal recovers the window after a Dock restart. The
  check reads the display, because no window query reports system alpha on
  26B123.
- `harness-fixture memory-check`: 6 live blocks of growth at 2,000, 4,000 and
  10,000 Dock polls, so nothing is retained per poll. Earlier failures on the
  guest were the nano allocator's accounting, not a leak.
- WindowServer killed with a daemon attached: it restarts without the
  payload, `--ws-report` says the status file was left by an earlier
  WindowServer, and `--ws-attach` injects into the new one, which keeps
  running. The session is logged out, as after any WindowServer exit.
- A 20-minute soak with the gate on: 15 cycles of four fixture windows
  opening and closing, alternating BSP and scroll, 14,267 commands with none
  failing. The daemon, WindowServer and Dock kept their process IDs and the
  gate was still serving at the end. Daemon ports (about 200), descriptors
  (23) and threads (6 to 8) did not grow. Its resident memory rose from
  138 MB to about 450 MB in the first 30 seconds and then stayed between
  375 and 485 MB; a `vmmap` taken two minutes in showed 74 MB of that
  dirty, the rest being mapped framework pages. One of 40
  window queries took 1.25 s against a median of 114 ms. WindowServer's
  resident memory rose from 178 MB to 232 MB over the run.
- Root-only enforcement: `--load-sa` and `--ws-attach` exit 3 from a copy the
  user can write, work from a root-owned copy under `/Library/Shoji` (gate
  acceptance passed eight runs in a row there), work again once root creates
  the development override, and ignore an override the user owns.
- Accepted sizes in BSP: a fixture window that settles 4 points shorter than
  its tile is reported at the height it has, on a Space that is on screen
  or not, and the gate acceptance passed four runs in a row. Before that change it passed or failed with the Dock's
  size at launch.

Open defects found by those runs:

- Builds are not yet reproducible. The link no longer records the names
  that changed on every build, and most builds of one commit are now
  byte-identical, but about one build in eight lays its functions out in a
  different order whatever the compiler's threading options. Until that is
  fixed in the compiler, tie an installed payload to a release through the
  archive's `SHA256SUMS` and the hash `--ws-report` prints.
- Intel is untested on hardware. Under Rosetta the injector self-test timed
  out or died inside Rosetta in two runs of ten, so translated runs now skip
  it; the rest of the Intel suite passed eight runs in a row.
- The release archive now carries `shoji-ws.dylib` with its hash in
  `SHA256SUMS`, but not `Shoji.app`. The service, notifications and the
  documented `--ws-attach` sudoers rule all use the app bundle, so an
  archive install cannot yet follow SIP.md as written.
- `task install` is untested on a Mac. Its script was run on the guest:
  it installs a root-owned `/Library/Shoji/Shoji.app` with the command
  symlinked from `/usr/local/bin`, both payload commands and a gate attach
  work from there with no override, a second install replaces the first,
  and uninstall removes both. A launchd service started from the installed
  copy, and whether Accessibility approval follows the app to its new
  place, have not been tried.
- Not yet exercised: sleep and wake, display changes, soaks longer than
  20 minutes or with real applications, and anything on a physical Mac at
  this revision.

Decided on 2026-11-24: Shoji states which macOS builds it supports and does
not set out to stop anyone running it elsewhere, so behaviour on other builds
is not an acceptance target and is not tested. The payloads still load only
on builds whose addresses they know.

## Release blockers

### Supported systems and safe defaults

- [ ] Publish a compatibility matrix naming exact macOS builds, architectures,
  supported features, and known limitations. Validate each advertised combination
  on real hardware or an appropriate VM; do not infer Intel support from Rosetta
  tests alone.
- [ ] Finish macOS 27 compatibility for the exact builds to be supported. Validate
  the normal release payload and loader, not only offline pattern matches or a
  diagnostic fixture: handshake, capabilities, each advertised Space operation,
  window effects, restart and recovery. Keep unsupported builds gated with clear
  errors. The existing 27.0.1 guest diagnostic is evidence for a specific
  operation, not full release acceptance.
- [ ] Test a clean SIP-enabled installation without an already-injected payload.
  Document precisely which features work without the payload and make unavailable
  operations report actionable errors. Keep injection and related system security
  changes explicitly optional.
- [ ] Define and verify defaults for layouts, gestures, animations and permissions;
  experimental features must remain opt-in until their acceptance tests pass.

### Installation, permissions and updates

- [ ] Test `task install` from a clean checkout on a fresh supported Mac: document
  and verify the Odin source revision, LLVM/build dependencies, Keychain setup,
  destination permissions, PATH, and failure messages. Test repeat installation
  and recovery from an interrupted or failed install.
- [ ] Test the Accessibility flow end to end with permission initially absent:
  correct executable is listed, settings open, countdown and wait/stop choices
  work, approval starts the service, and denial does not leave a restart loop.
  Include redirected/non-interactive use and an existing service pointing to a
  different binary. Verify update behavior preserves approval with the same
  signing identity and location.
- [ ] Make installation and updates safe for existing users: define how a service
  configured for an older path is migrated or retained, preserve configuration and
  optional payload settings, and verify rollback after a failed update. Test the
  loader and payload as a matching set.
- [ ] Provide a user-friendly release installation path that does not require a
  compiler, plus an uninstall procedure that removes only Shoji-owned files and
  the service. Decide how locally built and distributed releases retain stable
  signing identity across updates.
- [ ] Establish release signing, notarization, artifact integrity checks,
  provenance and a repeatable publishing process. Test a downloaded release on a
  clean Mac, including Gatekeeper, Accessibility, install, upgrade and uninstall.

### Stability and recovery

- [ ] Run long-duration interactive and idle soaks; record memory, CPU, event-loop
  latency, resource counts and recovery across repeated window and Space changes.
  Establish acceptable bounds and investigate growth or stalls rather than relying
  on the existing short memory measurements.
- [ ] Reproduce and resolve focus delays, freezes and rendering glitches under
  CPU/memory pressure and with slow or unresponsive applications. Measure input
  to visible response, and verify one slow AX or payload operation cannot stall
  unrelated window management indefinitely.
- [ ] Validate repeated opening, closing, focusing, resizing, dragging, floating,
  stacking and tab changes with real applications, including browser hover
  popups, system dialogs, native tabs and apps with unusual window behavior.
  Confirm focus rings follow the correct window and disappear promptly.
- [ ] Test sleep/wake, login/logout, daemon crash/restart, Dock restart, display
  connection changes, fullscreen, Mission Control and macOS updates. Verify
  windows remain usable, layouts reconcile correctly, and failures do not leave
  hidden, transparent, misplaced or inaccessible windows.
- [ ] Exercise crash and interrupted-animation recovery on real systems, including
  a missing/restarted Dock payload, permission revocation, failed restore and
  stale window IDs. Document the manual recovery procedure and the limits of
  recovery after WindowServer failure or power loss.
- [ ] Validate multi-display and multi-Space operation, including display hotplug,
  differing resolutions/scales, focus, moving windows, and rollback of partially
  failed Space moves. Preserve the user's existing Spaces during testing.

### Quality and release evidence

- [ ] Run the full CI workflow on GitHub and fix failures; protect releases with
  repeatable checks for builds, tests, memory errors and release artifacts.
  Record the exact revision, OS build and artifact hashes for each candidate.
- [ ] Add automated regressions for bugs found in live testing, then repeat the
  relevant real-window tests. Cover install/update/uninstall and service lifecycle
  without modifying the developer's active service.
- [ ] Define a release acceptance checklist with observable pass/fail criteria,
  including performance and motion quality, supported applications and recovery.
  Retain evidence that reviewers can access without local temporary paths.
- [ ] Review the socket, launchd files, privileged loader and sudo configuration
  for ownership, input validation, failure handling and least privilege. Verify
  third-party license notices and attribution before publishing.
- [ ] Complete user-facing command and configuration reference, troubleshooting,
  compatibility and security documentation; verify all repository links and
  examples from a clean installation. Add demonstration videos when available.

## Feature and experience work

These items are not automatic release blockers: decide which belong in the
published product and document any intentionally unsupported behavior.

- [ ] Compare Shoji's scrolling, columns, tabs, focus, gesture and workspace
  behavior against Niri; publish a feature matrix distinguishing implemented,
  partial, unsupported and intentionally different behavior.
- [ ] Improve motion quality and validate with real displayed frames: swipe
  tracking, focus-ring synchronization, gaps, window open/close, and resize
  transitions. Define acceptance criteria rather than claiming exact compositor
  parity on the basis of headless geometry tests.
- [ ] Review the remaining command, selector, rule, signal, application and
  fullscreen gaps; implement the ones required by the chosen compatibility scope
  and update stale notes.
- [ ] Investigate SIP-enabled alternatives for native Space operations and dialog
  layering, then validate each capability separately on supported builds. Do not
  promise full native Space parity without demonstrated behavior.
- [ ] Decide whether experimental WindowServer research has a supported product
  use; keep it isolated from normal startup and release artifacts until it does.
