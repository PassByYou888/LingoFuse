# LingoFuse — Visual Basic (.NET) binding

First-party Visual Basic binding for the LingoFuse multi-language IPC mesh.
It is a thin, strongly typed layer over the same 59-symbol C ABI that the C++,
Pascal, Python, C#, Go, Rust, Zig and TypeScript bindings use, so a VB process
is a first-class citizen of the mesh: it can host APIs, call APIs, address
peers by application name, session UID or P2P group name, and exchange the
exact same byte stream as every other language.

Status of this drop:

| Area | Result |
| --- | --- |
| Environment preflight (`check_env.ps1`) | 12 sections: host, SDK, payload, PE exports, load probe, scratch, peers |
| Unit suite (`test\LingoFuse.VB.Tests`) | 81 / 81 cases pass |
| Interoperability matrix (`tools\interop-matrix.ps1`) | 7 / 7 scenarios pass |
| Languages verified against | VB.NET, C++, Python, Pascal (both directions) |

Full numbers, per-scenario counters and the defects this work uncovered:
`docs\test-report.md`.

---

## 1. Requirements

* Windows x64 (the binding also builds on any OS with a .NET 9 runtime, but
  only Windows was exercised here).
* .NET SDK 9.0 or newer (`dotnet --version`).
* The prebuilt native libraries that ship with LingoFuse:
  `LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll`, normally in
  `<LingoFuse root>\Binary`.

No NuGet packages are required: the test harness is a plain console program and
the binding only uses `System.Runtime.InteropServices`.

---

## 2. Repository layout

```
VisualBasic\
    Directory.Build.props          all build output redirected into temp\
    check_env.ps1                  preflight: host, SDK, payload, exports, peers\
    build.ps1                      build library + tests + demos
    test.ps1                       unit suite (+ optional interop matrix)
    clean.ps1                      remove temp\ and stale IPC scratch
    readme.md                      this file
    LingoFuse_VB_Complete_Guide.md 59 exports, contracts, troubleshooting
    src\LingoFuse.VB\
        LingoFuse.VB.vbproj
        LfFramework.vb             process wide facade (prepare/call/notify/async)
        LfApp.vb                   application handle, API registration
        LfData.vb                  data handle + binary reader/writer
        LfUid.vb                   32-byte session id value type
        LfOptions.vb               strongly typed options
        LfDiagnostics.vb           callback error sink
        LfExceptions.vb            exception hierarchy
        LfUtf8.vb                  UTF-8 marshalling helpers
        Native\LfNative.vb         59 DllImport declarations + resolver
        Native\LfCallbacks.vb      cdecl delegate prototypes
    test\LingoFuse.VB.Tests\
        TestRunner.vb              tiny harness, JSONL export
        TestsData.vb               data handle / uid cases
        TestsApp.vb                registration / local call / options
        TestsNetwork.vb            real service + client sessions
        Program.vb                 entry point
    demos\
        CrossService\              coordinator on ipc:cross
        CrossNode\                 worker exposing add / inv_seri
        CrossCall\                 client + wire format verifier
    tools\
        interop-matrix.ps1         7 scenario cross-language matrix
        ipc-scratch.ps1            report / clean LingoFuse IPC scratch files
    temp\                          every intermediate and test artifact
```

`temp\` is recreated on demand and is the only writable scratch area. It is
safe to delete at any time (`clean.ps1`).

---

## 3. Build, test, clean

```powershell
# from VisualBasic\
.\build.ps1                       # Debug build of library, tests and demos
.\build.ps1 -Configuration Release
.\build.ps1 -NoDemos -NoRestore   # library + tests only
.\build.ps1 -Clean                # clean.ps1 first, then build

.\test.ps1                        # build + unit suite + interop matrix + cleanup
.\test.ps1 -SkipInterop           # unit suite only (about 2 minutes)
.\test.ps1 -Only rebuild          # one contract group while iterating
.\test.ps1 -SkipBuild -Scenario 4,5 -Seconds 10   # two Python scenarios only
.\test.ps1 -NoRetry               # keep the raw first attempt of every step
.\tools\interop-matrix.ps1 -Scenario 7 -Configuration Release -NoRetry

.\clean.ps1                       # wipe temp\ and stale IPC scratch files
.\clean.ps1 -DryRun               # how much would be reclaimed
.\clean.ps1 -Configuration Debug -SkipScratch
```

The three scripts follow the conventions of the other bindings in this
repository (`csharp`, `go`, `kotlinc`, `rust`): comment-based help, `[CmdletBinding()]`
parameters, `== stage ==` banners with `[ok] / [warn] / [fail]` results, an
explicit exit code, and no absolute paths. `build.ps1` drives `dotnet build` on
the project files; every project redirects `BaseIntermediateOutputPath` and
`BaseOutputPath` into `temp\obj\<project>` and `temp\bin\<project>`, so nothing is
written next to the sources. MSBuild output goes to `temp\logs\build-<project>.log`
(printed only on failure or with `-Verbose`), which keeps the transcript readable
and still leaves the raw log for diagnosis.

Two behaviours come from the base library rather than from the binding, and the
scripts handle both:

* **Stale queues.** Every service leaves queue files in
  `<ProgramData>\boost_interprocess` (about 320 MB each) after the process
  exits, and a run that starts on top of them loses a session or two to
  time-outs. `test.ps1` therefore purges the scratch before the unit suite, and
  `build.ps1` retries a project once when MSBuild reports `MSB3021/MSB3027`
  because a demo that is still exiting maps `LingoFuse.VB.dll`.
* **Start-up race.** A killed scenario can leave a queue that is still mapped
  for a moment; the next coordinator then logs `done=0` and serves nothing.
  `test.ps1` retries the unit suite once on failure and `interop-matrix.ps1`
  retries a failed scenario once (both marked in the output, both suppressed by
  `-NoRetry`).

---

## 4. Quick start

A worker that publishes one API:

```vb
Imports LingoFuse

Module Program
    Sub Main()
        LfOptions.WaitConnectionReadyOk = True
        LfOptions.OverlapConnection = True

        LfFramework.ResetPrepare()

        Using app As New LfApp("demo", "my first VB worker")
            ' Register BEFORE PrepareClient: the API list travels with the
            ' Init_App_Info broadcast, otherwise callers see "no found api".
            app.RegisterCall("add", "add(int32,int32)->int32",
                Sub(input As LfData, output As LfData)
                    output.WriteInt32(input.ReadInt32() + input.ReadInt32())
                End Sub)

            LfFramework.PrepareClient("ipc:cross", app)
            LfFramework.PrepareDone()

            Console.WriteLine("online, press Enter")
            Console.ReadLine()
        End Using

        LfFramework.ExitMainThread()
        LfFramework.Shutdown()
    End Sub
End Module
```

A caller:

```vb
LfFramework.ResetPrepare()
LfFramework.PrepareClient("ipc:cross", Nothing)
LfFramework.PrepareDone()

Using request As New LfData("add")
    request.WriteInt32(2)
    request.WriteInt32(40)

    Using reply As LfData = LfFramework.[Call]("demo", request, 5000UL)
        If reply.Size = 0 Then
            Console.WriteLine("unreachable or timed out")
        Else
            Console.WriteLine(reply.ReadInt32())   ' 42
        End If
    End Using
End Using

LfFramework.ExitMainThread()
LfFramework.Shutdown()
```

Note the brackets around `[Call]`: `Call` is a Visual Basic keyword.

---

## 5. Public API at a glance

| Type | Purpose | Highlights |
| --- | --- | --- |
| `LfFramework` | process wide facade | `ResetPrepare`, `PrepareService`, `PrepareClient`, `PrepareDone`, `ExitMainThread`, `Shutdown`, `CheckMainThread`, `[Call]`, `TryCall`, `Notify`, `SequencedNotify`, `CallByUid`, `CallByP2PName`, 6 `*Async` methods, `RegisterP2PCall`, `CheckApp/CheckApi/CheckUid/CheckP2PName`, `GetStatusCount/GetStatus/PostStatus/DrainStatus`, `SetNetworkEvents` |
| `LfApp` | application handle | `RegisterCall`, `RegisterNotify`, `Unregister`, `LocalCall`, `LocalNotify`, `Bind`, `Name`, `IsValid` |
| `LfData` | data handle + cursor | `WriteInt8..WriteUInt64`, `WriteSingle`, `WriteDouble`, `WriteString`, matching readers, `WriteBytes`, `ReadBytes`, `ReadBytesExact`, `TryReadBytes`, `ReadAllBytes`, `Rewind`, `Size`, `Position`, `ApiName`, `GetSenderUid`, `GetSenderP2PName`, `Dispose` |
| `LfUid` | 32-byte session id | `FromBytes`, `ToByteArray`, `ToHex`, equality, hash |
| `LfOptions` | typed options | `WaitConnectionReadyOk`, `OverlapConnection`, `WaitConnectionTimeout`, `Password`, `P2PName`, `ConsoleOutput`, `Quiet`, `ShowThreadId`, `DataHandleIdleTimeout`, `DataHandlePoolScanInterval`, `FixedSequencedTime`, `NotifyFlushThreshold`, `Ipc*` |
| `LfDiagnostics` | callback error sink | `CallbackErrorHandler`, `ReportCallbackError` |
| Exceptions | failure taxonomy | `LfException`, `LfDataException`, `LfCallException`, `LfRegistrationException`, `LfNativeLoadException` |

Every native call of the C ABI has a corresponding managed member; the guide
contains the complete 59 symbol mapping table.

---

## 6. Wire format

Identical to C++ / Pascal / Python / C#:

* integers are little endian, fixed width (`int8`, `uint8` ... `uint64`);
* `Single` and `Double` are IEEE-754 little endian;
* a string is UTF-8 bytes followed by exactly one NUL, with **no** length
  prefix; reading stops at the NUL, and when no NUL exists the reader consumes
  to the end and leaves the cursor at `Size + 1`;
* nothing is length prefixed as a whole: the API name travels in the handle
  header, the payload is a raw byte buffer.

The demo protocol used by every language in this repository is:

```
add        in : int32 a, int32 b            out : int32 (a + b, wrapped to 32 bit)
inv_seri   in : u8, u16, u32, u64, str, f32 out : f32, str, u64, u32, u16, u8
```

---

## 7. Lifecycle

```
service : ResetPrepare -> PrepareService(ep, ep) -> [create app] -> [register APIs]
          -> PrepareClient(ep, app) -> PrepareDone
client  : ResetPrepare -> PrepareClient(ep, Nothing) -> PrepareDone
recover : Rebuild            (ExitMainThread -> ResetPrepare -> replay -> PrepareDone)
cleanup : ClearNetworkEvents -> ExitMainThread -> App.Dispose -> Shutdown
```

Rules that cost hours when violated:

1. APIs must be registered **before** `PrepareClient`, otherwise the
   announcement is empty and callers get size-0 replies.
2. `PrepareDone` returning 0 while `CheckMainThread` is true is not a failure;
   the second call is documented to return 0. Returning 0 while the main thread
   is *not* running means the link was never established - usually a dead IPC
   queue left by a killed process (see §11).
3. Input handles belong to the framework and must never be disposed; reply
   handles are caller owned and must always be disposed, including size-0 ones.
4. Callbacks run on worker threads: no blocking LingoFuse call inside a
   handler, and every callback delegate must be `cdecl`.
5. `GetOption`, `GetAppName`, `GenerateAppName`, `GetP2PName`, `GetP2PUid`
   return pointers that expire after about five seconds; the binding copies
   them immediately.
6. `Shutdown` destroys every application in the process, so `LfApp.IsValid`
   turns false and reusing a handle throws. A timeout on `Call` is permanent for
   that connection: recover with `Rebuild`, not by retrying the same call.

---

## 8. Asynchronous calls

`CallAsync` and friends return `Task(Of LfData)`. The bridge is deliberately
explicit:

* a monotonically increasing `Int64` token is passed to the native layer as
  the `data` argument and kept in a `ConcurrentDictionary`;
* the completion callback copies the framework-owned reply into a new,
  caller-owned handle before returning, because the native buffer dies with
  the callback;
* a watchdog faults the task after `timeout + 5 s` (60 s for an infinite
  timeout, capped at 120 s) so a missing callback can never hang the caller;
* every completion delegate is rooted for the lifetime of the process, which
  prevents the GC from collecting a thunk that native code still holds.

Measured contract: an asynchronous call to an **unknown application** is
answered by the native layer with an empty (size 0) reply rather than being
dropped, so callers must check `Size`, exactly like the synchronous path.

---

## 9. Visual Basic specific pitfalls

These are real defects that were hit during development; they are the reason
the binding looks the way it does.

| Pitfall | Symptom | Fix used here |
| --- | --- | --- |
| Checked arithmetic | `a + b` throws `OverflowException` on int32 overflow, while C++/Pascal/Python wrap silently. A Python caller sending `int32.MaxValue` got size-0 replies | explicit two's complement helper (`WrappedAdd32`) in the demo, documented in the guide |
| `Delegate` is a keyword | `Dictionary(Of String, Delegate)` does not compile | `Dictionary(Of String, System.Delegate)` |
| `Call` is a keyword | `Function Call(...)` fails to compile | declared as `[Call]`, call sites use `LfFramework.[Call]` |
| Case insensitive locals | a local named `buffer` shadowed `System.Buffer`, `path` shadowed `System.IO.Path` | renamed (`storage`, `filePath`) |
| Struct `Equals` | `Equals(other As LfUid)` without `Overloads` warns/fails | `Overloads` added |
| `Single` comparisons | 1e-9 tolerance fails because `Single -> Double` widens | `AreClose(Single)` with 1e-6 |
| XML doc comments | `--` inside `'''` breaks MSBuild (MSB4025) | no `-----` separators in doc blocks |
| No `unchecked` | VB has no `unchecked` block | arithmetic done in `Long`/`UInteger` then narrowed explicitly |

---

## 10. Native library discovery

`LfNative` installs a `DllImportResolver`. For `LingoFuse64.dll` (or
`LingoFuse32.dll` on a 32-bit process) it tries, in order:

1. `%LINGOFUSE_NATIVE_DIR%`;
2. the directory of the running assembly;
3. up to eight parent directories, looking for `Binary\`;
4. the system search path.

On Windows it pre-loads `mimalloc64.dll` and `z_ipc_64.dll` from the resolved
folder by absolute path before touching the framework, because z_ipc depends on
them and the default probing would not find them next to a .NET output folder.
`LfFramework.NativeDirectory` and `LfFramework.NativeFileName` expose the
result for diagnostics; `ProbeNativeRuntime()` turns a `DllNotFoundException`
into `LfNativeLoadException`.

---

## 11. Environment gotcha: LingoFuse IPC scratch files

z_ipc (the transport under LingoFuse) creates one large shared memory file per
service queue under

```
%ProgramData%\boost_interprocess\<version>\
```

Each file is about 335 MB and is **not** deleted when the owning process exits.
A few dozen service starts are enough to fill the system drive, after which
every new service fails with

```
[IPC] Failed to create server - check system logs or queue permissions
[IPC] Server appears deadlocked (timeout), entering repair mode. Clearing queue ...
```

and even the shipped `Binary\test_lingofuse.exe` fails. This is a property of
the native transport, not of this binding; it was observed and cleaned during
development (258 leftover files, 66 GB, system drive at 19 MB free).

Mitigation shipped here:

```powershell
.\tools\ipc-scratch.ps1 -List              # how much is lying around
.\tools\ipc-scratch.ps1 -OlderThanMinutes 30   # delete stale files only
```

`clean.ps1` calls the second form automatically, and `test.ps1` now performs
the same cleanup as its last step (files older than two minutes), because one
full run leaves about 20 GB behind. Files still mapped by a live process
cannot be deleted and are skipped, so running the cleaner next to a live service
is safe.

A subtler symptom of the same leftovers: a queue owned by a process that was
killed keeps its name, so the next service on that endpoint reports
`Listening successed` but never links - its own client stays offline,
`PrepareDone` returns 0 and every call comes back empty. `ipc:cross` scenarios
therefore clear the scratch between runs, and test endpoints carry a random
suffix so they cannot adopt a dead queue.

### 11.0 First stop for any environment problem

`check_env.ps1` covers the traps that cost the most time on this binding:

* a second, older `LingoFuse64.dll` earlier in the search order
  (`%LINGOFUSE_NATIVE_DIR%`, then `PATH`) that wins over `..\Binary`;
* a payload that loads but a dependency (`z_ipc_64.dll`, `mimalloc64.dll`) that
  does not, reported as `0x8007007E`;
* a payload whose export table no longer matches `LfNative.vb`, caught before
  the first call instead of inside it;
* a full system drive or a scratch directory over 20 GB, which makes every
  service fail with `Failed to create server`;
* a demo still holding `temp\bin\LingoFuse.VB.dll`, which makes the next build
  fail with `MSB3021/MSB3027`.

It reads the export table itself (pure PowerShell PE parsing, no dumpbin) and
then binds one symbol through the real loader, so "the file is there" and "the
runtime can use it" are checked separately.

---
## 11.1 Environment gotcha: this share ignores directory deletion

The repository lives on `\\fileserver\CoreLibrary` (X:). That share answers a
directory delete with success and then keeps the directory. Verified on a
fresh three-level tree with `Directory.Delete`, `rd /s /q` and `robocopy /MOVE`:
the files disappear, the directories stay, and a later `Test-Path` proves they
are still real (a file can be created inside them). Files delete normally, so
the gigabytes always go away; only the empty skeleton survives.

`clean.ps1` therefore deletes files first, then directories, and reports the
truth:

```
temp is empty of data: 0 files, 96 empty director(ies) remain.
  Those directories hold no bytes and will be reused by the next build.
```

Nothing in the binding depends on the directories being absent - the next build
recreates them anyway - so this is cosmetic. It is documented here because a
plain `Remove-Item -Recurse` on `temp` throws "directory is not empty" halfway
through, which looks like a failed cleanup when the data is in fact gone.

---

## 12. Test evidence

### 12.1 Unit suite

81 cases in these groups, all passing:

```
Data :: construction and cursor      4 / 4
Data :: typed encoding               5 / 5
Data :: strings                      6 / 6
Data :: raw bytes                    5 / 5
Data :: lifetime                     4 / 4
Uid  :: value type                   6 / 6
App  :: registration                 8 / 8
App  :: local call and notify        8 / 8
Options and status                   8 / 8
Network :: app name addressing       3 / 3
Network :: notify                    3 / 3
Network :: queries and identity      3 / 3
Network :: p2p group addressing      1 / 1
Network :: asynchronous calls        3 / 3
Network :: concurrency               2 / 2
Network :: lifecycle                 2 / 2
Contract :: callback scope           5 / 5
Contract :: trace log                1 / 1
Contract :: empty replies            1 / 1
Contract :: rebuild                  3 / 3
```

Every network case starts a real service plus client on a unique
`ipc:vb_t_<pid>_<seq>_<random>` endpoint, so routing, identity, P2P groups and
async completion are exercised against the real transport, not a mock. The
random tail matters: an IPC queue outlives the process that created it, and a
pid-only name could attach a run to a dead queue from an earlier process.

The `Contract` group is the knowledge-base conformance suite: callback
re-entrancy, the trace pump, the empty-reply diagnostic, and the
`Rebuild` recovery path plus its `Shutdown` counterpart (see the guide, §13).

### 12.2 Interoperability matrix

`tools\interop-matrix.ps1` runs seven scenarios against the prebuilt foreign
peers that ship in this repository. Each run writes its logs to `temp\interop\`
(removed by `clean.ps1`); `docs\test-report.md` holds the counters of the
final run so the numbers survive the cleanup.

| # | Direction | Counterpart | Outcome |
| --- | --- | --- | --- |
| 1 | VB client -> VB worker | this binding | 120 calls, 0 failed |
| 2 | VB client -> C++ worker | `Binary\CrossNode.exe` | 120 calls, 0 failed, 28 `inv_seri` served |
| 3 | C++ client -> VB worker | `Binary\CrossCall.exe` | 1546 calls, 100 % success, 765 `inv_seri` served |
| 4 | VB client -> Python worker | `py\cross\cross_node.py` | 120 calls, 0 failed, 28 `inv_seri` served |
| 5 | Python client -> VB worker | `py\cross\cross_call.py` | 49 good replies, 0 bad |
| 6 | VB client -> Pascal worker | `pascal\cross_demo\cross_node.exe` | 120 calls, 0 failed, 28 `inv_seri` served |
| 7 | Pascal client -> VB worker | `pascal\cross_demo\cross_call.exe` | 50 good replies, 0 timeouts, 27 `inv_seri` served |

Notes:

* Every scenario reuses the endpoint `ipc:cross` because the foreign demos
  hard-code it, so the script clears the IPC scratch between scenarios. A queue
  left behind by a killed scenario makes the next service bind but never link
  (its own client stays offline, `PrepareDone` returns 0, every call is empty) -
  that was the actual cause of both Python scenarios failing while C++ and
  Pascal passed.
* A queue left by a killed scenario can still survive as a live object for a
  moment after its file is gone, and then the next coordinator logs `done=0` and
  serves nothing (seen once on scenario 7). Each scenario is therefore retried
  once from a fresh scratch and its row is marked `[retry]`; `-NoRetry` in
  `tools\interop-matrix.ps1` / `test.ps1` keeps the raw first attempt.
* The Pascal demo node also loses requests when the client is the **native C++**
  `CrossCall.exe` (12.6 % success in one run), because it flaps its connection
  (`Succeeded / Disconnected / Succeeded`). The VB client reaches the same node
  and completes its round trips, so the binding is not the limiting factor.
* A client that retries an unreachable target without backoff can issue tens of
  thousands of empty calls per second and destabilise a foreign worker. The VB
  `CrossCall` demo therefore sleeps 2 ms after a failed call, like the Python
  and Pascal reference clients.

---

## 13. 中文摘要

这是 LingoFuse 的 Visual Basic（.NET）第一方绑定，位于 `<lingofuse-root>\VisualBasic`，
直接封装同一套 59 个 C ABI 导出符号，与 C++ / Pascal / Python / C# 等绑定共用
完全一致的二进制线格式（小端整数、UTF-8 + 单个 NUL 的字符串、无长度前缀）。

* 单元测试 71 例全通过：数据句柄、UID、注册、本地调用、选项、网络寻址、P2P 组、
  异步、并发、生命周期。
* 互通测试 7 个场景全通过：VB 与 C++、Python、Pascal 双向互调，包含 int32 溢出边界。
* `build.ps1` / `test.ps1` / `clean.ps1` 全部使用相对路径，构建产物只在 `temp\`。
* 两个必须知道的坑：
  1. VB 默认**检查整数溢出**，跨语言 `add` 必须显式按 32 位回绕，否则大数会抛异常导致空回复；
  2. LingoFuse 的 IPC 每启动一个服务会在 `%ProgramData%\boost_interprocess` 留下约
     335 MB 共享内存文件且不自动删除，反复测试会塞满 C 盘并让所有服务启动失败，
     用 `tools\ipc-scratch.ps1` 或 `clean.ps1` 清理。
