# LingoFuse F# Binding

F# (.NET 9) binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse\LingoFuse.fs` -- typed DataHandle / AppHandle / Framework API.
- `lingofuse\lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge (built during build.ps1).
- `tests\TestUnit.fs` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Toolchain
dotnet 9 SDK (C:\Program Files\dotnet, includes F# compiler)

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1
pwsh -File .\test.ps1   # pwsh -File .\test.ps1 -> 59/59
pwsh -File .\clean.ps1
```
