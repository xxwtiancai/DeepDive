# MiniSkydive attribution

DeepDive includes portions of [MiG-NJU/MiniSkydive at 5af5911](https://github.com/MiG-NJU/MiniSkydive/tree/5af59114a045eaf00a5e9eb833d0c68c8e67af04). Copyright the MiniSkydive authors and contributors. These portions retain the [Apache License 2.0](LICENSE). The DeepDive repository's MIT license covers original DeepDive code.

- `native/Sources/MiniSkydiveKit` comes from `app/Sources/MiniSkydiveKit`. The overlay, toolbar, captions and Metal drawing code are included with attribution. Capture is restricted to a chosen PID/window, scaled to its native pixel density. Core types and Quartz dispatch are reduced to the macOS subset, using the DeepDive synthetic event tag. Raw parsing, text entry and drag handling live outside this module.
- `engine/miniskydive` comes from `src/skydive_agent`. Adaptations include a task-scoped runtime with injected observation, input and model interfaces, a bounded memory-only history, structured milestone checks and observation binding. DeepDive supplies its own prompts and transport. No upstream shell runner, desktop archive, web control server or model weights are included.

The desktop build includes a copy of the Apache license in Contents/Resources.
