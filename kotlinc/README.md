# LingoFuse Kotlin 绑定 — 知识库 + README

> English version: [README_en.md](README_en.md)

> **LingoFuse 是跨语言通讯地基。本文件是 Kotlin 绑定的完整知识库：既是上手 README，也是日常查阅的权威参考。**
>
> - 用 Kotlin/JVM 接入 LingoFuse，**零第三方依赖**（不用 JNA、不用 JNI、不用 JSON 库、不用测试框架）；
> - 底层走 JDK 的 FFM API（`java.lang.foreign`，JEP 454，**JDK 22 起正式**），直接对着 `LingoFuse64.dll` 的 C ABI 说话；
> - wire 协议与 Pascal / C++ / C# / Java / Go / Rust / Python 等 21 种语言**逐字节互通**；
> - 所有结论都在本机实测过，标注"实测"的地方就是跑出来的数字或行为，不是抄文档。

---

## 目录

1. [边界与取舍](#1-边界与取舍)
2. [目录结构](#2-目录结构)
3. [环境要求与四个脚本](#3-环境要求与四个脚本)
4. [五分钟上手](#4-五分钟上手)
5. [五个核心抽象](#5-五个核心抽象)
6. [三种寻址模式](#6-三种寻址模式)
7. [线上字节契约](#7-线上字节契约)
8. [DataHandle 语义](#8-datahandle-语义)
9. [回调执行模型](#9-回调执行模型)
10. [异步子系统](#10-异步子系统)
11. [JSON 与 LfIo](#11-json-与-lfio)
12. [Options 选项表](#12-options-选项表)
13. [状态、网络事件、P2P 注册](#13-状态网络事件p2p-注册)
14. [异常体系](#14-异常体系)
15. [跨语言互操作](#15-跨语言互操作)
16. [测试体系](#16-测试体系)
17. [性能实测](#17-性能实测)
18. [已知限制与框架行为备忘](#18-已知限制与框架行为备忘)
19. [故障排查](#19-故障排查)
20. [与其它语言绑定的对齐清单](#20-与其它语言绑定的对齐清单)

---

## 1. 边界与取舍

**做什么**

- 把 `LingoFuse64.dll` 的 **59 个导出符号**全部映射到 Kotlin 类型安全的 API；
- 提供与 Java / Go / Rust 绑定同构的抽象：`Framework`、`AppHandle`、`DataHandle`、`Target`、`Options`、`LingoFuseStatus`、`NetworkEvents`、`P2PRegistry`、`LfIo`、`AsyncTask`；
- 自带 JSON 编解码（`JsonValue` + `JsonWriter` + `JsonParser`），因为 LingoFuse 的行业惯例是把 JSON 塞进 `DataHandle` 传输；
- 自带测试脚手架（`Suite` / `TestReporter`），输出与其它语言一致的 **JSONL**，CI 可以直接 diff。

**不做什么（有意为之）**

| 不引入 | 原因 |
| --- | --- |
| JNA / JNI / native 编译产物 | FFM 是 JDK 一等公民，少了构建链和 ABI 适配层 |
| Jackson / kotlinx-serialization | 一个 IPC 绑定不该让用户为 2 MB 的 JSON 库买单 |
| Gradle / Maven | 仓库里其它 20 种语言都是"一个脚本 + 一条命令"，Kotlin 也一样 |
| JUnit | 测试要能被 `java -cp` 直接跑，且输出格式必须与其它语言一致 |
| 协程 | 异步回调是 native 线程打进来的，`-Xcoroutines` 会在回调线程上引入调度器；绑定层只提供 `AsyncTask.await()`，协程封装交给调用方 |

**为什么是 FFM 而不是 JNA**：一次 `LF_Call` 在 JNA 下要走 reflection + 参数封箱，实测开销在微秒级；FFM 的 `MethodHandle` 在 JIT 之后是直接调用。本绑定的进程内调用实测 **71 µs/次**（见[第 17 章](#17-性能实测)），其中绝大部分是 `LF_CreateData` + 锁，不是 FFI。

---

## 2. 目录结构

- `kotlinc/README.md` — 本文件（中文知识库）
- `kotlinc/README_en.md` — English mirror
- `kotlinc/check_env.ps1` — 工具链自检（java / kotlinc / DLL / 可写目录）
- `kotlinc/build.ps1` — 编译主模块与测试模块
- `kotlinc/test.ps1` — 全量测试 + 跨进程夹具 + Demo 验收
- `kotlinc/clean.ps1` — 清空产物根目录（任务要求可验证）
- `kotlinc/src`
- `kotlinc/src/main/kotlin/lingofuse`
- `kotlinc/src/main/kotlin/lingofuse/Framework.kt` — prepare / start / call / notify / async / shutdown
- `kotlinc/src/main/kotlin/lingofuse/AppHandle.kt` — App 生命周期与 API 注册
- `kotlinc/src/main/kotlin/lingofuse/DataHandle.kt` — 载荷句柄：typed LE 读写、快照、P2P side data
- `kotlinc/src/main/kotlin/lingofuse/Options.kt` — 全部 LF_SetOption 键 + 类型化读写
- `kotlinc/src/main/kotlin/lingofuse/LingoFuseStatus.kt` — status 队列、main thread 查询、waitFor*
- `kotlinc/src/main/kotlin/lingofuse/NetworkEvents.kt` — 全局 connect / disconnect 回调
- `kotlinc/src/main/kotlin/lingofuse/P2PRegistry.kt` — 进程级 P2P 命名空间注册
- `kotlinc/src/main/kotlin/lingofuse/Json.kt` — JsonValue / JsonWriter / JsonParser
- `kotlinc/src/main/kotlin/lingofuse/LfIo.kt` — 字符串帧、JSON 帧、原始字节帧
- `kotlinc/src/main/kotlin/lingofuse/address/Target.kt` — sealed Target：App / Uid / P2p
- `kotlinc/src/main/kotlin/lingofuse/async/Async.kt` — AsyncTask / AsyncResult / AsyncSupport
- `kotlinc/src/main/kotlin/lingofuse/errors/Errors.kt` — 4 个异常类型
- `kotlinc/src/main/kotlin/lingofuse/ffi`
- `kotlinc/src/main/kotlin/lingofuse/ffi/NativeTypes.kt` — Linker、布局、回调 FunctionDescriptor、C 字符串工具
- `kotlinc/src/main/kotlin/lingofuse/ffi/LibraryLoader.kt` — DLL 定位与加载（多级搜索顺序）
- `kotlinc/src/main/kotlin/lingofuse/ffi/NativeMethods.kt` — 59 个 MethodHandle + 导出表校验
- `kotlinc/src/main/kotlin/lingofuse/ffi/NativeCall.kt` — downcall 封装
- `kotlinc/src/main/kotlin/lingofuse/ffi/Upcalls.kt` — upcall stub 注册 / 退场 / 错误派发
- `kotlinc/src/main/kotlin/lingofuse/ffi/ArenaReaper.kt` — native 返回指针的延迟释放
- `kotlinc/src/main/kotlin/lingofuse/demo`
- `kotlinc/src/main/kotlin/lingofuse/demo/EchoDemo.kt` — 单进程全量演示
- `kotlinc/src/main/kotlin/lingofuse/demo/DemoArgs.kt` — --key=value 解析 + 自动退出
- `kotlinc/src/main/kotlin/lingofuse/demo/cross` — 跨进程三件套（Service / Node / Call）
- `kotlinc/src/main/kotlin/lingofuse/demo/cross/CrossService.kt`
- `kotlinc/src/main/kotlin/lingofuse/demo/cross/CrossNode.kt`
- `kotlinc/src/main/kotlin/lingofuse/demo/cross/CrossCall.kt`
- `kotlinc/src/test/kotlin/lingofuse/test`
- `kotlinc/src/test/kotlin/lingofuse/test/Harness.kt` — Suite / beforeEach / afterEach / awaitUntil / 断言 / JSONL
- `kotlinc/src/test/kotlin/lingofuse/test/TestMain.kt` — runner（--suite / --jsonl / --filter / --list）
- `kotlinc/src/test/kotlin/lingofuse/test/DataHandleTest.kt` — 51 例
- `kotlinc/src/test/kotlin/lingofuse/test/StringFrameTest.kt` — 14 例
- `kotlinc/src/test/kotlin/lingofuse/test/JsonTest.kt` — 40 例
- `kotlinc/src/test/kotlin/lingofuse/test/LfIoTest.kt` — 25 例
- `kotlinc/src/test/kotlin/lingofuse/test/OptionsTest.kt` — 24 例
- `kotlinc/src/test/kotlin/lingofuse/test/AsyncStateTest.kt` — 21 例
- `kotlinc/src/test/kotlin/lingofuse/test/ConcurrencyTest.kt` — 10 例 + 1 skip
- `kotlinc/src/test/kotlin/lingofuse/test/NegativeTest.kt` — 19 例（独占进程）
- `kotlinc/src/test/kotlin/lingofuse/test/IntegrationTest.kt` — 37 例（独占进程）
- `kotlinc/src/test/kotlin/lingofuse/test/LifecycleTest.kt` — 3 例（独占进程）
- `kotlinc/src/test/kotlin/lingofuse/test/RemoteAsyncTest.kt` — 12 例（需要中转进程）

**产物根目录**：`<demos>\lingofuse\kotlinc\temp`（可由 `-TempRoot` 或 `LINGOFUSE_KOTLIN_TEMP` 覆盖；S: 不可用时自动退化为 `kotlinc\temp`）。里面只有四类东西：`bin\`（DLL 拷贝）、`build\`（class）、`test\`（JSONL 报告）、`logs\`（进程输出）。**任务结束时这个目录必须是空的**，`clean.ps1` 负责并自校验。

---

## 3. 环境要求与四个脚本

| 项 | 要求 | 本机实测 |
| --- | --- | --- |
| JDK | **22+**（FFM 正式版；21 是 preview，不能用） | 26.0.2 ✅ |
| Kotlin 编译器 | 1.9.20+（要支持 `--enable-native-access`；本绑定用 2.x 语法） | 2.4.21 ✅ |
| 运行参数 | 必须 `--enable-native-access=ALL-UNNAMED` | ✅ |
| native | `LingoFuse64.dll` + `z_ipc_64.dll` + `mimalloc64.dll` | 从 `..\Binary` 拷入 ✅ |
| 字节码目标 | `-jvm-target 21`（kotlinc 2.x 的上限，JDK 22+ 可运行） | ✅ |

四个脚本都只依赖**脚本自身位置**推导路径，没有硬编码绝对路径；换台机器、换个目录拷贝过去照样能跑。

```powershell
# 1. 自检：java 版本 / native access 开关 / kotlinc / DLL / 产物目录可写
.\check_env.ps1

# 2. 编译（-Clean 先清 bin 与 build；-WithTests 连测试一起编）
.\build.ps1 -Clean -WithTests

# 3. 全量测试（默认自带跨进程中转与节点，跑完自动收尸）
.\test.ps1
.\test.ps1 -Transport both          # 远程套件在 IPC 与 TCP 上各跑一轮
.\test.ps1 -SkipRemote              # 只跑单进程套件
.\test.ps1 -Suite data-handle,json -SkipBuild
.\test.ps1 -Relay kotlin -RemoteEndpoint 127.0.0.1:9901   # 同一个远程套件改走 TCP

# 4. 清空产物根目录并校验
.\clean.ps1
.\clean.ps1 -Keep bin -WhatIf       # 干跑，看会删什么
```

工具链定位顺序（`kotlinc`）：`-Kotlinc` 参数 → `KOTLIN_HOME` → `PATH`。`java`：`JAVA_HOME` → `PATH`。

**注意**：`check_env.ps1` 会显式验证 JVM 是否接受 `--enable-native-access=ALL-UNNAMED`，因为很多"绑定跑不起来"的真因是这个开关缺失，而不是 DLL 找不到。

---

## 4. 五分钟上手

最小可用程序（`EchoDemo` 的骨架）：

```kotlin
import lingofuse.*

fun main() {
    // 1. 这些选项必须在"准备隧道"之前设置，隧道建好之后库拒绝修改。
    Options.setOverlapConnection(true)
    Options.setWaitConnectionReadyOk(true)
    Options.setWaitConnectionTimeout(10_000L)

    // 2. 注册 API：handler 的入参是请求句柄，出参是回复句柄。
    val app = AppHandle("KotlinDemo", "my first binding")
    app.registerCallOrThrow("echo", "echo a string back") { input, output ->
        output.writeString("echo:" + input.readString())
    }

    // 3. 起隧道。ipc:<name> 在 Windows 上是命名管道，不占端口。
    Framework.resetPrepare()
    check(Framework.prepareService("ipc:demo", "ipc:demo") > 0)
    check(Framework.prepareClient("ipc:demo", app) > 0)
    check(Framework.startFramework())

    // 4. 调用。Target 决定寻址方式，超时是显式参数。
    DataHandle("echo").use { request ->
        request.writeString("hello")
        Framework.call(Target.App("KotlinDemo"), request, 5_000L).use { response ->
            println(response.readString())   // echo:hello
        }
    }

    // 5. 收尾顺序固定：停主线程 → 解绑 App → 清 P2P → 停框架。
    Framework.exitMainThread()
    app.close()
    P2PRegistry.clear()
    Framework.shutdown()
}
```

直接跑 `EchoDemo`（无需任何参数，它自己会走完全部 6 个阶段并退出）：

```powershell
.\build.ps1
$env:LINGOFUSE_LIBRARY = '<demos>\lingofuse\kotlinc\temp\bin\LingoFuse64.dll'
java -cp "<demos>\lingofuse\kotlinc\temp\build\classes;.<stdlib 路径>" `
     --enable-native-access=ALL-UNNAMED lingofuse.demo.EchoDemo
```

关键输出（实测）：

```
[setup] framework running, main thread=true
[local] add(20,22) -> 42
[call] app  -> echo:hello from Kotlin
[uid]  self = 8dbd9f58...            ← 本进程隧道的 32 字节 UID
[call] uid  -> echo:via uid
[async] outcome=Success text='async hello'
[notify] half way there
[call] p2p  -> p2p:group message
[demo] all steps done
```

`--endpoint=ipc:xxx` 可以换端点名。**默认名字是给人用的**（方便人工 attach 第二个进程）；自动化脚本请传唯一名字——原因见[第 18 章](#18-已知限制与框架行为备忘)关于 IPC 服务自检的说明。

---

## 5. 五个核心抽象

| 抽象 | 生命周期 | 职责 | 关键约束 |
| --- | --- | --- | --- |
| `Framework`（object） | 进程级 | prepare / start / call / notify / async / shutdown / 选项 | `prepareDone` 每进程只成功一次 |
| `AppHandle` | 显式 `close()` | 持有一个 App，注册 Call / Notify API | 关闭顺序：先 `LF_FreeApp`，再释放 upcall stub |
| `DataHandle` | `AutoCloseable`，建议 `use {}` | 载荷读写、typed LE I/O、P2P side data | 由框架交给你的句柄**不要 close** |
| `Target`（sealed） | 值对象 | 三种寻址：`App` / `Uid` / `P2p` | P2P 不是 local-first |
| `Options`（object） | 启动前设置 | 全部 `LF_SetOption` 键的类型化封装 | 运行期 `set` 生效，`get` 返回启动快照（见第 12 章） |

一次调用的数据流：

```
你的 Kotlin 代码
   DataHandle("api")        ← LF_CreateData(apiName)
   request.writeInt32(...)  ← LF_WriteBuffer
   Framework.call(...)      ← LF_Call / LF_UID_Call / LF_P2PNAME_Call（阻塞）
        ↓ native
   目标进程的 handler(input, output)   ← upcall 进入你的 lambda
        ↓
   返回的 DataHandle（size==0 表示超时/不可达）
```

---

## 6. 三种寻址模式

```kotlin
Framework.call(Target.App("KotlinDemo"), request)   // 按 App 名，local-first
Framework.call(Target.Uid(uid32), request)          // 按隧道 UID，local-first
Framework.call(Target.P2p("group_name"), request)   // 按 P2P 组名，必经 server
```

| 模式 | 命中顺序 | 适用 | 坑 |
| --- | --- | --- | --- |
| `App` | 本进程 → 网络 | 绝大多数业务调用 | 同名 App 会抢注册，`registerCall` 返回 false |
| `Uid` | 本进程 → 网络 | 定向到某个具体隧道（会话、Worker） | UID 是"连接"的身份，重连会变；除 `LF_Get_P2P_UID` 返回的指针外，其余都要按值传 32 字节 |
| `P2p` | 只走 server | 服务发现、组播式分发 | **不是** local-first；注册表在本进程，但请求一定先到 server |

UID 从哪里来？两个来源：

1. handler 内的 `input.p2pUid()` —— 这是**发送方**的隧道 UID，属于 side data，只有入参句柄带；
2. `DataHandle.p2pUid()` 在 `LF_Get_P2P_UID` 语义下拿到的**本进程** UID（框架持有约 5 秒，绑定层立刻拷出）。

`EchoDemo` 的 `whoami` API 演示了来源 1：handler 把入参 UID 原样写回，调用方就得到了一个可寻址的 UID。

```kotlin
val uid = Target.uidFromHex("8dbd9f58-...")   // 允许带 - 和 :，内部按 32 字节解析
if (!Target.isNullUid(uid.bytes)) { ... }
```

---

## 7. 线上字节契约

跨语言互操作的唯一真理：**字节**。Kotlin 绑定严格遵守以下契约（与 `cpp/LingoFuse.h`、`go/cross/README.md` 一致）。

| 项 | 规则 |
| --- | --- |
| 整数 | **小端**（LE）。`writeInt32` 就是 4 字节 LE，没有 varint、没有长度前缀 |
| 字符串 | UTF-8 字节 + **一个 `\0` 结尾**（`writeString`）；`readString` 读到第一个 NUL 或句柄末尾 |
| UID | 定长 **32 字节** |
| 浮点 | IEEE-754 LE（`writeSingle` / `writeDouble`） |
| 复合载荷 | 顺序拼装，读方按同样顺序解；**没有**字段名、没有版本号 |
| 空回复 | `size == 0`，不是 `null`，也不是异常 |

`cross` 演示的固定契约（21 种语言共用）：

```
endpoint : ipc:cross
app      : demo

API add      : in  [int32 a][int32 b]                      → out [int32 a+b]
API inv_seri : in  [u8=200][u16=0x10][u32=0x2F][u64=0x3F]
                   [str="hello world"][f32=3.14]            → out [f32][str][u64][u32][u16][u8]
```

`inv_seri` 的回复是"逆序 + 类型保真"，专门用来抓"字节序搞反""字符串丢 terminator""float 被当 double"这类错误。Kotlin 侧实测回复为：

```
[3.14, "hello world", 63, 47, 16, 200]
```

**关于 string 的容错**：`readString()` 在旧版本对端不带 terminator 时会越界，本绑定改为"从当前位置扫到第一个 NUL，扫不到就取到句柄末尾"，并在文档里写明。`readStringBytes()` 返回不含 NUL 的原始字节。

---

## 8. DataHandle 语义

`DataHandle` 是本绑定里唯一"有状态"的东西，语义必须精确。

```kotlin
DataHandle("api_name").use { h ->      // 新建：LF_CreateData
    h.writeInt32(1)                     // 写，游标随写前进
    h.position = 0L                     // LF_SetPos，回到开头
    h.readInt32()                       // 读，游标随读前进
    println("size=${h.size} pos=${h.position} remaining=${h.remaining}")
}
```

| 成员 | 底层 | 语义 / 实测行为 |
| --- | --- | --- |
| `size` | `LF_GetSize` | 载荷字节数 |
| `position`（var） | `LF_GetPos` / `LF_SetPos` | 读写游标。**实测：`SetPos` 是惰性扩容**，见下 |
| `remaining` | 派生 | `size - position`，不会为负 |
| `setSize(n)` | `LF_SetSize` | 显式设定长度；**游标在缩小时被夹到新长度**（实测，见下） |
| `writeBytes` / `readBytes` | `LF_WriteBuffer` / `LF_ReadBuffer` | 返回实际搬运字节数 |
| `readBytesExact` | 同上 | 不足即抛 `LingoFuseIoException`（带 requested/available） |
| `tryReadBytes` | 同上 | 返回 `ReadResult`，不抛 |
| `readAllBytes` | 同上 | 从当前位置读到末尾 |
| `snapshot()` | 同上 | 不改游标的完整拷贝，适合"看一眼再决定" |
| `writeInt8/UInt8/…/writeUInt64` | 手写 LE | 齐全的定长类型 |
| `readUid` / `writeUid` | 32 字节 | 定长 |
| `p2pUid()` / `p2pName()` | `LF_Get_P2P_UID` / `LF_Get_P2P_Name` | 只对**入参**句柄有意义（side data） |
| `createPermanent(apiName)` | `LF_CreateData` | 池化长期句柄 |
| `DataHandle.fromRaw(ptr, owned)` | — | 绑定层内部用；`owned=false` 表示"框架的，别 free" |

**实测：`LF_SetPos` 是惰性扩容，不是立即扩容。**

```kotlin
h.size            // 0
h.position = 10   // 位置立刻变 10，size 仍是 0
h.size            // 0        ← 文档说"隐式扩容"，实测是惰性的
h.writeInt8(1)    // 这次写入才触发扩容
h.size            // 11       ← 前 10 字节被填 0
```

绑定层没有掩盖这件事：`position` 的 KDoc 直接写了实测语义，测试断言也按实测写（`DataHandleTest` 里有一例专门钉住这个行为）。**这是与 `LingoFuse.h` 文字描述不一致的地方，已作为基础库文档问题上报。**

**`setSize` 与游标**：扩大时游标不动；缩到游标以下时，游标被夹到新长度（`pos=3, setSize(2) → pos=2`），这是唯一能保持 `pos <= size` 的做法，测试同样钉住了它。

**一个句柄只让一个线程写**：绑定层用读写锁串行化了每个 native 调用，但 LF 的缓冲区增长路径在多线程反复触达同一句柄时会崩（详见第 18 章第 11 条）。每线程自己的句柄完全安全。

**谁负责释放**

- `Framework.call` 返回的句柄：**你负责**，用 `use {}`；
- handler 的 `input` / `output`：**框架负责**，不要 close；
- `LF_Async_Call` 回调里的 result：**框架负责**，回调返回后失效（绑定层在回调内立刻拷出字节）。

**池化与空闲回收**：native 侧有 `DataHandle_Idle_Timeout=600000` 与 `DataHandle_Pool_Scan_Interval=5000`（实测默认值），池化的句柄会在空闲 10 分钟后被回收。日志里 `hint: Data handle pool "N" handles automatically freed` 就是它在干活。

---

## 9. 回调执行模型

LingoFuse 的 handler 是**从 native 打进 JVM** 的，绑定层用 `Linker.upcallStub` 造 stub：

```kotlin
app.registerCallOrThrow("add", "add two int32") { input, output ->
    output.writeInt32(input.readInt32() + input.readInt32())
}
```

**Kotlin 侧唯一的硬要求**：回调派发方法必须是 `@JvmStatic`，否则 `MethodHandles.Lookup.findStatic` 找不到它。绑定层已经封装好（`CallbackBridges` 里 4 个 `@JvmStatic` 派发方法：Call / Notify / Async / NetworkEvent），业务代码不需要关心。

**线程模型（实测）**

| 场景 | 回调线程 |
| --- | --- |
| local-first 命中（自己在调自己） | **调用方线程**（实测线程名 `main`） |
| 跨进程 | DLL 的 worker 线程（与 `IPC_Serv_ThreadCount` 相关） |

所以 handler 里**不要**假设自己在哪个线程，也不要依赖 ThreadLocal。

**回调内的禁用清单**（会死锁，不是"可能"）

- 再调 `Framework.call` / `notify` / `shutdown`（同一条连接的自旋锁）；
- 长时间阻塞（会占住 worker，`IPC_Serv_ThreadCount` 默认 10）；
- 让异常穿透到 native（未捕获异常会跨 FFI 边界，后果不可预测）。

**异常通道**：绑定层在 upcall 外面包了 try/catch，异常不会穿到 C，而是走 `Framework.reportCallbackError(source, error)`：

```kotlin
Framework.setCallbackErrorHandler { source, error ->
    log.error("callback failed in $source", error)
}
Framework.setCallbackErrorStderrFallback(false)   // 没有 handler 时是否打 stderr
```

被静默吞掉的回调异常是排查噩梦，所以这个通道是可观测的、可测试的（`IntegrationTest` 有一例专门验证"handler 抛异常不会打断框架，且能被 handler 收到"）。

---

## 10. 异步子系统

```kotlin
val task = Framework.asyncCall(Target.App("demo"), request) ?: return   // null = 未入队
when (val outcome = task.await(10_000L)) {
    is AsyncResult.Success   -> println(outcome.bytes.size)
    is AsyncResult.Failure   -> println(outcome.error)
    AsyncResult.Timeout      -> println("no reply in 10 s")
    AsyncResult.NotQueued    -> println("framework refused")
}
```

**生命周期必须讲清楚，否则一定踩坑：**

| 事实 | 说明 |
| --- | --- |
| `param` 句柄 | `asyncCall` 返回后绑定层**不再持有**它。请求在入队时已被 native 侧取走；如果你 close 得太早，行为由框架决定（本绑定的 `asyncCall` 在内部同步完成入队，调用返回即可安全 close） |
| 结果字节 | 回调里**立刻拷出**成 `ByteArray`，之后 result 句柄由框架释放 |
| stub 退场 | `AsyncTask` 结算（成功/失败/超时/放弃）后 stub 进入延迟退场队列（`COMPLETED_GRACE_MS=5 s` / `ABANDON_GRACE_MS=60 s`），防止 native 还在用就被回收 |
| 本地命中 | **内联执行**：`asyncCall` 返回时任务已经完成，`isDone == true`。所以"本地命中观察不到超时"是设计使然，超时只能在跨进程场景测 |

`await(0)` 与 `await(-1)` 语义：`<= 0` 表示"只等已结算的结果，不阻塞"。

**真实超时**在跨进程套件里测（`RemoteAsyncTest`）：对接一个 `slow`（handler 内 sleep 1200 ms）的远端节点，`await(300)` 必须拿到 `Timeout`，而**迟到的回复不能炸**——这条断言比"能超时"值钱得多。

---

## 11. JSON 与 LfIo

行业惯例是把 JSON 文本塞进 `DataHandle` 传。为了让用户不必拖第三方库，绑定自带一套严格实现：

```kotlin
// 写
val obj = JsonValue.obj(
    "id" to 42,
    "name" to "张三",
    "tags" to JsonValue.arr("a", "b"),
    "nested" to JsonValue.obj("ok" to true)
)
LfIo.writeJson(handle, obj)            // 自动加 \0 结尾（字符串帧）

// 读（容错版）
when (val r = LfIo.tryReadJson(handle)) {
    is DataHandle.ReadResult.Ok -> println(r.value)
    else -> println("empty or malformed")
}
```

| 类型 | 说明 |
| --- | --- |
| `JsonValue.Null` / `Bool` / `Num(raw)` / `Str` / `Arr` / `Obj` | `Num` 保留**原始文本**（`asLong()` / `asDouble()` 才转换），避免 1e400 被悄悄改成 Infinity |
| `JsonWriter` | 紧凑输出；非 ASCII 直接写字面量（UTF-8），不转 `\uXXXX` |
| `JsonParser` | 严格模式：拒绝尾随垃圾、拒绝单引号、深度上限 **512**、错误带 offset |

`LfIo` 是"帧"的图层：

```kotlin
LfIo.writeString(h, "abc")        // UTF-8 + \0
LfIo.readString(h)                // 到 NUL 或末尾
LfIo.readStringBytes(h)           // 不含 NUL
LfIo.writeRawJson(h, text)        // 原样写（调用方保证合法）
LfIo.readRawJson(h)               // 原样读
LfIo.readAllBytes(h)              // 整块
```

---

## 12. Options 选项表

全部键、本机实测默认值、以及两个"文档 vs 实现"的差异：

| 键 | 绑定方法 | 实测默认 | 说明 |
| --- | --- | --- | --- |
| `Wait_Connection_Timeout` | `setWaitConnectionTimeout(ms)` | 30000 | 连不上时的等待上限 |
| `IPC_Serv_ThreadCount` | `setIpcServThreadCount(n)` | 10 | server worker 数 |
| `IPC_Serv_MaxQueueLength` | `setIpcServMaxQueueLength(n)` | 10240 | 队列长度 |
| `IPC_Serv_MaxMsgSize` | `setIpcServMaxMsgSize(n)` | 32768 | 服务端**命令队列**的单条消息上限。**实测它不限制 data payload**：把它压到 1024 字节，8 MiB 载荷仍然完整往返（见第 18 章） |
| `Fixed_Sequenced_Time` | `setFixedSequencedTime(ms)` | 20000 | sticky 路由窗口（P2P sequenced） |
| `LF_P2P_name` | `setP2pName(name)` | 空 | 进程的 P2P 组名；**唯一可运行期往返的选项** |
| `DataHandle_Idle_Timeout` | `setDataHandleIdleTimeout(ms)` | 600000 | 池化句柄空闲回收 |
| `DataHandle_Pool_Scan_Interval` | `setDataHandlePoolScanInterval(ms)` | 5000 | 回收扫描周期 |
| `No_Reponse_Cmd_NULL_Flush_Threshold` | `setNoReponseCmdNullFlushThreshold(n)` | 5000 | 历史拼写就是 `No_Reponse`，保留 |
| `Quiet` | `setQuiet(bool)` | True | 少打日志 |
| `ConsoleOutput` | `setConsoleOutput(bool)` | True | 是否输出到控制台 |
| `Overlap_Connection` | `setOverlapConnection(bool)` | — | 重叠连接（推荐开） |
| `Wait_Connection_ReadyOk` | `setWaitConnectionReadyOk(bool)` | — | 等 ReadyOk（推荐开） |
| `ShowThreadID` | `setShowThreadId(bool)` | — | 日志带线程 ID |
| `password` | `setPassword(s)` | — | 回读是 `********` |
| `debug` | `setDebug(cmd)` | — | **write-only**，回读 `(no value: debug is write-only)` |

**两个必须知道的实测差异**

1. **`get` 是启动快照**：运行期 `set` 确实生效（库会打印 `Wait Connection TimeOut = 7.50` 这样的行），但 `get` 仍返回进程启动时的值。唯一例外是 `LF_P2P_name`（活设置，可往返）。因此 `OptionsTest` 在启动前跑，`integration` 里只断言"快照行为"。
2. **布尔值规范形式是 `True` / `False`**：写非布尔文本会被 native 侧解析成 `True`。绑定的 `setBoolean` 已统一写成 `True`/`False`，不要绕过它自己拼字符串。

---

## 13. 状态、网络事件、P2P 注册

**status 队列**（native 侧的诊断消息，也是排查"为什么没连上"的第一现场）

```kotlin
val count = LingoFuseStatus.statusCount()
val messages = LingoFuseStatus.drainStatus(32)      // 最多取 32 条
for (line in messages) println(line)
LingoFuseStatus.postStatus("my custom marker")      // 写回队列，方便对时序
if (!LingoFuseStatus.checkMainThread()) { /* 主线程没跑起来 */ }
```

**就绪查询**（比"睡 2 秒"可靠得多）

```kotlin
LingoFuseStatus.checkApp("demo")                        // App 是否可见
LingoFuseStatus.checkApi("demo", "add")                 // App + API
LingoFuseStatus.checkUid(uid32)                          // 某个 UID 是否可见
LingoFuseStatus.checkP2pNameApi("group", "p2p_echo")
LingoFuseStatus.waitForApi("demo", "add", 15_000L)       // 带截止时间的轮询
LingoFuseStatus.waitForApp("demo")
LingoFuseStatus.waitForP2pApi("group", "p2p_echo")
```

**网络事件**（全局，进程一份）

```kotlin
NetworkEvents.set(
    onConnect = { addr -> println("connected: $addr") },
    onDisconnect = { addr -> println("disconnected: $addr") }
)
// NetworkEvents.clear()  ← 退场
```

实现细节：装新 stub **先**装好再 `LF_SetNetworkEvent`，然后才退场旧 stub，避免中间出现空窗期崩溃。

**P2P 注册**（进程级命名空间，不属于某个 App）

```kotlin
P2PRegistry.registerCall("p2p_echo", "process-wide echo") { input, output ->
    output.writeString("p2p:" + input.readString())
}
P2PRegistry.registerNotify("p2p_tick", "one-way") { input -> println(input.readString()) }
P2PRegistry.unregister("p2p_echo")
P2PRegistry.clear()    // 进程退出前调用
```

---

## 14. 异常体系

```kotlin
open class LingoFuseException(message: String, cause: Throwable? = null)
class LingoFuseIoException(...)               // 读不够字节、句柄已失效
class LingoFuseObjectDisposedException(...)   // 用了已 close 的句柄
class LingoFuseRegistrationException(...)     // registerCall 被拒（重名/已关闭）
class LingoFuseTimeoutException(...)          // 只有显式选择"抛异常"的路径才会抛
```

设计原则：**默认不抛**。`Framework.call` 永不返回 null，超时就是 `size == 0`；想要 null 用 `tryCall`；想抛异常用 `AsyncTask.awaitOrThrow`。理由：IPC 的超时是常态，不是异常路径。

---

## 15. 跨语言互操作

互操作是验证 "wire 契约没写错" 的终极手段。Kotlin 侧提供与其它语言**同构**的三件套：

```powershell
# 中转（官方 CI 二进制即可，或用 Kotlin 版 CrossService）
<lingofuse-root>\Binary\CrossService.exe

# Kotlin 节点：注册 add / inv_seri / slow
java -cp ... lingofuse.demo.cross.CrossNode --endpoint=ipc:cross --app=demo --idle-seconds=60

# Kotlin 压测端：32 线程 / 10 s / 1 ms 间隔，输出与其它语言一致的汇总
java -cp ... lingofuse.demo.cross.CrossCall --endpoint=ipc:cross --seconds=10 --threads=32
```

**实测结果（本机 TestHost-1，Windows）**

| 方向 | 调用方 | 被调方 | 结果 | 吞吐 |
| --- | --- | --- | --- | --- |
| 官方 → Kotlin | `Binary\CrossCall.exe`（原生，32 线程/10 s） | Kotlin `CrossNode` | **1568 / 1568 成功**，0 失败 | 155.7 calls/s |
| Kotlin → 官方 | Kotlin `CrossCall`（16 线程/8 s） | `Binary\CrossNode.exe` | **624 / 624 成功**，0 失败 | 77.6 calls/s |
| Kotlin → Kotlin | Kotlin `CrossCall`（16 线程/6 s） | Kotlin `CrossNode` | 464 / 464 成功 | 75.9 calls/s |

三行数据里最值钱的是 `inv_seri` 的**双向字节一致性**：官方节点打印 `[3.14, "hello world", 63, 47, 16, 200]`，Kotlin 节点也打印同样的序列——说明 u8/u16/u32/u64/string/f32 六种类型的读写、逆序、LE 全部对得上。

---

## 16. 测试体系

```powershell
.\test.ps1                 # build → 11 个套件（各自独立 JVM）→ EchoDemo 验收 → 汇总
.\test.ps1 -Transport both # 额外把 remote-async 在 TCP 上再跑一遍（同一套用例，两种传输）
.\test.ps1 -SkipBuild -Suite json,lfio   # 只跑指定套件
```

**为什么每个套件一个 JVM**：`LF_PrepareDone` 是每进程一次、`LF_Shutdown` 会释放整进程的句柄。混在一起跑，重启类测试会变成跨测试污染。

| 套件 | 例数 | 覆盖 |
| --- | --- | --- |
| `data-handle` | 51 | 全部整数宽度的 MIN/MAX/0/-1、u32>Int.MAX、u64 位模式、NaN/±Inf/-0.0 位模式、1 MiB 二进制、字符串多帧、惰性扩容、`setSize` 夹紧游标、permanent/借用句柄 |
| `string-frame` | 14 | UTF-8 1/2/3/4 字节、ZWJ 家庭 emoji、空串、内嵌 NUL 截断、无 terminator、非法 UTF-8 替换字符、64 KiB 中文、1 MiB |
| `json` | 40 | 深度 513/514 精确边界、完整转义表、`\u0000`、孤立代理、重复键、BOM、`1e400`、`01`/`1.` 的文本保留、两次固定种子 fuzz（共 100 次） |
| `lfio` | 25 | 字符串帧、JSON 帧、raw 透传、空帧 vs `null`、多帧顺序、`Target` 全部拼写与拒绝项 |
| `options` | 24 | 16 个键常量的精确文本、全部键可回读、默认值快照、`passwd` 别名、非数字归零、负数按无符号回显、`Long.MAX` 溢出归零 |
| `async-state` | 21 | 状态机全迁移、两个等待者、100 任务/8 线程、`Failure(null)`、空载荷成功、重复 complete、`await(0)`/负超时 |
| `concurrency` | 10 + 1 skip | 8 线程独立句柄、并发快照、close 竞态、resize 竞态、64 线程创建销毁、permanent、JSON/UID 纯函数并发；**1 条 skip 记录已复现的基础库崩溃**（见第 18 章第 11 条） |
| `negative` | 19 | 空/重复注册、未注册 unregister、大小写不敏感、`localCall` 靠句柄名寻址、超时 0/负数、未知 app/api、关闭后每个入口都抛 `ObjectDisposedException` |
| `integration` | 37 | 三种寻址 × call/notify、异步与 sequenced、side data、1 MiB 同步载荷、错误通道、status 队列、大小写、句柄复用 |
| `lifecycle` | 3 | `prepareDone` 语义、shutdown 后重启、第二轮仍能服务 |
| `remote-async` | 12 | 跨进程同步/异步/sequenced、**真实超时 + 迟到回复**、16 个在途异步、256 KiB typed 载荷、未注册 API；`-Transport both` 时 IPC 与 TCP 各跑一遍 |
| Demo 验收 | 7 个标记 | `EchoDemo` 每阶段的关键输出行逐条检查 |

**合计 269 例：268 通过、0 失败、1 条记录性 skip**（最近两次全量 `-Transport both` 结果一致：`passed=268 failed=0 skipped=1`）。那条 skip 不是"没写"，而是**已稳定复现的基础库缺陷**，用 skip 让它出现在报告里而不是假装通过：

> 同一 `DataHandle` 被 8 个线程写（并发或 join 串行移交、每线程 100 帧）会崩在 `LingoFuse64.dll → mimalloc64.dll`（`EXCEPTION_ACCESS_VIOLATION`）。8×10、16×10、2×400 能过，说明与"缓冲区增长期间被多少线程碰过"有关。绑定层的锁已经把 native 调用串行化了，所以这是 **LF 的缓冲区增长路径按调用线程的分配器堆 free** 导致的问题，不是绑定并发 bug。可用结论：**一个句柄只让一个线程写**（每线程自己的句柄完全安全，已由 `concurrency` 套件覆盖）。

**Demo 验收对已知初始化竞态重试一次**：LF 偶发在启动时卡进自己的 `Server appears deadlocked ... entering repair mode` 循环，导致 app 一直不可见（第 18 章第 1 条）。`test.ps1` 此时会打印 `[warn] EchoDemo hit the LF init race ... retrying once` 并用新 endpoint 重跑一次，第二次仍失败才判红——既不让偶发竞态污染"全绿"，也不把失败藏起来（`demo-echo.retry.txt` 会留档）。

JSONL 报告格式（与其它语言一致，`temp\test\*.jsonl`）：

```json
{"type":"suite-start","suite":"json","count":40}
{"type":"test","suite":"json","name":"...","status":"pass","duration_ms":3}
{"type":"suite-end","suite":"json","passed":40,"failed":0,"skipped":0,"duration_ms":30}
{"type":"summary","passed":40,"failed":0,"skipped":0,"duration_ms":30}
```

**加一个测试**：在对应 `*Test.kt` 里 `test("name") { ... }`，断言用 `Harness.kt` 的 `assertTrue/assertFalse/assertEquals/assertThrows/assertNear/assertContains`；异步断言统一用 `awaitUntil(ms) { ... }`（轮询到截止时间，不用固定 `sleep`）；每例前后需要清理时用 `beforeEach`/`afterEach`（`afterAll` 只在整套件末尾跑）。测试要访问主模块的 `internal`（比如 `AsyncTask.complete`），编译时加 `-Xfriend-paths=`（`build.ps1` 已加）。

---

## 17. 性能实测

| 场景 | 数字 | 怎么测的 |
| --- | --- | --- |
| 进程内 local-first 调用 | **71 µs/次**（5000 次平均，最差 4.8 ms 冷启动尖峰） | 注册 `add`，同进程 5000 次往返 |
| 跨进程 IPC 单次往返 | **202 ms/次**（200 次平均，最差 209 ms，极其稳定） | 单线程对 `CrossNode.exe`（`LatProbe`） |
| 跨进程 TCP 单次往返 | **158.7 ms/次**（200 次平均，最差 208 ms） | 同一套 Kotlin 三件套换 `127.0.0.1:9901` |
| 跨进程吞吐（IPC） | ≈ **线程数 × 5 calls/s** | 32 线程 → 155/s，16 线程 → 77/s，线性 |
| 跨进程吞吐（TCP） | 16 线程/8 s → **753 次、92.2 calls/s**（100% 成功） | 同配置换 TCP 端点 |
| 大载荷往返（IPC） | 1 MiB **412 ms** / 4 MiB **544 ms** / 8 MiB **1087 ms**，字节全等 | `BigPayloadProbe` 1/4/8 MiB 回显 + size 校验 |

**结论必须说清楚**：那个 200 ms 不是 Kotlin 的开销，也**不是 IPC 轮询的锅**——同样三件套换 TCP 端点是 158.7 ms/次，同一量级。用官方原生 `CrossCall.exe` 打同一个中转，每条线程同样是 ~204 ms/次（1568 calls ÷ 32 线程 ÷ 10 s）。也就是说 150–200 ms 是**跨进程中转一次调用的固有延迟**，绑定层只是忠实地等在那里。Kotlin 侧真正的开销体现在进程内 71 µs 上，扣掉 `LF_CreateData` 与读写拷贝后，FFM 自身开销在微秒级。

**经验值**：单进程内的编排、插件、进程内微服务用 local-first，放心用；跨进程高频 RPC 要按"每线程 5 次/秒"来估算，别指望 IPC/TCP 给你 10k QPS。大载荷不用怕：8 MiB 一次往返约 1.1 s，且**不需要**动 `IPC_Serv_MaxMsgSize`（见第 18 章）。

---

## 18. 已知限制与框架行为备忘

1. **IPC 服务自检竞态会让 `LF_PrepareDone` 首次返回 0（实测，且已复现过 2 次）**

   现象（native 日志原文，队列名每次都是全新的唯一名）：

   ```
   [IPC] Creating new IPC service queue "lfkotlina1379284080" ...
   [IPC] Server successfully started on queue "lfkotlina1379284080"
   [IPC] Server appears deadlocked (timeout), entering repair mode. Clearing queue ... and restarting...
   ```

   `Server successfully started` 之后立刻自检超时 → 进 `repair mode` 无限循环 → `LF_PrepareDone` 返回 0（它的返回值是 `Init_Succeeded`，0 表示初始化失败，不是"已在运行"）。
   触发条件是**建隧道时没有按推荐配置开 `Overlap_Connection` / `Wait_Connection_ReadyOk`**：默认配置下 service 自检和 client 接入并发抢同一个队列，自检的 echo 被 client 抢走就判死。
   绑定的处理：`LifecycleTest` 现在与其他套件/示例一致地在 `beforeAll` 里设置推荐选项，并在 `prepareDone != 1` 时把 native status 队列的原文塞进断言消息。修完后连续 6 次、加两轮全量 `test.ps1` 均 100% 通过。
   **这是基础库层的健壮性问题，不是绑定 bug，也不修改 LF**——但建议 native 侧把"自检失败"与"初始化失败"分开上报，并让 repair 有上限。

2. **`LF_SetPos` 惰性扩容**（见第 8 章）：位置立即变，长度下一次写入才变，空洞填 0。

3. **`LF_GetOption` 返回启动快照**（见第 12 章）：只有 `LF_P2P_name` 是活设置。

3b. **`IPC_Serv_MaxMsgSize` 不限制 data payload（实测，推翻了经验说法）**

   `Z.LingoFuse_Export.pas` 里这个键只赋给 `TZNet_Server_IPC.IPC_Serv_MaxMsgSize`，管的是服务端**命令队列**的单条消息。实测三组对照（同一 1/4/8 MiB 载荷，只改这个值）：

   | `IPC_Serv_MaxMsgSize` | 1 MiB | 4 MiB | 8 MiB |
   | --- | --- | --- | --- |
   | 不设（默认 32768） | PASS 412 ms | PASS 544 ms | PASS 1087 ms |
   | 16 MiB | PASS | PASS | PASS |
   | **1024 字节** | PASS 536 ms | PASS 558 ms | PASS 1195 ms |

   字节全部一致、node 侧收到的 size 与发送一致。结论：**抬它不是为了传大载荷**，别拿它当"大消息开关"；payload 走的是分段数据面。

4. **`LF_Call` 系列永不返回 NULL**：超时/不可达返回空句柄（`size == 0`）。绑定层保留了这一语义，没有把它包装成异常。

5. **`LF_PrepareDone` 每进程只成功一次**：第二次返回 0 表示"已在运行"，不是错误。要"重启"必须先 `LF_Shutdown`（`Framework.resetPrepare()` 只重置绑定层的本地记账）。

6. **P2P 不是 local-first**：即使组内有自己，请求也要过 server。

7. **回调内禁止重入**（见第 9 章）。

8. **`LF_Get_P2P_UID` 返回的指针约 5 秒后失效**：绑定层立刻拷出，用户拿到的永远是 `ByteArray` 拷贝。

9. **异步结果可能带尾部 NUL**：raw 帧的 result 有时以 `\0` 结尾，`decodeTextFrame()` 会截断到第一个 NUL；二进制消费方请用 `readAllBytes()` 后自行按契约解析。

10. **`<demos>` 是 SMB 共享（`\\fileserver\Demos`），目录在这个共享上根本删不掉**
   `Remove-Item -Recurse` 会因为"先删父再删子"报"目录不是空的"；`[System.IO.Directory]::Delete`、`rd /s /q`、UNC 路径三种方式都会**返回成功但目录依然存在**（ACL 里 Everyone 是 FullControl，所以是服务器侧行为，不是权限）。可用的只有**改名与搬移**。
   因此 `clean.ps1` 的验收口径是 **"不留任何文件"**：文件逐个删除并复核为 0，剩下的空目录外壳会列出并说明（实测：本次全量收尾删除 169 个文件，留 39 个空目录外壳）。`build/clean/test` 三个脚本都按此实现。

11. **同一个 `DataHandle` 被多个线程写会崩在 mimalloc（实测，稳定复现）**

   绑定层的锁已经把每次 native 调用串行化了，但下面两种形态都会让进程直接崩掉（不是异常，是 `EXCEPTION_ACCESS_VIOLATION`）：

   ```
   C  [mimalloc64.dll+0x3d30]
   C  [LingoFuse64.dll+0x165a0] → … → LF 写/扩容路径
   ```

   - 8 线程并发 `writeString` 同一个句柄（每线程 100 帧）；
   - 8 线程通过 `join` **串行移交**同一个句柄（每线程 100 帧）。

   对照实验：`8×10`、`16×10`、`2×400` 都通过，说明触发条件与"缓冲区增长期间被多少线程碰过"相关，而不是单纯的字节数。结论指向 **LF 的缓冲区增长路径按"当前调用线程"的分配器堆去 free 属于别的线程的块**——这是基础库层的缺陷，绑定层无法用锁规避（锁只能保证不并发进入，不能改变 LF 选哪个堆）。

   工程口径：**一个句柄只让一个线程写**；每线程自己的句柄（`data-handle`/`concurrency` 套件的主体）完全安全。`concurrency` 套件用一条 `skip` 把这个崩溃记录在报告里，而不是删掉测试假装没这回事。

12. **`localCall` / `localNotify` 是按"入参句柄的 API 名"寻址的，且大小写不敏感**

   ```kotlin
   app.registerCall("CaseAPI") { _, out -> out.writeString("ok") }

   DataHandle("CaseAPI").use { app.localCall(it) }  // size=3 "ok"
   DataHandle("caseapi").use { app.localCall(it) }  // 同样命中
   DataHandle("q").use { app.localCall(it) }        // size=0，不抛
   ```

   这是 C ABI 的语义（`LF_LocalCall` 只看句柄里存的名字），不是绑定的选择。它解释了一个常见疑惑："我明明注册了，为什么本地调用返回空？"——句柄名写错了，而框架把它当作"无此 API"的合法空结果。

13. **Options 的数值解析有三个会静默改值的实测行为**

   | 输入 | 回读 | 说明 |
   | --- | --- | --- |
   | `"many"` / `""` | `"0"` | 解析失败即归零，不报错 |
   | `-5` | `"18446744073709551611"` | 字段是无符号 64 位；`getLong()` 因溢出返回 0 |
   | `Long.MAX_VALUE` | `"0"` | 解析溢出，落回 0 |

   配置数值后**一定回读校验**（`options` 套件把这三条都钉住了）。

14. **同一套 remote 用例可以跑两种传输**

   ```powershell
   .\test.ps1 -Transport tcp    # Kotlin 中转 + 127.0.0.1:9901
   .\test.ps1 -Transport both   # IPC 跑一轮、TCP 再跑一轮，汇总里两行
   ```

   官方 `Binary\CrossService.exe` 只监听 `ipc:cross`（忽略 `--endpoint`），所以 TCP 必须用 `-Relay kotlin`（脚本在 `-Transport tcp/both` 时自动切）。两轮各 12 例，最近两次全量均全绿。

---

## 19. 故障排查

| 现象 | 真因 | 处理 |
| --- | --- | --- |
| `UnsatisfiedLinkError: no LingoFuse64 in java.library.path` | 没设库路径 | 设 `LINGOFUSE_LIBRARY=<绝对路径>` 或 `-Dlingofuse.library=<路径>`（**PowerShell 传 `-D` 必须加单引号**，否则 `-Dfoo.bar=x` 会被吃掉成 `.bar=x`） |
| `IllegalCallerException` / `WARNING: A restricted method in java.lang.foreign has been called` | 缺 native access 开关 | 加 `--enable-native-access=ALL-UNNAMED`（Linux/macOS 也可用 `Enable-Native-Access: ALL-UNNAMED` manifest 项） |
| `missing native symbol` 报一堆 | DLL 版本比头文件旧 | `NativeMethods.missingSymbols()` 会列出缺的符号；用 `..\Binary` 里配套的 DLL |
| 调用返回 `size == 0` | 目标不可达 / API 不存在 / 超时 | 先 `LingoFuseStatus.drainStatus()` 看 native 侧说什么；再 `checkApi(app, api)` |
| `readBytesExact requested N but only 0 available` | 对方没写数据，或写读顺序不一致 | 对着第 7 章的契约逐字段核对；字符串别忘了 terminator |
| 跨进程 `"app" no connection` | 中转与节点不在同一个端点 | 检查 `CrossService.exe` 实际监听的队列名（它的日志会打印 `LF_PrepareService: Service("ipc:cross",...)`；**捆绑版本忽略 `--endpoint`**） |
| 测试莫名超时（每套件 300 s 上限） | IPC 自检失败进 repair 死循环 | 建隧道前按推荐配置开 `Overlap_Connection` / `Wait_Connection_ReadyOk`；`test.ps1 -PerSuiteTimeoutSec` 兜底 kill；日志里出现 `entering repair mode` 的失败会被自动重跑一次（`*.attempt1.*` 留档） |
| `registerCall` 返回 false | 同名 API 已注册 / App 已关闭 | 用 `registerCallOrThrow` 让错误立刻可见 |
| 中文变问号 | 控制台编码 | 运行加 `-Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8`（`test.ps1` 已通过 `JAVA_TOOL_OPTIONS` 统一设置） |

---

## 20. 与其它语言绑定的对齐清单

新增一种语言绑定，本质是把同一份 C ABI 契约重述一遍。Kotlin 版逐项对齐如下（可直接当作"新语言 checklist"）：

| 项 | 状态 |
| --- | --- |
| 59 个导出符号全覆盖 | ✅ `NativeMethods.EXPORT_COUNT = 59`，启动自检 `missingSymbols()` 为空 |
| `DataHandle` typed LE 读写 | ✅ 含 i8/u8/i16/u16/i32/u32/i64/u64/f32/f64/uid |
| 字符串帧（UTF-8 + NUL） | ✅ `LfIo` |
| 三种寻址 | ✅ `Target.App` / `Target.Uid` / `Target.P2p` |
| Call / Notify / SequencedNotify | ✅ |
| Async（4 个变体 + 结果/超时/放弃） | ✅ |
| Options 全键 + 类型化封装 | ✅ 含 password 掩码、debug write-only |
| status 队列 + 就绪查询 + waitFor* | ✅ |
| NetworkEvents（connect / disconnect） | ✅ |
| P2PRegistry（进程级） | ✅ |
| 回调错误通道 | ✅ 可注入 handler + stderr 兜底 |
| JSON 编解码 | ✅ 自带，严格解析 |
| cross 三件套 demo | ✅ Service / Node / Call，输出格式与其它语言一致 |
| JSONL 测试报告 | ✅ 11 套件 269 例（268 通过 + 1 条已复现缺陷的 skip） |
| 零第三方依赖 | ✅ 只有 `kotlin-stdlib` |
| 相对路径 / 可拷贝 | ✅ 脚本全部由 `$PSScriptRoot` 推导 |

---

## 结语

这个绑定的价值不在"又支持了一种语言"，而在**把 LingoFuse 的隐式契约写成可执行的断言**：字节序、terminator、UID 生命周期、回调重入禁令、异步结算时机、选项快照语义、缓冲区归属——每一条都有测试钉着。下次改 native 侧，跑一遍 `.\test.ps1`，269 例里哪条红了，就是哪条契约被动了（并发那 1 条 skip 也已经把已知缺陷的复现形态写死在用例名里）。

如果本文件与实测冲突，**以实测为准**，并且请把这条冲突补进第 18 章和测试里——文档会过期，断言不会。
