<div align="center">
<img src="docs/assets/deepdive.png" width="90" alt="">
<h1>DeepDive</h1>
<p>A macOS companion for working across windows, one verified step at a time.</p>
<p><a href="README.zh-CN.md">简体中文</a> · <a href="docs/desktop.md">Desktop guide</a> · <a href="DeepDive.md">Design</a> · <a href="CONTRIBUTING.md">Contribute</a> · <a href="LICENSE">MIT</a></p>
<br>
<img src="docs/assets/bar.png" width="468" alt="DeepDive floating command bar with text input, history, tools and dictation">
</div>

<p align="center">
<a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#search"><img width="800" src="docs/assets/festival-fb3cf8a4841d.jpg" alt="From web research to a six-film schedule in Calc · 1:14"></a><br>
<a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#search"><strong>▶ From web research to a six-film schedule in Calc · 1:14</strong></a> · <a href="https://xxwtiancai.github.io/DeepDive/assets/festival-fb3cf8a4841d.mp4">MP4</a><br>
No titles or sources supplied. DeepSeek Flash chooses the films and checks two sites per runtime. Midway, we drop a film and change the timetable. One condensed run. <a href="docs/assets/festival-fb3cf8a4841d.xlsx">Download the workbook</a>.<br><br>
<a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#pdf">Check a three-page PDF</a> · <a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#relay">Route a delivery</a> · <a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#expenses">Itemize expenses</a> · <a href="https://xxwtiancai.github.io/DeepDive/tasks.html?v=4#courier">Sort orders</a> · <a href="docs/desktop.md#复现桌面演示">Reproduction notes</a>
</p>

## Run the desktop app

Requires macOS 14 or newer and Xcode Command Line Tools with Swift 5.9+. Install uv or Python 3.11+ as well. The first build installs the continuous runtime dependencies. The app has a Chinese interface. Local commands need no model or API key. Unrecognized local requests stay in the composer until you edit them or explicitly choose Continuous mode.

```sh
git clone https://github.com/xxwtiancai/DeepDive.git
cd DeepDive
make run
```

Run `make install` to place DeepDive in Applications. Future builds update the installed copy without adding an app link in the project. By default, `make run` builds and opens `build/DeepDive.app` using a [local development signing identity](docs/desktop.md#本机构建签名与权限) reused across rebuilds. The app is not notarized. Drag the grip or logo to move the bar. Click the logo to expand it. Click **−** to hide it or press **⌥ Space** to toggle it. Hiding pauses active tasks. Try `打开 计算器` to open Calculator or `提取文字` to read the selected window.

On Apple Silicon, install the optional [offline voice pack](docs/desktop.md#本地语音) with `make voice` using uv. It runs Qwen3-ASR 1.7B and Silero VAD locally. Press **⌥ ⇧ Space** to start continuous listening. Each utterance submits automatically when the field is empty. With a draft, dictation appends text for review. Press the shortcut again or hide the bar to mute.

<p align="center"><img src="docs/assets/tools.png" width="468" alt="Expanded bar with app picker, local commands, guidance and review modes"></p>

| Mode | What it does |
|---|---|
| 本机 · Local | Open an app and fill a blank field in a single command, draw a circle or recognize window text. Review clicks, scrolls and sensitive input. |
| 指引 · Guide | Ask a vision model where to go next. A temporary highlight points to the target. You perform the action. |
| 操作 · Act | Review each proposed action. DeepDive checks the window again, dispatches an approved input and inspects the result. |
| 连续 · Continuous | Approve the apps once per run. Routine actions proceed automatically. Risky or unclear actions require review. |
| 排片 · Festival | Requires Chrome and LibreOffice. Search public pages, compare runtimes, revise the brief and create a local XLSX. |

<p align="center"><img src="docs/assets/pilot.png" width="468" alt="Continuous task controls"></p>

For **Continuous**, set a vision-capable Chat Completions URL and model in settings. Optionally use a second model on the same endpoint for reviews. Choose the starting app and any additional running apps. Try asking it to review a public list page by page and cite each outstanding item. Sharing covers the selected windows throughout the run. Repeated requests may incur charges.

Guide and Act require a user-configured vision endpoint supporting Chat Completions. Review the screenshot and optionally drag a crop before sharing. Press **⌃ ⌥ .** to stop. [Desktop guide and limitations](docs/desktop.md) · [Privacy](SECURITY.md)

## Current scope

The macOS app integrates [MiniSkydive](third_party/MiniSkydive/README.md) under Apache-2.0 and [Freefall](third_party/Freefall/README.md) under MIT. Original DeepDive code is MIT. Continuous mode supports streaming, numbered accessibility targets, pointer and voice interruption, and supervised checkpoint recovery with optional visual recall across restarts. Input requires foreground access. Real-world task success has not been measured. Demonstration learning and replay are deferred.

Continuous mode can explore public results in an authorized Chrome or Safari window, retain working notes across app switches, and re-observe stale targets. Public search is optional and shares link text and page locations. See [integration scope and original Arena exports](research/arena-results/README.md).

The [Courier benchmark](docs/courier.md) exercises continuous mode with real DeepSeek Flash requests, macOS window capture and 25 mouse clicks. It uses a self-paced synthetic window inspired by MiniSkydive Arena D1. Run `make test-courier` offline or opt in to paid inference with `make live-courier SEED=621`.

The earlier [reminder workbench](docs/workbench.md) is available separately via `make workbench`. Its [measured results](docs/m0.md) apply only to the synthetic task. See the [evaluation roadmap](docs/03-evaluation.md) for the full long-horizon plan. The project takes inspiration from [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive), [Freefall](https://github.com/walidboulanouar/freefall) and [StarDive](https://github.com/starixs/StarDive).

## Sponsored by OpenAI

OpenAI provided the maintainer with a six-month subscription for open-source contributors, used to develop DeepDive. This is an independent community project.
