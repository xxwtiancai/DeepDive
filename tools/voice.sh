#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
    echo "The local MLX voice pack requires an Apple Silicon Mac." >&2
    exit 1
fi
command -v uv >/dev/null || { echo "Install uv to provision the optional voice pack." >&2; exit 1; }
base="$HOME/Library/Application Support/DeepDive"
envdir="$base/voice-v1"
folder="$base/models/qwen3-asr-1.7b-4bit"
revision=78a389c776a5483b2d0d4ea5494e11012e0d6159
source_url="https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-4bit/resolve/$revision"
mkdir -p "$folder"
if [[ ! -x "$envdir/bin/python" ]]; then
    uv venv --python 3.12 "$envdir"
fi
uv pip install --python "$envdir/bin/python" mlx-audio==0.6.13 onnxruntime==1.32.0 soxr==1.2.0
# Only use the ONNX asset, not the package's PyTorch wrapper.
uv pip install --python "$envdir/bin/python" --no-deps silero-vad==6.3
while read -r digest name; do
    dest="$folder/$name"
    if [[ -f "$dest" ]] && echo "$digest  $dest" | shasum -a 256 -c - >/dev/null; then continue; fi
    curl -fSL --retry 5 --retry-all-errors --proto '=https' --proto-redir '=https' \
        "$source_url/$name" -o "$dest.part"
    echo "$digest  $dest.part" | shasum -a 256 -c -
    mv "$dest.part" "$dest"
done < tools/voice.sha256
"$envdir/bin/python" -IB engine/voice.py --check
echo "$revision" > "$folder/verified"
