"""Line-delimited JSON to a child process. No listening socket, shell, or remote commands."""

import json
import os
import select
import subprocess
from pathlib import Path


class Halt(Exception):
    """A run ended without a completion claim."""


class Native:
    def __init__(self, path: Path, binary: Path):
        self.path = path
        self.binary = binary.resolve(strict=True)

    def __enter__(self):
        self.proc = subprocess.Popen(
            [self.binary, self.path.resolve()],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            bufsize=0,
        )
        self.buf = bytearray()
        return self

    def send(self, op, **kwargs):
        payload = json.dumps({"op": op, **kwargs}).encode() + b"\n"
        if self.proc.stdin.write(payload) != len(payload):
            raise Halt("short write")
        while b"\n" not in self.buf:
            if not select.select([self.proc.stdout], [], [], 10)[0]:
                raise Halt("host timeout")
            chunk = os.read(self.proc.stdout.fileno(), 65536)
            if not chunk or len(self.buf) > 8_000_000:
                raise Halt("missing or oversized host response")
            self.buf.extend(chunk)
        raw, _, self.buf = self.buf.partition(b"\n")
        result = json.loads(raw)
        if "error" in result:
            raise Halt(result["error"])
        return result

    def __exit__(self, *args):
        self.proc.stdin.close()
        try:
            self.proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.proc.stdout.close()
