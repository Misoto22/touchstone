"""Clean trees built from a commit and a patch.

A tree is a clone of its own with no remote, so nothing that runs in it can
reach the operator's branches or push. Git commands that decide something run
with a git directory the tree's occupant never had: an author session can write
to its own `.git`, and a filter or hook planted there would otherwise run as us.
"""

import os
import shutil
import tempfile
from collections.abc import Iterator, Mapping, Sequence
from contextlib import contextmanager
from pathlib import Path

from touchstone.command import Result, run
from touchstone.records import Candidate


class WorkspaceError(RuntimeError):
    """Git could not do what the run depends on."""


class Workspace:
    def __init__(self, repository: Path, branch: str, place: Path) -> None:
        """Trees are built under `place`, which a container has to be able to mount.

        Docker on a Mac often sees only the home directory, not the system's
        place for temporary files.
        """
        self._repository = repository
        self._branch = branch
        self._place = place
        place.mkdir(parents=True, exist_ok=True)

    @property
    def place(self) -> Path:
        return self._place

    def clear(self) -> None:
        """Remove trees that a killed run left behind. Only while no run is going on."""
        for left in self._place.glob("tree-*"):
            shutil.rmtree(left, ignore_errors=True)

    def fetch(self) -> str:
        """The commit the default branch points to on the remote, right now."""
        self._git("fetch", "--quiet", "origin", self._branch, timeout=300)
        return self._git("rev-parse", "FETCH_HEAD").stdout.strip()

    def seen(self) -> str:
        """The same commit as of the last fetch, without asking the remote."""
        reference = f"refs/remotes/origin/{self._branch}"
        return self._git("rev-parse", "--verify", "--quiet", reference).stdout.strip()

    def files(self, commit: str) -> dict[str, str]:
        """Every file of a commit, with a name for its exact content."""
        listed = self._git("ls-tree", "-r", "-z", commit).stdout
        entries = (entry.split("\t", 1) for entry in listed.split("\0") if entry)
        # Mode, kind and name. Only regular files: a link holds no code.
        parts = ((about.split(), path) for about, path in entries)
        return {path: name for (mode, _, name), path in parts if mode.startswith("100")}

    def recent(self, commit: str) -> tuple[str, ...]:
        """Files that changed in the latest commits, the latest first."""
        log = ("log", "-500", "--format=", "--name-only", "--no-renames", "-z", commit)
        return tuple(dict.fromkeys(name for name in self._git(*log).stdout.split("\0") if name))

    @contextmanager
    def tree(self, base: str, patch: str = "", *, only: Sequence[str] = ()) -> Iterator[Path]:
        """A fresh checkout of `base` with `patch` applied, gone afterwards.

        `only` limits the patch to files under those paths.
        """
        with tempfile.TemporaryDirectory(prefix="tree-", dir=self._place) as directory:
            root = Path(directory) / "tree"
            self._clone(root, base)
            if patch:
                include = [f"--include={pattern}" for path in only for pattern in _patterns(path)]
                self._git("apply", "--index", "--binary", *include, "-", cwd=root, stdin=patch)
            yield root

    def capture(self, tree: Path, base: str) -> Candidate | None:
        """Everything that differs from `base` in `tree`, or `None` if nothing does."""
        with tempfile.TemporaryDirectory(prefix="tree-", dir=self._place) as directory:
            clean = Path(directory) / "clean"
            self._clone(clean, base)
            git = (f"--git-dir={clean / '.git'}", f"--work-tree={tree}")
            self._git(*git, "add", "--all", cwd=tree)
            diff = ("diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-renames")
            names = self._git(*git, *diff, "--name-only", "-z", base, cwd=tree).stdout
            patch = self._git(*git, *diff, "--binary", "--no-color", base, cwd=tree).stdout
        paths = tuple(name for name in names.split("\0") if name)
        return Candidate(base=base, patch=patch, paths=paths) if paths else None

    def published(self, branch: str, head: str, base: str) -> Candidate | None:
        """The change on a remote branch, or `None` if that is no longer at `head`."""
        self._git("fetch", "--quiet", "origin", f"refs/heads/{branch}", timeout=300)
        if self._git("rev-parse", "FETCH_HEAD").stdout.strip() != head:
            return None
        with self.tree(head) as tree:
            return self.capture(tree, base)

    def commit(
        self,
        candidate: Candidate,
        *,
        branch: str,
        message: str,
        author: tuple[str, str],
        onto: str = "",
        push: bool = True,
    ) -> str | None:
        """Commit exactly the candidate and push it as `branch`. Returns the head.

        The branch must not exist yet, or be at `onto`, which becomes the
        parent. Otherwise somebody put work there, and the answer is `None`.
        The commit carries the date of its parent, so the same candidate always
        has the same head and a repeated push finds its own work.
        """
        remote = self._git("remote", "get-url", "origin").stdout.strip()
        parent = onto or candidate.base
        name, email = author
        with self.tree(candidate.base, candidate.patch) as root:
            identity = ("-c", f"user.name={name}", "-c", f"user.email={email}")
            date = self._git("log", "-1", "--format=%cI", parent, cwd=root).stdout.strip()
            dates = {"GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date}
            content = self._git("write-tree", cwd=root).stdout.strip()
            commit = ("commit-tree", content, "-p", parent, "-F", "-")
            made = self._git(*identity, *commit, cwd=root, stdin=message, extra=dates)
            head = made.stdout.strip()
            reference = f"refs/heads/{branch}"
            there = self._git("ls-remote", remote, reference, cwd=root, timeout=300).stdout
            tip = there.split("\t")[0].strip()
            if not push or tip == head:
                return head
            if tip != onto:
                return None
            # The lease holds the same condition at the moment of the push.
            lease = f"--force-with-lease={reference}:{onto}"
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
