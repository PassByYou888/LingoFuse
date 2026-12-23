# LingoFuse — Lean 4 binding

Lean 4 binding for LingoFuse. Because the Lean toolchain's clang ships only
Lean's own headers, the binding talks to LingoFuse in three layers:

```
Binding.lean  --extern-->  lf_shim.c  --dllimport-->  lf_bridge.dll  -->  LingoFuse64.dll
(Lean IO opaque externs)   (lean.h + lf_bridge.h)    (lf_bridge.c)
```

## Layout

```
lean4/
  LingoFuse/Binding.lean   the Lean 4 binding (namespace LingoFuse)
  LingoFuse/lf_shim.c      Lean FFI shim over the flat bridge
  LingoFuse/lf_bridge.c|h  flat C bridge sources (patched with LF_BRIDGE_API)
  examples/cross_service.lean
  examples/cross_node.lean
  examples/cross_call.lean
  tests/test_unit.lean     in-process unit tests (35 assertions)
  check_env.ps1 / build.ps1 / clean.ps1 / test.ps1
```

All build artefacts live under `<temp>\lf\lean4`
(`build\`, `obj\`, `lib\`, `tmp\`, `logs\`). The repository is never written
to by the scripts; no `lake` project or `.lake` directory is created.

## Requirements

- Lean 4 toolchain 4.37.1 (`lean.exe`, `leanc.exe`; tested x86_64 windows-gnu)
- LLVM `clang.exe` (to build `lf_bridge.dll`, MSVC target)
- `LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll` from `../Binary`

## Quick start

```powershell
.\check_env.ps1
.\build.ps1
.\test.ps1            # full suite including C++ / Pascal / Python peers
.\test.ps1 -Quick     # unit + Lean-to-Lean only
```

Tool lookup: `-LeanPath` / `$env:LF_LEAN` / `PATH` / default unpacked path.
Runtime lookup: `-BinaryDir` / `$env:LF_RUNTIME` / `..\Binary`.

## FFI conventions (important for maintainers)

- Scalar arguments arrive unboxed in C (`uint32_t`, `uint64_t`, `size_t`).
- Every extern returns a Lean IO result object; payloads are boxed with
  `lean_box` (Int32), `lean_box_uint64` (Int64/UInt64), `lean_box_usize`
  (USize) or `lean_mk_string` (String).
- Floats cross the boundary as raw IEEE bit patterns (`writeF32Bits`,
  `readF32Bits`, `writeF64Bits`, `readF64Bits`), avoiding Lean `Float`
  boxing ambiguity completely.
- Typed readers return `IO (Option α)`; `lf_shim.c` keeps a single
  `g_read_ok` flag and each Lean wrapper pairs the value with it.
- `String` arguments are passed as `lean_object*` and read with
  `lean_string_cstr`.
- All externs are `opaque ... : IO ...` so Lean cannot reorder or CSE them.

## API surface (namespace `LingoFuse`)

- **Runtime**：`loadRuntime`, `isLoaded`, `lastError`, `bridgeVersion`, `unloadRuntime`, `nowMs`, `sleepMs`
- **Data**：`newData`, `newDataPermanent`, `destroy`, `pos`, `setPos`, `size`, `setSize`
- **Typed I/O**：`writeI8/U8/I16/U16/I32/U32/I64/U64/F32Bits/F64Bits/String`, `readI8/.../readString`
- **App/registration**：`newApp`, `closeApp`, `appName`, `registerCall`, `registerNotify`, `registerP2PCall`, `unregister`, `unregisterP2P`
- **Local dispatch**：`localCall`, `localNotify`
- **Pump**：`pumpOnce`, `pumpFor`
- **Remote calls**：`call`, `notify`, `sequencedNotify`, `asyncCall`
- **Framework**：`resetPrepare`, `prepareService`, `prepareClient`, `prepareClientNoApp`, `prepareDone`, `mainThreadActive`, `exitMainThread`, `shutdown`
- **Queries/options**：`checkApp`, `checkApi`, `waitForApi`, `setOption`, `getOption`, `setBoolOption`, `getBoolOption`, `setQuiet`, `setOverlapConnection`, `setWaitConnectionReadyOk`, `setWaitConnectionTimeout`, `setP2PName`, `postStatus`

## Design notes

- **Polling event model.** `pumpOnce fw timeoutMs` drains one event from the
  bridge queue and dispatches it to a Lean handler stored in
  `Framework.calls / notifies / asyncs` (`Std.HashMap Nat Handler`). Call
  handlers run on the Lean main thread; the native trampoline on the C4
  worker is released by `lfx_event_reply`.
- **Not covered yet:** UID-based calls (`uidCall`), P2P name calls, network
  connect/disconnect callbacks and the `Float` convenience wrappers are not
  exposed in this revision (the underlying bridge supports them; the shim
  simply has not added Lean externs for them).
- Handler closures are ordinary Lean functions and may capture `IO.Ref`
  state; they must not call blocking framework functions themselves.

## Verified

`test.ps1` on Windows x64 (Lean 4.37.1, LingoFuse v5.05):

- 35/35 unit assertions
- 17/17 end-to-end assertions (Lean client ↔ Lean node over `ipc:cross`)
- Lean client ↔ C++ node, Pascal node and Python node: 17/17 each
- Pascal caller (`cross_call.exe`) served by a Lean node: 21 valid `add` sums
- C++ caller (`CrossCall.exe`, 32 threads, 10 s): 1504 / 1600 calls succeeded
  (94.0 %), matching the stock C++ node baseline of ~94 % measured on the same
  machine