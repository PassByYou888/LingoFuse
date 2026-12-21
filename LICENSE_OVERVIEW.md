# lingo-fuse 许可协议统一说明

> 适用项目：`lingo-fuse`（GitHub：`PassByYou888/lingo-fuse`）
> 规范版本：Z 系 GitHub 开源项目《许可协议统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `01b62a4`（整理前 HEAD）；本文件只汇总许可事实，不替代根 `LICENSE` 与第三方许可原文，也不构成法律意见。

## 1. 结论速览

- 项目定位：跨语言通讯与智能体底座（核心原生库 + 21 种语言绑定 + 工具链）
- 根许可：**MIT（核心源码、生成器、语言绑定、测试与文档）**
- SPDX 标识：`MIT`
- 版权归属：Copyright (c) 2026 老张（PassByYou888）及 LingoFuse 贡献者；`erlang/LICENSE`、`r/lingofuse/LICENSE` 以各自版权人为准
- 根许可全文：`LICENSE`（MIT）；另有 `erlang/LICENSE`、`r/lingofuse/LICENSE`
- 第三方材料登记：无独立 `THIRD_PARTY_NOTICES.md` 或 `LICENSES/`；第三方组件在 README 许可段列明
- 许可结构：MIT 主许可 + 随附二进制与算法组件的第三方原许可
- 商业分发关注度：**中**。主仓为 MIT，但随附 `Binary/` 的 mimalloc、Z.Cipher 中的 Blowfish/MD5/Serpent 等第三方归属只在 README 声明，缺少统一清单与全文目录。

## 2. 原创部分与许可范围

核心源码、代码生成器、20 余种语言绑定、测试与文档由老张及 LingoFuse 贡献者编写，按根目录 MIT 发布；Erlang 与 R 目录内另有各自的 MIT 许可文件，以其中版权人为准。

## 3. 第三方组件与派生来源

- `Binary/` 中的 Microsoft mimalloc（MIT，Copyright (c) Microsoft Corporation）；原生库 `LingoFuse*.dll`、`z_ipc_*.dll` 为本项目产物。
- TCP 传输默认对称加密使用 Z.Cipher 算法集合：Blowfish 为 mbed TLS 移植（Apache-2.0，ARM Limited）；MD5 汇编派生自 Peter Sawatzki / Maxim Masiutin 的公开实现（MPL-2.0 或 LGPL-3.0-or-later 双许可）；Serpent 为官方参考实现移植（上游未附明确许可，列为残余风险）。
- JavaScript 绑定的开发依赖 koffi（MIT）未随仓库分发；其余未标注第三方归属的算法按仓库整体 MIT 处理。

## 4. 非代码资产、预编译产物与外部依赖

- `Binary/` 随附 Windows 32/64 位预编译 DLL 与 mimalloc DLL；GitHub Release `pre_build` 提供生成器工具与动态库。
- `test/test.zip` 为预编译测试可执行文件；不含 `node_modules`、模型权重或外部 LLM 服务。
- 各语言绑定为独立目录，部分目录内自带 LICENSE，权限以各自文件为准。

## 5. 专利、标准与名称

- 加密、通讯与压缩算法可能涉及独立专利或出口管制；MIT 只授予著作权许可，不提供专利许可或合规担保。
- LingoFuse、.NET、Java、Python 等名称仅用于说明兼容性，不代表相关组织背书。

## 6. 分发义务与使用前自评

- 分发源码或二进制前：保留 `LICENSE`、版权声明与源文件头归属；本仓库目前没有独立 `THIRD_PARTY_NOTICES.md` 或 `LICENSES/`，正式分发前须按第 7 节补齐第三方声明与全文。如项目为 GPL 许可，须按 GPLv3 提供对应源码并沿用同一许可。
- 修改第三方文件时：保留原版权头与许可声明，并注明修改内容与日期。
- 商业分发、闭源集成、应用商店或硬件内置前：逐项核对第 3、4、5 节的第三方条款与专利状态；GPL 项目不得把衍生作品改为闭源专有许可。
- 不接受任一残余风险时：先替换相关组件或取得授权，否则不要使用或分发。

## 7. 残余风险与待办

- Serpent 参考实现未附明确许可文本，商业分发前应补证或替换。
- `Binary/` 与 Z.Cipher 第三方组件只在此 README 声明，缺少 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/` 全文目录。
- Windows 预编译 DLL 依赖 VC++ 2015-2022 可再发行程序包；Linux/macOS 构建路径尚未系统验证，Linux 源码 include 路径存在 Windows 风格反斜杠。
- 跨平台支持只在 Windows 完整验证；多语言绑定的非 Windows 平台完善度不一，需要按语言逐项核实。

## 8. 维护规则

- 根 `LICENSE` 是根许可的唯一权威文本；本文件只做汇总，冲突时以根许可与第三方原文为准。
- 新增或升级第三方代码、资源、预编译产物时，同步更新 `THIRD_PARTY_NOTICES.md`、`LICENSES/`、源文件头与本文件。
- 第三方许可不得被根许可覆盖或重写；不得删除上游版权头与许可文本。
- 修改本文件须更新整理日期与基线提交。

## 9. 声明

本文件不构成法律意见，不提供专利 FTO 分析，也不构成权利无瑕疵担保。采用前请按自身使用场景核对全部许可原文；有商业或合规疑问时咨询专业律师。
