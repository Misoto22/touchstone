"""What one step hands to the next.

Every record is validated when it is read, whether it came from a model, a
checkpoint, or another machine. Unknown fields are refused: a field nobody reads
is a claim nobody checked.
"""

from __future__ import annotations

import hashlib
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]
Risk = Literal["low", "medium", "high"]


class Record(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")


class Nothing(Record):
    """The author looked and found nothing worth fixing. A normal result."""

    status: Literal["none"]
    summary: Text


class Finding(Record):
    """One defect, as its author describes it. Claims only: nothing here is evidence."""

    status: Literal["proposed"]
    title: Text
    summary: Text
    rationale: Text
    risk: Risk
    commit_subject: Annotated[Text, StringConstraints(max_length=72)]
    #: Test files that fail without the fix and pass with it.
    tests: tuple[Text, ...] = ()

    @property
    def id(self) -> str:
        """Stable across runs, so the same finding maps to the same branch."""
        return hashlib.sha256(self.title.casefold().encode()).hexdigest()[:12]


class Candidate(Record):
    """The fix as a patch against one commit.

    Steps exchange this rather than a directory. Each builds its own clean tree
    from it, so what was tested is byte for byte what is reviewed and published.
    """

    base: Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{40,64}$")]
    patch: Annotated[str, StringConstraints(min_length=1)]
    paths: Annotated[tuple[Text, ...], Field(min_length=1)]


class Proof(Record):
    """Whether the finding's own test tells the old code from the new.

    `refuted` means the claim was tested and is false. `unproven` means it was
    not tested, which stops nothing but always sends the change to a person.
    """

    outcome: Literal["proven", "refuted", "unproven"]
    detail: Text


class Checks(Record):
    passed: bool
    detail: Text


class Review(Record):
    verdict: Literal["approve", "reject"]
    reason: Text


class Published(Record):
    number: int
    url: Text
    branch: Text
    head: Text
    draft: bool
