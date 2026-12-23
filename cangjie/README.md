# LingoFuse Cangjie Binding

Cangjie (Huawei, SDK 1.2.1) binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse/lingofuse.cj` -- `foreign func` declarations for `lfx_*`, `DataHandle`, `AppHandle`, `Framework`, `LingoFuse` facade.
- `lingofuse/lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge compiled into `lf_bridge.dll` + `lf_bridge.lib`.
- `tests/test_unit.cj` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1    # -> D:\Temp\lf\cangjie\build\test_unit.exe
pwsh -File .\test.ps1     # 59 passed / 0 failed
pwsh -File .\clean.ps1
```
Requires Cangjie SDK 1.2.1 (`CANGJIE_HOME` or `LF_CANGJIE_HOME`), MinGW-w64 gcc (for the bridge), and `Binary\LingoFuse64.dll` (`LF_RUNTIME` overrides).