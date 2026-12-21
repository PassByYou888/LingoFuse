# LingoFuse · Nim 绑定

LingoFuse 是一个跨语言、跨进程的 RPC / IPC 地基：核心用 Delphi 编写，导出一个纯 C ABI 的
`LingoFuse64.dll`，各语言只需绑定这 59 个导出函数即可与其它任何语言互通。

本目录是 **Nim 语言的官方绑定**，与 `cpp/`、`go/`、`py/`、`rust/`、`pascal/` 等 21 个语言
目录处于同一层级，遵循同一套约定：

- 三进程模型（coordinator / node / caller）
- `add(int32,int32)->int32`、`inv_seri(...)` 六类型反向序列化
- 默认 endpoint `ipc:cross`、默认 app 名 `demo`
- 全部小端、字符串 UTF-8 + 单个 NUL、JSON compact 且禁止 `\uXXXX`

绑定面向 Nim 2.x（在 2.2.6 / amd64 / Windows 上实测），**不依赖任何第三方 nimble 包**。

---

## 目录结构

- `nim/src`
- `nim/src/lingofuse.nim` — 顶层入口，re-export 全部子模块
- `nim/src/lingofuse`
- `nim/src/lingofuse/sys.nim` — 原始 C ABI：59 个导出 + typed 读写 helper
- `nim/src/lingofuse/errors.nim` — 异常层次（LfLibraryError / LfHandleError / ...）
- `nim/src/lingofuse/datahandle.nim` — DataHandle：RAII 包装、游标、typed 读写
- `nim/src/lingofuse/io.nim` — JSON / 字符串 / 字节 I/O、wire 校验
- `nim/src/lingofuse/apphandle.nim` — AppHandle：注册回调、trampoline、P2P 注册
- `nim/src/lingofuse/options.nim` — typed 选项访问器 + 标准客户端配置
- `nim/src/lingofuse/framework.nim` — prepare / call / notify / status / shutdown
- `nim/src/lingofuse/async.nim` — 异步调用
- `nim/src/lingofuse/networkevents.nim` — 网络连接/断开事件
- `nim/examples`
- `nim/examples/cross_service.nim` — coordinator（只建 IPC 服务，不注册 API）
- `nim/examples/cross_node.nim` — node（注册 add / inv_seri）
- `nim/examples/cross_call.nim` — caller（正确性 + 负载）
- `nim/tests`
- `nim/tests/testutil.nim` — 自建断言框架（失败必须返回非 0 退出码）
- `nim/tests/test_sys.nim` — 27 断言：字节级 wire format
- `nim/tests/test_datahandle.nim` — 24 断言：句柄生命周期 / 大 payload
- `nim/tests/test_io.nim` — 18 断言：JSON 契约 / 容错读
- `nim/tests/test_errors.nim` — 10 断言：异常层次
- `nim/tests/test_localcall.nim` — 14 断言：同进程注册 + 本地调用
- `nim/tests/test_e2e.nim` — 16 断言：真实 IPC 往返
- `nim/_lf_env.ps1` — 四个脚本共用的路径/工具链解析库
- `nim/check_env.ps1` — 只探测环境
- `nim/build.ps1` — 只编译
- `nim/clean.ps1` — 只清 temp
- `nim/test.ps1` — 只测试

所有产物（exe、nimcache、日志）只会出现在 `nim/temp/` 下，`src/`、`examples/`、`tests/`
永远是干净的。

---

## 环境要求

| 项 | 要求 | 说明 |
|---|---|---|
| Nim | >= 2.0 | 绑定使用 ORC 内存模型与 `std/endians`；1.x 未验证 |
| C 后端 | 可用的 mingw-w64 gcc | **注意**：FPC 自带的 `gcc 2.95`（`C:\lazarus\fpc\...\x86_64-win64`）没有 Windows SDK 头文件，不能用 |
| 运行时 | `LingoFuse64.dll` + `z_ipc_64.dll` + `mimalloc64.dll` | 默认从 `<repo>/Binary` 取 |

脚本不会写死任何绝对路径：`check_env.ps1` 会依次尝试 `-NimPath`、`$env:LF_NIM`、
`$env:NIM_HOME`、PATH、`C:\nim-*\bin` 等位置；gcc 的每个候选都会**实际编译一个包含
`<windows.h>` 的小文件**来验证，而不是只看版本号。整个 `nim/` 目录可以整体拷到任何机器
上直接使用。

可选：`$env:LF_PYTHON` 指向 python.exe，用于跨语言互调矩阵的 Python 一侧。

---

## 快速开始

```powershell
cd nim

# 1. 确认环境（不编译、不写文件）
.\check_env.ps1

# 2. 编译 examples + tests 到 temp\build
.\build.ps1

# 3. 跑全部测试（单元 + e2e + 跨语言矩阵）
.\test.ps1 -SkipBuild

# 4. 清空 temp
.\clean.ps1
```

常用变体：

```powershell
.\build.ps1 -Release:$false      # debug 构建
.\build.ps1 -What tests          # 只编译测试
.\test.ps1 -NoInterop            # 只跑 Nim 自己的部分（约 20 秒）
.\test.ps1 -SkipUnit -SkipE2E    # 只跑跨语言矩阵
.\test.ps1 -Only 'CppNode'       # 只跑名字匹配的互调场景
.\clean.ps1 -RemoveDir           # 连 temp 目录一起删掉
```

退出码：`0` 成功，`1` 失败（脚本会把每一层的结果打成一张表）。

---

## 三进程 Demo

```powershell
# 终端 1：coordinator
.\temp\build\cross_service.exe --endpoint:ipc:cross --seconds:60

# 终端 2：node
.\temp\build\cross_node.exe --endpoint:ipc:cross --app:demo --seconds:55

# 终端 3：caller
.\temp\build\cross_call.exe --endpoint:ipc:cross --app:demo --rounds:20
```

`cross_call` 先做正确性阶段（10 次 `add` + 1 次 `inv_seri` 六类型往返），再做负载阶段并
打印 `calls/s`。默认参数与其它语言的 demo 完全一致，因此可以任意替换成 C++ / Python /
Pascal 的对应程序。

---

## API 概览

```nim
import lingofuse

# --- 生命周期 -------------------------------------------------------------
if not isLoaded(): quit(1)          # DLL 是否可加载
setQuiet(true)
setOverlapConnection(true)
setWaitConnectionReadyOk(true)
resetPrepare()
discard prepareClient("ipc:cross", nil)
discard prepareDone()               # 每进程只返回一次 true，第二次 false 不算失败

# --- 必须等 API 广播到达，否则第一次 call 会拿到空句柄 ---------------------
if not waitForApi("demo", "add", 20000): quit(3)

# --- 调用 -----------------------------------------------------------------
let p = newDataHandle("add")
p.writeInt32(3)
p.writeInt32(4)
let r = call("demo", p, 5000)       # 同步族：r 归调用方所有
if r.size == 4: echo r.readInt32
r.close()
p.close()

# --- 注册（node 侧） -------------------------------------------------------
let app = newAppHandle("demo")
app.registerCall("add", proc(input, output: DataHandle) =
  output.writeInt32(input.readInt32 + input.readInt32))

# --- 选项 -----------------------------------------------------------------
applyStandardClientProfile("ipc:cross")   # Quiet + Overlap + Wait_ReadyOk + 超时
```

服务端也可以完全不 `PrepareClient`：coordinator 只 `prepareService`，node 才 `prepareClient`。
同一进程既做 service 又做 client（同一 endpoint）会破坏发现机制，实测会一直
`"App" no connection`。

---

## 关键设计点

**1. 句柄所有权是唯一必须记住的规则**

| 来源 | 谁释放 |
|---|---|
| `call` / `callUid` / `callP2PName` / `localCall` 的返回值 | **调用方**，必须 `close()` |
| 异步回调参数 `result` | **框架**，回调返回即释放，禁止 `close()` |
| 回调参数 `input` / `output` | 框架，禁止 `close()` |

混用就是 use-after-free 或 double-free。`DataHandle.close` 是幂等的，所以"多关一次"
比"忘记关"安全。

**2. 回调跑在 C4 worker 线程上**

回调是 `{.cdecl.}` 的静态 trampoline，内部调用用户闭包。实测 Nim 2.2.6 的 ORC 在
worker 线程里分配字符串/打印日志是安全的（共享堆 + 原子引用计数），因此不需要像
Julia/R 那样把回调转成队列再回到主线程。但：

- 用户闭包里**抛出的异常必须被吞掉**——trampoline 已经 `except CatchableError` 全捕获，
  并记入 `takeCallbackErrors()`，绝不跨 C 边界抛。
- 不要在回调里做长耗时操作，否则会阻塞该 worker。

**3. 时序坑：`prepareDone` 之后不能立刻 call**

API 广播（mesh 视图）需要约 2–3 秒传播。在这个窗口内 `call` 会**立即**返回空句柄
（`size == 0`），看起来像对端挂了。正确做法是轮询 `checkApi` / 用 `waitForApi`。
`cross_call.nim` 里注释标了 CRITICAL 的那段就是为此。

**4. 同步调用是 tick 驱动的，约 160–200 ms/次**

这不是语言问题。单线程同步 `call` 受库内部 tick 粒度限制，约 5 calls/s；32 线程并发
可以达到 157 calls/s（见下表）。需要高吞吐时用 `asyncCall` 或开多线程，而不是指望
单线程同步调用变快。

**5. 字符串与 JSON 的 wire 契约**

- 字符串：UTF-8 + 单个 `\0`。**读是容错的**：找不到 NUL 时返回全部剩余字节并把游标推到
  `size+1`（为兼容 HTTP bridge 之类的非标准来源）。
- JSON：必须 compact、非 ASCII 原样输出、**禁止 `\uXXXX` 转义**。`io.validateWireJson`
  会在发送前检查并直接报错，而不是让对端解析失败。
- 所有整数小端；`float32/float64` 用 IEEE-754 位模式。

**6. C 头文件里的 helper 不是导出函数**

`zig/c/LingoFuse.h` 里的 `LF_WriteInt32`、`LF_ReadString`、`LF_WriteUid` 等是 C wrapper 的
inline 实现，DLL 并不导出。绑定在 `sys.nim` 里用 `std/endians` 重新实现了全部同语义
helper，字节序在 `test_sys.nim` 里逐个断言（例如 `float32 1.0 -> 00 00 80 3F`、
`"中文" -> E4 B8 AD E6 96 87 00`）。

---

## 验证结果

### 单元 + 端到端（Nim 自身）

| 套件 | 断言 | 结果 |
|---|---|---|
| `test_sys` | 27 | 全绿 |
| `test_datahandle` | 24 | 全绿 |
| `test_io` | 18 | 全绿 |
| `test_errors` | 10 | 全绿 |
| `test_localcall` | 14 | 全绿 |
| `test_e2e` | 16 | 全绿 |
| **合计** | **109** | **全绿，退出码 0** |

### 跨语言互调矩阵（实测）

| 方向 | 对端 | 结果 |
|---|---|---|
| Nim caller → Nim node | 本绑定 | 正确性 11/11 + 负载 15/15 全对 |
| Nim caller → C++ node | `Binary/CrossNode.exe` | 正确性 11/11 + 负载 15/15 全对 |
| C++ caller（32 线程）→ Nim node | `Binary/CrossCall.exe` | `total 1584 / success 1584 (100%) / failed 0`，155.8 calls/s（另一次运行 1600/1600，157.3 calls/s） |
| Nim caller → Python node | `py/cross/cross_node.py` | 正确性 11/11 + 负载 12/12 全对 |
| Nim caller → Pascal node | `pascal/cross_demo/cross_node.exe` | 正确性 11/11 + 负载 12/12 全对 |
| Pascal caller → Nim node | `pascal/cross_demo/cross_call.exe` | 数十次 `add` 与 `inv_seri` 全部正确 |

"正确性 11/11" 指 10 次 `add` 加 1 次 `inv_seri` 六类型往返（`uint8/uint16/uint32/uint64/string/float32`
反向回传）全部匹配；`inv_seri` 的实际回显是
`[3.5, "跨语言-Nim-ok", 18446744073709551615, 4294967295, 65535, 255]`，与发送值逐字节一致。

### 为什么没有"Nim node ← Python caller"

仓库里的 `py/cross/cross_call.py` 是 single-threaded、且不等 API 广播就发第一次调用，
在 10 秒窗口内经常一次都拿不到结果；这属于 Python demo 的行为，与 Nim 绑定无关。
所以 Python 方向改为验证 **Nim caller → Python node**（该方向稳定且能覆盖六类型）。
如需补全，把 `cross_call.py` 的 `Wait_Connection_ReadyOk` 打开即可。

---

## 已知坑速查

- `PrepareDone` 每进程只返回一次 `1`，第二次 `0` **不是**失败。
- `LF_FreeData` 在模拟主线程未运行时是 no-op，不要靠它判断句柄是否有效。
- `LF_Get_P2P_UID` 返回的指针约 5 秒后自动释放，**必须立即拷贝**（绑定里的 `callerUid`
  已经做了 side-data 拷贝）。
- `TP2P_UID` 作为参数是 32 字节按值传递（走栈），作为返回值是 `const*`——两种角色，
  绑定分别用 `lfWriteUid` / `lfReadUid` 处理。
- 选项键里 `No_Reponse_Cmd_NULL_Flush_Threshold` 的 `Reponse` 是库里就有的拼写，不要"修正"。
- Nim 里 `method`、`addr`、`out` 是关键字，绑定的参数名因此是 `methodName`、`endpointAddr`、
  `dst`；标识符不能以下划线结尾。
- 同一个 endpoint 上残留的僵尸 IPC 队列会被库自动清理，但会让启动慢几秒；`clean.ps1`
  和每个脚本开头都会先杀掉残留 demo 进程。

---

## 与其它语言实现的一一对应

| 概念 | Nim | C++ | Python | Pascal |
|---|---|---|---|---|
| 底层 ABI | `sys.nim` | `LingoFuse.h` | `lingofuse/_lf_native.py` | `LingoFuse.pas` |
| 句柄 | `DataHandle` (ref object) | `DataHandle` (RAII) | `DataHandle` (context manager) | `TDataHandle` (record) |
| App | `AppHandle` | `App` | `App` | `TApp` |
| 错误 | 异常层次 `LfError` | `std::runtime_error` | `LingoFuseError` | `Exception` |
| 三进程 demo | `examples/cross_*.nim` | `cpp/CrossDemo` | `py/cross` | `pascal/cross_demo` |
