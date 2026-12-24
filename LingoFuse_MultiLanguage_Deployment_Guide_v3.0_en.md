# LingoFuse multi-language deployment guide (v3.0)

> Chinese version: [LingoFuse_MultiLanguage_Deployment_Guide_v3.0.md](LingoFuse_MultiLanguage_Deployment_Guide_v3.0.md)

> **Scope**: 36 first-party bindings = 36 native FFIs (PHP is not counted as a binding: its FFI binding was removed and it only acts as a caller through the bridge). Browser JavaScript and Delphi go over HTTP/JSON + bridge. All 36 native bindings are covered by `code_decl_to_abi`, `code_decl_to_json_abi` and `code_decl_to_mcp` (ABI 36 targets / 187 templates; JSON ABI 39 targets + bridge / 40 registered IDs / 179 templates; MCP 36 targets).
>
> **Updated 2026-12-23**: added five verified bindings — V / Odin / Lean 4 / Gleam / MoonBit (sections 25–29).
>
> **Updated 2026-12-24**: added ten verified bindings — LuaJIT / D / Perl / F# / Scala / Tcl / Crystal / Haskell / C3 / Cangjie (sections 30–39).

---

## Contents (click to jump)

| # | Language | Option one | Option two | Hard version | Jump |
|:---:|:---|:---|:---|:---|:---:|
| 1 | [Pascal](#1-pascal) | [Lazarus](https://www.lazarus-ide.org/) + [FPC](https://www.freepascal.org/download.var) | [Delphi / RAD Studio](https://www.embarcadero.com/products/delphi) | FPC 3.2.2+ / Delphi 10.4+ | [⬇️](#1-pascal) |
| 2 | [Python](#2-python) | [VS Code](https://code.visualstudio.com/) + [Pylance](https://marketplace.visualstudio.com/items?itemName=ms-python.vscode-pylance) | [PyCharm](https://www.jetbrains.com/pycharm/) | Python 3.8+ | [⬇️](#2-python) |
| 3 | [C++](#3-c) | [VS Code](https://code.visualstudio.com/) + [MinGW/MSYS2](https://www.msys2.org/) + [CMake](https://cmake.org/download/) | [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) / [CLion](https://www.jetbrains.com/clion/) | C++17 | [⬇️](#3-c) |
| 4 | [C#](#4-c-1) | [VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit) | [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) / [Rider](https://www.jetbrains.com/rider/) | .NET 6+ | [⬇️](#4-c-1) |
| 5 | [Rust](#5-rust) | [VS Code](https://code.visualstudio.com/) + [rust-analyzer](https://marketplace.visualstudio.com/items?itemName=rust-lang.rust-analyzer) | [CLion](https://www.jetbrains.com/clion/) / [RustRover](https://www.jetbrains.com/rust/) | edition 2021 | [⬇️](#5-rust) |
| 6 | [Go](#6-go) | [VS Code](https://code.visualstudio.com/) + [Go extension](https://marketplace.visualstudio.com/items?itemName=golang.Go) | [GoLand](https://www.jetbrains.com/go/) | Go 1.21+ | [⬇️](#6-go) |
| 7 | [Java](#7-java) | [VS Code](https://code.visualstudio.com/) + [Java Pack](https://marketplace.visualstudio.com/items?itemName=vscjava.vscode-java-pack) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Eclipse](https://www.eclipse.org/downloads/) | **JDK 22+ / Maven 3.9+** | [⬇️](#7-java) |
| 8 | [Kotlin](#8-kotlin) | [VS Code](https://code.visualstudio.com/) + [Kotlin extension](https://marketplace.visualstudio.com/items?itemName=fwcd.kotlin) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) (Kotlin built in) | **JDK 22+ / Kotlin 2.x (`kotlinc`)** | [⬇️](#8-kotlin) |
| 9 | [Node.js](#9-nodejs) | [VS Code](https://code.visualstudio.com/) | [WebStorm](https://www.jetbrains.com/webstorm/) | Node 18+ | [⬇️](#9-nodejs) |
| 10 | [TypeScript](#10-typescript) | [VS Code](https://code.visualstudio.com/) (built-in TS) | [WebStorm](https://www.jetbrains.com/webstorm/) | TS 5.6+ / Node 18+ | [⬇️](#10-typescript) |
| 11 | [Erlang](#11-erlang) | [VS Code](https://code.visualstudio.com/) + [Erlang extension](https://marketplace.visualstudio.com/items?itemName=pguyot.erlang) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) + Erlang extension | OTP 27+ | [⬇️](#11-erlang) |
| 12 | [Julia](#12-julia) | [VS Code](https://code.visualstudio.com/) + [Julia extension](https://marketplace.visualstudio.com/items?itemName=julialang.language-julia) | [Jupyter](https://jupyter.org/install) + IJulia | Julia 1.9+ | [⬇️](#12-julia) |
| 13 | [Zig](#13-zig) | [VS Code](https://code.visualstudio.com/) + [Zig Lang Support](https://marketplace.visualstudio.com/items?itemName=mitchellh.vscode-zig) | [Neovim](https://neovim.io/) + [ZLS](https://github.com/zigtools/zls) | **Zig 0.17.0 (strict)** | [⬇️](#13-zig) |
| 14 | [Swift](#14-swift) | [VS Code](https://code.visualstudio.com/) + [Swift extension](https://marketplace.visualstudio.com/items?itemName=swiftlang.swift-vscode) | [Xcode](https://developer.apple.com/xcode/) (macOS only) | Swift 5.9+ | [⬇️](#14-swift) |
| 15 | [Ruby](#15-ruby) | [VS Code](https://code.visualstudio.com/) + [Ruby LSP](https://marketplace.visualstudio.com/items?itemName=Shopify.ruby-lsp) | [RubyMine](https://www.jetbrains.com/ruby/) | Ruby 4.0+ | [⬇️](#15-ruby) |
| 16 | [Fortran](#16-fortran) | [VS Code](https://code.visualstudio.com/) + [Modern Fortran](https://marketplace.visualstudio.com/items?itemName=fortran-lang.linter-gfortran) + [fortls](https://pypi.org/project/fortls/) | [Code::Blocks](https://www.codeblocks.org/) / [Simply Fortran](https://simplyfortran.com/) | Fortran 2008 + C++17 | [⬇️](#16-fortran) |
| 17 | [Dart](#17-dart) | [VS Code](https://code.visualstudio.com/) + [Dart extension](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Android Studio](https://developer.android.com/studio) | Dart 3.0+ | [⬇️](#17-dart) |
| 18 | [R](#18-r) | [RStudio](https://posit.co/download/rstudio-desktop/) | [VS Code](https://code.visualstudio.com/) + [R extension](https://marketplace.visualstudio.com/items?itemName=REditorSupport.r) | R 4.0+ / Rtools45 | [⬇️](#18-r) |
| 19 | [PHP](#19-php) | `bridge.py` HTTP gateway | `bridge.exe` HTTP gateway | PHP + curl | [⬇️](#19-php) |
| 20 | [Browser JavaScript](#20-browser-javascript) | `bridge.py` + Fetch | `code_decl_to_json_abi` generates JS | Modern browsers | [⬇️](#20-browser-javascript) |
| 21 | [Delphi](#21-delphi) | RAD Studio native Pascal | `code_decl_to_json_abi` Delphi Call | Delphi 10.4+ | [⬇️](#21-delphi) |
| 22 | [Elixir](#22-elixir) | [VS Code](https://code.visualstudio.com/) + [ElixirLS](https://marketplace.visualstudio.com/items?itemName=JakeBecker.elixir-ls) | `iex` / `mix` | Elixir 1.20+ / OTP 29 + clang | [⬇️](#22-elixir) |
| 23 | [Nim](#23-nim) | [VS Code](https://code.visualstudio.com/) + [Nim extension](https://marketplace.visualstudio.com/items?itemName=nimlang.nimlang) | any editor + `nim c` | Nim 2.0+ + mingw-w64 gcc | [⬇️](#23-nim) |
| 24 | [Visual Basic (.NET)](#24-visual-basic-net) | [VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit) (VB support included) | [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) | .NET SDK 9.0+ | [⬇️](#24-visual-basic-net) |
| 25 | [V](#25-v) | [VS Code](https://code.visualstudio.com/) + V extension | `v` CLI + MSVC | V 0.5.x (tested 0.5.3) | [⬇️](#25-v) |
| 26 | [Odin](#26-odin) | [VS Code](https://code.visualstudio.com/) + Odin extension | `odin` CLI + MSVC linker | Odin dev-2026-12+ | [⬇️](#26-odin) |
| 27 | [Lean 4](#27-lean-4) | [VS Code](https://code.visualstudio.com/) + Lean 4 extension | `lean` / `leanc` CLI | Lean 4.37.1+ | [⬇️](#27-lean-4) |
| 28 | [Gleam](#28-gleam) | [VS Code](https://code.visualstudio.com/) + Gleam extension | `gleam` CLI + Erlang/OTP | Gleam 1.19.2+ / OTP 29 | [⬇️](#28-gleam) |
| 29 | [MoonBit](#29-moonbit) | [VS Code](https://code.visualstudio.com/) + MoonBit extension | `moon` CLI + MSVC | moon 0.1.20261207+ / core | [⬇️](#29-moonbit) |
| 30 | [LuaJIT](#30-luajit) | [VS Code](https://code.visualstudio.com/) + Lua extension | LuaJIT official package | LuaJIT 2.1 (Lua 5.1 ABI) | [⬇️](#30-luajit) |
| 31 | [D](#31-d) | [VS Code](https://code.visualstudio.com/) + D extension | DMD official package | DMD 2.114.0+ | [⬇️](#31-d) |
| 32 | [Perl](#32-perl) | [VS Code](https://code.visualstudio.com/) + Perl extension | Strawberry Perl | Perl 5.40+ / FFI::Platypus | [⬇️](#32-perl) |
| 33 | [F#](#33-f) | [VS Code](https://code.visualstudio.com/) + Ionide | Visual Studio 2022 | .NET 9 SDK | [⬇️](#33-f) |
| 34 | [Scala](#34-scala) | [VS Code](https://code.visualstudio.com/) + Metals | IntelliJ IDEA | Scala 3.10.1+ / JDK 26 / JNA 5.17.0 | [⬇️](#34-scala) |
| 35 | [Tcl](#35-tcl) | [VS Code](https://code.visualstudio.com/) + Tcl extension | tclsh 9 | Tcl 9+ | [⬇️](#35-tcl) |
| 36 | [Crystal](#36-crystal) | [VS Code](https://code.visualstudio.com/) + Crystal extension | Crystal official package | Crystal 1.22+ (MSVC) + MinGW gcc | [⬇️](#36-crystal) |
| 37 | [Haskell](#37-haskell) | [VS Code](https://code.visualstudio.com/) + Haskell extension | GHC 9.12.5 | GHC 9.12.5 (MinGW x86_64) | [⬇️](#37-haskell) |
| 38 | [C3](#38-c3) | [VS Code](https://code.visualstudio.com/) + C3 extension | c3c official package | C3 0.8.7+ + MinGW gcc | [⬇️](#38-c3) |
| 39 | [Cangjie](#39-cangjie) | [VS Code](https://code.visualstudio.com/) + Cangjie extension | Cangjie SDK | Cangjie SDK 1.2.1+ | [⬇️](#39-cangjie) |

---

## Current checker machine environment baseline

| Language | Tool | Check result | Jump |
|---|---|---|---|
| Pascal | fpc | 3.2.2 OK | [Pascal](#1-pascal) |
| Python | python | 3.14.7 OK | [Python](#2-python) |
| C++ | gcc / g++ / cmake | 16.1.0 / 16.1.0 / 3.31.2 OK | [C++](#3-c) |
| C# | dotnet | 9.0.316 OK | [C#](#4-c-1) |
| Rust | cargo / rustc | 1.97.1 / 1.97.1 OK | [Rust](#5-rust) |
| Go | go | 1.25.0 windows/amd64 OK | [Go](#6-go) |
| Java | java / mvn | OK (with a Windows multi-processor-group warning) | [Java](#7-java) |
| Kotlin | java / kotlinc | 26.0.2 / 2.4.21 OK | [Kotlin](#8-kotlin) |
| Node.js | node / npm | v24.21.0 / 11.19.0 OK | [Node.js](#9-nodejs) |
| TypeScript/http_ts | node / npm | v24.21.0 / 11.19.0 OK | [TypeScript](#10-typescript) |
| Erlang | erl / erlc / escript | erl 29 OK; erlc prints no version; `escript Missing filename` is normal | [Erlang](#11-erlang) |
| Julia | julia | 1.13.1 OK | [Julia](#12-julia) |
| Zig | zig | 0.17.0 OK | [Zig](#13-zig) |
| Swift | swift | 6.4 OK | [Swift](#14-swift) |
| Ruby | ruby | 4.0.7 x64-mingw-ucrt OK | [Ruby](#15-ruby) |
| Fortran | gfortran | 16.1.0 OK | [Fortran](#16-fortran) |
| Dart | dart | 3.6.2 OK | [Dart](#17-dart) |
| R | Rscript | 4.6.1 OK | [R](#18-r) |
| Elixir | elixir / erl | 1.20.5 / OTP 29 (erts-17.1) OK | [Elixir](#22-elixir) |
| Nim | nim | 2.2.6 windows/amd64 OK | [Nim](#23-nim) |
| Visual Basic (.NET) | dotnet | 9.0.321 OK | [Visual Basic (.NET)](#24-visual-basic-net) |
| V | v | 0.5.3 verified (temporary toolchain cleaned up after this round) | [V](#25-v) |
| Odin | odin | dev-2026-12-nightly verified (temporary toolchain cleaned up) | [Odin](#26-odin) |
| Lean 4 | lean / leanc | 4.37.1 verified (temporary toolchain cleaned up) | [Lean 4](#27-lean-4) |
| Gleam | gleam / erl | 1.19.2 / OTP 29 verified (temporary toolchain cleaned up) | [Gleam](#28-gleam) |
| MoonBit | moon | 0.1.20261207 + core verified (temporary toolchain cleaned up) | [MoonBit](#29-moonbit) |
| LuaJIT | luajit | 2.1.19907 + lua51.dll verified | [LuaJIT](#30-luajit) |
| D | dmd / lld-link | DMD 2.114.0 verified | [D](#31-d) |
| Perl | perl / FFI::Platypus | Strawberry Perl 5.40.5.1 verified | [Perl](#32-perl) |
| F# | dotnet / fsi | .NET 9 verified | [F#](#33-f) |
| Scala | scala / java | Scala 3.10.1 / JDK 26 / JNA 5.17.0 verified | [Scala](#34-scala) |
| Tcl | tclsh91 | Tcl 9.1 verified | [Tcl](#35-tcl) |
| Crystal | crystal / MSVC | Crystal 1.22+ (MSVC) verified | [Crystal](#36-crystal) |
| Haskell | ghc | GHC 9.12.5 (MinGW x86_64) verified | [Haskell](#37-haskell) |
| C3 | c3c / gcc | C3 0.8.7 verified | [C3](#38-c3) |
| Cangjie | cjc / envsetup | Cangjie SDK 1.2.1 verified | [Cangjie](#39-cangjie) |

> PHP, browser JavaScript, Delphi JSON Call and the `bridge.py` runtime are outside that script's scope and must be verified separately. PHP 8.5.11 (ZTS) was confirmed runnable here, but it is a caller only.

---

## 1. Pascal

- **Option one**: [Lazarus](https://www.lazarus-ide.org/) + [Free Pascal](https://www.freepascal.org/download.var).
- **Option two**: [Delphi / RAD Studio](https://www.embarcadero.com/products/delphi).
- **Hard version**: FPC 3.2.2+ or Delphi 10.4+. Current `fpc 3.2.2` passes.
- **Additional notes**:
  - **Extra libraries**: none third-party; depends on the RTL `SysUtils`, `Classes`, `SyncObjs`.
  - **Caveats**: callbacks must be `cdecl`; keep `{$IFDEF FPC}` for cross-compiler support; when saving `.pas` in Delphi prefer UTF-8 with BOM; `LF_LocalCall` / `LF_LocalNotify` do not inject sender identity — when identity is needed use `LF_Call` to hit the local short-circuit.
- **Verify**: `fpc -iV`.
- **Download/docs**: [Free Pascal](https://www.freepascal.org/download.var), [Lazarus](https://www.lazarus-ide.org/), [Delphi](https://www.embarcadero.com/products/delphi).

___

## 2. Python

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Pylance](https://marketplace.visualstudio.com/items?itemName=ms-python.vscode-pylance).
- **Option two**: [PyCharm](https://www.jetbrains.com/pycharm/).
- **Hard version**: Python 3.8+. Current `Python 3.14.7` passes.
- **Additional notes**:
  - **Extra libraries**: `pip install -e .` under the repo's `py/`; see `py/requirements.txt` for `bridge.py` dependencies. The PyPI name appears as both `py-lingofuse` and `lingofuse` in different documents; for deployment prefer a local editable install to avoid ambiguity.
  - **Caveats**: synchronous-family handles belong to the caller; the async family belongs to the framework and is released immediately after the callback returns; do all work inside the async callback and never retain a raw handle across threads; `_Aio` must be awaited inside `asyncio.run()`; `_Async` returns a `CallFuture`; callbacks need `@server.expose` or an explicit `CFUNCTYPE`.
- **Verify**: `python --version`; `python -c "import lingofuse"`.
- **Download/docs**: [Python Windows](https://www.python.org/downloads/windows/), [VS Code](https://code.visualstudio.com/), [PyCharm](https://www.jetbrains.com/pycharm/).

___

## 3. C++

- **Option one**: [VS Code](https://code.visualstudio.com/) + [MSYS2/MinGW-w64](https://www.msys2.org/) + [CMake](https://cmake.org/download/).
- **Option two**: [Visual Studio 2022 Community](https://visualstudio.microsoft.com/vs/community/) / [CLion](https://www.jetbrains.com/clion/).
- **Hard version**: C++17. Current `gcc/g++ 16.1.0` and `cmake 3.31.2` pass.
- **Additional notes**:
  - **Extra libraries**: the standard library + `LingoFuse.hpp` / `lf_io.hpp` / `LingoFuse.c`; no third-party.
  - **Caveats**: `LF_LoadLibrary()` must be called first and its return of 1 checked; MSVC must use `/utf-8`; CMake must use `project(name C CXX)` or it reports `Cannot determine link language`; copy data inside async callbacks and never `dispose` the async `Result_`; place the runtime DLL next to the exe or on `PATH`.
- **Verify**: `g++ --version`, `cmake --version`.
- **Download/docs**: [MSYS2](https://www.msys2.org/), [CMake](https://cmake.org/download/), [VS 2022](https://visualstudio.microsoft.com/vs/community/), [CLion](https://www.jetbrains.com/clion/).

___

## 4. C#

- **Option one**: [VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit).
- **Option two**: [Visual Studio 2022 Community](https://visualstudio.microsoft.com/vs/community/) / [Rider](https://www.jetbrains.com/rider/).
- **Hard version**: .NET 6+. Current `dotnet 9.0.316` passes.
- **Additional notes**:
  - **Extra libraries**: reference the `LingoFuse` C# project or the NuGet package; no third-party.
  - **Caveats**: **the generated library must have no `Main`**, otherwise `CS0017`; async callbacks use `TaskCompletionSource` + `RunContinuationsAsynchronously`; `DllImportResolver` selects the platform library automatically and the DLL goes into bin; never keep a `DataHandle` reference beyond its `using` block.
- **Verify**: `dotnet --version`.
- **Download/docs**: [.NET SDK](https://dotnet.microsoft.com/download), [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit), [Rider](https://www.jetbrains.com/rider/).

___

## 5. Rust

- **Option one**: [VS Code](https://code.visualstudio.com/) + [rust-analyzer](https://marketplace.visualstudio.com/items?itemName=rust-lang.rust-analyzer).
- **Option two**: [CLion](https://www.jetbrains.com/clion/) / [RustRover](https://www.jetbrains.com/rust/).
- **Hard version**: Rust edition 2021. Current `cargo/rustc 1.97.1` passes.
- **Additional notes**:
  - **Extra libraries**: the `lingofuse` crate, referenced by `path` or `git` in `Cargo.toml`.
  - **Caveats**: panics must go through `catch_unwind`, and user callbacks should not panic either; the async signature is `FnOnce(Result<T, Error>) + Send + 'static`; `ABI_TARGET_APP` / `ABI_TIMEOUT` are atomics; place the runtime DLL next to the exe or on `PATH`.
- **Verify**: `cargo --version`, `rustc --version`.
- **Download/docs**: [rustup](https://rustup.rs/), [rust-analyzer](https://marketplace.visualstudio.com/items?itemName=rust-lang.rust-analyzer), [RustRover](https://www.jetbrains.com/rust/).

___

## 6. Go

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Go extension](https://marketplace.visualstudio.com/items?itemName=golang.Go).
- **Option two**: [GoLand](https://www.jetbrains.com/go/).
- **Hard version**: Go 1.21+. Current `go 1.25.0 windows/amd64` passes.
- **Additional notes**:
  - **Extra libraries**: `github.com/PassByYou888/LingoFuse/go/lingofuse`; point `go.mod` at the local module with `replace`.
  - **Caveats**: on the Call side `purego` needs no cgo; **the Service side must set `CGO_ENABLED=1`**; `sys.LoadLibrary()` must be called first; use `defer param.Close()` so it is released only after the async callback ends; on first opening a Go file, install `gopls` / `dlv` / `gofmt` via "Install All" as prompted.
- **Verify**: `go version`.
- **Download/docs**: [Go SDK](https://go.dev/dl/), [Go extension](https://marketplace.visualstudio.com/items?itemName=golang.Go), [GoLand](https://www.jetbrains.com/go/).

___

## 7. Java

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Extension Pack for Java](https://marketplace.visualstudio.com/items?itemName=vscjava.vscode-java-pack).
- **Option two**: [IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Eclipse](https://www.eclipse.org/downloads/).
- **Hard version**: **JDK 22+, Maven 3.9+**. Current `java` / `mvn` pass, with a Windows multi-processor-group warning that can be ignored.
- **Additional notes**:
  - **Extra libraries**: `jackson-databind 2.17.0`; the LingoFuse Java jar can be referenced via `<systemPath>`.
  - **Caveats**: JDK 21 and below do not work; `LibraryLoader.selectPlatformFileName()` must be called first; `-Djava.library.path` must point at the native libraries; `AsyncBridge.shutdownInstance()` must be called before exit; system-scope jars need shade/assembly to be included in packages; below 22 you get `release version 22 not supported`.
- **Verify**:
  ```powershell
  (& java -XshowSettings:properties -version 2>&1 | Out-String) -split "`n" | Select-String 'java\.version'
  (& mvn -v 2>&1 | Out-String) -split "`n" | Select-String 'Apache Maven'
  ```
- **Download/docs**: [JDK 22 Oracle](https://download.oracle.com/java/22/latest/jdk-22_windows-x64_bin.msi), [Adoptium](https://adoptium.net/), [Maven](https://maven.apache.org/download.cgi), [Java Pack](https://marketplace.visualstudio.com/items?itemName=vscjava.vscode-java-pack).

___

## 8. Kotlin

- **Option one**: [VS Code](https://code.visualstudio.com/) + the [Kotlin extension](https://marketplace.visualstudio.com/items?itemName=fwcd.kotlin).
- **Option two**: [IntelliJ IDEA](https://www.jetbrains.com/idea/) (Kotlin built in) plus the command-line `kotlinc`.
- **Hard version**: **JDK 22+ (FFM is final there) / Kotlin 2.x**. JDK 21 still has FFM as preview and will not work.

```powershell
.\check_env.ps1                       # java version / native access / kotlinc / DLLs / writable temp root
.\build.ps1 -Clean -WithTests         # compile main module and tests
.\test.ps1 -Transport both            # 11 suites + EchoDemo; the remote suite runs over IPC and TCP
```

- `kotlinc` resolution: `-Kotlinc` argument → `KOTLIN_HOME` → `PATH`; `java`: `JAVA_HOME` → `PATH`.
- Runs must pass `--enable-native-access=ALL-UNNAMED`; `check_env.ps1` probes that the JVM accepts the flag.
- All artefacts land in `<temp>\lingofuse\kotlinc\temp` (override with `-TempRoot` or `LINGOFUSE_KOTLIN_TEMP`); finish with `clean.ps1` to empty and verify it.
- No Gradle / Maven / JUnit: tests are a hand-rolled harness emitting the same JSONL as every other language.
## 9. Node.js

- **Option one**: [VS Code](https://code.visualstudio.com/).
- **Option two**: [WebStorm](https://www.jetbrains.com/webstorm/).
- **Hard version**: Node.js 18+. Current `node v24.21.0`, `npm 11.19.0` pass.
- **Additional notes**:
  - **Extra libraries**: `lingofuse-js`, `koffi`.
  - **Caveats**: the `data` pointer of `LF_Async_Call` must be non-null (`op.dataPtr`); `AsyncBridge` timers **must not be `unref`ed**; `param` must be disposed only after the promise settles; `AsyncBridge.shutdownInstance()` must be called before exit; place the runtime DLL at the project root or on `PATH`.
- **Verify**: `node -v`, `npm -v`.
- **Download/docs**: [Node.js](https://nodejs.org/), [WebStorm](https://www.jetbrains.com/webstorm/).

___

## 10. TypeScript

- **Option one**: [VS Code](https://code.visualstudio.com/) (built-in TS).
- **Option two**: [WebStorm](https://www.jetbrains.com/webstorm/).
- **Hard version**: TypeScript 5.6+ / Node 18+. Current `node v24.21.0`, `npm 11.19.0`, and the `http_ts` check pass.
- **Additional notes**:
  - **Extra libraries**: `lingofuse-ts`, `koffi`.
  - **Caveats**: the `exports` of `lingofuse-ts/package.json` must carry the `./dist/` prefix; `tsconfig.json` should use `"module":"commonjs"` and `"esModuleInterop":true`; `CallPromise<T>` only implements `PromiseLike<T>`, and `_race` falls back to `PromiseLike<T>`; `tsc --noEmit` reporting zero errors is a hard requirement.
- **Verify**: `npx tsc --noEmit`.
- **Download/docs**: [Node.js](https://nodejs.org/), [TypeScript](https://www.typescriptlang.org/download), [WebStorm](https://www.jetbrains.com/webstorm/).

___

## 11. Erlang

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Erlang extension](https://marketplace.visualstudio.com/items?itemName=pguyot.erlang).
- **Option two**: [IntelliJ IDEA Ultimate](https://www.jetbrains.com/idea/) + Erlang extension.
- **Hard version**: OTP 27+. Current `erl 29` passes; `erlc` printing no version and `escript: Missing filename` are normal artefacts of the check script.
- **Additional notes**:
  - **Extra libraries**: `lingofuse.beam`, `priv/lingofuse_nif.dll`, [rebar3](https://www.rebar3.org/).
  - **Caveats**: the ABI layer must use the binary wire format; JSON is forbidden; the NIF layer must not strip `#0`; the Service main loop must handle 16 message shapes: `lf_call` / `lf_p2p_call` / `lf_notify` / `lf_p2p_notify` × with/without `Identity` × specific/generic; `lingofuse:reply/2` may be called only once — use `_ =`; with `Wait_Connection_ReadyOk=False` the SelfClient Link/reporting is asynchronous, so tests need `sleep(15000)`-scale waits; a NIF crash takes BEAM down.
- **Verify**:
  ```powershell
  erl -eval "io:format(\"~s~n\",[erlang:system_info(otp_release)]),halt()." -noshell
  ```
- **Download/docs**: [Erlang/OTP](https://www.erlang.org/downloads), [rebar3](https://www.rebar3.org/), [Erlang extension](https://marketplace.visualstudio.com/items?itemName=pguyot.erlang).

___

## 12. Julia

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Julia extension](https://marketplace.visualstudio.com/items?itemName=julialang.language-julia).
- **Option two**: [Jupyter](https://jupyter.org/install) + IJulia.
- **Hard version**: Julia 1.9+, **`--threads=2` is mandatory**. Current `julia 1.13.1` passes.
- **Additional notes**:
  - **Extra libraries**: `LingoFuse.jl`, via `Pkg.develop(path="…")`.
  - **Caveats**: single-threaded runs deadlock; the callback consumer must not land on the main thread; `@threadcall` concurrency is constrained by the libuv thread pool (4 by default, raisable via `UV_THREADPOOL_SIZE`); do not edit the UUID in `Project.toml` by hand; Linux/macOS/Apple Silicon are unverified.
- **Verify**: `julia --version`; run with `julia --threads=2`.
- **Download/docs**: [Julia](https://julialang.org/downloads/), [Julia extension](https://marketplace.visualstudio.com/items?itemName=julialang.language-julia), [Jupyter](https://jupyter.org/install).

___

## 13. Zig

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Zig Language Support](https://marketplace.visualstudio.com/items?itemName=mitchellh.vscode-zig) + [ZLS](https://github.com/zigtools/zls).
- **Option two**: [Neovim](https://neovim.io/) + [nvim-lspconfig](https://github.com/neovim/nvim-lspconfig) pointed at `zls.exe`.
- **Hard version**: **Zig 0.17.0 (strictly pinned)**. Current `zig 0.17.0` passes.
- **Additional notes**:
  - **Extra libraries**: the `lingofuse` module, `c/lf_json.cpp`; no third-party.
  - **Caveats**: `minimum_zig_version = "0.17.0"` in `build.zig.zon`; 0.16 / 0.18 do not compile; on fingerprint errors the setup script parses `use this value: 0x…` and writes it back, retrying up to 3 times; `[]const u8` and `[]u8` differ in semantics — use `[]const u8` for string parameters; Linux/macOS/32-bit are untested.
- **Verify**: `zig version`.
- **Download/docs**: [Zig](https://ziglang.org/download/), [ZLS](https://github.com/zigtools/zls), [Zig VS Code extension](https://marketplace.visualstudio.com/items?itemName=mitchellh.vscode-zig).

___

## 14. Swift

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Swift extension](https://marketplace.visualstudio.com/items?itemName=swiftlang.swift-vscode).
- **Option two**: [Xcode](https://developer.apple.com/xcode/) (macOS only).
- **Hard version**: Swift 5.9+, 6.4 recommended. Current `Swift 6.4` passes.
- **Additional notes**:
  - **Extra libraries**: the `LingoFuse` Swift Package, `CLingoFuse`.
  - **Caveats**: on Windows you must first install the [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) "Desktop development with C++" workload; the identity of an SPM `.package(path:)` is the lowercased last path segment, not the `name` in `Package.swift`; Swift 6.4's `#NoUsage` diagnostic may falsely report unused; macOS/Linux deployment paths are unmeasured.
- **Verify**: `swift --version`.
- **Download/docs**: [Swift Windows](https://www.swift.org/install/windows/), [Swift extension](https://marketplace.visualstudio.com/items?itemName=swiftlang.swift-vscode), [Xcode](https://developer.apple.com/xcode/).

___

## 15. Ruby

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Ruby LSP](https://marketplace.visualstudio.com/items?itemName=Shopify.ruby-lsp).
- **Option two**: [RubyMine](https://www.jetbrains.com/ruby/).
- **Hard version**: Ruby 4.0+ (x64-mingw-ucrt). Current `ruby 4.0.7 x64-mingw-ucrt` passes.
- **Additional notes**:
  - **Extra libraries**: the `lingofuse` gem, `lingofuse_ext.so`; [RubyInstaller](https://rubyinstaller.org/) + DevKit/MSYS2 base; `gem install ruby-lsp`.
  - **Caveats**: `setup_ruby_tests.ps1 -RubyLibDir` must point at the `lib/` directory; `at_exit` order: `NativeBridge.stop` → `exit_main_thread` → `shutdown` → `Native.free_library`; `HTTP_CALL_BASE_URL` is read-only — use `Module.base_url = ...`; to keep the process alive use `exit!`; an abnormal exit may cause an access violation in the dispatcher thread after the DLL is unloaded.
- **Verify**: `ruby -v`.
- **Download/docs**: [RubyInstaller](https://rubyinstaller.org/), [Ruby LSP](https://marketplace.visualstudio.com/items?itemName=Shopify.ruby-lsp), [RubyMine](https://www.jetbrains.com/ruby/).

___

## 16. Fortran

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Modern Fortran](https://marketplace.visualstudio.com/items?itemName=fortran-lang.linter-gfortran) + [fortls](https://pypi.org/project/fortls/).
- **Option two**: [Code::Blocks](https://www.codeblocks.org/) / [Simply Fortran](https://simplyfortran.com/).
- **Hard version**: Fortran 2008 + C++17; the C++ and Fortran compilers must come from the same toolchain. Current `gfortran 16.1.0` passes.
- **Additional notes**:
  - **Extra libraries**: `iso_c_binding`, `lf_fortran_mod`, `lf_fortran.cpp`, `LingoFuse.c/.h/.hpp`; install `mingw-w64-x86_64-gcc-fortran` via [MSYS2](https://www.msys2.org/).
  - **Caveats**: compile order `LingoFuse.c` (gcc) → `lf_fortran.cpp` (g++) → `lf_fortran_mod.f90` (gfortran); no async support; `internal_call_<api>` is a stub returning zeros; callbacks are named `<api>_callback`, not `callback_<api>`; Linux/macOS are theoretically viable but unmeasured.
- **Verify**: `gfortran --version`.
- **Download/docs**: [MSYS2](https://www.msys2.org/), [Modern Fortran](https://marketplace.visualstudio.com/items?itemName=fortran-lang.linter-gfortran), [fortls](https://pypi.org/project/fortls/), [Code::Blocks](https://www.codeblocks.org/).

___

## 17. Dart

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Dart extension](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code).
- **Option two**: [IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Android Studio](https://developer.android.com/studio) + Dart extension.
- **Hard version**: Dart 3.0+. Current `Dart 3.6.2` passes.
- **Additional notes**:
  - **Extra libraries**: the `lingofuse` Dart package, `lf_dart_bridge.dll`; run `dart pub get` first.
  - **Caveats**: `BridgeHost.start()` must be the first line of `main()`; `ABI_TARGET_APP` must be `const`, otherwise `Isolate.run` re-executing top-level code yields inconsistent values; Flutter Web is unusable; on mobile, route Calls through the bridge and deploy the Service on a server; `dart analyze` may report `non_constant_identifier_names`, and generated files already carry `// ignore_for_file:` at the head.
- **Verify**: `dart --version`.
- **Download/docs**: [Dart SDK](https://dart.dev/get-dart/archive), [Dart extension](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code), [Android Studio](https://developer.android.com/studio).

___

## 18. R

- **Option one**: [RStudio](https://posit.co/download/rstudio-desktop/).
- **Option two**: [VS Code](https://code.visualstudio.com/) + [R extension](https://marketplace.visualstudio.com/items?itemName=REditorSupport.r).
- **Hard version**: R 4.0+ / Rtools45. Current `Rscript 4.6.1` passes.
- **Additional notes**:
  - **Extra libraries**: the `lingofuse` R package; `bit64` optional (required for int64/uint64); Rtools optional (needed when compiling R packages containing C/C++).
  - **Caveats**: `LF_Call` is not reentrant — use `lf_local_call` for single-process self-testing; `*_async` requires `future::plan("sequential")`, because `multisession` / `multicore` fork and leave the runtime uninitialized; stopping the service is best done by writing a `service.exit` sentinel file rather than Ctrl+C; external binary dependencies make CRAN submission impossible; set `LINGOFUSE_RUNTIME`.
- **Verify**: `Rscript --version` or `R --version`.
- **Download/docs**: [R Windows](https://cran.r-project.org/bin/windows/base/), [RStudio](https://posit.co/download/rstudio-desktop/), [R extension](https://marketplace.visualstudio.com/items?itemName=REditorSupport.r).

___

## 19. PHP

- **Option one**: `bridge.py` HTTP gateway.
- **Option two**: `bridge.exe` HTTP gateway.
- **Hard version**: PHP 8.x with the `curl` extension or `allow_url_fopen=On`; `bridge.py` / `bridge.exe` must be running. Verified here on PHP 8.5.11 (ZTS x64).
- **Additional notes**:
  - **Extra libraries**: none. The PHP side just does HTTP plus `json_encode` / `json_decode`; it needs neither a native LingoFuse library nor `lingofuse.php` (the repo no longer ships a PHP FFI binding — only the status note in [php/readme.md](php/readme.md)).
  - **Caveats**: PHP **can only act as a Caller** with no Service-side capability — php-src forbids entering FFI callbacks from a non-main thread (issue #9214 / PR #12823), so `register_call` is closed to PHP; the endpoint must match the bridge/service; if the bridge is not running every Call reports a network error.
- **Example** (the repo's only PHP client sample: [py/cross/php/php_cross_client.php](py/cross/php/php_cross_client.php)):
  ```php
  $ch = curl_init('http://127.0.0.1:8081/cross_bridge/add');
  curl_setopt($ch, CURLOPT_POST, true);
  curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode([10, 20]));
  curl_setopt($ch, CURLOPT_HTTPHEADER, ['Content-Type: application/json']);
  curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
  $data = json_decode(curl_exec($ch), true);   // {"code":0,"result":30}
  ```
- **Verify**: `php -v`; start the bridge then run the PHP call; hit `http://127.0.0.1:8081/<app>/<api>` directly with `curl`.
- **Download/docs**: [PHP](https://www.php.net/downloads), [Bridge_User_Guide.md](py/lingofuse/Bridge_User_Guide.md), [php/readme.md](php/readme.md).

___

## 20. Browser JavaScript

- **Option one**: `bridge.py` + [Fetch API](https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API).
- **Option two**: browser JS Call artefacts generated by `code_decl_to_json_abi`.
- **Hard version**: modern browsers; the bridge running; CORS configured.
- **Additional notes**:
  - **Extra libraries**: no native library; `bridge.py` / `bridge.exe` required.
  - **Caveats**: browsers cannot FFI natively; fetch is restricted under `file://`, so serve the page with `python3 -m http.server`; CORS needs `--cors '*'` on the bridge; `int64` loses precision in JS `Number`, so the service side should return strings; bridge precheck caching issues can be bypassed with `--no-precheck`; `code=-3` / `-4` point at bridge version/protocol problems; there is no Service on the browser side.
- **Verify**: fetch the bridge URL from the browser console and check for `{"code":0,...}` in the response.
- **Download/docs**: [Fetch API](https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API), [Bridge_User_Guide.md](py/lingofuse/Bridge_User_Guide.md).

___

## 21. Delphi

- **Option one**: native Pascal bindings in [RAD Studio](https://www.embarcadero.com/products/delphi).
- **Option two**: a Delphi Call generated by `code_decl_to_json_abi`, going through `bridge.py` / `bridge.exe`.
- **Hard version**: Delphi 10.4+.
- **Additional notes**:
  - **Extra libraries**: for the native option, same as Pascal; the JSON option needs `bridge.py` / `bridge.exe` plus the generated Delphi Call unit.
  - **Caveats**: deploy the native Pascal option per [Pascal](#1-pascal); the Delphi artefact from `code_decl_to_json_abi` is a **Call**, not a Service; do not mistake the "Delphi-specific JSON artefact" for a Service; the endpoint must match the bridge.
- **Verify**: compile and run in RAD Studio; for the JSON option start the bridge before running the Delphi Call.
- **Download/docs**: [Delphi / RAD Studio](https://www.embarcadero.com/products/delphi), [Bridge_User_Guide.md](py/lingofuse/Bridge_User_Guide.md).

___

## 22. Elixir

- **Option one**: [VS Code](https://code.visualstudio.com/) + [ElixirLS](https://marketplace.visualstudio.com/items?itemName=JakeBecker.elixir-ls).
- **Option two**: `iex` + `mix` (no IDE needed).
- **Hard version**: Elixir 1.20+ / Erlang OTP 29; the NIF needs clang (verified here: `clang 23.1.2`, Elixir 1.20.5 + OTP 29).
- **Additional notes**:
  - **Extra libraries**: no third-party Hex package; JSON uses the `json` module bundled with OTP. The NIF is built by `mix lingofuse.build_nif`; `enif_*` resolves through `beam.smp.dll` (link flag `/FORCE:UNRESOLVED`).
  - **Caveats**: `prepare_done/0` returns `:ok` only the first time per process; API broadcast takes 1–3 s so an immediate call returns an empty reply — poll with `Framework.api?/2`; an empty handle and a timeout are indistinguishable at the protocol layer (both surface as `{:error, :timeout}`); a timeout means the link is dead and must be rebuilt; after `exit_main_thread/0` any `DataHandle` access raises `ArgumentError`.
  - **Scripts**: `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`; artefacts stay under `Elixir/temp` and `_build`.
- **Verify**: `elixir --version`; `mix test` (52 passed on a full run).
- **Download/docs**: [Elixir](https://elixir-lang.org/install.html), [Erlang/OTP](https://www.erlang.org/downloads), [Elixir binding README](Elixir/README_en.md).

___

## 23. Nim

- **Option one**: [VS Code](https://code.visualstudio.com/) + [Nim extension](https://marketplace.visualstudio.com/items?itemName=nimlang.nimlang) (ships nimlsp).
- **Option two**: any editor + `nim c` on the command line.
- **Hard version**: Nim 2.0+ (verified here on `Nim 2.2.6 amd64`); the C backend must be a working **mingw-w64 gcc** — the `gcc 2.95` bundled with FPC lacks the Windows SDK headers and cannot be used.
- **Additional notes**:
  - **Extra libraries**: no nimble dependency; only `LingoFuse64.dll` + `z_ipc_64.dll` + `mimalloc64.dll` (taken from `<repo>/Binary` by default).
  - **Caveats**: within ~2–3 s after `prepareDone`, `call` returns an empty handle (`size == 0`) — poll with `checkApi` / `waitForApi`; one endpoint cannot be both service and client; callbacks run on C4 worker threads and exceptions are captured into `takeCallbackErrors()` by the trampoline; handle ownership: synchronous family belongs to the caller, async family to the framework.
  - **Scripts**: `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`; no absolute paths, the directory can be copied anywhere; artefacts stay under `nim/temp`.
- **Verify**: `nim --version`; `.\test.ps1` (7 test programs, 97 assertions, plus the cross-language matrix).
- **Download/docs**: [Nim](https://nim-lang.org/install_windows.html), [mingw-w64](https://www.mingw-w64.org/downloads/), [Nim binding README](nim/README.md).

___

## 24. Visual Basic (.NET)

- **Option one**: [VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit) (VB support included).
- **Option two**: [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/).
- **Hard version**: .NET SDK 9.0+ (verified here: `dotnet 9.0.321`).
- **Additional notes**:
  - **Extra libraries**: no NuGet dependency, only `System.Runtime.InteropServices`; needs `LingoFuse64.dll` / `z_ipc_64.dll` / `mimalloc64.dll`.
  - **Caveats**: APIs must be registered **before** `PrepareClient`, otherwise callers see `"no found api"`; `Call` is a VB keyword, so always write `LfFramework.[Call]`; set the native directory through `LfFramework.NativeDirectory` / `NativeFileName` instead of hard-coding a path; all build output is redirected into `VisualBasic/temp`.
  - **Scripts**: `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`.
- **Verify**: `dotnet --version`; `.\test.ps1` (81/81 unit cases + 7/7 interop matrix).
- **Download/docs**: [.NET SDK](https://dotnet.microsoft.com/download), [VB binding README](VisualBasic/readme.md), [complete guide](VisualBasic/LingoFuse_VB_Complete_Guide.md).


___

## 25. V

- **Option one**: [VS Code](https://code.visualstudio.com/) + V language extension.
- **Option two**: `v` CLI with the MSVC backend (Visual Studio Build Tools).
- **Hard version**: V 0.5.x (verified here on `V 0.5.3`); the MSVC backend (`-cc msvc`) is required, so Visual Studio Build Tools must be available.
- **Additional notes**:
  - **Extra libraries**: no third-party packages; only `LingoFuse64.dll` / `z_ipc_64.dll` / `mimalloc64.dll` (taken from `<repo>/Binary` by default). The single-file `lingofuse/lf_bridge.c` is compiled inline through `#include`; no separate bridge build is needed.
  - **Caveats**: polling event model (`pump_once` / `pump_for`); callbacks run inside `pump_once`, so handlers must not call blocking LF functions; the `string` returned by `read_string` is owned by the caller and must be `delete`d; pass the runtime path via `--runtime:` or `$env:LF_RUNTIME`; Windows x64 verified, Linux / macOS untested.
  - **Scripts**: `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`; tool lookup `-VPath` → `$env:LF_V` → `PATH` → common install roots; artefacts stay under `lf\v` in the system temp directory and never touch the repository.
- **Verify**: `v version`; `.\test.ps1` (58/58 unit + 17/17 e2e + C++ / Pascal / Python 17/17 each + 21 Pascal-caller sums).
- **Download/docs**: [V website](https://vlang.io/), [V binding README](v/README.md).

___

## 26. Odin

- **Option one**: [VS Code](https://code.visualstudio.com/) + Odin extension.
- **Option two**: `odin` CLI with the default MSVC linker.
- **Hard version**: Odin dev-2026-12 (verified here on `dev-2026-12-nightly:709b1cf`); also requires LLVM `clang.exe` and `llvm-lib.exe` to compile `lf_bridge.c` into the MSVC-ABI static library `lf_bridge.lib`.
- **Additional notes**:
  - **Extra libraries**: no third-party packages; only the three LingoFuse runtime DLLs.
  - **Caveats**: polling event model; Odin procs are not closures, so registration accepts a `user: rawptr` context; `read_string` returns an Odin-owned string that the caller must `delete`; handlers must not call blocking LF functions; tool lookup `-OdinPath` / `$env:LF_ODIN` / `PATH`; artefacts stay under `lf\odin` in the temp directory.
  - **Scripts**: `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`.
- **Verify**: `odin version`; `.\test.ps1` (59/59 unit + 17/17 e2e + C++ / Pascal / Python 17/17 each + 21 Pascal-caller sums).
- **Download/docs**: [Odin](https://odin-lang.org/docs/install/), [Odin binding README](odin/README.md).

___

## 27. Lean 4

- **Option one**: [VS Code](https://code.visualstudio.com/) + Lean 4 extension.
- **Option two**: `lean` / `leanc` CLI (no Lake project; the scripts compile directly).
- **Hard version**: Lean 4.37.1 (verified x86_64 windows-gnu); also requires LLVM `clang.exe` to build `lf_bridge.dll`.
- **Additional notes**:
  - **Extra libraries**: no Lake dependency and no `.lake` directory; needs `lean.h` from the Lean toolchain plus the three LingoFuse runtime DLLs.
  - **Caveats**: three-layer stack `Binding.lean` → `lf_shim.c` → `lf_bridge.dll`; polling event model; floats cross the boundary as IEEE bit patterns (`writeF32Bits` / `readF32Bits` etc.); typed readers return `IO (Option α)`; **this revision does not expose UID calls, P2P-name calls, network connect/disconnect callbacks or `Float` convenience wrappers** (the underlying bridge supports them; the shim has not added externs yet); build artefacts stay under `lf\lean4` in the temp directory, never in the repository.
  - **Scripts**: `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`; tool lookup `-LeanPath` / `$env:LF_LEAN` / `PATH` / default unpacked path.
- **Verify**: `lean --version`; `.\test.ps1` (35/35 unit + 17/17 e2e + C++ / Pascal / Python 17/17 each + 21 Pascal-caller sums).
- **Download/docs**: [Lean 4 install](https://leanprover-community.github.io/install/windows.html), [Lean 4 binding README](lean4/README.md).

___

## 28. Gleam

- **Option one**: [VS Code](https://code.visualstudio.com/) + Gleam extension.
- **Option two**: `gleam` CLI + Erlang/OTP.
- **Hard version**: Gleam 1.19.2 (verified here); Erlang/OTP 29 (erts 17.1, with `erl_nif.h`); LLVM `clang.exe` to build `lf_nif.dll` for the MSVC target.
- **Additional notes**:
  - **Extra libraries**: `gleam.toml` has zero external dependencies; Gleam has no C FFI of its own, so the binding is a pure Gleam API plus an Erlang NIF (`lf_nif.erl` / `lf_nif.c` / `lf_bridge.c`); needs the three LingoFuse runtime DLLs.
  - **Caveats**: blocking bridge calls are registered as `ERL_NIF_DIRTY_JOB_IO_BOUND` so they do not block normal schedulers; `gleam build` replaces the output directory, so `lf_nif.dll` lives in the temp build directory and is located through `LF_NIF_DIR`; mutable test cells use `lf_nif.erl`'s `cell_*` helpers (process dictionary, single-process use only); the C++ 32-thread load test asserts a success rate ≥ 85% (measured 88.2% here; stock C++ node baseline ~94%); artefacts stay under `lf\gleam` in the temp directory.
  - **Scripts**: `_lf_env.ps1` / `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`; tool lookup `-GleamPath` / `-ErlPath` / `-ClangPath` or `$env:LF_GLEAM` / `$env:LF_ERL` / `$env:LF_CLANG`.
- **Verify**: `gleam --version`; `.\test.ps1` (59/59 unit + 17/17 e2e + C++ / Pascal / Python 17/17 each + 22 Pascal-caller sums + C++ caller 1408/1597).
- **Download/docs**: [Gleam](https://gleam.run/getting-started/installing/), [Erlang/OTP](https://www.erlang.org/downloads), [Gleam binding README](gleam/README.md).

___

## 29. MoonBit

- **Option one**: [VS Code](https://code.visualstudio.com/) + MoonBit extension.
- **Option two**: `moon` CLI + MSVC toolchain (`moon build --target native` auto-detects it).
- **Hard version**: MoonBit `moon 0.1.20261207` + matching `core` (verified here); requires the MSVC linker; set `MOON_HOME` to the install root containing `bin`, `lib\core` and `include`, and add `bin` to `PATH`.
- **Additional notes**:
  - **Extra libraries**: no third-party packages; sources live in `moonbit/`, and the build script copies the project to the temp directory before running `moon build --target native`; runtime DLLs are copied into the build directory and the source tree never gets `_build`.
  - **Caveats**: MoonBit `String` is UTF-16, so `lf_mbt_stub.c` converts to/from UTF-8 with Win32 `WideCharToMultiByte` / `MultiByteToWideChar`; UIDs cross as 32-byte `Bytes`; events are copied into a heap snapshot by `lf_mbt_poll` which returns an Int64 pointer, and MoonBit frees it after reading fields; typed-read failures use the global `last_read_ok()` flag; FFI pointer parameters need `#borrow(...)` annotations; `moon.mod` replaces the old `moon.mod.json`, and the package manifest is `moon.pkg`; tool lookup `-MoonPath` / `$env:LF_MOON` / `PATH` / unpacked temp path / `$env:MOON_HOME\bin`.
  - **Scripts**: `_lf_env.ps1` / `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`; artefacts stay under `lf\moonbit` in the temp directory.
- **Verify**: `moon version`; `.\test.ps1` (60/60 unit + 17/17 e2e + C++ / Pascal / Python 17/17 each + 21 Pascal-caller sums + C++ caller 1490/1581 = 94.2%).
- **Download/docs**: [MoonBit install](https://www.moonbitlang.com/download/), [MoonBit binding README](moonbit/README.md).

___

## Appendix: general deployment checklist

- [ ] `LingoFuse64.dll` / `liblingofuse.so` / `liblingofuse.dylib` is on the search path.
- [ ] `z_ipc_64.dll`, `mimalloc64.dll`, `mimalloc-redirect.dll` in the same directory or on `PATH`.
- [ ] Java: `java.library.path`, `lingofuse.jar`, Jackson.
- [ ] C#: the library has no `Main`; the DLL is copied into bin.
- [ ] C++: `LF_LoadLibrary()` has been called; MSVC `/utf-8`.
- [ ] Go Service: `CGO_ENABLED=1`; Call: purego.
- [ ] Erlang: `priv/lingofuse_nif.dll` copied.
- [ ] Ruby: `lingofuse_ext.so` in `lib/`; `at_exit` order correct.
- [ ] Dart: `BridgeHost.start()` on the first line; `ABI_TARGET_APP` is `const`.
- [ ] Node/TS: `AsyncBridge` timers not `unref`ed; `shutdownInstance` called.
- [ ] Julia: `--threads=2`.
- [ ] R: `future::plan("sequential")`; `LINGOFUSE_RUNTIME`.
- [ ] Elixir: NIF built with clang; the second `:already_started` from `prepare_done` is not a failure; poll with `Framework.api?/2`.
- [ ] Nim: C backend is mingw-w64 gcc (not the gcc 2.95 shipped with FPC); `waitForApi` called.
- [ ] Visual Basic: APIs registered before `PrepareClient`; `LfFramework.[Call]` keeps its brackets.
- [ ] V: MSVC backend; `v.exe` found via `LF_V` / PATH; runtime path passed as argument or via `LF_RUNTIME`.
- [ ] Odin: LLVM `clang.exe` / `llvm-lib.exe` available; `LF_ODIN` locates `odin.exe`.
- [ ] Lean 4: Lean 4.37.1+ headers available; `LF_LEAN` locates `lean.exe`; use only the currently exposed App-call scope.
- [ ] Gleam: Erlang OTP 29 `erl_nif.h` available; `LF_GLEAM` / `LF_ERL` / `LF_CLANG` resolve; `LF_NIF_DIR` points at the build output.
- [ ] MoonBit: `MOON_HOME` contains `bin`, `lib\core`, `include`; `moon` and the MSVC toolchain work.
- [ ] PHP/browser/Delphi JSON: `bridge.py` / `bridge.exe` running; endpoint matching; CORS.
- [ ] No conflict on port 9898 or the IPC address; `Overlap_Connection` set as needed.
- [ ] Cleanup order: `ExitMainThread → FreeApp → Shutdown`; stop any dispatcher first.

---

**End of document**

## 30. LuaJIT

- **Option one**: VS Code + Lua extension; **Option two**: LuaJIT official package.
- **Hard version**: LuaJIT 2.1 (Lua 5.1 ABI, verified 2.1.19907 win64); needs `luajit.exe` and `lua51.dll`.
- **Extra libraries**: none; LuaJIT FFI loads `lf_bridge.dll`.
- **Build and test**: `pwsh -File ./build.ps1` builds `lf_bridge.dll`; `pwsh -File ./test.ps1` runs 59/59 in-process unit checks.
- **Caveats**: follow Lua 5.1 ABI (no Lua 5.4-only syntax); `LF_RUNTIME` overrides the runtime DLL location.
- **Download/docs**: [LuaJIT](https://luajit.org/), [lua/README.md](lua/README.md).

## 31. D

- **Option one**: VS Code + D extension; **Option two**: DMD official package.
- **Hard version**: DMD 2.114.0+; Windows uses `dmd` + `lld-link`, bridge built with MinGW gcc.
- **Extra libraries**: no third-party D packages; sources under `d/`.
- **Build and test**: `build.ps1` produces `lf_bridge.dll` and the test binary; `test.ps1` runs 59/59 unit checks.
- **Caveats**: keep callback objects alive; point `Binary/` or `LF_RUNTIME` to the runtime DLL.
- **Download/docs**: [D downloads](https://dlang.org/download.html), [d/README.md](d/README.md).

## 32. Perl

- **Option one**: VS Code + Perl extension; **Option two**: Strawberry Perl.
- **Hard version**: Strawberry Perl 5.40+ (verified 5.40.5.1), `FFI::Platypus`; runtime PATH includes both `perl\bin` and `perl\c\bin`.
- **Build and test**: `build.ps1` builds `lf_bridge.dll`; `test.ps1` runs 59/59 unit checks.
- **Caveats**: missing `perl\c\bin` causes `libffi-8__.dll` load failure; retain callback closures.
- **Download/docs**: [Strawberry Perl](https://strawberryperl.com/), [perl/README.md](perl/README.md).

## 33. F#

- **Option one**: VS Code + Ionide; **Option two**: Visual Studio 2022 / .NET SDK.
- **Hard version**: .NET 9 SDK including the F# compiler.
- **Build and test**: `build.ps1` builds `lf_bridge.dll` and the test project; `test.ps1` runs 59/59 unit checks.
- **Caveats**: store P/Invoke callback delegates in fields to prevent GC collection; `LF_RUNTIME` overrides the runtime DLL.
- **Download/docs**: [.NET downloads](https://dotnet.microsoft.com/download), [fsharp/README.md](fsharp/README.md).

## 34. Scala

- **Option one**: VS Code + Metals; **Option two**: IntelliJ IDEA.
- **Hard version**: Scala 3.10.1+, JDK 26 (verified `<JDK_HOME>`), JNA 5.17.0.
- **Build and test**: `build.ps1` builds `lf_bridge.dll` and Scala tests; `test.ps1` runs 59/59 unit checks.
- **Caveats**: classpath includes Scala 3 library and `jna-5.17.0.jar`; retain JNA `CallbackReference`s.
- **Download/docs**: [Scala 3](https://www.scala-lang.org/download/), [scala/README.md](scala/README.md).

## 35. Tcl

- **Option one**: VS Code + Tcl extension; **Option two**: Tcl 9 (tclsh91).
- **Hard version**: Tcl 9+ (verified Tcl 9.1); requires C extension build tools.
- **Build and test**: `build.ps1` produces `lf_bridge_tcl.dll`; `test.ps1` runs 59/59 unit checks.
- **Caveats**: use an absolute path with `load`; manage `Tcl_Obj` refcounts and UTF conversion at the extension boundary.
- **Download/docs**: [Tcl](https://www.tcl.tk/software/tcltk/download.html), [tcl/README.md](tcl/README.md).

## 36. Crystal

- **Option one**: VS Code + Crystal extension; **Option two**: Crystal official package.
- **Hard version**: Crystal 1.22+ (MSVC build), Visual Studio 2022 linker, MinGW-w64 gcc for the bridge.
- **Build and test**: `build.ps1` produces `lf_bridge.dll` / `lf_bridge.lib` and `test_unit.exe`; `test.ps1` runs 59/59 unit checks.
- **Caveats**: Crystal and bridge use different compiler outputs; retain Proc references for FFI callbacks.
- **Download/docs**: [Crystal](https://crystal-lang.org/install/), [crystal/README.md](crystal/README.md).

## 37. Haskell

- **Option one**: VS Code + Haskell extension; **Option two**: GHC 9.12.5.
- **Hard version**: GHC 9.12.5 (MinGW x86_64, verified `9.12.5-x86_64-unknown-mingw32-int_native`), MinGW-w64 gcc.
- **Build and test**: `build.ps1` produces `lf_bridge.dll` / `lf_bridge.lib` and `test_unit.exe`; `test.ps1` runs 59/59 unit checks.
- **Caveats**: retain callback `FunPtr`s with `StablePtr`; match GHC and gcc toolchains.
- **Download/docs**: [GHC](https://www.haskell.org/ghcup/), [haskell/README.md](haskell/README.md).

## 38. C3

- **Option one**: VS Code + C3 extension; **Option two**: c3c official package.
- **Hard version**: C3 0.8.7+, MinGW-w64 gcc.
- **Build and test**: `build.ps1` builds `lf_bridge.dll` and `test_unit.exe`; `test.ps1` runs 59/59 unit checks.
- **Caveats**: match C struct alignment and callback function pointer types explicitly; place the runtime DLL beside the executable or on `PATH`.
- **Download/docs**: [C3](https://c3-lang.org/), [c3/README.md](c3/README.md).

## 39. Cangjie

- **Option one**: VS Code + Cangjie extension; **Option two**: Cangjie SDK.
- **Hard version**: Cangjie SDK 1.2.1+; source the SDK `envsetup.ps1` to set `CANGJIE_HOME` and PATH; requires MinGW-w64 gcc.
- **Build and test**: `build.ps1` produces `lf_bridge.dll` / `lf_bridge.lib` and `test_unit.exe`; `test.ps1` runs 59/59 unit checks.
- **Caveats**: keep `foreign func` type mappings aligned with the bridge header; register and retain callbacks explicitly.
- **Download/docs**: [Cangjie SDK](https://cangjie-lang.cn/), [cangjie/README.md](cangjie/README.md).


