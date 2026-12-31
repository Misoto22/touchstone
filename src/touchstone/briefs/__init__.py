"""The instructions given to models, and how material is put into them."""

from __future__ import annotations

import hashlib
import secrets
from importlib.resources import files
from string import Template


def text(name: str) -> str:
    return files(__name__).joinpath(f"{name}.md").read_text(encoding="utf-8")


def fill(name: str, **values: str) -> str:
    return Template(text(name)).substitute(values)


def digest(name: str) -> str:
    """Names the exact wording a session was given, so runs can be compared."""
    return hashlib.sha256(text(name).encode()).hexdigest()[:12]


def quoted(label: str, material: str) -> str:
    """Untrusted text between markers it cannot contain, because it cannot know them."""
    marker = f"{label}-{secrets.token_hex(8)}"
    return f"<{marker}>\n{material}\n</{marker}>"
