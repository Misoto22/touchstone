"""Which changes a person has to look at before they are offered as ready."""

from __future__ import annotations

from fnmatch import fnmatchcase
from pathlib import PurePosixPath

from touchstone.records import Candidate, Finding, Proof, Review

#: Directories and files whose change can alter who may do what, or what is
#: stored, wherever in the repository they are.
SENSITIVE_DIRECTORIES = (".github", "migrations", "schema")
SENSITIVE_FILES = (
    ".env*",
    ".npmrc",
    ".pypirc",
    "*.key",
    "*.pem",
    "AGENTS.md",
    "CLAUDE.md",
    "credentials*",
    "touchstone.toml",
)


def concerns(
    finding: Finding,
    candidate: Candidate,
    proof: Proof,
    review: Review | None,
    protected: tuple[str, ...] = (),
) -> tuple[str, ...]:
    """Every reason to involve a person. None means the change is ready for merge review."""
    found = []
    if finding.risk != "low":
        found.append(f"the author rates its risk {finding.risk}")
    touched = [path for path in candidate.paths if _sensitive(path, protected)]
    if touched:
        found.append(f"it changes protected files: {', '.join(touched)}")
    if proof.outcome != "proven":
        found.append(f"it is not proven: {proof.detail}")
    if review is None:
        found.append("no review was completed")
    elif review.verdict == "reject":
        found.append(f"the reviewer rejected it: {review.reason}")
    return tuple(found)


def _sensitive(path: str, protected: tuple[str, ...]) -> bool:
    parts = PurePosixPath(path)
    return (
        any(part in SENSITIVE_DIRECTORIES for part in parts.parent.parts)
        or any(fnmatchcase(parts.name, pattern) for pattern in SENSITIVE_FILES)
        or any(
            path.startswith(pattern) if pattern.endswith("/") else fnmatchcase(path, pattern)
            for pattern in protected
        )
    )
