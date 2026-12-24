# lingo-fuse 平台、编译器与兼容性统一规范

> 适用项目：`lingo-fuse`（GitHub：`PassByYou888/lingo-fuse`）
> 规范版本：Z 系 GitHub 开源项目《平台与编译器兼容性统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `01b62a4`（整理前 HEAD）；证据来自仓库 README、`docs/`、`THIRD_PARTY_NOTICES.md` 与本次文件扫描。

## 1. 规范摘要

- 项目定位：跨语言通讯与智能体底座（核心原生库 + 36 种语言绑定 + 工具链）
- 实现语言：Object Pascal（核心原生库，FPC 3.3.1 构建链）；C ABI；36 种第一方语言绑定（C++、Rust、Go、Java、Kotlin、Python、C#、TypeScript、JavaScript、Swift、Zig、Erlang、Elixir、Ruby、Fortran、Julia、R、Dart、Nim、Visual Basic (.NET)、V、Odin、Lean 4、Gleam、MoonBit、Pascal）；PHP 经 HTTP/JSON 桥接入
- 已验证平台与编译器：见第 3 节（只列仓库有记录者）。
- 源码设计或可移植目标：2 条，见第 4 节。
- 明确不支持或未实测：3 条，见第 4 节。
- 统一结论：Windows 为完整验证平台；Linux/macOS 只有部分语言绑定有测试记录，核心库在 Linux/macOS 的构建尚未系统验证。

## 2. 兼容性分级图例

- L1 运行级验证：已在目标 OS/CPU 上编译并实际运行测试、演示或自测通过。
- L2 编译级验证：已在目标 OS/CPU 上编译链接通过，但未运行或仅少量运行。
- L3 源码可用、未记录实测：源码或构建脚本面向该目标，但仓库内没有可核实的构建/运行记录；对外不宣称已支持。
- L4 明确不支持/不适用：编译期拒绝、文档明确不支持或不在项目职责范围。

## 3. 已验证环境

- 核心原生库：Windows 32/64 位预编译产物（`LingoFuse32/64.dll`、`z_ipc_*`、`mimalloc*`）；源码构建需锁定同一份 FPC 3.3.1，否则出现 PPU version mismatch。
- Windows / Linux / macOS 均有测试记录的绑定：TypeScript、JavaScript、Rust、Python、Go、Dart。
- Windows / Linux 有测试记录的绑定：Java、C++、Pascal。
- README 测试清单标注 Windows 验证、Linux/macOS 待测或未验证的绑定：C#（Windows）、Ruby（Windows x64）、Fortran（Windows x64）、Julia（Windows x64）、Kotlin（Windows x64，JDK 26 + Kotlin 2.4.21）、Swift（Windows）、R（Windows x64，R 4.6.1 + Rtools45）、Zig（Windows x64）、Erlang（Windows）、Elixir（Windows x64，Elixir 1.20.5 / OTP 29）、Nim（Windows x64，Nim 2.2.6）、Visual Basic (.NET)（Windows，.NET 9.0.23）。

## 4. 源码设计目标、未验证平台与不支持项

源码设计或可移植目标：

- 核心动态库面向 Windows / Linux / macOS（`.dll` / `.so` / `.dylib`）；Service 侧只支持桌面与服务器，iOS / Android / WASM / 嵌入式不能运行 Service，只能通过 HTTP 桥或远程 Call 接入。
- Linux / macOS 动态库需按 `src/CONTRIBUTING.md` 从源码构建；当前构建文档标注这两条路径尚未系统验证。

未验证或明确不支持：

- iOS、Android、WASM、嵌入式作为 Service 宿主：明确不支持。
- PHP 没有原生 FFI 绑定，只作为调用者经 HTTP/JSON 桥接入。
- Kotlin、Elixir、Nim、Visual Basic (.NET) 目前只有手写第一方绑定，没有 LingoFuse-Tools 生成器后端。

## 5. 编译器、语言模式与构建链

- 核心原生库：FPC / Lazarus；README 要求所有构建机使用同一份 FPC 3.3.1 构建源。
- 语言运行时要求：Java 与 Kotlin 需 JDK 22+（FFM API）；Erlang OTP 27+；Elixir 1.20 / OTP 29；.NET 9；Node / Deno / Bun（TypeScript/JavaScript）；其余语言按其工具链与绑定测试记录。
- Windows 预构建 DLL 需安装 VC++ 2015-2022 可再发行程序包。

## 6. 运行时与外部依赖

- Windows 预构建：`LingoFuse64.dll` / `LingoFuse32.dll` + `z_ipc_64.dll` / `z_ipc_32.dll` + `mimalloc64.dll` / `mimalloc32.dll`；Linux：`liblingofuse.so`、`libz_ipc.so`、可选 `libmimalloc.so`；macOS：`liblingofuse.dylib`、`libz_ipc.dylib`、可选 `libmimalloc.dylib`。
- HTTP 桥依赖 `bridge.py` 网关；各语言绑定依赖各自包管理器与运行时。

## 7. 兼容性边界与已知限制

- 跨平台支持为“Windows 已验证、Linux/macOS 需自行验证”；非 Windows 的多语言混编场景需要用户自行测试。
- 不提供产品级 SLA，不做跨平台工具链适配，不保证“装好就能跑”；预构建产物仅覆盖部分平台/语言组合。
- 并发性能不与其他框架做横向对比，实测以 `test/` 目录为准。

## 8. 构建与验证入口

- 最短路径：在 Windows 下载 Release `pre_build` 预编译生成器工具与动态库，放到 PATH 或可执行文件同目录。
- 从源码：按 `src/CONTRIBUTING.md` 与 `src/CONTRIBUTING_lazbuild.md` 用 FPC 3.3.1 / Lazarus 构建 `LingoFuse64.dll` / `.so` / `.dylib`。
- 语言绑定：按各语言目录的 README 与 `test/` 指南运行对应包管理器或测试命令。

## 9. 复核记录与维护规则

- 本文件更新日期：2026-12-24；覆盖 36 种第一方原生 FFI 绑定与 ABI 36 / JSON ABI 39+bridge / MCP 36 三线生成器。
- 本次整理只新增说明文档，不改动源码、工程文件或构建脚本，不把 L2/L3 结论升级为运行级验证。
- 若在目标平台完成真实运行验证，请补充：OS 与版本、CPU 架构、编译器与版本、构建命令、运行或自测结果、日期，再把相应目标从 L2/L3 上调。
- 新增目标平台、编译器版本或条件编译分支时，须同步更新本文件与 README；若只记录理论可移植性，必须明确标注 L3 而非“已支持”。
