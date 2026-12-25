<div align="center">
<img src="docs/assets/deepdive.png" width="90" alt="">
<h1>DeepDive</h1>
<p>A macOS companion for working across windows, one verified step at a time.</p>
<p><a href="README.zh-CN.md">简体中文</a> · <a href="docs/desktop.md">Desktop guide</a> · <a href="DeepDive.md">Design</a> · <a href="CONTRIBUTING.md">Contribute</a> · <a href="LICENSE">MIT</a></p>
<br>
<img src="docs/assets/bar.png" width="468" alt="DeepDive floating command bar with text input, history, tools and dictation">
</div>

## Run the desktop app

Requires macOS 14 or newer and Xcode Command Line Tools with Swift 5.9+. The desktop app has a Chinese interface and uses Apple frameworks. Local commands need no Python, model download or API key.

```sh
git clone https://github.com/xxwtiancai/DeepDive.git
cd DeepDive
make run
```

This builds an ad hoc signed app at `build/DeepDive.app` and opens it. Press **⌥ Space** to focus or hide the bar. Click the logo to expand it. Try `打开 计算器` to open Calculator or `提取文字` to read the selected window.

<p align="center"><img src="docs/assets/tools.png" width="468" alt="Expanded bar with app picker, local commands, guidance and review modes"></p>

| Mode | What it does |
|---|---|
| 本机 · Local | Switch applications, recognize window text, locate labels, wait for text and review clicks, scrolls or text entry. |
| 指引 · Guide | Ask a vision model where to go next. A temporary highlight points to the target. You perform the action. |
| 操作 · Act | Review each proposed action. DeepDive checks the window again, dispatches an approved input and inspects the result. |

Guide and Act require a user-configured vision endpoint supporting Chat Completions. Review the screenshot and optionally drag a crop before sharing. Press **⌃ ⌥ .** to stop. [Desktop guide and limitations](docs/desktop.md) · [Privacy](SECURITY.md)

## Current scope

This is an early supervised desktop agent. It supports Chinese on-device dictation where available, per-task sharing, pause and manual target changes, and a searchable local history. It does not yet provide unattended cross-app planning, always-on speech, semantic replay or crash-safe resumption of arbitrary desktop sessions.

The earlier [reminder workbench](docs/workbench.md) is available separately via `make workbench`. Its [measured results](docs/m0.md) apply only to the synthetic task. See the [evaluation roadmap](docs/03-evaluation.md) for the full long-horizon plan. The project takes inspiration from [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive), [Freefall](https://github.com/walidboulanouar/freefall) and [StarDive](https://github.com/starixs/StarDive).

## Sponsored by OpenAI

OpenAI provided the maintainer with a six-month subscription for open-source contributors, used to develop DeepDive. This is an independent community project.
