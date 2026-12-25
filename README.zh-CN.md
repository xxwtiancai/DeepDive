<div align="center">
<img src="docs/assets/deepdive.png" width="90" alt="">
<h1>DeepDive</h1>
<p>常驻 Mac 菜单栏的桌面助手，可在授权窗口间连续操作、暂停和复核。</p>
<p><a href="README.md">English</a> · <a href="docs/desktop.md">使用指南</a> · <a href="DeepDive.md">技术方案</a> · <a href="CONTRIBUTING.md">参与开发</a> · <a href="LICENSE">MIT</a></p>
<br>
<img src="docs/assets/bar.png" width="468" alt="DeepDive 悬浮栏">
</div>

<p align="center">
<a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#search"><img width="800" src="docs/assets/festival-fb3cf8a4841d.jpg" alt="Chrome 自主选片与核对 → Calc 排期 · 74 秒"></a><br>
<a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#search"><strong>▶ Chrome 自主选片与核对 → Calc 排期 · 74 秒</strong></a> · <a href="https://xxwtiancai.github.io/DeepDive/assets/festival-fb3cf8a4841d.mp4">MP4</a><br>
只给影展目标。DeepSeek Flash 自选片目，在 Chrome 逐片核对两个网站。中途撤片、改开场和间隔，重新排出六场。单次实录剪辑。<a href="docs/assets/festival-fb3cf8a4841d.xlsx">下载工作簿</a><br><br>
<a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#pdf">跨页核对 PDF</a> · <a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#relay">避障取件</a> · <a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#expenses">费用明细</a> · <a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#courier">订单分拣</a> · <a href="docs/desktop.md#复现桌面演示">复现与实测记录</a>
</p>

## 开始使用

需要 macOS 14 或更新版本，Xcode 命令行工具（Swift 5.9+），以及 uv 或 Python 3.11+。首次构建会安装连续模式的 Python 依赖。本机指令无需模型或 API 密钥。无法识别的本机指令会保留为草稿，只有点「用连续模式」才会打开共享预览。

```sh
git clone https://github.com/xxwtiancai/DeepDive.git
cd DeepDive
make run
```

要在「应用程序」中找到 DeepDive，运行 `make install`。安装后 `build/DeepDive.app` 指向 `/Applications/DeepDive.app`。只运行 `make run` 时，首次构建留在项目目录。后续编译会复用[本机开发签名](docs/desktop.md#本机构建签名与权限)。拖动左侧六个小点或图标可移动悬浮栏，点图标展开工具。点 **−** 隐藏，按 **⌥ 空格** 显示或隐藏。隐藏时会暂停任务。试试「打开 计算器」。按 **⌥ ⇧ 空格** 开启持续聆听。空输入框说完自动提交，可接着说下一条，有草稿时追加文字。再次按快捷键、说「停止听写」或隐藏悬浮栏可关麦。按 **⌃ ⌥ .** 停止任务。

Apple Silicon Mac 可用 uv 执行 `make voice` 安装[本地语音包](docs/desktop.md#本地语音)，使用 Qwen3-ASR 1.7B 转写，Silero VAD 检测人声并暂停任务。

<p align="center"><img src="docs/assets/tools.png" width="468" alt="展开后选择应用、模式与快捷操作"></p>

| 模式 | 能力 |
|---|---|
| 本机 | 打开应用、画圈、识别窗口文字、填写普通空白输入框，点击、滚动或敏感输入先确认 |
| 指引 | 根据画面和目标给出下一步，在窗口中标出位置，由你执行 |
| 操作 | 每步先预览。确认后重新检查窗口，执行一次输入，再观察结果 |
| 连续 | 一次授权后连续执行，遇到风险或不明操作再确认，逐项复核后返回结果 |
| 排片 | 需安装 Chrome 和 LibreOffice。根据影展目标搜索公开网页，核对片长，接受途中修改，生成本地 XLSX。 |

<p align="center"><img src="docs/assets/pilot.png" width="468" alt="连续模式的授权应用、自动执行与语音打断"></p>

**试用连续模式**　打开设置中的「视觉模型」，填写完整接口地址和模型 ID。选择「连续」与起始应用，按需添加其他已经打开的应用。例如让它逐页查看一份公开清单，列出未完成项并给出所在页码。先在非敏感窗口中试用。授权后将持续发送所选窗口图像，可能产生多次 API 费用。**⌃ ⌥ .** 可立即停止。

指引和操作需要配置兼容 Chat Completions 的视觉模型。分享前可框选窗口局部，暂停后可切换到另一应用继续。[使用指南](docs/desktop.md) · [安全与隐私](SECURITY.md)

## 当前阶段

桌面端直接集成了 [MiniSkydive](third_party/MiniSkydive/README.md)（Apache-2.0）和 [Freefall](third_party/Freefall/README.md)（MIT）的部分源码。DeepDive 原创代码使用 MIT。连续模式支持流式指令、快慢模型协作、按控件编号操作、指针和语音打断、检查点恢复与可选的跨重启画面回查。实际效果取决于模型，跨应用操作要求窗口可见、输入时已获焦点。示范学习和回放留到第二阶段。

在「连续」中选择 Chrome 或 Safari 和目标应用，在授权页勾选自主搜索，即可只给目标，让模型自行选词和筛选网页。授权会共享链接标题、域名和页面地址。详见[迁移范围、使用限制与原版 Arena 成绩](research/arena-results/README.md)。

[Courier 长程实测](docs/courier.md)参考 MiniSkydive Arena D1，在 macOS 模拟订单窗口使用真实 DeepSeek Flash，连续完成 25 次鼠标点击。可运行 `make test-courier` 离线检查，或用 `make live-courier SEED=621` 付费复测。

旧版[双窗口工作台](docs/workbench.md)通过 `make workbench` 单独启动。[实验成绩](docs/m0.md)只适用于模拟任务。正式的[长程评测](docs/03-evaluation.md)尚未完成。

## Sponsored by OpenAI

感谢 OpenAI 为开源贡献者提供六个月的会员支持，维护者使用这份会员开发 DeepDive。项目由社区独立维护。
