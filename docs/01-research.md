# 01　长程计算机操作的研究依据

## 哪些失败最值得先解决

[OSWorld 2.0](https://arxiv.org/abs/2606.29537)报告人类完成题目所用时长中位约 1.6 小时，特定模型设置平均需要 318 次工具调用。它强调多源推理、任务中途信息更新、隐含状态与空间精度。首版针对每个问题准备一种可观察的故障，不将工具调用数等同于模型轮数。原版 [OSWorld 2.1 指南](https://github.com/xlang-ai/OSWorld-V2/blob/main/docs/PUBLIC_EVALUATION_GUIDELINE_v2.1.md)要求匹配的发行版和自托管网页环境。Mac 派生题单报，不能沿用原榜单名次。

[openJiuwen 的长程研究](https://arxiv.org/abs/2611.36988)把任务事实和隐含状态保持在上下文固定位置，开局调查，动作后提供新的观察。可直接测试的假设是，固定模型和上下文预算后，保留可检索的对象进度能减少来回搜索、重复操作和未保存交付。其 OSWorld-Verified 成绩不适用于这里的 Mac 测试。

[OSWorld-Pro](https://arxiv.org/abs/2609.24890)关注仅看最终成果难以定位过程失误的问题。DeepDive 记录第一次偏差出现在哪一步、什么时候发现、何时恢复、浪费多少动作。最终结果为主判据，过程记录另查是否越权、误写再撤销或依赖人工代办。

## 工程参考

| 对象及检查版本 | 核对到的能力 | 对 DeepDive 的影响 |
|---|---|---|
| [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/README.zh-CN.md) · 5af5911 | [Swift 持续采集和新帧](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Capture/ScreenCaptureEngine.swift)、[Quartz 输入](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Input/QuartzActionExecutor.swift)、[Python 快慢执行与停止](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/agent/runtime.py)、[跨会话回查](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/context/history_store.py) | 首选作原型外壳与交互基线。历史记录可查过去的操作，恢复某条业务记录仍需单独记账。原始帧与用户输入的保留策略必须重设。[Apache-2.0](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/LICENSE) |
| [Freefall](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/README.md) · 75d63e7 | [每条命令的安全判断](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/src/freefall/safety/gate.py)、[实时动作调度](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/src/freefall/live/agent.py#L362-L428)、接管、分段计时 | 借鉴动作前检查、重新定位、执行回执和脱敏。额外验证多次切窗和慢响应时能否拒绝过期输入。[MIT](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/LICENSE) |
| [StarDive 中文桌面版](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/README.md) · 5fd8fdb | 源于 Freefall，中文语音、指导、预演、执行、应用共享范围和任务历史 | 参考中文交互和授权体验。[许可声明](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/NOTICE.md)区分继承的 MIT 部分与新增的非商业部分。独立实现新增交互，避免产品后续发行受限 |

**选型依据。** 当前工作区旁已有 MiniSkydive 源码，本次只读检查了该版本。它已有 Mac 采集、语音和动作执行链路，能减少第一轮集成变量。Freefall 作为第二个对照和安全设计参考。两个项目各自都有动作循环，拼接后容易出现两边同时发输入、停止指令只停一边的情况。DeepDive 保留一个原生输入出口，工作流层独立于具体外壳。若实测无法在每次派发前撤销旧命令，则保留录屏与界面，替换输入执行器。
