"""Prompts on a schedule: what is begun when, what is waited for, and what is never done twice."""

import datetime as dt
import threading

import pytest
from starlette.testclient import TestClient
from test_control import settle
from test_sessions import control, home, listed  # noqa: F401

from touchstone import planned, serving
from touchstone.config import ConfigError
from touchstone.control import there
from touchstone.control.automations import Automations, Failure, Wanted
from touchstone.control.outbox import Outbox
from touchstone.control.routes import routes
from touchstone.control.sessions import Busy, Silent
from touchstone.gate import Gate

WANTED = {
    "name": "Morning round",
    "when": {"kind": "daily", "hour": 9},
    "machine": "here",
    "wish": {"text": "Look at what is open", "folder": "/code/project", "provider": "claude"},
}


class Somewhere:
    """A machine that says what it is told to say, and a clock that somebody else moves."""

    def __init__(self, path):
        self.path, self.now = path, dt.datetime(2027, 1, 1, 8, tzinfo=dt.UTC)
        self.begun, self.checked, self.notes = [], [], []
        self.holds, self.code, self.is_working, self.fails = "", 0, False, None
        self.start()

    def start(self):
        """The service, begun anew with what is on disk."""
        self.outbox = Outbox(self.path / "outbox.sqlite", self.send, lambda *_: self.holds)
        self.automations = Automations(
            self.path / "automations.sqlite",
            self,
            self.outbox,
            lambda *told: self.notes.append(told),
            lambda: self.now,
            lambda: dt.UTC,
        )

    def send(self, machine, wish, provider, session):
        if self.fails:
            raise self.fails
        self.begun.append(wish)
        return f"session-{len(self.begun)}"

    def works(self, machine, session):
        return self.is_working

    def check(self, machine, wish, command, patience):
        self.checked.append(command)
        if isinstance(self.code, Exception):
            raise self.code
        return {"code": self.code, "said": "no news"}

    def add(self, **more):
        return self.automations.add(Wanted.model_validate(WANTED | more))

    def work(self, **later):
        """What happens when so much time has passed."""
        self.now += dt.timedelta(**later)
        self.automations.work()
        settle(lambda: not self.automations._seen_to)

    @property
    def one(self):
        return self.automations.told()["automations"][0]

    @property
    def states(self):
        return [each["state"] for each in self.one["runs"]]


@pytest.fixture
def at(tmp_path):
    return Somewhere(tmp_path)


def test_it_begins_a_session_when_it_is_due_and_once(at):
    at.add()
    assert at.one["next"] == "2027-01-01T09:00:00.000+00:00"
    at.work(minutes=59)
    assert not at.begun
    at.work(minutes=1)
    at.work()
    at.work(seconds=30)
    assert [each.text for each in at.begun] == ["Look at what is open"]
    [run] = at.one["runs"]
    assert (run["state"], run["session"], run["provider"]) == ("begun", "session-1", "claude")
    assert run["due"] == "2027-01-01T09:00:00.000+00:00"
    assert at.one["next"] == "2027-01-02T09:00:00.000+00:00"
    at.work(days=1)
    assert len(at.begun) == 2
    assert [each[1] for each in at.notes] == ["session edits"] * 2


def test_two_that_look_at_once_claim_it_once(at):
    at.add()
    at.now += dt.timedelta(hours=2)
    both = [threading.Thread(target=at.automations.work) for _ in range(8)]
    for each in both:
        each.start()
    for each in both:
        each.join()
    settle(lambda: at.states == ["begun"])
    assert len(at.begun) == 1


def test_what_was_missed_is_caught_up_once(at):
    at.add(when={"kind": "hourly"})
    at.now += dt.timedelta(hours=9, minutes=10)
    at.start()
    at.work()
    at.work()
    assert len(at.begun) == 1 and at.states == ["begun"]
    assert at.one["runs"][0]["due"] == "2027-01-01T17:00:00.000+00:00"


def test_what_was_missed_long_ago_is_only_noted(at):
    at.add(when={"kind": "weekly", "day": 5, "hour": 9})
    at.start()
    at.work(days=2, hours=2)
    assert not at.begun and at.states == ["missed"]
    at.work(days=5)
    assert len(at.begun) == 1


def test_a_machine_that_is_away_is_waited_for_and_nothing_piles_up(at):
    at.add(when={"kind": "hourly"})
    at.holds = "this machine does not answer"
    at.work(hours=1)
    assert at.states == ["waiting"]
    assert at.one["runs"][0]["problem"] == "this machine does not answer"
    # Two more hours, and the service began anew.
    at.work(hours=1)
    at.start()
    at.work(hours=1)
    assert at.states == ["skipped", "waiting"] and at.one["runs"][0]["times"] == 2
    at.holds = ""
    at.outbox.work()
    assert at.states == ["skipped", "begun"] and len(at.begun) == 1


def test_what_may_have_begun_is_not_begun_again(at):
    at.add()
    at.fails = Silent("this machine does not answer")
    at.work(hours=1)
    at.fails = None
    at.work(minutes=5)
    assert at.states == ["unsure"] and not at.begun
    # And where the service ended while it handed it over.
    at.automations.run(at.one["id"])
    with at.automations._open() as db:
        db.execute("UPDATE runs SET state = 'handing' WHERE state = 'checking'")
    at.start()
    at.work()
    assert at.states == ["unsure", "unsure"] and not at.begun


def test_what_waited_and_failed_says_why(at):
    at.add()
    at.holds = "enough sessions work there"
    at.work(hours=1)
    at.holds, at.fails = "", ConfigError("a branch needs a scope here")
    at.outbox.work()
    assert at.states == ["failed"]
    assert at.one["runs"][0]["problem"] == "a branch needs a scope here"


def test_a_condition_says_whether_there_is_something_to_do(at):
    at.add(condition="test -n news", when={"kind": "hourly"})
    at.code = 1
    for _ in range(3):
        at.work(hours=1)
    [run] = at.one["runs"]
    assert (run["state"], run["problem"], run["times"]) == ("nothing", "no news", 3)
    assert at.checked == ["test -n news"] * 3 and not at.begun
    at.code = 0
    at.work(hours=1)
    assert at.states == ["begun", "nothing"]
    for broken in (127, None):
        at.code = broken
        at.work(hours=1)
        assert at.states[0] == "failed"
    # Its owner does not have to be asked.
    at.automations.run(at.one["id"])
    at.work()
    assert at.states[0] == "begun" and at.checked == ["test -n news"] * 6


def test_a_condition_is_asked_again_where_the_machine_is_away(at):
    at.add(condition="true")
    for away in (Silent("this machine does not answer"), Busy("not yet")):
        at.code = away
        at.automations._again.clear()
        at.work(hours=1)
        assert at.states == ["checking"] and at.one["runs"][0]["problem"] == str(away)
    at.work()
    assert len(at.checked) == 2, "not again at once"
    at.code = 0
    at.automations._again.clear()
    at.work()
    assert at.states == ["begun"]
    at.code = Silent("this machine does not answer")
    at.work(hours=23)
    at.automations._again.clear()
    at.work(hours=23, minutes=59)
    assert at.states[0] == "checking"
    at.automations.turn(at.one["id"], on=False)
    assert at.states == ["withdrawn", "begun"]


def test_it_waits_for_the_session_before(at):
    at.add(when={"kind": "hourly"})
    at.work(hours=1)
    at.is_working = True
    at.work(hours=1)
    assert at.states == ["skipped", "begun"]
    at.automations.run(at.one["id"])
    at.work()
    assert at.states == ["begun", "skipped", "begun"], "whoever taps means it"


def test_off_is_off_and_nothing_was_missed_meanwhile(at):
    id_ = at.add()
    at.holds = "away"
    at.work(hours=1)
    at.automations.turn(id_, on=False)
    assert at.states == ["withdrawn"] and not at.outbox.told() and at.one["next"] is None
    at.holds = ""
    at.work(hours=25)
    at.automations.turn(id_, on=True)
    at.work()
    assert not at.begun
    at.work(days=1)
    assert len(at.begun) == 1


def test_another_time_counts_from_now_and_other_words_change_no_time(at):
    id_ = at.add()
    at.now += dt.timedelta(hours=2)
    at.automations.change(id_, Wanted.model_validate(WANTED | {"name": "", "condition": "true"}))
    at.work()
    assert len(at.begun) == 1 and at.one["name"] == "Look at what is open"
    later = WANTED | {"when": {"kind": "daily", "hour": 7}}
    at.automations.change(id_, Wanted.model_validate(later))
    at.work()
    assert len(at.begun) == 1


def test_every_branch_has_another_name(at):
    work = {"type": "fix", "topic": "morning-round"}
    at.add(wish=WANTED["wish"] | {"apart": True, "work": work})
    at.work(hours=1)
    at.work(days=1)
    topics = [each.work.topic for each in at.begun]
    assert topics == ["morning-round-0101-0900", "morning-round-0102-0900"]


def test_one_that_is_removed_takes_what_waits_with_it(at):
    id_ = at.add()
    at.holds = "away"
    at.work(hours=1)
    at.automations.remove(id_)
    assert not at.automations.told()["automations"] and not at.outbox.told()
    with at.automations._open() as db:
        assert not db.execute("SELECT * FROM runs").fetchall()
    with pytest.raises(ConfigError, match="no such automation"):
        at.automations.run(id_)


def test_only_the_last_runs_are_kept(at):
    at.add(when={"kind": "hourly"})
    for _ in range(25):
        at.work(hours=1)
    assert len(at.states) == 20 and len(at.begun) == 25


def test_a_command_is_run_in_the_folder_and_ended_with_all_it_began(tmp_path, monkeypatch):
    monkeypatch.setattr(there, "HOME", tmp_path)
    folder = tmp_path / "code"
    folder.mkdir()
    assert there.check(str(folder), "", "pwd; exit 3", 5) == {"code": 3, "said": str(folder)}
    assert there.check(str(folder), "", "cat", 5) == {"code": 0, "said": ""}
    told = there.check(str(folder), "", "echo begun; (sleep 1; touch late) & sleep 30", 0.3)
    assert told == {"code": None, "said": "begun"}
    threading.Event().wait(1.2)
    assert not (folder / "late").exists()
    with pytest.raises(there.Refused):
        there.check("/etc", "", "true", 5)


@pytest.fixture
def client(control):  # noqa: F811
    gate = Gate((), local=True)
    more = (*routes(control, gate), *planned.routes(control, gate))
    app = serving.build(serving.Desk(()), gate, more)
    return TestClient(app, base_url="http://localhost")


def test_over_http_with_a_real_session(client, control, home):  # noqa: F811
    listed(client)
    wish = {"text": "hello", "folder": home.folder}
    sent = WANTED | {"wish": wish, "condition": "test -f news"}
    made = client.post("/v1/automations", json=sent)
    assert made.status_code == 201
    one = f"/v1/automations/{made.json()['id']}"

    def told():
        return client.get("/v1/automations").json()["automations"][0]

    def due(state):
        """It was to begin yesterday evening."""
        with control.automations._open() as db:
            db.execute("DELETE FROM runs")
            db.execute("UPDATE automations SET since = ?", ("2027-01-01T00:00:00+00:00",))
        control.automations._now = lambda: dt.datetime(2027, 1, 2, 9, tzinfo=dt.UTC)
        control.automations._wake.set()
        return settle(lambda: told()["runs"] and told()["runs"][0]["state"] == state)

    assert due("nothing")
    (home.at / "code" / "project" / "news").touch()
    assert due("begun")
    assert home.seen()[0]["stdin"] == "hello"
    made = told()["runs"][0]["session"]
    settle(lambda: made in [each["id"] for each in listed(client)["sessions"]])
    assert client.request("DELETE", f"{one}/on", json={}).status_code == 204
    assert not told()["is_on"]
    assert client.post(f"{one}/run", json={}).status_code == 202
    settle(lambda: len(home.seen()) == 2)
    assert client.put(one, json=sent | {"name": "Other"}).status_code == 204
    assert told()["name"] == "Other"
    for wrong in (
        {"machine": "nowhere"},
        {"when": {"kind": "cron", "cron": "* * * * *"}},
        {"wish": wish | {"files": ["x"]}},
        {"wish": {"text": "hello"}},
    ):
        assert client.post("/v1/automations", json=sent | wrong).status_code == 422
    wrong = sent | {"when": {"kind": "cron", "cron": "0 25 * * *"}}
    assert client.put(one, json=wrong).json() == {"problem": "the hour cannot be 25"}
    assert client.request("DELETE", one, json={}).status_code == 204
    assert client.get("/v1/automations").json()["automations"] == []


FAILS = {
    "when": {"kind": "failure", "most": 2},
    "wish": {"text": "Mend it", "repository": "x/y", "apart": True, "provider": "claude"}
    | {"work": {"type": "fix", "topic": "ci"}},
}


def failing(at, run=7, workflow="ci.yml", ended=None, **more):
    when = (ended or at.now).isoformat()
    return Failure(repository="x/y", run=run, workflow=workflow, ended=when, **more)


def test_a_failure_begins_a_session_once_with_what_is_known_of_it(at):
    found = []
    at.automations.failures = lambda repository: tuple(found)
    at.automations.brief = lambda repository, run, words: f"{words}: {repository} {run}"
    at.add(**FAILS)
    at.work(minutes=1)
    assert at.states == [] and at.one["next"] is None
    found.append(failing(at))
    at.work(minutes=1)
    at.work(minutes=1)
    assert at.states == ["begun"]
    assert at.begun[0].text == "Mend it: x/y 7" and at.begun[0].work.topic.startswith("ci-")
    [helper] = at.automations.helpers()
    assert (helper.repository, helper.run, helper.session) == ("x/y", 7, "session-1")
    assert helper.is_automatic


def test_what_failed_before_it_was_switched_on_is_for_its_owner(at):
    at.automations.failures = lambda _: (failing(at, ended=at.now - dt.timedelta(hours=1)),)
    at.add(**FAILS)
    at.work(minutes=1)
    assert at.states == []


def test_a_workflow_is_tried_twice_until_it_went_well_once(at):
    found = []
    at.automations.failures = lambda _: tuple(found)
    at.add(**FAILS | {"when": {"kind": "failure", "most": 20}})
    for run in (1, 2, 3):
        at.now += dt.timedelta(minutes=5)
        found.append(failing(at, run))
        at.work(minutes=1)
    assert at.states == ["skipped", "begun", "begun"]
    assert at.one["runs"][0]["problem"] == "it was tried 2 times already"
    at.now += dt.timedelta(minutes=5)
    passed = at.now.isoformat()
    at.now += dt.timedelta(minutes=5)
    found.append(failing(at, 4, passed=passed))
    at.work(minutes=1)
    assert at.states[0] == "begun"


def test_no_more_are_handled_in_a_day_than_its_owner_said(at):
    found = []
    at.automations.failures = lambda _: tuple(found)
    at.add(**FAILS)
    for run in (1, 2, 3, 4):
        at.now += dt.timedelta(seconds=1)
        found.append(failing(at, run, workflow=f"{run}.yml"))
        at.work(minutes=1)
    at.work(minutes=1)
    assert at.states == ["skipped", "skipped", "begun", "begun"], "and each is noted once"


def test_what_no_agent_can_help_with_is_only_noted(at):
    at.add(**FAILS)
    why = "only its owner can help"
    told = (failing(at, ended=at.now + dt.timedelta(seconds=1), hopeless=why),)
    at.automations.failures = lambda _: told
    at.work(minutes=1)
    assert at.states == ["skipped"] and at.one["runs"][0]["problem"] == why


def test_a_failure_waits_while_little_is_left_or_the_session_before_works(at):
    at.add(**FAILS)
    told = (failing(at, ended=at.now + dt.timedelta(seconds=1)),)
    at.automations.failures = lambda _: told
    at.automations.spent = lambda provider: f"{provider} has little left"
    at.work(minutes=1)
    assert at.states == ["checking"] and at.one["runs"][0]["problem"] == "claude has little left"
    at.automations.spent = lambda _: ""
    at.automations._again.clear()
    at.work(minutes=1)
    assert at.states == ["begun"]


def test_runs_of_before_are_kept_when_it_learns_of_failures(tmp_path):
    made = Somewhere(tmp_path)
    made.add()
    made.work(hours=2)
    with made.automations._open() as db:
        db.execute("ALTER TABLE runs DROP COLUMN cause")
        db.execute("ALTER TABLE runs DROP COLUMN workflow")
    made.start()
    assert made.states == ["begun"] and made.one["runs"][0]["cause"] == 0
