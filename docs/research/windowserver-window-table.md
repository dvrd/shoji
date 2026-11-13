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
- The owner pid is not recorded.

## Reading the table

Gate command 19 (`Windows`), feature bit 4. `arg1` 0 answers the count and `read << 32 | unread`; 1 answers `id | flags << 32` and the packed origin; 2 the packed size; 3 the parent id. `shoji -m debug ws windows` prints it.

## Results

Guest, 26A434, payload attached at boot, then Terminal, TextEdit, Chess, Activity Monitor, Font Book, System Settings and Console opened. Compared with `CGWindowListCopyWindowInfo`, layer 0:

| check | result |
| --- | --- |
| frames | 16 of 16 equal, among them Shoji's eight ring windows and one window older than the payload |
| watched ops that did not read to the end | 0 of 161 |
| stack, front to back, after activating each app | equal |
| frame after `window --move abs:320:210` on Chess | equal |
| Chess's child window | listed on its parent |
| WindowServer | stayed up |

One early run showed a different order for a moment while apps were still launching. It has not been seen again and has no explanation.

26B123 has not been run live.
