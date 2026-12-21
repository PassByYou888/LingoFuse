# LingoFuse Elixir binding

LingoFuse is a multi-language, multi-platform IPC / distributed RPC framework.
The repository already ships twenty language bindings (C++, Python, Pascal,
Go, Rust, Erlang, ...). This directory is the **Elixir binding**: it drives
`LingoFuse64.dll` through its C ABI with a NIF, so it is byte compatible with
every other binding - an Elixir node can be called by a Python, Pascal or C++
client, and the other way round.

```mermaid
flowchart TD
    E["Elixir code<br/>LingoFuse / Framework / AppHandle / DataHandle / Dispatcher"] -->|"NIF (c_src/lingofuse_nif.c, own registry + callback dispatch)"| L["lf_loader.c<br/>loads the library at run time, verifies 60 exports"]
    L --> D["LingoFuse64.dll<br/>the same native library every language uses"]
```

## Requirements

| Item | Requirement |
| --- | --- |
| Elixir | 1.15+ (verified with 1.20.5 / OTP 29) |
| Erlang/OTP | 27+ (needs the `:json` module) and the `erl_nif.h` headers |
| C compiler | `clang`, `gcc` or MSVC `cl` (override with `LINGOFUSE_CC`) |
| Native library | `LingoFuse64.dll` (`liblingofuse.so` / `.dylib` elsewhere) |

The native library is searched in this order, first hit wins:

1. `LINGOFUSE_LIB` environment variable (full path)
2. `LINGOFUSE_LIB_DIR` environment variable (directory)
3. the directory that holds the NIF itself
4. the current working directory
5. the platform search path (PATH / loader path)

When nothing is found, `LingoFuse.Framework.info/0` reports `status: :error`
and `LingoFuse.Native.nif_last_error/0` explains why (including
`GetLastError` on Windows).

## Building

```bash
mix lingofuse.build_nif          # incremental build of nif/lingofuse_nif.dll
mix lingofuse.build_nif --force  # rebuild from scratch
```

```powershell
.\check_env.ps1             # doctor: Elixir / Erlang / compiler / runtime / artefact
.\build.ps1                 # preflight -> mix compile -> NIF -> verify artefact
.\build.ps1 -Clean -Force   # wipe artefacts first, then rebuild everything
.\build.ps1 -SkipNif        # Elixir only, for hosts without a C compiler
```

```bash
mix lingofuse.build_nif          # incremental build of nif/lingofuse_nif.dll
mix lingofuse.build_nif --force  # unconditional rebuild
```

The four scripts (`check_env.ps1`, `build.ps1`, `test.ps1`, `clean.ps1`) follow the same
conventions as the other LingoFuse bindings (erlang, go, rust, julia):
`build.ps1` builds and verifies, `test.ps1` runs and interprets the exit code,
`clean.ps1` offers default / `-Deep` / `-All` levels plus `-DryRun`, and `check_env.ps1`
is diagnosis only: it prints an environment snapshot, saves it to
`temp/check_env_report.txt` by default, and always exits 0. All four
resolve every path relative to themselves, so the directory can be copied
anywhere. `LINGOFUSE_CC` (compiler) and `LINGOFUSE_SKIP_NIF` mean the same
thing to the scripts and to the Mix task.

### Running a copy from somewhere else

No script assumes anything about the caller's working directory: relative
arguments (`-File`, `-ReportPath`) resolve against the script's own directory,
and reports and intermediate files stay inside that tree. All of these work,
whatever the cwd is:

```powershell
<system>\> <lingofuse-root>\Elixir\build.ps1          # absolute path
<lingofuse-root>\Elixir> .\test.ps1             # relative, from inside
<workspace>> ..\copy\Elixir\check_env.ps1 -NoSave
```

Two *runtime* dependencies live outside the scripts and travel with the copy:

1. **Native runtime**: when `nif/lingofuse_nif.dll` loads `LingoFuse64.dll`,
   the loader tries `LINGOFUSE_LIB`, then `LINGOFUSE_LIB_DIR`, then `nif/`,
   then the current working directory, then `PATH`. Ship `LingoFuse64.dll`
   (plus `z_ipc_64.dll`, `mimalloc64.dll`) inside `nif/`, or point
   `LINGOFUSE_LIB` at it, or put it on `PATH`. Section 5 of `check_env.ps1`
   prints that order and which step resolves.
2. **Python peer**: the Python leg of `test/interop_python_test.exs` and
   `service_interop_test.exs` looks three levels up for `py/lingofuse`. In a
   lone copy it is absent, so those 5 cases **skip with a reason** and the
   other 47 still run. To run them all, keep the original layout (a sibling
   `py/`) or set `LINGOFUSE_PY_ROOT` to the directory holding `lingofuse/`.
Building by hand is optional: `LingoFuse.Native` compiles the NIF on first load
when the sources are present and the artefact is stale. Intermediates go to
`temp/build/`, the result is `nif/lingofuse_nif.dll`.

> **Why `nif/` and not the conventional `priv/`?**
> Mix recursively copies `priv/` into `_build/lib/<app>/priv` on every compile.
> This repository lives on an SMB share (X:) that does not support symbolic
> links and does not delete directories reliably, so the second `mix compile`
> always aborted with a copy error. `nif/` is not managed by Mix, which keeps
> the build reproducible; the loader still probes `priv/lingofuse_nif`, so a
> Hex package or a release layout keeps working.

## Quick start

### Publish a service

```elixir
{:ok, _} = LingoFuse.start_link()

app = LingoFuse.new_app("Demo", "elixir demo")

:ok = LingoFuse.handle(app, "add", fn request ->
  <<a::little-signed-32, b::little-signed-32>> = request.payload
  <<a + b::little-signed-32>>
end)

LingoFuse.Framework.reset_prepare()
{:ok, _} = LingoFuse.Framework.prepare_service("ipc:demo", "ipc:demo")
{:ok, _} = LingoFuse.Framework.prepare_client("ipc:demo", app)
:ok = LingoFuse.Framework.prepare_done()
```

### Call a node written in another language

```elixir
# A Python node publishes application "py_peer" with an "add" API
{:ok, <<12::little-signed-32>>} =
  LingoFuse.call("py_peer", "add", <<5::little-signed-32, 7::little-signed-32>>)
```

## Modules

| Module | Responsibility |
| --- | --- |
| `LingoFuse` | facade + supervision tree (Task.Supervisor / Dispatcher / NetworkEvents) |
| `LingoFuse.Framework` | network preparation, remote invocation, queries, shutdown |
| `LingoFuse.AppHandle` | application handles and API registration |
| `LingoFuse.DataHandle` | payload buffer: fixed width values, strings, JSON, position/size |
| `LingoFuse.Dispatcher` | routes inbound traffic to Elixir handlers, one task per request (`ordered: true` serialises an API) |
| `LingoFuse.StatusLog` | serialised reader of the native status ring (the 64 KB buffer must not be read concurrently) |
| `LingoFuse.LogBridge` | explicit two way bridge between the Elixir logger and the LF status stream |
| `LingoFuse.Options` | typed access to the runtime options |
| `LingoFuse.NetworkEvents` | connect / disconnect subscription |
| `LingoFuse.LfIo` | wire framing (NUL) and the JSON policy (single source of truth) |
| `LingoFuse.Native` | raw NIF surface (escape hatch) |

## Wire format (identical in every binding)

| Type | Encoding |
| --- | --- |
| `int8..uint64` | little endian, fixed width |
| `single` / `double` | IEEE754 little endian |
| strings | UTF-8 plus a `\0` terminator |
| JSON | compact, literal UTF-8 (no `\uXXXX`), no HTML escaping, trailing `\0` |
| API name | carried by the method name given at `DataHandle` creation; it is the routing key inside an application |

## Semantics worth knowing

* `Framework.call/3` returns `{:error, :timeout}` when the peer did not answer:
  LingoFuse signals that with an **empty handle** (size 0), not NULL, so an
  intentionally empty response is indistinguishable from a timeout.
* `Framework.prepare_done/0` returns `:ok` only the first time in a process;
  later calls return `{:error, :already_started}` while the framework keeps
  running.
* Applications and APIs become visible in the mesh through a periodic
  announcement (typically 1-3 seconds). Calling immediately after registering
  may yield an empty answer - poll `Framework.api?/2` (that is what the tests
  do).
* `Framework.exit_main_thread/0` flushes every handle, **including permanent
  ones**. Do not touch a `DataHandle` afterwards.
* A timeout is not "this request failed", it is "this link is gone": the native
  transport allows one request in flight and does not clear that flag on a
  timeout, so later requests queue forever. Rebuild the link
  (`exit_main_thread` -> `shutdown` -> `reset_prepare` -> `prepare_*` ->
  `prepare_done`); `test/lifecycle_test.exs` does exactly that. Handles from the
  old generation are rejected (`ArgumentError`) and `DataHandle.close/1` turns
  into a safe no-op instead of a double free.
* Read the status ring serially: `LF_GetStatus` hands out one shared 64 KB
  buffer. Use `Framework.status/0` (one entry) or `Framework.drain_status/1`
  (a batch); both go through `LingoFuse.StatusLog`.
* Option and status writes apply asynchronously once the runtime runs:
  `LF_SetOption` / `LF_PostStatus` post to the simulated main thread, so the
  read on the next line still sees the old value. Set options before
  `prepare_done/0`, or poll.
* Inbound handlers run concurrently, so `sequenced_notify` only guarantees
  delivery order. Register an API with `ordered: true` when execution order
  matters.
* Call `Framework.shutdown/0` before halting. The native library owns OS
  threads; `System.halt/1` runs neither `at_exit` nor the NIF unload, so halting
  with a live mesh faults during teardown (exit code `0xC0000005`, no
  `erl_crash.dump`). `Application.stop/1` covers the orderly stop path only.
* Troubleshooting switch: set `LINGOFUSE_NIF_DEBUG=1` and the NIF prints `[lf_nif] ...`
  lines to stderr (why a registration or a dispatch failed). It is off by default;
  unset the variable once the problem is located - no normal path is affected.
* The mechanism-by-mechanism mapping to the native documentation is in
  [SEMANTICS.md](SEMANTICS.md) (Chinese).
* One client per address is the default; enable
  `LingoFuse.Options.put_overlap_connection(true)` to allow more.

## Cross-language examples

```
mix run examples/cross_service.exs      # registry (ipc:cross)
mix run examples/cross_node.exs         # Elixir worker node (app "demo")
mix run examples/cross_call.exs 5       # Elixir client calling any language
```

They mirror `py/cross/cross_service.py`, `cross_node.py` and `cross_call.py`,
so the pieces can be mixed freely: a Python client can call the Elixir node and
an Elixir client can call a Python or Pascal node.

## Tests

```bash
mix test                    # everything: unit + cross-language
mix test test/interop_python_test.exs
mix test test/interop_pascal_test.exs
```

```powershell
.\test.ps1                                  # build if needed, then all 52 cases
.\test.ps1 -File test/interop_python_test.exs -Trace
.\test.ps1 -RequireNative                   # CI: never build, fail if absent
.\test.ps1 -Log                             # keep the output in temp/logs/
```

`test.ps1` does three things plain `mix test` does not: it clears the Mix lock
directory left behind by a crashed run (otherwise the compile fails with
"permission denied"), builds the NIF once when the artefact is missing, and
reports exit code `0xC0000005` as "the mesh was still alive when the VM halted"
instead of an opaque failure code.
The interop tests start real peer processes:

| Test file | Peer | Direction |
| --- | --- | --- |
| `test/interop_elixir_test.exs` | another BEAM process | Elixir → Elixir (uid routing, 64 sequenced notifications) |
| `test/interop_python_test.exs` | `test/support/py_peer.py` (official Python binding) | Elixir → Python |
| `test/interop_pascal_test.exs` | `test/support/pascal/lf_peer.pas` (built with lazbuild) | Elixir → Pascal |
| `test/service_interop_test.exs` | the two client programs above | Python / Pascal → Elixir |
| `test/diagnostics_test.exs` | none (minimal runtime) | status stream, log bridge, options |
| `test/lifecycle_test.exs` | none | prepare -> teardown -> rebuild |

52 cases in total (37 in process, 15 cross-language), about 70 seconds.

The Pascal peers are built from `.lpi` projects with `lazbuild`; executables and
staged DLLs stay under `temp/pascal/`, never in the source tree. The full run is
documented in [TEST_REPORT.md](TEST_REPORT.md).

## Layout

```
check_env.ps1      doctor   (environment snapshot, always exit 0)
build.ps1          build    (preflight -> compile -> NIF -> verify)
test.ps1           test     (clear stale locks, build on demand, decode exit code)
clean.ps1          clean    (default / -Deep / -All, -DryRun)
c_src/             NIF and the dynamic loader (C, no third party code)
lib/               the Elixir binding
nif/               build output (lingofuse_nif.dll)
examples/          cross-language demo scripts
test/              ExUnit suites and the interop peers
temp/              build intermediates and test exchange files (disposable)
```

## License

Same as the LingoFuse repository.
