"""The files of a session's folder and of a checkout: real repositories, links and permissions."""

import json
import os
from pathlib import Path
from urllib.parse import urlencode

import pytest
from conftest import git
from starlette.testclient import TestClient
from test_sessions import OLD, client, control, home, listed

from touchstone import serving
from touchstone.control import there_files
from touchstone.control.routes import Control, routes
from touchstone.control.settings import Machine, Settings
from touchstone.gate import FILE, Gate

__all__ = ["client", "control", "home"]

AT = "/v1/files/here"
OF = {"provider": "claude", "session": OLD}


@pytest.fixture
def repo(home, client):
    """A branch with a file of every kind that matters, and something outside of it."""
    main = Path(home.folder).resolve()
    (main / ".gitignore").write_text(".env\nbuilt/\n")
    for name, text in {"src/a.py": "a = 1\n", "src/deep/b.py": "b\n", "old.txt": "x\n"}.items():
        (main / name).parent.mkdir(parents=True, exist_ok=True)
        (main / name).write_text(text)
    git(main, "add", ".")
    git(main, "commit", "-qm", "files")
    git(main, "switch", "-qc", "feat/files")
    (main / "src/a.py").write_text("a = 2\n")
    (main / "old.txt").unlink()
    (main / "文档.md").write_text("# 你好\n")
    (main / ".env").write_text("TOKEN=made-up\n")
    (main / "built").mkdir()
    (main / "built/page.html").write_text("<script>alert(1)</script>")
    (home.at / "diary.txt").write_text("private\n")
    listed(client)
    return main


def ask(client, path, **more):
    return client.get(f"{AT}/content?" + urlencode(OF | {"path": path} | more))


def read(client, path, **more):
    answer = ask(client, path, **more)
    assert answer.status_code == 200, answer.text
    about, _, data = answer.content.partition(b"\n")
    return json.loads(about), data


def put(client, path, tag, data, kind=FILE, **more):
    at = f"{AT}/content?" + urlencode(OF | {"path": path, "tag": tag} | more)
    return client.put(at, content=data, headers={"Content-Type": kind})


def test_names_are_those_that_git_knows_and_what_is_new(client, repo):
    told = client.get(f"{AT}/names?" + urlencode(OF)).json()
    assert sorted(told["names"]) == [".gitignore", "src/a.py", "src/deep/b.py", "文档.md"]
    assert told["changed"] == {"src/a.py": "changed", "old.txt": "gone", "文档.md": "new"}
    assert (told["branch"], told["root"], told["is_cut"]) == ("feat/files", str(repo), False)
    # The same by the folder, as a project asks.
    folder = listed(client)["environments"][0]["folders"][0]["folder"]
    assert client.get(f"{AT}/names?" + urlencode({"folder": folder})).json()["names"]


@pytest.mark.parametrize(
    "asked",
    [{"folder": "/etc"}, {"folder": "~"}, {}, OF | {"folder": "/etc"}, OF | {"session": "../x"}],
)
def test_only_known_folders_are_opened(client, repo, asked):
    assert client.get(f"{AT}/names?" + urlencode(asked)).status_code == 422


def test_a_folder_without_git_is_looked_through(home, tmp_path):
    place = home.at / "papers"
    (place / "node_modules").mkdir(parents=True)
    (place / "node_modules/x.js").write_text("")
    (place / "a.txt").write_text("")
    there = there_files.walked(place)
    assert there == (["a.txt"], False)


def test_a_file_comes_as_bytes_that_nobody_shows_as_a_page(client, repo):
    answer = ask(client, "built/page.html")
    assert answer.headers["content-type"] == FILE
    assert "sandbox" in answer.headers["content-security-policy"]
    assert answer.headers["cache-control"] == "no-store"
    about, data = read(client, "文档.md")
    assert (about["path"], about["form"], about["is_writable"]) == ("文档.md", "text", True)
    assert data.decode() == "# 你好\n"
    # Who has it already is only told so.
    assert ask(client, "文档.md", tag=about["tag"]).status_code == 304


def test_a_path_is_found_as_an_agent_writes_it(client, repo):
    for path in ("src/a.py", "./src/a.py", str(repo / "src/a.py"), "a.py", "deep/b.py"):
        assert read(client, path)[0]["path"].endswith(path.rpartition("/")[2])
    (repo / "docs").mkdir()
    (repo / "docs/a.py").write_text("")
    assert read(client, "a.py")[0]["places"] == ["docs/a.py", "src/a.py"]
    assert ask(client, "nowhere.py").status_code == 422


def test_nothing_outside_of_the_folder_is_read_or_written(client, repo, home):
    (repo / "way").symlink_to(home.at / "diary.txt")
    (repo / "house").symlink_to(home.at)
    (repo / "inner").symlink_to(repo / ".git")
    for path in (
        "../../diary.txt",
        str(home.at / "diary.txt"),
        "~/diary.txt",
        "way",
        "house/diary.txt",
        ".git/config",
        ".GIT/config",
        "inner/config",
        "src",
        "src\0a",
        "",
    ):
        assert ask(client, path).status_code == 422, path
        assert put(client, path, "0" * 32, b"x").status_code == 422, path
    assert (home.at / "diary.txt").read_text() == "private\n"
    os.mkfifo(repo / "pipe")
    # It would wait for ever for somebody to write.
    assert ask(client, "pipe").status_code == 422


def test_what_often_holds_a_secret_is_only_named(client, repo, control):
    (repo / "plain.txt").symlink_to(repo / ".env")
    for path in (".env", "plain.txt"):
        about, data = read(client, path)
        assert about["is_held"] and data == b"" and about["tag"] == ""
        assert put(client, path, "", b"x").status_code == 422
    about, data = read(client, ".env", meant="1")
    assert data == b"TOKEN=made-up\n"
    assert put(client, ".env", about["tag"], b"TOKEN=other\n", meant="1").status_code == 200
    kept = control.sessions._kept.values()
    assert "made-up" not in json.dumps([each.told for each in kept])


def test_large_files_come_in_parts(client, repo, monkeypatch):
    data = os.urandom(there_files.WRITTEN + 10)
    (repo / "large.bin").write_bytes(data)
    about, got = read(client, "large.bin")
    assert (about["size"], about["form"], about["is_writable"]) == (len(data), "other", False)
    assert len(got) == there_files.PART
    while len(got) < len(data):
        more, part = read(client, "large.bin", start=len(got))
        assert more["tag"] == about["tag"]
        got += part
    assert got == data


def test_a_file_is_written_whole_and_keeps_its_mode(client, repo, control):
    place = repo / "src/a.py"
    place.chmod(0o755)
    about, _ = read(client, "src/a.py")
    answer = put(client, "src/a.py", about["tag"], b"a = 3\r\n")
    assert answer.status_code == 200
    assert place.read_bytes() == b"a = 3\r\n"
    assert place.stat().st_mode & 0o777 == 0o755
    assert read(client, "src/a.py")[0]["tag"] == answer.json()["tag"]
    assert not list(place.parent.glob(".touchstone-*"))
    last = dict(control._audit.entries(1)[0])
    assert last["action"] == "file written" and "a = 3" not in str(last)


def test_what_changed_meanwhile_is_not_written_over(client, repo):
    about, _ = read(client, "src/a.py")
    (repo / "src/a.py").write_text("a = 'agent'\n")
    answer = put(client, "src/a.py", about["tag"], b"a = 'owner'\n")
    assert answer.status_code == 409
    assert (repo / "src/a.py").read_text() == "a = 'agent'\n"
    # With the version that is there now, the owner has decided.
    assert answer.json()["tag"] == read(client, "src/a.py")[0]["tag"]
    assert put(client, "src/a.py", answer.json()["tag"], b"a = 'owner'\n").status_code == 200


def test_only_text_that_is_there_is_written_and_by_no_web_page(client, repo):
    (repo / "x.bin").write_bytes(b"\0\1")
    about, _ = read(client, "x.bin")
    assert put(client, "x.bin", about["tag"], b"text").status_code == 422
    text = read(client, "src/a.py")[0]["tag"]
    assert put(client, "src/a.py", text, b"a\0b").status_code == 422
    assert put(client, "new.py", "", b"x").status_code == 422
    assert put(client, "src/a.py", text, b"x", kind="text/plain").status_code == 415
    assert put(client, "src/a.py", text, b"x" * 4_000_001).status_code == 413
    (repo / "src/a.py").chmod(0o444)
    assert read(client, "src/a.py")[0]["is_writable"] is False


def test_files_are_for_who_may_see_sessions(repo, tmp_path):
    settings = Settings(sessions=False, machines={"here": Machine(name="Here")})
    shut = Control(settings, tmp_path / "shut.sqlite")
    for gate, expected in ((Gate((), local=True), 422), (Gate(("me@example.com",), False), 401)):
        app = serving.build(serving.Desk(()), gate, routes(shut, gate))
        asked = TestClient(app, base_url="http://localhost")
        assert asked.get(f"{AT}/names?" + urlencode(OF)).status_code == expected
        assert put(asked, "src/a.py", "", b"x").status_code == expected
