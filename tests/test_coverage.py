"""Which code was searched: what a run records, and where the next one begins."""

import dataclasses

import pytest
from conftest import CODE, fix, git, write

from touchstone import runner
from touchstone.config import Loop, Model, Models
from touchstone.coverage import read_whole, relevant
from touchstone.permissions import FileRules
from touchstone.records import Call, Suspect
from touchstone.steps.searching import standing


def read(path, first, last, total, **more):
    about = {"tool": "read_file", "target": path, "started": 0, "seconds": 0}
    return Call(**about, lines=(first, last, total), **more)


def reading(*paths, then):
    def work(box):
        for path in paths:
            box.call("read_file", path=path)
        then(box)

    return work


def nothing(box):
    box.call("report_nothing", summary="Fine.")


def suspects(*paths):
    found = [Suspect(title=f"{path} is off", paths=(path,), reason="It is.") for path in paths]
    return lambda box: box.call("report_suspects", suspects=found)


def push(repository, files):
    write(repository, files)
    git(repository, "add", "--all")
    git(repository, "commit", "--quiet", "--message=more")
    git(repository, "push", "--quiet", "origin", "main")


def now(tools):
    return standing(tools, "audit", tools.workspace.fetch())


@pytest.fixture
def scouted(tools):
    models = Models(scout=Model())
    return dataclasses.replace(tools, config=tools.config.model_copy(update={"model": models}))


def test_only_files_read_to_their_end_count():
    parts = [read("long.py", 1, 400, 900), read("long.py", 401, 800, 900)]
    assert read_whole(parts) == set()
    assert read_whole([*parts, read("long.py", 700, 900, 900)]) == {"long.py"}
    assert read_whole([read("a.py", 1, 5, 5, refusal="no")]) == set()
    assert read_whole([read("empty.py", 1, 0, 0)]) == {"empty.py"}


def test_what_has_to_be_searched():
    names = ("src/a.py", "tests/a.py", "README.md", "uv.lock", ".env", "deploy/key.pem", "db/x.sql")
    files = dict.fromkeys(names, "1")
    rules = FileRules()
    assert set(relevant(files, (), ("tests/",), rules)) == {"src/a.py", "db/x.sql"}
    assert set(relevant(files, ("*.md", "*.pem"), ("tests/",), rules)) == {"README.md"}


def test_searched_files_are_left_out_until_they_change(tools, model, repository):
    assert now(tools).left == ("code_under_test.py", "run_tests.py")
    model.author = [reading("code_under_test.py", then=nothing)]
    runner.start(tools, "audit")
    assert "0 of 2 files were searched" in model.tasks[0][1]
    assert now(tools).left == ("run_tests.py",)

    runner.start(tools, "audit")
    assert "1 of 2 files were searched" in model.tasks[1][1]
    assert "code_under_test.py" not in model.tasks[1][1]

    push(repository, {"code_under_test.py": CODE + "# changed\n"})
    assert now(tools).left[0] == "code_under_test.py"


def test_recent_changes_come_first_and_files_passed_over_go_last(tools, model, repository):
    push(repository, {"zebra.py": "x = 1\n"})
    assert now(tools).left[0] == "zebra.py"
    model.author = [nothing]
    runner.start(tools, "audit")
    push(repository, {"fresh.py": "x = 1\n"})
    assert now(tools).left[0] == "fresh.py", "the others were offered once and not read"


def test_a_suspicion_keeps_its_file_open_until_it_is_examined(scouted, model):
    files = ("run_tests.py", "code_under_test.py")
    model.scout = [reading(*files, then=suspects(*files))]
    model.author = [nothing, fix()]
    assert runner.start(scouted, "audit")["outcome"] == "proposed"
    assert now(scouted).done == ("run_tests.py",)
    assert now(scouted).left == ("code_under_test.py",)


def test_a_rehearsal_records_nothing(tools, model):
    model.author = [reading("run_tests.py", then=nothing)]
    runner.start(tools, "audit", rehearsal=True)
    assert now(tools).searched == 0


def test_when_all_is_searched_the_oldest_search_comes_first(tools, model):
    for path in ("run_tests.py", "code_under_test.py"):
        model.author = [reading(path, then=nothing)]
        model.tasks.clear()
        runner.start(tools, "audit")
    runner.start(tools, "audit")
    task = model.tasks[-1][1]
    assert "Every file was searched" in task
    assert task.index("run_tests.py\n") < task.index("code_under_test.py\n")


def test_each_loop_has_its_own_files_and_memory(tools, model):
    loops = {"audit": Loop(focus="A"), "docs": Loop(focus="B", paths=("run_*.py",))}
    tools = dataclasses.replace(tools, config=tools.config.model_copy(update={"loop": loops}))
    model.author = [reading("run_tests.py", then=nothing)]
    runner.start(tools, "audit")
    assert standing(tools, "docs", tools.workspace.fetch()).left == ("run_tests.py",)
