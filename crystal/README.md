# LingoFuse Crystal Binding

Crystal binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse/lingofuse.cr` -- `lib LibLF` declarations, `DataHandle`, `AppHandle`, `Framework`, module helpers.
- `lingofuse/lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge compiled into `lf_bridge.dll` + `lf_bridge.lib`.
- `tests/test_unit.cr` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1    # -> D:\Temp\lf\crystal\build\test_unit.exe
pwsh -File .\test.ps1     # 59 passed / 0 failed
pwsh -File .\clean.ps1
```
Requires Crystal 1.22+ (MSVC build), Visual Studio 2022 linker, MinGW-w64 gcc (for the bridge), and `Binary\LingoFuse64.dll` (`LF_RUNTIME` overrides).