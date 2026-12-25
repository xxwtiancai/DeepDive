# Extracted from Freefall 75d63e7 commands.py (MIT). See third_party/Freefall.
from __future__ import annotations
import re

MAX_TYPE_CHARS = 2_000

MAX_OPEN_CHARS = 200

MAX_ELEMENT_ID = 100_000

_ELEMENT = re.compile(r"#(\d{1,6})\b(.*)$", re.S)

def quote(text: str) -> str:
    """Double-quoted, with the escapes `_unquote` (and the Swift parser) read."""
    s = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")
    return f'"{s}"'

NAME_KEYS = ("title", "label", "placeholder", "help", "id")

def element_name(el: dict) -> str:
    """The element's visible name: title, label, placeholder, help (tooltip),
    then id."""
    for k in NAME_KEYS:
        v = el.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return ""

def element_role(el: dict) -> str:
    """AXButton -> button, AXTextField -> textfield."""
    r = str(el.get("role") or "")
    return (r[2:] if r.startswith("AX") else r).lower() or "element"

def element_describe(el: dict) -> str:
    """`button "Send"`; an unnamed element by its nearest named ancestor
    (`button in "Message actions"`). Untrusted app text, name capped at 80."""
    name = element_name(el)
    if name:
        return f"{element_role(el)} {quote(name[:80])}"
    ancestor = el.get("ancestor")
    if isinstance(ancestor, str) and ancestor.strip():
        return f"{element_role(el)} in {quote(ancestor.strip()[:80])}"
    return element_role(el)

def element_names(el: dict) -> list[str]:
    """Every name the element goes by, for the safety gate's name floor: all
    of title, label, placeholder, help and id (an icon button titled "🗑"
    may have id "delete-button"), and the nearest named ancestor when the
    element has no name of its own."""
    out = [v.strip() for k in NAME_KEYS if isinstance(v := el.get(k), str) and v.strip()]
    if not out and isinstance(a := el.get("ancestor"), str) and a.strip():
        out.append(a.strip())
    return out

def element_dialog(el: dict) -> str:
    """The title and text of the dialog, sheet or alert the element
    sits in (`Delete "Report 12"? This cannot be undone.`), or ""."""
    d = el.get("dialog")
    return d.strip() if isinstance(d, str) else ""


def press_number(rest: str) -> int | None:
    """The press/click branch of _element_line for a window-scoped host."""
    m = _ELEMENT.match(rest)
    if not m:
        return None
    n, tail = int(m.group(1)), m.group(2).strip()
    if not 1 <= n <= MAX_ELEMENT_ID or tail:
        return None
    return n
