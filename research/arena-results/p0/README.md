# P0 复测

[返回接入记录](../README.md) · [对照适配器](../../arena.py) · [OCR](../../ReadLabel.swift)

两端使用同一份 [MiniSkydive Arena](https://github.com/MiG-NJU/MiniSkydive/tree/5af59114a045eaf00a5e9eb833d0c68c8e67af04/skydive-arena) 和 DeepSeek Flash。原版端直接导入固定提交的 Python 运行时、提示词、动作解析器和历史模块。DeepDive 端导入产品运行时和执行桥。两端共用 API 客户端和隔离的无头 Chrome，1280 × 800，中文、D1 进阶版或 A2 经典版、单局、难度 1、官方种子 live-01。两端读取 Arena 生成的题面，执行期间只向模型提供截图和运行时历史。适配器只在设置、读取题面和停止导出时使用页面元素。每轮独立启动，最多 26 步、36 次请求。测试不包含麦克风或音频输入。

通过与否直接取自导出的 `pass` 和 `voided` 字段。费用按收到用量回执的输入、缓存和输出估算，每百万 token 分别按 ¥2、¥0.04、¥8 计算。请求取消时可能缺少回执，实际扣费以平台账单为准。

| 局次与原始导出 | 分数 | 官方通过 | 任务结果 | 请求/回执 | 估算人民币 |
|---|---:|---|---|---:|---:|
| [D1 MiniSkydive](p0mini1.json) | 900 | 否 | 分拣 2/4，派送 3/3 | [17/17](p0mini1-trace.json) | 0.1229 |
| [D1 DeepDive 首测](p0deep1.json) | 900 | 否 | 分拣 2/4，派送 3/3 | [18/17](p0deep1-trace.json) | 0.1310 |
| [D1 等待后重新截图](p0deep2.json) | 900 | 否 | 分拣 2/4，派送 3/3 | [16/15](p0deep2-trace.json) | 0.1040 |
| [D1 笔记与等待修复后](p0deep3.json) | 1000 | 是 | 分拣 4/4，派送 3/3 | [19/18](p0deep3-trace.json) | 0.1371 |
| [A2 适配器漏动作，排除](p0minip.json) | 233 | 否 | 超时，落水 0，小鱼 3/9 | [18/18](p0minip-trace.json) | 0.1521 |
| [A2 MiniSkydive](p0minip2.json) | 158 | 否 | 超时，落水 3，小鱼 2/9 | [26/26](p0minip2-trace.json) | 0.2427 |
| [A2 DeepDive 首测](p0deepp.json) | 152 | 否 | 落水过多，落水 5，小鱼 3/9 | [16/15](p0deepp-trace.json) | 0.1521 |
| [A2 路径与等待修复后](p0deepp2.json) | 222 | 否 | 落水过多，落水 5，小鱼 1/9 | [25/25](p0deepp2-trace.json) | 0.2433 |

含排除局，共 155 次请求，151 份用量回执，按已返回用量合计约 ¥1.2853。

## 失败与修复

- **D1 失忆快递员**。前两次 DeepDive 派送全对，但分拣只有 2/4。对比 MiniSkydive 的 `_capture_post_action_frame` 与 Freefall 的 `_settle` 后，等待结束若未收到推送，改为主动拉取新帧。仅做这一处修改仍是 900 分。日志还出现单独的工作笔记触发慢复核。随后把仅含笔记的输出送入可中断的短等待，扣除已有画面覆盖的等待时间。最终一局 4/4、3/3。D1 这一级没有改单。网络延迟和模型输出会变化，单次满分不能证明稳定性。
- **A2 画路救企鹅**。第一次原版运行的隔离适配器拒绝了 `mouse_down` 和 `mouse_up`，保留原始文件但排除出对比。对照 MiniSkydive 的 Quartz 执行器补齐后，原版 158 分，DeepDive 152 分。该轮原版还发出含无效键名 `z?` 的组合键，适配器拒绝执行。DeepDive 在第一条完整曲线之后连续发送了短拖动。检查解析器发现 `drag` 有多个坐标对时会截断，只取前两对。未记录截断前的原始输出，无法断定短拖动都由解析器造成。修复后保留完整轨迹，参考 Freefall 的画布说明区分直线和曲线，复测 222 分。仍耗尽墨水并落水五次，未通过。
- A2 的改动还涉及观察节奏和提示词，不能把分差归因于单项修复。D1 和 A2 都未用游戏专用策略、答案、DOM 状态或预设动作。首版与末版对照均为小样本，分数不代表胜率。

## 边界

- 比较的是两个运行时在相同输入输出适配器上的表现。隔离的鼠标键盘不会操纵用户桌面，也不会经过 macOS 权限、前台窗口锁定或人工复核。成绩不能替代原生跨应用长任务验收。
- [Freefall 原版日常任务](https://github.com/walidboulanouar/freefall/tree/75d63e7e1f99df2296146b94af78bedbc91690fe/tests/bench/everyday_requests) 的 15 个测试均通过。它固定使用模拟规划器与 FakeMac，包含 10 条日常请求、静止页面和一致性检查。另有 DeepDive 中的 68 项移植组件测试通过。两者都不衡量 DeepSeek 实机任务成功率。
- 本机另行通过两次 80 动作的上下文滚动测试和一次 14 动作跨应用模拟模型测试。真实 Chrome 在普通窗口和有翻译提示的窗口里都能读到两个样本链接，仅普通文章符合自动打开条件。

## 复现

用 macOS、Xcode 命令行工具、Chrome、uv 和 Python 3.13。在 DeepDive 相邻目录准备未修改的 MiniSkydive 仓库，检出上述提交。命令在 DeepDive 根目录运行。输出目录名必须唯一。去掉 `--setup-only` 会请求密钥并产生实际费用。只在终端的隐藏输入提示中输入密钥。

```sh
mkdir -p runs/arena
swiftc research/ReadLabel.swift -o runs/arena/read-label
uv venv --python 3.13 runs/arena/venv
python_bin=runs/arena/venv/bin/python
uv pip install --python "$python_bin" httpx numpy pillow pydantic playwright pytest starlette uvicorn websockets python-multipart
"$python_bin" research/arena.py mini courier setup-mini --setup-only
"$python_bin" research/arena.py deep courier setup-deep --setup-only
```

例如用 `"$python_bin" research/arena.py deep penguin trial-1` 跑一次。引擎可选 `mini` 和 `deep`。结果和本地画面放在 `runs/arena/trial-1`，不提交截图。原版仓库或题面不同的成绩不能直接比较。


Freefall 先检出 `75d63e7e1f99df2296146b94af78bedbc91690fe` 到 `runs/p0/upstream`。使用同一虚拟环境运行原版和移植单元测试。

```sh
ff=runs/p0/upstream
PYTHONPATH="$ff/src:$ff/tests" "$python_bin" -m pytest -q "$ff/tests/bench/everyday_requests"
"$python_bin" -m pytest -q third_party/Freefall/checks.py
```
