# LingoFuse D Binding

D (DMD 2.114.0) binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse\lingofuse.d` -- typed DataHandle / AppHandle / Framework API.
- `lingofuse\lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge (built during build.ps1).
- `tests\test_unit.d` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Toolchain
DMD 2.114.0 (D:\Temp\lf\toolchains\d\dmd2\windows\bin\dmd.exe, lld-link)

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1
pwsh -File .\test.ps1   # pwsh -File .\test.ps1 -> 59/59
pwsh -File .\clean.ps1
```
