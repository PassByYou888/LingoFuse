# LingoFuse Visual Basic (.NET) — complete guide

This document is the reference for the `VisualBasic` binding: the design, the
complete mapping of the 59 C ABI exports, the ownership and threading
contracts, the option table, the measured performance, and the troubleshooting
playbook for the failures that actually happen on Windows.

Everything here was verified against `LingoFuse64.dll` (LingoFuse v5.05,
C4 v4.02, Net v5.02, IOCP v2.00, IPC v1.05, Core v18.1).

---

## 1. Design

The binding is a **thin typed façade**, not an abstraction layer:

```
user code
   LfFramework  LfApp  LfData  LfUid  LfOptions  LfDiagnostics
        |          |       |       |
   Native\LfNative            (59 DllImport, exact C signatures)
        |
   LingoFuse64.dll  ->  z_ipc_64.dll  ->  mimalloc64.dll
```

Three principles shaped every decision:

1. **No hidden state.** Nothing is cached, wrapped or auto-retried behind the
   caller's back. A `Call` is exactly one `LF_Call`.
2. **Explicit ownership.** Input handles are borrowed, reply handles are owned,
   and the type system says which is which (`IsOwning`, `IsValid`).
3. **Failures are values, not surprises.** The native library signals an
   unreachable peer with a size-0 handle; the binding preserves that contract
   instead of converting it into an exception (`TryCall` exists for callers who
   prefer `Nothing`).

### 1.1 Type mapping

| C ABI | VB.NET | Notes |
| --- | --- | --- |
| `Pointer` handle (`TDataHnd`, `TAppHnd`) | `IntPtr` inside `LfData` / `LfApp` | never exposed as `IntPtr` to user code |
| `int32` return of prepare/bind | `Integer` | `-1` means "failed", `0`/`1` per call site |
| `PAnsiChar` (UTF-8, NUL) | `String` marshalled by `LfUtf8` | allocated per call, freed in `finally` |
| UID (4 × `uint64`, 32 bytes) | `LfUid` structure | blittable, passed by value |
| callback | `LfCallCallback` etc. | `UnmanagedFunctionPointer(Cdecl)`, rooted for process lifetime |
| `uint64` timeout | `ULong` | milliseconds, `0` = infinite |

`LfUid` is deliberately a `Structure` with four `ULong` fields and
`StructLayout(LayoutKind.Sequential)`, i.e. exactly the 32-byte layout the
native side expects, so it can be passed by value across the ABI without
marshalling attributes.

---

## 2. Complete export map

### 2.1 Data handles

| Native | VB | Contract |
| --- | --- | --- |
| `LF_CreateData` | `New LfData(apiName)` | pooled handle, freed on `Dispose` |
| `LF_CreateData_Permanent` | `New LfData(apiName, permanent:=True)` | survives pool scans; use for long-lived templates |
| `LF_FreeData` | `LfData.Dispose` | idempotent; only valid on owned handles |
| `LF_GetBuffer` | internal (`Raw`) | borrowed pointer, valid while the handle lives |
| `LF_WriteBuffer` | `WriteBytes`, `Write*` | appends, returns bytes written |
| `LF_ReadBuffer` | `ReadBytes`, `Read*` | advances the cursor |
| `LF_GetPos` / `LF_SetPos` | `Position` | `SetPos` beyond `Size` is rejected |
| `LF_GetSize` / `LF_SetSize` | `Size` | `SetSize` truncates or extends with zeros |

Cursor rules: reads and writes move the cursor independently of each other in
the native implementation; the binding exposes one cursor, which is what every
other binding does too. `Rewind()` sets it to 0.

### 2.2 Application handles

| Native | VB | Contract |
| --- | --- | --- |
| `LF_CreateApp` | `New LfApp(name, description)` | empty name throws `ArgumentException` |
| `LF_FreeApp` | `LfApp.Dispose` | must run before `Shutdown` |
| `LF_Get_AppName` | `LfApp.Name`, `LfFramework.GetAppName(app)` | pointer copied immediately |
| `LF_Generate_AppName` | `LfFramework.GenerateAppName()` | pointer copied immediately |
| `LF_BindApp` | `LfApp.Bind()` | only meaningful after `PrepareDone` |
| `LF_RegisterCall` | `LfApp.RegisterCall(name, desc, handler)` | must precede `PrepareClient` |
| `LF_RegisterNotify` | `LfApp.RegisterNotify(name, desc, handler)` | same |
| `LF_Unregister` | `LfApp.Unregister(name)` | `False` when the name is unknown |
| `LF_Register_P2P_Call` | `LfFramework.RegisterP2PCall(...)` | process-wide, not per application |
| `LF_Register_P2P_Notify` | `LfFramework.RegisterP2PNotify(...)` | same |
| `LF_Unregister_P2P` | `LfFramework.UnregisterP2P(name)` | same |
| `LF_LocalCall` | `LfApp.LocalCall(param)` | runs the handler on the calling thread, no mesh |
| `LF_LocalNotify` | `LfApp.LocalNotify(param)` | same, one way |

Local calls do **not** inject a sender identity: `GetSenderUid` returns an
empty UID inside a locally invoked handler. That is a documented difference
from a routed call and is asserted by the unit suite.

### 2.3 Framework / transport

| Native | VB |
| --- | --- |
| `LF_ResetPrepare` | `LfFramework.ResetPrepare()` |
| `LF_PrepareService` | `LfFramework.PrepareService(listen, physical)` |
| `LF_PrepareClient` | `LfFramework.PrepareClient(physical, app)` |
| `LF_PrepareDone` | `LfFramework.PrepareDone()` |
| `LF_ExitMainThread` | `LfFramework.ExitMainThread()` |
| `LF_Shutdown` | `LfFramework.Shutdown()` |
| `LF_CheckMainThread` | `LfFramework.CheckMainThread()` |
| `LF_SetOption` | `LfFramework.SetOption(name, value)` / `LfOptions.*` |
| `LF_GetOption` | `LfFramework.GetOption(name)` / `LfOptions.*` |
| `LF_Set_Network_Event` | `LfFramework.SetNetworkEvents(onConnect, onDisconnect)` |
| `LF_GetStatusCount` | `LfFramework.GetStatusCount()` |
| `LF_GetStatus` | `LfFramework.GetStatus()` |
| `LF_PostStatus` | `LfFramework.PostStatus(message)` |
| `LF_Get_P2P_Name` / `LF_Get_P2P_UID` | internal, copied into `LfData.GetSenderP2PName()` |

### 2.4 Invocation

| Native | VB |
| --- | --- |
| `LF_Call` | `LfFramework.[Call](app, data, timeout)` |
| `LF_Notify` | `LfFramework.Notify(app, data)` |
| `LF_Sequenced_Notify` | `LfFramework.SequencedNotify(app, data)` |
| `LF_UID_Call` | `LfFramework.CallByUid(uid, data, timeout)` |
| `LF_UID_Notify` | `LfFramework.NotifyByUid(uid, data)` |
| `LF_UID_Sequenced_Notify` | `LfFramework.SequencedNotifyByUid(uid, data)` |
| `LF_P2PNAME_Call` | `LfFramework.CallByP2PName(group, data, timeout)` |
| `LF_P2PNAME_Notify` | `LfFramework.NotifyByP2PName(group, data)` |
| `LF_P2PNAME_Sequenced_Notify` | `LfFramework.SequencedNotifyByP2PName(group, data)` |
| `LF_Async_Call` | `LfFramework.CallAsync(app, data, timeout)` |
| `LF_Async_Sequenced_Call` | `LfFramework.CallSequencedAsync(...)` |
| `LF_UID_Async_Call` | `LfFramework.CallByUidAsync(...)` |
| `LF_UID_Async_Sequenced_Call` | `LfFramework.CallByUidSequencedAsync(...)` |
| `LF_P2PNAME_Async_Call` | `LfFramework.CallByP2PNameAsync(...)` |
| `LF_P2PNAME_Async_Sequenced_Call` | `LfFramework.CallByP2PNameSequencedAsync(...)` |

### 2.5 Queries

| Native | VB |
| --- | --- |
| `LF_CheckApp` | `CheckApp(name)` |
| `LF_CheckApi` | `CheckApi(app, api)` |
| `LF_Check_UID` | `CheckUid(uid)` |
| `LF_Check_UID_Api` | `CheckUidApi(uid, api)` |
| `LF_Check_P2PNAME` | `CheckP2PName(group)` |
| `LF_Check_P2PNAME_Api` | `CheckP2PNameApi(group, api)` |

Queries answer "is this route present *now*"; a `True` result is not a
reservation. The mesh can change one millisecond later, so a call still has to
handle a size-0 reply.

---

## 3. Ownership and lifetime

| Handle | Owner | Rule |
| --- | --- | --- |
| request passed to `Call` / `Notify` | caller | native copies synchronously, dispose right after the call returns |
| request received inside a handler | framework | never dispose; valid until the handler returns |
| reply returned by `Call` | caller | always dispose, even when `Size = 0` |
| reply delivered to an async callback | framework | the binding copies it, then disposes nothing: the copy is caller owned |
| `LfApp` | caller | dispose before `Shutdown`; `Shutdown` destroys it and the binding marks it invalid |
| `LfUid` | value type | no lifetime |

`LfData.Dispose` is idempotent; any use after dispose throws
`ObjectDisposedException`, which turns a use-after-free into a manageable bug.

`LfFramework.Shutdown` is stronger than "release the connection": the engine
destroys **every** `TLF_App` in the process, including applications another
component created. The binding keeps a weak registry of live `LfApp` instances
and retires all of them at that moment (`IsValid` becomes `False`, later use
throws with an explicit "destroyed by Shutdown" message, and `Dispose` no longer
calls `LF_FreeApp` on freed memory). Without this the next client teardown
surfaced as `TC40_LF_Client.Destroy remove app update error: Access violation`.

---

## 4. Threading

* Handlers run on transport worker threads. Never call a blocking LingoFuse
  function from inside a handler: the reply cannot be produced while the
  handler waits for one.
* `LfFramework.PostStatus` is the only safe cross-thread channel for log-like
  messages; `DrainStatus` empties the queue from any thread.
* The main thread is the one that called `PrepareDone`. `ExitMainThread` keeps
  the loop alive until the pending work drains; after it returns, only
  `Shutdown` is legal.
* Callback delegates must be `cdecl`. The binding declares them with
  `UnmanagedFunctionPointer(CallingConvention.Cdecl)`; using the VB default
  (`StdCall`) produces stack corruption on x64 that looks like a random crash.

### 4.1 Why delegates are pinned

The native layer stores raw function pointers. If the managed delegate is
collected, the pointer becomes a dangling thunk and the next incoming message
crashes the process. `LfApp` therefore keeps every registered handler in a
`Dictionary(Of String, System.Delegate)` for the lifetime of the application,
and the async bridge keeps its completion delegates in a process-wide list.

---

## 5. Asynchronous bridge

```
CallAsync(app, data, timeout)
    token = Interlocked.Increment(nextToken)          ' int64
    dict[token] = AsyncOperation(task source)
    LF_Async_Call(appPtr, data.Raw, timeout, token, completionPtr)
    return task.Task

completion(data, result):
    op = dict.TryRemove(data)
    copy = new LfData(apiName)          ' caller owned
    copy.WriteBytes(ReadAll(result))    ' framework buffer copied
    copy.Rewind()
    op.SetResult(copy)
```

A watchdog timer starts with the call and fires at `timeout + 5 s`
(`60 s` for an infinite timeout, capped at `120 s`). When it fires, the entry
is removed and the task is faulted with `LfCallException`, so a lost callback
cannot hang the caller forever. Measured behaviour: the native layer answers
an unroutable asynchronous call with an empty reply, so in practice the
watchdog only protects against pathological transport states.

Cancellation is not offered: the native ABI has no cancel entry point.
Dispose the reply, ignore the task, or wait for the watchdog.

---

## 6. Options

| VB property | Option name | Type | Default | Note |
| --- | --- | --- | --- | --- |
| `WaitConnectionReadyOk` | `Wait_Connection_ReadyOk` | Boolean | `True` | `False` starts in deployment mode (auto reconnect) |
| `OverlapConnection` | `Overlap_Connection` | Boolean | `True` | overlap connect with prepare |
| `WaitConnectionTimeout` | `Wait_Connection_Timeout` | ms | `30000` | grace period while connecting |
| `Password` | `password` | string | `DTC40@ZSERVER` | read back masked |
| `P2PName` | `LF_P2P_name` | string | empty | group name for P2P addressing |
| `Quiet` | `Quiet` | Boolean | `True` | suppress internal chatter |
| `ConsoleOutput` | `ConsoleOutput` | Boolean | `True` | echo native status lines |
| `ShowThreadId` | `ShowThreadID` | Boolean | `False` | prefix status lines with the thread id |
| `DataHandleIdleTimeout` | `DataHandle_Idle_Timeout` | ms | library default | pooled handle eviction |
| `DataHandlePoolScanInterval` | `DataHandle_Pool_Scan_Interval` | ms | library default | pool sweep period |
| `FixedSequencedTime` | `Fixed_Sequenced_Time` | Boolean | library default | deterministic sequencing |
| `NotifyFlushThreshold` | `Notify_Flush_Threshold` | integer | library default | batching threshold |
| `IpcThreadCount` | `ipc_thread_count` | integer | library default | transport worker count |
| `IpcMaxQueueLength` | `ipc_max_queue_length` | integer | library default | queue depth |
| `IpcMaxMsgSize` | `ipc_max_msg_size` | integer | library default | largest single message |

Unknown option names are ignored by the native layer and return an empty
string from `GetOption`, which the unit suite asserts.

`LfOptions` writes through `SetOption` immediately; there is no batch commit.
Set every option **before** `PrepareService` / `PrepareClient`, the transport
reads them once.

---

## 7. Addressing modes

| Mode | Call | Reaches |
| --- | --- | --- |
| application name | `[Call]("demo", ...)` | any session that registered the app name; the mesh load balances |
| session UID | `CallByUid(uid, ...)` | one specific session, all its APIs including P2P ones |
| P2P group | `CallByP2PName("group", ...)` | every session that joined the group and exposed the API process-wide |

Obtain a UID from a routed request (`GetSenderUid`) or from a `whoami`-style
API that the peer implements; `LfUid.FromBytes` / `ToHex` make it loggable.
The unit suite covers the full path: capture the UID in a handler, call it back
by UID, and verify the answer.

P2P groups need `LfOptions.P2PName` before `PrepareClient`, plus
`RegisterP2PCall` on the publisher side. Group membership is asynchronous:
poll `CheckP2PName` (the suite allows 6 s) instead of assuming immediacy.

---

## 8. Error taxonomy

| Exception | Raised when |
| --- | --- |
| `LfNativeLoadException` | the DLL cannot be found or a dependency is missing |
| `LfDataException` | cursor past the end, `ReadBytesExact` short read, invalid handle |
| `LfCallException` | async watchdog fired, or a call failed in a helper that must throw |
| `LfRegistrationException` | registration rejected (duplicate name, disposed app) |
| `LfException` | base class for everything else |

Errors raised inside a handler never propagate into native code. They are
routed to `LfDiagnostics.CallbackErrorHandler`; the default handler writes to
stderr, and a test can replace it to count failures. Swallowing them silently
would hide exactly the bugs that are hardest to find, so the default is loud.

---

## 9. Measured performance (this machine, x64, Debug build)

| Workload | Result |
| --- | --- |
| VB client, 4 threads, VB worker | ~20 calls/s per process (~5 per thread) |
| C++ client, 32 threads, VB worker | 155 calls/s, 100 % success |
| VB client, 4 threads, C++ worker | ~20 calls/s, 0 failures |
| VB in-process `LocalCall`, 32 threads × 20 | 640 calls in well under a second |
| Long payload | 96 KiB string round trip verified over the mesh |

The per-thread synchronous call latency (~200 ms here) is dominated by the
transport round trip on this machine; the reference C++ client shows the same
per-thread rate, so the VB layer adds no measurable overhead. Reproduce with:

```powershell
.\tools\interop-matrix.ps1 -Scenario 2,3 -Seconds 10
```

---

## 10. Adding another language to the matrix

1. Implement the shared protocol (`add`, `inv_seri`) on `ipc:cross`, app `demo`.
2. Keep the process alive after `PrepareDone` (interactive demos wait on stdin;
   the script starts them with a redirected, never-closed stdin).
3. Add one scenario function to `tools\interop-matrix.ps1` that starts the peer,
   runs either `Invoke-VbClient` or the foreign client, and asserts both the
   client summary and a marker in the peer log.
4. Record the outcome in `readme.md` §12.2.

Because the wire format is the contract, a scenario that passes for one
language and fails for another always points at a marshalling difference, not
at the transport.

---

## 11. Troubleshooting

Before reading the table, run `.\check_env.ps1`. It separates the four layers
that produce the same "nothing works" symptom: the host and toolchain, the
payload file, the payload's export table, and the payload as the loader sees it
(it binds one symbol through `NativeLibrary`, so a missing dependency and a
stale copy are told apart). It also reports the scratch size and any process
that still maps `temp\bin`.

| Symptom | Cause | Fix |
| --- | --- | --- |
| `[IPC] Failed to create server` / `Server appears deadlocked` | system drive full of `boost_interprocess` scratch files | `tools\ipc-scratch.ps1 -OlderThanMinutes 0` (or reboot) |
| `[IPC] Failed to create server` right after a fresh boot | another process already owns that endpoint | choose a unique endpoint name |
| `PrepareDone` returns 0 although the service is listening | the queue was left behind by a killed process: the service binds but never links, so its own client stays offline | clear the scratch (`tools\ipc-scratch.ps1 -OlderThanMinutes 0`) and retry |
| calls answered locally in a test that is supposed to cross processes | the target app also exists in this process (route short circuit) | address the peer by UID or move the app out of the process |
| `no found api` in the peer log | APIs registered **after** `PrepareClient` | register first, then prepare |
| size-0 reply but the peer is online | wrong API name, wrong app name, or handler threw | check `LfDiagnostics` output, then `CheckApi` |
| access violation (0xC0000005) | flood of calls to an unreachable peer, or a `StdCall` delegate | add backoff on failures; keep `Cdecl` |
| `ObjectDisposedException` in a handler | the caller disposed the borrowed input handle | never dispose input handles |
| reply handle leaks | `Call` results not disposed | dispose every reply, including size-0 ones |
| garbled strings from another language | payload written with the wrong encoding | use `WriteString` (UTF-8 + NUL) only |
| overflow exception in a handler, empty replies to a Python caller | VB checked arithmetic | wrap explicitly, see `WrappedAdd32` in `demos\CrossNode` |
| `DllNotFoundException` although `Binary\` is filled | a stale `LINGOFUSE_NATIVE_DIR` or a wrong-bitness copy earlier in the search order | `.\check_env.ps1` prints the payload hash and every shadow copy it can see |
| build fails with `MSB3021` / `MSB3027` | a demo that is still exiting maps `temp\bin\LingoFuse.VB.dll` | `.\check_env.ps1` lists the leftovers; `build.ps1` retries once on its own |
| `DllNotFoundException` | native folder not discoverable | set `%LINGOFUSE_NATIVE_DIR%` or keep `Binary\` reachable |

---

## 12. What is intentionally missing

* **No UI.** This is a language binding; the demos are console programs. The
  WinForms/WPF story is identical to any other .NET P/Invoke wrapper, and the
  binding keeps no affinity to a UI thread.
* **No JSON layer.** JSON helpers exist in other bindings as conveniences; the
  contract here is the raw ABI, and a caller that wants JSON can serialize into
  the buffer itself.
* **No cancellation for async calls.** The native ABI has no such entry point,
  and faking it would leave the completion callback writing into freed state.

---

## 13. Knowledge-base conformance

`<lingofuse-root>\doc\LF_*.md` is the behavioural contract of the runtime. Every
rule that constrains a binding was checked against this implementation; this
section is the mapping, so a future change can be judged against the same list.

### 13.1 No re-entry from a callback

`LF_Error_In_Callback` / `LF_Handle_Ownership` / `LF_Concurrent_Send`: a handler
runs on an engine thread that is inside the transport, and calling back into
`Call` / `Notify` / `Shutdown` from it deadlocks or corrupts the connection.

* `LfCallbackContext` keeps a `ThreadStatic` depth; every trampoline (API
  handler, async completion, network event) opens `Using LfCallbackContext.Enter()`.
* `LfFramework.ValidatePayload` is the single choke point of every outbound path
  and throws `LfUsageException` when the depth is non-zero.
* Lifecycle calls (`LocalCall`, `LocalNotify`, `Register*`, `Unregister`,
  `PrepareService/Client/Done`, `ResetPrepare`, `ExitMainThread`, `Shutdown`,
  `Rebuild`, `LfApp.Dispose`) refuse the same way.
* Cases: `Contract :: callback scope` (5).

### 13.2 Handle ownership

Synchronous results belong to the caller (dispose), asynchronous results belong
to the framework (copy, never dispose). The async bridge builds
`FromHandle(result, ownsHandle:=False).CopyWholeBuffer()` and hands the copy
out, so a late or duplicated callback cannot double-free. `TaskCompletionSource`
uses `RunContinuationsAsynchronously`, otherwise a user continuation would run
on the engine thread and be rejected by 13.1.

### 13.3 A timeout is permanent (Rebuild)

`LF_WaitOnResult` / `LF_Cmd_Model_Choice`: one connection has a single
in-flight call, the wait flag is *not* cleared by a timeout, and the documented
recovery is "stop, reset the prepare list, prepare again". `Rebuild()` does
exactly that: `ExitMainThread` → wait until `CheckMainThread` is false →
`LF_ResetPrepare` → replay the stashed prepare commands → reinstall network
handlers → `PrepareDone`.

`ExitMainThread` and **not** `Shutdown` is deliberate: `Shutdown` also destroys
every application object, so a replayed client points at freed memory, the
engine logs `Client.Init_App_Info: no app, sending No_App_Info` and
`PrepareDone` returns 0. That failure was reproduced with a native trace before
the fix; `Contract :: rebuild` now asserts `PrepareDone <> 0`, a live main
thread, a still-valid `LfApp` and a real reply after the rebuild.

`Rebuild` flushes the data handle pool like `ExitMainThread`, so all `LfData`
handles are dead afterwards and in-flight async calls never complete. It returns
`-1` when there is nothing to replay, when a stashed application was already
invalidated, or when the main thread does not stop in time (8 s bound).

Process-wide P2P APIs registered with `RegisterP2PCall` / `RegisterP2PNotify`
live in a separate engine object that only `Shutdown` frees (`Free_P2P_APP`
appears in the shutdown trace, not in the exit trace), so a rebuild does not
have to re-register them.

### 13.4 Status buffer

`LF_Debug_Mode`: the status text comes from a fixed static buffer that the next
poll overwrites, so the binding copies it out immediately (`DrainStatus`,
`LfDiagnostics`). The trace pump polls every 20 ms, timestamps each line, flushes
every 16 lines, and turns `Quiet` off while it runs because `[LF-DEBUG]` output
is gated on `not C40_QuietMode`.

### 13.5 Local short circuit and identity

`LF_Route_Choice` / `LF_P2P_Identity`: an app name that exists in the current
process is served locally, without the transport. Consequences the binding
states explicitly: `LocalCall`/`LocalNotify` never reach the mesh, and a handler
invoked that way gets a zero UID and an empty P2P name from `GetSenderUid` /
`GetSenderP2PName`.

### 13.6 Start-up order and mesh password

`LF_Startup_Order` / `LF_Network_Join`: `PrepareService` → `CreateApp` +
`Register*` → `PrepareClient` → `PrepareDone`, with the password set before any
prepare call (after `PrepareDone` the option travels the asynchronous path and
cannot be guaranteed to precede the link). `LfOptions.Password` maps to the
`password` option; a read-back always yields `********`.

### 13.7 Threading

`LF_ThreadPool_Pick` / `LF_SwapUnderLock`: handlers run on pooled engine workers
that come and go, so the binding keeps no per-thread state other than the
callback depth, and never holds its own lock while user code runs (the P2P
dictionary lock only covers the lookup, the handler is invoked outside it).

### 13.8 Testing notes that came out of this work

* An IPC queue outlives the process that created it, and Windows reuses process
  ids. Test endpoints therefore carry a random suffix; with a pid-only name a
  run could attach to a dead queue and every call waited out its timeout.
* Back-to-back interop scenarios reuse `ipc:cross` (the foreign demos hard-code
  it), so `tools\interop-matrix.ps1` clears the IPC scratch between scenarios. A
  queue left by a killed scenario makes the next service bind but never link:
  its own client stays offline, `PrepareDone` returns 0 and every call is empty.
  That is exactly what made both Python scenarios fail while C++/Pascal passed.
* That race still fires occasionally even with the scratch cleared, because the
  queue object outlives its file until the last handle closes: one full run had
  scenario 7 at `good=0` with a coordinator that logged `done=0`, and the same
  script passed it on a second attempt. `interop-matrix.ps1` therefore retries a
  failed scenario once from a fresh scratch and marks the row `[retry]`;
  `-NoRetry` keeps the raw first result when you are investigating the race.
* Queue files left by *earlier* runs are the bigger nuisance: nothing maps them
  any more, yet the engine still runs into them and one or two sessions then
  only return empty replies (cases that take 50 s and report `expected 4, got 0`
  or a missing notify). Purging the scratch before the unit suite took the first
  attempt from "79 passed, 2 failed in 622 s" back to "81 passed in 130 s";
  `test.ps1` does that purge itself and skips live files automatically.
* `-Scenario` and `--only` exist so a single case can be rerun with
  `LINGOFUSE_TEST_TRACE=1`, which prints per-stage timings without changing
  behaviour.
