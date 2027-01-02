"""What earlier runs learned, and what the project has written down.

Search works by words, and also by meaning when an embedding model is set. The
two rankings are merged by reciprocal rank, which needs no common scale.
"""

import json
import math
import re
import sqlite3
import urllib.request
from array import array
from collections.abc import Callable, Iterable, Iterator, Sequence
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

from touchstone.config import Memory as Settings
from touchstone.permissions import FileRules

Embed = Callable[[Sequence[str]], list[list[float]]]

_SCHEMA = """
CREATE VIRTUAL TABLE IF NOT EXISTS passages USING fts5(
    words, kind UNINDEXED, title UNINDEXED, body UNINDEXED, tokenize = 'porter unicode61'
);
CREATE TABLE IF NOT EXISTS vectors (model TEXT, text TEXT, vector BLOB, PRIMARY KEY (model, text));
"""
_PASSAGE = 1_500
_LARGEST = 200_000
#: The usual constant of reciprocal rank fusion. It keeps one first place from
#: outweighing agreement between both rankings.
_FUSION = 60
#: Shared words, or closeness in meaning, from which two titles name one defect.
_SAME_WORDS = 0.6
_SAME_MEANING = 0.85
_COMMON = frozenset(
    [
        "a",
        "an",
        "and",
        "are",
        "as",
        "at",
        "be",
        "by",
        "for",
        "from",
        "in",
        "into",
        "is",
        "it",
        "its",
        "not",
        "of",
        "on",
        "or",
        "the",
        "to",
        "with",
    ]
)


class RecallError(RuntimeError):
    """The server that computes embeddings did not."""


@dataclass(frozen=True, slots=True)
class Passage:
    kind: str
    title: str
    body: str


class Memory:
    def __init__(self, path: Path, settings: Settings, embed: Embed | None = None) -> None:
        self._path = path
        self._settings = settings
        self._embed = embed or (_embedder(settings) if settings.embeddings else None)

    def index(self, findings: Iterable[Passage], tree: Path, files: FileRules) -> int:
        """Replace what can be searched: every finding, and the documents that models may read."""
        passages = [*findings, *_documents(tree, self._settings.documents, files)]
        with self._open() as connection:
            connection.execute("DELETE FROM passages")
            connection.executemany(
                "INSERT INTO passages (words, kind, title, body) VALUES (?, ?, ?, ?)",
                [(_spread(f"{p.title} {p.body}"), p.kind, p.title, p.body) for p in passages],
            )
            self._vectors(connection, [_text(passage) for passage in passages])
        return len(passages)

    def search(self, query: str, limit: int = 6) -> list[Passage]:
        words = _words(query)
        if not words:
            return []
        with self._open() as connection:
            # Each word is quoted, so nothing in a query is read as FTS syntax.
            rows = connection.execute(
                "SELECT kind, title, body FROM passages WHERE passages MATCH ?"
                " ORDER BY bm25(passages) LIMIT 50",
                (" OR ".join(f'"{word}"' for word in words),),
            ).fetchall()
            rankings = [[Passage(*row) for row in rows]]
            if self._embed:
                everything = [
                    Passage(*row)
                    for row in connection.execute("SELECT kind, title, body FROM passages")
                ]
                near = self._vectors(connection, [query, *map(_text, everything)])
                close = {p: _cosine(near[0], v) for p, v in zip(everything, near[1:], strict=True)}
                rankings.append(sorted(close, key=close.__getitem__, reverse=True)[:50])
        return _fuse(rankings)[:limit]

    def check(self) -> str:
        """Why search by meaning does not work, or nothing."""
        try:
            if self._embed:
                self._embed(["test"])
        except RecallError as error:
            return str(error)
        return ""

    def same(self, one: str, other: str) -> bool:
        """Whether two titles describe one defect."""
        if self._embed:
            with self._open() as connection:
                first, second = self._vectors(connection, [one, other])
            if _cosine(first, second) >= _SAME_MEANING:
                return True
        a, b = set(_words(one)) - _COMMON, set(_words(other)) - _COMMON
        return bool(a and b) and len(a & b) / min(len(a), len(b)) >= _SAME_WORDS

    def _vectors(self, connection: sqlite3.Connection, texts: list[str]) -> list[list[float]]:
        """The vector of each text, computed once for each model."""
        if not self._embed:
            return []
        model = self._settings.embeddings
        known = {}
        for text in set(texts):
            row = connection.execute(
                "SELECT vector FROM vectors WHERE model = ? AND text = ?", (model, text)
            ).fetchone()
            if row:
                known[text] = list(array("f", row[0]))
        missing = [text for text in dict.fromkeys(texts) if text not in known]
        for text, vector in zip(missing, self._embed(missing) if missing else [], strict=True):
            known[text] = vector
            connection.execute(
                "INSERT OR REPLACE INTO vectors VALUES (?, ?, ?)",
                (model, text, array("f", vector).tobytes()),
            )
        return [known[text] for text in texts]

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        self._path.parent.mkdir(parents=True, exist_ok=True)
        connection = sqlite3.connect(self._path, timeout=30)
        try:
            connection.executescript(_SCHEMA)
            with connection:
                yield connection
        finally:
            connection.close()


def _documents(tree: Path, patterns: tuple[str, ...], files: FileRules) -> Iterator[Passage]:
    root = tree.resolve()
    seen = set()
    for pattern in patterns:
        for path in sorted(tree.glob(pattern)):
            real = path.resolve()
            if real in seen or not real.is_file() or not real.is_relative_to(root):
                continue
            seen.add(real)
            names = (path.relative_to(tree).as_posix(), real.relative_to(root).as_posix())
            if any(files.why_not_read(name) for name in names):
                continue
            if real.stat().st_size <= _LARGEST:
                text = real.read_text(encoding="utf-8", errors="replace")
                yield from _sections(path.relative_to(tree).as_posix(), text)


def _sections(name: str, text: str) -> Iterator[Passage]:
    """One passage for each heading, and further ones where a section is long."""
    for section in re.split(r"(?m)^(?=#{1,4} )", text):
        if not section.strip():
            continue
        heading = section.lstrip("# ").splitlines()[0].strip()
        for start in range(0, len(section), _PASSAGE):
            body = section[start : start + _PASSAGE].strip()
            if body:
                yield Passage("document", f"{name}: {heading}", body)


def _fuse(rankings: list[list[Passage]]) -> list[Passage]:
    score: dict[Passage, float] = {}
    for ranking in rankings:
        for place, passage in enumerate(ranking):
            score[passage] = score.get(passage, 0) + 1 / (_FUSION + place)
    return sorted(score, key=score.__getitem__, reverse=True)


def _text(passage: Passage) -> str:
    return f"{passage.title}\n{passage.body}"


def _spread(text: str) -> str:
    """`readFile` also as `read File`, so code names are found by their parts."""
    return text + " " + " ".join(re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|\d+", text))


def _words(text: str) -> list[str]:
    return list(dict.fromkeys(re.findall(r"[^\W_]+", _spread(text).casefold())))


def _cosine(a: list[float], b: list[float]) -> float:
    size = math.hypot(*a) * math.hypot(*b)
    return sum(x * y for x, y in zip(a, b, strict=True)) / size if size else 0.0


def _embedder(settings: Settings) -> Embed:
    """Asks the configured server. By default nothing leaves the machine for this."""

    def embed(texts: Sequence[str]) -> list[list[float]]:
        body = json.dumps({"model": settings.embeddings, "input": list(texts)}).encode()
        request = urllib.request.Request(
            settings.endpoint.rstrip("/") + "/embeddings",
            data=body,
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=120) as answer:
                rows = json.load(answer)["data"]
            vectors = [row["embedding"] for row in sorted(rows, key=lambda row: row["index"])]
        except (OSError, ValueError, KeyError, TypeError) as error:
            name = type(error).__name__
            raise RecallError(f"no embeddings from {settings.endpoint} ({name})") from None
        if len(vectors) != len(texts):
            raise RecallError(f"{settings.endpoint} answered for some of the texts only")
        return vectors

    return embed
