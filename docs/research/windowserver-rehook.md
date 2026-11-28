# Reloading a resident WindowServer payload

Checked 2026-11-15. The host notification was `Stale_Payload`: a Shoji image is already mapped and the current status file does not prove a gate. A second `shoji --ws-attach` refuses that image. This note is why a second inline patch is not a substitute for a new WindowServer process.

## What the published mechanisms actually do

Linux livepatch stacks a second patch behind one ftrace entry. The handler is registered once. Later patches append `func_stack` and the handler picks the implementation. They do not rewrite the prologue a second time. Before a task switches, `klp_check_stack_func` rejects the switch when the stack still contains the function about to be patched, or, on unpatch, the function about to be removed. If another patch is already stacked, the check looks for the previous patch's `new_func`, because that is the code actually running. Module removal is allowed only after a transition finishes without `force`. `force` clears the pending flag and then removal stays disabled, because a task may still be sleeping in the old code.

Source: `Documentation/livepatch/livepatch.rst` in torvalds/linux (sections 3 and 5.2–5.5) and `kernel/livepatch/transition.c` `klp_check_stack_func`.

Microsoft Detours rewrites the target prologue once and keeps the stolen instructions in a trampoline. `DetourUpdateThread` enlists threads so that, at commit, an instruction pointer inside the rewritten target bytes or the trampoline is moved. Threads that were not enlisted are not updated and may execute a mix of the old and new bytes. That update does not cover a return address deeper in the old detour. Detaching the DLL while such a frame exists is left to the caller.

Source: Microsoft Research Detours documentation, `DetourUpdateThread` remarks; Hunt and Brubacher, "Detours: Binary Interception of Win32 Functions", 3rd USENIX Windows NT Symposium, 1999. The return-address gap is the open question in microsoft/Detours issue 152.

MinHook suspends the other threads and rewrites an instruction pointer that lands in the prologue or the trampoline (`Freeze` in `src/hook.c`). Issue 104 shows the snapshot race: a thread created after the snapshot and before the resume is not suspended and can execute the bytes mid-write.

## What Shoji does

`install_observer` returns status 24 when the first 16 bytes of the ordering entry no longer match the original SkyLight prologue (`matches_ordering_entry`). The transaction-gate installer returns status 10 when the dispatch pair no longer matches the original words. The image scan treats any mapped Shoji payload as resident and `--ws-attach` stops with `Stale_Payload` instead of loading a second image. `restore_inline_loop_via_alias` runs only while the install barrier is held, and `teardown_quiescent` states that it does not create the quiescence barrier and is not a live unhook.

The owned-process hook self-test restores a patch only after its caller threads have joined. Its README says that does not establish a live WindowServer unhook.

## Guest run, 2026-11-15

Disposable guest 192.168.64.4, macOS 27.2 (26B123), SIP disabled. Before the run WindowServer was pid 169, `shoji-ws.dylib` was on disk, and no status file existed. `lsof` showed the dylib was not mapped.

`/tmp/shoji-ws-attach-test --ws-attach` (host `bin/Shoji.app` binary plus `shoji-loader`) injected once. The loader printed `base=0x11f218000` and `Odin loader completed`. Attach then exited 1 with `Delivery (No_Rendezvous 1102)`. Pid stayed 169. Status files appeared, owned by `_windowserver`: `shoji-ws-observer-started.bin` (16), `shoji-ws-observer-status.bin` (224), `shoji-ws-observer-tgate.bin` (152, the current `Tgate_Status` size).

The same command a second time printed no loader line and exited 1 with the same `Delivery (No_Rendezvous 1102)`. Pid stayed 169. `Delivery` is reached only after `ws_attach_read_status` accepts the file and the gate port is in range, so the second call reused the resident gate. It did not map a second image and it did not rewrite the prologue.

`1102` is the bootstrap look-up miss from earlier guest notes (`BOOTSTRAP_UNKNOWN_SERVICE`): nothing had registered the rendezvous. That is the handoff, not a second patch.

No hand-written overwrite of the live prologue was run. That is the case Detours and livepatch both refuse to call safe without a stack walk, and this payload does not have one. Do not run `run-experiment.sh` while these status files exist. It SIGKILLs WindowServer.
