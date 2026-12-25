#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
envdir="$HOME/Library/Application Support/DeepDive/engine-v1"
mkdir -p "$(dirname "$envdir")"
if ! test -x "$envdir/bin/python"; then
    if command -v uv >/dev/null; then
        uv venv --python 3.12 "$envdir"
    else
        python3 -c 'import sys; assert sys.version_info >= (3, 11), "Install Python >= 3.11 or uv"'
        python3 -m venv "$envdir"
    fi
fi
if ! cmp -s engine/requirements.txt "$envdir/requirements.txt" || ! "$envdir/bin/python" -IB engine/worker.py --check >/dev/null 2>&1; then
    if command -v uv >/dev/null; then
        uv pip install --python "$envdir/bin/python" -r engine/requirements.txt
    else
        "$envdir/bin/python" -m pip install -r engine/requirements.txt
    fi
    "$envdir/bin/python" -IB engine/worker.py --check
    cp engine/requirements.txt "$envdir/requirements.txt"
fi
