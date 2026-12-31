"""The agent CLIs that do the thinking."""

from __future__ import annotations

from touchstone.config import Engine as Settings
from touchstone.engines.base import Engine
from touchstone.engines.claude import Claude
from touchstone.engines.codex import Codex


def build(settings: Settings) -> Engine:
    return Claude(settings) if settings.name == "claude" else Codex(settings)
