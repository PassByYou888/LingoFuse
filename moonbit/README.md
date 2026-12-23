# LingoFuse — MoonBit binding

MoonBit native binding for the LingoFuse runtime (`LingoFuse64.dll`, Windows x64).

## Architecture

```
MoonBit code (src/lingofuse/lingofuse.mbt, FFI in ffi.mbt)
        │  extern "C" (scalars, String, Bytes, Int64 handles)
        ▼
lf_mbt_stub.c   — MoonBit-friendly adapter (UTF-8/UTF-16 conversion, Bytes/UID
        │         bridging, heap snapshots of events, last-read flag)
        ▼
lf_bridge.c/h   — flat C ABI bridge shared by the new bindings (loads the DLL
        │         at runtime, wraps all 59 exports, polling event queue)
        ▼
LingoFuse64.dll (+ z_ipc_64.dll, mimalloc64.dll, mimalloc-redirect.dll)
```

MoonBit's C FFI passes only scalars and MoonBit objects (`String`, `Bytes`)
reliably, while LingoFuse uses opaque handles, C strings, 32-byte UIDs and
callbacks. `lf_mbt_stub.c` hides those differences; no LingoFuse logic lives in
the stub. All `native-stub` C files are compiled into the package static
library by `moon build --target native` (MSVC toolchain auto-detected by moon).

## Layout

```
moon.mod                      module "lf/lingofuse"
src/lingofuse/moon.pkg        library package + native-stub list
src/lingofuse/lingofuse.mbt   public binding API (DataHandle, AppHandle, Event, Framework)
src/lingofuse/ffi.mbt         extern "C" declarations (#borrow annotated)
src/lingofuse/lf_mbt_stub.c   MoonBit <-> bridge adapter
src/lingofuse/lf_bridge.c/h   flat C ABI bridge
src/test_unit/                in-process unit tests (60 checks)
src/cross_service/            coordinator process
src/cross_node/               worker node (add, inv_seri)
src/cross_call/               client/verifier (17 checks)
_lf_env.ps1                   shared PowerShell helpers
check_env.ps1                 toolchain/runtime verification
build.ps1                     copies source to <temp>\lf\moonbit\proj and runs moon build
clean.ps1                     removes <temp>\lf\moonbit
test.ps1                      7-group test driver
```

## Design notes

- **Event model**: LingoFuse callbacks arrive on C4 worker threads. `lf_bridge.c`
  converts them into a thread-safe queue; the MoonBit main thread drains it via
  `poll_event()` or `Framework::pump_once()`. CALL events are answered with
  `event_reply()`, NOTIFY/ASYNC/CONNECT/DISCONNECT with `event_release()`.
- **Handles**: `DataHandle` / `AppHandle` wrap 64-bit raw pointers. `DataHandle`
  also remembers its API name for case-insensitive `Framework::local_call`.
- **Event snapshots**: `lf_mbt_poll` copies an `lfx_event` into heap memory and
  returns its address as `Int64`; `poll_event()` reads the fields and frees the
  snapshot, so MoonBit never mirrors the C struct layout.
- **Strings**: MoonBit `String` is UTF-16; the stub converts to/from UTF-8 with
  Win32 `WideCharToMultiByte` / `MultiByteToWideChar`. Strings on the wire are
  UTF-8 + one NUL byte.
- **UIDs**: passed as `Bytes`; the stub rejects lengths other than 32.
- **Read failure flag**: pointer out-parameters are replaced by a global
  `last_read_ok()` flag checked after typed reads; `read_uid()` returns an empty
  `Bytes` on failure.
- **Local dispatch**: `Framework::local_call` / `local_notify` invoke the
  registered MoonBit handlers synchronously without touching the network (same
  approach as the R / Julia / V / Odin bindings).
- **Network events**: `set_network_event(true)` enables queueing; CONNECT and
  DISCONNECT events arrive through `poll_event()` with `kind` 4 / 5 and the
  endpoint in `addr`. (No separate callback fields in `Framework`.)
- **Warnings**: two harmless compiler warnings remain for intentionally unused
  parameters (`alloc_handler_id`'s method name and `new_app`'s self).

## API summary

- **Lifecycle**：`load_runtime`, `is_loaded`, `unload_runtime`, `last_error`, `runtime_version`, `bridge_version`, `now_ms`, `sleep_ms`
- **Options**：`set_option`, `get_option`, `set_bool_option`, `get_bool_option`, `set_password`, `set_quiet`, `set_overlap_connection`, `set_wait_connection_ready_ok`, `set_wait_connection_timeout`, `set_p2p_name`, `apply_standard_client_profile`
- **Data**：`new_data_handle`, `new_data_handle_permanent`, `wrap_borrowed`; `write_/read_` for i8,u8,i16,u16,i32,u32,i64,u64,f32,f64,string,bytes_z,uid; `size`, `pos`, `set_pos`, `set_size`, `rewind`, `buffer`, `close`, `write_bytes`, `read_bytes`, `p2p_uid`, `p2p_name`, `last_read_ok`
- **App**：`new_app_handle`, `generate_app_name`, `AppHandle::{name_from_lib, bind_to_clients, close}`
- **Registration**：`Framework::register_call/notify/p2p_call/p2p_notify`, `unregister`, `unregister_p2p`
- **Events**：`poll_event`, `Event::{input_data, output_data}`, `event_reply`, `event_release`, `events_clear`
- **Dispatch**：`Framework::{new_app, local_call, local_notify, pump_once, pump_for, pump_until, send_async, send_async_sequenced}`
- **Prepare**：`reset_prepare`, `prepare_service`, `prepare_client`, `prepare_client_no_app`, `prepare_done`, `main_thread_active`, `exit_main_thread`, `shutdown`
- **Remote**：`call`, `notify`, `sequenced_notify`, `async_call`, `async_sequenced_call`, and `uid_*` / `p2pname_*` variants
- **Queries**：`check_app`, `check_api`, `check_uid`, `check_uid_api`, `check_p2pname`, `check_p2pname_api`, `wait_for_api`
- **Status**：`status_count`, `get_status`, `post_status`, `set_network_event`

## CLI of the demo binaries

All demo executables take positional arguments (no flag parser is needed):

```
test_unit.exe     <runtime_dir>
cross_service.exe <endpoint> <runtime_dir>
cross_node.exe    <endpoint> <app_name> <verbose 1|0> <runtime_dir>
cross_call.exe    <endpoint> <app_name> <runtime_dir>
```

Empty `<runtime_dir>` falls back to the `LF_RUNTIME` environment variable.

## Test results (measured on this machine)

- **Unit tests (in-process)**：60 / 60
- **MoonBit client ↔ MoonBit node**：17 / 17
- **MoonBit client ↔ C++ node**：17 / 17
- **MoonBit client ↔ Pascal node**：17 / 17
- **MoonBit client ↔ Python node**：17 / 17
- **Pascal caller ↔ MoonBit node (10 s)**：21 valid `add` sums + `inv_seri` UTF-8 string OK
- **C++ `CrossCall` ↔ MoonBit node (10 s)**：1490 / 1581 = 94.2% success (native baseline ~94%)

## Usage

```powershell
cd <repo>\moonbit
powershell -NoProfile -ExecutionPolicy Bypass -File .\check_env.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\clean.ps1
```

Toolchain discovery order: `-MoonPath` / `$env:LF_MOON` / `moon.exe` on PATH /
`$env:LF_MOON` / `$env:MOON_HOME\bin` /
`%USERPROFILE%\.moon\bin`. Set `MOON_HOME` to the install root containing
`bin`, `lib\core`, `include`. No absolute path is hard-coded in project files.