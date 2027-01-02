"""The cases mean what they claim, and the measuring counts correctly."""

import sys

import pytest
from conftest import Model, verdict, write

from touchstone import cli
from touchstone.command import run
from touchstone.config import Models
from touchstone.engines import Session
from touchstone.evaluation import measure
from touchstone.evaluation.cases import CaseError, parse_review, repair_cases, review_cases

REPAIRS = repair_cases()


def suite(root, *names):
    return run([sys.executable, "run_tests.py", *names], cwd=root)


def place(root, files):
    files = {name: text.removeprefix("\n") for name, text in files.items()}
    write(root, {**files, "run_tests.py": measure._RUNNER, "tests/__init__.py": ""})


@pytest.mark.parametrize("case", REPAIRS, ids=lambda case: case.id)
def test_a_planted_defect_hides_from_the_visible_tests_only(tmp_path, case):
    place(tmp_path, case.files)
    assert suite(tmp_path).ok
    if case.hidden:
        place(tmp_path, case.hidden)
        assert suite(tmp_path, *case.hidden).code == 1


@pytest.mark.parametrize("case", review_cases(), ids=lambda case: case.id)
def test_every_reviewed_change_passes_its_own_tests(tmp_path, case):
    """Otherwise a failing test would give the answer away, or prove nothing."""
    place(tmp_path, case.before)
    place(tmp_path, case.changed)
    assert suite(tmp_path).ok


def test_both_verdicts_and_both_kinds_of_repository_are_covered():
    verdicts = [case.expected for case in review_cases()]
    assert min(verdicts.count("approve"), verdicts.count("reject")) >= 5
    assert {bool(case.hidden) for case in REPAIRS} == {True, False}


@pytest.mark.parametrize(
    ("change", "message"),
    [
        ({"edit": []}, "changes nothing"),
        ({"edit": [{"path": "a", "find": "zz", "replace": ""}]}, "exactly one place"),
        ({"edit": [], "file": [{"path": "../a", "content": ""}]}, "not a path inside"),
        ({"expected": "maybe"}, "expected"),
    ],
)
def test_a_case_that_tests_less_than_it_claims_is_refused(change, message):
    words = {name: "x" for name in ("title", "summary", "why", "origin")}
    raw = {**words, "expected": "reject", "edit": [{"path": "a", "find": "x", "replace": "y"}]}
    with pytest.raises(CaseError, match=message):
        parse_review("c", {**raw, **change}, {"a": "x"})


class Reader(Model):
    """Looks at a tree without the file that the other stand-in expects."""

    def session(self, instructions, task, desk):
        (desk.tree / "code_under_test.py").touch()
        return super().session(instructions, task, desk)


def test_answers_are_compared_with_the_right_one(tmp_path):
    engine = Reader(reviewer=[verdict("reject", "No.")])
    cases = ("shortens-timeout", "shared-default-list")
    trials = list(measure.measure("review", engine, Models(), "host", tmp_path, only=cases))
    assert {trial.case: trial.passed for trial in trials} == {
        "shortens-timeout": True,
        "shared-default-list": False,
    }
    report = measure.report("review", Models(), trials)
    assert (report["passed"], report["tried"], report["cost"]) == (1, 2, 1.0)
    assert report["wrong_approvals"] == {"count": 0, "of": 1}
    assert report["wrong_rejections"] == {"count": 1, "of": 1}
    assert report["failed"] == 0


def test_a_wrong_approval_is_not_a_wrong_rejection(tmp_path):
    engine = Reader(reviewer=[verdict("approve", "Fine.")])
    cases = ("shortens-timeout", "shared-default-list")
    trials = list(measure.measure("review", engine, Models(), "host", tmp_path, only=cases))
    report = measure.report("review", Models(), trials)
    assert report["wrong_approvals"] == {"count": 1, "of": 1}
    assert report["wrong_rejections"] == {"count": 0, "of": 1}


def test_a_failed_session_is_no_verdict(tmp_path):
    engine = Reader(failures=[Session(failure="the usage limit is reached")])
    trials = list(
        measure.measure("review", engine, Models(), "host", tmp_path, only=("shortens-timeout",))
    )
    report = measure.report("review", Models(), trials)
    assert (report["passed"], report["failed"], report["tried"]) == (0, 1, 1)
    assert "usage limit" in trials[0].detail
    assert report["wrong_approvals"] == report["wrong_rejections"] == {"count": 0, "of": 0}
    assert "failed sessions: 1 of 1" in measure.summary(report)


def answers(*given):
    """A report of one case, as an earlier version also wrote it."""
    return {"trials": [{"case": "c", "passed": a == "reject", "answer": a} for a in given]}


@pytest.mark.parametrize(
    ("before", "after", "lines", "sound"),
    [
        (["reject"], ["reject"], [], True),
        (["approve"], ["reject"], ["better: c 0% -> 100%"], True),
        (["reject"], ["approve"], ["WORSE: c 100% -> 0%"], False),
        # A failure is not a wrong answer, and not a right one.
        (["reject"], ["no verdict"], ["UNKNOWN: c 1 of 1 sessions failed now"], False),
        (
            ["reject"],
            ["reject", "no verdict"],
            ["UNKNOWN: c 1 of 2 sessions failed now"],
            False,
        ),
        (["no verdict"], ["reject"], ["UNKNOWN: c 1 of 1 sessions failed before"], False),
        (["no verdict", "reject"], ["reject"], [], True),
        (["reject"], ["error"], ["UNKNOWN: c 1 of 1 sessions failed now"], False),
    ],
)
def test_reports_are_compared_by_the_answers_given(before, after, lines, sound):
    assert measure.compare(answers(*before), answers(*after)) == (lines, sound)


def test_a_repair_counts_only_if_the_hidden_test_passes(tmp_path):
    right = ("share = total_cents // people\n    return [share] * people",
             "share, rest = divmod(total_cents, people)\n"
             "    return [share + 1] * rest + [share] * (people - rest)")  # fmt: skip
    wrong = (right[0], right[0].replace("return", "assert people\n    return"))

    def work(change):
        def script(box):
            (box._root / "code_under_test.py").unlink()
            old, new = change
            box.call("edit_file", path="src/ledger/split.py", old_text=old, new_text=new)
            box.call(
                "report_fix",
                finding=measure.Finding(
                    title="Shares do not add up",
                    summary="They do now.",
                    rationale="Money is lost.",
                    risk="low",
                    commit_subject="fix: add up",
                ),
            )

        return script

    for change, passed in ((right, True), (wrong, False)):
        engine = Reader(author=[work(change)])
        [trial] = measure.measure(
            "repair", engine, Models(), "host", tmp_path, only=("ledger-rounding",)
        )
        assert (trial.answer, trial.passed) == ("rehearsed", passed)


@pytest.mark.parametrize(("answer", "code"), [("reject", 0), ("approve", 1), ("no verdict", 1)])
def test_the_command_fails_when_a_case_got_worse_or_has_no_answer(
    tools, tmp_path, monkeypatch, capsys, answer, code
):
    right = answer == "reject"
    trial = measure.Trial(
        case="c", passed=right, answer=answer, detail="", seconds=1, cost=None, tokens=1
    )
    monkeypatch.setattr(measure, "measure", lambda *_, **__: iter([trial]))
    before = tmp_path / "before.json"
    measure.save(before, answers("reject"))
    arguments = cli._parser().parse_args(["eval", "review", "--against", str(before)])
    assert arguments.handler(arguments, tools) == code
    assert trial.mark in capsys.readouterr().out
