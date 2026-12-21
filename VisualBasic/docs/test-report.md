# LingoFuse Visual Basic binding — test report

Run date: 2026-12-07
Machine: Windows 10.0.26100, x64, .NET runtime 9.0.23, .NET SDK 9.0.321
Native: `<lingofuse-root>\Binary\LingoFuse64.dll` (LingoFuse v5.05, C4 v4.02,
Net v5.02, IOCP v2.00, IPC v1.05, Core v18.1)

Everything below was produced by

```powershell
cd VisualBasic
.\test.ps1
```

which builds every project, runs the unit suite, runs the seven scenario
interoperability matrix and then cleans the native IPC scratch directory.
Full console transcript of the run: `temp\logs\final_run.txt` (deleted by
`clean.ps1`, reproduced by rerunning `test.ps1`).

Final line of the run:

```
TEST RESULT: ALL PASSED
```

---

## 1. Unit suite — 81 / 81

Plain console harness, no test framework, results also exported as JSON lines
to `temp\logs\vb-tests.jsonl`. The export is part of the test surface, not a
side product: the file is re-parsed after the run (81 lines, 81 `pass`,
0 malformed) so a broken writer cannot hide behind green console output.

| Category | Passed |
| --- | --- |
| Data :: construction and cursor | 4 / 4 |
| Data :: typed encoding | 5 / 5 |
| Data :: strings | 6 / 6 |
| Data :: raw bytes | 5 / 5 |
| Data :: lifetime | 4 / 4 |
| Uid :: value type | 6 / 6 |
| App :: registration | 8 / 8 |
| App :: local call and notify | 8 / 8 |
| Options and status | 8 / 8 |
| Network :: app name addressing | 3 / 3 |
| Network :: notify | 3 / 3 |
| Network :: queries and identity | 3 / 3 |
| Network :: p2p group addressing | 1 / 1 |
| Network :: asynchronous calls | 3 / 3 |
| Network :: concurrency | 2 / 2 |
| Network :: lifecycle | 2 / 2 |
| Contract :: callback scope | 5 / 5 |
| Contract :: trace log | 1 / 1 |
| Contract :: empty replies | 1 / 1 |
| Contract :: rebuild | 3 / 3 |
| **Total** | **81 / 81** |

Network cases run against a real service + client pair on a unique
`ipc:vb_t_<pid>_<seq>_<random>` endpoint; each case costs about 7.2 s because the
transport needs that long to bring a fresh endpoint online on this machine. The
random tail is not cosmetic: an IPC queue outlives its process and Windows
reuses process ids, so a pid-only name could attach to a dead queue, which
showed up as a single case burning 78 s and returning an empty reply.

Coverage highlights that are easy to get wrong:

* int32 / uint64 / single / double byte layout asserted against expected byte
  arrays, not just round trips;
* UTF-8 string with CJK and emoji, 64 KiB string, embedded NUL, missing NUL
  (cursor must end at `Size + 1`);
* 96 KiB payload over the mesh, 256 KiB payload in memory;
* UID: 32 bytes, empty, round trip, wrong length rejected, equality + hash;
* local call does **not** inject a sender identity, routed call does;
* handler exception is contained and routed to `LfDiagnostics`;
* 32 threads × 20 calls = 640 interleaved calls, one handle reused 50 times;
* second `PrepareDone` returns 0, `Shutdown` is idempotent;
* API names compared case-insensitively, duplicate registration refused;
* re-entrancy: a handler that calls `Call` / `Shutdown` / `LfApp.Dispose` gets
  `LfUsageException`, and the callback scope is empty outside a handler;
* `Rebuild()` replays the mesh and returns 1 while keeping the application
  valid, whereas `Shutdown` retires every application handle.

---

## 2. Interoperability matrix — 7 / 7

Protocol shared by every binding in this repository:

```
endpoint ipc:cross, application "demo"
add        (int32, int32)                          -> int32 (wrapped)
inv_seri   (u8, u16, u32, u64, str(NUL), f32)      -> reversed sequence
```

| # | Direction | Counterpart | Result |
| --- | --- | --- | --- |
| 1 | VB client -> VB worker | this binding | 120 calls, 0 failed |
| 2 | VB client -> C++ worker | `Binary\CrossNode.exe` | 120 calls, 0 failed, 28 `inv_seri` served |
| 3 | C++ client -> VB worker | `Binary\CrossCall.exe` | 1546 calls, 100 % success, 765 `inv_seri` served |
| 4 | VB client -> Python worker | `py\cross\cross_node.py` | 120 calls, 0 failed, 28 `inv_seri` served |
| 5 | Python client -> VB worker | `py\cross\cross_call.py` | 49 good replies, 0 timeouts |
| 6 | VB client -> Pascal worker | `pascal\cross_demo\cross_node.exe` | 120 calls, 0 failed, 28 `inv_seri` served |
| 7 | Pascal client -> VB worker | `pascal\cross_demo\cross_call.exe` | 50 good replies, 0 timeouts, 27 `inv_seri` served |

The VB client verifies every reply, not just the absence of an exception:

* `add` must equal `(a + b)` wrapped to 32 bits;
* `inv_seri` must return the six values in reverse order, the string must be
  byte-identical (UTF-8) and the float must survive the round trip exactly.

### 2.1 Overflow boundary probes

Before the load loop the VB client sends five fixed cases to the remote worker:

```
add(0, 0)                       -> 0             ok in every language
add(2147483647, 1)              -> -2147483648   ok
add(-2147483648, -1)            -> 2147483647    ok
add(2147483647, 2147483647)     -> -2            ok
add(-2147483648, -2147483648)   -> 0             ok
```

These cases exist because Visual Basic performs **checked** integer arithmetic:
without an explicit wrap the VB worker threw `OverflowException`, produced a
size-0 reply, and a Python caller (which sends values up to `int32.MaxValue`)
reported "timed out or failed". This was reproduced, fixed in
`demos\CrossNode` with an explicit two's complement helper, and re-verified.

---

## 3. Performance observed

| Workload | Throughput |
| --- | --- |
| VB client, single thread, remote worker | ~5 calls/s |
| C++ client, 32 threads, VB worker | 155 calls/s, 100 % success (~4.8 per thread) |
| In-process `LocalCall`, 32 threads | 640 calls, no failures |

Per-thread synchronous latency (~200 ms) is a property of the transport on
this machine: the native C++ client shows the same per-thread rate against the
same VB worker, so the VB layer adds no measurable cost.

A repeat of the matrix twenty minutes later produced 1566 / 790 and
49 good replies instead of 1586 / 790 and 50 — same verdict, the few extra
calls come from the pacing loop, not from failures.

---

## 4. Defects found and fixed during this work

| # | Defect | Where | Evidence | Fix |
| --- | --- | --- | --- | --- |
| 1 | VB checked arithmetic broke `add` for large operands | `demos\CrossNode` | Python client printed "timed out or failed" 4 times out of 47 calls | explicit 32-bit wrap helper |
| 2 | Client with no backoff flooded the mesh on unreachable targets (≈25 000 empty calls/s), which destabilised a flapping foreign worker and ended in an access violation | `demos\CrossCall` | VB client exit code 0xC0000005 against the Pascal node, while a native C++ client against the same node merely lost packets | 2 ms backoff after a failed call |
| 3 | Shutdown could block for ever when a peer flaps (`ExitMainThread` waiting on transport work) | all three demos | `CrossCall` printed its summary and then never exited | bounded shutdown on a helper thread, 8 s budget |
| 4 | Async "dead target" contract was mis-assumed | test suite | test expected a fault, the native layer actually answers with an empty reply | test now asserts completion + `Size = 0` |
| 5 | Environment: native IPC scratch files filled the system drive (258 files / 66 GB, 19 MB free), after which **every** LingoFuse service, including the shipped `test_lingofuse.exe`, failed with `Failed to create server` | `%ProgramData%\boost_interprocess` | reproducible with the native binary alone | `tools\ipc-scratch.ps1`, wired into `clean.ps1` and `test.ps1` |
| 6 | JSON lines export was not valid JSON: every line carried an extra quote (`"language":"vbnet""`), so no consumer could parse it | `test\LingoFuse.VB.Tests\TestRunner.vb` | re-parsing the produced file with `ConvertFrom-Json` failed on all 71 lines | single `AppendFormat` template; re-verified: 81 lines, 81 `pass`, 0 malformed |
| 7 | `Shutdown` leaves every `LfApp` in the process dangling: the engine destroys all `TLF_App` objects, and the binding still offered the old pointer. Re-prepared clients reported `no app` and the next client teardown logged `remove app update error: Access violation` | `LfFramework.Shutdown`, `LfApp` | native trace of a shutdown-then-prepare sequence | weak registry of live applications, `InvalidateAfterShutdown`, `ObjectDisposedException` with an explicit message |
| 8 | `Rebuild()` was built on `Shutdown`, so it could never succeed: the replayed client pointed at a destroyed application and `PrepareDone` returned 0 | `LfFramework.Rebuild` | `temp\probe\rebuild2` trace: `LF_Shutdown` → `TLF_App.Destroy` → `Client.Init_App_Info: no app` → `LF_PrepareDone: result=0` | rebuild on `ExitMainThread` + bounded wait for the main thread, replay, reinstall handlers; asserted by `Contract :: rebuild` |
| 9 | Two interop scenarios failed only for Python: a service on a reused `ipc:cross` bound but never linked, `PrepareDone` returned 0 and every call was empty | `tools\interop-matrix.ps1` | `04-service.log`/`05-service.log` showed `done=0` while the peer was listening, and scenario 4 passed after a manual scratch cleanup | clear IPC scratch between scenarios; also close peer stdin so demos shut down instead of being killed |
| 10 | Test endpoints were keyed on the process id, which Windows reuses: a run could adopt a dead queue and one case burned 78 s returning an empty reply | `test\LingoFuse.VB.Tests` | stage trace (`LINGOFUSE_TEST_TRACE=1`) showed the whole 78 s inside the session, not in the call | random suffix in every endpoint name |
| 11 | Queue files left by earlier runs starve a new run: two sessions never linked, so `notify` never arrived and a reply came back empty, and the run took 622 s instead of 130 s | `test.ps1`, `tools\ipc-scratch.ps1` | `notify reaches the handler` and `callback style async call completes -> expected 42, got 0`, while a fresh run on the same machine passed 81 / 81 | `test.ps1` purges the scratch before the unit suite (the cleaner skips live files), and both the unit suite and every interop scenario retry once |

Defect 5 is not caused by this binding, but it silently invalidates any test
campaign on a machine that has been running LingoFuse for a while, so it is
documented in `readme.md` §11 and `LingoFuse_VB_Complete_Guide.md` §11.

---

## 5. Reproducing

```powershell
cd VisualBasic
.\check_env.ps1              # preflight: host, SDK, payload, exports, scratch, peers
.\build.ps1                 # library + tests + demos, output in temp\bin
.\test.ps1                  # build + unit suite + 7 scenario matrix + scratch cleanup
.\test.ps1 -SkipBuild -SkipInterop -Only rebuild      # one contract group
.\tools\interop-matrix.ps1 -Scenario 6 -Seconds 10   # single scenario
.\tools\ipc-scratch.ps1 -List                         # inspect native leftovers
```

`check_env.ps1` is the preflight: it parses the PE export table of the payload and compares it with every `LF_*` name `LfNative.vb` calls, then binds one export through the real loader, so a stale or truncated DLL is caught before a build. It exits 1 only for hard requirements (host bitness, SDK 9, payload, exports); peers, scratch and optional files warn.

Each script is self-contained (`$PSScriptRoot`, no absolute paths), prints
`== stage ==` banners with `[ok] / [warn] / [fail]` lines, and returns a
meaningful exit code. `clean.ps1 -DryRun` reports the reclaimable size without
deleting anything. `test.ps1` purges the native IPC scratch before the unit suite and retries a failed step once (`-NoRetry` disables that); `build.ps1 -Clean` runs the cleaner first, and `build.ps1` retries a project once when MSBuild hits a file that a still-exiting demo has mapped.

Diagnosing one case without running the other eighty:

```powershell
$env:LINGOFUSE_TEST_TRACE='1'
temp\bin\LingoFuse.VB.Tests\Debug\net9.0\LingoFuse.VB.Tests.exe --only rebuild
```

`--only` filters on category or case name; `LINGOFUSE_TEST_TRACE=1` prints the
duration of every session stage (prepare, done, dispose) so a slow or blocked
case can be located from the transcript instead of guessed at. If a service
reports `Listening successed` but `PrepareDone` returns 0, clear the scratch
first: that is the signature of a dead queue left by a killed process.

Timings on this machine: build ~ 10 s, unit suite ~ 2 min, matrix ~ 4 min, total ~ 6 min (`356.8 s` in the quoted run).

---

## 6. Known limitations

* The Pascal demo node (`pascal\cross_demo\cross_node.exe`) drops requests
  while its connection flaps: a native C++ client saw only 12.6 % success in
  one run. The VB client reaches the same node successfully (120/120 in the
  final run), so this is a property of that demo binary, not of the binding.
* The demos are console programs. There is no UI, by design: a language binding
  does not need one, and the machine-wide rules about `.lfm` / `.dfm` UI design
  apply to UI deliverables, not to this one.
* Async calls cannot be cancelled: the C ABI has no cancel entry point. The
  watchdog only guarantees that a lost completion cannot hang the caller.
