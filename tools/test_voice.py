"""Run the macOS app's offline voice path against the adjacent Skydive-Arena checkout."""

import array
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import wave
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
        clips.extend([dict(clips[0], route="silence"), dict(clips[3], route="consent")])
        # Synthesize to files only. Do not play anything or access the microphone.
        commands = [("桌面", "desktop"), ("计算器", "calculator")]
        if app := os.environ.get("DEEPDIVE_CHECK_APP"):
            commands.append((app, "".join(app.lower().split())))
        field = "--check-voice-field" in sys.argv
        if field:
            commands.append(("在输入框输入你好", "entry"))
        for name, route in commands:
            path = Path(folder, f"{len(clips)}.wav")
            text = f"帮我{name}。" if route == "entry" else f"帮我打开{name}。"
            subprocess.run(
                [
                    "say",
                    "-v",
                    "Tingting",
                    "-o",
                    str(path),
                    "--file-format=WAVE",
                    "--data-format=LEI16@24000",
                    text,
                ],
                check=True,
                timeout=15,
            )
            with wave.open(str(path)) as audio:
                assert (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) == (
                    1,
                    2,
                    24000,
                )
                samples = array.array("h", audio.readframes(audio.getnframes()))
            pcm = array.array("f", (s / 32768 for s in samples))
            clips.append(
                {"text": text, "route": route, "pcm": base64.b64encode(pcm.tobytes()).decode()}
            )
        Path(folder, "clips.json").write_text(json.dumps(clips))
        subprocess.run(
            [
                os.environ.get("DEEPDIVE_APP", "native/.build/debug/DeepDive"),
                "--check",
                "--voice-fixture",
                folder,
                *(["--check-voice-field"] if field else []),
            ],
            timeout=90,
            check=True,
        )


if __name__ == "__main__":
    main()
