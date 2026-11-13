# SkyLight MIG map (26B123)

Carved image: `artifacts/macos_versions/26B123/extracted/SkyLight` (the dyld-cache SkyLight, not the WindowServer stub).

Regenerate the routine listing:

```
spelunker port decode-mig <carved SkyLight>
```

The listing is `display-mig-routines.txt`. Columns are wire id, name, argc, descriptorCount, max-reply hex, stub VA. Max reply and the subsystem `max` are hex with no `0x`. An empty name is a null stub whose stub VA is the cache base `0x180000000`. `descriptorCount` is 0 on every routine in this image. Live replies still carry port descriptors, so that field is not a port count.

`spelunker port decode-session` prints the `0x200000` cstring runs of at least 8 records, 16-byte aligned. Those stored ids are `msgh_id - 1` for the MIG name tables: stored id N names wire id N+1, and stored id 0 names wire 29000 `GetCoreGraphicsServerVersion`. The same record shape also stores event and notification integers that are not wire ids. Those integers are listed below as stored values.

## Subsystems

Nine MIG subsystems. Three of them reuse wire ids 1..3. They are separate server pointers.

| start | end | max reply | server |
| --- | --- | --- | --- |
| 35000 | 35005 | 0x34 | HMD drawable / present |
| 1 | 3 | 0x24 | `NotifyAppStartedSpinning`, `NotifyAppStoppedSpinning` |
| 29000 | 29042 | 0x44 | session, tile buffers, presets |
| 33000 | 33029 | 0x38 | display configuration (gamma, brightness, HDR, fade, color) |
| 1 | 3 | 0x24 | `CaptureReply`, `CaptureContentToIOSurfacesReply` |
| 1 | 3 | 0x24 | `PostEventTapData`, `PostEventTapDataOOL` |
| 32000 | 32074 | 0x1034 | connection, cursor show/hide, event taps, window-list capture |
| 34000 | 34010 | 0x48 | display transfer, system state, shared memory |
| 30000 | 30650 | 0x12060 | windows, surfaces, spaces, cursor warp. 650 routines, wire 30000..30649 |

`end` is exclusive. 34007 is `Invoke77298158` and 34009 is `Invoke74155833`: numbered symbols, no C name in the image.

CARenderServer ids 40202, 40255, 40274, 40208 are QuartzCore. They are outside this image.

## What a display server has to answer

Wire id, argc, max reply. Full signatures are not decoded. The complete 650-routine window table plus the other eight subsystems are in the listing.

Session and connection, already seen on a relayed AppKit guest (see `display-session-messages.md`):

| wire | name | argc | max reply |
| --- | --- | --- | --- |
| 29000 | GetCoreGraphicsServerVersion | 5 | 0x3c |
| 29010 | GetSessionPort | 2 | 0x28 |
| 29016 | CopySessionClientDictionary | 6 | 0x38 |
| 32000 | NewConnectionPort | 11 | 0x40 |
| 32006 | GetEventShmem | 3 | 0x34 |
| 34003 | GetDisplaySystemState | 5 | 0x38 |
| 34006 | GetDisplayShmem | 4 | 0x40 |

Window geometry and order. `CreateWindow` is on the connection `NewConnectionPort` returns. AppKit does not use these routines for its own moves and orders on 26B123; see `display-transaction-wire.md`.

| wire | name | argc | max reply |
| --- | --- | --- | --- |
| 30263 | CreateWindow | 13 | 0x44 |
| 30005 | TerminateWindow | 2 | 0x24 |
| 30006 | MoveWindow | 4 | 0x24 |
| 30008 | MoveWindowList | 5 | 0x24 |
| 30010 | OrderWindow | 4 | 0x24 |
| 30011 | OrderWindowList | 7 | 0x24 |
| 30233 | OrderWindowListWithOperation | 5 | 0x24 |
| 30426 | OrderWindowListWithGroups | 7 | 0x24 |
| 30012 | SetWindowLevel | 3 | 0x24 |
| 30013 | GetWindowLevel | 3 | 0x28 |
| 30434 | SetWindowSubLevel | 3 | 0x24 |
| 30435 | GetWindowSubLevel | 3 | 0x28 |
| 30014 | FindWindow | 11 | 0x34 |
| 30028 | GetScreenRectForWindow | 6 | 0x34 |
| 30060 | GetWindowFrameBounds | 3 | 0x44 |
| 30046 | GetWindowTags | 3 | 0x2c |
| 30066 | GetWindowListWithTags | 9 | 0x102c |
| 30326 | CopyWindowsWithOptionsAndTags | 9 | 0x38 |
| 30460 | CopyWindowsWithOptionsAndTagsAndSpaceOptions | 8 | 0x38 |

There is no MIG routine named `SetWindowTags`. The client entries are `SLSSetWindowTags` (`0x1829ab900`), `SLSClearWindowTags` (`0x1829aba18`), `SLSGetWindowTags` (`0x1829abc20`), and `SLSTransactionSetWindowTags` (`0x182748784`).

Surfaces:

| wire | name | argc | max reply |
| --- | --- | --- | --- |
| 30090 | AddSurface | 3 | 0x28 |
| 30091 | RemoveSurface | 3 | 0x24 |
| 30092 | RemoveAllSurfaces | 2 | 0x24 |
| 30093 | BindSurface | 6 | 0x24 |
| 30094 | MoveSurface | 5 | 0x24 |
| 30095 | OrderSurface | 5 | 0x24 |
| 30099 | ShapeSurface | 9 | 0x24 |
| 30100 | ShapeSurfaceInline | 9 | 0x24 |
| 30101 | GetSurfaceBounds | 7 | 0x34 |
| 30104 | SetSurfaceOpacity | 4 | 0x24 |
| 30106 | SetSurfaceLayerBackingOptions | 6 | 0x24 |
| 30281 | SetSurfaceResolution | 4 | 0x24 |

Spaces:

| wire | name | argc | max reply |
| --- | --- | --- | --- |
| 30319 | AddWindowsToSpaces | 5 | 0x24 |
| 30320 | RemoveWindowsFromSpaces | 5 | 0x24 |
| 30321 | WillSwitchSpaces | 3 | 0x24 |
| 30322 | ShowSpaces | 3 | 0x24 |
| 30323 | HideSpaces | 3 | 0x24 |
| 30328 | SpaceCreate | 5 | 0x2c |
| 30329 | SpaceDestroy | 3 | 0x24 |
| 30335 | SpaceGetType | 4 | 0x28 |
| 30346 | SpaceSetTransform | 10 | 0x24 |
| 30374 | MoveWindowsToManagedSpace | 5 | 0x24 |
| 30412 | SpaceGetRect | 4 | 0x44 |
| 30413 | WindowGetPrimarySpaceRect | 3 | 0x44 |
| 30414 | SpaceCreateTile | 6 | 0x2c |

Cursor:

| wire | name | argc | max reply |
| --- | --- | --- | --- |
| 32016 | HideCursor | 2 | 0x24 |
| 32017 | ShowCursor | 3 | 0x24 |
| 32018 | ObscureCursor | 2 | 0x24 |
| 32019 | RevealCursor | 2 | 0x24 |
| 30124 | WarpCursorPosition | 4 | 0x24 |
| 30128 | SetRegisteredCursor | 2 | 0x24 |
| 30130 | RegisterCursorWithData | 15 | 0x28 |
| 30458 | SetCursorDragLock | 2 | 0x24 |
| 30459 | SetCursorRegionLock | 3 | 0x24 |
| 30475 | SetWindowCursorRestrictionShape | 4 | 0x24 |
| 30545 | SetCursorRestrictionMode | 2 | 0x24 |
| 30548 | SetCursorRestrictionOptions | 3 | 0x24 |
| 30649 | WarpCursorPositionAndKeepObscured | 3 | 0x24 |

Order-operation values, window-level values, space-type values, and cursor-restriction values are not in a decoded table.

## Window tag bits

`WSWindowTagBitMask` is two `UInt32`s. `SLSSetWindowTags` compares the bit argument with 32 and with 64, and passes a length of 64 into `SLSTransactionSetWindowTags`.

`PKGTransactionSetWindowTags` (`0x182a62e9c`) walks bits 0..63. It builds `1 << bit` (`movz w27, #1` at `0x182a62fe4`, `lsl w8, w27, w24` at `0x182a63000`) and loads `WSCheckWindowTagRights.tagRights + bit * 16` (`adrp`/`add` of `0x1e023ba88` at `0x182a62fec`, `add x10, x28, x24, lsl #4` at `0x182a63020`, compare `x24` with `0x40` at `0x182a630bc`).

The slot is the bit. File base `0x661bf0`. A zero slot has no name. The three u32s beside the name are the rest of the rights record. They are not given a further name here. `0xfffcfff8` is the stored word, not a decoded signed field.

| bit | name | word1 | word2 | word3 |
| --- | --- | --- | --- | --- |
| 0 | kCGSDocumentWindowTagBit | 0x200000 | 0x1 | 0x11 |
| 1 | kCGSFloatingWindowTagBit | 0x200000 | 0x1 | 0x11 |
| 2 | kCGSDoNotShowBadgeInDockTagBit | 0x200000 | 0x1 | 0x11 |
| 3 | kCGSDisableShadowTagBit | 0x400000 | 0xfffcfff8 | 0x11 |
| 4 | | 0 | 0 | 0 |
| 5 | kCGSSetsCursorInBackgroundTagBit | 0x200000 | 0x1 | 0x11 |
| 6 | kCGSWorksWhenModalTagBit | 0x200000 | 0x1 | 0x11 |
| 7 | kCGSAttachedWindowTagBit | 0x200000 | 0x5 | 0x11 |
| 8 | kCGSIgnoreAlphaForDraggingTagBit | 0x200000 | 0x1 | 0x11 |
| 9 | kCGSIgnoreForEventsTagBit | 0x200000 | 0x1 | 0x15 |
| 10 | kCGSOpaqueForEventsTagBit | 0x200000 | 0x1 | 0x11 |
| 11 | kCGSOnAllWorkspacesTagBit | 0x200000 | 0x1 | 0x11 |
| 12 | kCGSPointerEventsAvoidCPSTagBit | 0x200000 | 0x1 | 0x11 |
| 13 | kCGSKitVisibleTagBit | 0x200000 | 0x1 | 0x11 |
| 14 | kCGSHideOnDeactivateTagBit | 0x200000 | 0x1 | 0x11 |
| 15 | kCGSAvoidsActivationTagBit | 0x200000 | 0x1 | 0x11 |
| 16 | kCGSPreventsActivationTagBit | 0x200000 | 0x1 | 0x11 |
| 17 | kCGSIgnoresOptionTagBit | 0x200000 | 0x1 | 0x11 |
| 18 | kCGSIgnoresCycleTagBit | 0x200000 | 0x5 | 0x11 |
| 19 | kCGSDefersOrderingTagBit | 0x200000 | 0x1 | 0x11 |
| 20 | kCGSDefersActivationTagBit | 0x200000 | 0x1 | 0x11 |
| 21 | kCGSIgnoreAsFrontWindowTagBit | 0x200000 | 0x1 | 0x11 |
| 22 | kCGSEnableServerSideDragTagBit | 0x200000 | 0x1 | 0x11 |
| 23 | kCGSMouseDownEventsGrabbedTagBit | 0x200000 | 0x1 | 0x11 |
| 24 | kCGSDontHideTagBit | 0x200000 | 0x1 | 0x15 |
| 25 | kCGSDontDimWindowDisplayTagBit | 0x200000 | 0x1 | 0x11 |
| 26 | kCGSInstantMouserWindowTagBit | 0x200000 | 0x1 | 0x11 |
| 27 | kCGSWindowOwnerFollowsForeground | 0x200000 | 0x1 | 0x11 |
| 28 | kCGSActivationWindowLevelTagBit | 0x200000 | 0x1 | 0x11 |
| 29 | kCGSBringOwningApplicationForwardTagBit | 0x200000 | 0x1 | 0x11 |
| 30 | kCGSPermittedBeforeLoginTagBit | 0x200000 | 0x1 | 0x11 |
| 31 | kCGSModalWindowTagBit | 0x400000 | 0x1 | 0x11 |
| 32 | | 0 | 0 | 0 |
| 33 | kCGSFollowsUserTagBit | 0x200000 | 0x1 | 0x11 |
| 34 | kCGSWindowDoesNotCastMirrorReflectionTagBit | 0x200000 | 0x1 | 0x11 |
| 35 | kCGSMeshedWindowTagBit | 0x200000 | 0x1 | 0x11 |
| 36 | kCGSCoreDragIsDraggingWindowTagBit | 0x200000 | 0x1 | 0x11 |
| 37 | kCGSAvoidsCaptureTagBit | 0x200000 | 0x1 | 0x11 |
| 38 | kCGSIgnoreForExposeTagBit | 0x200000 | 0x1 | 0x11 |
| 39 | kCGSHiddenTagBit | 0x200000 | 0x1 | 0x11 |
| 40 | kCGSIncludeInCycleTagBit | 0x200000 | 0x1 | 0x11 |
| 41 | kCGSWantGesturesInBackground | 0x200000 | 0x1 | 0x11 |
| 42 | kCGSFullScreenTagBit | 0x200000 | 0x4 | 0x11 |
| 43 | kCGSWindowIsMagicZoomTagBit | 0x200000 | 0xfffcfff8 | 0x11 |
| 44 | kCGSSuperStickyTagBit | 0x400000 | 0x1 | 0x11 |
| 45 | | 0 | 0 | 0 |
| 46 | kSLSMenuBarTagBit | 0x200000 | 0x1 | 0x11 |
| 47 | kCGSMergesWithMenuBar | 0x200000 | 0x1 | 0x11 |
| 48 | kCGSNeverStickyTagBit | 0x200000 | 0x1 | 0x11 |
| 49 | kCGSDesktopPictureTagBit | 0x200000 | 0xfffcfff8 | 0x11 |
| 50 | kCGSIgnoresWorkspaceHeuristicsTagBit | 0x200000 | 0x1 | 0x10 |
| 51 | kCGSOrdersForwardWhenSurfaceFlushedTagBit | 0x600000 | 0x1 | 0x11 |
| 52 | | 0 | 0 | 0 |
| 53 | | 0 | 0 | 0 |
| 54 | kCGSDragsMovementGroupParentTagBit | 0x200000 | 0x1 | 0x11 |
| 55 | kCGSNeverFlattenSurfacesDuringSwipesTagBit | 0x200000 | 0x1 | 0x11 |
| 56 | kCGSFullScreenCapableTagBit | 0x200000 | 0x1 | 0x11 |
| 57 | kCGSFullScreenTileCapableTagBit | 0x400000 | 0x1 | 0x11 |
| 58 | | 0 | 0 | 0 |
| 59 | kSLSShareAlongWithParentTagBit | 0xc00000 | 0x1 | 0x11 |
| 60 | | 0 | 0 | 0 |
| 61 | | 0 | 0 | 0 |
| 62 | | 0 | 0 | 0 |
| 63 | | 0 | 0 | 0 |

The same function compares the bit with 37 (`kCGSAvoidsCaptureTagBit`) and 43 (`kCGSWindowIsMagicZoomTagBit`) before the generic mask update.

## Event type integers

Pointer array at file `0x66abc8`. The index is the array slot. Low 32 bits of each pointer are the cache-relative cstring.

| index | name |
| --- | --- |
| 0 | kCGSEventNull |
| 1 | kCGSEventLeftMouseDown |
| 2 | kCGSEventLeftMouseUp |
| 3 | kCGSEventRightMouseDown |
| 4 | kCGSEventRightMouseUp |
| 5 | kCGSEventMouseMoved |
| 6 | kCGSEventLeftMouseDragged |
| 7 | kCGSEventRightMouseDragged |
| 8 | kCGSEventMouseEntered |
| 9 | kCGSEventMouseExited |
| 10 | kCGSEventKeyDown |
| 11 | kCGSEventKeyUp |
| 12 | kCGSEventFlagsChanged |
| 13 | kCGSEventKitDefined |
| 14 | kCGSEventSystemDefined |
| 15 | kCGSEventApplicationDefined |
| 16 | kCGSEventTimer |
| 17 | kCGSEventCursorUpdate |
| 18 | kCGSEventJournaling |
| 19 | kCGSEventSuspend |
| 20 | kCGSEventResume |
| 21 | kCGSEventNotification |
| 22 | kCGSEventScrollWheel |
| 23 | kCGSEventTabletPointer |
| 24 | kCGSEventTabletProximity |
| 25 | kCGSEventOtherMouseDown |
| 26 | kCGSEventOtherMouseUp |
| 27 | kCGSEventOtherMouseDragged |
| 28 | kCGSEventZoom |

A second, shorter pointer run at file `0x666e38` continues 28 `kCGSEventZoom`, 29 `kCGSEventGesture`, 31 `kCGSEventDockControl`, 32 `kCGSEventFluidTouchGesture`. Slot 30 is absent from that run. `decode-session` stores the same integers under the short names, in two runs:

File `0x66b6e0`: 1 LMouseDown, 2 LMouseUp, 3 RMouseDown, 4 RMouseUp, 5 MouseMoved, 6 LMouseDragged, 7 RMouseDragged, 8 MouseEntered, 9 MouseExited, 10 KeyDown, 11 KeyUp, 12 FlagsChanged, 14 SysDefined.

File `0x66b7c0`, still one run, so the groups below share a record format and are split here only by the names:

| stored | name |
| --- | --- |
| 25 | OtherMouseDown |
| 26 | OtherMouseUp |
| 27 | OtherMouseDragged |
| 28 | Zoom |
| 29 | Gesture |
| 31 | FluidTouch |
| 0 | ApplicationDied |
| 1 | PowerOff |
| 2 | DisplayChanged |
| 3 | DisplayAsleep |
| 4 | DisplayAwake |
| 5 | ScreenDirtyBounds |
| 6 | HotKeyCombinationPressed |
| 7 | AuxMouseButtonsChanged |
| 8 | AuxBezelButtonsChanged |
| 9 | HotKeyCombinationReleased |
| 10 | EjectButtonPressed |
| 11 | SystemSleep |
| 12 | SystemRestart |
| 13 | SystemShutdown |
| 14 | Dock |
| 15 | AuxProximityMouseButtons |
| 100 | StickyKeysOn |
| 101 | StickyKeysOff |
| 102 | StickyKeysShift |
| 103 | StickyKeysControl |
| 104 | StickyKeysAlternate |
| 105 | StickyKeysCommand |
| 106 | StickyKeysRelease |
| 107 | StickyKeysToggleMouseDriving |
| 200 | SlowKeysStart |
| 201 | SlowKeysAbort |
| 202 | SlowKeysEnd |
| 1 | Began |
| 2 | Changed |
| 4 | Ended |
| 8 | Cancelled |
| 128 | MayBegin |
| 0 | None |
| 1 | Begin |
| 2 | Continue |

`decode-session` skips a 36-record run at file `0x660548` because that run is 8-byte aligned. Its stored integers differ from the table above:

| stored | name |
| --- | --- |
| 0 | Scroll |
| 6 | FluidTouchGesture |
| 27 | Force |
| 32 | GestureCancelled |
| 60 | GestureStarted |
| 61 | GestureEnded |
| 62 | GesturesFrameworkPhaseUpdate |
| 63 | LMouseDown |
| 1 | LMouseUp |
| 2 | RMouseDown |
| 3 | RMouseUp |
| 4 | MouseMoved |
| 5 | LMouseDragged |
| 6 | RMouseDragged |
| 7 | MouseEntered |
| 8 | MouseExited |
| 9 | KeyDown |
| 10 | KeyUp |
| 11 | FlagsChanged |
| 12 | KitDefined |
| 13 | SysDefined |
| 14 | AppDefined |
| 15 | Timer |
| 16 | CursorUpdate |
| 17 | DirectTouch |
| 18 | Suspend |
| 19 | Resume |
| 20 | Notification |
| 21 | ScrollWheel |
| 22 | TabletPointer |
| 23 | TabletProximity |
| 24 | OtherMouseDown |
| 25 | OtherMouseUp |
| 26 | OtherMouseDragged |
| 27 | Zoom |
| 28 | Gesture |

## Still unnamed

Space type, debug-option keys, cursor-restriction mode, and the three rights-record words. A captured `CreateWindow` body is in `display-transaction-wire.md`. AppKit sends an empty region and moves and orders the window through `SLSTxn` ops on the QuartzCore client port. Scene geometry stays on SHDP until the server parses those. The session relay is unchanged.

Window and surface field layouts, the order-operation and window-level result, and the QuartzCore routine names are in `display-compositor-fields.md`.
