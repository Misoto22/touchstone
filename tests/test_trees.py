"""Worktrees on a machine, and questions beside a session: real repositories, and real files."""

import os
import subprocess
import sys
import time
from pathlib import Path

import pytest
from conftest import git
from test_control import settle
from test_sessions import OLD, client, control, home, lines, listed

from touchstone.control import there

__all__ = ["client", "control", "home"]

AT = "/v1/control/machines/here/trees"


@pytest.fixture
def repo(home, tmp_path, monkeypatch):
    """A repository with a remote, and worktrees beside it in every state there is."""
    main = Path(home.folder)
    (main / ".gitignore").write_text(".env\nlogs/\nbuilt/\n")
    (main / "a.txt").write_text("a\n")
    git(main, "add", ".")
    git(main, "commit", "-qm", "files")
    git(tmp_path, "clone", "--quiet", "--bare", str(main), "remote.git")
    git(main, "remote", "add", "origin", str(tmp_path / "remote.git"))
    git(main, "fetch", "--quiet", "origin")
    git(main, "remote", "set-head", "origin", "main")
    return main


def tree(main, name):
    place = main.parent / ".worktrees" / "project" / name
    git(main, "worktree", "add", "--quiet", "--no-track", "-b", name, str(place), "origin/main")
    return place.resolve()


def commit(place, name, text):
    (place / name).write_text(text)
    git(place, "add", ".")
    git(place, "commit", "-qm", name)


def known(client, when=lambda told: told["at"]):
    """The worktrees by the names of their folders, as soon as they are like that."""
    found = {}

    def ask():
        found.update(client.get(AT).json())
        return when(found)

    settle(ask, 30)
    return {Path(each["folder"]).name: each for each in found["trees"]}


def test_each_worktree_says_what_would_be_lost_with_it(client, repo):
    whole, squashed, dirty, ahead, _ = (
        tree(repo, name) for name in ("whole", "squashed", "dirty", "ahead", "new")
    )
    commit(whole, "b.txt", "b\n")
    git(repo, "merge", "--quiet", "--no-ff", "-m", "merge", "whole")
    commit(squashed, "c.txt", "c\n")
    commit(squashed, "a.txt", "changed\n")
    git(repo, "merge", "--quiet", "--squash", "squashed")
    git(repo, "commit", "-qm", "all at once")
    commit(repo, "a.txt", "changed again\n")
    git(repo, "push", "--quiet", "origin", "main")
    (dirty / "left.txt").write_text("x")
    commit(ahead, "d.txt", "d\n")

    told = known(client, lambda told: told["at"] and all(e["size"] for e in told["trees"]))
    state = {name: (e["why"], e["is_merged"], e["is_new"]) for name, e in told.items()}
    assert state == {
        "project": ("main", False, False),
        "whole": ("", True, False),
        "squashed": ("", True, False),
        "dirty": ("files", False, True),
        "ahead": ("commits", False, False),
        "new": ("", False, True),
    }
    assert (told["dirty"]["files"], told["ahead"]["commits"]) == (1, 1)
    assert (told["whole"]["branch"], told["whole"]["base"]) == ("whole", "main")
    assert abs(told["new"]["made"] - time.time()) < 60
    assert told["project"]["session"] == OLD, "the session that worked there last"


def test_what_went_in_is_put_away_with_its_branch_and_the_rest_stays(client, control, repo):
    gone, pushed, dirty = (tree(repo, name) for name in ("gone", "pushed", "dirty"))
    commit(gone, "b.txt", "b\n")
    git(repo, "merge", "--quiet", "gone")
    commit(pushed, "c.txt", "c\n")
    git(pushed, "push", "--quiet", "origin", "pushed")
    (dirty / "left.txt").write_text("x")
    known(client)

    for folder in (dirty, repo.resolve(), repo.parent):
        assert client.post(f"{AT}/away", json={"folders": [str(folder)]}).status_code == 422
    answer = client.post(f"{AT}/away", json={"folders": [str(gone), str(pushed)]})
    assert answer.status_code == 202
    told = known(client, lambda told: len(told["trees"]) == 2)
    assert set(told) == {"project", "dirty"}
    assert not gone.exists() and not pushed.exists() and dirty.exists()
    branches = git(repo, "branch", "--format=%(refname:short)").split()
    assert set(branches) == {"main", "pushed", "dirty"}, "one that is not merged keeps its branch"


def test_work_that_began_since_it_was_listed_keeps_a_worktree(client, repo):
    late = tree(repo, "late")
    assert known(client)["late"]["why"] == ""
    (late / "fresh.txt").write_text("x")
    assert client.post(f"{AT}/away", json={"folders": [str(late)]}).status_code == 202
    told = known(client, lambda told: not any(e["is_leaving"] for e in told["trees"]))
    assert told["late"]["why"] == "files"
    assert (late / "fresh.txt").exists()


def test_a_program_that_is_open_in_it_keeps_a_worktree(client, repo):
    busy = tree(repo, "busy")
    with subprocess.Popen(["sleep", "60"], cwd=busy) as process:
        try:
            told = known(client)["busy"]
            assert (told["why"], told["by"]) == ("open", "sleep")
            [[tried, why]] = there.put_away([str(repo.parent)], [str(busy)])["kept"].items()
            assert (tried, why) == (str(busy), "open")
        finally:
            process.kill()


def test_only_the_room_a_folder_has_for_itself_is_counted(tmp_path):
    inside, store = tmp_path / "in", tmp_path / "store"
    for place in (inside / "deep", store):
        place.mkdir(parents=True)
    (inside / "own").write_bytes(bytes(8192))
    (store / "package").write_bytes(bytes(1_000_000))
    os.link(store / "package", inside / "deep" / "package")
    (inside / "link").symlink_to(store)
    assert 8192 <= there.taken(str(inside)) < 100_000
    os.link(inside / "own", inside / "deep" / "own")
    assert 8192 <= there.taken(str(inside)) < 100_000, "both names of it are in there"


def test_what_git_ignores_is_brought_into_a_new_worktree_where_the_repository_says_so(
    client, home, repo
):
    outside = home.at / "outside"
    outside.mkdir()
    (outside / "secret").write_text("x")
    (repo / ".worktreeinclude").write_text(".env\nlogs/*.txt\n!logs/no.txt\nuntold\nlink\na.txt\n")
    (repo / ".env").write_text("KEY=1")
    (repo / ".env").chmod(0o600)
    (repo / "untold").write_text("git does not ignore it")
    (repo / "logs").mkdir()
    for name in ("yes.txt", "no.txt", "other.md"):
        (repo / "logs" / name).write_text(name)
    (repo / "logs" / "link.txt").symlink_to(outside / "secret")
    git(repo, "add", ".worktreeinclude")
    git(repo, "commit", "-qm", "include")
    git(repo, "push", "--quiet", "origin", "HEAD:main")
    listed(client)
    wish = {"text": "x", "folder": str(repo), "provider": "claude", "apart": True}
    assert client.post("/v1/sessions/here", json=wish).status_code == 201
    made = Path(settle(home.seen)[-1]["cwd"])
    assert made.parent.parent.name == ".worktrees"
    assert ((made / ".env").read_text(), (made / ".env").stat().st_mode & 0o777) == ("KEY=1", 0o600)
    assert [each.name for each in (made / "logs").iterdir()] == ["yes.txt"]
    assert not (made / "untold").exists()


def test_nothing_is_copied_over_something_or_out_of_the_worktree(home, tmp_path):
    main, made, outside = Path(home.folder), tmp_path / "made", tmp_path / "outside"
    (main / ".gitignore").write_text("*.key\nconf/\n")
    (main / ".worktreeinclude").write_text("*.key\nconf/\n")
    (main / "conf").mkdir()
    (main / "conf" / "x").write_text("theirs")
    (main / "my.key").write_text("new")
    for place in (made, outside):
        place.mkdir()
    (made / "my.key").write_text("old")
    (made / "conf").symlink_to(outside)
    there.bring_ignored(main, made)
    assert (made / "my.key").read_text() == "old"
    assert list(outside.iterdir()) == []


def asked(home):
    """Two questions in a session, each with an answer."""
    folder = home.folder
    path = home.at / ".claude" / "projects" / "a" / f"{OLD}.jsonl"
    said = []
    for number, (who, text) in enumerate(
        [("user", "First?"), ("assistant", "One."), ("user", "Second?"), ("assistant", "Two.")]
    ):
        content = text if who == "user" else [{"type": "text", "text": text}]
        said.append(
            {"type": who, "uuid": f"u{number}", "cwd": folder, "entrypoint": "cli"}
            | {"message": {"content": content}}
        )
    lines(path, *said)
    quiet = time.time() - 3600
    os.utime(path, (quiet, quiet))


def after(argv, name):
    return argv[argv.index(name) + 1] if name in argv else None


def test_a_question_on_the_side_is_answered_in_a_copy_that_is_in_no_list(client, home):
    asked(home)
    listed(client)
    wish = {"text": "Why two?", "mode": "plan", "copy": True, "aside": True}
    answer = client.post(f"/v1/sessions/here/claude/{OLD}", json=wish)
    assert answer.status_code == 201
    made = answer.json()["id"]
    assert made != OLD
    [call] = settle(home.seen)
    assert (after(call["argv"], "--resume"), after(call["argv"], "--session-id")) == (OLD, made)
    assert "--fork-session" in call["argv"] and "--resume-session-at" not in call["argv"]
    assert after(call["argv"], "--permission-mode") == "plan"
    assert call["stdin"].startswith("Why two?") and "beside the session" in call["stdin"]

    at = f"/v1/sessions/here/claude/{made}"
    told = settle(lambda: (said := client.get(at).json())["session"] and said)
    assert told["items"][0]["text"] == "Why two?", "what it was told besides is not shown"
    assert told["session"]["is_archived"]
    # It is kept as soon as its owner wants it, and stays away for good where they do not.
    assert client.request("DELETE", f"{at}/archive", json={}).status_code == 204
    assert not client.get(at).json()["session"]["is_archived"]


def test_another_model_is_asked_as_if_nobody_had_answered(client, home):
    asked(home)
    listed(client)
    wish = {"mode": "plan", "copy": True, "aside": True, "again": True, "name": "other"}
    made = client.post(f"/v1/sessions/here/claude/{OLD}", json=wish)
    assert made.status_code == 201, made.text
    [call] = settle(home.seen)
    assert after(call["argv"], "--resume-session-at") == "u1"
    assert after(call["argv"], "--model") == "other"
    texts = [each["text"] for each in call["stdin"]]
    assert texts[0] == "Second?" and "beside the session" in texts[1]
    assert client.post(f"/v1/sessions/here/claude/{OLD}", json={"again": True}).status_code == 422


def test_the_first_question_is_asked_again_in_a_session_without_a_past(client, home):
    listed(client)
    wish = {"mode": "plan", "copy": True, "aside": True, "again": True}
    assert client.post(f"/v1/sessions/here/claude/{OLD}", json=wish).status_code == 201
    [call] = settle(home.seen)
    assert "--resume" not in call["argv"] and "--session-id" in call["argv"]
    assert "Mend the door" in call["stdin"][0]["text"]


def test_a_program_that_cannot_copy_a_session_is_told_of_it(client, home):
    asked(home)
    (home.bin / "codex").write_text(
        f"#!{sys.executable}\nimport sys, json\nfrom pathlib import Path\n"
        "if sys.argv[1] == 'login': sys.exit(0)\n"
        "Path(__file__).with_name('heard').write_text(sys.stdin.read())\n"
        "print(json.dumps({'type': 'thread.started', 'thread_id': '4' * 8 + '-4444-4444-8444-' + "
        "'4' * 12}))\n"
    )
    (home.bin / "codex").chmod(0o755)
    listed(client)
    wish = {"provider": "codex", "mode": "plan", "copy": True, "aside": True, "again": True}
    answer = client.post(f"/v1/sessions/here/claude/{OLD}", json=wish)
    assert answer.status_code == 201, answer.text
    heard = (home.bin / "heard").read_text()
    assert "One." in heard and "Two." not in heard, "it does not see what the first one answered"
    assert heard.index("First?") < heard.index("What the owner says now") < heard.index("Second?")
