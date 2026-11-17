# Display session messages (26B123)

SkyLight's `0x200000` cstring table is not the wire `msgh_id`. The 29000 MIG demux at `0x182b1de18` computes `index = msgh_id - 29000` and calls a 40-byte routine descriptor. The cstring stored beside id N names wire id N+1. Stored id 0 names wire 29000 `GetCoreGraphicsServerVersion`.

`spelunker port decode-session` prints those stored ids. Wire ids come from `MigSubsystem`: the stub's low 32 bits plus cache base `0x180000000`, named from the `__X…` symbol.

The two messages a launched AppKit window forwarded on the session port:

| msgh_id | size seen | name | window |
| --- | --- | --- | --- |
| 29010 | 24 | `GetSessionPort` | none |
| 29016 | 44 | `CopySessionClientDictionary` | none |

`__XGetSessionPort` (`0x182b1eea8`) requires size `0x18`. The reply is 40 bytes and carries the connection send right.

`__XSetSessionScreenLockWindow` (`0x182b1ef8c`) is wire 29011, not 29010. It rejects a complex message and any size other than `0x28` (40). A matching request loads two `u32`s at offset `0x20`. The second is passed to `window_by_id`. The guest did not send 29011. Shoji records that window id only from a non-complex 40-byte 29011. The id is a WindowServer window id, not a frame. Window geometry comes from the app's transactions (`display-transaction-wire.md`).

`__XCopySessionClientDictionary` (`0x182b1f7e8`) requires size `0x2c` (44). It does not take a window. `__XFindSessionAuditSessionID` (`0x182b1f940`) is wire 29017 and also requires size `0x2c`.

## The window connection is a reply port

`com.apple.windowserver.active` is the session port. The guest's other bootstrap lookups are `com.apple.logd`, `com.apple.system.notification_center`, `com.apple.CoreServices.coreservicesd`, `com.apple.CARenderServer`, `com.apple.dock.server`, and `com.apple.fonts`. There is no second WindowServer service name, and this SDK has no `HOST_WINDOW_SERVER` port.

The send right used for the later RPCs is the one port descriptor in reply `29110` (to 29010 `GetSessionPort`, size 40). Reply `29100` (to 29000 `GetCoreGraphicsServerVersion`, size 60) carried the same right. Holding that right, and relaying what arrived, produced:

| msgh_id | size | descriptors | name | reply |
| --- | --- | --- | --- | --- |
| 29000 | 24 | 0 | `GetCoreGraphicsServerVersion` | 60, 1 port |
| 32006 | 24 | 0 | `GetEventShmem` | 52, 2 descriptors |
| 34006 | 24 | 0 | `GetDisplayShmem` | 64, 3 descriptors |
| 34003 | 40 | 0 | `GetDisplaySystemState` | 56, 1 descriptor; sent three times |
| 32000 | 88 | 2 | `NewConnectionPort` | 64, 2 descriptors |

`34003` and `34006` are routines 3 and 6 of the MIG subsystem at file `0x68d0c8` (start 34000, end 34010, max reply `0x48`). They are not in a `0x200000` run. `__XGetDisplaySystemState` (`0x182b2d134`) checks size `0x28`. `__XGetDisplayShmem` (`0x182b2d3f4`) checks size `0x18`. `GetRealtimeDisplayInfoShmem` is wire 32007, and `ConnectionGetPIDAndVersion` is wire 32001. The stored cstring ids 32006 and 32000 name those other routines.

The CARenderServer connection, while relayed separately, sent `40202`, `40255`, `40274`, and `40208`. Those ids are not SkyLight names either.

The full 26B123 routine list, tag bits, and event integers are in `display-mig-map.md`.

None of these requests is a window rectangle. `GetDisplayShmem`'s reply is a shared-memory handoff. Replacing only the single-descriptor reply and leaving the multi-descriptor replies in place stalled the guest: no `windowNumber`, no scene frame. That replacement is not in the server. The relay of the original session port is unchanged.

## Relay handler addresses on 26B123 (static)

The symbols the relay depends on resolve in the carved 26B123 SkyLight
(`artifacts/macos_versions/26B123/extracted/SkyLight`, `nm -n`):

| symbol | wire id | 26B123 | prior build |
| --- | --- | --- | --- |
| `__XGetSessionPort` | 29010 | `0x182b1eea8` | — |
| `__XSetWindowLayerContext` | 30264 | `0x182b437f4` | — |
| `__XSetProcessNotifyInterests` | 30378 | `0x182b4b620` | 26A434 `0x187540a80` |

The first two match the addresses already used by `src/display/session.odin`
and `src/display/layer_context.odin`. The third was only pinned for 26A434
(`src/display/interests.odin`, `docs/research/display-multi-app.md`); `0x182b4b620`
is its 26B123 address. This is a symbol-table lookup only: the handler's
per-process interest-list logic has not been re-disassembled on 26B123, and the
multi-app relay has not been run live on 26B123 (the guest is 26A434). Both are
roadmap task I1.
