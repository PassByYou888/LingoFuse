# LingoFuse Haskell Binding

Haskell (GHC 9.12.5, native MinGW x86_64) binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse/LingoFuse.hs` -- FFI imports for `lfx_*`, `DataHandle`, `AppHandle`, `Framework`, polling and the static facade.
- `lingofuse/lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge compiled into `lf_bridge.dll` + `lf_bridge.lib`.
- `tests/test_unit.hs` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1    # -> D:\Temp\lf\haskell\build\test_unit.exe
pwsh -File .\test.ps1     # 59 passed / 0 failed
pwsh -File .\clean.ps1
```
Requires GHC 9.12.5 (9.12.5-x86_64-unknown-mingw32-int_native), MinGW-w64 gcc (for the bridge), and `Binary\LingoFuse64.dll` (`LF_RUNTIME` overrides).