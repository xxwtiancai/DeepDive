# Freefall attribution

DeepDive includes code from [walidboulanouar/freefall at 75d63e7](https://github.com/walidboulanouar/freefall/tree/75d63e7e1f99df2296146b94af78bedbc91690fe). Copyright 2026 Freefall contributors. The [MIT license](LICENSE) is included in the app bundle.

| Upstream location | Integration |
|---|---|
| `app/Sources/FreefallClient/FrameGate.swift` | Unmodified BGRA sampling and changed rectangles in the ScreenCaptureKit stream, alongside MiniSkydive's change ratio. |
| `app/Sources/FreefallCore/ElementTable.swift`, `ElementContext.swift` | Unmodified ordering, stale checks, secure controls and dialog context. |
| `FreefallCore/Protocol.swift`, `FreefallClient/AX.swift`, `Elements.swift` | Extracted AXElementInfo and read-only AX wrappers in FreefallKit. DeepDive restricts traversal to a uniquely matched authorized window and sends numbered roles and bounds. The per-run browser opt-in also shares visible HTTPS link titles, domains and the current page location. |
| `FreefallCore/Safety.swift` | FrameHistory, SessionClock and InputArbiter with the host event tag, Escape key and pointer options. Single Escape still stops DeepDive. |
| `src/freefall/brain/loop.py` | Swift adaptation of _small_change, _already_changing and _same_elements for optional motion updates. Changed controls invalidate input locally. The MiniSkydive verifier gets an explicit failure and a new capture. |
| `src/freefall/safety/gate.py` | Document app subset of editor_text_area for Return. Browser forms and chat-like areas still go through review. |
| `src/freefall/elements.py`, `commands.py`, `brain/prompt.py` | Element table parser and renderer, numbered press/click parsing, plain notes and per-turn context in `engine/freefall`. The model gets the table for the actual frame bound by MiniSkydive. |
| `src/freefall/brain/loop.py`, `safety/gate.py` | Repeated action, typing and refusal checks adapted to a single command in `progress.py`. Swift Pilot implements bounded post-input sampling based on _settle and screen_moved. |
| `src/freefall/providers/base.py`, `brain/stream_guard.py` | Offset-aware stream reassembly, divergence checks, transient error classification and retry delays. A metered partial response is never replayed. |
| `FreefallClient/LiveSupport.swift`, `SecureFieldMask.swift`, `ProcessIdentity+Darwin.swift`, `FreefallCore/CapturePlan.swift` | Window traversal, web-area priority and reversible manual accessibility for supported processes. DeepDive also queries the app role and focused element on activation. It does not set AXEnhancedUserInterface. |
| `FreefallCore/Mapping.swift`, `Memory.swift`, `OpenTarget.swift` | Screenshot transforms, filtered task notes and link parsing. DeepDive restricts browser dispatch to authorized HTTPS destinations. |
| `app/Tests/FreefallCoreTests/ElementTableTests.swift` | The ordering, table eviction and stale snapshot checks use standalone Swift preconditions so they also run with Command Line Tools. |

DeepDive uses its existing scoped input dispatcher and risk review. It does not run a second Freefall brain or expose Freefall's wire protocol. The element walk can be incomplete. It does not mask secrets visible in screenshots. See [security notes](../../SECURITY.md).

[checks.py](checks.py) combines isolated tests from upstream `tests/test_stream_repeats.py` and `tests/test_elements.py` with `unreliable` from `src/freefall/providers/fake.py`. Imports point at the vendored modules. The tests have no runtime role.

### Continuous execution additions at the same revision

* Unmodified `app/Sources/FreefallCore/{SeenCommands,PasswordManagers}.swift` guard native dispatch and selected-window capture. `SeenCommandsTests` uses the standalone test target's assertions.
* Unmodified `src/freefall/{instant,open_links,tlds,platforms,act/keys,safety/acting,typed_text}.py` provide shortcut matching and planning, link validation, the shared per-user acting lock and typed-value filtering. DeepDive accepts a subset of instant commands only from the initial user request. Swift still owns permissions, window selection and final dispatch. The lock covers the continuous worker, not manual input or unrelated programs.
* `engine/freefall/commands.py`, `risk.py` and `safety/targets.py` extract helpers from `commands.py`, `decide/local.py` and `safety/gate.py`. The Python bridge matches local labels for numbered targets. The decision can require more review but cannot reduce native review. Local gate labels are excluded from prompt tables.
* `worker.Bridge.fresh` adapts the app and post-action checks in `brain/loop.py`. Authorization uses exact window identity, with no fuzzy match or Finder fallback. Only a verified app selection or positive change enters the recent action list. A change alone does not prove task completion.

The canvas prompt adapts `DRAW_IN_APP` from `src/freefall/brain/prompt.py` to MiniSkydive's single-line stroke grammar. DeepDive does not hold physical mouse buttons across model turns.

`native/Sources/FreefallKit/UnicodeInput.swift` adapts the Unicode typing path in `src/freefall/act/events.py` and `act/quartz.py`. It splits at grapheme boundaries within 20 UTF-16 units and posts paired events to a single process. DeepDive rechecks the focused editor and reads each prefix before continuing.
