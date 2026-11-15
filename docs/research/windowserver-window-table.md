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
- A window made before the payload attached is in no op until its app touches it. The payload attaches when the daemon starts, after login, so on a normal boot that is every restored app. Window ids are handed out in order: from the first op on, the payload walks the ids from 1 to 1024 past the first one named, 32 per op, and takes each window that exists. Nothing is walked until one op arrives.
- The tags op does not say whether a window is on screen. Asked of the server instead, on every check: `CGXWindowIsOrderedIn`, `CGXWindowIsVisible` and `WSWindowGetLevel`. Each reads one field whose offset or bit differs between 26A434 and 26B123, so the functions are called and no offset is kept. Ordered in, visible and level 0 is the set `CGWindowListCopyWindowInfo` returns on screen at layer 0; ordered in alone also holds six full-screen windows of the server, the Dock and others that it leaves out.
- A window older than the payload has no place in the table's stack until an order names it.
- A window turns visible with no op of its own: the last app opened was ordered in and not yet visible at its last check, and stayed so in the table on a quiet server. The daemon asks for a full pass (`Windows` part 6) and orders its marker window; the marker's order-in runs the pass on the server's thread. Part 7 reads the count of passes, so the daemon knows whether it ran. The same order gives an empty table its first id to walk from.
- A sheet is a window of its own that the server moves with its parent. `WSWindowGetParentID` names the parent (part 8). It is not the `0x41` parent: a sheet's frame stays global.
- The owner is asked of the server, not taken from the commit: the Dock and the WindowManager also send ops for other apps' windows. `WSWindowGetOwningPID` reads the window's owner connection (`CGXWindow + 0x30`) and that connection's pid (`CGXConnection + 0x268`, the same field in 26A434 and 26B123). It is the fourth helper in the spelunker profile and in `Build_Target.placement_helpers`, checked by its first four words like the others.

## Reading the table

Gate command 19 (`Windows`), feature bit 4. `arg1` 0 answers the count and `read << 32 | unread`; 1 answers `id | flags << 32` and the packed origin; 2 the packed size; 3 the parent id; 4 the owner pid; 5 the level. Flag 32 is ordered in. `shoji -m debug ws windows` prints it.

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

## Against the manager

`shoji -m debug ws coverage` sorts every table window that is ordered in, visible, at level 0, not miniaturized, not a follower, not the daemon's own and at least 64 pt on each side: the manager holds the same frame, another frame, or has no record of it. A window with no record and a server parent is counted as attached. What is left with no record is what Shoji does not control.

Guest 26A434 after a reboot, apps restored at login before the payload attached, then Terminal and TextEdit activated:

| check | result |
| --- | --- |
| table windows ordered in, visible, level 0 | the same 14 ids as CGWindowList layer 0 |
| frames and owner pids | 14 of 14 equal |
| coverage | 6 agree, 0 differ, 0 unknown |
| stack of the windows that have one | equal |

After a second reboot, with Calculator, Safari, Notes, Maps, Preview, System Information, Stickies, Script Editor, Reminders, Calendar, Dictionary and Disk Utility also open:

| check | result |
| --- | --- |
| on-screen set, server quiet since boot | equal, 20 ids |
| frames and owner pids | 20 of 20 equal |
| coverage | 19 agree, 0 differ, 0 unknown, 1 attached |

The attached one is Notes's welcome sheet. AX lists it under its window, not as a window of the app, so the manager has no record of it. Moved with `window --move` on its parent, it followed by the same offset in CGWindowList and in the table. No app tried so far left a window the manager does not hold.

## A window the manager does not hold

No Apple app left one, and neither did Chess run as root: AX reached it. A window made straight on SkyLight does (`SLSNewWindow`, `SLWindowContextCreate`, `SLSOrderWindow`, no AppKit window): AX has nothing to list.

The daemon looks every 3 s, from 10 s after it starts (`ws_watch_tick`): a full pass, then the payload names the on-screen app windows one by one (`Windows` part 9), about 20 of the 150 in the table, and only those cost further calls. It does not look while suspended, in a gesture or in motion.

A window seen in two looks in a row is taken into the manager (`ws_adopt`) with the server's frame and owner, marked `server_held`. It cannot be resized from outside its app, so it floats like any fixed-size window. A frame action places it through the layout plan; a focus action activates its app when it is one and orders the window in front through the order plan. Other actions answer that it has no Accessibility reference. Each look takes the server's frame for it. The refresh keeps it while WindowServer still has it and drops it when it is gone.

Two things went wrong on the way:

- At daemon start Safari's window was taken in: Accessibility had not listed it yet. A window whose app Accessibility observes now needs six looks in a row, and the first look waits for the first refresh.
- A window taken in and later listed by Accessibility would have stayed floating. The refresh now removes the held record so the window comes in as any new one.

Guest 26A434, that window at 500 400 400 300:

| step | result |
| --- | --- |
| 40 s after the daemon starts, 19 app windows open | none taken in |
| window made | in `query --windows` within 10 s: floating, its pid, its frame |
| `window W --move abs:150:120` | CGWindowList frame 150 120 400 300 |
| `window --focus W` | first in CGWindowList |
| `debug ws coverage` | 20 agree, 0 unknown |
| its process ends | gone from the manager; 19 agree |
| `debug ws order W back`, `out`, `front` (before it was held) | last of 21, not on screen, first |

How soon: the payload counts each time a window comes on or goes off screen (`Windows` part 10) and rechecks, at every op, the windows that are ordered in and not yet visible. The daemon reads the count every 250 ms and looks at once when it moves; a candidate whose process is not a running application gets its second look 300 ms later. Three runs: held 0.48, 0.60 and 0.57 s after the window was ordered in. Before this it took up to 6 s.

A process that is a running application with a Dock or accessory presence waits the six looks, observed yet or not. Without that, the system's `universalAccessAuthWarn` dialog was held half a second after it appeared and handed back when Accessibility listed it. Calculator, Dictionary and Stickies quit and reopened: none held.

Focus on a held window is stacking only. After `window --focus W` the window was first in CGWindowList, and the manager's focused window was still TextEdit's: the test process is not an application that can become active, so the keyboard stays where it was.

So a window outside AX can still be found, placed, stacked and hidden. It cannot be resized from the server: no helper for that is in the profile, and the app draws its own size.
