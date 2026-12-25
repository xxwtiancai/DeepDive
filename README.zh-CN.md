<div align="center">
<img src="docs/assets/deepdive.png" width="90" alt="">
<h1>DeepDive</h1>
<p>常驻 Mac 菜单栏的桌面助手。说出目标，查看指引，确认下一步。</p>
<p><a href="README.md">English</a> · <a href="docs/desktop.md">使用指南</a> · <a href="DeepDive.md">技术方案</a> · <a href="CONTRIBUTING.md">参与开发</a> · <a href="LICENSE">MIT</a></p>
<br>
<img src="docs/assets/bar.png" width="468" alt="DeepDive 悬浮栏">
</div>

## 开始使用

需要 macOS 14 或更新版本，以及带 Swift 5.9+ 的 Xcode 命令行工具。本机模式不需要 Python、模型权重或 API 密钥。

```sh
git clone https://github.com/xxwtiancai/DeepDive.git
cd DeepDive
make run
```

应用生成在 `build/DeepDive.app`，可直接双击。按 **⌥ 空格** 聚焦或收起，点左侧图标展开工具。试试「打开 计算器」。按 **⌥ ⇧ 空格** 开始或结束中文听写，按 **⌃ ⌥ .** 停止任务。

<p align="center"><img src="docs/assets/tools.png" width="468" alt="展开后选择应用、模式与快捷操作"></p>

| 模式 | 能力 |
|---|---|
| 本机 | 打开或切换应用，提取、定位、等待文字，确认后点击、滚动或填入空白文本框 |
| 指引 | 根据画面和目标给出下一步，在窗口中标出位置，由你执行 |
| 操作 | 每步先预览。确认后重新检查窗口，执行一次输入，再观察结果 |

指引和操作需要配置兼容 Chat Completions 的视觉模型。分享前可框选窗口局部，暂停后可切换到另一应用继续。[使用指南](docs/desktop.md) · [安全与隐私](SECURITY.md)

## 当前阶段

0.2 是有人监督的桌面助手。已支持按需中文听写、任务接管、目标修订和本机历史搜索。无人值守的跨应用规划、持续语音、真实桌面崩溃恢复仍需开发。示范学习和回放继续留到第二阶段。

旧版[双窗口工作台](docs/workbench.md)通过 `make workbench` 单独启动。[实验成绩](docs/m0.md)只适用于模拟任务。正式的[长程评测](docs/03-evaluation.md)尚未完成。

## Sponsored by OpenAI

感谢 OpenAI 为开源贡献者提供六个月的会员支持，维护者使用这份会员开发 DeepDive。项目由社区独立维护。
