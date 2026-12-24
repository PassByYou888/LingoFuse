# LingoFuse 多语言部署指南（v3.0）

> English version: [LingoFuse_MultiLanguage_Deployment_Guide_v3.0_en.md](LingoFuse_MultiLanguage_Deployment_Guide_v3.0_en.md)


> **口径**：36 种一方绑定 = 36 种原生 FFI（PHP 不计入绑定：它的 FFI 绑定已删除，只作调用者经 bridge 接入）。浏览器 JavaScript、Delphi 走 HTTP/JSON + bridge。36 种原生绑定均已被 `code_decl_to_abi`、`code_decl_to_json_abi`、`code_decl_to_mcp` 三套生成器覆盖（ABI 36 目标 / 187 模板；JSON ABI 39 目标 + bridge / 40 注册 ID / 179 模板；MCP 36 目标）。  
>
> **2026-12-23 更新**：新增 V / Odin / Lean 4 / Gleam / MoonBit 五门已验证绑定（第 25–29 节）。
>
> **2026-12-24 更新**：新增 LuaJIT / D / Perl / F# / Scala / Tcl / Crystal / Haskell / C3 / Cangjie 十门已验证绑定（第 30–39 节）。

---

## 目录（点击跳转）

| # | 语言 | 方案一 | 方案二 | 硬性版本 | 跳转 |
|:---:|:---|:---|:---|:---|:---:|
| 1 | [Pascal](#1-pascal) | [Lazarus](https://www.lazarus-ide.org/) + [FPC](https://www.freepascal.org/download.var) | [Delphi / RAD Studio](https://www.embarcadero.com/products/delphi) | FPC 3.2.2+ / Delphi 10.4+ | [⬇️](#1-pascal) |
| 2 | [Python](#2-python) | [VS Code](https://code.visualstudio.com/) + [Pylance](https://marketplace.visualstudio.com/items?itemName=ms-python.vscode-pylance) | [PyCharm](https://www.jetbrains.com/pycharm/) | Python 3.8+ | [⬇️](#2-python) |
| 3 | [C++](#3-c) | [VS Code](https://code.visualstudio.com/) + [MinGW/MSYS2](https://www.msys2.org/) + [CMake](https://cmake.org/download/) | [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) / [CLion](https://www.jetbrains.com/clion/) | C++17 | [⬇️](#3-c) |
| 4 | [C#](#4-c) | [VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit) | [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) / [Rider](https://www.jetbrains.com/rider/) | .NET 6+ | [⬇️](#4-c) |
| 5 | [Rust](#5-rust) | [VS Code](https://code.visualstudio.com/) + [rust-analyzer](https://marketplace.visualstudio.com/items?itemName=rust-lang.rust-analyzer) | [CLion](https://www.jetbrains.com/clion/) / [RustRover](https://www.jetbrains.com/rust/) | edition 2021 | [⬇️](#5-rust) |
| 6 | [Go](#6-go) | [VS Code](https://code.visualstudio.com/) + [Go 插件](https://marketplace.visualstudio.com/items?itemName=golang.Go) | [GoLand](https://www.jetbrains.com/go/) | Go 1.21+ | [⬇️](#6-go) |
| 7 | [Java](#7-java) | [VS Code](https://code.visualstudio.com/) + [Java Pack](https://marketplace.visualstudio.com/items?itemName=vscjava.vscode-java-pack) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Eclipse](https://www.eclipse.org/downloads/) | **JDK 22+ / Maven 3.9+** | [⬇️](#7-java) |
| 8 | [Kotlin](#8-kotlin) | [VS Code](https://code.visualstudio.com/) + [Kotlin 插件](https://marketplace.visualstudio.com/items?itemName=fwcd.kotlin) | [IntelliJ IDEA](https://www.jetbrains.com/idea/)（内置 Kotlin） | **JDK 22+ / Kotlin 2.x（kotlinc）** | [⬇️](#8-kotlin) |
| 9 | [Node.js](#9-nodejs) | [VS Code](https://code.visualstudio.com/) | [WebStorm](https://www.jetbrains.com/webstorm/) | Node 18+ | [⬇️](#9-nodejs) |
| 10 | [TypeScript](#10-typescript) | [VS Code](https://code.visualstudio.com/)（内置 TS） | [WebStorm](https://www.jetbrains.com/webstorm/) | TS 5.6+ / Node 18+ | [⬇️](#10-typescript) |
| 11 | [Erlang](#11-erlang) | [VS Code](https://code.visualstudio.com/) + [Erlang 插件](https://marketplace.visualstudio.com/items?itemName=pguyot.erlang) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) + Erlang 插件 | OTP 27+ | [⬇️](#11-erlang) |
| 12 | [Julia](#12-julia) | [VS Code](https://code.visualstudio.com/) + [Julia 插件](https://marketplace.visualstudio.com/items?itemName=julialang.language-julia) | [Jupyter](https://jupyter.org/install) + IJulia | Julia 1.9+ | [⬇️](#12-julia) |
| 13 | [Zig](#13-zig) | [VS Code](https://code.visualstudio.com/) + [Zig Lang Support](https://marketplace.visualstudio.com/items?itemName=mitchellh.vscode-zig) | [Neovim](https://neovim.io/) + [ZLS](https://github.com/zigtools/zls) | **Zig 0.17.0（严格）** | [⬇️](#13-zig) |
| 14 | [Swift](#14-swift) | [VS Code](https://code.visualstudio.com/) + [Swift 插件](https://marketplace.visualstudio.com/items?itemName=swiftlang.swift-vscode) | [Xcode](https://developer.apple.com/xcode/)（仅 macOS） | Swift 5.9+ | [⬇️](#14-swift) |
| 15 | [Ruby](#15-ruby) | [VS Code](https://code.visualstudio.com/) + [Ruby LSP](https://marketplace.visualstudio.com/items?itemName=Shopify.ruby-lsp) | [RubyMine](https://www.jetbrains.com/ruby/) | Ruby 4.0+ | [⬇️](#15-ruby) |
| 16 | [Fortran](#16-fortran) | [VS Code](https://code.visualstudio.com/) + [Modern Fortran](https://marketplace.visualstudio.com/items?itemName=fortran-lang.linter-gfortran) + [fortls](https://pypi.org/project/fortls/) | [Code::Blocks](https://www.codeblocks.org/) / [Simply Fortran](https://simplyfortran.com/) | Fortran 2008 + C++17 | [⬇️](#16-fortran) |
| 17 | [Dart](#17-dart) | [VS Code](https://code.visualstudio.com/) + [Dart 插件](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code) | [IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Android Studio](https://developer.android.com/studio) | Dart 3.0+ | [⬇️](#17-dart) |
| 18 | [R](#18-r) | [RStudio](https://posit.co/download/rstudio-desktop/) | [VS Code](https://code.visualstudio.com/) + [R 扩展](https://marketplace.visualstudio.com/items?itemName=REditorSupport.r) | R 4.0+ / Rtools45 | [⬇️](#18-r) |
| 19 | [PHP](#19-php) | `bridge.py` HTTP 网关 | `bridge.exe` HTTP 网关 | PHP + curl | [⬇️](#19-php) |
| 20 | [浏览器 JavaScript](#20-浏览器-javascript) | `bridge.py` + Fetch | `code_decl_to_json_abi` 生成 JS | 现代浏览器 | [⬇️](#20-浏览器-javascript) |
| 21 | [Delphi](#21-delphi) | RAD Studio 原生 Pascal | `code_decl_to_json_abi` Delphi Call | Delphi 10.4+ | [⬇️](#21-delphi) |
| 22 | [Elixir](#22-elixir) | [VS Code](https://code.visualstudio.com/) + [ElixirLS](https://marketplace.visualstudio.com/items?itemName=JakeBecker.elixir-ls) | `iex` / `mix` | Elixir 1.20+ / OTP 29 + clang | [⬇️](#22-elixir) |
| 23 | [Nim](#23-nim) | [VS Code](https://code.visualstudio.com/) + [Nim 插件](https://marketplace.visualstudio.com/items?itemName=nimlang.nimlang) | 任意编辑器 + `nim c` | Nim 2.0+ + mingw-w64 gcc | [⬇️](#23-nim) |
| 24 | [Visual Basic (.NET)](#24-visual-basic-net) | [VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit)（含 VB 支持） | [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) | .NET SDK 9.0+ | [⬇️](#24-visual-basic-net) |
| 25 | [V](#25-v) | [VS Code](https://code.visualstudio.com/) + V 插件 | `v` CLI + MSVC | V 0.5.x（实测 0.5.3） | [⬇️](#25-v) |
| 26 | [Odin](#26-odin) | [VS Code](https://code.visualstudio.com/) + Odin 插件 | `odin` CLI + MSVC linker | Odin dev-2026-12+ | [⬇️](#26-odin) |
| 27 | [Lean 4](#27-lean-4) | [VS Code](https://code.visualstudio.com/) + Lean 4 插件 | `lean` / `leanc` CLI | Lean 4.37.1+ | [⬇️](#27-lean-4) |
| 28 | [Gleam](#28-gleam) | [VS Code](https://code.visualstudio.com/) + Gleam 插件 | `gleam` CLI + Erlang/OTP | Gleam 1.19.2+ / OTP 29 | [⬇️](#28-gleam) |
| 29 | [MoonBit](#29-moonbit) | [VS Code](https://code.visualstudio.com/) + MoonBit 插件 | `moon` CLI + MSVC | moon 0.1.20261207+ / core | [⬇️](#29-moonbit) |
| 30 | [LuaJIT](#30-luajit) | [VS Code](https://code.visualstudio.com/) + Lua 插件 | LuaJIT 官方包 | LuaJIT 2.1（Lua 5.1 ABI） | [⬇️](#30-luajit) |
| 31 | [D](#31-d) | [VS Code](https://code.visualstudio.com/) + D 插件 | DMD 官方包 | DMD 2.114.0+ | [⬇️](#31-d) |
| 32 | [Perl](#32-perl) | [VS Code](https://code.visualstudio.com/) + Perl 插件 | Strawberry Perl | Perl 5.40+ / FFI::Platypus | [⬇️](#32-perl) |
| 33 | [F#](#33-f) | [VS Code](https://code.visualstudio.com/) + Ionide | Visual Studio 2022 | .NET 9 SDK | [⬇️](#33-f) |
| 34 | [Scala](#34-scala) | [VS Code](https://code.visualstudio.com/) + Metals | IntelliJ IDEA | Scala 3.10.1+ / JDK 26 / JNA 5.17.0 | [⬇️](#34-scala) |
| 35 | [Tcl](#35-tcl) | [VS Code](https://code.visualstudio.com/) + Tcl 插件 | tclsh 9 | Tcl 9+ | [⬇️](#35-tcl) |
| 36 | [Crystal](#36-crystal) | [VS Code](https://code.visualstudio.com/) + Crystal 插件 | Crystal 官方包 | Crystal 1.22+（MSVC）+ MinGW gcc | [⬇️](#36-crystal) |
| 37 | [Haskell](#37-haskell) | [VS Code](https://code.visualstudio.com/) + Haskell 插件 | GHC 9.12.5 | GHC 9.12.5（MinGW x86_64） | [⬇️](#37-haskell) |
| 38 | [C3](#38-c3) | [VS Code](https://code.visualstudio.com/) + C3 插件 | c3c 官方包 | C3 0.8.7+ + MinGW gcc | [⬇️](#38-c3) |
| 39 | [Cangjie](#39-cangjie) | [VS Code](https://code.visualstudio.com/) + 仓颉插件 | 仓颉 SDK | Cangjie SDK 1.2.1+ | [⬇️](#39-cangjie) |

---

## 当前检查机环境基线

| 语言 | 工具 | 检查结果 | 跳转 |
|---|---|---|---|
| Pascal | fpc | 3.2.2 OK | [Pascal](#1-pascal) |
| Python | python | 3.14.7 OK | [Python](#2-python) |
| C++ | gcc / g++ / cmake | 16.1.0 / 16.1.0 / 3.31.2 OK | [C++](#3-c) |
| C# | dotnet | 9.0.316 OK | [C#](#4-c) |
| Rust | cargo / rustc | 1.97.1 / 1.97.1 OK | [Rust](#5-rust) |
| Go | go | 1.25.0 windows/amd64 OK | [Go](#6-go) |
| Java | java / mvn | OK（含 Windows 多处理器组警告） | [Java](#7-java) |
| Kotlin | java / kotlinc | 26.0.2 / 2.4.21 OK | [Kotlin](#8-kotlin) |
| Node.js | node / npm | v24.21.0 / 11.19.0 OK | [Node.js](#9-nodejs) |
| TypeScript/http_ts | node / npm | v24.21.0 / 11.19.0 OK | [TypeScript](#10-typescript) |
| Erlang | erl / erlc / escript | erl 29 OK；erlc 无版本输出；escript Missing filename 属正常 | [Erlang](#11-erlang) |
| Julia | julia | 1.13.1 OK | [Julia](#12-julia) |
| Zig | zig | 0.17.0 OK | [Zig](#13-zig) |
| Swift | swift | 6.4 OK | [Swift](#14-swift) |
| Ruby | ruby | 4.0.7 x64-mingw-ucrt OK | [Ruby](#15-ruby) |
| Fortran | gfortran | 16.1.0 OK | [Fortran](#16-fortran) |
| Dart | dart | 3.6.2 OK | [Dart](#17-dart) |
| R | Rscript | 4.6.1 OK | [R](#18-r) |
| Elixir | elixir / erl | 1.20.5 / OTP 29（erts-17.1）OK | [Elixir](#22-elixir) |
| Nim | nim | 2.2.6 windows/amd64 OK | [Nim](#23-nim) |
| Visual Basic (.NET) | dotnet | 9.0.321 OK | [Visual Basic (.NET)](#24-visual-basic-net) |
| V | v | 0.5.3 验证通过（本轮临时工具链已清理） | [V](#25-v) |
| Odin | odin | dev-2026-12-nightly 验证通过（本轮临时工具链已清理） | [Odin](#26-odin) |
| Lean 4 | lean / leanc | 4.37.1 验证通过（本轮临时工具链已清理） | [Lean 4](#27-lean-4) |
| Gleam | gleam / erl | 1.19.2 / OTP 29 验证通过（本轮临时工具链已清理） | [Gleam](#28-gleam) |
| MoonBit | moon | 0.1.20261207 + core 验证通过（本轮临时工具链已清理） | [MoonBit](#29-moonbit) |
| LuaJIT | luajit | 2.1.19907 + lua51.dll 验证通过 | [LuaJIT](#30-luajit) |
| D | dmd / lld-link | DMD 2.114.0 验证通过 | [D](#31-d) |
| Perl | perl / FFI::Platypus | Strawberry Perl 5.40.5.1 验证通过 | [Perl](#32-perl) |
| F# | dotnet / fsi | .NET 9 验证通过 | [F#](#33-f) |
| Scala | scala / java | Scala 3.10.1 / JDK 26 / JNA 5.17.0 验证通过 | [Scala](#34-scala) |
| Tcl | tclsh91 | Tcl 9.1 验证通过 | [Tcl](#35-tcl) |
| Crystal | crystal / MSVC | Crystal 1.22+（MSVC）验证通过 | [Crystal](#36-crystal) |
| Haskell | ghc | GHC 9.12.5（MinGW x86_64）验证通过 | [Haskell](#37-haskell) |
| C3 | c3c / gcc | C3 0.8.7 验证通过 | [C3](#38-c3) |
| Cangjie | cjc / envsetup | Cangjie SDK 1.2.1 验证通过 | [Cangjie](#39-cangjie) |

> PHP、浏览器 JavaScript、Delphi JSON Call、`bridge.py` 运行状态不在该脚本检查范围内，需单独验证。PHP 8.5.11（ZTS）已在本机确认可执行，但它只作调用者。

---

## 1. Pascal

- **方案一**：[Lazarus](https://www.lazarus-ide.org/) + [Free Pascal](https://www.freepascal.org/download.var)。
- **方案二**：[Delphi / RAD Studio](https://www.embarcadero.com/products/delphi)。
- **硬性版本**：FPC 3.2.2+ 或 Delphi 10.4+。当前 `fpc 3.2.2` 通过。
- **附加说明**：
  - **额外库**：无第三方库；依赖 RTL `SysUtils`、`Classes`、`SyncObjs`。
  - **注意事项**：回调必须 `cdecl`；跨编译器保留 `{$IFDEF FPC}`；Delphi 保存 `.pas` 建议 UTF-8 with BOM；`LF_LocalCall` / `LF_LocalNotify` 不注入发送方身份，需要身份用 `LF_Call` 命中本地短路。
- **验证**：`fpc -iV`。
- **下载/文档**：[Free Pascal](https://www.freepascal.org/download.var)、[Lazarus](https://www.lazarus-ide.org/)、[Delphi](https://www.embarcadero.com/products/delphi)。

___

## 2. Python

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Pylance](https://marketplace.visualstudio.com/items?itemName=ms-python.vscode-pylance)。
- **方案二**：[PyCharm](https://www.jetbrains.com/pycharm/)。
- **硬性版本**：Python 3.8+。当前 `Python 3.14.7` 通过。
- **附加说明**：
  - **额外库**：仓库 `py/` 下 `pip install -e .`；`bridge.py` 依赖见 `py/requirements.txt`。PyPI 名称在不同文档中有 `py-lingofuse` / `lingofuse` 两种说法，部署建议优先用本地 editable 避免歧义。
  - **注意事项**：同步族 handle 归调用者；异步族归框架，回调返回后立即释放；异步回调内完成所有操作，禁止跨线程保留裸 handle；`_Aio` 在 `asyncio.run()` 内 await；`_Async` 返回 `CallFuture`；回调需 `@server.expose` 或显式 `CFUNCTYPE`。
- **验证**：`python --version`；`python -c "import lingofuse"`。
- **下载/文档**：[Python Windows](https://www.python.org/downloads/windows/)、[VS Code](https://code.visualstudio.com/)、[PyCharm](https://www.jetbrains.com/pycharm/)。

___

## 3. C++

- **方案一**：[VS Code](https://code.visualstudio.com/) + [MSYS2/MinGW-w64](https://www.msys2.org/) + [CMake](https://cmake.org/download/)。
- **方案二**：[Visual Studio 2022 Community](https://visualstudio.microsoft.com/vs/community/) / [CLion](https://www.jetbrains.com/clion/)。
- **硬性版本**：C++17。当前 `gcc/g++ 16.1.0`、`cmake 3.31.2` 通过。
- **附加说明**：
  - **额外库**：标准库 + `LingoFuse.hpp` / `lf_io.hpp` / `LingoFuse.c`；无第三方。
  - **注意事项**：必须先调用 `LF_LoadLibrary()` 并检查返回 1；MSVC 必须 `/utf-8`；CMake 必须 `project(name C CXX)`，否则 `Cannot determine link language`；异步回调内拷贝数据，不要 `dispose` 异步 `Result_`；运行时 DLL 手动放 exe 旁或 `PATH`。
- **验证**：`g++ --version`、`cmake --version`。
- **下载/文档**：[MSYS2](https://www.msys2.org/)、[CMake](https://cmake.org/download/)、[VS 2022](https://visualstudio.microsoft.com/vs/community/)、[CLion](https://www.jetbrains.com/clion/)。

___

## 4. C#

- **方案一**：[VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit)。
- **方案二**：[Visual Studio 2022 Community](https://visualstudio.microsoft.com/vs/community/) / [Rider](https://www.jetbrains.com/rider/)。
- **硬性版本**：.NET 6+。当前 `dotnet 9.0.316` 通过。
- **附加说明**：
  - **额外库**：`LingoFuse` C# 项目引用或 NuGet；无第三方。
  - **注意事项**：**生成的库必须没有 `Main`**，否则 `CS0017`；异步回调用 `TaskCompletionSource` + `RunContinuationsAsynchronously`；`DllImportResolver` 自动选平台库，DLL 复制到 bin；`using` 块外不要保留 `DataHandle` 引用。
- **验证**：`dotnet --version`。
- **下载/文档**：[.NET SDK](https://dotnet.microsoft.com/download)、[C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit)、[Rider](https://www.jetbrains.com/rider/)。

___

## 5. Rust

- **方案一**：[VS Code](https://code.visualstudio.com/) + [rust-analyzer](https://marketplace.visualstudio.com/items?itemName=rust-lang.rust-analyzer)。
- **方案二**：[CLion](https://www.jetbrains.com/clion/) / [RustRover](https://www.jetbrains.com/rust/)。
- **硬性版本**：Rust edition 2021。当前 `cargo/rustc 1.97.1` 通过。
- **附加说明**：
  - **额外库**：`lingofuse` crate，通过 `Cargo.toml` 的 `path` 或 `git` 依赖。
  - **注意事项**：panic 必须 `catch_unwind`，用户回调也不建议 panic；异步签名 `FnOnce(Result<T, Error>) + Send + 'static`；`ABI_TARGET_APP` / `ABI_TIMEOUT` 是原子量；运行时 DLL 放 exe 旁或 `PATH`。
- **验证**：`cargo --version`、`rustc --version`。
- **下载/文档**：[rustup](https://rustup.rs/)、[rust-analyzer](https://marketplace.visualstudio.com/items?itemName=rust-lang.rust-analyzer)、[RustRover](https://www.jetbrains.com/rust/)。

___

## 6. Go

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Go 插件](https://marketplace.visualstudio.com/items?itemName=golang.Go)。
- **方案二**：[GoLand](https://www.jetbrains.com/go/)。
- **硬性版本**：Go 1.21+。当前 `go 1.25.0 windows/amd64` 通过。
- **附加说明**：
  - **额外库**：`github.com/PassByYou888/LingoFuse/go/lingofuse`；`go.mod` 用 `replace` 指向本地模块。
  - **注意事项**：Call 侧 `purego` 无 cgo；**Service 侧必须 `CGO_ENABLED=1`**；`sys.LoadLibrary()` 必须先调用；`param.Close()` 用 `defer`，确保异步回调结束后再释放；首次打开 Go 文件按提示 Install All 安装 `gopls` / `dlv` / `gofmt`。
- **验证**：`go version`。
- **下载/文档**：[Go SDK](https://go.dev/dl/)、[Go 插件](https://marketplace.visualstudio.com/items?itemName=golang.Go)、[GoLand](https://www.jetbrains.com/go/)。

___

## 7. Java

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Extension Pack for Java](https://marketplace.visualstudio.com/items?itemName=vscjava.vscode-java-pack)。
- **方案二**：[IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Eclipse](https://www.eclipse.org/downloads/)。
- **硬性版本**：**JDK 22+，Maven 3.9+**。当前 `java` / `mvn` 通过，但带 Windows 多处理器组警告，可忽略。
- **附加说明**：
  - **额外库**：`jackson-databind 2.17.0`；LingoFuse Java jar 可通过 `<systemPath>` 引用。
  - **注意事项**：JDK 21 及以下不可用；`LibraryLoader.selectPlatformFileName()` 必须先调用；`-Djava.library.path` 指向原生库；`AsyncBridge.shutdownInstance()` 退出前必须调用；system scope jar 打包需 shade/assembly 手动包含；低于 22 报 `release version 22 not supported`。
- **验证**：
  ```powershell
  (& java -XshowSettings:properties -version 2>&1 | Out-String) -split "`n" | Select-String 'java\.version'
  (& mvn -v 2>&1 | Out-String) -split "`n" | Select-String 'Apache Maven'
  ```
- **下载/文档**：[JDK 22 Oracle](https://download.oracle.com/java/22/latest/jdk-22_windows-x64_bin.msi)、[Adoptium](https://adoptium.net/)、[Maven](https://maven.apache.org/download.cgi)、[Java Pack](https://marketplace.visualstudio.com/items?itemName=vscjava.vscode-java-pack)。

___

## 8. Kotlin

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Kotlin 插件](https://marketplace.visualstudio.com/items?itemName=fwcd.kotlin)。
- **方案二**：[IntelliJ IDEA](https://www.jetbrains.com/idea/)（内置 Kotlin）+ 命令行 `kotlinc`。
- **硬性版本**：**JDK 22+（FFM 正式版）/ Kotlin 2.x**。JDK 21 的 FFM 还是 preview，不能用。

```powershell
.\check_env.ps1                       # java 版本 / native access / kotlinc / DLL / 产物目录可写
.\build.ps1 -Clean -WithTests         # 编译主模块与测试
.\test.ps1 -Transport both            # 11 个套件 + EchoDemo；远程套件在 IPC 与 TCP 上各跑一轮
```

- `kotlinc` 定位顺序：`-Kotlinc` 参数 → `KOTLIN_HOME` → `PATH`；`java`：`JAVA_HOME` → `PATH`。
- 运行必须加 `--enable-native-access=ALL-UNNAMED`；`check_env.ps1` 会显式验证 JVM 是否接受该开关。
- 产物全部落在 `<temp>\lingofuse\kotlinc\temp`（可由 `-TempRoot` 或 `LINGOFUSE_KOTLIN_TEMP` 覆盖），收尾用 `clean.ps1` 清空并自校验。
- 无 Gradle / Maven / JUnit：测试是自建 harness，输出与其它语言一致的 JSONL。
## 9. Node.js

- **方案一**：[VS Code](https://code.visualstudio.com/)。
- **方案二**：[WebStorm](https://www.jetbrains.com/webstorm/)。
- **硬性版本**：Node.js 18+。当前 `node v24.21.0`、`npm 11.19.0` 通过。
- **附加说明**：
  - **额外库**：`lingofuse-js`、`koffi`。
  - **注意事项**：`LF_Async_Call` 的 `data` 指针必须非 null（`op.dataPtr`）；`AsyncBridge` 的 timer **不能 `unref`**；`param` 必须在 promise settle 之后 dispose；`AsyncBridge.shutdownInstance()` 退出前必须调用；运行时 DLL 放项目根或 `PATH`。
- **验证**：`node -v`、`npm -v`。
- **下载/文档**：[Node.js](https://nodejs.org/)、[WebStorm](https://www.jetbrains.com/webstorm/)。

___

## 10. TypeScript

- **方案一**：[VS Code](https://code.visualstudio.com/)（内置 TS）。
- **方案二**：[WebStorm](https://www.jetbrains.com/webstorm/)。
- **硬性版本**：TypeScript 5.6+ / Node 18+。当前 `node v24.21.0`、`npm 11.19.0`，`http_ts` 检查通过。
- **附加说明**：
  - **额外库**：`lingofuse-ts`、`koffi`。
  - **注意事项**：`lingofuse-ts/package.json` 的 `exports` 必须加 `./dist/` 前缀；`tsconfig.json` 建议 `"module":"commonjs"`、`"esModuleInterop":true`；`CallPromise<T>` 只实现 `PromiseLike<T>`，`_race` 用 `PromiseLike<T>` 兜底；`tsc --noEmit` 零错误是硬要求。
- **验证**：`npx tsc --noEmit`。
- **下载/文档**：[Node.js](https://nodejs.org/)、[TypeScript](https://www.typescriptlang.org/download)、[WebStorm](https://www.jetbrains.com/webstorm/)。

___

## 11. Erlang

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Erlang 插件](https://marketplace.visualstudio.com/items?itemName=pguyot.erlang)。
- **方案二**：[IntelliJ IDEA Ultimate](https://www.jetbrains.com/idea/) + Erlang 插件。
- **硬性版本**：OTP 27+。当前 `erl 29` 通过；`erlc` 无版本输出、`escript: Missing filename` 属检查脚本正常现象。
- **附加说明**：
  - **额外库**：`lingofuse.beam`、`priv/lingofuse_nif.dll`、[rebar3](https://www.rebar3.org/)。
  - **注意事项**：ABI 层必须二进制 wire，禁止 JSON；NIF 层不 strip `#0`；Service main loop 必须处理 16 种消息形态：`lf_call` / `lf_p2p_call` / `lf_notify` / `lf_p2p_notify` × 有/无 `Identity` × 具体/通用；`lingofuse:reply/2` 只能调用一次，用 `_ =`；`Wait_Connection_ReadyOk=False` 时 SelfClient Link/上报异步，测试需 `sleep(15000)` 量级；NIF 崩溃会拖垮 BEAM。
- **验证**：
  ```powershell
  erl -eval "io:format(\"~s~n\",[erlang:system_info(otp_release)]),halt()." -noshell
  ```
- **下载/文档**：[Erlang/OTP](https://www.erlang.org/downloads)、[rebar3](https://www.rebar3.org/)、[Erlang 插件](https://marketplace.visualstudio.com/items?itemName=pguyot.erlang)。

___

## 12. Julia

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Julia 插件](https://marketplace.visualstudio.com/items?itemName=julialang.language-julia)。
- **方案二**：[Jupyter](https://jupyter.org/install) + IJulia。
- **硬性版本**：Julia 1.9+，**必须 `--threads=2`**。当前 `julia 1.13.1` 通过。
- **附加说明**：
  - **额外库**：`LingoFuse.jl`，`Pkg.develop(path="…")`。
  - **注意事项**：单线程会死锁；回调 consumer 不能落 main 线程；`@threadcall` 并发受 libuv 线程池约束，默认 4，可用 `UV_THREADPOOL_SIZE` 提升；`Project.toml` 不要手动改 UUID；Linux/macOS/Apple Silicon 尚未验证。
- **验证**：`julia --version`；运行时 `julia --threads=2`。
- **下载/文档**：[Julia](https://julialang.org/downloads/)、[Julia 插件](https://marketplace.visualstudio.com/items?itemName=julialang.language-julia)、[Jupyter](https://jupyter.org/install)。

___

## 13. Zig

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Zig Language Support](https://marketplace.visualstudio.com/items?itemName=mitchellh.vscode-zig) + [ZLS](https://github.com/zigtools/zls)。
- **方案二**：[Neovim](https://neovim.io/) + [nvim-lspconfig](https://github.com/neovim/nvim-lspconfig) 指向 `zls.exe`。
- **硬性版本**：**Zig 0.17.0（严格锁定）**。当前 `zig 0.17.0` 通过。
- **附加说明**：
  - **额外库**：`lingofuse` 模块、`c/lf_json.cpp`；无第三方。
  - **注意事项**：`build.zig.zon` 的 `minimum_zig_version = "0.17.0"`，0.16 / 0.18 不可编译；fingerprint 错误时 setup 脚本解析 `use this value: 0x…` 回填，最多重试 3 次；`[]const u8` 与 `[]u8` 语义不同，字符串参数用 `[]const u8`；Linux/macOS/32 位待测。
- **验证**：`zig version`。
- **下载/文档**：[Zig](https://ziglang.org/download/)、[ZLS](https://github.com/zigtools/zls)、[Zig VS Code 插件](https://marketplace.visualstudio.com/items?itemName=mitchellh.vscode-zig)。

___

## 14. Swift

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Swift 插件](https://marketplace.visualstudio.com/items?itemName=swiftlang.swift-vscode)。
- **方案二**：[Xcode](https://developer.apple.com/xcode/)（仅 macOS）。
- **硬性版本**：Swift 5.9+，推荐 6.4。当前 `Swift 6.4` 通过。
- **附加说明**：
  - **额外库**：`LingoFuse` Swift Package、`CLingoFuse`。
  - **注意事项**：Windows 必须先装 [Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/) “使用 C++ 的桌面开发”工作负载；SPM `.package(path:)` 的 identity 是路径最后一段小写，不是 `Package.swift` 的 `name`；Swift 6.4 `#NoUsage` 诊断可能误报 unused；macOS/Linux 部署路径尚未实测。
- **验证**：`swift --version`。
- **下载/文档**：[Swift Windows](https://www.swift.org/install/windows/)、[Swift 插件](https://marketplace.visualstudio.com/items?itemName=swiftlang.swift-vscode)、[Xcode](https://developer.apple.com/xcode/)。

___

## 15. Ruby

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Ruby LSP](https://marketplace.visualstudio.com/items?itemName=Shopify.ruby-lsp)。
- **方案二**：[RubyMine](https://www.jetbrains.com/ruby/)。
- **硬性版本**：Ruby 4.0+（x64-mingw-ucrt）。当前 `ruby 4.0.7 x64-mingw-ucrt` 通过。
- **附加说明**：
  - **额外库**：`lingofuse` gem、`lingofuse_ext.so`；[RubyInstaller](https://rubyinstaller.org/) + DevKit/MSYS2 base；`gem install ruby-lsp`。
  - **注意事项**：`setup_ruby_tests.ps1 -RubyLibDir` 指向 `lib/` 目录；`at_exit` 顺序：`NativeBridge.stop` → `exit_main_thread` → `shutdown` → `Native.free_library`；`HTTP_CALL_BASE_URL` 只读，用 `Module.base_url = ...`；进程不退出用 `exit!`；异常退出可能导致 DLL 卸载后 dispatcher 线程访问冲突。
- **验证**：`ruby -v`。
- **下载/文档**：[RubyInstaller](https://rubyinstaller.org/)、[Ruby LSP](https://marketplace.visualstudio.com/items?itemName=Shopify.ruby-lsp)、[RubyMine](https://www.jetbrains.com/ruby/)。

___

## 16. Fortran

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Modern Fortran](https://marketplace.visualstudio.com/items?itemName=fortran-lang.linter-gfortran) + [fortls](https://pypi.org/project/fortls/)。
- **方案二**：[Code::Blocks](https://www.codeblocks.org/) / [Simply Fortran](https://simplyfortran.com/)。
- **硬性版本**：Fortran 2008 + C++17；C++ 与 Fortran 编译器必须同源。当前 `gfortran 16.1.0` 通过。
- **附加说明**：
  - **额外库**：`iso_c_binding`、`lf_fortran_mod`、`lf_fortran.cpp`、`LingoFuse.c/.h/.hpp`；通过 [MSYS2](https://www.msys2.org/) 安装 `mingw-w64-x86_64-gcc-fortran`。
  - **注意事项**：编译顺序 `LingoFuse.c`（gcc）→ `lf_fortran.cpp`（g++）→ `lf_fortran_mod.f90`（gfortran）；无 async 支持；`internal_call_<api>` 是 stub 返回零值；回调命名 `<api>_callback`，不是 `callback_<api>`；Linux/macOS 理论可行未实测。
- **验证**：`gfortran --version`。
- **下载/文档**：[MSYS2](https://www.msys2.org/)、[Modern Fortran](https://marketplace.visualstudio.com/items?itemName=fortran-lang.linter-gfortran)、[fortls](https://pypi.org/project/fortls/)、[Code::Blocks](https://www.codeblocks.org/)。

___

## 17. Dart

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Dart 插件](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code)。
- **方案二**：[IntelliJ IDEA](https://www.jetbrains.com/idea/) / [Android Studio](https://developer.android.com/studio) + Dart 插件。
- **硬性版本**：Dart 3.0+。当前 `Dart 3.6.2` 通过。
- **附加说明**：
  - **额外库**：`lingofuse` Dart 包、`lf_dart_bridge.dll`；先 `dart pub get`。
  - **注意事项**：`BridgeHost.start()` 必须是 `main()` 第一行；`ABI_TARGET_APP` 必须 `const`，否则 `Isolate.run` 重新执行顶层代码时值不一致；Flutter Web 不可用；移动端建议 Call 经 bridge，Service 部署服务器；`dart analyze` 可能报 `non_constant_identifier_names`，生成文件头已加 `// ignore_for_file:`。
- **验证**：`dart --version`。
- **下载/文档**：[Dart SDK](https://dart.dev/get-dart/archive)、[Dart 插件](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code)、[Android Studio](https://developer.android.com/studio)。

___

## 18. R

- **方案一**：[RStudio](https://posit.co/download/rstudio-desktop/)。
- **方案二**：[VS Code](https://code.visualstudio.com/) + [R 扩展](https://marketplace.visualstudio.com/items?itemName=REditorSupport.r)。
- **硬性版本**：R 4.0+ / Rtools45。当前 `Rscript 4.6.1` 通过。
- **附加说明**：
  - **额外库**：`lingofuse` R 包；`bit64` 可选（int64/uint64 必需）；Rtools 可选（编译含 C/C++ 的 R 包时）。
  - **注意事项**：`LF_Call` 不可重入，单进程自测用 `lf_local_call`；`*_async` 必须 `future::plan("sequential")`，`multisession` / `multicore` 会 fork 导致运行时未初始化；停止服务推荐写 `service.exit` 哨兵文件，不用 Ctrl+C；受外部二进制依赖限制，无法提交 CRAN；设置 `LINGOFUSE_RUNTIME`。
- **验证**：`Rscript --version` 或 `R --version`。
- **下载/文档**：[R Windows](https://cran.r-project.org/bin/windows/base/)、[RStudio](https://posit.co/download/rstudio-desktop/)、[R 扩展](https://marketplace.visualstudio.com/items?itemName=REditorSupport.r)。

___

## 19. PHP

- **方案一**：`bridge.py` HTTP 网关。
- **方案二**：`bridge.exe` HTTP 网关。
- **硬性版本**：PHP 8.x + `curl` 扩展或 `allow_url_fopen=On`；`bridge.py` / `bridge.exe` 必须运行。本机实测 PHP 8.5.11（ZTS x64）。
- **附加说明**：
  - **额外库**：无。PHP 侧只写 HTTP + `json_encode` / `json_decode`，不需要任何 LingoFuse 原生库，也不需要 `lingofuse.php`（仓库已不含 PHP FFI 绑定，只保留 [php/readme.md](php/readme.md) 的状态说明）。
  - **注意事项**：PHP **只能作为 Call**，无 Service 侧能力——php-src 不允许从非主线程进入 FFI 回调（Issue #9214 / PR #12823），因此 `register_call` 这条路对 PHP 关闭；endpoint 必须与 bridge/服务一致；bridge 未运行则所有 Call 报网络错误。
- **示例**（仓库内唯一的 PHP 客户端示例：[py/cross/php/php_cross_client.php](py/cross/php/php_cross_client.php)）：
  ```php
  $ch = curl_init('http://127.0.0.1:8081/cross_bridge/add');
  curl_setopt($ch, CURLOPT_POST, true);
  curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode([10, 20]));
  curl_setopt($ch, CURLOPT_HTTPHEADER, ['Content-Type: application/json']);
  curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
  $data = json_decode(curl_exec($ch), true);   // {"code":0,"result":30}
  ```
- **验证**：`php -v`；启动 bridge 后执行 PHP 调用；`curl` 直连 `http://127.0.0.1:8081/<app>/<api>`。
- **下载/文档**：[PHP](https://www.php.net/downloads)、[Bridge_User_Guide.md](py/lingofuse/Bridge_User_Guide.md)、[php/readme.md](php/readme.md)。

___

## 20. 浏览器 JavaScript

- **方案一**：`bridge.py` + [Fetch API](https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API)。
- **方案二**：`code_decl_to_json_abi` 生成浏览器 JS Call 产物。
- **硬性版本**：现代浏览器；bridge 运行；CORS 配置。
- **附加说明**：
  - **额外库**：无原生库；需要 `bridge.py` / `bridge.exe`。
  - **注意事项**：浏览器不能原生 FFI；`file://` 下 fetch 受限，用 `python3 -m http.server` 提供页面；CORS 需 bridge 加 `--cors '*'`；`int64` 在 JS `Number` 丢精度，服务侧返回字符串；bridge 预检查缓存问题可 `--no-precheck`；`code=-3` / `-4` 查 bridge 版本/协议；浏览器端无 Service。
- **验证**：浏览器 Console fetch bridge URL；检查响应 `{"code":0,...}`。
- **下载/文档**：[Fetch API](https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API)、[Bridge_User_Guide.md](py/lingofuse/Bridge_User_Guide.md)。

___

## 21. Delphi

- **方案一**：[RAD Studio](https://www.embarcadero.com/products/delphi) 原生 Pascal 绑定。
- **方案二**：`code_decl_to_json_abi` 生成 Delphi Call，经 `bridge.py` / `bridge.exe`。
- **硬性版本**：Delphi 10.4+。
- **附加说明**：
  - **额外库**：原生方案同 Pascal；JSON 方案需 `bridge.py` / `bridge.exe` 与生成 Delphi Call 单元。
  - **注意事项**：原生 Pascal 方案按 [Pascal](#1-pascal) 部署；`code_decl_to_json_abi` 的 Delphi 产物是 **Call**，不是 Service；不要把“Delphi 专用 JSON 产物”误当 Service；endpoint 必须与 bridge 一致。
- **验证**：RAD Studio 编译运行；JSON 方案先启动 bridge 再运行 Delphi Call。
- **下载/文档**：[Delphi / RAD Studio](https://www.embarcadero.com/products/delphi)、[Bridge_User_Guide.md](py/lingofuse/Bridge_User_Guide.md)。

___

## 22. Elixir

- **方案一**：[VS Code](https://code.visualstudio.com/) + [ElixirLS](https://marketplace.visualstudio.com/items?itemName=JakeBecker.elixir-ls)。
- **方案二**：`iex` + `mix`（无 IDE 依赖）。
- **硬性版本**：Elixir 1.20+ / Erlang OTP 29；NIF 需要 clang（本机 `clang 23.1.2`，Elixir 1.20.5 + OTP 29 实测通过）。
- **附加说明**：
  - **额外库**：无第三方 Hex 包；JSON 用 OTP 自带的 `json` 模块。NIF 由 `mix lingofuse.build_nif` 构建，`enif_*` 由 `beam.smp.dll` 解析（链接参数 `/FORCE:UNRESOLVED`）。
  - **注意事项**：`prepare_done/0` 每进程只有第一次返回 `:ok`；API 广播 1~3 秒，刚注册就调用会拿到空应答，用 `Framework.api?/2` 轮询；空句柄与超时在协议层不可区分（都归成 `{:error, :timeout}`）；超时视为链路失效，需重建链路；`exit_main_thread/0` 之后 `DataHandle` 再访问会抛 `ArgumentError`。
  - **脚本**：`check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`，产物只落在 `Elixir/temp` 与 `_build`。
- **验证**：`elixir --version`；`mix test`（全量 52 passed）。
- **下载/文档**：[Elixir](https://elixir-lang.org/install.html)、[Erlang/OTP](https://www.erlang.org/downloads)、[Elixir 绑定 README](Elixir/README.md)。

___

## 23. Nim

- **方案一**：[VS Code](https://code.visualstudio.com/) + [Nim 插件](https://marketplace.visualstudio.com/items?itemName=nimlang.nimlang)（含 nimlsp）。
- **方案二**：任意编辑器 + `nim c` 命令行。
- **硬性版本**：Nim 2.0+（本机 `Nim 2.2.6 amd64` 实测通过）；C 后端必须是可用的 **mingw-w64 gcc**——FPC 自带的 `gcc 2.95` 缺 Windows SDK 头文件，不能用。
- **附加说明**：
  - **额外库**：无 nimble 依赖；只依赖 `LingoFuse64.dll` + `z_ipc_64.dll` + `mimalloc64.dll`（默认从 `<repo>/Binary` 取）。
  - **注意事项**：`prepareDone` 之后约 2–3 秒内 `call` 会返回空句柄（`size == 0`），用 `checkApi` / `waitForApi` 轮询；同一 endpoint 不能既做 service 又做 client；回调在 C4 worker 线程，异常由 trampoline 捕获进 `takeCallbackErrors()`；句柄所有权：同步族归调用方，异步族归框架。
  - **脚本**：`check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`；不写死绝对路径，可整体拷走；产物只落在 `nim/temp`。
- **验证**：`nim --version`；`.\test.ps1`（7 个测试程序、97 条断言 + 跨语言矩阵）。
- **下载/文档**：[Nim](https://nim-lang.org/install_windows.html)、[mingw-w64](https://www.mingw-w64.org/downloads/)、[Nim 绑定 README](nim/README.md)。

___

## 24. Visual Basic (.NET)

- **方案一**：[VS Code](https://code.visualstudio.com/) + [C# Dev Kit](https://marketplace.visualstudio.com/items?itemName=ms-dotnettools.csdevkit)（含 VB 支持）。
- **方案二**：[Visual Studio 2022](https://visualstudio.microsoft.com/vs/community/)。
- **硬性版本**：.NET SDK 9.0+（本机 `dotnet 9.0.321` 实测通过）。
- **附加说明**：
  - **额外库**：无 NuGet 依赖，只用 `System.Runtime.InteropServices`；需要 `LingoFuse64.dll` / `z_ipc_64.dll` / `mimalloc64.dll`。
  - **注意事项**：API 必须在 `PrepareClient` **之前**注册，否则调用方看到 `"no found api"`；`Call` 是 VB 关键字，统一写 `LfFramework.[Call]`；原生库路径用 `LfFramework.NativeDirectory` / `NativeFileName`，不写死绝对路径；构建产物全部重定向到 `VisualBasic/temp`。
  - **脚本**：`check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`。
- **验证**：`dotnet --version`；`.\test.ps1`（81/81 单测 + 7/7 互通矩阵）。
- **下载/文档**：[.NET SDK](https://dotnet.microsoft.com/download)、[VB 绑定 README](VisualBasic/readme.md)、[完整指南](VisualBasic/LingoFuse_VB_Complete_Guide.md)。


___

## 25. V

- **方案一**：[VS Code](https://code.visualstudio.com/) + V 语言插件。 
- **方案二**：`v` CLI + MSVC 后端（Visual Studio Build Tools）。
- **硬性版本**：V 0.5.x（本机实测 `V 0.5.3`）；必须使用 MSVC 后端（`-cc msvc`），需要可用的 Visual Studio Build Tools。
- **附加说明**：
  - **额外库**：无第三方包；只依赖 `LingoFuse64.dll` / `z_ipc_64.dll` / `mimalloc64.dll`（默认取 `<repo>/Binary`）。单文件 `lingofuse/lf_bridge.c` 通过 `#include` 内联编译，无需单独构建 bridge。
  - **注意事项**：轮询事件模型（`pump_once` / `pump_for`）；回调在 `pump_once` 内执行，不能在回调里调用阻塞 LF 函数；`read_string` 返回的 string 由调用方 `delete`；runtime 路径经 `--runtime:` 或 `$env:LF_RUNTIME` 传入；Windows x64 已验证，Linux / macOS 未测。
  - **脚本**：`check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`；工具链查找顺序 `-VPath` → `$env:LF_V` → `PATH` → 常见安装目录；产物只落系统临时目录下的 `lf\v`，不写仓库。
- **验证**：`v version`；`.\test.ps1`（58/58 单测 + 17/17 端到端 + C++ / Pascal / Python 各 17/17 + Pascal caller 21 组）。
- **下载/文档**：[V 官网](https://vlang.io/)、[V 绑定 README](v/README.md)。

___

## 26. Odin

- **方案一**：[VS Code](https://code.visualstudio.com/) + Odin 插件。 
- **方案二**：`odin` CLI + 默认 MSVC linker。
- **硬性版本**：Odin dev-2026-12（本机实测 `dev-2026-12-nightly:709b1cf`）；另需 LLVM `clang.exe` 与 `llvm-lib.exe`，把 `lf_bridge.c` 编译成 MSVC-ABI 静态库 `lf_bridge.lib`。
- **附加说明**：
  - **额外库**：无第三方包；只依赖 LingoFuse 三件套 DLL。
  - **注意事项**：轮询事件模型；Odin proc 不是闭包，注册时通过 `user: rawptr` 传上下文；`read_string` 返回 Odin 自有 string，调用方 `delete`；回调里不能调阻塞 LF 函数；工具链查找 `-OdinPath` / `$env:LF_ODIN` / `PATH`；产物只落临时目录下的 `lf\odin`。
  - **脚本**：`check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`。
- **验证**：`odin version`；`.\test.ps1`（59/59 单测 + 17/17 端到端 + C++ / Pascal / Python 各 17/17 + Pascal caller 21 组）。
- **下载/文档**：[Odin](https://odin-lang.org/docs/install/)、[Odin 绑定 README](odin/README.md)。

___

## 27. Lean 4

- **方案一**：[VS Code](https://code.visualstudio.com/) + Lean 4 插件。
- **方案二**：`lean` / `leanc` CLI（不使用 Lake 工程，脚本直接编译）。
- **硬性版本**：Lean 4.37.1（x86_64 windows-gnu 实测）；另需 LLVM `clang.exe` 构建 `lf_bridge.dll`。
- **附加说明**：
  - **额外库**：无 Lake 依赖、不生成 `.lake` 目录；依赖 `lean.h`（来自 Lean 工具链）与 LingoFuse 三件套 DLL。
  - **注意事项**：三层结构 `Binding.lean` → `lf_shim.c` → `lf_bridge.dll`；轮询事件模型；浮点以 IEEE 位模式跨边界（`writeF32Bits` / `readF32Bits` 等）；typed reader 返回 `IO (Option α)`；**当前 revision 未暴露 UID 调用、P2P name 调用、网络 connect / disconnect 回调和 `Float` 便捷封装**（底层 bridge 已支持，shim 尚未加 extern）；脚本把构建产物写到临时目录下的 `lf\lean4`，不写仓库。
  - **脚本**：`check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`；工具链查找 `-LeanPath` / `$env:LF_LEAN` / `PATH` / 默认解压路径。
- **验证**：`lean --version`；`.\test.ps1`（35/35 单测 + 17/17 端到端 + C++ / Pascal / Python 各 17/17 + Pascal caller 21 组）。
- **下载/文档**：[Lean 4 安装](https://leanprover-community.github.io/install/windows.html)、[Lean 4 绑定 README](lean4/README.md)。

___

## 28. Gleam

- **方案一**：[VS Code](https://code.visualstudio.com/) + Gleam 插件。 
- **方案二**：`gleam` CLI + Erlang/OTP。
- **硬性版本**：Gleam 1.19.2（本机实测）；Erlang/OTP 29（erts 17.1，含 `erl_nif.h`）；LLVM `clang.exe` 构建 `lf_nif.dll`（MSVC 目标）。
- **附加说明**：
  - **额外库**：`gleam.toml` 零外部依赖；Gleam 无 C FFI，绑定是纯 Gleam API + Erlang NIF（`lf_nif.erl` / `lf_nif.c` / `lf_bridge.c`）；依赖 LingoFuse 三件套 DLL。
  - **注意事项**：阻塞 bridge 调用注册为 `ERL_NIF_DIRTY_JOB_IO_BOUND`，不阻塞普通调度器；`gleam build` 会替换输出目录，`lf_nif.dll` 放临时构建目录并经 `LF_NIF_DIR` 指定；测试期可变单元用 `lf_nif.erl` 的 `cell_*` 辅助（依赖进程字典，仅单进程使用）；C++ 32 线程负载测试阈值 ≥ 85%（本机实测 88.2%，stock C++ node 基线约 94%）；产物落临时目录下的 `lf\gleam`。
  - **脚本**：`_lf_env.ps1` / `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`；工具链查找 `-GleamPath` / `-ErlPath` / `-ClangPath` 或 `$env:LF_GLEAM` / `$env:LF_ERL` / `$env:LF_CLANG`。
- **验证**：`gleam --version`；`.\test.ps1`（59/59 单测 + 17/17 端到端 + C++ / Pascal / Python 各 17/17 + Pascal caller 22 组 + C++ caller 1408/1597）。
- **下载/文档**：[Gleam](https://gleam.run/getting-started/installing/)、[Erlang/OTP](https://www.erlang.org/downloads)、[Gleam 绑定 README](gleam/README.md)。

___

## 29. MoonBit

- **方案一**：[VS Code](https://code.visualstudio.com/) + MoonBit 插件。 
- **方案二**：`moon` CLI + MSVC 工具链（`moon build --target native` 自动探测）。
- **硬性版本**：MoonBit `moon 0.1.20261207` + 对应 `core`（本机实测）；需要 MSVC 链接器；设置 `MOON_HOME` 指向包含 `bin`、`lib\core`、`include` 的安装根，并把 `bin` 加入 `PATH`。
- **附加说明**：
  - **额外库**：无第三方包；源码在仓库 `moonbit/`，构建时脚本把工程拷到临时目录再 `moon build --target native`，运行时 DLL 复制到 build 目录，源码目录不落 `_build`。
  - **注意事项**：MoonBit `String` 为 UTF-16，`lf_mbt_stub.c` 用 Win32 `WideCharToMultiByte` / `MultiByteToWideChar` 与 UTF-8 互转；UID 以 32 字节 `Bytes` 传递；事件由 `lf_mbt_poll` 复制快照返回 Int64 指针，MoonBit 读字段后释放；typed read 失败用全局 `last_read_ok()` 标志；FFI 指针参数需 `#borrow(...)` 注解；`moon.mod` 取代旧的 `moon.mod.json`，包清单为 `moon.pkg`；工具链查找 `-MoonPath` / `$env:LF_MOON` / `PATH` / 临时解压路径 / `$env:MOON_HOME\bin`。
  - **脚本**：`_lf_env.ps1` / `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1`；产物落临时目录下的 `lf\moonbit`。
- **验证**：`moon version`；`.\test.ps1`（60/60 单测 + 17/17 端到端 + C++ / Pascal / Python 各 17/17 + Pascal caller 21 组 + C++ caller 1490/1581 = 94.2%）。
- **下载/文档**：[MoonBit 安装](https://www.moonbitlang.com/download/)、[MoonBit 绑定 README](moonbit/README.md)。

___

## 附：通用部署检查清单

- [ ] `LingoFuse64.dll` / `liblingofuse.so` / `liblingofuse.dylib` 在搜索路径。
- [ ] `z_ipc_64.dll`、`mimalloc64.dll`、`mimalloc-redirect.dll` 同目录或 `PATH`。
- [ ] Java：`java.library.path`、`lingofuse.jar`、Jackson。
- [ ] C#：库无 `Main`，DLL 复制到 bin。
- [ ] C++：`LF_LoadLibrary()` 已调用；MSVC `/utf-8`。
- [ ] Go Service：`CGO_ENABLED=1`；Call：purego。
- [ ] Erlang：`priv/lingofuse_nif.dll` 已复制。
- [ ] Ruby：`lingofuse_ext.so` 在 `lib/`；`at_exit` 顺序正确。
- [ ] Dart：`BridgeHost.start()` 第一行；`ABI_TARGET_APP` 为 `const`。
- [ ] Node/TS：`AsyncBridge` timer 未 `unref`；`shutdownInstance` 已调用。
- [ ] Julia：`--threads=2`。
- [ ] R：`future::plan("sequential")`；`LINGOFUSE_RUNTIME`。
- [ ] Elixir：NIF 已用 clang 构建；`prepare_done` 的第二次 `:already_started` 不算失败；`Framework.api?/2` 轮询。
- [ ] Nim：C 后端是 mingw-w64 gcc（不是 FPC 自带 gcc 2.95）；`waitForApi` 已调用。
- [ ] Visual Basic：API 注册早于 `PrepareClient`；`LfFramework.[Call]` 带方括号。
- [ ] V：MSVC 后端；`LF_V` / PATH 能找到 `v.exe`；runtime 路径用参数或 `LF_RUNTIME`。
- [ ] Odin：LLVM `clang.exe` / `llvm-lib.exe` 可用；`LF_ODIN` 能找到 `odin.exe`。
- [ ] Lean 4：Lean 4.37.1+ 头文件可用；`LF_LEAN` 能找到 `lean.exe`；仅使用当前已暴露的 App 调用范围。
- [ ] Gleam：Erlang OTP 29 的 `erl_nif.h` 可用；`LF_GLEAM` / `LF_ERL` / `LF_CLANG` 可解析；`LF_NIF_DIR` 指向构建输出。
- [ ] MoonBit：`MOON_HOME` 含 `bin`、`lib\core`、`include`；`moon` 与 MSVC 工具链可用。
- [ ] 新增 10 语言：LuaJIT（luajit + lua51.dll）、D（dmd + lld-link）、Perl（perl + perl\c\bin）、F#（.NET 9）、Scala（Scala 3 + JDK 26 + JNA）、Tcl（tclsh91）、Crystal（MSVC + MinGW gcc）、Haskell（GHC 9.12.5）、C3（c3c + gcc）、Cangjie（先执行 envsetup.ps1）工具链与 PATH 就绪。
- [ ] PHP/浏览器/Delphi JSON：`bridge.py` / `bridge.exe` 正在运行；endpoint 一致；CORS。
- [ ] 端口 9898 或 IPC 地址无冲突；`Overlap_Connection` 按需设置。
- [ ] 清理顺序：`ExitMainThread → FreeApp → Shutdown`；有 dispatcher 先停。

---

**文档结束**## 30. LuaJIT

- **方案一**：VS Code + Lua 插件；**方案二**：LuaJIT 官方运行包。
- **硬性版本**：LuaJIT 2.1（Lua 5.1 ABI，实测 2.1.19907 win64）；需要 `luajit.exe` 与 `lua51.dll`。
- **额外库**：无；使用 LuaJIT FFI 直接加载 `lf_bridge.dll`。
- **构建与测试**：`pwsh -File ./build.ps1` 编译 `lf_bridge.dll`；`pwsh -File ./test.ps1` 运行 59/59 进程内单测。
- **注意事项**：按 Lua 5.1 ABI 编写，不能使用 Lua 5.4 专属语法；`LF_RUNTIME` 可覆盖 `LingoFuse64.dll` 路径。
- **下载/文档**：[LuaJIT](https://luajit.org/)、[lua/README.md](lua/README.md)。

## 31. D

- **方案一**：VS Code + D 插件；**方案二**：DMD 官方包。
- **硬性版本**：DMD 2.114.0+；Windows 使用 `dmd` + `lld-link`，bridge 由 MinGW gcc 编译。
- **额外库**：无第三方 D 包；源码在 `d/`。
- **构建与测试**：`build.ps1` 生成 `lf_bridge.dll` 与测试程序；`test.ps1` 运行 59/59 单测。
- **注意事项**：保持回调对象存活；`Binary/` 或 `LF_RUNTIME` 指向运行时 DLL。
- **下载/文档**：[D 下载](https://dlang.org/download.html)、[d/README.md](d/README.md)。

## 32. Perl

- **方案一**：VS Code + Perl 插件；**方案二**：Strawberry Perl。
- **硬性版本**：Strawberry Perl 5.40+（实测 5.40.5.1），`FFI::Platypus`；运行时 PATH 同时包含 `perl\bin` 与 `perl\c\bin`。
- **构建与测试**：`build.ps1` 编译 `lf_bridge.dll`；`test.ps1` 运行 59/59 单测。
- **注意事项**：缺少 `perl\c\bin` 会导致 `libffi-8__.dll` 加载失败；回调闭包需保活。
- **下载/文档**：[Strawberry Perl](https://strawberryperl.com/)、[perl/README.md](perl/README.md)。

## 33. F#

- **方案一**：VS Code + Ionide；**方案二**：Visual Studio 2022 / .NET SDK。
- **硬性版本**：.NET 9 SDK（含 F# 编译器）。
- **构建与测试**：`build.ps1` 构建 `lf_bridge.dll` 与测试工程，`test.ps1` 运行 59/59 单测。
- **注意事项**：保存 P/Invoke 回调委托字段防止 GC 回收；`LF_RUNTIME` 覆盖运行时 DLL。
- **下载/文档**：[.NET 下载](https://dotnet.microsoft.com/download)、[fsharp/README.md](fsharp/README.md)。

## 34. Scala

- **方案一**：VS Code + Metals；**方案二**：IntelliJ IDEA。
- **硬性版本**：Scala 3.10.1+、JDK 26（实测 `<JDK_HOME>`）、JNA 5.17.0。
- **构建与测试**：`build.ps1` 编译 `lf_bridge.dll` 与 Scala 测试；`test.ps1` 运行 59/59 单测。
- **注意事项**：classpath 包含 Scala 3 库与 `jna-5.17.0.jar`；JNA `CallbackReference` 需保活。
- **下载/文档**：[Scala 3](https://www.scala-lang.org/download/)、[scala/README.md](scala/README.md)。

## 35. Tcl

- **方案一**：VS Code + Tcl 插件；**方案二**：Tcl 9（tclsh91）。
- **硬性版本**：Tcl 9+（实测 Tcl 9.1）；需要 C 扩展编译工具。
- **构建与测试**：`build.ps1` 生成 `lf_bridge_tcl.dll`；`test.ps1` 运行 59/59 单测。
- **注意事项**：`load` 使用绝对路径；`Tcl_Obj` 引用计数与 UTF 转换在扩展边界维护。
- **下载/文档**：[Tcl](https://www.tcl.tk/software/tcltk/download.html)、[tcl/README.md](tcl/README.md)。

## 36. Crystal

- **方案一**：VS Code + Crystal 插件；**方案二**：Crystal 官方包。
- **硬性版本**：Crystal 1.22+（MSVC 构建）、Visual Studio 2022 链接器、MinGW-w64 gcc 编译 bridge。
- **构建与测试**：`build.ps1` 生成 `lf_bridge.dll` / `lf_bridge.lib` 与 `test_unit.exe`；`test.ps1` 运行 59/59 单测。
- **注意事项**：Crystal 与 bridge 使用不同编译器产物；FFI 回调 Proc 需保活。
- **下载/文档**：[Crystal](https://crystal-lang.org/install/)、[crystal/README.md](crystal/README.md)。

## 37. Haskell

- **方案一**：VS Code + Haskell 插件；**方案二**：GHC 9.12.5。
- **硬性版本**：GHC 9.12.5（MinGW x86_64，实测 `9.12.5-x86_64-unknown-mingw32-int_native`）、MinGW-w64 gcc。
- **构建与测试**：`build.ps1` 生成 `lf_bridge.dll` / `lf_bridge.lib` 与 `test_unit.exe`；`test.ps1` 运行 59/59 单测。
- **注意事项**：回调 `FunPtr` 需 `StablePtr` 保活；GHC 与 gcc 工具链版本需匹配。
- **下载/文档**：[GHC](https://www.haskell.org/ghcup/)、[haskell/README.md](haskell/README.md)。

## 38. C3

- **方案一**：VS Code + C3 插件；**方案二**：c3c 官方包。
- **硬性版本**：C3 0.8.7+、MinGW-w64 gcc。
- **构建与测试**：`build.ps1` 编译 `lf_bridge.dll` 与 `test_unit.exe`；`test.ps1` 运行 59/59 单测。
- **注意事项**：C 结构体对齐与回调函数指针类型需显式匹配；运行时 DLL 放在可执行目录或 `PATH`。
- **下载/文档**：[C3](https://c3-lang.org/)、[c3/README.md](c3/README.md)。

## 39. Cangjie

- **方案一**：VS Code + 仓颉插件；**方案二**：仓颉 SDK。
- **硬性版本**：Cangjie SDK 1.2.1+；先执行 SDK 的 `envsetup.ps1` 设置 `CANGJIE_HOME` 与 PATH；需 MinGW-w64 gcc。
- **构建与测试**：`build.ps1` 生成 `lf_bridge.dll` / `lf_bridge.lib` 与 `test_unit.exe`；`test.ps1` 运行 59/59 单测。
- **注意事项**：`foreign func` 类型映射与 bridge 头文件一致；回调需显式注册并保活。
- **下载/文档**：[仓颉 SDK](https://cangjie-lang.cn/)、[cangjie/README.md](cangjie/README.md)。


