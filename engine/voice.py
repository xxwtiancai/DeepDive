"""On-device, streaming Silero + MLX worker. Only the parent has a microphone."""

import base64
import json
import os
import re
import sys
import threading
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from importlib.metadata import distribution
from pathlib import Path

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
import numpy as np
import onnxruntime as ort
import soxr

MODEL = Path(sys.prefix).parent / "models/qwen3-asr-1.7b-4bit"
OUT = sys.stdout
sys.stdout = sys.stderr


output_lock = threading.Lock()


def send(kind, **fields):
    with output_lock:
        print(json.dumps({"kind": kind, **fields}, ensure_ascii=False), file=OUT, flush=True)


def load():
    from mlx_audio.stt.utils import load_model

    return load_model(MODEL)


def application_hotwords():
    """Teach the offline recognizer both spellings of initial + word app names."""
    words = set()
    for root in (Path("/Applications"), Path.home() / "Applications"):
        try:
            for path in root.glob("*.app"):
                name = path.stem
                if re.fullmatch(r"[A-Z][A-Z][a-z][A-Za-z0-9]{0,28}", name):
                    words.update((name, name[0] + " " + name[1:]))
        except OSError:
            continue
    return sorted(words)[:32]


def decode(model, waveform, vocabulary):
    return (
        model.result()
        .generate(waveform, language="Chinese", max_tokens=384, hotwords=vocabulary or None)
        .text.strip()
    )


def detector():
    path = distribution("silero-vad").locate_file("silero_vad/data/silero_vad.onnx")
    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    options.inter_op_num_threads = 1
    return ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])


class Speech:
    def __init__(self, vad, rate):
        if not 8000 <= rate <= 192000:
            raise ValueError("sample rate")
        self.vad = vad
        self.resample = soxr.ResampleStream(rate, 16000, 1, dtype="float32", quality="LQ")
        self.state = np.zeros((2, 1, 128), dtype=np.float32)
        self.context = np.zeros(64, dtype=np.float32)
        self.pending = np.empty(0, dtype=np.float32)
        self.reset_utterance()

    def reset_utterance(self):
        # Keep the resampler, incomplete frame, and detector context alive
        # across endpoints. A packet can span more than one utterance.
        self.pre = deque(maxlen=12)
        self.active = False
        self.positive = self.quiet = self.frames = 0
        self.speech = []

    def accept(self, data, *, final=False):
        samples = self.resample.resample_chunk(data, last=final)
        chunk = np.concatenate((self.pending, samples))
        n = len(chunk) // 512
        self.pending = chunk[n * 512 :].copy()
        for part in chunk[: n * 512].reshape(n, 512):
            samples = np.concatenate((self.context, part))
            self.context = part[-64:].copy()
            prob, self.state = self.vad.run(
                None,
                {
                    "input": samples[None, :],
                    "state": self.state,
                    "sr": np.array(16000, dtype=np.int64),
                },
            )
            score = float(prob[0, 0])
            self.frames += 1
            if not self.active:
                self.pre.append(part)
                self.positive = self.positive + 1 if score >= 0.5 else 0
                if self.positive >= 3:
                    self.active = True
                    self.speech.extend(self.pre)
                    send("speech", offset_ms=self.frames * 32)
            else:
                self.speech.append(part)
                self.quiet = self.quiet + 1 if score < 0.35 else 0
                if self.quiet >= 25 or len(self.speech) >= 1400:
                    yield np.concatenate(self.speech)
                    self.reset_utterance()
        if final:
            yield np.concatenate(self.speech) if self.active else None


def main():
    vad = detector()
    if not (MODEL / "model.safetensors").is_file():
        raise FileNotFoundError("model")
    with ThreadPoolExecutor(max_workers=1) as pool:
        vocabulary = application_hotwords()
        model = pool.submit(load)
        if "--check" in sys.argv:
            model.result()
            send("installed")
            return
        session = None
        slots = threading.BoundedSemaphore(3)

        # Like MiniSkydive's _spawn_asr_job, leave the microphone reader free
        # for the next speech_start. A single MLX worker preserves final order.
        def transcribe(audio):
            started = time.monotonic()
            text = decode(model, audio, vocabulary) if audio is not None else ""
            send("transcript", text=text, elapsed_ms=round(1000 * (time.monotonic() - started)))

        def complete(job):
            slots.release()
            if job.exception() is not None:
                send("error")

        for line in sys.stdin.buffer:
            packet = json.loads(line)
            if "rate" in packet:
                streaming = bool(packet.get("stream"))
                session = Speech(vad, packet["rate"])
                send("ready")
                continue
            if session is None:
                continue
            pcm = np.frombuffer(base64.b64decode(packet.get("pcm", ""), validate=True), dtype="<f4")
            final = bool(packet.get("end"))
            for audio in session.accept(pcm, final=final):
                if not slots.acquire(blocking=False):
                    send("overload")
                    return
                send("decoding")
                pool.submit(transcribe, audio).add_done_callback(complete)
                del audio
                if not streaming or final:
                    session = None
                    break
            del pcm, packet, line


if __name__ == "__main__":
    main()
