# DeepDive

**面向长程计算机操作的 macOS 实验项目。** 我们希望用户给出目标后，代理能持续跟踪未完成工作、核实每次修改，并在中断后继续。

[English](README.md) · [技术方案](DeepDive.md) · [离线版](DeepDive.html) · [实验记录](docs/m0.md) · [贡献指南](CONTRIBUTING.md)

**当前版本 M0.1** 已能操作项目自带的两扇 AppKit 窗口，读取分页列表、写入提醒、核对保存结果。全部使用合成数据，不访问真实提醒事项，也不会接管其他应用。无需示范、录屏权限或云端 API。

<p align="center">
  <img src="docs/assets/inbox.jpg" width="48%" alt="收件箱中的六条合成记录">
  <img src="docs/assets/reminders.jpg" width="48%" alt="处理第一页后保留原有提醒，新增三条">
</p>

## 三行命令体验

需要 macOS 14 或更新版本、Xcode 命令行工具、Swift 5.9+、Python 3.11+ 和已登录的图形桌面。

```sh
git clone https://github.com/xxwtiancai/DeepDive.git
cd DeepDive
make demo
```

这会运行 18 行的**无模型对照**。结束后窗口自动关闭，终端末行显示 `"strict": true` 即通过。任务保存在本地 `runs/` 目录。点击工作台的 Stop 或在终端按 Ctrl+C 可中断。

## 用本地小模型做决策

按[英文版安装步骤](README.md#run-with-a-local-language-model)安装依赖，下载并校验约 1.1 GB 的 Qwen2.5-1.5B-Instruct Q4_K_M 权重。在项目根目录运行以下命令。

```sh
source .venv/bin/activate
model=models/qwen2.5-1.5b-instruct-q4_k_m.gguf
deepdive init runs/priority --case urgent --rows 90
deepdive run runs/priority --policy plan --model "$model"
deepdive grade runs/priority
```

不同任务和策略请使用新目录。中断后重新执行同一条 `run` 命令即可恢复。自定义目标可将 `--case urgent` 改成 `--goal "把所有 HIGH 优先级的 TODO 事项加到提醒列表"`。计划模式只支持明确写出状态、优先级的肯定筛选条件。自定义目标需要人工核验。

## 实测与局限

| 策略 | 工作方式 | 严格通过 |
|---|---|---:|
| step | 模型逐次选行、翻页或结束 | 0 / 6 |
| plan | 模型提取条件，程序执行筛选、去重与写入 | 4 / 6 |
| control | 固定 TODO 规则，检查执行层 | 不参与比较 |

90 行 TODO 实验调用模型 3 次，执行 132 次原生控件动作，最后 61 条记录完全匹配。另一次运行在第 25 次保存后中断，重启后只补写剩余 34 条。逐行模型容易多选，计划模式两次误读 DONE，均被校验器拦截。小样本来自固定的合成界面，尚未证明通用跨应用能力。[原始结果](research/m0.jsonl) · [复现与故障注入](docs/m0.md)

## 研发方向

[Swift 宿主](native/Sources/DeepDiveHost/main.swift)负责控件、界面版本和本地停止。[Python 调度器](src/deepdive/runtime.py)在派发前记录意图，读回结果后更新 SQLite 账本。独立评分器核对遗漏、多写、重复和不应修改的条目。运行 `make test-native` 可验证完整测试集。

接下来优先做真实跨应用观察、运行中目标变化、滚动规划和[长链任务评测](docs/03-evaluation.md)。一次示范学习和回放放在第二阶段。

## Sponsored by OpenAI

感谢 OpenAI 为开源贡献者提供六个月的会员支持，维护者使用这份会员完成了 DeepDive 的开发工作。DeepDive 由社区独立维护。

[MIT 许可证](LICENSE) · [安全与隐私](SECURITY.md)
