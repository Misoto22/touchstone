"""The programs of the model providers on each machine: to install, to update, to sign in and out.

Whoever owns the login signs in, on the page of the provider, on their phone. The program on the
machine keeps what comes of it, as if it had been done there; nothing of it is kept or shown here.
"""

import re
import shlex
import threading
from collections.abc import Callable, Mapping
from typing import Annotated, Literal

from pydantic import StringConstraints

from touchstone import choices
from touchstone.config import ConfigError
from touchstone.control.jobs import Job, Jobs, Question, to_its_end
from touchstone.records import Record

Provider = Literal["claude", "codex", "gemini", "grok"]
Deed = Literal["install", "update", "sign_in", "sign_out"]
#: Seconds after which a page that nobody opened is given up. The codes on them last that long.
_PATIENCE = 900
_PATH = 'export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; '
_LOOKS = re.compile(r"\x1b\[[0-9;]*[A-Za-z]|\x1b\]8;[^\x07\x1b]*(?:\x07|\x1b\\)")
_URL = re.compile(r"https://\S+")
_CODE = re.compile(r"^\s*([A-Z0-9]{4}-[A-Z0-9]{4,6})\s*$")


class _Program(Record):
    name: str
    title: str
    #: The installer that the provider publishes, and the shell it is written for.
    installer: str
    shell: str
    update: str
    sign_in: str
    sign_out: str
    #: Hosts on which one signs in. A link to anywhere else is not handed on.
    pages: tuple[str, ...]
    #: What the page does with a code: it gives one back, or wants one that the program says.
    #: With `perhaps` it may want one, and is opened before that is known.
    code: Literal["given", "wanted", "perhaps"] = "given"


_PROGRAMS: dict[str, _Program] = {
    "claude": _Program(
        name="claude",
        title="Claude Code",
        installer="https://claude.ai/install.sh",
        shell="bash",
        update="claude update",
        sign_in="claude auth login",
        sign_out="claude auth logout",
        pages=("claude.ai", "claude.com", "platform.claude.com", "console.anthropic.com"),
    ),
    "codex": _Program(
        name="codex",
        title="Codex",
        installer="https://chatgpt.com/codex/install.sh",
        shell="env CODEX_NON_INTERACTIVE=true sh",
        # Homebrew keeps its own account of what it installed.
        update="if brew list --cask codex >/dev/null 2>&1; then brew upgrade --cask codex;"
        " else codex update; fi",
        sign_in="codex login --device-auth",
        sign_out="codex logout",
        pages=("auth.openai.com", "chatgpt.com"),
        code="wanted",
    ),
    "gemini": _Program(
        name="agy",
        title="Antigravity",
        installer="https://antigravity.google/cli/install.sh",
        shell="bash",
        update="agy update",
        sign_in="agy login --no-browser",
        sign_out="agy logout",
        pages=("accounts.google.com",),
    ),
    "grok": _Program(
        name="grok",
        title="Grok",
        installer="https://x.ai/cli/unified/install.sh",
        shell="bash",
        update="grok update",
        sign_in="grok login --device-auth",
        sign_out="grok logout",
        # The first is where it leads to, the second where its manual says that it does.
        pages=("cursor.com", "auth.x.ai"),
        code="perhaps",
    ),
}


class Wish(Record):
    deed: Deed
    #: Which Claude account, on the machine that Touchstone runs on.
    account: str = choices.USUAL


class Answer(Record):
    """The code from the page. It goes to the program and nowhere else."""

    text: Annotated[str, StringConstraints(strip_whitespace=True, pattern=r"^[!-~]{4,4000}$")]


class Programs:
    def __init__(
        self,
        shells: Mapping[str, Callable[[str], list[str]]],
        here: frozenset[str],
        jobs: Jobs,
    ) -> None:
        self._shells, self._here, self._jobs = shells, here, jobs
        #: Called with the provider and the machine when something may have changed there.
        self.changed: Callable[[str, str], None] = lambda provider, machine: None

    def do(self, machine: str, provider: str, wish: Wish) -> Job:
        if machine not in self._shells:
            raise ConfigError("there is no such machine")
        if provider not in _PROGRAMS:
            raise ConfigError("there is no such program")
        program = _PROGRAMS[provider]
        command = _PATH + self._command(program, provider, machine, wish)
        argv = self._shells[machine](to_its_end(command))

        def work(job: Job) -> bool:
            if wish.deed != "sign_in":
                ok = job.run(argv, ends_itself=True)
            else:
                ok = _signed_in(job, argv, program)
            if ok:
                job.detail = ""
            self.changed(provider, machine)
            return ok

        job = Job(wish.deed, program.title, f"{machine}/{provider}")
        begun = self._jobs.begin(job, work)
        if begun is None:
            raise ConfigError("something is being done to this program already")
        return begun

    def _command(self, program: _Program, provider: str, machine: str, wish: Wish) -> str:
        if wish.deed == "install":
            # Fetched whole first, or half a script could run.
            return (
                f"set -e; f=$(mktemp); trap 'rm -f \"$f\"' EXIT;"
                f' curl -fsSL --proto =https {program.installer} -o "$f";'
                f' {program.shell} "$f" </dev/null; command -v {program.name}'
            )
        if wish.deed == "update":
            return program.update
        before = ""
        if provider == "claude" and machine in self._here:
            homes = choices.homes()
            if wish.account not in homes:
                raise ConfigError("there is no such account")
            if folder := homes[wish.account]:
                before = f"mkdir -p -m 700 {shlex.quote(folder)}; export CLAUDE_CONFIG_DIR="
                before += f"{shlex.quote(folder)}; "
        # The page is for the phone, not for the screen of that machine.
        return before + "export BROWSER=true; " + getattr(program, wish.deed)


def _signed_in(job: Job, argv: list[str], program: _Program) -> bool:
    url = ""

    def line(text: str) -> None:
        nonlocal url
        if not url and (found := _URL.search(text)) and _host(found[0]) in program.pages:
            url = found[0]
            if program.code != "wanted":
                job.question = Question(url=url, wants_answer=program.code == "given")
        elif url and program.code != "given" and (code := _CODE.match(text)):
            job.question = Question(url=url, code=code[1])

    late = threading.Timer(_PATIENCE, job.stop)
    late.daemon = True
    late.start()
    try:
        return job.run(argv, ends_itself=True, line=line, seen=_harmless, clean=_plain)
    finally:
        late.cancel()


def _host(url: str) -> str:
    return url.removeprefix("https://").partition("/")[0].partition("?")[0].lower()


def _plain(text: str) -> str:
    return _LOOKS.sub("", text)


def _harmless(text: str) -> bool:
    """Whether a line may stay with the job. Links and codes are good for a login."""
    return not _URL.search(text) and not _CODE.match(text) and len(text) < 200
