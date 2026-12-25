# Contributing to DeepDive

The current milestone is reliable long-horizon operation on macOS. The main application is a Swift menu bar companion. The Python reminder workbench is a separate execution diagnostic. See [the measured baseline](docs/m0.md) and [the roadmap](DeepDive.md). Demonstration learning is deferred.

## Development

Use Python 3.11 or newer. Install an editable copy with development tools in a virtual environment.

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -e '.[dev]'
make check
```

On a Mac with a logged-in desktop and Command Line Tools, run `make test-native`. This opens two temporary AppKit windows and runs Swift guard checks. Use `make run` to launch the app and `make test-desktop` to opt into the cross-process capture test on the workbench. The latter needs Screen Recording permission and uses a loopback model stub. The optional [CI template](docs/ci.yml.example) builds the host on macOS and runs the deterministic Python tests on Linux. It is not active in this release. Model evaluation is optional and separate. Rebuild the offline design with `python tools/build_report.py` after editing its source Markdown.

## When a desktop task fails

Before proposing a fix, preserve the smallest safe reproduction and trace the corresponding path at a pinned upstream revision. Start with MiniSkydive for execution, interruption and retries, then check Freefall and StarDive for native targeting and dispatch. Compare the actual observation, coordinate system, target, action and postcondition. Record the missing behavior or deliberate difference and link the source. If the failing feature is specific to DeepDive, identify the closest comparable behavior and the limits of the comparison.

Add a regression that distinguishes the failure from success. Rerun the affected task in isolation, verifying its effect in the target app. Never replay a write to diagnose an uncertain outcome. See the [search and interruption case study](docs/desktop.md#失败复盘与上游对照).

## Change review

- Include a minimal failing test for a new recovery case. Cover the final state and effects on unrelated items.
- Keep scoring data outside model input. Report task, seed, runtime, model hash, interventions and failed trials when submitting benchmark changes.
- Keep input dispatch in the native host. A stop, invalid observation or unknown write outcome must block unsafe retries.
- Use synthetic fixtures. Omit screenshots of personal applications, logins, tokens, private traces and model weights from commits and issues.
- Original DeepDive contributions are licensed under the repository's MIT license. Cite external sources and respect their licenses.

Use `make test-engine` for offline long-run and evidence checks. Use `make test-pilot` on a Mac with Screen Recording enabled for the multi-process loopback test. The latter also runs the engine checks. Changes to vendored portions of MiniSkydive retain their [upstream license](third_party/MiniSkydive/README.md).
