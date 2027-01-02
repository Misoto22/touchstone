"""What was made, kept on this computer: when and with what, and a small version of each.

ComfyUI forgets its past when it starts again, and a provider in the cloud takes its files away
after an hour. So every work is written down here. What a provider made is kept whole, and of what
lies on a machine of the owner only the small version, as the large one is there.
"""

import contextlib
import hashlib
import json
import shutil
import sqlite3
import tempfile
import threading
from collections.abc import Callable, Iterator
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

from touchstone.command import run
from touchstone.config import ConfigError
from touchstone.studios import sizes
from touchstone.studios.kinds import File, Work

#: Pixels of the longer side of a small one, and how many works a gallery holds.
SMALL, MOST = 720, 1000
_PATIENCE = 30
_SCHEMA = """
CREATE TABLE IF NOT EXISTS works (
    studio TEXT NOT NULL, id TEXT NOT NULL, state TEXT NOT NULL, at TEXT NOT NULL,
    finished TEXT, told TEXT NOT NULL, kept TEXT NOT NULL, PRIMARY KEY (studio, id)
);
CREATE INDEX IF NOT EXISTS works_by_end ON works (state, finished);
CREATE TABLE IF NOT EXISTS spent (
    provider TEXT NOT NULL, work TEXT PRIMARY KEY, at TEXT NOT NULL, dollars REAL NOT NULL
);
"""


class Shelf:
    def __init__(self, folder: Path) -> None:
        self._folder = folder
        folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        self._path = folder / "works.sqlite"
        # What was asked for is in there.
        self._path.touch(mode=0o600)
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=2, thread_name_prefix="shelf")
        #: Counts what changes the gallery, so that nobody reads it again without need.
        self._count = 0
        self._told: tuple[int, list[dict[str, Any]]] = (-1, [])
        with self._open() as db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript(_SCHEMA)

    def put(self, studio: str, *works: tuple[Work, Any]) -> None:
        """Each with what its maker needs to go on with it, which nobody else is told."""
        rows = [
            (
                *(studio, each.id, each.state, each.at or "", each.finished),
                *(each.model_dump_json(exclude={"progress", "look"}), json.dumps(kept)),
            )
            for each, kept in works
        ]
        with self._open() as db:
            db.executemany(
                "INSERT INTO works VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (studio, id) DO UPDATE "
                "SET state = excluded.state, finished = excluded.finished, told = excluded.told, "
                "kept = excluded.kept",
                rows,
            )
        self._count += 1

    def has(self, studio: str) -> set[str]:
        """The works of it that are finished and written down."""
        with self._open() as db:
            found = db.execute("SELECT id FROM works WHERE studio = ? AND finished > ''", (studio,))
            return {each["id"] for each in found}

    def of(self, studio: str, *states: str, most: int = MOST) -> list[tuple[Work, Any]]:
        marks = ", ".join("?" * len(states))
        with self._open() as db:
            rows = db.execute(
                f"SELECT told, kept FROM works WHERE studio = ? AND state IN ({marks}) "
                "ORDER BY coalesce(finished, at) DESC LIMIT ?",
                (studio, *states, most),
            )
            return [
                (Work.model_validate_json(each["told"]), json.loads(each["kept"])) for each in rows
            ]

    def find(self, studio: str, id_: str) -> tuple[Work, Any] | None:
        with self._open() as db:
            row = db.execute(
                "SELECT told, kept FROM works WHERE studio = ? AND id = ?", (studio, id_)
            ).fetchone()
        return (Work.model_validate_json(row["told"]), json.loads(row["kept"])) if row else None

    def made(self) -> list[dict[str, Any]]:
        """All that came out well, the last one first."""
        count = self._count
        if self._told[0] != count:
            with self._open() as db:
                rows = db.execute(
                    "SELECT studio, told FROM works WHERE state = 'done' "
                    "ORDER BY finished DESC LIMIT ?",
                    (MOST,),
                ).fetchall()
            found = [{"studio": each["studio"]} | json.loads(each["told"]) for each in rows]
            self._told = count, [each for each in found if each["files"]]
        return self._told[1]

    def spend(self, provider: str, work: str, at: str, dollars: float) -> None:
        with self._open() as db:
            db.execute(
                "INSERT OR REPLACE INTO spent VALUES (?, ?, ?, ?)", (provider, work, at, dollars)
            )

    def unspend(self, work: str) -> None:
        """It was not begun after all."""
        with self._open() as db:
            db.execute("DELETE FROM spent WHERE work = ?", (work,))

    def spent(self, provider: str, month: str) -> float:
        """Dollars in a month, as `2027-01`."""
        with self._open() as db:
            row = db.execute(
                "SELECT total(dollars) FROM spent WHERE provider = ? AND at LIKE ?",
                (provider, f"{month}%"),
            ).fetchone()
        return round(row[0], 4)

    def keep(self, studio: str, work: str, number: int, data: bytes) -> None:
        """A file as it was made."""
        _write(self._place(studio, work, number), data)

    def whole(self, studio: str, work: str, number: int) -> File | None:
        try:
            data = self._place(studio, work, number).read_bytes()
        except FileNotFoundError:
            return None
        return data, sizes.kind(data) or "application/octet-stream"

    def read(self, path: Path) -> File:
        """A file from elsewhere, as what it is."""
        data = path.read_bytes()
        return data, sizes.kind(data) or "application/octet-stream"

    def small(
        self, studio: str, work: str, number: int, read: Callable[[], File] | None = None
    ) -> File:
        """Made once. `read` gets the large one, where that is needed for it."""
        place = self._place(studio, work, number).with_suffix(".small")
        if not place.exists():
            found = self.whole(studio, work, number) or (read() if read else None)
            if found is None:
                raise ConfigError("there is no such picture")
            _write(place, smaller(*found))
        data = place.read_bytes()
        return data, sizes.kind(data) or "image/jpeg"

    def has_small(self, studio: str, work: str, number: int) -> bool:
        return self._place(studio, work, number).with_suffix(".small").exists()

    def later(self, work: Callable[[], Any]) -> None:
        """What nobody waits for."""
        self._pool.submit(_quietly, work)

    def _place(self, studio: str, work: str, number: int) -> Path:
        # Names that others gave lead nowhere.
        name = hashlib.sha256(f"{studio}\n{work}".encode()).hexdigest()[:32]
        return self._folder / name[:2] / f"{name}-{number}"

    @contextlib.contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        with self._lock:
            db = sqlite3.connect(self._path, timeout=10)
            db.row_factory = sqlite3.Row
            try:
                with db:
                    yield db
            finally:
                db.close()


def smaller(data: bytes, kind: str) -> bytes:
    """A JPEG of at most `SMALL` pixels. Where nothing here can make one, the picture as it is."""
    is_film = kind.startswith("video/") or kind == "image/gif"
    with tempfile.TemporaryDirectory(prefix="touchstone-") as name:
        folder = Path(name)
        source, target = folder / ("film.mp4" if is_film else "picture"), folder / "small.jpg"
        source.write_bytes(data)
        size = f"scale='min({SMALL},iw)':'min({SMALL},ih)':force_original_aspect_ratio=decrease"
        ways = [
            ["ffmpeg", "-v", "error", "-i", str(source), "-vf", size, "-frames:v", "1", str(target)]
        ]
        if not is_film:
            quality = ["-s", "format", "jpeg", "-s", "formatOptions", "72"]
            sips = ["/usr/bin/sips", "-Z", str(SMALL), *quality, str(source), "--out", str(target)]
            # It comes with macOS, and makes a small picture larger.
            ways = [sips, *ways] if max(sizes.size(data)) > SMALL else []
        for way in ways:
            if shutil.which(way[0], path=_PATH) is None:
                continue
            done = run(
                [shutil.which(way[0], path=_PATH) or "", *way[1:]], cwd=folder, timeout=_PATIENCE
            )
            if done.ok and target.exists():
                return target.read_bytes()
    if is_film:
        raise ConfigError("there is no picture of this film")
    return data


#: A service that was not started by a person has hardly any.
_PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"


def _write(place: Path, data: bytes) -> None:
    place.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    new = place.with_name(f"{place.name}.{threading.get_ident()}.new")
    new.write_bytes(data)
    new.chmod(0o600)
    new.replace(place)


def _quietly(work: Callable[[], Any]) -> None:
    # It is made when somebody asks for it, who then hears why not.
    with contextlib.suppress(ConfigError, OSError, ValueError, KeyError):
        work()
