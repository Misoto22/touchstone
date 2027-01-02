"""From an installed program to a phone that shows it: what is missing, step by step.

Every step first looks whether it is done, so it can be run again at any time. Whatever changes
the machine is asked for, and said in the words of the command that does it.
"""

import json
import shlex
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

import segno

from touchstone import lasting, service, tailnet
from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.control import hearing
from touchstone.control.settings import FILE, load
from touchstone.machine import adopted, log_for, settings_directory

PORT = 8642
_SERVICES = "https://github.com/Misoto22/touchstone#watching-from-a-phone"
#: Seconds a service may take until it answers.
_PATIENCE = 30
#: Two rows of a code in one of characters. White on black, whatever the terminal usually has.
_HALVES = {(0, 0): "█", (0, 1): "▀", (1, 0): "▄", (1, 1): " "}
_INK, _PLAIN = "\x1b[38;5;231;48;5;16m", "\x1b[0m"
State = Literal["ok", "done", "missing", "optional"]
_SIGNS: dict[State, str] = {"ok": "✓", "done": "✓", "missing": "✗", "optional": "-"}


@dataclass(frozen=True, slots=True)
class Step:
    name: str
    state: State
    says: str = ""


class Missing(Exception):
    """Nothing after this can work. It says what to do."""


@dataclass(frozen=True, slots=True)
class Person:
    """Who sits there. Without one, nothing is changed."""

    tell: Callable[[str], None]
    #: A question with its usual answer.
    ask: Callable[[str, str], str]
    may_change: bool

    def agrees(self, question: str) -> bool:
        return self.may_change and self.ask(f"{question} [Y/n]", "y").strip().lower() in (
            "y",
            "yes",
        )


def go_through(person: Person, *, port: int = PORT) -> int:
    """All steps in turn. Ends with the code that the phone scans."""
    try:
        for step in _steps(person, port):
            line = f"{_SIGNS[step.state]} {step.name}" + (f": {step.says}" if step.says else "")
            person.tell(line)
        address = tailnet.shared(port)
        _answers(address)
    except (Missing, ConfigError) as error:
        person.tell(f"✗ {error}\n\nThen run `touchstone setup` again: it goes on from there.")
        return 1
    person.tell(f"✓ Ready: {address}\n")
    person.tell(code(address))
    person.tell(
        "\nScan this with the camera of your phone, where the Touchstone app and Tailscale are"
        "\ninstalled, or type the address there. It works only on your own devices."
    )
    return 0


def link(address: str) -> str:
    """What opens the app with that address filled in."""
    return f"touchstone://connect?{urllib.parse.urlencode({'to': address})}"


def code(address: str) -> str:
    """The same for a camera, in the characters of a terminal."""
    lines = []
    rows = [list(row) for row in segno.make(link(address), error="l").matrix_iter(border=2)]
    for upper, lower in zip(rows[::2], [*rows[1::2], [0] * len(rows[0])], strict=False):
        pairs = zip(upper, lower, strict=True)
        lines.append(_INK + "".join(_HALVES[pair] for pair in pairs) + _PLAIN)
    return "\n".join(lines)


def _steps(person: Person, port: int) -> Iterator[Step]:
    yield _github()
    yield _models()
    yield _docker(person)
    net = _tailscale()
    yield Step("Tailscale", "ok", f"signed in as {net.login}")
    yield _control(person, net)
    yield _serving(person, net, port)
    yield _sharing(person, port)
    yield _agents(person)
    yield _restart()


def step(name: str, person: Person, port: int) -> Step:
    """One of them alone, by what it puts right."""
    if name == "docker":
        return _docker(person)
    if name == "agents":
        return _agents(person)
    if name == "sharing":
        return _sharing(person, port)
    return _serving(person, _tailscale(), port)


def _github() -> Step:
    if not shutil.which("gh"):
        raise Missing("GitHub: install `gh` from https://cli.github.com, then run `gh auth login`")
    if not _runs("gh", "auth", "status"):
        raise Missing("GitHub: run `gh auth login`")
    return Step("GitHub", "ok")


def _models() -> Step:
    """One is enough to read and begin sessions. Whether it is signed in, the app shows."""
    names = {"claude": "Claude Code", "codex": "Codex", "agy": "Antigravity", "grok": "Grok"}
    there = [name for program, name in names.items() if shutil.which(program)]
    if not there:
        return Step(
            "Models", "optional", "install `claude` or `codex` to work with sessions and agents"
        )
    return Step("Models", "ok", ", ".join(there))


def _docker(person: Person) -> Step:
    if not shutil.which("docker"):
        return Step("Docker", "optional", "not installed; only agents need it, to test changes")
    is_up = lasting.docker_runs()
    if is_up and lasting.docker_returns():
        return Step("Docker", "ok")
    command = shlex.join(lasting.COLIMA)
    if not lasting.has_colima():
        return Step("Docker", "optional", "has to start with this machine for agents to work")
    if not person.agrees(f"Start Docker now and with this machine, for the agents? ({command})"):
        return Step("Docker", "optional", f"`{command}` starts it with this machine")
    if not _runs(*lasting.COLIMA):
        return Step("Docker", "missing", f"`{command}` failed")
    return Step("Docker", "done", "starts with this machine")


def _tailscale() -> tailnet.Tailnet:
    if not tailnet.program():
        raise Missing(
            "Tailscale: install it from https://tailscale.com/download and sign in. On the phone"
            " too, with the same account"
        )
    net = tailnet.read()
    if not net.is_running or not net.login:
        raise Missing("Tailscale: open it, or run `tailscale up`, and sign in")
    if not net.has_certificate:
        raise Missing(
            "Tailscale: turn on MagicDNS and HTTPS certificates at"
            " https://login.tailscale.com/admin/dns"
        )
    return net


def _control(person: Person, net: tailnet.Tailnet) -> Step:
    """What the app may see and do on this machine and the others."""
    path = settings_directory() / FILE
    if path.exists():
        load()
        return Step("Machines", "ok", str(path))
    if not person.may_change:
        return Step("Machines", "missing", f"{path} is not written yet")
    person.tell("\nWhat may the app do? Everything is asked once and kept in machines.toml.")
    usual = next((each for each in ("~/code", "~/Developer", "~/src") if _folder(each)), "")
    code_ = person.ask("Folder with your projects", usual).strip()
    chosen = {
        "sessions": person.agrees(
            "Read and continue Claude Code and Codex sessions, with your rights?"
        ),
        "terminals": person.agrees("Open terminals on your machines from the app?"),
        "screens": bool(shutil.which("xcrun"))
        and person.agrees("See and use the screens of your Macs from the app?"),
        "simulators": bool(shutil.which("xcrun"))
        and person.agrees("Control the iOS simulators here?"),
        "cloudflare": bool(shutil.which("cf")) and person.agrees("Show your Cloudflare Workers?"),
        "app_store": bool(shutil.which("asc"))
        and person.agrees("Show your apps in App Store Connect?"),
    }
    others = []
    for peer in net.peers:
        if not peer.is_online or peer.system not in ("macOS", "linux"):
            continue
        if not person.agrees(f"Show {peer.name} ({peer.system}) too? It is asked over SSH."):
            continue
        if not _reaches(peer.name):
            person.tell(
                f"- {peer.name}: `ssh {peer.name}` does not work without a password; left out"
            )
            continue
        others.append(peer.name)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(settings(net.here.name, code_, chosen, others), encoding="utf-8")
    load()
    return Step("Machines", "done", f"written to {path}")


def settings(here: str, folder: str, chosen: dict[str, bool], others: list[str]) -> str:
    """The first machines.toml."""
    lines = [
        "# What the Touchstone app may see and control. Described in the README of Touchstone."
    ]
    if folder:
        lines.append(f"code = [{json.dumps(folder)}]")
    lines += [f"{name} = true" for name, is_on in chosen.items() if is_on]
    if speech := hearing.found():
        python, model = map(json.dumps, speech)
        lines += ["", "[dictation]", f"python = {python}", f"model = {model}"]
    for name, host in [(here, ""), *((each, each) for each in others)]:
        lines += ["", f"[machines.{_id(name)}]", f"name = {json.dumps(name)}"]
        lines += [f"host = {json.dumps(host)}"] if host else []
    return "\n".join(lines) + "\n"


def _serving(person: Person, net: tailnet.Tailnet, port: int) -> Step:
    if _listens(port):
        if service.installed("serve"):
            return _kept(person, "serve", "Service", "runs, and starts with this machine")
        return Step("Service", "ok", "runs, but stops when this machine restarts")
    owner = _said("gh", "api", "user", "--jq", ".login")
    arguments = ["serve", "--all", "--allow", net.login, "--port", str(port)]
    arguments += ["--actions", f"{owner}/*"] if owner else []
    shown = f"touchstone {shlex.join(arguments)}"
    if not person.agrees(f"\nKeep this running, also after a restart?\n  {shown}\n"):
        raise Missing(f"Service: keep this running in a terminal:\n  {shown}")
    service.install("serve", arguments, log_for("serve"))
    until = time.monotonic() + _PATIENCE
    while not _listens(port):
        if time.monotonic() > until:
            raise Missing(f"Service: it does not answer. Why is in {log_for('serve')}")
        time.sleep(0.5)
    return Step("Service", "done", "runs, and starts with this machine")


def _sharing(person: Person, port: int) -> Step:
    address = tailnet.shared(port)
    if address:
        return Step("Sharing", "ok", address)
    command = f"tailscale serve --bg {port}"
    if not person.agrees(f"Share it with your own devices, not with the internet? ({command})"):
        raise Missing(f"Sharing: run `{command}`")
    return Step("Sharing", "done", tailnet.share(port))


def _agents(person: Person) -> Step:
    projects = len(adopted())
    if not projects:
        return Step(
            "Agents", "optional", "`touchstone adopt owner/name` lets them work on a project"
        )
    if service.installed("watch"):
        return _kept(person, "watch", "Agents", f"at work on {projects} projects")
    if person.agrees(f"Let the agents work on {projects} projects, every 4 hours? It uses quota."):
        service.install("watch", ["watch", "--all", "--every", "4h"], log_for("watch"))
        return Step("Agents", "done", f"at work on {projects} projects")
    return Step("Agents", "optional", "`touchstone watch --all` starts them")


def _kept(person: Person, name: str, title: str, says: str) -> Step:
    """One that an older version installed is written anew, for the same arguments."""
    if service.is_current(name):
        return Step(title, "ok", says)
    if not person.agrees(f"{title}: let it come back by itself whenever it fails?"):
        return Step(title, "missing", "does not come back by itself when it fails")
    service.renew(name, log_for(name))
    return Step(title, "done", says)


def _restart() -> Step:
    if lasting.wants_password():
        return Step(
            "After a restart",
            "optional",
            "FileVault waits for your password at this Mac; until then nothing answers",
        )
    return Step("After a restart", "ok", "everything comes back by itself")


def _answers(address: str) -> None:
    """Ask as the phone will, through Tailscale, which says who asks."""
    problem = ""
    # The first answer waits for a certificate.
    for _ in range(6):
        try:
            with urllib.request.urlopen(f"{address}/v1/projects", timeout=20):
                return
        except urllib.error.HTTPError as error:
            if error.code in (401, 403):
                raise Missing(
                    f"Service: it does not know your login. Start it with --allow: see {_SERVICES}"
                ) from None
            problem = str(error)
        except OSError as error:
            problem = str(error)
        time.sleep(3)
    raise Missing(f"Sharing: {address} does not answer ({problem})")


def _listens(port: int) -> bool:
    """Whether Touchstone answers there. Something else on that port is said at once."""
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/v1/models", timeout=5) as answer:
            return "providers" in json.loads(answer.read())
    except urllib.error.HTTPError as error:
        # It does not say who it is to somebody without a login, except by this.
        if error.code == 401 and b"nobody says who asks" in error.read():
            return True
        raise Missing(f"Port {port} is used by something else: stop it, or use --port") from None
    except ValueError:
        raise Missing(f"Port {port} is used by something else: stop it, or use --port") from None
    except OSError:
        return False


def _reaches(host: str) -> bool:
    return _runs("ssh", "-oBatchMode=yes", "-oConnectTimeout=8", "--", host, "true")


def _runs(*argv: str) -> bool:
    return run(argv, cwd=Path.home(), timeout=30, env=environment("SSH_AUTH_SOCK")).ok


def _said(*argv: str) -> str:
    told = run(argv, cwd=Path.home(), timeout=30, env=environment())
    return told.stdout.strip() if told.ok else ""


def _folder(text: str) -> bool:
    return Path(text).expanduser().is_dir()


def _id(name: str) -> str:
    return "".join(each if each.isascii() and each.isalnum() else "-" for each in name.lower())


def at_the_terminal() -> Person:
    """Asks only where somebody can answer."""
    is_there = sys.stdin.isatty() and sys.stdout.isatty()

    def ask(question: str, usual: str) -> str:
        return (
            input(f"{question} " if question.endswith("]") else f"{question} ({usual}) ") or usual
        )

    return Person(tell=print, ask=ask, may_change=is_there)
