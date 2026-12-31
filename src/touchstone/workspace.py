"""Clean trees built from a commit and a patch.

A tree is a clone of its own with no remote, so nothing that runs in it can
reach the operator's branches or push. Git commands that decide something run
with a git directory the tree's occupant never had: an author session can write
to its own `.git`, and a filter or hook planted there would otherwise run as us.
"""

from __future__ import annotations

import os
import tempfile
from collections.abc import Iterator, Mapping, Sequence
from contextlib import contextmanager
from pathlib import Path

from touchstone.command import Result, run
from touchstone.records import Candidate


class WorkspaceError(RuntimeError):
    """Git could not do what the run depends on."""


class Workspace:
    def __init__(self, repository: Path, branch: str) -> None:
        self._repository = repository
        self._branch = branch

    def fetch(self) -> str:
        """The commit the default branch points to on the remote, right now."""
        self._git("fetch", "--quiet", "origin", self._branch, timeout=300)
        return self._git("rev-parse", "FETCH_HEAD").stdout.strip()

    @contextmanager
    def tree(self, base: str, patch: str = "", *, only: Sequence[str] = ()) -> Iterator[Path]:
        """A fresh checkout of `base` with `patch` applied, gone afterwards.

        `only` limits the patch to files under those paths.
        """
        with tempfile.TemporaryDirectory(prefix="touchstone-") as directory:
            root = Path(directory) / "tree"
            self._clone(root, base)
            if patch:
                include = [f"--include={pattern}" for path in only for pattern in _patterns(path)]
                self._git("apply", "--index", "--binary", *include, "-", cwd=root, stdin=patch)
            yield root

    def capture(self, tree: Path, base: str) -> Candidate | None:
        """Everything that differs from `base` in `tree`, or `None` if nothing does."""
        with tempfile.TemporaryDirectory(prefix="touchstone-") as directory:
            clean = Path(directory) / "clean"
            self._clone(clean, base)
            git = (f"--git-dir={clean / '.git'}", f"--work-tree={tree}")
            self._git(*git, "add", "--all", cwd=tree)
            diff = ("diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-renames")
            names = self._git(*git, *diff, "--name-only", "-z", base, cwd=tree).stdout
            patch = self._git(*git, *diff, "--binary", "--no-color", base, cwd=tree).stdout
        paths = tuple(name for name in names.split("\0") if name)
        return Candidate(base=base, patch=patch, paths=paths) if paths else None

    def commit(
        self,
        candidate: Candidate,
        *,
        branch: str,
        message: str,
        author: tuple[str, str],
        push: bool = True,
    ) -> str:
        """Commit exactly the candidate and push it as `branch`. Returns the head.

        The commit carries the date of its base, so the same candidate always
        has the same head and a repeated push finds its own work.
        """
        remote = self._git("remote", "get-url", "origin").stdout.strip()
        name, email = author
        with self.tree(candidate.base, candidate.patch) as root:
            identity = ("-c", f"user.name={name}", "-c", f"user.email={email}")
            date = self._git("log", "-1", "--format=%cI", cwd=root).stdout.strip()
            dates = {"GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date}
            commit = ("commit", "--quiet", "--file=-")
            self._git(*identity, *commit, cwd=root, stdin=message, extra=dates)
            head = self._git("rev-parse", "HEAD", cwd=root).stdout.strip()
            reference = f"refs/heads/{branch}"
            there = self._git("ls-remote", remote, reference, cwd=root, timeout=300).stdout
            if not push or there.split("\t")[0] == head:
                return head
            # A lease on nothing: the branch must not exist yet. Another run or
            # a person may have put work there.
            lease = f"--force-with-lease={reference}:"
            target = f"{head}:{reference}"
            self._git("push", "--quiet", lease, remote, target, cwd=root, timeout=300)
        return head

    def _clone(self, target: Path, base: str) -> None:
        source = str(self._repository)
        self._git("clone", "--quiet", "--shared", "--no-checkout", source, str(target), timeout=300)
        self._git("remote", "remove", "origin", cwd=target)
        self._git("checkout", "--quiet", "--detach", base, cwd=target)

    def _git(
        self,
        *arguments: str,
        cwd: Path | None = None,
        stdin: str = "",
        timeout: float = 120,
        extra: Mapping[str, str] | None = None,
    ) -> Result:
        # Hooks and signing belong to the operator's own commits; a signing
        # prompt would wait for a person who is not there.
        quiet = ("-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false")
        # Git reaches the remote with the operator's own login. Its location
        # variables are dropped: they would point every command at one place.
        env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_DIR")}
        for name in ("GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY"):
            env.pop(name, None)
        result = run(
            ["git", *quiet, *arguments],
            cwd=cwd or self._repository,
            stdin=stdin,
            timeout=timeout,
            env=env | dict(extra or {}),
        )
        if not result.ok:
            verb = next((word for word in arguments if not word.startswith("-")), "git")
            raise WorkspaceError(f"git {verb} failed: {result.tail()}")
        return result


def under(path: str, roots: Sequence[str]) -> bool:
    """Whether `path` is one of `roots` or inside one."""
    return any(
        path == root.rstrip("/") or path.startswith(root.rstrip("/") + "/") for root in roots
    )


def _patterns(path: str) -> tuple[str, str]:
    """The path itself and everything inside it. `*` crosses directories here."""
    return path.rstrip("/"), path.rstrip("/") + "/*"
