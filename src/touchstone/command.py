"""Running other programs with a deadline and only the environment they need."""

from __future__ import annotations

import os
import signal
import subprocess
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path

#: What any program may see. Nothing here is a credential. `USER` and `LOGNAME`
#: are how the macOS keychain finds an account.
PLAIN = (
    "HOME",
    "LANG",
    "LC_ALL",
    "LC_CTYPE",
    "LOGNAME",
    "PATH",
    "SSL_CERT_DIR",
    "SSL_CERT_FILE",
    "TMPDIR",
    "TZ",
    "USER",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "NO_PROXY",
    "http_proxy",
    "https_proxy",
    "no_proxy",
)


@dataclass(frozen=True, slots=True)
class Result:
    code: int
    stdout: str
    stderr: str
    timed_out: bool = False

    @property
    def ok(self) -> bool:
        return self.code == 0 and not self.timed_out

    def tail(self, limit: int = 400) -> str:
        return (self.stderr.strip() or self.stdout.strip())[-limit:]


def environment(*names: str) -> dict[str, str]:
    """The plain environment plus the named variables, for one program."""
    return {name: os.environ[name] for name in (*PLAIN, *names) if os.environ.get(name)}


def run(
    argv: Sequence[str],
    *,
    cwd: Path,
    timeout: float = 120,
    env: Mapping[str, str] | None = None,
    stdin: str = "",
) -> Result:
    """Run one program to its end, or kill it and everything it started.

    Standard input is always supplied and closed, because an agent CLI that
    finds it open waits for more.
    """
    try:
        process = subprocess.Popen(
            list(argv),
            cwd=cwd,
            env=dict(environment() if env is None else env),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            errors="replace",
            start_new_session=True,
        )
    except OSError as error:
        return Result(127, "", f"{argv[0]}: could not start ({error.strerror})")
    try:
        stdout, stderr = process.communicate(stdin, timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        stdout, stderr = process.communicate()
        return Result(124, stdout, stderr, timed_out=True)
    return Result(process.returncode, stdout, stderr)
