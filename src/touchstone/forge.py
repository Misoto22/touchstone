"""Pull requests on GitHub, through the operator's signed-in `gh`."""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

from touchstone.command import run


class ForgeError(RuntimeError):
    """GitHub refused, or could not be asked."""


class GitHub:
    def __init__(self, repository: str) -> None:
        self._repository = repository

    def find(self, branch: str) -> dict[str, Any] | None:
        """The pull request from `branch`, in whatever state it is."""
        owner = self._repository.split("/")[0]
        found = self._api(f"pulls?state=all&head={owner}:{branch}")
        return found[0] if found else None

    def open(self, *, branch: str, base: str, title: str, body: str, draft: bool) -> dict[str, Any]:
        fields = {"head": branch, "base": base, "title": title, "body": body, "draft": draft}
        return self._api("pulls", method="POST", body=fields)

    def pull(self, number: int) -> dict[str, Any]:
        return self._api(f"pulls/{number}")

    def ready(self, number: int) -> None:
        self._gh("pr", "ready", str(number), "--repo", self._repository)

    def close(self, number: int) -> None:
        self._api(f"pulls/{number}", method="PATCH", body={"state": "closed"})

    def _api(self, path: str, *, method: str = "GET", body: dict[str, Any] | None = None) -> Any:
        send = ("--method", method, "--input", "-") if body is not None else ()
        text = json.dumps(body) if body is not None else ""
        answer = self._gh("api", f"repos/{self._repository}/{path}", *send, stdin=text)
        try:
            return json.loads(answer)
        except json.JSONDecodeError:
            raise ForgeError(f"GitHub's answer about {path} could not be read") from None

    def _gh(self, *arguments: str, stdin: str = "") -> str:
        # The one place that holds the publishing login, so it gets the whole
        # environment: `gh` has several ways to be signed in.
        result = run(["gh", *arguments], cwd=Path.cwd(), env=os.environ, stdin=stdin)
        if not result.ok:
            raise ForgeError(f"gh {arguments[0]} failed: {result.tail()}")
        return result.stdout
