"""Which changes a person has to look at before they are ready."""

from collections.abc import Callable

from touchstone.config import Limits
from touchstone.conversation import Conversation
from touchstone.permissions import FileRules
from touchstone.records import Candidate, Finding, Proof, Review

#: Seconds after the last news of a pull request before it is merged.
QUIET = 300


def concerns(
    finding: Finding,
    candidate: Candidate,
    proof: Proof,
    review: Review | None,
    files: FileRules,
    limits: Limits,
) -> tuple[str, ...]:
    """Every reason to involve a person. None means the change is ready for merge review."""
    found = []
    if finding.risk != "low":
        found.append(f"the author rates its risk {finding.risk}")
    touched = [path for path in candidate.paths if files.is_protected(path)]
    if touched:
        found.append(f"it changes protected files: {', '.join(touched)}")
    if len(candidate.paths) > limits.changed_files:
        found.append(f"it changes {len(candidate.paths)} files, over {limits.changed_files}")
    lines = changed_lines(candidate.patch)
    if lines > limits.changed_lines:
        found.append(f"it changes {lines} lines, over {limits.changed_lines}")
    if proof.outcome != "proven":
        found.append(f"it is not proven: {proof.detail}")
    if review is None:
        found.append("no review was completed")
    elif review.verdict == "reject":
        found.append(f"the reviewer rejected it: {review.reason}")
    return tuple(found)


def unfit(review: Review | None) -> str:
    """Why a change is thrown away where nobody is there to decide about it, or nothing."""
    if review is None:
        return "no review was completed"
    return f"the reviewer rejected it: {review.reason}" if review.verdict == "reject" else ""


def why_not_merge(
    talk: Conversation, email: str, standing: str, quiet: float, trusted: Callable[[str], bool]
) -> str:
    """Why a change that is ready may not be merged by itself now, or nothing.

    `standing` is GitHub's word on whether it can be merged: `clean` means that
    every rule of the repository is kept and every check has passed, and `behind`
    the same for a branch that lacks the latest commits. Where a rule forbids
    that, GitHub refuses the merge itself. `quiet` are the
    seconds since anything happened to it, in which a check might still have to begin.
    """
    if not talk.open or talk.draft or talk.foreign or talk.origin is None:
        return "it is not an open change of this program that is ready"
    if talk.committers != {email}:
        return "somebody else committed to it"
    if any(each.person and each.reply is None and trusted(each.author) for each in talk.comments):
        return "somebody who may decide commented, so the decision is theirs"
    if talk.running or talk.failing or not talk.passed:
        return "its checks have not all passed"
    if standing not in ("clean", "behind"):
        return f"GitHub calls it {standing or 'unknown'}"
    return "" if quiet >= QUIET else "its checks may still have to begin"


def changed_lines(patch: str) -> int:
    """Lines added and removed, without the two header lines of each file."""
    return sum(
        line.startswith(("+", "-")) and not line.startswith(("+++ ", "--- "))
        for line in patch.splitlines()
    )
