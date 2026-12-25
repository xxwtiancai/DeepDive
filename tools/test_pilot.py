"""Loopback model + real window capture + isolated NSButton activation. No system input."""

import base64
import json
import os
import shutil
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import ClassVar

from deepdive import bench
from deepdive.host import Native


class Server(BaseHTTPRequestHandler):
    calls = 0
    transient = True
    pages: ClassVar[set[bytes]] = set()

    def do_GET(self):
        assert self.path == "/next"
        host = self.server.host
        view = host.send("observe")
        host.send("next", view=view["view"])
        self.send_response(200)
        self.end_headers()

    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        images = [
            item["image_url"]["url"]
            for msg in req["messages"]
            if isinstance(msg["content"], list)
            for item in msg["content"]
            if item["type"] == "image_url"
        ]
        assert 1 <= len(images) <= (3 if req["stream"] else 5)
        raw = base64.b64decode(images[-1].split(",")[1])
        assert raw.startswith(b"\xff\xd8")
        if Server.transient:
            Server.transient = False
            self.send_response(503)
            self.end_headers()
            return
        self.send_response(200)
        if req["stream"]:
            assert req["model"] == "fast"
            Server.calls += 1
            Server.pages.add(raw)
            if Server.calls > 15:
                time.sleep(0.7)
            cmd = 'done "All pages reviewed"' if Server.calls == 15 else "click 812 925"
            if Server.calls == 14:
                cmd = 'open_app "DeepDiveTarget"'
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            try:
                for part in (cmd[:3], cmd[3:] + "\n"):
                    data = json.dumps({"choices": [{"delta": {"content": part}}]})
                    self.wfile.write(f"data: {data}\n\n".encode())
                self.wfile.write(b"data: [DONE]\n\n")
            except (ConnectionResetError, BrokenPipeError):
                pass
        else:
            assert req["model"] == "review"
            done = Server.calls == 15
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            review = {
                "milestones": [
                    {
                        "title": "Review all pages",
                        "state": "verified" if done else "pending",
                        "evidence": "Inbox page 14 of 14" if done else "",
                    }
                ],
                "task_completed": done,
                "should_continue": not done,
                "next_action_plan": "" if done else "Check remaining pages.",
            }
            self.wfile.write(
                json.dumps({"choices": [{"message": {"content": json.dumps(review)}}]}).encode()
            )


def main():
    binary = Path("native/.build/debug")
    os.environ["DEEPDIVE_FIXTURE_FRONT"] = "inbox"
    with (
        tempfile.TemporaryDirectory() as root,
        ThreadingHTTPServer(("127.0.0.1", 0), Server) as srv,
    ):
        folder = Path(root) / "sample"
        bench.create(folder, "todo", 84, 42)
        second = Path(root) / "target"
        binary2 = Path(root) / "DeepDiveTarget"
        shutil.copy2((binary / "DeepDiveHost").resolve(), binary2)
        subprocess.run(
            [
                "codesign",
                "--force",
                "--sign",
                "-",
                "--identifier",
                "io.github.xxwtiancai.DeepDiveTarget",
                binary2,
            ],
            check=True,
        )
        bench.create(second, "todo", 12, 43)
        with Native(second, binary2) as other, Native(folder, binary / "DeepDiveHost") as native:
            other.send("observe")
            srv.host = native
            native.send("observe")
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            subprocess.run(
                [
                    binary / "DeepDive",
                    "--check",
                    "--pilot-test",
                    "--fixture",
                    str(native.proc.pid),
                    f"http://127.0.0.1:{srv.server_port}/chat",
                    str(other.proc.pid),
                ],
                check=True,
                timeout=100,
            )
            assert Server.calls == 16 and len(Server.pages) >= 15
            assert native.send("observe")["page"] == 13
            srv.shutdown()


if __name__ == "__main__":
    main()
