# LingoFuse Kotlin Binding — Knowledge Base + README

> 中文版：[README.md](README.md)

> **LingoFuse is the foundation for cross-language messaging. This file is the complete
> knowledge base of the Kotlin binding: a getting-started README and the reference you
> keep open while working.**
>
> - Kotlin/JVM, **zero third-party dependencies** — no JNA, no JNI, no JSON library, no
>   test framework;
> - built directly on the JDK FFM API (`java.lang.foreign`, JEP 454, **final since JDK 22**)
>   against the C ABI of `LingoFuse64.dll`;
> - the wire protocol is **byte-for-byte** compatible with the 20 existing language
>   bindings (Pascal, C++, C#, Java, Go, Rust, Python, ...);
> - anything marked *measured* below was actually run on this machine, not copied from a
>   document.

---

## Contents

1. [Scope and trade-offs](#1-scope-and-trade-offs)
2. [Layout](#2-layout)
3. [Requirements and the four scripts](#3-requirements-and-the-four-scripts)
4. [Five-minute tour](#4-five-minute-tour)
5. [The five core abstractions](#5-the-five-core-abstractions)
6. [Three addressing modes](#6-three-addressing-modes)
7. [Wire contract](#7-wire-contract)
8. [DataHandle semantics](#8-datahandle-semantics)
9. [Callback execution model](#9-callback-execution-model)
10. [Async subsystem](#10-async-subsystem)
11. [JSON and LfIo](#11-json-and-lfio)
12. [Options table](#12-options-table)
13. [Status, network events, P2P registry](#13-status-network-events-p2p-registry)
14. [Exception model](#14-exception-model)
15. [Cross-language interop](#15-cross-language-interop)
16. [Test system](#16-test-system)
17. [Measured performance](#17-measured-performance)
18. [Known limits and framework behavior notes](#18-known-limits-and-framework-behavior-notes)
19. [Troubleshooting](#19-troubleshooting)
20. [Alignment checklist](#20-alignment-checklist)

---

## 1. Scope and trade-offs

**What it does**

- Maps all **59 exported symbols** of `LingoFuse64.dll` to type-safe Kotlin API;
- mirrors the abstractions of the Java / Go / Rust bindings: `Framework`, `AppHandle`,
  `DataHandle`, `Target`, `Options`, `LingoFuseStatus`, `NetworkEvents`, `P2PRegistry`,
  `LfIo`, `AsyncTask`;
- ships its own JSON codec (`JsonValue` / `JsonWriter` / `JsonParser`), because the LF
  convention across industries is "JSON text inside a `DataHandle`";
- ships a test harness (`Suite` / `TestReporter`) that emits the same **JSONL** as the
  other bindings, so CI can diff reports across languages.

**What it deliberately does not do**

| Not used | Why |
| --- | --- |
| JNA / JNI / native shim | FFM is a first-class JDK feature; no extra ABI layer |
| Jackson / kotlinx-serialization | an IPC binding should not force a multi-megabyte JSON library on callers |
| Gradle / Maven | every other binding in this repo is "one script, one command" |
| JUnit | tests must run from `java -cp` and produce the shared JSONL schema |
| Coroutines | callbacks arrive on native threads; the binding exposes `AsyncTask.await()` and leaves the coroutine wrapper to the caller |

Why FFM: a `LF_Call` through JNA pays reflection and boxing per call; FFM `MethodHandle`s
are direct calls after JIT. Measured in-process cost here is **71 µs/call**, and most of it
is `LF_CreateData` plus locking, not the FFI hop.

---

## 2. Layout

- `kotlinc/README.md / README_en.md` — this knowledge base (zh / en)
- `kotlinc/check_env.ps1` — toolchain self-check
- `kotlinc/build.ps1` — compile main and test modules
- `kotlinc/test.ps1` — all suites + cross-process fixtures + demo acceptance
- `kotlinc/clean.ps1` — empty the artifact root (and verify it)
- `kotlinc/src`
- `kotlinc/src/main/kotlin/lingofuse`
- `kotlinc/src/main/kotlin/lingofuse/Framework.kt` — prepare / start / call / notify / async / shutdown
- `kotlinc/src/main/kotlin/lingofuse/AppHandle.kt` — App lifecycle and API registration
- `kotlinc/src/main/kotlin/lingofuse/DataHandle.kt` — payload handle: typed LE I/O, snapshot, side data
- `kotlinc/src/main/kotlin/lingofuse/Options.kt` — every LF_SetOption key, typed
- `kotlinc/src/main/kotlin/lingofuse/LingoFuseStatus.kt` — status queue, main-thread query, waitFor*
- `kotlinc/src/main/kotlin/lingofuse/NetworkEvents.kt` — global connect / disconnect callbacks
- `kotlinc/src/main/kotlin/lingofuse/P2PRegistry.kt` — process-wide P2P namespace
- `kotlinc/src/main/kotlin/lingofuse/Json.kt` — JsonValue / JsonWriter / JsonParser
- `kotlinc/src/main/kotlin/lingofuse/LfIo.kt` — string frame, JSON frame, raw bytes frame
- `kotlinc/src/main/kotlin/lingofuse/address/Target.kt` — sealed Target: App / Uid / P2p
- `kotlinc/src/main/kotlin/lingofuse/async/Async.kt` — AsyncTask / AsyncResult / AsyncSupport
- `kotlinc/src/main/kotlin/lingofuse/errors/Errors.kt` — four exception types
- `kotlinc/src/main/kotlin/lingofuse/ffi` — Linker, loader, 59 MethodHandles, upcalls, reaper
- `kotlinc/src/main/kotlin/lingofuse/demo`
- `kotlinc/src/main/kotlin/lingofuse/demo/EchoDemo.kt` — single-process, every addressing mode
- `kotlinc/src/main/kotlin/lingofuse/demo/DemoArgs.kt` — --key=value parsing + auto exit
- `kotlinc/src/main/kotlin/lingofuse/demo/cross` — Service / Node / Call, contract-compatible
- `kotlinc/src/test/kotlin/lingofuse/test`
- `kotlinc/src/test/kotlin/lingofuse/test/Harness.kt` — Suite / TestReporter / assertions / JSONL
- `kotlinc/src/test/kotlin/lingofuse/test/TestMain.kt` — runner (--suite / --jsonl / --filter / --list)
- `kotlinc/src/test/kotlin/lingofuse/test/eleven suites` — 269 cases total

Artifact root: `<demos>\lingofuse\kotlinc\temp` by default (override with `-TempRoot` or
`LINGOFUSE_KOTLIN_TEMP`; it degrades to `kotlinc\temp` when `<demos>` is absent). It only ever
contains `bin\`, `build\`, `test\`, `logs\`, and **must be empty when the work is done** —
`clean.ps1` enforces and verifies that.

---

## 3. Requirements and the four scripts

| Item | Requirement | Measured here |
| --- | --- | --- |
| JDK | **22+** (FFM final; 21 is preview) | 26.0.2 ✅ |
| Kotlin compiler | 1.9.20+; this binding uses 2.x syntax | 2.4.21 ✅ |
| Runtime flag | `--enable-native-access=ALL-UNNAMED` | ✅ |
| Native | `LingoFuse64.dll` + `z_ipc_64.dll` + `mimalloc64.dll` | copied from `..\Binary` ✅ |
| Bytecode target | `-jvm-target 21` (kotlinc 2.x cap, runs on 22+) | ✅ |

```powershell
.\check_env.ps1                    # java version, native-access flag, kotlinc, DLLs, writable root
.\build.ps1 -Clean -WithTests      # compile main + tests
.\test.ps1                         # everything, incl. cross-process fixtures
.\test.ps1 -Transport both         # run the remote suite over IPC and TCP
.\test.ps1 -SkipRemote             # single-process suites only
.\test.ps1 -SkipBuild -Suite json,lfio
.\test.ps1 -Relay kotlin -RemoteEndpoint 127.0.0.1:9901   # same remote suite over TCP
.\clean.ps1                        # empty the root and verify
.\clean.ps1 -Keep bin -WhatIf      # dry run
```

Every script derives paths from `$PSScriptRoot`; there is no hard-coded absolute path, so
the directory can be copied elsewhere. `kotlinc` is resolved as `-Kotlinc` → `KOTLIN_HOME`
→ `PATH`; `java` as `JAVA_HOME` → `PATH`.

`check_env.ps1` explicitly probes whether the JVM accepts
`--enable-native-access=ALL-UNNAMED`, because a missing flag — not a missing DLL — is the
most common reason a FFM binding "does not start".

---

## 4. Five-minute tour

```kotlin
import lingofuse.*

fun main() {
    // 1. Must be set before the tunnel is prepared; the library rejects changes later.
    Options.setOverlapConnection(true)
    Options.setWaitConnectionReadyOk(true)
    Options.setWaitConnectionTimeout(10_000L)

    // 2. Register APIs: input handle in, output handle out.
    val app = AppHandle("KotlinDemo", "my first binding")
    app.registerCallOrThrow("echo", "echo a string back") { input, output ->
        output.writeString("echo:" + input.readString())
    }

    // 3. Bring the tunnel up. An ipc:<name> endpoint is a named pipe, no port.
    Framework.resetPrepare()
    check(Framework.prepareService("ipc:demo", "ipc:demo") > 0)
    check(Framework.prepareClient("ipc:demo", app) > 0)
    check(Framework.startFramework())

    // 4. Call. Target chooses addressing, timeout is explicit.
    DataHandle("echo").use { request ->
        request.writeString("hello")
        Framework.call(Target.App("KotlinDemo"), request, 5_000L).use { response ->
            println(response.readString())   // echo:hello
        }
    }

    // 5. Fixed teardown order: main thread → app → P2P namespace → framework.
    Framework.exitMainThread()
    app.close()
    P2PRegistry.clear()
    Framework.shutdown()
}
```

`EchoDemo` walks all six stages by itself and exits (measured output):

```
[setup] framework running, main thread=true
[local] add(20,22) -> 42
[call] app  -> echo:hello from Kotlin
[uid]  self = 8dbd9f58...            ← this process's 32-byte tunnel UID
[call] uid  -> echo:via uid
[async] outcome=Success text='async hello'
[notify] half way there
[call] p2p  -> p2p:group message
[demo] all steps done
```

`--endpoint=ipc:xxx` overrides the endpoint. The default name is human-friendly on
purpose; automation should still pass a unique name (see the IPC self-test note in §18).

---

## 5. The five core abstractions

| Abstraction | Lifetime | Responsibility | Hard constraint |
| --- | --- | --- | --- |
| `Framework` (object) | process | prepare / start / call / notify / async / shutdown / options | `prepareDone` succeeds once per process |
| `AppHandle` | explicit `close()` | owns one App, registers Call/Notify APIs | free the app first, retire stubs last |
| `DataHandle` | `AutoCloseable`, use `use {}` | payload I/O, typed LE, P2P side data | never close a handle the framework gave you |
| `Target` (sealed) | value | `App` / `Uid` / `P2p` | P2P is never local-first |
| `Options` (object) | set before start | typed wrappers for every `LF_SetOption` key | `set` works at runtime, `get` returns the start snapshot |

Call path:

```
your Kotlin code
   DataHandle("api")        ← LF_CreateData(apiName)
   request.writeInt32(...)  ← LF_WriteBuffer
   Framework.call(...)      ← LF_Call / LF_UID_Call / LF_P2PNAME_Call (blocking)
        ↓ native
   target handler(input, output)   ← upcall into your lambda
        ↓
   returned DataHandle (size == 0 means timeout / unreachable)
```

---

## 6. Three addressing modes

| Mode | Resolution | Use for | Pitfall |
| --- | --- | --- | --- |
| `Target.App(name)` | local → network | almost everything | duplicate app names fight over registration |
| `Target.Uid(uid32)` | local → network | a specific tunnel (session, worker) | the UID belongs to a *connection*; it changes on reconnect |
| `Target.P2p(group)` | server only | discovery, group fan-out | **not** local-first, even if this process is a member |

Two sources of a UID:

1. `input.p2pUid()` inside a handler — the **sender's** tunnel UID, carried as side data;
   only input handles have it.
2. `DataHandle.p2pUid()` — this process's own UID (`LF_Get_P2P_UID`); the native pointer is
   only valid for about five seconds, the binding copies it out immediately.

```kotlin
val uid = Target.uidFromHex("8dbd9f58-...")   // '-' and ':' are tolerated
if (!Target.isNullUid(uid.bytes)) { /* addressable */ }
```

---

## 7. Wire contract

| Item | Rule |
| --- | --- |
| Integers | **little-endian**, fixed width. No varint, no length prefix |
| Strings | UTF-8 bytes + **one `\0`** (`writeString`); `readString` stops at the first NUL or the end of the handle |
| UID | fixed **32 bytes** |
| Floats | IEEE-754 LE |
| Composite payloads | fields concatenated in order; the reader decodes the same order. No names, no version tag |
| Empty reply | `size == 0` — not `null`, not an exception |

The shared `cross` contract (identical in all 21 bindings):

```
endpoint : ipc:cross
app      : demo

API add      : in  [int32 a][int32 b]                      → out [int32 a+b]
API inv_seri : in  [u8=200][u16=0x10][u32=0x2F][u64=0x3F]
                   [str="hello world"][f32=3.14]            → out [f32][str][u64][u32][u16][u8]
```

`inv_seri` echoes the payload in reverse with types preserved, which catches wrong
endianness, lost string terminator, and float/double confusion in one shot. Measured reply
from the Kotlin side: `[3.14, "hello world", 63, 47, 16, 200]`.

`readString()` tolerates peers that omit the terminator: it scans to the first NUL and
falls back to the end of the handle. `readStringBytes()` returns the bytes without the NUL.

---

## 8. DataHandle semantics

| Member | Native | Behavior (measured) |
| --- | --- | --- |
| `size` | `LF_GetSize` | payload length in bytes |
| `position` (var) | `LF_GetPos` / `LF_SetPos` | read/write cursor; **`SetPos` grows lazily** |
| `remaining` | derived | `size - position`, clamped at 0 |
| `setSize(n)` | `LF_SetSize` | explicit length; **the cursor is clamped when shrinking** (below) |
| `writeBytes` / `readBytes` | `LF_WriteBuffer` / `LF_ReadBuffer` | returns bytes moved |
| `readBytesExact` | same | throws `LingoFuseIoException` when short |
| `tryReadBytes` | same | returns `ReadResult`, never throws |
| `readAllBytes` | same | from the cursor to the end |
| `snapshot()` | same | full copy that does not move the cursor |
| `p2pUid()` / `p2pName()` | `LF_Get_P2P_UID` / `LF_Get_P2P_Name` | meaningful on **input** handles only |
| `createPermanent(api)` | `LF_CreateData` | pooled long-lived handle |

**`LF_SetPos` grows lazily, not eagerly** (measured):

```kotlin
h.size            // 0
h.position = 10   // position is 10 at once, size stays 0
h.size            // 0        ← the header says "implicit grow"; reality is lazy
h.writeInt8(1)    // this write performs the growth
h.size            // 11       ← the first 10 bytes are zero-filled
```

The binding does not hide this: the `position` KDoc states the measured semantics and
`DataHandleTest` pins it with an assertion. **This is a documented-vs-actual mismatch in
the base library and has been reported.**

**`setSize` and the cursor**: growing leaves the cursor alone; shrinking below it clamps
the cursor to the new length (`pos=3, setSize(2) -> pos=2`), the only way to keep
`pos <= size`. Tests pin that too.

**One writer thread per handle**: the binding serialises every native call with a lock, but
LF's buffer-growth path crashes when several threads keep touching the same handle (chapter
18, item 11). A handle per thread is fully safe.

Ownership: handles returned by `Framework.call` are yours (`use {}`); `input`/`output` in a
handler and the async callback's result belong to the framework. Pooled handles are
reclaimed after `DataHandle_Idle_Timeout=600000` ms with a scan every
`DataHandle_Pool_Scan_Interval=5000` ms (`hint: Data handle pool "N" handles automatically
freed` in the log).

---

## 9. Callback execution model

Handlers are called **from native into the JVM** through `Linker.upcallStub`. The only
Kotlin-specific requirement is that the dispatch target is `@JvmStatic`, because
`MethodHandles.Lookup.findStatic` cannot see instance or companion members otherwise. That
is already encapsulated in `CallbackBridges`, so business code never sees it.

| Scenario | Callback thread (measured) |
| --- | --- |
| local-first hit (calling yourself) | the **caller's** thread (`main` in the demo) |
| cross-process | a DLL worker thread (related to `IPC_Serv_ThreadCount`) |

Never assume a thread inside a handler, and never rely on thread-locals.

Forbidden inside a callback (deadlock, not "might deadlock"): re-entering
`call` / `notify` / `shutdown`, blocking for a long time, or letting an exception escape
into native.

Exceptions are caught at the upcall boundary and routed to
`Framework.reportCallbackError`:

```kotlin
Framework.setCallbackErrorHandler { source, error -> log.error("callback failed in $source", error) }
Framework.setCallbackErrorStderrFallback(false)   // stderr fallback when no handler is set
```

Silently swallowed callback exceptions are a debugging nightmare, so this channel is both
observable and tested (`IntegrationTest` asserts a throwing handler neither breaks the
framework nor gets lost).

---

## 10. Async subsystem

```kotlin
val task = Framework.asyncCall(Target.App("demo"), request) ?: return   // null = not queued
when (val outcome = task.await(10_000L)) {
    is AsyncResult.Success   -> println(outcome.bytes.size)
    is AsyncResult.Failure   -> println(outcome.error)
    AsyncResult.Timeout      -> println("no reply in 10 s")
    AsyncResult.NotQueued    -> println("framework refused")
}
```

| Fact | Detail |
| --- | --- |
| `param` handle | enqueueing happens inside `asyncCall`, so closing the request right after the call returns is safe |
| Result bytes | copied to a `ByteArray` inside the callback; the native handle is released by the framework |
| Stub retirement | delayed (`COMPLETED_GRACE_MS=5 s`, `ABANDON_GRACE_MS=60 s`) so native can never hold a freed stub |
| Local hit | executed **inline**: when `asyncCall` returns the task is already done, so a local hit can never observe a timeout |
| `await(<= 0)` | only waits for an already-settled result, never blocks |

Real timeouts are tested across processes (`RemoteAsyncTest`): a `slow` handler sleeps
1200 ms, `await(300)` must return `Timeout`, and the late reply must not break anything.
That second assertion is worth more than the first.

---

## 11. JSON and LfIo

```kotlin
val obj = JsonValue.obj(
    "id" to 42,
    "name" to "张三",
    "tags" to JsonValue.arr("a", "b"),
    "nested" to JsonValue.obj("ok" to true)
)
LfIo.writeJson(handle, obj)             // UTF-8 + NUL terminator

when (val r = LfIo.tryReadJson(handle)) {
    is DataHandle.ReadResult.Ok -> println(r.value)
    else -> println("empty or malformed")
}
```

- `JsonValue.Num` keeps the **raw text**; `asLong()` / `asDouble()` convert on demand, so
  `1e400` is not silently turned into `Infinity`.
- `JsonWriter` emits compact output and writes non-ASCII as UTF-8 literals, not `\uXXXX`.
- `JsonParser` is strict: rejects trailing garbage and single quotes, caps nesting at
  **512**, and reports errors with a character offset.

`LfIo` is the framing layer: `writeString` / `readString` / `readStringBytes`,
`writeRawJson` / `readRawJson`, `writeJson` / `readJson` / `tryReadJson`, `readAllBytes`.

---

## 12. Options table

| Key | Binding method | Measured default | Notes |
| --- | --- | --- | --- |
| `Wait_Connection_Timeout` | `setWaitConnectionTimeout(ms)` | 30000 | connect wait cap |
| `IPC_Serv_ThreadCount` | `setIpcServThreadCount(n)` | 10 | server workers |
| `IPC_Serv_MaxQueueLength` | `setIpcServMaxQueueLength(n)` | 10240 | queue depth |
| `IPC_Serv_MaxMsgSize` | `setIpcServMaxMsgSize(n)` | 32768 | per-message cap of the server **command queue**. **Measured: it does not cap data payloads** — forced to 1024 bytes, an 8 MiB payload still round-trips intact (see §18) |
| `Fixed_Sequenced_Time` | `setFixedSequencedTime(ms)` | 20000 | sticky routing window |
| `LF_P2P_name` | `setP2pName(name)` | empty | the **only** option readable at runtime |
| `DataHandle_Idle_Timeout` | `setDataHandleIdleTimeout(ms)` | 600000 | pooled handle reclaim |
| `DataHandle_Pool_Scan_Interval` | `setDataHandlePoolScanInterval(ms)` | 5000 | reclaim scan period |
| `No_Reponse_Cmd_NULL_Flush_Threshold` | `setNoReponseCmdNullFlushThreshold(n)` | 5000 | the historical `No_Reponse` spelling is preserved |
| `Quiet` | `setQuiet(bool)` | True | less logging |
| `ConsoleOutput` | `setConsoleOutput(bool)` | True | console echo |
| `Overlap_Connection` | `setOverlapConnection(bool)` | — | recommended on |
| `Wait_Connection_ReadyOk` | `setWaitConnectionReadyOk(bool)` | — | recommended on |
| `ShowThreadID` | `setShowThreadId(bool)` | — | thread id in logs |
| `password` | `setPassword(s)` | — | reads back as `********` |
| `debug` | `setDebug(cmd)` | — | **write-only**, reads back `(no value: debug is write-only)` |

Two measured deviations that every user must know:

1. **`get` returns the start snapshot.** A runtime `set` does take effect (the library
   prints lines such as `Wait Connection TimeOut = 7.50`), but `get` keeps reporting the
   value captured at startup. `LF_P2P_name` is the exception — it is a live setting.
2. **Boolean literals are `True` / `False`.** Any non-boolean text is parsed as `True`.
   `Options.setBoolean` normalizes this; do not hand-roll the string.

---

## 13. Status, network events, P2P registry

```kotlin
val pending = LingoFuseStatus.statusCount()
val messages = LingoFuseStatus.drainStatus(32)
LingoFuseStatus.postStatus("my marker")          // your own timing markers
if (!LingoFuseStatus.checkMainThread()) { /* the main loop is not running */ }

LingoFuseStatus.checkApp("demo")
LingoFuseStatus.checkApi("demo", "add")
LingoFuseStatus.checkUid(uid32)
LingoFuseStatus.waitForApi("demo", "add", 15_000L)   // deadline-based polling
LingoFuseStatus.waitForApp("demo")
LingoFuseStatus.waitForP2pApi("group", "p2p_echo")

NetworkEvents.set(onConnect = { println("up: $it") }, onDisconnect = { println("down: $it") })
P2PRegistry.registerCall("p2p_echo", "process-wide echo") { input, output ->
    output.writeString("p2p:" + input.readString())
}
P2PRegistry.clear()
```

`NetworkEvents.set` installs the new stub **before** swapping the native pointer and only
then retires the old one, so there is never a window with a dangling callback.

---

## 14. Exception model

```kotlin
open class LingoFuseException(message: String, cause: Throwable? = null)
class LingoFuseIoException(...)               // short read, dead handle
class LingoFuseObjectDisposedException(...)   // handle already closed
class LingoFuseRegistrationException(...)     // registration refused
class LingoFuseTimeoutException(...)          // only on opt-in throwing paths
```

Default is **do not throw**: `Framework.call` never returns null and signals a timeout with
`size == 0`; `tryCall` returns null; `AsyncTask.awaitOrThrow` throws. IPC timeouts are a
normal path, not an exceptional one.

---

## 15. Cross-language interop

```powershell
<lingofuse-root>\Binary\CrossService.exe                      # relay (official binary)
java -cp ... lingofuse.demo.cross.CrossNode --endpoint=ipc:cross --app=demo --idle-seconds=60
java -cp ... lingofuse.demo.cross.CrossCall --endpoint=ipc:cross --seconds=10 --threads=32
```

Measured on this machine (Windows):

| Direction | Caller | Callee | Result | Throughput |
| --- | --- | --- | --- | --- |
| official → Kotlin | `Binary\CrossCall.exe` (native, 32 threads / 10 s) | Kotlin `CrossNode` | **1568 / 1568 ok**, 0 failed | 155.7 calls/s |
| Kotlin → official | Kotlin `CrossCall` (16 threads / 8 s) | `Binary\CrossNode.exe` | **624 / 624 ok**, 0 failed | 77.6 calls/s |
| Kotlin → Kotlin | Kotlin `CrossCall` (16 threads / 6 s) | Kotlin `CrossNode` | 464 / 464 ok | 75.9 calls/s |

The most valuable part is `inv_seri`: the official node prints
`[3.14, "hello world", 63, 47, 16, 200]` and the Kotlin node prints the identical sequence,
which proves u8/u16/u32/u64/string/f32 read-write, reversal and endianness all line up.

---

## 16. Test system

```powershell
.\test.ps1                 # build → 11 suites (one JVM each) → EchoDemo acceptance → summary
.\test.ps1 -Transport both # run remote-async a second time over TCP (same cases, other transport)
.\test.ps1 -SkipBuild -Suite json,lfio   # a subset
```

One JVM per suite is intentional: `LF_PrepareDone` is once-per-process and `LF_Shutdown`
frees the process-wide handles, so sharing a JVM would turn restart tests into
cross-test pollution.

| Suite | Cases | Coverage |
| --- | --- | --- |
| `data-handle` | 51 | every integer width at MIN/MAX/0/-1, u32 above Int.MAX, u64 bit patterns, NaN/±Inf/-0.0 bit patterns, 1 MiB binary, multiple string frames, lazy grow, cursor clamping on `setSize`, permanent/borrowed handles |
| `string-frame` | 14 | UTF-8 1/2/3/4-byte sequences, ZWJ family emoji, empty string, embedded NUL truncation, missing terminator, invalid UTF-8 replacement, 64 KiB CJK, 1 MiB |
| `json` | 40 | exact depth edge (513 accepted, 514 rejected), full escape table, `\u0000`, lone surrogate, duplicate keys, BOM, `1e400`, textual `01`/`1.`, two seeded fuzz runs (100 documents) |
| `lfio` | 25 | string/JSON/raw frames, empty frame vs `null`, several frames in order, every `Target` spelling and rejection |
| `options` | 24 | exact text of all 16 keys, every key readable, default snapshot, `passwd` alias, unparsable -> 0, negative -> unsigned echo, `Long.MAX` overflow -> 0 |
| `async-state` | 21 | full state machine, two waiters, 100 tasks over 8 threads, `Failure(null)`, empty success, duplicate complete, `await(0)` / negative timeout |
| `concurrency` | 10 + 1 skip | per-thread handles, concurrent snapshots, close race, resize race, 64-thread create/destroy, permanent handles, concurrent JSON/UID calls; **one skip records a reproduced native crash** (chapter 18, item 11) |
| `negative` | 19 | empty/duplicate registration, unregister of unknown, case-insensitive names, `localCall` routing by handle name, zero/negative timeouts, unknown app/api, every entry point after close |
| `integration` | 37 | three addressing modes x call/notify, async and sequenced, side data, 1 MiB sync payload, error channel, status queue, case folding, handle reuse |
| `lifecycle` | 3 | prepareDone semantics, shutdown + restart, second instance still serves |
| `remote-async` | 12 | cross-process sync/async/sequenced, **real timeout with a late reply**, 16 in-flight async calls, 256 KiB typed payload, unregistered API; `-Transport both` runs it over IPC and TCP |
| Demo acceptance | 7 markers | each `EchoDemo` stage is asserted by its exact output line |

**269 cases: 268 pass, 0 fail, 1 recorded skip** (two consecutive full `-Transport both`
runs: `passed=268 failed=0 skipped=1`). The skip is not unfinished work - it is a
**reproducible native defect**, kept visible in the report instead of being deleted:

> Eight threads writing the SAME `DataHandle` (concurrently, or handing it over through
> `join`, 100 frames each) crashes inside `LingoFuse64.dll -> mimalloc64.dll`
> (`EXCEPTION_ACCESS_VIOLATION`). `8x10`, `16x10` and `2x400` pass, so the trigger scales
> with how many threads touched the buffer while it grew. The binding's lock already
> serialises every native call, so this is LF freeing through the calling thread's allocator
> heap - not a binding concurrency bug. Practical rule: **one writer thread per handle**
> (a handle per thread is fully safe and covered by the rest of the `concurrency` suite).

**The demo acceptance retries once on a known init race**: LF occasionally spins in its own
`Server appears deadlocked ... entering repair mode` loop at startup, so the app never
becomes visible (§18, item 1). `test.ps1` then prints
`[warn] EchoDemo hit the LF init race ... retrying once`, reruns the demo on a fresh
endpoint, and only fails if the second attempt fails too - an occasional race cannot turn the
run red, and nothing is hidden (`demo-echo.retry.txt` is kept).

JSONL report shape (identical to the other languages, under `temp\test\*.jsonl`):

```json
{"type":"suite-start","suite":"json","count":40}
{"type":"test","suite":"json","name":"...","status":"pass","duration_ms":3}
{"type":"suite-end","suite":"json","passed":40,"failed":0,"skipped":0,"duration_ms":30}
{"type":"summary","passed":40,"failed":0,"skipped":0,"duration_ms":30}
```

Adding a case: `test("name") { ... }` with `assertTrue/assertFalse/assertEquals/assertThrows/assertNear/assertContains`
from `Harness.kt`; every asynchronous assertion goes through `awaitUntil(ms) { ... }` (poll
to a deadline, never a fixed sleep); use `beforeEach`/`afterEach` for per-case setup and
cleanup, and `afterAll` for the suite. Tests that reach `internal` members (for example
`AsyncTask.complete`) need `-Xfriend-paths=`, which `build.ps1` already passes.

---

## 17. Measured performance

| Scenario | Number | How |
| --- | --- | --- |
| In-process local-first call | **71 µs** (5000 calls, worst 4.8 ms cold-start spike) | register `add`, round-trip it 5000 times |
| Cross-process IPC round-trip | **202 ms** (200 calls, worst 209 ms, very stable) | single thread against `CrossNode.exe` |
| Cross-process TCP round-trip | **158.7 ms** (200 calls, worst 208 ms) | same Kotlin trio on `127.0.0.1:9901` |
| Cross-process throughput (IPC) | ≈ **threads × 5 calls/s** | 32 threads → 155/s, 16 threads → 77/s, linear |
| Cross-process throughput (TCP) | 16 threads / 8 s → **753 calls, 92.2 calls/s** (100% ok) | same config, TCP endpoint |
| Large payload round-trip (IPC) | 1 MiB **412 ms** / 4 MiB **544 ms** / 8 MiB **1087 ms**, byte-identical | `BigPayloadProbe` echo + size check |

That 200 ms is **not** Kotlin overhead, and it is **not** IPC polling either: the same trio
over TCP costs 158.7 ms per call, the same order of magnitude. The official native
`CrossCall.exe` hits ~204 ms per thread against the same relay (1568 calls ÷ 32 threads ÷
10 s). So 150–200 ms is the inherent latency of one cross-process call through the relay,
and the binding simply waits for it. The real Kotlin-side cost is the 71 µs in-process
number, of which most is `LF_CreateData` plus copying.

Rule of thumb: use local-first freely in-process; budget cross-process RPC at about five
calls per second per thread. Large payloads are fine — 8 MiB costs about 1.1 s round trip
and needs **no** `IPC_Serv_MaxMsgSize` change (see §18).

---

## 18. Known limits and framework behavior notes

1. **An IPC service self-test race makes the first `LF_PrepareDone` return 0 (observed twice).**
   The native log shows, on a brand-new unique queue name:

   ```
   [IPC] Creating new IPC service queue "lfkotlina1379284080" ...
   [IPC] Server successfully started on queue "lfkotlina1379284080"
   [IPC] Server appears deadlocked (timeout), entering repair mode. Clearing queue ... and restarting...
   ```

   Right after `Server successfully started`, the self-test times out, the library enters
   `repair mode` forever, and `LF_PrepareDone` returns 0 — its return value is
   `Init_Succeeded`, so 0 means "initialisation failed", not "already running". The trigger
   is starting a tunnel with default connection options: the service self-test and the
   client attach race for the same queue, and when the client steals the self-test echo the
   service declares itself dead.
   Handling in this binding: `LifecycleTest` sets the recommended options
   (`Overlap_Connection`, `Wait_Connection_ReadyOk`, `Wait_Connection_Timeout`) in
   `beforeAll` like every other suite and demo, and on `prepareDone != 1` it embeds the
   native status queue in the assertion message. After the fix: six consecutive suite runs
   plus two full `test.ps1` runs, all green.
   **This is a robustness issue in the base library, not a binding bug, and LF is not
   modified** — the suggestion for the native side is to report self-test failure separately
   from init failure and to bound the repair loop.
2. **`LF_SetPos` grows lazily** (§8): the position moves immediately, the size only on the
   next write, and the gap is zero-filled.
3. **`LF_GetOption` returns the start snapshot** (§12); `LF_P2P_name` is the only live one.
3b. **`IPC_Serv_MaxMsgSize` does not cap data payloads (measured; contradicts the folk rule).**
   In `Z.LingoFuse_Export.pas` the key is only assigned to
   `TZNet_Server_IPC.IPC_Serv_MaxMsgSize`, i.e. the server **command queue**. Three control
   runs with the same 1/4/8 MiB payload, changing only that value:

   | `IPC_Serv_MaxMsgSize` | 1 MiB | 4 MiB | 8 MiB |
   | --- | --- | --- | --- |
   | unset (default 32768) | PASS 412 ms | PASS 544 ms | PASS 1087 ms |
   | 16 MiB | PASS | PASS | PASS |
   | **1024 bytes** | PASS 536 ms | PASS 558 ms | PASS 1195 ms |

   Every byte matched and the receiving node saw the exact size. Raising it is therefore
   **not** how you send large messages; payloads travel on the data plane in segments.
4. **`LF_Call` never returns NULL**: timeout or unreachable yields an empty handle
   (`size == 0`). The binding keeps that semantic instead of inventing an exception.
5. **`LF_PrepareDone` succeeds once per process**: a second call returning 0 means "already
   running", not an error. A real restart needs `LF_Shutdown`
   (`Framework.resetPrepare()` only resets the binding's local bookkeeping).
6. **P2P is not local-first**, even when this process is a member of the group.
7. **No re-entrancy inside a callback** (§9).
8. **The `LF_Get_P2P_UID` pointer expires after ~5 s**; the binding copies immediately.
9. **Async results may carry a trailing NUL**: `decodeTextFrame()` truncates at the first
   NUL for text; binary consumers should parse `bytesOrEmpty()` by contract.
10. **`<demos>` is an SMB share (`\\fileserver\Demos`) where a directory cannot be deleted
    at all.** `Remove-Item -Recurse` fails with "directory is not empty" (it deletes the
    parent first); `[System.IO.Directory]::Delete`, `rd /s /q` and the UNC path all report
    success while the entry stays visible (ACL grants Everyone FullControl, so this is
    server-side). Only rename and move work.
    `clean.ps1` therefore accepts **"no files remain"** as the criterion: files are removed
    one by one and re-counted as zero, and surviving empty directory shells are listed with
    an explanation (measured: the final clean removed 169 files and left 39 empty shells).
    `build/clean/test` all follow this rule.
11. **Several threads writing the SAME `DataHandle` crash inside mimalloc (measured,
    reliably reproducible).** The binding's lock already serialises every native call, yet
    both shapes below kill the process outright (`EXCEPTION_ACCESS_VIOLATION`, not an
    exception):

    ```
    C  [mimalloc64.dll+0x3d30]
    C  [LingoFuse64.dll+0x165a0] -> ... -> LF write/grow path
    ```

    - 8 threads writing one handle concurrently (100 frames each);
    - 8 threads **handing the handle over sequentially** through `join` (100 frames each).

    Control runs `8x10`, `16x10` and `2x400` all pass, so the trigger scales with how many
    threads touched the buffer while it grew rather than with the byte count. That points at
    **LF's growth path freeing through the calling thread's allocator heap** - a base-library
    defect the binding cannot fix with a lock (a lock prevents concurrent entry, it does not
    choose which heap LF frees into).

    Engineering rule: **one writer thread per handle**; a handle per thread (the bulk of the
    `data-handle` and `concurrency` suites) is completely safe. The `concurrency` suite keeps
    the crash visible as a `skip` instead of deleting the test.
12. **`localCall` / `localNotify` route by the API name stored in the input handle, and that
    name is case-insensitive.**

    ```kotlin
    app.registerCall("CaseAPI") { _, out -> out.writeString("ok") }

    DataHandle("CaseAPI").use { app.localCall(it) }  // size=3 "ok"
    DataHandle("caseapi").use { app.localCall(it) }  // same target
    DataHandle("q").use { app.localCall(it) }        // size=0, no exception
    ```

    This is the C ABI semantic (`LF_LocalCall` only looks at the handle), not a binding
    choice. It explains the common "I registered it, why is the local call empty?" - the
    handle carried the wrong name, and LF treats it as a legal "no such API" empty result.
13. **Options numeric parsing silently rewrites three kinds of input.**

    | Written | Read back | Why |
    | --- | --- | --- |
    | `"many"` / `""` | `"0"` | parse failure collapses to zero, no error |
    | `-5` | `"18446744073709551611"` | the field is unsigned 64-bit; `getLong()` overflows to 0 |
    | `Long.MAX_VALUE` | `"0"` | parse overflow falls back to 0 |

    Always read a numeric option back after setting it (all three are pinned in `options`).
14. **One set of remote cases runs over both transports.**

    ```powershell
    .\test.ps1 -Transport tcp    # Kotlin relay + 127.0.0.1:9901
    .\test.ps1 -Transport both   # IPC round, then TCP round, two lines in the summary
    ```

    The bundled `Binary\CrossService.exe` only listens on `ipc:cross` (it ignores
    `--endpoint`), so TCP needs `-Relay kotlin` (the script switches automatically for
    `-Transport tcp/both`). 12 cases per round; the last two full runs were green on both.

---

## 19. Troubleshooting

| Symptom | Real cause | Fix |
| --- | --- | --- |
| `UnsatisfiedLinkError: no LingoFuse64 in java.library.path` | no library path | set `LINGOFUSE_LIBRARY=<path>` or `-Dlingofuse.library=<path>`; **in PowerShell quote every `-D`**, otherwise `-Dfoo.bar=x` arrives as `.bar=x` |
| `IllegalCallerException` / restricted-method warning | native access flag missing | add `--enable-native-access=ALL-UNNAMED` |
| lots of `missing native symbol` | DLL older than the header | `NativeMethods.missingSymbols()` lists them; use the matching DLL from `..\Binary` |
| call returns `size == 0` | unreachable target, unknown API, timeout | `LingoFuseStatus.drainStatus()` first, then `checkApi(app, api)` |
| `readBytesExact requested N but only 0 available` | peer wrote nothing, or read/write order mismatch | re-check §7 field by field; remember the string terminator |
| cross-process `"app" no connection` | relay and node on different endpoints | inspect the relay log line `LF_PrepareService: Service("ipc:cross",...)`; **the bundled `CrossService.exe` ignores `--endpoint`** |
| suite hangs until the 300 s cap | IPC self-test failed, stuck in the repair loop | enable `Overlap_Connection` / `Wait_Connection_ReadyOk` before preparing the tunnel; `test.ps1 -PerSuiteTimeoutSec` kills it as a backstop; a suite that failed while the log showed `entering repair mode` is rerun once (`*.attempt1.*` kept) |
| `registerCall` returns false | duplicate API name, or app closed | use `registerCallOrThrow` to surface it immediately |
| Chinese turns into `?` | console encoding | run with `-Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8` (`test.ps1` sets it via `JAVA_TOOL_OPTIONS`) |

---

## 20. Alignment checklist

Adding a language binding means restating the same C ABI contract. This is the Kotlin
status, usable directly as a checklist for a new language:

| Item | Status |
| --- | --- |
| All 59 exports | ✅ `NativeMethods.EXPORT_COUNT = 59`, `missingSymbols()` empty at startup |
| Typed LE I/O | ✅ i8/u8/i16/u16/i32/u32/i64/u64/f32/f64/uid |
| String frame (UTF-8 + NUL) | ✅ `LfIo` |
| Three addressing modes | ✅ `Target.App` / `Uid` / `P2p` |
| Call / Notify / SequencedNotify | ✅ |
| Async (four entry points + result/timeout/abandon) | ✅ |
| Every option key, typed | ✅ including password mask and debug write-only |
| Status queue + readiness queries + waitFor* | ✅ |
| NetworkEvents | ✅ |
| P2PRegistry | ✅ |
| Callback error channel | ✅ injectable handler + stderr fallback |
| JSON codec | ✅ built in, strict parser |
| Cross demo trio | ✅ Service / Node / Call, output format matches |
| JSONL test report | ✅ 11 suites, 269 cases (268 pass + 1 recorded-defect skip) |
| Zero third-party dependencies | ✅ only `kotlin-stdlib` |
| Copy-anywhere relative paths | ✅ every script derives from `$PSScriptRoot` |

---

## Closing note

The value of this binding is not "one more language". It is that the implicit LingoFuse
contract is now executable: endianness, terminators, UID lifetime, the no-re-entrancy rule,
async settlement timing, option snapshot semantics, buffer ownership — each one is pinned by
a test. Change anything on the native side, run `.\test.ps1`, and whichever of the 269 cases
turns red is the contract that moved (the single concurrency skip already pins the exact
reproduction shape of a known native defect in its case name).

If this document disagrees with the measurements, **the measurements win** — and the
disagreement belongs in §18 and in a test. Documents expire; assertions do not.
