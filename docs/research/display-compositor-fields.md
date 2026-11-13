# SkyLight compositor fields (26B123)

Carved SkyLight. Wire id, argc, and max reply come from `spelunker port decode-mig`. The listing prints max reply in hex with no `0x`. `descriptorCount` is 0 on every SkyLight routine and is not a port count.

Field offsets are what the stub loads. Request is `x0`. Reply is `x1`. `msgh_bits` is the u32 at 0. `msgh_size` is the u32 at 4. The connection is the header local port, the u32 at `0xc`, passed to `_CGXConnectionForPort` (`0x1828d09d4`). A simple message's body starts at `0x20`. `window_by_id` is `__ZL12window_by_idj` (`0x1829ef0e4`).

No coordinate axis is named. A u32 converted with `scvtf` is a scalar component. Scene geometry stays on the Shoji control messages.

## Window messages

Creates, destroys, moves, orders, levels, or returns a frame or shape.

| wire | name | argc | max reply | stub |
| --- | --- | --- | --- | --- |
| 30263 | CreateWindow | 13 | 0x44 | `0x182b43478` |
| 30005 | TerminateWindow | 2 | 0x24 | `0x182b324f0` |
| 30006 | MoveWindow | 4 | 0x24 | `0x182b32588` |
| 30007 | MoveWindowOnMatchingDisplayChangedSeed | 5 | 0x24 | `0x182b326f4` |
| 30008 | MoveWindowList | 5 | 0x24 | `0x182b32810` |
| 30009 | MoveWindowListOnMatchingDisplayChangedSeed | 6 | 0x24 | `0x182b329a0` |
| 30374 | MoveWindowsToManagedSpace | 5 | 0x24 | `0x182b4b098` |
| 30186 | SetWindowOriginRelativeToWindow | 6 | 0x24 | `0x182b3d770` |
| 30010 | OrderWindow | 4 | 0x24 | `0x182b32aec` |
| 30011 | OrderWindowList | 7 | 0x24 | `0x182b32bec` |
| 30233 | OrderWindowListWithOperation | 5 | 0x24 | `0x182b409d8` |
| 30426 | OrderWindowListWithGroups | 7 | 0x24 | `0x182b4f8cc` |
| 30168 | DoDeferredOrdering | 10 | 0x24 | `0x182b3c8b0` |
| 30169 | OrderFrontConditionally | 6 | 0x24 | `0x182b3c9b0` |
| 30177 | SetFrontWindow | 2 | 0x24 | `0x182b3cf68` |
| 30180 | ReorderWindows | 1 | 0x24 | `0x182b3d168` |
| 30012 | SetWindowLevel | 3 | 0x24 | `0x182b32cf8` |
| 30013 | GetWindowLevel | 3 | 0x28 | `0x182b32da0` |
| 30195 | SetWindowLevelForGroup | 3 | 0x24 | `0x182b3df98` |
| 30434 | SetWindowSubLevel | 3 | 0x24 | `0x182b4ff68` |
| 30435 | GetWindowSubLevel | 3 | 0x28 | `0x182b50010` |
| 30257 | SetWindowListSystemLevel | 5 | 0x24 | `0x182b42540` |
| 30028 | GetScreenRectForWindow | 6 | 0x34 | `0x182b33d80` |
| 30058 | GetWindowShape | 4 | 0x38 | `0x182b35700` |
| 30059 | GetWindowShapeBounds | 6 | 0x34 | `0x182b357b4` |
| 30060 | GetWindowFrameBounds | 3 | 0x44 | `0x182b358bc` |
| 30064 | GetWindowSnappingRects2 | 15 | 0x12060 | `0x182b35b34` |
| 30212 | GetSpecifiedWindowShape | 5 | 0x38 | `0x182b3ec98` |
| 30413 | WindowGetPrimarySpaceRect | 3 | 0x44 | `0x182b4e584` |

The image has no routine named `DestroyWindow`. `TerminateWindow` is the destroy. `CreateWindowDebugInfo` is wire 32051. It is debug info, not this create path. `BlockWindowOrdering` and `WindowIsOrderedIn` are a block and a query. Ordering-group add and remove are membership, not an order of the window.

Request layouts below are decoded for `CreateWindow`, `TerminateWindow`, `MoveWindow`, `OrderWindow`, `SetWindowLevel`, `GetScreenRectForWindow`, and `GetWindowFrameBounds`. The other rows in this table are named and sized only. No field offset is claimed for those sized-only rows.

## Surface messages

Adds, removes, binds, moves, orders, or shapes a surface.

| wire | name | argc | max reply | stub |
| --- | --- | --- | --- | --- |
| 30090 | AddSurface | 3 | 0x28 | `0x182b375f0` |
| 30091 | RemoveSurface | 3 | 0x24 | `0x182b377b0` |
| 30092 | RemoveAllSurfaces | 2 | 0x24 | `0x182b37850` |
| 30093 | BindSurface | 6 | 0x24 | `0x182b378e8` |
| 30094 | MoveSurface | 5 | 0x24 | `0x182b379a8` |
| 30095 | OrderSurface | 5 | 0x24 | `0x182b37c0c` |
| 30099 | ShapeSurface | 9 | 0x24 | `0x182b37e04` |
| 30100 | ShapeSurfaceInline | 9 | 0x24 | `0x182b37ec4` |

Flush, opacity, layer backing, and color profile are outside this set.

## CreateWindow

`__XCreateWindow`. Complex. Descriptor count at `0x18` is 1. `msgh_size` is `0x4c`. The out-of-line descriptor type byte at `0x27` is 1. The out-of-line size at `0x28` equals the u32 at `0x38`.

```
182b434b0: ldr w8, [x0]
182b434b4: tbz w8, #0x1f, reject
182b434bc: ldr w8, [x0, #0x18]
182b434c0: cmp w8, #0x1
182b434c8: ldr w8, [x20, #0x4]
182b434cc: cmp w8, #0x4c
182b434d4: ldrb w8, [x20, #0x27]
182b434d8: cmp w8, #0x1
182b434e0: ldr w8, [x20, #0x28]
182b434e4: ldr w9, [x20, #0x38]
182b434e8: cmp w8, w9
```

| offset | width | role |
| --- | --- | --- |
| `0xc` | 4 | connection port. `ldr w22, [x20, #0xc]` then `_CGXConnectionForPort` |
| `0x1c` | 8 | out-of-line address. `ldur x24, [x20, #0x1c]` |
| `0x28` | 4 | out-of-line size |
| `0x34` | 4 | `CGSBackingType` argument of `CGXWindow::new_window` |
| `0x38` | 4 | copy of the out-of-line size |
| `0x3c` | 4 | flag word passed as `w3` of `new_window` after the masks below |
| `0x40` | 8 | bit-tested word pair passed in `x2` of `set_window_list_tags` |
| `0x48` | 4 | loaded and unused |

The u32 at `0x34` must be `<= 5`, and `(1 << value) & 0x2c` must be nonzero. The values that pass are 2, 3, and 5. The image does not name them.

```
182b434fc: ldr w23, [x20, #0x34]
182b43504: cmp w23, #0x5
182b43510: lsl w8, w8, w23
182b43514: mov w9, #0x2c
182b43518: tst w8, w9
182b4368c: mov x1, x23
182b43694: bl CGXWindow::new_window(CGXConnection*, CGSBackingType, CGSRegionObject*, int)
```

The flag word at `0x3c` is tested against `0x2400`, `0x1200`, and `0x900`, then masked with `0x3ffff` and `0xffffff3f`. Those bits are not named here.

```
182b4352c: ldr w27, [x20, #0x3c]
182b43654: mov w8, #0x2400
182b43658: tst w27, w8
182b43660: mov w9, #0x1200
182b4366c: mov w10, #0x900
182b43678: and w11, w27, #0x3ffff
182b4367c: and w11, w11, #0xffffff3f
```

The u64 at `0x40` is split and tested (`lsr`, `tbnz` of high bit 0, `tbz` of high bit 15, `tbnz` of low bit 4). The packed value is `x2` of `CGXWindow::set_window_list_tags`. `w3` of that call is 0. The symbol's later parameters are `unsigned long`, `WSWindowTagBitMask`, and `bool`. The uses are bit tests, not `scvtf`, so this word is not a coordinate pair. Tag bit names already recorded for the rights words stay in `display-mig-map.md`.

```
182b436b4: ldr x24, [x20, #0x40]
182b436b8: lsr x25, x24, #32
182b43728: orr x2, x25, x26
182b43730: mov w3, #0x0
182b43734: bl CGXWindow::set_window_list_tags(...)
```

`ldr w21, [x20, #0x48]` is replaced by `ldr x21, [x8, #0x10]` before any use.

Bytes `0x2c..0x33` are not loaded.

The out-of-line buffer is passed to the region constructor and then as the `CGSRegionObject*` of `new_window`. The stub does not load a rectangle out of it.

```
182b43524: ldur x24, [x20, #0x1c]
182b43528: ldr w25, [x20, #0x28]
182b4363c: bl <region constructor>
182b43690: mov x2, x24
```

Request window id: absent. Inline four-component rectangle: absent.

Reply size is set to `0x44` (`mov w9, #0x44`). `reply+0x30` receives the low 32 bits of the first word of the `new_window` object (`ldr w8, [x23]` / `str w8, [x19, #0x30]`). `reply+0x1c` is `_WSWindowGetShmemReference`. `reply+0x3c` is `_WSGetSharedWindowState`. `reply+0x40` is `_WSWindowGetColorProfileID`.

### Client side

`_SLSNewWindowWithOpaqueShapeAndContext` (`0x1829a5ecc`) builds the region and the reply roles:

- `fcvt d0, s9` / `fcvt d1, s8` then the stub at `0x18807eff0`, whose GOT slot is `_ptr._CGRegionCreateWithOffset` (`0x1e2069498`). The shape argument is offset by the two float arguments. `_SLSRegionPerformWithSerializedBytes` sends that region as the out-of-line buffer.
- After the reply, the stub at `0x18807f0b0` (GOT `_ptr._CGRegionGetBoundingBox`, `0x1e20694f8`) on that region gives the origin passed to `_window_set_cached_origin`. The region's bounding box origin is the window origin.
- The send block (`0x182996184`, message at `sp+0x18`, reply id checked against `0x769b` = 30363) stores reply `+0x30` into the byref that becomes `w1` of `_CGSWindowConstructInternal` and of `_SLSSetWindowClientPerceivedType`. Reply `+0x30` is the new window id. Reply `+0x40` goes to `_CGSColorSpaceRegistryCopyColorSpace`, which agrees with the server's color-profile store.
- Request `+0x34` is the backing type from the block (`stp w21, w19, [sp, #0x4c]`). `+0x3c` is `w22 | w23`, the flag word.

AppKit on 27.2 sends this region empty and sets position and shape through `SLSTxn` ops instead. See `display-transaction-wire.md`.

## TerminateWindow

`__XTerminateWindow` at `0x182b324f0`. Simple. `msgh_size` must be `0x24`. The only body load is the window id. A request rectangle is absent.

```
182b32508: ldr w8, [x0]
182b3250c: tbnz w8, #0x1f, 0x182b32560
182b32510: ldr w8, [x0, #0x4]
182b32514: cmp w8, #0x24
182b3251c: ldr w21, [x0, #0xc]
182b32520: ldr w0, [x0, #0x20]
182b32524: bl 0x1829ef0e4 <__ZL12window_by_idj>
182b32530: bl 0x1828d09d4 <_CGXConnectionForPort>
182b32544: bl 0x18286485c <_connection_holds_rights_on_window>
182b32554: bl 0x1829ed648 <__ZN9CGXWindow14release_windowEP13CGXConnectionPS_>
182b32558: str wzr, [x19, #0x20]
```

| offset | width | role |
| --- | --- | --- |
| `0xc` | 4 | connection. `ldr w21, [x0, #0xc]` then `_CGXConnectionForPort` |
| `0x20` | 4 | window id. `ldr w0, [x0, #0x20]` then `window_by_id` |

No other request word is loaded. The size check `cmp w8, #0x24` ends the body at that one u32. On the rights check passing, the window object is passed to `CGXWindow::release_window`. The reply stores zero at `reply+0x20` and no frame.

## MoveWindow

`__XMoveWindow`. Simple (`tbnz` of bit 31 rejects). `msgh_size` must be `0x2c`, so the body is three u32s.

```
182b325c8: ldr w8, [x0, #0x4]
182b325cc: cmp w8, #0x2c
182b325d4: ldr w0, [x22, #0xc]
182b325e0: ldr w0, [x22, #0x20]
182b325e4: bl window_by_id
182b325ec: ldp w23, w22, [x22, #0x24]
182b3265c: scvtf d2, w23
182b32660: fsub d0, d0, d2
182b32668: scvtf d0, w22
182b3266c: fsub d0, d1, d0
182b326a8: bl _CGXMoveWindowList
```

| offset | width | role |
| --- | --- | --- |
| `0xc` | 4 | connection |
| `0x20` | 4 | window id |
| `0x24` | 4 | scalar subtracted from the first shape double |
| `0x28` | 4 | scalar subtracted from the second shape double |

A four-component rectangle is absent. Nothing is loaded past `0x28`, and `msgh_size` `0x2c` ends there.

`_SLSMoveWindow` (`0x1829a7208`, `cid, wid, const CGPoint *`) names the axes. `ldp d0, d1, [x2]` loads `x, y`. `fcvtzs` truncates each to `w22`, `w23`. The message is at `sp`: `stp w20, w22, [sp, #0x20]` puts wid at `0x20` and x at `0x24`. `str w23, [sp, #0x28]` puts y at `0x28`. `msgh_id` is `0x7536` (30006). Send size is `0x2c`.

| offset | axis |
| --- | --- |
| `0x24` | x, `int32`, truncated toward zero |
| `0x28` | y, `int32`, truncated toward zero |

## OrderWindow

`__XOrderWindow`. Simple. `msgh_size` must be `0x2c`. No float load.

```
182b32b28: cmp w8, #0x2c
182b32b30: ldr w20, [x0, #0xc]
182b32b34: ldp w21, w23, [x0, #0x20]
182b32b38: ldr w24, [x0, #0x28]
182b32b3c: mov x0, x21
182b32b40: bl window_by_id
182b32b70: stp w23, w21, [sp, #0x10]
182b32b74: str w24, [sp, #0xc]
182b32b78: add x1, sp, #0x14
182b32b7c: add x2, sp, #0x10
182b32b80: add x3, sp, #0xc
182b32b90: bl CGXOrderWindowListSpaceSwitchOptions(...)
```

`c++filt` of that callee is `CGXOrderWindowListSpaceSwitchOptions(CGXConnection*, unsigned int const*, CGSOrderOp const*, unsigned int const*, unsigned int, bool)`. `x1` points at the window id. `x2` points at the u32 at `0x24`, which is the `CGSOrderOp`. `x3` points at the u32 at `0x28`.

`_SLSOrderWindow` (`0x1829a77f4`, `cid, wid, op, relative`) stores `w1` (wid), `w2` (op), and `w3` into one-element arrays and calls `_SLSOrderWindowList` with count 1. `w3` is the third array, in the same position as the server's third pointer (the u32 at `0x28`). `SLSOrderWindow`'s fourth argument is the relative window. The live `OrderWindowGroup` transaction op carries a window id in the same slot (`display-transaction-wire.md`). The u32 at `0x28` is the relative window id.

| offset | width | role |
| --- | --- | --- |
| `0xc` | 4 | connection |
| `0x20` | 4 | window id |
| `0x24` | 4 | `CGSOrderOp` |
| `0x28` | 4 | relative window id |

A rectangle is absent. The integer values of `CGSOrderOp` are not in the stub. On the live transaction wire, AppKit sent 1 for above, -1 for below, and 0 for out (`display-transaction-wire.md`).

## SetWindowLevel

`__XSetWindowLevel`. Simple. `msgh_size` must be `0x28`.

```
182b32d1c: cmp w8, #0x28
182b32d28: ldp w8, w20, [x0, #0x20]
182b32d30: bl window_by_id
182b32d68: mov x2, x20
182b32d6c: bl _PKGWindowSetLevel
```

| offset | width | role |
| --- | --- | --- |
| `0x20` | 4 | window id |
| `0x24` | 4 | level argument |

The stub does not name that integer.

## GetScreenRectForWindow

Simple. `msgh_size` must be `0x24`. The only body load is the window id at `0x20` (`ldr w0, [x0, #0x20]` / `bl window_by_id`). A request rectangle is absent.

The reply stores four `f32` values after `CGXWindow::screen_rect_from_rect(CGRect)`. Reply size is `0x34`.

```
182b33df0: str s0, [x19, #0x24]
182b33e0c: str s0, [x19, #0x28]
182b33e28: str s0, [x19, #0x2c]
182b33e44: str s0, [x19, #0x30]
182b33e5c: mov w8, #0x34
```

The four stores do not name the axes. `GetWindowShape`, `GetWindowShapeBounds`, `GetSpecifiedWindowShape`, `WindowGetPrimarySpaceRect`, and `GetWindowSnappingRects2` are named and sized only.

## GetWindowFrameBounds

`__XGetWindowFrameBounds` at `0x182b358bc`. Simple. `msgh_size` must be `0x24`. The only body load is the window id. The stub does not load the connection u32 at `0xc`. A request rectangle is absent.

```
182b358d8: ldr w8, [x0]
182b358dc: tbnz w8, #0x1f, 0x182b3592c
182b358e0: ldr w8, [x0, #0x4]
182b358e4: cmp w8, #0x24
182b358ec: ldr w0, [x0, #0x20]
182b358f0: bl 0x1829ef0e4 <__ZL12window_by_idj>
182b358f8: bl 0x1829f18cc <__ZN9CGXWindow20clipped_frame_boundsEv>
182b35994: stur d0, [x19, #0x24]
182b35998: stur d2, [x19, #0x2c]
182b3599c: stur d1, [x19, #0x34]
182b359a0: stur d3, [x19, #0x3c]
182b359a4: str wzr, [x19, #0x20]
182b359b8: mov w8, #0x44
182b359bc: str w8, [x19, #0x4]
```

| offset | width | role |
| --- | --- | --- |
| `0x20` | 4 | window id. `ldr w0, [x0, #0x20]` then `window_by_id` |
| reply `0x24` | 8 | x |
| reply `0x2c` | 8 | y |
| reply `0x34` | 8 | width |
| reply `0x3c` | 8 | height |

`clipped_frame_bounds` returns a `CGRect` in `d0..d3`. The stub parks them (`mov v10, v0`, `mov v11, v1`, `mov v8, v2`, `mov v9, v3`), then reselects with `fcsel d0, d1, d10` (x), `fcsel d2, d1, d11` (y), `fcsel d1, d3, d8` (width). The stores then put x at `0x24`, y at `0x2c`, width at `0x34`, and height at `0x3c`. The `fcsel` alternative is 0 or `+inf` (`0x7ff0000000000000`), used when the rect test at `0x18807ee90` is nonzero.

The client agrees. `_SLSGetWindowFrameBounds` (`0x1829ad1b8`) receives at `sp+0xc`, loads `ldp q0, q2, [sp, #0x30]` (reply `0x24..0x43`), and returns `d0 = q0.lo`, `d1 = q0.hi`, `d2 = q2.lo`, `d3 = q2.hi` as the `CGRect`. Reply size is `0x44`. These are reply results, not a request rectangle.

## AddSurface

`__XAddSurface`. Simple. `msgh_size` must be `0x24`. The only body load is the window id.

```
182b37618: cmp w8, #0x24
182b37620: ldr w20, [x0, #0xc]
182b37624: ldr w0, [x0, #0x20]
182b37628: bl window_by_id
```

Request surface id: absent. Rectangle: absent.

The stub stores a global counter at the new object's `+0x18` and copies that word to `reply+0x24`. Reply size is `0x28`.

```
182b376a4: ldr w9, [x8, #0xba4]
182b376b0: stp w9, wzr, [x20, #0x18]
182b37758: ldr w8, [x20, #0x18]
182b3775c: stp wzr, w8, [x19, #0x20]
182b37770: mov w8, #0x28
```

`stp wzr, w8, [x19, #0x20]` stores two u32s. The instruction immediate is `#0x20`. The second register, `w8`, lands at `reply+0x24`. `MoveSurface` compares its request u32 at `0x24` with object `+0x18`, so that reply word is the surface id.

## RemoveSurface

`__XRemoveSurface`. Simple. `msgh_size` must be `0x28`.

```
182b377d4: cmp w8, #0x28
182b377e0: ldp w8, w20, [x0, #0x20]
182b377e8: bl window_by_id
182b37810: mov x1, x20
182b37814: bl _WSRemoveSurface
```

| offset | width | role |
| --- | --- | --- |
| `0x20` | 4 | window id |
| `0x24` | 4 | argument of `_WSRemoveSurface` |

Rectangle: absent. The same body slot is the surface id `MoveSurface` compares with object `+0x18`.

## RemoveAllSurfaces

`__XRemoveAllSurfaces`. Simple. `msgh_size` must be `0x24`. The only body load is the window id at `0x20` (`ldr w0, [x0, #0x20]` / `bl window_by_id` / `bl _WSRemoveAllSurfaces`). Surface id: absent. Rectangle: absent.

## BindSurface

`__XBindSurface`. Simple. `msgh_size` must be `0x34`. No float load.

```
182b37914: cmp w8, #0x34
182b3791c: ldr w25, [x0, #0xc]
182b37920: ldp w8, w20, [x0, #0x20]
182b37924: ldp w21, w22, [x0, #0x28]
182b37928: ldr w23, [x0, #0x30]
182b37930: bl window_by_id
182b37958: mov x1, x20
182b3795c: mov x2, x21
182b37960: mov x3, x22
182b37964: mov x4, x23
182b37968: bl _WSBindSurface
```

| offset | width | role |
| --- | --- | --- |
| `0x20` | 4 | window id |
| `0x24` | 4 | `x1` of `_WSBindSurface`, unnamed |
| `0x28` | 4 | `x2`, unnamed |
| `0x2c` | 4 | `x3`, unnamed |
| `0x30` | 4 | `x4`, unnamed |

A four-component rectangle is absent. `_WSBindSurface` does not name the four integers. The surface-id role of `0x24` is not shown by a compare in this stub.

## MoveSurface

`__XMoveSurface`. Simple. `msgh_size` must be `0x30`. After the loads below, `x0` is overwritten by `window_by_id`, and the rest of the stub through its return loads no further request field.

```
182b379dc: cmp w8, #0x30
182b379e4: ldr w21, [x0, #0xc]
182b379e8: ldp w8, w22, [x0, #0x20]
182b379ec: ldp w23, w24, [x0, #0x28]
182b379f4: bl window_by_id
182b37a28: scvtf d8, w23
182b37a2c: scvtf d9, w24
182b37a30: ldr w8, [x21, #0x18]
182b37a34: cmp w8, w22
182b37aa0: ldp d0, d1, [x21, #0x48]
182b37abc: fsub d10, d8, d0
182b37ac0: fsub d11, d9, d1
182b37b28: stp d8, d9, [x21, #0x48]
```

| offset | width | role |
| --- | --- | --- |
| `0x20` | 4 | window id |
| `0x24` | 4 | surface id, compared with object `+0x18` |
| `0x28` | 4 | x, written into the pair at object `+0x48` |
| `0x2c` | 4 | y, the other scalar of that pair |

A four-component rectangle is absent.

`_SLSMoveSurface` (`0x1829b1108`, `cid, wid, sid`, then the point in `d0`, `d1`) floors each component (`fcvtms w8, d9` from `d0`, `fcvtms w9, d8` from `d1`). With the message at `sp+0x8`, `stp w21, w20, [sp, #0x28]` puts wid at `0x20` and sid at `0x24`. `stp w8, w9, [sp, #0x30]` puts `d0` at `0x28` and `d1` at `0x2c`. `msgh_id` is `0x758e` (30094). Send size is `0x30`. A `CGPoint` passed by value arrives as x in `d0`, y in `d1`.

## OrderSurface

`__XOrderSurface`. Simple. `msgh_size` must be `0x30`. No float load. `_WSOrderSurface` has no `CGSOrderOp` in its symbol.

```
182b37c34: cmp w8, #0x30
182b37c40: ldp w8, w20, [x0, #0x20]
182b37c44: ldp w21, w22, [x0, #0x28]
182b37c4c: bl window_by_id
182b37c74: mov x1, x20
182b37c78: mov x2, x21
182b37c7c: mov x3, x22
182b37c80: bl _WSOrderSurface
```

| offset | width | role |
| --- | --- | --- |
| `0x20` | 4 | window id |
| `0x24` | 4 | `x1`, unnamed |
| `0x28` | 4 | `x2`, unnamed |
| `0x2c` | 4 | `x3`, unnamed |

Rectangle: absent. Order-operation role: absent from this symbol.

## ShapeSurface and ShapeSurfaceInline

Both call `__CGXShapeSurfaceInline` (`0x182a1dc2c`). The callee names the registers:

```
182a1dc64: mov x24, x1
182a1dc70: mov x0, x24
182a1dc74: bl window_by_id
182a1dc60: mov x20, x2
182a1dcbc: scvtf d0, w23
182a1dcc0: scvtf d1, w22
182a1dcc4: scvtf d2, w21
182a1dcc8: scvtf d3, w19
182a1dcd0: mov x1, x20
182a1dcd4: mov x2, x25
182a1dcd8: bl _WSShapeSurface
```

`x1` is the window id. `x2` is the unnamed integer argument of `_WSShapeSurface`. `x3`..`x6` are four u32s converted to `d0`..`d3`. The axes are not named. `x7` is the shape buffer. The callee turns that buffer into the region passed as `x2` of `_WSShapeSurface` and does not load coordinates out of it.

`__XShapeSurface` is complex. Count at `0x18` is 1. `msgh_size` is `0x50`. Type byte `0x27` is 1. The out-of-line size at `0x28` equals the u32 at `0x4c`. Bytes `0x2c..0x33` are not loaded.

```
182b37e2c: cmp w8, #0x1
182b37e38: cmp w8, #0x50
182b37e44: cmp w8, #0x1
182b37e4c: ldr w8, [x20, #0x28]
182b37e50: ldr w9, [x20, #0x4c]
182b37e54: cmp w8, w9
182b37e5c: ldr w0, [x20, #0xc]
182b37e60: ldp w1, w2, [x20, #0x34]
182b37e64: ldp w3, w4, [x20, #0x3c]
182b37e68: ldp w5, w6, [x20, #0x44]
182b37e6c: ldur x7, [x20, #0x1c]
```

| offset | width | role |
| --- | --- | --- |
| `0xc` | 4 | connection |
| `0x1c` | 8 | out-of-line shape address |
| `0x28` | 4 | out-of-line size |
| `0x34` | 4 | window id |
| `0x38` | 4 | unnamed integer argument of `_WSShapeSurface` |
| `0x3c` | 4 | first converted component (`d0`) |
| `0x40` | 4 | second (`d1`) |
| `0x44` | 4 | third (`d2`) |
| `0x48` | 4 | fourth (`d3`) |
| `0x4c` | 4 | size copy, compared with the out-of-line size |

`__XShapeSurfaceInline` is simple and variable size. `msgh_size + (-0x403d)` compared unsigned-below with `-0x4001` rejects a size under `0x3c`. The count is the u32 at `0x38`. The accept path also requires `count <= 0x4000`, `msgh_size - 0x3c >= count`, and `msgh_size == ((count + 3) & ~3) + 0x3c`.

```
182b37ee8: mov w9, #-0x403d
182b37eec: mov w10, #-0x4001
182b37ef0: add w9, w8, w9
182b37ef4: cmp w9, w10
182b37ef8: b.lo reject
182b37efc: ldr w9, [x0, #0x38]
182b37f00: sub w10, w8, #0x3c
182b37f04: cmp w9, #0x4, lsl #12
182b37f08: ccmp w10, w9, #0x0, ls
182b37f0c: add w10, w9, #0x3
182b37f10: and w10, w10, #0xfffc
182b37f14: add w10, w10, #0x3c
182b37f18: ccmp w8, w10, #0x0, hs
182b37f48: ldr w8, [x0, #0xc]
182b37f4c: ldp w1, w2, [x0, #0x20]
182b37f50: ldp w3, w4, [x0, #0x28]
182b37f54: ldp w5, w6, [x0, #0x30]
182b37f5c: add x7, x0, #0x3c
```

| offset | width | role |
| --- | --- | --- |
| `0xc` | 4 | connection |
| `0x20` | 4 | window id |
| `0x24` | 4 | unnamed integer argument of `_WSShapeSurface` |
| `0x28` | 4 | first converted component (`d0`) |
| `0x2c` | 4 | second (`d1`) |
| `0x30` | 4 | third (`d2`) |
| `0x34` | 4 | fourth (`d3`) |
| `0x38` | 4 | inline byte count |
| `0x3c` | count | shape bytes, not parsed by the stub |

## Order operations and window levels

The image has no integer-to-name table for either.

`CGSOrderOp` occurs as a type in the mangled order callees, including `CGXOrderWindowListSpaceSwitchOptions`. A cstring scan of the carved image for `kCGSOrder`, `OrderAbove`, `OrderBelow`, `OrderOut`, `OrderFront`, `OrderBack`, `kCGNormal`, `kCGDesktop`, and `NSNormalWindowLevel` found no such string. The hits that look like assignments are ObjC encodings and `-[SLSWMBridgedWindow setWindowLevel:]`. None stores an order integer.

`_SLWindowLevelForKey` (`0x182941678`) bounds the key with `cmp w0, #0x15` and loads `ldr w0, [x8, w0, uxtw #2]` from `0x182c21000 + 0xd78` (`0x182c21d78`, file `0x58ed78`). Twenty-two u32s, keys 0..21. No name is stored beside them.

Keys 0..20 are the public `CGWindowLevelKey` enum in the SDK's `CoreGraphics/CGWindowLevel.h`, in order. Every value equals that header's level macro (`kCGMinimumWindowLevel` = `INT32_MIN + 5`, `kCGDesktopWindowLevel` = minimum + 20, `kCGDesktopIconWindowLevel` = desktop + 20, `kCGMaximumWindowLevel` = `INT32_MAX - 16`, `kCGCursorWindowLevel` = maximum - 1). The SDK stops at `kCGNumberOfWindowLevelKeys` = 21. Key 21 has no public name.

| key | bits | value | SDK key |
| --- | --- | --- | --- |
| 0 | `0x80000000` | `INT32_MIN` | `kCGBaseWindowLevelKey` |
| 1 | `0x80000005` | `INT32_MIN + 5` | `kCGMinimumWindowLevelKey` |
| 2 | `0x80000019` | `INT32_MIN + 25` | `kCGDesktopWindowLevelKey` |
| 3 | `0xffffffec` | -20 | `kCGBackstopMenuLevelKey` |
| 4 | `0x0` | 0 | `kCGNormalWindowLevelKey` |
| 5 | `0x3` | 3 | `kCGFloatingWindowLevelKey` |
| 6 | `0x3` | 3 | `kCGTornOffMenuWindowLevelKey` |
| 7 | `0x14` | 20 | `kCGDockWindowLevelKey` |
| 8 | `0x18` | 24 | `kCGMainMenuWindowLevelKey` |
| 9 | `0x19` | 25 | `kCGStatusWindowLevelKey` |
| 10 | `0x8` | 8 | `kCGModalPanelWindowLevelKey` |
| 11 | `0x65` | 101 | `kCGPopUpMenuWindowLevelKey` |
| 12 | `0x1f4` | 500 | `kCGDraggingWindowLevelKey` |
| 13 | `0x3e8` | 1000 | `kCGScreenSaverWindowLevelKey` |
| 14 | `0x7fffffef` | `INT32_MAX - 16` | `kCGMaximumWindowLevelKey` |
| 15 | `0x66` | 102 | `kCGOverlayWindowLevelKey` |
| 16 | `0xc8` | 200 | `kCGHelpWindowLevelKey` |
| 17 | `0x13` | 19 | `kCGUtilityWindowLevelKey` |
| 18 | `0x8000002d` | `INT32_MIN + 45` | `kCGDesktopIconWindowLevelKey` |
| 19 | `0x7fffffee` | `INT32_MAX - 17` | `kCGCursorWindowLevelKey` |
| 20 | `0x5dc` | 1500 | `kCGAssistiveTechHighWindowLevelKey` |
| 21 | `0x3e7` | 999 | none in the SDK |

Whether the `SetWindowLevel` argument at `0x24` is a key or a level value is not checked.

`kCGSActiveWindowLevel` and `kCGSInactiveWindowLevel` appear only in `SLSSetWindowProperty` format strings (`%d`). They do not assign these keys.

## Pixel handoff

Two connections.

SkyLight session port `com.apple.windowserver.active`:

| wire | name | argc | max reply | live reply |
| --- | --- | --- | --- | --- |
| 34006 | GetDisplayShmem | 4 | 0x40 | 34106, 64 bytes, 3 descriptors |
| 32006 | GetEventShmem | 3 | 0x34 | 32106, 52 bytes, 2 descriptors |

`GetDisplayShmem` is the SkyLight shared-memory handoff. `GetEventShmem` is event shared memory on that same port. Neither request is a window rectangle. The live sizes are the ones already recorded in `display-session-messages.md`.

The carved SkyLight image imports `_CARenderServerGetInfo`, `_CARenderServerGetPort`, `_CARenderServerRegister`, `_CARenderServerSetRootQueue`, and `_CARenderServerStart`. Those are import names, not MIG ids. `IOSurface` in that image is a linked framework path and property strings, not a MIG id.

QuartzCore is the other handoff. The guest looks up `com.apple.CARenderServer`. `decode-mig` on that image's subsystem `40200..40295` (max reply `0x448`) names the render and display-memory routines:

| wire | name | argc | max reply |
| --- | --- | --- | --- |
| 40221 | RenderDisplaySurface | 23 | 0x2c |
| 40222 | RenderDisplayShmem | 30 | 0x2c |
| 40223 | RenderDisplayLayerSurface | 22 | 0x2c |
| 40224 | RenderDisplayLayerShmem | 30 | 0x2c |
| 40225 | RenderDisplayContextListSurface | 22 | 0x2c |
| 40226 | RenderDisplayContextListShmem | 30 | 0x2c |
| 40277 | GetDisplayStateShmem | 12 | 0x38 |
| 40293 | GetDisplayInfoShmem | 12 | 0x38 |

The ids seen on the live `CARenderServer` connection are in the same table: `40202` `RegisterClient` (argc 22, max reply `0x90`), `40208` `CreateFencePort` (11, `0x38`), `40255` `GetNeededAlignment` (10, `0x28`), `40274` `GetMaxRenderableIOSurfaceSize` (12, `0x30`). Their argument layouts are not decoded.

## Known and blocked

Known well enough to implement the parse, not a filled scene:

- Window id at `0x20` for `TerminateWindow`, `MoveWindow`, `OrderWindow`, `SetWindowLevel`, `GetWindowFrameBounds`, `AddSurface`, `RemoveSurface`, `RemoveAllSurfaces`, `BindSurface`, `MoveSurface`, `OrderSurface`, and `ShapeSurfaceInline`. `ShapeSurface` carries it at `0x34`. `GetScreenRectForWindow` carries it at `0x20`.
- Destroy: `TerminateWindow` loads that window id and calls `CGXWindow::release_window`. No request rectangle.
- `MoveWindow`: x at `0x24`, y at `0x28`, `int32`, from `SLSMoveWindow`'s `CGPoint`.
- `OrderWindow`: `CGSOrderOp` at `0x24`, relative window id at `0x28`.
- `SetWindowLevel`'s argument at `0x24`. The 22 level keys: 0..20 are the SDK `CGWindowLevelKey` names.
- `GetWindowFrameBounds` reply: x, y, width, height `f64` at `reply+0x24`, `0x2c`, `0x34`, `0x3c`.
- `CreateWindow`: the out-of-line buffer is a serialized `CGRegion` already offset by the origin. Its bounding box is the frame. The new window id is `reply+0x30`. Region bytes are in `display-transaction-wire.md`.
- Surface id from `AddSurface` `reply+0x24` (second word of `stp wzr, w8, [x19, #0x20]`), `RemoveSurface` `0x24`, and `MoveSurface` `0x24`. `MoveSurface`: x at `0x28`, y at `0x2c`, floored.
- `ShapeSurface` / `ShapeSurfaceInline`'s four converted components and the shape buffer (out-of-line at `0x1c`, or inline at `0x3c`).
- Pixel handoff ids above: SkyLight `GetDisplayShmem` `34006` on `com.apple.windowserver.active`, and the QuartzCore render messages on `com.apple.CARenderServer`.
- AppKit's own moves and orders: not these routines. They are `SLSTxn` ops in QuartzCore `40004` on the port `RegisterClient` returns (`display-transaction-wire.md`). Op bytes are the commit dispatch-table ops. `CGSOrderOp` there: 1 above, -1 below, 0 out.

Blocked:

- Axis order of the four `ShapeSurface` components and the four `GetScreenRectForWindow` reply floats.
- `OrderSurface` does not mark which argument is the operation. `DoDeferredOrdering`, `OrderFrontConditionally`, `SetFrontWindow`, and `ReorderWindows` are sized only.
- Level key 21 (`0x3e7`) has no public name. Whether the `SetWindowLevel` integer is a key or a level is not checked. `SetWindowListSystemLevel` is sized only.
- `BindSurface`'s four extra u32s and `OrderSurface`'s three extra u32s.
- The integer argument of `_WSShapeSurface`.
- QuartzCore argument layouts, including the `40004` routine that carries `SLSTxn`.
- `SetWindowOriginRelativeToWindow` is sized only. `GetWindowShape`, `GetWindowShapeBounds`, `GetSpecifiedWindowShape`, `WindowGetPrimarySpaceRect`, and `GetWindowSnappingRects2` are sized only.

The display server sources were not given an invented rectangle. Scene geometry stays on the Shoji control messages until the server parses `SLSTxn`.
