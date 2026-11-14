# Window table read inside WindowServer (26A434)

The display relay reads an app's windows only when the app connects through Shoji. Two groups of apps never do:

- A sandboxed app is refused the lookup of Shoji's service name (`kr=1100`).
- A hardened Apple app relayed through the interposer is ended by the kernel on its first Core Animation commit (`EXC_GUARD`, `DESCRIPTOR_VIOLATION`, code 67, subcode `0x0300000000000001`).

Neither limit is worked around. Every app's transaction is committed inside WindowServer, so the payload (`src/payloads/windowserver/windows.odin`) reads the same ops there, with the same decoder (`src/txn`). It holds nothing and changes nothing.

## Where the ops are read

The payload already runs a private copy of the transaction dispatch table with a stub per gated op. Four more stubs watch ops that are not gated: `0x02`, `0x42`, `0x5d`, `0x76`. A stub reads the op's arguments at the commit's cursor (`PKGTransactionContext + 0x10`, bytes left at `+ 0x18`), calls the original handler, then checks the op's window against WindowServer.

| op | name | table change |
| --- | --- | --- |
| `0x01` | OrderWindow | stack |
| `0x02` | OrderWindowGroup | stack |
| `0x0b` | SetWindowShape | size |
| `0x41` | SetWindowOriginRelativeToWindow | origin, parent |
| `0x42` | MoveWindow | origin |
| `0x5d` | order front | stack |
| `0x76` | SetWindowTags | visible, miniaturized |

`0x41` has shape `iiddb`. The first id is the reference window, the second is the window being placed, then dx and dy from the reference's top-left. Read the other way round, Chess's main window sat 32 pt low. A placed window keeps its offset; the server moves it with its parent and sends no op for it.

## What ops do not say

- Windows also move with no op: a drag, a direct server call, Shoji's own placement. After each watched op the payload takes that window's frame from `WSCurrentUntransformedWindowBounds`, and the frame of one other table slot in turn.
- No op says a window ended. A window `window_by_id` no longer returns leaves the table at its next check.
- Orders that reach the server another way are taken from the ordering hook, before the order runs. Shoji's own ring windows had no frame and a drifting place in the stack until both feeds were used.
- A window made before the payload attached is in no op until its app touches it. Window ids count up, so the payload walks the ids below the highest one named, eight per op, and takes the frame of each window that exists. Its visibility and stack place stay unknown until an op or an order names it.
- The owner is asked of the server, not taken from the commit: the Dock and the WindowManager also send ops for other apps' windows. `WSWindowGetOwningPID` reads the window's owner connection (`CGXWindow + 0x30`) and that connection's pid (`CGXConnection + 0x268`, the same field in 26A434 and 26B123). It is the fourth helper in the spelunker profile and in `Build_Target.placement_helpers`, checked by its first four words like the others.

## Reading the table

Gate command 19 (`Windows`), feature bit 4. `arg1` 0 answers the count and `read << 32 | unread`; 1 answers `id | flags << 32` and the packed origin; 2 the packed size; 3 the parent id; 4 the owner pid. `shoji -m debug ws windows` prints it.

## Results

Guest, 26A434, payload attached at boot, then Terminal, TextEdit, Chess, Activity Monitor, Font Book, System Settings and Console opened. Compared with `CGWindowListCopyWindowInfo`, layer 0:

| check | result |
| --- | --- |
| frames | 16 of 16 equal, among them Shoji's eight ring windows and one window older than the payload |
| owner pid | 16 of 16 equal; all 86 table rows have one |
| watched ops that did not read to the end | 0 of 157 |
| stack, front to back, after activating each app | equal |
| frame after `window --move abs:320:210` on Chess | equal |
| Chess's child window | listed on its parent |
| WindowServer | stayed up |

One early run showed a different order for a moment while apps were still launching. It has not been seen again and has no explanation.

26B123 has not been run live.

## Ordering any app's window from the payload

The ordering hook's original routine (`CGXOrderWindowListSpaceSwitchOptions`) takes a connection, three parallel lists (window, operation, relative) and a count. Operation 1 is in front, -1 behind, 0 out; relative 0 means the whole stack. Called with the daemon's connection it orders windows that belong to other apps: the server did not refuse one.

The daemon stages up to 16 orders over the gate (`OrderAdd` 20, `OrderArm` 21, `OrderStatus` 22, feature bit 8) and orders its marker window in. The hook forwards the marker's order, then runs the plan on that same server thread through the original routine, so the hook is not re-entered; the window table is told directly. A plan naming a window the server no longer has is not run (status 8). An armed plan that did not run is withdrawn by the daemon.

`shoji -m debug ws order WINDOW front|back|out [RELATIVE]`, guest 26A434, front-to-back order from `CGWindowListCopyWindowInfo` after each step (47 Terminal, 52 TextEdit, 59 Chess, 108 a window older than the payload):

| order | status | CGWindowList after |
| --- | --- | --- |
| 47 back | 0 | 108 59 52 … 47 |
| 47 front | 0 | 47 108 59 … |
| 52 out | 0 | 47 108 59 …, 52 gone |
| 52 front | 0 | 52 47 108 59 … |
| 59 back 47 | 0 | 52 47 59 108 … |
| 59 front 52 | 0 | 59 52 47 108 … |
| 47 out | 0 | 59 52 108 …, 47 gone |
| 47 front | 0 | 47 59 52 108 … |

The table's stack agreed with CGWindowList at the end, every frame and pid still matched, and WindowServer stayed up with no new crash report.

Not looked at: what the owning app believes after its window is ordered out this way (AppKit was not told), ordering across Spaces, and the `flag` argument, which is passed on as the marker's order had it.
