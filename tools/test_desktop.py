"""Opt-in live test. Only DeepDiveHost windows and a loopback model stub are used."""

import base64
import json
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from deepdive import bench
from deepdive.host import Native


class Stub(BaseHTTPRequestHandler):
    requests = 0

    def do_POST(self):
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        content = payload["messages"][-1]["content"]
        image = content[-1]["image_url"]["url"]
        assert base64.b64decode(image.split(",", 1)[1]).startswith(b"\xff\xd8")
        Stub.requests += 1
        action = "guide" if Stub.requests == 1 else "click"
        if Stub.requests > 2:
            time.sleep(0.6)
        step = json.dumps({"action": action, "message": "Check", "x": 10, "y": 10})
        body = json.dumps({"choices": [{"message": {"content": step}}]}).encode()
        self.send_response(200)
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass


def main():
    binary = Path("native/.build/debug")
    with tempfile.TemporaryDirectory() as root, ThreadingHTTPServer(("127.0.0.1", 0), Stub) as srv:
        folder = Path(root) / "sample"
        bench.create(folder, "todo", 12, 42)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        with Native(folder, binary / "DeepDiveHost") as native:
            native.send("observe")
            subprocess.run(
                [
                    binary / "DeepDive",
                    "--check",
                    "--fixture",
                    str(native.proc.pid),
                    f"http://127.0.0.1:{srv.server_port}/chat",
                ],
                check=True,
                timeout=90,
            )
            assert Stub.requests == 3
        srv.shutdown()


if __name__ == "__main__":
    main()
