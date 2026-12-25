# MiniSkydive 迁移核对

基准为 MiniSkydive 的 `5af59114a045eaf00a5e9eb833d0c68c8e67af04`。核对范围为 `src/skydive_agent` 中除 `__init__.py` 和 Android、Linux、Windows 执行器外的 23 个 Python 文件，以及 `app/Sources` 中的 17 个 Swift 文件。

在 DeepDive 的 `engine/miniskydive` 和 `native/Sources` 下，分别有 10 和 8 个相同相对路径的文件。**另有 22 个文件没有同路径版本。** 这个数只能衡量代码结构。部分文件只有接口或保留了一个函数，部分能力由另一个模块实现。

| 没有同路径版本的模块 | 数量 | 当前处理 |
| --- | ---: | --- |
| MiniSkydiveApp 下的界面、配置、历史和凭据 | 6 | DeepDive 自有悬浮栏、设置和记录 |
| BrainLauncher、GlobalHotkeyMonitor、SkydiveSessionClient | 3 | App、Engine 和 Session 使用本机快捷键和子进程管道 |
| actions/esc_monitor、api/skydive_session | 2 | 原生中断监听与 Pilot 会话承担部分职责 |
| audio 下的 mic、asr、asr_server、vad | 4 | Voice.swift 和 engine/voice.py 接入 Qwen、Silero 和系统听写，未迁移完整的音频服务 |
| bash_tool、console_ui、security、server、cli、mcp_server、realtime_bridge | 7 | 未直接接入。开放 Web 控制、任意命令或 MCP 服务需要单独评估权限边界 |

## 仍需核对的用户操作

- 语音采集仅提取了上游默认设备与输入通道检查。需要在有实体麦克风的机器上检验插拔、切换、回声和中途打断。离线样本无法覆盖 CoreAudio 驱动。
- 运行时定义了 `submit_partial_speech`、`set_soft_pause` 和 `submit_screen_watch`。目前主流程没有把三者完整接入。打断后由宿主暂停并重新观察，仍需核对跨应用进度保留、改口后旧动作取消和等待屏幕变化。
- `actions/executor.py` 和 `llm/client.py` 由宿主和 worker 分担实际执行与网络请求。需要逐项比较动作覆盖、失败恢复、上下文延续及模型回退。仅有同名文件不能证明可用。
- 下一轮对照应使用上游原始任务和评分器，分别记录首次失败动作、恢复结果、最终交付物与请求数。本次语音回归没有运行付费任务，也没有产生新的 Arena 分数。
