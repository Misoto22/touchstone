"""What people and checks said about a pull request, and which of it is new.

What was dealt with is kept in the replies on the pull request itself, so a
machine without history knows it too. Nothing here asks GitHub or a model.
"""

import json
import re
from collections.abc import Callable
from dataclasses import dataclass

from pydantic import ValidationError

from touchstone.records import Finding, Record

_FINDING = re.compile(r"<!-- touchstone-finding: (.+?) -->")
_REPLY = re.compile(r"<!-- touchstone-reply: (.+?) -->")
#: How much of one comment a model is shown.
_COMMENT = 2_000


class Origin(Record):
    """Where a pull request comes from, as its description keeps it."""

    loop: str
    finding: Finding


class Reply(Record):
    """What one follow-up dealt with, as its comment keeps it."""

    run: str
    #: The commit whose checks it looked at. Empty: they were still going on.
    head: str
    #: The comments it read.
    seen: tuple[str, ...] = ()


@dataclass(frozen=True, slots=True)
class Comment:
    id: str
    author: str
    body: str
    #: Written by an account of a person, not by an app.
    person: bool
    #: Written with the login that this program uses, which can be a person's own.
    own: bool
    #: The file and line it is about, if any.
    where: str = ""

    @property
    def reply(self) -> Reply | None:
        """What this comment deals with, if this program wrote it."""
        # Somebody else's copy of our mark must not pass for ours. An app's does:
        # a second job can publish under another login than the one that reads.
        found = _REPLY.search(self.body) if self.own or not self.person else None
        try:
            return Reply.model_validate_json(found.group(1)) if found else None
        except ValidationError:
            return None


@dataclass(frozen=True, slots=True)
class Check:
    name: str
    #: The number of the check run, where its log is found. A status has none.
    run: int | None = None


@dataclass(frozen=True, slots=True)
class Conversation:
    number: int
    url: str
    branch: str
    open: bool
    draft: bool
    #: Whether its branch lives in another repository.
    foreign: bool
    head: str
    #: The commit that the first commit of the branch builds on.
    base: str
    #: The mail addresses of everybody who committed to the branch.
    committers: frozenset[str]
    body: str
    comments: tuple[Comment, ...]
    #: Checks that failed on `head`, and not on the default branch as well.
    failing: tuple[Check, ...]
    #: Whether a check is still going on.
    running: bool
    #: Whether any check succeeded on `head`. Without one, nobody looked.
    passed: bool = False

    @property
    def origin(self) -> Origin | None:
        return origin(self.body)

    @property
    def replies(self) -> tuple[Reply, ...]:
        return tuple(reply for comment in self.comments if (reply := comment.reply))


@dataclass(frozen=True, slots=True)
class Update:
    """An open pull request of Dependabot."""

    number: int
    title: str
    url: str
    created: str
    #: It closes a known hole.
    is_pressing: bool


#: The accounts under which Dependabot commits.
_UPDATER = ("dependabot[bot]@users.noreply.github.com", "support@github.com")


def is_by_updater(talk: Conversation) -> bool:
    """Whether a pull request is of Dependabot alone."""
    return (
        talk.branch.startswith("dependabot/")
        and not talk.foreign
        and bool(talk.committers)
        and all(mail.endswith(_UPDATER) for mail in talk.committers)
    )


@dataclass(frozen=True, slots=True)
class News:
    """What nobody has dealt with yet."""

    comments: tuple[Comment, ...]
    checks: tuple[Check, ...]


def news(
    conversation: Conversation, email: str, limit: int, trusted: Callable[[str], bool]
) -> News | None:
    """What a follow-up has to deal with, or nothing.

    Only comments of trusted accounts count: anybody can comment on a public
    repository, and a follow-up spends quota and changes code.
    """
    talk = conversation
    if not talk.open or talk.foreign or talk.origin is None:
        return None
    # Once somebody else has committed to the branch, it is theirs.
    if talk.committers != {email} or len(talk.replies) >= limit:
        return None
    seen = {name for reply in talk.replies for name in reply.seen}
    comments = tuple(
        comment
        for comment in talk.comments
        if comment.person
        and comment.reply is None
        and comment.id not in seen
        and comment.body.strip()
        and trusted(comment.author)
    )
    looked_at = talk.head in {reply.head for reply in talk.replies}
    # All checks first: several failures often have one cause.
    checks = () if looked_at or talk.running else talk.failing
    return News(comments, checks) if comments or checks else None


def last_word(conversation: Conversation, trusted: Callable[[str], bool]) -> str:
    """The latest thing that somebody who may decide said, or nothing."""
    for comment in reversed(conversation.comments):
        says = comment.person and comment.reply is None and comment.body.strip()
        if says and trusted(comment.author):
            return " ".join(comment.body.split())[:300]
    return ""


def told(comment: Comment) -> str:
    """A comment as a model is shown it."""
    place = f" on {comment.where}" if comment.where else ""
    return f"{comment.author}{place}:\n{comment.body.strip()[:_COMMENT]}"


def origin(body: str) -> Origin | None:
    found = _FINDING.search(body)
    try:
        return Origin.model_validate_json(found.group(1)) if found else None
    except ValidationError:
        return None


def mark_origin(loop: str, finding: Finding) -> str:
    """Invisible in a pull request, for runs that know nothing else about it."""
    return f"<!-- touchstone-finding: {_hidden(Origin(loop=loop, finding=finding))} -->"


def mark_reply(reply: Reply) -> str:
    return f"<!-- touchstone-reply: {_hidden(reply)} -->"


def quiet(text: str) -> str:
    """Text by a model, in which an `@name` outside of code notifies nobody."""
    parts = text.split("`")
    parts[::2] = [re.sub(r"@(?=\w)", "@\u200b", part) for part in parts[::2]]
    return "`".join(parts)


def _hidden(record: Record) -> str:
    # `>` written as an escape, so that no text can end the comment early.
    return json.dumps(record.model_dump(mode="json")).replace(">", "\\u003e")
