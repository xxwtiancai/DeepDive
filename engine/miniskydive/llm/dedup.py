# Adapted from MiG-NJU/MiniSkydive 5af5911, Apache-2.0.
"""Negotiated screenshot references for MiniSkydive's loopback proxy."""

import hashlib
import uuid
from typing import Any

import httpx


class ImageSession:
    def __init__(self, url: str, local: bool):
        self.root = url.removesuffix("/chat/completions").removesuffix("/v1")
        self.session_id = uuid.uuid4().hex
        self._dedup_checked = not (local and url.endswith("/chat/completions"))
        self._dedup_enabled = False
        self._uploaded_img_keys: set[str] = set()

    async def prepare(self, client, payload):
        if not self._dedup_checked:
            self._dedup_checked = True
            try:
                req = client.build_request("GET", self.root + "/_dedup_health", timeout=1.5)
                req.headers.pop("Authorization", None)
                resp = await client.send(req)
                self._dedup_enabled = (
                    resp.status_code == 200 and resp.json().get("image_dedup") is True
                )
            except (httpx.HTTPError, ValueError, AttributeError):
                self._dedup_enabled = False
        headers = {}
        if self._dedup_enabled:
            headers["X-SkyDive-Session-Id"] = self.session_id
        payload["messages"], keys = self._compress_images(payload["messages"])
        return headers, keys

    def acknowledge(self, keys):
        self._uploaded_img_keys.update(keys)

    async def missing(self, response):
        if not self._dedup_enabled or response.status_code != 409:
            return False
        await response.aread()
        try:
            missing = response.json().get("missing_keys")
            if isinstance(missing, list) and missing and all(isinstance(k, str) for k in missing):
                self._uploaded_img_keys.difference_update(missing)
                return True
        except (ValueError, AttributeError):
            pass
        self._uploaded_img_keys.clear()
        return True

    async def release(self, client):
        if self._dedup_enabled:
            try:
                req = client.build_request(
                    "DELETE", self.root + "/_dedup_session/" + self.session_id, timeout=2.0
                )
                req.headers.pop("Authorization", None)
                await client.send(req)
            except httpx.HTTPError:
                pass
            self._uploaded_img_keys.clear()

    def _compress_images(
        self, messages: list[dict[str, Any]], *, force_upload_keys: set[str] | None = None
    ) -> tuple[list[dict[str, Any]], list[str]]:
        """Replace previously uploaded base64 screenshots with `cache://<sha256>` references."""
        if not self._dedup_enabled:
            return messages, []
        force = force_upload_keys or set()
        newly_sent: list[str] = []
        out_msgs: list[dict[str, Any]] = []
        for msg in messages:
            content = msg.get("content")
            if not isinstance(content, list):
                out_msgs.append(msg)
                continue
            new_parts: list[Any] = []
            changed = False
            for part in content:
                if isinstance(part, dict) and part.get("type") == "image_url":
                    iu = part.get("image_url")
                    url = iu.get("url") if isinstance(iu, dict) else None
                    if isinstance(url, str) and url.startswith("data:image/"):
                        key = hashlib.sha256(url.encode("ascii")).hexdigest()[:24]
                        changed = True
                        if key in self._uploaded_img_keys and key not in force:
                            new_parts.append(
                                {"type": "image_url", "image_url": {"url": f"cache://{key}"}}
                            )
                        else:
                            new_parts.append(
                                {"type": "image_url", "image_url": {"url": url, "cache_key": key}}
                            )
                            newly_sent.append(key)
                        continue
                new_parts.append(part)
            out_msgs.append({**msg, "content": new_parts} if changed else msg)
        return out_msgs, newly_sent
