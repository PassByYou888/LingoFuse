# LingoFuse Scala Binding

Scala 3.10.1 on JDK 26 + JNA 5.17.0 binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse\LingoFuse.scala` -- typed DataHandle / AppHandle / Framework API.
- `lingofuse\lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge (built during build.ps1).
- `tests\TestUnit.scala` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Toolchain
JDK 26 (C:\Java\jdk-26.0.2) and Scala 3.10.1 (D:\Temp\lf\toolchains\scala\scala3-3.10.1-x86_64-pc-win32)

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1
pwsh -File .\test.ps1   # pwsh -File .\test.ps1 -> 59/59
pwsh -File .\clean.ps1
```
