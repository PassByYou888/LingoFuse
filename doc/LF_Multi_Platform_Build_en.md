# LingoFuse Multi-Platform Build Support and Cross-Compilation Notes

> Chinese version: [LF_Multi_Platform_Build.md](LF_Multi_Platform_Build.md)

> This document records how the ten-platform prebuilt packages for LingoFuse, zIPC and mimalloc were built, the pitfalls that actually occurred, and the validation boundary for each platform. The commands below are the ones that worked for this release, not merely theoretical porting notes.

---

## 1. Platform matrix

All ten platforms now ship prebuilt packages, so users do not need to build locally. The packages are published under the `prebuild-20261224` Release on GitHub and Gitee. Each ZIP contains the LingoFuse runtime, the zIPC runtime, the mimalloc runtime, public C headers, and a platform `README.txt`.

| Platform | Architecture / ABI | Prebuilt package | Build route | Validation boundary |
|---|---|---|---|---|
| Windows x64 | PE x64 | Windows_x64.zip | Native FPC 3.3.1 | C ABI + zIPC smoke PASS |
| Windows x86 | PE x86 | Windows_x86.zip | Native FPC 3.3.1 | C ABI + zIPC smoke PASS |
| Linux x86_64 | ELF64 | Linux_x86_64.zip | Native FPC 3.3.1 | C ABI smoke PASS |
| Linux ARM64 | ELF64 | Linux_ARM64.zip | Cross FPC + GCC | QEMU user-mode PASS |
| Linux ARM32 | ELF32 ARMv7 HF | Linux_ARM32.zip | Cross FPC + GCC | QEMU user-mode PASS |
| Linux RISC-V64 | ELF64 lp64d | Linux_RISC_V64.zip | Cross FPC + GCC | QEMU user-mode PASS |
| Linux LoongArch64 | ELF64 lp64d | Linux_LoongArch64.zip | Loongson GCC 16.2 | QEMU 8.2 PASS; no real board |
| macOS x64 | Mach-O x86_64 | macOS_x64.zip | Clang/lld + cross FPC | Compile/link checks; no real Mac |
| macOS ARM64 | Mach-O arm64 | macOS_arm64.zip | Clang/lld + cross FPC | Compile/link checks; no real Mac |
| FreeBSD x64 | ELF64 FreeBSD 14 | FreeBSD_x64.zip | Clang/lld + cross FPC | ELF/dependency checks; no real host |

Boundary: Windows and Linux x86_64 were executed natively. Linux ARM64, ARM32, RISC-V64 and LoongArch64 were executed under QEMU user-mode emulation, which is not the same as physical hardware. The two macOS packages and FreeBSD x64 were cross-compiled and verified by file format, dependencies, `install_name` / `SONAME`, export symbols and client-link checks; they were not run on macOS or FreeBSD hardware.

---

## 2. Shared constraints for the three runtimes

LingoFuse is an Object Pascal shared library built from `src/LingoFuse.lpr`; zIPC is a C++17 shared library using Boost.Interprocess headers; mimalloc is a C shared library pinned to 1.15.6 for this release.

- **Pin FPC to 3.3.1.** Mixing 3.2.2 RTL units causes `PPU Invalid Version 207 expecting 208` or `Can't find unit system`. Keep a separate FPC source tree per target during cross builds so `rtl/units` and `packages/*/units` for different CPUs never overwrite each other.
- **Control FPC search paths explicitly.** For non-native targets always pass `-n` to ignore the host `fpc.cfg`, then specify `-XR <sysroot>`, `-Fl <library-dir>`, `-Fu <RTL and package unit dirs>`, `-FU <unit output>` and `-FE <artifact output>`.
- **Wait for all package units.** LingoFuse needs `rtl-objpas`, `fcl-base`, `fcl-json`, `fcl-net`, `rtl-generics`, `paszlib` and related packages. Let `make all CROSSINSTALL=1` finish its package phase before linking; otherwise you will see missing `Variants`, `Contnrs`, `netdb`, `fpjson` or `jsonparser`.
- **Build shared code with PIC.** Pass `OPT="-fPIC"` to the FPC cross build and `-fPIC -Xs` when linking LingoFuse. Inspect `TEXTREL` with `readelf -d`; FPC-generated RTL may still carry absolute relocations. Linux can load it, but record the finding; FreeBSD requires `-z notext` at link time.
- **zIPC flags.** Use `-std=c++17 -O2 -fPIC -shared` with `z_ipc_api.cpp z_ipc_client_impl.cpp z_ipc_server_impl.cpp`, `-I<zIPC>/source`, and `-DBOOST_INTERPROCESS_MANAGED_OPEN_OR_CREATE_INITIALIZE_MAX_TRIES=1`; add `-pthread -lrt` on Linux. Boost is header-only here and needs no Boost libraries at link time.
- **mimalloc CMake flags.** Use `MI_BUILD_SHARED=ON`, `MI_BUILD_STATIC=OFF`, `MI_BUILD_OBJECT=OFF`, `MI_BUILD_TESTS=OFF`, `MI_OVERRIDE=OFF`; for cross builds add `MI_BIG_ENDIAN=OFF` and `MI_BIG_ENDIAN_EXITCODE=1` so CMake does not try to run a target binary. Package the shared library and headers, preserving the `libmimalloc.so.1.15` / `.so.1` / `.so` or `.dylib` symlink chain.

---

## 3. Linux family

### 3.1 Linux x86_64 native build

Use the pinned FPC 3.3.1 installation. A typical LingoFuse compile command is:

```bash
fpc -n @<fpc-prefix>/fpc.cfg -Mdelphi -O2 -fPIC -Xs \
  -Fu<LingoFuse>/pascal/zNetV2/source \
  -Fu<fpc-prefix>/lib/fpc/3.3.1/units/x86_64-linux/rtl \
  <all other x86_64-linux package unit dirs> \
  -Fl<mimalloc>/lib -FU<out>/units -o<out>/libLingoFuse.so \
  <LingoFuse>/src/LingoFuse.lpr
```

Three reminders: include `pascal/zNetV2/source` or zNetV2 units are missing; include every package unit directory, not just RTL; and avoid Windows-style backslashes in source or include paths. If FPC cannot find a source file on Linux, check path separators first.

zIPC and mimalloc build natively with host `g++` / `gcc`. Afterwards check `readelf -d` for `NEEDED` and `SONAME`, confirm `nm -D --defined-only libLingoFuse.so | grep -c ' LF_'` shows 59, and run a C/C++ smoke program that calls `LF_CreateData` / `LF_FreeData` through dynamic loading.

### 3.2 Linux ARM64, ARM32 and RISC-V64 cross builds

Install cross toolchains and QEMU user-mode:

```bash
apt-get install gcc-aarch64-linux-gnu g++-aarch64-linux-gnu \
  gcc-riscv64-linux-gnu g++-riscv64-linux-gnu \
  gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf qemu-user
```

Start each target from a clean FPC 3.3.1 source tree and use `make all CROSSINSTALL=1` to produce the cross compiler, RTL and package units together:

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

Pitfalls observed:

- Do not copy huge temporary test directories when duplicating the FPC tree; reserve enough disk space. Keep `utils/fpcm` and `utils/build`: missing them causes `fpcm` not found or an empty compiler command during the package phase.
- The cross compilers are `compiler/ppcrossa64`, `ppcrossrv64` and `ppcrossarm`. Put the matching cross bin directory first on PATH and pass `-XP<triplet>-`, `-XR<sysroot>` and `-Fl<GCC cross lib dir>` when compiling LingoFuse.
- ARM32 needs hard-float ABI flags on both sides: FPC uses `-CaEABIHF -CpARMV7 -CfVFPV3`; mimalloc uses `-march=armv7-a -mfpu=vfpv3 -mfloat-abi=hard`, with `CMAKE_SYSTEM_PROCESSOR=arm`.
- Build `-Fu` from every `packages/*/units/<target>` directory. `netdb.ppu` belongs to `fcl-net`; linking before package completion produces repeated missing-`netdb` errors.
- Before QEMU smoke, copy `libLingoFuse.so`, `libz_ipc.so` and `libmimalloc.so*` into one directory. Compile the C test with the cross `g++ -ldl`; link the zIPC test with `-L. -lz_ipc -lpthread -lrt`; run with `qemu-<arch> -L <sysroot> -E LD_LIBRARY_PATH=.`.

**RISC-V64 shared-library initialisation pitfall**: FPC 3.3.1 places the startup entry in `DT_INIT`, while older QEMU user-mode riscv64 loaders did not call `DT_INIT`. The library loaded but all Pascal units remained uninitialised, and the first global-object access crashed. Patch `rtl/linux/riscv64/si_dll.inc` in the FPC tree to add an idempotent guard around `_FPC_shared_lib_start` and register `FPC_SHARED_LIB_START` in `.init_array` while keeping the existing `DT_INIT`:

```pascal
var
  _fpc_shared_lib_initialized: boolean = false;

procedure _FPC_shared_lib_start(argc : dword;argv,envp : pointer); cdecl; public name 'FPC_SHARED_LIB_START'; public name '_start';
begin
  if _fpc_shared_lib_initialized then exit;
  _fpc_shared_lib_initialized := true;
  { original argument setup and PASCALMAIN call }
end;

procedure _fpc_shared_lib_init_array; assembler; nostackframe; public name 'FPC_SHARED_LIB_INIT_ARRAY';
asm
  .section ".init_array","a"
  .dc.a FPC_SHARED_LIB_START
  .text
end;
```

Rebuild the riscv64 RTL and LingoFuse, then confirm the table entry with `riscv64-linux-gnu-readelf -x .init_array libLingoFuse.so`. The boolean guard prevents double initialisation when both mechanisms are dispatched.

### 3.3 Linux LoongArch64 cross build

At build time Ubuntu had no installable `gcc-loongarch64-linux-gnu`, so the Loongson official cross toolchain (GCC 16.2.0) was used together with its sysroot; prepend its `bin` directory to PATH. Key points:

- FPC 3.3.1 already supports `loongarch64-linux`. Build with `CPU_TARGET=loongarch64 OS_TARGET=linux BINUTILSPREFIX=loongarch64-unknown-linux-gnu-`; pass `-XR<sysroot>` and library paths such as `-Fl<sysroot>/usr/lib64` and `-Fl<sysroot>/usr/lib64/gcc/loongarch64-unknown-linux-gnu/16.2.0` in `CROSSOPT`.
- Always pass `-n` and complete `-Fu` paths when compiling LingoFuse. Without `-n`, the host 3.2.2 `fpc.cfg` is loaded and produces `PPU Invalid Version 207 expecting 208`; without RTL/package paths you get missing `system` or `netdb`.
- It is easy to accidentally call host `/usr/bin/as`, which fails with `unrecognized option '-mabi=lp64d'`. Add `-XPloongarch64-unknown-linux-gnu-` and put the toolchain `bin` directory first on PATH so `loongarch64-unknown-linux-gnu-as` is selected.
- Build zIPC with the Loongson `g++` and host Boost headers; build mimalloc with the Loongson `gcc` through CMake with `CMAKE_SYSTEM_PROCESSOR=loongarch64`.
- Artifact checks: `file` reports `ELF 64-bit LSB shared object, LoongArch`; `readelf -d` lists `NEEDED libmimalloc.so.1`, `libc.so.6` and `SONAME libLingoFuse.so`; `nm -D --defined-only` counts 59 `LF_*` exports.
- QEMU caveat: the host's old `qemu-loongarch64-static` 6.x raised Illegal instruction even for an empty `main()`. QEMU 8.2.2 (Ubuntu 24.04 static package) passed both C ABI and zIPC smoke tests. This is still emulation; do not call it physical LoongArch validation.

---

## 4. macOS x64 and ARM64

macOS cross builds require three pieces: an Apple macOS SDK (14.2 was used here), Clang plus `ld64.lld`, and an FPC 3.3.1 compiler built for Darwin. Extract the SDK to a dedicated directory and pass `-isysroot <SDK>` everywhere.

### 4.1 zIPC

`clang++` can accidentally search the Linux host `/usr/include` and libstdc++, causing `bits/libc-header-start.h`, `cstddef` or `-lstdc++` failures. Force the SDK libc++ headers first and keep host headers only at the end for Boost:

```bash
clang++ -target x86_64-apple-macos11 -isysroot "$SDK" \
  -stdlib=libc++ -nostdinc++ -isystem "$SDK/usr/include/c++/v1" \
  -fuse-ld=lld -std=c++17 -O2 -fPIC -dynamiclib \
  -install_name @rpath/libz_ipc.dylib \
  -DBOOST_INTERPROCESS_MANAGED_OPEN_OR_CREATE_INITIALIZE_MAX_TRIES=1 \
  -idirafter /usr/include -I<zIPC>/source \
  <three zIPC cpp files> -o <out>/libz_ipc.dylib
```

For ARM64 replace `-target` with `arm64-apple-macos11`. Confirm the install name with `llvm-objdump --macho --dylib-id`; it should be `@rpath/libz_ipc.dylib`.

### 4.2 mimalloc

The upstream macOS prebuilt dylib did not line up cleanly with FPC's default Darwin link line and minimum-version marker; linking produced `undefined symbol: _mi_malloc` or version warnings. The reliable route is to build mimalloc 1.15.6 from source with the same Clang + SDK + CMake setup:

- Set `CMAKE_SYSTEM_NAME=Darwin`, `CMAKE_OSX_SYSROOT=<SDK>`, `CMAKE_OSX_DEPLOYMENT_TARGET=11.0`, and `CMAKE_OSX_ARCHITECTURES` to `x86_64` or `arm64`.
- Add `-target <arch>-apple-macos11 -fuse-ld=lld` to C/C++ flags, and `-stdlib=libc++ -nostdinc++ -isystem <SDK>/usr/include/c++/v1` to C++ flags.
- Pass `MI_BIG_ENDIAN=OFF` to skip the cross try-run; build shared only, no static library.

### 4.3 FPC cross compiler and linker wrappers

Duplicate the FPC source tree for Darwin and build x86_64 then aarch64 serially; do not run two builds writing the host compiler in the same tree concurrently:

```bash
make all CROSSINSTALL=1 CPU_TARGET=x86_64 OS_TARGET=darwin \
  PP=<fpc-prefix>/bin/fpc OPT="-fPIC" \
  CROSSOPT="-XR$SDK -Fl$SDK/usr/lib -Fl$SDK/usr/lib/system -XLL"
```

Key lessons:

- The switch that enables `ld64.lld` is `-XLL`, not `-Cl`. Putting `-Cl` into `OPT` is parsed as another option and breaks the RTL build.
- FPC invokes `<cpu>-darwin-clang`, `<cpu>-darwin-ld64.lld` and `<cpu>-darwin-strip`. Put wrapper scripts in a user-writable directory first on PATH; if a system directory is root-owned, switch to a writable prefix instead of retrying writes there.
- `x86_64-darwin-clang` and `aarch64-darwin-clang` should `exec clang -target x86_64-apple-macos11 "$@"` and `-target arm64-apple-macos11 "$@"` respectively; point strip at `llvm-strip`.
- FPC passes the legacy linker arguments `-macosx_version_min 10.8.0` (or `-macos_version_min` on ARM64), while `ld64.lld` 14 expects `-platform_version macos <min> <sdk>`. The wrapper must translate both spellings to `-platform_version macos 11.0 14.2`, taking care not to corrupt the remaining argument list while skipping the consumed value.
- When linking LingoFuse pass `-k-install_name -k@rpath/libLingoFuse.dylib` and explicitly pass `-k<mimalloc>/lib/libmimalloc.1.15.dylib`. The resulting dependency is then recorded as `@rpath/libmimalloc.1.dylib`, matching the symlink in the package.
- Post-build checks: `llvm-objdump --macho --dylib-id` should report `@rpath/libLingoFuse.dylib`; `--dylibs-used` should include `@rpath/libmimalloc.1.dylib` and `/usr/lib/libSystem.B.dylib`; `llvm-nm -g | grep -c '_LF_'` should be 59.
- A small C client built with Clang + SDK and linked against the three packaged dylibs proves symbol and install-name correctness only. Runtime testing on real macOS hardware is still required.

---

## 5. FreeBSD x64

FreeBSD cross building needs the FreeBSD 14.5 sysroot, Clang/lld, compatible libc++ headers, an FPC FreeBSD runtime, and tool-name wrappers.

### 5.1 Sysroot and C++ headers

- Download `14.5-RELEASE/base.txz` from the official site or a mirror and extract it as the sysroot. Verify `usr/include/stdio.h`, `lib/libc.so.7`, `usr/lib/libc++.so.1` and `libexec/ld-elf.so.1`.
- Clang 14 using the FreeBSD 14.5 libc++ headers directly hits new-builtin incompatibilities such as `_LIBCPP_NAMESPACE_VISIBILITY` and `__remove_cv`. Patching sysroot headers one by one is brittle. Install Debian/Ubuntu `libc++-14-dev` and compile with `-nostdinc++ -isystem /usr/lib/llvm-14/include/c++/v1` so headers match Clang 14, while linking against the sysroot's `libc++.so.1` and `libcxxrt.so.1`.
- zIPC build command:

```bash
clang++ -target x86_64-unknown-freebsd14.5 --sysroot=<sysroot> \
  -stdlib=libc++ -nostdinc++ -isystem /usr/lib/llvm-14/include/c++/v1 \
  -fuse-ld=lld -std=c++17 -O2 -fPIC -shared \
  -Wl,-soname,libz_ipc.so \
  -DBOOST_INTERPROCESS_MANAGED_OPEN_OR_CREATE_INITIALIZE_MAX_TRIES=1 \
  -idirafter /usr/include -I<zIPC>/source \
  <three zIPC cpp files> -o <out>/libz_ipc.so
```

The resulting `libz_ipc.so` depends on `libc++.so.1`, `libcxxrt.so.1`, `libm.so.5`, `libgcc_s.so.1` and `libc.so.7`; all come from the FreeBSD base system and are not bundled.

### 5.2 mimalloc and the Pascal source branch

Build mimalloc with a CMake toolchain setting `CMAKE_SYSTEM_NAME=FreeBSD`, `CMAKE_SYSROOT=<sysroot>`, Clang target `x86_64-unknown-freebsd14.5`, `-fuse-ld=lld`, and the libc++14 header options above; build shared 1.15.6 only.

`pascal/zNetV2/source/mimalloc4p.pas` previously selected `libmimalloc.so` only under `LINUX`, so FreeBSD hit `Unsupported platform`. The guard is now:

```pascal
{$ELSEIF Defined(LINUX) or Defined(FREEBSD) or Defined(BSD)}
  mimalloc_Lib = 'libmimalloc.so';
```

Preserve the file's UTF-8 BOM and CRLF when editing so the diff stays one line.

### 5.3 FPC cross compiler and tool wrappers

- Build FPC 3.3.1 from a clean tree with `CPU_TARGET=x86_64 OS_TARGET=freebsd`, `BINUTILSPREFIX=x86_64-freebsd-`, producing `ppcrossx64`. Compile LingoFuse with `-Tfreebsd -dFPC_USE_LIBC`, `-XR<sysroot>`, `-Fl<sysroot>/usr/lib`, `-Fl<sysroot>/lib` and `-Fl<mimalloc>/lib`.
- Install wrappers in a user-writable directory first on PATH:
  - `x86_64-freebsd-as`: drop `--64` / `-64`, then exec `clang -target x86_64-unknown-freebsd14.5 --sysroot=<sysroot> "$@"`.
  - `x86_64-freebsd-ld`: drop GNU emulation arguments `-m elf_x86_64` / `elf_x86_64_fbsd` and `--sysroot`, then exec `ld.lld --target=x86_64-unknown-freebsd14.5 --sysroot=<sysroot> "$@"`. `ld.lld` 14 does not know the `elf_x86_64_fbsd` emulation name.
  - `ar`, `ranlib` and `strip` point to `llvm-ar`, `llvm-ranlib` and `llvm-strip`.
- FPC output still carries `DF_TEXTREL`; link with `-z notext`. The final `libLingoFuse.so` has SONAME `libLingoFuse.so`, depends on `libmimalloc.so.1`, `libthr.so.3` and `libc.so.7`, and exports 59 `LF_*` symbols.
- `file` should show `ELF 64-bit LSB shared object, x86-64, version 1 (FreeBSD), for FreeBSD 14.5`; check NEEDED/SONAME with `readelf -d` and exports with `nm -D --defined-only`. `TEXTREL` means page permissions may matter at load time; validate on a real FreeBSD 14.x host before claiming production readiness.

---

## 6. Validation, packaging and release checklist

For every new platform or dependency upgrade:

1. Build `libLingoFuse`, `libz_ipc` and `libmimalloc`.
2. On ELF targets run `file`, `readelf -d`, and `nm -D --defined-only | grep ' LF_' | wc -l`; on macOS run `file`, `llvm-objdump --macho --dylib-id --dylibs-used`, and `llvm-nm -g`.
3. Where execution is possible, run the C ABI smoke (create/free data handle, write/read buffer, generate app name) and the zIPC create/destroy server handle test; for cross targets run under QEMU user-mode and keep the output.
4. Use the uniform package layout `lib/`, `include/`, `README.txt`; use `zip -yr` to preserve symlinks, verify with `unzip -tq`, and record SHA-256.
5. Record the boundary for each package: native PASS, QEMU PASS, or compile/link check only. Never mix the three.
6. After uploading the Release, download it back to the release host and compare SHA-256, asset count and release notes.

---

## 7. Troubleshooting quick reference

- `PPU Invalid Version 207 expecting 208`: FPC 3.2.2 units leaked into a 3.3.1 build. Use `-n` and only 3.3.1 RTL/package directories.
- `Can't find unit Variants / Contnrs / netdb / fpjson`: not all `packages/*/units/<target>` dirs are in `-Fu`, or the cross `make all` has not reached the package phase.
- `unrecognized option '-mabi=lp64d'`: LoongArch selected host `/usr/bin/as`; add `-XPloongarch64-unknown-linux-gnu-` and prepend the toolchain PATH.
- `qemu-riscv64` crashes right after loading the library: the old QEMU loader skipped FPC's `DT_INIT`; patch `si_dll.inc` to register `.init_array` with an idempotent guard.
- macOS `cstddef file not found` / `library not found for -lstdc++`: host C++ headers/libraries were not isolated; use `-nostdinc++ -isystem <SDK>/usr/include/c++/v1 -stdlib=libc++`, and put Boost headers behind `-idirafter`.
- macOS `ld64.lld` argument error: FPC passed `-macosx_version_min` / `-macos_version_min`; translate it to `-platform_version macos 11.0 14.2` in the wrapper.
- macOS undefined `_mi_malloc`: FPC still searches `libmimalloc.dylib` while the package has `libmimalloc.1.15.dylib`; pass `-k<full-path>/libmimalloc.1.15.dylib` explicitly and set the `@rpath` install name.
- FreeBSD libc++ header errors about new builtins: do not patch the sysroot; install `libc++-14-dev` and point `-nostdinc++` at the matching headers.
- FreeBSD `ld.lld: unknown emulation: elf_x86_64_freebsd` or `-z notext` failure: wrap `x86_64-freebsd-ld` to strip GNU `-m` emulation arguments and invoke `ld.lld --target=...`; confirm `-z notext`.
- FreeBSD `Unsupported platform`: add `FREEBSD` / `BSD` to the library-name branch in `mimalloc4p.pas`.

---

## 8. Maintenance notes

- This document matches the pinned versions FPC 3.3.1 and mimalloc 1.15.6. Upgrading either should trigger all ten builds and an update of the validation matrix.
- Record the sysroot, SDK, libc++ and cross-GCC versions used for Linux, macOS and FreeBSD cross builds; do not assume ABI compatibility across versions.
- Upgrade the runtime trio together. The package filenames and dynamic-loading names of LingoFuse, zIPC and mimalloc are coupled; replacing only one can break loading.
- When adding a platform, first add a row to the matrix above, then update the Chinese/English README cross-platform table and the Release notes.