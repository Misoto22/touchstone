"""The instructions given to models, and how material is put into a task."""

import hashlib
import secrets
from importlib.resources import files
from typing import Literal

from touchstone.config import Role

#: The author of a request works by other rules than that of a fix.
Brief = Role | Literal["task"]


def text(name: Brief) -> str:
    return files(__name__).joinpath(f"{name}.md").read_text(encoding="utf-8")


def digest(wording: str) -> str:
    """Names the exact wording a session was given, so runs can be compared."""
    return hashlib.sha256(wording.encode()).hexdigest()[:12]


def quoted(label: str, material: str) -> str:
    """Untrusted text between markers it cannot contain, because it cannot know them."""
    marker = f"{label}-{secrets.token_hex(8)}"
    return f"<{marker}>\n{material}\n</{marker}>"
