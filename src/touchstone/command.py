"""Running other programs with a deadline and only the environment they need."""

import contextlib
import os
import signal
import subprocess
import threading
from collections.abc import Callable, Mapping, Sequence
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
        _kill(process)
        stdout, stderr = process.communicate()
        return Result(124, stdout, stderr, timed_out=True)
    return Result(process.returncode, stdout, stderr)


def follow(
    argv: Sequence[str],
    line: Callable[[str], bool],
    *,
    cwd: Path,
    timeout: float,
    env: Mapping[str, str],
    stdin: str = "",
) -> Result:
    """Run one program and hand over each line it prints, while it runs.

    `line` returns whether to go on. What the program prints is not kept, since
    the caller has already seen it.
    """
    try:
        process = subprocess.Popen(
            list(argv),
            cwd=cwd,
            env=dict(env),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            errors="replace",
            start_new_session=True,
        )
    except OSError as error:
        return Result(127, "", f"{argv[0]}: could not start ({error.strerror})")
    expired = threading.Event()

    def expire() -> None:
        expired.set()
        _kill(process)

    timer = threading.Timer(timeout, expire)
    timer.start()
    try:
        assert process.stdin is not None and process.stdout is not None
        try:
            process.stdin.write(stdin)
            process.stdin.close()
        except BrokenPipeError:
            pass  # It ended without reading; its exit code says why.
        for text in process.stdout:
            if not line(text):
                break
        else:
            process.wait()
    finally:
        timer.cancel()
        _kill(process)
        code = process.wait()
    return Result(124 if expired.is_set() else code, "", "", timed_out=expired.is_set())


def _kill(process: subprocess.Popen[str]) -> None:
    """End the program and everything it started, if any of it still runs."""
    with contextlib.suppress(ProcessLookupError, PermissionError):
        os.killpg(process.pid, signal.SIGKILL)
