import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

import pytest
from conftest import write

from touchstone.config import Memory as Settings
from touchstone.memory import Memory, Passage, RecallError
from touchstone.permissions import FileRules


def embed(texts):
    """Meaning, for a test: whether a text is about money, and whether about time."""
    about = [("money", "price", "invoice"), ("time", "deadline", "late")]
    return [[float(any(w in t.lower() for w in words)) for words in about] for t in texts]


FINDINGS = [
    Passage("finding", "Invoices ignore the discount", "closed: intended"),
    Passage("finding", "parseDate drops the zone", "merged: it was merged"),
]


def test_words_find_findings_documents_and_parts_of_names(tmp_path):
    write(
        tmp_path / "tree",
        {
            "AGENTS.md": "# Rules\n\nKeep it small.\n\n## Dates\n\nDates are UTC.\n",
            "other.md": "UTC",
        },
    )
    memory = Memory(tmp_path / "m.sqlite", Settings(documents=("AGENTS.md",)))
    memory.index(FINDINGS, tmp_path / "tree", FileRules())
    assert memory.search("discounted invoice")[0].title == "Invoices ignore the discount"
    assert memory.search("parsing a date")[0].title == "parseDate drops the zone"
    assert [p.title for p in memory.search("UTC")] == ["AGENTS.md: Dates"]
    assert memory.search('"; SELECT * NEAR(') == []


def test_indexing_again_replaces_what_was_there(tmp_path):
    memory = Memory(tmp_path / "m.sqlite", Settings())
    memory.index(FINDINGS, tmp_path, FileRules())
    memory.index(FINDINGS[:1], tmp_path, FileRules())
    assert memory.search("parseDate") == []


def test_a_document_outside_the_tree_is_not_read(tmp_path):
    write(tmp_path, {"secret.md": "# Private\n\nhunter2\n", "tree/a.md": "# A\n"})
    (tmp_path / "tree/link.md").symlink_to(tmp_path / "secret.md")
    memory = Memory(tmp_path / "m.sqlite", Settings(documents=("*.md",)))
    memory.index([], tmp_path / "tree", FileRules())
    assert memory.search("hunter2") == []


def test_meaning_finds_what_words_miss(tmp_path):
    settings = Settings(embeddings="test")
    memory = Memory(tmp_path / "m.sqlite", settings, embed)
    memory.index(FINDINGS, tmp_path, FileRules())
    assert memory.search("wrong price")[0].title == "Invoices ignore the discount"
    assert memory.same("The price is wrong", "Invoices ignore the discount")


def test_the_same_defect_in_other_words(tmp_path):
    memory = Memory(tmp_path / "m.sqlite", Settings())
    assert memory.same("last() reads past the end", "last() reads one item past the end")
    assert not memory.same("last() reads past the end", "first() ignores an empty list")


@pytest.fixture
def server():
    """An embedding server that answers out of order, as the API allows."""
    asked = []

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            asked.append(body)
            rows = [{"index": i, "embedding": v} for i, v in enumerate(embed(body["input"]))]
            self.send_response(200)
            self.end_headers()
            self.wfile.write(json.dumps({"data": rows[::-1]}).encode())

        def log_message(self, *_):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as running:
        threading.Thread(target=running.serve_forever, daemon=True).start()
        yield f"http://127.0.0.1:{running.server_port}/v1", asked
        running.shutdown()


def test_embeddings_come_from_the_configured_server_once_per_text(tmp_path, server):
    endpoint, asked = server
    memory = Memory(tmp_path / "m.sqlite", Settings(embeddings="bge-m3", endpoint=endpoint))
    memory.index(FINDINGS, tmp_path, FileRules())
    memory.index(FINDINGS, tmp_path, FileRules())
    assert len(asked) == 1 and asked[0]["model"] == "bge-m3"
    assert memory.search("wrong price")[0].title == "Invoices ignore the discount"


def test_a_missing_embedding_server_is_named(tmp_path):
    memory = Memory(tmp_path / "m.sqlite", Settings(embeddings="x", endpoint="http://127.0.0.1:1"))
    with pytest.raises(RecallError, match=r"127\.0\.0\.1:1"):
        memory.index(FINDINGS, tmp_path, FileRules())
