"""Work that takes minutes, such as a build or an update, and how far it is."""

import contextlib
import datetime as dt
import os
import secrets
import signal
import subprocess
import threading
from collections import deque
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from pathlib import Path

from touchstone.command import environment
from touchstone.records import Record

#: Finished ones that are remembered, and lines of each that are kept.
_KEPT, _LINES = 30, 60
_END = "touchstone-exit "


class Question(Record):
    """What a job waits for: that its owner opens a page, and mostly what the page then says."""

    url: str
    #: To be typed there.
    code: str = ""
    #: The page gives a code, which the job wants.
    wants_answer: bool = False


class Told(Record):
    """A job as the app shows it."""

    id: str
    kind: str
    title: str
    #: What it is about: a machine, or a simulator.
    target: str
    started: str
    finished: str | None
    #: Missing while it goes on.
    ok: bool | None
    #: From 0 to 1, where that can be told.
    share: float | None
    #: What it is at, or why it failed.
    detail: str
    lines: tuple[str, ...]
    #: What it waits for from its owner.
    question: Question | None = None


def to_its_end(command: str) -> str:
    """A command for a shell that says itself how it ended.

    Not every `ssh` hands the code back. And what reads from here goes on after the connection
    is gone, unless something there notices.
    """
    return f"{{ cat; kill 0; }} | {{ ( {command} ); printf '\\n{_END}%s\\n' $?; }}"


@dataclass(slots=True)
class Job:
    kind: str
    title: str
    target: str
    id: str = field(default_factory=lambda: secrets.token_hex(6))
    started: dt.datetime = field(default_factory=lambda: dt.datetime.now(dt.UTC))
    finished: dt.datetime | None = None
    ok: bool | None = None
    share: float | None = None
    detail: str = ""
    lines: deque[str] = field(default_factory=lambda: deque(maxlen=_LINES))
    is_stopped: bool = False
    question: Question | None = None
    _process: subprocess.Popen[str] | None = None

    def run(
        self,
        argv: Sequence[str],
        *,
        cwd: Path | None = None,
        env: Mapping[str, str] | None = None,
        line: Callable[[str], None] = lambda text: None,
        stdin: str = "",
        ends_itself: bool = False,
        seen: Callable[[str], bool] = lambda text: True,
        clean: Callable[[str], str] = lambda text: text,
    ) -> bool:
        """Run one program to its end, and hand over what it prints.

        `ends_itself`: its command is from `to_its_end`, and hears answers until then.
        `seen`: whether a line may be shown. `clean` takes away what is only for a terminal.
        """
        if self.is_stopped:
            return False
        try:
            process = subprocess.Popen(
                list(argv),
                cwd=cwd or Path.home(),
                env=dict(environment("DEVELOPER_DIR", "SSH_AUTH_SOCK") if env is None else env),
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                errors="replace",
                start_new_session=True,
            )
        except OSError as error:
            self.detail = f"{argv[0]}: {error.strerror}"
            return False
        self._process = process
        assert process.stdin is not None and process.stdout is not None
        with contextlib.suppress(BrokenPipeError):
            process.stdin.write(stdin)
            if not ends_itself:
                process.stdin.close()
        for text in process.stdout:
            if ends_itself and text.startswith(_END):
                with contextlib.suppress(BrokenPipeError):
                    process.stdin.close()
                process.wait()
                return text.removeprefix(_END).strip() == "0"
            if text := clean(text).rstrip():
                if seen(text):
                    self.lines.append(text[:300])
                line(text)
        # One that says its end and did not was cut off.
        return process.wait() == 0 and not ends_itself

    def answer(self, text: str) -> bool:
        """Hand over what the page said. It is kept nowhere."""
        process, asked = self._process, self.question
        if process is None or process.stdin is None or not (asked and asked.wants_answer):
            return False
        try:
            process.stdin.write(text + "\n")
            process.stdin.flush()
        except OSError, ValueError:
            return False
        self.question = None
        return True

    def stop(self) -> None:
        self.is_stopped = True
        if self._process is not None:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(self._process.pid, signal.SIGTERM)

    def told(self) -> Told:
        return Told(
            id=self.id,
            kind=self.kind,
            title=self.title,
            target=self.target,
            started=self.started.isoformat(timespec="milliseconds"),
            finished=self.finished and self.finished.isoformat(timespec="milliseconds"),
            ok=self.ok,
            share=self.share,
            detail=self.detail,
            question=self.question if self.ok is None else None,
            lines=tuple(self.lines.copy())[-12:],
        )


class Jobs:
    """What goes on and what ended lately. One at a time for each target."""

    def __init__(self) -> None:
        self._jobs: deque[Job] = deque()
        self._lock = threading.Lock()

    def begin(self, job: Job, work: Callable[[Job], bool]) -> Job | None:
        """Start it beside everything else. `None`: its target is busy."""
        with self._lock:
            if self.going(job.target):
                return None
            self._jobs.appendleft(job)
            while len(self._jobs) > _KEPT and self._jobs[-1].ok is not None:
                self._jobs.pop()

        def carry_out() -> None:
            ok = False
            try:
                ok = work(job)
            except Exception as error:
                job.detail = f"{type(error).__name__}: {error}"[:300]
                raise
            finally:
                if not ok and not job.detail:
                    job.detail = "stopped" if job.is_stopped else (job.lines or [""])[-1]
                job.finished, job.ok = dt.datetime.now(dt.UTC), ok

        threading.Thread(target=carry_out, daemon=True, name=f"{job.kind} {job.target}").start()
        return job

    def going(self, target: str) -> Job | None:
        return next((job for job in self._jobs if job.target == target and job.ok is None), None)

    def stop(self, id_: str) -> bool:
        job = next((job for job in tuple(self._jobs) if job.id == id_ and job.ok is None), None)
        if job:
            job.stop()
        return job is not None

    def answer(self, id_: str, text: str) -> bool:
        job = next((job for job in tuple(self._jobs) if job.id == id_ and job.ok is None), None)
        return job is not None and job.answer(text)

    def told(self) -> tuple[Told, ...]:
        return tuple(job.told() for job in tuple(self._jobs))
