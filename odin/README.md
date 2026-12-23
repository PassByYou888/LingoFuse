# LingoFuse — Odin binding

Odin binding for LingoFuse, built on the shared flat C bridge
(`lingofuse/lf_bridge.c` → `lf_bridge.lib`) and the same 59-export C ABI as
every other first-party binding (`../zig/c/LingoFuse.h`).

## Layout

```
odin/
  lingofuse/lingofuse.odin    the binding package (foreign import "lf_bridge.lib")
  lingofuse/lf_bridge.c|h     flat C bridge sources (compiled by build.ps1)
  examples/cross_service.odin coordinator process of the cross demo
  examples/cross_node.odin    worker node: add + inv_seri
  examples/cross_call.odin    client/verifier (sync, async, unknown app)
  tests/test_unit.odin        in-process unit tests (no network)
  check_env.ps1               diagnose Odin / LLVM / runtime / peers
  build.ps1                   compile the bridge lib + examples + tests
  clean.ps1                   remove all build artefacts
  test.ps1                    unit + end-to-end + multi-language interop matrix
```

Every build artefact lives under `<temp>\lf\odin`:
`bridge\` (lf_bridge.lib), `build\` (exes + runtime DLL copies), `tmp\`, `logs\`.
The repository is never written to by the scripts.

## Requirements

- Odin dev-2026-12 (or compatible) with the default MSVC linker
- LLVM `clang.exe` + `llvm-lib.exe` (to compile `lf_bridge.c` into an
  MSVC-ABI static library)
- `LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll` from `../Binary`

## Quick start

```powershell
.\check_env.ps1
.\build.ps1
.\test.ps1            # full suite including C++ / Pascal / Python peers
.\test.ps1 -Quick     # unit + Odin-to-Odin only
```

Tool lookup: `-OdinPath` / `$env:LF_ODIN` / `PATH` / common install roots.
Runtime lookup: `-BinaryDir` / `$env:LF_RUNTIME` / `..\Binary`.
All scripts print diagnostics in English; nothing depends on absolute paths
except the project-mandated scratch root `<temp>\lf\odin`.

## Using the binding

```odin
package main

import lf "../lingofuse"
import "core:fmt"

on_add :: proc(inp: lf.DataHandle, out: lf.DataHandle, user: rawptr) {
	a, _ := lf.read_i32(inp)
	b, _ := lf.read_i32(inp)
	lf.write_i32(out, a + b)
}

main :: proc() {
	if !lf.load_runtime("") { return }

	fw := lf.new_framework()
	app := lf.new_app(&fw, "Calculator", "adds integers")
	lf.register_call(&fw, app, "add", "int32 + int32", on_add)

	lf.set_quiet(true)
	lf.set_overlap_connection(true)
	lf.set_wait_connection_ready_ok(false)
	lf.reset_prepare()
	lf.prepare_client("ipc:calc", app)
	lf.prepare_done()
	lf.pump_for(&fw, 30.0)

	// client side
	p := lf.new_data("add")
	lf.write_i32(p, 1)
	lf.write_i32(p, 2)
	r := lf.call("Calculator", p, 5000)
	v, _ := lf.read_i32(r)
	fmt.println(v) // 3
	lf.destroy(r); lf.destroy(p); lf.close_app(app)
	lf.exit_main_thread()
	lf.shutdown()
}
```

## API surface

- **Runtime**：`load_runtime`, `is_loaded`, `unload_runtime`, `bridge_version`, `last_error`, `now_ms`, `sleep_ms`
- **Data handle**：`new_data`, `new_data_permanent`, `destroy`, `size`, `pos`, `set_pos`, `set_size`, `p2p_uid`, `p2p_name`
- **Typed I/O**：`write_i8/u8/i16/u16/i32/u32/i64/u64/f32/f64/string/bytes_z/uid`, `read_i8/.../read_string/read_uid` (all readers return `(value, ok)`)
- **App handle**：`new_app`, `close_app`, `app_name`, `unregister`, `unregister_p2p`
- **Registration**：`register_call`, `register_notify`, `register_p2p_call`, `register_p2p_notify`
- **Event pump**：`pump_once`, `pump_for`, `set_network_handlers`, `async_call`, `async_sequenced_call`
- **Local dispatch**：`local_call`, `local_notify`
- **Framework**：`reset_prepare`, `prepare_service`, `prepare_client`, `prepare_client_no_app`, `prepare_done`, `main_thread_active`, `exit_main_thread`, `shutdown`
- **Remote calls**：`call`, `notify`, `sequenced_notify`, `uid_call`, `p2pname_call`
- **Queries**：`check_app`, `check_api`, `check_uid`, `check_uid_api`, `check_p2pname`, `wait_for_api`
- **Options/status**：`set_option`, `get_option`, `set_bool_option`, `get_bool_option`, `set_quiet`, `set_overlap_connection`, `set_wait_connection_ready_ok`, `set_wait_connection_timeout`, `set_p2p_name`, `post_status`

## Design notes

- **Polling event model.** C4 worker threads enqueue callback events through
  the bridge; `pump_once(fw, timeout_ms)` pops one event and calls the
  registered Odin proc on the main thread. Call handlers block the worker in
  the native trampoline until `pump_once` replies.
- **Context pointers instead of closures.** Odin procs are not closures; every
  registration accepts `user: rawptr`, passed back on each invocation (the
  examples pass a pointer to a `Node_State` struct).
- **Wire format.** Typed helpers are byte-identical with C++ / Pascal / Python:
  little-endian scalars, UTF-8 + one NUL for strings, 32-byte UID.
- **Handlers must not call blocking LF functions** inside `pump_once`.
- **Memory ownership.** `read_string` returns an Odin-owned `string` (caller
  `delete`s it). `arg_value` in the examples returns a slice borrowed from
  `os.args`; never `delete` it.

## Verified

`test.ps1` on Windows x64 (Odin dev-2026-12-nightly:709b1cf, LingoFuse v5.05):

- 59/59 unit assertions
- 17/17 end-to-end assertions (Odin client ↔ Odin node over `ipc:cross`)
- Odin client ↔ C++ node, Pascal node and Python node: 17/17 each
- Pascal caller (`cross_call.exe`) served by an Odin node: 21 valid `add` sums
- C++ caller (`CrossCall.exe`, 32 threads, 10 s): 1440 / 1575 calls succeeded
  (91.4 %), comparable to the stock C++ node baseline of ~94 % measured on the
  same machine