# 01　哪些能力已经有证据支持

> 历史研究资料，保留供第二阶段参考。产品范围、排期与验收以[当前总方案](../../DeepDive.md)为准。

**调研截点 2026-12-25（北京时间）｜目标平台 macOS｜决策建议：进入限范围原型验证。**

最值得投入的能力是让用户演示一次流程，下一次换一批数据，助手能解释哪些规则沿用了示范，哪些值取自现场，中断后能说清已经改了什么。先验证**同一应用组合、同一业务过程、不同输入与部分界面变化**。一次示范不足以确定所有未出现的业务分支，也没有证据支持任意软件上的无人值守承诺。

## 1. 从用户体验拆到开源能力

[OpenAI 的 Skydive 介绍](https://openai.com/index/meet-skydive/)说明了持续视频、直接音频流、动作执行中同步观察、实时检查与用户优先接管。其推理栈和模型训练细节未在该文中提供。首版对齐的是自然下令、看见进度、途中改口、随时接管。不能根据开源客户端推断可复现同等延迟。

| 对象及检查版本 | 核对到的能力 | 对 DeepDive 的影响 |
|---|---|---|
| [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/README.zh-CN.md) · 5af5911 | [Swift 持续采集和新帧](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Capture/ScreenCaptureEngine.swift)、[Quartz 输入](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Input/QuartzActionExecutor.swift)、[Python 快慢执行与停止](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/agent/runtime.py)、[跨会话回查](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/context/history_store.py) | 首选作原型外壳与交互基线。历史记录可查过去的操作，恢复某条业务记录仍需单独记账。原始帧与用户输入的保留策略必须重设。[Apache-2.0](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/LICENSE) |
| [Freefall](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/README.md) · 75d63e7 | [每条命令的安全判断](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/src/freefall/safety/gate.py)、接管、分段计时。[Routines](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/src/freefall/tasks/routines.py) 从已确认的代理动作提取角色和标签，目标不稳时退回规划，限定可记录输入，最多 40 个保存步骤 | 借鉴动作前检查、重新定位、执行回执和脱敏。40 是 routine 容量，并非总任务上限，计数单位也与 UI-Mate 不同。它的记录源和人类自由示范有差别。[MIT](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/LICENSE) |
| [StarDive 中文桌面版](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/README.md) · 5fd8fdb | 源于 Freefall，中文语音、指导、预演、执行、应用共享范围和任务历史 | 参考中文交互和授权体验。[许可声明](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/NOTICE.md)区分继承的 MIT 部分与新增的非商业部分。独立实现新增交互，避免产品后续发行受限 |
| [DanielOu1208/stardive](https://github.com/DanielOu1208/stardive/tree/9b6167355567ea8e61b223c3ab4e98c788dea256) · 9b61673 | 同名项目，iPhone 上的语音代理与测试执行器 | 借鉴语义定位思路。iOS 的设备配对和执行通路不作为 Mac 依赖 |
| [Tencent/UI-Mate](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/README.md) · 5eadd5f | [macOS 使用指南](https://ui-mate.github.io/usage.html)展示录制、处理、编辑与挂载。[公开驱动](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/agents/demo_workflow.py)消费已分段的 JSON，按当前子任务提供清单、目标、完成条件和关键动作 | 借用示范数据格式和评测方法。原始录制转成可迁移规则、验证器、恢复策略需要独立验证。推理代码与权重按[许可说明](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/LICENSE)处理，第三方组件另查 |

**选型依据。** 当前工作区旁已有 MiniSkydive 源码，本次只读检查了该版本。它已有 Mac 采集、语音和动作执行链路，能减少第一轮集成变量。Freefall 作为第二个对照和安全设计参考。两个项目各自都有动作循环，拼接后容易出现两边同时发输入、停止指令只停一边的情况。DeepDive 保留一个原生输入出口，工作流层独立于具体外壳。若实测无法在每次派发前撤销旧命令，则保留录屏与界面，替换输入执行器。

## 2. 研究结果怎样解读

| 证据 | 原始条件和结果 | 能支持的判断 |
|---|---|---|
| [MiniSkydive 报告](https://arxiv.org/abs/2612.35593)及[仓库表格](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/README.zh-CN.md) | 同一研究团队在 Ubuntu OSWorld-Verified 360 题、30 步预算报告 MiniSkydive 严格成功率 47.2%，慢思考基线 46.7%，Freefall 19.2%。Skydive-Arena 的 13 项均分分别有 MiniSkydive 453.0 和闭源 Skydive 814.7，满分 1,000 | 可选作实时交互起点。分值与环境、当时版本、所用模型绑定，无法据此判断最新 Mac 版本的百步任务表现 |
| [Freefall 测量说明](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/BENCHMARKS.md) | 真实模型跑固定小任务，另有模拟模型的离线速度测试 | 可借用分段时延分析。模拟器速度不可用来承诺真实端到端时延 |
| [UI-Mate 论文 `6–7](https://arxiv.org/html/2608.15930v1)及[结果表](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/README.md) | UI-Mate-27B 在 OSWorkerBench 全部 100 题严格成功率 41.00%，进度 76.86%。另一专用模型 DemoCUA-27B 在 33 题上每题跑 3 次，同题强代理示范使严格成功率从 17.17% 升至 35.35%，进度从 67.85% 升至 81.14% | 示范对同题有价值。全量与子集采用不同模型和题目，不能直接互比。进度高也可能漏掉最后交付 |
| [UI-Mate 论文 `6.2、`10](https://arxiv.org/html/2608.15930v1) | 45 个目标配有人类完成相似任务的示范。论文将系统汇总评测留给后续工作。33 和 45 是两套配对，可能重叠 | 这恰好是用户要的迁移能力。本次检查的 [GitHub 数据目录](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/democua/README.md)与[数据集说明](https://huggingface.co/datasets/tencent/OSWorkerBench)可复核 33 条同题示范。没有把 45 组原始录制齐备当成前提 |
| [Agent Workflow Memory](https://arxiv.org/abs/2409.07429) 与 [Instruction Agent](https://arxiv.org/abs/2509.07098) | 前者在网页任务研究抽取、检索工作流，后者用单示范、检查和回退处理 GUI 干扰 | 支持把“选哪条经验”和“如何核验、纠错”拆开测试。均不能替代本项目的 Mac 换题实验 |

另一个关键条件是[专用 DemoCUA 模型](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/README.md)经过示范增强训练。通用模型能接收同一段提示词，未必会遵循推进协议。首轮对照一律由程序管理进度。待有合适端点，再用专用模型做独立对照，分别归因于模型和工作流。

## 3. 本次实际做了哪些检查

用[离线审计脚本](../../research/audit.py)读取任务定义、合并示范 ID，调用固定版本 UI-Mate 工作流解析器。下表为本地重新统计，详见[逐题数据](../../research/demos.csv)和[原始输出](../../research/summary.json)。

| 数据 | 数量或范围 | 直接影响 |
|---|---|---|
| OSWorkerBench 任务配置 | 100 份，33 条示范全部可按任务 ID 匹配和解析 | 可直接做格式与同题基线 |
| 每条示范 | 44–199 个标注步骤，中位数 128，合计 3,989 | 步数为示范记录数。不能直接等同于模型调用数、真实点击数或运行时间 |
| 子任务 | 共 212 个，每条示范中位数 6 个，全部有非空完成条件 | 自然语言条件可用于提出检查项，仍需实现可执行检查 |
| 单个子任务 | 中位数 11 步，最长 114 步，28 个超过 40 步 | 仅在子任务边界存档会丢失大量进度。写入按对象记录，长循环按条目恢复 |
| [macOSWorld](https://macos-world.github.io/) | 论文 202 题。固定提交 e2ca833 中 231 个不同 ID，含单独的 safety 目录 29 题，multi_apps 目录 29 题 | 核心题、安全题分开报告，不能将 231 当作论文分母 |

**离线行为探针。** 从公开排会轨迹初始化 [DemoWorkflow.after_predict](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/agents/demo_workflow.py#L306-L323)，每个输入前重置。普通 WAIT 保持索引 0，过早 DONE 和仅含 subtask_complete 的工具调用均返回 WAIT 并将索引推进到 1。该测试只检查模块行为，无法说明真实模型触发频率，也不代表完整桌面应用没有额外校验。由此决定让模型提交完成建议，运行时独立决定是否推进。

**关键反例。** [排会示范](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/democua/osworker_benchmark_democua/demos/ops_meeting_schedule_004__long/trajectory_captioned.json)把六场会分别列成子任务，最后的完成条件直接包含数量 6。只将鼠标坐标改成“点击新建”仍可能给旧参会人发邀请。必须从重复片段提取循环，把与会人、日期、计数绑定到新任务，并针对旧值残留做负向测试。

## 4. 可行性分级与投入决策

| 判断 | 依据与剩余风险 | 失败时的产品边界 |
|---|---|---|
| 已有工程路径 · Mac 本机控制、暂停与示范录制 | 多个工程已有路径。对多屏、焦点漂移、权限撤销、输入停止竞态仍须实测 | 先支持单屏、限定窗口与明确可见的操作 |
| 有条件可行 · 同流程换数据、跨应用继续执行 | 可把数据绑定、检查和恢复交给程序，难点在各应用是否提供可靠读回 | 缺少读回能力时停在草稿，展示待核项 |
| 待验证 · 一次人类示范自动抽象流程 | 有同题增益及单示范论文支持。只有一次观察时，常量、变量和遗漏分支存在多解 | 先提供可编辑工作流，分别报告纯自动和人工修订效果 |
| 未证实 · 任意软件、未示范分支、数小时无人值守、闭源同等速度 | 现有基准无法同时覆盖。长任务中小失误会累积 | 不列为首版承诺。达标后再扩应用、延长时长和减少接管 |

**是否继续。** 建议批准首轮实验。继续投资的依据应是未见数据上的严格成功率提高、干预成本下降、零重复或越权写入。若只在同题提升，保留示范辅助、参数确认和可恢复执行，暂缓自动迁移。具体任务和决策线见[评测方案](03-evaluation.md)。
