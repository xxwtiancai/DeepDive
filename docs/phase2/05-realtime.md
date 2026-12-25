# 05　从屏幕像素到首个安全动作

> 历史研究资料，保留供第二阶段参考。产品范围、排期与验收以[当前总方案](../../DeepDive.md)为准。

首版选择**本机持续感知，普通视觉模型按需请求，可定位步骤本地执行**。本机不需要模型推理就能做人工抢占、录制、重定位和授权检查。需要对话中的连续视频理解时，再接支持原生音视频输入的持久会话。普通 HTTP 模型只看到请求时附上的信息，无法在生成中的同一请求里看到后续新帧。

## 1. 三个仓库具体做了什么

以下为固定提交的源码阅读结果，并非对仓库最新版的性能复测。

### MiniSkydive · 5af5911

| 路径 | 源码事实 | 应借鉴或改变的点 |
|---|---|---|
| [ScreenCaptureEngine，配置](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Capture/ScreenCaptureEngine.swift#L244-L261) | SCStream 输出 BGRA，最长边等比例缩放，采集间隔设为 1/8 秒，队列深度 3 | 采集上限不能直接当作上传帧率 |
| [差分](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Capture/ScreenCaptureEngine.swift#L20-L120)与[帧回调](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Capture/ScreenCaptureEngine.swift#L369-L414) | 完整帧先过 220 ms 最小间隔，转为 CGImage，按 64×36 灰度网格比较，亮度差阈值 15，忽略顶部与部分底部区域。首帧、变化比例 ≥0.004 或距上次发出 ≥2 秒时编码 JPEG | 连续流理论上限约 4.55 FPS，实际还受回调时间影响。两秒心跳依赖有回调。变化矩形是元数据，发的仍是整幅缩放图。小勾选框可能被过滤 |
| [Swift 到 Python](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Session/SkydiveSessionClient.swift#L334-L370)与[封包](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Core/MiniSkydiveTypes.swift#L276-L310) | 本机 WebSocket 传二进制，包头为通道 1 字节、会话相对时间 Double 8 字节和序号 UInt32 4 字节，后接 JPEG 或 24k 单声道 PCM。另发 JSON 元数据。还有[点名请求新帧](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/app/Sources/MiniSkydiveKit/Session/SkydiveSessionClient.swift#L540-L563) | 用 seq 关联图与元数据，动作后主动要新帧，不等待普通变化阈值 |
| [模型请求构造](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/context/memory.py#L440-L452)、[去重探测](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/llm/client.py#L118-L163)、[配套代理](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/scripts/image_dedup_proxy.py#L1-L25) | 兼容接口使用 image_url 和 Base64 data URL。只有探测到配套代理，才把历史图替换成 cache:// 加哈希。代理恢复原图后再转发推理服务 | 代理部署在靠近推理服务的一端才能省客户端公网重传。缓存未命中要重传。精确字节去重、视觉编码缓存、模型 KV 缓存是三个问题 |
| [语音部分识别](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/api/skydive_session.py#L1074-L1118)、[流式解析](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/agent/runtime.py#L1278-L1292)、[反思时采集](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/agent/runtime.py#L1574-L1598) | 用发言代数过滤旧结果，部分识别可触发预备动作，快模型按行消费流式输出，慢思考期间采集变化，之后[最多选取 5 帧](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/agent/runtime.py#L1138-L1153) | 工作流计划不阻塞语音。流式输出只有完整、合法且通过本地授权的动作才可以入队 |

### Freefall · 75d63e7

[原生 Capture.swift](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/app/Sources/FreefallClient/Capture.swift#L30-L69)有应用范围限制和目标窗口裁剪。[FrameRing](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/src/freefall/capture/ring.py#L12-L48)维护有限帧队列。[LiveAgent._frames](https://github.com/walidboulanouar/freefall/blob/75d63e7e1f99df2296146b94af78bedbc91690fe/src/freefall/live/agent.py#L362-L428)按刚执行过动作、说话或工作中、空闲三类状态调节发送节奏。等到发送窗口后重新取最新帧，与上次发送帧比较。无变化跳过，支持局部图的后端才收小变化裁剪。

这解决的是**推理落后于采集**。如果模型一次耗时 1 秒而本机每秒产生 8 帧，按 FIFO 消费会把动作建立在几秒前的画面上。DeepDive 对实时观察保留一张待发最新帧，教学事件和写后回执走单独的可靠通道。

### StarDive · 5fd8fdb

[Seed 视图编码](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/src/freefall/live/seed_view.py#L266-L320)在展示参考帧时可以增加只读标记并保存几何关系。[代理动作契约](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/src/freefall/live/seed_agent.py#L62-L72)要求先 inspect 取得当前操作视图编号，再绑定该编号发动作。[实时通道](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/src/freefall/live/seed_realtime.py#L612-L640)分别追加音频和 JPEG 图像事件，可带 frame_id。这里借鉴“参考图只用于理解，动作要绑定新视图”的设计，独立实现，避免引入[非商业授权部分](https://github.com/starixs/StarDive/blob/5fd8fdb99e83266b6978ba09a0381ee6951bfbbc/NOTICE.md)。

## 2. DeepDive 的具体数据流

```mermaid
sequenceDiagram
    participant S as Swift 采集与输入
    participant P as 本机调度器
    participant M as 通用模型服务
    S->>S: 保留最新原图、AX 快照、语音时间戳
    S->>P: 局部转写、窗口号、控件变化
    P->>P: 匹配流程和目标控件
    alt 规则明确且控件唯一
        P->>S: 已知操作、控件引用、授权版本
    else 需要看图
        P->>S: 按窗口和区域请求最新图
        S->>P: 已脱敏 JPEG 与几何元数据
        P->>M: 当前子目标和候选控件、必要图像
        M-->>P: 流式返回完整动作建议
        P->>S: 附带 epoch 和视图编号的候选动作
    end
    S->>S: 再检查焦点、目标、授权、是否已停止
    S->>S: 派发一次，等结果变化
    S->>P: 回执或未知状态、独立读回证据
```

### 2.1 本机提取和限流

- **采集。** ScreenCaptureKit 只采授权窗口。读取 [SCStreamFrameInfo](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo) 的状态、内容矩形、缩放和可用的 dirtyRects。视频帧回调不做网络 I/O。尽快归还系统缓冲。首轮试 8 FPS，操作后用主动截图补足，持续动态场景再测 15 FPS。原始 1920×1080 BGRA 单帧约 8.29 MB，不能把几分钟原始视频全放进队列。
- **本机缓存。** 两张自有高分辨率缓冲轮换，保留短时压缩预览环，约 2 秒，用于“刚才那一项”。失焦、遮挡或权限变化时清理失效画面。教学模式按事件持久化脱敏前后帧，其余期间默认不落盘。
- **变化。** 先看应用、窗口、焦点、AX 值、弹窗是否改变。视觉变化用 dirtyRects 与灰度网格复核，基准为上次实际采用的观测，避免缓慢变化在逐帧比较中消失。焦点字段、待验证区域和录制点击强制观察，无视全局面积阈值。菜单栏和助手覆盖层按实际窗口排除。
- **分层。** AX 有唯一目标且读回可信时，传控件 ID 与必要值，不上传图。新窗口或布局变化时发 1280 宽概览。读小字、处理同名按钮或表格时，从本机原始像素取目标及周围标题和行列头，初始 640×360、JPEG 0.8。细字仍模糊时改用原分辨率局部无损图或请用户定位。不能从已经缩小的图放大还原。
- **时效。** 连续观察槽容量为 1，最多 1 个进行中的视觉请求和 1 个可覆盖的待处理观测。窗口换代或新指令立刻取消不兼容请求。结果迟到用 epoch 丢弃。仅光标移动无需废掉全局计划。教学帧、回执和控制事件不可被覆盖，缓存满时暂停教学并提示缺口。

### 2.2 传输格式与决策

首个原型沿用 Swift → Python 本机二进制 WebSocket，把停止事件留在原生进程。控制和媒体各用一个独立连接，监听 loopback，以启动时传入的一次性会话凭据配对，校验来源。暂不引入共享内存，待测量本机拷贝成为瓶颈再换传输层。

每张图片采用 `4 字节大端头长度 | UTF-8 JSON 头 | 原始 JPEG 字节`，单消息交付。示例中的坐标单位见下方。原始语音单独按序号传输，避免大图阻塞本地语音处理。

```json
{"v":1,"session":"s7","run":"r8","epoch":12,"seq":381,"capture_mono_us":8104000,
 "window":61,"display":1,"geometry_version":4,"kind":"roi","parent_seq":380,
 "surface_px":[1920,1080],"rect_px":[640,360,640,360],"encoded_px":[640,360],
 "screen_rect_pt":[100,50,960,540],"codec":"jpeg","purpose":"inspect"}
```

将窗口可见内容统一为左上原点。若模型返回局部图归一化坐标 `(u,v)`，全局点坐标为 `x = screenLeft + (roiLeft + u × roiWidth) × screenWidth / surfaceWidth`，y 同理。上述例子中中心点落在 `(580,320)`。若模型坐标包含填充边，先去掉填充和缩放。高分屏、负屏幕原点和移动窗口用逐帧实际变换。几何版本、窗口所有者或目标发生变化则重新定位。执行前还要核对命中对象和遮挡。

| 推理条件 | 怎么传 | 何时切换 |
|---|---|---|
| 默认通用视觉端点 | HTTPS 连接复用，单次请求带当前目标、选择性 AX 文本和最多一张必要图。需要局部和概览共同解释时才附两图。普通接口用其支持的 Base64 或文件引用 | 不发送任意差分块给无状态接口。模型缺少旧画面时，局部图应自含视觉上下文。单独上传局部图前重新评估是否反而要二次往返 |
| 服务商支持实时输入 | 建立持久会话，按协议发送音频块、时间戳和变化图，读取增量转写及工具调用。空闲不发图，交互先试 1 FPS，动作后短时加速，受服务商上限约束 | 必须实测模型是否在动作时消费新帧、能否中断、计费方式。WebSocket 本身不会把普通 VLM 变成实时模型 |
| 自有网关靠近推理服务 | 只在历史图重复率高时加会话内图像句柄。若进一步做增量瓦片，网关维护基帧和坐标版本，丢包、乱序或基帧缺失则请求关键帧 | 先测客户端到网关省下多少字节，网关重新拼整图后，模型视觉 token 和视觉编码开销不一定下降 |

**为什么首版不用连续 H.264 串流。** 普通视觉端点接收离散图片。如果还要服务器解码、抽帧、重新送图片给模型，就多了一个必须自管的网关。只有后端原生支持视频或自建网关可降低网络成本时，才考虑 VideoToolbox 的低延迟编码。节省传输和减少推理是两项独立优化。

### 2.3 语音、控制和视觉并发

Swift 音频回调提交短 PCM 块，本机语音活动检测和识别独立于视觉请求。可复用[本地 SenseVoice INT8 路径](https://github.com/MiG-NJU/MiniSkydive/blob/5af59114a045eaf00a5e9eb833d0c68c8e67af04/src/skydive_agent/audio/asr.py#L120-L176)。第一版用 16 kHz、单声道 PCM16、每 20 ms 640 字节，30 ms 检测窗由环形缓冲重组。部分转写带 utterance_id 和 revision。稳定的半句可以预取窗口或定位元素，写入等待最终意图和有效授权。

用户开始说话时先冻结下一次有副作用的派发。识别为纠正则递增 epoch，识别为补充则更新未完成集合，无法确定就保留暂停。Esc 与真实键鼠介入由原生控制器直接处理，先撤销执行许可和释放按键，随后通知 Python。模型流只在完整动作结构通过校验后派发。绝不执行半截 JSON。语音停止、手动停止、字幕出现、第一次可见动作分别计时。

## 3. 本机微基准，哪些数字可以用来做决策

[Swift 探针](../../research/probes/frame_cost.swift)用 UI-Mate 固定版本的 [5 张单步截图和 12 张轨迹截图](https://github.com/Tencent/UI-Mate/tree/5eadd5fe95eb9d78bb221fefee25dc2deec58d9a/resources)，均为 1920×1080。Apple M6、16 GB、macOS 27.2.1，Swift 优化编译，预解码 PNG，每种模式预热一轮再测 10 轮，每轮 17 张。单位 kB 为 1,000 字节。计时覆盖内存中缩放或裁剪与 ImageIO 编码，不含采集、网络和推理。以下是[实际输出](../../research/probes/frame_cost.csv)。

| 图像模式 | 平均 JPEG / Base64，kB | 编码 P50 / P95，ms | Base64 P50，ms | 假设 10 Mbps 时平均 Base64 纯上行，ms |
|---|---:|---:|---:|---:|
| 1920×1080，质量 0.60 | 159.0 / 212.0 | 2.02 / 6.31 | 0.177 | 169.6 |
| 1280×720，质量 0.60 | 79.0 / 105.3 | 1.18 / 3.20 | 0.092 | 84.2 |
| 960×540，质量 0.60 | 50.3 / 67.1 | 3.35 / 4.44 | 0.062 | 53.7 |
| 中央原像素 640×360，质量 0.80 | 27.5 / 36.6 | 0.25 / 1.22 | 0.022 | 29.3 |

最后一列是 `字节数 × 8 ÷ 上行 bit/s` 的估算。固定中央区域用于比较载荷，未测真实目标定位命中率。1280 图 JPEG 的样本 P95 达 354 kB，换成 Base64 后在同一假定带宽下仅上传就约 378 ms。样本只有 17 张且很多来自同一轨迹，不能作为用户流量分布。

**优化优先级。** 假设每秒上传两张 1280 图，Base64 平均约 1.68 Mbps，持续一分钟约 12.6 MB。若同一次请求附带当前图和四张历史图，平均单次上传由 84 ms 增至约 421 ms。消除历史重传、让确定步骤不发图，以及避免网络排队，比优化 0.09 ms 的编码更有价值。把概览和局部图每次一起发反而约 114 ms，应按需选择。

### 3.1 缩图会丢多少小字

使用 Apple Vision，英文，关闭语言纠错，以**相同识别器读原始 PNG** 的结果作参考。每图将词转小写，过滤短于 3 字符的词，去重后取交集，再跨图求和。局部图只与同一局部原始像素比较。每张样本每档一次。原图 OCR 本身可能有错，下面的比率只表示相同词保留量，不评估正确率、中文或 VLM 表现。

| 图像 | [精确档](../../research/probes/ocr_accurate.csv)交集 / 参考 | [快速档](../../research/probes/ocr.csv)交集 / 参考 | 精确档 P50 |
|---|---:|---:|---:|
| 1920 JPEG | 825/841 | 792/914 | 49.6 ms |
| 1280 JPEG | 806/841 | 135/914 | 47.6 ms |
| 960 JPEG | 602/841 | 33/914 | 46.4 ms |
| 原分辨率局部 | 201/207 | 173/185 | 24.4 ms |

精确档下，1280 概览保留约 95.8%，960 降至 71.6%。快速档受缩放影响特别大。首版默认 AX 读值，1280 概览用于导航，关键字段用原分辨率局部加精确 OCR，并用实际读回验证。若 OCR 和可访问性树矛盾，重新观察。后续要补中文、深色模式、Retina 与真实控件命中率实验。

### 3.2 首动作延迟还有哪些未知数

一次未命中本地模板的操作，从说完话到首个动作可近似拆为

```text
max(语音尾部识别, 获得可用帧 + 编码) + 请求排队 + 上行
+ 网络往返基础耗时 + 服务端图像处理、排队与首 token
+ 输出到完整动作的时间 + 本地复核与派发
```

不含界面最终响应时间。只有图像和识别并行且无重复等待时才能取 max；若必须听完才知道裁哪里则串行。若服务端首 token 计时已包含网络，不能再重复相加。以首动作 800 ms 的**实验目标**为例，若并行阶段 120 ms、网络往返 50 ms、上行 84 ms、本地排队与复核 30 ms，剩余服务端和生成完整动作的预算约 516 ms。任何端点超过此值，该路径就无法满足目标。上述延迟除上行估算外全是预算假设。

实机需要按 run、epoch、seq、action_id 记录采集、帧可用、VAD、ASR、请求写完、首 token、首个完整动作、派发、UI 变化、核验完成的单调时钟。分别报告本地命中、远程看图、冷启动和重规划的 P50/P95。现在无法宣称已经实现亚秒操作，更无法由 JPEG 编码速度推断与 Skydive 等速。
