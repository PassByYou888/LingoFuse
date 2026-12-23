# LingoFuse — Gleam binding

Gleam binding for LingoFuse on the **Erlang target**.  Gleam has no C FFI of
its own, so the binding is a thin Gleam API module on top of an Erlang NIF:

```
lingofuse.gleam (pure Gleam API)
      |  @external(erlang, "lf_nif", "lfx_*")
      v
lf_nif.erl   (on_load loader, NIF stubs, small helpers: argv/println/cells/...)
      |  erlang:load_nif("lf_nif")
      v
lf_nif.dll   (lf_nif.c + lf_bridge.c, compiled with clang against erl_nif.h)
      |  LoadLibrary
      v
LingoFuse64.dll  (<repo>\Binary)
```

## Layout

```
gleam/
  gleam.toml               package metadata (no external dependencies)
  src/
    lingofuse.gleam        public Gleam API + private NIF externals
    lf_nif.erl             NIF loader and Erlang-side helpers
    lf_nif.c               Erlang NIF wrappers over the flat bridge
    lf_bridge.c / .h       flat C bridge (same source as the V / Odin / Lean bindings)
  examples/
    cross_service.gleam    IPC coordinator (beacon)
    cross_node.gleam       worker node exposing `add` and `inv_seri`
    cross_call.gleam       client / verifier
  tests/
    test_unit.gleam        in-process unit tests (59 assertions)
  _lf_env.ps1 / check_env.ps1 / build.ps1 / clean.ps1 / test.ps1
```

All build artefacts live under `<temp>\lf\gleam`:

- `build\` — `lf_nif.dll` plus copies of the runtime DLLs (also the working
  directory for spawned peers)
- `tmp\proj\` — staged copy of the Gleam project (`gleam build` never writes
  into the repository)
- `logs\` — compiler output, peer stdout/stderr, test logs

## Requirements

- Gleam 1.19.2 (tested; `gleam.exe`)
- Erlang/OTP 29 / erts 17.1 with `erl_nif.h`
- LLVM `clang.exe` (builds `lf_nif.dll` in the MSVC target)
- `LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll` from `../Binary`

Tool lookup: `-GleamPath` / `-ErlPath` / `-ClangPath`, or `$env:LF_GLEAM` /
`$env:LF_ERL` / `$env:LF_CLANG`, then `PATH`, then common install locations.
Runtime lookup: `-BinaryDir` / `$env:LF_RUNTIME` / `..\Binary`.

## Quick start

```powershell
.\check_env.ps1
.\build.ps1
.\test.ps1            # full suite including C++ / Pascal / Python peers
.\test.ps1 -Quick     # unit + Gleam-to-Gleam only
.\clean.ps1
```

Programs are plain Erlang modules and can also be started by hand:

```powershell
$env:LF_NIF_DIR = '<temp>\lf\gleam\build'
$env:LF_RUNTIME = '<repo>\Binary'
erl -noshell -pa <temp>\lf\gleam\tmp\proj\build\dev\erlang\lingofuse\ebin `
    -s cross_node main -s init stop -extra --endpoint:ipc:cross --app:demo --seconds:20
```

## Design notes

- **NIF boundary.** Every NIF takes/returns plain Erlang terms: strings are
  UTF-8 binaries, UIDs are 32-byte binaries, handles are unsigned integers
  holding the bridge pointer, booleans are `true`/`false`, fallible calls
  return `{ok, Value}` / `{error, nil}` (Gleam `Result`).  `lf_nif.c` uses
  `enif_make_new_binary`, `enif_alloc`/`enif_free`, and never keeps pointers
  into transient binaries.
- **Dirty schedulers.** Blocking bridge calls (`lfx_load`, `lfx_poll`,
  `lfx_call`, `lfx_*_call`, `lfx_prepare_*`, `lfx_prepare_done`,
  `lfx_shutdown`, `lfx_sleep_ms`, `lfx_unload`) are registered with
  `ERL_NIF_DIRTY_JOB_IO_BOUND`, so waiting on IPC never blocks a normal
  scheduler.
- **Polling event model.** `lingofuse.pump_once(fw, timeout_ms)` calls
  `lfx_poll`, which blocks on a dirty IO scheduler until an event arrives or
  the timeout expires.  CALL events run the registered handler on the calling
  Erlang process and are completed with `lfx_event_reply`; NOTIFY / ASYNC /
  CONNECT / DISCONNECT events are released with `lfx_event_release`.
- **Immutable framework.** `Framework` carries the handler tables.  Register
  functions return `#(Bool, Framework)` and `send_async*` returns
  `#(Bool, Framework)` after adding the async handler, so no mutable state is
  needed.  Lookup is by lowercase API name (`local_call` / `local_notify`) or
  by handler id / tag (pump).
- **Borrowed vs owned handles.** `Data` records `owned`.  Callback inputs and
  output buffers are borrowed; `close_data` is a no-op for them.  Handles
  returned by `new_data*` and `call` are owned and should be closed.
- **Mutable test cells.** Gleam is immutable; handlers in tests record values
  through `lingofuse.cell_new / cell_get / cell_set`, which are tiny helpers in
  `lf_nif.erl` backed by the process dictionary (single-process use only).
- **NIF location.** `gleam build` replaces the package output directory, so
  `lf_nif.dll` lives in `<temp>\lf\gleam\build` and is found through the
  `LF_NIF_DIR` environment variable (with a `../priv` fallback in
  `lf_nif:guess_dir/0`).
- **Exit codes.** `lingofuse.halt(code)` calls `erlang:halt/1`.  Normal
  completion returns from `main/0`; `-s init stop` then stops the VM with 0.

## API surface (`lingofuse.gleam`)

- **Runtime**：`load_runtime`, `is_loaded`, `last_error`, `bridge_version`, `unload_runtime`, `now_ms`, `sleep_ms`
- **Data**：`new_data`, `new_data_permanent`, `close_data`, `is_nil`, `data_size`, `data_pos`, `set_pos`, `set_size`, `rewind`, `data_write`, `data_read`, `read_bytes_z`
- **Typed I/O**：`write_i8/u8/i16/u16/i32/u32/i64/u64/f32/f64/string/bytes_z/uid`, `read_i8/.../read_string/read_uid` (readers return `Result`)
- **Side data**：`p2p_uid`, `p2p_name`
- **App**：`new_app`, `close_app`, `app_is_nil`, `app_name`, `app_bind`, `generate_app_name`
- **Framework**：`new_framework`, `register_call`, `register_notify`, `register_p2p_call`, `register_p2p_notify`, `unregister`, `unregister_p2p`, `set_connect_handler`, `set_disconnect_handler`
- **Dispatch**：`local_call`, `local_notify`, `pump_once`, `pump_for`, `pump_until`, `send_async`, `send_async_sequenced`, `send_uid_async*`, `send_p2pname_async*`
- **Prepare**：`reset_prepare`, `prepare_service`, `prepare_client`, `prepare_client_no_app`, `prepare_done`, `main_thread_active`, `exit_main_thread`, `shutdown`
- **Remote calls**：`call`, `notify`, `sequenced_notify`, `uid_call`, `uid_notify`, `uid_sequenced_notify`, `p2pname_call`, `p2pname_notify`, `p2pname_sequenced_notify`
- **Queries**：`check_app`, `check_api`, `check_uid`, `check_uid_api`, `check_p2pname`, `check_p2pname_api`, `wait_for_api`
- **Options**：`set_option`, `get_option`, `set_bool_option`, `get_bool_option`, `set_password`, `set_quiet`, `set_overlap_connection`, `set_wait_connection_ready_ok`, `set_wait_connection_timeout`, `set_p2p_name`, `apply_standard_client_profile`
- **Status**：`status_count`, `post_status`, `get_status`
- **Helpers**：`println`, `halt`, `int_to_str`, `parse_int`, `parse_float`, `fmt_float`, `str_len`, `arg_value`, `env`, `seq_bytes`, `zero_bytes`, `cell_new/get/set`, `trunc`

## Verified

`test.ps1` on Windows x64 (Gleam 1.19.2, Erlang/OTP 29, LingoFuse v5.05):

- **Unit tests**：59/59
- **Gleam client ↔ Gleam node**：17/17
- **Gleam client ↔ C++ node**：17/17
- **Gleam client ↔ Pascal node**：17/17
- **Gleam client ↔ Python node**：17/17
- **Pascal caller (`cross_call.exe`) → Gleam node**：22 valid `add` sums + `inv_seri` round trip
- **C++ caller (`CrossCall.exe`, 32 threads, 10 s) → Gleam node**：1408 / 1597 calls succeeded (88.2 %; stock C++ node baseline ~94 %)

## Known notes

- The C++ 32-thread load test loses some calls during startup bursts with
  every binding on this machine (stock C++ node included); the test asserts a
  success rate >= 85 %.
- Gleam's `Float` comparisons use the dotted operators (`>.`, `<.`, etc.) and
  `Float` arithmetic uses `+.`, `*.`; the library returns floats for the f32 /
  f64 readers and accepts floats for the writers.
- All code and status output are English; comments are in English.  Files use
  CRLF line endings.