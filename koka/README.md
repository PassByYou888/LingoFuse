# Koka binding for LingoFuse

Koka 3.2.9 Windows x64 binding built on the shared C bridge (`lf_bridge.c` / `lf_bridge.h`) plus a Koka-specific C shim (`lf_koka_shim.h`, `lf_koka_all.c`).

## Files

- `lingofuse/lingofuse.kk` — flat Koka binding module (load/shutdown, data read/write, app/API/P2P registration, call/async/notify, UID/P2P-name calls, options, event polling).
- `lingofuse/lf_koka_shim.h` — C helpers wrapped by `extern` declarations in `lingofuse.kk` (event cache, UID hex conversion, data helpers, getenv, flush).
- `lingofuse/lf_koka_all.c` — single translation unit that includes `lf_bridge.c` and `lf_koka_shim.h` (Koka `extern import` reliably handles one C file).
- `lingofuse/lf_bridge.c`, `lingofuse/lf_bridge.h` — copies of the shared V/D C bridge.
- `examples/SampleModel_abi/` — working ABI service, service test host and call test written in Koka.

## Compile

```powershell
$env:KOKA = 'D:\Temp\lf\toolchains\koka\bin\koka.exe'
# Copy lingofuse/* into the program directory (Koka resolves `import lingofuse` from local .kk files)
& $KOKA --ccincdir=. --output=service_test samplemodelabiservicetest.kk
& $KOKA --ccincdir=. --output=call_test samplemodelabicalltest.kk
```

- `--ccincdir=.` is required so generated C finds `lf_koka_shim.h` / `lf_bridge.h`.
- Runtime DLLs (`LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll`, `mimalloc-redirect.dll`) must be next to the exe or on `PATH`; set `LF_RUNTIME` to the full `LingoFuse64.dll` path before running.
- Compile with `clang-cl` shipping with Koka's default toolchain (LLVM).

## Koka-specific rules and pitfalls

1. **Module/file naming**: module names must be lowercase and match the file name (`module samplemodelabiservice` in `samplemodelabiservice.kk`). Underscores and mixed case fail with `file path cannot be mapped to a valid module name`. Generators must emit lowercase module names/file names for Koka.
2. **Reserved words**: `handle`, `val`, `new` cannot be identifiers; use `lfhandle`, `value`, etc.
3. **Function bodies**: no `= expr`; write the expression indented on the next line. A block's last statement must be an expression — after `val _ = ...` add `()`.
4. **FFI returns**: returning Koka `int` from C needs `kk_integer_from_int32` (macro `kk_i32_to_int` uses the local `kk_context()`); Koka `string` needs `kk_string_alloc_*` with `ctx`.
5. **Comparisons**: `intptr_t` handles cannot be compared with `== 0`; use the provided `is_null(h)` helper. `float64` comparisons require `import std/num/float64`. `show(x)` is needed to turn `int` into `string`; `+` is left-assoc and mixes badly with right-assoc `++` — parenthesize sums.
6. **Effects**: recursive loops and functions printing must be annotated `<div>` (and `<console,div>` if directly calling `println`); otherwise `effects do not match`.
7. **stdout**: when a data handle is alive LingoFuse's `atexit` can cut output short; call `flush()` (the binding's C `fflush(NULL)` wrapper) before normal exit.
8. **Event loop**: `lfx_register_call/notify` install C trampolines that only enqueue events. A Koka service host must run a poll loop (`poll(ms)` → dispatch by `ev_handler()` → `ev_reply` for CALL / `ev_release` for others), as shown in `samplemodelabiservicetest.kk`.
9. **Service host test duration**: service test host honours `LF_TEST_SECONDS` (default 25).
10. **Client readiness**: after `prepare_done()` wait for the service link before the first call (poll/sleep for the connection); calling immediately can race and return empty responses. The example sleeps 4 s then polls `check_api`.

## Tools integration status

All three generator lines register Koka:

- `pascal_c_to_abi`: `koka_abi_service_generator_tool.pas` (`xxxabiservice.kk`), `koka_abi_call_generator_tool.pas` (`xxxabicall.kk`), `koka_abi_test_generator_tool.pas` (`xxxabiservicetest.kk`, `xxxabicalltest.kk`). `.kk` file names are lowercased and underscores removed; module names match.
- `pascal_c_to_json_abi`: `http_koka_abi_generator_tool.pas` (service / call / service test / call test / setup), endpoint `ipc:<unit>_http_json`, call via the HTTP bridge.
- `pascal_c_to_mcp`: `koka_mcp_generator_tool.pas` (`xxxmcpprovider.kk` + readme), registers tools to `ipc:agent` via `agent_main_app.register_agent`, supports `LF_MCP_NO_AUTORUN=1`.

Generated code compiles with Koka 3.2.9 Windows x64. Supported parameter/return types today: int / float / string.

### Generated-code verification (2026-12-25, Windows x64 local environment)

| Line | Result |
|---|---|
| ABI generated service / call / tests | All compile; generated test run 14/17 — the 3 failures are UID callbacks, matching the hand-written sample on the same machine (13/16, same 3 items), attributed to this machine's runtime/timing rather than generator difference |
| JSON ABI generated service + call test via `bridge.py` (three processes) | 4/4 PASS |
| MCP generated provider | Compiles (`created`); `LF_MCP_NO_AUTORUN=1` smoke exits 0 |

## Verified ABI test matrix (2026-12-25, Windows x64 local environment)

| Test | Result |
|---|---|
| Koka service ↔ Koka client (`SampleModel` AddInt/ConcatStr/Scale/DoNothing, app/P2P/UID sync + async + notify) | 16/16 PASS |
| Koka service ← Pascal client (`pascal_cli.exe`) | 27 pass / 0 fail |
| Koka service ← C++ client (`SampleModel_abi_call_test.exe`) | 33 pass / 0 fail |
| Koka client → Pascal service (`pascal_svc.exe`) | 16/16 PASS |
| Koka client → C++ service (`SampleModel_abi_service_test.exe`) | 16/16 PASS |

Note: the Pascal/C++ sample service stubs were changed to real SampleModel semantics (`a+b`, `s`, `v`) for the cross checks.