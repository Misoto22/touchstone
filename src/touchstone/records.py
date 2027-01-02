"""What one step hands to the next.

Every record is validated when it is read, whether it came from a model, a
checkpoint, or another machine. Unknown fields are refused: a field nobody reads
is a claim nobody checked.
"""

import hashlib
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]
Risk = Literal["low", "medium", "high"]


class Record(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")


class Task(Record):
    """Work that a person set: a request in their words, or a loop to run once."""

    id: Text
    loop: Text
    #: Empty for a loop, which knows what to look for.
    text: Annotated[str, StringConstraints(strip_whitespace=True, max_length=4000)] = ""
    by: Text
    created: Text


class Suspect(Record):
    """A place worth a closer look. Nobody has checked it yet."""

    title: Text
    paths: Annotated[tuple[Text, ...], Field(min_length=1)]
    reason: Text


class Finding(Record):
    """One defect, as its author describes it. Claims only: nothing here is evidence."""

    title: Text = Field(description="The defect in one line")
    summary: Text = Field(description="What was wrong and what the change does")
    rationale: Text = Field(
        description="Why it is a defect, what breaks if it stays, and how you know"
    )
    risk: Risk
    commit_subject: Annotated[Text, StringConstraints(max_length=72)] = Field(
        description="A Conventional Commit subject, such as 'fix: ...'"
    )
    tests: tuple[Text, ...] = Field(
        default=(), description="Test files that fail without the fix and pass with it"
    )

    answer: str = Field(
        default="",
        description="Only in a follow-up on a pull request: what you did about each point raised",
    )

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


class Review(Record):
    verdict: Literal["approve", "reject"]
    reason: Text = Field(description="One sentence naming the thing that decided it")
    #: Whether another version of the same change could be approved.
    fixable: bool = Field(
        default=False,
        description="On a rejection: could a corrected version of this same change be approved?",
    )


class Published(Record):
    number: int
    url: Text
    branch: Text
    head: Text
    draft: bool


class Pull(Record):
    """An open pull request that a run follows up on, and why."""

    number: int
    branch: Annotated[Text, StringConstraints(pattern=r"^touchstone/[0-9a-f]{12}$")]
    head: Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{40,64}$")]
    base: Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{40,64}$")]
    #: What is asked, in the words given to the author.
    request: Text
    #: Whether the checks were finished, so that `request` covers them.
    checked: bool
    #: The comments that `request` covers.
    seen: tuple[Text, ...] = ()


class Call(Record):
    """One use of a tool. Says what was touched, never what was in it."""

    tool: Text
    target: str = ""
    #: Seconds since the epoch.
    started: float
    seconds: float
    #: Why it was refused. Empty: it was carried out.
    refusal: str = ""
    #: For a file that was read: the first and last line seen, and how many there are.
    lines: tuple[int, int, int] | None = None

    @property
    def ok(self) -> bool:
        return not self.refusal
