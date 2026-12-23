# LingoFuse — V binding

V (vlang) binding for LingoFuse, built on the same C ABI as every other
first-party binding (see `../zig/c/LingoFuse.h`). It wraps the runtime with the
bundled flat bridge `lingofuse/lf_bridge.c` and exposes an idiomatic V module.

## Layout

```
v/
  v.mod                       V project file (module `lingofuse_v`)
  lingofuse/lingofuse.v       the binding module
  lingofuse/lf_bridge.c|h     flat C bridge (compiled inline through #include)
  examples/cross_service.v    coordinator process of the cross demo
  examples/cross_node.v       worker node: add + inv_seri
  examples/cross_call.v       client/verifier (sync, async, unknown app)
  tests/test_unit.v           in-process unit tests (no network)
  check_env.ps1               diagnose toolchain / runtime / peers
  build.ps1                   compile examples and tests
  clean.ps1                   remove all build artefacts
  test.ps1                    unit + end-to-end + multi-language interop matrix
```

All build output, compiler scratch and logs are written to `<temp>\lf\v`
(`build/`, `tmp/`, `logs/`). Nothing is written into the repository.

## Requirements

- V 0.5.x (`v.exe`), MSVC backend (`-cc msvc`; Visual Studio Build Tools)
- `LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll` from `../Binary`

## Quick start

```powershell
.\check_env.ps1
.\build.ps1
.\test.ps1            # full suite including C++ / Pascal / Python peers
.\test.ps1 -Quick     # unit + V-to-V only
```

The scripts locate `v.exe` through `-VPath`, `$env:LF_V`, `PATH` or a few
common install roots, and the runtime through `-BinaryDir`, `$env:LF_RUNTIME`
or `..\Binary`.

## Using the binding

```v
import lingofuse

fn main() {
    // 1. load the runtime (pass a directory, a DLL path, or '' to use PATH)
    lingofuse.load_runtime('')

    // 2. server side: register handlers, then pump events in your main loop
    mut fw := lingofuse.new_framework()
    app := fw.new_app('Calculator', 'adds integers')
    fw.register_call(app, 'add', 'int32 + int32', fn (inp lingofuse.DataHandle, out lingofuse.DataHandle) {
        out.write_i32(inp.read_i32() + inp.read_i32())
    })
    lingofuse.set_quiet(true)
    lingofuse.set_overlap_connection(true)
    lingofuse.set_wait_connection_ready_ok(false)
    lingofuse.reset_prepare()
    lingofuse.prepare_client('ipc:calc', app)
    lingofuse.prepare_done()
    fw.pump_for(30.0)              // or: for lingofuse.main_thread_active() { fw.pump_once(100) }

    // 3. client side
    p := lingofuse.new_data_handle('add')
    p.write_i32(1)
    p.write_i32(2)
    r := lingofuse.call('Calculator', p, 5000)
    println(r.read_i32())          // 3
    r.close(); p.close()
    app.close()
    lingofuse.exit_main_thread()
    lingofuse.shutdown()
}
```

## API surface

- **Runtime**：`load_runtime`, `is_loaded`, `unload_runtime`, `bridge_version`, `last_error`
- **Data handle**：`new_data_handle`, `new_data_handle_permanent`, `size`, `pos`, `set_pos`, `set_size`, `rewind`, `buffer`, `close`, `p2p_uid`, `p2p_name`
- **Typed I/O**：`write_i8/u8/i16/u16/i32/u32/i64/u64/f32/f64/string/bytes_z/uid`, `read_i8/.../read_string/read_bytes_z/read_uid`
- **App handle**：`fw.new_app`, `close`, `name_from_lib`, `bind_to_clients`
- **Registration**：`fw.register_call`, `fw.register_notify`, `fw.register_p2p_call`, `fw.register_p2p_notify`, `unregister`, `unregister_p2p`
- **Event pump**：`fw.pump_once`, `fw.pump_for`, `fw.pump_until`, `fw.send_async`, `fw.send_async_sequenced`, `fw.set_network_handlers`
- **Local dispatch**：`fw.local_call`, `fw.local_notify`
- **Framework**：`reset_prepare`, `prepare_service`, `prepare_client`, `prepare_client_no_app`, `prepare_done`, `main_thread_active`, `exit_main_thread`, `shutdown`, `generate_app_name`
- **Remote calls**：`call`, `notify`, `sequenced_notify`, `uid_call`, `uid_notify`, `p2pname_call`, `p2pname_notify`
- **Queries**：`check_app`, `check_api`, `check_uid`, `check_uid_api`, `check_p2pname`, `check_p2pname_api`, `wait_for_api`
- **Options/status**：`set_option`, `get_option`, `set_quiet`, `set_overlap_connection`, `set_wait_connection_ready_ok`, `set_wait_connection_timeout`, `set_p2p_name`, `set_password`, `status_count`, `post_status`, `get_status`

## Design notes

- **Polling event model.** The C bridge converts LingoFuse callbacks (which
  arrive on C4 worker threads) into a thread-safe event queue. `pump_once`
  pops one event and invokes the registered V function on the main thread. A
  Call handler blocks the C4 worker only while it waits for `lfx_event_reply`.
- **No absolute paths.** `#flag -I @VMODROOT` and `#include "lf_bridge.c"` let V
  compile the bridge inline; the runtime DLL directory is a runtime argument
  (`--runtime:` or `$env:LF_RUNTIME`).
- **Local calls.** `local_call` / `local_notify` dispatch straight to the V
  handler table (same approach as the R and Julia bindings), so self tests need
  no network. `local_call` rewinds the output handle to position 0.
- **Wire format.** Typed helpers are byte-identical with C++ / Pascal / Python:
  little-endian scalars, UTF-8 + single NUL for strings, 32-byte UID.
- **Handlers must not call blocking LF functions** (call/notify/prepare_done/
  shutdown) because they run inside `pump_once`.

## Verified

`test.ps1` on Windows x64 (V 0.5.3, MSVC backend, LingoFuse v5.05):

- 58/58 unit assertions
- 17/17 end-to-end assertions (V client ↔ V node over `ipc:cross`)
- V client ↔ C++ node, Pascal node and Python node: 17/17 each
- Pascal caller (`cross_call.exe`) served by a V node: 21 valid `add` sums
  and `inv_seri` round-trips observed
- C++ caller (`CrossCall.exe`, 32 threads, 10 s): 1497 / 1593 calls succeeded
  (94.0 %). This matches the stock C++ node baseline measured on the same
  machine (1497 / 1593, 94.0 %); the remaining timeouts occur in the caller's
  1 s budget during startup bursts and are not specific to this binding.