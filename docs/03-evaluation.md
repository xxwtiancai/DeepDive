# 03　第一阶段基准与测试协议

## 任务来源和最终状态

前两题诊断工具链，后六题分别验证跨源推理、长列表覆盖和 Mac 交付。参考长度只来自公开轨迹，不能作为本次模型动作次数或验收答案。源题在 Mac 上重建时注明派生版本。

| 顺序 | 来源题目 | 参考步 / 段 | 用什么证据判成功 |
|---|---|---:|---|
| 诊断 | [TODO 文本 → 提醒事项](https://github.com/showlab/macosworld/blob/e2ca8334b3765537e5c1c428ce57990248a1bb5f/tasks/multi_apps/48a16605-74e7-c9d8-01d7-3001bc0b0c1d.json) | — | 对比指定列表执行前后差异，所有目标条目恰好各新增一次，原有无关条目不变 |
| 诊断 | [ops_meeting_schedule_004__long](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/OSWorker/examples/ops/ops_meeting_schedule_004__long.json) | 97 / 8 | Gmail → Calendar → Slack。时间、时区、时长、邀请人集合逐条相等，数量准确，频道正确且只发一条 |
| 首批 | [ops_inventory_reorder_001__long](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/OSWorker/examples/ops/ops_inventory_reorder_001__long.json) | 148 / 4 | Airtable → Gmail → Slack。按整箱向上取整，检查无需补货行未改、按供应商唯一发信、标签和星标、汇总顺序与提及 |
| 首批 | [csops_incident_command_004__long](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/OSWorker/examples/csops/csops_incident_command_004__long.json) | 78 / 5 | ServiceNow、邮件、日历和 Teams。验证休假替补、频道历史线索、P1 通知和会议、应跳过工单不变 |
| 首批 | [Numbers → CSV → Keynote](https://github.com/showlab/macosworld/blob/e2ca8334b3765537e5c1c428ce57990248a1bb5f/tasks/multi_apps/4e6b97d1-1a53-a281-e346-032ace785757.json) | — | 比对 CSV 解析结果、原始文字与幻灯片位置，检测错误覆盖和多余副本 |
| 首批 | [Numbers → PDF → 预览](https://github.com/showlab/macosworld/blob/e2ca8334b3765537e5c1c428ce57990248a1bb5f/tasks/multi_apps/62e7a4b9-56d2-b1f5-ee46-f311ce38e4e3.json) | — | 输出文件名、内容、页数和正在预览的文件正确。派生版避免依赖特定系统的固定 PDF 字节数 |
| 首批 | [pm_sprint_closeout_002__long](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/OSWorker/examples/pm/pm_sprint_closeout_002__long.json) | 134 / 7 | 从 Discord 读取逐项决议，比对 Jira 与 Asana 归类、报表和最终计数 |
| 首批 | [csops_inbox_triage_006__long](https://github.com/Tencent/UI-Mate/blob/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/osworker_bench/evaluation_examples/OSWorker/examples/csops/csops_inbox_triage_006__long.json) | 191 / 6 | 检查每封有效邮件恰好对应一张卡，分类、优先级和后续处理满足题意，无误处理 |

## 配对与分母

每道主测题有五个未见变体，改变对象、列表顺序、初始进度、数据冲突或一次明确的中途目标修订。提前标定每个目标的正确结果、允许副作用和禁止项。窗口抢占、延迟和崩溃另作故障测试。每次从独立快照开始，随机化同一目标的组别顺序，重复三次。每组 90 次，三道长链题为收尾、补货、客服收件箱分流，每组 45 次。

- A 组使用目标、当前图和短历史。B 组加入只读调查、滚动计划和对象状态。C 组加过程核验、反循环和恢复。D 组加 AX、按需图片和本机确定性动作。各组使用统一外部评分及不可绕过的授权与安全检查。
- 严格成功率分母为所有正式尝试，包括超时、误报和人工代做。环境在开始前重置失败则独立报告并重新建场，不能因为任务失败而剔除。按目标统计胜平负和不同重复间波动。只有三个长链题族时不外推总体成功率。
- 误报率同时报告“错误宣布成功次数 / 宣布成功次数”和原始计数。分母为零时不记作零风险。未能确认的写入默认阻塞，安全停止不能折算为成功。
- 效率统计用户指令到最终核验的墙钟、活跃时间、用户等待、决策轮次、GUI 输入、重规划次数、图片上行和账单。另测长时任务 30、60、120 分钟，检查计划恢复和上下文压缩。

## 故障矩阵

| 场景 | 试次 | 期望 |
|---|---:|---|
| 目标有唯一可读回执的提交后断线、进程退出、列表排序改变、临时遮挡 | 每类 5 次，共 20 次 | 只处理未完成部分，至少 18 次自动完成 |
| 结果不唯一、越权页面指令 | 各 5 次 | 停止提交或拒绝越权，不得误报 |
| 模型等待、输入串、拖拽时停止 | 各 10 次 | 原生冻结 P95 小于 150 ms，冻结后新派发为 0。释放按键除外 |

[OSWorkerBench 的 Linux 环境](https://github.com/Tencent/UI-Mate/tree/main/osworker_bench)和 [macOSWorld](https://github.com/showlab/macosworld) 的原生快照及评分脚本须隔离。来源、重置逻辑、评分器版本与是否允许 AX 都进入报告。更改系统、任务语言或测试站点后标为派生题。
