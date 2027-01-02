"""A new repository at GitHub, made on its owner's word and never by an agent."""

import re
from typing import Annotated

from pydantic import Field, StringConstraints

from touchstone.config import ConfigError
from touchstone.forge import gh
from touchstone.records import Record

_MADE = re.compile(r"https://github\.com/([\w.-]+/[\w.-]+)")


class NewProject(Record):
    #: As GitHub takes it. A name may not look like an option of `gh`.
    name: Annotated[str, StringConstraints(pattern=r"^[A-Za-z0-9_][\w.-]{0,99}$")]
    #: Empty: whoever is signed in there.
    owner: Annotated[str, StringConstraints(pattern=r"^([A-Za-z0-9][A-Za-z0-9-]{0,38})?$")] = ""
    description: Annotated[str, StringConstraints(strip_whitespace=True, max_length=350)] = ""
    #: Seen by everybody only where its owner says so.
    is_private: bool = Field(default=True)


def found(new: NewProject) -> str:
    """Make it, with a first commit, so that work can branch off at once. Returns `owner/name`."""
    told = gh(
        "repo",
        "create",
        f"{new.owner}/{new.name}" if new.owner else new.name,
        "--private" if new.is_private else "--public",
        "--add-readme",
        *(("--description", new.description) if new.description else ()),
    )
    if not told.ok:
        raise ConfigError(f"GitHub did not make it: {told.tail()}")
    made = _MADE.search(told.stdout)
    if not made:
        raise ConfigError("GitHub did not say where it is")
    return made[1].removesuffix(".git")
