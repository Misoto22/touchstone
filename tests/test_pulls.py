"""The pull request of a session: what is known of it, and what its owner has done with it."""

import json
import subprocess
import threading
import time
from types import SimpleNamespace

import pytest
from starlette.testclient import TestClient
from test_development import answer, pull
from test_sessions import OLD

from touchstone import pulling, pulls, serving
from touchstone.actions import Actions, Kept
from touchstone.control import there
from touchstone.control.routes import Control, routes
from touchstone.control.settings import Machine, Settings
from touchstone.development import QUERY, read
from touchstone.forge import ForgeError
from touchstone.gate import Gate

HEAD = "a" * 40
AT = "/v1/sessions/here/claude/s1/pull"


def run(name, status="COMPLETED", conclusion="SUCCESS", number=1):
    return {
        "__typename": "CheckRun",
        "databaseId": number,
        "name": name,
        "status": status,
        "conclusion": conclusion if status == "COMPLETED" else None,
        "startedAt": "2027-01-01T00:00:00Z",
        "completedAt": None,
        "detailsUrl": "https://github.com/x/y/runs/1",
        "checkSuite": {"workflowRun": {"workflow": {"name": "CI"}}},
    }


def one(*checks, rollup="FAILURE", **changes):
    contexts = {"state": rollup, "contexts": {"nodes": list(checks)}} if checks else None
    return {
        "number": 7,
        "title": "Keep the cart",
        "url": "https://github.com/x/y/pull/7",
        "state": "OPEN",
        "isDraft": False,
        "isCrossRepository": False,
        "baseRefName": "main",
        "headRefOid": HEAD,
        "mergeable": "MERGEABLE",
        "mergeStateStatus": "CLEAN",
        "reviewDecision": None,
        "reviewThreads": {"nodes": [{"isResolved": True}, {"isResolved": False}]},
        "commits": {"nodes": [{"commit": {"statusCheckRollup": contexts}}]},
    } | changes


def told(*found, **changes):
    return {
        "squashMergeAllowed": False,
        "mergeCommitAllowed": True,
        "rebaseMergeAllowed": True,
        "viewerPermission": "ADMIN",
        "defaultBranchRef": {"name": "main"},
        "pullRequests": {"nodes": list(found)},
    } | changes


def test_a_pull_request_is_told_with_its_checks_the_failed_ones_first():
    status = {"__typename": "StatusContext", "context": "deploy", "state": "PENDING"}
    status |= {"targetUrl": "javascript:alert(1)", "createdAt": "2027-01-01T00:00:00Z"}
    checks = (run("lint"), status, run("test", conclusion="FAILURE"), run("e2e", "QUEUED"))
    found = pulls.read(told(one(*checks)), "feat/cart").pull
    assert found and [(each.name, each.state) for each in found.runs or ()] == [
        ("test", "failed"),
        ("deploy", "running"),
        ("e2e", "queued"),
        ("lint", "passed"),
    ]
    assert (found.runs or ())[1].url is None, "only what a browser opens is passed on"
    assert (found.checks, found.unresolved, found.method) == ("failed", 1, "merge")


@pytest.mark.parametrize(
    "changes, repository, can",
    [
        ({}, {}, True),
        ({"mergeStateStatus": "UNSTABLE"}, {}, True),
        ({"mergeStateStatus": "BLOCKED"}, {}, False),
        ({"mergeStateStatus": "A_NEW_WORD"}, {}, False),
        ({"mergeable": "CONFLICTING"}, {}, False),
        ({"isDraft": True}, {}, False),
        ({"state": "MERGED"}, {}, False),
        ({}, {"viewerPermission": "READ"}, False),
        ({}, {"mergeCommitAllowed": False, "rebaseMergeAllowed": False}, False),
    ],
)
def test_it_can_be_merged_only_when_github_says_so(changes, repository, can):
    found = pulls.read(told(one(**changes), **repository), "feat/cart").pull
    assert found and found.can_merge == can


def test_the_open_one_of_ours_counts():
    merged, open_ = one(number=9, state="MERGED"), one(number=8)
    theirs = one(number=10, isCrossRepository=True)
    found = pulls.read(told(theirs, merged, open_), "feat/cart").pull
    assert found and found.number == 8
    assert pulls.read(told(theirs), "feat/cart").pull is None
    assert pulls.read(told(open_), "main").pull is None


class Hub:
    """Answers the two questions, and is merged into."""

    def __init__(self):
        self.pulls, self.asked, self.done = [], [], []
        over = pull("Older", "fix/sync") | {"number": 5, "state": "MERGED"}
        self.along = answer(
            open={"nodes": [pull("Keep the cart", "feat/cart", "PENDING")]}, over={"nodes": [over]}
        )
        self.refuses = False
        self.answers = threading.Event()
        self.answers.set()

    def query(self, text, variables):
        self.asked.append(variables.get("branch", "all"))
        self.answers.wait(5)
        return {"repository": self.along if text == QUERY else told(*self.pulls)}

    def log(self, check):
        return f"{check.name} says ~~~~ no"

    def merge(self, number, head):
        if self.refuses:
            raise ForgeError("not mergeable")
        self.done.append((number, head))


@pytest.fixture
def made(tmp_path, monkeypatch):
    hub, clock = Hub(), SimpleNamespace(now=1000.0)
    actions = Actions(query=hub.query, clock=lambda: clock.now)
    settings = Settings(sessions=True, machines={"here": Machine(name="Here")})
    control = Control(settings, tmp_path / "control.sqlite")
    base = {"provider": "claude", "title": "t", "updated": 1.0, "is_running": False}
    base |= {"project": "y", "repository": "X/y"}
    sessions = [
        base | {"id": "s1", "branch": "feat/cart"},
        base | {"id": "s3", "branch": "fix/sync"},
        base | {"id": "s4", "branch": "", "repository": ""},
    ]
    kept = control.sessions._kept["here", "list"]
    kept.told, kept.asked = {"sessions": sessions}, float("inf")
    control.sessions._kept["here", "around"].asked = float("inf")
    said = []
    monkeypatch.setattr(
        control.outbox, "put", lambda *given: said.append(given) or {"id": given[3]}
    )
    gate, desk = Gate((), local=True), serving.Desk((), actions=actions)
    more = [*routes(control, gate), *pulling.routes(desk, control, gate, lambda _: hub)]
    client = TestClient(serving.build(desk, gate, more), base_url="http://localhost")

    def settle():
        for each in list(actions._kept.values()):
            if each.asking:
                each.asking.result(5)

    def ask(at=AT):
        client.get(at)
        settle()
        return client.get(at).json()

    return SimpleNamespace(**locals())


def test_what_the_service_knows_is_told_before_github_is_asked_for_more(made):
    along = Kept(read("x/y", made.hub.along, made_at()), at="2027-01-01T00:00:00Z", due=9e9)
    made.actions._kept["x/y development"] = along
    made.hub.answers.clear()
    first = made.client.get(AT).json()
    assert (first["pull"]["number"], first["pull"]["checks"]) == (7, "running")
    assert first["pull"]["runs"] is None and not first["is_known"]
    found = {
        each["id"]: each["pull"] for each in made.client.get("/v1/sessions").json()["sessions"]
    }
    assert (found["s3"]["number"], found["s3"]["state"], found["s4"]) == (5, "merged", None)
    made.hub.answers.set()
    made.settle()
    assert made.hub.asked == ["feat/cart"], "a list asks nobody"


def made_at():
    import datetime as dt

    return dt.datetime(2027, 1, 1, tzinfo=dt.UTC)


def test_what_was_asked_for_one_session_is_shared_and_shows_in_the_list(made):
    made.hub.pulls = [one(run("test", conclusion="FAILURE"))]
    told_ = made.ask()
    assert told_["is_known"] and told_["pull"]["checks"] == "failed"
    made.ask()
    assert made.hub.asked == ["feat/cart"]
    first = made.client.get("/v1/sessions").json()["sessions"][0]
    assert first["pull"] == {
        "number": 7,
        "title": "Keep the cart",
        "url": "https://github.com/x/y/pull/7",
        "state": "open",
        "checks": "failed",
    }


def test_a_session_that_went_on_is_asked_about_again_soon(made):
    assert made.ask()["pull"] is None
    made.sessions[0]["updated"] = time.time() + 5
    made.hub.pulls = [one()]
    assert made.ask()["pull"] is None, "not at every word"
    made.clock.now += 11
    assert made.ask()["pull"]["number"] == 7


def test_a_session_without_a_branch_has_none(made):
    told_ = made.client.get("/v1/sessions/here/claude/s4/pull").json()
    assert told_["pull"] is None and not told_["is_known"] and not made.hub.asked


def post(made, what="", **body):
    return made.client.post(AT + what, json=body)


def test_the_agent_is_asked_to_open_one_and_to_mend_it(made):
    made.ask()
    assert post(made, mode="auto").status_code == 201
    machine, wish, provider, session = made.said.pop()
    assert (machine, provider, session, wish.mode) == ("here", "claude", "s1", "auto")
    assert "`feat/cart`" in wish.text

    checks = [run(f"test {n}", conclusion="FAILURE", number=n) for n in range(6)]
    made.hub.pulls = [one(*checks, mergeable="CONFLICTING")]
    made.actions.ask_again("X/y", "feat/cart")
    made.ask()
    assert post(made).json() == {"problem": "#7 is open already"}
    assert post(made, "/mend").status_code == 201
    text = made.said.pop()[1].text
    assert "`test 5`" in text and text.count("says ~~~ no") == 4 and "conflicts with `main`" in text
    rows = [(row["actor"], row["action"]) for row in made.control._audit.entries(9)]
    assert len(rows) == 2


def test_nothing_is_mended_that_is_well(made):
    made.hub.pulls = [one(run("test"), rollup="SUCCESS")]
    made.ask()
    assert post(made, "/mend").status_code == 422 and not made.said


def test_it_is_merged_once_as_the_owner_saw_it(made):
    made.hub.pulls = [one(run("test"), rollup="SUCCESS")]
    made.hub.answers.clear()
    assert post(made, "/merge", head=HEAD).status_code == 422, "nobody knows it yet"
    made.hub.answers.set()
    made.settle()
    made.ask()
    assert post(made, "/merge", head="b" * 40).status_code == 422 and not made.hub.done
    made.hub.refuses = True
    assert post(made, "/merge", head=HEAD).json() == {"problem": "not mergeable"}
    made.hub.refuses = False
    made.hub.pulls = [one(run("test"), rollup="SUCCESS")]
    made.ask()
    assert post(made, "/merge", head=HEAD).status_code == 204
    assert made.hub.done == [(7, HEAD)]
    made.hub.pulls = [one(state="MERGED")]
    assert made.ask()["pull"]["state"] == "merged"


@pytest.mark.parametrize(
    "address, repository",
    [
        ("git@github.com:x/y.git", "x/y"),
        ("https://somebody:secret@github.com/x/y", "x/y"),
        ("ssh://git@github.com:22/x/y.git", "x/y"),
        ("git@github-work:x/y.z.git", "x/y.z"),
        ("https://example.com/x/y.git", ""),
    ],
)
def test_where_a_session_works_is_read_from_its_folder(tmp_path, address, repository):
    def git(folder, *words):
        mine = ("-c", "user.name=a", "-c", "user.email=a@b")
        subprocess.run(["git", "-C", str(folder), *mine, *words], check=True, capture_output=True)

    main, tree = tmp_path / "y", tmp_path / "tree"
    main.mkdir()
    git(main, "init", "--initial-branch", "main")
    git(main, "commit", "-m", "x", "--allow-empty")
    git(main, "remote", "add", "origin", address)
    git(main, "worktree", "add", "-b", "feat/cart", str(tree))
    (tree / "src").mkdir()
    long_ago, now = 0, time.time()
    of = lambda *given: tuple(there.branched(*given).values())  # noqa: E731
    assert of(str(tree / "src"), "main", long_ago) == ("feat/cart", repository)
    assert of(str(main), "fix/sync", long_ago) == ("fix/sync", repository)
    assert of(str(main), "fix/sync", now) == ("main", repository)
    assert of(str(tmp_path / "gone"), "fix/sync", now)[0] == "fix/sync"


def test_a_record_says_on_which_branch_it_was(tmp_path):
    path = tmp_path / f"{OLD}.jsonl"
    said = [
        {"type": "user", "cwd": "/a", "gitBranch": b, "message": {"content": "x"}} for b in "ab"
    ]
    path.write_text("".join(json.dumps(each) + "\n" for each in said))
    assert there.about_claude(path, None)["branch"] == "b"
