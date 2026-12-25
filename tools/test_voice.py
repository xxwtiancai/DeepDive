"""Run the macOS app's offline voice path against the adjacent Skydive-Arena checkout."""

import array
import base64
import hashlib
import json
import os
import subprocess
import tempfile
from pathlib import Path


def main():
    src = Path(os.environ.get("MINISKYDIVE_DIR", "../MiniSkydive")) / "skydive-arena/voice"
    sounds = json.loads((src / "zh.js").read_text().split("ArenaClips.zh=")[1].rstrip(";\n"))
    manifest = json.loads((src / "manifest.json").read_text())["clips"]
    clips = [{"name": "silence", "text": "", "pcm": base64.b64encode(bytes(4 * 24000)).decode()}]
    for name in ["stop_wait", "stop_keep", "that_pick", "stop_check", "desk_wait", "stop_quote"]:
        clip = manifest["zh." + name]
        data = base64.b64decode(sounds[name])
        assert hashlib.sha256(data).hexdigest() == clip["pcm_sha256"]
        samples = array.array("h", data)
        pcm = array.array("f", (s / 32768 for s in samples))
        clips.append(
            {"name": name, "text": clip["text"], "pcm": base64.b64encode(pcm.tobytes()).decode()}
        )
    with tempfile.TemporaryDirectory() as folder:
        Path(folder, "clips.json").write_text(json.dumps(clips))
        subprocess.run(
            [
                os.environ.get("DEEPDIVE_APP", "native/.build/debug/DeepDive"),
                "--check",
                "--voice-fixture",
                folder,
            ],
            timeout=90,
            check=True,
        )


if __name__ == "__main__":
    main()
