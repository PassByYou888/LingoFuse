# LingoFuse Perl Binding

Perl 5.40 (Strawberry Perl + FFI::Platypus) binding for the LingoFuse runtime DLL (`LingoFuse64.dll`) via the flat C bridge.

## Layout
- `lingofuse\lingofuse.pm` -- typed DataHandle / AppHandle / Framework API.
- `lingofuse\lf_bridge.c`, `lf_bridge.h` -- flat C ABI bridge (built during build.ps1).
- `tests\test_unit.pl` -- 59 in-process checks mirroring `v/tests/test_unit.v`.

## Toolchain
Strawberry Perl 5.40.5.1 portable (D:\Temp\lf\toolchains\perl\perl\bin\perl.exe; add perl\c\bin and perl\bin to PATH)

## Build and test
```powershell
pwsh -File .\check_env.ps1
pwsh -File .\build.ps1
pwsh -File .\test.ps1   # pwsh -File .\test.ps1 -> 59/59
pwsh -File .\clean.ps1
```
