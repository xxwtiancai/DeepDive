# Extracted from MiniSkydive 5af5911 actions/executor.py, Apache-2.0.
import json
from pathlib import Path

# One upstream alias table for the Swift launcher and the scoped pilot.
APP_ALIASES: dict[str, str] = json.loads(Path(__file__).with_suffix(".json").read_text("utf-8"))


def resolve_app_name(raw_name: str) -> str:
    cleaned = raw_name.strip().strip('"').strip("'")
    if not cleaned:
        return cleaned
    return APP_ALIASES.get(cleaned.lower(), APP_ALIASES.get(cleaned, cleaned))
