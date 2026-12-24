# LingoFuse 多平台构建支持与交叉编译实录

> English version: [LF_Multi_Platform_Build_en.md](LF_Multi_Platform_Build_en.md)

> 本文记录 LingoFuse + zIPC + mimalloc 三套绑定体系的十平台预编译包构建方式、实际踩坑与验证边界。目标不是给出“理论上能编”的命令，而是把已经在本次发布中跑通的做法固定下来，便于后续复现和升级。

---

## 1. 平台矩阵

十个平台均已提供预编译包，用户不需要自行编译。预编译包统一发布在 GitHub / Gitee 的 `prebuild-20261224` Release，每个包都包含 LingoFuse 运行时、zIPC 运行时、mimalloc 运行时、公共 C 头文件和平台说明。

| 平台 | 架构 / ABI | 预编译包 | 构建方式 | 验证边界 |
|---|---|---|---|---|
| Windows x64 | PE x64 | Windows_x64.zip | 原生 FPC 3.3.1 | C ABI + zIPC 冒烟 PASS |
| Windows x86 | PE x86 | Windows_x86.zip | 原生 FPC 3.3.1 | C ABI + zIPC 冒烟 PASS |
| Linux x86_64 | ELF64 | Linux_x86_64.zip | 原生 FPC 3.3.1 | C ABI 冒烟 PASS |
| Linux ARM64 | ELF64 | Linux_ARM64.zip | 交叉 FPC + GCC | QEMU user-mode PASS |
| Linux ARM32 | ELF32 ARMv7 HF | Linux_ARM32.zip | 交叉 FPC + GCC | QEMU user-mode PASS |
| Linux RISC-V64 | ELF64 lp64d | Linux_RISC_V64.zip | 交叉 FPC + GCC | QEMU user-mode PASS |
| Linux LoongArch64 | ELF64 lp64d | Linux_LoongArch64.zip | 龙芯交叉 GCC 16.2 | QEMU 8.2 PASS；未上真机 |
| macOS x64 | Mach-O x86_64 | macOS_x64.zip | Clang/lld + 交叉 FPC | 编译链接校验；未上真机 |
| macOS ARM64 | Mach-O arm64 | macOS_arm64.zip | Clang/lld + 交叉 FPC | 编译链接校验；未上真机 |
| FreeBSD x64 | ELF64 FreeBSD 14 | FreeBSD_x64.zip | Clang/lld + 交叉 FPC | ELF 依赖校验；未上真机 |

边界说明：Windows 与 Linux x86_64 为原生执行；Linux ARM64 / ARM32 / RISC-V64 / LoongArch64 为 QEMU user-mode 仿真执行，不等于物理开发板实测；macOS 双架构与 FreeBSD x64 只完成交叉编译、格式、依赖、install_name / SONAME 与导出符号校验，没有在对应真机上运行。

---

## 2. 三套运行时的共同约束

LingoFuse 本体是 Object Pascal 共享库，入口为 `src/LingoFuse.lpr`；zIPC 是 C++17 共享库，依赖 Boost.Interprocess 头文件；mimalloc 是 C 共享库，本次固定使用 1.15.6。

- **FPC 版本必须锁定 3.3.1**。混用 3.2.2 的 RTL 单元会出现 `PPU Invalid Version 207 expecting 208` 或 `Can't find unit system`。交叉编译时为每个目标准备独立 FPC 源码工作树，避免不同 CPU 目标互相覆盖 `rtl/units` 与 `packages/*/units`。
- **显式控制 FPC 搜索路径**。在非原生目标上始终加 `-n` 跳过宿主 `fpc.cfg`，再显式传 `-XR <sysroot>`、`-Fl <库目录>`、`-Fu <RTL 与包单元目录>`、`-FU <单元输出目录>`、`-FE <产物目录>`。
- **包单元要完整**。LingoFuse 会用到 `rtl-objpas`、`fcl-base`、`fcl-json`、`fcl-net`、`rtl-generics`、`paszlib` 等包。交叉构建必须等 `make all CROSSINSTALL=1` 的包阶段结束后再链接；如果只编出 RTL，常见报错是缺 `Variants`、`Contnrs`、`netdb`、`fpjson` 或 `jsonparser`。
- **共享库统一使用 PIC**。FPC 交叉构建时给 `OPT="-fPIC"`，链接 LingoFuse 时加 `-fPIC -Xs`。构建完用 `readelf -d` 检查 `TEXTREL`；FPC 生成的 RTL 仍可能带绝对重定位，Linux 可加载但应记录，FreeBSD 链接器必须显式 `-z notext`。
- **zIPC 编译参数**。Linux/FreeBSD 使用 `-std=c++17 -O2 -fPIC -shared`，源码为 `z_ipc_api.cpp z_ipc_client_impl.cpp z_ipc_server_impl.cpp`，加 `-I<zIPC>/source` 和 `-DBOOST_INTERPROCESS_MANAGED_OPEN_OR_CREATE_INITIALIZE_MAX_TRIES=1`，Linux 另加 `-pthread -lrt`。Boost 只需头文件，不需要链接 Boost 库。
- **mimalloc CMake 参数**。统一使用 `MI_BUILD_SHARED=ON`、`MI_BUILD_STATIC=OFF`、`MI_BUILD_OBJECT=OFF`、`MI_BUILD_TESTS=OFF`、`MI_OVERRIDE=OFF`；交叉编译时加 `MI_BIG_ENDIAN=OFF` 与 `MI_BIG_ENDIAN_EXITCODE=1`，避免 CMake 通过运行目标程序探测字节序。只产出共享库与头文件，包内保留 `libmimalloc.so.1.15` / `.so.1` / `.so` 或 `.dylib` 符号链接。

---

## 3. Linux 系

### 3.1 Linux x86_64 原生构建

使用同一份 FPC 3.3.1 安装。LingoFuse 典型编译命令如下（尖括号内为构建机路径）：

```bash
fpc -n @<fpc-prefix>/fpc.cfg -Mdelphi -O2 -fPIC -Xs \
  -Fu<LingoFuse>/pascal/zNetV2/source \
  -Fu<fpc-prefix>/lib/fpc/3.3.1/units/x86_64-linux/rtl \
  <其余 packages 的 x86_64-linux 单元目录> \
  -Fl<mimalloc>/lib -FU<out>/units -o<out>/libLingoFuse.so \
  <LingoFuse>/src/LingoFuse.lpr
```

注意三点：第一，必须包含 `pascal/zNetV2/source`，否则缺 zNetV2 核心单元；第二，包单元目录要全部加入 `-Fu`，不能只加 RTL；第三，源文件或 include 路径不要使用 Windows 风格反斜杠，遇到找不到文件时先检查路径分隔符。

zIPC 与 mimalloc 在 x86_64 上用系统 `g++` / `gcc` 原生编译即可。完成后用 `readelf -d` 检查 `NEEDED` 与 `SONAME`，`nm -D --defined-only libLingoFuse.so | grep -c ' LF_'` 应为 59，再用一个动态加载 `LF_CreateData` / `LF_FreeData` 的 C/C++ 冒烟程序验证。

### 3.2 Linux ARM64、ARM32 与 RISC-V64 交叉构建

准备交叉工具链与 QEMU user-mode：

```bash
apt-get install gcc-aarch64-linux-gnu g++-aarch64-linux-gnu \
  gcc-riscv64-linux-gnu g++-riscv64-linux-gnu \
  gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf qemu-user
```

每个目标从干净的 FPC 3.3.1 源码树开始，使用 `make all CROSSINSTALL=1` 一次性产出交叉编译器、RTL 与包单元。三个目标的关键差异如下：

```bash
# ARM64
make all CROSSINSTALL=1 CPU_TARGET=aarch64 OS_TARGET=linux \
  PP=<fpc33>/compiler/ppcx64 BINUTILSPREFIX=aarch64-linux-gnu- \
  OPT="-fPIC" \
  CROSSOPT="-XR/usr/aarch64-linux-gnu -Fl/usr/lib/gcc-cross/aarch64-linux-gnu/11"

# RISC-V64
make all CROSSINSTALL=1 CPU_TARGET=riscv64 OS_TARGET=linux \
  PP=<fpc33>/compiler/ppcx64 BINUTILSPREFIX=riscv64-linux-gnu- \
  OPT="-fPIC" \
  CROSSOPT="-XR/usr/riscv64-linux-gnu -Fl/usr/lib/gcc-cross/riscv64-linux-gnu/11"

# ARM32 hard-float
make all CROSSINSTALL=1 CPU_TARGET=arm OS_TARGET=linux \
  PP=<fpc33>/compiler/ppcx64 BINUTILSPREFIX=arm-linux-gnueabihf- \
  OPT="-fPIC" \
  CROSSOPT="-XR/usr/arm-linux-gnueabihf -Fl/usr/lib/gcc-cross/arm-linux-gnueabihf/11"
```

踩坑记录：

- 复制 FPC 源码树时不要带体积巨大的临时测试目录；磁盘空间要留足。`utils/fpcm` 与 `utils/build` 不能漏，漏了可能在包阶段报 `fpcm` 缺失或空编译器命令。
- 交叉编译器路径分别是 `compiler/ppcrossa64`、`ppcrossrv64`、`ppcrossarm`；编译 LingoFuse 时在 PATH 中放入对应交叉工具链，并传 `-XP<triplet>-`、`-XR<sysroot>`、`-Fl<GCC 交叉库目录>`。
- ARM32 需同时保留硬浮点 ABI 参数：FPC 用 `-CaEABIHF -CpARMV7 -CfVFPV3`，mimalloc 用 `-march=armv7-a -mfpu=vfpv3 -mfloat-abi=hard`，并在 CMake 指定 `CMAKE_SYSTEM_PROCESSOR=arm`。
- 把 `packages/*/units/<target>` 全部拼成 `-Fu` 参数。`netdb.ppu` 属于 `fcl-net`，包阶段未结束就链接会反复报找不到 `netdb`。
- QEMU 冒烟前把 `libLingoFuse.so`、`libz_ipc.so` 与 `libmimalloc.so*` 复制到同一目录；C 测试程序用对应交叉 `g++ -ldl` 编译，zIPC 测试程序链接 `-L. -lz_ipc -lpthread -lrt`；运行时使用 `qemu-<arch> -L <sysroot> -E LD_LIBRARY_PATH=.`。

**RISC-V64 的共享库初始化坑**：FPC 3.3.1 默认把初始化入口放在 `DT_INIT`，而旧版 QEMU user-mode 的 riscv64 加载器不调用 `DT_INIT`，表现为库能加载但所有 Pascal 单元未初始化，首次访问全局对象即段错误。修复方法是在 FPC 源码树 `rtl/linux/riscv64/si_dll.inc` 中给 `_FPC_shared_lib_start` 加一次性初始化保护，并在 `.init_array` 注册 `FPC_SHARED_LIB_START`，同时保留原有 `DT_INIT`：

```pascal
var
  _fpc_shared_lib_initialized: boolean = false;

procedure _FPC_shared_lib_start(argc : dword;argv,envp : pointer); cdecl; public name 'FPC_SHARED_LIB_START'; public name '_start';
begin
  if _fpc_shared_lib_initialized then exit;
  _fpc_shared_lib_initialized := true;
  { 原有参数保存与 PASCALMAIN 调用 }
end;

procedure _fpc_shared_lib_init_array; assembler; nostackframe; public name 'FPC_SHARED_LIB_INIT_ARRAY';
asm
  .section ".init_array","a"
  .dc.a FPC_SHARED_LIB_START
  .text
end;
```

改完重建 riscv64 RTL 与 LingoFuse，用 `riscv64-linux-gnu-readelf -x .init_array libLingoFuse.so` 确认表项存在；双重注册由布尔保护避免重复初始化。

### 3.3 Linux LoongArch64 交叉构建

当时 Ubuntu 源里没有可直接安装的 `gcc-loongarch64-linux-gnu`，使用龙芯官方交叉工具链（GCC 16.2.0）的 sysroot，并把它自己的 `bin` 目录放到 PATH 最前面。关键点：

- FPC 3.3.1 支持 `loongarch64-linux` 目标；构建命令使用 `CPU_TARGET=loongarch64 OS_TARGET=linux BINUTILSPREFIX=loongarch64-unknown-linux-gnu-`，`CROSSOPT` 中给出 `-XR<sysroot>` 与 `-Fl<sysroot>/usr/lib64`、`-Fl<sysroot>/usr/lib64/gcc/loongarch64-unknown-linux-gnu/16.2.0` 等库目录。
- 编译 LingoFuse 时务必加 `-n` 与完整 `-Fu`。不加 `-n` 会读到宿主的 3.2.2 `fpc.cfg`，报 `PPU Invalid Version 207 expecting 208`；只给 sysroot 不给 RTL/包路径会报找不到 `system` 或 `netdb`。
- 第一轮容易误用宿主 `/usr/bin/as`，出现 `unrecognized option '-mabi=lp64d'`。需要同时设置 `-XPloongarch64-unknown-linux-gnu-` 并让工具链 `bin` 在 PATH 前面，确保用到 `loongarch64-unknown-linux-gnu-as`。
- zIPC 用龙芯 `g++` 编译，Boost 头文件使用宿主安装的版本；mimalloc 用龙芯 `gcc` 走 CMake 交叉参数，`CMAKE_SYSTEM_PROCESSOR=loongarch64`。
- 产物校验：`file` 显示 `ELF 64-bit LSB shared object, LoongArch`；`readelf -d` 显示 `NEEDED libmimalloc.so.1`、`libc.so.6`，`SONAME libLingoFuse.so`；`nm -D --defined-only` 统计 59 个 `LF_*` 导出。
- QEMU 注意：宿主机旧版 `qemu-loongarch64-static` 6.x 连空 `main()` 都会报 Illegal instruction；换用 QEMU 8.2.2（Ubuntu 24.04 静态包）后 C ABI 与 zIPC 冒烟 PASS。即便如此，仍然只算 QEMU 仿真，不能写成 LoongArch 真机通过。

---

## 4. macOS x64 与 ARM64

macOS 交叉构建需要三样东西：Apple macOS SDK（本次使用 `MacOSX14.2.sdk`）、Clang 与 `ld64.lld`、以及为目标重新构建的 FPC 3.3.1。建议把 SDK 解压到独立目录，所有命令用 `-isysroot <SDK>` 指向它。

### 4.1 zIPC

macOS 的 `clang++` 容易先搜到宿主 Linux 的 `/usr/include` 与 libstdc++，导致 `bits/libc-header-start.h`、`cstddef` 或 `-lstdc++` 报错。正确做法是强制使用 SDK 自带 libc++ 头文件，并把宿主 `/usr/include` 放到最后仅用于 Boost 头：

```bash
clang++ -target x86_64-apple-macos11 -isysroot "$SDK" \
  -stdlib=libc++ -nostdinc++ -isystem "$SDK/usr/include/c++/v1" \
  -fuse-ld=lld -std=c++17 -O2 -fPIC -dynamiclib \
  -install_name @rpath/libz_ipc.dylib \
  -DBOOST_INTERPROCESS_MANAGED_OPEN_OR_CREATE_INITIALIZE_MAX_TRIES=1 \
  -idirafter /usr/include -I<zIPC>/source \
  <三个 zIPC cpp 文件> -o <out>/libz_ipc.dylib
```

`arm64` 目标把 `-target` 换成 `arm64-apple-macos11` 即可。构建后用 `llvm-objdump --macho --dylib-id` 确认 `@rpath/libz_ipc.dylib`。

### 4.2 mimalloc

官方预编译 macOS dylib 与 FPC 默认链接参数、最低系统版本标记并不完全匹配，实际链接时容易出现 `undefined symbol: _mi_malloc` 或版本告警。更稳妥的方式是用同一套 Clang + SDK + CMake 工具链自行构建 mimalloc 1.15.6：

- `CMAKE_SYSTEM_NAME=Darwin`，`CMAKE_OSX_SYSROOT=<SDK>`，`CMAKE_OSX_DEPLOYMENT_TARGET=11.0`，`CMAKE_OSX_ARCHITECTURES=x86_64` 或 `arm64`。
- C/C++ flags 加 `-target <arch>-apple-macos11 -fuse-ld=lld`，C++ flags 再加 `-stdlib=libc++ -nostdinc++ -isystem <SDK>/usr/include/c++/v1`。
- 传 `MI_BIG_ENDIAN=OFF` 绕过交叉运行探测；只构建 shared，不构建 static。

### 4.3 FPC 交叉编译器与链接包装器

FPC 源码树复制一份给 Darwin，串行构建 x86_64 与 aarch64（不要并发写同一棵树的宿主编译器产物），构建变量类似：

```bash
make all CROSSINSTALL=1 CPU_TARGET=x86_64 OS_TARGET=darwin \
  PP=<fpc-prefix>/bin/fpc OPT="-fPIC" \
  CROSSOPT="-XR$SDK -Fl$SDK/usr/lib -Fl$SDK/usr/lib/system -XLL"
```

关键经验：

- 启用 `ld64.lld` 的开关是 `-XLL`，不是 `-Cl`；把 `-Cl` 放进 `OPT` 会被解释成其他选项并导致 RTL 构建失败。
- FPC 会调用 `<cpu>-darwin-clang`、`<cpu>-darwin-ld64.lld`、`<cpu>-darwin-strip`。在自己的可写目录创建这些包装脚本，并把目录放到 PATH 最前面；若系统目录归 root 所有，不要反复用写文件方式重试，直接换用户可写前缀。
- `x86_64-darwin-clang` / `aarch64-darwin-clang` 分别 `exec clang -target x86_64-apple-macos11 "$@"` / `-target arm64-apple-macos11 "$@"`；strip 指向 `llvm-strip`。
- FPC 会向链接器传旧参数 `-macosx_version_min 10.8.0`（ARM64 上为 `-macos_version_min`），`ld64.lld` 14 要求 `-platform_version macos <min> <sdk>`。包装脚本要把两种旧参数都改写成 `-platform_version macos 11.0 14.2`，并注意跳过下一个参数时不要破坏其余参数。
- 链接 LingoFuse 时显式加 `-k-install_name -k@rpath/libLingoFuse.dylib`，并用 `-k<mimalloc>/lib/libmimalloc.1.15.dylib` 直接传入自建 mimalloc 的完整路径；这样产物依赖会记录为 `@rpath/libmimalloc.1.dylib`，与包内符号链接一致。
- 生成后检查：`llvm-objdump --macho --dylib-id` 应为 `@rpath/libLingoFuse.dylib`，`--dylibs-used` 应含 `@rpath/libmimalloc.1.dylib` 和 `/usr/lib/libSystem.B.dylib`，`llvm-nm -g | grep -c '_LF_'` 为 59。
- 再用 Clang + SDK 编译一个只调用 `LF_CreateData` / `LF_FreeData` 的 C 客户端并链接包内三个 dylib，能链接成功只能说明符号与 install_name 正确；必须在真实 macOS 机器上再跑运行测试。

---

## 5. FreeBSD x64

FreeBSD 交叉构建的核心是“FreeBSD 14.5 sysroot + Clang/lld + 可用的 libc++ 头文件 + FPC FreeBSD 运行时 + 工具名包装器”。

### 5.1 sysroot 与 C++ 头文件

- 从 FreeBSD 官方或镜像站下载 `14.5-RELEASE/base.txz`，解压为 sysroot，确认存在 `usr/include/stdio.h`、`lib/libc.so.7`、`usr/lib/libc++.so.1`、`libexec/ld-elf.so.1`。
- 宿主 Clang 14 直接使用 FreeBSD 14.5 自带 libc++ 头文件时，会遇到 `_LIBCPP_NAMESPACE_VISIBILITY`、`__remove_cv` 等新内建类型兼容问题，且手动打头文件补丁容易反复。更干净的做法是安装 Debian/Ubuntu 的 `libc++-14-dev`，编译时 `-nostdinc++ -isystem /usr/lib/llvm-14/include/c++/v1` 使用 Clang 14 匹配的 libc++ 头文件，链接阶段仍用 sysroot 的 `libc++.so.1` / `libcxxrt.so.1`。
- zIPC 编译命令：

```bash
clang++ -target x86_64-unknown-freebsd14.5 --sysroot=<sysroot> \
  -stdlib=libc++ -nostdinc++ -isystem /usr/lib/llvm-14/include/c++/v1 \
  -fuse-ld=lld -std=c++17 -O2 -fPIC -shared \
  -Wl,-soname,libz_ipc.so \
  -DBOOST_INTERPROCESS_MANAGED_OPEN_OR_CREATE_INITIALIZE_MAX_TRIES=1 \
  -idirafter /usr/include -I<zIPC>/source \
  <三个 zIPC cpp 文件> -o <out>/libz_ipc.so
```

生成的 `libz_ipc.so` 依赖 `libc++.so.1`、`libcxxrt.so.1`、`libm.so.5`、`libgcc_s.so.1`、`libc.so.7`；这些都属于 FreeBSD base，不随包复制。

### 5.2 mimalloc 与 Pascal 源码分支

mimalloc 用 CMake 工具链文件指定 `CMAKE_SYSTEM_NAME=FreeBSD`、`CMAKE_SYSROOT=<sysroot>`、Clang 目标 `x86_64-unknown-freebsd14.5`、`-fuse-ld=lld`，以及同样的 libc++14 头文件参数，构建 shared 1.15.6。

`pascal/zNetV2/source/mimalloc4p.pas` 原来只在 `LINUX` 分支选择 `libmimalloc.so`，FreeBSD 下会落到 `Unsupported platform`。现已扩展为：

```pascal
{$ELSEIF Defined(LINUX) or Defined(FREEBSD) or Defined(BSD)}
  mimalloc_Lib = 'libmimalloc.so';
```

修改时保留原文件的 UTF-8 BOM 与 CRLF，避免无意义整文件 diff。

### 5.3 FPC 交叉编译器与工具包装器

- 从干净的 FPC 3.3.1 源码树构建 `CPU_TARGET=x86_64 OS_TARGET=freebsd`，`BINUTILSPREFIX=x86_64-freebsd-`，产出 `ppcrossx64`。编译 LingoFuse 时加 `-Tfreebsd -dFPC_USE_LIBC`、`-XR<sysroot>`、`-Fl<sysroot>/usr/lib`、`-Fl<sysroot>/lib`、`-Fl<mimalloc>/lib`。
- FreeBSD 交叉工具名要自己包装，且安装到用户可写目录后加入 PATH 前面：
  - `x86_64-freebsd-as`：去掉 `--64` / `-64`，执行 `clang -target x86_64-unknown-freebsd14.5 --sysroot=<sysroot> "$@"`。
  - `x86_64-freebsd-ld`：去掉 GNU 的 `-m elf_x86_64` / `elf_x86_64_fbsd` 以及 `--sysroot` 参数，执行 `ld.lld --target=x86_64-unknown-freebsd14.5 --sysroot=<sysroot> "$@"`。`ld.lld` 14 不认识 `elf_x86_64_fbsd` 仿真名，必须转换。
  - `ar` / `ranlib` / `strip` 指向 `llvm-ar` / `llvm-ranlib` / `llvm-strip`。
- FPC 产物仍带 `DF_TEXTREL`，链接时需要 `-z notext`；最终 `libLingoFuse.so` 的 `SONAME` 为 `libLingoFuse.so`，依赖 `libmimalloc.so.1`、`libthr.so.3`、`libc.so.7`，导出 59 个 `LF_*` 符号。
- 校验 `file` 显示 `ELF 64-bit LSB shared object, x86-64, version 1 (FreeBSD), for FreeBSD 14.5`；`readelf -d` 确认 NEEDED/SONAME；`nm -D --defined-only` 统计导出。存在 `TEXTREL` 意味着运行时加载对页权限有要求，必须在真实 FreeBSD 14.x 主机上验证，不能只凭 ELF 检查宣称可生产使用。

---

## 6. 验证、打包与发布检查单

每次新增平台或升级依赖时，按下面的顺序收尾：

1. 构建 `libLingoFuse`、`libz_ipc`、`libmimalloc` 三个共享库。
2. 对 ELF 平台运行 `file`、`readelf -d`、`nm -D --defined-only | grep ' LF_' | wc -l`；对 macOS 运行 `file`、`llvm-objdump --macho --dylib-id --dylibs-used`、`llvm-nm -g`。
3. 能运行的平台执行 C ABI 冒烟（创建/释放数据句柄、写读缓冲区、生成 App 名）和 zIPC 创建/销毁服务句柄测试；交叉目标用 QEMU user-mode 执行并保存输出。
4. 打包目录统一为 `lib/`、`include/`、`README.txt`；用 `zip -yr` 保留符号链接，`unzip -tq` 校验压缩包，生成 SHA-256。
5. 记录每个包的验证边界：真机 PASS、QEMU PASS、仅编译链接校验，三者不得混写。
6. 上传 Release 后再下载到发布机核对 SHA-256，确认远端附件数量与说明一致。

---

## 7. 最常见问题速查

- `PPU Invalid Version 207 expecting 208`：FPC 3.2.2 的单元混进了 3.3.1 编译路径；用 `-n` 并只保留 3.3.1 RTL/包目录。
- `Can't find unit Variants / Contnrs / netdb / fpjson`：`packages/*/units/<target>` 没有全部加入 `-Fu`，或交叉 `make all` 尚未跑到包阶段。
- `unrecognized option '-mabi=lp64d'`：LoongArch 编译用了宿主 `/usr/bin/as`；加 `-XPloongarch64-unknown-linux-gnu-` 并前置工具链 PATH。
- `qemu-riscv64` 下库加载即崩溃：FPC `si_dll.inc` 的 `DT_INIT` 未被旧 QEMU 调用；补 `.init_array` 注册并加防重复初始化。
- macOS `cstddef file not found` / `library not found for -lstdc++`：没有隔离宿主 C++ 头与库；用 `-nostdinc++ -isystem <SDK>/usr/include/c++/v1 -stdlib=libc++`，Boost 头放 `-idirafter`。
- macOS `ld64.lld` 报参数错误：FPC 传了 `-macosx_version_min` / `-macos_version_min`；包装脚本改写成 `-platform_version macos 11.0 14.2`。
- macOS 链接缺 `_mi_malloc`：FPC 仍按 `libmimalloc.dylib` 搜索，而包内是 `libmimalloc.1.15.dylib`；显式传 `-k<完整路径>/libmimalloc.1.15.dylib` 并设置 `@rpath` install_name。
- FreeBSD `libc++` 头文件报新内建类型：不要改 sysroot；安装 `libc++-14-dev` 并用 `-nostdinc++` 指向同版本头文件。
- FreeBSD `ld.lld: unknown emulation: elf_x86_64_freebsd` 或 `-z notext` 失败：包装 `x86_64-freebsd-ld`，把 GNU `-m` 参数转换掉并固定调用 `ld.lld --target=...`；确认传了 `-z notext`。
- FreeBSD `Unsupported platform`：`mimalloc4p.pas` 的库名条件缺少 `FREEBSD` / `BSD`，补上即可。

---

## 8. 维护须知

- 本文档与预编译包对应固定版本：FPC 3.3.1、mimalloc 1.15.6；升级任一依赖应重跑全部十平台构建并更新验证边界表。
- Linux / macOS / FreeBSD 交叉构建使用的 sysroot、SDK、libc++ 与交叉 GCC 版本要记录在构建记录中；不要假设不同版本 ABI 兼容。
- 所有运行时库必须成套升级：LingoFuse、zIPC、mimalloc 三者的包内文件名与动态加载名绑定，单独替换其中一个可能导致加载失败。
- 增加新平台时，先在本文件平台矩阵补一行，再更新中英文 README 的跨平台支持表与 Release 说明。