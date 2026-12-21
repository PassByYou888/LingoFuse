# LingoFuse Elixir 绑定 — 测试报告

测试日期：2026-12-07
测试主机：TestHost-3（Windows x64），源码树位于 SMB 共享盘 `<lingofuse-root>`
绑定目录：`<lingofuse-root>\Elixir`

## 1. 被测对象与环境

| 项目 | 值 |
| --- | --- |
| Elixir | 1.20.5（otp-29 构建，`<tools>\elixir`） |
| Erlang/OTP | 29，erts-17.1（`<ProgramFiles>\Erlang OTP`） |
| 原生库 | `<lingofuse-root>\Binary\LingoFuse64.dll`，2 925 056 字节 |
| NIF 编译器 | clang 23.1.2（`-Wl,/FORCE:UNRESOLVED`，enif_* 由 beam.smp.dll 解析） |
| NIF 产物 | `nif/lingofuse_nif.dll`，180 224 字节（含句柄分代逻辑） |
| Pascal 端 | Lazarus 4.8 / FPC 3.2.2，`lazbuild` 构建 `.lpi` |
| Python 端 | CPython 3.13.18，使用仓库自带 `py/lingofuse` 官方绑定 |
| 传输 | IPC（`ipc:<name>`），Windows 命名管道 |

ABI 契约按 59 个必需导出 + 1 个可选导出（`LF_Get_Self_UID`）实现——本构建缺失该可选符号，已按可选处理（见 §6.8）；
`cdecl` 调用约定；`TDataHnd` / `TAppHnd` 为 `void*`；`TP2P_UID` 为 32 字节。

## 2. 构建结果

```
$ mix lingofuse.build_nif --force
[lingofuse_nif] building nif/lingofuse_nif.dll with clang
[lingofuse_nif] erts include: <ProgramFiles>/Erlang OTP/erts-17.1/include
[lingofuse_nif] built nif/lingofuse_nif.dll (180224 bytes)
[lingofuse_nif] done
```

编译告警：仅 OTP 头文件自身产生的 2 条无害告警，绑定代码零告警。

```
$ lazbuild --build-all --no-write-project test\support\pascal\lf_peer.lpi
(9015) Linking <lingofuse-root>\Elixir\temp\pascal\bin\lf_peer.exe
$ lazbuild --build-all --no-write-project test\support\pascal\lf_client.lpi
(9015) Linking <lingofuse-root>\Elixir\temp\pascal\bin\lf_client.exe
```

## 3. 总览

```
$ mix test
Finished in 71.1 seconds (0.00s async, 71.1s sync)
Result: 52 passed
```

多次回归均为 52 passed、退出码 0：64.8s / 67.8s / 71.1s（手工命令），以及经脚本的 62.2s、69.4s（`clean.ps1 -All` 清空后由 `build.ps1` + `test.ps1` 从零重建）。

52 个用例全部通过，覆盖：NIF 加载与符号解析、负载缓冲区、应用/API 注册、
进程内派发、跨进程 IPC、异步调用、身份字段与 UID 定向路由、sequenced FIFO、
状态日志流与日志桥、链路拆除与重建、JSON 策略，以及
**Elixir ↔ Elixir / Python / Pascal 双向互调**。

| 分组 | 文件 | 例数 |
| --- | --- | --- |
| 进程内 | `native_test` / `data_handle_test` / `app_handle_test` / `local_dispatch_test` | 4 + 12 + 6 + 7 = 29 |
| 进程内（诊断/生命周期） | `diagnostics_test` / `lifecycle_test` | 7 + 1 = 8 |
| 跨语言 | `interop_elixir_test` / `interop_python_test` / `interop_pascal_test` / `service_interop_test` | 7 + 4 + 2 + 2 = 15 |

`mix test` 退出码为 0：这一点本身也是被测项，见 §6.9。

## 4. 单元测试（37 例）

### 4.1 `test/native_test.exs`（4 例）

* `Framework.info/0` 返回 `status: :ok`、`platform: "Windows 64-bit"`、
  `expected_file: "LingoFuse64.dll"`；
* `loaded_path` 是**真实被映射的绝对路径**（见 §6.3），且文件存在；
* 加载失败字符串为空；
* 状态环形缓冲区可查询（未启动主线程时为空属预期）。

### 4.2 `test/data_handle_test.exs`（12 例）

* 新建句柄 size/pos 为 0，空负载；
* `int32` 小端字节序（`1 -> <<1,0,0,0>>`），含 `int8` / `uint16` 混排；
* 10 种定长类型（`int8..uint64`、`single`、`double`）一次写入后按序读回，
  包括边界值 `-9223372036854775808`、`18446744073709551615`；
* 字符串写入自动补 `\0`，读取在 `\0` 处停止并正确推进游标（含中文 UTF-8、
  末尾字符串无剩余字节的情形）；
* 无 `\0` 的负载宽容读取整段；
* `set_size` 截断后可继续追加（`<<1,2>>` + `<<9>> -> <<1,2,9>>`）；
* `from_binary` 替换负载并把游标归零，`reset` 清空；
* JSON 为紧凑、UTF-8 字面、无 HTML 转义、`\0` 结尾：
  `{"a":1,"b":"中文<>"}`（24+1 字节，无 `\u` 转义）；
* `read_json` 空负载返回 `{:error, :empty}`，非法文档返回
  `{:error, {:invalid_json, _}}`，`read_json!` 抛 `LingoFuse.Error`；
* 本地新建句柄的发送者身份为 32 个零字节；
* 永久句柄可重复 `close/1`。

### 4.3 `test/app_handle_test.exs`（6 例）

应用名发布、自动生成名、`bind` 幂等、重复注册返回
`{:error, :already_registered}`、`unregister` 同时清掉派发表、
`app?/api?/main_thread?` 查询返回布尔值而不抛异常。

### 4.4 `test/local_dispatch_test.exs`（7 例）

* `local_call` 回环：`11 + 31 = 42`，与跨进程结果一致；
* 返回 iodata 时被展平为二进制；
* handler 抛异常时框架不崩、应答空负载，后续请求照常服务；
* `Request` 携带 `api` / `namespace`；
* `local_notify` 不产生应答但 handler 收到负载；
* `identity: true` 时 `request.uid` 为 32 字节（本地调用全零，符合预期）；
* 未知 API 立即返回空句柄（`{:error, :timeout}` 语义），不阻塞到原生超时。

### 4.5 `test/diagnostics_test.exs`（7 例，本轮新增）

只 `prepare` 一个仅含 `service` 的最小运行时（先
`put_wait_connection_ready_ok(false)`，不必等客户端），`setup` 清空状态环。
由于主线程运行后 `LF_PostStatus` / `LF_SetOption` 是**异步生效**（§6.6），
用例统一用 `await_drain/2` 轮询而不是"写完立刻断言"。

* 状态读取每次都拿到**独立拷贝**且保持投递顺序（连续 3 条，逐条比对）；
* `drain(2)` 只取 2 条，剩下的留在环里；
* 布尔 / 整数选项往返（`Quiet`、`ThreadPool` 等，键大小写不敏感）；
* `LogBridge.attach/1` 后 Elixir 日志同时进入 LF 状态流（双写）；
* 重复 `attach` 返回 `{:error, :already_attached}`；
* `LogBridge.pump/1` 把 LF 状态流回灌 `Logger`；
* 超长日志被截断到 `max_bytes`，带 `...(truncated)` 且总长 < 100 字节。

### 4.6 `test/lifecycle_test.exs`（1 例，本轮新增）

一条链走完"建链 → 用 → 拆 → 重建"：

| 步骤 | 断言 |
| --- | --- |
| `prepare_*` + `prepare_done` | `local_call` 回显正常 |
| `exit_main_thread` + `shutdown` | 旧 `DataHandle` 再访问抛 `ArgumentError`（分代校验，见 §6.9） |
| 旧句柄 `DataHandle.close/1` / `AppHandle.close/1` | 安全空操作，不二次释放 |
| `reset_prepare` + 重建同名 app | 不再报 `{:error, :already_registered}`（Dispatcher 表已清） |
| 重建后 `local_call` / `Framework.call` | 名称路由照常工作 |

用例结束时 `on_exit` 里再收一次尾，否则 `mix test` 会以 `0xC0000005` 退出。

## 5. 跨语言互调（15 例）

### 5.1 Elixir → Elixir（`test/interop_elixir_test.exs`，7 例）

对端是**独立的 beam 进程**（`test/support/peer_service.exs`），双方仅通过
`ipc:elixir_interop` 与二进制协议通信。

| 用例 | 结果 |
| --- | --- |
| `add(5, 7)` | `12` |
| `add(2000000000, 2000000000)` | `-294967296`（32 位回绕，与 Python/Pascal 一致） |
| `inv_seri` 六类型混排回显 | single=3.14, string="hello world", u64=63, u32=47, u16=16, u8=200 |
| `whoami`（`identity: true`） | 32 字节真实 UID，例如 `57eee235…bec5542ed` |
| 异步调用 `async_call` + `await_async` | 收到 `{:lf_async_result, ref, {:ok, <<42,0,0,0>>}}` |
| `call_uid` 定向调用（本轮新增） | UID 由对端回调我方 `identity` 接口时取出（`whoami` 模式），按 UID 路由命中同一节点 |
| 64 条 `notify_sequenced`（本轮新增） | 对端以 `ordered: true` 记录，读到 `0..63` 严格递增，无重复无缺口 |
| 未知应用 | `{:error, :timeout}`（500 ms 内返回，不悬挂） |

`call_uid` 只能这样验证：本 DLL **未导出 `LF_Get_Self_UID`**（§6.8），
`Framework.self_uid/0` 恒为 `nil`，所以对端 UID 必须由对端"回调我、我读
`request.uid`"获得，再由我方用该 UID 反打。

### 5.2 Elixir → Python（`test/interop_python_test.exs`，4 例）

对端 `test/support/py_peer.py` 使用仓库自带的**官方 Python 绑定**
（`py/lingofuse`），不是手写 ctypes 桩，因此通过即代表两个绑定在字节层面一致。

| 用例 | 结果 |
| --- | --- |
| 二进制 `add(5,7)` / 溢出一致性 | 12 / -294967296 |
| 六类型混排回显 | 全字段一致 |
| JSON 互写互读 | Elixir 写 `{"a":1,"text":"中文<>"}`，Python 解码后追加 `"peer":"python"` 回写，Elixir 解出全部字段 |
| 异步调用 | 收到 42 |

Python 侧实际报告（`temp/service/py_client_report.json`，反向用例）：

```json
{"add": 12,
 "inv_seri": {"single": 3.140000104904175, "string": "hello world",
              "uint64": 63, "uint32": 47, "uint16": 16, "uint8": 200},
 "json_echo": {"a": 1, "text": "中文<>", "peer": "elixir"}}
```

### 5.3 Elixir → Pascal（`test/interop_pascal_test.exs`，2 例）

对端 `test/support/pascal/lf_peer.pas` 用 `.lpi` + `lazbuild` 构建，函数声明
与 `Z.LingoFuse_Export.pas` 完全一致（Delphi / Lazarus 同源）。

| 用例 | 结果 |
| --- | --- |
| `add(5,7)` / 溢出 | 12 / -294967296 |
| `inv_seri` 六类型回显 | 全字段一致（字符串、single 跨语言无损） |

### 5.4 Python / Pascal → Elixir 服务（`test/service_interop_test.exs`，2 例）

Elixir 进程发布 `elixir_service_node`（`add` / `inv_seri` / `json_echo`），
外部进程反向调用：

| 客户端 | 结果 |
| --- | --- |
| Python（官方绑定） | `add=12`，六类型回显全部正确，JSON 回包 `peer="elixir"` |
| Pascal（`lf_client.exe`） | 报告三行全绿：`add=12` / `inv_seri_ok` / `json_ok` |

## 6. 测试中发现并修复的问题

慢就是快，这些问题都是先复现、再定位、再修，最后回归全绿。

### 6.1 `read_string/1` 游标越界（真实 BUG）

`read_string` 先 `read(remaining)` 把游标推到缓冲末尾，再按
`pos + consumed` 回退计算，导致**第二个字符串读不到内容**（返回 `""`），
且末尾字符串的 `\0` 未被计入。修复：记录起始位置，用
`:binary.match(raw, <<0>>)` 判断是否存在终止符，再 `set_pos(start + offset + 1)`。

### 6.2 `from_binary/2` 后游标停在末尾（设计缺陷）

写入会把游标推到末尾，于是 `new_filled/2` 构造出来的句柄"读不到自己刚填的内容"。
修复：NIF 在写完后把游标归零，与 Python 绑定读负载前 `LF_SetPos(0)` 的约定一致。

### 6.3 加载器记录的是"裸文件名"（诊断缺陷）

库经 PATH 命中时，`loaded_path` 返回 `LingoFuse64.dll`，无法判断进程到底
映射了哪一份。修复：`GetModuleFileNameA` / `realpath` 反查真实路径后再记录。

### 6.4 `priv/` 与 Mix 的 SMB 冲突（环境限制，已规避）

Mix 每次编译都递归复制 `priv/` 到 `_build/lib/<app>/priv`；X: 卷不支持符号
链接且目录删除不可靠，第二次编译必然失败（`File.CopyError ... I/O error` /
`not owner`）。规避：产物放 `nif/`（Mix 不管理），加载器同时仍探测
`priv/lingofuse_nif`，release/Hex 布局不受影响。

### 6.5 "异步调用返回空结果"（**不是** BUG）

一度怀疑 NIF 的异步回调丢了负载。用 ctypes 直接驱动原生库复现后确认：
原生库只回调一次且负载正确；Elixir 侧为空是因为**调用发生在应用注册广播
之前**（网格可见性约 1~3 秒）。证据：等待 3.5 秒后同一段代码返回
`{:ok, "\a\b\t\n"}`（7,8,9,10）。测试改为轮询 `Framework.api?/2` 后再调用，
彻底消除此类抖动。

### 6.6 Python 对端 int32 溢出（对端实现细节）

`struct.pack('<i', 4e9)` 直接抛异常，Python 对端按 `py/cross/cross_node.py`
的写法显式回绕到 int32。

### 6.7 超时不是"这次失败"，而是"链路已死"

原生传输同一个 IO 上**只允许一条请求在飞**（`FWaitOnResult`），而超时
**不会复位**这个标志。表现是：第一次调用超时后，后续所有请求都"排队但发不
出去"，直到重建链路。绑定能做的只有把语义写清楚（`Framework` moduledoc +
`SEMANTICS.md`）并给出可执行的重建序列：
`exit_main_thread` → `shutdown` → `reset_prepare` → `prepare_*` → `prepare_done`，
`test/lifecycle_test.exs` 就是这条路径的回归用例。

### 6.8 本 DLL 未导出 `LF_Get_Self_UID`（能力缺口）

用 `dumpbin`/字符串扫描确认：本构建只有 `LF_Check_UID`、`LF_Check_UID_Api`、
`LF_Get_P2P_UID`、`LF_UID_*` 这族符号，**没有** `LF_Get_Self_UID`。
因此 `Framework.self_uid/0` 恒返回 `nil`（不是 bug，是能力不存在）。
要拿对端 UID 只有一条路：让对端回调你，在 `request.uid` 里读——
本绑定的 `identity: true` 就是这个用途，`call_uid` 用例也依赖它。

### 6.9 `System.halt/1` 时网格存活 = 访问违例（退出码 `0xC0000005`）

`lifecycle_test.exs` 首版让网格跑到用例结束，`mix test` 全部通过却以
**`-1073741819`（0xC0000005）** 退出，且**不产生 `erl_crash.dump`**（说明崩在
非调度器线程，BEAM 的崩溃处理器来不及介入）。用 `temp/crash_bisect_test.exs`
做了 5 个变体二分：

| 变体 | 收尾动作 | 退出码 |
| --- | --- | --- |
| 1 | 只 `prepare`，不清理 | 崩（0xC0000005） |
| 2 | `prepare` + `exit_main_thread` | 崩 |
| 3 | `prepare` + `exit_main_thread` + `shutdown` | **0** |
| 4 | `prepare` + `shutdown` | **0** |

结论：这是原生库既有约束（文档也要求 `exit_main_thread` → `dispose` →
`shutdown` 顺序拆除），不是绑定引入的缺陷。绑定做了两件事：`Application.stop/1`
里自动清理；文档明确要求 halt 前先 `Framework.shutdown/0`。另实测
`mix test` 走 halt 路径，**不会**调用 `Application.stop/1`（加临时 `IO.puts`
验证：未打印），所以用例必须自己 `on_exit` 收尾。

### 6.10 状态环是共享静态缓冲，必须串行读

`LF_GetStatus` 返回**同一块 64KB 静态缓冲**的视图，多进程/多线程并发读会互相
覆盖。队列 1000 条、溢出丢最旧、单条超 64KB 截断。绑定用
`LingoFuse.StatusLog`（GenServer）把所有读取串行化，`Framework.status/0` 取一条、
`Framework.drain_status/1` 取一批；绕过它直接调 `Native.get_status/0` 就会踩坑。
另外"一条"可能包含多行文本，用例据此按子串断言而非整串相等。

### 6.11 选项与状态写入是**异步**生效的

主线程激活后，`LF_SetOption` 走 `MainThreadPost.PostM_NP`、`LF_PostStatus`
同理（未 prepare 时还会额外打一行
`LF_PostStatus: Main thread not running; message queued directly.`）。
症状：写完下一行读回旧值。诊断用例因此全部改成轮询
（`await_drain/2`），文档也明确"要么在 `prepare_done/0` 之前设选项，要么轮询"。
顺带确认选项键查找是**大小写不敏感**的（`TUPascalString.Same` 为 ASCII 逐字符
小写比较），原先担心的 `"Debug"` / `"debug"` 差异是误判。

### 6.12 重建链路时每个 API 都报 `already_registered`

`Framework.shutdown/0` 只关原生库，Elixir 侧 `Dispatcher` 的 handler 表还在，
于是重建后注册立刻撞名字。修复：`shutdown/0` 先 `Dispatcher.clear()` 再
`Native.shutdown()`，`clear/1` 在进程不存在时安全返回 `:ok`。

### 6.13 `logger.add_handler` 会剥掉 `:level` 键（LogBridge 崩溃）

`LogBridge` 首版用 `:level` 作为 handler 配置键，`add_handler` 把它当自身过滤器
剥离，导致 `handle_event/2` 里 `config[:level]` 缺失 → `function_clause` →
被 `:removed_failing_handler` 摘除（表现为"attach 成功但没日志"）。改用自定义键
`min_level` 后正常。

### 6.14 `<temp>\1\mix_lock_user0` 残留导致编译 `permission denied`

崩溃退出会留下 mix 锁目录，下一次编译直接失败。复跑前先
`Remove-Item -Recurse -Force <temp>\1\mix_lock_user0`。

## 6.15 `temp/service` 未创建，干净工作区下两个反向用例必失败（测试夹具 BUG）

`interop_elixir_test` 与 `interop_python_test` 的 `temp_dir/0` 都带
`File.mkdir_p!`，只有 `service_interop_test` 的 `temp_dir/0` 是纯
`Path.expand`。后果：在**干净工作区**（新克隆，或刚跑过 `clean.ps1`）里，
两个客户端拿到的是不存在的目录 —— Pascal 客户端直接在
`lf_client.pas:172` 抛 `EFCreateError` 并以 217 退出，Python 客户端则写不出
报告文件、卡到 180 秒超时。**首次跑 52 例时它没暴露，是因为 `temp/service`
是早前手工跑客户端时留下的**。属于典型的"靠残留目录才通过"。修复：
`temp_dir/0` 补 `File.mkdir_p!`，并在清空 `temp/` 的前提下单跑该文件验证
（2 passed / 17.6s）。这条也是 `clean.ps1` 存在的价值 —— 它会主动把这种
隐含依赖打出来。

## 6.16 三个脚本在冷态下暴露的两个自身缺陷（已修）

用 `clean.ps1 -All` 把树清到零、再走脚本重建时，暴露出两处：

1. **`build.ps1` 漏了清 Mix 锁**。`mix compile` 打印了 `Generated lingofuse app`
   之后才失败，错误是 `<temp>\1\mix_lock_user0\...\lock_0: permission denied`
   —— 崩在**释放锁**而不是编译。`test.ps1` 里有这一步，`build.ps1` 里没有，
   于是"先清空再构建"必然失败一次。修复：`build.ps1` 增加第 2 步 `mix lock`，
   与 `test.ps1` 同逻辑（`%TEMP%`/`%TMP%` 下 `mix_lock*` 目录，尽力删除）。
   顺带记一条排障教训：我当时用 `Select-String` 过滤输出，把真正的报错滤掉了，
   只剩一句 exit code 1 —— 以后定位先看原文。
2. **`clean.ps1` 在严格模式下踩单个对象**。`Get-ChildItem -Filter <精确名字>`
   只匹配到一个文件时返回的是 `FileInfo` 而非数组，`Set-StrictMode -Version 2.0`
   下访问 `.Count` 直接抛 `The property 'Count' cannot be found`。默认级一直
   "无匹配"所以碰不到，`-All` 删 NIF 时必踩。修复：两处改用 `@(...)` 归一化成
   数组。

冷态验证（`clean.ps1 -All` → `build.ps1` → `test.ps1`）：构建 exit 0，全量
**52 passed / 69.4s / exit 0**。这也是"脚本真的能从零把项目建起来"的证明。

## 6.17 拷走独立运行的实测：脚本过关，夹具暴雷（已修）

要求是"目录会被 copy 出去独立跑"，于是做了两件事：静态审计 + 真搬迁跑一遍。

**静态审计结论**（四个 `.ps1`）：零硬编码盘符；`-File` / `-ReportPath` 等相对
参数全部解析到 `$PSScriptRoot`；行尾统一 CR+LF、无 BOM。唯一被发现的历史遗留是
`check_env.ps1` 解析 `-ReportPath` 时用了 `Join-Path (Get-Location).ProviderPath`，
会把报告写到**调用者**所在目录，已改为脚本相对，帮助文本同步写明"相对路径解析到
脚本目录，绝不解析到调用者当前目录"。

**搬迁实测**（把 `Elixir` 与 `Binary` 复制到 `temp/relocate/`，从 `<system-root>` 调用）：

| 场景 | 结果 |
| --- | --- |
| `> <copy>\Elixir\check_env.ps1 -NoSave` | 29 passed / 3 skipped（`temp`、`_build` 尚未生成，判定为"按需创建"）/ exit 0 |
| `> <copy>\Elixir\build.ps1`（副本无 `_build`，冷编译） | 6 步全 `[ OK ]`，产物 180 224 字节 / exit 0 |
| `> <copy>\Elixir\test.ps1 -File test/native_test.exs` | 4 passed / exit 0，`mix test` 收到的路径是**副本内**的 `...\relocate\Elixir\test\native_test.exs`，证明 `-File` 相对脚本解析 |
| `<copy>\> .\Elixir\check_env.ps1 -NoSave`（相对调用） | script 行显示副本路径 / exit 0 |
| `> <copy>\Elixir\test.ps1`（全量） | **47 passed / 5 skipped / exit 0** ← 见下 |
| 同上 + `LINGOFUSE_PY_ROOT=<lingofuse-root>\py` | 被跳过的 4 个 Python 用例重新运行并 **4 passed** |
| 原目录全量回归 | **52 passed / 0 skipped / 70.5s / exit 0** |

**暴雷点：Python 对端的模块搜索是硬编码兄弟目录。**
`test/support/py_peer.py` 与 `py_client.py` 都是
`sys.path.insert(0, HERE/../../../py)`。在副本里那指向
`temp/relocate/py`（不存在），于是 `ModuleNotFoundError: No module named
'lingofuse'`，`interop_python_test` 的 `setup_all` 直接判 4 例 invalid、服务的
Python 客户端那例断言失败 —— 一次跑出 **47/48 passed, 4 invalid, exit 2**。
脚本没问题，是夹具假设了"永远在仓库原位"。

修复分两层，都不允许"悄悄变绿"：

1. 两个 `.py` 改成候选目录搜索（`LINGOFUSE_PY_ROOT` → 上三级 → 上两级），
   都找不到时报 `cannot find the Python binding (py/lingofuse)` 并以 3 退出，
   错误信息直接给补救办法。
2. 两个 `.exs` 加**显式跳过**：`interop_python_test` 用 `@moduletag skip:`，
   `service_interop_test` 只给那一条 Python 用例加 `@tag skip:`（Pascal 那条
   不受影响，照跑）。跳过原因写在用例里，`check_env.ps1` 第 9 段也会报告
   `py binding: not beside this directory` 并给出两条补救路径。

于是同一份代码在两种位置都对：原位 **52 passed 全跑**，拷走 **47 passed + 5
skipped 且 exit 0**（要在副本里跑全，就带上兄弟 `py/` 或设 `LINGOFUSE_PY_ROOT`）。

搬迁实验用的 `temp/relocate/` 与所有中间物已清空（文件 0 个）；它留下的**空目录
骨架删不掉**，因为 `<core-lib>` 是 SMB 卷、`rmdir` 返回 0 但目录仍在（`Remove-Item` 同样
如此，只有改名可行）。这是 §6.4 那条已知限制的又一处体现，不是脚本问题。
`check_env.ps1` 第 11 段统计的是**文件**数，所以报告中 `temp/ : 0 file(s)` 是准的。

## 7. 复现方式

推荐用脚本（自动清锁、按需建 NIF、解释退出码）：

```powershell
cd <lingofuse-root>\Elixir
.\check_env.ps1            # 先体检：缺工具链/缺产物/残留锁一次性看清
.\clean.ps1 -DryRun        # 先看会删什么
.\build.ps1                # mix compile + NIF + 校验产物
.\test.ps1                 # 全量 52 例
.\test.ps1 -File test/service_interop_test.exs -Trace
```

等价的原始命令：

```bash
set PATH=<tools>\elixir\bin;%PATH%
cd <lingofuse-root>\Elixir
rmdir /s /q <temp>\1\mix_lock_user0      & rem 上次崩溃残留的 mix 锁
mix lingofuse.build_nif --force
mix test
```

单文件可单独运行（例如 `mix test test/interop_pascal_test.exs`）；Pascal 对端
会按需用 `lazbuild` 重新构建，原生 DLL 会从 `../Binary` 拷到 `temp/pascal/bin`。

定位原生侧问题的开关：`set LINGOFUSE_NIF_DEBUG=1` 后 NIF 向 stderr 打
`[lf_nif] ...`（注册失败、同步派发失败的原因），默认关闭，定位完去掉该变量。
本轮所有问题都是靠"开日志 → 复现 → 读日志 → 关掉"这样定位的。

## 8. 已知限制

1. 仅在 Windows x64 + IPC 传输上实测；Linux/macOS 的 `.so`/`.dylib` 路径与
   `dlopen` 分支已实现但未在本机验证（本机无对应环境）。
2. `LF_Call` 用空句柄表示失败，协议层无法区分"超时"与"对端故意返回空"。
3. JSON 对象的键顺序由编码器决定（Elixir map 小表按键序），跨语言应以解析
   结果为准，不要比对原始字节。
4. 本地（同进程）调用拿不到发送者 UID，返回 32 个零字节，属框架行为。
5. 网格可见性依赖周期性广播（1~3 秒），首调用需重试或轮询 `api?/2`。
6. 测试会创建真实子进程（beam / python / lf_peer.exe），失败时由
   `taskkill /T` 回收进程树。
7. **halt 前必须 `Framework.shutdown/0`**：`System.halt/1` 不跑 `at_exit`、
   不跑 NIF 卸载，带运行中的网格退出会 `0xC0000005`（§6.9）。
   `Application.stop/1` 只管有序停机那一条路径。
8. **超时后链路不可复用**，必须整链重建（§6.7）；绑定不自动重连。
9. `Framework.self_uid/0` 恒为 `nil`，因本 DLL 未导出 `LF_Get_Self_UID`（§6.8）。
10. 入站 handler 默认并发执行；`sequenced_notify` 只保证**投递** FIFO，
   执行顺序要显式 `ordered: true`（未注册则只保证不丢、不保证序）。
11. 状态环读取必须经 `StatusLog`；直接调 `Native.get_status/0` 属未保护用法。
