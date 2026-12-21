# 语义对照表：LF 文档机制 ↔ Elixir 绑定实现

这份文档回答一个问题：`<lingofuse-root>\doc\` 里描述的那些机制，在本绑定里到底是怎么落的。
每一行都对应一条**实际读过的原生文档**，以及**本绑定里可验证的行为**（括号内是验证它的测试）。

绑定的职责边界只有一句：**LF 提供机制，绑定负责把它翻译成 Elixir 的并发模型，并且不隐瞒边界。**

---

## 1. 句柄所有权（`LF_Handle_Ownership.md`）

| 原生机制 | 本绑定的做法 | 验证 |
| --- | --- | --- |
| 同步族返回的句柄归调用者 | `Framework.call/*` 返回 `{:ok, %DataHandle{}}`，调用者自己 `DataHandle.close/1`；`to_result/1` 在 size=0 的错误路径上**主动释放**，不漏 | `data_handle_test.exs`、`interop_*` |
| 异步族句柄归框架，回调返回即释放 | NIF 在回调内把结果**拷成 Erlang binary** 再 `enif_send`，句柄从不跨过回调边界 | `interop_elixir_test.exs`（异步 42）、`interop_python_test.exs` |
| 句柄不是线程安全对象 | Elixir 侧一个 `%DataHandle{}` 只应被一个进程持有；文档明确"要跨进程传，就传字节" | `DataHandle` moduledoc |
| `LF_ExitMainThread` 冲刷全部句柄（含永久句柄） | NIF 维护**代数（generation）**：exit/shutdown 时代数自增，旧资源的析构与访问全部失效，避免二次释放 | `lifecycle_test.exs`（旧句柄 `ArgumentError`、`close/1` 安全） |

---

## 2. 回调异常（`LF_Error_In_Callback.md`）

| 原生机制 | 本绑定的做法 |
| --- | --- |
| 回调抛异常 → 引擎吞掉、Output 回滚为空 → 调用方拿到 size=0 | handler 的 `rescue`/`catch` 统一兜住，**立即** `reply(ref, <<>>)`，远端立刻得到空响应而不是等到超时；异常全文进 Elixir 日志（`Logger.error` + 堆栈） |

对应测试：`local_dispatch_test.exs`「a raising handler answers with an empty payload instead of crashing」。

---

## 3. 启动顺序（`LF_Startup_Order.md`）

`PrepareService` → `CreateApp` + `Register*` → `PrepareClient` → `PrepareDone`。
本绑定不额外造顺序，但做了两件事：

* `prepare_done/0` 把原生的 `0`（已启动）翻译成 `{:error, :already_started}`，**并说明框架仍在运行**，避免被当成失败；
* README 与 `Options` 均建议在 `prepare_done/0` **之前**设 `Wait_Connection_ReadyOk` 等选项。

---

## 4. 模拟主线程与 `Sync`（`LF_Simulated_Main_Thread.md`）

原文结论：`Sync` 必须由调用方驱动，否则"同步回调"会永久阻塞工作线程；而**普通回调**落在工作线程上，不需要 `Sync`。

本绑定：

* **从不注册同步回调**，所有入站请求都走普通回调 → 不需要任何 `Sync` 泵，也就没有"忘了调 Sync 导致线程池耗尽"的坑；
* handler 一律在 BEAM 进程里跑（`Dispatcher` 或它派生的 task），永远不会在 LF 的工作线程上执行 Elixir 代码；
* 代价写在 `Dispatcher` moduledoc 里：一次 Call 会**占住一个原生工作线程**直到 BEAM 回 `reply/2`（默认 30s 超时），所以 handler 不能无限期等待。

---

## 5. 并发与顺序（`LF_Concurrent_Send.md`、`LF_Sequenced_FIFO.md`）

| 原生机制 | 本绑定的做法 |
| --- | --- |
| `send*` 函数级线程安全，可从任意线程并发调用 | NIF 的所有阻塞入口标 `ERL_NIF_DIRTY_JOB_IO_BOUND`，任意 BEAM 进程可并发调用 |
| 同一句柄不能多线程读写 | 文档约束；建议"谁创建、谁使用、谁释放" |
| `sequenced_*` 只保证 **同一 `(App, API)`** 的 FIFO，且 notify 与 call 分属两个线程池 | `notify_sequenced/2`、`async_call(..., sequenced: true)` 等直通原生；**注意**：ABI 回调不带 sequenced 标志，绑定无法区分入站请求是否 sequenced |
| 因此入站 handler 的**执行顺序**默认不保证 | 提供 `ordered: true` 注册选项：该 API 的 handler 在路由器进程内按消息到达顺序串行执行，把"投递有序"变成"执行有序"（`interop_elixir_test.exs` 的 64 条 FIFO 用例） |

---

## 6. 身份（`LF_P2P_Identity.md`）

| 原生机制 | 本绑定的做法 |
| --- | --- |
| 身份是发送方写进载荷的元数据，只在回调的 `input` 上可读 | `identity: true` 注册时，NIF 在回调内读 `LF_Get_P2P_UID`（32 字节按值拷贝）/`LF_Get_P2P_Name`（立即拷成 binary），塞进 `LingoFuse.Request` |
| `local_call`/`local_notify` 不注入身份 | 文档与测试都按"拿到全零 UID / 空串"处理，不假装有身份 |
| 上游指针约 5 秒失效 | NIF 立即拷贝，Elixir 侧拿到的 binary 永久有效 |
| 本 DLL **未导出** `LF_Get_Self_UID` | `Framework.self_uid/0` 返回 `nil`；要拿对端 UID 必须用 whoami 模式（对端回调你、你读 `request.uid`），测试里就是这么做的 |

---

## 7. 超时与重连（`LF_WaitOnResult.md`、`LF_Reconnect_Strategy.md`）

* 同一条 IO 上**同时只能有一个请求在飞**（`FWaitOnResult`）；**超时不会自动复位**，后续请求会一直发不出去。
* 因此本绑定把 `{:error, :timeout}` 的语义写清楚：**它不是"这一个请求失败"，而是"这条链路死了"**。
* 官方恢复路径 = `exit_main_thread` → `shutdown` → `reset_prepare` → `prepare_*` → `prepare_done`。`lifecycle_test.exs` 完整跑通这条路径，并验证重建后新旧句柄的分代行为。
* 重连状态机（退避 + 抖动 + 在有界队列里排队）是**应用层**的事，绑定不代劳——文档里已经给了 C++/Python 的参考实现。

---

## 8. 状态日志流（`LF_Debug_Mode.md`）

| 原生机制 | 本绑定的做法 |
| --- | --- |
| `LF_GetStatus` 返回**共享静态 64KB 缓冲**，下次调用即覆盖，多线程会互相踩 | 所有读取串行化到 `LingoFuse.StatusLog` 一个进程里，"取一条 + 拷成 binary"是一次原子操作；`Framework.status/0` 返回一条（或 `nil`），`Framework.drain_status/1` 返回一批 |
| 队列 1000 条，溢出丢最旧；单条 64KB 截断 | 文档写明；`LogBridge` 默认 `max_bytes: 2_000`，避免一条堆栈把整个环冲掉 |
| `Quiet` 管内部日志（默认 **开着的静默**，`put_quiet(false)` 才出日志）；`ConsoleOutput` 管控制台；`debug` 是一次性 C4 命令 | `Options` 三个开关都暴露，并纠正了原先"Quiet 默认 false"的错误描述 |
| `LF_SetOption`/`LF_PostStatus` 在主线程运行时**投递给主线程**，不是同步生效 | 文档写明"要轮询"；测试用轮询而不是"下一行就断言" |
| 主线程未运行时 `PostStatus` 会额外写一行 `Main thread not running` 说明 | 文档写明；测试在已 prepare 的环境里跑，避免把这行混进断言 |

在此基础上提供了 `LingoFuse.LogBridge`：`attach/1` 把 Elixir 日志写进 LF 状态流，`pump/1` 把 LF 状态流回灌到 Elixir 日志，两个方向都显式开启。

---

## 9. 进程退出（`LF_Simulated_Main_Thread.md` 的清理顺序 + 实测）

原生库持有 OS 线程（模拟主线程 + 工作线程池）。**如果 VM 退出时网格还在跑，这些线程会活过进程拆除阶段**，结果是退出码 `0xC0000005`（访问违例），而且因为崩在非调度器线程上，**不会产生 `erl_crash.dump`**。

本绑定的处理：

* `LingoFuse.Application.stop/1` 执行 `exit_main_thread` + `shutdown`（对 `:init.stop()`、正常的 app 停止生效）；
* `nif_unload` 兜底再关一次（正常卸载路径）；
* **`System.halt/1` 不跑 `at_exit`，也不跑 `nif_unload`** —— 这条路径只能靠调用方在退出前自己 `Framework.shutdown/0`。README 与测试都按这个约定写（`lifecycle_test.exs` 在 `on_exit` 里收尾）。

这是**原生库的既有约束**，不是绑定能消除的：绑定能做的是"能自动关的都关掉，剩下的写在最显眼的地方"。

---

## 10. 一句话总结

绑定不复制 LF 的机制，只做三件事：**把 C 回调翻译成 BEAM 消息**、**把生命周期（句柄/代数/状态缓冲）翻译成 Elixir 的所有权**、**把原生文档里的坑写成可执行的测试和显式的 moduledoc 警告**。
凡是原生文档里写"你自己负责"的地方，这里都保留"你自己负责"，但会把失败方式写清楚。
