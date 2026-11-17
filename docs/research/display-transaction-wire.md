# Window geometry and order on the wire (26B123, 26A434)

macOS 27.2 (26B123), AppKit guest, arm64e. Two sources:

- Static: client-side SkyLight user stubs in the carved image
  (`artifacts/macos_versions/26B123/extracted/SkyLight`), read with rea (Hopper).
  The client stubs pack public-API arguments (`CGPoint`, `CGRect`), so they name
  the axes that the server stubs in `display-compositor-fields.md` leave unnamed.
- Live: a scratch `mach_msg` interposer (`DYLD_INSERT_LIBRARIES`) on a borderless
  `NSWindow` created at content rect `(101, 203, 307, 409)` on a 1728x1117 screen.
  It logged every send (id, real send size, destination port, body, out-of-line
  bytes) and every complex receive (port rights). The run loop was pumped and
  `[CATransaction flush]` called after each step. The experiment is not kept in
  this repository.

## AppKit does not use the window MIG routines for geometry or order

Steps and the SkyLight window-subsystem ids each one sent:

| step | 30xxx ids sent |
| --- | --- |
| `initWithContentRect:` | 30263 `CreateWindow`, 30025, 30048, 30051, 30264, 30379, 30393, 30399, 30445, 30574, 30611 |
| `orderFront:` | 30325 `CopySpacesForWindows`, 30568 `SetTransactionCompletion` |
| `orderBack:` | 30568 |
| `setFrameOrigin:` | 30568 |
| `orderOut:` | 30568 (plus the second window's creation) |
| `orderWindow:relativeTo:` | 30013 `GetWindowLevel`, 30568 |

No 30006 `MoveWindow`, 30010 `OrderWindow`, 30011, 30233, or 30426 was sent.

`CreateWindow`'s out-of-line region is empty: 12 bytes `80000000 2 7fffffff`
(int32 LE). The frame first appears in 30370 `CopyBestManagedDisplayForRect`,
which is a query: four `f64` at `0x20` = 101, 505, 307, 409.
505 = 1117 - 203 - 409, so that rect is x, y, width, height with a top-left
origin in global display space.

Geometry and order are carried by an `SLSTxn` inside a QuartzCore `40004`
message, below.

## Where the transaction goes

Every `SLSTxn` was in a complex `40004` message to one port. That port is the
first port descriptor (`MOVE_SEND`, disposition 17) in reply `40302` to
`40202` `RegisterClient`, sent to the bootstrap service `com.apple.CARenderServer`.

| right | from |
| --- | --- |
| SkyLight connection port (all 30xxx) | second descriptor of reply 32100 to 32000 `NewConnectionPort` |
| `SLSTxn` port (`40004`) | first descriptor of reply 40302 to 40202 `RegisterClient` on `com.apple.CARenderServer` |

Port names change per run. The pairing above held in the run that logged both
sends and receives.

A display server that answers only `com.apple.windowserver.active` and the
SkyLight connection never receives an AppKit move or order. It also has to
stand behind `com.apple.CARenderServer` and parse `40004`. The `40004` routine
name and its other fields are not decoded.

The message id is per build. The 26A434 guest sends the same record in `40002`.
Its other render-server ids were `40202`, `40254`, `40273`, `40208`, `40209`,
and `40003`. 26B123 sent `40255` and `40274` where 26A434 sent `40254` and
`40273`.

**Correction (live 26B123 guest, 2026-11-17).** A standard AppKit window on a
running 26B123 guest sent its `SLSTxn` commits in wire `msgh_id` **`40002`**, not
`40004`: a relay that matched `40002` and parsed under `TXN_SHAPES_26B123`
recovered the exact window rect (`260 758 440 292`, flags placed+shaped+visible+
ordered) and hosted the window, while `40004` never appeared on the wire (71×
`40002`, 0× `40004` over one window's life). So `40004` above is the server-side
routine id (what static analysis of the CARenderServer demux names); the client
`msgh_id` the relay actually receives is `40002`, the same on 26A434 and 26B123.
`src/txn/transaction.odin` now uses `40002` for both profiles; the builds still
differ by op shape table (the op inserted at `0x8c`), not by message id. Why the
earlier 26B123 capture logged `40004` on the wire is not reconciled; a future
spelunker pass should confirm the client subsystem base and routine number.

## SLSTxn framing

The `40004` body holds keyed records. A key record is
`02 01 <u32 LE len> 00 00 00 00 <len bytes, NUL-terminated>`. The keys seen are
`SLSSID`, `SLSTxn`, and `SLSTxnID`. `SLSTxn` is followed by
`05 <u64 LE byte count> <ops>`.

Op bodies seen, in order of the window's life (`[n]` is a tagged int, below):

```
setFrameOrigin 151,253   42 [w] [151] [455] [13]  0a [w] [2]
orderBack                76 [w] [0x2000] [0] 00   02 [w] ff [0]
orderWindow NSWindowAbove relativeTo v
                         76 [w] [0x2000] [0] 00   02 [w] 01 [v]
orderWindow NSWindowBelow relativeTo v
                         76 [w] [0x2000] [0] 00   02 [w] ff [v]
orderOut                 76 [w] [0x2000] [0] 01   02 [w] 00 [0]
orderFront               76 [w] [0x2000] [0] 00   48 [w] ... (shadow plist)
                         5d [w] [0] [0] [0xac9ac9]
```

455 = 1117 - 253 - 409. The `0x42` coordinates are top-left global integers.

## Op byte is the dispatch-table op

Each op byte matches the `PKGTransaction*` handler at that index of the
26B123 commit dispatch. Rows through `0x76` are the model listing
`transaction-dispatch-table.txt` (built at op max `0x8c`). Op `0x8d` is from
`spelunker port decode-table` with `--op-max 0xff`.

| op | handler | arguments seen |
| --- | --- | --- |
| `0x02` | `OrderWindowGroup` | wid, raw `i8` order op, relative wid |
| `0x07` | `SetWindowOpaqueShape` | wid, byte count, region |
| `0x0a` | `SetWindowResolution` | wid, 2 on this display |
| `0x0b` | `SetWindowShape` | wid, byte count, region |
| `0x42` | `MoveWindowOnMatchingDisplayChangedSeed` | wid, x, y, display-changed seed (13) |
| `0x48` | `SetWindowShadowProperties` | wid, then `com.apple.WindowShadow*` keys |
| `0x4b` | `SetWindowDragRegion` | wid, byte count, region |
| `0x4c` | `SetWindowActivationRegion` | wid, byte count, region |
| `0x4d` | `SetWindowButtonRegion` | wid, byte count, region |
| `0x4e` | `SetWindowSpecialCommandRegion` | wid, byte count, region |
| `0x5d` | `OrderWindowGroupFrontConditionally` | wid, 0, 0, one large int |
| `0x76` | `SetWindowTags` | wid, low word, high word, raw byte (0 on show, 1 on hide) |
| `0x8d` | `ZL38PKGTransactionSetWindowTouchDragRegionP22_PKGTransactionContext` (`0x182a64df8`) | wid, byte count, region |

A titled window (style mask 15) on the 26A434 guest added these. This table is
what the bytes of one live run looked like. The shapes Shoji uses are the
derived ones in "Every op's shape" below, which corrected three rows here:
`0x03` is two numbers, `0x11` is two ints and a mesh, and `0x4a` is four ints,
four numbers, and inline bytes.

| op | handler | arguments seen |
| --- | --- | --- |
| `0x03` | `SetWindowAlpha` | wid, number (1), raw byte (0) |
| `0x0f` | `SetWindowTransform` | wid, int (`0x08000000`), int (0), six numbers: 1 0 0 1 0 0 |
| `0x11` | `SetWindowWarp` | wid, `00 00`. Empty form |
| `0x43` | `SetWindowDirectTouchEventShape` | wid, byte count, region |
| `0x45` | `SetWindowEventShape` | wid, byte count, region |
| `0x4a` | `SetWindowCornerMask` | wid, `00 00 00 00`, two `f64` (+inf, +inf), `00 00`. Empty form |
| `0x64` | `SetWindowResizeEventShape` | wid, byte count, region |
| `0x65` | `SetWindowDirectTouchResizeEventShape` | wid, byte count, region |
| `0x69` | `SetWindowCornerRadius` | wid, number (16) |
| `0x6d` | `SetWindowCornerRadiusMaskedCorners` | wid, int (15) |
| `0x6f` | `ClearWindowCornerRadii` | wid |
| `0x7b` | `SetWindowBoundsPath` | wid, `00`. Empty form |
| `0x86` | `SetWindowContentBlurRadius` | wid, number (0) |

The two builds' dispatch tables name the same handler at every op below
`0x8c`. 26B123 has `SetWindowTrustedForObscuring` at `0x8c`, which 26A434 does
not have, so `SetWindowTouchDragRegion` is `0x8c` on 26A434 and `0x8d` on
26B123. Compared over the model listings, which stop at `0x8c`.

The titled window's creation transaction was 2329 bytes and ended with
`02 [w] 01 [0]`: order above, relative 0. That is `orderFrontRegardless`. The
borderless `orderFront:` used `0x5d`.

`decode-table --op-max 0xff` lists op `0x8d` as
`signed=0x8010000002a64df8  handler=0x182a64df8  meta=0x0010000002c82c6a  ZL38PKGTransactionSetWindowTouchDragRegionP22_PKGTransactionContext`.
`PKGTransactionCommit` (`sub_182a57d34`) loads the op with `ldrb w28, [x8]` at
`0x182a57f3c`, computes `sub w8, w28, #0x1`, indexes
`add x25, x24, x28, lsl #4` from the table at `0x1e22470a8`, then
`cmp w8, #0x8d` (encoding `1f 35 02 71` at `0x182a57f48`) / `b.hi` at
`0x182a57f4c`. Op `0x8d` has `op - 1 = 0x8c`, so the image dispatches it. Op `0x8e` is the last
in-range entry (`ZL46PKGTransactionSetWindowTouchCornerResizeRegionP22_PKGTransactionContext`,
handler `0x182a64f1c`). Op `0x8f` is a zero qword and `op - 1 = 0x8e` is
rejected. The model listing stops at `0x8c` because the profile op max is
`0x8c`. The listing names the handler. It does not show arguments.

The `0x76` low word on show and hide is `0x2000`, bit 13, `kCGSKitVisibleTagBit`
in `display-mig-map.md`. Creation sets low `0x080001` (bits 0 and 19,
`kCGSDocumentWindowTagBit` and `kCGSDefersOrderingTagBit`) and high `0x2000`.

Window creation's transaction carried
`42 [w] [101] [505] [13]`, `07 [w] [36] <region>`, `0b [w] [36] <region>`, and
`0a [w] [2]`. The window's position is the `0x42` op. Its size is the bounds of
the `0x0b` region.

## Packed integers and numbers

`_SLSTransactionEncode_packed64` (26B123 `0x18273a224`) writes one tag byte and
then big-endian bytes. The tag's high nibble is the byte count, 0 to 8. The low
nibble is the sign bit of the 64-bit value. The encoder drops leading bytes
equal to the sign fill (`0x00` or `0xff`), so a decoder starts from 0 or -1 and
shifts the bytes in. -1 is the single byte `01`. -10 is `11 f6`.

| bytes | value |
| --- | --- |
| `00` | 0 |
| `10 97` | 151 |
| `20 01 c7` | 455 |
| `20 1e 57` | 7767 (a window id) |
| `30 08 00 01` | 0x080001 |

The `0x02` order op is a raw `i8`, not packed: `01`, `ff`, `00`.
No negative packed integer was observed on the wire. The sign rule is from the
encoder.

A number is a packed integer when the value is integral. Otherwise it is a tag
and the raw little-endian float: `48` and an `f32`, or `88` and an `f64`.
The `48` form is in the shadow encoder below. Both forms were seen live on
26A434 (`48 cd cc cc 3d` = 0.1, `88 00 00 00 00 00 00 f0 7f` = +inf). Neither
tag is a legal packed tag: their low nibble is 8.

## Shadow properties

`_SLSTransactionEncode_ShadowProperties` block (26B123 `0x18273fa48`). Op
`0x48` is the window id, a packed entry count, then per entry:

```
02 <u32 LE byte count> <key bytes, no NUL>
00 <one byte, 0 or 1>          a bool
01 <number>                    a number
```

The borderless window sent 5 entries, all zero. The titled 26A434 window sent
22 (`com.apple.WindowShadowRadiusActive` 20, `…DensityActive` 0.7,
`…RimStyleHardActive` true, and so on). The key string here has no NUL and no
second length word, unlike the `SLSSID` / `SLSTxn` key records.

## CGSOrderOp values

From the `0x02` op above: 1 orders above the relative window, -1 below, 0 out.
A relative window of 0 with -1 is `orderBack:`. `orderFront:` used `0x5d`, not
`0x02`.

## Region bytes

Little-endian `int32` runs, terminated by `INT32_MAX`. Each band is
`y, n, x[0] .. x[n-3]`. `n` counts the whole band, including `y` and `n`.

```
empty            80000000 2                       7fffffff
0,0 307x409      80000000 2 | 0 4 0 307 | 409 2 | 7fffffff
0,0 50x60        80000000 2 | 0 4 0 50  | 60 2  | 7fffffff
```

The `0x0b` and `0x07` regions and the 30393 `AddStructuralRegionOfType` region
are window-relative. A band holds any even number of span edges. The titled
window's button region (`0x4d`) had a band with two spans: `9 6 | 9 23 32 46`.
Its opaque shape (`0x07`) had three bands, for the rounded corners. Its `0x0b`
shape was the one rectangle 440x292, the AppKit frame size.

## Every op's shape

`spelunker port decode-shapes IMAGE TABLE_VA --op-max N` derives each op's
arguments from its server handler `PKGTransaction*`. A handler reads the
stream at `context + 0x10` (`{pointer, remaining}`) through five helpers and a
few inlined forms, one letter each:

| letter | read | how the handler does it |
| --- | --- | --- |
| `i` | packed int | `bl _SLSTransactionDecode_packed64` |
| `f` | number, `f32` | tag byte, `ldrb …, #0x5`, `cmp #0x48`, else `_SLSTransactionDecode_packed64_tag` |
| `d` | number, `f64` | tag byte, `ldrb …, #0x9`, `cmp #0x88`, else the same tag helper |
| `b` | raw byte | pointer advanced by 1 |
| `u` | 16 raw bytes | pointer advanced by 16; a display UUID |
| `k` | inline bytes | pointer advanced by a register |
| `s` | string | `bl _SLSTransactionDecode_CFString` |
| `a` | space id array | `bl _SLSTransactionDecode_CGSSpaceIDArray` |
| `p` | shadow list | `bl _SLSTransactionDecode_ShadowProperties` |
| `(…)` | repeat | the reads inside a loop; the `i` before `(` is the count |

No table handler calls `_PKGTransactionDecodeCAPayload`, so no op carries a CA
payload.

Two passes read each handler. A linear scan finds every read site, in address
order, and checks that tag-helper calls match numbers and that every stream
pointer load is read from. A walk then follows one execution path: along an
unconditional branch, straight on at a conditional one unless only its target
still leads to a read site, and a conditional branch back to an instruction
already passed closes a group. Several advances from one loaded pointer are
cumulative: `add #0x10` then `add #0x11` is `u` then `b`. A shape is reported
only when the walk passed every site the scan found. Where nothing loops the
two orders must also be equal, and they are for all 134 such handlers of
26B123 and all 132 of 26A434.

That the count of a group is the int read just before it is assumed, not
derived. A handler that multiplies before its loop is reported instead. Each
group below was also read by hand in the 26B123 disassembly and agrees.

| build | table | op max | shaped |
| --- | --- | --- | --- |
| 26A434 | `0x1e873d430` | `0x8c` | 137 of 140 |
| 26B123 | `0x1e22470a8` | `0x8e` | 139 of 142 |

The two listings are the same line for line below `0x8c`. 26B123 adds
`0x8c SetWindowTrustedForObscuring` (`ib`) and
`0x8e SetWindowTouchCornerResizeRegion` (`iik`). The listings are each build's
`model/transaction-shapes.txt`, written by `spelunker port build`, and Shoji's
copy is `src/txn/shapes.odin`.

The ops that loop or read a fixed block:

| op | handler | shape |
| --- | --- | --- |
| `0x28` | `MoveWindowsToManagedSpace` | `ii(i)` space, count, windows |
| `0x2b` | `SetManagedDisplayIsAnimating` | `ub` |
| `0x30` | `OverrideAppSleepNotifications` | `bb` |
| `0x62` | `SetMenuBars` | `ibbbbi(iiiiiiiffiibbbiddddddddi(f))` |
| `0x66` | `SetGlobalVisibleWindowList` | `i(i)` |
| `0x79` | `BatchReassociateWindowsToSpace` | `ii(i)` |
| `0x83` | `AddWindowsToSpacesAndRemoveFromSpaces` | `i(i)ai` |
| `0x85` | `MoveManagedSpaceToDisplayAfterSpace` | `iui` |

`_SLSTransactionDecode_CGSSpaceIDArray` (26B123 `0x182a57b00`) reads a packed
count and that many packed ints, so `a` is `i(i)` on the wire.

Three ops have no derived shape, the same in both builds:

| op | handler | reason | by hand |
| --- | --- | --- | --- |
| `0x08` | `SetWindowProperty` | the reads depend on a stream byte | `isv` |
| `0x11` | `SetWindowWarp` | the loop count is a product | `iiiw` |
| `0x58` | none | zero table entry; commit rejects it | |

`v` in `SetWindowProperty` (26B123 `0x182a58d24`) is one kind byte and its
value: 0 nothing, 1 a string, 2 one bool byte, 3 a packed byte count and the
bytes. Any other kind fails the op. `w` in `SetWindowWarp` (`0x182a5a048`) is
the mesh: the two ints before it are its sizes, and `4 * across * down` `f32`
numbers follow. Both handlers are the same instructions in 26A434 and 26B123
apart from GOT offsets. These two forms live in Shoji's `txn_fields`, not in
the spelunker listing.

What the derived shapes say about the ops Shoji builds events from:

| op | shape | arguments |
| --- | --- | --- |
| `0x01` `OrderWindow`, `0x02` `OrderWindowGroup` | `ibi` | wid, raw `i8` order, relative wid |
| `0x0b` `SetWindowShape` | `iik` | wid, byte count, region |
| `0x42` `MoveWindowOnMatchingDisplayChangedSeed` | `iddi` | wid, x, y, seed |
| `0x5d` `OrderWindowGroupFrontConditionally` | `iiii` | wid and three ints |
| `0x76` `SetWindowTags` | `iiib` | wid, low, high, raw byte |

x and y in `0x42` are numbers, not ints. An integral origin is a packed int,
which is all the first captures showed. `setFrame:` with origin
(-40.5, 280.25) went through the relay and the walk stayed in step.

`k` directly after an `i` is that many bytes: every region op is `iik`, and
`0x7b SetWindowBoundsPath` is `iik` with a count of 0 for no path.
`0x4a SetWindowCornerMask` (`iiiiiddddk`) is the one op whose `k` does not
follow its count. The handler (26B123 `0x182a5df68`, the same code in 26A434)
keeps the second int and adds it to the stream pointer after the four
numbers, when it is at least 1: window, byte count, two sizes that are
multiplied, a fifth int, four numbers, the bytes. Shoji reads it by the
hand-written form `iiiiiddddm`. The corner masks seen live all had a count
below 1.

`_SLSTransactionDecode_CFString` (26B123 `0x18273a698`) reads one kind byte.
0 is no string and nothing follows. Otherwise a `u32` unit count follows, then
the units: kind 1 is 16-bit, kind 2 is 8-bit. The shadow keys are kind 2.

The derivation is checked against the wire. The 26 shapes read off live bytes
above are all consistent with the derived ones. Whole op streams from the
26A434 guest are kept as `tests/fixtures/display/*.txn`, and the unit tests
walk each to its last byte.

### A wider run on 26A434

A scratch AppKit app went through the relay on the guest, WindowServer pid 168
throughout. It made a titled resizable window, set a fractional and negative
frame, animated a resize, changed alpha, level, shadow, opacity, collection
behavior, and sharing type, opened a HUD panel, attached and removed a child
window, ran a sheet, added a status item with a menu, showed a popover,
miniaturized and restored, zoomed twice, entered and left full screen, toggled
the tab bar, and hid and unhid the app. All eleven steps printed.

Shoji logged between 64 and 127 transactions. Two were not walked to the end.
Both stopped at op `0x62 SetMenuBars`, at byte 2661 of 2732. No other op
stopped the walk.

### With the loop shapes

A regular app with a five-item menu bar and two titled windows ran through the
relay on the guest after a reboot, WindowServer pid 167 before and after. An
app sends `SetMenuBars` only when it becomes active, which it cannot behind a
locked screen: the same run under the lock screen sent none.

All 17 transactions were walked to the end. Three carried `SetMenuBars`, 71
bytes each: the header, one entry of 60 bytes, and an inner count of 0. The
launch transaction is 5365 bytes and 90 ops, among them two `SetWindowWarp`
with an empty mesh. That stream and one `SetMenuBars` are fixtures
(`regular-app-launch-26A434.txn`, `menu-bars-26A434.txn`). A second decoder
written from the listing alone walked the same captures to the same offsets.

Not seen live: a `SetMenuBars` inner list that is not empty, a non-empty warp
mesh, `SetWindowProperty`, and every space op in the table above. Those rest
on the handler reading and the unit tests.

## Shoji reads it

`src/txn/transaction.odin` finds the `SLSTxn` key record in the build's
message id, walks the ops, and keeps a table of windows by WindowServer id:
origin from `0x42`, size from the bounds of `0x0b`, visibility from tag bit 13
of `0x76`, and stack order from `0x02` and `0x5d`. 30005 `TerminateWindow`
removes the window. The stream has no per-op length, so an op whose arguments
have no shape stops the walk, and the server logs the bytes it stopped at.
Only `0x58`, which WindowServer itself rejects, has none. The
per-build values are the message id and the shape table, chosen by
`txn_profile`. A build with no profile reads no transaction.

`shoji display` registers `com.shoji.display.render` and relays it to
`com.apple.CARenderServer`. The fixture's interposer redirects that lookup, so
the `RegisterClient` reply ports are Shoji's proxies and the transaction passes
through Shoji on its way to WindowServer.

Live on the 26A434 guest, WindowServer pid 168 before and after: the fixture
window was moved with `setFrameOrigin:` by (40, 30). No Shoji control message
carries that move. The table then held the AppKit frame, top-left origin:

```
{"wire":[260,758,440,292],"appkit":[260,758,440,292],"wire_flags":15,"transactions":3}
```

All three transactions were walked to the end. Flags 15 are placed, shaped,
visible, and ordered. The guest's layer tree still rendered through the relay:
`hosted_context` matched `app_context` in the same run.

### One hosted layer per window

`SetWindowLayerContext` (30264) binds a context id to a window id, and the
wire table keeps it beside the frame. The host window shows the whole main
display, scaled to 960 points wide: a scene layer the display's size in
points, scaled about its corner, so a layer's frame inside it is the window's
AppKit frame. Each tick the host
makes its layers match the table: one `CALayerHost` per window that has a
frame, is ordered in, is visible and has a context, framed where the app put
the window and with `zPosition` equal to its stack index. A window that is
ordered out, hidden or destroyed loses its layer.

No control message describes a window any more. `Create`, `Order` and
`Present` are gone. `Hit` takes a global top-left point and answers with the
WindowServer id of the topmost placed, ordered-in, visible window whose shape
bounds contain it; `Status` counts the windows the host can show. The control
protocol is left with `Hello`, `Hit`, `Status`, `Quit` and `Wire`. The table is
one per server, not per connection: the server relays one app.

On the 26A434 guest the fixture's layer was made with the context id the app
printed, and followed its `setFrameOrigin:`. A hit at the centre of the wire
frame returned the app's `windowNumber`, and one 10 points up and left of it
returned 0:

```
app_context: 691161337
hosted_context: 691161337
host_layer: window 62 context 691161337 at 16 332 size 440 292 z 0
host_layer: window 62 context 691161337 at 56 362 size 440 292 z 0
{"connection":1,"hit":140,"outside":0,"fed":431,"shown":1,"ws_window":140}
```

(The `host_layer` lines are from the anchored view, so their origins are view
coordinates. The last line is from a later run, where the window id was 140.)

The two-window app got two layers. `setFrame:` on one moved and resized its
layer, `orderFront:` on the lower one swapped the two `z` values, `orderOut:`
removed a layer and `makeKeyAndOrderFront:` brought it back.

A one-window app that made one change every two seconds, each stamped, gave
the rest (26A434, WindowServer pid 167 throughout):

| change | on the wire | host |
| --- | --- | --- |
| `miniaturize:` | one `SetWindowTags`, high word `0x10000000` (bit 60) set | layer removed |
| `deminiaturize:` | the same op, clearing it | layer back at its frame |
| `toggleFullScreen:` in | frame becomes the display, 2240x1260; three more windows come and go, two display-sized and one 2240x32 strip | each is a layer while shown |
| `toggleFullScreen:` out | the old frame | layer back |
| `zoom:` | a dozen frames from 480x352 to 2240x1132 | layer follows each |
| `hide:` / `unhide:` | visible tag cleared, then set | layer removed, then back |

Nothing but that tag marks a miniaturized window: its frame, order and visible
tag stay as they were, and the only other messages in those two seconds were
two `SetTransactionCompletion` (30568). The tag bit has no name here; Shoji
calls it `TAG_HIGH_MINIATURIZED` from this behaviour. The window that is
`NSFloatingWindowLevel` in the two-window app did not go full screen at all,
which is why the earlier run showed no change there.

Full-screen `screencapture` of the guest shows both windows inside the host
window, title bars and traffic lights included, in the logged order and at the
same relative place as the real windows on the display (0.107 of the width
and 0.46 of the height from the top-left, in both). The host's scale on the
2240x1260 guest is 0.4286.

The first multi-window host showed a fixed 960x640 corner of the display,
unscaled and anchored at the first windows. A window moved above the anchor
was cut off and a full-screen one mostly fell outside. That build also sized
the host window by its frame, not its content, so every layer sat 32 points
too high; a capture is what showed it.

`screencapture` over SSH needs a Screen Recording grant for
`/usr/libexec/sshd-keygen-wrapper` in the guest. `CGWindowListCreateImage` of
the host window from inside the server needs no grant but returns the blue
background alone, without the hosted contexts.

The 26B123 profile is checked only by unit tests over the borderless capture.
A titled window has not been run through this code on 26B123.

## Showing a window: which ops (live, 26B123 guest, 2026-11-17)

Over a relay run of the `shoji-display-rich`/`-steps` fixtures, the distinct op
codes per transaction were dumped. **`OrderWindow` (0x01) and `OrderWindowGroup`
(0x02) never appear.** A window is brought on screen with
`OrderWindowGroupFrontConditionally` (0x5d), `SetWindowTags` (0x76, the visible
bit) and, for windows that carry their own opacity, `SetWindowAlpha` (0x03).
Consequence for suppression: rewriting 0x01's order byte does nothing;
zeroing 0x03's alpha floats drops the window to alpha 0 on the real
WindowServer and is what `txn.transaction_hide_windows` does. That hide reaches
only the windows that send 0x03; a complete hide needs system alpha (0x0e) or
the tags/front ops, through the Dock conceal path (roadmap I3/I6).

## Still unknown

- The `40004` (26A434: `40002`) routine name and the rest of its body.
- What the three extra windows of a full-screen transition are, and whether a
  host should show them.
- What the `SetMenuBars` fields mean. Only their widths are known.
- Whether a group's count is always the int before it. It is in the eight
  handlers read by hand; the derivation assumes it for a new build.
- The `SetWindowTags` high-word bit 45 that creation sets (`0x2000` in the high
  word). That slot has no name in the rights table.
- `0x5d`'s last argument.
