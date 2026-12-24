# lingo-fuse 平台、编译器与兼容性统一规范

> 适用项目：`lingo-fuse`（GitHub：`PassByYou888/LingoFuse`）
> 规范版本：Z 系 GitHub 开源项目《平台与编译器兼容性统一规范》v1.0（2026-12-21）
> 更新基线：`prebuild-20261224` 十平台预编译包（2026-12-24）；证据来自仓库 README、`doc/LF_Multi_Platform_Build.md`、`PLATFORM_COMPATIBILITY.md` 与本次文件扫描。

## 1. 规范摘要

- 项目定位：跨语言通讯与智能体底座（核心原生库 + 36 种语言绑定 + 工具链）
- 实现语言：Object Pascal（核心原生库，FPC 3.3.1 构建链）；C ABI；36 种第一方语言绑定（C++、Rust、Go、Java、Kotlin、Python、C#、TypeScript、JavaScript、Swift、Zig、Erlang、Elixir、Ruby、Fortran、Julia、R、Dart、Nim、Visual Basic (.NET)、V、Odin、Lean 4、Gleam、MoonBit、Pascal）；PHP 经 HTTP/JSON 桥接入
- 已验证平台与编译器：见第 3 节（区分原生实测、QEMU 仿真、仅交叉编译校验）。
- 源码设计或可移植目标：核心动态库面向 Windows / Linux / macOS / FreeBSD；移动端与 Web 仅经 HTTP 桥或远程 Call 接入。
- 明确不支持或未实测：见第 4 节。
- 统一结论：Windows 为完整验证平台；核心原生库在十个平台均有预编译包，其中 Windows 与 Linux x86_64 完成原生运行冒烟，Linux ARM64 / ARM32 / RISC-V64 / LoongArch64 在 QEMU user-mode 下通过，macOS 双架构与 FreeBSD x64 为交叉编译与静态/链接校验级别；各语言绑定运行覆盖仍以各自目录测试记录为准。

## 2. 兼容性分级图例

- L1 运行级验证：已在目标 OS/CPU 上编译并实际运行测试、演示或自测通过。
- L2 编译级验证：已在目标 OS/CPU 上编译链接通过，但未运行或仅少量运行。
- L3 源码可用、未记录实测：源码或构建脚本面向该目标，但仓库内没有可核实的构建/运行记录；对外不宣称已支持。
- L4 明确不支持/不适用：编译期拒绝、文档明确不支持或不在项目职责范围。
- 仿真验证单独标注为 QEMU：能证明二进制可加载与基础调用通过，不等于物理硬件实测。

## 3. 已验证环境

- 核心原生库：十个平台预编译包（`prebuild-20261224`）覆盖 Windows x64/x86、Linux x86_64 / ARM64 / ARM32 / RISC-V64 / LoongArch64、macOS x64 / ARM64、FreeBSD x64；每包包含 LingoFuse + zIPC + mimalloc 与公共 C 头文件。
- Windows x64 / x86：原生执行 C ABI + zIPC 冒烟 PASS；源码构建需锁定同一份 FPC 3.3.1，否则出现 PPU version mismatch。
- Linux x86_64：原生执行 C ABI 冒烟 PASS。
- Linux ARM64 / ARM32 / RISC-V64 / LoongArch64：QEMU user-mode 下 C ABI 冒烟 PASS；LoongArch64 使用 QEMU 8.2.2，未在物理龙芯硬件运行。
- macOS x64 / ARM64：完成交叉编译、Mach-O 架构、依赖、`@rpath` install_name、导出符号与 C 客户端链接校验，未在 macOS 真机运行（L2）。
- FreeBSD x64：完成交叉编译、FreeBSD 14.5 ELF、`SONAME`、依赖、导出符号校验，未在 FreeBSD 真机运行（L2）；产物存在 `DF_TEXTREL`，上线前须真机复验。
- Windows / Linux / macOS 均有测试记录的绑定：TypeScript、JavaScript、Rust、Python、Go、Dart。
- Windows / Linux 有测试记录的绑定：Java、C++、Pascal。
- README 测试清单标注 Windows 验证、Linux/macOS 待测或未验证的绑定：C#（Windows）、Ruby（Windows x64）、Fortran（Windows x64）、Julia（Windows x64）、Kotlin（Windows x64，JDK 26 + Kotlin 2.4.21）、Swift（Windows）、R（Windows x64，R 4.6.1 + Rtools45）、Zig（Windows x64）、Erlang（Windows）、Elixir（Windows x64，Elixir 1.20.5 / OTP 29）、Nim（Windows x64，Nim 2.2.6）、Visual Basic (.NET)（Windows，.NET 9.0.23）。

## 4. 源码设计目标、未验证平台与不支持项

源码设计或可移植目标：

- 核心动态库面向 Windows / Linux / macOS / FreeBSD（`.dll` / `.so` / `.dylib`）；Service 侧只支持桌面与服务器，iOS / Android / WASM / 嵌入式不能运行 Service，只能通过 HTTP 桥或远程 Call 接入。
- Linux / macOS / FreeBSD 动态库可由源码交叉编译，具体工具链、sysroot、链接包装器与踩坑见 `doc/LF_Multi_Platform_Build.md`；预编译包已经覆盖十个常用平台。

未验证或明确不支持：

- iOS、Android、WASM、嵌入式作为 Service 宿主：明确不支持。
- PHP 没有原生 FFI 绑定，只作为调用者经 HTTP/JSON 桥接入。
- 36 种第一方绑定均已具备生成器支持：ABI 36、JSON ABI 39+bridge、MCP 36；但各语言绑定在非 Windows 平台的运行测试覆盖仍不完整，按各语言目录测试记录判断。

## 5. 编译器、语言模式与构建链

- 核心原生库：FPC / Lazarus；README 要求所有构建机使用同一份 FPC 3.3.1 构建源；交叉编译使用独立 FPC 源码树、显式 `-n` 与完整 `-Fu/-Fl/-XR` 路径。
- 语言运行时要求：Java 与 Kotlin 需 JDK 22+（FFM API）；Erlang OTP 27+；Elixir 1.20 / OTP 29；.NET 9；Node / Deno / Bun（TypeScript/JavaScript）；其余语言按其工具链与绑定测试记录。
- Windows 预构建 DLL 需安装 VC++ 2015-2022 可再发行程序包。

## 6. 运行时与外部依赖

- Windows 预构建：`LingoFuse64.dll` / `LingoFuse32.dll` + `z_ipc_64.dll` / `z_ipc_32.dll` + `mimalloc64.dll` / `mimalloc32.dll`。
- Linux：`libLingoFuse.so`、`libz_ipc.so`、`libmimalloc.so.1`（包内保留 `.so` 符号链接链）。
- macOS：`libLingoFuse.dylib`、`libz_ipc.dylib`、`libmimalloc.1.dylib`，均使用 `@rpath` install_name。
- FreeBSD：`libLingoFuse.so`、`libz_ipc.so`、`libmimalloc.so.1`；zIPC 依赖 FreeBSD base 的 `libc++.so.1`、`libcxxrt.so.1`、`libm.so.5`、`libgcc_s.so.1`、`libc.so.7`。
- HTTP 桥依赖 `bridge.py` 网关；各语言绑定依赖各自包管理器与运行时。

## 7. 兼容性边界与已知限制

- 核心库十平台均有预编译包，但运行验证分三档：原生实测（Windows、Linux x86_64）、QEMU 仿真（Linux ARM64 / ARM32 / RISC-V64 / LoongArch64）、仅编译链接校验（macOS x64 / ARM64、FreeBSD x64）。
- 非 Windows 的多语言混编场景需要按目标平台自行复验；不提供产品级 SLA，不保证“装好就能跑”。
- 并发性能不与其他框架做横向对比，实测以 `test/` 目录为准。

## 8. 构建与验证入口

- 最短路径：下载 Release `prebuild-20261224` 的十平台预编译包；Windows 生成器工具与预建动态库可直接使用。
- 从源码：按 `src/CONTRIBUTING.md` 与 `src/CONTRIBUTING_lazbuild.md` 用 FPC 3.3.1 / Lazarus 构建 LingoFuse；多平台交叉编译按 `doc/LF_Multi_Platform_Build.md`。
- 语言绑定：按各语言目录的 README 与 `test/` 指南运行对应包管理器或测试命令。

## 9. 复核记录与维护规则

- 本文件更新日期：2026-12-24；覆盖 36 种第一方原生 FFI 绑定与 ABI 36 / JSON ABI 39+bridge / MCP 36 三线生成器，并同步十平台预编译发布状态。
- 本次整理只新增说明文档与平台表，不改动源码、工程文件或构建脚本，不把 L2 结论升级为运行级验证。
- 若在目标平台完成真实运行验证，请补充：OS 与版本、CPU 架构、编译器与版本、构建命令、运行或自测结果、日期，再把相应目标从 L2/L3 上调。
- 新增目标平台、编译器版本或条件编译分支时，须同步更新本文件、`doc/LF_Multi_Platform_Build.md` 与中英文 README 的跨平台支持表。若只记录理论可移植性，必须明确标注 L3 而非“已支持”。