# LingoFuse Elixir 绑定

LingoFuse 是一个多语言、多平台的 IPC / 分布式 RPC 框架，仓库里已经有
C++、Python、Pascal、Go、Rust、Erlang 等二十种语言的绑定。本目录是
**Elixir 绑定**：通过 NIF 直接调用 `LingoFuse64.dll` 的 C ABI，因此与其它绑定
在字节层面完全互通 —— 一个 Elixir 节点可以被 Python、Pascal、C++ 的客户端
调用，反之亦然。

```mermaid
flowchart TD
    E["Elixir 代码<br/>LingoFuse / Framework / AppHandle / DataHandle / Dispatcher"] -->|"NIF（c_src/lingofuse_nif.c，含自身的关系表与回调派发）"| L["lf_loader.c<br/>运行时加载并校验 60 个导出符号"]
    L --> D["LingoFuse64.dll<br/>与所有其它语言共用同一个原生库"]
```

## 环境要求

| 项目 | 要求 |
| --- | --- |
| Elixir | 1.15 以上（实测 1.20.5 / OTP 29） |
| Erlang/OTP | 27 以上（需要 `:json` 模块），头文件 `erl_nif.h` |
| C 编译器 | `clang`、`gcc` 或 MSVC `cl` 之一（可用 `LINGOFUSE_CC` 指定） |
| 原生库 | `LingoFuse64.dll`（Linux/macOS 为 `liblingofuse.so` / `.dylib`） |

原生库按以下顺序查找，找到即止：

1. 环境变量 `LINGOFUSE_LIB`（完整文件路径）
2. 环境变量 `LINGOFUSE_LIB_DIR`（目录）
3. NIF 自身所在目录
4. 当前工作目录
5. 系统搜索路径（PATH / 动态库路径）

找不到时 `LingoFuse.Framework.info/0` 会返回 `status: :error`，
`LingoFuse.Native.nif_last_error/0` 给出具体原因（含 `GetLastError`）。

## 构建

三种方式，效果等价：脚本 / mix / 自动。

```powershell
.\check_env.ps1             # 先体检：Elixir / Erlang / 编译器 / 原生库 / 产物
.\build.ps1                 # 预检 → mix compile → 构建 NIF → 校验产物
.\build.ps1 -Clean -Force   # 先清理，再强制重建
.\build.ps1 -SkipNif        # 没有 C 编译器的机器上只编 Elixir
```

```bash
mix lingofuse.build_nif          # 增量构建 nif/lingofuse_nif.dll
mix lingofuse.build_nif --force  # 强制重建
```

也可以不显式构建：`LingoFuse.Native` 在首次加载时会自动构建（源码存在且产物
过期时）。中间产物放在 `temp/build/`，最终产物是 `nif/lingofuse_nif.dll`。

脚本 `check_env.ps1` / `build.ps1` / `test.ps1` / `clean.ps1` 与其它语言绑定
（erlang、go、rust、julia 等）保持同一套约定：`check_env.ps1` 是**纯诊断**，
把环境快照打到屏幕并默认存一份到 `temp/check_env_report.txt`，**永远退出 0**
（要门禁用它旁边的 build/test）；`build.ps1` 只做构建并校验产物，`test.ps1`
跑测试并解释退出码，`clean.ps1` 按 `默认 / -Deep / -All` 三层清理且支持
`-DryRun`。四者都只用相对于脚本自身的路径，因此整个目录可以随意复制。环境变量
`LINGOFUSE_CC`（指定 C 编译器）与 `LINGOFUSE_SKIP_NIF`（跳过 NIF）在脚本和
Mix 任务里的语义完全一致。

### 把目录拷到别处独立运行

四个脚本不接受任何"调用者在哪个目录"的假设：`-File`、`-ReportPath` 这类相对
参数一律解析到**脚本所在目录**，报告和中间物也落在那棵目录树里。所以下面这样用
都成立，工作目录在哪都无所谓：

```powershell
<system>\> <lingofuse-root>\Elixir\build.ps1          # 绝对路径调用
<lingofuse-root>\Elixir> .\test.ps1             # 站进去用相对路径
<workspace>> ..\copy\Elixir\check_env.ps1 -NoSave
```

脚本之外还有两个**运行期**依赖，拷走时按需一并带上（都不是脚本能替你解决的）：

1. **原生库**：`nif/lingofuse_nif.dll` 加载 `LingoFuse64.dll` 时按
   `LINGOFUSE_LIB` → `LINGOFUSE_LIB_DIR` → `nif/` → 当前工作目录 → `PATH`
   的顺序查找。把 `LingoFuse64.dll`（连同 `z_ipc_64.dll`、`mimalloc64.dll`）
   放进 `nif/`，或者设 `LINGOFUSE_LIB` 指过去，或者加进 `PATH`，三者任选其一。
   `check_env.ps1` 第 5 段会把这个顺序和每一步的命中情况打出来。
2. **Python 对端**：`test/interop_python_test.exs` 与 `service_interop_test.exs`
   里的 Python 那一条会从脚本往上三级找 `py/lingofuse`。目录被单独拷走时找不到，
   这 5 个用例会**跳过并说明原因**，其余 47 个照跑；想跑全就把它放在原布局
   （`<父目录>/py`），或者设 `LINGOFUSE_PY_ROOT` 指向含 `lingofuse/` 的目录。


> **为什么产物在 `nif/` 而不是 OTP 惯例的 `priv/`？**
> Mix 每次编译都会把 `priv/` 递归复制到 `_build/lib/<app>/priv`。本仓库位于
> SMB 共享盘（X:），该卷不支持符号链接，且目录删除不可靠，于是第二次
> `mix compile` 必然因复制失败而中断。`nif/` 不被 Mix 管理，构建可重复；
> 加载器同时仍会查找 `priv/lingofuse_nif`，所以打成 Hex 包或放进 release 时
> 依旧可用。

## 快速开始

### 1. 发布一个服务

```elixir
{:ok, _} = LingoFuse.start_link()

app = LingoFuse.new_app("Demo", "elixir demo")

:ok = LingoFuse.handle(app, "add", fn request ->
  <<a::little-signed-32, b::little-signed-32>> = request.payload
  <<a + b::little-signed-32>>
end)

LingoFuse.Framework.reset_prepare()
{:ok, _} = LingoFuse.Framework.prepare_service("ipc:demo", "ipc:demo")
{:ok, _} = LingoFuse.Framework.prepare_client("ipc:demo", app)
:ok = LingoFuse.Framework.prepare_done()
```

### 2. 调用别的语言的节点

```elixir
# Python 节点注册了 app "py_peer" 的 "add"
{:ok, <<12::little-signed-32>>} =
  LingoFuse.call("py_peer", "add", <<5::little-signed-32, 7::little-signed-32>>)
```

## 模块划分

| 模块 | 作用 |
| --- | --- |
| `LingoFuse` | 门面 + 监督树（Task.Supervisor / Dispatcher / NetworkEvents） |
| `LingoFuse.Framework` | 网络准备、远程调用、查询、关闭 |
| `LingoFuse.AppHandle` | 应用句柄与 API 注册 |
| `LingoFuse.DataHandle` | 负载缓冲区：定长整数、字符串、JSON、位置/长度 |
| `LingoFuse.Dispatcher` | 入站请求到 Elixir handler 的路由（每个请求一个 task；`ordered: true` 时按到达顺序串行） |
| `LingoFuse.StatusLog` | 原生状态环的**串行**读取器（64KB 静态缓冲不能多线程并发读） |
| `LingoFuse.LogBridge` | Elixir 日志 ↔ LF 状态流双向桥（显式开启） |
| `LingoFuse.Options` | 运行时选项的类型化访问 |
| `LingoFuse.NetworkEvents` | 连接/断开事件订阅 |
| `LingoFuse.LfIo` | 线上格式（NUL 帧）与 JSON 策略（唯一真源） |
| `LingoFuse.Native` | NIF 原始接口（逃生舱） |

## 线上格式（与其它绑定一致）

| 类型 | 编码 |
| --- | --- |
| `int8..uint64` | 小端定长 |
| `single` / `double` | IEEE754 小端 |
| 字符串 | UTF-8 + `\0` |
| JSON | 紧凑、UTF-8 字面（不转义 `\uXXXX`）、不转义 HTML、末尾 `\0` |
| API 名 | 放在 `DataHandle` 创建时的 method name 上，是应用内的路由键 |

## 语义要点

* `Framework.call/3` 在超时或对端无应答时返回 `{:error, :timeout}`：LingoFuse
  用**空句柄**（size 为 0）而不是 NULL 表示失败，所以"故意返回空"和"超时"
  在协议层无法区分。
* `Framework.prepare_done/0` 每个进程只有第一次返回 `:ok`，第二次返回
  `{:error, :already_started}`，框架在两种情况下都在运行。
* 应用/API 在网格中的可见性靠周期性广播，通常 1~3 秒。刚注册就调用可能得到
  空应答，请用 `Framework.api?/2` 轮询（测试里就是这么做的）。
* `Framework.exit_main_thread/0` 会冲刷全部句柄，包括永久句柄；调用后不要再触碰
  任何 `DataHandle`。本绑定用"代数"标记这些句柄：再访问会抛 `ArgumentError`，
  `DataHandle.close/1` 变成安全的空操作，不会二次释放。
* 同一个地址只允许一个客户端，除非先 `LingoFuse.Options.put_overlap_connection(true)`。
* **超时等于链路失效**，不只是"这一次失败"：原生传输同一时刻只允许一条请求在飞，
  超时不会复位该标志，后续请求会排队但发不出去。恢复方式是重建链路
  （`exit_main_thread` → `shutdown` → `reset_prepare` → `prepare_*` → `prepare_done`），
  见 `test/lifecycle_test.exs`。
* **状态日志必须串行读**：`LF_GetStatus` 返回的是共享的 64KB 静态缓冲。请用
  `Framework.status/0`（一条）或 `Framework.drain_status/1`（一批），它们都走
  `LingoFuse.StatusLog` 单进程；直接调 `Native.get_status/0` 会绕过这层保护。
* **选项与状态写入是异步生效的**：主线程运行时 `LF_SetOption`/`LF_PostStatus` 被投递给
  它，下一行读回来的还是旧值。要么在 `prepare_done/0` 之前设选项，要么轮询。
* 入站 handler 默认并发执行，**`sequenced_notify` 只保证投递有序**。需要执行有序时用
  `ordered: true` 注册该 API。
* **退出前请 `Framework.shutdown/0`**。原生库持有 OS 线程，`System.halt/1` 不跑
  `at_exit` 也不跑 NIF 卸载；带着运行中的网格 halt 会在拆除阶段触发访问违例
  （退出码 `0xC0000005`，且无 `erl_crash.dump`）。`Application.stop/1` 会自动关闭，
  但 halt 路径只能由调用方保证。
* 排障开关：设置环境变量 `LINGOFUSE_NIF_DEBUG=1` 后，NIF 会向 stderr 打印
  `[lf_nif] ...` 行（注册/派发失败原因）。默认关闭，问题定位完去掉该变量即可，
  不影响任何正常路径。* 语义与原生文档的逐条对照见 [SEMANTICS.md](SEMANTICS.md)。

## 跨语言示例

```
mix run examples/cross_service.exs      # 注册中心（ipc:cross）
mix run examples/cross_node.exs         # Elixir worker 节点（app "demo"）
mix run examples/cross_call.exs 5       # Elixir 客户端，调用任意语言的 "demo"
```

这三个脚本与 `py/cross/` 下的 `cross_service.py`、`cross_node.py`、`cross_call.py`
一一对应，可以任意混搭：Python 的客户端可以直接调用 Elixir 节点，Elixir 客户端
也可以调用 Python 或 Pascal 节点。

## 测试

```powershell
.\test.ps1                                  # 需要时先建 NIF，再跑全量 52 例
.\test.ps1 -File test/interop_python_test.exs -Trace
.\test.ps1 -RequireNative                   # CI：不自动构建，缺产物直接失败
.\test.ps1 -Log                             # 额外留一份日志到 temp/logs/
```

```bash
mix test                    # 全量：单元 + 跨语言互通
mix test test/interop_python_test.exs
mix test test/interop_pascal_test.exs
```

`test.ps1` 多做三件 `mix test` 不会做的事：跑之前清掉上次崩溃残留的 Mix 锁目录
（否则编译报 `permission denied`）；产物缺失时自动建一次；把退出码
`0xC0000005` 单独解释成"VM 退出时网格还活着"，而不是含糊的失败码。

跨语言测试会自行拉起真实的对端进程：

| 测试文件 | 对端 | 方向 |
| --- | --- | --- |
| `test/interop_elixir_test.exs` | 另一个 BEAM 进程 | Elixir → Elixir（含 UID 定向调用、64 条 sequenced FIFO） |
| `test/interop_python_test.exs` | `test/support/py_peer.py`（官方 Python 绑定） | Elixir → Python |
| `test/interop_pascal_test.exs` | `test/support/pascal/lf_peer.pas`（lazbuild 构建） | Elixir → Pascal |
| `test/service_interop_test.exs` | 上述两个客户端程序 | Python / Pascal → Elixir |
| `test/diagnostics_test.exs` | 无（本进程最小运行时） | 状态流 / 日志桥 / 选项 |
| `test/lifecycle_test.exs` | 无（本进程） | 建链 → 拆除 → 重建 |

全量 52 例（37 例进程内 + 15 例跨语言），约 70 秒。

Pascal 对端用 `.lpi` + `lazbuild` 构建，产物与原生 DLL 都放在 `temp/pascal/`，
不污染源码目录。详细的测试结果见 [TEST_REPORT.md](TEST_REPORT.md)。

## 目录结构

```
check_env.ps1      环境体检（诊断用，永远 exit 0，报告默认进 temp/）
build.ps1          构建（预检 → 编译 → NIF → 校验产物）
test.ps1           跑测试（清理锁、按需建 NIF、解释退出码）
clean.ps1          清理（默认 / -Deep / -All，支持 -DryRun）
c_src/             NIF 与动态加载器（C，无第三方依赖）
lib/                Elixir 绑定
nif/               构建产物（lingofuse_nif.dll）
examples/          跨语言示例脚本
test/              ExUnit 测试 + 跨语言对端程序
temp/              编译中间文件与测试交换文件（可随时删除）
```

## 许可

与 LingoFuse 主仓库一致。
