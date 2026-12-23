# LingoFuse Tcl 9 Binding

Tcl 9 binding for the LingoFuse runtime DLL (`LingoFuse64.dll`).

## Layout

- `lingofuse/lingofuse.tcl` — pure Tcl 9 layer (`::lingofuse`, TclOO classes `DataHandle`, `AppHandle`, `Framework`).
- `lingofuse/lingofuse_tcl.c` — Tcl 9 extension exporting one command `lfx <op> ?args...?` over the flat C bridge.
- `lingofuse/lf_bridge.c`, `lf_bridge.h` — flat C ABI bridge (copied from `v/lingofuse`, compiled into the extension).
- `tests/test_unit.tcl` — 59 in-process checks mirroring `v/tests/test_unit.v`.

## Build and test

```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1     # -> D:\Temp\lf\tcl\build\lf_bridge_tcl.dll
pwsh -File .\test.ps1      # 59 passed / 0 failed
pwsh -File .\clean.ps1
```

### Requirements

- Tcl 9 source tree (`generic\tcl.h`, `tclstub.lib`) and a Tcl 9 interpreter (`tclsh91.exe`).
  Override locations with `LF_TCLSH` / `LF_TCLSRC`; defaults live under `D:\Temp\lf\toolchains\tcl`.
- Visual Studio 2022 x64 toolset (extension built with `/DUSE_TCL_STUBS`).
- LingoFuse runtime `Binary\LingoFuse64.dll` (env `LF_RUNTIME` overrides).

## Example

```tcl
source lingofuse/lingofuse.tcl
lingofuse::load_runtime
set h [lingofuse::new_data_handle demo]
$h write_i32 42
$h set_pos 0
puts [$h read_i32]
$h close
```