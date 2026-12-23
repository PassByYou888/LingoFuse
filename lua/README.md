# LingoFuse Lua / LuaJIT Binding

LuaJIT 2.1 (Lua 5.1 ABI, FFI) binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse\lingofuse.lua` -- typed DataHandle / AppHandle / Framework API.
- `lingofuse\lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge (built during build.ps1).
- `tests\test_unit.lua` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Toolchain
LuaJIT 2.1.19907 win64 (D:\Temp\lf\toolchains\lua\bin\luajit.exe + lua51.dll)

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1
pwsh -File .\test.ps1   # pwsh -File .\test.ps1 -> 59/59
pwsh -File .\clean.ps1
```
