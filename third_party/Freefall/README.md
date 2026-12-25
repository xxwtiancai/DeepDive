# Freefall attribution

DeepDive includes code from [walidboulanouar/freefall at 75d63e7](https://github.com/walidboulanouar/freefall/tree/75d63e7e1f99df2296146b94af78bedbc91690fe). Copyright 2026 Freefall contributors. The [MIT license](LICENSE) is included in the app bundle.

| Upstream location | Integration |
|---|---|
| `app/Sources/FreefallClient/FrameGate.swift` | Unmodified BGRA sampling and changed rectangles in the ScreenCaptureKit stream, alongside MiniSkydive's change ratio. |
| `app/Sources/FreefallCore/ElementTable.swift`, `ElementContext.swift` | Unmodified ordering, stale checks, secure controls and dialog context. |
| `FreefallCore/Protocol.swift`, `FreefallClient/AX.swift`, `Elements.swift` | Extracted AXElementInfo and read-only AX wrappers in FreefallKit. DeepDive restricts traversal to a uniquely matched authorized window and sends only numbered roles and bounds. |
| `FreefallCore/Safety.swift` | FrameHistory, SessionClock and InputArbiter with the host event tag, Escape key and pointer options. Single Escape still stops DeepDive. |
| `src/freefall/brain/loop.py` | Swift adaptation of _small_change, _already_changing and _same_elements for optional motion updates. Changed controls invalidate input locally. The MiniSkydive verifier gets an explicit failure and a new capture. |
| `src/freefall/safety/gate.py` | Document app subset of editor_text_area for Return. Browser forms and chat-like areas still go through review. |
| `app/Tests/FreefallCoreTests/ElementTableTests.swift` | The ordering, table eviction and stale snapshot checks use standalone Swift preconditions so they also run with Command Line Tools. |

DeepDive uses its existing scoped input dispatcher and risk review. It does not run a second Freefall brain or expose Freefall's wire protocol. The element walk can be incomplete. It does not mask secrets visible in screenshots. See [security notes](../../SECURITY.md).
