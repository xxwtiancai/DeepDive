# Reminder workbench · M0.1

From the repository root, run `make workbench` for the scripted offline diagnostic. The Python experiments use two synthetic AppKit windows. They are independent from DeepDive.app.

## Run with a local language model

The example uses [Qwen2.5-1.5B-Instruct Q4_K_M](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) via llama.cpp. The weights are downloaded separately (about 1.1 GB). The runtime uses structured control observations. Inference stays local.

```sh
make build
python3 -m venv .venv
source .venv/bin/activate
CMAKE_ARGS="-DGGML_METAL=ON" python -m pip install -e '.[local]'
mkdir -p models
model=models/qwen2.5-1.5b-instruct-q4_k_m.gguf
curl -fL --retry 2 "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/${model##*/}" -o "$model"
echo "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e  $model" | shasum -a 256 -c -

deepdive init runs/todo --case todo --rows 90
deepdive run runs/todo --policy plan --model "$model"
deepdive grade runs/todo
```

Use a new directory for each goal or policy. Repeat the same `run` command to resume. For custom goals, replace `--case todo` with `--goal "Add reminders for all HIGH priority TODO items"`. Only positive combinations of explicit status and priority labels are supported in plan mode. Custom results require manual review.

## What we measured

On one 90-row TODO task, plan mode made three model calls and dispatched **132 native control actions**. After 59 new reminders and 14 page changes, the final list contained exactly the expected 61 items. A separate recovery run interrupted after save 25 resumed with 34 writes and no duplicates.

| Policy | Model's job | Strict passes |
|---|---|---:|
| `step` | Select each visible record or navigation action | 0 / 6 |
| `plan` | Extract filters, then let a task-specific executor apply them | 4 / 6 |
| `control` | None. Fixed TODO rule for regression tests | Outside comparison |

The small model over-selected records in step mode. In plan mode it misread DONE twice and the guard stopped both runs before writing. These are single-seed diagnostics on a fixed interface. They do **not** establish general desktop autonomy. [Raw results](../research/m0.jsonl) · [Reproduction and limitations](m0.md)

## Inside the runtime

- [Swift host](../native/Sources/DeepDiveHost/main.swift) owns the controls, view versions, JPEG export and local stop handling.
- [Python runtime](../src/deepdive/runtime.py) records intended writes in SQLite before dispatch and verifies them by reading back the destination. Missing or ambiguous effects stop the run.
- [Local inference](../src/deepdive/model.py) constrains decisions to available choices. [Grading](../src/deepdive/bench.py) checks missing, duplicate and unrelated items separately from model decisions.

Run `make test` for portable tests and `make test-native` for AppKit integration. The [roadmap](03-evaluation.md) covers independent applications, changing goals and broader benchmarks. Demonstration learning is deferred until the core passes its long-horizon evaluations.
